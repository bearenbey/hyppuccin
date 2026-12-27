/* Bar: the bar's size, clock (and the clock drawer's second clock) and which items show
 * (rice.toml [bar]). */
namespace PageBar {
    // the time zones named after a city (Asia/Tokyo), not the old aliases (Japan, Etc/GMT-9)
    public const string[] REGIONS = {"Africa", "America", "Antarctica", "Arctic", "Asia", "Atlantic", "Australia",
                                     "Europe", "Indian", "Pacific"};

    // (rice.toml name, icon, title), status icons in bar order
    public const string[,] BAR_ITEMS = {
        {"health", "\xf3\xb0\x97\xb6", "System health"}, {"upd", "\xf3\xb0\x9a\xb0", "Updates"},
        {"idle", "\xf3\xb0\x92\xb3", "Keep awake"}, {"night", "\xf3\xb0\x96\x94", "Night light"},
        {"bright", "\xf3\xb0\x83\x9f", "Brightness"}, {"audio", "\xf3\xb0\x95\xbe", "Volume"},
        {"net", "\xf3\xb0\x96\xa9", "Network"}, {"bt", "\xf3\xb0\x82\xaf", "Bluetooth"},
        {"bat", "\xf3\xb0\x81\xb9", "Battery"}, {"notif", "\xf3\xb0\x82\x9a", "Notifications"},
        {"vault", "\xf3\xb0\xa9\xaa", "Vault"}
    };
    public const string[,] OTHER_ITEMS = {
        {"app", "\xf3\xb0\xa3\x86", "App name"},
        {"media", "\xf3\xb0\x9d\x9a", "Now playing"}, {"weather", "\xf3\xb0\x96\x90", "Weather"},
        {"tray", "\xf3\xb0\xae\xac", "Tray (app icons)"}
    };
    public const string[,] MODES = {{"show", "Show"}, {"collapsed", "Behind ‹"}, {"hidden", "Hide"}};

    public string[] STATUS () {
        string[] names = {};
        for (var i = 0; i < BAR_ITEMS.length[0]; i++)
            names += BAR_ITEMS[i, 0];
        return names;
    }

    // where the system keeps its time zones
    const string[] TZPATH = {"/usr/share/zoneinfo", "/usr/lib/zoneinfo", "/usr/share/lib/zoneinfo", "/etc/zoneinfo"};

    void zones_in (string root, string rel, GenericSet<string> found) {
        Dir dir;
        try {
            dir = Dir.open (Path.build_filename (root, rel));
        } catch (FileError e) {
            return;
        }
        string? n;
        while ((n = dir.read_name ()) != null) {
            var key = rel + "/" + n;
            var path = Path.build_filename (root, key);
            if (FileUtils.test (path, FileTest.IS_DIR)) {
                zones_in (root, key, found);
            } else {
                var f = FileStream.open (path, "rb");
                uint8 magic[4];
                if (f != null && f.read (magic) == 4 && magic[0] == 'T' && magic[1] == 'Z' && magic[2] == 'i' && magic[3] == 'f')
                    found.add (key);
            }
        }
    }

    /* [(zone, as shown)] A to Z by city: ("Asia/Tokyo", "Tokyo (Asia)"). */
    public string[,] time_zones () {
        var found = new GenericSet<string> (str_hash, str_equal);
        foreach (var root in TZPATH)
            foreach (var region in REGIONS)
                zones_in (root, region, found);
        var shown = new GenericArray<string> ();
        var zone_of = new HashTable<string, string> (str_hash, str_equal);
        foreach (var z in found.get_values ()) {
            var at = z.last_index_of ("/");
            var name = "%s (%s)".printf (Common.city_of (z), z.substring (0, at).replace ("_", " "));
            shown.add (name + "\n" + z);   // the zone breaks a tie, so the order is always the same
            zone_of[name + "\n" + z] = z;
        }
        shown.sort ((a, b) => strcmp (a, b));
        var out_ = new string[shown.length, 2];
        for (var i = 0; i < shown.length; i++) {
            out_[i, 0] = zone_of[shown[i]];
            out_[i, 1] = shown[i].split ("\n")[0];
        }
        return out_;
    }

    /* The clock drawer's second clock: a time zone (searchable; "None" for none) and the
     * name it's shown with. */
    public Gtk.Widget[] second_clock (Json.Object b) {
        var zone = Core.text (b, "second_clock");
        var name = new Gtk.Entry ();
        name.text = Core.text (b, "second_clock_name");
        name.placeholder_text = zone != "" ? Common.city_of (zone) : "";
        name.width_chars = 14;
        name.sensitive = zone != "";
        name.activate.connect (() => Core.save ("bar", "second_clock_name", Core.str_value (name.get_text ().strip ())));
        var zones = time_zones ();
        string[] opts = {""}, names = {"None"};
        var listed = zone == "";
        for (var i = 0; i < zones.length[0]; i++)
            listed = listed || zones[i, 0] == zone;
        if (!listed) {   // typed by hand (UTC, Japan): it's what rice.toml has, so it's here too
            opts += zone;
            names += zone;
        }
        for (var i = 0; i < zones.length[0]; i++) {
            opts += zones[i, 0];
            names += zones[i, 1];
        }
        var dd = Ui.dropdown (opts, zone, (z) => {
            Core.save ("bar", "second_clock", Core.str_value (z));
            name.sensitive = z != "";
            name.placeholder_text = z != "" ? Common.city_of (z) : "";
        }, names, true, 16);
        dd.search_match_mode = Gtk.StringFilterMatchMode.SUBSTRING;   // "okyo" finds Tokyo
        return {Ui.row ("Second clock", "Under your time in the clock drawer", {dd}),
                Ui.row ("Its name", "Press Enter to save. Left empty, it takes the city's name", {name})};
    }

    /* The page's state: which icons are hidden, which behind ‹, and the controls showing it. */
    class Icons : Object {
        public GenericArray<string> hidden = new GenericArray<string> ();
        public GenericArray<string> collapsed = new GenericArray<string> ();
        string[] saved_hidden = {};      // both as rice.toml had them when it was last read or saved
        string[] saved_collapsed = {};
        public bool syncing = false;   // the spin button is being set to match, which isn't a change of its own
        public HashTable<string, HashTable<string, Gtk.Button>> segs =
            new HashTable<string, HashTable<string, Gtk.Button>> (str_hash, str_equal);
        public Gtk.Label summary;
        public Ui.Line line;   // what Visible icons and Show all did, with Undo
        bool stepping = false;       // the spin button's steps in a row share one Undo…
        string[] stepped_from = {};  // …to what was behind ‹ before the first
        public Gtk.SpinButton n_spin;
        public Gtk.Button all_btn;

        public bool has (GenericArray<string> list, string name) {
            foreach (var n in list)
                if (n == name)
                    return true;
            return false;
        }

        public void drop (GenericArray<string> list, string name) {
            for (var i = 0; i < list.length; i++) {
                if (list[i] == name) {
                    list.remove_index (i);
                    return;
                }
            }
        }

        /* Both lists as rice.toml has them now: a change starts from there, so what was
         * edited by hand while the page is open stays. */
        public void read () throws GLib.Error {
            var b = Core.table (Core.lead (), "bar");
            hidden = once (Core.texts (b, "hidden"));
            collapsed = once (Core.texts (b, "collapsed"));
            saved_hidden = hidden.data;
            saved_collapsed = collapsed.data;
        }

        void read_again () {
            try {
                read ();
            } catch (GLib.Error e) {   // it doesn't read: saving says so
            }
        }

        GenericArray<string> once (string[] names) {
            var list = new GenericArray<string> ();
            foreach (var n in names)
                if (!has (list, n))
                    list.add (n);
            return list;
        }

        bool same (string[] a, GenericArray<string> b) {
            if (a.length != b.length)
                return false;
            foreach (var x in a)
                if (!has (b, x))
                    return false;
            return true;
        }

        public string mode (string name) {
            return has (hidden, name) ? "hidden" : has (collapsed, name) ? "collapsed" : "show";
        }

        /* False when it wasn't saved: the sidebar says why, and the page shows what rice.toml has. */
        public bool write () {
            string[] order = STATUS ();
            for (var i = 0; i < OTHER_ITEMS.length[0]; i++)
                order += OTHER_ITEMS[i, 0];
            string[] h = {}, c = {};
            foreach (var n in order)
                if (has (hidden, n))
                    h += n;
            foreach (var n in STATUS ())
                if (has (collapsed, n))
                    c += n;
            var saved = Core.save ("bar", "hidden", Core.list_value (h)) && Core.save ("bar", "collapsed", Core.list_value (c));
            if (saved) {
                saved_hidden = hidden.data;
                saved_collapsed = collapsed.data;
            } else {
                hidden = once (saved_hidden);
                collapsed = once (saved_collapsed);
                read_again ();   // as it is now, when it reads
            }
            refresh ();
            return saved;
        }

        public void set_mode (string name, string m) {
            line.say ("");
            stepping = false;
            read_again ();
            drop (hidden, name);
            drop (collapsed, name);
            if (m == "hidden")
                hidden.add (name);
            else if (m == "collapsed")
                collapsed.add (name);
            write ();
        }

        /* Keep the first n shown icons in view, the rest behind ‹ (hidden ones stay hidden). */
        public void only_first (int n) {
            if (syncing)
                return;
            read_again ();
            if (!stepping) {
                stepping = true;
                stepped_from = {};
                foreach (var x in collapsed)
                    stepped_from += x;
            }
            var shown = new GenericArray<string> ();
            foreach (var x in STATUS ())
                if (!has (hidden, x))
                    shown.add (x);
            collapsed = new GenericArray<string> ();
            for (var i = int.max (n, 0); i < shown.length; i++)
                collapsed.add (shown[i]);
            if (!write ()) {
                stepping = false;
                line.say ("");
                return;
            }
            string[] before = stepped_from;
            if (same (before, collapsed)) {   // back where it was
                stepping = false;
                line.say ("");
                return;
            }
            line.say ("\xf3\xb0\x84\xac" + "  " + (collapsed.length == 0 ? "Nothing is behind ‹ now."   // U+F012C
                                                : "%s in view, the rest behind ‹.".printf (Core.plural (n, "icon"))),
                      false, () => put_back (before));
        }

        public void show_all () {
            stepping = false;
            read_again ();
            string[] before = {};
            foreach (var n in collapsed)
                before += n;
            collapsed = new GenericArray<string> ();
            if (!write ()) {
                line.say ("");
                return;
            }
            line.say ("\xf3\xb0\x84\xac" + "  Nothing is behind ‹ now.", false, () => put_back (before));   // U+F012C
        }

        /* The Undo of both: those icons behind ‹ again. */
        public string? put_back (string[] before) throws IOError {
            stepping = false;
            read_again ();
            collapsed = new GenericArray<string> ();
            foreach (var n in before)
                collapsed.add (n);
            if (!write ())
                throw new IOError.FAILED ("rice.toml couldn't be saved");
            return "\xf3\xb0\x84\xac" + (before.length == 0 ? "  Nothing is behind ‹ again."
                                         : "  %s behind ‹ again.".printf (Core.plural (before.length, "icon")));
        }

        public void refresh () {
            segs.foreach ((name, btns) => {
                btns.foreach ((m, btn) => {
                    if (mode (name) == m)
                        btn.add_css_class ("on");
                    else
                        btn.remove_css_class ("on");
                });
            });
            int vis = 0, more = 0, unhidden = 0;
            foreach (var n in STATUS ()) {
                var m = mode (n);
                if (m == "show")
                    vis++;
                else if (m == "collapsed")
                    more++;
                if (!has (hidden, n))
                    unhidden++;
            }
            summary.set_label ("%d always visible".printf (vis) + (more > 0 ? ", %d behind ‹".printf (more)
                                                                            : ", nothing behind ‹"));
            syncing = true;   // the spin button shows how many are in view now
            n_spin.set_range (0, unhidden);
            n_spin.set_value (vis);
            syncing = false;
            all_btn.sensitive = more > 0;
        }

        public Gtk.Box segmented (string name) {
            var btns = new HashTable<string, Gtk.Button> (str_hash, str_equal);
            var box = Panel.hbox ({}, 0);
            box.add_css_class ("linked");
            for (var i = 0; i < MODES.length[0]; i++) {
                var m = MODES[i, 0];
                btns[m] = Panel.pill (MODES[i, 1], () => set_mode (name, m));
                box.append (btns[m]);
            }
            segs[name] = btns;
            return box;
        }

        public void show_other (string name, bool on) {
            line.say ("");
            stepping = false;
            read_again ();
            if (on && has (hidden, name))
                drop (hidden, name);
            else if (!on && !has (hidden, name))
                hidden.add (name);
            write ();
        }
    }

    public Gtk.Widget bar_page (Window.Window win) throws GLib.Error {
        var L = Core.lead ();
        var b = Core.table (L, "bar");
        var st = new Icons ();
        st.read ();
        st.summary = Panel.label ("", {"rsub"});
        st.summary.wrap = true;
        st.line = Ui.message ();

        Gtk.Widget?[] status_rows = {};
        for (var i = 0; i < BAR_ITEMS.length[0]; i++)
            status_rows += Ui.row (BAR_ITEMS[i, 2], null, {st.segmented (BAR_ITEMS[i, 0])}, BAR_ITEMS[i, 1]);
        st.n_spin = new Gtk.SpinButton.with_range (0, STATUS ().length, 1);   // the first n in view, at once
        st.n_spin.value_changed.connect (() => st.only_first ((int) st.n_spin.get_value ()));
        st.all_btn = Panel.pill ("Show all", () => st.show_all ());
        var quick = Ui.row ("Visible icons", null, {st.n_spin, st.all_btn});
        var text = (Gtk.Box) quick.get_first_child ();   // under the row's title
        text.append (st.summary);
        text.append (st.line);

        Gtk.Widget?[] others = {};
        for (var i = 0; i < OTHER_ITEMS.length[0]; i++) {
            var name = OTHER_ITEMS[i, 0];
            others += Ui.row (OTHER_ITEMS[i, 2], null, {Panel.@switch (!st.has (st.hidden, name),
                                                                       (on) => st.show_other (name, on))},
                              OTHER_ITEMS[i, 1]);
        }
        st.refresh ();
        Gtk.Widget?[] clock = {
            Ui.row ("24-hour clock", "Off: 03:05 PM", {Ui.toggle ("bar", "clock_24h", Core.flag (b, "clock_24h"))}),
            Ui.row ("Show seconds", null, {Ui.toggle ("bar", "clock_seconds", Core.flag (b, "clock_seconds"))})
        };
        foreach (var r in second_clock (b))
            clock += r;
        Gtk.Widget?[] icons = {quick};
        foreach (var r in status_rows)
            icons += r;
        var hint = Panel.label ("“Behind ‹” icons wait behind a ‹ button in the bar. Click it to slide them out, "
                                + "and again to hide them.", {"hint"});
        hint.wrap = true;
        return Ui.page ("Bar", "The bar at the top of the screen (rice.toml [bar]).", {
            Ui.group ("Size", {
                Ui.row ("Height", "px", {Ui.spin ("bar", "height", Core.get (b, "height"), 22, 48)})
            }),
            Ui.group ("Clock", clock),
            Ui.group ("Status icons", icons),
            hint,
            Ui.group ("Other items", others)
        });
    }
}
