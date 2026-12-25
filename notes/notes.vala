/* notes.vala — Notes (bin/notes), hyppuccin's own Markdown note editor in the terminal:
 * DESIGN.md › Make it simple, "Notes writes and finds your notes."
 *
 *   notes          the list: a Menu in terminal cells (a search field that counts, the
 *                  notes newest first, a "New note" row for a name that isn't there yet,
 *                  Delete with Undo), Enter opens the chosen note
 *   notes NAME     the note NAME in the notes folder, started if it isn't there
 *   notes FILE     a file wherever it is (a path, or a file that's there), as any editor
 *
 * The editor is a text field (DESIGN.md › Reduce effort: Shift + an arrow selects, Ctrl +
 * A, C, X, V, Z, Y and F, nothing else with a letter), soft-wrapped to the window, its
 * lines numbered at the left, with
 * Markdown in the theme's colours as hyppuccin's Neovim draws it. The last line is the Key
 * bar: the keys for what can be done now. F1 shows every key, and the bar and that list
 * both come from one table (Tui.Keys), so their words never drift apart. A note saves itself
 * half a second after the last change, and at once when it's left, when Notes closes
 * and on SIGTERM or SIGHUP; a note that can't be saved stays in the editor, the status
 * line says why and what to do, and it's tried again until it saves (Notes never drops
 * text). A change made on disk
 * by someone else (Neovim opens the same notes) reloads quietly, or, with changes here
 * too, both are kept.
 *
 * It draws with tools/tui.vala (the kit in terminal cells: colours by role, live when
 * `rice apply` changes the theme, plain marks on the Linux console) on the editing core:
 * notes/text.vala, field.vala (its one-line fields), layout.vala, markdown.vala, code.vala
 * (a programming language's colours) and store.vala. tests/notes_test.vala
 * checks it end to end, in pseudo-terminals. */
namespace Notes {

    const string HELP = """notes writes and finds your notes, in the terminal.

  notes          your notes, newest first: type to find one, Enter opens it
  notes NAME     open the note called NAME, or start it
  notes FILE     edit a file wherever it is: a path, or a file that's there
  notes --help   this text

Notes are Markdown files in your notes folder: ~/Notes, or what rice.toml's
[notes] folder names. A note saves itself as you type. Code has its language's
colours: a file of code, and a code block that names its language (```python).

The keys are a text field's. Shift + an arrow selects, Ctrl + Left and Ctrl + Right
move by a word, Ctrl + A selects all, Ctrl + C, Ctrl + X and Ctrl + V copy, cut and
paste, Ctrl + Z undoes, Ctrl + Y redoes and Ctrl + F finds. Tab indents a list item.
In the list, Delete removes a note, with Undo. Esc goes back, and then closes Notes.
F1 shows every key.

Notes takes the mouse: hold Shift to select with the terminal's own selection.""";

    const unichar NOTE_GLYPH = 0xF039E;        // note-text: a note
    const int SAVE_AFTER = 500;            // ms after the last change
    const int DISK_LOOK = 500;             // ms between looks at the note on disk
    const int64 MULTI_CLICK = 400000;      // µs: a double or triple click
    const int WHEEL_ROWS = 3;
    const int NARROWEST = 10;               // cells of text: with less beside them, no line numbers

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

    /* A row of the list: a note (found or not), or the row that starts a new one. */
    class Entry : Object {
        public Note? note = null;       // null: "New note: …"
        public string title = "";
        public string aside = "";       // the muted note at the right: when, the folder, the line found
    }

    enum View {
        LIST,
        EDITOR
    }

    class App : Object {
        Tui.Terminal term;
        Tui.Screen screen;
        MainLoop loop = new MainLoop ();
        Store store;
        View view = View.LIST;
        Status status = new Status ();
        string own_clip = "";               // what Notes copied last (the system's, where it can't be read)

        // the list
        Field search = new Field ();
        GenericArray<Entry> entries = new GenericArray<Entry> ();
        int chosen = 0;
        int list_top = 0;
        int note_count = 0;
        Removed? removed = null;            // the note Delete took, while its Undo is on screen
        bool watching = false;

        // the editor
        bool from_list = false;             // Esc goes back to the list (else it closes Notes)
        string path = "";
        string shown_name = "";             // the title line: its name, bold
        string shown_folder = "";           // and its folder, muted
        Text text = new Text ();
        Layout layout;
        Markdown md = new Markdown ();
        Stamp stamp = Stamp () {exists = false};
        string? fresh = null;               // a note this run made empty, removed again if it's left empty
        uint save_timer = 0;
        uint disk_timer = 0;
        bool save_failed = false;
        Tui.Confirm confirm = new Tui.Confirm ();   // asks before a read-only note changes
        bool change_anyway = false;         // and it was told yes, for the note that's open
        string? other_version = null;       // where the version changed elsewhere went, until it's said
        Stamp unread = Stamp () {exists = false};   // a version on disk that can't be read, once it's said
        int top = 0;                        // the first visual row shown
        uint seen_serial = uint.MAX;        // the text's serial the view last followed the cursor for
        int seen_width = 0;                 // the last drawing: its size, the text at its top,
        int seen_rows = 0;                  // and whether the cursor was in it
        Pos seen_top;
        bool seen_cursor = false;
        bool finding = false;
        Field find = new Field ();
        Pos find_origin;

        // the mouse
        int64 click_time = 0;
        int click_x = -1;
        int click_y = -1;
        int clicks = 0;
        bool dragging = false;
        int undo_x = -1;                    // where Undo is on the status line (-1: not there)

        // keys on screen: the Key bar (the last line) and F1's list of every key, one table
        Tui.Keys keys = new Tui.Keys ();
        Tui.KeyRow all_keys;                // All keys F1, at the bar's right end
        Tui.KeyRow[] list_bar = {};         // what the bar offers in the list
        Tui.KeyRow[] editor_bar = {};       // in the editor
        Tui.KeyRow[] selected_bar = {};     // in the editor, text selected
        Tui.KeyRow[] find_bar = {};         // while finding
        Tui.KeyRow[] confirm_bar = {};      // while the Confirm pill waits
        Tui.KeyRow[] sheet_bar = {};        // while every key shows
        Tui.Cheatsheet? sheet = null;       // F1: every key, in place of the list or the editor
        bool desktop_paste = false;         // the system clipboard can be read (wl-paste, on Wayland)

        public App (Store store) {
            this.store = store;
            layout = new Layout (text, 10);
            build_keys ();
            confirm.expired.connect (() => draw ());
        }

        // ── Running ──

        /* Notes on the terminal: the list (target null), or the note or file target
         * names. → its exit status */
        public int run (string? target) {
            if (target != null && !open_target (target))
                return 1;
            term = new Tui.Terminal ();
            try {
                term.start ();
            } catch (IOError e) {
                printerr ("notes: needs a terminal. Open it in kitty, or run it from one.\n");
                return 1;
            }
            screen = new Tui.Screen (term.width, term.height);
            desktop_paste = (Environment.get_variable ("WAYLAND_DISPLAY") ?? "") != ""
                            && Environment.find_program_in_path ("wl-paste") != null;
            term.key.connect (on_key);
            term.resized.connect ((w, h) => {
                screen.resize (w, h);
                draw ();
            });
            term.ending.connect (on_ending);
            store.changed.connect (() => {
                if (view == View.LIST) {
                    var new_row = on_new_row ();
                    refresh (chosen_path ());
                    if (new_row && entries.length > 0 && entries[0].note == null)
                        chosen = 0;   // the New note row stays chosen too
                    draw ();
                }
            });
            if (view == View.LIST)
                show_list (null);
            else
                start_editor ();
            draw ();
            loop.run ();
            term.stop ();
            return 0;
        }

        void quit () {
            loop.quit ();
        }

        /* SIGTERM, SIGHUP (the window closed), SIGINT: the note saved now. One that can't
         * be saved is kept in the state folder, and said on stderr (the terminal is back). */
        void on_ending (int sig) {
            if (view != View.EDITOR)
                return;
            if (save_now ()) {
                drop_if_empty ();
                return;
            }
            var kept = keep_copy ();
            if (kept != null)
                printerr ("notes: couldn't save %s. Your text is in %s.\n", Common.home_path (path), Common.home_path (kept));
            else
                printerr ("notes: couldn't save %s, nor keep a copy of it.\n", Common.home_path (path));
        }

        const int LONGEST_KEPT = 248;   // a name may have 255 bytes, and set_contents () adds ".XXXXXX" while it writes

        /* The unsaved text in ~/.local/state/rice/notes-unsaved, under the note's own name. → where */
        string? keep_copy () {
            var dir = Path.build_filename (Common.STATE_DIR (), "rice", "notes-unsaved");
            var stamp_now = new DateTime.now_local ().format ("%Y-%m-%d %H.%M.%S");
            var name = Path.get_basename (path);
            var dot = name.last_index_of_char ('.');
            var kept = "";
            for (var n = 1; n == 1 || FileUtils.test (kept, FileTest.EXISTS); n++) {   // two notes of one name keep two copies
                var mark = " " + stamp_now + (n > 1 ? " (%d)".printf (n) : "");
                kept = Path.build_filename (dir, Trash.fitting (dot > 0 ? name.substring (0, dot) : name, mark,
                                                                dot > 0 ? name.substring (dot) : "", LONGEST_KEPT));
            }
            if (DirUtils.create_with_parents (dir, 0700) != 0)
                return null;
            try {
                FileUtils.set_contents (kept, text.contents ());
            } catch (FileError e) {
                return null;
            }
            return kept;
        }

        // ── What notes was given ──

        /* The editor for target: a file (one that's there, or a path), else a note's name.
         * false, with why on stderr, when it can't be opened. */
        bool open_target (string target) {
            var is_file = FileUtils.test (target, FileTest.IS_REGULAR);
            if (!is_file && FileUtils.test (target, FileTest.IS_DIR)) {
                printerr ("notes: %s is a folder. Give a file, or a note's name.\n", target);
                return false;
            }
            if ("/" in target)   // a path, even to a file that isn't there yet
                is_file = true;
            string? why = null;
            if (is_file) {
                var abs = Path.is_absolute (target) ? target : Path.build_filename (Environment.get_current_dir (), target);
                why = load_file (abs);
            } else {
                why = load_note (target);
            }
            if (why != null) {
                printerr ("notes: %s\n", why);
                return false;
            }
            view = View.EDITOR;
            from_list = false;
            return true;
        }

        /* The note called name, made if it isn't there. → why it can't be opened, or null */
        string? load_note (string name) {
            Note note;
            string want;
            try {
                want = store.path_for (name);
                var there = Store.stamp (want).exists || FileUtils.test (want, FileTest.IS_SYMLINK);   // a link of theirs stays
                note = store.create (name);
                if (!there && note.path == want)
                    fresh = want;
            } catch (StoreError e) {
                return e.message;
            }
            return load_file (note.path);
        }

        /* The editor's text from file (a note in the folder, or a file anywhere). → why it
         * can't be read, or null */
        string? load_file (string file) {
            var st = Store.stamp (file);
            string contents = "";
            if (st.exists) {
                try {
                    contents = store.read (file, out st);
                } catch (StoreError e) {
                    return e.message;
                }
            }
            path = file;
            stamp = st;
            text = new Text ();
            if (contents != "")   // an empty file starts as a new note does: what's typed ends in a line end
                text.load (contents);
            text.edited.connect (on_edited);
            layout = new Layout (text, text_cells (screen_width ()));
            md = new Markdown ();
            md.lang = Langs.of_file (file, text.line (0));   // a file of code; null: Markdown
            top = 0;
            seen_serial = uint.MAX;
            save_failed = false;
            change_anyway = false;
            confirm.disarm ();
            other_version = null;
            unread = Stamp () {exists = false};
            finding = false;
            status.clear ();
            name_shown (file);
            return null;
        }

        /* The cells left of the text: a margin, the line numbers as wide as the last one (two
         * digits at least, so the text starts under the title's name) and a cell between.
         * A window too narrow to write in beside them has the margin only. */
        int gutter (int w) {
            var digits = int.max (text.line_count.to_string ().length, 2);
            return w - digits - 3 >= NARROWEST ? 1 + digits + 1 : 1;
        }

        /* The cells a row of text has in a window w wide, the cursor's at its end too. */
        int text_cells (int w) {
            return int.max (w - gutter (w) - 1, 1);
        }

        int screen_width () {
            return screen != null ? screen.width : 80;
        }

        /* The title line's words: a note's name and its folder in the notes folder; a
         * file's name and where it is (not a scratch folder's name: /tmp, the runtime folder). */
        void name_shown (string file_path) {
            var file = file_path.make_valid ();
            var folder = store.folder.has_suffix ("/") ? store.folder : store.folder + "/";
            string rel;
            if (file.has_prefix (folder)) {
                rel = file.substring (folder.length);
                if (rel.has_suffix (".md"))
                    rel = rel.substring (0, rel.length - 3);
                var slash = rel.last_index_of_char ('/');
                shown_name = slash >= 0 ? rel.substring (slash + 1) : rel;
                shown_folder = slash >= 0 ? rel.substring (0, slash) : "";
                return;
            }
            var base_name = Path.get_basename (file);
            shown_name = base_name.has_suffix (".md") ? base_name.substring (0, base_name.length - 3) : base_name;
            var dir = Path.get_dirname (file);
            var runtime = Environment.get_variable ("XDG_RUNTIME_DIR") ?? "";
            var scratch = dir == "/tmp" || Path.get_dirname (dir) == "/tmp"
                          || (runtime != "" && (dir == runtime || dir.has_prefix (runtime + "/")));
            shown_folder = scratch ? "" : Common.home_path (dir);
        }

        // ── The list ──

        /* The list, the note at path chosen (null: the first). */
        void show_list (string? path_chosen) {
            view = View.LIST;
            finding = false;
            if (!watching) {
                store.watch ();
                watching = FileUtils.test (store.folder, FileTest.IS_DIR);
            }
            refresh (path_chosen);
        }

        string? chosen_path () {
            return chosen >= 0 && chosen < entries.length && entries[chosen].note != null ? entries[chosen].note.path : null;
        }

        /* The rows again, for what's typed: every note newest first, or the ones found
         * (and the New note row, when what's typed isn't a note's name). keep: the note to
         * keep chosen. */
        void refresh (string? keep) {
            entries = new GenericArray<Entry> ();
            var query = search.value.strip ();
            var clock = Common.time_format ();
            var now = new DateTime.now_local ();
            note_count = 0;
            var exact = false;
            var want = query.has_suffix (".md") ? query.substring (0, query.length - 3) : query;
            if (query == "") {
                var notes = store.list ();
                foreach (var n in notes.data)
                    entries.add (entry_for (n, null, clock, now));
                note_count = notes.length;
            } else {
                var found = store.search (query);
                foreach (var f in found.data) {
                    entries.add (entry_for (f.note, f, clock, now));
                    if (f.note.name.casefold () == want.casefold ())
                        exact = true;
                }
                note_count = found.length;
                if (!exact && want.strip () != "") {   // the first row starts the note typed
                    var e = new Entry ();
                    e.title = "New note: " + want.strip ();
                    entries.insert (0, e);
                }
            }
            chosen = -1;
            if (keep != null)
                for (var i = 0; i < entries.length && chosen < 0; i++)
                    if (entries[i].note != null && entries[i].note.path == keep)
                        chosen = i;
            if (chosen < 0)   // the first note found, so Enter opens it; the New note row when nothing is
                chosen = entries.length > 1 && entries[0].note == null ? 1 : 0;
            if (entries.length == 0)
                chosen = 0;
        }

        Entry entry_for (Note n, Found? f, string clock, DateTime now) {
            var e = new Entry ();
            e.note = n;
            var slash = n.name.last_index_of_char ('/');
            e.title = slash >= 0 ? n.name.substring (slash + 1) : n.name;   // its name; its folder goes in the note
            if (f != null && f.line >= 0 && f.text.strip () != "") {
                e.aside = f.text.strip ();
            } else {
                var when = Tui.when (n.modified (), now, clock);
                e.aside = slash >= 0 ? "%s \u00b7 %s".printf (n.name.substring (0, slash), when) : when;
            }
            return e;
        }

        void list_key (Tui.Key k) {
            var rows = list_rows ();
            if (k.kind == Tui.KeyKind.ESC && k.mods == 0) {
                if (search.value != "") {
                    search.set_value ("");
                    refresh (null);
                } else {
                    quit ();
                }
                return;
            }
            if (k.kind == Tui.KeyKind.ENTER) {
                open_chosen ();
                return;
            }
            if (k.matches (Tui.KeyKind.DELETE)) {
                remove_chosen ();
                return;
            }
            if (k.matches_char ('z', Tui.Mods.CTRL) && removed != null && status.undo) {
                put_back ();
                return;
            }
            switch (k.kind) {
            case Tui.KeyKind.UP:
                choose (chosen - 1);
                return;
            case Tui.KeyKind.DOWN:
                choose (chosen + 1);
                return;
            case Tui.KeyKind.PAGE_UP:
                choose (chosen - int.max (rows - 1, 1));
                return;
            case Tui.KeyKind.PAGE_DOWN:
                choose (chosen + int.max (rows - 1, 1));
                return;
            case Tui.KeyKind.HOME:
                choose (0);
                return;
            case Tui.KeyKind.END:
                choose (entries.length - 1);
                return;
            default:
                break;
            }
            if (text_keys (k, search)) {
                refresh (null);
                return;
            }
            bool edited;
            if (search.key (k, false, out edited) && edited)
                refresh (null);
        }

        /* The clipboard and history keys of a field: Ctrl + C, X, V, Z, Y. → whether its
         * value changed */
        bool text_keys (Tui.Key k, Field f) {
            var before = f.value;
            string taken;
            bool wants;
            f.text_key (k, out taken, out wants);
            copy (taken);
            if (wants)
                f.paste (clipboard ());
            return f.value != before;
        }

        void choose (int i) {
            if (entries.length == 0)
                return;
            chosen = i.clamp (0, entries.length - 1);
        }

        int list_rows () {
            return int.max (screen.height - 6, 1);
        }

        void open_chosen () {
            if (chosen < 0 || chosen >= entries.length)
                return;
            var e = entries[chosen];
            string? why;
            if (e.note == null) {
                why = load_note (search.value.strip ());
            } else {
                fresh = null;
                why = load_file (e.note.path);
            }
            if (why != null) {
                status.say (why, Tui.Tone.ERROR);
                return;
            }
            removed = null;
            from_list = true;
            start_editor ();
        }

        /* Delete: the chosen note goes to the Trash, and the status line offers it back. */
        void remove_chosen () {
            if (chosen < 0 || chosen >= entries.length || entries[chosen].note == null)
                return;
            var n = entries[chosen].note;
            try {
                removed = store.remove (n.path);
            } catch (StoreError e) {
                status.say (e.message, Tui.Tone.ERROR);
                return;
            }
            status.say ("Removed %s.".printf (entries[chosen].title), Tui.Tone.MUTED, true);
            var at = chosen;
            refresh (null);
            choose (at);
        }

        /* Ctrl + Z (or a click on Undo): the removed note back where it was. */
        void put_back () {
            if (removed == null)
                return;
            try {
                var n = store.restore (removed);
                removed = null;
                status.clear ();
                refresh (n.path);
            } catch (StoreError e) {
                status.say (e.message, Tui.Tone.ERROR, removed.in_trash);   // Undo works again once that's put right
            }
        }

        // ── The editor ──

        void start_editor () {
            view = View.EDITOR;
            status.clear ();
            if (disk_timer == 0)
                disk_timer = Timeout.add (DISK_LOOK, () => {
                    if (view == View.EDITOR && save_failed && save_now ())   // fixed: saved, the status line quiet
                        draw ();
                    else if (view == View.EDITOR)
                        look_at_disk ();
                    return Source.CONTINUE;
                });
        }

        void on_edited () {
            if (save_timer != 0)
                Source.remove (save_timer);
            save_timer = Timeout.add (SAVE_AFTER, () => {
                save_timer = 0;
                save_now ();
                draw ();
                return Source.REMOVE;
            });
        }

        /* The note saved, if it changed. false when it couldn't be (the status line says why). */
        bool save_now () {
            if (save_timer != 0) {
                Source.remove (save_timer);
                save_timer = 0;
            }
            if (!text.changed && !save_failed)
                return true;
            if (!text.changed && save_failed && stamp.exists) {
                save_failed = false;
                status.clear ();
                return true;
            }
            return write (text.contents ());
        }

        /* s, the editor's text, written to the note. false when it couldn't be. */
        bool write (string s) {
            var over = save_failed || !stamp.exists;   // what the status line said: that it failed, or was removed
            try {
                stamp = store.save (path, s, stamp);
            } catch (StoreError e) {
                return (e is StoreError.CHANGED) ? keep_both (s) : failed (e.message);
            }
            text.mark_saved (s);
            save_failed = false;
            if (other_version != null)
                status.say ("Both are kept: the other version is %s.".printf (other_version), Tui.Tone.WARNING);
            else if (over)
                status.clear ();
            other_version = null;
            return true;
        }

        bool failed (string why) {
            save_failed = true;
            status.say (why + " " + advice (why), Tui.Tone.ERROR);
            return false;
        }

        /* What to do about a save that failed, from its reason. Notes tries again by
         * itself (each change, and every half second), so fixing it is all it takes. */
        static string advice (string why) {
            var w = Common.lower (why.substring (int.max (why.last_index_of (" ("), 0)));   // not the note's name
            if ("no space" in w || "quota" in w)
                return "Free some space.";
            if ("permission" in w || "read-only" in w || "not permitted" in w)
                return "Make its folder writable.";
            return "Your text stays here.";
        }

        /* The note changed on disk while it had changes here too: both are kept. The other
         * version goes beside it as "NAME (changed elsewhere).md", byte for byte (it may not
         * be text), and then yours saves. */
        bool keep_both (string ours) {
            var theirs = Store.stamp (path);
            if (!theirs.exists) {   // removed elsewhere: yours brings it back
                theirs.mode = stamp.mode;
                stamp = theirs;
                if (!write (ours))
                    return false;
                status.say ("%s was removed elsewhere. Your text brought it back.".printf (shown_name), Tui.Tone.WARNING);
                return true;
            }
            var aside = beside (path);
            try {
                store.copy (path, aside);
            } catch (StoreError e) {
                return failed (e.message);
            }
            other_version = Path.get_basename (aside).make_valid ();
            if (other_version.has_suffix (".md"))
                other_version = other_version.substring (0, other_version.length - 3);
            stamp = theirs;   // it's kept: should yours fail to save now, the next try is only yours
            return write (ours);
        }

        /* A free name beside file for the other version: "Ideas (changed elsewhere).md",
         * then "… 2", "… 3". */
        static string beside (string file) {
            var dir = Path.get_dirname (file);
            var base_name = Path.get_basename (file);
            var dot = base_name.last_index_of_char ('.');
            var stem = dot > 0 ? base_name.substring (0, dot) : base_name;
            var ext = dot > 0 ? base_name.substring (dot) : "";
            for (var k = 1; ; k++) {
                var name = k == 1 ? "%s (changed elsewhere)%s".printf (stem, ext) : "%s (changed elsewhere %d)%s".printf (stem, k, ext);
                var p = Path.build_filename (dir, name);
                if (!Store.stamp (p).exists && !FileUtils.test (p, FileTest.IS_SYMLINK))
                    return p;
            }
        }

        /* Someone else changed the note on disk: with nothing unsaved here, it reloads
         * quietly, the cursor kept as near as it can; with changes here too, both are kept. */
        void look_at_disk () {
            if (!store.changed_on_disk (path, stamp))
                return;
            if (text.changed) {
                save_now ();
                draw ();
                return;
            }
            var now = Store.stamp (path);
            if (!now.exists) {
                if (stamp.exists)
                    status.say ("%s was removed elsewhere. Your next change brings it back.".printf (shown_name),
                                Tui.Tone.WARNING);
                now.mode = stamp.mode;
                stamp = now;
                draw ();
                return;
            }
            if (now.equal (unread))
                return;
            Stamp st;
            string contents;
            try {
                contents = store.read (path, out st);
            } catch (StoreError e) {
                unread = now;   // and stamp stays as it was: a change here keeps both
                status.say (e.message, Tui.Tone.WARNING);
                draw ();
                return;
            }
            if (unread.exists || !stamp.exists)   // it can be read again, or it's back
                status.clear ();
            unread = Stamp () {exists = false};
            stamp = st;
            if (contents == text.contents ()) {   // only touched: Undo and the selection stay
                draw ();
                return;
            }
            var at = text.cursor;
            var keep_top = top;
            text.edited.disconnect (on_edited);
            text.load (contents);
            if (contents == "")   // as a new note's: what's typed ends in a line end
                text.final_newline = true;
            text.edited.connect (on_edited);
            text.move_to (at);
            top = keep_top;
            seen_serial = uint.MAX;
            draw ();
        }

        /* Esc: the note saved, then back to the list or closed. A note that can't be saved
         * stays in the editor, the status line saying why. */
        void leave () {
            if (!save_now ())
                return;
            drop_if_empty ();
            if (from_list) {
                var p = path;
                show_list (Store.stamp (p).exists ? p : null);
            } else {
                quit ();
            }
        }

        /* A note this run started, left empty: gone again, as if never made. */
        void drop_if_empty () {
            if (fresh == null || fresh != path)
                return;
            var now = Store.stamp (path);
            if (text.contents () == "" && now.exists && now.size == 0)
                FileUtils.unlink (path);
            fresh = null;
        }

        /* k would change the note. */
        bool edits (Tui.Key k) {
            if (k.is_text ())
                return true;
            switch (k.kind) {
            case Tui.KeyKind.PASTE:
            case Tui.KeyKind.ENTER:
            case Tui.KeyKind.TAB:
            case Tui.KeyKind.BACKSPACE:
            case Tui.KeyKind.DELETE:
                return true;
            case Tui.KeyKind.CHAR:
                return k.matches_char ('v', Tui.Mods.CTRL)
                       || (k.matches_char ('x', Tui.Mods.CTRL) && text.has_selection)
                       || (k.matches_char ('z', Tui.Mods.CTRL) && text.can_undo)
                       || (k.matches_char ('y', Tui.Mods.CTRL) && text.can_redo);
            default:
                return false;
            }
        }

        /* The note may not be written to: someone locked it. Saving puts a new file in its
         * place, which that wouldn't stop, so Notes asks first. */
        bool read_only () {
            return stamp.exists && !store.changed_on_disk (path, stamp) && Posix.access (path, Posix.W_OK) != 0;
        }

        /* A key in the editor, asked about first when it would change a read-only note: the
         * same key again (or a click on the pill) says yes, for as long as the note is open.
         * true: the key is dealt with. */
        bool asked (Tui.Key k) {
            if (confirm.armed) {
                if (confirm.confirms (k)) {
                    change_anyway = true;
                    if (k.kind != Tui.KeyKind.MOUSE)
                        editor_key (k);
                    return true;
                }
                if (confirm.armed || k.matches (Tui.KeyKind.ESC))   // a held key's repeat, or Esc: only the pill
                    return true;
            }
            if (change_anyway || finding || !edits (k) || !read_only ())
                return false;
            confirm.arm ("%s is read-only. Change it".printf (shown_name), k.name ());
            return true;
        }

        int view_rows () {
            return int.max (screen.height - 4, 1);
        }

        void editor_key (Tui.Key k) {
            if (finding) {
                find_key (k);
                return;
            }
            var shift = (k.mods & Tui.Mods.SHIFT) != 0;
            var ctrl = (k.mods & Tui.Mods.CTRL) != 0;
            var line = text.cursor.line;
            if (k.is_text ()) {
                text.type_text (k.ch.to_string ());
                return;
            }
            switch (k.kind) {
            case Tui.KeyKind.PASTE:
                text.paste (k.text);
                return;
            case Tui.KeyKind.ESC:
                leave ();
                return;
            case Tui.KeyKind.ENTER:
                text.newline (!md.in_code (line));
                return;
            case Tui.KeyKind.TAB:
                if (shift)
                    text.untab ();
                else
                    text.tab (!md.in_code (line));
                return;
            case Tui.KeyKind.BACKSPACE:
                if (ctrl || (k.mods & Tui.Mods.ALT) != 0)
                    text.delete_word_back ();
                else
                    text.backspace ();
                return;
            case Tui.KeyKind.DELETE:
                if (ctrl)
                    text.delete_word_forward ();
                else
                    text.delete_forward ();
                return;
            case Tui.KeyKind.LEFT:
                if (ctrl)
                    text.word_left (shift);
                else
                    text.left (shift);
                return;
            case Tui.KeyKind.RIGHT:
                if (ctrl)
                    text.word_right (shift);
                else
                    text.right (shift);
                return;
            case Tui.KeyKind.UP:
                layout.up (shift);
                return;
            case Tui.KeyKind.DOWN:
                layout.down (shift);
                return;
            case Tui.KeyKind.HOME:
                if (ctrl)
                    text.doc_start (shift);
                else
                    layout.home (shift);
                return;
            case Tui.KeyKind.END:
                if (ctrl)
                    text.doc_end (shift);
                else
                    layout.end (shift);
                return;
            case Tui.KeyKind.PAGE_UP:
                layout.page_up (view_rows (), shift);
                return;
            case Tui.KeyKind.PAGE_DOWN:
                layout.page_down (view_rows (), shift);
                return;
            default:
                break;
            }
            if (k.kind != Tui.KeyKind.CHAR || k.mods != Tui.Mods.CTRL)
                return;
            switch (k.ch) {
            case 'a':
                text.select_all ();
                break;
            case 'c':
                copy (text.selected_text ());
                break;
            case 'x':
                copy (text.cut ());
                break;
            case 'v':
                var clip = clipboard ();
                if (clip != "")
                    text.paste (clip);
                break;
            case 'z':
                text.undo ();
                break;
            case 'y':
                text.redo ();
                break;
            case 'f':
                open_find ();
                break;
            default:
                break;
            }
        }

        // ── Find ──

        /* Ctrl + F: the find field in the status line, with the selection in it (when it's
         * on one line), all selected so typing replaces it. */
        void open_find () {
            Pos a, b;
            text.selection (out a, out b);
            find_origin = a;
            if (text.has_selection && a.line == b.line)
                find.set_value (text.selected_text ());
            find.text.select_all ();
            finding = true;
        }

        void find_key (Tui.Key k) {
            var q = find.value;
            if (k.kind == Tui.KeyKind.ESC) {
                finding = false;
                return;
            }
            if (k.kind == Tui.KeyKind.ENTER || k.matches (Tui.KeyKind.DOWN) || k.matches_char ('f', Tui.Mods.CTRL)) {
                text.find (q, (k.mods & Tui.Mods.SHIFT) != 0);
                return;
            }
            if (k.matches (Tui.KeyKind.UP)) {
                text.find (q, true);
                return;
            }
            var edited = text_keys (k, find);
            if (!edited) {
                bool took;
                find.key (k, true, out took);
                edited = took;
            }
            if (edited)
                find_from_origin ();
        }

        /* Find as you type: the first match from where Find started. */
        void find_from_origin () {
            text.move_to (find_origin);
            if (find.value != "" && !text.find (find.value))
                text.move_to (find_origin);
        }

        string find_count () {
            var q = find.value;
            if (q == "")
                return "";
            var n = text.count_matches (q);
            if (n == 0)
                return "none found";
            var at = text.match_number (q);
            return at > 0 ? "%d of %d".printf (at, n) : "%d found".printf (n);
        }

        // ── The clipboard ──

        /* Ctrl + C, Ctrl + X: to the system clipboard through the terminal (OSC 52), and
         * Notes' own copy. */
        void copy (string s) {
            if (s == "")
                return;
            own_clip = s;
            term.set_clipboard (s);
        }

        /* What Ctrl + V pastes: the system clipboard (wl-paste, on Wayland), else Notes' own copy. */
        string clipboard () {
            var system = wl_paste ();
            return system ?? own_clip;
        }

        /* The system clipboard's text by wl-paste, waited for at most a second; null where
         * there's no Wayland, no wl-paste, no text, or no answer. */
        static string? wl_paste () {
            if ((Environment.get_variable ("WAYLAND_DISPLAY") ?? "") == "")
                return null;
            var prog = Environment.find_program_in_path ("wl-paste");
            if (prog == null)
                return null;
            var fds = new int[2];
            if (Posix.pipe (fds) != 0)
                return null;
            var none = Posix.open ("/dev/null", Posix.O_RDWR);
            Pid pid;
            try {
                Process.spawn_async_with_fds (null, {prog, "--no-newline"}, null, SpawnFlags.DO_NOT_REAP_CHILD, null,
                                              out pid, none, fds[1], none);
            } catch (SpawnError e) {
                Posix.close (fds[0]);
                Posix.close (fds[1]);
                Posix.close (none);
                return null;
            }
            Posix.close (fds[1]);
            Posix.close (none);
            var data = new ByteArray ();
            var chunk = new uint8[65536];
            var deadline = get_monotonic_time () + TimeSpan.SECOND;
            var done = false;
            while (!done) {
                var left = (int) ((deadline - get_monotonic_time ()) / 1000);
                if (left <= 0)
                    break;
                Posix.pollfd[] p = {Posix.pollfd () { fd = fds[0], events = Posix.POLLIN }};
                if (Posix.poll (p, left) <= 0)
                    continue;
                var n = Posix.read (fds[0], chunk, chunk.length);
                if (n > 0)
                    data.append (chunk[0:(int) n]);
                else if (n == 0 || Posix.errno != Posix.EINTR)
                    done = true;
            }
            Posix.close (fds[0]);
            int status;
            if (!done) {
                Posix.kill ((Posix.pid_t) pid, Posix.Signal.KILL);
                Posix.waitpid ((Posix.pid_t) pid, out status, 0);
                Process.close_pid (pid);
                return null;
            }
            Posix.waitpid ((Posix.pid_t) pid, out status, 0);
            Process.close_pid (pid);
            if (!Process.if_exited (status) || Process.exit_status (status) != 0 || data.len == 0)
                return null;
            if (Posix.memchr (data.data, 0, data.len) != null)
                return null;   // not text (a picture)
            data.append ({0});
            var s = (string) data.data;
            return s.validate () ? s : null;
        }

        // ── Keys on screen ──

        static Tui.Key ctrl (unichar c) {
            return new Tui.Key.typed (c, Tui.Mods.CTRL);
        }

        /* Every key Notes takes, in the cheatsheet's order (F1), and what the Key bar offers
         * where: one table, so the bar and the cheatsheet say the same. Labels are the
         * bar's; a row the bar never shows says it its own way. */
        void build_keys () {
            var enter = new Tui.Key (Tui.KeyKind.ENTER);
            var esc = new Tui.Key (Tui.KeyKind.ESC);
            var list = "The list";
            var open = keys.add (list, "Open", "Enter", enter).when (() => on_note ());
            var new_note = keys.add (list, "New note", "Enter", enter).sheet ("Start the note typed").when (() => on_new_row ());
            keys.add (list, "Find a note", "Typing");
            keys.add (list, "Choose a note", "Up, Down");
            keys.add (list, "A page at a time", "Page Up, Page Down");
            keys.add (list, "First, last", "Home, End");
            var trash = keys.add (list, "To the Trash", "Delete", new Tui.Key (Tui.KeyKind.DELETE)).when (() => on_note ());
            var put_back = keys.add (list, Tui.UNDO, Tui.UNDO_KEY, ctrl ('z')).sheet ("Put the note back")
                               .when (() => removed != null && status.undo);
            var clear = keys.add (list, "Clear", "Esc", esc).sheet ("Clear the search").when (() => search.value != "");
            var close = keys.add (list, "Close", "Esc", esc).sheet ("Close Notes").when (() => search.value == "");
            all_keys = keys.add (list, "All keys", "F1", new Tui.Key (Tui.KeyKind.F1));

            var writing = "Writing";
            var back = keys.add (writing, "Back", "Esc", esc).sheet ("Leave the note").when (() => from_list);
            var leave = keys.add ("", "Close", "Esc", esc).when (() => !from_list);   // a note opened by name
            keys.add (writing, "Move", "Up, Down, Left, Right");
            keys.add (writing, "Move by a word", "Ctrl + Left, Right");
            keys.add (writing, "Start, end of a row", "Home, End");
            keys.add (writing, "Top, bottom", "Ctrl + Home, Ctrl + End");
            keys.add (writing, "A page at a time", "Page Up, Page Down");
            keys.add (writing, "New line", "Enter");
            keys.add (writing, "Indent a list item", "Tab");
            keys.add (writing, "Outdent it", "Shift + Tab");
            keys.add (writing, "Delete a character", "Backspace, Delete");
            keys.add (writing, "Delete a word back", "Ctrl + Backspace");
            keys.add (writing, "Delete a word on", "Ctrl + Delete");
            var undo = keys.add (writing, Tui.UNDO, Tui.UNDO_KEY, ctrl ('z')).when (() => text.can_undo);
            var redo = keys.add (writing, "Redo", "Ctrl + Y", ctrl ('y')).when (() => text.can_redo);

            var selecting = "Selecting and copying";
            keys.add (selecting, "Select", "Shift + an arrow");
            keys.add (selecting, "Select words", "Ctrl + Shift + Left, Right");
            keys.add (selecting, "Select to an end", "Shift + Home, End");
            var select_all = keys.add (selecting, "Select all", "Ctrl + A", ctrl ('a'))
                                 .when (() => text.line_count > 1 || text.line (0) != "");
            var copy_key = keys.add (selecting, "Copy", "Ctrl + C", ctrl ('c')).when (() => text.has_selection);
            var cut = keys.add (selecting, "Cut", "Ctrl + X", ctrl ('x')).when (() => text.has_selection);
            var paste = keys.add (selecting, "Paste", "Ctrl + V", ctrl ('v')).when (() => own_clip != "" || desktop_paste);

            var finding_ = "Finding";
            var find_on = keys.add (finding_, "Find", "Ctrl + F", ctrl ('f'));
            var next = keys.add (finding_, "Next", "Enter", enter).or ("Down").when (() => found_any ());
            var previous = keys.add (finding_, "Previous", "Shift + Enter", new Tui.Key (Tui.KeyKind.ENTER, Tui.Mods.SHIFT))
                               .or ("Up").when (() => found_any ());
            var close_find = keys.add (finding_, "Close", "Esc", esc).sheet ("Close the find");

            var mouse_ = "The mouse";
            keys.add (mouse_, "Choose, place the cursor", "Click");
            keys.add (mouse_, "Open a note", "Double click");
            keys.add (mouse_, "Select a word", "Double click");
            keys.add (mouse_, "Select a line", "Triple click");
            keys.add (mouse_, "Select", "Drag");
            keys.add (mouse_, "Scroll", "Wheel");
            keys.add (mouse_, "The terminal's selection", "Shift + drag");
            keys.add (mouse_, "Press a key on the bar", "Click");
            var close_sheet = keys.add ("", "Close", "Esc", esc);
            var keep = keys.add ("", "Keep", "Esc", esc);

            list_bar = {open, new_note, trash, put_back, clear, close};
            editor_bar = {back, leave, find_on, select_all, paste, undo, redo};
            selected_bar = {copy_key, cut, paste, find_on, back, leave, undo};
            find_bar = {next, previous, close_find};
            sheet_bar = {close_sheet};
            confirm_bar = {keep};
        }

        /* What the Key bar offers now (its rows show as KeyRow.when says). */
        Tui.KeyRow[] bar () {
            if (sheet != null)
                return sheet_bar;
            if (view == View.LIST)
                return list_bar;
            if (confirm.armed)
                return confirm_bar;
            if (finding)
                return find_bar;
            return text.has_selection ? selected_bar : editor_bar;
        }

        /* The chosen row is a note. */
        bool on_note () {
            return chosen >= 0 && chosen < entries.length && entries[chosen].note != null;
        }

        /* The chosen row starts a new note. */
        bool on_new_row () {
            return chosen >= 0 && chosen < entries.length && entries[chosen].note == null;
        }

        /* The find field has found something to go to. */
        bool found_any () {
            return find.value != "" && text.count_matches (find.value) > 0;
        }

        // ── Keys and the mouse ──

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
            var pressed = k.kind != Tui.KeyKind.MOUSE || k.action == Tui.MouseAction.PRESS;
            if (view == View.EDITOR && sheet == null && pressed && asked (k)) {
                draw ();
                return;
            }
            if (k.matches (Tui.KeyKind.F1))   // every key; F1 or Esc again, and all is as it was
                sheet = sheet == null ? keys.sheet () : null;
            else if (sheet != null)
                sheet_key (k);
            else if (k.kind == Tui.KeyKind.MOUSE)
                mouse (k);
            else if (view == View.LIST) {
                if (!status.undo)   // a result says its piece until the next key, Undo until the next change
                    status.clear ();
                list_key (k);
            } else {
                editor_key (k);
            }
            draw ();
        }

        /* A key while every key shows: Esc puts the list away, the arrows, the pages and
         * the wheel scroll it, and nothing else does anything. */
        void sheet_key (Tui.Key k) {
            if (k.matches (Tui.KeyKind.ESC))
                sheet = null;
            else
                sheet.scroll (k);
        }

        void mouse (Tui.Key k) {
            if (k.action == Tui.MouseAction.PRESS && k.button == 1) {
                var now = get_monotonic_time ();
                if (now - click_time < MULTI_CLICK && k.x == click_x && k.y == click_y)
                    clicks++;
                else
                    clicks = 1;
                click_time = now;
                click_x = k.x;
                click_y = k.y;
            }
            if (view == View.LIST)
                list_mouse (k);
            else
                editor_mouse (k);
        }

        void list_mouse (Tui.Key k) {
            var rows = list_rows ();
            switch (k.action) {
            case Tui.MouseAction.WHEEL_UP:
                list_top = int.max (list_top - WHEEL_ROWS, 0);
                chosen = chosen.clamp (list_top, int.max (list_top + rows - 1, 0));
                return;
            case Tui.MouseAction.WHEEL_DOWN:
                list_top = int.max (int.min (list_top + WHEEL_ROWS, entries.length - rows), 0);
                chosen = chosen.clamp (list_top, int.max (int.min (list_top + rows, entries.length) - 1, 0));
                return;
            case Tui.MouseAction.PRESS:
                if (k.button != 1)
                    return;
                if (k.y == screen.height - 2 && undo_x >= 0 && k.x >= undo_x && k.x < undo_x + Tui.UNDO.length) {
                    put_back ();
                    return;
                }
                var i = list_top + k.y - 3;
                if (k.y < 3 || k.y >= 3 + rows || i >= entries.length)
                    return;
                if (clicks >= 2 && i == chosen) {
                    click_time = 0;   // a third click is the note's, and its first
                    open_chosen ();
                } else {
                    chosen = i;
                }
                return;
            default:
                return;
            }
        }

        void editor_mouse (Tui.Key k) {
            var rows = view_rows ();
            var extend = (k.mods & Tui.Mods.SHIFT) != 0;
            switch (k.action) {
            case Tui.MouseAction.WHEEL_UP:
                top = int.max (top - WHEEL_ROWS, 0);
                return;
            case Tui.MouseAction.WHEEL_DOWN:
                top = int.max (int.min (top + WHEEL_ROWS, layout.row_count - rows), 0);
                return;
            case Tui.MouseAction.PRESS:
                if (k.button != 1 || k.y < 2 || k.y >= 2 + rows)
                    return;
                finding = false;
                var r = int.min (top + k.y - 2, layout.row_count - 1);
                var x = int.max (k.x - gutter (screen.width), 0);   // on a number: the row's start
                if (clicks == 2) {
                    text.select_word_at (layout.pos_at (r, x));
                } else if (clicks >= 3) {
                    text.select_line_at (layout.pos_at (r, x));
                } else {
                    layout.click (r, x, extend);
                    dragging = true;
                }
                return;
            case Tui.MouseAction.DRAG:
                if (!dragging || k.button != 1)
                    return;
                var y = k.y.clamp (1, 2 + rows);   // past the text's edges: a row more, so it scrolls
                var r = (top + y - 2).clamp (0, layout.row_count - 1);
                layout.click (r, int.max (k.x - gutter (screen.width), 0), true);
                return;
            case Tui.MouseAction.RELEASE:
                dragging = false;
                return;
            default:
                return;
            }
        }

        // ── Drawing ──

        void draw () {
            if (term == null || !term.running)
                return;
            screen.clear ();
            undo_x = -1;
            if (sheet != null)
                draw_sheet ();
            else if (view == View.LIST)
                draw_list ();
            else
                draw_editor ();
            if (screen.height > 0)
                keys.draw_bar (screen, 0, screen.height - 1, screen.width, bar (), sheet != null ? null : all_keys);
            term.present (screen);
        }

        /* Every key (F1), in place of the list or the editor; the status line under it says
         * what it said. */
        void draw_sheet () {
            var w = screen.width, h = screen.height;
            screen.hide_cursor ();
            if (h < 3)
                return;
            sheet.draw (screen, 0, 0, w, h - 2);
            Tui.status_line (screen, 0, h - 2, w, status.text, status.tone, status.undo);
        }

        void draw_list () {
            var w = screen.width, h = screen.height;
            if (w < 4 || h < 5)
                return;
            Tui.box (screen, 0, 0, w, h - 2, "border_hi");
            var query = search.value;
            string count;
            if (query.strip () == "")
                count = note_count == 0 ? "" : note_count == 1 ? "1 note" : "%d notes".printf (note_count);
            else
                count = note_count == 0 ? "none found" : "%d found".printf (note_count);
            var cx = Tui.search_field (screen, 1, 1, w - 2, query, search.text.cursor.col, count);
            search.mark_selection (screen, 1, cx);
            Tui.hline (screen, 0, 2, w, "border_hi");
            var rows = list_rows ();
            if (entries.length == 0) {
                Tui.empty_state (screen, 1, 3, w - 2, int.max (h - 6, 1),
                                 query.strip () != "" ? "No matches" : "No notes yet. Type a name, then press Enter.");
            } else {
                if (chosen < list_top)
                    list_top = chosen;
                if (chosen >= list_top + rows)
                    list_top = chosen - rows + 1;
                list_top = list_top.clamp (0, int.max (entries.length - rows, 0));
                for (var i = 0; i < rows && list_top + i < entries.length; i++) {
                    var e = entries[list_top + i];
                    var y = 3 + i;
                    var is_chosen = list_top + i == chosen;
                    if (e.note == null) {
                        var g = Tui.glyph (NOTE_GLYPH, "+");
                        Tui.row (screen, 1, y, w - 2, e.title, null, g, is_chosen);
                        screen.put (2, y, g, Tui.Style ("accent", Tui.row_background (is_chosen, false)));
                    } else {
                        Tui.row (screen, 1, y, w - 2, e.title, e.aside, null, is_chosen);
                    }
                }
            }
            undo_x = Tui.status_line (screen, 0, h - 2, w, status.text, status.tone, status.undo);
            screen.set_cursor (cx, 1);
        }

        void draw_editor () {
            var w = screen.width, h = screen.height;
            md.parse (text);   // in a window too small to draw in too: Enter asks what it's in
            if (w < 4 || h < 4)
                return;
            var left = gutter (w);
            layout.width = text_cells (w);
            // the title line: the note's name, bold, and its folder, muted
            var g = Tui.glyph (NOTE_GLYPH, "");
            var tx = 1;
            if (g != "") {
                screen.put (1, 0, g, Tui.Style ("teal"));
                tx = 1 + Tui.text_width (g) + 2;
            }
            var used = screen.put (tx, 0, Tui.fit (shown_name, w - tx - 1), Tui.Style ("bright", null, true));
            if (shown_folder != "" && tx + used + 2 < w - 1)
                screen.put (tx + used + 2, 0, Tui.fit_start (shown_folder, w - tx - used - 3), Tui.Style ("muted"));
            Tui.hline (screen, 0, 1, w, "border", false);
            // the text: the cursor kept in view after a key moved it, the wheel's scroll kept
            // otherwise. In a window of a new size the same text stays at the top, and the
            // cursor in view if it was
            var rows = view_rows ();
            var follow = text.serial != seen_serial;
            if (!follow && (layout.width != seen_width || rows != seen_rows)) {
                top = int.min (layout.row_of (seen_top), int.max (layout.row_count - rows, 0));
                follow = seen_cursor;
            }
            if (follow)
                top = layout.scroll (top, rows);
            seen_serial = text.serial;
            top = top.clamp (0, int.max (layout.row_count - 1, 0));
            var has_sel = text.has_selection;
            Pos a, b;
            text.selection (out a, out b);
            var last_line = -1;
            Span[] spans = {};
            for (var i = 0; i < rows && top + i < layout.row_count; i++) {
                var r = top + i;
                var row = layout.row (r);
                if (row.line != last_line) {
                    spans = md.spans (row.line);
                    last_line = row.line;
                }
                if (row.start == 0 && left > 1) {   // a wrapped line's number is on its first row
                    var n = (row.line + 1).to_string ();
                    var here = row.line == text.cursor.line;
                    screen.put (left - 1 - n.length, 2 + i, n, Tui.Style (here ? "accent" : "muted", null, here));
                }
                draw_row (r, row, left, 2 + i, spans, has_sel, a, b);
            }
            int cr, cx;
            layout.cursor_cell (out cr, out cx);
            seen_width = layout.width;
            seen_rows = rows;
            seen_top = Pos (layout.row (top).line, layout.row (top).start);
            seen_cursor = cr >= top && cr < top + rows;
            if (confirm.armed) {
                confirm.draw (screen, 0, h - 2, w);
            } else if (finding) {
                var fx = Tui.search_field (screen, 0, h - 2, w, find.value, find.text.cursor.col, find_count (), "Find\u2026");
                find.mark_selection (screen, h - 2, fx);
                screen.set_cursor (fx, h - 2);
            } else {
                Tui.status_line (screen, 0, h - 2, w, status.text, status.tone, status.undo);
                if (seen_cursor)
                    screen.set_cursor (left + cx, 2 + cr - top);
                else
                    screen.hide_cursor ();
            }
        }

        /* Visual row r from cell left of screen row y, in its Markdown colours (the text's own, fg, where
         * there's none), on the selection background where it's selected: drawn by
         * stretches of one style, or cluster by cluster where the row holds what Layout
         * draws its own way (a tab, a control character, a mark with nothing before it). */
        void draw_row (int r, Row row, int left, int y, Span[] spans, bool has_sel, Pos a, Pos b) {
            unowned string s = text.line (row.line);
            var line = row.line;
            var sel_a = int.MAX, sel_b = int.MAX;   // the selected bytes of this line
            if (has_sel && a.line <= line && b.line >= line) {
                sel_a = a.line < line ? 0 : a.col;
                sel_b = b.line > line ? int.MAX : b.col;
            }
            if (plain (s, row.start, row.end)) {
                var x = left;
                var i = row.start;
                var si = 0;
                while (i < row.end) {
                    while (si < spans.length && spans[si].end <= i)
                        si++;
                    Tui.Style st;
                    int j;
                    if (si < spans.length && spans[si].start <= i) {
                        st = spans[si].style;
                        j = spans[si].end;
                    } else {
                        st = Tui.Style ("fg");
                        j = si < spans.length ? spans[si].start : row.end;
                    }
                    if (st.fg == null)
                        st.fg = "fg";
                    if (i >= sel_a && i < sel_b) {
                        st.bg = "accent_bg";
                        j = int.min (j, sel_b);
                    } else if (sel_a > i) {
                        j = int.min (j, sel_a);
                    }
                    j = int.min (j, row.end);
                    if (!Tui.is_boundary (s, j)) {   // never inside a cluster
                        var k = i;
                        while (k < j)
                            k = Tui.cluster_end (s, k);
                        j = int.min (k, row.end);
                    }
                    x += screen.put (x, y, s.substring (i, j - i), st);
                    i = j;
                }
            } else {
                var si = 0;
                layout.clusters (r, (x, cells, start, end, shown) => {
                    while (si < spans.length && spans[si].end <= start)
                        si++;
                    var st = si < spans.length && spans[si].start <= start ? spans[si].style : Tui.Style ("fg");
                    if (st.fg == null)
                        st.fg = "fg";
                    if (start >= sel_a && start < sel_b)
                        st.bg = "accent_bg";
                    screen.put (left + x, y, shown, st, cells);
                });
            }
            // a selected line end: one cell of selection after the line's last row
            if (has_sel && layout.ends_line (r) && line < text.line_count - 1 && s.length >= sel_a && s.length < sel_b) {
                var ex = left + layout.row_cells (r);
                if (ex < screen.width - 1)
                    screen.put (ex, y, " ", Tui.Style (null, "accent_bg"));
            }
        }

        /* Whether bytes a to b of s draw as Screen.put draws them: no tab or control
         * character, and no mark that starts the row with nothing before it. */
        static bool plain (string s, int a, int b) {
            for (var i = a; i < b; i++) {
                var c = (uint8) s[i];
                if (c < 0x20 || c == 0x7f || (c == 0xc2 && i + 1 < b && (uint8) s[i + 1] < 0xa0))
                    return false;
            }
            return a >= b || Tui.cluster_width (s, a, Tui.cluster_end (s, a)) > 0;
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
            if (!names_only && a.has_prefix ("-") && a != "-")
                Common.refuse ("%s isn't an option it takes.".printf (a));
            if (target != null)
                Common.refuse ("it opens one note at a time.");
            target = a;
        }
        if (!Posix.isatty (0) || !Posix.isatty (1)) {
            printerr ("notes: needs a terminal. Open it in kitty, or run it from one.\n");
            return 1;
        }
        Tui.keep_warnings ();
        Store store;
        try {
            store = Store.from_settings ();
        } catch (Error e) {   // rice.toml can't be read
            printerr ("notes: %s %s, then try again.\n", Toml.said (e, "rice.toml", Common.RICE_TOML ()),
                      (e is FileError.NOENT) ? "Put it back" : "Fix it");
            return 1;
        }
        var app = new App (store);
        var status = app.run (target);
        Tui.say_warnings ("notes");
        return status;
    }
}
