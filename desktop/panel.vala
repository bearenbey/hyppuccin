/* The drawers' plumbing: the bar's drop-down panels and the
 * Settings pages are built from these pieces.
 *
 * A Live is a view that re-renders from get () every `interval` ms (a drawer's callbacks
 * reach it as Panel.live). run (build, css) runs a drawer on its own: build (window)
 * returns the panel's content widget. Run on its own, a drawer toggles: if it's open
 * already it closes and exits; if another drawer is open it closes that one, so only one
 * is ever shown. Background commands with a "pending…" state go through Jobs.
 *
 * Drawers close on Esc, on running them again, or on a click outside the panel. Each
 * opens under the mouse pointer (under the bar item that was clicked), as a layer only
 * as big as the panel, over a still see-through layer that catches the clicks outside
 * it (Panel, Outside). With RICE_TEST_WINDOWS=1 both are ordinary rice-test windows.
 *
 * A Live's data is a Json.Node: what get () read (a JSON object), compared as a whole
 * to know whether anything changed. gtk4-layer-shell loads before libwayland-client by
 * the build's library order (the Makefile), so nothing is re-run here. */
namespace Panel {
    public delegate Json.Node? GetFunc () throws Error;             // a Live's reading (off GTK's thread)
    public delegate Gtk.Widget BuildFunc (Json.Node? data);         // its view of it
    public delegate Gtk.Widget BuildWindowFunc (Panel win);         // run ()'s content
    public delegate bool KeyFunc (uint keyval);                     // a drawer's own keys
    public delegate void Changed (int value);                       // a slider moved
    public delegate void Toggled (bool on);                         // a switch flipped
    public delegate string Format (int value);                      // a slider's value, as its label says it

    // ── The drawer on its own: its name, its pid file ──

    /* The drawer's name: its program's (audiopanel). */
    public string NAME () {
        var args = Common.argv ();
        var base_name = Path.get_basename (args.length > 0 ? args[0] : (Environment.get_prgname () ?? "panel"));
        var dot = base_name.last_index_of (".");
        return dot > 0 ? base_name.substring (0, dot) : base_name;   // without its ending
    }

    /* "<pid> <name>" of a drawer open on its own. */
    public string PIDFILE () {
        return Path.build_filename (Common.RUNTIME_DIR (), "rice-drawer.pid");
    }

    /* px below the bar: the same gap as windows (rice.toml gaps_out). */
    public int TOP_MARGIN () {
        Theme.load ();
        return Theme.GAPS_OUT;
    }

    /* The floating kitty window's script: CLASS has a window rule. */
    public string POPUP () {
        return Path.build_filename (Environment.get_home_dir (), ".config/hypr/scripts/popup.sh");
    }

    // the spacing steps, handed on from kit.vala
    public int XXS () { return Kit.XXS (); }
    public int XS () { return Kit.XS (); }
    public int S () { return Kit.S (); }
    public int M () { return Kit.M (); }
    public int L () { return Kit.L (); }
    public int XL () { return Kit.XL (); }

    /* (pid, name) of the drawer that's open; false if none is. */
    internal bool open_drawer (out int pid, out string name) {
        pid = 0;
        name = "";
        var words = (Common.read (PIDFILE ()) ?? "").split_set (" \t\n");
        string[] parts = {};
        foreach (var w in words)
            if (w != "")
                parts += w;
        if (parts.length != 2)
            return false;
        var n = Common.to_int (parts[0]);
        if (n == null)
            return false;
        pid = (int) n;
        name = parts[1];
        var args = Common.cmdline (pid.to_string ());
        // a drawer's program (bin/weatherpanel), else a stale pid file: its pid reused
        // by something else
        return args.length > 0 && Path.get_basename (args[0]).has_suffix ("panel");
    }

    /* Close the open drawer; exit too if it was this one (its program run again). */
    internal void toggle () {
        int pid;
        string name;
        if (!open_drawer (out pid, out name))
            return;
        if (Posix.kill ((Posix.pid_t) pid, Posix.Signal.TERM) != 0)
            return;
        if (name == NAME ())
            Process.exit (0);
    }

    // ── Theme and the shared stylesheet ──

    /* After `rice theme`, in a window that stays open (Settings): theme.ini again, so
     * every piece reading Theme sees the new colours. */
    public void reload_theme () {
        Theme.load (true);
    }

    /* The shared stylesheet (kit.css). */
    public string BASE_CSS () {
        return Kit.base_css ();
    }

    // ── Building blocks ──

    /* Read-only bar (0..1). */
    public Gtk.ProgressBar meter (double fraction, string? color_class = null) {
        var p = new Gtk.ProgressBar ();
        p.fraction = fraction.clamp (0.0, 1.0);
        p.hexpand = true;
        if (color_class != null && color_class != "")
            p.add_css_class (color_class);
        return p;
    }

    public Gtk.Label label (string text = "", string[] classes = {}, float xalign = 0) {
        return Kit.label (text, classes, xalign);
    }

    /* Label in a theme colour (Pango markup, for per-value colours); without a colour, a
     * plain label (). */
    public Gtk.Label colored (string text, string? color, string[] classes = {}, float xalign = 0) {
        return Kit.colored (text, color, classes, xalign);
    }

    /* children, one under another, xxs apart (spacing < 0), on a card. */
    public Gtk.Box card (Gtk.Widget[] children, int spacing = -1) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, spacing < 0 ? XXS () : spacing);
        box.add_css_class ("card");
        foreach (var ch in children)
            box.append (ch);
        return box;
    }

    /* children one under another; a null child is left out. */
    public Gtk.Box vbox (Gtk.Widget?[] children, int spacing = 0) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, spacing);
        foreach (var ch in children)
            if (ch != null)
                box.append (ch);
        return box;
    }

    /* children side by side, s apart (spacing < 0); a null child is left out. */
    public Gtk.Box hbox (Gtk.Widget?[] children, int spacing = -1) {
        return Kit.hbox (children, spacing);
    }

    Gtk.Label ellipsized (Gtk.Label l) {
        l.ellipsize = Pango.EllipsizeMode.END;
        return l;
    }

    /* Top line of a panel:  icon  TITLE ........ right (long words end in …: a drawer is
     * as wide as it's set to be). right_widget, when given, takes right's place. */
    public Gtk.Box header (string icon, string title, string? right = null, Gtk.Widget? right_widget = null) {
        Gtk.Widget r = right_widget ?? ellipsized (label (right ?? "", {"muted"}, 1));
        var t = ellipsized (label (Common.upper (title), {"caption"}));
        t.hexpand = true;
        var h = hbox ({label (icon, {"icon", "hicon"}), t, r});
        h.add_css_class ("head");
        return h;
    }

    public Gtk.Label section (string title) {
        return label (Common.upper (title), {"caption", "section"});
    }

    public Gtk.Box hero (string big, string sub = "", string? color = null) {
        return vbox ({ellipsized (colored (big, color, {"hero-big"})),
                      sub != "" ? ellipsized (label (sub, {"hero-sub"})) : null});
    }

    /* A fact: key on the left, value on the right (bright, a value: DESIGN.md → Colour);
     * mono for a number that keeps changing. */
    public Gtk.Box kv (string key, string value, string? color = null, bool mono = false) {
        var v = colored (value, color, mono ? new string[] {"v", "mono"} : new string[] {"v"}, 1);
        v.ellipsize = Pango.EllipsizeMode.END;
        var row = hbox ({ellipsized (label (key, {"k"})), v}, L ());
        v.hexpand = true;
        row.add_css_class ("kv");
        return row;
    }

    /* A button; flat unless other classes are given. */
    public Gtk.Button button (string text, owned Kit.Callback cb, string[] classes = {}, string? tooltip = null,
                              bool sensitive = true) {
        var b = new Gtk.Button.with_label (text);
        b.tooltip_text = tooltip;
        b.sensitive = sensitive;
        foreach (var c in classes.length > 0 ? classes : new string[] {"flat"})
            b.add_css_class (c);
        b.clicked.connect (() => cb ());
        return b;
    }

    /* A pill button; `on` marks the current choice (a preset, a mode). */
    public Gtk.Button pill (string text, owned Kit.Callback cb, bool on = false, string? tooltip = null,
                            bool sensitive = true) {
        return button (text, (owned) cb, on ? new string[] {"pill", "on"} : new string[] {"pill"}, tooltip, sensitive);
    }

    /* Pills side by side, all as wide; with equal = false each as wide as its word, the
     * rest of the row shared (for words of different lengths, like the power modes). A
     * word too long for its share ends in …, so the row never makes a drawer wider than
     * it's set to be. */
    public Gtk.Box pill_row (Gtk.Button[] pills, bool equal = true) {
        Gtk.Widget?[] children = {};
        foreach (var p in pills) {
            if (p.get_child () is Gtk.Label)
                ((Gtk.Label) p.get_child ()).ellipsize = Pango.EllipsizeMode.END;
            if (!equal)
                p.hexpand = true;   // together they fill the row
            children += p;
        }
        var row = hbox (children, S ());
        row.homogeneous = equal;
        return row;
    }

    public Gtk.Box footer (Gtk.Widget?[] left, Gtk.Widget?[] right = {}) {
        Gtk.Widget?[] children = {};
        foreach (var w in left)
            children += w;
        var gap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        gap.hexpand = true;
        children += gap;
        foreach (var w in right)
            children += w;
        var f = hbox (children, S ());
        f.add_css_class ("footer");
        return f;
    }

    /* List row; clickable when on_click is given. right is a text, or right_widget. */
    public Gtk.Widget item (string icon, string title, string sub = "", string right = "", bool active = false,
                            owned Kit.Callback? on_click = null, string? icon_color = null,
                            Gtk.Widget? right_widget = null) {
        var ic = colored (icon, icon_color, {"icon", "iicon"}, 0.5f);
        var text = vbox ({ellipsized (label (title, {"title"})), sub != "" ? ellipsized (label (sub, {"sub"})) : null});
        text.hexpand = true;
        text.valign = Gtk.Align.CENTER;
        Gtk.Widget? r = right_widget ?? (right != "" ? label (right, {"right"}, 1) : null);
        var row = hbox ({ic, text, r}, S ());
        Gtk.Widget w;
        if (on_click != null) {
            var b = new Gtk.Button ();
            b.set_child (row);
            b.clicked.connect (() => on_click ());
            w = b;
        } else {
            w = row;
        }
        w.add_css_class ("item");
        if (active)
            w.add_css_class ("active");
        return w;
    }

    public Gtk.Box item_list (Gtk.Widget[] rows, string empty = "Nothing here") {
        var box = rows.length > 0 ? vbox (rows, XXS ()) : vbox ({label (empty, {"empty"}, 0.5f)});
        box.add_css_class ("list");
        return box;
    }

    /* child, scrolled once it's taller than max_height (< 0: eight rows). */
    public Gtk.ScrolledWindow scrolled (Gtk.Widget child, int max_height = -1) {
        Theme.load ();
        var s = new Gtk.ScrolledWindow ();
        s.hscrollbar_policy = Gtk.PolicyType.NEVER;
        s.propagate_natural_height = true;
        s.max_content_height = max_height < 0 ? Theme.SIZE["row"] * 8 : max_height;
        s.child = child;
        return s;
    }

    int64 last_touch = 0;

    /* Call when the user changes something; Live skips re-renders for a moment so a
     * slider being dragged isn't rebuilt under the pointer. */
    public void touched () {
        last_touch = get_monotonic_time ();
    }

    /* Horizontal scale. on_change (int) fires while dragging, at most every 60 ms, and
     * once more with the final value. */
    public Gtk.Scale slider (double value, owned Changed on_change, double lo = 0, double hi = 100, double step = 1,
                             string[] classes = {}) {
        var adj = new Gtk.Adjustment (value, lo, hi, step, step * 5, 0);
        var s = new Gtk.Scale (Gtk.Orientation.HORIZONTAL, adj);
        s.draw_value = false;
        s.hexpand = true;
        foreach (var c in classes)
            s.add_css_class (c);
        int? pending = null;
        uint src = 0;
        adj.value_changed.connect ((a) => {
            touched ();
            pending = (int) (Math.rint (a.value / step) * step);   // halves to even
            if (src == 0)
                src = Timeout.add (60, () => {
                    src = 0;
                    if (pending != null) {
                        var v = (int) pending;
                        pending = null;
                        on_change (v);
                    }
                    return Source.REMOVE;
                });
        });
        return s;
    }

    /* [icon button] [==== slider ====] [value] */
    public Kit.Control control (string icon, string value_text, Gtk.Widget scale, owned Kit.Callback? icon_cb = null,
                                string? icon_tooltip = null, string? icon_color = null) {
        return Kit.control (icon, value_text, scale, (owned) icon_cb, icon_tooltip, icon_color);
    }

    /* control () around a slider whose value label follows the slider while dragging;
     * fmt says a value (null: "40%"). */
    public Kit.Control slider_row (string icon, double value, owned Changed on_change, double lo = 0, double hi = 100,
                                   double step = 1, string[] classes = {}, owned Format? fmt = null,
                                   string? value_text = null, owned Kit.Callback? icon_cb = null,
                                   string? icon_tooltip = null, string? icon_color = null) {
        Format say;
        if (fmt != null)
            say = (owned) fmt;
        else
            say = (v) => @"$v%";
        var said = WeakRef (null);   // the value's label, not held: its row holds the slider, which would hold it
        var scale = slider (value, (v) => {
            var shown = (Gtk.Label?) said.get ();
            if (shown != null)
                shown.set_label (say (v));
            on_change (v);
        }, lo, hi, step, classes);
        var row = control (icon, value_text ?? say ((int) value), scale, (owned) icon_cb, icon_tooltip, icon_color);
        said.set (row.value_label);
        return row;
    }

    /* Whether GTK shows a switch's on/off marks: only when high contrast is asked for.
     * Otherwise it draws them see-through, yet loading them loads the whole icon theme
     * (Papirus: ~175 ms before a drawer shows). */
    internal bool marks_shown () {
        var settings = Gtk.Settings.get_default ();
        return settings == null || settings.gtk_interface_contrast == Gtk.InterfaceContrast.MORE;
    }

    public Gtk.Switch @switch (bool active, owned Toggled on_toggle) {
        var sw = new Gtk.Switch ();
        sw.active = active;
        sw.valign = Gtk.Align.CENTER;
        if (drawer && !marks_shown ()) {   // Settings loads the icon theme anyway (its app id)
            for (var mark = sw.get_first_child (); mark != null; mark = mark.get_next_sibling ())
                if (mark is Gtk.Image)
                    mark.visible = false;
        }
        sw.state_set.connect ((state) => {
            touched ();
            on_toggle (state);
            return false;   // the switch then moves as usual
        });
        return sw;
    }

    // ── Commands ──

    /* Run a command without blocking the UI (wait = true: block, up to `timeout` s, and
     * return its stdout). */
    public string sh (string[] cmd, bool wait = false, int timeout = 15) {
        if (wait)
            return Common.cmd_out (cmd, timeout);
        Common.spawn (cmd);
        return "";
    }

    /* Run fn () in a thread of its own (slow commands, so the UI never blocks). */
    public void background (owned Kit.Callback fn) {
        new Thread<void> ("background", () => fn ());
    }

    /* Open a command in kitty and close the panel. */
    public void in_terminal (string[] cmd, bool hold = false) {
        string[] argv = {"kitty"};
        if (hold)
            argv += "--hold";
        argv += "-e";
        foreach (var c in cmd)
            argv += c;
        sh (argv);
        close ();
    }

    /* Run a command in a floating kitty window (hypr/scripts/popup.sh: CLASS has a
     * window rule) and close the panel. */
    public void popup (string cls, string title, string[] cmd) {
        string[] argv = {POPUP (), cls, title};
        foreach (var c in cmd)
            argv += c;
        sh (argv);
        close ();
    }

    /* Commands that run in the background while the drawer shows them as pending
     * ("Connecting…"), keeping the last failure to show. get () puts state () into its
     * data. */
    public class Jobs : Object {
        public delegate string? Failed (int returncode, string stdout_text, string stderr_text);

        public Json.Object pending = new Json.Object ();   // key → its message, while it runs
        public string error = "";
        HashTable<string, int> latest = new HashTable<string, int> (str_hash, str_equal);   // key → the last job asked for it
        int count = 0;
        Mutex guard = Mutex ();   // all of these: the UI's thread and the jobs' share them

        /* {"pending", "error"} for get ()'s data (a copy: the jobs carry on). */
        public Json.Node state () {
            guard.lock ();
            var p = new Json.Object ();
            // values of its own: Json.Node.copy () shares them, and nothing guards who else holds them then
            pending.foreach_member ((o, name, node) => p.set_string_member (name, node.get_string ()));
            var o = new Json.Object ();
            o.set_object_member ("pending", p);
            o.set_string_member ("error", error);
            guard.unlock ();
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (o);
            return node;
        }

        /* Run cmd for `key`. failed (returncode, stdout, stderr) → error text or null;
         * default: the last line of what it said, when it exits non-zero. */
        public void run (string key, string[] cmd, string msg = "Working…", int timeout = 60, owned Failed? failed = null) {
            guard.lock ();
            pending.set_string_member (key, msg);
            var mine = ++count;
            latest[key] = mine;
            error = "";
            guard.unlock ();
            if (live != null)
                live.refresh (true);
            string[] argv = cmd;   // the thread's own copy
            background (() => {
                string? err = null;
                try {
                    string out_text, err_text;
                    var code = Common.capture (argv, out out_text, out err_text, timeout);
                    if (failed != null)
                        err = failed (code, out_text, err_text);
                    else if (code != 0)
                        err = last_line (err_text != "" ? err_text : out_text) ?? "That didn't work. Try again.";
                } catch (Error e) {   // whatever went wrong, the row must leave "pending"
                    err = e.message;   // capture ()'s, a sentence already
                }
                guard.lock ();
                if (latest[key] == mine) {   // on, then off before "on" was done: the key is still the second one's
                    pending.remove_member (key);
                    latest.remove (key);
                }
                if (err != null && err != "")
                    error = Common.first_chars (err, 120);
                guard.unlock ();
                if (live != null)
                    live.refresh (false, false, 10);
            });
        }

        static string? last_line (string text) {
            var lines = text.strip ().split ("\n");
            return text.strip () != "" ? lines[lines.length - 1] : null;
        }
    }

    /* Close the drawer: in the desktop, the one it has open (its drawers); a drawer
     * started on its own quits. */
    public void close () {
        if (closer != null)
            closer ();
        else if (app != null)
            app.quit ();
    }

    // ── Live content and the drawer window ──

    /* Re-renders itself every `interval` ms while it's shown: get () runs in a worker
     * thread (it may call slow commands), build (data) runs on the UI thread and returns
     * the widget. Unchanged data isn't rebuilt, and nothing is rebuilt right after user
     * input. */
    public class Live : Gtk.Box {
        /* get ()'s result, or what went wrong: keep showing the last
         * good view then, or its message if there's none. */
        public class Fetched : Object {
            public Json.Node? data;
            public string? error;
        }

        public GetFunc get_func;
        public BuildFunc build_func;
        public int interval;
        public Json.Node? data = null;
        bool have_data = false;   // no data yet: nothing equals it
        public bool busy = false;
        public bool again = false;   // a forced refresh asked for while a fetch was running
        // The timer runs only while shown: a hidden or removed settings page neither polls
        // nor is kept alive by its timer.
        public uint timer = 0;
        Gtk.Widget? loading = null;   // the "Loading…" note while there's no view yet

        /* first_sync: fetch before showing (a drawer opens at its final size); false shows
         * "Loading…" and fetches in the background (Settings pages: no freeze). fetched:
         * the first fetch's result, already in (a drawer fetches before it opens). */
        public Live (owned GetFunc get, owned BuildFunc build, int interval = 2000, bool first_sync = true,
                     Fetched? fetched = null) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            get_func = (owned) get;
            build_func = (owned) build;
            this.interval = interval;
            map.connect (start);
            unmap.connect (stop);
            if (fetched != null) {
                apply (fetched, true);
            } else if (first_sync) {
                refresh (true, true);
            } else {
                loading = label ("Loading…", {"hint"});
                append (loading);
                refresh (true);
            }
        }

        void start () {
            if (timer == 0)
                timer = Timeout.add (interval, tick);
        }

        void stop () {
            if (timer != 0) {
                Source.remove (timer);
                timer = 0;
            }
        }

        bool tick () {
            refresh ();
            return Source.CONTINUE;
        }

        /* Fetch and rebuild. delay (ms) lets a command we just ran take effect first. */
        public void refresh (bool force = false, bool sync = false, int delay = 0) {
            if (delay != 0) {
                Timeout.add (delay, () => {
                    refresh (true);
                    return Source.REMOVE;
                });
                return;
            }
            if (busy) {
                if (force)
                    again = true;   // run it as soon as the current fetch is in
                return;
            }
            if (sync) {
                apply (fetch (get_func), force);
                return;
            }
            busy = true;
            new Thread<void> ("live", () => {
                var got = fetch (get_func);
                Idle.add (() => {
                    apply (got, force);
                    return Source.REMOVE;
                });
            });
        }

        /* get ()'s result, or what went wrong. */
        public static Fetched fetch (GetFunc get) {
            var f = new Fetched ();
            try {
                f.data = get ();
            } catch (Error e) {   // keep the panel alive
                f.error = e.message;
            }
            return f;
        }

        void apply (Fetched got, bool force) {
            busy = false;
            if (again) {
                again = false;
                Idle.add (() => {
                    refresh (true);
                    return Source.REMOVE;
                });
            }
            if (got.error != null) {
                var child = get_first_child ();
                if (child == null || child == loading) {
                    if (child != null)
                        remove (child);
                    printerr ("%s: %s\n", NAME (), got.error);   // the details, for the log
                    var note = label ("Couldn't read the state. It tries again by itself.", {"note", "bad"});
                    note.wrap = true;
                    append (note);
                }
                return;
            }
            var recent = get_monotonic_time () - last_touch < 1500000;
            if (!force && ((have_data && same (got.data, data)) || recent))
                return;
            data = got.data;
            have_data = true;
            var child = get_first_child ();
            if (child != null)
                remove (child);
            append (build_func (data));
        }

        static bool same (Json.Node? a, Json.Node? b) {
            if (a == null || b == null)
                return a == b;
            return a.equal (b);
        }
    }

    /* the desktop's own state */
    internal Gtk.Application? app = null;
    internal bool drawer = false;            // this process shows drawers (run (), or the desktop's), not Settings
    internal Kit.Callback? closer = null;    // in the desktop: how the open drawer closes (its drawers' close)
    public Live? live = null;                // the drawer's Live, for its callbacks

    /* (cursor x on the focused monitor in logical px, that monitor's name such as DP-3);
     * null for what Hyprland can't say. Hyprland gives both positions in logical px
     * (only a monitor's width and height are physical). */
    internal double? where (out string? name) {
        name = null;
        var cur = parsed (sh ({"hyprctl", "cursorpos", "-j"}, true));
        var mons = parsed (sh ({"hyprctl", "monitors", "-j"}, true));
        if (cur == null || mons == null || cur.get_node_type () != Json.NodeType.OBJECT
            || mons.get_node_type () != Json.NodeType.ARRAY)
            return null;
        Json.Object? mon = null;
        foreach (var m in mons.get_array ().get_elements ()) {
            if (m.get_node_type () != Json.NodeType.OBJECT || !m.get_object ().has_member ("focused"))
                return null;
            if (Common.truthy (m.get_object ().get_member ("focused"))) {
                mon = m.get_object ();
                break;
            }
        }
        if (mon == null)
            return null;
        var cx = Common.number (cur.get_object ().get_member ("x"));
        var mx = Common.number (mon.get_member ("x"));
        if (cx == null || mx == null)
            return null;
        var n = mon.get_member ("name");
        name = n != null && n.get_value_type () == typeof (string) ? n.get_string () : null;
        return (double) cx - (double) mx;
    }

    Json.Node? parsed (string text) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text);
            return parser.get_root ();
        } catch (Error e) {
            return null;
        }
    }

    /* The name of the screen in use (DP-3), or null: the volume pop-up and the menus
     * open there. */
    public string? screen () {
        return Common.screen ();
    }

    /* The Gdk.Monitor called `name`, else the first one there is (or null). */
    internal Gdk.Monitor? monitor (string? name) {
        return Kit.monitor_named (name);
    }

    /* The rest of the screen while a drawer is open: a see-through layer under it (it
     * stops at the bar's exclusive zone, so the bar stays clickable). A click on it is a
     * click outside the drawer, which closes it (on_click; else the program quits). It's
     * drawn once and never again: while the drawer changes (a hover, a live update), the
     * compositor redraws and blurs only the drawer's own layer. A drawer that was itself
     * one full-screen layer made every such frame cost a full-screen one. */
    public class Outside : Gtk.Window {
        Kit.Callback? on_click;
        unowned Gtk.Application app;
        public bool layered = !Kit.test_windows ();   // a layer; else the tests' ordinary window

        /* Its size, once it has one (and again when it changes). */
        public signal void sized (int width, int height);

        public Outside (Gtk.Application app, Gdk.Monitor? monitor, owned Kit.Callback? on_click = null,
                        string? name = null) {
            Object (application: app, title: "%s outside".printf (name ?? NAME ()));
            this.app = app;
            if (layered) {
                GtkLayerShell.init_for_window (this);
                GtkLayerShell.set_namespace (this, "%s-outside".printf (name ?? NAME ()));
                GtkLayerShell.set_layer (this, GtkLayerShell.Layer.TOP);
                if (monitor != null)
                    GtkLayerShell.set_monitor (this, monitor);
                foreach (var edge in new GtkLayerShell.Edge[] {GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.BOTTOM,
                                                               GtkLayerShell.Edge.LEFT, GtkLayerShell.Edge.RIGHT})
                    GtkLayerShell.set_anchor (this, edge, true);
                GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.NONE);   // the keys go to the drawer
            }
            // A see-through mark (1px, kit.css .outside-mark): a window with nothing to draw
            // sends no picture at all, and the compositor never shows it (nor gives it clicks)
            var mark = new Gtk.DrawingArea ();
            mark.halign = Gtk.Align.START;
            mark.valign = Gtk.Align.START;
            mark.add_css_class ("outside-mark");
            see_through (mark);
            set_child (mark);
            this.on_click = (owned) on_click;
            var click = new Gtk.GestureClick ();   // a drawer quits; a menu closes (on_click)
            click.button = 0;
            click.pressed.connect (clicked_at);
            ((Gtk.Widget) this).add_controller (click);
        }

        /* Static: a callback made in the constructor would keep the window, which keeps the
         * mark, and each drawer would leave one behind. */
        static void see_through (Gtk.DrawingArea mark) {
            mark.set_draw_func ((area, cr, w, h) => {
                cr.set_source_rgba (0, 0, 0, 0);
                cr.paint ();
            });
        }

        void clicked_at (int n, double x, double y) {
            click ();
        }

        /* What a click on it does. */
        public void click () {
            if (on_click != null)
                on_click ();
            else
                app.quit ();
        }

        public override void size_allocate (int width, int height, int baseline) {
            base.size_allocate (width, height, baseline);
            Idle.add (() => {
                sized (width, height);
                return Source.REMOVE;
            });
        }
    }

    /* Holds the panel at its own width (the width its content is set to: rice.toml
     * size.drawer, DESIGN.md → Sizes), and its natural height at that width, each kept
     * inside `room` (the screen under the bar). Long text wraps or ends in … inside it;
     * the natural width would be as wide as the longest line. A layer window alone would
     * take the height at the narrowest width, which for wrapping text is taller. */
    internal class Fit : Gtk.Widget {
        public int[]? room = null;   // {width, height}
        public Gtk.Widget? child;

        public Fit (Gtk.Widget child) {
            this.child = child;
            child.set_parent (this);
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
        }

        public int width () {
            int min, nat, mb, nb;
            child.measure (Gtk.Orientation.HORIZONTAL, -1, out min, out nat, out mb, out nb);
            return room != null ? int.min (min, room[0] - 2 * Theme.GAPS_OUT) : min;
        }

        public override void measure (Gtk.Orientation orientation, int for_size, out int minimum, out int natural,
                                      out int minimum_baseline, out int natural_baseline) {
            minimum_baseline = natural_baseline = -1;
            if (orientation == Gtk.Orientation.HORIZONTAL) {
                minimum = natural = width ();
                return;
            }
            int min, nat, mb, nb;
            child.measure (Gtk.Orientation.VERTICAL, for_size >= 0 ? for_size : width (), out min, out nat, out mb, out nb);
            var h = nat;
            if (room != null)
                h = int.min (h, room[1] - TOP_MARGIN () - Theme.GAPS_OUT);   // a window gap below it too
            minimum = natural = int.max (h, 1);
        }

        public override void size_allocate (int width, int height, int baseline) {
            child.allocate (width, height, baseline, null);
        }

        public override void dispose () {
            if (child != null) {
                child.unparent ();
                child = null;
            }
            base.dispose ();
        }
    }

    /* Where a drawer opens: x on the bar, on that screen (the bar's click). */
    public struct Where {
        public double x;
        public Gdk.Monitor? monitor;
    }

    /* The drawer: a layer only as big as its panel, under the item that was clicked, over
     * an Outside layer that closes it on a click anywhere else. Esc closes it too. name:
     * its layer's (its program's). where: (x, monitor) to open under, else the
     * pointer's. on_close: how it closes; else its process quits (a drawer on its own).
     * With RICE_TEST_WINDOWS=1: ordinary windows, the tests' kind. */
    public class Panel : Gtk.ApplicationWindow {
        public double? cx = null;
        public Gdk.Monitor? monitor = null;
        public int[]? room = null;   // the screen under the bar, once Outside knows it
        public Outside outside;
        public int? x = null;
        internal Fit fit;
        KeyFunc? extra_key;
        public bool layered = !Kit.test_windows ();   // a layer; else the tests' ordinary window

        public Panel (Gtk.Application app, Gtk.Widget content, owned KeyFunc? on_key = null, string? name = null,
                      Where? where = null, owned Kit.Callback? on_close = null) {
            Object (application: app, title: name ?? NAME ());
            var layer = name ?? NAME ();
            if (where != null) {
                cx = where.x;
                monitor = where.monitor;
            } else {
                string? screen_name;
                cx = global::Panel.where (out screen_name);
                monitor = global::Panel.monitor (screen_name);
            }
            // how it closes is Outside's click: one way for both (on_close () below)
            outside = new Outside (app, monitor, (owned) on_close, layer);
            if (layered) {   // the tests' Outside isn't the screen: the monitor's size stays
                outside.sized.connect (room_known);
                GtkLayerShell.init_for_window (this);
                GtkLayerShell.set_namespace (this, layer);
                GtkLayerShell.set_layer (this, GtkLayerShell.Layer.TOP);
                if (monitor != null)
                    GtkLayerShell.set_monitor (this, monitor);
                GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.TOP, true);    // under the bar (its exclusive zone) …
                GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.LEFT, true);   // … and across by the left margin (place)
                GtkLayerShell.set_margin (this, GtkLayerShell.Edge.TOP, TOP_MARGIN ());
                GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.ON_DEMAND);
            }
            extra_key = (owned) on_key;

            fit = new Fit (content);
            set_child (fit);
            if (monitor != null) {   // until Outside is in: the whole monitor (it then takes off the bar)
                var geo = monitor.get_geometry ();
                limit (geo.width, geo.height);
            }

            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect (on_key_pressed);
            ((Gtk.Widget) this).add_controller (keys);
        }

        /* Close it, as Esc and a click outside do. */
        public void on_close () {
            outside.click ();
        }

        /* Show Outside, then the drawer over it (layers stack in the order they open). */
        public void open () {
            outside.present ();
            present ();
        }

        internal void limit (int width, int height) {
            room = {width, height};
            fit.room = {width, height};
            fit.queue_resize ();
        }

        void room_known (int width, int height) {
            if (room == null || room[0] != width || room[1] != height) {
                limit (width, height);
                place (get_width ());
            }
        }

        public override void size_allocate (int width, int height, int baseline) {
            base.size_allocate (width, height, baseline);
            place (width);
        }

        /* Centre the drawer under the pointer, kept inside the screen edges. Runs on every
         * size change, so it follows the panel as it grows. */
        internal void place (int width) {
            if (room == null || width == 0)
                return;
            var total = room[0];
            var gaps = Theme.GAPS_OUT;
            var c = cx != null ? (double) cx : total / 2.0;
            var at = int.max (0, (int) double.min (double.max (c - width / 2.0, gaps), total - width - gaps));
            if (x == null || at != (int) x) {
                x = at;
                if (layered)
                    GtkLayerShell.set_margin (this, GtkLayerShell.Edge.LEFT, at);
            }
        }

        bool on_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
            if (keyval == Gdk.Key.Escape) {
                on_close ();
                return true;
            }
            return extra_key != null && extra_key (keyval);
        }
    }

    /* Quit app on SIGTERM. */
    public void quit_on_term (Gtk.Application app) {
        Unix.signal_add (Posix.Signal.TERM, () => {
            app.quit ();
            return Source.REMOVE;
        });
    }

    /* A drawer on its own: build (window) → the widget placed inside the .panel box. */
    public void run (owned BuildWindowFunc build, string css = "") {
        toggle ();
        try {
            Common.write_atomic (PIDFILE (), "%d %s".printf ((int) Posix.getpid (), NAME ()));
        } catch (FileError e) {
            warning ("%s", e.message);
        }
        drawer = true;
        if (Kit.test_windows ())
            Environment.set_prgname ("rice-test");
        // No application id: one drawer at a time is the pid file's job. With an id, GTK
        // looks for an icon of that name, which loads the whole icon theme first (Papirus:
        // ~175 ms before the drawer shows).
        var application = new Gtk.Application (null, ApplicationFlags.DEFAULT_FLAGS);
        app = application;
        application.activate.connect (() => {
            Theme.load ();
            var prov = new Gtk.CssProvider ();
            prov.load_from_string (BASE_CSS () + css);
            Kit.add_provider_for_display (Gdk.Display.get_default (), prov, Gtk.STYLE_PROVIDER_PRIORITY_USER);
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            box.add_css_class ("panel");
            var win = new Panel (application, box);
            box.append (build (win));
            win.open ();
        });
        quit_on_term (application);
        application.run (null);
        int pid;
        string name;
        if (open_drawer (out pid, out name) && pid == (int) Posix.getpid ())
            Common.remove (PIDFILE ());
    }
}
