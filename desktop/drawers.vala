/* The drawers in the desktop: a click on the bar opens one here,
 * in the process that's already running, instead of starting a program each time. One
 * is open at a time: another one takes its place, and asking for the open one again
 * closes it.
 *
 * Each drawer is its own file (audiopanel.vala …), and says how it opens in DRAWER (): get,
 * build and interval for a live one (Panel.Live's), or build_window, css and
 * on_key. DRAWER () starts its drawer afresh at every opening, so it's as clean as a
 * drawer started on its own was. Its first reading (get) runs off GTK's thread, and the
 * drawer shows once it's in, at its final size. Escape, a click outside it and
 * Panel.close () close it; the desktop keeps running. */
namespace Drawers {
    public const string[] NAMES = {"audio", "battery", "bright", "bt", "clock", "health", "idle", "media", "net",
                                   "night", "updates", "vault", "weather"};   // each NAMEpanel.vala

    /* How a drawer opens: get, build and interval for a live
     * one, its content a Panel.Live (width: < 0 is rice.toml size.drawer); else
     * build_window (win), with its own css and on_key. */
    public class Spec : Object {   // an Object: the reading thread touches it (a plain class can't be registered from two threads)
        public new Panel.GetFunc? get = null;   // hides Object.get (): the name the drawers' code uses
        public Panel.BuildFunc? build = null;
        public Panel.BuildWindowFunc? build_window = null;   // a drawer that isn't a Live: build (win)
        public int interval = 2000;
        public int width = -1;
        public string css = "";
        public Panel.KeyFunc? on_key = null;
    }

    /* Each drawer's DRAWER (), by name; null for a name that isn't one. */
    public Spec? spec_of (string name) {
        switch (name) {
        case "audio": return Audiopanel.DRAWER ();
        case "battery": return Batterypanel.DRAWER ();
        case "bright": return Brightpanel.DRAWER ();
        case "bt": return Btpanel.DRAWER ();
        case "clock": return Clockpanel.DRAWER ();
        case "health": return Healthpanel.DRAWER ();
        case "idle": return Idlepanel.DRAWER ();
        case "media": return Mediapanel.DRAWER ();
        case "net": return Netpanel.DRAWER ();
        case "night": return Nightpanel.DRAWER ();
        case "updates": return Updatespanel.DRAWER ();
        case "vault": return Vaultpanel.DRAWER ();
        case "weather": return Weatherpanel.DRAWER ();
        default: return null;
        }
    }

    public class Drawers : Object {
        public delegate Spec? Module (string name);
        public delegate void Present (Panel.Panel win);

        public Gtk.Application app;
        public Panel.Panel? win = null;
        public string? name = null;
        public Gtk.CssProvider? style = null;
        Panel.Where? last = null;       // where the latest one opened, for one that opens itself again
        public string? wanted = null;   // the drawer whose first reading is on its way
        // The tests' seams: their own drawers, and windows that are built but never shown
        public Module module;
        public Present present;

        public Drawers (Gtk.Application app) {
            this.app = app;
            module = (n) => spec_of (n);
            present = (w) => w.open ();
            Vaultpanel.reopen = () => again (Vaultpanel.NAME);   // after its file chooser, which can't lie over a drawer
            Panel.drawer = true;   // a drawer's switches skip their on/off marks (Panel.switch)
        }

        /* Drawer `name` once more, where the last one was; one that's open stays. */
        void again (string name) {
            if (this.name != name && wanted != name)
                show (name, last);
        }

        /* Open drawer `name`, or close it if it's open. where: (x, monitor) to open it
         * under, from the bar's click; else under the pointer. */
        public void show (string name, Panel.Where? where = null) {
            if (name == this.name || name == wanted) {
                close ();
                return;
            }
            close ();
            var spec = module (name);   // its DRAWER (), afresh
            if (spec == null) {
                printerr ("drawers: there's no drawer called %s\n", name);
                return;
            }
            wanted = name;
            last = where;
            Panel.Where? at = where;
            new Thread<void> ("drawer-first", () => {
                Panel.Live.Fetched? data = spec.get != null ? Panel.Live.fetch (spec.get) : null;
                GLib.Idle.add (() => {
                    open (name, spec, data, at);
                    return Source.REMOVE;
                });
            });
        }

        void open (string name, Spec spec, Panel.Live.Fetched? data, Panel.Where? where) {
            if (wanted != name)   // closed, or another asked for, while it read
                return;
            wanted = null;
            if (spec.css != "") {
                style = new Gtk.CssProvider ();
                style.load_from_string (spec.css);
                Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
            }
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            box.add_css_class ("panel");
            Panel.KeyFunc? keys = null;
            if (spec.on_key != null)
                keys = (k) => spec.on_key (k);
            var w = new Panel.Panel (app, box, (owned) keys, name + "panel", where, () => close ());
            if (spec.get != null) {
                var live = new Panel.Live (() => spec.get (), (d) => spec.build (d), spec.interval, true, data);
                Theme.load ();
                live.set_size_request (spec.width < 0 ? Theme.SIZE["drawer"] : spec.width, -1);
                Panel.live = live;   // Panel.live, for its callbacks
                box.append (live);
            } else {
                box.append (spec.build_window (w));
            }
            Panel.closer = () => close ();
            win = w;
            this.name = name;
            present (w);
        }

        /* Close the open drawer (and forget one on its way). */
        public void close () {
            wanted = null;
            var w = win;
            win = null;
            name = null;
            if (w != null) {
                w.outside.destroy ();
                w.destroy ();
            }
            if (style != null) {
                Kit.remove_provider_for_display (Gdk.Display.get_default (), style);
                style = null;
            }
            Panel.closer = null;
        }
    }

    // ── What the drawers share besides panel.vala: labels, a value as text, and reading
    // a get ()'s data (a JSON object, as a Json.Node) ──

    /* The label, a line too long for it ending in …. */
    public Gtk.Label ell (Gtk.Label l) {
        l.ellipsize = Pango.EllipsizeMode.END;
        return l;
    }

    public delegate string Words ();
    public uint tick = 20;   // s, between two looks at the clock (the checks wait less)

    /* label says words (), and again as time goes by, for as long as it's there. The label
     * alone: a clock in a drawer's data would build the drawer again each minute, and its
     * list would go back to the top. */
    public void keep_saying (Gtk.Label label, owned Words words) {
        label.label = words ();
        var it = WeakRef (label);
        Timeout.add_seconds (tick, () => {
            var l = (Gtk.Label?) it.get ();
            if (l != null)
                l.label = words ();
            return l != null;
        });
    }

    /* A switch's place: what was asked of it ("on", "off") while that's under way, else how it is. */
    public bool asked (Json.Node? d, string key, bool now) {
        var said = text (at (d, "pending"), key);
        return said != "" ? said == "on" : now;
    }

    /* The label, wrapping: between words, and in one that's wider than the drawer. */
    public Gtk.Label wrapped (Gtk.Label l) {
        l.wrap = true;
        l.wrap_mode = Pango.WrapMode.WORD_CHAR;
        return l;
    }

    /* The widget, `top` px under what's above it. */
    public Gtk.Widget below (Gtk.Widget w, int top) {
        w.margin_top = top;
        return w;
    }

    /* To one decimal. */
    public double round1 (double x) {
        return double.parse (Common.fixed (x, 1));
    }

    /* Refresh the drawer's Live (Panel.live), if it has one. */
    public void refresh (int delay = 0, bool force = false) {
        if (Panel.live != null)
            Panel.live.refresh (force, false, delay);
    }

    public Json.Node node_of (Json.Object o) {
        var n = new Json.Node (Json.NodeType.OBJECT);
        n.set_object (o);
        return n;
    }

    public Json.Node array_node (Json.Array a) {
        var n = new Json.Node (Json.NodeType.ARRAY);
        n.set_array (a);
        return n;
    }

    public Json.Node none () {
        return new Json.Node (Json.NodeType.NULL);
    }

    public Json.Node strings (string[] list) {
        var a = new Json.Array ();
        foreach (var s in list)
            a.add_string_element (s);
        return array_node (a);
    }

    /* A JSON value as text: a string as it is, a number in its shortest form, and None,
     * True or False. */
    public string str (Json.Node? n) {
        if (n == null || n.is_null ())
            return "None";
        if (n.get_node_type () != Json.NodeType.VALUE)
            return Common.dumps (n);
        var t = n.get_value_type ();
        if (t == typeof (string))
            return n.get_string ();
        if (t == typeof (int64))
            return n.get_int ().to_string ();
        if (t == typeof (double))
            return Common.float_repr (n.get_double ());
        if (t == typeof (bool))
            return n.get_boolean () ? "True" : "False";
        return "";
    }

    /* d's member `key` (null when it isn't there). */
    public Json.Node? at (Json.Node? d, string key) {
        if (d == null || d.get_node_type () != Json.NodeType.OBJECT)
            return null;
        return d.get_object ().get_member (key);
    }

    /* The member as text (str ()); "" when it isn't there, or is null. */
    public string text (Json.Node? d, string key) {
        var n = at (d, key);
        return n == null || n.is_null () ? "" : str (n);
    }

    public bool flag (Json.Node? d, string key) {
        return Common.truthy (at (d, key));
    }

    /* A value as a number (0 when it isn't one). */
    public double num (Json.Node? n) {
        return Common.number (n) ?? 0;
    }

    public double number (Json.Node? d, string key) {
        return num (at (d, key));
    }

    public int64 whole (Json.Node? d, string key) {
        var n = at (d, key);
        if (n != null && n.get_node_type () == Json.NodeType.VALUE && n.get_value_type () == typeof (int64))
            return n.get_int ();
        return (int64) num (n);
    }

    /* The member's items (none when it isn't a list). */
    public Json.Node[] items (Json.Node? d, string key) {
        return Common.elements (at (d, key));
    }

    /* The list's item `i` as text ("" past its end). */
    public string nth (Json.Node? list, uint i) {
        var e = Common.elements (list);
        return i < e.length ? str (e[i]) : "";
    }
}
