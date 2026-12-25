/* The checks of Notes (bin/notes), end to end, for ./test: the program runs in a
 * pseudo-terminal of the checks' own, keys go in as the terminal sends them (kitty's
 * keyboard protocol, tmux's, the Linux console's), and what it draws is read back into
 * cells (a small terminal of its own, Vt) whose text and colours are checked, with the
 * files it saves. Then hypr/scripts/quicknote.sh, with a stand-in kitty that runs Notes
 * here and types into it. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   notes-test          the project's bin/notes, in a world of its own: its own HOME,
 *                       XDG folders, notes folder and theme (a theme.ini of made-up
 *                       colours), stand-ins for wl-paste, date and notify-send
 *
 * Nothing reaches the terminal it runs in, the person's notes or the desktop: no window
 * opens. (notes-test --kitty … is the stand-in kitty's own side.) */

namespace NotesTest {
    const int TEXT_X = 4;   // where the text starts: after the margin, the line numbers (two digits) and a cell
    int failed = 0;
    string tmp;            // the checks' own folder, removed at the end
    string self_exe;
    string tree;           // the project: its bin/notes and hypr/scripts/quicknote.sh
    string root;           // HYPPUCCIN_ROOT: its rice.toml names the notes folder, its desktop/theme.ini is the theme
    string notes_dir;
    Tui.Palette pal;

    [CCode (cname = "TIOCSWINSZ", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCSWINSZ;
    [CCode (cname = "TIOCSCTTY", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCSCTTY;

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

    void write_bytes (string path, uint8[] bytes) {
        try {
            FileUtils.set_data (path, bytes);
        } catch (FileError e) {
            check ("writing " + path, false, e.message);
        }
    }

    /* text written into the file itself, as some programs save (its folder may be read-only). */
    void write_file_in_place (string path, string text) {
        var fd = Posix.open (path, Posix.O_WRONLY | Posix.O_TRUNC);
        Posix.write (fd, text, text.length);
        Posix.close (fd);
    }

    /* Whether the file at path holds these bytes. */
    bool holds (string path, uint8[] bytes) {
        uint8[] got;
        try {
            FileUtils.get_data (path, out got);
        } catch (FileError e) {
            return false;
        }
        return got.length == bytes.length && Memory.cmp (got, bytes, got.length) == 0;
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

    /* How a style looks on the checks' terminal: the escape Notes draws it with. */
    string look (string? fg, string? bg = null, bool bold = false, bool underline = false, bool strike = false) {
        var s = Tui.Style (fg, bg, bold);
        s.underline = underline;
        s.strike = strike;
        return pal.sgr (s);
    }


    // ── A terminal of the checks' own: what Notes draws, cell by cell ──

    /* What a terminal shows after the bytes Notes wrote: each cell's text (a cluster; "" for
     * a wide one's second cell) and the SGR escape it was drawn with, the cursor, and what
     * went to the clipboard (OSC 52). It answers Notes' questions as `keyboard` says:
     * "kitty" (the kitty protocol and the device), "tmux" (the device only), "plain"
     * (nothing, as the Linux console). */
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
        public GenericArray<string> clipboard = new GenericArray<string> ();
        public StringBuilder replies = new StringBuilder ();
        ByteArray held = new ByteArray ();
        int last = -1;                      // the cell drawn last, while the run goes on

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
                        osc (((string) b[i + 2:j]).make_valid (j - i - 2));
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
                if (Tui.cluster_end (joined, 0) == joined.length) {   // it joins the cluster drawn last
                    var was = last + 1 < w * h && cells[last + 1] == "" ? 2 : 1;
                    cells[last] = joined;
                    var now = Tui.cluster_width (joined, 0, joined.length);
                    if (now == 2 && was == 1 && cx < w) {
                        if (cx + 1 < w && cells[cy * w + cx + 1] == "")
                            cells[cy * w + cx + 1] = " ";
                        cells[cy * w + cx] = "";
                        looks[cy * w + cx] = sgr;
                        cx++;
                    }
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

        void osc (string body) {
            if (body.has_prefix ("52;c;")) {
                var data = Base64.decode (body.substring (5));
                var t = new ByteArray ();
                t.append (data);
                t.append ({0});
                clipboard.add ((string) t.data);
            }
        }

        public string row (int y) {
            var b = new StringBuilder ();
            for (var x = 0; x < w; x++)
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
                    // its cell: the cells' texts before it add up to its byte (a wide one's second is "")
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

    /* A Notes in a pseudo-terminal of the checks' own. */
    class Run : Object {
        public int master = -1;
        public int slave = -1;
        public Pid pid = 0;
        public bool ended = false;
        public int status = 0;
        public Vt vt;
        public StringBuilder raw = new StringBuilder ();   // every byte it wrote
        public string err_path;
        public int64 last_output = 0;
        public int frames = 0;                             // frames drawn (each ends with ?2026l)
        public bool started = false;

        public Run (string[] args, string[] env_more = {}, int cols = 80, int rows = 24, string keyboard = "kitty",
                    string term = "xterm-kitty", bool errors_on_screen = false) {
            vt = new Vt (cols, rows, keyboard);
            master = Posix.posix_openpt (Posix.O_RDWR | Posix.O_NOCTTY);
            if (master < 0 || Posix.grantpt (master) != 0 || Posix.unlockpt (master) != 0)
                return;
            var path = Posix.ptsname (master);
            slave = Posix.open (path, Posix.O_RDWR | Posix.O_NOCTTY);
            Posix.fcntl (master, Posix.F_SETFL, Posix.fcntl (master, Posix.F_GETFL) | Posix.O_NONBLOCK);
            set_size (cols, rows);
            err_path = Path.build_filename (tmp, "err-%d.txt".printf ((int) get_monotonic_time () % 1000000));
            var err = Posix.open (err_path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0644);
            string[] argv = {Path.build_filename (tree, "bin", "notes")};
            foreach (var a in args)
                argv += a;
            var env = notes_env (term);
            foreach (var e in env_more) {
                var eq = e.index_of_char ('=');
                env = eq < 0 ? Environ.unset_variable (env, e) : Environ.set_variable (env, e.substring (0, eq), e.substring (eq + 1));
            }
            try {
                Process.spawn_async_with_fds (tmp, argv, env, SpawnFlags.DO_NOT_REAP_CHILD, () => {
                    Posix.setsid ();
                    Posix.ioctl (0, TIOCSCTTY, 0);   // its terminal: a new size sends it SIGWINCH
                }, out pid, slave, slave, errors_on_screen ? slave : err);
                started = true;
            } catch (SpawnError e) {
                check ("Notes starts", false, e.message);
            }
            Posix.close (err);
        }

        public void set_size (int cols, int rows) {
            var ws = new ushort[4];
            ws[0] = (ushort) rows;
            ws[1] = (ushort) cols;
            Posix.ioctl (master, TIOCSWINSZ, ws);
        }

        /* A new size: the terminal's (SIGWINCH goes to Notes) and the checks' screen. */
        public void resize (int cols, int rows) {
            vt.resize (cols, rows);
            set_size (cols, rows);
        }

        public void pump () {
            if (!ended && pid != 0) {   // before the read: what it wrote last is read too
                int st;
                if (Posix.waitpid ((Posix.pid_t) pid, out st, Posix.WNOHANG) == (Posix.pid_t) pid) {
                    ended = true;
                    status = st;
                }
            }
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
        }

        /* bytes typed. What Notes doesn't take within 5 s is dropped, and so is all of it
         * without a terminal: the check on what they do fails. */
        public void send (string bytes) {
            var end = get_monotonic_time () + 5 * TimeSpan.SECOND;
            var done = 0;
            while (done < bytes.length) {
                var w = Posix.write (master, (uint8*) bytes + done, bytes.length - done);
                if (w <= 0) {
                    if ((w < 0 && Posix.errno != Posix.EAGAIN && Posix.errno != Posix.EINTR) || get_monotonic_time () > end)
                        return;
                    Thread.usleep (1000);
                    continue;
                }
                done += (int) w;
            }
        }

        /* Until done () says so, reading what it draws meanwhile. */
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

        /* The end of the next frame it draws, waited for on the terminal itself (no
         * sleeping between looks), so its time is the program's. → whether it came */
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

        /* Until nothing more came for quiet_ms. */
        public void settle (int quiet_ms = 60) {
            var start = get_monotonic_time ();
            wait (() => get_monotonic_time () - int64.max (last_output, start) > quiet_ms * 1000, 3);
        }

        public bool shows (string text, double seconds = 4) {
            return wait (() => text in vt.all (), seconds);
        }

        /* Frame ends in raw from byte `from` (a few bytes back: one may have come in two). */
        static int count_frames (string raw, int from) {
            var n = 0;
            var at = int.max (from - 7, 0);
            while ((at = raw.index_of ("\033[?2026l", at)) >= 0) {
                n++;
                at += 8;
            }
            return n;
        }

        /* keys typed, each one's frame waited for (or 15 ms without one: a key that
         * changes nothing on screen draws none). */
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

        public string errors () {
            return read_file (err_path) ?? "";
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
    }

    /* Notes' world: its own HOME and XDG folders, the root whose rice.toml names the
     * notes folder, stand-ins first on PATH, no Wayland (a check that wants it says so). */
    string[] notes_env (string term) {
        var env = Environ.get ();
        foreach (var k in new string[] {"TMUX", "TMUX_PANE", "WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE",
                                         "COLUMNS", "LINES"})
            env = Environ.unset_variable (env, k);
        string[,] set = {{"HYPPUCCIN_ROOT", root}, {"HOME", tmp + "/home"}, {"XDG_DATA_HOME", tmp + "/data"},
                         {"XDG_STATE_HOME", tmp + "/state"}, {"XDG_CONFIG_HOME", tmp + "/home/.config"},
                         {"XDG_CACHE_HOME", tmp + "/cache"}, {"XDG_RUNTIME_DIR", tmp + "/run"}, {"TERM", term},
                         {"COLORTERM", term == "linux" ? "" : "truecolor"}, {"LC_ALL", "C.UTF-8"}, {"GIO_USE_VFS", "local"},
                         {"PATH", tmp + "/bin:" + (Environment.get_variable ("PATH") ?? "/usr/bin")}};
        for (var i = 0; i < set.length[0]; i++)
            env = Environ.set_variable (env, set[i, 0], set[i, 1]);
        return env;
    }

    string note_path (string name) {
        return Path.build_filename (notes_dir, name + ".md");
    }

    /* The notes folder emptied, then these notes (name, text), each a minute older than
     * the one before. */
    void fresh_notes (string[] named) {
        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (notes_dir));
        } catch (SpawnError e) {
        }
        DirUtils.create_with_parents (notes_dir, 0755);
        var now = (long) (get_real_time () / 1000000);
        for (var i = 0; i < named.length; i += 2) {
            var p = note_path (named[i]);
            write_file (p, named[i + 1]);
            set_mtime (p, now - 60 * (i / 2 + 1));
        }
    }

    void set_mtime (string path, long seconds) {
        var t = new Posix.timespec[2];
        t[0].tv_sec = t[1].tv_sec = (time_t) seconds;
        t[0].tv_nsec = t[1].tv_nsec = 0;
        Posix.utimensat (Posix.AT_FDCWD, path, t);
    }

    /* Whether the list's chosen mark (▎) comes to row y. */
    bool chosen_at (Run r, int y) {
        return r.wait (() => r.vt.cells[y * r.vt.w + 1] == "\u258e", 2);
    }

    // keys as kitty sends them (its protocol's disambiguate flag on)
    const string ESC = "\033[27u";
    const string ENTER = "\r";
    const string BACKSPACE = "\x7f";
    const string DELETE = "\033[3~";
    const string UP = "\033[A";
    const string DOWN = "\033[B";
    const string RIGHT = "\033[C";
    const string LEFT = "\033[D";
    const string HOME = "\033[H";
    const string END = "\033[F";
    const string PAGE_UP = "\033[5~";
    const string PAGE_DOWN = "\033[6~";
    const string TAB = "\t";
    const string SHIFT_TAB = "\033[9;2u";

    string ctrl (char c) {
        return "\033[%d;5u".printf ((int) c);
    }

    /* An arrow, Home or End with modifiers: 2 Shift, 5 Ctrl, 6 Ctrl + Shift. */
    string with (string key, int mods) {
        return "\033[1;%d%s".printf (mods, key.substring (2));
    }

    string paste (string text) {
        return "\033[200~" + text + "\033[201~";
    }

    /* The mouse, as SGR reports it: button code, then the cell (from 0). */
    string mouse (int code, int x, int y, bool press = true) {
        return "\033[<%d;%d;%d%c".printf (code, x + 1, y + 1, press ? 'M' : 'm');
    }

    /* `notes NAME` on a note holding start, keys typed, then Esc: what the note holds
     * after (null: Notes didn't end), and the run. */
    string? edit (string start, string[] keys, out Run run, string[] env_more = {}) {
        fresh_notes ({"Keys", start});
        run = new Run ({"Keys"}, env_more);
        var r = run;
        if (!r.shows ("Keys")) {
            r.finish ();
            return null;
        }
        r.type (keys);
        r.send (ESC);
        var ended = r.wait_end ();
        r.finish ();
        return ended ? read_file (note_path ("Keys")) : null;
    }


    // ── Keys on screen: the Key bar and F1 ──

    const string F1 = "\033OP";

    /* The Key bar (the last row), its end spaces left on. */
    string bar_of (Run r) {
        return r.vt.row (r.vt.h - 1);
    }

    /* Wait until the Key bar starts with hints, then whether it does. */
    bool bar_says (Run r, string hints) {
        return r.wait (() => bar_of (r).has_prefix (" " + hints + "   ") || bar_of (r).chomp () == " " + hints, 2);
    }

    /* Where text starts on the Key bar (-1: not there). */
    int bar_x (Run r, string text) {
        var at = bar_of (r).index_of (text);
        if (at < 0)
            return -1;
        var x = 0;
        for (var count = 0; x < r.vt.w && count < at; x++)
            count += r.vt.cells[(r.vt.h - 1) * r.vt.w + x].length;
        return x;
    }

    bool f1_at_right (Run r) {
        return bar_of (r).has_suffix ("   All keys F1 ") || bar_of (r).has_suffix (" All keys F1 ");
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

    /* The keys a source file takes, as the cheatsheet writes them: each KeyKind it
     * names ("Page Up", "F2") and each Ctrl + letter it matches ("Ctrl + F"). */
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
        fresh_notes ({"Ideas", "# Big ideas\nmore ideas here\n", "Plan", "Plan for the week\n"});
        var r = new Run ({}, {}, 80, 20);
        r.shows ("2 notes");
        var list_bar = bar_says (r, "Open Enter   To the Trash Delete   Close Esc");
        int x, y;
        r.vt.find ("Open Enter", out x, out y);
        check ("Key bar: the list's keys on the last row (Open, To the Trash, Close), All keys F1 at its right end",
               list_bar && f1_at_right (r) && y == 19 && x == 1, bar_of (r));
        check ("…each hint's label subtle, its key muted: the Undo piece's look",
               r.vt.look_at (x, y) == look ("subtle") && r.vt.look_at (x + 3, y) == look ("subtle")
               && r.vt.look_at (x + 5, y) == look ("muted") && r.vt.look_at (x + 9, y) == look ("muted"),
               show (r.vt.look_at (x + 5, y)));
        check ("…the status line a row up, the list's box above it", r.vt.row (17).contains ("\u256f")
               && r.vt.row (18).strip () == "", r.vt.all ());
        r.type ({"z", "z"});
        r.shows ("New note: zz");
        check ("…on the New note row: New note Enter, and Esc clears the search", bar_says (r, "New note Enter   Clear Esc")
               && !bar_of (r).contains ("Trash"), bar_of (r));

        // F1, and Esc or F1 again: all as it was
        r.type ({DOWN});
        r.type ({ESC, "p", "l"});
        r.shows ("1 found");
        r.type ({F1});
        var sheet = r.shows ("THE LIST") && r.vt.row (1).contains ("Keys") && r.vt.row (5).contains ("Open");
        check ("F1 shows every key in place of the list; the Key bar says only Close Esc",
               sheet && bar_of (r).chomp () == " Close Esc" && !r.vt.all ().contains ("1 found"), r.vt.all ());
        r.type ({ESC});
        var back = r.shows ("1 found") && r.vt.row (1).contains ("pl") && chosen_at (r, 4);
        check ("…Esc puts it away: the search as it was, the found note still chosen", back, r.vt.all ());
        r.type ({F1});
        r.shows ("THE LIST");
        check ("…while it shows, there's no cursor", r.wait (() => !r.vt.cursor_on, 2), "%d,%d".printf (r.vt.cx, r.vt.cy));
        r.type ({F1});
        check ("…F1 again does the same", r.shows ("1 found") && r.vt.row (1).contains ("pl"), r.vt.all ());
        r.type ({ESC});
        r.shows ("2 notes");
        r.type ({ENTER});
        r.shows ("more ideas");
        check ("Key bar in a note opened from the list: Back Esc first", bar_says (r, "Back Esc   Find Ctrl + F"), bar_of (r));
        r.type ({ESC});
        r.shows ("2 notes");

        // a click on a hint does what its key does
        y = 19;
        x = bar_x (r, "To the Trash");
        r.type ({mouse (0, x + 3, y), mouse (0, x + 3, y, false)});
        var removed = r.shows ("Removed Ideas") && !FileUtils.test (note_path ("Ideas"), FileTest.EXISTS);
        check ("a click on a hint does its key: To the Trash removes the chosen note", removed, r.vt.all ());
        check ("…and then the bar offers Undo Ctrl + Z", bar_of (r).contains ("Undo Ctrl + Z"), bar_of (r));
        x = bar_x (r, "Undo Ctrl + Z");
        r.type ({mouse (0, x + 6, y), mouse (0, x + 6, y, false)});
        check ("…a click on its key does it too", r.wait (() => FileUtils.test (note_path ("Ideas"), FileTest.EXISTS), 3),
               r.vt.all ());
        r.shows ("2 notes");
        x = bar_x (r, "All keys F1");
        r.type ({mouse (0, x, y), mouse (0, x, y, false)});
        var opened = r.shows ("THE LIST");
        x = bar_x (r, "Close Esc");
        r.type ({mouse (0, x, y), mouse (0, x, y, false)});
        check ("…All keys F1 opens every key, Close Esc closes it", opened && x == 1 && r.shows ("2 notes"), r.vt.all ());
        r.type ({mouse (0, 64, 19), mouse (0, 64, 19, false)});
        check ("…a click between hints does nothing", r.shows ("2 notes") && !r.vt.all ().contains ("THE LIST"), r.vt.all ());
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // the editor
        fresh_notes ({"Ideas", "# Big ideas\nmore ideas here\n"});
        r = new Run ({"Ideas"}, {}, 120, 24);
        r.shows ("more ideas");
        check ("Key bar in a note opened by name: Close, Find, Select all",
               bar_says (r, "Close Esc   Find Ctrl + F   Select all Ctrl + A") && f1_at_right (r),
               bar_of (r));
        r.type ({"x"});
        check ("…once there's something to undo, Undo Ctrl + Z", bar_says (r,
               "Close Esc   Find Ctrl + F   Select all Ctrl + A   Undo Ctrl + Z"), bar_of (r));
        r.type ({with (RIGHT, 6)});
        check ("…with text selected: Copy, Cut, Find, Close, Undo",
               bar_says (r, "Copy Ctrl + C   Cut Ctrl + X   Find Ctrl + F   Close Esc   Undo Ctrl + Z"), bar_of (r));
        r.type ({ctrl ('z'), with (RIGHT, 6)});
        r.type ({ctrl ('c')});
        check ("…and once copied, Paste Ctrl + V", bar_says (r, "Copy Ctrl + C   Cut Ctrl + X   Paste Ctrl + V   Find Ctrl + F"),
               bar_of (r));
        r.type ({F1});
        var sheet_on = r.shows ("WRITING");
        r.type ({END});
        var scrolled = r.shows ("Shift + drag");
        r.type ({F1});
        r.shows ("more ideas");
        r.type ({ctrl ('c')});
        r.wait (() => r.vt.clipboard.length >= 2, 2);
        check ("F1 in a note: every key, too tall for 24 rows, so End scrolls it; F1 again, and the selection is as it was",
               sheet_on && scrolled && r.vt.clipboard.length == 2 && r.vt.clipboard[1] == r.vt.clipboard[0],
               "%u %s".printf (r.vt.clipboard.length, r.vt.all ()));
        r.type ({RIGHT, ctrl ('f')});
        check ("Key bar while finding, nothing typed: Close Esc", bar_says (r, "Close Esc"), bar_of (r));
        r.type ({"i", "d", "e", "a"});
        r.shows ("1 of 2");
        check ("…with something found: Next Enter, Previous Shift + Enter, Close Esc",
               bar_says (r, "Next Enter   Previous Shift + Enter   Close Esc"), bar_of (r));
        r.type ({F1});
        var over = r.shows ("FINDING") && !r.vt.all ().contains ("1 of 2");
        r.type ({ESC});
        var kept = r.shows ("1 of 2") && r.vt.row (22).contains ("idea");
        r.type ({ENTER});
        check ("…F1 over the find field, Esc, and the field is back with its text and its place", over && kept
               && r.shows ("2 of 2"), r.vt.all ());
        y = 23;
        x = bar_x (r, "Close Esc");
        r.type ({mouse (0, x, y), mouse (0, x, y, false)});
        check ("…a click on Close Esc closes the find, the match selected: Copy, Cut, Paste, Find, Close",
               r.wait (() => !r.vt.all ().contains ("2 of 2"), 2)
               && bar_says (r, "Copy Ctrl + C   Cut Ctrl + X   Paste Ctrl + V   Find Ctrl + F   Close Esc"), bar_of (r));
        x = bar_x (r, "Find Ctrl + F");
        r.type ({mouse (0, x, y), mouse (0, x, y, false)});
        check ("…a click on Find Ctrl + F opens it again", r.shows ("of 2") && bar_says (r, "Next Enter"), r.vt.all ());
        r.send (ESC);
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // narrow
        r = new Run ({}, {}, 40, 20);
        r.shows ("1 note");
        check ("a narrow window keeps the first hints and All keys F1, the rest left out",
               r.wait (() => bar_of (r) == " Open Enter" + string.nfill (17, ' ') + "All keys F1 ", 2), "\"%s\"".printf (bar_of (r)));
        r.resize (20, 20);
        check ("…narrower than that, the first hints from the left", r.wait (() => bar_of (r).chomp () == " Open Enter", 2),
               "\"%s\"".printf (bar_of (r)));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // the cheatsheet holds every key Notes takes
        fresh_notes ({"Ideas", "# Big ideas\nmore ideas here\n"});
        r = new Run ({"Ideas"}, {}, 200, 60);
        r.shows ("more ideas");
        r.type ({F1});
        r.shows ("MOUSE");
        var all = r.vt.all ();
        check ("every key: a card for each group (the list, writing, selecting and copying, finding, the mouse)",
               "THE LIST" in all && "WRITING" in all && "SELECTING AND COPYING" in all && "FINDING" in all && "MOUSE" in all
               && all.index_of ("THE LIST") < all.index_of ("WRITING"), all);
        int gx, gy;
        r.vt.find ("Keys", out gx, out gy);
        int cx, cy;
        r.vt.find ("THE LIST", out cx, out cy);
        int dx, dy;
        r.vt.find ("Open \u00b7", out dx, out dy);
        check ("…as Neovim's cheatsheet: Keys bright and bold, captions teal and bold, dots in border",
               gy == 1 && r.vt.look_at (gx, gy) == look ("bright", null, true) && r.vt.look_at (gx - 3, gy) == look ("teal")
               && r.vt.look_at (cx, cy) == look ("teal", null, true) && r.vt.look_at (dx, dy) == look ("fg")
               && r.vt.look_at (dx + 5, dy) == look ("border"), r.vt.row (1));
        var want = keys_in_source ({"notes/notes.vala", "notes/field.vala"});
        foreach (var k in new string[] {"Shift + an arrow", "Shift + Tab", "Shift + Enter", "Ctrl + Home", "Ctrl + End",
                                        "Ctrl + Backspace", "Ctrl + Delete", "Double click", "Wheel"})
            want += k;
        var missing = missing_keys (sheet_keys (r), want);
        check ("…every key Notes takes is in it (%d, read from notes.vala and field.vala)".printf (want.length),
               missing == "" && want.length > 20, "missing: " + missing);
        r.send (F1);
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }


    // ── The checks ──

    void commands () {
        var help = run_plain ({"--help"});
        check ("--help: its first sentence has notes as its subject, then how to run it",
               help.status == 0 && help.out_text.has_prefix ("notes writes and finds your notes, in the terminal.\n")
               && "notes NAME" in help.out_text && "notes FILE" in help.out_text, help.out_text);
        check ("--help names Shift + drag for the terminal's own selection, as the mouse is Notes'",
               "hold Shift" in help.out_text, help.out_text);
        check ("--help ends its keys with F1, which shows them all",
               "Esc goes back, and then closes Notes.\nF1 shows every key.\n" in help.out_text, help.out_text);
        var bad = run_plain ({"--nope"});
        check ("an option it doesn't take is refused: exit 2, why on stderr",
               bad.status == 2 && bad.err_text == "notes: --nope isn't an option it takes. See notes --help.\n",
               "%d %s".printf (bad.status, bad.err_text));
        var two = run_plain ({"Ideas", "Plan"});
        check ("two names are refused: exit 2", two.status == 2 && "one note at a time" in two.err_text,
               "%d %s".printf (two.status, two.err_text));
        var none = run_plain ({});
        check ("without a terminal it says it needs one: exit 1, nothing drawn",
               none.status == 1 && none.err_text == "notes: needs a terminal. Open it in kitty, or run it from one.\n"
               && none.out_text == "", "%d %s %s".printf (none.status, none.err_text, show (none.out_text)));
    }

    class Plain : Object {
        public int status;
        public string out_text = "";
        public string err_text = "";
    }

    /* bin/notes with its stdin from /dev/null and its output in pipes. */
    Plain run_plain (string[] args) {
        var r = new Plain ();
        string[] argv = {Path.build_filename (tree, "bin", "notes")};
        foreach (var a in args)
            argv += a;
        try {
            int st;
            Process.spawn_sync (tmp, argv, notes_env ("xterm-kitty"), (SpawnFlags) 0, null, out r.out_text, out r.err_text,
                                out st);
            r.status = Process.if_exited (st) ? Process.exit_status (st) : -1;
        } catch (SpawnError e) {
            r.status = -1;
            r.err_text = e.message;
        }
        return r;
    }

    /* The checks' own terminal: keys sent once it's gone are dropped, not tried for ever. */
    void gone_terminal () {
        var r = new Run ({});
        r.finish ();
        var t0 = get_monotonic_time ();
        r.send ("x");
        var took = (get_monotonic_time () - t0) / 1000;
        check ("the checks' terminal: once it's gone, what's sent to it is dropped at once", took < 2000, "%lld ms".printf (took));
    }

    /* The New note row chosen, and another program changes the folder: it stays chosen. */
    void new_row_kept () {
        fresh_notes ({});
        write_file (note_path ("Planner"), "days\n");
        var r = new Run ({});
        r.shows ("Planner");
        r.type ({"p", "l", "a", "n"});
        r.shows ("New note: plan");
        r.type ({UP});
        write_file (note_path ("My plans"), "from a sync\n");
        r.shows ("My plans", 3);
        r.type ({ENTER});
        r.shows ("\u2500");
        r.type ({"m", "i", "n", "e"});
        check ("the New note row stays chosen when another program adds a note: Enter still makes the new one",
               r.wait (() => read_file (note_path ("plan")) == "mine\n", 3) && read_file (note_path ("My plans")) == "from a sync\n"
               && read_file (note_path ("Planner")) == "days\n", r.vt.all ());
        r.finish ();
    }

    void empty_folder () {
        fresh_notes ({});
        DirUtils.remove (notes_dir);   // not there yet, as before the first note
        var r = new Run ({});
        var shown = r.shows ("No notes yet. Type a name, then press Enter.");
        int x, y;
        r.vt.find ("No notes yet", out x, out y);
        check ("no notes (the folder not there yet) shows the Empty state, muted", shown && r.vt.look_at (x, y) == look ("muted"),
               r.vt.all ());
        check ("the list is a Menu: a border_hi edge, rounded", r.vt.cells[0] == "\u256d" && r.vt.look_at (0, 0) == look ("border_hi"),
               r.vt.cells[0] + " " + show (r.vt.look_at (0, 0)));
        r.type ({ENTER, DELETE, "x"});
        check ("Enter and Delete with no note there do nothing", r.shows ("New note: x"), r.vt.all ());
        r.type ({BACKSPACE});
        r.shows ("No notes yet");
        r.type ({"G", "r", "o", "c", "e", "r", "i", "e", "s"});
        var row_new = r.shows ("New note: Groceries");
        r.type ({ENTER});
        var editing = r.shows ("Groceries") && r.vt.row (1).contains ("\u2500");
        r.type ({"m", "i", "l", "k"});
        var saved = r.wait (() => read_file (note_path ("Groceries")) == "milk\n", 3);
        check ("typing a name and Enter starts the note (its folder made); what's typed saves itself (with a line end)",
               row_new && editing && saved, show (read_file (note_path ("Groceries")) ?? "(none)") + " " + r.vt.all ());
        r.type ({ESC});
        var back = r.shows ("1 found");
        check ("Esc goes back to the list as it was, the note in it by its name",
               back && r.vt.row (3).contains ("Groceries") && !r.vt.all ().contains ("New note"), r.vt.all ());
        r.type ({ESC});
        r.shows ("1 note");
        r.type ({"a", "/", "b", ENTER});
        var refused = r.wait (() => r.vt.row (r.vt.h - 2).strip () != "", 2);
        r.type ({"\x7f"});
        check ("a note that couldn't be started: why, until the next key", refused && r.wait (() => r.vt.row (r.vt.h - 2).strip () == "", 2),
               r.vt.all ());
        r.type ({ESC});
        r.shows ("1 note");
        r.type ({".", "m", "d"});
        check ("a find with nothing to show, not even a new note, says so", r.shows ("No matches"), r.vt.all ());
        r.type ({ESC});
        r.shows ("1 note");
        r.type ({"T", "o", "d", "o", ENTER});
        var started = r.wait (() => FileUtils.test (note_path ("Todo"), FileTest.EXISTS), 2);
        r.type ({ESC});
        r.shows ("none found");
        check ("a note started and left empty leaves no file behind", started
               && !FileUtils.test (note_path ("Todo"), FileTest.EXISTS) && r.vt.row (3).contains ("New note: Todo"), r.vt.all ());
        r.type ({ESC, ESC});
        var closed = r.wait_end ();
        check ("Esc with nothing typed closes Notes, and the terminal is given back (the alternate screen left)",
               closed && r.exit_status () == 0 && r.vt.left_alt, "%s %d".printf (closed.to_string (), r.exit_status ()));
        r.finish ();
    }

    void the_list () {
        fresh_notes ({"Ideas", "# Big ideas\nmore\n", "work/Plan", "Plan for the week\n\nbeta gamma beta\n",
                      "Groceries", "# Groceries\nmilk\n"});
        var r = new Run ({}, {}, 80, 20);
        r.shows ("3 notes");
        var order = "%s|%s|%s".printf (r.vt.row (3), r.vt.row (4), r.vt.row (5));
        check ("the list: newest first, each by its name, the count in the search field",
               r.vt.row (3).contains ("Ideas") && !r.vt.row (3).contains ("Big") && r.vt.row (4).contains ("Plan")
               && !r.vt.row (4).contains ("for the week")
               && r.vt.row (5).contains ("Groceries") && r.vt.row (1).contains ("3 notes"), order);
        check ("…a note in a folder says so, muted", r.vt.row (4).contains ("work \u00b7 "), r.vt.row (4));
        int x, y;
        r.vt.find ("Ideas", out x, out y);
        check ("…the chosen row: the \u258e mark in accent on the selection, its title bright and bold",
               chosen_at (r, 3) && r.vt.look_at (1, 3) == look ("accent", "selection")
               && r.vt.look_at (x, y) == look ("bright", "selection", true), show (r.vt.look_at (x, y)));
        check ("…the search field: its glyph in teal, its placeholder muted", r.vt.look_at (2, 1) == look ("teal")
               && r.vt.row (1).contains ("Search\u2026"), r.vt.row (1));
        r.type ({DOWN, DOWN});
        check ("Down moves the chosen row", chosen_at (r, 5), r.vt.all ());
        r.type ({UP});
        check ("Up moves it back", chosen_at (r, 4), r.vt.all ());
        r.type ({HOME});
        check ("Home goes back to the first row", chosen_at (r, 3), r.vt.all ());
        r.type ({END});
        check ("End goes to the last", chosen_at (r, 5), r.vt.all ());
        r.type ({"b", "e", "t", "a"});
        var found = r.shows ("1 found");
        check ("typing searches the words in the notes: the count says what's found, the row the line it's in",
               found && r.vt.all ().contains ("beta gamma beta") && !r.vt.all ().contains ("Ideas"), r.vt.all ());
        check ("…and the first row starts a note of that name, with its glyph in accent",
               r.vt.row (3).contains ("New note: beta") && r.vt.look_at (2, 3) == look ("accent"), r.vt.row (3));
        check ("…the note found is chosen, so Enter opens it", chosen_at (r, 4), r.vt.all ());
        r.type ({ENTER});
        var opened = r.shows ("Plan for the week") && r.vt.row (0).contains ("Plan") && r.vt.row (0).contains ("work");
        int tx, ty;
        r.vt.find ("Plan", out tx, out ty);
        check ("Enter opens it: its name bold on the title line, its folder muted",
               opened && ty == 0 && r.vt.look_at (tx, 0) == look ("bright", null, true), r.vt.all ());
        r.type ({ESC});
        r.shows ("1 found");
        check ("Esc goes back to the list as it was", r.vt.row (1).contains ("beta"), r.vt.all ());
        r.type ({ESC});
        var cleared = r.shows ("3 notes");
        check ("Esc clears the search first", cleared && r.vt.row (1).contains ("Search\u2026"), r.vt.all ());
        r.type ({"i", "d", "e", "a", "s"});
        r.shows ("found");
        check ("a name that is a note's has no New note row", !r.vt.all ().contains ("New note"), r.vt.all ());
        r.type ({ESC});
        r.shows ("3 notes");

        // Delete removes a note, with Undo
        Posix.Stat before;
        Posix.stat (note_path ("Ideas"), out before);
        r.type ({DELETE});
        var gone = r.shows ("Removed Ideas");
        var trashed = FileUtils.test (Path.build_filename (tmp, "data", "Trash", "files", "Ideas.md"), FileTest.EXISTS);
        int ux, uy;
        r.vt.find ("Undo", out ux, out uy);
        check ("Delete removes the chosen note to the Trash; the status line says so (by its name), with Undo and its key",
               gone && trashed && !FileUtils.test (note_path ("Ideas"), FileTest.EXISTS) && uy == 18
               && r.vt.row (18).contains ("Ctrl + Z") && r.vt.look_at (ux, uy) == look ("subtle")
               && r.vt.row (1).contains ("2 notes"), r.vt.all ());
        r.type ({ctrl ('z')});
        var back = r.wait (() => FileUtils.test (note_path ("Ideas"), FileTest.EXISTS), 3) && r.shows ("3 notes");
        Posix.Stat after;
        Posix.stat (note_path ("Ideas"), out after);
        check ("Ctrl + Z puts it back, with its time (still the newest)",
               back && after.st_mtim.tv_sec == before.st_mtim.tv_sec && r.vt.row (3).contains ("Ideas")
               && !r.vt.all ().contains ("Removed"),
               "%lld, then %lld: %s".printf ((int64) before.st_mtim.tv_sec, (int64) after.st_mtim.tv_sec, r.vt.all ()));
        r.type ({DOWN, DELETE});
        r.shows ("Removed Plan");
        var was_gone = !FileUtils.test (note_path ("work/Plan"), FileTest.EXISTS);
        r.vt.find ("Undo", out ux, out uy);
        r.type ({mouse (0, ux, uy), mouse (0, ux, uy, false)});
        var clicked = r.wait (() => FileUtils.test (note_path ("work/Plan"), FileTest.EXISTS), 3);
        check ("a click on Undo does the same", was_gone && clicked, r.vt.all ());

        // another note has the removed one's name: said, and Undo waits for that to be put right
        r.type ({HOME, DELETE});
        r.shows ("Removed Ideas");
        write_file (note_path ("Ideas"), "another\n");
        r.type ({ctrl ('z')});
        var taken = r.shows ("Another note is called Ideas now");
        FileUtils.rename (note_path ("Ideas"), note_path ("Other"));
        r.type ({ctrl ('z')});
        check ("Undo with its name taken says so, and works once the other note is renamed",
               taken && r.wait (() => (read_file (note_path ("Ideas")) ?? "").has_prefix ("# Big ideas"), 2), r.vt.all ());

        // a note made or removed by another program shows by itself
        write_file (note_path ("From outside"), "hello\n");
        var came = r.shows ("From outside", 2);
        FileUtils.unlink (note_path ("From outside"));
        FileUtils.unlink (note_path ("Other"));
        check ("the list follows the folder: another program's note comes and goes without a key",
               came && r.wait (() => !r.vt.all ().contains ("From outside") && r.vt.row (1).contains ("3 notes"), 2), r.vt.all ());

        // the mouse: a click picks, a double click opens, the wheel scrolls
        r.settle ();
        r.type ({mouse (0, 10, 5), mouse (0, 10, 5, false)});
        check ("a click picks a row", chosen_at (r, 5), r.vt.all ());
        r.send (mouse (0, 10, 5));
        r.send (mouse (0, 10, 5, false));
        r.send (mouse (0, 10, 5));
        r.send (mouse (0, 10, 5, false));
        var dbl = r.shows ("milk") && r.vt.row (0).contains ("Groceries");
        check ("a double click opens it", dbl, r.vt.all ());
        r.type ({ESC});
        r.shows ("3 notes");
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // many notes: the wheel and Page Down
        string[] many = {};
        for (var i = 0; i < 40; i++) {
            many += "n%02d".printf (i);
            many += "Note %02d\n".printf (i);
        }
        fresh_notes (many);
        r = new Run ({}, {}, 80, 13);
        r.shows ("40 notes");
        r.type ({mouse (65, 10, 5), mouse (65, 10, 5)});
        check ("the wheel scrolls the list", r.wait (() => !r.vt.all ().contains ("n00") && r.vt.all ().contains ("n06"), 2),
               r.vt.all ());
        r.type ({PAGE_DOWN, PAGE_DOWN, PAGE_DOWN, PAGE_DOWN, PAGE_DOWN, PAGE_DOWN});
        check ("Page Down goes down a page at a time, to the end", r.shows ("n39", 2), r.vt.all ());
        r.type ({PAGE_UP, PAGE_UP, PAGE_UP, PAGE_UP, PAGE_UP, PAGE_UP, PAGE_UP});
        check ("Page Up goes back up", r.shows ("n00", 2), r.vt.all ());
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    void typing_and_keys () {
        Run r;
        var s = edit ("", {"H", "i", " ", "t", "h", "e", "r", "e"}, out r);
        check ("typing: a new note holds what's typed, ending in a line end", s == "Hi there\n", show (s ?? "(none)"));
        s = edit ("abc", {with (END, 5), "d"}, out r);
        check ("…a file without a line end at its end is saved without one", s == "abcd", show (s ?? "(none)"));
        s = edit ("one two three\n", {RIGHT, with (RIGHT, 2), with (RIGHT, 2), "X"}, out r);
        check ("Shift + Right selects; typing replaces the selection", s == "oX two three\n", show (s ?? "(none)"));
        s = edit ("one two three\n", {END, with (LEFT, 2), with (LEFT, 2), BACKSPACE}, out r);
        check ("Shift + Left selects back; Backspace takes the selection", s == "one two thr\n", show (s ?? "(none)"));
        s = edit ("one two three\n", {with (RIGHT, 5), with (RIGHT, 5), "!"}, out r);
        check ("Ctrl + Right moves by a word", s == "one two! three\n", show (s ?? "(none)"));
        s = edit ("one two three\n", {END, with (LEFT, 5), "_"}, out r);
        check ("Ctrl + Left moves back a word", s == "one two _three\n", show (s ?? "(none)"));
        s = edit ("one two three\n", {with (RIGHT, 6), "*"}, out r);
        check ("Ctrl + Shift + Right selects a word", s == "* two three\n", show (s ?? "(none)"));
        s = edit ("one\ntwo\n", {END, "1", HOME, "0"}, out r);
        check ("End and Home go to the row's ends", s == "0one1\ntwo\n", show (s ?? "(none)"));
        s = edit ("one\ntwo\nthree\n", {with (END, 5), "!", with (HOME, 5), "^"}, out r);
        check ("Ctrl + End and Ctrl + Home go to the note's ends", s == "^one\ntwo\nthree!\n", show (s ?? "(none)"));
        s = edit ("one\ntwo\nthree\n", {DOWN, DOWN, "3", UP, "2"}, out r);
        check ("Down and Up move by a row, keeping the column", s == "one\nt2wo\n3three\n", show (s ?? "(none)"));
        var many = new StringBuilder ();
        for (var i = 0; i < 60; i++)
            many.append ("line %d\n".printf (i));
        s = edit (many.str, {PAGE_DOWN, "P", PAGE_UP, "U"}, out r);
        var p_line = -1;
        var lines = (s ?? "").split ("\n");
        for (var i = 0; i < lines.length; i++)
            if ("P" in lines[i])
                p_line = i;
        check ("Page Down and Page Up move by a screen (20 rows of text here), keeping the column",
               s != null && s.has_prefix ("lUine 0\n") && p_line == 20 && lines[20] == "Pline 20",
               "P on line %d, %s".printf (p_line, show (lines[0])));
        s = edit ("one two\n", {END, BACKSPACE, BACKSPACE}, out r);
        check ("Backspace removes the character before", s == "one t\n", show (s ?? "(none)"));
        s = edit ("one two three\n", {END, "\033[127;5u"}, out r);
        check ("Ctrl + Backspace removes the word before", s == "one two \n", show (s ?? "(none)"));
        s = edit ("one two\n", {DELETE, DELETE}, out r);
        check ("Delete removes the character after (in the editor)", s == "e two\n", show (s ?? "(none)"));
        s = edit ("one two three\n", {"\033[3;5~"}, out r);
        check ("Ctrl + Delete removes the word after", s == " two three\n", show (s ?? "(none)"));
        s = edit ("- milk\n", {END, ENTER, "e", "g", "g", "s"}, out r);
        check ("Enter carries a list on", s == "- milk\n- eggs\n", show (s ?? "(none)"));
        s = edit ("1. one\n", {END, ENTER, ENTER, "x"}, out r);
        check ("…and Enter on an empty item ends it", s == "1. one\nx\n", show (s ?? "(none)"));
        s = edit ("- a\n- b\n", {DOWN, TAB}, out r);
        check ("Tab indents a list item", s == "- a\n  - b\n", show (s ?? "(none)"));
        s = edit ("- a\n  - b\n", {DOWN, SHIFT_TAB}, out r);
        check ("Shift + Tab outdents it", s == "- a\n- b\n", show (s ?? "(none)"));
        s = edit ("one\ntwo\n", {ctrl ('a'), "x"}, out r);
        check ("Ctrl + A selects all", s == "x\n", show (s ?? "(none)"));
        s = edit ("one two\n", {"a", "b", ctrl ('z')}, out r);
        check ("Ctrl + Z undoes", s == "one two\n", show (s ?? "(none)"));
        s = edit ("one two\n", {"a", "b", ctrl ('z'), ctrl ('y')}, out r);
        check ("Ctrl + Y redoes", s == "abone two\n", show (s ?? "(none)"));
        s = edit ("one two\n", {paste ("x\ny\n"), ctrl ('z')}, out r);
        var s2 = edit ("one two\n", {paste ("x\r\ny\n")}, out r);
        check ("a paste goes in whole, as text (its line ends as LF), and one Ctrl + Z takes it out",
               s == "one two\n" && s2 == "x\ny\none two\n", show (s ?? "(none)") + " / " + show (s2 ?? "(none)"));
        r = null;
        fresh_notes ({"Shopping", "milk\n", "Plan", "week\n"});
        r = new Run ({});
        r.shows ("2 notes");
        r.type ({paste ("Shop\nping")});
        check ("a paste in the list's search is one line", r.shows ("New note: Shop ping"), r.vt.all ());
        r.type ({ESC, ESC});
        r.wait_end ();
        r.finish ();
        s = edit ("one two\n", {paste ("\033[31mred\033[0m")}, out r);
        check ("…escapes inside a paste are text, never keys or colours", s == "\033[31mred\033[0mone two\n",
               show (s ?? "(none)"));
        string[] letters = {};
        foreach (var c in "bdeghijklmnopqrstuw".to_utf8 ())
            letters += ctrl (c);
        s = edit ("one two\n", letters, out r);
        check ("no other letter key does anything (DESIGN.md: nothing else gets a letter key)", s == "one two\n",
               show (s ?? "(none)") + " " + r.vt.all ());
    }

    void clipboard () {
        Run r;
        var s = edit ("one two\n", {with (RIGHT, 6), ctrl ('c')}, out r);
        check ("Ctrl + C puts the selection on the system clipboard (OSC 52)",
               r.vt.clipboard.length == 1 && r.vt.clipboard[0] == "one" && s == "one two\n",
               "%u %s".printf (r.vt.clipboard.length, r.vt.clipboard.length > 0 ? r.vt.clipboard[0] : ""));
        s = edit ("one two\n", {with (RIGHT, 6), ctrl ('x')}, out r);
        check ("Ctrl + X cuts it there", r.vt.clipboard.length == 1 && r.vt.clipboard[0] == "one" && s == " two\n",
               show (s ?? "(none)"));
        s = edit ("one two\n", {with (RIGHT, 6), ctrl ('c'), with (END, 5), ctrl ('v')}, out r);
        check ("Ctrl + V without Wayland pastes Notes' own copy", s == "one twoone\n", show (s ?? "(none)"));
        write_file (Path.build_filename (tmp, "bin", "wl-paste"),
                    "#!/bin/sh\n[ \"$1\" = --no-newline ] || exit 3\nprintf 'from the clipboard'\n");
        FileUtils.chmod (Path.build_filename (tmp, "bin", "wl-paste"), 0755);
        s = edit ("one\n", {ctrl ('v')}, out r, {"WAYLAND_DISPLAY=wayland-checks"});
        check ("Ctrl + V on Wayland pastes the system clipboard (wl-paste --no-newline)", s == "from the clipboardone\n",
               show (s ?? "(none)"));
        write_file (Path.build_filename (tmp, "bin", "wl-paste"), "#!/bin/sh\nsleep 5\n");
        var t0 = get_monotonic_time ();
        s = edit ("one\n", {with (RIGHT, 6), ctrl ('c'), END, ctrl ('v')}, out r, {"WAYLAND_DISPLAY=wayland-checks"});
        var took = (get_monotonic_time () - t0) / 1000;
        check ("…a wl-paste that doesn't answer is waited for a second at most, then Notes' own copy",
               s == "oneone\n" && took < 3500, "%s, %lld ms".printf (show (s ?? "(none)"), took));
        FileUtils.unlink (Path.build_filename (tmp, "bin", "wl-paste"));
    }

    void finding () {
        fresh_notes ({"Find", "alpha beta\ngamma beta\nBETA delta\n"});
        var r = new Run ({"Find"});
        r.shows ("alpha");
        r.type ({ctrl ('f')});
        var field = r.shows ("Find\u2026");
        r.type ({"b", "e", "t", "a"});
        var count = r.shows ("1 of 3");
        int x, y;
        r.vt.find ("beta", out x, out y);
        check ("Ctrl + F: a find field on the status line; typing finds as it goes, with a count",
               field && count && y == 2 && r.vt.look_at (x, y) == look ("fg", "accent_bg"), r.vt.all ());
        r.type ({ENTER});
        var second = r.shows ("2 of 3");
        r.type ({DOWN});
        var third = r.shows ("3 of 3");
        r.type ({UP});
        var back = r.shows ("2 of 3");
        check ("Enter and Down go to the next, Up to the one before (case left aside)", second && third && back,
               r.vt.row (22));
        r.type ({"x"});
        var none = r.shows ("none found");
        r.type ({BACKSPACE});
        r.shows ("of 3");
        r.type ({ESC});
        var closed = r.wait (() => !r.vt.all ().contains ("Find\u2026"));
        r.type ({ctrl ('c')});
        check ("…none found says so; Esc closes the field and keeps the match selected",
               none && closed && r.vt.clipboard.length == 1 && r.vt.clipboard[0] == "beta",
               "%u %s".printf (r.vt.clipboard.length, r.vt.all ()));
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    void markdown () {
        var md = "# H1\n## H2\n### H3\n#### H4\n##### H5\n###### H6\nsome **strong** and *emph*\n~~gone~~ x\n"
                 + "> quoted\n[label](https://u.example) `code`\n```\nblock\n```\n- item\n- [x] done\n- [ ] todo\n";
        fresh_notes ({"Md", md});
        var r = new Run ({"Md"}, {}, 80, 24);
        r.shows ("todo");
        string[,] want = {
            {"H1", "accent", "b", "heading 1 accent"}, {"H2", "magenta", "b", "heading 2 magenta"},
            {"H3", "teal", "b", "heading 3 teal"}, {"H4", "green", "b", "heading 4 green"},
            {"H5", "yellow", "b", "heading 5 yellow"}, {"H6", "red", "b", "heading 6 red"},
            {"strong", "bright", "b", "strong bright"}, {"emph", "fg", "", "emphasis no style at all"},
            {"gone", "comment", "s", "strikethrough comment, struck through"}, {"quoted", "subtle", "", "a quote subtle"},
            {"label", "teal", "", "a link teal"}, {"u.example", "overlay", "u", "its URL overlay, underlined"},
            {"code", "green", "", "inline code green"}, {"block", "fg", "", "a code block fg"},
            {"- item", "accent", "", "a list marker accent"}, {"[x]", "green", "", "a checked box green"},
            {"[ ]", "overlay", "", "an unchecked box overlay"}, {"some", "fg", "", "plain text fg"}};
        var wrong = "";
        for (var i = 0; i < want.length[0]; i++) {
            int x, y;
            if (!r.vt.find (want[i, 0], out x, out y)) {
                wrong += want[i, 0] + " not on screen; ";
                continue;
            }
            var w = look (want[i, 1], null, "b" in want[i, 2], "u" in want[i, 2], "s" in want[i, 2]);
            if (r.vt.look_at (x, y) != w)
                wrong += "%s (%s): %s, not %s; ".printf (want[i, 0], want[i, 3], show (r.vt.look_at (x, y)), show (w));
        }
        check ("Markdown in the theme's colours, as hyppuccin's Neovim draws it (each kind on screen)", wrong == "", wrong);
        var italic = r.raw.str.contains ("\033[3m") || Regex.match_simple ("\\x1b\\[[0-9;]*;3(;|m)", r.raw.str);
        check ("no italic, ever (DESIGN.md › Type)", !italic && r.raw.len > 100, "");

        // the theme changes while it runs: `rice apply` draws theme.ini again
        int hx, hy;
        r.vt.find ("H1", out hx, out hy);
        replace_theme (2);
        pal.reload ();
        var redrawn = r.wait (() => r.vt.look_at (hx, hy) == look ("accent", null, true), 4);
        check ("a theme change redraws Notes in the new colours, live", redrawn, show (r.vt.look_at (hx, hy)));
        replace_theme (1);
        pal.reload ();
        r.wait (() => r.vt.look_at (hx, hy) == look ("accent", null, true), 4);

        // a selection is drawn on the selection background
        r.type ({with (HOME, 5), with (RIGHT, 2), with (RIGHT, 2)});
        check ("a selection is drawn on the selection background",
               r.wait (() => r.vt.look_at (TEXT_X, 2) == look ("accent", "accent_bg", true), 2)
               && r.vt.look_at (TEXT_X + 2, 2) != look ("accent", "accent_bg", true), show (r.vt.look_at (TEXT_X, 2)));
        r.send (ESC);
        r.wait_end ();
        r.finish ();
        code ();
    }

    /* A file of code, opened by its path: its language's colours, and Enter only a line end. */
    void code () {
        var file = Path.build_filename (tmp, "hello.py");
        try {
            FileUtils.set_contents (file, "# said\ndef hello():\n    return \"words\"\n- 1");
        } catch (Error e) {
            check ("code: its file is written", false, e.message);
            return;
        }
        var r = new Run ({file}, {}, 80, 24);
        r.shows ("words");
        string[,] want = {{"# said", "comment"}, {"def", "magenta"}, {"hello():", "accent"}, {"return", "magenta"}, {"words", "green"}};
        var wrong = "";
        for (var i = 0; i < want.length[0]; i++) {
            int x, y;
            if (!r.vt.find (want[i, 0], out x, out y))
                wrong += want[i, 0] + " not on screen; ";
            else if (r.vt.look_at (x, y) != look (want[i, 1]))
                wrong += "%s: %s; ".printf (want[i, 0], show (r.vt.look_at (x, y)));
        }
        check ("a file of code has its language's colours (Python)", wrong == "", wrong);
        r.type ({"\033[1;5F"});   // Ctrl + End
        r.send (ENTER);
        r.send ("x = None");
        r.shows ("None");
        int nx = 0, ny = 0;
        r.vt.find ("None", out nx, out ny);
        var bold = r.vt.look_at (nx, ny) == look ("yellow_hi", null, true);
        r.send (ESC);
        r.wait_end ();
        r.finish ();
        string now = "";
        try {
            FileUtils.get_contents (file, out now);
        } catch (Error e) {
        }
        check ("…and what's typed in it is coloured, with no list carried on", bold && now.has_suffix ("\n- 1\nx = None"), show (now));

        // what Layout draws its own way: a tab to the next multiple of 4, a control character as its picture
        fresh_notes ({"Tabs", "a\tb\u0001c **d**\n"});
        r = new Run ({"Tabs"});
        r.shows ("b");
        r.type ({RIGHT, RIGHT, with (END, 2)});
        r.wait (() => r.vt.all ().contains ("**d**") && r.vt.look_at (TEXT_X, 2) != r.vt.look_at (TEXT_X + 5, 2), 2);
        int bx, by, dx, dy;
        var found_b = r.vt.find ("b\u2401", out bx, out by);
        r.vt.find ("d", out dx, out dy);
        check ("a tab is drawn to the next multiple of 4 cells, a control character as its picture; colours and selection go on",
               found_b && r.vt.row (2).has_prefix ("  1 a   b\u2401c **d**") && r.vt.look_at (bx, by) == look ("fg", "accent_bg")
               && r.vt.look_at (dx, dy) == look ("bright", "accent_bg", true), r.vt.row (2));
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    /* The line numbers, always there: one for each line, on its first row, the cursor's in
     * accent. They're beside the text and never in it. */
    void line_numbers () {
        var b = new StringBuilder ("first\nlong: a b c d e f g h i j k l m n o p q r s t u v w x y z end\n");
        for (var i = 3; i <= 99; i++)
            b.append ("line %d\n".printf (i));
        fresh_notes ({"Numbers", b.str});
        var r = new Run ({"Numbers"}, {}, 40, 14);
        r.shows ("line 9");
        check ("every line has its number, right-aligned, on its first row (a long line's next rows have none)",
               r.vt.row (2).has_prefix ("  1 first ") && r.vt.row (3).has_prefix ("  2 long: a b") && r.vt.row (4).has_prefix ("    ")
               && r.vt.cells[4 * 40 + TEXT_X] != " " && r.vt.row (5).has_prefix ("  3 line 3 "), r.vt.all ());
        int tx, ty;
        r.vt.find ("Numbers", out tx, out ty);
        check ("the text starts under the note's name", ty == 0 && tx == TEXT_X, "%d".printf (tx));
        check ("the cursor's line has its number in accent, bold; the others are muted",
               r.vt.look_at (2, 2) == look ("accent", null, true) && r.vt.look_at (2, 3) == look ("muted"),
               show (r.vt.look_at (2, 2)) + show (r.vt.look_at (2, 3)));
        r.type ({DOWN, DOWN});   // the long line, then its second row: still line 2
        check ("…and it goes with the cursor", r.wait (() => r.vt.look_at (2, 3) == look ("accent", null, true)
               && r.vt.look_at (2, 2) == look ("muted"), 2), show (r.vt.look_at (2, 3)));
        r.type ({mouse (0, 1, 5), mouse (0, 1, 5, false), "#"});
        check ("a click on a number goes to the start of its line", r.wait (() => r.vt.row (5).has_prefix ("  3 #line 3"), 2),
               r.vt.row (5));
        r.type ({with (END, 5)});
        check ("99 lines: two digits", r.wait (() => r.vt.all ().contains ("\n 98 line 98") && r.vt.all ().contains ("\n 99 line 99"), 2),
               r.vt.all ());
        r.type ({ENTER});
        check ("…and the 100th moves them all over by one", r.wait (() => r.vt.all ().contains ("\n  98 line 98")
               && r.vt.all ().contains ("\n 100"), 2), r.vt.all ());
        r.type ({ctrl ('a'), ctrl ('c')});
        r.wait (() => r.vt.clipboard.length >= 1, 2);
        check ("copying takes the text without them", r.vt.clipboard.length == 1
               && r.vt.clipboard[0] == b.str.replace ("line 3\n", "#line 3\n"),
               r.vt.clipboard.length > 0 ? show (r.vt.clipboard[0]) : "nothing copied");
        r.resize (15, 14);
        check ("a window too narrow for both leaves them out", r.wait (() => r.vt.row (2).has_prefix (" line "), 2), r.vt.all ());
        r.resize (16, 14);
        check ("…one cell wider has them", r.wait (() => Regex.match_simple ("^  [0-9]{2} line ", r.vt.row (2)), 2),
               r.vt.all ());
        r.send (ESC);
        r.send (ESC);
        r.wait_end ();
        r.finish ();
        check ("the note itself has none", (read_file (note_path ("Numbers")) ?? "").has_prefix ("first\nlong: a b"),
               show ((read_file (note_path ("Numbers")) ?? "")));
        r = new Run ({"Brand new"});
        check ("an empty note starts at 1", r.wait (() => r.vt.row (2).has_prefix ("  1  "), 3), r.vt.row (2));
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    void mouse_in_editor () {
        var lines = new StringBuilder ();
        for (var i = 0; i < 50; i++)
            lines.append ("row %02d text\n".printf (i));
        fresh_notes ({"Mouse", lines.str});
        var r = new Run ({"Mouse"}, {}, 40, 12);
        r.shows ("row 00");
        r.type ({mouse (0, TEXT_X + 4, 4), mouse (0, TEXT_X + 4, 4, false), "#"});   // screen row 4: line 2, byte 4
        var placed = r.wait (() => r.vt.all ().contains ("row #02"), 2);
        check ("a click places the cursor", placed, r.vt.all ());
        r.type ({mouse (0, TEXT_X, 5), mouse (32, TEXT_X + 6, 6), mouse (0, TEXT_X + 6, 6, false), ctrl ('c')});
        r.wait (() => r.vt.clipboard.length >= 1, 2);
        check ("a drag selects", r.vt.clipboard.length == 1 && r.vt.clipboard[0] == "row 03 text\nrow 04",
               r.vt.clipboard.length > 0 ? show (r.vt.clipboard[0]) : "nothing copied");
        r.type ({mouse (0, TEXT_X + 2, 3), mouse (0, TEXT_X + 2, 3, false), mouse (0, TEXT_X + 2, 3), mouse (0, TEXT_X + 2, 3, false),
                 ctrl ('c')});
        r.wait (() => r.vt.clipboard.length >= 2, 2);
        check ("a double click selects a word", r.vt.clipboard.length == 2 && r.vt.clipboard[1] == "row",
               r.vt.clipboard.length > 1 ? show (r.vt.clipboard[1]) : "nothing copied");
        r.type ({mouse (65, 5, 5), mouse (65, 5, 5)});
        check ("the wheel scrolls", r.wait (() => !r.vt.all ().contains ("row 00") && r.vt.all ().contains ("row 10"), 2),
               r.vt.all ());
        check ("…the cursor out of sight isn't drawn", r.wait (() => !r.vt.cursor_on, 2), "%d,%d".printf (r.vt.cx, r.vt.cy));
        r.type ({mouse (64, 5, 5), mouse (64, 5, 5)});
        check ("…both ways, the cursor back on its place", r.shows ("row 00", 2) && r.wait (() => r.vt.cursor_on, 2), r.vt.all ());
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    /* What's selected, on its background: not a cell more. */
    void selection_drawn () {
        var on = look ("fg", "accent_bg"), line_end = look (null, "accent_bg");
        fresh_notes ({"Marked", "a\tb\n" + string.nfill (34, 'x') + " \nab\nend\n"});
        var r = new Run ({"Marked"}, {}, 40, 12);
        r.shows ("end");
        r.type ({with (RIGHT, 2)});
        r.wait (() => r.vt.look_at (TEXT_X, 2) == on, 2);
        check ("a letter selected before a tab: the tab isn't", r.vt.look_at (TEXT_X, 2) == on && r.vt.look_at (TEXT_X + 1, 2) != on,
               show (r.vt.look_at (TEXT_X, 2)) + " " + show (r.vt.look_at (TEXT_X + 1, 2)));
        r.type ({ctrl ('a')});
        r.wait (() => r.vt.look_at (TEXT_X, 4) == on, 2);
        string[] edge = {r.vt.look_at (38, 3), r.vt.look_at (39, 3), r.vt.look_at (TEXT_X + 2, 4), r.vt.look_at (TEXT_X + 3, 4)};
        check ("all selected: a line's end is one cell more, and a full row's leaves the window's last cell clear",
               edge[0] == on && edge[1] != line_end && edge[2] == line_end && edge[3] != line_end,
               show (string.joinv (" | ", edge)));
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    void resize () {
        fresh_notes ({"Wide", "a b c d e f g h i j k l m n o p q r s t u v w x y z end\n"});
        var r = new Run ({"Wide"}, {}, 80, 24);
        r.shows ("end");
        var one_row = r.vt.row (2).contains ("end");
        check ("a note opens with the cursor at its start", r.wait (() => r.vt.cursor_on && r.vt.cx == TEXT_X && r.vt.cy == 2, 2),
               "%s %d,%d".printf (r.vt.cursor_on ? "shown" : "hidden", r.vt.cx, r.vt.cy));
        r.resize (30, 10);
        var wrapped = r.wait (() => r.vt.row (2).contains ("a b") && r.vt.row (3).strip () != "" && r.vt.all ().contains ("end"), 3);
        check ("a resize lays everything out again: the text wraps to the new width, the Key bar on the last row",
               one_row && wrapped && r.vt.row (1).contains ("\u2500") && r.vt.row (9).contains ("All keys F1"), r.vt.all ());
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // the line it's on stays in view; one the wheel left behind doesn't pull the view back
        var b = new StringBuilder ();
        for (var i = 1; i <= 60; i++)
            b.append ("line %d, long enough to wrap in a small window\n".printf (i));
        fresh_notes ({"Long", b.str});
        r = new Run ({"Long"}, {}, 80, 24);
        r.shows ("line 1,");
        r.type ({with (END, 5)});
        r.shows ("60 line 60,");
        r.resize (30, 10);
        check ("a smaller window keeps the line it's on in view, the cursor on it", r.wait (() => r.vt.row (6).contains (" 60 line 60,")
               && r.vt.cursor_on && r.vt.cy == 7, 3),
               "%d,%d %s".printf (r.vt.cx, r.vt.cy, r.vt.all ()));
        r.resize (80, 24);
        check ("…and a bigger one again, full to its last row", r.wait (() => r.vt.row (21).contains (" 60 line 60,")
               && r.vt.row (2).contains (" 41 line 41,"), 3), r.vt.all ());
        for (var i = 0; i < 8; i++)
            r.type ({mouse (64, 5, 5)});   // up 24 rows: past the cursor's
        r.wait (() => r.vt.row (2).contains (" 17 line 17,"), 2);
        r.resize (30, 10);
        check ("scrolled away from the cursor, a new size keeps the same text at the top",
               r.wait (() => r.vt.row (2).contains (" 17 line 17,") && r.vt.row (3).has_prefix ("    "), 3), r.vt.all ());
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    void disk_changes () {
        // nothing unsaved here: the note reloads quietly
        fresh_notes ({"Shared", "first\nsecond\n"});
        var r = new Run ({"Shared"});
        r.shows ("second");
        r.type ({DOWN, END});
        write_file (note_path ("Shared"), "first\nsecond, changed in Neovim\n");
        var reloaded = r.shows ("changed in Neovim");
        r.type ({"!"});
        var kept_place = r.wait (() => read_file (note_path ("Shared")) == "first\nsecond!, changed in Neovim\n", 3);
        check ("a change on disk by someone else reloads quietly, the cursor kept where it was",
               reloaded && kept_place && !r.vt.row (22).contains ("elsewhere"), show (read_file (note_path ("Shared")) ?? ""));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // unsaved changes here too: both are kept
        fresh_notes ({"Shared", "first\n"});
        r = new Run ({"Shared"});
        r.shows ("first");
        r.type ({"x"});   // read before theirs is there
        write_file (note_path ("Shared"), "theirs\n");
        var said = r.shows ("Both are kept");
        var aside = Path.build_filename (notes_dir, "Shared (changed elsewhere).md");
        check ("a change on disk while there are changes here keeps both: yours saves, theirs goes beside it",
               said && read_file (note_path ("Shared")) == "xfirst\n" && read_file (aside) == "theirs\n",
               "%s / %s / %s".printf (show (read_file (note_path ("Shared")) ?? ""), show (read_file (aside) ?? "(none)"),
                                      r.vt.row (22)));
        check ("…and the status line says so, in yellow", r.vt.row (22).contains ("Shared (changed elsewhere).")
               && r.vt.look_at (1, 22) == look ("yellow"), r.vt.row (22));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // what another program wrote isn't text: it's never written over
        const uint8[] BYTES = {'c', 'a', 'f', 0xe9, 0, 'x', '\n'};
        fresh_notes ({"Shared", "first\n"});
        r = new Run ({"Shared"});
        r.shows ("first");
        write_bytes (note_path ("Shared"), BYTES);
        var told = r.shows ("isn't plain text");
        r.type ({"x"});
        r.shows ("Both are kept");
        check ("a note that another program made something else than text is said, and kept aside when yours saves",
               told && holds (aside, BYTES) && read_file (note_path ("Shared")) == "xfirst\n", r.vt.row (22));
        r.type ({"y"});
        write_bytes (note_path ("Shared"), BYTES);
        r.wait (() => FileUtils.test (Path.build_filename (notes_dir, "Shared (changed elsewhere 2).md"), FileTest.EXISTS));
        check ("…with changes here not saved yet too", holds (Path.build_filename (notes_dir, "Shared (changed elsewhere 2).md"), BYTES)
               && r.wait (() => read_file (note_path ("Shared")) == "xyfirst\n"), r.vt.row (22));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // removed elsewhere: the next change brings it back, as it was
        fresh_notes ({"Shared", "first\n"});
        FileUtils.chmod (note_path ("Shared"), 0640);
        r = new Run ({"Shared"});
        r.shows ("first");
        FileUtils.unlink (note_path ("Shared"));
        var gone = r.shows ("was removed elsewhere");
        r.type ({"x"});
        var came_back = r.wait (() => read_file (note_path ("Shared")) == "xfirst\n");
        Posix.Stat st;
        Posix.stat (note_path ("Shared"), out st);
        check ("a note removed elsewhere is said; the next change brings it back with its permissions, and the status line goes quiet",
               gone && came_back && (st.st_mode & 0777) == 0640 && r.wait (() => r.vt.row (22).strip () == "", 2),
               "%o %s".printf ((uint) (st.st_mode & 0777), r.vt.row (22)));

        // only touched: nothing reloads, so Undo is still there; emptied: a new note's line end
        set_mtime (note_path ("Shared"), 1700000000);
        r.wait (() => false, 0.8);
        r.type ({ctrl ('z')});
        check ("a note another program only touched keeps its Undo", r.wait (() => read_file (note_path ("Shared")) == "first\n", 2),
               show (read_file (note_path ("Shared")) ?? ""));
        write_file (note_path ("Shared"), "");
        r.wait (() => !r.vt.all ().contains ("first"), 2);
        r.type ({"n"});
        check ("a note emptied elsewhere starts again as a new one: what's typed ends in a line end",
               r.wait (() => read_file (note_path ("Shared")) == "n\n", 2), show (read_file (note_path ("Shared")) ?? ""));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // removed elsewhere with changes here not saved yet: yours brings it back
        fresh_notes ({"Shared", "first\n"});
        FileUtils.chmod (note_path ("Shared"), 0640);
        r = new Run ({"Shared"});
        r.shows ("first");
        r.type ({"x"});
        FileUtils.unlink (note_path ("Shared"));
        var brought = r.shows ("Shared was removed elsewhere. Your text brought it back.");
        Posix.stat (note_path ("Shared"), out st);
        check ("a note removed elsewhere with changes here not saved yet comes back with them, and its permissions; it's said",
               brought && read_file (note_path ("Shared")) == "xfirst\n" && (st.st_mode & 0777) == 0640
               && r.vt.look_at (1, 22) == look ("yellow"),
               "%s %o %s".printf (show (read_file (note_path ("Shared")) ?? "(none)"), (uint) (st.st_mode & 0777), r.vt.row (22)));
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    /* Files and folders locked by their permissions (which don't stop root). */
    void locked_files () {
        // it can't be read at all: nothing is written over it, and yours stays in the editor
        var aside = Path.build_filename (notes_dir, "Shared (changed elsewhere).md");
        fresh_notes ({"Shared", "first\n"});
        var r = new Run ({"Shared"});
        r.shows ("first");
        write_file (note_path (".new"), "theirs\n");
        FileUtils.chmod (note_path (".new"), 0);
        FileUtils.rename (note_path (".new"), note_path ("Shared"));
        r.shows ("Couldn't read Shared.md");
        r.type ({"x"});
        var refused = r.shows ("Couldn't copy Shared.md (permission denied).");
        FileUtils.chmod (note_path ("Shared"), 0644);
        check ("a note that can't be read any more isn't written over; once it can, both are kept",
               refused && r.shows ("Both are kept") && read_file (aside) == "theirs\n" && read_file (note_path ("Shared")) == "xfirst\n",
               r.vt.row (22));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // yours can't be saved after the other version was kept: it's kept once, not at each try
        fresh_notes ({});
        var far = Path.build_filename (tmp, "far");
        write_file (far + "/real.md", "first\n");
        FileUtils.symlink (far + "/real.md", note_path ("Shared"));
        r = new Run ({"Shared"});
        r.shows ("first");
        FileUtils.chmod (far, 0555);
        r.type ({"x"});
        write_file_in_place (far + "/real.md", "theirs\n");
        r.shows ("Couldn't save");
        r.settle (1300);
        r.wait (() => false, 1.3);
        var copies = 0;
        try {
            var d = Dir.open (notes_dir);
            string? e;
            while ((e = d.read_name ()) != null)
                if ("changed elsewhere" in e)
                    copies++;
        } catch (FileError e) {
        }
        FileUtils.chmod (far, 0755);
        check ("a save that keeps failing keeps the other version once, and says where once it's saved",
               copies == 1 && r.shows ("Both are kept") && read_file (aside) == "theirs\n" && read_file (far + "/real.md") == "xfirst\n",
               "%d copies, %s".printf (copies, r.vt.row (22)));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        // a read-only note: Notes asks before it changes
        fresh_notes ({"Locked", "first\n"});
        FileUtils.chmod (note_path ("Locked"), 0444);
        r = new Run ({"Locked"});
        r.shows ("first");
        r.type ({"x", "x"});   // as a held key does
        var asks = r.shows ("Locked is read-only. Change it? Press x again");
        r.wait (() => false, 1);
        check ("a read-only note asks before it changes, and a held key isn't a yes",
               asks && read_file (note_path ("Locked")) == "first\n" && !r.vt.all ().contains ("xfirst")
               && r.vt.row (23).contains ("Keep Esc"), r.vt.all ());
        r.type ({ESC});
        var let_go = r.wait (() => !r.vt.all ().contains ("read-only")) && r.vt.all ().contains ("first");
        r.type ({"q"});
        r.shows ("Change it? Press q again");
        check ("…left alone, it stops asking by itself", r.wait (() => !r.vt.all ().contains ("read-only"), 6), r.vt.row (22));
        r.type ({RIGHT});
        r.type ({"y"});
        var again = r.shows ("Change it? Press y again");
        r.wait (() => false, 1);
        r.type ({"y"});
        r.shows ("fyirst");
        r.type ({"z"});
        check ("…Esc keeps it as it is, the same key again changes it, and it's asked once",
               let_go && again && r.wait (() => read_file (note_path ("Locked")) == "fyzirst\n"), r.vt.all ());
        Posix.Stat locked_st;
        Posix.stat (note_path ("Locked"), out locked_st);
        check ("…and it's still read-only", ((uint) locked_st.st_mode & 0777) == 0444, "%o".printf ((uint) locked_st.st_mode & 0777));
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    void failed_save () {
        fresh_notes ({"Locked", "text\n"});
        var r = new Run ({"Locked"});
        r.shows ("text");
        FileUtils.chmod (notes_dir, 0555);
        r.type ({"a"});
        var said = r.shows ("Couldn't save Locked.md", 3);
        int x, y;
        r.vt.find ("Couldn't save", out x, out y);
        check ("a save that fails keeps the text in the editor; the status line says why and what to do, in red",
               said && y == 22 && r.vt.look_at (x, y) == look ("red") && r.vt.row (22).contains ("permission denied")
               && r.vt.row (22).contains ("writable"), r.vt.row (22));
        r.type ({ESC});
        r.settle (200);
        check ("…Esc asks nothing and leaves nothing: Notes stays on the note", !r.ended && r.vt.all ().contains ("atext"),
               r.vt.all ());
        FileUtils.chmod (notes_dir, 0755);
        var saved = r.wait (() => read_file (note_path ("Locked")) == "atext\n", 3);
        var quiet = r.wait (() => !r.vt.row (22).contains ("Couldn't"), 2);
        check ("…once the folder is writable it saves by itself, and the status line goes quiet", saved && quiet,
               r.vt.row (22));
        r.type ({"b"});
        check ("…and the next change saves as ever", r.wait (() => read_file (note_path ("Locked")) == "abtext\n", 3),
               show (read_file (note_path ("Locked")) ?? ""));
        r.send (ESC);
        r.wait_end ();
        r.finish ();

        fresh_notes ({"No space quota", "text\n"});
        r = new Run ({"No space quota"});
        r.shows ("text");
        FileUtils.chmod (notes_dir, 0555);
        r.type ({"a"});
        check ("what to do goes by the reason, whatever the note is called", r.shows ("Make its folder writable.", 3), r.vt.row (22));
        FileUtils.chmod (notes_dir, 0755);
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }

    void signals () {
        fresh_notes ({"Sig", "start\n"});
        var r = new Run ({"Sig"});
        r.shows ("start");
        Posix.termios during;
        Posix.tcgetattr (r.slave, out during);
        r.send ("unsaved ");
        r.shows ("unsaved start");
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.TERM);
        var ended = r.wait_end ();
        Posix.termios after;
        Posix.tcgetattr (r.slave, out after);
        check ("SIGTERM saves the note at once", read_file (note_path ("Sig")) == "unsaved start\n",
               show (read_file (note_path ("Sig")) ?? ""));
        check ("…and gives the terminal back: its modes, the alternate screen left, the cursor shown",
               ended && (during.c_lflag & Posix.ICANON) == 0 && (after.c_lflag & Posix.ICANON) != 0
               && (after.c_lflag & Posix.ECHO) != 0 && r.vt.left_alt && r.raw.str.has_suffix ("\033[?1049l"),
               "ended %s, lflag %x".printf (ended.to_string (), (uint) after.c_lflag));
        r.finish ();

        fresh_notes ({"Sig", "start\n"});
        r = new Run ({"Sig"});
        r.shows ("start");
        r.send ("closed ");
        r.shows ("closed start");
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.HUP);
        r.wait_end ();
        check ("SIGHUP (the window closed) saves it too", read_file (note_path ("Sig")) == "closed start\n",
               show (read_file (note_path ("Sig")) ?? ""));
        r.finish ();

        // a closed window can bring two, the second before the first is dealt with
        var kept = 0;
        for (var i = 0; i < 8; i++) {
            fresh_notes ({"Sig", "start\n"});
            r = new Run ({"Sig"});
            r.shows ("start");
            r.send ("twice ");
            r.shows ("twice start");
            Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.HUP);
            Thread.usleep (100 * i * i);
            for (var k = 0; k < 40; k++) {
                Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.HUP);
                Thread.usleep (50);
            }
            r.wait_end ();
            if (read_file (note_path ("Sig")) == "twice start\n")
                kept++;
            r.finish ();
        }
        check ("…and so does a SIGHUP that comes again and again", kept == 8, @"$kept of 8");

        r = new Run ({"Begun"});
        r.shows ("Begun");
        r.settle (20);
        var begun = FileUtils.test (note_path ("Begun"), FileTest.EXISTS);
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.HUP);
        r.wait_end ();
        check ("…and a note only started, still empty, leaves no file", begun && !FileUtils.test (note_path ("Begun"), FileTest.EXISTS),
               "begun %s, ended %s: %d".printf (begun.to_string (), r.ended.to_string (), r.exit_status ()));
        r.finish ();

        // ended while another program's change is there too, not looked at yet
        fresh_notes ({"Sig", "start\n"});
        r = new Run ({"Sig"});
        r.shows ("start");
        r.type ({"x"});
        write_file (note_path ("Sig"), "theirs\n");
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.TERM);
        r.wait_end ();
        var aside = read_file (note_path ("Sig (changed elsewhere)"));
        check ("SIGTERM with the note changed elsewhere too: both are kept",
               read_file (note_path ("Sig")) == "xstart\n" && aside == "theirs\n",
               "%s / %s".printf (show (read_file (note_path ("Sig")) ?? "(none)"), show (aside ?? "(none)")));
        r.finish ();
    }

    /* A note that can't be saved when Notes is ended: kept in the state folder, and said. */
    void unsaved_at_the_end () {
        fresh_notes ({"Sig", "start\n"});
        var r = new Run ({"Sig"});
        r.shows ("start");
        FileUtils.chmod (notes_dir, 0555);
        r.send ("kept ");
        r.shows ("kept start");
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.TERM);
        r.wait_end ();
        FileUtils.chmod (notes_dir, 0755);
        string? kept = null;
        try {
            var d = Dir.open (Path.build_filename (tmp, "state", "rice", "notes-unsaved"));
            string? e;
            while ((e = d.read_name ()) != null)
                if (e.has_prefix ("Sig "))
                    kept = read_file (Path.build_filename (tmp, "state", "rice", "notes-unsaved", e));
        } catch (FileError e) {
        }
        var said = r.errors ();
        check ("SIGTERM: a note that can't be saved then is kept in ~/.local/state/rice/notes-unsaved, and stderr says where",
               kept == "kept start\n" && "couldn't save" in said && "notes-unsaved" in said && read_file (note_path ("Sig")) == "start\n",
               "%s / %s".printf (show (kept ?? "(none)"), said));
        r.finish ();
        var long_name = string.nfill (245, 'n');   // with .md, as long as a name may be
        fresh_notes ({long_name, "start\n"});
        r = new Run ({long_name});
        r.shows ("start");
        FileUtils.chmod (notes_dir, 0555);
        r.send ("kept ");
        r.shows ("kept start");
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.TERM);
        r.wait_end ();
        FileUtils.chmod (notes_dir, 0755);
        kept = null;
        try {
            var d = Dir.open (Path.build_filename (tmp, "state", "rice", "notes-unsaved"));
            string? e;
            while ((e = d.read_name ()) != null)
                if (e.has_prefix ("nnnn"))
                    kept = read_file (Path.build_filename (tmp, "state", "rice", "notes-unsaved", e));
        } catch (FileError e) {
        }
        check ("…also one whose name is as long as a name may be", kept == "kept start\n", r.errors ());
        r.finish ();
    }

    void console_look () {
        fresh_notes ({"Ideas", "# Ideas\n"});
        var r = new Run ({}, {}, 80, 24, "plain", "linux");
        r.shows ("1 note");
        var truecolor = r.raw.str.contains ("38;2;");
        check ("the Linux console: square corners, plain marks for glyphs, 16 colours",
               r.vt.cells[0] == "\u250c" && r.vt.cells[82] == "/" && !truecolor && !r.raw.str.contains ("38;5;")
               && Regex.match_simple ("^\\x1b\\[0;(3|9)[0-7]m$", r.vt.look_at (0, 0)),
               "%s %s %s".printf (r.vt.cells[0], r.vt.cells[82], show (r.vt.look_at (0, 0))));
        r.type ({"\x1b"});   // a lone Esc: the console sends the byte alone
        r.type ({"\x1b"});
        var closed = r.wait_end ();
        check ("…and its plain keys work: Esc on its own closes", closed, r.vt.all ());
        r.finish ();

        // 16 colours where the terminal doesn't say it has more
        fresh_notes ({"Ideas", "# Ideas\n"});
        r = new Run ({"Ideas"}, {"COLORTERM="}, 80, 24, "tmux", "xterm-256color");
        r.shows ("Ideas");
        check ("16 colours without truecolor (no COLORTERM): no 24-bit or 256-colour escapes",
               !r.raw.str.contains ("38;2;") && !r.raw.str.contains ("38;5;") && r.raw.str.contains ("\033[0;"), "");
        r.send ("\x1b");
        r.wait_end ();
        r.finish ();

        // GLib's warnings (a theme.ini that lacks a setting) never reach the screen: said after
        var theme = Path.build_filename (root, "desktop", "theme.ini");
        var whole = read_file (theme) ?? "";
        write_file (theme, whole.replace ("[glass]\n", "[nothing]\n"));
        r = new Run ({"Ideas"}, {}, 80, 24, "kitty", "xterm-kitty", true);   // stderr on the terminal, as in kitty
        r.shows ("Ideas");
        r.send (ESC);
        r.wait_end ();
        r.pump ();
        write_file (theme, whole);
        var left = r.raw.str.last_index_of ("\033[?1049l");
        var during = left >= 0 ? r.raw.str.substring (0, left) : r.raw.str;
        var after = left >= 0 ? r.raw.str.substring (left) : "";
        check ("GLib's warnings never spoil the screen: they're said on stderr once Notes has closed",
               left >= 0 && !during.contains ("glass") && "theme.ini has no glass" in after && !("Found default" in after),
               show (after));
        r.finish ();

        // tmux: modifyOtherKeys, Ctrl + Z as CSI 27;5;122~
        fresh_notes ({"Keys", "one\n"});
        r = new Run ({"Keys"}, {}, 80, 24, "tmux", "tmux-256color");
        r.shows ("one");
        r.type ({"a", "\033[27;5;122~", "b"});
        r.send ("\x1b");
        r.wait_end ();
        check ("inside tmux its keys work too (Ctrl + Z as modifyOtherKeys sends it)", read_file (note_path ("Keys")) == "bone\n",
               show (read_file (note_path ("Keys")) ?? ""));
        r.finish ();
    }

    void paths_and_names () {
        var file = Path.build_filename (tmp, "elsewhere", "todo.txt");
        write_file (file, "a file\n");
        var r = new Run ({file});
        var shown = r.shows ("a file") && r.vt.row (0).contains ("todo.txt") && r.vt.row (0).contains ("elsewhere");
        r.type ({END, "!"});
        r.send (ESC);
        var ended = r.wait_end ();
        check ("notes FILE edits a file wherever it is; Esc saves it and closes Notes",
               shown && ended && r.exit_status () == 0 && read_file (file) == "a file!\n", r.vt.all ());
        r.finish ();

        fresh_notes ({"Ideas", "idea\n"});
        r = new Run ({"ideas.md"});
        var named = r.shows ("idea") && r.vt.row (0).contains ("Ideas");
        r.send (ESC);
        r.wait_end ();
        check ("notes NAME opens the note of that name (.md and its case left aside)", named, r.vt.all ());
        r.finish ();

        r = new Run ({"Brand new"});
        r.shows ("Brand new");
        r.send (ESC);
        r.wait_end ();
        check ("notes NAME left empty leaves no file", !FileUtils.test (note_path ("Brand new"), FileTest.EXISTS), "");
        r.finish ();

        FileUtils.symlink ("not made yet.md", note_path ("Linked"));
        r = new Run ({"Linked"});
        var opened = r.shows ("Linked");
        r.send (ESC);
        r.wait_end ();
        check ("a name that's a link to a file not made yet opens; left empty, the link is still there",
               opened && r.exit_status () == 0 && FileUtils.test (note_path ("Linked"), FileTest.IS_SYMLINK), r.errors ());
        r.finish ();

        var bin = new Run ({"/no/such/folder/x.md"});
        bin.shows ("x");
        bin.send (ESC);
        bin.wait_end ();
        check ("a new file's path left empty is never made", !FileUtils.test ("/no/such/folder", FileTest.EXISTS)
               && bin.exit_status () == 0, bin.errors ());
        bin.finish ();

        fresh_notes ({"work/Plan", "in the notes folder\n"});
        var here = Path.build_filename (tmp, "work");
        DirUtils.create_with_parents (here, 0755);
        var rel = new Run ({"work/Plan"});
        var as_path = rel.shows ("Plan") && !rel.vt.all ().contains ("in the notes folder");
        rel.type ({"x"});
        rel.send (ESC);
        rel.wait_end ();
        check ("a / makes it a path from where Notes runs, even when a note has that name",
               as_path && read_file (Path.build_filename (here, "Plan")) == "x\n"
               && read_file (note_path ("work/Plan")) == "in the notes folder\n", rel.vt.all ());
        rel.finish ();
        FileUtils.remove (Path.build_filename (here, "Plan"));
        DirUtils.remove (here);
    }

    void speed () {
        var big = new StringBuilder ();
        for (var i = 0; i < 2000; i++)
            big.append (i % 10 == 0 ? "## Heading %d\n".printf (i) : "Some **text** with `code` and a [link](https://x.org) %d\n".printf (i));
        fresh_notes ({"Big", big.str});
        var r = new Run ({"Big"}, {}, 120, 40);
        r.shows ("Heading 0");
        r.type ({with (END, 5), UP, UP});
        // the best of three goes: another program's busy moment isn't Notes' time
        var frames = 0;
        int64 median = int64.MAX, slowest = 0;
        for (var go = 0; go < 3 && (go == 0 || median >= 5000); go++) {
            int64[] times = {};
            for (var i = 0; i < 40; i++) {
                var t0 = get_monotonic_time ();
                r.send (i % 2 == 0 ? "x" : BACKSPACE);
                if (!r.next_frame (2))
                    break;
                times += get_monotonic_time () - t0;
                r.settle (10);
            }
            frames = times.length;
            if (frames < 40)
                break;
            for (var i = 1; i < times.length; i++)
                for (var j = i; j > 0 && times[j - 1] > times[j]; j--) {
                    var t = times[j];
                    times[j] = times[j - 1];
                    times[j - 1] = t;
                }
            if (times[20] < median) {
                median = times[20];
                slowest = times[39];
            }
        }
        check ("typing in a 2,000-line note stays instant: under 5 ms a key, from the key to its frame",
               frames == 40 && median < 5000, "%d frames, median %lld µs, slowest %lld µs".printf (frames, median, slowest));
        stdout.printf ("# speed: median %lld µs, slowest %lld µs a key in 2,000 lines\n", median, slowest);
        r.send (ESC);
        r.wait_end ();
        r.finish ();
    }


    // ── quicknote.sh: the quick note, written in Notes ──

    /* The stand-in kitty's side: notes-test --kitty ARGS… runs what kitty would (after
     * --class and --title) in a pseudo-terminal, types $QN_KEYS (base64) into it once it
     * has drawn, and ends as it ends. */
    int kitty_main (string[] args) {
        string[] cmd = {};
        for (var i = 2; i < args.length; i++) {
            if ((args[i] == "--class" || args[i] == "--title") && i + 1 < args.length) {
                i++;
                continue;
            }
            cmd += args[i];
        }
        var log = Environment.get_variable ("QN_LOG");
        if (log != null) {
            var f = FileStream.open (log, "a");
            f.puts (string.joinv (" | ", cmd) + "\n");
        }
        tmp = Environment.get_variable ("QN_TMP") ?? "/tmp";
        tree = "";
        var master = Posix.posix_openpt (Posix.O_RDWR | Posix.O_NOCTTY);
        Posix.grantpt (master);
        Posix.unlockpt (master);
        var slave = Posix.open (Posix.ptsname (master), Posix.O_RDWR | Posix.O_NOCTTY);
        Posix.fcntl (master, Posix.F_SETFL, Posix.fcntl (master, Posix.F_GETFL) | Posix.O_NONBLOCK);
        var ws = new ushort[4];
        ws[0] = 24;
        ws[1] = 80;
        Posix.ioctl (master, TIOCSWINSZ, ws);
        Pid pid;
        try {
            Process.spawn_async_with_fds (null, cmd, null, SpawnFlags.DO_NOT_REAP_CHILD | SpawnFlags.SEARCH_PATH, () => {
                Posix.setsid ();
                Posix.ioctl (0, TIOCSCTTY, 0);
            }, out pid, slave, slave, 2);
        } catch (SpawnError e) {
            printerr ("kitty (stand-in): %s\n", e.message);
            return 1;
        }
        var vt = new Vt (80, 24, "kitty");
        var keys = (string) Base64.decode (Environment.get_variable ("QN_KEYS") ?? "");
        var typed = false;
        var drawn_at = (int64) 0;
        var end = get_monotonic_time () + 10 * TimeSpan.SECOND;
        var buf = new uint8[65536];
        int status = 0;
        while (get_monotonic_time () < end) {
            var n = Posix.read (master, buf, buf.length);
            if (n > 0) {
                vt.feed (buf[0:(int) n]);
                if (drawn_at == 0 && vt.alt)
                    drawn_at = get_monotonic_time ();
            }
            if (vt.replies.len > 0) {
                Posix.write (master, vt.replies.str, vt.replies.len);
                vt.replies.truncate (0);
            }
            if (!typed && drawn_at != 0 && get_monotonic_time () - drawn_at > 150000) {
                foreach (var piece in keys.split ("\x01")) {   // \x01 between keys: each its own read
                    Posix.write (master, piece, piece.length);
                    Thread.usleep (20000);
                }
                typed = true;
            }
            if (Posix.waitpid ((Posix.pid_t) pid, out status, Posix.WNOHANG) == (Posix.pid_t) pid)
                return Process.if_exited (status) ? Process.exit_status (status) : 1;
            Thread.usleep (2000);
        }
        Posix.kill ((Posix.pid_t) pid, Posix.Signal.KILL);
        printerr ("kitty (stand-in): what it ran didn't end\n");
        return 1;
    }

    class Quick : Object {
        public int status;
        public string err = "";
    }

    /* quicknote.sh with the stand-ins, keys typed into its Notes. */
    Quick quicknote (string keys, string? file, string? root = null) {   // null: where notesdir says; this project
        var q = new Quick ();
        var script = Path.build_filename (root ?? tree, "hypr", "scripts", "quicknote.sh");
        var env = notes_env ("xterm-kitty");
        env = Environ.set_variable (env, "QN_KEYS", Base64.encode (keys.data));
        env = Environ.set_variable (env, "QN_TMP", tmp);
        env = Environ.set_variable (env, "QN_LOG", tmp + "/kitty-ran.txt");
        env = file != null ? Environ.set_variable (env, "QUICKNOTE_FILE", file) : Environ.unset_variable (env, "QUICKNOTE_FILE");
        env = Environ.set_variable (env, "PATH", tmp + "/qbin:" + Environ.get_variable (env, "PATH"));
        try {
            string out_text;
            Process.spawn_sync (tmp, {script}, env, (SpawnFlags) 0, null, out out_text, out q.err, out q.status);
            q.status = Process.if_exited (q.status) ? Process.exit_status (q.status) : -1;
        } catch (SpawnError e) {
            q.status = -1;
            q.err = e.message;
        }
        return q;
    }

    void quick_note () {
        var qbin = Path.build_filename (tmp, "qbin");
        write_file (Path.build_filename (qbin, "kitty"), "#!/bin/sh\nexec %s --kitty \"$@\"\n".printf (Shell.quote (self_exe)));
        write_file (Path.build_filename (qbin, "date"), "#!/bin/sh\necho '2026-12-19 Sat 16:40'\n");
        write_file (Path.build_filename (qbin, "notify-send"), "#!/bin/sh\necho \"$*\" >> %s\n"
                    .printf (Shell.quote (tmp + "/notified.txt")));
        foreach (var n in new string[] {"kitty", "date", "notify-send"})
            FileUtils.chmod (Path.build_filename (qbin, n), 0755);
        var file = Path.build_filename (tmp, "quick", "quicknotes.md");
        DirUtils.create_with_parents (Path.get_dirname (file), 0755);

        var q = quicknote ("Buy milk\x01" + ESC, file);
        var ran = read_file (tmp + "/kitty-ran.txt") ?? "";
        check ("quicknote.sh: the quick note is written in Notes (bin/notes on a file of its own)",
               ran.contains (Path.build_filename (tree, "bin", "notes") + " | ") && ran.strip ().has_suffix ("/Quick note.md"),
               ran);
        var want = "# Quick notes\n\n## 2026-12-19 Sat 16:40\n\nBuy milk\n";
        check ("…what's written goes into quicknotes.md under a date and time heading, byte for byte",
               q.status == 0 && read_file (file) == want, "%d %s %s".printf (q.status, show (read_file (file) ?? "(none)"), q.err));
        q = quicknote ("Call Sam\x01" + ENTER + "\x01" + "- soon\x01" + ESC, file);
        want += "\n## 2026-12-19 Sat 16:40\n\nCall Sam\n- soon\n";
        check ("…the next one goes under it", q.status == 0 && read_file (file) == want,
               "%d %s %s".printf (q.status, show (read_file (file) ?? "(none)"), q.err));
        q = quicknote (ESC, file);
        var q2 = quicknote ("   \x01" + ENTER + "\x01" + ENTER + "\x01" + ESC, file);
        check ("…nothing is saved for an empty note, or a blank one", q.status == 0 && q2.status == 0 && read_file (file) == want,
               show (read_file (file) ?? "(none)"));
        var temps = 0;
        try {
            var d = Dir.open (Path.build_filename (tmp, "run"));
            string? e;
            while ((e = d.read_name ()) != null)
                if (e.has_prefix ("quicknote."))
                    temps++;
        } catch (FileError e) {
        }
        check ("…and its scratch file goes when it's done", temps == 0, "%d left".printf (temps));

        // the folder: rice.toml's, as bin/notesdir says it, and ~/Notes when it can't
        var root = Path.build_filename (tmp, "qroot");
        var asked = Path.build_filename (tmp, "asked", "for");
        write_file (Path.build_filename (root, "hypr/scripts/quicknote.sh"),
                    read_file (Path.build_filename (tree, "hypr/scripts/quicknote.sh")) ?? "");
        write_file (Path.build_filename (root, "bin/notes"), "#!/bin/sh\necho Hi > \"$1\"\n");
        write_file (Path.build_filename (root, "bin/notesdir"), "#!/bin/sh\necho %s\n".printf (Shell.quote (asked)));
        foreach (var f in new string[] {"hypr/scripts/quicknote.sh", "bin/notes", "bin/notesdir"})
            FileUtils.chmod (Path.build_filename (root, f), 0755);
        q = quicknote ("", null, root);
        write_file (Path.build_filename (root, "bin/notesdir"), "#!/bin/sh\nexit 1\n");
        q2 = quicknote ("", null, root);
        var home = Environ.get_variable (notes_env ("xterm-kitty"), "HOME");
        check ("…in the folder rice.toml names, made when it isn't there, or in ~/Notes when rice.toml can't be read",
               q.status == 0 && (read_file (asked + "/quicknotes.md") ?? "").has_suffix ("\nHi\n") && q2.status == 0
               && (read_file (home + "/Notes/quicknotes.md") ?? "").has_suffix ("\nHi\n"), q.err + q2.err);
    }

    /* The window closed from outside: kitty ends at once, and Notes is still saving. */
    void quick_closed () {
        var root = Path.build_filename (tmp, "qroot"), asked = Path.build_filename (tmp, "closed");
        var kitty = Path.build_filename (tmp, "qbin", "kitty");
        var kitty_was = read_file (kitty) ?? "";
        write_file (kitty, "#!/bin/sh\nshift 4\n\"$@\" &\nn=0\nwhile [ ! -e %s ] && [ $n -lt 250 ]; do sleep 0.02; n=$((n + 1)); done\n".printf (Shell.quote (tmp + "/notes-began")));
        write_file (Path.build_filename (root, "bin/notes"), "#!/bin/sh\n: > '" + tmp + "/notes-began'\nsleep 0.6\necho Late > \"$1\"\n");
        write_file (Path.build_filename (root, "bin/notesdir"), "#!/bin/sh\necho %s\n".printf (Shell.quote (asked)));
        foreach (var f in new string[] {root + "/bin/notes", root + "/bin/notesdir", tmp + "/qbin/kitty"})
            FileUtils.chmod (f, 0755);
        var q = quicknote ("", null, root);
        check ("quicknote.sh: a window closed from outside loses nothing: it waits until Notes has saved",
               q.status == 0 && (read_file (asked + "/quicknotes.md") ?? "").has_suffix ("\nLate\n"), q.err);
        write_file (kitty, kitty_was);
    }

    /* Where quicknote.sh says it kept the text. */
    string said_kept (Quick q) {
        var from = q.err.index_of ("Your text is in ");
        var kept = from >= 0 ? q.err.substring (from + 16).strip () : "";
        return kept.has_suffix (".") ? kept.substring (0, kept.length - 1) : kept;
    }

    /* A quicknotes.md that can't be written (with quick_note's stand-ins). */
    void quick_note_unsaved () {
        var locked = Path.build_filename (tmp, "locked");
        DirUtils.create_with_parents (locked, 0755);
        FileUtils.chmod (locked, 0555);
        var lost = Path.build_filename (locked, "quicknotes.md");
        var q = quicknote ("Keep this\x01" + ESC, lost);
        var second = quicknote ("And this\x01" + ESC, lost);
        FileUtils.chmod (locked, 0755);
        var unsaved = read_file (said_kept (q));
        var notified = read_file (tmp + "/notified.txt") ?? "";
        check ("quicknote.sh: a quicknotes.md that can't be written: the text kept aside, why on stderr, a notification, exit 1",
               q.status == 1 && unsaved == "Keep this\n" && "couldn't save the note" in q.err
               && said_kept (q).has_prefix (tmp + "/state/rice/notes-unsaved/") && "Couldn't save the note" in notified,
               "%d %s %s %s".printf (q.status, show (unsaved ?? "(none)"), q.err, notified));
        check ("…and the next one doesn't take its place", read_file (said_kept (second)) == "And this\n", second.err);
        var aside = Path.build_filename (tmp, "state", "rice", "notes-unsaved");   // and with no copy to be made either
        FileUtils.chmod (aside, 0555);
        FileUtils.chmod (locked, 0555);
        q = quicknote ("Keep this too\x01" + ESC, lost);
        FileUtils.chmod (locked, 0755);
        FileUtils.chmod (aside, 0755);
        var kept = said_kept (q);
        check ("…and when it can't be copied aside, it stays where it is, and that's what's said",
               q.status == 1 && read_file (kept) == "Keep this too\n", "%d %s".printf (q.status, q.err));
    }


    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        if (args.length >= 2 && args[1] == "--kitty")
            return kitty_main (args);
        if (args.length > 2 || (args.length == 2 && args[1].has_prefix ("-"))) {
            printerr ("usage: notes-test [TREE]\n");
            return 2;
        }
        try {
            self_exe = FileUtils.read_link ("/proc/self/exe");
            tree = args.length == 2 ? args[1] : Path.get_dirname (Path.get_dirname (Path.get_dirname (self_exe)));
            tmp = DirUtils.make_tmp ("notes-test-XXXXXX");
        } catch (Error e) {
            printerr ("notes-test: %s\n", e.message);
            return 1;
        }
        if (!FileUtils.test (Path.build_filename (tree, "bin", "notes"), FileTest.IS_EXECUTABLE)) {
            check ("bin/notes is built", false, "make it first: make bin/notes");
            return 1;
        }
        root = Path.build_filename (tmp, "root");
        notes_dir = Path.build_filename (tmp, "notes");
        write_file (Path.build_filename (root, "rice.toml"), "[notes]\nfolder = \"%s\"\n".printf (notes_dir));
        write_file (Path.build_filename (root, "desktop", "theme.ini"), theme_ini (1));
        foreach (var d in new string[] {"home", "data", "state", "cache", "run", "bin"})
            DirUtils.create_with_parents (Path.build_filename (tmp, d), 0700);
        Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
        Tui.set_linux_console (false);
        Tui.set_cells_rule (Tui.Cells.KITTY);
        pal = new Tui.Palette (Tui.ColourDepth.TRUECOLOR);

        commands ();
        gone_terminal ();
        empty_folder ();
        new_row_kept ();
        the_list ();
        keys_on_screen ();
        typing_and_keys ();
        clipboard ();
        finding ();
        markdown ();
        line_numbers ();
        mouse_in_editor ();
        selection_drawn ();
        resize ();
        disk_changes ();
        signals ();
        console_look ();
        paths_and_names ();
        speed ();
        quick_note ();
        quick_closed ();
        if (Posix.getuid () != 0) {
            locked_files ();
            failed_save ();
            unsaved_at_the_end ();
            quick_note_unsaved ();
        } else {
            stdout.puts ("# as root, permissions stop nothing: the checks of locked files and folders are skipped\n");
        }

        try {
            Process.spawn_command_line_sync ("chmod -R u+w " + Shell.quote (tmp));
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
        } catch (SpawnError e) {
            printerr ("notes-test: %s is left: %s\n", tmp, e.message);
        }
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
