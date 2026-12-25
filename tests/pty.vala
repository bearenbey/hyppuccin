/* pty.vala — a terminal app in a pseudo-terminal of the checks' own, for its end-to-end
 * checks (tests/music_test.vala, tests/videos_test.vala): the program runs there, keys go
 * in as a terminal sends them (kitty's keyboard protocol, tmux's, the Linux console's), and
 * what it draws is read back into cells (Vt), each with the SGR escape it was drawn with,
 * so its text and its colours can be checked. Nothing reaches the terminal the checks run in.
 *
 *   var r = new Pty.Run (argv, env, cwd, 100, 24);
 *   r.shows ("3 songs");  r.type ({Pty.DOWN, Pty.ENTER});  r.key_bar ();  r.close ();
 *
 * Notes' and Files' checks keep copies of their own (notes_test.vala, files_test.vala),
 * from before this file. */
namespace Pty {

    [CCode (cname = "TIOCSWINSZ", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCSWINSZ;
    [CCode (cname = "TIOCSCTTY", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCSCTTY;

    public delegate bool Done ();

    // keys as kitty sends them (its protocol's disambiguate flag on)
    public const string ESC = "\033[27u";
    public const string ENTER = "\r";
    public const string BACKSPACE = "\x7f";
    public const string DELETE = "\033[3~";
    public const string UP = "\033[A";
    public const string DOWN = "\033[B";
    public const string RIGHT = "\033[C";
    public const string LEFT = "\033[D";
    public const string HOME = "\033[H";
    public const string END = "\033[F";
    public const string PAGE_UP = "\033[5~";
    public const string PAGE_DOWN = "\033[6~";
    public const string F1 = "\033OP";
    public const string F2 = "\033OQ";
    public const string F7 = "\033[18~";
    public const string INSERT = "\033[2~";
    public const string TAB = "\t";
    public const string SHIFT_TAB = "\033[Z";

    public string ctrl (char c) {
        return "\033[%d;5u".printf ((int) c);
    }

    /* An arrow, Home or End with modifiers: 2 Shift, 3 Alt, 5 Ctrl. */
    public string with (string key, int mods) {
        return "\033[1;%d%s".printf (mods, key.substring (2));
    }

    /* The mouse, as SGR reports it: button code (+16 Ctrl, +4 Shift), then the cell (from 0). */
    public string mouse (int code, int x, int y, bool press = true) {
        return "\033[<%d;%d;%d%c".printf (code, x + 1, y + 1, press ? 'M' : 'm');
    }

    public string[] click (int x, int y, int code = 0) {
        return {mouse (code, x, y), mouse (code, x, y, false)};
    }

    /* What a terminal shows after the bytes the program wrote: each cell's text (a
     * cluster; "" for a wide one's second cell) and the SGR escape it was drawn with, and
     * the cursor. It answers the program's questions as `keyboard` says: "kitty" (the
     * kitty protocol and the device), "tmux" (the device only), "plain" (nothing, as the
     * Linux console). */
    public class Vt : Object {
        public string copied = "";   // what went to the clipboard last (OSC 52)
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
                        var said = ((string) b[i + 2:j]).make_valid (j - i - 2);
                        if (said.has_prefix ("52;c;")) {
                            var text = new ByteArray.take (Base64.decode (said.substring (5)));
                            text.append ({0});   // decode () ends in none
                            copied = (string) text.data;
                        }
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

    public class Run : Object {
        public int master = -1;
        public int slave = -1;
        public Pid pid = 0;
        public bool ended = false;
        public int status = 0;
        public Vt vt;
        public StringBuilder raw = new StringBuilder ();
        public string? err_path;
        public string spawn_error = "";   // it couldn't be started: why
        public int64 last_output = 0;
        public int frames = 0;

        /* argv in a new pseudo-terminal cols × rows, with env, in cwd; the terminal
         * answers as keyboard says (Vt). Its stderr goes to err_path (null: the terminal). */
        public Run (string[] argv, string[] env, string cwd, int cols = 100, int rows = 24, string keyboard = "kitty",
                    string? err_path = null) {
            vt = new Vt (cols, rows, keyboard);
            this.err_path = err_path;
            master = Posix.posix_openpt (Posix.O_RDWR | Posix.O_NOCTTY);
            if (master < 0 || Posix.grantpt (master) != 0 || Posix.unlockpt (master) != 0)
                return;
            var path = Posix.ptsname (master);
            slave = Posix.open (path, Posix.O_RDWR | Posix.O_NOCTTY);
            Posix.fcntl (master, Posix.F_SETFL, Posix.fcntl (master, Posix.F_GETFL) | Posix.O_NONBLOCK);
            set_size (cols, rows);
            var err = err_path != null ? Posix.open (err_path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0644) : slave;
            try {
                Process.spawn_async_with_fds (cwd, argv, env, SpawnFlags.DO_NOT_REAP_CHILD, () => {
                    Posix.setsid ();
                    Posix.ioctl (0, TIOCSCTTY, 0);   // its terminal: /dev/tty, and a new size sends it SIGWINCH
                }, out pid, slave, slave, err);
            } catch (SpawnError e) {
                spawn_error = e.message;
            }
            if (err_path != null)
                Posix.close (err);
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

        /* bytes typed. What the program doesn't take within 5 s is dropped, and so is all of
         * it without a terminal: the check on what they do fails. */
        public void send (string bytes) {
            var done = 0;
            var end = get_monotonic_time () + 5 * TimeSpan.SECOND;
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
}
