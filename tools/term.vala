/* tools/term.vala — hyppuccin's look in a terminal (DESIGN.md → Terminal output):
 * `hyppuccin` (its doctor and fetch too), aur, checkup, cleanup and the tests use it,
 * Settings takes home () from it, and Files on_screen (). tools/term.sh is the same for bash, and lists the
 * pieces; arch-install.sh keeps a copy of that one.
 *
 * LOG (a path, or null) gets every line in plain text, and everything the programs live ()
 * runs print. VERBOSE lists what's already in place and shows the programs' output as it
 * comes. Set STEPS to count the steps (3/8).
 *
 * The values below are worked out once, the first time they're needed: every piece
 * calls Term.init () itself, and a program that reads them (Term.MUTED, Term.IN…) before
 * it shows anything calls it first. Set one (a test's "[G]") after Term.init (). */
namespace Term {
    public string ROOT;
    public bool TTY;
    public string? LOG = null;
    public bool VERBOSE = false;
    public int STEPS = 0;   // 0: not counted

    public string I_HYPPUCCIN;
    public string I_UPDATE;
    public string I_STEP;
    public string I_OK;
    public string I_FACT;
    public string I_WARN;
    public string I_BAD;
    public string IN;   // detail lines line up with the text after an icon
    public string ACCENT;
    public string TEAL;
    public string GREEN;
    public string YELLOW;
    public string RED;
    public string MAGENTA;   // the mug's heart
    public string MUTED;
    public string B;
    public string R;

    int count_step = 0;
    int count_same = 0;
    bool ready = false;
    Regex? esc_re = null;

    public void init () {
        if (ready)
            return;
        ready = true;
        ROOT = Common.root ();
        TTY = Posix.isatty (1);
        glyphs ();
        IN = string.nfill (3 + I_OK.char_count () + 2, ' ');
        colours ();
        B = TTY ? "\033[1m" : "";
        R = TTY ? "\033[0m" : "";
    }

    string glyph (unichar c) {
        return c.to_string ();
    }

    /* Material Design glyphs where a font has them; on the console, or without a
     * terminal (a log), plain marks. */
    void glyphs () {
        if (TTY && Environment.get_variable ("TERM") != "linux" && Environment.find_program_in_path ("fc-list") != null) {
            int status = 1;
            try {
                Process.spawn_sync (null, {"fc-list", "-q", ":charset=f0026"}, null,
                                    SpawnFlags.SEARCH_PATH
                                    | SpawnFlags.CHILD_INHERITS_STDIN, null, null, null,
                                    out status);
            } catch (SpawnError e) {
                status = 1;
            }
            if (Process.if_exited (status) && Process.exit_status (status) == 0) {
                I_HYPPUCCIN = glyph (0xF0176);
                I_UPDATE = glyph (0xF06B0);
                I_STEP = glyph (0xF0142);
                I_OK = glyph (0xF012C);
                I_FACT = glyph (0xF02FD);
                I_WARN = glyph (0xF0026);
                I_BAD = glyph (0xF0159);
                return;
            }
        }
        I_HYPPUCCIN = "";
        I_UPDATE = "==>";
        I_STEP = "==>";
        I_OK = "ok";
        I_FACT = "i ";
        I_WARN = "! ";
        I_BAD = "error:";
    }

    /* By meaning: the theme's (hypr/scripts/theme.sh, written by `rice apply`) in a
     * terminal that shows them, plain ANSI colours in other terminals, none in a log.
     * Quiet text is muted, never ANSI dim, which some terminals don't show. */
    void colours () {
        string[] names = {"accent", "teal", "green", "yellow", "red", "magenta", "muted"};
        string[] c = {"\033[34m", "\033[36m", "\033[32m", "\033[33m", "\033[31m", "\033[35m", "\033[90m"};
        if (!TTY) {
            c = {"", "", "", "", "", "", ""};
        } else {
            var colorterm = Environment.get_variable ("COLORTERM");
            if ((colorterm == "truecolor" || colorterm == "24bit") && Environment.get_variable ("TERM") != "linux") {
                string text;
                try {
                    FileUtils.get_contents (Path.build_filename (ROOT, "hypr/scripts/theme.sh"), out text);
                } catch (FileError e) {
                    text = "";
                }
                try {
                    var re = new Regex ("^C_(\\w+)=\\$'\\\\e\\[([\\d;]+)m'",
                                        RegexCompileFlags.MULTILINE | RegexCompileFlags.NEWLINE_LF);
                    MatchInfo m;
                    for (re.match (text, 0, out m); m.matches (); m.next ()) {
                        var name = m.fetch (1);
                        for (var i = 0; i < names.length; i++)
                            if (names[i] == name)
                                c[i] = "\033[%sm".printf (m.fetch (2));
                    }
                } catch (RegexError e) {
                    GLib.warning ("term: %s", e.message);   // a typo above
                }
            }
        }
        ACCENT = c[0];
        TEAL = c[1];
        GREEN = c[2];
        YELLOW = c[3];
        RED = c[4];
        MAGENTA = c[5];
        MUTED = c[6];
    }

    /* Colour and cursor codes out of a line, and what isn't UTF-8 (a file's name) a U+FFFD:
     * string.replace, which its callers go on with, stops the program on it. */
    string strip_esc (string text) {
        if (esc_re == null) {
            try {
                esc_re = new Regex ("\\x1b\\[[0-9;?]*[a-zA-Z]");
            } catch (RegexError e) {
                GLib.error ("term: %s", e.message);
            }
        }
        try {
            return esc_re.replace (text.make_valid (), -1, 0, "");
        } catch (RegexError e) {
            return text;
        }
    }

    /* Whether this terminal's window is on screen, as tools/term.sh's on_screen says it:
     * kitty's (KITTY_PID), the screen not locked (no hyprlock: pidof), and that kitty's
     * window on a workspace a monitor shows (hyprctl -j monitors and clients, only read).
     * A notification is for when it isn't (DESIGN.md → Be quiet by default). */
    public bool on_screen () {
        var kitty = (Environment.get_variable ("KITTY_PID") ?? "").strip ();
        int64 pid = 0;
        if (kitty == "" || !int64.try_parse (kitty, out pid, null, 10) || pid <= 0)
            return false;
        try {
            string o, e;
            if (Common.capture ({"pidof", "-q", "hyprlock"}, out o, out e, 2) == 0)
                return false;   // locked
        } catch (Error e) {   // no pidof: nothing says it's locked
        }
        var shown = new GenericSet<int64?> (int64_hash, int64_equal);
        try {
            var monitors = Json.from_string (Common.cmd_out ({"hyprctl", "-j", "monitors"}, 2));
            if (monitors == null || monitors.get_node_type () != Json.NodeType.ARRAY)
                return false;
            foreach (var m in monitors.get_array ().get_elements ()) {
                if (m.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                foreach (var key in new string[] {"activeWorkspace", "specialWorkspace"}) {
                    var w = m.get_object ().get_member (key);
                    if (w != null && w.get_node_type () == Json.NodeType.OBJECT && w.get_object ().has_member ("id"))
                        shown.add (w.get_object ().get_int_member ("id"));
                }
            }
            var clients = Json.from_string (Common.cmd_out ({"hyprctl", "-j", "clients"}, 2));
            if (clients == null || clients.get_node_type () != Json.NodeType.ARRAY)
                return false;
            foreach (var c in clients.get_array ().get_elements ()) {
                if (c.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = c.get_object ();
                var w = o.get_member ("workspace");
                if (o.has_member ("pid") && o.get_int_member ("pid") == pid && w != null
                    && w.get_node_type () == Json.NodeType.OBJECT && w.get_object ().has_member ("id")
                    && shown.contains (w.get_object ().get_int_member ("id")))
                    return true;
            }
        } catch (Error e) {   // no Hyprland, or it said something else: not on screen
        }
        return false;
    }

    /* A path as you'd type it: ~/… under your home folder. */
    public string home (string p) {
        var h = Environment.get_home_dir ();
        return p == h || p.has_prefix (h + "/") ? "~" + p.substring (h.length) : p;
    }

    /* How long since start (seconds since 1970, as GLib.get_real_time () / 1e6): "41 s",
     * "2 min 41 s". */
    public string took (double start) {
        var s = (int64) double.max (0, Math.rint (get_real_time () / 1e6 - start));
        if (s < 60)
            return @"$s s";
        if (s < 3600)
            return @"$(s / 60) min $(s % 60) s";
        return @"$(s / 3600) h $(s % 3600 / 60) min";
    }

    /* Into the log only, without colours. */
    public void log (string[] lines) {
        if (LOG == null || LOG == "")
            return;
        var f = FileStream.open (LOG, "a");
        if (f == null)
            return;
        foreach (var line in lines)
            f.puts (strip_esc (line) + "\n");
    }

    void say (string text) {
        stdout.puts (text + "\n");
        stdout.flush ();
    }

    void line (string colour, string icon, string text, bool err = false) {
        if (err)
            to_stderr ("   %s%s%s  %s".printf (colour, icon, R, text));
        else
            say ("   %s%s%s  %s".printf (colour, icon, R, text));
    }

    /* A line on stderr. Colours and icons follow stdout, so when stdout is the terminal
     * but stderr goes to a file or a pipe (`2>file`), the line goes there plain. */
    void to_stderr (string given) {
        var text = given;
        if (TTY && !Posix.isatty (2)) {
            text = strip_esc (text);
            if (I_BAD != "")
                text = text.replace (I_BAD, "error:");
            if (I_WARN != "")
                text = text.replace (I_WARN, "! ");
        }
        stderr.puts (text + "\n");
        stderr.flush ();
    }

    void same_line () {
        if (count_same > 0)
            line (GREEN, I_OK, "%s%d already in place%s".printf (MUTED, count_same, R));
        count_same = 0;
    }

    /* Once, at the top; the note (the version, the folder) in muted. icon: null for
     * hyppuccin's, "" for none. */
    public void title (string text, string note = "", string? icon = null) {
        init ();
        var i = icon ?? I_HYPPUCCIN;
        say ("%s%s%s%s%s".printf (ACCENT, i != "" ? i + "  " : "", B, text, R)
             + (note != "" ? "  %s%s%s".printf (MUTED, note, R) : ""));
        log ({text + (note != "" ? "  (%s)".printf (note) : "")});
    }

    /* Count the steps from here on (3/8): total, and how many were shown before, as by
     * the process that started this one (hyppuccin's update runs in two). */
    public void steps (int total, int done = 0) {
        init ();
        STEPS = total;
        count_step = done;
    }

    public void step (string text) {
        init ();
        same_line ();
        var n = "";
        if (STEPS != 0) {
            count_step++;
            n = "%d/%d".printf (count_step, STEPS);
        }
        say ("\n%s%s%s  %s%s%s".printf (TEAL, I_STEP, R, B, text, R) + (n != "" ? "  %s%s%s".printf (MUTED, n, R) : ""));
        log ({"", "==> " + text + (n != "" ? "  (%s)".printf (n) : "")});
    }

    /* Done just now. */
    public void did (string text) {
        init ();
        line (GREEN, I_OK, text);
        log ({"   ok  " + text});
    }

    /* In a dry run, what would be done ("Would merge …"): muted, as green marks only
     * what's done. */
    public void would (string text) {
        init ();
        line (MUTED, I_OK, MUTED + text + R);
        log ({"   ok  " + text});
    }

    /* Done just now, one of many of a kind: in the log (VERBOSE lists each); the script
     * sums them up on one did () line. */
    public void each (string text) {
        init ();
        log ({"   ok  " + text});
        if (VERBOSE)
            line (GREEN, I_OK, text);
    }

    /* Already so. */
    public void ok (string text) {
        init ();
        line (GREEN, I_OK, MUTED + text + R);
        log ({"   ok  " + text});
    }

    /* Already in place: counted into one line at the end of the step. */
    public void same (string text) {
        init ();
        log ({"   ok  " + text});
        if (VERBOSE)
            line (GREEN, I_OK, MUTED + text + R);
        else
            count_same++;
    }

    /* What a check found that asks nothing of you: teal, as information is. */
    public void fact (string text) {
        init ();
        line (TEAL, I_FACT, text);
        log ({"   i   " + text});
    }

    /* Needs attention, on stderr (a problem, if a small one: DESIGN.md → Programs);
     * top = true for one that isn't part of a step. */
    public void warn (string text, bool top = false) {
        init ();
        if (top) {   // ends the step above it
            same_line ();
            to_stderr ("%s%s%s  %s".printf (YELLOW, I_WARN, R, text));
        } else {
            line (YELLOW, I_WARN, text, true);
        }
        log ({(top ? "" : "   ") + "!   " + text});
    }

    /* Something under a step went wrong, and the run goes on (a failed check): the red
     * mark of die (), on stderr. */
    public void error (string text) {
        init ();
        line (RED, I_BAD, text, true);
        log ({"   error: " + text});
    }

    /* "a", "a and b", "a, b and c". */
    public string listed (string[] items) {
        if (items.length == 0)
            return "";
        var head = items[0:items.length - 1];
        return string.joinv (", ", head) + (items.length > 1 ? " and " : "") + items[items.length - 1];
    }

    /* A detail line, lined up under the text above it. err: on stderr, under an error (). */
    public void info (string text, bool err = false) {
        init ();
        if (err)
            to_stderr (IN + text);
        else
            say (IN + text);
        log ({"      " + text});
    }

    /* info () in muted. */
    public void note (string text, bool err = false) {
        init ();
        if (err)
            to_stderr (IN + MUTED + text + R);
        else
            say (IN + MUTED + text + R);
        log ({"      " + text});
    }

    /* Names a group of lines. */
    public void caption (string text) {
        init ();
        say (IN + B + TEAL + text.up () + R);
        log ({"      " + text.up ()});
    }

    /* ioctl (fd, TIOCGWINSZ, struct winsize *): rows, columns, then the pixels */
    [CCode (cname = "ioctl", cheader_filename = "sys/ioctl.h")]
    extern int ioctl_winsize (int fd, ulong request, [CCode (array_length = false)] ushort[] size);

    [CCode (cname = "TIOCGWINSZ", cheader_filename = "sys/ioctl.h")]
    extern const ulong TIOCGWINSZ;

    /* The terminal's width: COLUMNS, else stdout's terminal, else 80. */
    public int columns () {
        var given = Environment.get_variable ("COLUMNS");
        int64 n = 0;
        if (given != null && int64.try_parse (given.strip (), out n) && n > 0)
            return (int) n;
        var size = new ushort[4];
        if (ioctl_winsize (1, TIOCGWINSZ, size) == 0 && size[1] > 0)
            return size[1];
        return 80;
    }

    /* A line that the next one replaces: what's happening now. Only a terminal shows it. */
    public void status (string text = "") {
        init ();
        if (TTY) {   // one line, or clearing it wouldn't clear all of it
            var t = Common.first_chars (text, int.max (20, columns () - 1));
            stdout.puts (t != "" ? "\r\033[K%s%s%s".printf (MUTED, t, R) : "\r\033[K");
            stdout.flush ();
        }
    }

    /* A question, lined up like info (). Enter takes the default, shown in capitals
     * ([y/N]). Only for what can't be undone. */
    public bool yes_no (string question, bool def) {
        init ();
        if (Posix.isatty (0))   // keys typed before the question aren't an answer to it; the ones after it are
            Posix.tcflush (0, Posix.TCIFLUSH);
        stdout.puts ("%s%s [%s]: ".printf (IN, question, def ? "Y/n" : "y/N"));
        stdout.flush ();
        var answer = stdin.read_line ();
        if (answer == null)   // Ctrl + D: no line end was typed
            stdout.puts ("\n");
        var a = (answer ?? "").strip ();
        var yes = a == "" ? def && answer != null : a.has_prefix ("y") || a.has_prefix ("Y");
        log ({"      %s %s".printf (question, yes ? "yes" : "no")});
        return yes;
    }

    /* What happened. What to do. code: the exit status, 2 for a mistake in the
     * arguments (an unknown option), as every program here (DESIGN.md → Programs). */
    [NoReturn]
    public void die (string msg, int code = 1) {
        init ();
        status ();   // before anything else: it would run into a status line still there
        same_line ();
        to_stderr ("%s%s%s  %s".printf (RED, I_BAD, R, msg));
        log ({"error: " + msg});
        if (LOG != null && LOG != "" && FileUtils.test (LOG, FileTest.IS_REGULAR)) {
            Posix.Stat st;
            if (Posix.stat (LOG, out st) == 0 && st.st_size > 0)
                to_stderr ("%s%sEverything it printed: %s%s".printf (IN, MUTED, home (LOG), R));
        }
        Process.exit (code);
    }

    /* The result, at the end. */
    public void last (string text, string note = "", bool gap = true) {
        init ();
        same_line ();
        say ((gap ? "\n" : "") + "%s%s%s  %s%s%s".printf (GREEN, I_OK, R, B, text, R)
             + (note != "" ? "  %s%s%s".printf (MUTED, note, R) : ""));
        log ({"", "ok  " + text + (note != "" ? "  (%s)".printf (note) : "")});
    }

    /* A line of program output as one plain line: no colours or cursor codes, no tabs. */
    string plain (string line) {
        return strip_esc (line).replace ("\t", " ");
    }

    bool blank (string text) {
        int i = 0;
        unichar c;
        while (text.get_next_char (ref i, out c))
            if (!((0x09 <= c <= 0x0d) || (0x1c <= c <= 0x20) || c == 0x85 || c.type () == UnicodeType.SPACE_SEPARATOR
                  || c.type () == UnicodeType.LINE_SEPARATOR || c.type () == UnicodeType.PARAGRAPH_SEPARATOR))
                return false;
        return true;
    }

    /* Bytes as text, from `from` to `to` (-1: all): each piece that isn't UTF-8 a U+FFFD, and
     * no NULs (the text would end there). */
    public string decode (uint8[] d, int from = 0, int to = -1) {
        if (to < 0)
            to = d.length;
        var b = new StringBuilder ();
        var i = from;
        while (i < to) {
            var c = d[i];
            if (c < 0x80) {
                if (c != 0)
                    b.append_c ((char) c);
                i++;
                continue;
            }
            if (c < 0xc2 || c > 0xf4) {
                b.append_unichar (0xfffd);
                i++;
                continue;
            }
            var need = c < 0xe0 ? 1 : c < 0xf0 ? 2 : 3;
            int lo = c == 0xe0 ? 0xa0 : c == 0xf0 ? 0x90 : 0x80;
            int hi = c == 0xed ? 0x9f : c == 0xf4 ? 0x8f : 0xbf;
            var k = 1;
            while (k <= need && i + k < to) {
                var x = d[i + k];
                if (k == 1 ? (x < lo || x > hi) : (x < 0x80 || x > 0xbf))
                    break;
                k++;
            }
            if (k > need) {
                for (var j = 0; j <= need; j++)
                    b.append_c ((char) d[i + j]);
                i += need + 1;
            } else {
                b.append_unichar (0xfffd);
                i += k;
            }
        }
        return b.str;
    }

    /* Run another program quietly: its output goes to the log, and a terminal shows its
     * latest line meanwhile (VERBOSE shows all of it). → its exit status (minus the
     * signal that ended it), and its output lines. When it fails, its last lines are
     * shown. cwd, env: where and with what it runs (null: here, with ours). */
    public int live (string[] cmd, out string[] lines, string? cwd = null, string[]? env = null) {
        init ();
        log ({"$ " + string.joinv (" ", cmd)});
        var shown = TTY && !VERBOSE;
        var width = int.max (20, columns () - (int) IN.char_count () - 1);
        var got = new GenericArray<string> ();
        Subprocess p;
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_MERGE);
            if (cwd != null)
                launcher.set_cwd (cwd);
            if (env != null)
                launcher.set_environ (env);
            p = launcher.spawnv (cmd);
        } catch (GLib.Error e) {   // "nmcli isn't installed. …", as everything says it
            lines = {Common.not_run (e, cmd[0])};
            to_stderr (IN + MUTED + lines[0] + R);
            log ({lines[0]});
            return 127;
        }
        // its lines end at "\n", "\r\n" or "\r" (a progress bar's next state)
        var stream = p.get_stdout_pipe ();
        var pending = new ByteArray ();
        var buf = new uint8[8192];
        var at_end = false;
        while (!at_end) {
            ssize_t n;
            try {
                n = stream.read (buf);
            } catch (IOError e) {
                n = 0;
            }
            if (n <= 0)
                at_end = true;
            else
                pending.append (buf[0:n]);
            unowned uint8[] d = pending.data;
            var start = 0;
            for (var i = 0; i < d.length; i++) {
                if (d[i] != '\n' && d[i] != '\r')
                    continue;
                var end = i;
                if (d[i] == '\r') {
                    if (i + 1 == d.length && !at_end)
                        break;   // a "\r\n" may be cut in two: wait for the next piece
                    if (i + 1 < d.length && d[i + 1] == '\n')
                        i++;
                }
                take (decode (d, start, end), got, shown, width);
                start = i + 1;
            }
            if (at_end && start < d.length) {
                take (decode (d, start, d.length), got, shown, width);
                start = d.length;
            }
            pending.remove_range (0, start);
        }
        try {
            p.wait ();
        } catch (GLib.Error e) {
        }
        var code = p.get_if_exited () ? p.get_exit_status () : -p.get_term_sig ();
        status ();
        lines = got.steal ();
        if (LOG != null && LOG != "") {
            var f = FileStream.open (LOG, "a");
            if (f != null)
                foreach (var l in lines)
                    f.puts (l + "\n");
        }
        if (code != 0 && !VERBOSE) {   // VERBOSE showed them already
            var cut = TTY && Posix.isatty (2);   // whole lines without a terminal, and in a file (2>FILE)
            for (var i = int.max (0, lines.length - 12); i < lines.length; i++)
                to_stderr (IN + MUTED + (cut ? Common.first_chars (plain (lines[i]), width) : plain (lines[i])) + R);
        }
        return code;
    }

    void take (string line, GenericArray<string> got, bool shown, int width) {
        got.add (line);
        if (shown) {
            var p = plain (line);
            if (!blank (p)) {
                stdout.puts ("\r\033[K%s%s%s%s".printf (IN, MUTED, Common.first_chars (p, width), R));
                stdout.flush ();
            }
        } else if (VERBOSE) {
            say (line);
        }
    }
}
