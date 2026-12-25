/* files.vala — Files (bin/files), hyppuccin's own file manager in the terminal: DESIGN.md
 * › Make it simple, "A terminal app does work that's done in text." Two panes side by
 * side, each a folder; what one marks, the other can take.
 *
 *   files              both panes on the folders they showed last (the first time: home)
 *   files PATH         PATH in the left pane (a file: its folder, with the file chosen)
 *   files LEFT RIGHT   both panes
 *   files --pick       Enter on a file (or with files marked) prints their paths on
 *                      stdout, one per line, and closes: exit 0; Esc: nothing, exit 1.
 *                      It draws on /dev/tty, so its output can go to a pipe
 *
 * Its keys are a file manager's (BRIEF: F5 copies to the other pane, F6 moves there, F7
 * makes a folder, F2 renames, Delete moves to the Trash), and everything else is DESIGN.md
 * › Reduce effort's: Esc, the arrows, Enter, Home, Ctrl + Z and Y, C, X, V, A, F, with no
 * letter of its own. Each pane is a Menu: its search field is always at its top, and
 * typing finds in the pane. What can be undone happens at once and
 * offers Undo; only deleting forever from the Trash asks (the Confirm pill). Long jobs
 * show where they are in the status line, with a Meter; one that ends while Files' window
 * isn't on screen sends a notification. The last line is the Key bar, the keys for what
 * can be done now (a click on one does it); F1 shows every key. Both come from one table
 * (Tui.Keys), so their words never drift apart.
 *
 * It draws with tools/tui.vala (colours by role, live when `rice apply` changes the
 * theme; plain marks on the Linux console), its fields are Notes' (notes/field.vala),
 * and what it does to files is its core's: files/folder.vala (a pane's folder),
 * places.vala (Ctrl + L, drives through udisks2), clip.vala (the clipboard for files),
 * state.vala (what it remembers), open.vala (opening in the default app) and jobs.vala
 * (copy, move, the Trash, with Undo). tests/files_test.vala checks it end to end, in
 * pseudo-terminals it opens. */
namespace Files {

    const string HELP = """files finds, copies and moves your files, in two panes.

  files              both panes on the folders they showed last (the first time: home)
  files PATH         PATH in the left pane (a file: its folder, with the file chosen)
  files LEFT RIGHT   a folder in each pane (trash:/// is the Trash)
  files --pick       Enter prints the chosen file's path, or the marked ones', and closes
  files --help       this text

Type to find in a pane. Enter opens a folder here, and a file in its app. Tab goes to
the other pane. Alt + Up goes up a folder, Alt + Left and Alt + Right back and forward,
Alt + Home home. Ctrl + L goes to a place, a path or a drive.

Shift + Up and Shift + Down mark files, Insert marks one, Ctrl + A marks them all.
Ctrl + C, Ctrl + X and Ctrl + V copy, cut and paste. F5 copies to the other pane, F6
moves there. F7 makes a folder, F2 renames, Delete moves to the Trash. Ctrl + Z undoes,
Ctrl + Y redoes. Ctrl + H shows the hidden files. Esc clears the find, then the marks,
then stops a job, and then closes Files. F1 shows every key.

Files takes the mouse: hold Shift to select with the terminal's own selection.""";

    const int64 MULTI_CLICK = 400000;    // µs: a double click
    const int WHEEL_ROWS = 3;
    const int NARROW = 60;               // columns: under this, only the pane in use shows
    const int64 HELD = 200000;           // µs: a held key comes again sooner than this
    const int64 LONG_JOB = 1000000;      // µs: a job this long may end while you look elsewhere
    const string NEW_FOLDER = "New folder";

    /* What the status line says, and whether Undo follows it. */
    class Status : Object {
        public string text = "";
        public Tui.Tone tone = Tui.Tone.MUTED;
        public bool undo = false;

        public void say (string text, Tui.Tone tone = Tui.Tone.MUTED, bool undo = false) {
            this.text = text;
            this.tone = tone;
            this.undo = undo;
        }

        public void clear () {
            say ("");
        }
    }

    /* Where a pane has been, for Back and Forward: the folder, and the path chosen there. */
    class Visit : Object {
        public string path;
        public string? chosen;

        public Visit (string path, string? chosen) {
            this.path = path;
            this.chosen = chosen;
        }
    }

    /* A pane: its folder, the rows it shows (all, or what its find found), the chosen
     * row, the marked ones, its find and its history. Rows are told apart by their paths:
     * two in the Trash may have had one name, and names that aren't UTF-8 may read the same. */
    class Pane : Object {
        public Folder folder;
        public GenericArray<Entry> rows = new GenericArray<Entry> ();
        public int chosen = 0;
        public int top = 0;
        public GenericSet<string> marks = new GenericSet<string> (str_hash, str_equal);
        public Notes.Field find = new Notes.Field ();
        public bool finding {   // something is typed in its search field
            get {
                return find.value != "";
            }
        }
        public GenericArray<Visit> back = new GenericArray<Visit> ();
        public GenericArray<Visit> forward = new GenericArray<Visit> ();
        // where it was drawn last, for the mouse (shown false: narrow, the other pane)
        public bool shown = false;
        public int box_x = 0;
        public int box_w = 0;
        public int rows_y = 0;
        public int rows_h = 0;
        public int find_x = -1;   // the search field's cursor (-1: too small a window for the field)
        public int moves = 0;          // counts what moved the chosen row: a job's end leaves your choice alone
        public bool marks_went = false;   // the marks went a moment ago: what's chosen isn't what was meant
        public bool shift_marks = true;   // Shift + an arrow marks (true) or unmarks, as its first row was

        public string path {
            get {
                return folder.path;
            }
        }

        public Entry? current {
            get {
                return chosen >= 0 && chosen < rows.length ? rows[chosen] : null;
            }
        }

        public string? chosen_path () {
            var e = current;
            return e != null ? e.path : null;
        }

        /* The rows again: every shown entry, or those the find finds; the row whose path is
         * keep chosen (else the same place), marks of what's gone dropped. */
        public void refill (string? keep) {
            var at = chosen;
            rows = find.value.strip () != "" ? folder.find (find.value) : folder.entries;
            var paths = new GenericSet<string> (str_hash, str_equal);
            foreach (var e in folder.entries.data)
                paths.add (e.path);
            string[] gone = {};
            foreach (var m in marks.get_values ())
                if (!paths.contains (m))
                    gone += m;
            foreach (var g in gone)
                marks.remove (g);
            if (gone.length > 0 && marks.length == 0)
                marks_went = true;
            var i = keep != null ? index_in_rows (keep) : -1;
            chosen = i >= 0 ? i : at.clamp (0, int.max (rows.length - 1, 0));
        }

        public int index_in_rows (string path) {
            for (var i = 0; i < rows.length; i++)
                if (rows[i].path == path)
                    return i;
            return -1;
        }

        /* The search field's count: "2 folders, 5 files", or what the find found. */
        public string count () {
            if (find.value.strip () != "")
                return rows.length == 0 ? "none found" : "%d found".printf (rows.length);
            var folders = 0;
            foreach (var e in rows.data)
                if (e.dir)
                    folders++;
            var files = rows.length - folders;
            string[] parts = {};
            if (folders > 0)
                parts += folders == 1 ? "1 folder" : "%d folders".printf (folders);
            if (files > 0)
                parts += files == 1 ? "1 file" : "%d files".printf (files);
            return string.joinv (", ", parts);
        }

        /* The marked entries, in the order shown (all of the folder's, found or not). */
        public GenericArray<Entry> marked () {
            var out_e = new GenericArray<Entry> ();
            if (marks.length == 0)
                return out_e;
            foreach (var e in folder.entries.data)
                if (marks.contains (e.path))
                    out_e.add (e);
            return out_e;
        }

        /* What a job takes: the marked entries, or the chosen one. */
        public GenericArray<Entry> targets () {
            var m = marked ();
            if (m.length == 0 && current != null)
                m.add (current);
            return m;
        }
    }

    /* A job Files started, while it runs: where it shows its result, and what it pasted. */
    class Tracked : Object {
        public Job job;
        public int64 started;
        public Pasted? pasted = null;     // a paste: told to the clipboard once it's done
        public int[] moves = {0, 0};      // the panes' when it started
        public string? also = null;       // what to say after its own words (a paste's refused part)
    }

    enum Editing {
        NONE,
        RENAME,
        NEW_FOLDER
    }

    enum RowKind {
        PLACE,      // a place, or a drive
        CAPTION,    // DRIVES
        NOTE,       // "Drives need the udisks2 package."
        FOLDER      // a folder that fits the path typed
    }

    /* A row of the go to menu. */
    class GotoRow : Object {
        public RowKind kind;
        public Place? place = null;
        public string text = "";       // CAPTION, NOTE: its words; FOLDER: the folder's name
        public string path = "";       // FOLDER: where it is

        public bool pickable {
            get {
                return kind == RowKind.PLACE || kind == RowKind.FOLDER;
            }
        }
    }

    // RICE_TEST_PACE=MS: each file, and each piece of a big one, waits MS ms, so the checks
    // and the pictures can watch a long job (the jobs' own seam, Files.pace)
    int test_pace_ms = 0;

    void test_pace (string name) {
        if (test_pace_ms > 0)
            Thread.usleep ((ulong) test_pace_ms * 1000);
    }

    class App : Object {
        Tui.Terminal term;
        Tui.Screen screen;
        MainLoop loop = new MainLoop ();
        Pane[] panes = {new Pane (), new Pane ()};
        int active = 0;
        Status status = new Status ();
        Jobs jobs = new Jobs ();
        Clip clip = new Clip ();
        Places places;
        Opener opener = new Opener ();
        State state;
        Tui.Confirm confirm = new Tui.Confirm ();
        Trash.Trashed[] to_delete = {};
        GenericArray<Tracked> tracked = new GenericArray<Tracked> ();
        string clock = "%H:%M";
        string own_text = "";                // what a field's Ctrl + C copied last
        int exit_status = 0;
        int undo_x = -1;

        // --pick
        bool picking = false;
        int pick_out = 1;

        // a field in a pane: rename (in its row) or a new folder (a row at the top)
        Editing editing = Editing.NONE;
        Notes.Field edit = new Notes.Field ();
        string edit_was = "";                // RENAME: the field as it was filled (a name that isn't UTF-8 reads otherwise)
        string edit_folder = "";             // NEW_FOLDER: where it goes, wherever the pane is by then
        uint fields = 0;                     // fields opened so far: a paste goes only into the one it was asked in
        GenericSet<string> ejecting = new GenericSet<string> (str_hash, str_equal);   // the drives F9 is at work on (their ids)
        uint pasting = 0;                    // pastes into a field that are still on their way
        bool enter_waits = false;            // Enter was pressed meanwhile
        int64 erased_at = 0;                 // Backspace in a search field, last
        int64 held_for = HELD;               // …and how soon the next one is still the same press
        string edit_path = "";               // RENAME: what's renamed
        int edit_x = -1;
        int edit_y = -1;

        // go to (Ctrl + L)
        bool going = false;
        Notes.Field go_field = new Notes.Field ();
        GenericArray<GotoRow> go_rows = new GenericArray<GotoRow> ();
        int go_chosen = 0;
        int go_top = 0;
        int go_x = 0;
        int go_y = 0;
        int go_w = 0;
        int go_rows_y = 0;
        int go_rows_h = 0;
        int go_cursor = -1;

        // the mouse
        int64 click_time = 0;
        int click_x = -1;
        int click_y = -1;
        int clicks = 0;

        // keys on screen: the Key bar (the last line) and F1's list of every key, one table
        Tui.Keys keys = new Tui.Keys ();
        Tui.KeyRow all_keys;                    // All keys F1, at the bar's right end
        Tui.KeyRow[] pane_bar = {};             // what the bar offers in a pane
        Tui.KeyRow[] marked_bar = {};           // with files marked
        Tui.KeyRow[] trash_bar = {};            // in the Trash
        Tui.KeyRow[] trash_marked_bar = {};     // in the Trash, with files marked
        Tui.KeyRow[] confirm_bar = {};          // while the Confirm pill waits
        Tui.KeyRow[] find_bar = {};             // finding in a pane
        Tui.KeyRow[] pick_find_bar = {};        // …with --pick
        Tui.KeyRow[] field_bar = {};            // renaming, or naming a new folder
        Tui.KeyRow[] goto_bar = {};             // go to
        Tui.KeyRow[] pick_bar = {};             // --pick
        Tui.KeyRow[] sheet_bar = {};            // while every key shows
        Tui.Cheatsheet? sheet = null;           // F1: every key, in place of the panes
        bool desktop_paste = false;             // another app's clipboard can be read (wl-paste, on Wayland)

        public App (bool picking, int pick_out) {
            this.picking = picking;
            this.pick_out = pick_out;
            build_keys ();
        }

        // ── Running ──

        /* Files on the terminal, the panes on left and right (choosing the paths given).
         * → its exit status */
        public int run (string left, string? left_choose, string right, string? right_choose) {
            term = new Tui.Terminal ();
            try {
                term.start ();
            } catch (IOError e) {
                printerr ("files: needs a terminal. Open it in kitty, or run it from one.\n");
                return 1;
            }
            screen = new Tui.Screen (term.width, term.height);
            clock = Common.time_format ();
            desktop_paste = Clip.desktop_clipboard ("wl-paste");
            places = new Places ();
            places.changed.connect (() => {
                if (going) {
                    var was = go_chosen >= 0 && go_chosen < go_rows.length ? go_rows[go_chosen].place : null;
                    fill_goto ();
                    if (was != null)   // the row you're on stays the one you're on
                        for (var i = 0; i < go_rows.length; i++)
                            if (go_rows[i].place != null && same_place (go_rows[i].place, was))
                                go_chosen = i;
                    draw ();
                }
            });
            jobs.changed.connect (() => draw ());
            confirm.expired.connect (() => draw ());
            open_pane (0, left, left_choose);
            open_pane (1, right, right_choose);
            term.key.connect (on_key);
            term.resized.connect ((w, h) => {
                screen.resize (w, h);
                draw ();
            });
            term.ending.connect (on_ending);
            draw ();
            loop.run ();
            finish_jobs ();
            term.stop ();
            save_state ();
            return exit_status;
        }

        void quit (int status = 0) {
            exit_status = status;
            loop.quit ();
        }

        /* SIGTERM, SIGHUP (the window closed), SIGINT: the jobs stopped where they are (what
         * they did stays, as Undo would find it), and the folders remembered. */
        void on_ending (int sig) {
            finish_jobs ();
            save_state ();
        }

        /* Every running job stopped, and the main loop turned until they've ended. */
        void finish_jobs () {
            Job[] all = {};   // one that still waits ends at once, and leaves the list
            foreach (var j in jobs.running.data)
                all += j;
            for (var i = all.length - 1; i >= 0; i--)   // the newest first, or the next one begins
                all[i].stop ();
            var end = get_monotonic_time () + 10 * TimeSpan.SECOND;
            while (jobs.running.length > 0 && get_monotonic_time () < end)
                if (!MainContext.default ().iteration (false))
                    Thread.usleep (2000);
        }

        void save_state () {
            if (picking)   // a pick for another program: Files' own panes stay as they were
                return;
            if (state == null)
                state = new State ();
            state.left = panes[0].path;
            state.right = panes[1].path;
            try {
                state.save ();
            } catch (GLib.Error e) {   // not remembered: nothing else depends on it
            }
        }

        public void use_state (State s) {
            state = s;
        }

        // ── Panes and folders ──

        /* Pane i on path at the start (a folder that can't be opened: its nearest one, or
         * home, and the status line says why). */
        void open_pane (int i, string path, string? choose) {
            var p = panes[i];
            var f = new Folder (path, state.hidden);
            if (!f.load ()) {
                status.say (f.error, Tui.Tone.ERROR);
                f = new Folder (home_dir (), state.hidden);
                f.load ();
            }
            set_folder (p, f, choose);
        }

        void set_folder (Pane p, Folder f, string? choose) {
            if (p.folder != null)
                p.folder.unwatch ();
            p.folder = f;
            p.moves++;
            p.marks_went = false;
            p.marks.remove_all ();
            p.find.set_value ("");
            p.top = 0;
            p.chosen = 0;
            p.refill (choose);
            f.changed.connect ((o) => folder_changed (p, (Folder) o));   // o, not f: that would keep f for good
            f.watch ();
        }

        /* Pane p goes to path (choosing the path choose); record: Back comes here again.
         * false, said in the status line, when it can't be opened. */
        bool go (Pane p, string path, string? choose = null, bool record = true) {
            var f = new Folder (path, state.hidden);
            if (!f.load ()) {
                status.say (f.error, Tui.Tone.ERROR);
                return false;
            }
            if (record && f.path != p.path) {
                p.back.add (new Visit (p.path, p.chosen_path ()));
                p.forward = new GenericArray<Visit> ();
            }
            clock = Common.time_format ();
            set_folder (p, f, choose);
            save_state ();
            return true;
        }

        /* The folder changed on disk, and was read again: the same rows chosen and marked.
         * A folder that's gone: its nearest one that's there. */
        void folder_changed (Pane p, Folder f) {
            if (p.folder != f)
                return;
            var marked = p.marks.length;
            if (f.error != null && !f.left && nearest (f.path) == f.path) {   // there, but it can't be read
                p.refill (null);
                field_row (p);
                status.say (f.error, Tui.Tone.ERROR);
            } else if (f.error != null) {
                if (editing == Editing.RENAME && p == panes[active])   // its row goes with the folder
                    editing = Editing.NONE;
                var where = tilde (f.path);
                if (!go (p, nearest (f.left ? Path.get_dirname (f.path) : f.path), null, false))
                    go (p, home_dir (), null, false);
                status.say ("%s isn't there any more.".printf (where), Tui.Tone.WARNING);
            } else {
                p.refill (keep_chosen (p));
                field_row (p);
                if (marked > 0 && p.marks_went)
                    status.say (marked == 1 ? "The marked file isn't there any more." : "The marked files aren't there any more.",
                                Tui.Tone.WARNING);
            }
            draw ();
        }

        /* The row to stay on when p is read again: the one that's being renamed, or the chosen. */
        string? keep_chosen (Pane p) {
            return editing == Editing.RENAME && p == panes[active] ? edit_path : p.chosen_path ();
        }

        /* The file that's being renamed went: so does the field on its row. */
        void field_row (Pane p) {
            if (editing != Editing.RENAME || p != panes[active] || p.index_in_rows (edit_path) >= 0)
                return;
            editing = Editing.NONE;
            status.say ("%s isn't there any more.".printf (Filename.display_name (Path.get_basename (edit_path))), Tui.Tone.WARNING);
        }

        /* Read pane p's folder again now (a job just changed it), choosing choose. */
        void reload (Pane p, string? choose = null) {
            var keep = choose ?? keep_chosen (p);
            if (!p.folder.load () && !p.folder.in_trash) {
                folder_changed (p, p.folder);
                return;
            }
            p.refill (keep);
            field_row (p);
        }

        /* Alt + Up: the folder above, the one you came from chosen. Out of a trashed folder,
         * the Trash. */
        void go_up (Pane p) {
            if (p.folder.in_trash || p.path == "/")
                return;
            string from = p.path;   // a copy: p.path goes with the folder it leaves
            var parent = Path.get_dirname (from);
            if (Path.get_basename (parent) == "files") {
                var top = Path.get_dirname (parent);
                foreach (var t in Trash.trashes ())
                    if (t == top) {
                        go (p, TRASH, from);
                        return;
                    }
            }
            go (p, parent, from);
        }

        void go_back (Pane p) {
            if (p.back.length == 0)
                return;
            var v = p.back[p.back.length - 1];
            var here = new Visit (p.path, p.chosen_path ());
            if (go (p, nearest (v.path), v.chosen, false)) {
                p.back.remove_index (p.back.length - 1);
                p.forward.add (here);
            }
        }

        void go_forward (Pane p) {
            if (p.forward.length == 0)
                return;
            var v = p.forward[p.forward.length - 1];
            var here = new Visit (p.path, p.chosen_path ());
            if (go (p, nearest (v.path), v.chosen, false)) {
                p.forward.remove_index (p.forward.length - 1);
                p.back.add (here);
            }
        }

        void toggle_hidden () {
            state.hidden = !state.hidden;
            foreach (var p in panes) {
                var keep = p.chosen_path ();
                p.folder.show_hidden = state.hidden;
                p.refill (keep);
            }
            status.say (state.hidden ? "Hidden files shown. Ctrl + H hides them." : "Hidden files hidden. Ctrl + H shows them.");
            save_state ();
        }

        // ── Opening ──

        void open_chosen (Pane p) {
            var e = p.current;
            if (e == null)
                return;
            if (e.dir) {
                go (p, e.path);
                return;
            }
            if (picking) {
                pick (p);
                return;
            }
            var o = opener.open (e);
            switch (o.how) {
                case How.TERMINAL:   // its app runs here: the terminal is its until it ends
                    term.stop ();
                    opener.run_here (o);
                    try {
                        term.start ();
                    } catch (IOError err) {
                        quit (1);
                        return;
                    }
                    screen.resize (term.width, term.height);
                    if (o.problem != null)
                        status.say (o.problem, Tui.Tone.ERROR);
                    reload (p);
                    break;
                case How.NONE:
                    status.say (o.problem ?? no_app_text (e.name), Tui.Tone.ERROR);
                    break;
                default:   // started on its own (or not: why)
                    if (o.problem != null)
                        status.say (o.problem, Tui.Tone.ERROR);
                    break;
            }
        }

        /* --pick: the marked files' paths (or the chosen one's), one per line, then close. */
        void pick (Pane p) {
            var b = new StringBuilder ();
            var picked = p.targets ();   // held: .data of a temporary is freed with it
            foreach (var e in picked.data)
                b.append (e.path).append_c ('\n');
            var text = b.str;
            var done = 0;
            while (done < text.length) {
                var n = Posix.write (pick_out, (uint8*) text + done, text.length - done);
                if (n <= 0)
                    break;
                done += (int) n;
            }
            quit (0);
        }

        // ── Jobs ──

        /* A job, followed: its progress on the status line, its result after it. */
        void follow (Job job, Pasted? pasted = null, string? also = null) {
            var t = new Tracked ();
            t.job = job;
            t.started = get_monotonic_time ();
            t.pasted = pasted;
            t.moves = {panes[0].moves, panes[1].moves};
            t.also = also;
            tracked.add (t);
            status.clear ();   // the result before it, kept for its Undo, would hide where this one is
            job.progress.connect (() => draw ());
            job.done.connect (() => job_done (t));
            if (!job.running)   // ended before it was followed
                job_done (t);
        }

        void job_done (Tracked t) {
            if (!tracked.remove (t))
                return;
            var job = t.job;
            if (t.pasted != null && job.problem == null && !job.stopped)
                clip.pasted (t.pasted);
            var text = job.text ();
            if (t.also != null)
                text = text != "" ? text + " " + t.also : t.also;
            var undoable = job.kind != JobKind.UNDO && job.kind != JobKind.DELETE && job.did_something;
            if (text != "")
                status.say (text, job.problem != null || t.also != null ? Tui.Tone.ERROR : Tui.Tone.MUTED, undoable);
            // what it made, chosen where it is (unless you've chosen something there since)
            var made = job.made;
            for (var i = 0; i < 2; i++) {
                var p = panes[i];
                string? choose = null;
                if (p.moves == t.moves[i] && editing == Editing.NONE && made.length > 0 && !p.folder.in_trash && Path.get_dirname (made[0]) == p.path)
                    choose = made[0];
                reload (p, choose);
            }
            // (one stopped was stopped by someone looking at it)
            if (get_monotonic_time () - t.started >= LONG_JOB && text != "" && !job.stopped)
                notify_off_screen (text);
            draw ();
        }

        /* The result of a long job, as a notification when Files' window isn't on screen
         * (DESIGN.md › Be quiet by default); on screen, the status line says it. */
        static void notify_off_screen (string text) {
            if (Term.on_screen ())
                return;
            try {
                Process.spawn_async (null, {"notify-send", "-a", "Files", "-i", "system-file-manager", "Files", text},
                                     null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL
                                     | SpawnFlags.STDERR_TO_DEV_NULL, null, null);
            } catch (SpawnError e) {   // no notify-send: the status line says it anyway
            }
        }

        /* The newest running job; begun: one that isn't still waiting for its turn, if there is one. */
        Tracked? newest_running (bool begun = false) {
            Tracked? newest = null;
            for (var i = tracked.length - 1; i >= 0; i--) {
                if (!tracked[i].job.running)
                    continue;
                newest = newest ?? tracked[i];
                if (!begun || tracked[i].job.begun)
                    return tracked[i];
            }
            return newest;
        }

        static string[] paths_of (GenericArray<Entry> list) {
            string[] out_p = {};
            foreach (var e in list.data)
                out_p += e.path;
            return out_p;
        }

        /* "photo.jpg", "3 files", "2 folders", "4 items". */
        static string what_of_entries (GenericArray<Entry> list) {
            if (list.length == 1)
                return list[0].name;
            int folders = 0;
            foreach (var e in list.data)
                if (e.dir)
                    folders++;
            var noun = folders == 0 ? "files" : folders == list.length ? "folders" : "items";
            return "%d %s".printf (list.length, noun);
        }

        /* What a key takes in p: the marked files, or the chosen one. Nothing, and why, right
         * after the marks went (the same key twice, or files gone meanwhile): the chosen row
         * isn't what was meant then. */
        GenericArray<Entry> to_take (Pane p) {
            if (p.marks_went && p.marks.length == 0 && p.current != null) {
                p.marks_went = false;
                status.say ("Nothing is marked any more. Press it again for %s.".printf (p.current.name), Tui.Tone.WARNING);
                return new GenericArray<Entry> ();
            }
            return p.targets ();
        }

        void unmark (Pane p) {
            p.marks_went = p.marks.length > 0;
            p.marks.remove_all ();
        }

        /* Whether a running job has one of paths already (said): two at once on one file
         * would pull it apart. */
        bool busy (JobKind kind, string[] paths, string folder = "") {
            var job = jobs.taking (kind, paths, folder);
            if (job == null)
                return false;
            var them = paths.length == 1 ? "it" : "them";
            string doing;
            switch (job.kind) {
                case JobKind.COPY: doing = "copying %s".printf (them); break;
                case JobKind.TRASH: doing = "moving %s to the Trash".printf (them); break;
                case JobKind.RENAME: doing = "renaming %s".printf (them); break;
                default: doing = "moving %s".printf (them); break;
            }
            status.say ("Already %s.".printf (doing), Tui.Tone.MUTED);
            return true;
        }

        /* F5, F6: the marked files (or the chosen one) to the other pane's folder. */
        void to_other (bool move) {
            var p = panes[active];
            var other = panes[1 - active];
            var list = to_take (p);
            if (list.length == 0)
                return;
            if (other.folder.in_trash) {
                if (!move) {
                    status.say ("Copies can't go in the Trash. F6 moves them there.", Tui.Tone.WARNING);
                    return;
                }
                if (busy (JobKind.TRASH, paths_of (list)))
                    return;
                follow (jobs.trash (paths_of (list)));
            } else {
                var paths = paths_of (list);
                if (busy (move ? JobKind.MOVE : JobKind.COPY, paths, other.path))
                    return;
                follow (move ? jobs.move (paths, other.path) : jobs.copy (paths, other.path));
            }
            unmark (p);
        }

        /* Delete: to the Trash; in the Trash, gone for good once the Confirm pill says yes. */
        void delete_key (Pane p, Tui.Key k) {
            var list = to_take (p);
            if (list.length == 0)
                return;
            if (!p.folder.in_trash) {
                if (busy (JobKind.TRASH, paths_of (list)))
                    return;
                follow (jobs.trash (paths_of (list)));
                unmark (p);
                return;
            }
            Trash.Trashed[] items = {};
            foreach (var e in list.data)
                if (e.trashed != null)
                    items += e.trashed;
            if (items.length == 0)
                return;
            to_delete = items;
            confirm.arm ("Delete %s forever".printf (what_of_entries (list)), k.name ());
        }

        void delete_now () {
            if (to_delete.length == 0)
                return;
            follow (jobs.delete_forever (to_delete));
            to_delete = {};
            panes[active].marks.remove_all ();
        }

        void clip_key (bool cut) {
            var p = panes[active];
            var list = to_take (p);
            if (list.length == 0)
                return;
            var paths = paths_of (list);
            if (cut)
                clip.cut (paths);
            else
                clip.copy (paths);
            var what = what_of_entries (list);
            var them = list.length == 1 ? "it" : "them";
            status.say (cut ? "Cut %s. Ctrl + V moves %s.".printf (what, them)
                            : "Copied %s. Ctrl + V pastes %s.".printf (what, them));
        }

        /* Ctrl + V: what's on the clipboard, copied here (moved, when it was cut). */
        void paste_here () {
            var folder = panes[active].path;
            var trash = panes[active].folder.in_trash;
            clip.paste.begin ((o, r) => {
                var got = clip.paste.end (r);
                if (got.empty) {
                    status.say (got.problem ?? "Nothing to paste yet. Ctrl + C copies the marked files.",
                                got.problem != null ? Tui.Tone.ERROR : Tui.Tone.MUTED);
                } else if (trash && !got.cut) {
                    status.say ("Copies can't go in the Trash. Cut them with Ctrl + X, then paste.", Tui.Tone.WARNING);
                } else if (busy (!got.cut ? JobKind.COPY : trash ? JobKind.TRASH : JobKind.MOVE, got.paths, folder)) {
                    // a second Ctrl + V while the first one runs: said
                } else if (trash) {
                    follow (jobs.trash (got.paths), got, got.problem);
                } else if (got.cut) {
                    follow (jobs.move (got.paths, folder), got, got.problem);
                } else {
                    follow (jobs.copy (got.paths, folder), null, got.problem);
                }
                draw ();
            });
        }

        void undo_redo (bool undo) {
            var j = undo ? jobs.undo () : jobs.redo ();
            if (j == null) {
                status.say (undo ? NOTHING_TO_UNDO : NOTHING_TO_REDO);
                return;
            }
            follow (j);
        }

        /* Esc, with nothing to clear: the newest running job stops. → whether one did */
        bool stop_newest () {
            var t = newest_running ();
            if (t == null)
                return false;
            t.job.stop ();
            return true;
        }

        // ── Fields: rename and a new folder ──

        void start_rename (Pane p) {
            var e = p.current;
            if (e == null)
                return;
            if (p.folder.in_trash) {
                status.say ("Move it out of the Trash first, then rename it.", Tui.Tone.WARNING);
                return;
            }
            editing = Editing.RENAME;
            fields++;
            enter_waits = false;
            edit_path = e.path;
            edit.set_value (e.name);
            edit_was = edit.value;
            var dot = e.name.last_index_of_char ('.');
            if (!e.dir && dot > 0)   // the name's stem, as file managers choose it
                edit.text.select (Notes.Pos (0, 0), Notes.Pos (0, dot));
            else
                edit.text.select_all ();
        }

        void start_new_folder (Pane p) {
            if (p.folder.in_trash) {
                status.say ("Folders can't be made in the Trash.", Tui.Tone.WARNING);
                return;
            }
            editing = Editing.NEW_FOLDER;
            fields++;
            enter_waits = false;
            edit_folder = p.path;
            edit.set_value ("");
        }

        /* "New folder", or "New folder 2"… when it's taken. */
        static string free_name (string folder, string name) {
            var n = name;
            for (var k = 2; Trash.exists (Path.build_filename (folder, n)); k++)
                n = "%s %d".printf (name, k);
            return n;
        }

        void edit_key (Tui.Key k) {
            if (k.matches (Tui.KeyKind.ESC)) {
                editing = Editing.NONE;
                enter_waits = false;
                return;
            }
            if (k.kind == Tui.KeyKind.ENTER && pasting > 0) {
                enter_waits = true;
                return;
            }
            if (k.kind == Tui.KeyKind.ENTER) {
                var name = edit.value;
                var kind = editing;
                editing = Editing.NONE;
                if (kind == Editing.RENAME) {
                    if (name != edit_was && !busy (JobKind.RENAME, {edit_path}))
                        follow (jobs.rename (edit_path, name));
                } else {
                    if (name.strip () == "")
                        name = free_name (edit_folder, NEW_FOLDER);
                    follow (jobs.new_folder (edit_folder, name));
                }
                return;
            }
            if (k.matches (Tui.KeyKind.DELETE)) {   // Field leaves Delete to the app: forward
                edit.text.delete_forward ();
                return;
            }
            if (field_text_keys (k, edit))
                return;
            bool edited;
            edit.key (k, true, out edited);
        }

        /* A field's clipboard and history keys: Ctrl + C, X, V, Z, Y. → whether it took the key */
        bool field_text_keys (Tui.Key k, Notes.Field f) {
            string taken;
            bool paste;
            if (!f.text_key (k, out taken, out paste))
                return false;
            field_copy (taken);
            if (paste) {
                var target = f;
                var asked_in = fields;
                pasting++;
                clip.text.begin ((o, r) => {
                    var t = clip.text.end (r);
                    pasting--;
                    if (asked_in == fields) {
                        target.paste (t ?? own_text);
                        after_field_paste (target);
                    }
                    if (enter_waits && pasting == 0) {
                        enter_waits = false;
                        if (going)
                            goto_pick ();
                        else if (editing != Editing.NONE)
                            edit_key (key_of (Tui.KeyKind.ENTER));
                    }
                    draw ();
                });
            }
            return true;
        }

        void after_field_paste (Notes.Field f) {
            if (f == go_field && going)
                fill_goto ();
            else
                foreach (var p in panes)
                    if (f == p.find && p.finding)
                        p.refill (null);
        }

        void field_copy (string s) {
            if (s == "")
                return;
            own_text = s;
            term.set_clipboard (s);
        }

        // ── Go to (Ctrl + L) ──

        void open_goto () {
            going = true;
            fields++;
            enter_waits = false;
            go_field.set_value ("");
            go_top = 0;
            fill_goto ();
        }

        /* What's typed starts with / or ~: a path. */
        bool typed_path () {
            var v = go_field.value;
            return v.has_prefix ("/") || v.has_prefix ("~");
        }

        static string expand (string typed) {
            if (typed == "~")
                return home_dir ();
            if (typed.has_prefix ("~/"))
                return Path.build_filename (home_dir (), typed.substring (2));
            return typed;
        }

        /* The rows for what's typed: the places and drives whose names hold it; for a path,
         * the folders that fit its last part. */
        void fill_goto () {
            go_rows = new GenericArray<GotoRow> ();
            var v = go_field.value;
            if (typed_path ()) {
                foreach (var name in fitting_folders (v)) {
                    var r = new GotoRow ();
                    r.kind = RowKind.FOLDER;
                    r.text = Filename.display_name (name);
                    r.path = Path.build_filename (typed_folder (v), name);
                    go_rows.add (r);
                }
                go_chosen = -1;   // Enter goes where the path says, until a row is chosen
                return;
            }
            var query = v.strip ();
            var any_drive = false;
            var all = places.list ();
            foreach (var place in all.data) {
                if (!name_matches (place.name, query))
                    continue;
                if (place.kind == PlaceKind.DRIVE && !any_drive) {
                    any_drive = true;
                    var c = new GotoRow ();
                    c.kind = RowKind.CAPTION;
                    c.text = "Drives";
                    go_rows.add (c);
                }
                var r = new GotoRow ();
                r.kind = RowKind.PLACE;
                r.place = place;
                go_rows.add (r);
            }
            if (!any_drive && query == "" && places.needs_udisks ()) {
                var c = new GotoRow ();
                c.kind = RowKind.CAPTION;
                c.text = "Drives";
                go_rows.add (c);
                var n = new GotoRow ();
                n.kind = RowKind.NOTE;
                n.text = Places.NEEDS_UDISKS;
                go_rows.add (n);
            }
            go_chosen = next_pickable (-1, 1);
        }

        /* The folder a typed path is in (all of it, when it ends in /). */
        static string typed_folder (string typed) {
            var full = expand (typed);
            if (typed.has_suffix ("/") || typed == "~")
                return full;
            return Path.get_dirname (full);
        }

        /* The folders in the typed path's folder whose names start with its last part
         * (case aside; hidden ones only when that part starts with a dot), sorted. */
        static string[] fitting_folders (string typed) {
            var dir = typed_folder (typed);
            var start = typed.has_suffix ("/") || typed == "~" ? "" : Path.get_basename (expand (typed));
            var folded = start.casefold ();
            var found = new GenericArray<string> ();
            try {
                var d = Dir.open (dir);
                string? n;
                while ((n = d.read_name ()) != null && found.length < 500) {
                    if (n.has_prefix (".") && !start.has_prefix ("."))
                        continue;
                    if (!Filename.display_name (n).casefold ().has_prefix (folded))
                        continue;
                    if (FileUtils.test (Path.build_filename (dir, n), FileTest.IS_DIR))
                        found.add (n);
                }
            } catch (FileError e) {
            }
            found.sort ((a, b) => strcmp (Filename.display_name (a).casefold ().collate_key_for_filename (),
                                          Filename.display_name (b).casefold ().collate_key_for_filename ()));
            return found.steal ();
        }

        /* Tab: the folder's name completed, when one fits (or as far as they all agree). */
        void complete_path () {
            var v = go_field.value;
            var names = fitting_folders (v);
            if (names.length == 0)
                return;
            var cut = v.has_suffix ("/") || v == "~" ? v.length : v.last_index_of_char ('/') + 1;
            var head = v == "~" ? "~/" : v.substring (0, cut);
            string done;
            if (names.length == 1) {
                done = head + names[0] + "/";
            } else {
                var common = names[0];
                foreach (var n in names) {
                    var i = 0;
                    while (i < common.length && i < n.length && common[i] == n[i])
                        i++;
                    while (i > 0 && !common.valid_char (i) && (((uchar) common[i]) & 0xC0) == 0x80)
                        i--;
                    common = common.substring (0, i);
                }
                var typed_part = v.substring (cut);
                if (common.length <= typed_part.length)
                    return;
                done = head + common;
            }
            if (!done.validate ())   // a name that isn't UTF-8 can't be typed: its row goes there
                return;
            go_field.set_value (done);
            fill_goto ();
        }

        int next_pickable (int from, int step) {
            for (var i = from + step; i >= 0 && i < go_rows.length; i += step)
                if (go_rows[i].pickable)
                    return i;
            return from >= 0 && from < go_rows.length && go_rows[from].pickable ? from : -1;
        }

        void goto_key (Tui.Key k) {
            if (k.matches (Tui.KeyKind.ESC)) {
                going = false;
                enter_waits = false;
                return;
            }
            switch (k.kind) {
                case Tui.KeyKind.ENTER:
                    if (pasting > 0)
                        enter_waits = true;
                    else
                        goto_pick ();
                    return;
                case Tui.KeyKind.TAB:
                    if (typed_path ())
                        complete_path ();
                    return;
                case Tui.KeyKind.UP:
                    go_chosen = next_pickable (go_chosen, -1);
                    return;
                case Tui.KeyKind.DOWN:
                    go_chosen = next_pickable (go_chosen, 1);
                    return;
                case Tui.KeyKind.HOME:
                    go_chosen = next_pickable (-1, 1);
                    return;
                case Tui.KeyKind.END:
                    go_chosen = next_pickable (go_rows.length, -1);
                    return;
                case Tui.KeyKind.DELETE:
                    go_field.text.delete_forward ();
                    fill_goto ();
                    return;
                case Tui.KeyKind.F9:
                    if (k.mods == 0 && chosen_drive_mounted ())
                        eject (go_rows[go_chosen].place.drive);
                    return;
                default:
                    break;
            }
            if (field_text_keys (k, go_field)) {
                fill_goto ();
                return;
            }
            bool edited;
            go_field.key (k, false, out edited);
            if (edited)
                fill_goto ();
        }

        /* Enter in go to: the chosen place (a drive mounted first), or the path typed. */
        void goto_pick () {
            var p = panes[active];
            if (go_chosen >= 0 && go_chosen < go_rows.length) {
                var r = go_rows[go_chosen];
                if (r.kind == RowKind.FOLDER) {
                    if (go (p, r.path))
                        going = false;
                    return;
                }
                if (r.kind == RowKind.PLACE && r.place.path != null) {
                    if (go (p, r.place.path))
                        going = false;
                    return;
                }
                if (r.kind == RowKind.PLACE && r.place.drive != null) {
                    going = false;
                    open_drive (r.place.drive);
                }
                return;
            }
            if (!typed_path ())
                return;
            var typed = go_field.value;
            var path = expand (typed);
            if (FileUtils.test (path, FileTest.IS_DIR)) {
                if (go (p, path))
                    going = false;
            } else if (FileUtils.test (path, FileTest.EXISTS) || FileUtils.test (path, FileTest.IS_SYMLINK)) {
                path = File.new_for_path (path).get_path () ?? path;   // as a row has it
                if (go (p, Path.get_dirname (path), path))
                    going = false;
            } else {
                status.say ("%s isn't there. Check the name, or press Tab to complete it.".printf (typed), Tui.Tone.ERROR);
            }
        }

        static bool same_place (Place a, Place b) {   // a drive's path changes when it's mounted
            if (a.drive != null && b.drive != null)
                return a.drive.id == b.drive.id;
            return a.name == b.name && a.path == b.path;
        }

        /* The pane goes there, unless you've done something else in it by then: mounting may
         * wait for a password. */
        void open_drive (Drive d) {
            var p = panes[active];
            var moves = p.moves;
            var opening = "Opening %s…".printf (d.name);
            status.say (opening);
            places.mount.begin (d, (o, r) => {
                try {
                    var where = places.mount.end (r);
                    if (p.moves != moves || p.finding || p.marks.length > 0 || editing != Editing.NONE) {
                        status.say ("%s is open. Ctrl + L goes there.".printf (d.name));
                    } else {
                        if (status.text == opening)
                            status.clear ();
                        go (p, where);
                    }
                } catch (DriveError e) {
                    status.say (e.message, Tui.Tone.ERROR);
                }
                draw ();
            });
        }

        /* F9 on a drive: unmounted (the panes on it go home first), then powered off
         * when it can be, so it can be unplugged. */
        void eject (Drive d) {
            if (!ejecting.add (d.id)) {   // the key again, while it's on its way: its words went with the key
                status.say ("Unmounting %s…".printf (d.name));
                return;
            }
            if (d.mount_point != null)
                foreach (var p in panes)
                    if (p.path == d.mount_point || p.path.has_prefix (d.mount_point + "/"))
                        go (p, home_dir ());
            status.say ("Unmounting %s…".printf (d.name));
            eject_async.begin (d, (o, r) => {
                ejecting.remove (d.id);
                try {
                    eject_async.end (r);
                    status.say (Places.unplug_text (d));
                } catch (DriveError e) {
                    status.say (e.message, Tui.Tone.ERROR);
                }
                draw ();
            });
        }

        async void eject_async (Drive d) throws DriveError {
            if (d.mount_point != null)
                yield places.unmount (d);
            if (d.can_power_off) {
                yield places.power_off (d);
                return;
            }
            Drive[] others = {};   // the rest of the same stick: it can't be unplugged while one is mounted
            var all = places.list ();
            foreach (var p in all.data)
                if (p.drive != null && d.drive_id != null && p.drive.drive_id == d.drive_id && p.drive.id != d.id
                    && p.drive.mount_point != null)
                    others += p.drive;
            foreach (var o in others)
                yield places.unmount (o);
        }

        // ── Keys on screen ──

        static Tui.Key ctrl (unichar c) {
            return new Tui.Key.typed (c, Tui.Mods.CTRL);
        }

        static Tui.Key key_of (Tui.KeyKind kind, Tui.Mods mods = 0) {
            return new Tui.Key (kind, mods);
        }

        /* Every key Files takes, in the cheatsheet's order (F1), and what the Key bar offers
         * where: one table, so the bar and the cheatsheet say the same. Labels are the
         * bar's; a row the bar never shows says it its own way. */
        void build_keys () {
            var enter = key_of (Tui.KeyKind.ENTER);
            var esc = key_of (Tui.KeyKind.ESC);
            var delete = key_of (Tui.KeyKind.DELETE);

            var moving = "Moving around";
            var open = keys.add (moving, "Open", "Enter", enter).sheet ("Open, or go in").when (() => here ().current != null);
            Tui.KeyRow? pick = null, pick_open = null;
            if (picking) {
                pick = keys.add (moving, "Pick", "Enter", enter).sheet ("Pick the file, or the marked ones")
                           .when (() => here ().current != null && !here ().current.dir);
                pick_open = keys.add ("", "Open", "Enter", enter).when (() => here ().current != null && here ().current.dir);
            }
            var back = keys.add (moving, "Back", "Alt + Left", key_of (Tui.KeyKind.LEFT, Tui.Mods.ALT))
                           .when (() => here ().back.length > 0);
            keys.add (moving, "Forward", "Alt + Right", key_of (Tui.KeyKind.RIGHT, Tui.Mods.ALT));
            var up = keys.add (moving, "Up a folder", "Alt + Up", key_of (Tui.KeyKind.UP, Tui.Mods.ALT)).or ("Backspace")
                         .when (() => here ().path != "/" && !here ().folder.in_trash);
            keys.add (moving, "Home folder", "Alt + Home");
            keys.add (moving, "Choose a row", "Up, Down");
            keys.add (moving, "A page at a time", "Page Up, Page Down");
            keys.add (moving, "First, last", "Home, End");
            var other = keys.add (moving, "Other pane", "Tab", key_of (Tui.KeyKind.TAB));
            var go_to = keys.add (moving, "Go to", "Ctrl + L", ctrl ('l')).sheet ("Go to a place or a path");
            keys.add (moving, "Find in the folder", "Typing").or ("Ctrl + F");
            var clear = keys.add (moving, "Clear", "Esc", esc).sheet ("Clear the find");

            var marking = "Marking";
            keys.add (marking, "Mark while moving", "Shift + an arrow");
            var mark = keys.add (marking, "Mark", "Insert", key_of (Tui.KeyKind.INSERT)).sheet ("Mark, then the next row")
                           .when (() => here ().current != null);
            var mark_all = keys.add (marking, "Mark all", "Ctrl + A", ctrl ('a'))
                               .when (() => here ().marks.length < here ().rows.length);
            var unmark = keys.add (marking, "Unmark", "Esc", esc).sheet ("Unmark all").when (() => here ().marks.length > 0);

            var files = "Files";
            var copy = keys.add (files, "Copy", "Ctrl + C", ctrl ('c')).when (() => has_targets () && !here ().folder.in_trash);
            var cut = keys.add (files, "Cut", "Ctrl + X", ctrl ('x')).when (() => has_targets () && !here ().folder.in_trash);
            var paste = keys.add (files, "Paste", "Ctrl + V", ctrl ('v')).sheet ("Paste here").when (() => can_paste ());
            var copy_to = keys.add (files, "Copy to %s", "F5", key_of (Tui.KeyKind.F5)).sheet ("Copy to the other pane")
                              .name (() => other_name ())
                              .when (() => has_targets () && !here ().folder.in_trash && !there_pane ().folder.in_trash);
            var move_to = keys.add (files, "Move to %s", "F6", key_of (Tui.KeyKind.F6)).sheet ("Move to the other pane")
                              .name (() => other_name ())
                              .when (() => has_targets () && !(here ().folder.in_trash && there_pane ().folder.in_trash));
            var rename = keys.add (files, "Rename", "F2", key_of (Tui.KeyKind.F2))
                             .when (() => here ().current != null && !here ().folder.in_trash);
            var new_folder = keys.add (files, "New folder", "F7", key_of (Tui.KeyKind.F7)).when (() => !here ().folder.in_trash);
            var to_trash = keys.add (files, "To the Trash", "Delete", delete)
                               .when (() => has_targets () && !here ().folder.in_trash);
            var forever = keys.add (files, "Delete forever", "Delete", delete).sheet ("In the Trash, delete forever")
                              .when (() => has_targets () && here ().folder.in_trash);
            keys.add (files, Tui.UNDO, Tui.UNDO_KEY);
            keys.add (files, "Redo", "Ctrl + Y");
            var stop = keys.add (files, "Stop", "Esc", esc).sheet ("Stop the newest job").when (() => newest_running () != null);

            var view = "View";
            keys.add (view, "Show or hide hidden files", "Ctrl + H");
            all_keys = keys.add (view, "All keys", "F1", key_of (Tui.KeyKind.F1));
            keys.add (view, picking ? "Pick none" : "Close Files", "Esc");

            var naming = "Typing a name or a path";
            var done = keys.add (naming, "Done", "Enter", enter).sheet ("Rename it, or make the folder");
            var cancel = keys.add (naming, "Cancel", "Esc", esc);
            var select_all = keys.add (naming, "Select all", "Ctrl + A", ctrl ('a')).when (() => field ().value != "");
            keys.add (naming, "Select", "Shift + an arrow");
            keys.add (naming, "Move by a word", "Ctrl + Left, Right");
            keys.add (naming, "Start, end", "Home, End");
            keys.add (naming, "Delete a word back", "Ctrl + Backspace");
            var text_copy = keys.add (naming, "Copy", "Ctrl + C", ctrl ('c')).when (() => field ().text.has_selection);
            keys.add (naming, "Cut", "Ctrl + X");
            var text_paste = keys.add (naming, "Paste", "Ctrl + V", ctrl ('v')).when (() => own_text != "" || desktop_paste);
            var text_undo = keys.add (naming, Tui.UNDO, Tui.UNDO_KEY, ctrl ('z')).when (() => field ().text.can_undo);
            keys.add (naming, "Redo", "Ctrl + Y");

            var going_ = "Go to";
            var go_there = keys.add (going_, "Go", "Enter", enter).sheet ("Go there")
                               .when (() => go_chosen >= 0 || typed_path ());
            var complete = keys.add (going_, "Complete", "Tab", key_of (Tui.KeyKind.TAB)).sheet ("Complete a path")
                               .when (() => typed_path ());
            var unmount = keys.add (going_, "Unmount", "F9", key_of (Tui.KeyKind.F9)).sheet ("Unmount a drive")
                              .when (() => chosen_drive_mounted ());
            var close_go = keys.add (going_, "Close", "Esc", esc).sheet ("Close go to");

            var mouse = "The mouse";
            keys.add (mouse, "Choose a row", "Click");
            keys.add (mouse, "Mark or unmark one", "Ctrl + click");
            keys.add (mouse, "Mark a run", "Shift + click");
            keys.add (mouse, "Open", "Double click");
            keys.add (mouse, "Scroll", "Wheel");
            keys.add (mouse, "Press a key on the bar", "Click");

            var keep = keys.add ("", "Keep", "Esc", esc);
            var pick_none = keys.add ("", "Cancel", "Esc", esc).when (() => here ().marks.length == 0);
            var close_sheet = keys.add ("", "Close", "Esc", esc);

            pane_bar = {open, stop, back, up, copy, cut, paste, rename, to_trash, copy_to, move_to, new_folder, mark,
                        go_to, other};
            marked_bar = {copy, cut, copy_to, move_to, to_trash, mark_all, unmark, paste};
            trash_bar = {forever, move_to, stop, back, mark, paste, other};
            trash_marked_bar = {forever, move_to, mark_all, unmark, paste};
            confirm_bar = {forever, keep};
            find_bar = {open, clear};
            pick_find_bar = picking ? new Tui.KeyRow[] {pick, pick_open, clear} : new Tui.KeyRow[] {};
            field_bar = {done, cancel, select_all, text_copy, text_paste, text_undo};
            goto_bar = {go_there, complete, unmount, close_go};
            pick_bar = picking ? new Tui.KeyRow[] {pick, pick_open, mark, unmark, pick_none} : new Tui.KeyRow[] {};
            sheet_bar = {close_sheet};
        }

        /* What the Key bar offers now (its rows show as KeyRow.when says). */
        Tui.KeyRow[] bar () {
            var p = here ();
            if (sheet != null)
                return sheet_bar;
            if (confirm.armed)
                return confirm_bar;
            if (going)
                return goto_bar;
            if (editing != Editing.NONE)
                return field_bar;
            if (p.finding)
                return picking ? pick_find_bar : find_bar;
            if (picking)
                return pick_bar;
            if (p.folder.in_trash)
                return p.marks.length > 0 ? trash_marked_bar : trash_bar;
            return p.marks.length > 0 ? marked_bar : pane_bar;
        }

        Pane here () {
            return panes[active];
        }

        Pane there_pane () {
            return panes[1 - active];
        }

        /* Something for a job to take: marked files, or a chosen one. */
        bool has_targets () {
            var p = here ();
            return p.marks.length > 0 || p.current != null;
        }

        /* Ctrl + V has something to paste here: Files' own list (only a cut, in the Trash),
         * or the desktop's clipboard. */
        bool can_paste () {
            if (here ().folder.in_trash)
                return clip.has_own && clip.is_cut;
            return clip.has_own || desktop_paste;
        }

        /* The field being typed in: go to's, or the pane's (renaming, a new folder). */
        Notes.Field field () {
            return going ? go_field : edit;
        }

        bool chosen_drive_mounted () {
            if (go_chosen < 0 || go_chosen >= go_rows.length)
                return false;
            var pl = go_rows[go_chosen].place;
            return pl != null && pl.drive != null && pl.drive.mount_point != null;
        }

        /* The other pane's folder, as the Key bar names it: "Photos", "Home", "File system",
         * "Trash". */
        string other_name () {
            var path = there_pane ().path;
            if (path == TRASH)
                return "Trash";
            if (path == home_dir ())
                return "Home";
            if (path == "/")
                return "File system";
            return Filename.display_name (Path.get_basename (path));
        }

        // ── Keys ──

        void on_key (Tui.Key key) {
            var k = key;
            var mouse = k.kind == Tui.KeyKind.MOUSE;
            if (mouse && (k.action == Tui.MouseAction.MOVE || k.action == Tui.MouseAction.RELEASE
                          || k.action == Tui.MouseAction.DRAG))
                return;
            // a click on a hint of the Key bar does what its key does
            if (mouse && k.action == Tui.MouseAction.PRESS && k.button == 1 && k.y == screen.height - 1) {
                var row = keys.hint_at (k.x, k.y);
                if (row == null || row.press == null)
                    return;
                k = row.press;
                mouse = false;
            }
            var pressed = !mouse || k.action == Tui.MouseAction.PRESS;
            // the Confirm pill hears every key first: the same key again says yes
            if (pressed && confirm.armed) {
                if (confirm.confirms (k)) {
                    delete_now ();
                    draw ();
                    return;
                }
                if (confirm.armed || k.matches (Tui.KeyKind.ESC)) {   // a held key's repeat, or Esc: only the pill
                    draw ();
                    return;
                }
            }
            // F1: every key; F1 or Esc again, and all is as it was (the status line too)
            if (k.matches (Tui.KeyKind.F1)) {
                sheet = sheet == null ? keys.sheet () : null;
                draw ();
                return;
            }
            if (sheet != null) {
                if (k.matches (Tui.KeyKind.ESC))
                    sheet = null;
                else
                    sheet.scroll (k);
                draw ();
                return;
            }
            if (mouse) {
                on_mouse (k);
            } else {
                // a result says its piece until the next key, Undo until the next change, or while nothing else runs
                if (!status.undo || newest_running () != null)
                    status.clear ();
                if (going)
                    goto_key (k);
                else if (editing != Editing.NONE)
                    edit_key (k);
                else
                    pane_key (k);
            }
            draw ();
        }

        void choose (Pane p, int i) {
            p.moves++;
            if (p.rows.length == 0) {
                p.chosen = 0;
                return;
            }
            p.chosen = i.clamp (0, p.rows.length - 1);
        }

        void toggle_mark (Pane p, Entry e) {
            if (p.marks.contains (e.path))
                p.marks.remove (e.path);
            else
                p.marks.add (e.path);
        }

        bool shift_run = false;   // the last key was Shift + an arrow

        void pane_key (Tui.Key k) {
            var p = panes[active];
            var was_shift_run = shift_run;
            shift_run = false;
            if (!(k.kind == Tui.KeyKind.F5 || k.kind == Tui.KeyKind.F6 || k.kind == Tui.KeyKind.DELETE
                  || k.matches_char ('c', Tui.Mods.CTRL) || k.matches_char ('x', Tui.Mods.CTRL)))
                p.marks_went = false;
            var rows = int.max (p.rows_h - 1, 1);
            // the search field: typing goes there, and while it holds something, Left and Right too
            var sideways = (k.kind == Tui.KeyKind.LEFT || k.kind == Tui.KeyKind.RIGHT) && (k.mods & Tui.Mods.ALT) == 0;
            if (k.is_text () || k.kind == Tui.KeyKind.PASTE
                || (p.finding && (k.kind == Tui.KeyKind.BACKSPACE || sideways))) {
                bool edited;
                p.find.key (k, false, out edited);
                if (k.kind == Tui.KeyKind.BACKSPACE) {   // a held key's first repeat takes its time
                    var now = get_monotonic_time ();
                    held_for = now - erased_at < HELD ? HELD : (int64) (Tui.repeat_delay () + 150) * 1000;
                    erased_at = now;
                }
                if (edited) {
                    p.moves++;
                    p.refill (null);
                    p.chosen = 0;
                    p.top = 0;
                }
                return;
            }
            if (k.matches_char ('f', Tui.Mods.CTRL)) {
                p.find.text.select_all ();
                return;
            }
            if (k.matches (Tui.KeyKind.BACKSPACE)) {
                if (get_monotonic_time () - erased_at < held_for) {   // still held, from clearing the field
                    erased_at = get_monotonic_time ();
                    held_for = HELD;
                    return;
                }
                go_up (p);
                return;
            }
            if (k.matches (Tui.KeyKind.ESC)) {   // the find first, then the marks, a job, and Files
                if (p.finding) {
                    var keep = p.chosen_path ();
                    p.find.set_value ("");
                    p.refill (keep);
                } else if (p.marks.length > 0) {
                    p.marks.remove_all ();
                } else if (!stop_newest ()) {
                    quit (picking ? 1 : 0);
                }
                return;
            }
            var hidden_key = k.matches_char ('h', Tui.Mods.CTRL)
                             || (term.keyboard == Tui.Keyboard.PLAIN && k.matches (Tui.KeyKind.BACKSPACE, Tui.Mods.CTRL));
            if (hidden_key) {
                toggle_hidden ();
                return;
            }
            switch (k.kind) {
                case Tui.KeyKind.UP:
                case Tui.KeyKind.DOWN:
                    var step = k.kind == Tui.KeyKind.UP ? -1 : 1;
                    if (k.mods == Tui.Mods.SHIFT) {   // marks while it moves, as its first row says
                        var e = p.current;
                        if (e == null)
                            return;
                        if (!was_shift_run)
                            p.shift_marks = !p.marks.contains (e.path);
                        if (p.shift_marks)
                            p.marks.add (e.path);
                        else
                            p.marks.remove (e.path);
                        choose (p, p.chosen + step);
                        shift_run = true;
                        return;
                    }
                    if (k.mods == Tui.Mods.ALT && step < 0) {
                        go_up (p);
                        return;
                    }
                    if (k.mods == 0)
                        choose (p, p.chosen + step);
                    return;
                case Tui.KeyKind.PAGE_UP:
                    choose (p, p.chosen - rows);
                    return;
                case Tui.KeyKind.PAGE_DOWN:
                    choose (p, p.chosen + rows);
                    return;
                case Tui.KeyKind.HOME:
                    if (k.mods == Tui.Mods.ALT)
                        go (p, home_dir ());
                    else
                        choose (p, 0);
                    return;
                case Tui.KeyKind.END:
                    choose (p, p.rows.length - 1);
                    return;
                case Tui.KeyKind.LEFT:
                    if (k.mods == Tui.Mods.ALT)
                        go_back (p);
                    return;
                case Tui.KeyKind.RIGHT:
                    if (k.mods == Tui.Mods.ALT)
                        go_forward (p);
                    return;
                case Tui.KeyKind.INSERT:
                    var e = p.current;
                    if (e != null) {
                        toggle_mark (p, e);
                        choose (p, p.chosen + 1);
                    }
                    return;
                case Tui.KeyKind.ENTER:
                    open_chosen (p);
                    return;
                case Tui.KeyKind.TAB:
                    active = 1 - active;
                    return;
                case Tui.KeyKind.F2:
                    start_rename (p);
                    return;
                case Tui.KeyKind.F5:
                    to_other (false);
                    return;
                case Tui.KeyKind.F6:
                    to_other (true);
                    return;
                case Tui.KeyKind.F7:
                    start_new_folder (p);
                    return;
                case Tui.KeyKind.DELETE:
                    if (k.mods == 0)
                        delete_key (p, k);
                    return;
                default:
                    break;
            }
            if (k.kind != Tui.KeyKind.CHAR || k.mods != Tui.Mods.CTRL)
                return;
            switch (k.ch) {
                case 'a':
                    foreach (var e in p.rows.data)
                        p.marks.add (e.path);
                    break;
                case 'c':
                    clip_key (false);
                    break;
                case 'x':
                    clip_key (true);
                    break;
                case 'v':
                    paste_here ();
                    break;
                case 'z':
                    undo_redo (true);
                    break;
                case 'y':
                    undo_redo (false);
                    break;
                case 'l':
                    open_goto ();
                    break;
                default:
                    break;
            }
        }

        // ── The mouse ──

        void on_mouse (Tui.Key k) {
            if (k.action == Tui.MouseAction.PRESS && k.button == 1) {
                var now = get_monotonic_time ();
                if (now - click_time < MULTI_CLICK && k.x == click_x && k.y == click_y)
                    clicks++;
                else
                    clicks = 1;
                click_time = clicks == 2 ? 0 : now;   // a third click starts over
                click_x = k.x;
                click_y = k.y;
            }
            var wheel = k.action == Tui.MouseAction.WHEEL_UP || k.action == Tui.MouseAction.WHEEL_DOWN;
            if (!wheel && !(k.action == Tui.MouseAction.PRESS && k.button == 1))
                return;
            if (!wheel) {
                if (k.y == screen.height - 2 && undo_x >= 0 && k.x >= undo_x && k.x < undo_x + Tui.UNDO.length) {
                    status.clear ();
                    undo_redo (true);
                    return;
                }
                status.clear ();
            }
            if (going) {
                goto_mouse (k, wheel);
                return;
            }
            if (editing != Editing.NONE) {
                if (wheel)
                    return;
                editing = Editing.NONE;   // a click elsewhere leaves the field as it was
            }
            for (var i = 0; i < 2; i++) {
                var p = panes[i];
                if (!p.shown || k.x < p.box_x || k.x >= p.box_x + p.box_w || k.y >= screen.height - 2)
                    continue;
                p.moves++;
                p.marks_went = false;
                if (wheel) {
                    var down = k.action == Tui.MouseAction.WHEEL_DOWN;
                    var rows = int.max (p.rows_h, 1);
                    p.top = down ? int.max (int.min (p.top + WHEEL_ROWS, p.rows.length - rows), 0)
                                 : int.max (p.top - WHEEL_ROWS, 0);
                    if (p.rows.length > 0)
                        p.chosen = p.chosen.clamp (p.top, int.max (int.min (p.top + rows, p.rows.length) - 1, 0));
                    return;
                }
                active = i;
                var at = p.top + k.y - p.rows_y;
                if (k.y < p.rows_y || k.y >= p.rows_y + p.rows_h || at >= p.rows.length)
                    return;
                if (Tui.Mods.CTRL in k.mods) {
                    toggle_mark (p, p.rows[at]);
                    p.chosen = at;
                } else if (Tui.Mods.SHIFT in k.mods) {
                    var a = int.min (p.chosen, at), b = int.max (p.chosen, at);
                    for (var r = a; r <= b; r++)
                        p.marks.add (p.rows[r].path);
                    p.chosen = at;
                } else if (clicks >= 2 && at == p.chosen) {
                    open_chosen (p);
                } else {
                    p.chosen = at;
                }
                return;
            }
        }

        void goto_mouse (Tui.Key k, bool wheel) {
            var inside = k.x >= go_x && k.x < go_x + go_w && k.y >= go_y && k.y < go_rows_y + go_rows_h + 1;
            if (wheel) {
                var down = k.action == Tui.MouseAction.WHEEL_DOWN;
                go_top = down ? int.max (int.min (go_top + WHEEL_ROWS, go_rows.length - go_rows_h), 0)
                              : int.max (go_top - WHEEL_ROWS, 0);
                // the chosen row stays in sight, as in a pane (the list is drawn to show it)
                var after = int.min (go_top + go_rows_h, go_rows.length);
                if (go_chosen >= 0 && go_chosen < go_top)
                    go_chosen = next_pickable (go_top - 1, 1);
                else if (go_chosen >= after)
                    go_chosen = next_pickable (after, -1);
                return;
            }
            if (!inside) {   // a click outside closes it, as a menu does
                going = false;
                return;
            }
            var at = go_top + k.y - go_rows_y;
            if (k.y < go_rows_y || k.y >= go_rows_y + go_rows_h || at < 0 || at >= go_rows.length || !go_rows[at].pickable)
                return;
            if (clicks >= 2 && at == go_chosen)
                goto_pick ();
            else
                go_chosen = at;
        }

        // ── Drawing ──

        void draw () {
            if (term == null || !term.running)
                return;
            screen.clear ();
            undo_x = -1;
            edit_x = edit_y = -1;
            var w = screen.width, h = screen.height;
            panes[0].shown = panes[1].shown = false;
            if (w < 8 || h < 5) {
                if (h > 0)
                    keys.draw_bar (screen, 0, h - 1, w, bar (), sheet != null ? null : all_keys);
                term.present (screen);
                return;
            }
            go_cursor = -1;
            if (sheet != null) {   // every key, in place of the panes
                sheet.draw (screen, 0, 0, w, h - 2);
            } else {
                var now = new DateTime.now_local ();
                if (w < NARROW) {
                    draw_pane (active, 0, w, h - 2, now);
                } else {
                    var half = w / 2;
                    draw_pane (0, 0, half, h - 2, now);
                    draw_pane (1, half, w - half, h - 2, now);
                }
                if (going)
                    draw_goto ();
            }
            draw_status ();
            keys.draw_bar (screen, 0, h - 1, w, bar (), sheet != null ? null : all_keys);
            // the cursor: in the field being typed in, else the search field of the pane in use
            if (sheet != null)
                screen.hide_cursor ();
            else if (going && go_cursor >= 0)
                screen.set_cursor (go_cursor, go_y + 1);
            else if (editing != Editing.NONE && edit_x >= 0)
                screen.set_cursor (edit_x, edit_y);
            else if (panes[active].shown && panes[active].find_x >= 0)
                screen.set_cursor (panes[active].find_x, 1);
            else
                screen.hide_cursor ();
            term.present (screen);
        }

        void draw_pane (int i, int x, int w, int h, DateTime now) {
            var p = panes[i];
            var in_use = i == active;
            var edge = in_use ? "accent" : "surface";
            p.shown = true;
            p.box_x = x;
            p.box_w = w;
            Tui.box (screen, x, 0, w, h, edge, Tui.fit_start (tilde (p.path), int.max (w - 6, 1)));
            var ix = x + 1, iw = w - 2;
            var y = 1, rows_h = h - 2;
            p.find_x = -1;
            if (h >= 5) {   // the search field and its line, with a row under them at least
                var count = p.count ();
                if (!p.finding && Tui.text_width (count) + 15 > iw)   // a narrow pane: "Search…" comes first
                    count = "";
                p.find_x = Tui.search_field (screen, ix, y, iw, p.find.value, p.find.text.cursor.col, count);
                p.find.mark_selection (screen, y, p.find_x);
                Tui.hline (screen, x, y + 1, w, edge);
                y += 2;
                rows_h -= 2;
            }
            var new_row = in_use && editing == Editing.NEW_FOLDER;
            if (new_row && rows_h > 0) {   // the new folder's field, a row of its own at the top
                Tui.row (screen, ix, y, iw, "", null, Glyph (GLYPH_FOLDER, "/").text (), true);
                draw_edit (ix, y, iw, Glyph (GLYPH_FOLDER, "/").text (), NEW_FOLDER);
                y++;
                rows_h--;
            }
            p.rows_y = y;
            p.rows_h = int.max (rows_h, 0);
            if (rows_h <= 0)
                return;
            if (p.rows.length == 0) {
                if (p.finding)
                    Tui.empty_state (screen, ix, y, iw, rows_h, "No matches");
                else
                    empty_pane (p, ix, y, iw, rows_h);
                return;
            }
            if (p.chosen < p.top)
                p.top = p.chosen;
            if (p.chosen >= p.top + rows_h)
                p.top = p.chosen - rows_h + 1;
            p.top = p.top.clamp (0, int.max (p.rows.length - rows_h, 0));
            for (var r = 0; r < rows_h && p.top + r < p.rows.length; r++) {
                var at = p.top + r;
                var e = p.rows[at];
                var chosen = in_use && at == p.chosen && !new_row;   // the new folder's row is the chosen one
                var marked = p.marks.contains (e.path);
                var g = glyph (e).text ();
                var renaming = chosen && editing == Editing.RENAME && e.path == edit_path;
                Tui.row (screen, ix, y + r, iw, renaming ? "" : e.name, renaming ? null : e.note (now, clock), g, chosen, marked);
                if (e.kind == Kind.BROKEN)   // a broken link is a problem: its glyph red
                    screen.put (ix + 1, y + r, g, Tui.Style ("red", Tui.row_background (chosen, marked)));
                if (renaming)
                    draw_edit (ix, y + r, iw, g, "");
            }
        }

        /* An empty pane: why, in words (red when it couldn't be read). */
        void empty_pane (Pane p, int x, int y, int w, int h) {
            if (p.folder.error != null) {
                var t = Tui.fit (p.folder.error, w - 2);
                screen.put (x + (w - Tui.text_width (t)) / 2, y + int.max (0, (h - 1) / 2), t, Tui.Style ("red"));
                return;
            }
            string text;
            if (p.folder.in_trash)
                text = "The Trash is empty.";
            else if (p.folder.all.length > 0)
                text = "Only hidden files here.\nCtrl + H shows them.";
            else
                text = "This folder is empty.";
            Tui.empty_state (screen, x, y, w, h, text);
        }

        /* The field being typed in, over a row drawn without its title: its text on the
         * field background (the text field of DESIGN.md › The kit, in cells), its
         * selection marked, scrolled so the cursor shows. */
        void draw_edit (int x, int y, int w, string glyph, string placeholder) {
            var tx = x + 1 + Tui.text_width (glyph) + 2;
            var room = x + w - 1 - tx;
            if (room <= 1)
                return;
            screen.fill (tx - 1, y, room + 1, 1, Tui.Style (null, "field"));
            var v = edit.value;
            edit_y = y;
            if (v == "") {
                screen.put (tx, y, Tui.fit (placeholder, room), Tui.Style ("muted", "field"));
                edit_x = tx;
                return;
            }
            var cur = edit.text.cursor.col;
            var bw = Tui.text_width (v.substring (0, cur));
            var shown = v;
            var scrolled = false;
            if (bw >= room) {   // what's left of the cursor fits, with a cell for it
                var cut = bw - (room - 1);
                var dropped = 0;
                var i = 0;
                while (dropped < cut && i < v.length) {
                    var j = Tui.cluster_end (v, i);
                    dropped += Tui.cluster_width (v, i, j);
                    i = j;
                }
                shown = v.substring (i);
                bw -= dropped;
                scrolled = true;
            }
            screen.put (tx, y, shown, Tui.Style ("bright", "field"), room);
            edit_x = tx + bw;
            if (!scrolled)
                edit.mark_selection (screen, y, edit_x);
        }

        void draw_goto () {
            var w = screen.width, h = screen.height;
            var mw = int.min (w - 4, 64);
            var want = 4 + int.max (go_rows.length, 1);
            var mh = int.min (h - 3, want);
            if (mw < 12 || mh < 5) {
                going = false;
                return;
            }
            go_x = (w - mw) / 2;
            go_y = int.max ((h - 2 - mh) / 2, 0);
            go_w = mw;
            Tui.box (screen, go_x, go_y, mw, mh, "border_hi", null, "base");
            var v = go_field.value;
            string count = "";
            if (typed_path ())
                count = go_rows.length == 0 ? "" : go_rows.length == 1 ? "1 folder" : "%d folders".printf (go_rows.length);
            else if (v.strip () != "")
                count = picks () == 0 ? "none found" : "%d found".printf (picks ());
            go_cursor = Tui.search_field (screen, go_x + 1, go_y + 1, mw - 2, v, go_field.text.cursor.col, count,
                                          "A place, or a path\u2026", "base");
            go_field.mark_selection (screen, go_y + 1, go_cursor);
            Tui.hline (screen, go_x, go_y + 2, mw, "border_hi", true, "base");
            go_rows_y = go_y + 3;
            go_rows_h = mh - 4;
            if (go_chosen >= 0) {
                if (go_chosen < go_top)
                    go_top = go_chosen;
                if (go_chosen >= go_top + go_rows_h)
                    go_top = go_chosen - go_rows_h + 1;
            }
            go_top = go_top.clamp (0, int.max (go_rows.length - go_rows_h, 0));
            if (go_rows.length == 0) {
                var none = !typed_path () ? "No place is called that."
                           : there (expand (go_field.value)) ? "Enter goes there." : "Nothing is called that.";
                Tui.empty_state (screen, go_x + 1, go_rows_y, mw - 2, go_rows_h, none, "base");
                return;
            }
            for (var r = 0; r < go_rows_h && go_top + r < go_rows.length; r++) {
                var at = go_top + r;
                var row = go_rows[at];
                var y = go_rows_y + r;
                var chosen = at == go_chosen;
                switch (row.kind) {
                    case RowKind.CAPTION:
                        Tui.caption (screen, go_x + 3, y, row.text, mw - 5, "base");
                        break;
                    case RowKind.NOTE:
                        screen.put (go_x + 3, y, Tui.fit (row.text, mw - 5), Tui.Style ("muted", "base"));
                        break;
                    case RowKind.FOLDER:
                        Tui.row (screen, go_x + 1, y, mw - 2, row.text, null, Glyph (GLYPH_FOLDER, "/").text (), chosen,
                                 false, "base");
                        break;
                    default:
                        var pl = row.place;
                        var note = pl.note;
                        if (pl.drive != null && pl.drive.mount_point != null)
                            note = "%s \u00b7 %s".printf (note, Common.home_path (pl.drive.mount_point));
                        Tui.row (screen, go_x + 1, y, mw - 2, pl.name, note, pl.glyph (), chosen, false, "base");
                        break;
                }
            }
        }

        int picks () {
            var n = 0;
            foreach (var r in go_rows.data)
                if (r.pickable)
                    n++;
            return n;
        }

        void draw_status () {
            var w = screen.width, y = screen.height - 2;
            if (confirm.armed) {
                confirm.draw (screen, 0, y, w);
                return;
            }
            if (status.text != "") {
                undo_x = Tui.status_line (screen, 0, y, w, status.text, status.tone, status.undo);
                return;
            }
            var t = newest_running (true);
            if (t != null) {   // a job: where it is, and a meter in the rest of the line
                var meter_w = int.max (int.min (w / 3, 40), 6);
                var text_room = w - 2 - meter_w - 2;
                Tui.status_line (screen, 0, y, w, "");
                var used = screen.put (1, y, Tui.fit (t.job.doing (), int.max (text_room, 1)), Tui.Style ("muted"));
                var mx = 1 + used + 2;
                Tui.meter (screen, mx, y, w - 1 - mx, t.job.fraction);
                return;
            }
            var p = panes[active];
            var n = p.marks.length;
            string quiet = "";
            if (n > 0)
                quiet = "%u marked".printf (n) + (!picking ? "" : p.current != null && p.current.dir
                                                  ? ". Enter on a file picks them." : ". Enter picks them.");
            else if (picking)
                quiet = "Enter picks a file. Esc picks none.";
            Tui.status_line (screen, 0, y, w, quiet);
        }
    }

    bool there (string path) {
        return FileUtils.test (path, FileTest.EXISTS) || FileUtils.test (path, FileTest.IS_SYMLINK);
    }

    /* The folder a path given as an argument opens (from where files runs), and the file
     * to choose in it when it's one; null when it isn't there. */
    string? given (string arg, out string? file) {
        file = null;
        if (arg == TRASH || arg == "trash:" || arg == "trash:/")   // the Trash, as the state file says it
            return TRASH;
        var path = Path.is_absolute (arg) ? arg : Path.build_filename (Environment.get_current_dir (), arg);
        path = File.new_for_path (path).get_path () ?? path;
        if (FileUtils.test (path, FileTest.IS_DIR))
            return path;
        if (FileUtils.test (path, FileTest.EXISTS) || FileUtils.test (path, FileTest.IS_SYMLINK)) {
            file = path;
            return Path.get_dirname (path);
        }
        return null;
    }

    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        string[] named = {};
        var pick = false;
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
            if (!names_only && a == "--pick") {
                pick = true;
                continue;
            }
            if (!names_only && a.has_prefix ("-") && a != "-")
                Common.refuse ("%s isn't an option it takes.".printf (a));
            if (named.length == 2)
                Common.refuse ("it takes two folders at most, one for each pane.");
            named += a;
        }
        string[] folders = {};
        string?[] chosen = {};
        foreach (var a in named) {
            string? file;
            var where = given (a, out file);
            if (where == null) {
                printerr ("files: %s isn't there. Check the name, then try again.\n", a);
                return 1;
            }
            folders += where;
            chosen += file;
        }
        // --pick draws on /dev/tty, so what it prints can go to a pipe
        var pick_out = 1;
        if (pick) {
            var tty = Posix.open ("/dev/tty", Posix.O_RDWR | Posix.O_CLOEXEC);
            if (tty < 0) {
                printerr ("files: needs a terminal. Open it in kitty, or run it from one.\n");
                return 1;
            }
            pick_out = Posix.dup (1);
            Posix.fcntl (pick_out, Posix.F_SETFD, Posix.FD_CLOEXEC);
            Posix.dup2 (tty, 0);
            Posix.dup2 (tty, 1);
            Posix.close (tty);
        } else if (!Posix.isatty (0) || !Posix.isatty (1)) {
            printerr ("files: needs a terminal. Open it in kitty, or run it from one.\n");
            return 1;
        }
        var pace = Environment.get_variable ("RICE_TEST_PACE");
        if (pace != null && int.parse (pace) > 0) {
            test_pace_ms = int.parse (pace);
            Files.pace = test_pace;
        }
        Tui.keep_warnings ();
        var state = State.load ();   // what was remembered; what's given wins
        var left = folders.length > 0 ? folders[0] : state.left;
        var right = folders.length > 1 ? folders[1] : state.right;
        string? left_choose = folders.length > 0 ? chosen[0] : null;
        string? right_choose = folders.length > 1 ? chosen[1] : null;
        var app = new App (pick, pick_out);
        app.use_state (state);
        var status = app.run (left, left_choose, right, right_choose);
        Tui.say_warnings ("files");
        return status;
    }
}
