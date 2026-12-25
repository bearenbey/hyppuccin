/* videos.vala — Videos (bin/videos), hyppuccin's own video browser in the terminal:
 * DESIGN.md › Make it simple, one job: it finds a video and plays it in mpv.
 *
 *   videos         the folders and the videos in your videos folder (tools/userdirs.vala)
 *   videos FILE    FILE played, the list open on its folder: what an app that opens a video
 *                  runs, once Videos is chosen in Settings → Default apps
 *
 * The list is a Menu in terminal cells: a search field that counts, the folders, then the
 * videos (other files aren't shown). Enter opens a folder or plays a video, Esc goes back
 * up and, at the top, closes; the box's title says where it is (Films · Old ones). It
 * only looks: nothing here renames, moves or deletes a file. The list follows the folder
 * on disk (files/folder.vala, which reads it as Files does).
 *
 * mpv plays in a window and a session of its own, with its own keys, so a video goes on
 * when Videos closes. A video it can't play is said on the status line, and so is mpv
 * missing (install.sh installs it). The last line is the Key bar, and F1 shows every key;
 * both come from one table (Tui.Keys). tests/videos_test.vala checks it end to end, in
 * pseudo-terminals, with a stand-in for mpv. */
namespace Videos {

    const string HELP = """videos finds your videos and plays them in mpv, from the terminal.

  videos          the folders and videos in your videos folder: type to find one,
                  Enter opens a folder or plays a video
  videos FILE     plays FILE, and opens on its folder
  videos --help   this text

Your videos folder is ~/Videos, or the one chosen in Settings → Default apps. Esc
goes back up, and at the top it closes Videos. A video that's playing goes on. F1
shows every key.""";

    const int64 MULTI_CLICK = 400000;      // µs: a double click
    const int WHEEL_ROWS = 3;
    // videos GIO doesn't name video/: Windows Media, RealMedia and MXF
    const string[] ALSO_VIDEOS = {"application/vnd.ms-asf", "application/vnd.rn-realmedia", "application/mxf"};
    const int CANT_PLAY = 2;               // mpv's exit status for a file it couldn't play
    const string NO_MPV = "Playing a video needs the mpv package.";

    bool is_video (Files.Entry e) {
        return (e.kind == Files.Kind.FILE || e.kind == Files.Kind.LINK) && !e.dir
               && (e.content_type.has_prefix ("video/") || e.content_type in ALSO_VIDEOS);
    }

    bool mpv_here () {
        return Environment.find_program_in_path ("mpv") != null;
    }

    /* A folder on the way down from the videos folder. */
    class Place : Object {
        public string path;
        public string name;          // as its row said it ("": the videos folder)
        public string chosen = "";   // the row chosen in it, by its path, while a folder in it is open

        public Place (string path, string name) {
            this.path = path;
            this.name = name;
        }
    }

    class App : Object {
        MainLoop loop = new MainLoop ();
        Tui.Terminal? term = null;
        Tui.Screen screen;
        Tui.Keys keys = new Tui.Keys ();
        Tui.KeyRow[] list_bar = {};
        Tui.KeyRow[] sheet_bar = {};
        Tui.KeyRow all_keys;
        Tui.Cheatsheet? sheet = null;
        Notes.Field find = new Notes.Field ();
        string status_text = "";
        Tui.Tone status_tone = Tui.Tone.MUTED;

        GenericArray<Place> places = new GenericArray<Place> ();   // the videos folder, then the folders opened
        Files.Folder folder;
        Files.Entry[] rows = {};     // what's shown: folders, then videos, that the find finds
        int chosen = 0;
        int top = 0;
        string clock = Common.time_format ();
        int64 click_time = 0;
        int click_y = -1;
        int64 enter_time = 0;        // the last Enter, and whether it played a video:
        bool enter_played = false;   // held down, it plays it once
        int64 held = (Tui.repeat_delay () + 150) * TimeSpan.MILLISECOND;
        string? first;               // the video it was opened with, played once it's on screen

        public App (string? first) {
            this.first = first;
            make_keys ();
            places.add (new Place (UserDirs.videos (), ""));
            if (first != null)
                go_to (first);
            open_place ();
            if (!mpv_here ())
                say (NO_MPV, Tui.Tone.ERROR);
        }

        public int run () {
            term = new Tui.Terminal ();
            try {
                term.start ();
            } catch (IOError e) {
                printerr ("videos: needs a terminal. Open it in kitty, or run it from one.\n");
                return 1;
            }
            screen = new Tui.Screen (term.width, term.height);
            term.key.connect (on_key);
            term.resized.connect ((w, h) => {
                screen.resize (w, h);
                draw ();
            });
            if (first != null)
                play (first);
            draw ();
            loop.run ();
            folder.unwatch ();
            term.stop ();
            return 0;
        }

        void say (string text, Tui.Tone tone = Tui.Tone.MUTED) {
            status_text = text;
            status_tone = tone;
        }

        // ── The list ──

        Place here () {
            return places[places.length - 1];
        }

        Files.Entry? current () {
            return chosen < rows.length ? rows[chosen] : null;
        }

        /* Down to the folder that holds the video at path, the video chosen: through each
         * folder on the way, so Esc goes back up them. A folder that isn't in the videos
         * folder is right under it. */
        void go_to (string path) {
            var from = File.new_for_path (here ().path);
            var dir = File.new_for_path (Path.get_dirname (path));
            var way = from.get_relative_path (dir);
            if (way != null) {
                foreach (var name in way.split ("/")) {
                    var next = Path.build_filename (here ().path, name);
                    here ().chosen = next;
                    places.add (new Place (next, Filename.display_name (name)));
                }
            } else if (!dir.equal (from)) {
                places.add (new Place (dir.get_path (), Filename.display_basename (dir.get_path ())));
            }
            here ().chosen = Path.build_filename (here ().path, Path.get_basename (path));
        }

        /* Read the folder it's in now, and follow it on disk. */
        void open_place () {
            if (folder != null)
                folder.unwatch ();
            folder = new Files.Folder (here ().path);
            folder.load ();
            folder.changed.connect (on_changed);
            folder.watch ();
            find.set_value ("");
            top = 0;
            refill (here ().chosen, 0);
        }

        /* The rows the find finds, the one at path keep chosen (gone: the one at row or). */
        void refill (string keep, int or) {
            Files.Entry[] found = {};
            chosen = -1;
            foreach (var e in folder.entries.data) {
                if (!(e.dir || is_video (e)) || !Files.name_matches (e.name, find.value))
                    continue;
                if (e.path == keep)
                    chosen = found.length;
                found += e;
            }
            rows = found;
            if (chosen < 0)
                chosen = or.clamp (0, int.max (rows.length - 1, 0));
        }

        /* It changed on disk and was read again. A folder that's gone: up to one that's there. */
        void on_changed () {
            if (folder.error != null && places.length > 1 && !FileUtils.test (here ().path, FileTest.IS_DIR)) {
                while (places.length > 1 && !FileUtils.test (here ().path, FileTest.IS_DIR))
                    places.remove_index (places.length - 1);
                open_place ();
            } else {
                var e = current ();
                refill (e != null ? e.path : "", chosen);
            }
            draw ();
        }

        /* Up a folder, the one it was in chosen. → false at the top */
        bool back () {
            if (places.length < 2)
                return false;
            places.remove_index (places.length - 1);
            open_place ();
            return true;
        }

        void open_chosen () {
            var e = current ();
            if (e == null)
                return;
            if (e.dir) {
                here ().chosen = e.path;
                places.add (new Place (e.path, e.name));
                open_place ();
            } else {
                play (e.path);
            }
        }

        // ── Playing ──

        /* Start mpv on the video at path, in a session of its own (closing Videos' terminal leaves it
         * playing). A window even for a file with sound only, so there's one to close. */
        void play (string path) {
            if (!mpv_here ()) {
                say (NO_MPV, Tui.Tone.ERROR);
                return;
            }
            var name = Filename.display_basename (path);
            Pid pid;
            try {
                Process.spawn_async (Files.home_dir (), {"mpv", "--terminal=no", "--force-window=yes", "--", path}, null,
                                     SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD
                                     | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                                     () => Posix.setsid (), out pid);
            } catch (SpawnError err) {
                say ("Couldn't start mpv: %s.".printf (err.message), Tui.Tone.ERROR);
                return;
            }
            ChildWatch.add (pid, (p, status) => {
                Process.close_pid (p);
                var code = Process.if_exited (status) ? Process.exit_status (status) : 0;   // stopped by a signal: somebody's choice
                if (code == CANT_PLAY)
                    say ("Couldn't play %s: the file may be damaged.".printf (name), Tui.Tone.ERROR);
                else if (code == 1)
                    say ("Couldn't play %s. Run mpv in a terminal to see why.".printf (name), Tui.Tone.ERROR);
                else
                    return;
                draw ();
            });
        }

        // ── Keys and the mouse ──

        void make_keys () {
            var enter = new Tui.Key (Tui.KeyKind.ENTER);
            var esc = new Tui.Key (Tui.KeyKind.ESC);
            var list = "The list", mouse_ = "The mouse";
            var play_row = keys.add (list, "Play", "Enter", enter).sheet ("Play the chosen video in mpv")
                               .when (() => current () != null && !current ().dir && mpv_here ());
            var open_row = keys.add (list, "Open", "Enter", enter).sheet ("Open the chosen folder")
                               .when (() => current () != null && current ().dir);
            keys.add (list, "Find in the folder", "Typing").or ("Ctrl + F");
            keys.add (list, "Up and down the list", "Up, Down");
            keys.add (list, "A page at a time", "Page Up, Page Down");
            keys.add (list, "First, last", "Home, End");
            var clear = keys.add (list, "Clear", "Esc", esc).sheet ("Clear the find").when (() => find.value != "");
            var back_row = keys.add (list, "Back", "Esc", esc).sheet ("Go back up").or ("Alt + Up")
                               .when (() => find.value == "" && places.length > 1);
            var close = keys.add (list, "Close", "Esc", esc).sheet ("Close Videos: a video plays on")
                            .when (() => find.value == "" && places.length < 2);
            all_keys = keys.add (list, "All keys", "F1", new Tui.Key (Tui.KeyKind.F1));
            keys.add (mouse_, "Choose a row", "Click");
            keys.add (mouse_, "Play it, or open it", "Double click");
            keys.add (mouse_, "Scroll", "Wheel");
            keys.add (mouse_, "Press a key on the bar", "Click");
            var close_sheet = keys.add ("", "Close", "Esc", esc);
            list_bar = {play_row, open_row, clear, back_row, close};
            sheet_bar = {close_sheet};
        }

        void on_key (Tui.Key key) {
            var k = key;
            // a click on a hint of the Key bar does what its key does
            if (k.kind == Tui.KeyKind.MOUSE && k.action == Tui.MouseAction.PRESS && k.button == 1
                && k.y == screen.height - 1) {
                var row = keys.hint_at (k.x, k.y);
                if (row == null || row.press == null)
                    return;
                k = row.press;
            }
            if (k.kind != Tui.KeyKind.MOUSE)
                say ("");
            if (k.matches (Tui.KeyKind.F1))   // every key; F1 or Esc again, and all is as it was
                sheet = sheet == null ? keys.sheet () : null;
            else if (sheet != null && k.matches (Tui.KeyKind.ESC))
                sheet = null;
            else if (sheet != null)
                sheet.scroll (k);
            else if (k.kind == Tui.KeyKind.MOUSE)
                mouse (k);
            else
                list_key (k);
            draw ();
        }

        /* Enter: open or play the chosen row. A held key repeats, and it plays a video once. */
        void enter () {
            var now = get_monotonic_time ();
            var repeat = enter_played && now - enter_time < held;
            enter_time = now;
            if (repeat)
                return;
            var e = current ();
            enter_played = e != null && !e.dir;
            open_chosen ();
        }

        void list_key (Tui.Key k) {
            var page = int.max (list_rows () - 1, 1);
            var last = int.max (rows.length - 1, 0);
            var finding = find.value != "";
            if (!k.matches (Tui.KeyKind.ENTER))
                enter_played = false;
            if (k.matches (Tui.KeyKind.ESC)) {
                if (finding) {
                    var e = current ();
                    find.set_value ("");
                    refill (e != null ? e.path : "", 0);
                } else if (!back ()) {
                    loop.quit ();
                }
            } else if (k.matches (Tui.KeyKind.ENTER)) {
                enter ();
            } else if (k.matches (Tui.KeyKind.UP, Tui.Mods.ALT)) {
                back ();
            } else if (k.matches (Tui.KeyKind.UP)) {
                chosen = int.max (chosen - 1, 0);
            } else if (k.matches (Tui.KeyKind.DOWN)) {
                chosen = int.min (chosen + 1, last);
            } else if (k.matches (Tui.KeyKind.PAGE_UP)) {
                chosen = int.max (chosen - page, 0);
            } else if (k.matches (Tui.KeyKind.PAGE_DOWN)) {
                chosen = int.min (chosen + page, last);
            } else if (k.matches (Tui.KeyKind.HOME)) {
                chosen = 0;
            } else if (k.matches (Tui.KeyKind.END)) {
                chosen = last;
            } else if (k.matches_char ('f', Tui.Mods.CTRL)) {
                find.text.select_all ();
            } else {
                bool edited;
                if (find.key (k, false, out edited) && edited)
                    refill ("", 0);
            }
        }

        void mouse (Tui.Key k) {
            var shown = list_rows ();
            switch (k.action) {
            case Tui.MouseAction.WHEEL_UP:
                top = int.max (top - WHEEL_ROWS, 0);
                chosen = chosen.clamp (top, int.max (top + shown - 1, 0));
                return;
            case Tui.MouseAction.WHEEL_DOWN:
                top = int.max (int.min (top + WHEEL_ROWS, rows.length - shown), 0);
                chosen = chosen.clamp (top, int.max (int.min (top + shown, rows.length) - 1, 0));
                return;
            case Tui.MouseAction.PRESS:
                if (k.button != 1)
                    return;
                var now = get_monotonic_time ();
                var again = now - click_time < MULTI_CLICK && k.y == click_y;
                click_time = again ? 0 : now;   // a third click starts over
                click_y = k.y;
                var r = top + k.y - 3;
                if (k.y < 3 || k.y >= 3 + shown || r >= rows.length)
                    return;
                if (again && r == chosen) {
                    say ("");
                    open_chosen ();
                    return;
                }
                chosen = r;
                return;
            default:
                return;
            }
        }

        // ── Drawing ──
        //
        // A rounded box, its title the folders opened: the search field, a line and the
        // rows. Under the box the status line, and the Key bar last.

        int list_rows () {
            return int.max (screen.height - 2 - 4, 0);
        }

        void draw () {
            if (term == null || !term.running)
                return;
            screen.clear ();
            screen.hide_cursor ();
            var w = screen.width, h = screen.height;
            if (sheet != null) {
                if (h >= 3)
                    sheet.draw (screen, 0, 0, w, h - 2);
            } else if (w >= 8 && h >= 7) {
                draw_list ();
            }
            if (h >= 2)
                Tui.status_line (screen, 0, h - 2, w, status_text, status_tone);
            if (h >= 1)
                keys.draw_bar (screen, 0, h - 1, w, sheet != null ? sheet_bar : list_bar, sheet != null ? null : all_keys);
            term.present (screen);
        }

        void draw_list () {
            var w = screen.width;
            string[] names = {};
            for (var i = 1; i < places.length; i++)
                names += places[i].name;
            Tui.box (screen, 0, 0, w, screen.height - 2, "border_hi",
                     names.length > 0 ? string.joinv (" \u00b7 ", names) : null);
            var cx = Tui.search_field (screen, 1, 1, w - 2, find.value, find.text.cursor.col, count ());
            find.mark_selection (screen, 1, cx);
            Tui.hline (screen, 0, 2, w, "border_hi");
            screen.set_cursor (cx, 1);
            var shown = list_rows ();
            if (rows.length == 0) {
                if (find.value.strip () == "")
                    Tui.empty_state (screen, 1, 3, w - 2, shown, nothing (), null, cant_read ());
                else
                    Tui.empty_state (screen, 1, 3, w - 2, shown, "No matches");
                return;
            }
            if (chosen < top)
                top = chosen;
            if (chosen >= top + shown)
                top = chosen - shown + 1;
            top = top.clamp (0, int.max (rows.length - shown, 0));
            var now = new DateTime.now_local ();
            for (var i = 0; i < shown && top + i < rows.length; i++) {
                var e = rows[top + i];
                var g = e.dir ? Files.glyph (e) : Files.Glyph (Files.GLYPH_VIDEO, "-");
                Tui.row (screen, 1, 3 + i, w - 2, e.name, e.note (now, clock), g.text (), top + i == chosen);
            }
        }

        /* The search field's count: "2 folders, 1 video", or what the find found. */
        string count () {
            if (find.value.strip () != "")
                return rows.length == 0 ? "none found" : "%d found".printf (rows.length);
            var folders = 0;
            foreach (var e in rows)
                if (e.dir)
                    folders++;
            var videos = rows.length - folders;
            string[] parts = {};
            if (folders > 0)
                parts += folders == 1 ? "1 folder" : "%d folders".printf (folders);
            if (videos > 0)
                parts += videos == 1 ? "1 video" : "%d videos".printf (videos);
            return string.joinv (", ", parts);
        }

        /* Whether the folder is there and can't be read: an error, not an empty folder. */
        bool cant_read () {
            return folder.error != null && FileUtils.test (here ().path, FileTest.EXISTS);
        }

        /* Why there are no rows: nothing in it yet, or it can't be read. */
        string nothing () {
            if (cant_read ())
                return folder.error;
            var where = Files.tilde (here ().path);
            return places.length > 1 ? "No videos in %s.".printf (here ().name)
                                     : "No videos in %s yet.\nPut some there, and they show here.".printf (where);
        }
    }

    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        string? target = null;
        var names_only = false;
        for (var i = 1; i < args.length; i++) {
            var a = args[i];
            if (!names_only && (a == "-h" || a == "--help")) {
                stdout.puts (HELP + "\n");
                return 0;
            }
            if (!names_only && a == "--") {
                names_only = true;
                continue;
            }
            if (!names_only && a.has_prefix ("-"))
                Common.refuse ("%s isn't an option it takes.".printf (a));
            if (target != null)
                Common.refuse ("it plays one video at a time.");
            target = a;
        }
        string? first = null;
        if (target != null) {
            first = Common.file_given (target).get_path ();
            string? wrong = null;
            if (first == null)
                wrong = "%s isn't a file on this computer.".printf (target);
            else if (!FileUtils.test (first, FileTest.EXISTS))
                wrong = "%s isn't there. Check the name, then try again.".printf (Common.home_path (first));
            else if (FileUtils.test (first, FileTest.IS_DIR))
                wrong = "%s is a folder. Give it a video.".printf (Common.home_path (first));
            if (wrong != null) {
                printerr ("videos: %s\n", wrong);
                return 1;
            }
        }
        if (!Posix.isatty (0) || !Posix.isatty (1)) {
            printerr ("videos: needs a terminal. Open it in kitty, or run it from one.\n");
            return 1;
        }
        Tui.keep_warnings ();
        var status = new App (first).run ();
        Tui.say_warnings ("videos");
        return status;
    }
}
