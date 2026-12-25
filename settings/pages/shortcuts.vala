/* Shortcuts: a page each for the desktop (Hyprland), kitty, tmux
 * and Neovim, with every shortcut of tools/shortcuts.vala at its keys from rice.toml
 * [shortcuts.APP]. A click on a shortcut's keys and the new ones are saved there;
 * `rice apply` draws them into the app, which follows at once. */
namespace PageShortcuts {
    public const string DONE = "\xf3\xb0\x84\xac";      // U+F012C
    public const string RESTORE = "\xf3\xb0\xa6\x9b";   // U+F099B restore: back to the default
    public const string[] MOD_NAMES = {"Super", "Ctrl", "Alt", "Shift"};   // MOD_MASKS' names, in its order
    public const string[] MODIFIER_KEYS = {"Super_L", "Super_R", "Shift_L", "Shift_R", "Control_L", "Control_R",
                                           "Alt_L", "Alt_R", "Meta_L", "Meta_R", "ISO_Level3_Shift", "Hyper_L",
                                           "Hyper_R", "Caps_Lock", "Num_Lock"};
    public const int SEQUENCE_WAIT = 1200;   // ms: keys in a row (kitty, Neovim) are saved this long after the last one
    public uint CAPTURE_WAIT = 15000;        // ms: a capture without a key ends by itself (the checks make it shorter)
    Page? recording = null;                  // the page whose capture is under way

    /* MOD_MASKS: the modifiers' masks, in MOD_NAMES' order. */
    public Gdk.ModifierType[] MOD_MASKS () {
        return {Gdk.ModifierType.SUPER_MASK, Gdk.ModifierType.CONTROL_MASK, Gdk.ModifierType.ALT_MASK,
                Gdk.ModifierType.SHIFT_MASK};
    }

    HashTable<string, string>? gdk_names = null;

    /* GDK's key names → the ones rice.toml uses (tools/shortcuts.vala). */
    public HashTable<string, string> GDK_NAMES () {
        if (gdk_names == null) {
            gdk_names = new HashTable<string, string> (str_hash, str_equal);
            string[] pairs = {"Return", "Enter", "KP_Enter", "Enter", "space", "Space", "Escape", "Esc",
                              "BackSpace", "Backspace", "Prior", "PageUp", "Page_Up", "PageUp", "Next", "PageDown",
                              "Page_Down", "PageDown", "ISO_Left_Tab", "Tab", "plus", "Plus"};
            for (var i = 0; i + 1 < pairs.length; i += 2)
                gdk_names[pairs[i]] = pairs[i + 1];
            Shortcuts.SYMBOLS ().foreach ((k, v) => {
                if (k != "+")
                    gdk_names[v] = k;
            });
        }
        return gdk_names;
    }

    /* pages whose words name a desktop shortcut's keys */
    public string? SHOWN_ON (string name) {
        switch (name) {
        case "screen_reader":
            return "a11y";
        case "app_drawer":
            return "launcher";
        default:
            return null;
        }
    }

    public string SUBTITLES (string app) {
        switch (app) {
        case "desktop":
            return "Click a shortcut, then press its new keys.";
        case "kitty":
            return "Click a shortcut, then press its new keys. Keys in a row save a second after the last.";
        case "tmux":
            return "The keys you press after the prefix. Click a shortcut, then press its new key.";
        default:
            return "hyppuccin's commands have no key until you give one: click one, then press its keys.";
        }
    }

    /* The modifiers held in state, in MOD_NAMES' order. */
    string[] mods_of (Gdk.ModifierType state) {
        string[] mods = {};
        var masks = MOD_MASKS ();
        for (var i = 0; i < masks.length; i++)
            if ((state & masks[i]) != 0)
                mods += MOD_NAMES[i];
        return mods;
    }

    /* A key press → its Step (modifiers, key) as rice.toml names them. On the desktop and
     * in kitty the key is the one on the keyboard (Shift + 1, not !); in tmux and Neovim
     * it's what it types (Shift + 5 is %), and a key that types nothing (F5, ←) goes by
     * its name, as tmux and Neovim take it (tools/shortcuts.vala). */
    public Shortcuts.Step key_step (string app, Gtk.Widget win, uint kv, uint code, Gdk.ModifierType state) {
        var mods = mods_of (state);
        var u = (unichar) Gdk.keyval_to_unicode (kv);
        var ch = u != 0 ? u.to_string () : "";
        if ((app == "tmux" || app == "nvim") && ch != "" && u.isprint () && ch != " ") {
            string[] kept = {};
            foreach (var m in mods)
                if (m != "Shift")
                    kept += m;
            return new Shortcuts.Step (kept, ch == "+" ? "Plus" : ch);   // + joins keys in rice.toml
        }
        uint @base = 0;
        int group, level;
        Gdk.ModifierType consumed;
        var ok = win.get_display ().translate_key (code, 0, 0, out @base, out group, out level, out consumed);
        var name = Gdk.keyval_name (ok && (app == "desktop" || app == "kitty") ? @base : kv) ?? "";
        name = GDK_NAMES ()[name] ?? name;
        return new Shortcuts.Step (mods, name.char_count () == 1 ? Common.upper (name) : name);
    }

    /* A key pressed alone, or with only Shift, that people type or move with: as a desktop
     * shortcut it would do that nowhere any more. F keys, media keys and the few that type
     * nothing are fine. */
    public bool typed_alone (Shortcuts.Step step) {
        foreach (var m in step.mods)
            if (m != "Shift")
                return false;
        return !Regex.match_simple ("^(F[0-9]+|XF86.*|Print|Pause|Scroll_Lock|Sys_Req|Menu)$", step.key);
    }

    /* The texts of keys as a list. */
    string[] list (GenericArray<string> keys) {
        return Shortcuts.list_of (keys);
    }

    GenericArray<string> copy (GenericArray<string> keys) {
        var c = new GenericArray<string> ();
        foreach (var k in keys)
            c.add (k);
        return c;
    }

    GenericArray<string> of (string[] keys) {
        var c = new GenericArray<string> ();
        foreach (var k in keys)
            c.add (k);
        return c;
    }

    /* A shortcuts page's state: the keys now, the capture under way, the rows drawn. */
    class Page : Object {
        public string app;
        public Window.Window win;
        public Shortcuts.Shortcut[] entries;
        public HashTable<string, GenericArray<string>> defaults = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
        public HashTable<string, GenericArray<string>> vals;
        public Shortcuts.Shortcut? capturing = null;   // the shortcut whose key `capturing_i` is being recorded
        public int capturing_i = 0;
        public Shortcuts.Step[] steps = {};
        public uint timer = 0;
        public uint wait = 0;
        public GenericArray<Gtk.Widget> groups = new GenericArray<Gtk.Widget> ();   // each group of rows,
        public GenericArray<GenericArray<Gtk.Widget>> group_rows = new GenericArray<GenericArray<Gtk.Widget>> ();   // and its rows
        public Ui.Line msg;
        public Gtk.SearchEntry search;
        public Gtk.Box holder;

        public Page (Window.Window win, string app) throws GLib.Error {
            this.app = app;
            this.win = win;
            entries = Shortcuts.CATALOGUE (app);
            foreach (var s in entries)
                defaults[s.name] = of (s.keys);
            vals = Shortcuts.values (Core.lead (), app);
            msg = Ui.message (0);
            search = new Gtk.SearchEntry ();
            search.placeholder_text = "Search shortcuts…";
            search.hexpand = true;
            search.add_css_class ("search");
            holder = Panel.vbox ({});
            holder.map.connect (() => Core.later (() => {   // back on the page: rice.toml may have changed by hand
                if (capturing == null && read_again ())
                    refresh ();
            }));
        }

        /* The keys as rice.toml has them now: a change starts from there. True when some
         * differ from the page's. */
        bool read_again () {
            HashTable<string, GenericArray<string>> now;
            try {
                now = Shortcuts.values (Core.lead (), app);
            } catch (GLib.Error e) {   // it doesn't read: saving says so
                return false;
            }
            var differs = false;
            foreach (var s in entries)
                if (string.joinv ("\n", list (now[s.name])) != string.joinv ("\n", list (vals[s.name])))
                    differs = true;
            vals = now;
            return differs;
        }

        void say (string text, bool bad = false, owned Ui.UndoFunc? undo = null, string? tone = null) {
            msg.say (text, bad, (owned) undo, tone);
        }

        string shown (string keys) {
            return Shortcuts.shown (app, keys);
        }

        /* All the keys as people read them, or "off". */
        string shown_all (GenericArray<string> keys) {
            string[] said = {};
            foreach (var k in keys)
                said += shown (k);
            var text = string.joinv (", ", said);
            return text != "" ? text : "off";
        }

        string title (Shortcuts.Shortcut s) {
            var i = s.desc.index_of ("|");
            return i < 0 ? "" : s.desc.substring (i + 1);
        }

        bool is_changed (Shortcuts.Shortcut s) {
            return !Shortcuts.same_keys (app, list (vals[s.name]), list (defaults[s.name]));
        }

        string problem = "";   // why the last commit () wasn't saved

        /* Write these shortcuts' keys into rice.toml (in place: comments stay) and apply.
         * False, with the reason on the line, when it couldn't be saved: then they have the
         * keys from before again, as rice.toml does. */
        bool commit (string[] names, HashTable<string, GenericArray<string>> before) {
            var entries_now = new Json.Object ();
            foreach (var n in names)
                entries_now.set_member (n, Shortcuts.as_value (list (vals[n])));
            var err = Core.save_keys ("shortcuts." + app, entries_now);
            problem = err;
            if (err != "") {
                foreach (var n in names)
                    vals[n] = copy (before[n]);
                refresh ();
                say (err, true);
                return false;
            }
            foreach (var n in names) {
                var on = SHOWN_ON (n);
                if (app == "desktop" && on != null)
                    win.forget (on);   // drawn again, with the new keys, the next time it's shown
            }
            refresh ();
            return true;
        }

        /* Key i of shortcut s → keys ("" takes it off; i past the end adds one). */
        void put (Shortcuts.Shortcut s, int i, string keys) {
            var now = copy (vals[s.name]);
            if (keys == "") {
                if (i < now.length)
                    now.remove_index (i);
            } else if (i < now.length) {
                now[i] = keys;
            } else {
                now.add (keys);
            }
            vals[s.name] = now;
        }

        /* These shortcuts' keys now, to put back later. */
        HashTable<string, GenericArray<string>> kept (string[] names) {
            var t = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
            foreach (var n in names)
                t[n] = copy (vals[n]);
            return t;
        }

        /* put (), saved, and the line that says it, with Undo. */
        void assign (Shortcuts.Shortcut s, int i, string keys) {
            var before = kept ({s.name});
            put (s, i, keys);
            if (commit ({s.name}, before))
                say ("%s  %s: %s.".printf (DONE, title (s), keys != "" ? shown (keys) : shown_all (vals[s.name])), false,
                     put_back (before, {s.name}, "%s  %s is %s again.".printf (DONE, title (s),
                                                                               shown_all (before[s.name]))));
        }

        /* The Undo of a change of keys: these shortcuts as they were before it. */
        Ui.UndoFunc put_back (HashTable<string, GenericArray<string>> before, string[] names, string text) {
            string[] those = names;   // copies: the closure outlives the arguments
            var said = text;
            return () => {
                var now = kept (those);
                foreach (var n in those)
                    vals[n] = copy (before[n]);
                if (!commit (those, now))
                    throw new IOError.FAILED ("%s", problem);   // the Undo stays, to try again
                return said;
            };
        }

        /* A shortcut at its default keys again. One of them that another shortcut has now is
         * taken from it, as take () does: two with the same key would both run. */
        void back_to_default (Shortcuts.Shortcut s) {
            read_again ();
            var before = kept ({s.name});
            string[] names = {s.name}, from = {};
            vals[s.name] = copy (defaults[s.name]);
            if (s.name != "prefix")
                for (var i = 0; i < defaults[s.name].length; i++) {
                    int oi;
                    var o = owner (defaults[s.name][i], s, i, out oi);
                    if (o == null)   // or one kitty would see in its place
                        o = in_a_row_with (defaults[s.name][i], s, i, out oi);
                    if (o == null || o == s)
                        continue;
                    if (!(o.name in names)) {
                        before[o.name] = copy (vals[o.name]);
                        names += o.name;
                        from += "“%s”".printf (title (o));
                    }
                    vals[o.name].remove_index (oi);
                    i--;   // another may be in its way too
                }
            if (commit (names, before))
                say ("%s  %s is back to %s%s.".printf (DONE, title (s), shown_all (defaults[s.name]),
                                                       from.length > 0 ? ", taken from " + string.joinv (" and ", from) : ""),
                     false, put_back (before, names, "%s  %s is %s again.".printf (DONE, title (s),
                                                                                   shown_all (before[s.name]))));
        }

        /* Where a shortcut's keys work: tmux's key table. */
        string where (Shortcuts.Shortcut s) {
            if (app != "tmux")
                return "";
            string opts, cmd;
            Shortcuts.tmux_split (s.@do, out opts, out cmd);
            return Shortcuts.tmux_table (opts);
        }

        /* The shortcut (and the index of its key) that already has these keys, or null. */
        Shortcuts.Shortcut? owner (string keys, Shortcuts.Shortcut skip, int skip_i, out int at) {
            at = -1;
            foreach (var o in entries) {
                if (o.name == "prefix" || where (o) != where (skip))
                    continue;
                var ks = vals[o.name];
                for (var i = 0; i < ks.length; i++)
                    if ((o != skip || i != skip_i) && Shortcuts.same (app, ks[i], keys)) {
                        at = i;
                        return o;
                    }
            }
            return null;
        }

        /* kitty: the shortcut whose keys in a row begin with these, or whose keys these begin with. */
        Shortcuts.Shortcut? in_a_row_with (string keys, Shortcuts.Shortcut skip, int skip_i, out int at) {
            at = -1;
            if (app != "kitty")
                return null;
            foreach (var o in entries)
                for (var i = 0; i < vals[o.name].length; i++)
                    if ((o != skip || i != skip_i)
                        && (Shortcuts.begins (app, keys, vals[o.name][i]) || Shortcuts.begins (app, vals[o.name][i], keys))) {
                        at = i;
                        return o;
                    }
            return null;
        }

        /* Keys another shortcut has, for s: taken at once (the other one loses them), and
         * Undo gives both their keys back. */
        void take (Shortcuts.Shortcut s, int i, string keys, Shortcuts.Shortcut o, int oi) {
            string[] names = {s.name};
            if (o.name != s.name)
                names += o.name;
            var before = kept (names);
            vals[o.name].remove_index (oi);
            if (o == s && oi < i)
                i -= 1;
            put (s, i, keys);
            if (!commit (names, before))
                return;
            var lost = o == s ? "" : ", taken from “%s”".printf (title (o))
                                     + (vals[o.name].length == 0 ? ", which is off now" : "");
            say ("%s  %s: %s%s.".printf (DONE, title (s), shown (keys), lost), false,
                 put_back (before, names, "%s  “%s” has %s again.".printf (DONE, title (o), shown (keys))));
        }

        void stop_timers () {
            if (timer != 0) {
                GLib.Source.remove (timer);
                timer = 0;
            }
            if (wait != 0) {
                GLib.Source.remove (wait);
                wait = 0;
            }
        }

        public void stop_capture () {
            stop_timers ();
            if (capturing != null) {
                capturing = null;
                recording = null;
                steps = {};
                Core.submap ("reset");
                refresh ();
            }
        }

        bool is_mouse (Shortcuts.Shortcut s) {
            string[] all = list (defaults[s.name]);
            foreach (var k in vals[s.name])
                all += k;
            foreach (var k in all) {
                var parts = k.split (" + ");
                if (parts.length > 0 && parts[parts.length - 1] in Shortcuts.MOUSE)
                    return true;
            }
            return false;
        }

        bool sequence (Shortcuts.Shortcut s) {
            return app == "kitty" || app == "nvim";
        }

        /* The page isn't shown any more: its capture ends, or keys pressed elsewhere in
         * Settings would become the shortcut's. */
        public void leave () {
            if (capturing != null) {
                stop_capture ();
                say ("");
            }
        }

        void start_capture (Shortcuts.Shortcut s, int i) {
            stop_capture ();
            if (recording != null)
                recording.leave ();   // another Shortcuts page's, still fading out
            recording = this;
            capturing = s;
            capturing_i = i;
            steps = {};
            win.key_hook = on_key;
            Core.submap ("rice-capture");
            if (is_mouse (s))
                say ("Hold the modifier keys and click (or scroll) on this page. Esc cancels.", false, null, "muted");
            else if (app == "nvim")
                say ("Press the new keys, one after another if you like (\\ then n). A key Neovim uses does this "
                     + "instead. Esc cancels, Backspace turns it off.", false, null, "muted");
            else if (sequence (s))
                say ("Press the new keys, one after another if you like. Esc cancels, Backspace turns it off.",
                     false, null, "muted");
            else if (s.name == "prefix")
                say ("Press the new key. Esc cancels.", false, null, "muted");
            else
                say ("Press the new key. Esc cancels, Backspace turns it off.", false, null, "muted");
            refresh ();
            timer = Timeout.add (CAPTURE_WAIT, () => {
                if (capturing == s && steps.length > 0)
                    return GLib.Source.CONTINUE;   // keys in a row: saved a moment after the last (wait)
                timer = 0;
                if (capturing == s) {
                    stop_capture ();
                    say ("Stopped waiting for keys. Click the shortcut to try again.", false, null, "muted");
                }
                return GLib.Source.REMOVE;
            });
        }

        /* The captured keys, saved; keys another shortcut has are taken from it (take). */
        void finish (string typed) {
            var s = capturing;
            var i = capturing_i;
            stop_capture ();
            read_again ();
            var keys = "";
            if (typed != "") {
                try {
                    keys = Shortcuts.written (Shortcuts.steps_of (app, typed));
                    Shortcuts.converter (app) (keys);   // rice apply leaves out what the app can't take
                    if (app == "desktop" && !is_mouse (s) && typed_alone (Shortcuts.steps_of (app, typed)[0])) {
                        say ("%s has a job in every app. Click the shortcut, then press it with Super, Ctrl or Alt.".printf (
                                 shown (keys)), true);
                        return;
                    }
                } catch (Shortcuts.ValueError e) {
                    say ("%s. Click the shortcut, then press other keys.".printf (e.message), true);
                    return;
                }
            }
            if (s.name != "prefix" && keys != "") {
                int oi;
                var other = owner (keys, s, i, out oi);
                if (other != null) {
                    take (s, i, keys, other, oi);
                    return;
                }
                other = in_a_row_with (keys, s, i, out oi);
                if (other != null) {
                    say ("%s and the keys of “%s” begin the same, so kitty would see only one. ".printf (shown (keys), title (other))
                         + "Click the shortcut, then press other keys.", true);
                    return;
                }
            }
            assign (s, i, keys);
        }

        /* Keys in a row: saved SEQUENCE_WAIT after the last one. */
        void wait_more () {
            if (wait != 0)
                GLib.Source.remove (wait);
            wait = Timeout.add (SEQUENCE_WAIT, () => {
                wait = 0;
                if (capturing != null && steps.length > 0)
                    finish (Shortcuts.written (steps));
                return GLib.Source.REMOVE;
            });
        }

        /* Every key press reaches this first (Window.key_hook); true: it was for the capture. */
        public bool on_key (uint kv, uint code, Gdk.ModifierType state) {
            if (capturing == null)
                return false;
            var s = capturing;
            var name = Gdk.keyval_name (kv) ?? "";
            if (name in MODIFIER_KEYS)
                return true;
            var plain = (state & (Gdk.ModifierType.SUPER_MASK | Gdk.ModifierType.CONTROL_MASK
                                  | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SHIFT_MASK)) == 0;
            if (plain && name == "Escape") {
                stop_capture ();
                say ("");
                return true;
            }
            if (plain && name == "BackSpace") {
                if (steps.length > 0) {
                    steps.resize (steps.length - 1);
                    refresh ();
                    wait_more ();
                } else if (s.name == "prefix") {
                    stop_capture ();
                    say ("tmux needs a prefix key, so it keeps the one it has.", false, null, "muted");
                } else {
                    finish ("");
                }
                return true;
            }
            if (is_mouse (s))
                return true;   // a drag or scroll shortcut takes the mouse (on_click, on_scroll)
            if (sequence (s) && plain && (name == "Return" || name == "KP_Enter") && steps.length > 0) {
                finish (Shortcuts.written (steps));
                return true;
            }
            steps += key_step (app, win, kv, code, state);
            if (!sequence (s)) {
                finish (Shortcuts.written (steps));
                return true;
            }
            refresh ();
            wait_more ();
            return true;
        }

        public void on_click (Gtk.GestureClick gesture, int n, double x, double y) {
            if (capturing == null || !is_mouse (capturing))
                return;
            var mods = mods_of (gesture.get_current_event_state ());
            string? button_name = null;
            switch (gesture.get_current_button ()) {
            case 1:
                button_name = "LeftButton";
                break;
            case 2:
                button_name = "MiddleButton";
                break;
            case 3:
                button_name = "RightButton";
                break;
            }
            if (mods.length > 0 && button_name != null) {
                gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                steps = {new Shortcuts.Step (mods, button_name)};
                finish (Shortcuts.written (steps));
            }
        }

        public bool on_scroll (Gtk.EventControllerScroll ctl, double dx, double dy) {
            if (capturing == null || !is_mouse (capturing) || capturing.@do == "drag" || dy == 0)
                return false;
            var mods = mods_of (ctl.get_current_event_state ());
            if (mods.length == 0)
                return false;
            steps = {new Shortcuts.Step (mods, dy > 0 ? "ScrollDown" : "ScrollUp")};
            finish (Shortcuts.written (steps));
            return true;
        }

        Gtk.Button key_pill (Shortcuts.Shortcut s, int i, string keys) {
            if (capturing == s && capturing_i == i) {
                var so_far = steps.length > 0 ? Shortcuts.written (steps) : "";
                return Panel.pill (so_far != "" ? "%s …".printf (shown (so_far)) : "Press keys…", () => stop_capture (),
                                   true);
            }
            return Panel.pill (shown (keys), () => start_capture (s, i));
        }

        Gtk.Widget shortcut_row (Shortcuts.Shortcut s) {
            var keys = vals[s.name];
            var changed = is_changed (s);
            Gtk.Widget?[] widgets = {};
            if (changed)
                widgets += Panel.button (RESTORE, () => back_to_default (s), {},
                                         "Back to %s".printf (shown_all (defaults[s.name])));
            if (keys.length == 0) {
                widgets += key_pill (s, 0, "");
            } else {
                for (var i = 0; i < keys.length; i++)
                    widgets += key_pill (s, i, keys[i]);
            }
            string? sub = changed ? "Was %s".printf (shown_all (defaults[s.name])) : null;
            if (app == "nvim")
                sub = ":" + s.@do;   // the command, as the cheatsheet names it (none has a key of its own)
            var r = Ui.row (title (s), sub, widgets);
            string[] shown_keys = {};
            foreach (var k in keys)
                shown_keys += shown (k);
            r.set_data<string> ("search-text", Common.lower ("%s %s %s %s %s".printf (
                s.desc, s.name, app == "nvim" ? ":" + s.@do : "", string.joinv (" ", shown_keys),
                string.joinv (" ", list (keys)))));
            return r;
        }

        public void filter_rows () {
            var q = Common.lower (search.get_text ().strip ());
            for (var g = 0; g < groups.length; g++) {
                var any = false;
                foreach (var r in group_rows[g]) {
                    r.visible = q == "" || q in r.get_data<string> ("search-text");
                    if (r.visible)
                        any = true;
                }
                groups[g].visible = any;
            }
        }

        public void refresh () {
            Ui.clear (holder);
            groups = new GenericArray<Gtk.Widget> ();
            group_rows = new GenericArray<GenericArray<Gtk.Widget>> ();
            foreach (var cat in Shortcuts.grouped (entries)) {
                var rows = new GenericArray<Gtk.Widget> ();
                Gtk.Widget?[] made = {};
                foreach (var s in cat.entries) {
                    var r = shortcut_row (s);
                    rows.add (r);
                    made += r;
                }
                var g = Ui.group (cat.name, made);
                groups.add (g);
                group_rows.add (rows);
                holder.append (g);
            }
            filter_rows ();
        }

        public void reset_all () {
            read_again ();
            string[] names = {};
            foreach (var s in entries)
                if (is_changed (s))
                    names += s.name;
            var before = kept (names);
            foreach (var n in names)
                vals[n] = copy (defaults[n]);
            if (names.length == 0)
                say ("%s  Every shortcut is at its default already.".printf (DONE));
            else if (commit (names, before))
                say ("%s  Every shortcut is back to its default.".printf (DONE), false,
                     put_back (before, names, "%s  Your shortcuts are back.".printf (DONE)));
        }
    }

    public Gtk.Widget shortcuts_page (Window.Window win, string app) throws GLib.Error {
        var st = new Page (win, app);
        st.search.search_changed.connect (() => st.filter_rows ());
        st.refresh ();
        var reset = Panel.pill ("Reset all", () => st.reset_all ());
        reset.valign = Gtk.Align.START;   // control high, level with the search field (its margin stays below)
        var content = Ui.page (Shortcuts.TITLES ()[app], SUBTITLES (app),
                               {Panel.hbox ({st.search, reset}, Kit.S ()), st.msg, st.holder});
        var click = new Gtk.GestureClick ();
        click.button = 0;
        click.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        click.pressed.connect ((n, x, y) => st.on_click (click, n, x, y));
        content.add_controller (click);
        var scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
        scroll.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        scroll.scroll.connect ((dx, dy) => st.on_scroll (scroll, dx, dy));
        content.add_controller (scroll);
        content.unmap.connect (() => st.leave ());
        content.set_data<Page> ("shortcuts-page", st);   // the page's state lives as long as the page
        return content;
    }

    public Gtk.Widget desktop_page (Window.Window win) throws GLib.Error {
        return shortcuts_page (win, "desktop");
    }

    public Gtk.Widget kitty_page (Window.Window win) throws GLib.Error {
        return shortcuts_page (win, "kitty");
    }

    public Gtk.Widget tmux_page (Window.Window win) throws GLib.Error {
        return shortcuts_page (win, "tmux");
    }

    public Gtk.Widget nvim_page (Window.Window win) throws GLib.Error {
        return shortcuts_page (win, "nvim");
    }
}
