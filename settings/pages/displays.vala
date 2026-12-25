/* Displays: what's connected, the main display, each screen's mode /
 * scale / VRR / colour profile with keep-or-revert (picks saved by desktop/monitors.vala),
 * brightness; and Night light, the other screen page of the Displays tab.
 *
 * The live view's data (displays_get) is JSON: "mons" are Monitors.outputs () as objects
 * (name, desc, key, kind, disabled, mode, res [w, h], hz, modes, scale, vrr, profile, rule,
 * focused, and turn: see Confirm.settled), "saved" Monitors.saved () as {screen: {mode, scale, vrr, profile}} in the
 * file's order, "profiles" Profiles.list () as {id, name}. */
namespace PageDisplays {
    public const int REVERT_S = 15;   // an unconfirmed monitor change undoes itself after this
    const double SETTLE_S = 0.5;      // until then, Hyprland can still tell of a screen as it was before a change
    public const string LAPTOP = "Laptop screen";   // Monitors.kind () of the built-in panel
    public const string SCREEN_ICON = "\xf3\xb0\x8d\xb9";   // U+F0379
    public const string LAPTOP_ICON = "\xf3\xb0\x8c\xa2";   // U+F0322
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C

    /* A screen's mode, scale, VRR and colour profile. */
    public class Picks : Object {
        public string mode;
        public double scale;
        public bool vrr;
        public string profile;

        public Picks (string mode, double scale, bool vrr, string profile) {
            this.mode = mode;
            this.scale = scale;
            this.vrr = vrr;
            this.profile = profile;
        }

        public bool equal (Picks o) {
            return mode == o.mode && scale == o.scale && vrr == o.vrr && profile == o.profile;
        }
    }

    /* What a change here last put a screen on, and which change that was (Confirm.turn). */
    public class Put : Object {
        public Picks picks;
        public int turn;

        public Put (Picks picks, int turn) {
            this.picks = picks;
            this.turn = turn;
        }
    }

    /* The change waiting for Keep: which monitor, its settings before and now, the countdown.
     * The live view's thread reads some of it (look ()), so begin (), end () and fail ()
     * change those under the lock. */
    public class Confirm : Object {
        public string? name = null;
        public string? key = null;
        public string rule = "";   // what a live change goes under: Monitors.rule ()
        public Picks? old = null;
        public new Picks? @new = null;   // new: Object has a new () of its own
        public double until = 0;
        public Gtk.Label? label = null;
        public uint timer = 0;
        public string error = "";
        public bool seen = false;   // its bar was brought into view
        public HashTable<string, Put> puts = new HashTable<string, Put> (str_hash, str_equal);   // by the screen's name
        int turn = 0;       // goes up with every change to a screen
        int settled = 0;    // the last one Hyprland surely tells of: a view's data read before a
                            // screen's own Put has its old settings, not what it's on now
        double put_at = 0;
        Mutex guard = Mutex ();

        void put (string screen, Picks picks) {
            var now = monotonic ();
            if (now - put_at >= SETTLE_S)
                settled = turn;
            put_at = now;
            puts[screen] = new Put (picks, ++turn);
        }

        /* A change was made: it waits for Keep. */
        public void begin (string name, string key, string rule, Picks old, Picks @new) {
            guard.lock ();
            this.key = key;
            this.rule = rule;
            this.old = old;
            this.@new = @new;
            this.name = name;
            seen = false;
            put (name, @new);
            error = "";
            guard.unlock ();
        }

        /* Nothing waits any more: it was kept, or the screen is back on its old settings. */
        public void end (bool back) {
            guard.lock ();
            if (back)
                put (name, old);
            name = null;
            guard.unlock ();
        }

        public void fail (string text) {
            guard.lock ();
            error = text;
            guard.unlock ();
        }

        /* For the live view's thread: the screen that waits and the profile it's trying, the
         * error, and the turn of what Hyprland tells from now on. */
        public void look (out string? name, out string profile, out string error, out int turn) {
            guard.lock ();
            name = this.name;
            profile = this.name != null ? this.@new.profile : "";
            error = this.error;
            turn = monotonic () - put_at < SETTLE_S ? settled : this.turn;
            guard.unlock ();
        }
    }

    /* A forgotten display's Undo line, in its place under Remembered displays (at: where):
     * made with the page, it outlives the live view's redraws. */
    public class Forgot : Object {
        public Gtk.Widget? row = null;
        public Ui.Line? line = null;
        public int at = -1;   // -1: none (None)
    }

    Confirm? confirm_ = null;
    Forgot? forgot_ = null;
    Ui.Line? detected = null;   // Detect displays' status line, under Connected: made with the page, like forgot's
    unowned Window.Window? window = null;   // the page's: the file dialog opens on it

    public Confirm confirm () {
        if (confirm_ == null)
            confirm_ = new Confirm ();
        return confirm_;
    }

    public Forgot forgot () {
        if (forgot_ == null)
            forgot_ = new Forgot ();
        return forgot_;
    }

    double monotonic () {
        return get_monotonic_time () / 1e6;
    }

    /* A number without the zeros it doesn't need: 1.25, 60. */
    string g (double x) {
        return Monitors.fmt_scale (x);
    }

    public void change_monitor (Json.Node mon, string? mode = null, double? scale = null, bool? vrr = null,
                                string? profile = null) {
        var c = confirm ();
        var name = Drawers.text (mon, "name");
        if (c.name != null && c.name != name)
            revert ();   // only Keep keeps a change: another screen's may have left it black
        var old = new Picks (Drawers.text (mon, "mode"), Drawers.number (mon, "scale"), Drawers.flag (mon, "vrr"),
                             Drawers.text (mon, "profile"));
        var last = c.puts[name];
        if (last != null && Drawers.number (mon, "turn") < last.turn)
            old = last.picks;   // mon is from before it (a file dialog was open, or Revert was just pressed)
        var @base = old;
        if (c.name == name) {
            old = c.old;   // stacked changes revert to before the first
            @base = c.@new;
        }
        var @new = new Picks (mode != null && mode != "" ? mode : @base.mode, scale == null ? @base.scale : (double) scale,
                              vrr == null ? @base.vrr : (bool) vrr, profile ?? @base.profile);
        if (@new.equal (@base))
            return;
        var rule = Drawers.text (mon, "rule");
        var err = Monitors.apply (rule, @new.mode, @new.scale, @new.vrr, @new.profile, @base.profile);
        if (err != null) {
            c.fail (err);
        } else {
            c.begin (name, Drawers.text (mon, "key"), rule, old, @new);
            c.until = monotonic () + REVERT_S;
            if (c.timer == 0)
                c.timer = Timeout.add (250, countdown);
        }
        Core.live_refresh (false, 600);
    }

    bool countdown () {
        var c = confirm ();
        if (c.name == null) {
            c.timer = 0;
            return GLib.Source.REMOVE;
        }
        var left = c.until - monotonic ();
        if (left <= 0) {
            c.timer = 0;
            revert ();
            return GLib.Source.REMOVE;
        }
        say_left (c);
        return GLib.Source.CONTINUE;
    }

    void say_left (Confirm c) {
        if (c.label != null)
            c.label.set_label ("Keep these display settings? Reverting in %d s".printf (
                                   (int) double.max (c.until - monotonic (), 0) + 1));
    }

    /* Whether the saved settings have p for the screen (Monitors.save () only warns). */
    bool is_saved (string key, Picks p) {
        var s = Monitors.lookup (Monitors.saved (), key);
        return s != null && s.mode == p.mode && s.scale == g (p.scale) && s.vrr == p.vrr && s.profile == p.profile;
    }

    public void keep () {
        var c = confirm ();
        if (c.name != null) {
            Monitors.save (c.key, c.@new.mode, c.@new.scale, c.@new.vrr, c.@new.profile);
            if (!is_saved (c.key, c.@new)) {   // it still waits, and goes back by itself
                c.fail ("Not saved: %s can't be written. Make room or fix its permissions, then press Keep again.".printf (
                            Common.home_path (Monitors.STATE ())));
                Core.live_refresh (true);
                return;
            }
            // hyprland.lua has the old settings until it's read again: the laptop panel would go
            // back to them when a screen is plugged in or out, and another monitor in this port get these
            Monitors.reload ();
            c.fail ("");
            c.end (false);
            Core.live_refresh (true);
        }
    }

    public void revert () {
        var c = confirm ();
        if (c.name != null) {
            if (Monitors.apply (c.rule, c.old.mode, c.old.scale, c.old.vrr, c.old.profile, c.@new.profile) != null)
                Monitors.reload ();   // the saved settings, then: never left on the ones being tried
            c.fail ("");   // a Keep that couldn't be saved: there's nothing to keep any more
            c.end (true);
            Core.live_refresh (false, 600);
        }
    }

    /* Add an ICC file to your profiles and give it to a screen. from: null when the file
     * chosen has no path (it's on a phone or a server). */
    public void add_profile (Json.Node mon, string? from) {
        confirm ().fail ("");
        try {
            if (from == null)
                throw new IOError.FAILED ("That file isn't on this computer. Copy it here, then choose it again.");
            change_monitor (mon, null, null, null, Profiles.add (from));
        } catch (GLib.Error e) {
            confirm ().fail (e.message);
        }
        Core.live_refresh (true);
    }

    void choose_profile (Json.Node mon) {
        var icc = new Gtk.FileFilter ();
        icc.name = "Colour profiles";
        icc.add_suffix ("icc");
        icc.add_suffix ("icm");
        var filters = new ListStore (typeof (Gtk.FileFilter));
        filters.append (icc);
        var dialog = new Gtk.FileDialog ();
        dialog.title = "Choose a colour profile";
        dialog.filters = filters;
        var downloads = Environment.get_user_special_dir (UserDirectory.DOWNLOAD);
        if (downloads != null && FileUtils.test (downloads, FileTest.IS_DIR))
            dialog.initial_folder = File.new_for_path (downloads);
        dialog.open.begin (window, null, (o, res) => {
            string? path;
            try {
                path = dialog.open.end (res).get_path ();
            } catch (GLib.Error e) {   // cancelled
                return;
            }
            add_profile (mon, path);
        });
    }

    /* An output as the live view's data has it. */
    public Json.Node mon_node (Monitors.Output o) {
        var m = new Json.Object ();
        m.set_string_member ("name", o.name);
        m.set_string_member ("desc", o.desc);
        m.set_string_member ("key", o.key);
        m.set_string_member ("kind", o.kind);
        m.set_boolean_member ("disabled", o.disabled);
        m.set_string_member ("mode", o.mode);
        var res = new Json.Array ();
        res.add_int_element (o.res[0]);
        res.add_int_element (o.res[1]);
        m.set_array_member ("res", res);
        m.set_double_member ("hz", o.hz);
        m.set_member ("modes", Drawers.strings (o.modes));
        m.set_double_member ("scale", o.scale);
        m.set_boolean_member ("vrr", o.vrr);
        m.set_string_member ("profile", o.profile);
        m.set_string_member ("rule", o.rule);
        m.set_boolean_member ("focused", o.focused);
        return Drawers.node_of (m);
    }

    /* Monitors.saved () as {screen: {mode, scale, vrr, profile}}, in the file's order. */
    public Json.Object saved_object () {
        var s = new Json.Object ();
        var all = Monitors.saved ();   // kept: a temporary's .data would go before the loop
        foreach (var v in all.data) {
            var o = new Json.Object ();
            o.set_string_member ("mode", v.mode);
            o.set_string_member ("scale", v.scale);
            o.set_boolean_member ("vrr", v.vrr);
            o.set_string_member ("profile", v.profile);
            s.set_object_member (v.screen, o);
        }
        return s;
    }

    public Json.Node? displays_get () throws GLib.Error {
        string? waits;
        string trying, error;
        int turn;
        confirm ().look (out waits, out trying, out error, out turn);   // before Hyprland is asked
        var mons = new Json.Array ();
        var outputs = Monitors.outputs ();   // kept: a temporary's .data would go before the loop
        foreach (var o in outputs.data) {
            if (waits == o.name)             // Hyprland doesn't say, and it isn't saved yet
                o.profile = trying;
            var m = mon_node (o);
            m.get_object ().set_int_member ("turn", turn);
            mons.add_element (m);
        }
        var profiles = new Json.Array ();
        var list = Profiles.list ();
        foreach (var p in list.data) {
            var o = new Json.Object ();
            o.set_string_member ("id", p.id);
            o.set_string_member ("name", p.name);
            profiles.add_object_element (o);
        }
        var d = new Json.Object ();
        d.set_array_member ("mons", mons);
        d.set_array_member ("profiles", profiles);
        d.set_object_member ("saved", saved_object ());
        d.set_object_member ("displays", Core.table (Core.lead (), "displays"));
        if (waits != null)
            d.set_string_member ("confirm", waits);
        else
            d.set_null_member ("confirm");
        d.set_string_member ("error", error);
        d.set_member ("bright", Brightpanel.get ());
        return Drawers.node_of (d);
    }

    /* Look again: re-apply the display rules (the laptop panel follows what's plugged in,
     * and a screen that stayed dark gets its mode), wake every screen, then say what is
     * there. */
    public void detect_displays () {
        revert ();   // a change waiting for Keep would be undone by the reload anyway
        var say = detected;
        say.say ("Looking for displays…", false, null, "muted");
        Panel.background (() => {
            Core.run ({"hyprctl", "reload"});
            Core.run ({"hyprctl", "dispatch", "hl.dsp.dpms({ action = \"on\" })"});
            Thread.usleep (1500000);   // outputs come back a moment after the reload
            var mons = Monitors.outputs ();
            if (mons.length == 0) {
                Core.later (() => say.say ("Hyprland didn't say which screens there are. Try again in a moment.", true));
                return;
            }
            string[] on = {}, off = {};
            foreach (var m in mons.data) {
                if (m.disabled)
                    off += m.desc;
                else
                    on += m.desc;
            }
            var text = DONE + "  Found %u: ".printf (mons.length) + string.joinv (", ", on)
                       + (off.length > 0 ? " (off: %s)".printf (string.joinv (", ", off)) : "");
            Core.later (() => say.say (text));
            Core.later (() => Core.live_refresh (true));
        });
    }

    public string display_title (Json.Node m) {
        return Drawers.text (m, "kind") == LAPTOP ? "Laptop screen · " + Drawers.text (m, "desc") : Drawers.text (m, "desc");
    }

    /* What's connected and why the laptop screen is on or off, Detect displays; then the
     * main display and the laptop screen next to an external one. */
    public Gtk.Widget displays_overview (Json.Node d) {
        Theme.load ();
        var mons = Drawers.items (d, "mons");
        var saved = Drawers.at (d, "saved").get_object ();
        var disp = Drawers.at (d, "displays");
        Gtk.Widget?[] rows = {};
        foreach (var m in mons) {
            var kind = Drawers.text (m, "kind");
            var name = Drawers.text (m, "name");
            var disabled = Drawers.flag (m, "disabled");
            string sub;
            if (disabled) {
                sub = kind == LAPTOP ? @"$name · off while an external screen is connected" : @"$kind · $name · off";
            } else {
                var res = Drawers.at (m, "res");
                var how = kind == LAPTOP ? "Built in" : kind;
                sub = "%s · %s · %s×%s at %s Hz · scale %s".printf (how, name, Drawers.nth (res, 0), Drawers.nth (res, 1),
                                                                    g (Drawers.number (m, "hz")),
                                                                    g (Drawers.number (m, "scale")));
                if (!saved.has_member (Drawers.text (m, "key")))
                    sub += " · not set up yet";
            }
            rows += Ui.row (display_title (m), sub, {}, kind != LAPTOP ? SCREEN_ICON : LAPTOP_ICON,
                            disabled ? null : Theme.COLORS["teal"], !disabled);
        }
        rows += Ui.row ("Detect displays", "Plugged one in or out? This looks again and wakes every screen",
                        {Panel.pill ("Detect", detect_displays)}, "\xf3\xb0\x91\x90");   // U+F0450
        Gtk.Widget?[] setup = {};
        var laptop = false;
        foreach (var m in mons)
            if (Drawers.text (m, "kind") == LAPTOP)
                laptop = true;
        if (laptop)
            setup += Ui.row ("Laptop screen", "Stays on beside an external screen. Off: only the external one is used",
                             {Panel.@switch (Drawers.flag (disp, "laptop_screen"),
                                             (on) => save_here ("laptop_screen", Core.bool_value (on)))});
        // the main display: where workspaces 1–10 open (connected screens, then remembered ones)
        string[] wanted = {};
        foreach (var m in mons)
            if (Drawers.text (m, "kind") != LAPTOP)
                wanted += Drawers.text (m, "key");
        foreach (var k in saved.get_members ())
            if (k.has_prefix ("desc:"))
                wanted += k;
        var main = Drawers.text (disp, "main");
        if (Drawers.flag (disp, "main"))
            wanted += main;
        string[] keys = {};   // each once
        foreach (var k in wanted)
            if (!(k in keys))
                keys += k;
        var names = new HashTable<string, string> (str_hash, str_equal);
        foreach (var m in mons)
            names[Drawers.text (m, "key")] = Drawers.text (m, "desc");
        string[] options = {""}, shown = {"Any screen"};
        foreach (var k in keys) {
            options += k;
            var n = names[k];
            shown += n != null && n != "" ? n : (k.has_prefix ("desc:") ? k.substring (5) : k);
        }
        setup += Ui.row ("Main display", "Workspaces 1–10 open on it",
                         {Ui.dropdown (options, main, (k) => save_here ("main", Core.str_value (k)), shown,
                                       false, 18)});
        return Panel.vbox ({Ui.group ("Connected", rows), Ui.reuse (detected), Ui.group ("Setup", setup)});
    }

    /* Screens set up before that aren't plugged in now; their settings come back with them. */
    public Gtk.Widget? remembered_displays (Json.Node d) {
        var saved = Drawers.at (d, "saved").get_object ();
        var here = new GenericSet<string> (str_hash, str_equal);
        foreach (var m in Drawers.items (d, "mons"))
            here.add (Drawers.text (m, "key"));
        string[] gone = {};
        foreach (var k in saved.get_members ())
            if (k.has_prefix ("desc:") && !here.contains (k))
                gone += k;
        Gtk.Widget?[] rows = {};
        for (var n = 0; n < gone.length; n++) {
            var k = gone[n];
            var v = saved.get_object_member (k);
            var mode = Monitors.parse_mode (v.get_string_member ("mode"));
            var at = n;
            rows += Ui.row (k.substring (5), "Not connected · saved: %d×%d at %s Hz, scale %s".printf (
                                mode.w, mode.h, g (mode.hz), v.get_string_member ("scale")),
                            {Panel.pill ("Forget", () => forget (saved, k, at))}, SCREEN_ICON);
        }
        var f = forgot ();
        if (f.at >= 0 && f.row != null) {
            Gtk.Widget?[] with_line = {};
            var place = int.min (f.at, rows.length);
            for (var i = 0; i <= rows.length; i++) {
                if (i == place)
                    with_line += Ui.reuse (f.row);
                if (i < rows.length)
                    with_line += rows[i];
            }
            rows = with_line;
        }
        return rows.length > 0 ? Ui.group ("Remembered displays", rows) : null;
    }

    /* A setting of this page's in rice.toml. Hyprland reads its own again for it, so a change that waits for Keep goes first. */
    bool save_here (string key, Json.Node value) {
        revert ();
        return Core.save ("displays", key, value);
    }

    void forget (Json.Object saved, string k, int n) {
        var v = saved.get_object_member (k);
        var was_mode = v.get_string_member ("mode");
        var was_scale = v.get_string_member ("scale");
        var was_vrr = v.get_boolean_member ("vrr");
        var was_profile = v.get_string_member ("profile");
        var place = 0;   // its line in the file
        foreach (var s in saved.get_members ()) {
            if (s == k)
                break;
            place++;
        }
        revert ();   // Hyprland reads its settings again below: a change that waits for Keep goes first
        Monitors.forget (k);
        var f = forgot ();
        if (Monitors.lookup (Monitors.saved (), k) != null) {
            f.at = n;
            f.line.say ("Not forgotten: %s can't be written. Make room or fix its permissions, then try again.".printf (
                            Common.home_path (Monitors.STATE ())), true);
            Core.live_refresh (true);
            return;
        }
        Monitors.reload ();   // hyprland.lua has it until it's read again, and it would be back with the screen
        f.at = n;
        f.line.say (DONE + "  Forgot %s.".printf (k.substring (5)), false, () => {
            remember (k, was_mode, was_scale, was_vrr, was_profile, place);
            return null;
        });
        Core.live_refresh (true);
    }

    void remember (string k, string mode, string scale, bool vrr, string profile, int place) throws GLib.Error {
        revert ();
        if (Monitors.lookup (Monitors.saved (), k) == null)   // set up again since (plugged in): keep that
            Monitors.save (k, mode, double.parse (scale), vrr, profile, place);
        if (Monitors.lookup (Monitors.saved (), k) == null)
            throw new IOError.FAILED ("%s can't be written. Make room or fix its permissions, then try again.",
                                      Common.home_path (Monitors.STATE ()));
        Monitors.reload ();
        forgot ().at = -1;
        Core.live_refresh (true);   // its row comes back
    }

    /* (refresh rate, mode) pairs, sorted by rate, then mode. */
    class Rate : Object {
        public double hz;
        public string mode;

        public Rate (double hz, string mode) {
            this.hz = hz;
            this.mode = mode;
        }

        public static int compare (Rate a, Rate b) {
            if (a.hz != b.hz)
                return a.hz < b.hz ? -1 : 1;
            return strcmp (a.mode, b.mode);
        }
    }

    public Gtk.Widget monitor_group (Json.Node m, Json.Node[] profiles) {
        var by_res = new HashTable<string, GenericArray<Rate>> (str_hash, str_equal);
        string[] res_order = {}, modes = {};
        foreach (var mn in Drawers.items (m, "modes"))
            modes += Drawers.str (mn);
        if (!(Drawers.text (m, "mode") in modes))   // one set by hand, that the screen doesn't offer
            modes += Drawers.text (m, "mode");
        foreach (var mode in modes) {
            var p = Monitors.parse_mode (mode);
            var r = "%d×%d".printf (p.w, p.h);
            if (!by_res.contains (r)) {
                by_res[r] = new GenericArray<Rate> ();
                res_order += r;
            }
            by_res[r].add (new Rate (p.hz, mode));
        }
        var res = Drawers.at (m, "res");
        var cur = "%s×%s".printf (Drawers.nth (res, 0), Drawers.nth (res, 1));
        var rates = new GenericArray<Rate> ();
        if (by_res.contains (cur))
            foreach (var r in by_res[cur])
                rates.add (r);
        rates.sort ((a, b) => -Rate.compare (a, b));   // fastest first
        Gtk.Widget?[] pills = {};
        var scale_now = Drawers.number (m, "scale");
        foreach (var s in Monitors.SCALES) {
            var to = s;
            pills += Panel.pill ("%s×".printf (g (to)), () => change_monitor (m, null, to), (scale_now - to).abs () < 0.01);
        }
        var scales = Panel.hbox (pills, Kit.S ());
        string[] rate_modes = {}, rate_names = {};
        foreach (var r in rates) {
            rate_modes += r.mode;
            rate_names += "%s Hz".printf (Common.fixed (r.hz, 2));
        }
        var profile = Drawers.text (m, "profile");
        string[] ids = {}, names = {};
        foreach (var p in profiles) {
            ids += Drawers.text (p, "id");
            names += Drawers.text (p, "name");
        }
        if (!(profile in ids)) {   // one of Hyprland's, set by hand, or a file problem () refuses now
            ids += profile;
            names += Profiles.name_of (profile);
        }
        return Ui.group ("%s · %s".printf (display_title (m), Drawers.text (m, "name")), {
            Ui.row ("Resolution", null, {Ui.dropdown (res_order, cur, (r) => {
                if (r != cur) {
                    Rate? best = null;
                    foreach (var x in by_res[r])
                        if (best == null || Rate.compare (x, best) > 0)
                            best = x;
                    change_monitor (m, best.mode);
                }
            }, null, false, 15)}),
            Ui.row ("Refresh rate", null, {Ui.dropdown (rate_modes, Drawers.text (m, "mode"),
                                                        (md) => change_monitor (m, md), rate_names, false, 15)}),
            Ui.row ("Scale", "Text and windows bigger on the same pixels", {scales}),
            Ui.disclosure ("Advanced", "Adaptive sync and colour profile", {
                Ui.row ("Adaptive sync (VRR)", "Lets games drive the refresh rate",
                        {Panel.@switch (Drawers.flag (m, "vrr"), (on) => change_monitor (m, null, null, on))}),
                Ui.row ("Colour profile", "The screen's own ICC file is best",
                        {Panel.pill ("Add…", () => choose_profile (m)),
                         Ui.dropdown (ids, profile, (id) => change_monitor (m, null, null, null, id), names, false, 15)})
            }, "screen " + Drawers.text (m, "key"))
        });
    }

    /* The Keep or revert bar of the change that waits. Once for each change, it scrolls
     * into view when it isn't: time is running. */
    Gtk.Widget confirm_bar (Confirm c) {
        c.label = Panel.label ("Keep these display settings?", {"ctext"});
        c.label.hexpand = true;
        c.label.wrap = true;
        say_left (c);
        var bar = Panel.hbox ({c.label, Panel.pill ("Revert", revert), Ui.main_action ("Keep", keep)}, Kit.S ());
        bar.add_css_class ("confirm");
        bar.add_tick_callback ((b, clock) => {
            var port = b.get_ancestor (typeof (Gtk.Viewport)) as Gtk.Viewport;
            if (c.seen || port == null)
                return GLib.Source.REMOVE;
            if (b.get_height () == 0)
                return GLib.Source.CONTINUE;   // not laid out yet
            c.seen = true;
            port.scroll_to (b, null);
            return GLib.Source.REMOVE;
        });
        return bar;
    }

    public Gtk.Widget displays_build (Json.Node? data) {
        var d = (!) data;
        var c = confirm ();
        // under the changed screen's group; on top when that screen went. c is as it is now:
        // d can be from before Keep
        Gtk.Widget? bar = c.name != null ? confirm_bar (c) : null;
        if (bar == null)
            c.label = null;
        var box = Panel.vbox ({displays_overview (d)});
        foreach (var m in Drawers.items (d, "mons")) {
            if (Drawers.flag (m, "disabled"))
                continue;
            box.append (monitor_group (m, Drawers.items (d, "profiles")));
            if (bar != null && Drawers.text (m, "name") == c.name)
                box.append (bar);
        }
        if (bar != null && bar.get_parent () == null)
            box.prepend (bar);
        var gone = remembered_displays (d);
        if (gone != null)
            box.append (gone);
        var e = Ui.errors (d.get_object ());
        if (e != null)
            box.append (e);
        var bright = Ui.framed (Brightpanel.build (Drawers.at (d, "bright")));   // its own header names it
        bright.margin_top = Kit.L ();   // as far from the groups above as a caption would be
        box.append (bright);
        return box;
    }

    public Gtk.Widget displays_page (Window.Window win) throws GLib.Error {
        var f = forgot ();
        f.line = Ui.message (0);
        f.row = Ui.in_place (f.line);
        f.at = -1;
        confirm ();   // made here, before the live view's thread asks for it
        detected = Ui.message (0);
        window = win;
        return Ui.page ("Displays", "Changes go back after %d s unless kept, and follow the monitor to any port.".printf (
                            REVERT_S), {Ui.embedded (displays_get, displays_build, 3000)});
    }

    public Gtk.Widget nightlight_page (Window.Window win) throws GLib.Error {
        var make = Ui.live_page ("Night light", "hyprsunset: warmer colours for the evening.", Nightpanel.get,
                                 Nightpanel.build, 2000, true);
        return make (win);
    }
}
