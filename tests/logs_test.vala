/* The checks of Logs (bin/logs) and of the logs programs keep (Common.keep_log), for
 * ./test. bin/logs runs in a terminal of the checks' own (tests/pty.vala), with a state
 * folder of the checks' own. Each check is a line, "PASS name" or "FAIL name<TAB>detail". */
namespace LogsTest {
    string tree;
    string tmp;
    string rice;   // the logs' folder
    int failed = 0;

    void check (string name, bool ok, string detail = "") {
        print ("%s %s%s\n", ok ? "PASS" : "FAIL", name,
               ok ? "" : "\t" + detail.make_valid ().replace ("\n", " ⏎ ").replace ("\t", " ").replace ("\033", "^"));
        if (!ok)
            failed++;
        stdout.flush ();
    }

    /* A log in the folder, last written `ago` minutes ago. */
    void put (string name, string text, int ago = 0) {
        var path = Path.build_filename (rice, name);
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            check ("the checks' own files", false, e.message);
        }
        try {
            File.new_for_path (path).set_attribute_uint64 (FileAttribute.TIME_MODIFIED, (uint64) (get_real_time () / 1000000 - ago * 60),
                                                           FileQueryInfoFlags.NONE);
        } catch (Error e) {
            check ("the checks' own files", false, e.message);
        }
    }

    void append (string name, string text) {
        var f = FileStream.open (Path.build_filename (rice, name), "a");
        f.puts (text);
    }

    string[] env () {
        return {"PATH=/usr/bin:/bin", "HOME=" + tmp, "XDG_STATE_HOME=" + tmp + "/state", "XDG_CONFIG_HOME=" + tmp + "/config",
                "TERM=xterm-kitty", "COLORTERM=truecolor", "LC_ALL=C.UTF-8", "HYPPUCCIN_ROOT=" + tree};
    }

    Pty.Run start (string[] args = {}, int cols = 100, int rows = 24) {
        string[] argv = {tree + "/bin/logs"};
        foreach (var a in args)
            argv += a;
        var r = new Pty.Run (argv, env (), tmp, cols, rows);
        r.wait (() => r.vt.all ().contains ("F1"));
        return r;
    }

    bool shows (Pty.Run r, string text) {
        return r.wait (() => r.vt.all ().contains (text));
    }

    bool gone (Pty.Run r, string text) {
        return r.wait (() => !r.vt.all ().contains (text));
    }

    string piped (string[] args, out int status, out string err) {
        string[] argv = {tree + "/bin/logs"};
        foreach (var a in args)
            argv += a;
        string o = "";
        err = "";
        status = -1;
        try {
            int s;
            Process.spawn_sync (tmp, argv, env (), 0, null, out o, out err, out s);
            status = Process.exit_status (s);
        } catch (SpawnError e) {
            err = e.message;
        }
        return o;
    }

    void pieces () {
        check ("which files are logs", Logs.kind_of ("desktop.log") == "desktop" && Logs.kind_of ("settings.log.old") == "settings"
               && Logs.kind_of ("aur-20261223-013000.log") == "aur" && Logs.kind_of ("test-20261223-013000.log") == "test"
               && Logs.kind_of ("monitors") == null && Logs.kind_of ("files") == null && Logs.kind_of (".log") == null
               && Logs.kind_of ("catalog") == null && Logs.kind_of ("mice-seen.json") == null);
        check ("a .log of no kind it knows goes by its name", Logs.kind_of ("mine.log") == "mine"
               && Logs.kind_of ("aur-notes.log") == "aur-notes" && Logs.kind_of ("mine-20261223-013000.log.old") == "mine");
        check ("what went wrong is red, a warning yellow, a step teal", Logs.tone_of ("   error: no") == "red"
               && Logs.tone_of ("(a:1): Gtk-CRITICAL **: 01:00:00.000: no") == "red" && Logs.tone_of ("(a:1): Gtk-WARNING **: x") == "yellow"
               && Logs.tone_of ("   !   careful") == "yellow" && Logs.tone_of ("==> Packages  (1/9)") == "teal"
               && Logs.tone_of ("no errors here") == null);
        check ("a program's start and exit, and a command, are quiet", Logs.tone_of ("── 2026-12-23 start") == "muted"
               && Logs.tone_of ("$ make") == "muted" && Logs.tone_of ("--") == null);
        check ("a find wants every word, in any order and case", Logs.has_words ("Gtk Warning: x", "warn gtk")
               && !Logs.has_words ("Gtk Warning", "gtk error") && Logs.has_words ("x", "")
               && Logs.has_words ("Gtk Warning", "gtk\twarn"));
        check ("a long line wraps, whole", string.joinv ("|", Logs.wrapped ("abcdefgh", 3)) == "abc|def|gh"
               && string.joinv ("|", Logs.wrapped ("日本語", 4)) == "日本|語" && Logs.wrapped ("", 3).length == 1);
    }

    void empty () {
        var r = start ();
        check ("with no logs it says so", shows (r, "No logs yet."), r.vt.all ());
        check ("the cursor is in the search field", r.vt.cursor_on && r.vt.cy == 1, @"$(r.vt.cy)");
        put ("settings.log", "── start\n");
        check ("…and one that comes shows by itself", shows (r, "Settings") && gone (r, "No logs yet."), r.vt.all ());
        r.send ("zz");
        shows (r, "No matches");
        check ("Esc clears a find, and says so", "Clear" in r.key_bar () && !("Close" in r.key_bar ()), r.key_bar ());
        r.send (Pty.ENTER);
        check ("Enter with nothing found does nothing, and isn't offered", !("Open" in r.key_bar ()) && !r.wait (() => r.ended, 0.3) && "No matches" in r.vt.all (), r.vt.all ());
        r.send (Pty.ESC);
        shows (r, "1 log");
        r.send (Pty.with (Pty.UP, 3));
        check ("Alt + Up in the list does nothing", !r.wait (() => r.ended, 0.3) && "1 log" in r.vt.all (), r.vt.all ());
        r.send (Pty.ESC);
        r.wait (() => r.ended);
        r.pump ();
        check ("Esc closes, and nothing went wrong underneath", r.ended && r.status == 0 && !("assertion" in r.raw.str), r.raw.str);
        r.close ();
    }

    void browsing () {
        put ("settings.log", "── start\n", 30);
        put ("desktop.log", "one\n(d:1): Gtk-WARNING **: two\nthree\nerror: four\nfive\n", 5);
        put ("aur-20261223-013000.log", "AUR  (yay)\n\n==> Looking  (1/3)\n", 60);
        put ("update-20261220-100000/output.log", "updated\n", 90);
        put ("monitors", "not a log\n");
        var r = start ();
        check ("the list has every log and nothing else, the newest first", shows (r, "4 logs") && "Desktop" in r.vt.row (3)
               && "Settings" in r.vt.row (4) && "aur yay" in r.vt.row (5) && "hyppuccin update" in r.vt.row (6)
               && !("monitors" in r.vt.all ()), r.vt.all ());
        r.send ("yay");
        check ("typing finds a log", shows (r, "1 found") && "aur yay" in r.vt.row (3), r.vt.all ());
        r.send (Pty.ENTER);
        check ("…which opens whole, not only the lines with those words", shows (r, "3 lines") && "aur yay" in r.vt.row (0), r.vt.all ());
        r.send (Pty.ESC);
        shows (r, "4 logs");
        r.send (Pty.HOME);
        r.send (Pty.DOWN);
        r.wait (() => "▎" in r.vt.row (4));
        r.send (Pty.LEFT);
        r.next_frame (0.3);
        check ("a key that only moves in the search field leaves the chosen one", "▎" in r.vt.row (4), r.vt.all ());
        r.send (Pty.HOME);
        r.send (Pty.ENTER);
        check ("Enter opens it, at its end", shows (r, "5 lines") && "Desktop" in r.vt.row (0)
               && r.wait (() => "▎" in r.vt.row (7) && "five" in r.vt.row (7)), r.vt.all ());
        int x, y;
        r.vt.find ("error: four", out x, out y);
        var red = r.vt.look_at (x, y);
        r.vt.find ("three", out x, out y);
        check ("an error looks unlike the rest", red != r.vt.look_at (x, y), red);
        r.send ("o");
        check ("typing leaves the lines that have it", shows (r, "3 found") && !("three" in r.vt.all ()), r.vt.all ());
        r.send (Pty.ctrl ('c'));
        check ("Ctrl + C copies what's shown", shows (r, "Copied 3 lines")
               && r.vt.copied == "one\n(d:1): Gtk-WARNING **: two\nerror: four\n", r.vt.copied);
        r.send (Pty.UP);
        check ("…and the next key takes the message away", gone (r, "Copied 3 lines"), r.vt.all ());
        r.send (Pty.ENTER);
        check ("Enter shows the chosen one among the others", shows (r, "5 lines")
               && r.wait (() => "▎" in r.vt.row (4) && "WARNING" in r.vt.row (4)), r.vt.all ());
        r.send ("zzz");
        check ("a find with nothing says so, and offers no line to show", shows (r, "No matches")
               && !("Show in the log" in r.key_bar ()), r.vt.all ());
        r.send (Pty.ESC);
        check ("Esc shows every line again", shows (r, "5 lines") && "three" in r.vt.all (), r.vt.all ());
        check ("the chosen line's whole row has its colour", r.vt.look_at (60, 7) != r.vt.look_at (60, 6), r.vt.look_at (60, 7));
        r.send (Pty.F1);
        check ("F1 shows every key, without a cursor", shows (r, "THE LIST") && r.wait (() => !r.vt.cursor_on), r.vt.all ());
        var told = "";
        foreach (var what in new string[] {"Open the chosen log", "Find a log", "Copy the lines shown", "Find in the log", "Show the line among",
                                           "Go back to the list", "Up and down", "A page at a time", "First, last", "Choose a row", "Open it",
                                           "Scroll", "Press a key on the bar"})
            if (!shows (r, what))   // the sheet can come in two parts
                told += what + "; ";
        check ("…what each does, the mouse too", told == "", told);
        r.send (Pty.ESC);
        gone (r, "THE LIST");
        r.send (Pty.ESC);
        check ("Esc goes back to the list, on the same log", shows (r, "4 logs") && r.wait (() => "▎" in r.vt.row (3)), r.vt.all ());
        r.send (Pty.ENTER);
        shows (r, "5 lines");
        r.send ("two");
        shows (r, "1 found");
        r.send (Pty.with (Pty.UP, 3));
        check ("Alt + Up goes back from a find too, and the list is whole", shows (r, "4 logs"), r.vt.all ());
        r.send (Pty.DOWN);
        r.wait (() => "▎" in r.vt.row (4));
        r.send (Pty.ENTER);
        gone (r, "4 logs");
        r.send (Pty.ESC);
        check ("…on the one that was open, when it isn't the first", shows (r, "4 logs") && r.wait (() => "▎" in r.vt.row (4)), r.vt.all ());
        r.send (Pty.UP);
        r.wait (() => "▎" in r.vt.row (3));

        // the mouse
        r.send (Pty.mouse (65, 10, 4));
        check ("the wheel goes three down", r.wait (() => "▎" in r.vt.row (6)), r.vt.all ());
        r.type (Pty.click (10, 7));
        r.next_frame (0.3);
        check ("a click under the last one chooses nothing", "▎" in r.vt.row (6), r.vt.all ());
        r.send (Pty.mouse (64, 10, 4));
        check ("…and three up", r.wait (() => "▎" in r.vt.row (3)), r.vt.all ());
        r.type (Pty.click (10, 4));
        check ("a click chooses", r.wait (() => "▎" in r.vt.row (4)), r.vt.all ());
        r.type (Pty.click (10, 4));
        if (!r.wait (() => "1 line" in r.vt.all (), 0.5))   // the first one was too long ago: once more
            r.type (Pty.click (10, 4));
        check ("a double click opens", shows (r, "1 line") && "Settings" in r.vt.row (0), r.vt.all ());
        r.type (Pty.click (r.bar_x ("Back"), 23));
        check ("a click on a key on the bar presses it", shows (r, "4 logs"), r.vt.all ());
        r.send (Pty.ESC);
        r.wait (() => r.ended);
        r.pump ();
        check ("…and after all that, nothing went wrong underneath", r.ended && !("assertion" in r.raw.str), r.raw.str);
        r.close ();
    }

    /* More logs, and longer lines, than the window holds. */
    void scrolling () {
        for (var i = 1; i < 10; i++)
            put (@"many$i.log", "x\n", i);
        var r = start ({}, 60, 12);
        check ("a list longer than the window starts at its first", r.wait (() => "many1" in r.vt.row (3)), r.vt.all ());
        r.send (Pty.END);
        check ("…and End shows its last", r.wait (() => "▎" in r.vt.row (8)), r.vt.all ());
        r.send (Pty.PAGE_UP);
        check ("Page Up goes up by what the window holds, less one", r.wait (() => "▎" in r.vt.row (3) && "many7" in r.vt.row (3)), r.vt.all ());
        r.close ();
        for (var i = 1; i < 10; i++)
            FileUtils.unlink (Path.build_filename (rice, @"many$i.log"));
        put ("desktop.log", "a\nb\nlong " + string.nfill (60, 'x') + "end\nd\ne\nf\ng\nh\n");
        r = start ({"desktop"}, 60, 12);
        shows (r, "8 lines");
        var first = r.vt.row (3);
        r.send (Pty.UP);
        check ("a step up that needs no scrolling doesn't scroll, with a line cut at the top", "end" in first
               && r.wait (() => "▎" in r.vt.row (7)) && r.vt.row (3) == first, r.vt.all ());
        r.close ();
        r = new Pty.Run ({tree + "/bin/logs", "desktop"}, env (), tmp, 60, 2);
        r.wait (() => "Back" in r.vt.all ());
        r.send (Pty.ctrl ('c'));
        check ("in a window two rows high it still says what it did", shows (r, "Copied 8 lines")
               && "Back" in r.vt.row (1), r.vt.all ());
        r.resize (60, 5);
        check ("…and one of five has no room for the box, so there's none", r.wait (() => "Back" in r.vt.row (4)) && !("╭" in r.vt.all ()), r.vt.all ());
        r.close ();
    }

    string RED () {
        Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
        return new Tui.Palette (Tui.ColourDepth.TRUECOLOR).sgr (Tui.Style ("red"));
    }

    void long_ones () {
        var b = new StringBuilder ();
        for (var i = 0; i < 300; i++)
            b.append (@"line $i " + string.nfill (i % 7 * 20, 'x') + "end\n");
        put ("desktop.log", b.str, 60 * 24 * 40);   // 40 days ago
        var r = start ({"desktop"}, 60, 16);
        check ("logs NAME opens it, and its last line shows", shows (r, "300 lines") && shows (r, "line 299"), r.vt.all ());
        var title_then = r.vt.row (0);
        var whole = true;
        foreach (var k in new string[] {Pty.UP, Pty.UP, Pty.UP, Pty.PAGE_UP, Pty.PAGE_UP, Pty.DOWN, Pty.HOME, Pty.PAGE_DOWN, Pty.END}) {
            r.send (k);
            r.next_frame (1);
            var marks = 0;
            for (var y = 3; y < 13; y++)
                if ("▎" in r.vt.row (y))
                    marks++;
            whole = whole && marks > 0;
        }
        check ("wherever the keys go, the chosen line is on screen", whole, r.vt.all ());
        append ("desktop.log", "the newest\n");
        check ("a log being written is followed at its end", shows (r, "the newest") && shows (r, "301 lines"), r.vt.all ());
        check ("…and its title says when it was written last", "Desktop" in title_then && "Desktop" in r.vt.row (0)
               && r.vt.row (0) != title_then, title_then + " / " + r.vt.row (0));
        r.send (Pty.HOME);
        shows (r, "line 0 ");
        append ("desktop.log", "newer still\n");
        check ("…and further up it stays where you read", shows (r, "302 lines") && "line 0 " in r.vt.row (3), r.vt.all ());
        FileUtils.unlink (Path.build_filename (rice, "desktop.log"));
        var gone_said = shows (r, "It isn't there any more.");
        int gone_x, gone_y;
        r.vt.find ("It isn't there", out gone_x, out gone_y);
        check ("one that's deleted says so, and not in red", gone_said && r.vt.look_at (gone_x, gone_y) != RED (), r.vt.all ());
        r.close ();
        if (Posix.geteuid () != 0) {
            put ("settings.log", "one line\n");
            r = start ({"settings"});
            r.send (Pty.ctrl ('c'));
            check ("one line copied is 1 line", shows (r, "Copied 1 line."), r.vt.all ());
            r.close ();
            FileUtils.chmod (Path.build_filename (rice, "settings.log"), 0);
            r = start ({"settings"});
            var said = shows (r, "It can't be read (permission denied).");
            int x, y;
            r.vt.find ("It can't be read", out x, out y);
            check ("one that can't be read says so in red", said && r.vt.look_at (x, y) == RED (), r.vt.all ());
            r.close ();
            FileUtils.chmod (Path.build_filename (rice, "settings.log"), 0644);
        }
    }

    /* Lines that take more rows than the window has. */
    void taller () {
        var middle = "";   // every row of it is another
        for (var i = 0; i < 150; i++)
            middle += "%04d".printf (i);
        var tall = "first " + middle + " last";
        put ("desktop.log", "above\n" + tall + "\n");
        var r = start ({"desktop"}, 60, 12);   // 6 rows of 55
        check ("a last line taller than the window opens at its end", shows (r, "2 lines") && shows (r, " last"), r.vt.all ());
        var up = 0;
        while (up < 20 && !("first " in r.vt.all ())) {
            r.send (Pty.UP);
            r.next_frame (1);
            up++;
        }
        check ("…Up goes through it a row at a time", up == 6 && !(" last" in r.vt.all ()), @"$up " + r.vt.all ());
        r.send (Pty.UP);
        check ("…and on to the line above", r.wait (() => "▎" in r.vt.row (3) && "above" in r.vt.row (3)), r.vt.all ());
        r.send (Pty.DOWN);
        r.wait (() => "▎" in r.vt.row (3) && "first " in r.vt.row (3));
        r.send (Pty.PAGE_DOWN);
        r.next_frame (1);
        r.send (Pty.PAGE_DOWN);
        check ("…and Page Down to its end", shows (r, " last"), r.vt.all ());
        r.send (Pty.UP);
        r.next_frame (1);
        var here = r.vt.row (3);
        append ("desktop.log", "newer\n");
        check ("…a log that grows leaves you where you read", shows (r, "3 lines") && r.vt.row (3) == here, r.vt.all ());
        r.send (Pty.HOME);
        shows (r, "above");
        r.send (Pty.END);
        check ("…and End shows the last line", shows (r, "newer"), r.vt.all ());
        put ("desktop.log", "above\n" + tall + "\n");
        shows (r, "2 lines");
        r.send (Pty.END);
        shows (r, " last");
        r.resize (40, 12);
        check ("…a narrower window stays at the end", shows (r, " last"), r.vt.all ());
        append ("desktop.log", "newest\n");
        check ("…and goes on following it", shows (r, "newest"), r.vt.all ());
        r.close ();
        FileUtils.unlink (Path.build_filename (rice, "desktop.log"));
    }

    void new_kinds () {
        put ("mine.log", "of its own\n");
        var r = start ();
        check ("any .log in the folder is in the list, by its name", shows (r, "mine"), r.vt.all ());
        r.close ();
        int status;
        string err;
        var o = piped ({"mine"}, out status, out err);
        check ("…and logs NAME takes it", status == 0 && o == "of its own\n", o + err);
        FileUtils.unlink (Path.build_filename (rice, "mine.log"));
    }

    void in_a_pipe () {
        put ("settings.log", "\033[31mred\033[0m\nplain\n", 1);
        int status;
        string err;
        var o = piped ({}, out status, out err);
        check ("in a pipe the list is a path a line, the newest first", status == 0 && err == ""
               && o.has_prefix (rice + "/settings.log\n") && rice + "/update-20261220-100000/output.log\n" in o, o + err);
        o = piped ({"settings"}, out status, out err);
        check ("…and a log is its text", status == 0 && o == "red\nplain\n", o + err);
        var big = new StringBuilder ();
        for (var i = 0; big.len < 9 * 1024 * 1024; i++)
            big.append ("line %d of a long log, which goes on and on for a while\n".printf (i));
        put ("settings.log", big.str, 1);
        o = piped ({"settings"}, out status, out err);
        string why;
        var end = Logs.read_log (Path.build_filename (rice, "settings.log"), out why);
        check ("a very long log is whole in a pipe; in the window it's its end, from a whole line on, and that's said",
               status == 0 && o == big.str && end.length > 1000 && end[0].has_prefix ("The first ") && end[0].has_suffix (" aren't shown.")
               && end[1].has_prefix ("line ") && (end[1] + "\n") in big.str, "%d bytes, %s, %s".printf (o.length, end[0], end[1]));
        put ("settings.log", string.nfill (5000, 'x') + "the end", 1);
        end = Logs.read_log (Path.build_filename (rice, "settings.log"), out why, 1000);
        check ("…and one long line shows its end", end.length == 2 && end[1].length == 1000 && end[1].has_suffix ("the end"),
               string.joinv (" | ", end));
        put ("settings.log", "red\nplain\n", 1);
        if (Posix.geteuid () != 0) {
            FileUtils.chmod (Path.build_filename (rice, "settings.log"), 0);
            o = piped ({"settings"}, out status, out err);
            FileUtils.chmod (Path.build_filename (rice, "settings.log"), 0644);
            check ("…one it may not read says so", status == 1 && o == "" && "settings.log: It can't be read (permission denied)." in err, err);
        }
        var r = new Pty.Run ({"/bin/sh", "-c", "exec \"$0\" < /dev/null", tree + "/bin/logs"}, env (), tmp);
        r.wait (() => r.ended);
        r.pump ();
        check ("with a screen and no keyboard it says what it needs", r.ended && r.exit_status () == 1
               && "logs: needs a terminal." in r.raw.str, r.raw.str);
        r.close ();
        o = piped ({"test"}, out status, out err);
        check ("a kind with no log yet", status == 1 && o == "" && err == "logs: there's no test log yet.\n", err);
        o = piped ({"nonsense"}, out status, out err);
        check ("a word it doesn't know: exit 2", status == 2 && "nonsense isn't a log it knows. See logs --help." in err, err);
        o = piped ({"--help"}, out status, out err);
        check ("logs --help", status == 0 && "logs NAME" in o && err == "", err);
    }

    /* A program's own log: this program again, as Hyprland would start it. */
    void keeping () {
        try {
            var me = FileUtils.read_link ("/proc/self/exe");
            string o, e;
            int status;
            put ("kept.log", string.nfill (256001, 'x'));
            Process.spawn_sync (tmp, {me, "--keep"}, env (), SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                                null, null, null, out status);
            string text;
            FileUtils.get_contents (rice + "/kept.log", out text);
            check ("a program whose stderr goes nowhere keeps a log: its start, what it said, its exit",
                   Regex.match_simple ("^── [0-9: -]{19} start \\(pid \\d+\\) with this\nsaid\n── [0-9: -]{19} exit \\(pid \\d+\\)\n$", text), text);
            check ("…a big one makes room, and is kept once", FileUtils.test (rice + "/kept.log.old", FileTest.EXISTS));
            FileUtils.unlink (rice + "/kept.log");
            Process.spawn_sync (tmp, {me, "--keep", "again"}, env (), SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                                null, null, null, out status);
            FileUtils.get_contents (rice + "/kept.log", out text);
            check ("one that starts itself again goes on with its log: the new one's start and exit are in it",
                   text.split (" start (pid ").length == 3 && text.split (" exit (pid ").length == 2, text);
            FileUtils.unlink (rice + "/kept.log");
            Process.spawn_sync (tmp, {me, "--keep"}, env (), 0, null, out o, out e, out status);
            check ("one whose stderr somebody reads keeps none", e == "said\n" && !FileUtils.test (rice + "/kept.log", FileTest.EXISTS), e);
        } catch (Error e) {
            check ("a program's own log", false, e.message);
        }
    }

    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        if (args.length > 1 && args[1] == "--keep") {
            Common.keep_log ("kept", "with this");
            if (args.length > 2)
                Posix.execv ("/proc/self/exe", {args[0], "--keep"});
            printerr ("said\n");
            Common.log_line ("exit");
            return 0;
        }
        try {
            tree = Path.get_dirname (Path.get_dirname (Path.get_dirname (FileUtils.read_link ("/proc/self/exe"))));
            tmp = DirUtils.make_tmp ("logs-test-XXXXXX");
        } catch (Error e) {
            check ("a folder of the checks' own", false, e.message);
            return 1;
        }
        rice = tmp + "/state/rice";
        DirUtils.create_with_parents (rice, 0755);
        Tui.set_linux_console (false);
        Tui.set_cells_rule (Tui.Cells.KITTY);
        pieces ();
        empty ();
        browsing ();
        scrolling ();
        long_ones ();
        taller ();
        new_kinds ();
        in_a_pipe ();
        keeping ();
        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
        } catch (SpawnError e) {
        }
        print ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
