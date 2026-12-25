/* Launcher: which apps the app drawer shows (desktop/apps.txt),
 * its order, and your own entries for any command. desktop/applist.vala says the same to
 * the drawer. */
namespace PageLauncher {
    public string APPS_TXT () {
        return Applist.LIST ();
    }

    public string USER_APPS () {
        return Applist.USER_APPS ();
    }

    public const string CUSTOM = "X-Rice-Custom=true";   // entries made on this page (can be deleted)
    public const string HIDDEN = "X-Rice-Hidden=true";   // your own entries hidden on this page
    public const string[,] LAUNCHER_SORTS = {{"used", "Most used first"}, {"name", "A to Z"}, {"custom", "Your order"}};
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C

    /* {key: value} of a .desktop file's [Desktop Entry] group, \\ read as the \ it stands for. */
    public HashTable<string, string> entry (string text) {
        var e = new HashTable<string, string> (str_hash, str_equal);
        try {
            var group_re = new Regex ("^\\[Desktop Entry\\]\\s*$(.*?)(?=^\\[|\\z)",
                                      RegexCompileFlags.MULTILINE | RegexCompileFlags.DOTALL);
            MatchInfo m;
            var body = group_re.match (text, 0, out m) ? m.fetch (1) : "";
            var key_re = new Regex ("^([A-Za-z0-9-]+)[ \\t]*=[ \\t]*(.*?)[ \\t\\r]*$", RegexCompileFlags.MULTILINE);
            for (key_re.match (body, 0, out m); m.matches (); m.next ())
                e[m.fetch (1)] = m.fetch (2).replace ("\\\\", "\\");
        } catch (RegexError err) {
        }
        return e;
    }

    string get (HashTable<string, string> e, string key, string def) {
        var v = e[key];
        return v != null ? v : def;
    }

    public bool visible (HashTable<string, string> e) {
        return get (e, "Type", "Application") == "Application" && Common.lower (get (e, "NoDisplay", "false")) != "true"
               && Common.lower (get (e, "Hidden", "false")) != "true";
    }

    /* A file's text, made valid UTF-8 when it isn't. */
    string read_file (string path) throws GLib.Error {
        string text;
        FileUtils.get_contents (path, out text);
        return text.make_valid ();
    }

    /* The file letter for letter, to put back later: read_file () mends what isn't UTF-8. */
    string as_it_is (string path) throws GLib.Error {
        string text;
        FileUtils.get_contents (path, out text);
        return text;
    }

    /* Add/remove one ID in apps.txt (comments kept). The drawer reads it when it opens. */
    public void set_listed (string app, bool on) throws GLib.Error {
        var text = read_file (APPS_TXT ());
        string[] kept = {};
        foreach (var ln in Common.lines (text))
            if (Applist.app_id (ln) != app)
                kept += ln;
        if (on) {
            while (kept.length > 0 && kept[kept.length - 1].strip () == "")
                kept.resize (kept.length - 1);
            kept += app;
        }
        Leadfile.write_atomic (APPS_TXT (), string.joinv ("\n", kept) + "\n");
    }

    /* An app on the page: name, icon, comment, kind, path, shown. */
    public class App : Object {
        public string name;
        public string icon;
        public string comment;
        public string kind;   // system (apps.txt decides), own (a file of yours: NoDisplay decides), custom (made here)
        public string path;
        public bool shown;

        public App (string name, string icon, string comment, string kind, string path, bool shown = true) {
            this.name = name;
            this.icon = icon;
            this.comment = comment;
            this.kind = kind;
            this.path = path;
            this.shown = shown;
        }
    }

    /* scan_apps ()'s answer: {id: App} and the ids in the order found. */
    public class Apps : Object {
        public HashTable<string, App> by_id = new HashTable<string, App> (str_hash, str_equal);
        public GenericArray<string> ids = new GenericArray<string> ();

        public void put (string id, App a) {
            if (!by_id.contains (id))
                ids.add (id);
            by_id[id] = a;   // one found again keeps its place
        }

        public void remove (string id) {
            by_id.remove (id);
            for (var i = 0; i < ids.length; i++)
                if (ids[i] == id)
                    ids.remove_index (i--);
        }

        public new App? get (string id) {
            return by_id[id];
        }

        public bool contains (string id) {
            return by_id.contains (id);
        }
    }

    /* The *.desktop files in dir, by name (stem, path). */
    string[] desktop_files (string dir) {
        string[] names = {};
        try {
            var d = Dir.open (dir);
            string? n;
            while ((n = d.read_name ()) != null)
                if (n.has_suffix (".desktop") && FileUtils.test (Path.build_filename (dir, n), FileTest.IS_REGULAR))
                    names += n;
        } catch (FileError e) {
        }
        qsort_with_data<string> (names, sizeof (string), (a, b) => strcmp (a, b));
        return names;
    }

    string stem (string file) {
        return file.substring (0, file.length - ".desktop".length);
    }

    /* {id: App}; kind: system (apps.txt decides), own (a file of yours in
     * ~/.local/share/applications: NoDisplay decides) or custom (made here). */
    public Apps scan_apps () {
        var apps = new Apps ();
        foreach (var dpath in Applist.SYSTEM_DIRS ()) {
            if (!FileUtils.test (dpath, FileTest.IS_DIR))
                continue;
            foreach (var f in desktop_files (dpath)) {
                var id = stem (f);
                if (apps.contains (id))
                    continue;
                var path = Path.build_filename (dpath, f);
                string text;
                try {
                    text = read_file (path);
                } catch (GLib.Error err) {
                    continue;
                }
                var e = entry (text);
                if (visible (e))
                    apps.put (id, new App (get (e, "Name", id), get (e, "Icon", ""), get (e, "Comment", ""), "system", path));
            }
        }
        if (FileUtils.test (USER_APPS (), FileTest.IS_DIR)) {
            foreach (var f in desktop_files (USER_APPS ())) {
                var id = stem (f);
                var path = Path.build_filename (USER_APPS (), f);
                string text;
                try {
                    text = read_file (path);
                } catch (GLib.Error err) {
                    continue;
                }
                var e = entry (text);
                var mine = HIDDEN in text;
                if (get (e, "Type", "Application") != "Application" || !e.contains ("Exec")
                    || (!visible (e) && !mine)) {   // hidden by its maker (URL handlers …), or by hand
                    apps.remove (id);                // yours goes before the system's, also when it hides it
                    continue;
                }
                apps.put (id, new App (get (e, "Name", id), get (e, "Icon", ""), get (e, "Comment", ""),
                                       CUSTOM in text ? "custom" : "own", path, !mine));
            }
        }
        var keep = Applist.listed ();
        foreach (var a in apps.by_id.get_values ())
            if (a.kind == "system")
                a.shown = Applist.shown (a.path, keep);
        return apps;
    }

    /* Show/hide one of your own entries with NoDisplay (marked, so it's reversible). */
    public void set_own_shown (string path, bool on) throws GLib.Error {
        var text = read_file (path);
        var marks = new Regex ("^(NoDisplay=true|" + Regex.escape_string (HIDDEN) + ")\\n", RegexCompileFlags.MULTILINE);
        text = marks.replace (text, -1, 0, "");
        if (!on) {
            // a NoDisplay=false further down would win over ours
            text = new Regex ("^NoDisplay[ \\t]*=.*\\R?", RegexCompileFlags.MULTILINE).replace_literal (text, -1, 0, "");
            text = new Regex ("^\\[Desktop Entry\\][ \\t]*\\R", RegexCompileFlags.MULTILINE).replace_literal (
                text, -1, 0, "[Desktop Entry]\nNoDisplay=true\n" + HIDDEN + "\n");
        }
        Leadfile.write_atomic (path, text);   // through a link, to where the file is
    }

    public Gtk.Image app_icon (string name) {
        var img = new Gtk.Image ();
        img.pixel_size = Theme.SIZE["icon"];
        if (name.has_prefix ("/") && FileUtils.test (name, FileTest.IS_REGULAR))
            img.set_from_file (name);
        else   // one that isn't there any more: the plain one, not GTK's broken picture
            img.set_from_icon_name (name != "" && Gtk.IconTheme.get_for_display (img.get_display ()).has_icon (name)
                                    ? name : "application-x-executable");
        return img;
    }

    public string one_line (string text) {
        return text.replace ("\n", " ").strip ();
    }

    delegate void Act () throws GLib.Error;

    /* The page's state: the apps found, the rows of other apps, both lists as drawn, and
     * where a deleted or removed entry was (gone_list, gone_at), while its Undo line
     * shows in its place. */
    class Page : Object {
        public Apps apps = new Apps ();
        public GenericArray<Gtk.Widget> others = new GenericArray<Gtk.Widget> ();
        public string[] shown = {};
        public string[] rest = {};
        public string? gone_list = null;   // "shown" or "rest"; null: none
        public int gone_at = 0;
        public Gtk.Box holder;
        public Gtk.SearchEntry search;
        public Ui.Line gone;
        public Gtk.Box gone_row;

        public Page () {
            holder = Panel.vbox ({});
            search = new Gtk.SearchEntry ();
            search.placeholder_text = "Search installed apps…";
            search.hexpand = true;
            search.add_css_class ("search");
            gone = Ui.message (0);
            gone_row = Ui.in_place (gone);
        }

        /* Another change: a deleted entry's Undo goes. */
        public void no_undo () {
            gone.say ("");
            gone_list = null;
        }

        /* act () changes apps.txt or an entry; then redraw (after this click is done). */
        public void change (Act act) {
            no_undo ();
            try {
                act ();
            } catch (GLib.Error e) {
                Core.applier.show (Core.not_saved (new IOError.FAILED ("%s", e.message)), "bad");
                return;
            }
            updated ();
        }

        public void updated () {
            Core.applier.show ("Launcher updated " + Core.time_of_day (null, true));
            Core.later (rebuild, 150);
        }

        void toggle_app (string app_id, bool on) {
            var a = apps[app_id];
            if (a.kind == "system")
                change (() => set_listed (app_id, on));
            else
                change (() => set_own_shown (a.path, on));
        }

        int index (string[] list, string id) {
            for (var i = 0; i < list.length; i++)
                if (list[i] == id)
                    return i;
            return -1;
        }

        /* Delete an entry made on this page; Undo writes it back. */
        void delete (string app_id, App a) throws GLib.Error {
            var path = a.path;
            var text = as_it_is (path);
            File.new_for_path (path).delete ();
            gone_list = a.shown ? "shown" : "rest";
            gone_at = index (a.shown ? shown : rest, app_id);
            gone.say (DONE + "  Deleted %s.".printf (a.name), false, () => {
                put_back (path, text);
                return null;
            });
        }

        void put_back (string path, string text) throws GLib.Error {
            FileUtils.set_contents (path, text);
            gone_list = null;
            updated ();   // the entry's row comes back in its place
        }

        /* Take an app out of the launcher (apps.txt, or your entry's NoDisplay); its row
         * turns into the Undo line, which writes that file back as it was. */
        void remove (string app_id, string name, int at) throws GLib.Error {
            var a = apps[app_id];
            var path = a != null && a.kind != "system" ? a.path : APPS_TXT ();
            var text = as_it_is (path);
            if (path == APPS_TXT ())
                set_listed (app_id, false);
            else
                set_own_shown (path, false);
            gone_list = "shown";
            gone_at = at;
            gone.say (DONE + "  Removed %s from the launcher.".printf (name), false, () => {
                write_back (path, text);
                return null;
            });
        }

        void write_back (string path, string text) throws GLib.Error {
            Leadfile.write_atomic (path, text);
            gone_list = null;
            updated ();   // the app's row comes back in its place
        }

        void set_sort (string sort) {
            no_undo ();
            Core.save ("launcher", "sort", Core.str_value (sort));   // the drawer has it the next time it opens
            Core.later (rebuild, 150);
        }

        /* Swap an app with its neighbour (step -1 up, +1 down) in your order, from where it is
         * now: a second click can come before the page is drawn again. */
        void move (string id, int step) {
            no_undo ();
            string[] now = shown;
            var n = index (now, id);
            if (n < 0 || n + step < 0 || n + step >= now.length)
                return;
            var t = now[n];
            now[n] = now[n + step];
            now[n + step] = t;
            put_order (now);
        }

        /* False when it wasn't saved: the sidebar says why, and the page shows the order there is. */
        bool put_order (string[] ids) {
            shown = ids;
            var saved = Core.save ("launcher", "order", Core.list_value (ids));
            Core.later (rebuild, 150);
            return saved;
        }

        /* Move app n to place `to` (0 up) in your order. It may go out of sight, so its
         * old place says where it went, with Undo (DESIGN.md → The kit → Undo). */
        void move_to (string[] ids, int n, int to) {
            no_undo ();
            string[] old = ids;
            string[] without = {};
            for (var i = 0; i < ids.length; i++)
                if (i != n)
                    without += ids[i];
            string[] now = {};
            for (var i = 0; i <= without.length; i++) {
                if (i == to)
                    now += ids[n];
                if (i < without.length)
                    now += without[i];
            }
            if (!put_order (now))
                return;
            // the old place: between the apps that were above and below it
            gone_list = "shown";
            gone_at = to < n ? n + 1 : n;
            gone.say (DONE + "  Moved %s to %d.".printf (apps[old[n]].name, to + 1), false, () => {
                if (!put_order (old))
                    throw new IOError.FAILED ("rice.toml couldn't be saved");
                gone_list = null;
                return null;
            });
        }

        /* App n's place in your order, from 1; type another and Enter moves it there (past
         * the end: last). Leaving it unsaved shows its place again. */
        Gtk.Entry place_field (string[] order, int n) {
            string[] ids = order;   // a copy: the closures below outlive the argument
            var here = (n + 1).to_string ();
            var digits = ids.length.to_string ().length;
            var e = new Gtk.Entry ();
            e.text = here;
            e.width_chars = int.max (2, digits);
            e.max_width_chars = int.max (2, digits);
            e.max_length = digits;
            e.xalign = 0.5f;
            e.input_purpose = Gtk.InputPurpose.DIGITS;
            e.add_css_class ("mono");
            e.changed.connect (() => {
                var text = e.get_text ();
                if (text != "" && !Common.all_digits (text)) {
                    var only = new StringBuilder ();
                    for (var i = 0; i < text.length; i++)
                        if (text[i].isdigit ())
                            only.append_c (text[i]);
                    e.set_text (only.str);
                }
            });
            e.activate.connect (() => {
                var text = e.get_text ();
                var to = text != "" ? int.min (int.max ((int) int64.parse (text, 10), 1), ids.length) - 1 : n;
                if (to == n)
                    e.set_text (here);
                else
                    move_to (ids, n, to);
            });
            var focus = new Gtk.EventControllerFocus ();
            focus.leave.connect (() => e.set_text (here));
            e.add_controller (focus);
            return e;
        }

        Gtk.Widget app_row (string app_id, App a, Gtk.Widget?[] arrows = {}) {
            var sub = a.kind == "system" ? app_id : a.kind == "own" ? app_id + " · your entry" : "Added here";
            Gtk.Widget?[] widgets = {};
            widgets += a.kind == "custom"
                       ? Panel.button ("\xf3\xb0\xa9\xba", () => change (() => delete (app_id, a)), {},   // U+F0A7A
                                       "Delete this entry")
                       : null;
            foreach (var w in arrows)   // after Delete, so the places and arrows of all rows line up
                widgets += w;
            if (a.shown)
                widgets += Panel.pill ("Remove", () => change (() => remove (app_id, a.name, index (shown, app_id))));
            else
                widgets += Panel.pill ("Add", () => toggle_app (app_id, true));
            var r = Ui.row (a.name, a.comment != "" ? a.comment : sub, widgets, null, null, false, false,
                            a.comment != "", app_icon (a.icon));   // the app's own words
            r.set_data<string> ("search-text", Common.lower ("%s %s %s".printf (a.name, app_id, a.comment)));
            return r;
        }

        public void filter_rows () {
            var q = Common.lower (search.get_text ().strip ());
            foreach (var r in others)
                r.visible = q == "" || q in r.get_data<string> ("search-text");
        }

        /* Your order: the place to type over, and Up and Down (disabled at the ends, so
         * the places and arrows line up in columns). */
        Gtk.Widget?[] arrows (string sort, string[] order, int n) {
            if (sort != "custom")
                return {};
            string[] ids = order;   // a copy: the closures below outlive the argument
            return {
                place_field (ids, n),
                Panel.button ("\xf3\xb0\x81\x9d", () => move (ids[n], -1), {}, "Up", n > 0),   // U+F005D
                Panel.button ("\xf3\xb0\x81\x85", () => move (ids[n], 1), {}, "Down", n < ids.length - 1)   // U+F0045
            };
        }

        public void rebuild () {
            apps = scan_apps ();
            Ui.clear (holder);
            Json.Object cfg;
            try {
                cfg = Core.table (Core.lead (), "launcher");
            } catch (GLib.Error e) {
                cfg = new Json.Object ();
            }
            var sort = Core.text (cfg, "sort", "used");
            var names = new HashTable<string, string> (str_hash, str_equal);
            foreach (var k in apps.ids)
                if (apps[k].shown)
                    names[k] = apps[k].name;
            string[] now_shown = Applist.ordered (names, cfg);
            var others_ids = new GenericArray<string> ();
            foreach (var k in apps.ids)
                if (!apps[k].shown)
                    others_ids.add (k);
            others_ids.sort_with_data ((a, b) => strcmp (Common.lower (apps[a].name), Common.lower (apps[b].name)));   // stable
            shown = now_shown;
            rest = others_ids.steal ();
            string[] missing = {};
            var listed = Applist.listed ();
            if (listed != null)
                foreach (var k in listed)
                    if (!apps.contains (k))
                        missing += k;
            string how;
            switch (sort) {
            case "name":
                how = "A to Z by name";
                break;
            case "custom":
                how = "Your order: type a place or use the arrows";
                break;
            default:   // "used" (and what the drawer takes an unknown one for)
                how = "Most used first: using an app moves it up";
                break;
            }
            string[] sorts = {}, sort_names = {};
            for (var i = 0; i < LAUNCHER_SORTS.length[0]; i++) {
                sorts += LAUNCHER_SORTS[i, 0];
                sort_names += LAUNCHER_SORTS[i, 1];
            }
            holder.append (Ui.group ("Order", {
                Ui.row ("Drawer order", how, {Ui.dropdown (sorts, sort, (s) => set_sort (s), sort_names, false, 15)})
            }));
            Gtk.Widget?[] rows = {};
            for (var n = 0; n < shown.length; n++)
                rows += app_row (shown[n], apps[shown[n]], arrows (sort, shown, n));
            var at_end = shown.length;
            for (var n = 0; n < missing.length; n++) {
                var k = missing[n];
                var place = at_end + n;
                rows += Ui.row (k, "In apps.txt but not installed",
                                {Panel.pill ("Remove", () => change (() => remove (k, k, place)))}, Ui.WARN,
                                Theme.COLORS["yellow"]);
            }
            if (gone_list == "shown")
                rows = with_at (rows, gone_at, Ui.reuse (gone_row));
            holder.append (Ui.group ("In the launcher (%d)".printf (shown.length), rows));
            holder.append (Panel.label ("OTHER INSTALLED APPS", {"caption", "gcap"}));
            holder.append (search);
            others = new GenericArray<Gtk.Widget> ();
            foreach (var k in rest)
                others.add (app_row (k, apps[k]));
            Gtk.Widget?[] other_rows = {};
            foreach (var r in others)
                other_rows += r;
            if (gone_list == "rest")
                other_rows = with_at (other_rows, gone_at, Ui.reuse (gone_row));
            var g = Panel.vbox (other_rows);
            g.add_css_class ("group");
            holder.append (g);
            filter_rows ();
        }

        /* list with w at place at; past the end, last. */
        Gtk.Widget?[] with_at (Gtk.Widget?[] list, int at, Gtk.Widget w) {
            if (at < 0)
                at = int.max (0, list.length + at);
            var place = int.min (at, list.length);
            Gtk.Widget?[] out_list = {};
            for (var i = 0; i <= list.length; i++) {
                if (i == place)
                    out_list += w;
                if (i < list.length)
                    out_list += list[i];
            }
            return out_list;
        }
    }

    /* "Name" → name-of-it (its file's name). */
    string slug (string name) {
        try {
            var re = new Regex ("[^a-z0-9]+");
            var s = re.replace (Common.lower (name), -1, 0, "-");
            while (s.has_prefix ("-"))
                s = s.substring (1);
            while (s.has_suffix ("-"))
                s = s.substring (0, s.length - 1);
            return s != "" ? s : "app";
        } catch (RegexError e) {
            return "app";
        }
    }

    /* Why the drawer couldn't show an entry for cmd (GLib passes over one it can't start),
     * or "" when it can. */
    public string cant_start (string cmd) {
        string[] argv;
        try {
            Shell.parse_argv (cmd, out argv);
        } catch (ShellError e) {
            return "That command has an open quote, or ends in a \\. Fix that, then add it again.";
        }
        if (Environment.find_program_in_path (argv[0]) == null)
            return "There's no program called “%s”. Check the command, then add it again.".printf (argv[0]);
        return "";
    }

    /* The file for a new entry called name, or null when there's one with that name. Two
     * names can have the same slug (every one without a Latin letter in it is "app"). */
    public string? free_path (string name) {
        for (var n = 1; ; n++) {
            var path = Path.build_filename (USER_APPS (), "rice-custom-%s%s.desktop".printf (slug (name),
                                                                                              n > 1 ? "-%d".printf (n) : ""));
            if (!FileUtils.test (path, FileTest.EXISTS))
                return path;
            try {
                if (get (entry (read_file (path)), "Name", "") == name)
                    return null;
            } catch (GLib.Error e) {   // can't be read: not a free one
            }
        }
    }

    /* The desktop file of an entry made here: a \ is written twice, and a % in the command. */
    public string new_entry (string name, string cmd, string icon, bool term) {
        return ("[Desktop Entry]\nType=Application\n"
                + "Name=%s\nExec=%s\n".printf (name, cmd.replace ("%", "%%"))
                + "Icon=%s\n".printf (icon != "" ? icon : "application-x-executable")
                + "Terminal=%s\n%s\n".printf (term ? "true" : "false", CUSTOM)).replace ("\\", "\\\\");
    }

    public Gtk.Widget launcher_page (Window.Window win) throws GLib.Error {
        var st = new Page ();

        // ── a new entry for any command ──
        var name_e = new Gtk.Entry ();
        name_e.placeholder_text = "Name";
        name_e.hexpand = true;
        var cmd_e = new Gtk.Entry ();
        cmd_e.placeholder_text = "Command, e.g. kitty -e htop";
        cmd_e.hexpand = true;
        var icon_e = new Gtk.Entry ();
        icon_e.placeholder_text = "Icon (optional)";
        icon_e.width_chars = 16;
        var term = false;   // In a terminal
        var msg = Ui.message ();

        Kit.Callback add_custom = () => {
            var name = one_line (name_e.get_text ());
            var cmd = one_line (cmd_e.get_text ());
            if (name == "" || cmd == "") {
                msg.say ("A name and a command are needed.", true);
                return;
            }
            var wrong = cant_start (cmd);
            if (wrong != "") {
                msg.say (wrong, true);
                return;
            }
            st.no_undo ();
            var path = free_path (name);
            if (path == null) {
                msg.say ("There's already an entry called “%s”: delete it first, or pick another name.".printf (name), true);
                return;
            }
            try {
                DirUtils.create_with_parents (USER_APPS (), 0777);
                FileUtils.set_contents (path, new_entry (name, cmd, one_line (icon_e.get_text ()), term));
            } catch (GLib.Error e) {
                msg.say (Core.not_saved (new IOError.FAILED ("%s", e.message)), true);
                return;
            }
            msg.say (DONE + "  Added %s. It's in the launcher now.".printf (name));
            name_e.set_text ("");
            cmd_e.set_text ("");
            icon_e.set_text ("");
            st.rebuild ();
        };

        foreach (var e in new Gtk.Entry[] {name_e, cmd_e, icon_e})
            e.activate.connect (() => add_custom ());   // Enter in any of them adds it
        var form = Panel.vbox ({Panel.hbox ({name_e, icon_e}, Kit.S ()),
                                Panel.hbox ({cmd_e, Ui.main_action ("Add", () => add_custom ())}, Kit.S ()), msg},
                               Kit.S ());
        form.add_css_class ("row");
        var in_terminal = Ui.row ("In a terminal", "For a command with no window of its own",
                                  {Panel.@switch (false, (on) => term = on)});
        st.search.search_changed.connect (() => st.filter_rows ());
        st.rebuild ();
        var key = Core.shortcut_keys ("app_drawer");   // as set in Settings → Shortcuts
        var content = Ui.page ("Launcher", "The apps in the app drawer" + (key != "" ? " (%s)".printf (key) : "")
                               + ". New apps show once you add them here.",
                               {Ui.group ("Add your own", {form, in_terminal}), st.holder});
        content.set_data<Page> ("launcher-page", st);   // the page's state lives as long as the page
        return content;
    }
}
