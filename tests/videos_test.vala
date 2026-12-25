/* The checks of Videos (bin/videos), end to end, for ./test: the program runs in a
 * pseudo-terminal of the checks' own (tests/pty.vala), keys go in as kitty sends them,
 * and what it draws is read back into cells. Each check is a line, "PASS name" or
 * "FAIL name<TAB>detail".
 *
 *   videos-test    the project's bin/videos, in a world of its own: its own HOME, XDG
 *                  folders and theme, and a stand-in for mpv on its PATH, which writes down
 *                  what it was asked to play and ends as the file's name says
 *
 * Nothing reaches the terminal it runs in, your videos or the desktop: no window opens. */
namespace VideosTest {
    int failed = 0;
    string tmp;
    string tree;
    string root;
    string home;
    string videos;
    Tui.Palette pal;
    string played;   // what the stand-in was run with, a line each time

    const int W = 90;
    const int H = 20;
    const string FOLDER = "\xf3\xb0\x89\x8b";   // U+F024B
    const string VIDEO = "\xf3\xb0\x88\xab";    // U+F022B

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.printf ("PASS %s\n", name);
        } else {
            stdout.printf ("FAIL %s\t%s\n", name.replace ("\n", " "), (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
            failed++;
        }
        stdout.flush ();
    }

    void write_file (string path, string text) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            check ("writes " + path, false, e.message);
        }
    }

    string read_file (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text;
        } catch (FileError e) {
            return "";
        }
    }

    string[] env (bool mpv = true) {
        var e = Environ.get ();
        foreach (var k in new string[] {"TMUX", "TMUX_PANE", "WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE",
                                         "COLUMNS", "LINES", "KITTY_PID", "KITTY_WINDOW_ID"})
            e = Environ.unset_variable (e, k);
        string[,] set = {{"HYPPUCCIN_ROOT", root}, {"HOME", home}, {"XDG_DATA_HOME", tmp + "/data"},
                         {"XDG_STATE_HOME", tmp + "/state"}, {"XDG_CONFIG_HOME", tmp + "/config"},
                         {"XDG_CACHE_HOME", tmp + "/cache"}, {"XDG_RUNTIME_DIR", tmp + "/run"},
                         {"TERM", "xterm-kitty"}, {"COLORTERM", "truecolor"}, {"LC_ALL", "C.UTF-8"},
                         {"DBUS_SESSION_BUS_ADDRESS", "unix:path=" + tmp + "/run/no-bus"},
                         {"PATH", mpv ? tmp + "/bin:/usr/bin" : tmp + "/none"}};
        for (var i = 0; i < set.length[0]; i++)
            e = Environ.set_variable (e, set[i, 0], set[i, 1]);
        return e;
    }

    Pty.Run start (bool mpv = true, string? file = null) {
        string[] argv = {Path.build_filename (tree, "bin", "videos")};
        if (file != null)
            argv += file;
        return new Pty.Run (argv, env (mpv), home, W, H, "kitty",
                            Path.build_filename (tmp, "stderr.txt"));
    }

    int plain (string[] args, out string out_text, out string err_text) {
        string[] argv = {Path.build_filename (tree, "bin", "videos")};
        foreach (var a in args)
            argv += a;
        int status = -1;
        out_text = err_text = "";
        try {
            Process.spawn_sync (home, argv, env (), 0, null, out out_text, out err_text, out status);
        } catch (SpawnError e) {
            err_text = e.message;
        }
        return Process.if_exited (status) ? Process.exit_status (status) : -1;
    }

    /* The row that shows name (-1: none), and whether it's the chosen one. */
    int row_of (Pty.Run r, string name) {
        for (var y = 3; y < H - 3; y++)
            if (r.vt.part (y, 1, W - 1).contains ("  " + name + " "))
                return y;
        return -1;
    }

    bool chosen (Pty.Run r, string name) {
        return r.wait (() => {
            var y = row_of (r, name);
            return y > 0 && r.vt.cells[y * W + 1] == "\u258e";
        }, 2);
    }

    /* Whether the status line comes to say text, in red. */
    bool says_in_red (Pty.Run r, string text) {
        return r.wait (() => r.status_line () == text && r.vt.look_at (1, H - 2) == pal.sgr (Tui.Style ("red")));
    }

    /* How many times the stand-in was run, once it's been n times or a while has gone. */
    int times (Pty.Run r, int n) {
        r.wait (() => read_file (played).split ("\n").length - 1 >= n, 3);
        r.settle (150);
        return read_file (played).split ("\n").length - 1;
    }

    void commands () {
        string o, e;
        var st = plain ({"--help"}, out o, out e);
        check ("videos --help says what it does, first",
               st == 0 && o.has_prefix ("videos finds your videos and plays them in mpv, from the terminal.\n"), o);
        st = plain ({"--loud"}, out o, out e);
        check ("an option it doesn't take is refused (2)", st == 2 && "--loud isn't an option it takes." in e, e);
        st = plain ({"a.mp4", "b.mp4"}, out o, out e);
        check ("two videos are refused (2)", st == 2 && "it plays one video at a time." in e, e);
        st = plain ({"gone.mp4"}, out o, out e);
        check ("a video that isn't there is said (1)", st == 1 && e == "videos: ~/gone.mp4 isn't there. Check the name, then try again.\n", e);
        DirUtils.create_with_parents (home + "/Stuff", 0755);
        st = plain ({"Stuff"}, out o, out e);
        check ("a folder too (1)", st == 1 && e == "videos: ~/Stuff is a folder. Give it a video.\n", e);
        st = plain ({}, out o, out e);
        check ("without a terminal it says where to open it (1)",
               st == 1 && e == "videos: needs a terminal. Open it in kitty, or run it from one.\n", e);
    }

    /* The checks' own terminal: keys sent once it's gone are dropped, not tried for ever. */
    void gone_terminal () {
        var r = start ();
        r.finish ();
        var t0 = get_monotonic_time ();
        r.send ("x");
        var took = (get_monotonic_time () - t0) / 1000;
        check ("the checks' terminal: once it's gone, what's sent to it is dropped at once", took < 2000, "%lld ms".printf (took));
    }

    void empty () {
        var r = start ();
        check ("no videos folder yet: it says where to put them",
               r.shows ("No videos in ~/Videos yet.") && r.shows ("Put some there, and they show here."), r.vt.all ());
        check ("…and the Key bar offers only Close", r.bar_says ("Close Esc") && !r.key_bar ().contains ("Enter"), r.key_bar ());
        check ("Esc closes it", r.close () && r.exit_status () == 0);
    }

    void browsing () {
        foreach (var f in new string[] {"Films/Old ones/Metropolis.mkv", "Films/Nordic 10.mp4", "Films/Nordic 2.mp4",
                                         "Films/Nordic 2.srt", "Empty/readme.txt", "holiday.mp4", "broken.webm", "long.avi",
                                         "notes.txt", "song.mp3", ".hidden.mp4", "-dash.mov", "wmv.asf", "picky.ogv"})
            write_file (Path.build_filename (videos, f), "x");
        if (Posix.geteuid () != 0) {
            FileUtils.chmod (videos, 0);
            var shut = start ();
            var text = shut.shows ("You don't have permission to open ~/Videos.");
            int x, y;
            shut.vt.find ("You don't have", out x, out y);
            check ("a folder that can't be read says so in red", text && shut.vt.look_at (x, y) == pal.sgr (Tui.Style ("red")), shut.vt.all ());
            shut.close ();
            FileUtils.chmod (videos, 0755);
        }
        var before = listing ();
        var r = start ();
        check ("it lists the folders, then the videos, and counts them", r.shows ("2 folders, 6 videos")
               && row_of (r, "Empty") == 3 && row_of (r, "Films") == 4 && row_of (r, "holiday.mp4") > 4, r.vt.all ());
        check ("…each with its glyph", r.vt.cells[row_of (r, "Films") * W + 2] == FOLDER
               && r.vt.cells[row_of (r, "holiday.mp4") * W + 2] == VIDEO
               && r.vt.cells[row_of (r, "wmv.asf") * W + 2] == VIDEO, r.vt.all ());
        check ("…and nothing else: no text, songs or hidden files", !("notes.txt" in r.vt.all ()) && !("song.mp3" in r.vt.all ())
               && !(".hidden" in r.vt.all ()), r.vt.all ());
        check ("a video's row says its size", r.vt.row (row_of (r, "holiday.mp4")).contains ("1 byte"),
               r.vt.row (row_of (r, "holiday.mp4")));
        check ("the first is chosen, and the Key bar says Open", chosen (r, "Empty") && r.bar_says ("Open Enter   Close Esc")
               && r.key_bar ().chomp ().has_suffix ("All keys F1"), r.key_bar ());

        r.type ({Pty.ENTER});
        check ("Enter opens a folder: its name in the title, and no videos in it said",
               r.shows ("No videos in Empty.") && r.vt.row (0).contains (" Empty "), r.vt.all ());
        check ("…the Key bar says Back", r.bar_says ("Back Esc"), r.key_bar ());
        r.type ({Pty.ESC});
        check ("Esc goes back up, the folder it was in chosen", r.shows ("2 folders") && chosen (r, "Empty"), r.vt.all ());
        r.type ({Pty.DOWN, Pty.ENTER});
        check ("names sort as people read them (2 before 10), and subtitles aren't listed",
               r.shows ("1 folder, 2 videos") && row_of (r, "Old ones") == 3 && row_of (r, "Nordic 2.mp4") == 4
               && row_of (r, "Nordic 10.mp4") == 5, r.vt.all ());
        r.type ({Pty.ENTER});
        check ("a folder in a folder: the title says both", r.shows ("Films \u00b7 Old ones") && r.shows ("Metropolis.mkv"),
               r.vt.all ());
        r.type ({Pty.with (Pty.UP, 3)});
        check ("Alt + Up goes back up too", chosen (r, "Old ones"), r.vt.all ());
        r.type ({Pty.ESC});
        check ("…and Esc to the top", r.shows ("6 videos") && chosen (r, "Films"), r.vt.all ());

        // playing
        r.type ({"h", "o", "l"});
        check ("typing finds, and counts", r.shows ("1 found") && chosen (r, "holiday.mp4"), r.vt.all ());
        check ("…the Key bar says Play and Clear", r.bar_says ("Play Enter   Clear Esc"), r.key_bar ());
        r.type ({Pty.ctrl ('f'), "l", "o", "n"});
        check ("Ctrl + F selects the find: what's typed next takes its place", r.shows ("1 found") && chosen (r, "long.avi"), r.vt.all ());
        r.type ({Pty.ctrl ('f'), "h", "o", "l"});
        chosen (r, "holiday.mp4");
        r.send (Pty.ENTER + Pty.ENTER + Pty.ENTER + Pty.ENTER);   // held down: at once, however busy the computer is
        check ("Enter plays the video in mpv, in a window, its path after --",
               times (r, 1) == 1 && read_file (played) == "--terminal=no|--force-window=yes|--|%s/holiday.mp4|\n".printf (videos),
               read_file (played));
        check ("…once, with Enter held down", times (r, 2) == 1, read_file (played));
        check ("…and the list stays, saying nothing", r.shows ("1 found") && r.status_line () == "", r.status_line ());
        r.type ({"z"});
        r.shows ("No matches");
        int nx, ny;
        r.vt.find ("No matches", out nx, out ny);
        check ("nothing found is counted as that, and said in the middle", r.shows ("none found")
               && ny > 4 && nx > 10,
               r.vt.all ());
        r.type ({Pty.BACKSPACE, Pty.ESC});
        check ("Esc clears the find, the chosen video kept", r.shows ("6 videos") && chosen (r, "holiday.mp4"), r.vt.all ());

        r.type (Pty.click (10, row_of (r, "-dash.mov")));
        check ("a click chooses", chosen (r, "-dash.mov"), r.vt.all ());
        // two clicks at once: a double click by themselves, should the first have been too long ago
        var again = string.joinv ("", Pty.click (10, row_of (r, "-dash.mov")));
        r.send (again + again);
        check ("…and a second plays it, a name that starts with a dash too", times (r, 2) == 2
               && read_file (played).has_suffix ("--|%s/-dash.mov|\n".printf (videos)), read_file (played));

        // what mpv says back
        r.type ({"b", "r", "o", "k", Pty.ENTER});
        check ("a video mpv can't play is said, in red",
               says_in_red (r, "Couldn't play broken.webm: the file may be damaged."), r.status_line ());
        r.type ({Pty.ESC});
        check ("…until the next key", r.wait (() => r.status_line () == ""), r.status_line ());
        r.type ({"p", "i", "c", Pty.ENTER});
        check ("mpv ending with an error is said too",
               r.wait (() => r.status_line () == "Couldn't play picky.ogv. Run mpv in a terminal to see why."), r.status_line ());
        r.type ({Pty.ESC});

        // nothing here changes a file
        r.type ({Pty.HOME, Pty.DELETE, Pty.F2, Pty.F7, Pty.INSERT, Pty.ctrl ('x'), Pty.ctrl ('c'), Pty.ctrl ('v'), Pty.TAB,
                 Pty.ctrl ('z')});
        r.settle ();
        check ("Delete, F2, F7, Ctrl + X, C and V do nothing: no file changed", listing () == before
               && r.shows ("2 folders, 6 videos"), listing ());

        // the folder changes on disk
        write_file (Path.build_filename (videos, "new.mp4"), "x");
        check ("a video that arrives shows by itself", r.shows ("7 videos"), r.vt.all ());
        r.type ({Pty.HOME, Pty.DOWN, Pty.ENTER});
        r.shows ("Nordic 2.mp4");
        FileUtils.rename (Path.build_filename (videos, "Films"), Path.build_filename (videos, "Cinema"));
        check ("the folder it's in goes: it's back up", r.shows ("Cinema") && r.shows ("7 videos"), r.vt.all ());

        // every key, and a small window
        r.type ({Pty.F1});
        check ("F1 shows every key", r.shows ("Keys") && r.shows ("THE LIST") && r.shows ("THE MOUSE")
               && r.bar_says ("Close Esc") && !("\u2026 \u00b7" in r.vt.all ()), r.vt.all ());
        r.type ({Pty.ESC});
        r.resize (20, 5);
        var fits = r.wait (() => r.key_bar ().chomp () == " Open Enter") && r.vt.row (0).strip () == "";
        var small = r.vt.all ();
        r.resize (W, H);
        check ("a window too small draws what fits, the Key bar, and all of it comes back", fits && r.shows ("7 videos"),
               small + r.vt.all ());
        r.type ({Pty.F1});
        r.shows ("Keys");
        r.resize (W, 3);
        r.wait (() => r.vt.row (2).contains ("Close Esc"), 3);
        r.type ({Pty.DOWN});   // past the row above its title
        check ("three rows high, every key scrolls in the first", r.wait (() => r.vt.row (0).contains ("Keys")
               && r.vt.row (2).contains ("Close Esc"), 3), r.vt.all ());
        r.type ({Pty.ESC});
        r.resize (W, H);
        r.shows ("7 videos");
        r.type ({"b", "r", "o", "k", Pty.ENTER});
        says_in_red (r, "Couldn't play broken.webm: the file may be damaged.");
        r.resize (W, 2);
        check ("two rows high, the status line has the first", r.wait (() => r.vt.row (0).contains ("Couldn't play broken.webm"), 3),
               r.vt.all ());
        r.resize (W, H);
        r.type ({Pty.ESC});
        r.shows ("7 videos");

        // a video plays on without it
        r.type ({"l", "o", "n", "g"});
        chosen (r, "long.avi");
        r.type ({Pty.ENTER});
        times (r, 6);
        check ("Esc closes Videos", r.close () && r.exit_status () == 0);
        var end = get_monotonic_time () + 4 * TimeSpan.SECOND;
        while (!FileUtils.test (tmp + "/played-on", FileTest.EXISTS) && get_monotonic_time () < end)
            Thread.usleep (20000);
        check ("…and the video that's playing goes on", FileUtils.test (tmp + "/played-on", FileTest.EXISTS));
        check ("it wrote nothing to stderr", read_file (tmp + "/stderr.txt") == "", read_file (tmp + "/stderr.txt"));
    }

    /* videos FILE, as an app that opens a video runs it. */
    void opened_with () {
        var before = listing ();
        FileUtils.unlink (played);
        var r = start (true, videos + "/Cinema/Old ones/Metropolis.mkv");
        check ("a video it's opened with plays, once", times (r, 1) == 1
               && read_file (played) == "--terminal=no|--force-window=yes|--|%s/Cinema/Old ones/Metropolis.mkv|\n".printf (videos),
               read_file (played));
        check ("…its folder open, and the video chosen", r.shows ("Cinema \u00b7 Old ones") && chosen (r, "Metropolis.mkv"),
               r.vt.all ());
        r.type ({Pty.ESC});
        check ("…and Esc goes back up the way there", r.shows ("1 folder, 2 videos") && chosen (r, "Old ones"), r.vt.all ());
        r.type ({Pty.ESC});
        check ("…to the top", r.shows ("2 folders") && chosen (r, "Cinema"), r.vt.all ());
        r.close ();

        r = start (true, "Videos/-dash.mov");
        check ("one in the videos folder itself, its path as typed: the top, the video chosen", chosen (r, "-dash.mov")
               && times (r, 2) == 2 && read_file (played).has_suffix ("--|%s/-dash.mov|\n".printf (videos)), r.vt.all ());
        check ("…and Esc closes it", r.close () && r.exit_status () == 0);

        write_file (tmp + "/elsewhere/Clips/one 100%.mp4", "x");
        write_file (tmp + "/elsewhere/Clips/two.mp4", "x");
        r = start (true, "file://" + tmp + "/elsewhere/Clips/one%20100%25.mp4");
        check ("one that's somewhere else, by its address: its own folder's videos", r.shows ("2 videos")
               && r.vt.row (0).contains (" Clips ") && chosen (r, "one 100%.mp4") && times (r, 3) == 3
               && read_file (played).has_suffix ("/elsewhere/Clips/one 100%.mp4|\n"), r.vt.all () + read_file (played));
        r.type ({Pty.ESC});
        check ("…and Esc goes to the videos folder", r.shows ("2 folders"), r.vt.all ());
        r.close ();

        r = start (true, videos + "/broken.webm");
        check ("one mpv can't play is said, the list there to choose another",
               r.wait (() => r.status_line () == "Couldn't play broken.webm: the file may be damaged.")
               && chosen (r, "broken.webm"), r.status_line ());
        r.close ();
        check ("no file changed", listing () == before, listing ());
        r = start (false, videos + "/holiday.mp4");
        check ("without mpv it says what it needs", r.wait (() => r.status_line () == "Playing a video needs the mpv package.")
               && chosen (r, "holiday.mp4"), r.status_line ());
        r.close ();
    }

    void no_mpv () {
        var r = start (false);
        check ("without mpv it says what it needs, and doesn't offer Play",
               r.wait (() => r.status_line () == "Playing a video needs the mpv package."), r.status_line ());
        r.type ({"h", "o", "l"});
        check ("…the Key bar", chosen (r, "holiday.mp4") && !r.key_bar ().contains ("Play"), r.key_bar ());
        r.type ({Pty.ENTER});
        check ("…and Enter says it again", r.wait (() => r.status_line () == "Playing a video needs the mpv package."),
               r.status_line ());
        r.close ();
    }

    /* Every file under the videos folder, with its size and time. */
    string listing () {
        try {
            string o;
            Process.spawn_command_line_sync ("find %s -printf '%%P %%s %%T@\\n'".printf (Shell.quote (videos)), out o);
            var lines = o.split ("\n");
            var sorted = new GenericArray<string> ();
            foreach (var l in lines)
                sorted.add (l);
            sorted.sort (strcmp);
            return string.joinv ("\n", sorted.data);
        } catch (SpawnError e) {
            return e.message;
        }
    }

    int main (string[] args) {
        try {
            tree = Path.get_dirname (Path.get_dirname (Path.get_dirname (FileUtils.read_link ("/proc/self/exe"))));
            tmp = DirUtils.make_tmp ("videos-test-XXXXXX");
        } catch (Error e) {
            check ("a folder of the checks' own", false, e.message);
            return 1;
        }
        if (!FileUtils.test (Path.build_filename (tree, "bin", "videos"), FileTest.IS_EXECUTABLE)) {
            check ("bin/videos is built", false, "make it first: make bin/videos");
            return 1;
        }
        root = Path.build_filename (tmp, "root");
        home = Path.build_filename (tmp, "home");
        videos = Path.build_filename (home, "Videos");
        played = Path.build_filename (tmp, "played");
        write_file (Path.build_filename (root, "rice.toml"), "[input]\nrepeat_delay = 200\n");
        write_file (Path.build_filename (root, "desktop", "theme.ini"),
                    read_file (Path.build_filename (tree, "desktop", "theme.ini")));
        write_file (Path.build_filename (tmp, "bin", "mpv"), """#!/bin/sh
{ printf '%%s|' "$@"; echo; } >> "%s"   # each word on its own: a path cut in two is seen
case "$*" in
    *broken*) exit 2 ;;
    *picky*) exit 1 ;;
    *long*) sleep 1.5; : > "%s/played-on" ;;
esac
""".printf (played, tmp));
        FileUtils.chmod (Path.build_filename (tmp, "bin", "mpv"), 0755);
        foreach (var d in new string[] {"data", "state", "cache", "run", "config", "none"})
            DirUtils.create_with_parents (Path.build_filename (tmp, d), 0700);
        DirUtils.create_with_parents (home, 0755);
        Tui.set_linux_console (false);
        Tui.set_cells_rule (Tui.Cells.KITTY);
        Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
        pal = new Tui.Palette (Tui.ColourDepth.TRUECOLOR);

        commands ();
        gone_terminal ();
        empty ();
        browsing ();
        opened_with ();
        no_mpv ();

        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
        } catch (SpawnError e) {
        }
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
