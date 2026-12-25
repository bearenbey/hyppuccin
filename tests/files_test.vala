/* The checks of Files (bin/files), end to end, for ./test: the program runs in a
 * pseudo-terminal of the checks' own, keys go in as the terminal sends them (kitty's
 * keyboard protocol, the Linux console's), and what it draws is read back into cells (a
 * small terminal of its own, Vt, as notes-test's) whose text and colours are checked,
 * with the files on disk and what the stand-ins were asked. Each check is a line,
 * "PASS name" or "FAIL name<TAB>detail".
 *
 *   files-test          the project's bin/files, in a world of its own: its own HOME,
 *                       XDG folders (the Trash is the checks' own), apps (two desktop
 *                       files of the checks', the system's mime types only) and theme
 *                       (a theme.ini of made-up colours), stand-ins first on PATH for
 *                       wl-copy, wl-paste, notify-send, hyprctl and pidof, the system
 *                       bus pointing nowhere, or at a udisks2 of the checks' own on a
 *                       dbus-daemon of their own (tests/bus.conf)
 *
 * Nothing reaches the terminal it runs in, the person's files, Trash, clipboard or
 * drives, or the desktop: no window opens, no real app starts. */

namespace FilesTest {
    int failed = 0;
    string tmp;            // the checks' own folder, removed at the end
    string tree;           // the project: its bin/files
    string root;           // HYPPUCCIN_ROOT: its rice.toml and desktop/theme.ini
    string home;
    Tui.Palette pal;

    [CCode (cname = "TIOCSWINSZ", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCSWINSZ;
    [CCode (cname = "TIOCSCTTY", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCSCTTY;
    [CCode (cname = "clock_getcpuclockid", cheader_filename = "time.h")]
    extern int cpu_clock_of (Posix.pid_t pid, out Posix.clockid_t clock);

    /* detail: null counts as "" (GLib leaves out a call whose text is null, the check with it). */
    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.printf ("PASS %s\n", name);
        } else {
            stdout.printf ("FAIL %s\t%s\n", name.replace ("\n", " "), (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
            failed++;
        }
        stdout.flush ();
    }

    /* Bytes as they read in a check's detail: \e for ESC, \xNN for other controls. */
    string show (string bytes) {
        var b = new StringBuilder ();
        for (var i = 0; i < bytes.length; i++) {
            var c = (uint8) bytes[i];
            if (c == 0x1b)
                b.append ("\\e");
            else if (c == '\n')
                b.append ("\\n");
            else if (c < 0x20 || c == 0x7f)
                b.append_printf ("\\x%02x", c);
            else
                b.append_c ((char) c);
        }
        return b.str;
    }

    void write_file (string path, string text) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            check ("writing " + path, false, e.message);
        }
    }

    string? read_file (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return null;
        }
        return text;
    }

    bool there (string path) {
        return FileUtils.test (path, FileTest.EXISTS) || FileUtils.test (path, FileTest.IS_SYMLINK);
    }

    void rm_rf (string path) {
        try {
            Process.spawn_sync (null, {"rm", "-rf", "--", path}, null, SpawnFlags.SEARCH_PATH, null);
        } catch (SpawnError e) {
        }
    }

    /* The names in a folder, sorted, joined by |. */
    string names (string dir) {
        string[] found = {};
        try {
            var d = Dir.open (dir);
            string? n;
            while ((n = d.read_name ()) != null)
                found += n;
        } catch (FileError e) {
            return "(no folder)";
        }
        qsort_with_data<string> (found, sizeof (string), (a, b) => strcmp (a, b));
        return string.joinv ("|", found);
    }

    delegate bool Done ();

    // ── The theme: a theme.ini of the checks' own ──

    const string[] ROLES = {"shadow", "crust", "field", "sidebar", "base", "header", "hover", "border", "surface",
                            "selection", "border_hi", "black_hi", "overlay", "muted", "comment", "subtle", "fg",
                            "bright", "white", "accent", "accent_hi", "accent_bg", "accent_dim", "critical_bg",
                            "urgent_bg", "teal", "yellow", "yellow_hi", "green", "green_hi", "blue", "blue_hi",
                            "magenta", "magenta_hi", "cyan", "cyan_hi", "red", "red_hi", "red_dark"};

    /* Role i's colour in theme number `theme`, made up, so no colour is typed here. */
    string hex (int theme, int i) {
        return "#%02x%02x%02x".printf ((i * 6 + theme * 50) % 256, (200 - i * 4 + theme * 7) % 256,
                                       (30 + i * 5 + theme * 90) % 256);
    }

    string theme_ini (int theme) {
        var b = new StringBuilder ();
        b.append ("[font]\nui=Sans\nmono=Mono\nweight=500\n\n[shape]\nradius=8\noutline=0.75\n\n");
        b.append ("[glass]\nopacity=0.8\nblur=12\nbar=0.8\nnotifications=0.8\n\n[layout]\ngaps_out=10\nbar_height=30\n\n");
        b.append ("[tiling]\ndefault=dwindle\ndwindle=accent\n\n[weather]\ncity=Reykjavik\nunits=metric\n\n");
        b.append ("[type]\nbody=13\n\n[space]\ns=8\n\n[size]\nrow=32\n\n[motion]\nduration=0.25\n\n[colors]\n");
        for (var i = 0; i < ROLES.length; i++)
            b.append ("%s=%s\n".printf (ROLES[i], hex (theme, i)));
        return b.str;
    }

    /* A new theme.ini as `rice apply` writes one: a whole new file renamed over the old. */
    void replace_theme (int theme) {
        var p = Path.build_filename (root, "desktop", "theme.ini");
        write_file (p + ".new", theme_ini (theme));
        FileUtils.rename (p + ".new", p);
    }

    /* How a style looks on the checks' terminal: the escape Files draws it with. */
    string look (string? fg, string? bg = null, bool bold = false) {
        return pal.sgr (Tui.Style (fg, bg, bold));
    }


    // ── A terminal of the checks' own: what Files draws, cell by cell ──

    /* What a terminal shows after the bytes Files wrote: each cell's text (a cluster; "" for
     * a wide one's second cell) and the SGR escape it was drawn with, and the cursor. It
     * answers Files' questions as `keyboard` says: "kitty" (the kitty protocol and the
     * device), "tmux" (the device only), "plain" (nothing, as the Linux console). */
    class Vt : Object {
        public int w;
        public int h;
        public string[] cells;
        public string[] looks;
        public int cx = 0;
        public int cy = 0;
        public bool cursor_on = true;
        public bool alt = false;            // on the alternate screen
        public bool left_alt = false;       // and it left it
        public string sgr = "\033[0m";
        public string keyboard;
        public StringBuilder replies = new StringBuilder ();
        ByteArray held = new ByteArray ();
        int last = -1;

        public Vt (int w, int h, string keyboard) {
            this.keyboard = keyboard;
            resize (w, h);
        }

        public void resize (int w, int h) {
            this.w = w;
            this.h = h;
            cells = new string[w * h];
            looks = new string[w * h];
            blank ();
        }

        void blank () {
            for (var i = 0; i < w * h; i++) {
                cells[i] = " ";
                looks[i] = "\033[0m";
            }
            last = -1;
        }

        void put_cell (int x, string text, int width) {
            var i = cy * w + x;
            if (cells[i] == "" && x > 0)
                cells[i - 1] = " ";
            if (x + width < w && cells[i + width] == "")
                cells[i + width] = " ";
            cells[i] = text;
            looks[i] = sgr;
            if (width == 2 && x + 1 < w) {
                cells[i + 1] = "";
                looks[i + 1] = sgr;
            }
        }

        public void feed (uint8[] data) {
            held.append (data);
            var b = held.data;
            var n = (int) held.len;
            var i = 0;
            while (i < n) {
                if (b[i] == 0x1b) {
                    if (i + 1 >= n)
                        break;
                    if (b[i + 1] == '[') {
                        var j = i + 2;
                        while (j < n && !(b[j] >= 0x40 && b[j] <= 0x7e))
                            j++;
                        if (j >= n)
                            break;
                        csi (((string) b[i + 2:j]).make_valid (j - i - 2), (char) b[j], ((string) b[i:j + 1]).make_valid (j - i + 1));
                        i = j + 1;
                        last = -1;
                        continue;
                    }
                    if (b[i + 1] == ']') {
                        var j = i + 2;
                        while (j < n && b[j] != 0x07 && !(b[j] == 0x1b && j + 1 < n && b[j + 1] == '\\'))
                            j++;
                        if (j >= n)
                            break;
                        i = b[j] == 0x07 ? j + 1 : j + 2;
                        continue;
                    }
                    i += 2;
                    continue;
                }
                var c0 = b[i];
                var len = c0 < 0x80 ? 1 : c0 < 0xe0 ? 2 : c0 < 0xf0 ? 3 : 4;
                if (i + len > n)
                    break;
                var ch = ((string) b[i:i + len]).make_valid (len).get_char (0);
                i += len;
                if (ch < 0x20) {
                    if (ch == '\r')
                        cx = 0;
                    last = -1;
                    continue;
                }
                text (ch);
            }
            held.remove_range (0, i);
        }

        void text (unichar c) {
            var s = c.to_string ();
            if (last >= 0) {
                var joined = cells[last] + s;
                if (Tui.cluster_end (joined, 0) == joined.length) {
                    cells[last] = joined;
                    return;
                }
            }
            var width = Tui.cluster_width (s, 0, s.length);
            if (width == 0 || cx < 0 || cy < 0 || cy >= h || cx + width > w)
                return;
            put_cell (cx, s, width);
            last = cy * w + cx;
            cx += width;
            if (cx >= w)
                cx = w - 1;
        }

        void csi (string p, char f, string whole) {
            if (f == 'H') {
                var parts = p.split (";");
                cy = parts.length > 0 && parts[0] != "" ? int.parse (parts[0]) - 1 : 0;
                cx = parts.length > 1 ? int.parse (parts[1]) - 1 : 0;
            } else if (f == 'J' && p == "2") {
                blank ();
            } else if (f == 'm' && !p.has_prefix (">")) {
                sgr = whole;
            } else if ((f == 'h' || f == 'l') && p.has_prefix ("?")) {
                foreach (var mode in p.substring (1).split (";")) {
                    if (mode == "25")
                        cursor_on = f == 'h';
                    else if (mode == "1049" && f == 'h')
                        alt = true;
                    else if (mode == "1049" && f == 'l') {
                        alt = false;
                        left_alt = true;
                    }
                }
            } else if (f == 'u' && p == "?" && keyboard == "kitty") {
                replies.append ("\033[?0u");
            } else if (f == 'c' && p == "" && keyboard != "plain") {
                replies.append ("\033[?62;22c");
            }
        }

        public string row (int y) {
            var b = new StringBuilder ();
            for (var x = 0; x < w; x++)
                b.append (cells[y * w + x]);
            return b.str;
        }

        /* Cells x0 to x1 (not included) of row y. */
        public string part (int y, int x0, int x1) {
            var b = new StringBuilder ();
            for (var x = int.max (x0, 0); x < int.min (x1, w); x++)
                b.append (cells[y * w + x]);
            return b.str;
        }

        public string all () {
            var b = new StringBuilder ();
            for (var y = 0; y < h; y++)
                b.append (row (y).chomp () + "\n");
            return b.str;
        }

        /* Where text starts on the screen (its first cell), or false. */
        public bool find (string text, out int fx, out int fy) {
            fx = fy = -1;
            for (var y = 0; y < h; y++) {
                var r = row (y);
                var at = r.index_of (text);
                if (at >= 0) {
                    fy = y;
                    var x = 0;
                    var count = 0;
                    while (x < w && count < at) {
                        count += cells[y * w + x].length;
                        x++;
                    }
                    while (x < w && cells[y * w + x] == "")
                        x++;
                    fx = x;
                    return true;
                }
            }
            return false;
        }

        public string look_at (int x, int y) {
            return x >= 0 && y >= 0 && x < w && y < h ? looks[y * w + x] : "";
        }
    }

    /* A Files in a pseudo-terminal of the checks' own. */
    class Run : Object {
        public int master = -1;
        public int slave = -1;
        public Pid pid = 0;
        public bool ended = false;
        public int status = 0;
        public Vt vt;
        public StringBuilder raw = new StringBuilder ();
        public string err_path;
        public int64 last_output = 0;
        public int frames = 0;

        /* stdout_to: a file for its stdout (--pick), or null for the terminal. */
        public Run (string[] args, string[] env_more = {}, int cols = 100, int rows = 24, string keyboard = "kitty",
                    string term = "xterm-kitty", string? stdout_to = null, bool errors_on_screen = false) {
            vt = new Vt (cols, rows, keyboard);
            master = Posix.posix_openpt (Posix.O_RDWR | Posix.O_NOCTTY);
            if (master < 0 || Posix.grantpt (master) != 0 || Posix.unlockpt (master) != 0)
                return;
            var path = Posix.ptsname (master);
            slave = Posix.open (path, Posix.O_RDWR | Posix.O_NOCTTY);
            Posix.fcntl (master, Posix.F_SETFL, Posix.fcntl (master, Posix.F_GETFL) | Posix.O_NONBLOCK);
            set_size (cols, rows);
            err_path = Path.build_filename (tmp, "err-%d.txt".printf ((int) (get_monotonic_time () % 1000000)));
            var err = Posix.open (err_path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0644);
            var out_fd = stdout_to != null ? Posix.open (stdout_to, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0644)
                                           : slave;
            string[] argv = {Path.build_filename (tree, "bin", "files")};
            foreach (var a in args)
                argv += a;
            var env = files_env (term);
            foreach (var e in env_more) {
                var eq = e.index_of_char ('=');
                env = eq < 0 ? Environ.unset_variable (env, e) : Environ.set_variable (env, e.substring (0, eq), e.substring (eq + 1));
            }
            try {
                Process.spawn_async_with_fds (home, argv, env, SpawnFlags.DO_NOT_REAP_CHILD, () => {
                    Posix.setsid ();
                    Posix.ioctl (0, TIOCSCTTY, 0);   // its terminal: /dev/tty, and a new size sends it SIGWINCH
                }, out pid, slave, out_fd, errors_on_screen ? slave : err);
            } catch (SpawnError e) {
                check ("Files starts", false, e.message);
            }
            Posix.close (err);
            if (stdout_to != null)
                Posix.close (out_fd);
        }

        public void set_size (int cols, int rows) {
            var ws = new ushort[4];
            ws[0] = (ushort) rows;
            ws[1] = (ushort) cols;
            Posix.ioctl (master, TIOCSWINSZ, ws);
        }

        public void resize (int cols, int rows) {
            vt.resize (cols, rows);
            set_size (cols, rows);
        }

        public void pump () {
            var buf = new uint8[65536];
            while (master >= 0) {
                var n = Posix.read (master, buf, buf.length);
                if (n <= 0)
                    break;
                raw.append_len ((string) buf, (ssize_t) n);
                vt.feed (buf[0:(int) n]);
                last_output = get_monotonic_time ();
                frames += count_frames (raw.str, (int) raw.len - (int) n);
            }
            if (vt.replies.len > 0) {
                send (vt.replies.str);
                vt.replies.truncate (0);
            }
            if (!ended && pid != 0) {
                int st;
                if (Posix.waitpid ((Posix.pid_t) pid, out st, Posix.WNOHANG) == (Posix.pid_t) pid) {
                    ended = true;
                    status = st;
                }
            }
        }

        public void send (string bytes) {
            var done = 0;
            while (done < bytes.length) {
                var w = Posix.write (master, (uint8*) bytes + done, bytes.length - done);
                if (w <= 0) {
                    Thread.usleep (1000);
                    continue;
                }
                done += (int) w;
            }
        }

        /* Until done () says so, reading what it draws meanwhile (and the main loop turning). */
        public bool wait (Done done, double seconds = 4) {
            var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
            while (true) {
                pump ();
                if (done ())
                    return true;
                if (get_monotonic_time () > end)
                    return false;
                MainContext.default ().iteration (false);
                Thread.usleep (1500);
            }
        }

        /* The end of the next frame it draws, waited for on the terminal itself. */
        public bool next_frame (double seconds) {
            var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
            var buf = new uint8[65536];
            var seen = new StringBuilder ();
            while (get_monotonic_time () < end) {
                Posix.pollfd[] p = {Posix.pollfd () { fd = master, events = Posix.POLLIN }};
                if (Posix.poll (p, 50) <= 0)
                    continue;
                var n = Posix.read (master, buf, buf.length);
                if (n <= 0)
                    continue;
                raw.append_len ((string) buf, (ssize_t) n);
                vt.feed (buf[0:(int) n]);
                seen.append_len ((string) buf, (ssize_t) n);
                last_output = get_monotonic_time ();
                frames += count_frames (raw.str, (int) raw.len - (int) n);
                if ("\033[?2026l" in seen.str)
                    return true;
            }
            return false;
        }

        public void settle (int quiet_ms = 60) {
            var start = get_monotonic_time ();
            wait (() => get_monotonic_time () - int64.max (last_output, start) > quiet_ms * 1000, 3);
        }

        public bool shows (string text, double seconds = 4) {
            return wait (() => text in vt.all (), seconds);
        }

        static int count_frames (string raw, int from) {
            var n = 0;
            var at = int.max (from - 7, 0);
            while ((at = raw.index_of ("\033[?2026l", at)) >= 0) {
                n++;
                at += 8;
            }
            return n;
        }

        /* keys typed, each one's frame waited for (or 15 ms without one). */
        public void type (string[] keys) {
            foreach (var k in keys) {
                var before = frames;
                var start = get_monotonic_time ();
                send (k);
                wait (() => frames > before || get_monotonic_time () - int64.max (last_output, start) > 15000, 2);
            }
        }

        public bool wait_end (double seconds = 5) {
            return wait (() => ended, seconds);
        }

        public int exit_status () {
            return Process.if_exited (status) ? Process.exit_status (status) : -(int) Process.term_sig (status);
        }

        /* The status line: the row above the Key bar. */
        public string status_line () {
            return vt.row (vt.h - 2).strip ();
        }

        /* The Key bar: the last row, as drawn (its end spaces too). */
        public string key_bar () {
            return vt.row (vt.h - 1);
        }

        /* Wait until the Key bar starts with hints (all of them, or the first ones), then whether it does. */
        public bool bar_says (string hints) {
            return wait (() => key_bar ().has_prefix (" " + hints + "   ") || key_bar ().chomp () == " " + hints, 2);
        }

        /* Where text starts on the Key bar (-1: not there). */
        public int bar_x (string text) {
            var at = key_bar ().index_of (text);
            if (at < 0)
                return -1;
            var x = 0;
            for (var count = 0; x < vt.w && count < at; x++)
                count += vt.cells[(vt.h - 1) * vt.w + x].length;
            return x;
        }

        /* Pane p's cells on row y (two panes side by side: half the width each). */
        public string pane (int p, int y) {
            var half = vt.w / 2;
            return p == 0 ? vt.part (y, 0, half) : vt.part (y, half, vt.w);
        }

        /* The row of pane p that shows name (-1: none). */
        public int row_of (int p, string name) {
            for (var y = 1; y < vt.h - 2; y++)
                if (pane (p, y).contains ("  " + name + " "))
                    return y;
            return -1;
        }

        /* Whether pane p's chosen mark (▎) is on the row showing name: waited for. */
        public bool chosen (int p, string name, double seconds = 2) {
            var x = p == 0 ? 1 : vt.w / 2 + 1;
            return wait (() => {
                var y = row_of (p, name);
                return y > 0 && vt.cells[y * vt.w + x] == "\u258e";
            }, seconds);
        }

        /* How many rows of pane p show the chosen mark. */
        public int marks_shown (int p) {
            var x = p == 0 ? 1 : vt.w / 2 + 1;
            var n = 0;
            for (var y = 1; y < vt.h - 1; y++)
                if (vt.cells[y * vt.w + x] == "\u258e")
                    n++;
            return n;
        }

        /* The look of the cell where name starts in pane p. */
        public string look_of (int p, string name) {
            var y = row_of (p, name);
            if (y < 0)
                return "";
            var half = vt.w / 2;
            var x0 = p == 0 ? 0 : half;
            for (var x = x0; x < x0 + half; x++)
                if (vt.part (y, x, x + name.char_count ()) == name)
                    return vt.look_at (x, y);
            return "";
        }

        public void finish () {
            if (!ended && pid != 0) {
                Posix.kill ((Posix.pid_t) pid, Posix.Signal.KILL);
                wait_end (3);
            }
            if (slave >= 0)
                Posix.close (slave);
            if (master >= 0)
                Posix.close (master);
            slave = master = -1;
        }

        /* Esc until it ends (each Esc clears one thing first), then finish. → whether it ended */
        public bool close () {
            for (var i = 0; i < 5 && !ended; i++) {
                send (ESC);
                if (wait_end (0.6))
                    break;
            }
            var was = ended;
            finish ();
            return was;
        }
    }

    /* Files' world: its own HOME and XDG folders, the checks' apps and the system's mime
     * types only, stand-ins first on PATH, no Wayland and no bus (a check that wants
     * them says so). */
    string[] files_env (string term) {
        var env = Environ.get ();
        foreach (var k in new string[] {"TMUX", "TMUX_PANE", "WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE",
                                         "COLUMNS", "LINES", "KITTY_PID", "KITTY_WINDOW_ID", "RICE_TEST_PACE"})
            env = Environ.unset_variable (env, k);
        var nowhere = "unix:path=" + tmp + "/run/no-bus";
        string[,] set = {{"HYPPUCCIN_ROOT", root}, {"HOME", home}, {"XDG_DATA_HOME", tmp + "/data"},
                         {"XDG_DATA_DIRS", tmp + "/share"}, {"XDG_STATE_HOME", tmp + "/state"},
                         {"XDG_CONFIG_HOME", tmp + "/config"}, {"XDG_CONFIG_DIRS", tmp + "/config-dirs"},
                         {"XDG_CACHE_HOME", tmp + "/cache"}, {"XDG_RUNTIME_DIR", tmp + "/run"}, {"TERM", term},
                         {"COLORTERM", term == "linux" ? "" : "truecolor"}, {"LC_ALL", "C.UTF-8"}, {"GIO_USE_VFS", "local"},
                         {"DBUS_SYSTEM_BUS_ADDRESS", nowhere}, {"DBUS_SESSION_BUS_ADDRESS", nowhere},
                         {"FILES_TEST_TMP", tmp},
                         {"PATH", tmp + "/bin:" + (Environment.get_variable ("PATH") ?? "/usr/bin")}};
        for (var i = 0; i < set.length[0]; i++)
            env = Environ.set_variable (env, set[i, 0], set[i, 1]);
        return env;
    }

    // keys as kitty sends them (its protocol's disambiguate flag on)
    const string ESC = "\033[27u";
    const string ENTER = "\r";
    const string BACKSPACE = "\x7f";
    const string DELETE = "\033[3~";
    const string INSERT = "\033[2~";
    const string UP = "\033[A";
    const string DOWN = "\033[B";
    const string RIGHT = "\033[C";
    const string LEFT = "\033[D";
    const string HOME = "\033[H";
    const string END = "\033[F";
    const string PAGE_UP = "\033[5~";
    const string PAGE_DOWN = "\033[6~";
    const string TAB = "\t";
    const string F2 = "\033OQ";
    const string F5 = "\033[15~";
    const string F6 = "\033[17~";
    const string F7 = "\033[18~";
    const string F9 = "\033[20~";

    string ctrl (char c) {
        return "\033[%d;5u".printf ((int) c);
    }

    /* An arrow, Home or End with modifiers: 2 Shift, 3 Alt, 5 Ctrl. */
    string with (string key, int mods) {
        return "\033[1;%d%s".printf (mods, key.substring (2));
    }

    /* The mouse, as SGR reports it: button code (+16 Ctrl, +4 Shift), then the cell (from 0). */
    string mouse (int code, int x, int y, bool press = true) {
        return "\033[<%d;%d;%d%c".printf (code, x + 1, y + 1, press ? 'M' : 'm');
    }

    string[] click (int x, int y, int code = 0) {
        return {mouse (code, x, y), mouse (code, x, y, false)};
    }


    // ── The world ──

    /* Home made again: A with files and a folder, B empty, the places' folders; the Trash,
     * the state and the stand-ins' records emptied. */
    void fresh_world () {
        rm_rf (home);
        rm_rf (tmp + "/data/Trash");
        rm_rf (tmp + "/state");
        rm_rf (tmp + "/records");
        rm_rf (tmp + "/clip");
        DirUtils.create_with_parents (tmp + "/records", 0755);
        DirUtils.create_with_parents (tmp + "/clip", 0755);
        write_file (home + "/A/alpha.txt", "alpha");
        write_file (home + "/A/beta.txt", "beta!");
        write_file (home + "/A/gamma.txt", "gamma");
        write_file (home + "/A/delta.md", "# delta\n");
        write_file (home + "/A/blob.qqq", "\x01\x02\x03\x04binary\x05");
        write_file (home + "/A/.secret", "hidden");
        write_file (home + "/A/Sub/inner.txt", "inner");
        DirUtils.create_with_parents (home + "/B", 0755);
        DirUtils.create_with_parents (home + "/Documents/Letters", 0755);
        DirUtils.create_with_parents (home + "/Downloads", 0755);
        DirUtils.create_with_parents (home + "/Pictures", 0755);
        write_file (home + "/OnlyHidden/.dot", "x");
    }

    string record (string name) {
        return read_file (Path.build_filename (tmp, "records", name)) ?? "";
    }

    /* A stand-in program on the checks' PATH. */
    void stand_in (string name, string script) {
        var p = Path.build_filename (tmp, "bin", name);
        write_file (p, "#!/bin/sh\nR=\"$FILES_TEST_TMP/records\"\n" + script);
        FileUtils.chmod (p, 0755);
    }

    void make_stand_ins () {
        stand_in ("wl-copy", "printf '%s\\n' \"$*\" >> \"$R/wl-copy\"\ncat >> \"$R/wl-copy\"\n");
        stand_in ("wl-paste", """echo "$*" >> "$R/wl-paste"
C="$FILES_TEST_TMP/clip"
case "$*" in
    --list-types) cat "$C/types" 2>/dev/null || exit 1 ;;
    *x-special/gnome-copied-files) cat "$C/gnome" 2>/dev/null || exit 1 ;;
    *text/uri-list) cat "$C/uris" 2>/dev/null || exit 1 ;;
    *--type\ text) [ ! -e "$C/slow" ] || sleep 0.25; cat "$C/text" 2>/dev/null || exit 1 ;;
    *) exit 1 ;;
esac
""");
        stand_in ("notify-send", "printf '%s|' \"$@\" >> \"$R/notify-send\"\necho >> \"$R/notify-send\"\n");
        stand_in ("hyprctl", """echo "$*" >> "$R/hyprctl"
case "$*" in
    "-j monitors") cat "$FILES_TEST_TMP/hypr/monitors.json" ;;
    "-j clients") cat "$FILES_TEST_TMP/hypr/clients.json" ;;
    *) exit 1 ;;
esac
""");
        stand_in ("pidof", "echo \"$*\" >> \"$R/pidof\"\n[ -e \"$FILES_TEST_TMP/hypr/locked\" ]\n");
        // the apps: a viewer (text) and one that runs in a terminal (Markdown)
        stand_in ("viewer", "printf '%s\\n' \"$@\" >> \"$R/viewer\"\n");
        stand_in ("termapp", """printf '%s\n' "$@" > "$R/termapp"
stty -a > "$R/termapp-stty" 2>&1
[ -t 1 ] && echo tty >> "$R/termapp"
[ -e "$R/termapp-waits" ] && prlimit --pid $$ --core=1:1   # Ctrl + \ ends it: at 1 the kernel leaves no crash record
printf 'TERMAPP RUNS HERE'
[ -e "$R/termapp-waits" ] && exec sleep 20
sleep 0.4
""");
        var apps = Path.build_filename (tmp, "data", "applications");
        write_file (Path.build_filename (apps, "checks-viewer.desktop"),
                    "[Desktop Entry]\nType=Application\nName=Checks viewer\nExec=%s/bin/viewer %%f\nMimeType=text/plain;\n".printf (tmp));
        write_file (Path.build_filename (apps, "checks-term.desktop"),
                    "[Desktop Entry]\nType=Application\nName=Checks terminal app\nExec=%s/bin/termapp %%f\nTerminal=true\nMimeType=text/markdown;\n"
                    .printf (tmp));
        write_file (Path.build_filename (tmp, "config", "mimeapps.list"),
                    "[Default Applications]\ntext/plain=checks-viewer.desktop\ntext/markdown=checks-term.desktop\n");
        write_file (Path.build_filename (tmp, "config", "user-dirs.dirs"),
                    "XDG_DOCUMENTS_DIR=\"$HOME/Documents\"\nXDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\nXDG_PICTURES_DIR=\"$HOME/Pictures\"\n");
        // the system's mime types (what .txt is), and no app of the system's
        DirUtils.create_with_parents (Path.build_filename (tmp, "share"), 0755);
        FileUtils.symlink ("/usr/share/mime", Path.build_filename (tmp, "share", "mime"));
        DirUtils.create_with_parents (Path.build_filename (tmp, "config-dirs"), 0755);
    }

    /* Hyprland as the stand-in hyprctl says it: kitty's window (pid) on workspace `on`,
     * monitors showing `shown`. */
    void hyprland (int pid, int on, int shown, bool locked = false) {
        write_file (tmp + "/hypr/monitors.json",
                    "[{\"id\": 0, \"activeWorkspace\": {\"id\": %d, \"name\": \"%d\"}, \"specialWorkspace\": {\"id\": 0, \"name\": \"\"}}]"
                    .printf (shown, shown));
        write_file (tmp + "/hypr/clients.json",
                    "[{\"pid\": 77, \"workspace\": {\"id\": %d}}, {\"pid\": %d, \"class\": \"files\", \"workspace\": {\"id\": %d, \"name\": \"%d\"}}]"
                    .printf (shown, pid, on, on));
        if (locked)
            write_file (tmp + "/hypr/locked", "");
        else
            FileUtils.remove (tmp + "/hypr/locked");
    }

    /* Files on A (left) and B (right), drawn. */
    Run start (string[] args = {}, string[] env_more = {}, int cols = 100, int rows = 24) {
        string[] a = args.length > 0 ? args : new string[] {home + "/A", home + "/B"};
        var r = new Run (a, env_more, cols, rows);
        r.wait (() => r.vt.alt && r.vt.row (0).contains ("\u256d"), 4);
        r.settle (40);
        return r;
    }


    // ── The checks ──

    class Plain : Object {
        public int status;
        public string out_text = "";
        public string err_text = "";
    }

    /* bin/files with its stdin from /dev/null and its output in pipes. */
    /* apart: in a session of its own, so there's no terminal behind it either (/dev/tty). */
    Plain run_plain (string[] args, bool apart = false) {
        var r = new Plain ();
        string[] argv = apart ? new string[] {"/usr/bin/setsid", "-w"} : new string[] {};
        argv += Path.build_filename (tree, "bin", "files");
        foreach (var a in args)
            argv += a;
        try {
            int st;
            Process.spawn_sync (home, argv, files_env ("xterm-kitty"), (SpawnFlags) 0, null, out r.out_text,
                                out r.err_text, out st);
            r.status = Process.if_exited (st) ? Process.exit_status (st) : -1;
        } catch (SpawnError e) {
            r.status = -1;
            r.err_text = e.message;
        }
        return r;
    }

    void commands () {
        fresh_world ();
        var help = run_plain ({"--help"});
        check ("--help: its first sentence has files as its subject, then how to run it",
               help.status == 0 && help.out_text.has_prefix ("files finds, copies and moves your files, in two panes.\n")
               && "files PATH" in help.out_text && "files LEFT RIGHT" in help.out_text && "files --pick" in help.out_text
               && "files --help" in help.out_text && help.err_text == "", help.out_text);
        check ("--help names its keys, and Shift for the terminal's own selection, as the mouse is Files'",
               "F5 copies" in help.out_text && "Ctrl + L" in help.out_text && "hold Shift" in help.out_text, help.out_text);
        check ("--help ends its keys with F1, which shows them all",
               "and then closes Files. F1 shows every key.\n" in help.out_text, help.out_text);
        var bare = run_plain ({});
        check ("without a terminal it says so, and what to do: stderr, exit 1",
               bare.status == 1 && bare.out_text == "" && bare.err_text == "files: needs a terminal. Open it in kitty, or run it from one.\n",
               "%d %s%s".printf (bare.status, bare.out_text, bare.err_text));
        var bad = run_plain ({"--nope"});
        check ("an option it doesn't take is refused: exit 2, why on stderr",
               bad.status == 2 && bad.err_text == "files: --nope isn't an option it takes. See files --help.\n",
               "%d %s".printf (bad.status, bad.err_text));
        var three = run_plain ({"A", "B", "A"});
        check ("three folders are refused: exit 2", three.status == 2 && "two folders at most" in three.err_text,
               "%d %s".printf (three.status, three.err_text));
        var none = run_plain ({"--pick"}, true);
        check ("--pick without a terminal says it needs one: exit 1, nothing drawn or picked",
               none.status == 1 && none.err_text == "files: needs a terminal. Open it in kitty, or run it from one.\n"
               && none.out_text == "", "%d %s %s".printf (none.status, none.err_text, show (none.out_text)));
        var gone = run_plain ({"/no/such/place"});
        check ("a PATH that isn't there: why in words, exit 1",
               gone.status == 1 && gone.err_text == "files: /no/such/place isn't there. Check the name, then try again.\n",
               "%d %s".printf (gone.status, gone.err_text));
    }

    void panes () {
        fresh_world ();
        var r = start ();
        var drawn = r.shows ("alpha.txt");
        check ("both panes are drawn, side by side: two rounded boxes, each titled by its folder (~ for home)",
               drawn && r.vt.cells[0] == "\u256d" && r.vt.cells[50] == "\u256d" && r.pane (0, 0).contains (" ~/A ")
               && r.pane (1, 0).contains (" ~/B ") && r.vt.look_at (3, 0) == look ("bright", null, true), r.vt.all ());
        check ("…the pane in use has an accent edge, the other a surface one",
               r.vt.look_at (0, 0) == look ("accent") && r.vt.look_at (50, 0) == look ("surface")
               && r.vt.look_at (0, 5) == look ("accent") && r.vt.look_at (99, 5) == look ("surface"),
               show (r.vt.look_at (0, 0)) + " " + show (r.vt.look_at (50, 0)));
        check ("…each has its search field at the top, as every list has, counting what's in it (an empty folder: nothing)",
               r.pane (0, 1).contains ("  Search\u2026 ") && r.pane (0, 1).contains (" 1 folder, 5 files ")
               && r.pane (1, 1).contains ("  Search\u2026 ") && !r.pane (1, 1).contains ("file")
               && r.vt.look_at (2, 1) == look ("teal") && r.vt.look_at (5, 1) == look ("muted")
               && r.pane (0, 2).has_prefix ("\u251c") && r.vt.look_at (0, 2) == look ("accent"), r.vt.all ());
        check ("…and the cursor waits in the one of the pane in use", r.vt.cursor_on && r.vt.cx == 5 && r.vt.cy == 1,
               "%d,%d".printf (r.vt.cx, r.vt.cy));
        var sub = r.row_of (0, "Sub"), alpha = r.row_of (0, "alpha.txt"), md = r.row_of (0, "delta.md");
        check ("…rows: folders first, then files by name; each with its glyph (teal), its name, its note at the right (muted)",
               sub == 3 && alpha == 4 && r.row_of (0, "beta.txt") == 5 && r.row_of (0, "blob.qqq") == 6 && md == 7
               && r.vt.look_at (2, alpha) == look ("teal", null) && r.pane (0, alpha).contains ("bytes \u00b7 ")
               && r.vt.look_at (47, alpha) == look ("muted"),
               "%d %d %d %s %s %s".printf (sub, alpha, md, show (r.vt.look_at (2, alpha)), show (r.vt.look_at (47, alpha)),
                                           r.pane (0, alpha)));
        check ("…hidden files hidden", r.row_of (0, ".secret") < 0, r.vt.all ());
        check ("…the chosen row: ▎ in accent on the selection, its name bright and bold; only in the pane in use",
               r.chosen (0, "Sub") && r.vt.look_at (1, 3) == look ("accent", "selection")
               && r.look_of (0, "Sub") == look ("bright", "selection", true) && r.marks_shown (1) == 0, r.vt.all ());
        int ex, ey;
        r.vt.find ("This folder is empty.", out ex, out ey);
        check ("…an empty folder says so, muted, in the middle of its pane",
               ex > 50 && ey >= 11 && ey <= 13 && r.vt.look_at (ex, ey) == look ("muted"), r.vt.all ());
        r.type ({TAB});
        check ("Tab goes to the other pane: its edge accent now, and the chosen mark there",
               r.wait (() => r.vt.look_at (50, 0) == look ("accent") && r.vt.look_at (0, 0) == look ("surface"))
               && r.marks_shown (0) == 0, show (r.vt.look_at (50, 0)));
        check ("…and the cursor with it", r.wait (() => r.vt.cx == 55 && r.vt.cy == 1), "%d,%d".printf (r.vt.cx, r.vt.cy));
        r.type (click (20, 1));
        check ("a click on a search field goes to its pane", r.wait (() => r.vt.cx == 5 && r.vt.cy == 1
               && r.vt.look_at (0, 0) == look ("accent")), "%d,%d".printf (r.vt.cx, r.vt.cy));
        r.type ({TAB});
        r.type ({TAB});
        r.close ();

        // a long folder name: the title keeps its end
        var deep = home + "/A/Sub/a rather long folder name/and another long one/the end of it";
        DirUtils.create_with_parents (deep, 0755);
        r = start ({deep, home + "/B"});
        check ("a long folder path in a title is cut at its start, so the folder's own name shows",
               r.pane (0, 0).contains ("\u2026") && r.pane (0, 0).contains ("the end of it ") && !r.pane (0, 0).contains ("~/A"),
               r.pane (0, 0));
        r.close ();

        // narrow: one pane, Tab still switches; wider again: both
        r = start ({}, {}, 50, 16);
        var one = r.vt.row (0).contains (" ~/A ") && !r.vt.row (0).contains (" ~/B ");
        r.type ({TAB});
        var other = r.shows ("~/B") && !r.vt.row (0).contains (" ~/A ");
        check ("under 60 columns only the pane in use shows, and Tab shows the other", one && other, r.vt.all ());
        r.resize (100, 20);
        var both = r.wait (() => r.vt.row (0).contains (" ~/A ") && r.vt.row (0).contains (" ~/B ") && r.vt.row (19) != "", 3);
        check ("a resize lays it out again: wide enough, both panes", both && r.vt.cells[50] == "\u256d", r.vt.all ());
        r.resize (60, 20);
        check ("two narrow panes: Search\u2026 whole, and no count", r.wait (() => r.pane (0, 1).contains ("Search\u2026")
               && r.pane (1, 1).contains ("Search\u2026") && !r.pane (0, 1).contains ("file")), r.vt.all ());
        r.resize (60, 6);
        check ("a window too low for it shows the rows alone", r.wait (() => r.row_of (0, "Sub") == 1 && !r.vt.all ().contains ("Search")
               && !r.vt.cursor_on), r.vt.all ());
        r.resize (60, 7);
        check ("…a row more, and it has it", r.wait (() => r.pane (0, 1).contains ("Search\u2026") && r.row_of (0, "Sub") == 3),
               r.vt.all ());
        r.close ();
    }

    void closing () {
        fresh_world ();
        var r = start ();
        var before = r.vt.all ();
        string[] letters = {};
        foreach (var c in "bdegijkmnopqrstuw".to_utf8 ())
            letters += ctrl (c);
        r.type (letters);
        r.settle (100);
        check ("no other Ctrl + letter does anything (DESIGN.md: no letter keys of its own)",
               r.vt.all () == before && names (home + "/A") == ".secret|Sub|alpha.txt|beta.txt|blob.qqq|delta.md|gamma.txt" && !r.ended,
               r.vt.all ());
        r.type ({ESC});
        var ended = r.wait_end ();
        check ("Esc with nothing to clear closes Files: exit 0, the terminal given back (the alternate screen left)",
               ended && r.exit_status () == 0 && r.vt.left_alt && r.raw.str.has_suffix ("\033[?1049l"),
               "%s %d".printf (ended.to_string (), r.exit_status ()));
        r.finish ();

        // GLib's warnings (a theme.ini that lacks a setting) never reach the screen: said after
        var theme = Path.build_filename (root, "desktop", "theme.ini");
        var whole = read_file (theme) ?? "";
        write_file (theme, whole.replace ("[glass]\n", "[nothing]\n"));
        r = new Run ({home + "/A", home + "/B"}, {}, 100, 24, "kitty", "xterm-kitty", null, true);
        r.wait (() => r.row_of (0, "alpha.txt") > 0, 4);
        r.send (ESC);
        r.wait_end ();
        r.pump ();
        write_file (theme, whole);
        var left = r.raw.str.last_index_of ("\033[?1049l");
        var during = left >= 0 ? r.raw.str.substring (0, left) : r.raw.str;
        var after = left >= 0 ? r.raw.str.substring (left) : "";
        check ("GLib's warnings never spoil the screen: they're said on stderr once Files has closed",
               left >= 0 && !during.contains ("glass") && "theme.ini has no glass" in after, show (after));
        r.finish ();
    }

    void moving () {
        fresh_world ();
        for (var i = 0; i < 40; i++)
            write_file (home + "/B/f%02d.txt".printf (i), "x");
        var r = start ({}, {}, 100, 15);
        r.type ({DOWN, DOWN});
        check ("Down moves the chosen row", r.chosen (0, "beta.txt"), r.vt.all ());
        r.type ({UP});
        check ("Up moves it back", r.chosen (0, "alpha.txt"), r.vt.all ());
        r.type ({END});
        check ("End goes to the last row", r.chosen (0, "gamma.txt"), r.vt.all ());
        r.type ({HOME});
        check ("Home goes to the first", r.chosen (0, "Sub"), r.vt.all ());
        r.type ({TAB, PAGE_DOWN, PAGE_DOWN});
        var paged = r.chosen (1, "f16.txt");
        r.type ({PAGE_UP});
        check ("Page Down and Page Up move a page at a time (the rows shown, less one)", paged && r.chosen (1, "f08.txt"),
               r.vt.all ());
        r.type ({TAB, HOME});
        for (var i = 0; i < 12; i++)   // the wheel up: B from its top
            r.type ({mouse (64, 70, 5)});
        var at_top = r.wait (() => r.row_of (1, "f00.txt") == 3, 2);
        r.type ({mouse (65, 70, 5), mouse (65, 70, 5)});
        check ("the wheel scrolls the pane under the pointer, not the pane in use",
               at_top && r.wait (() => r.row_of (1, "f06.txt") == 3, 2) && r.chosen (0, "Sub"),
               r.vt.all ());
        r.type ({mouse (64, 70, 5)});
        check ("…and back up by as many rows", r.wait (() => r.row_of (1, "f03.txt") == 3, 2), r.vt.all ());
        r.type ({mouse (65, 70, 5)});
        r.wait (() => r.row_of (1, "f06.txt") == 3, 2);
        r.type (click (70, r.row_of (1, "f08.txt")));
        check ("a click picks a row, in the pane it's in (which is now the one in use)",
               r.chosen (1, "f08.txt") && r.vt.look_at (50, 0) == look ("accent"), r.vt.all ());
        var sub = r.row_of (0, "Sub");
        r.type (click (10, sub));
        r.send (mouse (0, 10, sub));
        r.send (mouse (0, 10, sub, false));
        check ("a double click opens a folder", r.shows ("inner.txt") && r.pane (0, 0).contains ("~/A/Sub"), r.vt.all ());
        r.type ({mouse (0, 10, 3), mouse (0, 10, 3, false), mouse (0, 10, 3), mouse (0, 10, 3, false), mouse (0, 10, 3), mouse (0, 10, 3, false)});
        r.wait (() => record ("viewer") != "", 1);
        r.settle (300);
        check ("a third click doesn't open it again", record ("viewer") == home + "/A/Sub/inner.txt\n", show (record ("viewer")));
        r.close ();
    }

    void marking () {
        fresh_world ();
        var r = start ();
        r.type ({DOWN, INSERT});
        var one = r.wait (() => r.status_line () == "1 marked");
        check ("Insert marks the chosen row and moves down; the status line says how many are marked, quietly",
               one && r.chosen (0, "beta.txt") && r.look_of (0, "alpha.txt") == look ("fg", "accent_bg")
               && r.vt.look_at (1, r.vt.h - 2) == look ("muted"), r.vt.all ());
        r.type ({with (DOWN, 2), with (DOWN, 2)});
        var three = r.wait (() => r.status_line () == "3 marked");
        check ("Shift + Down marks while it moves: 3 marked, the chosen row below them",
               three && r.chosen (0, "delta.md") && r.look_of (0, "blob.qqq") == look ("fg", "accent_bg")
               && r.look_of (0, "delta.md") == look ("bright", "selection", true), r.vt.all ());
        r.type ({HOME, DOWN, with (DOWN, 2), with (DOWN, 2)});
        check ("…and Shift + Down from a marked row unmarks as it moves",
               r.wait (() => r.status_line () == "1 marked") && r.look_of (0, "alpha.txt") == look ("fg")
               && r.chosen (0, "blob.qqq") && r.look_of (0, "blob.qqq") == look ("bright", "accent_bg", true), r.vt.all ());
        r.type ({ESC});
        var cleared = r.wait (() => r.status_line () == "" && !r.ended);
        check ("Esc clears the marks first (Files stays)", cleared && r.look_of (0, "alpha.txt") == look ("fg"), r.vt.all ());
        r.type ({ctrl ('a')});
        check ("Ctrl + A marks every row", r.wait (() => r.status_line () == "6 marked"), r.status_line ());
        r.type ({ESC});
        var y = r.row_of (0, "gamma.txt");
        r.type (click (10, y, 16));
        check ("Ctrl + click marks a row", r.wait (() => r.status_line () == "1 marked") && r.chosen (0, "gamma.txt"),
               r.status_line ());
        r.type (click (10, r.row_of (0, "alpha.txt"), 4));
        check ("Shift + click marks the rows from the chosen one to it",
               r.wait (() => r.status_line () == "5 marked") && r.look_of (0, "beta.txt") == look ("fg", "accent_bg"),
               r.status_line () + " " + r.vt.all ());
        r.close ();
    }

    /* The Empty state of a find: in the left pane's middle, muted. */
    bool no_matches (Run r) {
        int x, y;
        return r.vt.find ("No matches", out x, out y) && y > 5 && x > 10 && r.vt.look_at (x, y) == look ("muted");
    }

    void finding () {
        fresh_world ();
        var r = start ();
        r.type ({"t", "a"});
        var found = r.wait (() => r.pane (0, 1).contains ("ta") && r.pane (0, 1).contains ("2 found"));
        check ("typing finds in the pane: what's typed in its search field, with the count, and the rows found under it",
               found && r.pane (0, 2).contains ("\u251c") && r.row_of (0, "beta.txt") > 2 && r.row_of (0, "delta.md") > 2
               && r.row_of (0, "alpha.txt") < 0 && r.vt.look_at (2, 1) == look ("teal"), r.vt.all ());
        r.type ({BACKSPACE});
        var one_left = r.wait (() => r.pane (0, 1).contains ("t") && !r.pane (0, 1).contains ("ta"));
        r.type ({BACKSPACE, BACKSPACE, BACKSPACE});   // held, by its speed: that clears the field and goes no further
        check ("Backspace takes back what's typed", one_left && r.wait (() => r.pane (0, 1).contains ("Search\u2026")), r.vt.all ());
        check ("Backspace held to clear the search doesn't go up a folder", !r.wait (() => r.row_of (0, "A") > 0, 0.4), r.vt.all ());
        r.type ({"t"});
        r.wait (() => r.pane (0, 1).contains ("found"));
        Thread.usleep (250000);   // another press
        r.type ({BACKSPACE});
        r.wait (() => r.pane (0, 1).contains ("Search\u2026"));
        var cleared = get_monotonic_time ();
        var first = (int64) (Tui.repeat_delay () + 40) * 1000;   // past a held key's own speed, within its first wait
        while (get_monotonic_time () - cleared < first)
            Thread.usleep (2000);
        r.type ({BACKSPACE, BACKSPACE});   // a held key's first repeat, and the next
        check ("…nor when it's one letter, and the first repeat takes its time", !r.wait (() => !r.pane (0, 0).contains (" ~/A "), 0.4), r.vt.all ());
        r.type ({BACKSPACE});
        var up = r.wait (() => r.pane (0, 0).contains (" ~ ") && r.row_of (0, "A") > 0);
        check ("…and Backspace with nothing typed goes up a folder, the one it came from chosen", up && r.chosen (0, "A"),
               r.vt.all ());
        r.type ({ENTER, "s", "u", "b"});
        r.wait (() => r.pane (0, 1).contains ("1 found"));
        r.type ({ENTER});
        check ("Enter opens the chosen match", r.shows ("inner.txt") && r.pane (0, 0).contains ("~/A/Sub"), r.vt.all ());
        r.type ({BACKSPACE, "z", "z", "z"});
        check ("nothing found says so: the count, and No matches in the middle, muted",
               r.wait (() => r.pane (0, 1).contains ("none found")) && no_matches (r), r.vt.all ());
        r.type ({ctrl ('f'), "t", "a"});
        check ("Ctrl + F takes what's typed, so typing starts over", r.wait (() => r.pane (0, 1).contains ("  ta ")
               && r.pane (0, 1).contains ("2 found")), r.vt.all ());
        r.type ({LEFT, "e"});
        check ("Left moves in what's typed", r.wait (() => r.pane (0, 1).contains ("  tea ")), r.vt.all ());
        r.type ({ESC});
        check ("Esc clears the find, and the rows are all back",
               r.wait (() => r.row_of (0, "alpha.txt") == 4 && r.pane (0, 1).contains ("Search\u2026")) && !r.ended,
               r.vt.all ());
        r.close ();
    }

    void hidden_and_history () {
        fresh_world ();
        var r = start ();
        r.type ({ctrl ('h')});
        var shown = r.wait (() => r.row_of (0, ".secret") > 0);
        check ("Ctrl + H shows the hidden files, and the status line says how to hide them",
               shown && r.status_line ().has_prefix ("Hidden files shown. Ctrl + H hides them."), r.vt.all ());
        check ("…and it's remembered", (read_file (tmp + "/state/rice/files") ?? "").contains ("hidden=yes"),
               read_file (tmp + "/state/rice/files") ?? "(none)");
        r.type ({ctrl ('h')});
        check ("Ctrl + H again hides them", r.wait (() => r.row_of (0, ".secret") < 0), r.vt.all ());
        r.close ();

        r = start ({home + "/OnlyHidden", home + "/B"});
        check ("a folder with only hidden files says so, and how to show them",
               r.shows ("Only hidden files here.") && r.shows ("Ctrl + H shows them."), r.vt.all ());
        r.close ();

        r = start ();
        r.type ({ENTER});
        var inside = r.shows ("inner.txt");
        r.type ({with (UP, 3)});
        var up = r.wait (() => r.pane (0, 0).contains (" ~/A ")) && r.chosen (0, "Sub");
        check ("Enter opens a folder; Alt + Up goes up, the folder it came from chosen", inside && up, r.vt.all ());
        r.type ({with (LEFT, 3)});
        var back = r.wait (() => r.pane (0, 0).contains ("~/A/Sub"));
        r.type ({with (RIGHT, 3)});
        var fwd = r.wait (() => r.pane (0, 0).contains (" ~/A "));
        check ("Alt + Left goes back, Alt + Right forward", back && fwd, r.vt.all ());
        r.type ({with (HOME, 3)});
        check ("Alt + Home goes home", r.wait (() => r.pane (0, 0).contains (" ~ ")), r.vt.all ());
        r.type ({TAB, with (LEFT, 3)});
        check ("…history is each pane's own: the other pane has none to go back to",
               r.wait (() => r.pane (1, 0).contains (" ~/B ")) && r.pane (0, 0).contains (" ~ "), r.vt.all ());
        r.close ();
    }

    void copy_move () {
        // a file that turns up as a copy ends: above the chosen row, which moves down with its file
        fresh_world ();
        var early = start ();
        early.type ({END});
        write_file (home + "/A/aaa.txt", "early");
        early.type ({F5});
        check ("a copy leaves the chosen row on its file, whatever else turned up in the folder",
               early.wait (() => there (home + "/B/gamma.txt") && early.row_of (0, "aaa.txt") > 0) && early.chosen (0, "gamma.txt"),
               early.vt.all ());
        early.close ();

        fresh_world ();
        write_file (home + "/B/aa.txt", "first");   // the row chosen there, until something is made
        var r = start ();
        r.type ({DOWN, INSERT, INSERT, F5});
        var copied = r.wait (() => read_file (home + "/B/alpha.txt") == "alpha" && read_file (home + "/B/beta.txt") == "beta!");
        var said = r.wait (() => r.status_line ().has_prefix ("Copied 2 files to B."));
        int ux, uy;
        r.vt.find ("Undo", out ux, out uy);
        check ("F5 copies the marked files to the other pane's folder, byte for byte; the status line says so, with Undo",
               copied && said && r.status_line ().has_suffix ("Undo Ctrl + Z") && uy == r.vt.h - 2
               && r.vt.look_at (ux, uy) == look ("subtle") && read_file (home + "/A/alpha.txt") == "alpha", r.vt.all ());
        r.type ({UP, DOWN});
        check ("…and Undo stays there while you look around, until the next change",
               !r.wait (() => !r.status_line ().has_suffix ("Undo Ctrl + Z"), 0.5), r.status_line ());
        check ("…the other pane shows them, and nothing stays marked here",
               r.row_of (1, "alpha.txt") > 0 && r.row_of (1, "beta.txt") > 0 && r.look_of (0, "alpha.txt") == look ("fg"),
               r.vt.all ());
        r.type ({TAB});
        check ("…and what it made is chosen there, once that pane is in use", r.chosen (1, "alpha.txt"), r.vt.all ());
        r.type ({TAB});
        r.type ({ctrl ('z')});
        check ("Ctrl + Z undoes the copy: the copies go to the Trash",
               r.wait (() => !there (home + "/B/alpha.txt") && !there (home + "/B/beta.txt"))
               && names (tmp + "/data/Trash/files") == "alpha.txt|beta.txt", names (home + "/B"));
        r.wait (() => !r.key_bar ().contains ("Stop Esc"));   // the undo ended: Ctrl + Y has it to do again
        r.type ({ctrl ('y')});
        check ("Ctrl + Y does it again", r.wait (() => read_file (home + "/B/alpha.txt") == "alpha"), names (home + "/B"));
        r.type ({END, F6});
        var moved = r.wait (() => read_file (home + "/B/gamma.txt") == "gamma" && !there (home + "/A/gamma.txt"));
        check ("F6 moves the chosen file (nothing marked) to the other pane",
               moved && r.wait (() => r.status_line ().has_prefix ("Moved gamma.txt to B.")), r.vt.all ());
        r.type ({TAB});
        check ("…and what it moved is the chosen row there", r.chosen (1, "gamma.txt"), r.vt.all ());
        r.type ({ctrl ('x'), ctrl ('v')});
        var already = r.wait (() => r.status_line ().has_prefix ("gamma.txt is in B already."));
        check ("a job that did nothing offers no Undo (it would undo the one before it)",
               already && r.status_line () == "gamma.txt is in B already.", r.status_line ());
        r.type ({ctrl ('z')});
        check ("Undo moves it back", r.wait (() => read_file (home + "/A/gamma.txt") == "gamma" && !there (home + "/B/gamma.txt")),
               names (home + "/A"));
        r.close ();
    }

    void clipboard () {
        fresh_world ();
        var r = start ();
        r.type ({DOWN, INSERT, INSERT, ctrl ('c')});
        var said = r.wait (() => r.status_line () == "Copied 2 files. Ctrl + V pastes them.");
        r.type ({TAB, ctrl ('v')});
        var pasted = r.wait (() => read_file (home + "/B/alpha.txt") == "alpha" && read_file (home + "/B/beta.txt") == "beta!");
        check ("Ctrl + C copies the marked files, Ctrl + V pastes them in the pane in use (no Wayland: Files' own list)",
               said && pasted && r.wait (() => r.status_line ().has_prefix ("Copied 2 files to B.")), r.vt.all ());
        r.type ({TAB, ESC, HOME, ctrl ('x')});
        var cut_said = r.wait (() => r.status_line () == "Cut Sub. Ctrl + V moves it.");
        r.type ({TAB, ctrl ('v')});
        check ("Ctrl + X cuts, and Ctrl + V moves what was cut",
               cut_said && r.wait (() => read_file (home + "/B/Sub/inner.txt") == "inner" && !there (home + "/A/Sub")),
               r.vt.all ());
        r.wait (() => r.status_line ().has_prefix ("Moved Sub to B."));   // the move's done, not only on disk
        r.type ({ctrl ('v')});
        check ("…once: a second Ctrl + V has nothing to move", r.wait (() => r.status_line ().has_prefix ("Nothing to paste")),
               r.status_line ());
        r.close ();

        // a second Ctrl + V while the first is still moving them (each item waits 250 ms)
        fresh_world ();
        r = start ({}, {"RICE_TEST_PACE=250"});
        r.type ({ctrl ('a'), ctrl ('x')});
        var cut_all = r.wait (() => r.status_line ().has_prefix ("Cut ") && r.status_line ().has_suffix (" Ctrl + V moves them."));
        r.type ({TAB, ctrl ('v')});
        var under_way = r.wait (() => r.status_line ().has_prefix ("Moving "), 3);
        r.type ({ctrl ('v')});
        check ("…a second Ctrl + V while they're still moving says so, and moves nothing",
               cut_all && under_way && r.wait (() => r.status_line () == "Already moving them.", 1.5), r.status_line ());
        var all_moved = r.wait (() => r.status_line ().has_prefix ("Moved "), 6);
        check ("…and the first move ends as it would have: each file moved once, nothing refused",
               all_moved && !r.status_line ().contains ("Couldn't") && read_file (home + "/B/alpha.txt") == "alpha"
               && read_file (home + "/B/Sub/inner.txt") == "inner" && !there (home + "/A/alpha.txt") && !there (home + "/A/Sub"),
               r.status_line () + " " + names (home + "/B"));
        r.close ();

        // with Wayland: the desktop's clipboard
        fresh_world ();
        r = start ({}, {"WAYLAND_DISPLAY=wayland-checks"});
        r.type ({DOWN, ctrl ('c')});
        var on_desktop = r.wait (() => record ("wl-copy").contains ("file://" + home + "/A/alpha.txt"));
        check ("on Wayland, Ctrl + C puts them on the desktop's clipboard too (wl-copy, as text/uri-list)",
               on_desktop && record ("wl-copy").has_prefix ("--type text/uri-list\n"), show (record ("wl-copy")));
        r.wait (() => false, 0.35);   // for 0.3 s after a Ctrl + C, that's what's pasted, whatever the clipboard says
        write_file (tmp + "/clip/types", "x-special/gnome-copied-files\ntext/uri-list\n");
        write_file (home + "/elsewhere/from-desktop.txt", "desktop");
        write_file (tmp + "/clip/gnome", "cut\nfile://" + home + "/elsewhere/from-desktop.txt");
        r.type ({TAB, ctrl ('v')});
        check ("…and Ctrl + V takes files another app cut (GNOME's list): moved here",
               r.wait (() => read_file (home + "/B/from-desktop.txt") == "desktop" && !there (home + "/elsewhere/from-desktop.txt")),
               record ("wl-paste") + " " + r.vt.all ());
        r.close ();
    }

    void trash () {
        fresh_world ();
        var r = start ();
        r.type ({DOWN, DELETE});
        var gone = r.wait (() => !there (home + "/A/alpha.txt") && there (tmp + "/data/Trash/files/alpha.txt"));
        check ("Delete moves the chosen file to the Trash (the checks' own), with Undo on the status line",
               gone && r.wait (() => r.status_line () == "Moved alpha.txt to the Trash.  Undo Ctrl + Z")
               && r.chosen (0, "beta.txt"), r.vt.all ());
        r.type ({ctrl ('z')});
        var back = r.wait (() => read_file (home + "/A/alpha.txt") == "alpha" && !there (tmp + "/data/Trash/files/alpha.txt"));
        check ("Ctrl + Z puts it back", back && r.wait (() => r.status_line () == "Put alpha.txt back from the Trash."),
               r.status_line ());
        r.type ({ctrl ('y')});
        check ("Ctrl + Y moves it to the Trash again", r.wait (() => !there (home + "/A/alpha.txt")), r.status_line ());
        r.wait (() => r.status_line ().has_prefix ("Moved alpha.txt to the Trash."));   // the job's done: Undo has it
        r.type ({ctrl ('z')});
        r.wait (() => r.status_line () == "Put alpha.txt back from the Trash.");
        r.type ({INSERT, INSERT, DELETE});
        r.wait (() => !there (home + "/A/beta.txt") && !there (home + "/A/blob.qqq"));
        int ux = 0, uy = 0;
        var undo = r.wait (() => r.status_line ().has_suffix ("Undo Ctrl + Z"));
        r.vt.find ("Undo", out ux, out uy);
        r.type (click (ux, uy));
        check ("a click on Undo does the same as Ctrl + Z",
               undo && r.wait (() => there (home + "/A/beta.txt") && there (home + "/A/blob.qqq")), r.vt.all ());
        r.close ();

        // the Trash pane
        fresh_world ();
        r = start ();
        while (get_real_time () % 1000000 > 400000)   // both in the same second: the Trash shows the newest first
            Thread.usleep (5000);
        r.type ({DOWN, INSERT, INSERT, DELETE});
        r.wait (() => names (tmp + "/data/Trash/files") == "alpha.txt|beta.txt");
        r.type ({TAB, ctrl ('l'), "t", "r", "a", "s", "h", ENTER});
        var in_trash = r.wait (() => r.pane (1, 0).contains (" Trash ") && r.row_of (1, "alpha.txt") > 0);
        check ("the Trash opens in a pane (go to, Trash): what's in it, each with where it was",
               in_trash && r.pane (1, r.row_of (1, "alpha.txt")).contains ("~/A \u00b7 "), r.vt.all ());
        r.type ({DELETE});
        var pill = r.wait (() => r.status_line () == "Delete alpha.txt forever? Press Delete again");
        check ("Delete in the Trash asks first: the Confirm pill on the status line, red",
               pill && r.vt.look_at (0, r.vt.h - 2) == look ("crust", "red_dark", true) && there (tmp + "/data/Trash/files/alpha.txt"),
               show (r.vt.look_at (0, r.vt.h - 2)) + " " + r.status_line ());
        r.type ({DOWN});
        check ("…any other key puts it away, and nothing is deleted; the Undo it hid is back",
               r.wait (() => r.status_line () == "Moved 2 files to the Trash.  Undo Ctrl + Z") && there (tmp + "/data/Trash/files/alpha.txt") && r.chosen (1, "beta.txt"),
               r.status_line ());
        r.type ({UP, DELETE});
        r.wait (() => r.status_line ().has_prefix ("Delete alpha.txt forever"));
        Thread.usleep (400000);   // past a held key's repeat (rice.toml's repeat_delay here: 200 ms)
        r.type ({DELETE});
        var deleted = r.wait (() => !there (tmp + "/data/Trash/files/alpha.txt") && !there (tmp + "/data/Trash/info/alpha.txt.trashinfo"));
        check ("…and Delete again deletes it forever (its .trashinfo too)",
               deleted && r.wait (() => r.status_line () == "Deleted alpha.txt forever.") && there (tmp + "/data/Trash/files/beta.txt"),
               r.status_line ());
        r.type ({F6});
        var out_of = r.wait (() => read_file (home + "/A/beta.txt") == "beta!" && !there (tmp + "/data/Trash/files/beta.txt")
                                   && !there (tmp + "/data/Trash/info/beta.txt.trashinfo"));
        check ("F6 out of the Trash moves it to the other pane, its .trashinfo gone with it",
               out_of && r.wait (() => r.status_line ().has_prefix ("Moved beta.txt to A.")), r.status_line ());
        r.type ({ctrl ('z')});
        check ("…and Undo puts it back in the Trash, as it was",
               r.wait (() => there (tmp + "/data/Trash/files/beta.txt") && there (tmp + "/data/Trash/info/beta.txt.trashinfo")
                             && !there (home + "/A/beta.txt"))
               && r.wait (() => r.row_of (1, "beta.txt") > 0), r.vt.all ());
        r.type ({F2});
        check ("F2 in the Trash says to move it out first",
               r.wait (() => r.status_line () == "Move it out of the Trash first, then rename it."), r.status_line ());
        r.type ({TAB, F5});
        check ("F5 into the Trash says copies can't go there (F6 moves them)",
               r.wait (() => r.status_line () == "Copies can't go in the Trash. F6 moves them there."), r.status_line ());
        r.type ({ctrl ('c'), TAB, ctrl ('v')});
        check ("…and Ctrl + V of copies there says how to move them in",
               r.wait (() => r.status_line () == "Copies can't go in the Trash. Cut them with Ctrl + X, then paste."), r.status_line ());
        r.type ({ESC, ESC, ESC});
        r.wait_end ();
        r.finish ();

        // two files that had one name
        fresh_world ();
        write_file (home + "/B/alpha.txt", "B's");
        r = start ({home + "/A/alpha.txt", home + "/B/alpha.txt"});
        r.type ({DELETE});
        r.wait (() => there (tmp + "/data/Trash/files/alpha.txt"));
        r.type ({TAB, DELETE});
        r.wait (() => there (tmp + "/data/Trash/files/alpha.2.txt"));
        r.type ({ESC});
        r.close ();
        r = start ({"trash:///", home + "/B"});
        r.shows ("alpha.txt");
        var first_from = r.pane (0, 3).contains ("~/A ") ? "A" : "B";
        r.type ({INSERT});
        r.wait (() => r.status_line () == "1 marked");
        check ("in the Trash, marking one of two files that had one name marks only that one",
               r.vt.look_at (5, 3) == look ("fg", "accent_bg") && r.vt.look_at (5, 4) == look ("bright", "selection", true),
               r.vt.all ());
        r.type ({DELETE});
        var asks = r.wait (() => r.status_line ().has_prefix ("Delete alpha.txt forever?"));
        Thread.usleep (400000);   // past a held key's repeat
        r.type ({DELETE});
        r.wait (() => r.status_line ().has_prefix ("Deleted "));
        var left = read_file (tmp + "/data/Trash/files/alpha.txt") ?? read_file (tmp + "/data/Trash/files/alpha.2.txt") ?? "(none)";
        check ("…and deletes only that one forever: the other is still there",
               asks && r.status_line () == "Deleted alpha.txt forever." && left == (first_from == "A" ? "B's" : "alpha"),
               r.status_line () + " " + left);
        r.close ();

        fresh_world ();
        write_file (home + "/B/alpha.txt", "B's");
        r = start ();
        r.type ({DOWN, DELETE, TAB, DELETE});
        r.wait (() => there (tmp + "/data/Trash/files/alpha.2.txt"));
        r.close ();
        r = start ({"trash:///", home + "/B"});
        r.shows ("alpha.txt");
        r.type ({DOWN});
        write_file (tmp + "/data/Trash/files/zeta.txt", "z");
        write_file (tmp + "/data/Trash/info/zeta.txt.trashinfo", "[Trash Info]\nPath=/x/zeta.txt\nDeletionDate=2020-01-01T10:00:00\n");
        check ("…and the second of them stays the chosen one when the Trash changes",
               r.wait (() => r.row_of (0, "zeta.txt") > 0) && r.vt.look_at (5, 4) == look ("bright", "selection", true), r.vt.all ());
        r.close ();

        fresh_world ();
        write_file (tmp + "/data/Trash/files/last.txt", "x");
        write_file (tmp + "/data/Trash/info/last.txt.trashinfo", "[Trash Info]\nPath=/x/last.txt\nDeletionDate=2020-01-01T10:00:00\n");
        r = start ({"trash:///", home + "/B"});
        r.type ({END, DELETE});
        Thread.usleep (400000);
        r.type ({DELETE});
        check ("the Trash emptied says so", r.shows ("The Trash is empty."), r.vt.all ());
        r.close ();
    }

    void naming () {
        fresh_world ();
        var r = start ();
        r.type ({DOWN, F2});
        var y = r.row_of (0, "alpha.txt");
        var field = r.wait (() => r.vt.cursor_on && r.vt.cy == y);
        check ("F2 renames in the row: a field on the row, the cursor in it, the name's stem selected",
               field && r.vt.look_at (5, y) == look ("bright", "accent_bg") && r.vt.look_at (9, y) == look ("bright", "accent_bg")
               && r.vt.look_at (10, y) == look ("bright", "field") && r.vt.cx == 10,
               show (r.vt.look_at (5, y)) + " " + show (r.vt.look_at (11, y)) + " " + r.vt.all ());
        r.type ({"o", "m", "e", "g", "a", ENTER});
        check ("typing replaces the stem; Enter renames, its ending kept, the status line with Undo",
               r.wait (() => read_file (home + "/A/omega.txt") == "alpha" && !there (home + "/A/alpha.txt"))
               && r.wait (() => r.status_line () == "Renamed alpha.txt to omega.txt.  Undo Ctrl + Z") && r.chosen (0, "omega.txt"),
               r.status_line () + " " + names (home + "/A"));
        r.type ({F2, ESC});
        check ("Esc leaves the name as it was", r.wait (() => r.vt.cy == 1) && names (home + "/A").contains ("omega.txt")
               && !r.ended, r.vt.all ());
        r.type ({F2, HOME, DELETE, DELETE, ENTER});
        check ("Delete in the field deletes forward, not the file",
               r.wait (() => there (home + "/A/ega.txt") && !there (home + "/A/omega.txt"))
               && !there (tmp + "/data/Trash/files/omega.txt"), names (home + "/A"));
        r.type ({F2, ctrl ('a'), "b", "a", "d", "/", "n", "a", "m", "e", ENTER});
        check ("a name with / is refused in words, nothing renamed",
               r.wait (() => r.status_line ().contains ("/")) && r.vt.look_at (1, r.vt.h - 2) == look ("red") && there (home + "/A/ega.txt"),
               r.status_line ());
        r.wait (() => r.vt.cy == 1);
        r.type ({HOME, DOWN, F2});   // a name being typed, and its folder goes
        r.wait (() => r.vt.cursor_on && r.vt.cy > 2);
        FileUtils.rename (home + "/A", home + "/Elsewhere");
        var away = r.wait (() => r.status_line () == "~/A isn't there any more.", 4);
        r.type ({"z"});
        check ("the field of a rename goes with its folder: what's typed next finds, as ever",
               away && r.wait (() => r.vt.cy == 1 && r.pane (0, 1).contains ("z")), r.vt.all ());
        FileUtils.rename (home + "/Elsewhere", home + "/A");
        write_file (tmp + "/clip/text", "from the clipboard");
        r.close ();
        r = start ({}, {"WAYLAND_DISPLAY=wayland-checks"});
        r.type ({DOWN, F2, ctrl ('a'), ctrl ('v'), ENTER});
        check ("Ctrl + V in a field pastes the desktop clipboard's text (wl-paste --type text)",
               r.wait (() => there (home + "/A/from the clipboard")) && record ("wl-paste").contains ("--no-newline --type text"),
               names (home + "/A") + " " + record ("wl-paste"));
        // the clipboard answers late: only the field that asked gets it
        write_file (tmp + "/clip/slow", "");
        write_file (tmp + "/clip/text", "pasted late");
        r.type ({F7, ctrl ('v')});
        r.type ({ESC});
        r.wait (() => !r.pane (0, 3).contains ("New folder"), 0.15);   // Esc and the next key in one go would be Alt + it
        r.type ({F7, "x"});
        r.wait (() => false, 0.6);
        check ("a paste that comes late goes into the field it was asked in, or nowhere", r.pane (0, 3).contains ("x")
               && !r.vt.all ().contains ("pasted late"), r.vt.all ());
        r.type ({ESC});
        write_file (tmp + "/clip/text", home + "/Documents");
        r.type ({ctrl ('l'), ctrl ('v'), ENTER});
        check ("…and Enter in go to waits for it", r.wait (() => r.pane (0, 0).contains ("~/Documents"), 2), r.vt.all ());
        FileUtils.unlink (tmp + "/clip/slow");
        r.type ({ctrl ('l'), "~", "/", "A", ENTER});
        r.wait (() => r.pane (0, 0).contains ("~/A"));
        r.type ({F7});
        var placeholder = r.wait (() => r.pane (0, 3).contains ("New folder"));
        check ("F7 makes a folder: a row at the top with a field, \"New folder\" its placeholder (muted)",
               placeholder && r.look_of (0, "New folder") == look ("muted", "field") && r.marks_shown (0) == 1, r.vt.all ());
        r.type ({ENTER});
        var made = r.wait (() => FileUtils.test (home + "/A/New folder", FileTest.IS_DIR));
        r.type ({F7, ENTER});
        var second = r.wait (() => FileUtils.test (home + "/A/New folder 2", FileTest.IS_DIR));
        check ("Enter with no name makes \"New folder\", then \"New folder 2\"", made && second,
               names (home + "/A"));
        r.type ({F7, "P", "l", "a", "n", "s", ENTER});
        check ("a name typed makes that folder, chosen, with Undo",
               r.wait (() => FileUtils.test (home + "/A/Plans", FileTest.IS_DIR)) && r.chosen (0, "Plans")
               && r.wait (() => r.status_line () == "Made the folder Plans.  Undo Ctrl + Z"), r.status_line ());
        r.close ();
    }

    void going () {
        fresh_world ();
        var r = start ();
        r.type ({ctrl ('l')});
        var menu = r.wait (() => r.vt.all ().contains ("A place, or a path"));
        int x, y;
        r.vt.find ("A place", out x, out y);
        var top = y - 1;
        string[] want = {"Home", "Documents", "Downloads", "Pictures", "File system", "Trash", "DRIVES",
                         "Drives need the udisks2 package."};
        var order = true;
        for (var i = 0; i < want.length; i++)
            order = order && r.vt.row (top + 3 + i).contains (want[i]);
        int bx = 0;
        while (bx < r.vt.w && r.vt.cells[top * r.vt.w + bx] != "\u256d")
            bx++;
        check ("Ctrl + L opens go to: a Menu (border_hi) with a search field, then home, your folders, the file system, the Trash",
               menu && order && r.vt.look_at (bx, top) == look ("border_hi", "base"), r.vt.all ());
        int nx, ny;
        r.vt.find ("Drives need", out nx, out ny);
        check ("…and without udisks2, a muted line says drives need it", ny > 0 && r.vt.look_at (nx, ny) == look ("muted", "base"),
               r.vt.all ());
        r.type ({"d", "o", "w"});
        check ("typing filters the places", r.wait (() => r.vt.all ().contains ("1 found") && !r.vt.all ().contains ("Documents")),
               r.vt.all ());
        r.type ({ENTER});
        check ("Enter goes there, and go to closes",
               r.wait (() => r.pane (0, 0).contains ("~/Downloads")) && !r.vt.all ().contains ("A place"), r.vt.all ());
        r.type ({ctrl ('l'), "~", "/", "D", "o", "c"});
        var path_rows = r.wait (() => r.vt.all ().contains ("1 folder"));
        r.type ({TAB});
        var completed = r.wait (() => r.vt.all ().contains ("~/Documents/"));
        r.type ({"L", TAB});
        check ("a path (from / or ~): its folders listed, Tab completes the folder's name",
               path_rows && completed && r.wait (() => r.vt.all ().contains ("~/Documents/Letters/")), r.vt.all ());
        r.type ({ENTER});
        check ("…and Enter goes there", r.wait (() => r.pane (0, 0).contains ("~/Documents/Letters")), r.vt.all ());
        r.type ({ctrl ('l'), "/", "n", "o", "w", "h", "e", "r", "e", ENTER});
        check ("a path that isn't there is said in red, and go to stays open",
               r.wait (() => r.status_line ().has_prefix ("/nowhere isn't there.")) && r.vt.look_at (1, r.vt.h - 2) == look ("red")
               && r.vt.all ().contains ("Nothing is called that."), r.status_line ());
        r.type ({ESC, ctrl ('l'), "/", "n", "x", with (LEFT, 2)});
        r.vt.find ("/nx", out x, out y);
        check ("Shift + Left selects in its field: what's selected on accent_bg, the rest as it was",
               y > 0 && r.vt.look_at (x + 2, y) == look ("bright", "accent_bg") && r.vt.look_at (x + 1, y) == look ("bright", "base"),
               show (r.vt.look_at (x + 2, y)) + " " + show (r.vt.look_at (x + 1, y)));
        r.type ({ESC});
        check ("Esc closes go to, and Files stays", r.wait (() => !r.vt.all ().contains ("A place")) && !r.ended, r.vt.all ());
        r.close ();

        // more folders than go to has room for
        for (var i = 0; i < 30; i++)
            DirUtils.create_with_parents (home + "/Many/d%02d".printf (i), 0755);
        r = start ();
        r.type ({ctrl ('l'), "~", "/", "M", "a", "n", "y", "/"});
        r.wait (() => r.vt.all ().contains ("30 folders"));
        r.vt.find ("d00", out x, out y);
        var wheel_down = mouse (65, x, y + 1);
        r.type ({wheel_down, wheel_down});
        var scrolled = r.wait (() => r.vt.row (y).contains ("d06"), 2);
        r.type (click (x, y - 2));   // its search field
        check ("the wheel scrolls go to's list; a click on its search field chooses no folder",
               scrolled && r.vt.row (y).contains ("d06") && !r.vt.all ().contains ("d05")
               && r.vt.look_at (x, y) == look ("fg", "base"), r.vt.all ());
        r.type ({DOWN});
        r.wait (() => r.vt.row (y).contains ("d00") && r.vt.look_at (x, y) == look ("bright", "selection", true), 2);
        r.type ({wheel_down});
        check ("…and with a folder chosen too: the chosen one stays in sight",
               r.wait (() => r.vt.row (y).contains ("d03"), 2) && r.vt.look_at (x, y) == look ("bright", "selection", true), r.vt.all ());
        r.type ({END, mouse (64, x, y)});
        int lx, ly;
        var up_too = r.wait (() => r.vt.all ().contains ("d26") && !r.vt.all ().contains ("d27"), 2);
        r.vt.find ("d26", out lx, out ly);
        check ("…up as well", up_too && r.vt.look_at (lx, ly) == look ("bright", "selection", true), r.vt.all ());
        r.close ();
    }

    // ── A udisks2 of the checks' own, on a bus of their own ──

    class Udisks : Object {
        public HashTable<string, HashTable<string, HashTable<string, Variant>>> objects =
            new HashTable<string, HashTable<string, HashTable<string, Variant>>> (str_hash, str_equal);
        public string calls = "";
        public GenericSet<string> held = new GenericSet<string> (str_hash, str_equal);   // drives whose mount or unmount doesn't end yet
        public bool busy = false;   // something is using the drive
        public DBusConnection conn;

        public void changed (string path, string iface, string key, Variant value) {
            objects[path][iface][key] = value;
            var props = new VariantBuilder (new VariantType ("a{sv}"));
            props.add ("{sv}", key, value);
            try {
                conn.emit_signal (null, path, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                  new Variant ("(sa{sv}as)", iface, props, new VariantBuilder (new VariantType ("as"))));
            } catch (GLib.Error e) {
            }
        }
    }

    [DBus (name = "org.freedesktop.DBus.ObjectManager")]
    class Manager : Object {
        public weak Udisks state;

        public HashTable<ObjectPath, HashTable<string, HashTable<string, Variant>>> get_managed_objects () throws GLib.Error {
            var out_t = new HashTable<ObjectPath, HashTable<string, HashTable<string, Variant>>> (str_hash, str_equal);
            foreach (var path in state.objects.get_keys ())
                out_t[new ObjectPath (path)] = state.objects[path];
            return out_t;
        }

        public signal void interfaces_added (ObjectPath object_path, HashTable<string, HashTable<string, Variant>> interfaces);
    }

    [DBus (name = "org.freedesktop.UDisks2.Error")]
    errordomain UdisksError {
        [DBus (name = "DeviceBusy")]
        DEVICE_BUSY
    }

    /* A filesystem that mounts on a folder of the checks' own. */
    [DBus (name = "org.freedesktop.UDisks2.Filesystem")]
    class Filesystem : Object {
        public weak Udisks state;
        public string path;

        public async string mount (HashTable<string, Variant> options) throws GLib.Error {
            state.calls += "Mount;";
            while (path in state.held) {
                Timeout.add (20, mount.callback);
                yield;
            }
            var where = tmp + "/media/" + state.objects[path]["org.freedesktop.UDisks2.Block"]["IdLabel"].get_string ();
            write_file (where + "/on-the-stick.txt", "stick");
            state.changed (path, "org.freedesktop.UDisks2.Filesystem", "MountPoints", mount_points (where));
            return where;
        }

        public async void unmount (HashTable<string, Variant> options) throws GLib.Error {
            state.calls += "Unmount;";
            while (path in state.held) {
                Timeout.add (20, unmount.callback);
                yield;
            }
            if (state.busy)
                throw new UdisksError.DEVICE_BUSY ("Error unmounting: target is busy");
            state.changed (path, "org.freedesktop.UDisks2.Filesystem", "MountPoints", mount_points (null));
        }
    }

    [DBus (name = "org.freedesktop.UDisks2.Drive")]
    class Drive : Object {
        public weak Udisks state;

        public void power_off (HashTable<string, Variant> options) throws GLib.Error {
            state.calls += "PowerOff;";
        }
    }

    Variant mount_points (string? where) {
        var b = new VariantBuilder (new VariantType ("aay"));
        if (where != null)
            b.add_value (new Variant.bytestring (where));
        return b.end ();
    }

    /* A dbus-daemon of the checks' own (tests/bus.conf: nothing can be started on it). */
    string? own_bus (out Pid pid) {
        pid = 0;
        if (Environment.find_program_in_path ("dbus-daemon") == null)
            return null;
        int out_fd;
        try {
            Process.spawn_async_with_pipes (null, {"dbus-daemon", "--config-file=" + Path.build_filename (tree, "tests/bus.conf"),
                                                   "--nofork", "--print-address=1"},
                                            null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDERR_TO_DEV_NULL,
                                            null, out pid, null, out out_fd, null);
        } catch (SpawnError e) {
            return null;
        }
        try {
            var input = new DataInputStream (new UnixInputStream (out_fd, true));
            var line = input.read_line ();
            return line != null && line.strip () != "" ? line.strip () : null;
        } catch (GLib.Error e) {
            return null;
        }
    }

    void drives () throws GLib.Error {
        Pid bus_pid;
        var address = own_bus (out bus_pid);
        if (address == null) {
            stdout.printf ("# no dbus-daemon here: go to's drives aren't checked\n");
            return;
        }
        var flags = DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION;
        var service = new DBusConnection.for_address_sync (address, flags);
        var state = new Udisks ();
        state.conn = service;
        var manager = new Manager ();
        manager.state = state;
        service.register_object ("/org/freedesktop/UDisks2", manager);
        var drive_path = "/org/freedesktop/UDisks2/drives/SanDisk";
        var block_path = "/org/freedesktop/UDisks2/block_devices/sdb1";
        var d = new HashTable<string, Variant> (str_hash, str_equal);
        d["CanPowerOff"] = new Variant.boolean (true);
        d["Removable"] = new Variant.boolean (true);
        var d_ifaces = new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
        d_ifaces["org.freedesktop.UDisks2.Drive"] = d;
        state.objects[drive_path] = d_ifaces;
        var drive = new Drive ();
        drive.state = state;
        service.register_object (drive_path, drive);
        var b = new HashTable<string, Variant> (str_hash, str_equal);
        b["Device"] = new Variant.bytestring ("/dev/sdb1");
        b["PreferredDevice"] = new Variant.bytestring ("/dev/sdb1");
        b["IdLabel"] = new Variant.string ("SANDISK");
        b["Size"] = new Variant.uint64 (16000000000);
        b["HintSystem"] = new Variant.boolean (false);
        b["HintIgnore"] = new Variant.boolean (false);
        b["Drive"] = new Variant.object_path (drive_path);
        var f = new HashTable<string, Variant> (str_hash, str_equal);
        f["MountPoints"] = mount_points (null);
        var b_ifaces = new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
        b_ifaces["org.freedesktop.UDisks2.Block"] = b;
        b_ifaces["org.freedesktop.UDisks2.Filesystem"] = f;
        state.objects[block_path] = b_ifaces;
        var fs = new Filesystem ();
        fs.state = state;
        fs.path = block_path;
        service.register_object (block_path, fs);
        // a second one, mounted once it's asked for
        var drive2 = "/org/freedesktop/UDisks2/drives/Kingston";
        var block2 = "/org/freedesktop/UDisks2/block_devices/sdc1";
        service.register_object (drive2, drive);
        var fs2 = new Filesystem ();
        fs2.state = state;
        fs2.path = block2;
        service.register_object (block2, fs2);
        service.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                           new Variant ("(su)", "org.freedesktop.UDisks2", 0), null, DBusCallFlags.NONE, 2000);

        fresh_world ();
        var r = start ({}, {"DBUS_SYSTEM_BUS_ADDRESS=" + address});
        r.type ({ctrl ('l')});
        var listed = r.wait (() => r.vt.all ().contains ("SANDISK"), 4);
        check ("go to lists the drives udisks2 has (on the checks' own bus), under DRIVES",
               listed && r.vt.all ().contains ("DRIVES") && !r.vt.all ().contains ("udisks2 package"), r.vt.all ());
        r.type ({"s", "a", "n", ENTER});
        var opened = r.wait (() => r.row_of (0, "on-the-stick.txt") > 0, 4);
        check ("Enter on a drive mounts it (udisks2's Mount), then goes there",
               opened && state.calls == "Mount;" && r.pane (0, 0).contains ("media/SANDISK"), state.calls + " " + r.vt.all ());
        r.type ({ctrl ('l'), "s", "a", "n"});
        r.wait (() => r.vt.all ().contains ("1 found"));
        check ("Key bar in go to on a mounted drive: Unmount F9", r.bar_says ("Go Enter   Unmount F9   Close Esc"),
               r.key_bar ());
        r.type ({DELETE});
        r.wait (() => state.calls != "Mount;", 0.5);
        check ("Delete on a mounted drive leaves it alone", state.calls == "Mount;" && r.vt.all ().contains ("1 found"), state.calls);
        state.busy = true;
        r.type ({F9});
        var busy = r.wait (() => r.status_line () == "Couldn't unmount SANDISK: something is still using it. Close it, then try again.", 4);
        r.settle ();
        check ("F9 on a drive in use says so, in red, and doesn't power it off",
               busy && state.calls == "Mount;Unmount;" && r.vt.look_at (1, r.vt.h - 2) == look ("red")
               && !r.vt.all ().contains ("You can unplug"), state.calls + " " + r.status_line ());
        state.busy = false;
        r.type ({ENTER});   // a pane on the drive again
        r.wait (() => r.row_of (0, "on-the-stick.txt") > 0, 4);
        state.calls = "";
        r.type ({ctrl ('l'), "s", "a", "n"});
        r.bar_says ("Go Enter   Unmount F9   Close Esc");
        r.type ({F9});
        var unplug = r.wait (() => r.status_line () == "You can unplug SANDISK now.", 4);
        check ("F9 on a mounted drive unmounts it and powers it off; the pane on it goes home first",
               unplug && state.calls == "Unmount;PowerOff;" && r.pane (0, 0).contains (" ~ "),
               state.calls + " " + r.status_line () + " " + r.vt.all ());
        // a drive that takes its time (plugged in again: one that was powered off isn't listed)
        r.close ();
        r = start ({}, {"DBUS_SYSTEM_BUS_ADDRESS=" + address});
        state.held.add (block_path);
        state.calls = "";
        r.type ({ctrl ('l')});
        r.wait (() => r.vt.all ().contains ("SANDISK"), 4);
        r.type ({"s", "a", "n", ENTER});
        r.wait (() => state.calls == "Mount;", 2);
        r.type ({ctrl ('l'), "~", "/", "B", ENTER});
        r.wait (() => r.pane (0, 0).contains ("~/B"), 4);
        state.held.remove (block_path);
        var stayed = r.wait (() => r.status_line () == "SANDISK is open. Ctrl + L goes there.", 4);
        check ("a drive that opens late doesn't take you out of the folder you've gone to since", stayed && r.pane (0, 0).contains ("~/B"),
               r.status_line () + " " + r.vt.all ());
        state.calls = "";
        r.type ({ctrl ('l'), "s", "a", "n"});
        r.bar_says ("Go Enter   Unmount F9   Close Esc");
        state.held.add (block_path);
        r.type ({F9});
        var at_it = r.wait (() => r.status_line () == "Unmounting SANDISK…", 2);
        r.type ({F9});
        at_it = at_it && !r.wait (() => r.status_line () != "Unmounting SANDISK…", 0.3);
        state.held.remove (block_path);
        unplug = r.wait (() => r.status_line () == "You can unplug SANDISK now.", 4);
        r.wait (() => false, 0.2);
        check ("F9 pressed twice unmounts once, and says it's at it", at_it && unplug && state.calls == "Unmount;PowerOff;", state.calls + " " + r.status_line ());
        r.close ();

        // two at once: the end of one isn't the end of the other
        DirUtils.create_with_parents (tmp + "/media/KINGSTON", 0755);
        DirUtils.create_with_parents (tmp + "/media/SANDISK", 0755);
        f["MountPoints"] = mount_points (tmp + "/media/SANDISK");
        var kb = new HashTable<string, Variant> (str_hash, str_equal);
        b.foreach ((k, v) => { kb[k] = v; });
        kb["Device"] = new Variant.bytestring ("/dev/sdc1");
        kb["PreferredDevice"] = new Variant.bytestring ("/dev/sdc1");
        kb["IdLabel"] = new Variant.string ("KINGSTON");
        kb["Drive"] = new Variant.object_path (drive2);
        var kf = new HashTable<string, Variant> (str_hash, str_equal);
        kf["MountPoints"] = mount_points (tmp + "/media/KINGSTON");
        var k_ifaces = new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
        k_ifaces["org.freedesktop.UDisks2.Block"] = kb;
        k_ifaces["org.freedesktop.UDisks2.Filesystem"] = kf;
        state.objects[drive2] = d_ifaces;
        state.objects[block2] = k_ifaces;
        state.calls = "";
        state.held.add (block_path);
        state.held.add (block2);
        r = start ({}, {"DBUS_SYSTEM_BUS_ADDRESS=" + address});
        r.type ({ctrl ('l')});
        r.wait (() => r.vt.all ().contains ("KINGSTON") && r.vt.all ().contains ("SANDISK"), 4);
        r.type ({"s", "a", "n"});
        r.bar_says ("Go Enter   Unmount F9   Close Esc");
        r.type ({F9});
        r.wait (() => state.calls == "Unmount;", 3);
        r.type ({ESC});
        r.settle ();
        r.type ({ctrl ('l'), "k", "i", "n"});
        r.bar_says ("Go Enter   Unmount F9   Close Esc");
        r.type ({F9});
        r.wait (() => state.calls.has_prefix ("Unmount;Unmount;"), 3);
        state.held.remove (block_path);
        var first_done = r.wait (() => r.status_line () == "You can unplug SANDISK now.", 4);
        r.type ({F9});
        check ("F9 on two drives: when one is done, the other is still being unmounted, and once",
               first_done && r.wait (() => r.status_line () == "Unmounting KINGSTON…", 2)
               && !r.wait (() => state.calls.split ("Unmount;").length > 3, 0.4), state.calls + " " + r.status_line ());
        state.held.remove (block2);
        var both = r.wait (() => r.status_line () == "You can unplug KINGSTON now.", 5);   // and the stand-in is done with it
        check ("…and it says so when that one is done too", both, state.calls + " " + r.status_line ());
        r.close ();
        service.close_sync ();
        Posix.kill (bus_pid, Posix.Signal.TERM);
        Process.close_pid (bus_pid);
    }

    void opening () {
        fresh_world ();
        var r = start ();
        r.type ({DOWN, ENTER});
        var viewed = r.wait (() => record ("viewer") == home + "/A/alpha.txt\n", 4);
        check ("Enter opens a file in its default app (the checks' viewer, for text/plain), and Files stays",
               viewed && !r.ended && r.status_line () == "", record ("viewer") + " " + r.status_line ());
        r.type ({DOWN, DOWN, DOWN, ENTER});
        var ran = r.wait (() => record ("termapp").has_prefix (home + "/A/delta.md\n"), 4);
        var said = r.wait (() => "TERMAPP RUNS HERE" in r.vt.all () && !r.vt.alt, 3);
        var stty = record ("termapp-stty");
        var back = r.wait (() => {   // the alternate screen again, after what the app said, and the panes on it
            var at = r.raw.str.index_of ("TERMAPP RUNS HERE");
            return at >= 0 && r.raw.str.index_of ("\033[?1049h", at) > 0 && r.vt.alt && r.row_of (0, "delta.md") > 0;
        }, 4);
        check ("an app that runs in a terminal runs in this one (the terminal given back, as it was), then Files is back",
               ran && said && back && record ("termapp").contains ("tty") && " icanon" in stty && " echo" in stty
               && !r.ended, show (record ("termapp")) + " " + stty.substring (0, int.min (stty.length, 120)));
        // the theme changed while that app had the terminal
        write_file (tmp + "/records/termapp-waits", "");
        r.raw.truncate (0);
        r.type ({ENTER});
        r.wait (() => "TERMAPP RUNS HERE" in r.raw.str, 4);
        replace_theme (2);
        pal.reload ();
        r.settle (300);
        r.send ("\x03");
        r.wait (() => r.vt.alt && r.row_of (0, "delta.md") > 0, 4);
        check ("…in the colours of a theme changed meanwhile", r.wait (() => r.vt.look_at (0, 0) == look ("accent"), 2),
               show (r.vt.look_at (0, 0)) + " " + show (look ("accent")));
        replace_theme (1);
        pal.reload ();
        r.settle (300);
        // Ctrl + C while it runs: the terminal sends SIGINT to everything in front, Files too
        write_file (tmp + "/records/termapp-waits", "");
        r.raw.truncate (0);
        r.type ({ENTER});
        r.wait (() => "TERMAPP RUNS HERE" in r.raw.str, 4);
        r.settle (100);
        r.send ("\x03");
        var returned = r.wait (() => r.ended || (r.vt.alt && r.raw.str.contains ("\033[?1049h")), 4);
        r.settle ();
        check ("Ctrl + C in that app ends the app, not Files", returned && !r.ended && r.row_of (0, "delta.md") > 0,
               "%s, %d".printf (r.ended ? "Files ended" : "Files runs", r.exit_status ()));
        r.raw.truncate (0);
        r.type ({ENTER});
        var runs = r.wait (() => "TERMAPP RUNS HERE" in r.raw.str, 4);
        r.settle (100);
        r.send ("\x1c");
        returned = r.wait (() => r.ended || (r.vt.alt && r.raw.str.contains ("\033[?1049h")), 4);
        r.settle ();
        check ("…nor does Ctrl + \\", runs && returned && !r.ended && r.row_of (0, "delta.md") > 0,
               "%s, %s, %d".printf (runs ? "the app ran" : "the app didn't run", r.ended ? "Files ended" : "Files runs",
                                    r.exit_status ()));
        FileUtils.remove (tmp + "/records/termapp-waits");
        r.type ({UP, ENTER});
        check ("a file nothing opens: why, in red",
               r.wait (() => r.status_line ().has_prefix ("No app opens")) && r.vt.look_at (1, r.vt.h - 2) == look ("red"),
               r.status_line ());
        r.close ();
    }

    /* Long jobs: the meter, Esc, and the notification when Files isn't on screen. */
    void long_jobs () {
        fresh_world ();
        for (var i = 0; i < 8; i++)
            write_file (home + "/A/Many/file-%d.txt".printf (i), "many %d".printf (i));
        var r = start ({}, {"RICE_TEST_PACE=250"});
        r.type ({F5});
        var meter = r.wait (() => r.status_line ().has_prefix ("Copying ") && r.status_line ().contains (" of 8")
                                  && r.vt.row (r.vt.h - 2).contains ("\u2501"), 3);
        int mx, my;
        r.vt.find ("\u2501", out mx, out my);
        check ("a long job shows where it is on the status line, and a meter in the rest of it",
               meter && my == r.vt.h - 2 && r.status_line ().contains (" of 8"), r.status_line ());
        r.wait (() => r.status_line ().contains ("4 of 8"), 6);   // over a second: long enough to be notified
        r.type ({ESC});
        var stopped = r.wait (() => r.status_line ().has_prefix ("Stopped copying: "), 4);
        check ("Esc with nothing marked stops the job (Files stays), and says how far it got, with Undo",
               stopped && r.status_line ().has_suffix ("copied.  Undo Ctrl + Z") && !r.ended, r.status_line ());
        check ("…a job you stopped sends no notification", !r.wait (() => record ("notify-send") != "", 0.5), record ("notify-send"));
        for (var i = 8; i < 80; i++)   // 20 s: it's still at it when the short one has come and gone
            write_file (home + "/A/Many/file-%d.txt".printf (i), "many %d".printf (i));
        r.type ({F5});
        check ("the next job shows where it is, though the line had an Undo on it",
               r.wait (() => r.status_line ().has_prefix ("Copying ") && r.status_line ().contains (" of 80"), 3), r.status_line ());
        r.type ({F7, "z", "z", ENTER});
        var made = r.wait (() => r.status_line ().has_prefix ("Made the folder zz."), 5);
        r.type ({UP});
        check ("…and again at the next key, after a short job's result came in between",
               r.wait (() => r.status_line ().has_prefix ("Copying "), 4) && made, r.status_line ());
        r.close ();

        // a folder merged into another, where one file in it can't be read
        fresh_world ();
        write_file (home + "/A/Many/open.txt", "open");
        write_file (home + "/A/Many/shut.txt", "shut");
        write_file (home + "/B/Many/mine.txt", "mine");
        FileUtils.chmod (home + "/A/Many/shut.txt", 0);
        if (Posix.access (home + "/A/Many/shut.txt", Posix.R_OK) != 0) {
            r = start ();
            r.type ({F5});
            var offered = r.wait (() => r.status_line ().contains ("Couldn't copy") && r.status_line ().has_suffix ("Undo Ctrl + Z"), 4);
            check ("a merge that went halfway offers Undo for what it did", offered, r.status_line ());
            r.close ();
        }
        FileUtils.chmod (home + "/A/Many/shut.txt", 0644);

        // off screen: no kitty here (no KITTY_PID), so a job that took a while is notified
        fresh_world ();
        for (var i = 0; i < 6; i++)
            write_file (home + "/A/Many/file-%d.txt".printf (i), "many %d".printf (i));
        r = start ({}, {"RICE_TEST_PACE=250"});
        r.type ({F5});
        r.wait (() => r.status_line ().has_prefix ("Copied "), 6);
        check ("a job that ends while Files isn't on screen sends a notification (notify-send -a Files)",
               r.wait (() => record ("notify-send") == "-a|Files|-i|system-file-manager|Files|Copied Many to B.|\n", 2),
               record ("notify-send"));
        r.close ();

        // on screen: kitty's window on a workspace a monitor shows
        fresh_world ();
        for (var i = 0; i < 6; i++)
            write_file (home + "/A/Many/file-%d.txt".printf (i), "many %d".printf (i));
        hyprland (4242, 3, 3);
        r = start ({}, {"RICE_TEST_PACE=250", "KITTY_PID=4242"});
        r.type ({F5});
        var done = r.wait (() => r.status_line ().has_prefix ("Copied "), 6);
        r.settle (200);
        check ("…none while it is: kitty's window on a workspace a monitor shows (hyprctl, only read)",
               done && record ("notify-send") == "" && record ("hyprctl") == "-j monitors\n-j clients\n"
               && record ("pidof") == "-q hyprlock\n", record ("notify-send") + " / " + record ("hyprctl"));
        r.close ();

        fresh_world ();
        for (var i = 0; i < 6; i++)
            write_file (home + "/A/Many/file-%d.txt".printf (i), "many %d".printf (i));
        hyprland (4242, 3, 5);
        r = start ({}, {"RICE_TEST_PACE=250", "KITTY_PID=4242"});
        r.type ({F5});
        r.wait (() => r.status_line ().has_prefix ("Copied "), 6);
        check ("…one when its workspace isn't shown", r.wait (() => record ("notify-send") != "", 2), record ("hyprctl"));
        r.close ();

        fresh_world ();
        for (var i = 0; i < 6; i++)
            write_file (home + "/A/Many/file-%d.txt".printf (i), "many %d".printf (i));
        hyprland (4242, 3, 3, true);
        r = start ({}, {"RICE_TEST_PACE=250", "KITTY_PID=4242"});
        r.type ({F5});
        r.wait (() => r.status_line ().has_prefix ("Copied "), 6);
        check ("…and one when the screen is locked (hyprlock running)", r.wait (() => record ("notify-send") != "", 2),
               record ("pidof"));
        r.close ();
        hyprland (4242, 3, 3);

        fresh_world ();
        r = start ();
        r.type ({DOWN, F5});
        var was_done = r.wait (() => r.status_line ().has_prefix ("Copied "), 4);
        r.settle (200);
        check ("a quick job is never notified", was_done && record ("notify-send") == "", record ("notify-send"));
        r.close ();
    }

    void watching () {
        fresh_world ();
        var r = start ();
        r.type ({DOWN, DOWN, INSERT});
        r.chosen (0, "blob.qqq");
        write_file (home + "/A/aardvark.txt", "new");
        var appeared = r.wait (() => r.row_of (0, "aardvark.txt") > 0, 4);
        check ("a file made in a shown folder (by something else) shows up in its pane",
               appeared && r.row_of (0, "aardvark.txt") == 4, r.vt.all ());
        check ("…the same row stays chosen and the same one marked, by name",
               r.chosen (0, "blob.qqq") && r.look_of (0, "beta.txt") == look ("fg", "accent_bg") && r.status_line () == "1 marked",
               r.vt.all ());
        FileUtils.remove (home + "/A/beta.txt");
        check ("a file removed goes from the pane, and its mark with it",
               r.wait (() => r.row_of (0, "beta.txt") < 0, 4) && r.wait (() => r.status_line () == "The marked file isn't there any more."), r.vt.all ());
        r.close ();

        r = start ({home + "/A/Sub", home + "/B"});
        rm_rf (home + "/A/Sub");
        check ("a folder shown that's removed: its pane goes to the nearest folder that's there, and says so",
               r.wait (() => r.pane (0, 0).contains (" ~/A "), 4) && r.wait (() => r.status_line () == "~/A/Sub isn't there any more."),
               r.vt.all ());
        r.close ();
    }

    /* The memory Files uses, in kB. */
    int64 memory (Run r) {
        foreach (var line in (read_file ("/proc/%d/status".printf ((int) r.pid)) ?? "").split ("\n"))
            if (line.has_prefix ("VmRSS:"))
                return int64.parse (line.substring (6).strip ());
        return -1;
    }

    void odd_folders () {
        fresh_world ();
        var r = start ({home + "/A/Sub", home + "/B"});
        if (Posix.geteuid () != 0) {
            FileUtils.chmod (home + "/A/Sub", 0);
            var said = r.wait (() => r.status_line () == "You don't have permission to open ~/A/Sub.", 4);
            check ("a folder shown that you may not read any more: it says so, not that it's gone",
                   said && r.pane (0, 0).contains ("~/A/Sub"), r.vt.all ());
            FileUtils.chmod (home + "/A/Sub", 0755);
        } else {
            stdout.puts ("# root reads every folder: one shown that you may not read any more isn't checked\n");
        }
        r.close ();

        // names that aren't UTF-8 (an old drive's)
        write_file (home + "/odd/caf\xe9.txt", "x");
        write_file (home + "/odd/caf\xe8.txt", "x");
        DirUtils.create_with_parents (home + "/odd/caf\xe9s/in", 0755);
        r = start ({home + "/odd", home + "/B"});
        r.type ({DOWN, INSERT});
        r.wait (() => r.status_line () == "1 marked");
        r.type ({F5});
        r.wait (() => r.status_line ().has_prefix ("Copied "));
        check ("two names that aren't UTF-8 read the same: marking one takes only that one", names (home + "/B").split ("|").length == 1
               && names (home + "/B").has_suffix (".txt"), names (home + "/B").escape ());
        r.type ({ctrl ('l'), "~", "/", "o", "d", "d", "/"});
        var listed = r.wait (() => r.vt.all ().contains ("1 folder"));
        r.type ({DOWN, ENTER});
        check ("…and go to lists such a folder, and goes there", listed && r.wait (() => r.row_of (0, "in") > 0), r.vt.all ());
        r.type ({ctrl ('l'), "~", "/", "o", "d", "d", "/", "c", TAB});
        check ("…Tab can't type its name, so it leaves the path as it was", r.vt.all ().contains ("  ~/odd/c ") && !r.ended, r.vt.all ());
        r.type ({ctrl ('a')});
        foreach (var c in "~/A//Sub/../beta.txt".to_utf8 ())
            r.type ({c.to_string ()});
        r.type ({ENTER});
        check ("go to a file's path, however it's written: its folder, the file chosen", r.chosen (0, "beta.txt"), r.vt.all ());
        r.close ();

        // a folder in the Trash, in and out
        write_file (tmp + "/data/Trash/files/aa.txt", "x");
        write_file (tmp + "/data/Trash/info/aa.txt.trashinfo", "[Trash Info]\nPath=/x/aa.txt\nDeletionDate=2026-01-02T10:00:00\n");
        write_file (tmp + "/data/Trash/files/Old.2/inner.txt", "x");
        write_file (tmp + "/data/Trash/info/Old.2.trashinfo", "[Trash Info]\nPath=/x/Old\nDeletionDate=2026-01-01T10:00:00\n");
        r = start ({"trash:///", home + "/B"});
        r.type ({DOWN, ENTER});
        var inside = r.wait (() => r.row_of (0, "inner.txt") > 0);
        r.type ({BACKSPACE});
        check ("out of a folder in the Trash: the Trash, that folder chosen", inside && r.chosen (0, "Old"), r.vt.all ());
        r.close ();

        // in and out of a big folder
        for (var i = 0; i < 4000; i++)
            write_file (home + "/Many/Big/file-%04d.txt".printf (i), "");
        r = start ({home + "/Many", home + "/B"});
        int64 early = 0;
        for (var i = 0; i < 30; i++) {
            r.type ({ENTER});
            r.wait (() => r.row_of (0, "file-0000.txt") > 0);
            r.type ({BACKSPACE});
            r.wait (() => r.row_of (0, "Big") > 0);
            if (i == 9)
                early = memory (r);
        }
        var late = memory (r);
        check ("a folder left is let go: going in and out of a big one takes no more memory each time",
               early > 0 && late - early < 8000, "%lld kB, then %lld kB".printf (early, late));
        r.close ();
    }

    void remembering () {
        fresh_world ();
        var r = start ({home + "/Documents", home + "/B"});
        r.close ();
        var saved = read_file (tmp + "/state/rice/files") ?? "";
        check ("on closing, the panes' folders are remembered ($XDG_STATE_HOME/rice/files)",
               saved == "left=%s/Documents\nright=%s/B\nhidden=no\n".printf (home, home), show (saved));
        r = start ({home + "/Documents", home + "/B"});
        r.type ({ENTER});
        r.wait (() => r.pane (0, 0).contains ("~/Documents/Letters"));
        saved = read_file (tmp + "/state/rice/files") ?? "";
        check ("…and as soon as a pane goes to another folder, while it runs",
               saved == "left=%s/Documents/Letters\nright=%s/B\nhidden=no\n".printf (home, home), show (saved));
        r.close ();
        r = new Run ({});
        r.wait (() => r.vt.alt && r.vt.row (0).contains ("\u256d"), 4);
        check ("…and a new Files opens on them", r.wait (() => r.pane (0, 0).contains ("~/Documents/Letters") && r.pane (1, 0).contains (" ~/B ")),
               r.vt.all ());
        r.close ();
        r = start ({home + "/A"});
        check ("…a folder given wins (the right pane as it was)",
               r.wait (() => r.pane (0, 0).contains (" ~/A ") && r.pane (1, 0).contains (" ~/B ")), r.vt.all ());
        r.close ();
        r = start ({home + "/A/gamma.txt", home + "/B"});
        check ("files PATH on a file: its folder, the file chosen", r.chosen (0, "gamma.txt"), r.vt.all ());
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.TERM);
        var ended = r.wait_end ();
        check ("SIGTERM: Files ends, the terminal given back (the alternate screen left), the folders remembered",
               ended && r.vt.left_alt && (read_file (tmp + "/state/rice/files") ?? "").has_prefix ("left=%s/A\n".printf (home)),
               read_file (tmp + "/state/rice/files") ?? "");
        r.finish ();

        keys_twice ();

        // SIGHUP during a long job: stopped, and what it did stays
        fresh_world ();
        for (var i = 0; i < 8; i++)
            write_file (home + "/A/Many/file-%d.txt".printf (i), "many %d".printf (i));
        r = start ({}, {"RICE_TEST_PACE=250"});
        r.type ({F5});
        r.wait (() => r.status_line ().contains ("3 of 8"), 5);
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.HUP);
        var hup = r.wait_end (5);
        var copied = names (home + "/B/Many");
        check ("SIGHUP (the window closed) during a job: the job stops, Files ends, the copies done so far stay",
               hup && copied != "(no folder)" && copied.split ("|").length >= 2 && copied.split ("|").length < 8, copied);
        r.finish ();
    }

    /* Keys that come faster than a job ends, and files that go while you look. */
    void keys_twice () {
        fresh_world ();
        var r = start ({}, {"RICE_TEST_PACE=150"});
        r.type ({DOWN, INSERT, F5, F5});   // alpha.txt marked, the cursor on beta.txt
        r.wait (() => there (home + "/B/alpha.txt"));
        check ("F5 twice at once copies what was marked, not the row under it too",
               r.wait (() => r.status_line ().contains ("alpha.txt")) && !r.wait (() => there (home + "/B/beta.txt"), 0.8), names (home + "/B"));
        r.type ({UP, F6, F6});
        check ("F6 twice at once moves it once, and says it's at it", r.wait (() => r.status_line () == "Already moving it."), r.status_line ());
        r.wait (() => !there (home + "/A/alpha.txt"));
        r.close ();

        fresh_world ();
        write_file (home + "/B/one.txt", "1");
        write_file (home + "/B/two.txt", "2");
        r = start ({home + "/A", home + "/B"}, {"RICE_TEST_PACE=400"});
        r.type ({DOWN, F5, TAB, END});
        r.wait (() => there (home + "/B/alpha.txt") && r.status_line ().has_prefix ("Copied"), 4);
        check ("a job's end leaves the row you chose meanwhile, in the pane it copied to too", r.chosen (1, "two.txt"), r.vt.all ());
        r.close ();

        // marked, then gone
        fresh_world ();
        r = start ();
        r.type ({DOWN, INSERT, INSERT});   // alpha.txt and beta.txt; the cursor on blob.qqq
        FileUtils.remove (home + "/A/alpha.txt");
        FileUtils.remove (home + "/A/beta.txt");
        var told = r.wait (() => r.status_line () == "The marked files aren't there any more.", 4);
        r.type ({DELETE});
        var asked = r.wait (() => r.status_line ().has_prefix ("Nothing is marked any more. Press it again for "));
        check ("Delete after the marked files went takes no other file, and says so",
               told && asked && there (home + "/A/blob.qqq") && names (home + "/A").contains ("gamma.txt"), r.status_line ());
        r.type ({DELETE});
        check ("…pressed again, it takes the chosen one", r.wait (() => !there (home + "/A/blob.qqq")), names (home + "/A"));
        r.close ();

        // the field's file, and the new folder's folder, gone meanwhile
        fresh_world ();
        write_file (home + "/A/caf\xe9.txt", "x");
        r = start ();
        r.type ({"caf"});
        r.wait (() => r.pane (0, 1).contains ("1 found"));
        r.type ({F2, ENTER});
        r.settle (100);
        check ("F2 and Enter leave a name that isn't UTF-8 as it was", there (home + "/A/caf\xe9.txt"), names (home + "/A").escape ());
        r.type ({ESC});
        DirUtils.create_with_parents (home + "/A/Gone", 0755);
        r.close ();
        r = start ({home + "/A/Gone", home + "/B"});
        r.type ({F7, "n", "e", "w"});
        DirUtils.remove (home + "/A/Gone");
        r.wait (() => r.pane (0, 0).contains (" ~/A "), 4);
        r.type ({ENTER});
        r.wait (() => r.status_line ().contains ("Couldn't"));   // not "new": "Making the folder new" comes first
        check ("a new folder is made where F7 was pressed, or not at all", !there (home + "/A/new") && r.status_line ().contains ("Couldn't"),
               names (home + "/A") + " " + r.status_line ());
        r.close ();
        fresh_world ();
        r = start ();
        r.type ({END, F2});
        r.wait (() => r.vt.cursor_on);
        FileUtils.remove (home + "/A/gamma.txt");
        check ("the field goes with the file it renames, and says so",
               r.wait (() => r.status_line () == "gamma.txt isn't there any more.", 4), r.status_line ());
        r.close ();
    }

    void looks () {
        fresh_world ();
        var r = start ();
        var before = r.vt.look_at (0, 0);
        replace_theme (2);
        pal.reload ();
        var after = r.wait (() => r.vt.look_at (0, 0) == look ("accent"), 4);
        check ("a theme change (rice apply) redraws it in the new colours, while it runs",
               after && before != look ("accent") && r.vt.look_at (50, 0) == look ("surface"),
               show (before) + " " + show (r.vt.look_at (0, 0)));
        replace_theme (1);
        pal.reload ();
        r.wait (() => r.vt.look_at (0, 0) == look ("accent"), 4);
        r.close ();

        r = new Run ({home + "/A", home + "/B"}, {}, 100, 24, "plain", "linux");
        r.wait (() => r.vt.cells[0] == "\u250c", 4);
        var truecolor = r.raw.str.contains ("38;2;");
        var sub = r.row_of (0, "Sub");
        check ("the Linux console: square corners, plain marks for glyphs (/ for a folder), 16 colours",
               r.vt.cells[0] == "\u250c" && sub > 0 && r.vt.cells[sub * 100 + 2] == "/" && !truecolor
               && Regex.match_simple ("^\\x1b\\[0;(3|9)[0-7]m$", r.vt.look_at (0, 0)),
               "%s %s".printf (r.vt.cells[0], show (r.vt.look_at (0, 0))));
        r.type ({"\x08"});
        check ("…Ctrl + H (the byte 0x08 there) shows the hidden files", r.wait (() => r.row_of (0, ".secret") > 0), r.vt.all ());
        r.type ({"\x1b"});
        check ("…and its plain keys work: Esc on its own closes", r.wait_end (), r.vt.all ());
        r.finish ();

        r = new Run ({home + "/A", home + "/B"}, {"COLORTERM="}, 100, 24, "tmux", "xterm-256color");
        r.wait (() => r.vt.cells[0] == "\u256d", 4);
        check ("16 colours without truecolor (no COLORTERM): no 24-bit or 256-colour escapes",
               r.raw.str.length > 0 && !r.raw.str.contains ("38;2;") && !r.raw.str.contains ("38;5;"), "");
        r.send ("\x1b");
        r.wait_end ();
        r.finish ();
    }

    void picking () {
        fresh_world ();
        var out_path = tmp + "/picked.txt";
        var r = new Run ({"--pick", home + "/A"}, {}, 100, 24, "kitty", "xterm-kitty", out_path);
        r.wait (() => r.row_of (0, "alpha.txt") > 0, 4);
        var hint = r.status_line () == "Enter picks a file. Esc picks none.";
        r.type ({DOWN, ENTER});
        var ended = r.wait_end ();
        check ("--pick: drawn on the terminal (/dev/tty), Enter prints the chosen file's path on stdout, exit 0",
               hint && ended && r.exit_status () == 0 && read_file (out_path) == home + "/A/alpha.txt\n",
               show (read_file (out_path) ?? "(none)") + " " + r.status_line ());
        r.finish ();
        r = new Run ({"--pick", home + "/A"}, {}, 100, 24, "kitty", "xterm-kitty", out_path);
        r.wait (() => r.row_of (0, "alpha.txt") > 0, 4);
        r.type ({DOWN, INSERT, DOWN, INSERT, ENTER});
        r.wait_end ();
        check ("…with files marked, it prints theirs, one per line",
               r.exit_status () == 0 && read_file (out_path) == "%s/A/alpha.txt\n%s/A/blob.qqq\n".printf (home, home),
               show (read_file (out_path) ?? "(none)"));
        r.finish ();
        r = new Run ({"--pick", home + "/A"}, {}, 100, 24, "kitty", "xterm-kitty", out_path);
        r.wait (() => r.row_of (0, "alpha.txt") > 0, 4);
        r.type ({DOWN, INSERT, HOME});
        check ("…and says what Enter does with a folder chosen", r.wait (() => r.status_line () == "1 marked. Enter on a file picks them."),
               r.status_line ());
        r.type ({ESC, ESC});
        r.wait_end ();
        r.finish ();
        r = new Run ({"--pick", home + "/A"}, {}, 100, 24, "kitty", "xterm-kitty", out_path);
        r.wait (() => r.row_of (0, "alpha.txt") > 0, 4);
        r.type ({ENTER});
        var inside = r.wait (() => r.row_of (0, "inner.txt") > 0);
        r.type ({ESC});
        r.wait_end ();
        check ("…Enter on a folder still opens it; Esc picks nothing: exit 1, stdout empty",
               inside && r.exit_status () == 1 && read_file (out_path) == "", "%d %s".printf (r.exit_status (), read_file (out_path) ?? ""));
        r.finish ();
        check ("…and a pick doesn't change the folders Files remembers", !there (tmp + "/state/rice/files"),
               read_file (tmp + "/state/rice/files") ?? "");
    }


    // ── Keys on screen: the Key bar and F1 ──

    const string F1 = "\033OP";

    bool f1_at_right (Run r) {
        return r.key_bar ().has_suffix (" All keys F1 ");
    }

    /* The cheatsheet's keys: every bright, bold run on the screen, a line each. */
    string sheet_keys (Run r) {
        var bright = look ("bright", null, true);
        var b = new StringBuilder ();
        for (var y = 0; y < r.vt.h; y++) {
            for (var x = 0; x < r.vt.w; x++)
                b.append (r.vt.look_at (x, y) == bright ? r.vt.cells[y * r.vt.w + x] : "\n");
            b.append ("\n");
        }
        return b.str;
    }

    /* The keys source files take, as the cheatsheet writes them: each KeyKind they name
     * ("Page Up", "F2") and each Ctrl + letter they match ("Ctrl + F"). */
    string[] keys_in_source (string[] files) {
        string[] found = {};
        string[] skip = {"CHAR", "PASTE", "MOUSE"};
        try {
            var kind = new Regex ("KeyKind\\.([A-Z0-9_]+)");
            var letter = new Regex ("matches_char \\('([a-z])', Tui\\.Mods\\.CTRL\\)|case '([a-z])':");
            foreach (var f in files) {
                var text = read_file (Path.build_filename (tree, f)) ?? "";
                MatchInfo m;
                for (kind.match (text, 0, out m); m.matches (); m.next ()) {
                    var name = m.fetch (1);
                    if (name in skip)
                        continue;
                    var words = name == "ESC" ? "Esc" : name == "PAGE_UP" ? "Page Up" : name == "PAGE_DOWN" ? "Page Down"
                                : name.substring (0, 1) + name.substring (1).down ();
                    if (!(words in found))
                        found += words;
                }
                for (letter.match (text, 0, out m); m.matches (); m.next ()) {
                    var c = m.fetch (1) != null && m.fetch (1) != "" ? m.fetch (1) : m.fetch (2);
                    var words = "Ctrl + " + c.up ();
                    if (!(words in found))
                        found += words;
                }
            }
        } catch (RegexError e) {
        }
        return found;
    }

    /* The keys of want missing from the cheatsheet's keys: each must be there as a whole word. */
    string missing_keys (string sheet, string[] want) {
        string[] missing = {};
        foreach (var k in want) {
            var ok = false;
            try {
                ok = new Regex ("(^|[^A-Za-z])" + Regex.escape_string (k) + "($|[^A-Za-z])", RegexCompileFlags.MULTILINE)
                         .match (sheet);
            } catch (RegexError e) {
            }
            if (!ok)
                missing += k;
        }
        return string.joinv (", ", missing);
    }

    void keys_on_screen () {
        fresh_world ();
        var r = start ();
        var h = r.vt.h;
        check ("Key bar: a pane's keys on the last row, as many as fit, All keys F1 at its right end",
               r.bar_says ("Open Enter   Up a folder Alt + Up   Copy Ctrl + C   Cut Ctrl + X   Rename F2") && f1_at_right (r)
               && r.status_line () == "" && r.vt.row (h - 3).contains ("\u256f"), r.key_bar ());
        var x = r.bar_x ("Open Enter");
        check ("…each hint's label subtle, its key muted: the Undo piece's look",
               x == 1 && r.vt.look_at (x, h - 1) == look ("subtle") && r.vt.look_at (x + 5, h - 1) == look ("muted"),
               show (r.vt.look_at (x + 5, h - 1)));
        r.close ();

        r = start ({}, {}, 260, 24);
        check ("…in a wide window all of them, in order (no Back yet, nothing to paste), each other pane by its name",
               r.bar_says ("Open Enter   Up a folder Alt + Up   Copy Ctrl + C   Cut Ctrl + X   Rename F2   To the Trash Delete   "
                           + "Copy to B F5   Move to B F6   New folder F7   Mark Insert   Go to Ctrl + L   "
                           + "Other pane Tab") && f1_at_right (r), r.key_bar ());
        r.type ({ENTER});
        r.shows ("inner.txt");
        check ("…in a folder with a way back: Back Alt + Left", r.bar_says ("Open Enter   Back Alt + Left   Up a folder Alt + Up"),
               r.key_bar ());
        r.type ({with (LEFT, 3)});
        r.shows ("alpha.txt");
        r.type ({DOWN, INSERT});
        r.wait (() => r.status_line () == "1 marked");
        check ("Key bar with files marked: Copy, Cut, Copy to, Move to, To the Trash, Mark all, Unmark",
               r.bar_says ("Copy Ctrl + C   Cut Ctrl + X   Copy to B F5   Move to B F6   To the Trash Delete   Mark all Ctrl + A   "
                           + "Unmark Esc") && !r.key_bar ().contains ("Paste"), r.key_bar ());
        r.type ({ctrl ('c')});
        check ("…once copied, Paste Ctrl + V too", r.wait (() => r.key_bar ().contains ("Unmark Esc   Paste Ctrl + V")),
               r.key_bar ());

        // F1, and Esc or F1 again: all as it was
        r.type ({F1});
        var sheet = r.shows ("MOVING AROUND") && r.vt.row (1).contains ("Keys");
        var panes_gone = true;
        for (var y = 0; y < h - 2; y++)
            panes_gone = panes_gone && !r.vt.row (y).contains ("beta.txt") && !r.vt.row (y).contains ("\u256d");
        check ("F1 shows every key in place of the panes; the status line says what it said; the Key bar only Close Esc",
               sheet && panes_gone && r.status_line () == "Copied alpha.txt. Ctrl + V pastes it."
               && r.key_bar ().chomp () == " Close Esc", r.status_line () + " | " + r.key_bar ());
        r.type ({ESC});
        check ("…Esc puts it away: the panes and the marks as they were", r.shows ("beta.txt") && r.chosen (0, "beta.txt")
               && r.status_line () == "Copied alpha.txt. Ctrl + V pastes it." && r.bar_says ("Copy Ctrl + C   Cut Ctrl + X"),
               r.vt.all ());
        r.type ({ESC});
        r.wait (() => r.status_line () == "");
        check ("Key bar with something to paste: Paste after Cut",
               r.bar_says ("Open Enter   Up a folder Alt + Up   Copy Ctrl + C   Cut Ctrl + X   Paste Ctrl + V   Rename F2"),
               r.key_bar ());
        r.type ({"g", "a"});
        r.shows ("1 found");
        check ("Key bar while finding: Open Enter, Clear Esc", r.bar_says ("Open Enter   Clear Esc"), r.key_bar ());
        r.type ({F1});
        r.shows ("MARKING");
        r.type ({F1});
        check ("…F1 twice, and the find is as it was", r.shows ("1 found") && r.pane (0, 1).contains ("ga")
               && r.bar_says ("Open Enter   Clear Esc"), r.vt.all ());
        r.type ({ESC, F2});
        check ("Key bar while renaming: Done, Cancel, Select all, Copy",
               r.bar_says ("Done Enter   Cancel Esc   Select all Ctrl + A   Copy Ctrl + C"), r.key_bar ());
        r.type ({"z", F1});
        r.shows ("MARKING");
        r.type ({ESC});
        check ("…F1 and Esc, and the field is as it was (Undo, now that it can)",
               r.shows ("z.txt") && r.bar_says ("Done Enter   Cancel Esc   Select all Ctrl + A   Undo Ctrl + Z"),
               r.vt.all ());
        r.type ({ESC});
        r.wait (() => r.bar_says ("Open Enter"));
        x = r.bar_x ("Rename F2");
        r.type (click (x + 2, h - 1));
        check ("a click on a hint does its key: Rename F2 starts renaming", r.bar_says ("Done Enter   Cancel Esc"), r.key_bar ());
        x = r.bar_x ("Cancel Esc");
        r.type (click (x, h - 1));
        check ("…Cancel Esc stops", r.bar_says ("Open Enter   Up a folder Alt + Up"), r.key_bar ());
        x = r.bar_x ("Copy to B F5");
        r.type (click (x + 10, h - 1));
        check ("…Copy to B F5 copies the chosen file to B", r.wait (() => read_file (home + "/B/gamma.txt") == "gamma"),
               r.vt.all ());
        r.type ({ctrl ('l')});
        check ("Key bar in go to: Go Enter, Close Esc", r.bar_says ("Go Enter   Close Esc"), r.key_bar ());
        r.type ({"~"});
        check ("…a path typed: Complete Tab too", r.bar_says ("Go Enter   Complete Tab   Close Esc"), r.key_bar ());
        r.type ({F1, ESC});
        check ("…F1 and Esc, and go to is as it was", r.bar_says ("Go Enter   Complete Tab   Close Esc"), r.vt.all ());
        r.type ({ESC});
        x = r.bar_x ("All keys F1");
        r.type (click (x + 3, h - 1));
        var opened = r.shows ("MOVING AROUND");
        x = r.bar_x ("Close Esc");
        r.type (click (x, h - 1));
        check ("…All keys F1 opens every key, Close Esc closes it", opened && x == 1 && r.shows ("alpha.txt")
               && !r.vt.all ().contains ("MOVING AROUND"), r.vt.all ());
        r.type (click (235, h - 1));
        check ("…a click between hints does nothing", r.shows ("alpha.txt") && r.bar_says ("Open Enter"), r.vt.all ());
        r.close ();

        // the other pane by name: Home, File system, the Trash
        r = start ({home + "/A", home}, {}, 260, 24);
        check ("Copy to Home, Move to Home: the other pane by its name", r.wait (() => r.key_bar ().contains ("Copy to Home F5   Move to Home F6")),
               r.key_bar ());
        r.close ();
        r = start ({home + "/A", "/"}, {}, 260, 24);
        check ("…the file system's", r.wait (() => r.key_bar ().contains ("Copy to File system F5")), r.key_bar ());
        r.close ();
        r = start ({home + "/A", "trash:///"}, {}, 260, 24);
        check ("…and the Trash: Move to Trash F6, no Copy to", r.wait (() => r.key_bar ().contains ("To the Trash Delete   Move to Trash F6   New folder"))
               && !r.key_bar ().contains ("F5"), r.key_bar ());
        r.type ({DOWN, DELETE});
        r.wait (() => there (tmp + "/data/Trash/files/alpha.txt"));
        r.type ({TAB});
        check ("Key bar in the Trash: Delete forever, Move to, Mark, Other pane",
               r.bar_says ("Delete forever Delete   Move to A F6   Mark Insert   Other pane Tab"), r.key_bar ());
        r.type ({DELETE});
        check ("…the Confirm pill waiting: Delete forever Delete, Keep Esc", r.bar_says ("Delete forever Delete   Keep Esc"),
               r.key_bar ());
        Thread.usleep (400000);   // past a held key's repeat
        r.type (click (r.bar_x ("Delete forever") + 3, h - 1));
        check ("…a click on Delete forever says yes", r.wait (() => !there (tmp + "/data/Trash/files/alpha.txt")), r.vt.all ());
        r.close ();

        // a job running, nothing to clear: Stop
        fresh_world ();
        r = start ({}, {"RICE_TEST_PACE=250"}, 260, 24);
        r.type ({ctrl ('a'), F5});
        check ("Key bar while a job runs: Stop Esc after Open", r.bar_says ("Open Enter   Stop Esc   Up a folder Alt + Up"), r.key_bar ());
        r.type (click (r.bar_x ("Stop Esc"), h - 1));
        check ("…a click on it stops the job", r.wait (() => !r.key_bar ().contains ("Stop")) && !r.ended
               && !there (home + "/B/gamma.txt"), r.vt.all ());
        r.close ();

        // --pick
        var out_path = tmp + "/picked.txt";
        r = new Run ({"--pick", home + "/A"}, {}, 100, 24, "kitty", "xterm-kitty", out_path);
        r.wait (() => r.row_of (0, "alpha.txt") > 0, 4);
        check ("Key bar with --pick: Open Enter on a folder, Mark, Cancel", r.bar_says ("Open Enter   Mark Insert   Cancel Esc"),
               r.key_bar ());
        r.type ({DOWN});
        check ("…Pick Enter on a file", r.bar_says ("Pick Enter   Mark Insert   Cancel Esc"), r.key_bar ());
        r.type ({"b", "e", "t", "a"});
        check ("…and on one it found", r.bar_says ("Pick Enter   Clear Esc"), r.key_bar ());
        r.type ({ESC, HOME, DOWN});
        r.bar_says ("Pick Enter   Mark Insert   Cancel Esc");
        r.type ({INSERT});
        check ("…Unmark Esc with files marked", r.bar_says ("Pick Enter   Mark Insert   Unmark Esc"), r.key_bar ());
        r.type ({ESC, ESC});
        r.wait_end ();
        r.finish ();

        // narrow
        r = start ({}, {}, 52, 20);
        check ("a narrow window keeps the first hints and All keys F1, the rest left out",
               r.wait (() => r.key_bar () ==  " Open Enter   Up a folder Alt + Up" + string.nfill (6, ' ') + "All keys F1 "),
               "\"%s\"".printf (r.key_bar ()));
        r.resize (20, 20);
        check ("…narrower than that, the first hints from the left", r.wait (() => r.key_bar ().chomp () == " Open Enter"),
               "\"%s\"".printf (r.key_bar ()));
        r.close ();

        // the cheatsheet holds every key Files takes
        r = start ({}, {}, 220, 60);
        r.type ({F1});
        r.shows ("MOUSE");
        var all = r.vt.all ();
        check ("every key: a card for each group (moving around, marking, files, view, typing, go to, the mouse)",
               "MOVING AROUND" in all && "MARKING" in all && "FILES" in all && "VIEW" in all && "TYPING A NAME OR A PATH" in all
               && "GO TO" in all && "MOUSE" in all, all);
        var want = keys_in_source ({"files/files.vala", "notes/field.vala"});
        foreach (var k in new string[] {"Alt + Up", "Alt + Left", "Alt + Right", "Alt + Home", "Shift + an arrow", "Backspace",
                                        "Ctrl + click", "Shift + click", "Double click", "Wheel", "Typing"})
            want += k;
        var missing = missing_keys (sheet_keys (r), want);
        check ("…every key Files takes is in it (%d, read from files.vala and field.vala)".printf (want.length),
               missing == "" && want.length > 25, "missing: " + missing);
        r.close ();
    }

    /* The CPU time Files has used, in all its threads, in µs. */
    int64 cpu_time (Run r) {
        Posix.clockid_t clock;
        Posix.timespec t = Posix.timespec ();
        if (cpu_clock_of ((Posix.pid_t) r.pid, out clock) != 0 || Posix.clock_gettime (clock, out t) != 0)
            return -1;
        return (int64) t.tv_sec * 1000000 + t.tv_nsec / 1000;
    }

    int64 median (int64[] times) {
        var sorted = times;
        for (var i = 1; i < sorted.length; i++)
            for (var j = i; j > 0 && sorted[j - 1] > sorted[j]; j--) {
                var t = sorted[j];
                sorted[j] = sorted[j - 1];
                sorted[j - 1] = t;
            }
        return sorted.length > 0 ? sorted[sorted.length / 2] : 0;
    }

    /* A key's work is measured in Files' own CPU time: the clock counts the other programs'
     * work too, and ./test runs many at once. The clock has a wide bound of its own, for a
     * Files that waits instead of working. */
    void speed () {
        fresh_world ();
        var big = home + "/Big";
        DirUtils.create_with_parents (big, 0755);
        for (var i = 0; i < 10000; i++)
            write_file (big + "/file-%05d.txt".printf (i), "");
        var r = start ({big, home + "/B"}, {}, 120, 40);
        r.wait (() => r.row_of (0, "file-00000.txt") > 0, 10);
        int64[] times = {};
        int64[] work = {};
        for (var i = 0; i < 40; i++) {
            var cpu = cpu_time (r);
            var t0 = get_monotonic_time ();
            r.send (i % 2 == 0 ? DOWN : with (DOWN, 2));
            if (r.next_frame (2)) {
                times += get_monotonic_time () - t0;
                work += cpu >= 0 ? cpu_time (r) - cpu : int64.MAX;
            }
            r.settle (10);
        }
        var said = "%d frames, median %lld µs of CPU, %lld µs on the clock".printf (times.length, median (work), median (times));
        check ("a key in a 10,000-file folder is drawn at once: under 5 ms of work from the key to its frame",
               times.length == 40 && median (work) < 5000 && median (times) < 50000, said);
        stdout.printf ("# speed: %s, a key in 10,000 files\n", said);
        r.close ();
    }


    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        if (args.length > 2 || (args.length == 2 && args[1].has_prefix ("-"))) {
            printerr ("usage: files-test [TREE]\n");
            return 2;
        }
        try {
            var self_exe = FileUtils.read_link ("/proc/self/exe");
            tree = args.length == 2 ? args[1] : Path.get_dirname (Path.get_dirname (Path.get_dirname (self_exe)));
            tmp = DirUtils.make_tmp ("files-test-XXXXXX");
        } catch (Error e) {
            printerr ("files-test: %s\n", e.message);
            return 1;
        }
        if (!FileUtils.test (Path.build_filename (tree, "bin", "files"), FileTest.IS_EXECUTABLE)) {
            check ("bin/files is built", false, "make it first: make bin/files");
            return 1;
        }
        root = Path.build_filename (tmp, "root");
        home = Path.build_filename (tmp, "home");
        write_file (Path.build_filename (root, "rice.toml"), "[input]\nrepeat_delay = 200\n");
        write_file (Path.build_filename (root, "desktop", "theme.ini"), theme_ini (1));
        foreach (var d in new string[] {"data", "state", "cache", "run", "bin", "config", "hypr"})
            DirUtils.create_with_parents (Path.build_filename (tmp, d), 0700);
        make_stand_ins ();
        hyprland (4242, 3, 3);
        Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
        Tui.set_linux_console (false);
        Tui.set_cells_rule (Tui.Cells.KITTY);
        pal = new Tui.Palette (Tui.ColourDepth.TRUECOLOR);

        commands ();
        panes ();
        moving ();
        marking ();
        finding ();
        hidden_and_history ();
        closing ();
        copy_move ();
        clipboard ();
        trash ();
        naming ();
        going ();
        try {
            drives ();
        } catch (GLib.Error e) {
            check ("a udisks2 of the checks' own", false, e.message);
        }
        opening ();
        long_jobs ();
        watching ();
        odd_folders ();
        remembering ();
        looks ();
        picking ();
        keys_on_screen ();
        speed ();

        try {
            Process.spawn_command_line_sync ("chmod -R u+w " + Shell.quote (tmp));
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
        } catch (SpawnError e) {
            printerr ("files-test: %s is left: %s\n", tmp, e.message);
        }
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
