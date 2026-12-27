/* The bar: hyppuccin's own, across the top of every screen. The
 * desktop draws it. It looks as DESIGN.md says: a frosted strip from edge to edge, the launcher
 * and the power button square at its ends. On the left, the workspaces and the name
 * of the app in use. On the right: what's playing, the status items, Settings, the tray,
 * and last the weather, the date and the time.
 *
 * What it shows comes from the bar's watchers (Bard.watchers). Each runs in a thread of
 * its own and hands its view over; the bar shows it on GTK's thread. A click opens a
 * drawer on the left button, does a quick action on the middle one and another on the
 * right. Scrolling changes a level. A status item's value slides out while the pointer
 * is on it.
 *
 * BarView is one screen's bar, a plain widget: the tests build it in a hidden window.
 * Bar is its layer window (with RICE_TEST_WINDOWS=1, an ordinary window of the tests'
 * kind), and Bars keeps one per screen and runs the watchers.
 *
 * A view is what a watcher hands over: a list of texts. The workspace buttons' view is
 * one text, their JSON object (Workspaces.buttons_json), as bard prints it. */
namespace Bar {
    // The status items, in the bar's order; rice.toml [bar] hides some, or keeps them behind ‹
    public const string[] STATUS = {"health", "upd", "idle", "night", "bright", "audio", "net", "bt", "bat", "notif", "vault"};   // the last is beside Settings
    public const int APP_LONGEST = 24;   // characters of the app's name
    public const string SETTINGS = "\xf3\xb0\x98\xae";   // U+F062E
    public const string MORE = "\xf3\xb0\x85\x81";       // U+F0141
    public const string POWER = "\xf3\xb0\x90\xa5";      // U+F0425
    public const string SINK = "@DEFAULT_AUDIO_SINK@";
    public const string SOURCE = "@DEFAULT_AUDIO_SOURCE@";

    /* The one duration (DESIGN.md → Motion), ms. */
    public int SLIDE () {
        Theme.load ();
        return (int) Math.round (Theme.MOTION * 1000);
    }

    /* The launcher's: the hyppuccin mug in the theme's colours (rice apply). */
    public string MUG () {
        return Path.build_filename (Theme.desktop_dir (), "mug.svg");
    }

    public string HYPR () {
        return Path.build_filename (Common.root (), "hypr/scripts");
    }

    public string POPUP () {
        return Path.build_filename (HYPR (), "popup.sh");
    }

    /* A hyppuccin program and its words: bin/<stem>. */
    public string[] here (string stem, string[] args = {}) {
        string[] argv = {Path.build_filename (Common.root (), "bin", stem)};
        foreach (var a in args)
            argv += a;
        return argv;
    }

    // The drawer a left click opens (the desktop's drawers): asked again, it closes.
    const string[] DRAWERS = {"idle", "idle", "night", "night", "health", "health", "upd", "updates",
                              "bat", "battery", "bright", "bright", "audio", "audio", "net", "net", "bt", "bt", "vault", "vault",
                              "clock", "clock", "weather", "weather", "media", "media"};

    /* A status item's name → its drawer (the clock, the weather and media too). */
    public HashTable<string, string> DRAWER_OF () {
        var t = new HashTable<string, string> (str_hash, str_equal);
        for (var i = 0; i + 1 < DRAWERS.length; i += 2)
            t[DRAWERS[i]] = DRAWERS[i + 1];
        return t;
    }

    /* What a click does besides: "1" the left button, "2" the middle, "3" the right;
     * "up" and "down" the wheel. */
    public class Action : Object {
        public string name;
        public string button;
        public string[] argv;

        public Action (string name, string button, string[] argv) {
            this.name = name;
            this.button = button;
            this.argv = argv;
        }
    }

    public Action[] ACTIONS () {
        var sysupdate = Path.build_filename (HYPR (), "sysupdate.sh");
        return {
            new Action ("idle", "2", here ("idle", {"toggle"})),
            new Action ("idle", "3", here ("idle", {"hour"})),
            new Action ("night", "2", here ("nightlight", {"toggle"})),
            new Action ("night", "up", here ("nightlight", {"warmer"})),
            new Action ("night", "down", here ("nightlight", {"cooler"})),
            new Action ("health", "2", {POPUP (), "sysmon", "System monitor", "btop"}),
            new Action ("upd", "2", {POPUP (), "sysupdate", "System update", sysupdate}),
            new Action ("upd", "3", here ("updates", {"check"})),
            new Action ("bright", "2", here ("brightness", {"preset"})),
            new Action ("bright", "3", here ("brightness", {"sync"})),
            new Action ("bright", "up", here ("brightness", {"up"})),
            new Action ("bright", "down", here ("brightness", {"down"})),
            new Action ("audio", "2", {"wpctl", "set-mute", SINK, "toggle"}),
            new Action ("audio", "3", {"wpctl", "set-mute", SOURCE, "toggle"}),
            new Action ("audio", "up", {"wpctl", "set-volume", "-l", "1", SINK, "5%+"}),
            new Action ("audio", "down", {"wpctl", "set-volume", SINK, "5%-"}),
            new Action ("net", "2", {"kitty", "-e", "nmtui"}),
            new Action ("bt", "2", {"kitty", "-e", "bluetoothctl"}),
            new Action ("bt", "3", {"sh", "-c", "if bluetoothctl show | grep -q 'Powered: yes'; then bluetoothctl power off; "
                                                + "else bluetoothctl power on; fi"}),
            new Action ("vault", "2", here ("vault", {"lock"})),
            new Action ("notif", "1", here ("notifications", {"show"})),
            new Action ("notif", "3", here ("notifications", {"dnd", "toggle"})),
            new Action ("media", "2", here ("media", {"ctl", "play-pause"})),
            new Action ("media", "3", here ("media", {"ctl", "next"})),
            new Action ("prev", "1", here ("media", {"ctl", "previous"})),
            new Action ("play", "1", here ("media", {"ctl", "play-pause"})),
            new Action ("next", "1", here ("media", {"ctl", "next"})),
            new Action ("settings", "1", {Path.build_filename (Environment.get_home_dir (), ".local/bin/rice-settings")}),
            new Action ("ws", "up", {"hyprctl", "dispatch", "hl.dsp.focus({ workspace = 'e-1' })"}),
            new Action ("ws", "down", {"hyprctl", "dispatch", "hl.dsp.focus({ workspace = 'e+1' })"})
        };
    }

    /* What `button` starts on `name` (ACTIONS), or null. */
    public string[]? action (string name, string button) {
        foreach (var a in ACTIONS ())
            if (a.name == name && a.button == button)
                return a.argv;
        return null;
    }

    /* A view's class (a name, or names split by spaces) as a list. */
    public string[] classes (string? cls) {
        string[] found = {};
        if (cls == null)
            return found;
        foreach (var c in cls.split_set (" \t\n"))
            if (c != "")
                found += c;
        return found;
    }

    /* rice.toml [bar]'s list `key` (hidden, collapsed): its texts. */
    public string[] names_in (Json.Object settings, string key) {
        string[] found = {};
        var node = settings.get_member (key);
        if (node == null || node.get_node_type () != Json.NodeType.ARRAY)
            return found;
        foreach (var e in node.get_array ().get_elements ())
            if (e.get_value_type () == typeof (string))
                found += e.get_string ();
        return found;
    }

    public delegate void Clicked (uint button, double? x);
    public delegate void Scrolled (string direction);

    /* fn (button, x) when widget is clicked: 1 the left button, 2 the middle, 3 the
     * right; x where, across its window (a drawer opens under it). */
    public void on_click (Gtk.Widget widget, owned Clicked fn) {
        var g = new Gtk.GestureClick ();
        g.button = 0;
        g.pressed.connect ((gesture, n, x, y) => {
            var w = gesture.get_widget ();
            var root = w.get_root ();
            Graphene.Point p = {0, 0};
            var ok = root != null && w.compute_point ((Gtk.Widget) root, Graphene.Point () { x = (float) x, y = (float) y },
                                                      out p);
            if (ok)
                fn (gesture.get_current_button (), (double) p.x);
            else
                fn (gesture.get_current_button (), null);
        });
        widget.add_controller (g);
    }

    /* fn ("up" | "down") for each step of the wheel over widget. */
    public void on_scroll (Gtk.Widget widget, owned Scrolled fn) {
        var c = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL
                                               | Gtk.EventControllerScrollFlags.DISCRETE);
        c.scroll.connect ((dx, dy) => {
            fn (dy < 0 ? "up" : "down");
            return true;
        });
        widget.add_controller (c);
    }

    /* Slide revealer's child out while the pointer is on widget. */
    public void on_hover (Gtk.Widget widget, Gtk.Revealer revealer) {
        var m = new Gtk.EventControllerMotion ();
        m.enter.connect ((x, y) => revealer.set_reveal_child (true));
        m.leave.connect (() => revealer.set_reveal_child (false));
        widget.add_controller (m);
    }

    public Gtk.Revealer revealer (Gtk.Widget child,
                                  Gtk.RevealerTransitionType towards = Gtk.RevealerTransitionType.SLIDE_RIGHT) {
        var r = new Gtk.Revealer ();
        r.child = child;
        r.transition_type = towards;
        r.transition_duration = SLIDE ();
        return r;
    }

    Gtk.Box box_of (string[] css) {
        var b = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        foreach (var c in css)
            b.add_css_class (c);
        return b;
    }

    /* What a click (button "1", "2", "3") or a scroll ("up", "down") on `name` asks for;
     * x: where across its bar (null: not known). */
    public delegate void Act (string name, string button, double? x);

    /* What a bar's parts are asked: Act, in an object of its own. A bar is built again for each
     * screen that comes or goes, and a callback that kept the bar would keep it for good. So
     * the parts' callbacks are made in static functions, and keep only this. */
    public class Asked : Object {
        public Act act;

        public Asked (owned Act act) {
            this.act = (owned) act;
        }

        /* A click on w asks for name: by the button that was used, or as if by `always`. */
        public static void click (Asked asked, Gtk.Widget w, string name, bool with_x = false, string? always = null) {
            var button = always;   // a parameter isn't there any more when the click comes
            on_click (w, (b, x) => asked.act (name, button ?? b.to_string (), with_x ? x : null));
        }

        /* The wheel over w asks for name. */
        public static void scroll (Asked asked, Gtk.Widget w, string name) {
            on_scroll (w, (d) => asked.act (name, d, null));
        }
    }

    /* A status item: its glyph, and its value sliding out on hover. */
    public class Status : Gtk.Box {
        public Gtk.Label glyph;
        public Gtk.Label value;
        public Gtk.Revealer slide;

        public Status (string name, Asked asked) {
            add_css_class ("status-item");
            add_css_class (name);
            overflow = Gtk.Overflow.HIDDEN;   // a critical battery's red fill keeps the item's corners
            visible = false;   // until its watcher speaks
            glyph = Kit.label ("", {"glyph"}, 0.5f);
            value = Kit.label ("", {"value"}, 0.5f);
            slide = revealer (value);
            append (glyph);
            append (slide);
            on_hover (this, slide);
            Asked.click (asked, this, name, true);
            if (action (name, "up") != null || action (name, "down") != null)
                Asked.scroll (asked, this, name);
        }

        public new void show (string icon, string text, string cls) {
            set_visible (icon != "" || text != "");   // nothing to say (no updates waiting): not there
            var state = classes (cls);
            glyph.set_markup (icon);
            string[] g = {"glyph"};
            string[] v = {"value"};
            foreach (var c in state) {
                g += c;
                v += c;
            }
            glyph.set_css_classes (g);
            value.set_markup (text);
            value.set_css_classes (v);
        }
    }

    /* One screen's bar: the launcher, the bar's parts, the power button.
     * act (name, button, x) does what a click asks (Bars.act); update (name, view) shows
     * a watcher's view. */
    public class BarView : Gtk.Box {
        Asked asked;
        public HashTable<string, Status> status = new HashTable<string, Status> (str_hash, str_equal);
        public HashTable<string, Gtk.Label> ws = new HashTable<string, Gtk.Label> (str_hash, str_equal);
        public string[] ws_names = {};   // ws's keys, in the bar's order
        public Gtk.Label? app = null;   // the name of the app in use
        public Gtk.Label time;
        public Gtk.Label date;
        public Gtk.Label? weather = null;
        public Gtk.Box? media = null;
        public Gtk.Label now;
        public HashTable<string, Gtk.Label> player = new HashTable<string, Gtk.Label> (str_hash, str_equal);
        public Gtk.Revealer? more = null;
        public Gtk.Box tray;

        public BarView (owned Act act, Json.Object settings) {
            var hidden = names_in (settings, "hidden");
            var collapsed = names_in (settings, "collapsed");
            asked = new Asked ((owned) act);
            add_css_class ("strip");
            Theme.load ();

            var launcher = box_of ({"end", "launcher"});   // a square, however wide the screen
            launcher.hexpand = false;
            launcher.set_size_request (Theme.BAR_HEIGHT, -1);
            var mug = new Gtk.Image.from_file (MUG ());
            mug.pixel_size = Theme.TYPE["large"];
            mug.hexpand = true;
            mug.halign = Gtk.Align.CENTER;
            launcher.append (mug);
            launcher.set_tooltip_text ("App drawer");
            Asked.click (asked, launcher, "launcher");
            var power = Kit.label (POWER, {"end", "power"}, 0.5f);
            power.set_size_request (Theme.BAR_HEIGHT, -1);
            power.set_tooltip_text ("Power menu");
            Asked.click (asked, power, "power");

            var bar = new Gtk.CenterBox ();
            bar.add_css_class ("bar");
            bar.hexpand = true;
            var left = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            left.append (workspaces_part ());
            if (!("app" in hidden)) {
                app = Kit.label ("", {"app"}, 0.5f);
                app.visible = false;   // until a window is in use
                left.append (app);
            }
            bar.set_start_widget (left);
            var right = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            if (!("media" in hidden))
                right.append (media_part ());
            right.append (status_part (hidden, collapsed));
            var control = Kit.label (SETTINGS, {"control"}, 0.5f);
            control.set_tooltip_text ("Settings");
            Asked.click (asked, control, "settings");
            right.append (control);
            tray = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);   // Tray.Tray fills it; its icons are s apart (bar_css)
            tray.add_css_class ("part");
            tray.add_css_class ("tray");
            tray.visible = false;
            if (!("tray" in hidden))
                right.append (tray);
            right.append (time_part (hidden));
            bar.set_end_widget (right);

            append (launcher);
            append (bar);
            append (power);
        }

        // ── the parts ──

        Gtk.Box workspaces_part () {
            var part = box_of ({"part", "left"});
            string[] names = {};
            foreach (var n in Workspaces.ALL)
                names += n.to_string ();
            names += "special";
            foreach (var n in names) {
                var b = Kit.label ("", {"ws"}, 0.5f);
                b.set_visible (false);   // until the watcher says it's there
                Asked.click (asked, b, "ws-" + n, false, "1");
                ws[n] = b;
                part.append (b);
            }
            ws_names = names;
            Asked.scroll (asked, part, "ws");
            return part;
        }

        Gtk.Box time_part (string[] hidden) {
            var part = box_of ({"part", "time"});
            weather = null;
            if (!("weather" in hidden)) {
                weather = Kit.label ("", {"weather"}, 0.5f);
                Asked.click (asked, weather, "weather", true);
                part.append (weather);
            }
            var group = box_of ({"clock", "clock-group"});
            date = Kit.label ("", {"clock", "date"}, 0.5f);
            time = Kit.label ("", {"clock", "time"}, 0.5f);
            group.append (date);
            group.append (time);
            Asked.click (asked, group, "clock", true);
            part.append (group);
            return part;
        }

        Gtk.Box media_part () {
            media = box_of ({"part", "media"});
            media.visible = false;
            now = Kit.label ("", {"now"}, 0.5f);
            Asked.click (asked, now, "media", true);
            var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            string[,] players = {{"prev", Media.PREV, "Previous"}, {"play", Media.PLAY, "Play"},
                                 {"next", Media.NEXT, "Next"}};
            for (var i = 0; i < players.length[0]; i++) {
                var name = players[i, 0];
                var b = Kit.label (players[i, 1], {"player", name}, 0.5f);
                b.set_tooltip_text (players[i, 2]);
                Asked.click (asked, b, name, false, "1");
                player[name] = b;
                buttons.append (b);
            }
            var slide = revealer (buttons);
            media.append (now);
            media.append (slide);
            on_hover (media, slide);
            return media;
        }

        Gtk.Box status_part (string[] hidden, string[] collapsed) {
            var part = box_of ({"part", "status"});
            string[] shown = {};
            foreach (var n in STATUS)
                if (!(n in hidden))
                    shown += n;
            string[] behind = {};
            foreach (var n in shown)
                if (n in collapsed)
                    behind += n;
            foreach (var n in shown)
                status[n] = new Status (n, asked);
            if (behind.length > 0) {
                // [bar] collapsed: they wait behind ‹ and slide out to its left when it's clicked
                var group = box_of ({"more-group"});
                var b = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                foreach (var n in behind)
                    b.append (status[n]);
                more = revealer (b, Gtk.RevealerTransitionType.SLIDE_LEFT);
                var m = Kit.label (MORE, {"more"}, 0.5f);
                m.set_tooltip_text ("More icons");
                slides (m, more);
                group.append (more);
                group.append (m);
                part.append (group);
            }
            foreach (var n in shown)
                if (!(n in behind))
                    part.append (status[n]);
            return part;
        }

        /* A left click on w slides r's child out, or back. */
        static void slides (Gtk.Widget w, Gtk.Revealer r) {
            on_click (w, (button, x) => {
                if (button == 1)
                    r.set_reveal_child (!r.get_reveal_child ());
            });
        }

        // ── what the watchers say ──

        static string at (string[] view, int i) {
            return i < view.length && view[i] != null ? view[i] : "";
        }

        public void update (string name, string[] view) {
            if (name == "workspaces") {
                show_buttons (at (view, 0));
            } else if (name == "app" && app != null) {
                app.set_text (Common.trunc (at (view, 0), APP_LONGEST));
                app.set_visible (at (view, 0) != "");   // an empty workspace: no app
            } else if (name == "clock") {
                time.set_text (at (view, 0));
                date.set_text (at (view, 1));
            } else if (name == "weather" && weather != null) {
                weather.set_markup (at (view, 0));
                string[] css = {"weather"};
                foreach (var c in classes (at (view, 1)))
                    css += c;
                weather.set_css_classes (css);
            } else if (name == "media" && media != null) {
                var text = at (view, 0);
                var state = classes (at (view, 2));
                media.set_visible (text != "");   // nothing plays: media gives no text
                now.set_markup (text);
                string[] css = {"now"};
                foreach (var c in state)
                    css += c;
                now.set_css_classes (css);
                var playing = "playing" in state;
                player["play"].set_markup (playing ? Media.PAUSE : Media.PLAY);
                player["play"].set_tooltip_text (playing ? "Pause" : "Play");
            } else if (name in status) {
                status[name].show (at (view, 0), at (view, 1), at (view, 2));
            }
        }

        /* The workspace buttons, from their JSON object ({"1": {"text", "class",
         * "tooltip"}, …, "special": …}). */
        void show_buttons (string json) {
            Json.Object? all = null;
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (json);
                var root = parser.get_root ();
                if (root != null && root.get_node_type () == Json.NodeType.OBJECT)
                    all = root.get_object ();
            } catch (Error e) {
            }
            foreach (var n in ws_names) {
                var b = ws[n];
                Json.Object? data = null;
                var node = all != null ? all.get_member (n) : null;
                if (node != null && node.get_node_type () == Json.NodeType.OBJECT)
                    data = node.get_object ();
                var text = member_text (data, "text") ?? "";
                b.set_text (text);
                b.set_visible (text != "");
                string[] css = {"ws"};
                foreach (var c in class_of (data))
                    if (c != "empty")
                        css += c;
                b.set_css_classes (css);
                b.set_tooltip_text (member_text (data, "tooltip"));
            }
        }

        static string? member_text (Json.Object? data, string key) {
            var node = data != null ? data.get_member (key) : null;
            return node != null && node.get_value_type () == typeof (string) ? node.get_string () : null;
        }

        /* A button's class: a list of names, or names split by spaces. */
        static string[] class_of (Json.Object? data) {
            var node = data != null ? data.get_member ("class") : null;
            if (node == null)
                return {};
            if (node.get_node_type () == Json.NodeType.ARRAY) {
                string[] found = {};
                foreach (var e in node.get_array ().get_elements ())
                    if (e.get_value_type () == typeof (string))
                        foreach (var c in classes (e.get_string ()))
                            found += c;
                return found;
            }
            return node.get_value_type () == typeof (string) ? classes (node.get_string ()) : new string[0];
        }
    }

    /* A screen's bar window: a see-through top layer across the screen, from edge to
     * edge. Hyprland keeps windows off it: the room it asks for is bar.height, so
     * windows start a gap below it. What's behind its frosted
     * parts is blurred: they ask for that themselves. With RICE_TEST_WINDOWS=1 it's an
     * ordinary window, the tests' kind, never a layer. */
    public class Bar : Gtk.Window {
        public bool layered = !Kit.test_windows ();
        public int zone;   // the room it asks for: bar.height

        public Bar (Gtk.Application? app, Gdk.Monitor? monitor, Gtk.Widget view) {
            Object (application: app);
            add_css_class ("bar-window");
            Theme.load ();
            zone = Theme.BAR_HEIGHT;
            if (layered) {
                GtkLayerShell.init_for_window (this);
                GtkLayerShell.set_namespace (this, "bar");
                GtkLayerShell.set_layer (this, GtkLayerShell.Layer.TOP);
                GtkLayerShell.set_monitor (this, monitor);
                foreach (var edge in new GtkLayerShell.Edge[] {GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.LEFT,
                                                               GtkLayerShell.Edge.RIGHT})
                    GtkLayerShell.set_anchor (this, edge, true);
                GtkLayerShell.set_exclusive_zone (this, zone);
                GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.NONE);
            }
            set_default_size (-1, Theme.BAR_HEIGHT);
            set_child (view);
        }
    }

    /* (the time, the date) of t as the bar shows them (rice.toml [bar]). */
    public string[] clock_view (Json.Object settings, DateTime t) {
        var h24_node = settings.get_member ("clock_24h");
        var h24 = !(h24_node != null && h24_node.get_value_type () == typeof (bool) && !h24_node.get_boolean ());
        var seconds = Common.truthy (settings.get_member ("clock_seconds"));
        var fmt = (h24 ? "%H:%M" : "%I:%M") + (seconds ? ":%S" : "") + (h24 ? "" : " %p");
        return {t.format (fmt), t.format ("%a %d %b")};
    }

    public delegate void OpenMenu (string name);
    public delegate void OpenDrawer (string name, Panel.Where? where);
    public delegate void Spawn (string[] argv);
    public delegate void Background (owned Kit.Callback fn);
    public delegate void ShowLater (string name, string[] view);
    public delegate void Click (int ws) throws Error;
    public delegate string Buttons ();

    /* A screen's bar: its window (null in a test) and its view. */
    public class Shown : Object {
        public Gtk.Window? win;
        public BarView view;

        public Shown (Gtk.Window? win, BarView view) {
            this.win = win;
            this.view = view;
        }
    }

    /* A watcher's last view. */
    class Last : Object {
        public string[] view;

        public Last (string[] view) {
            this.view = view;
        }
    }

    bool same (string[] a, string[] b) {
        if (a.length != b.length)
            return false;
        for (var i = 0; i < a.length; i++)
            if (a[i] != b[i])
                return false;
        return true;
    }

    /* Every screen's bar, and the watchers that feed them. open_menu (name) opens one of
     * the desktop's menus (the launcher, the power button); open_drawer (name, where) one
     * of its drawers, under where: (x, the screen). */
    public class Bars : Object {
        public Gtk.Application? app = null;
        public OpenMenu open_menu;
        public OpenDrawer open_drawer;
        public Json.Object settings;
        public string[] hidden;
        HashTable<string, Last> last = new HashTable<string, Last> (str_hash, str_equal);
        public GenericArray<Shown> windows = new GenericArray<Shown> ();
        public bool hidden_now = false;   // focus mode: desktop hide bar
        public Tray.Tray? tray = null;
        public ListModel? monitors = null;
        // What a click starts, how work goes off GTK's thread, how its result comes back,
        // a workspace button's click and the buttons as they are: the tests note them
        public Spawn spawn = Common.spawn;
        public Background background;
        public ShowLater show_later;
        public Click click = Workspaces.click;
        public Buttons buttons;

        /* The whole bar: a window on each screen, the clock, the watchers, the tray; a
         * poke (Common.bar_signal) shows what's new. */
        public Bars (Gtk.Application app, owned OpenMenu open_menu, owned OpenDrawer open_drawer) {
            this.bare ((owned) open_menu, (owned) open_drawer);
            this.app = app;
            if (!("tray" in hidden)) {
                try {
                    tray = new Tray.Tray ();
                } catch (Error e) {
                    warning ("The tray couldn't start: %s", e.message);
                }
            }
            var style = new Gtk.CssProvider ();
            style.load_from_string (Kit.bar_css ());
            Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
            monitors = Gdk.Display.get_default ().get_monitors ();
            monitors.items_changed.connect (() => screens ());
            screens ();
            tick ();
            watch ();
            listen ();
        }

        /* Its parts without anything started: no windows, watchers, tray or signal (for
         * the tests). */
        public Bars.bare (owned OpenMenu open_menu, owned OpenDrawer open_drawer) {
            this.open_menu = (owned) open_menu;
            this.open_drawer = (owned) open_drawer;
            settings = Common.bar_settings ();
            hidden_now = focus_mode ();   // started again (a new theme, an update) while it's on
            hidden = names_in (settings, "hidden");
            background = (fn) => {
                new Thread<void> (null, () => fn ());
            };
            show_later = (name, view) => {
                string[] v = view;
                var n = name;
                Idle.add (() => update (n, v));
            };
            buttons = () => Workspaces.buttons_json (Workspaces.buttons ());
        }

        /* Whether focus mode is on: hypr/scripts/focus.sh keeps this file while it is. */
        bool focus_mode () {
            var its = Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") ?? "";
            return its != "" && FileUtils.test (Path.build_filename (Common.RUNTIME_DIR (), "hypr", its, "focus-mode"), FileTest.EXISTS);
        }

        /* Common.bar_signal pokes it: everything that's polled shows what's new now. The
         * handler first, then the pid out: an early poke must not end it. */
        public void listen () {
            Unix.signal_add (Posix.Signal.USR1, poke);
            try {
                Common.write_atomic (Common.BAR_PID (), "%d".printf ((int) Posix.getpid ()));
            } catch (FileError e) {
                warning ("%s", e.message);
            }
        }

        /* A bar on each screen there is now. */
        public void screens () {
            foreach (var s in windows.data)
                if (s.win != null)
                    s.win.destroy ();
            windows = new GenericArray<Shown> ();
            var list = monitors ?? Gdk.Display.get_default ().get_monitors ();
            for (uint i = 0; i < list.get_n_items (); i++) {
                var screen = (Gdk.Monitor) list.get_item (i);
                var view = new BarView ((name, button, x) => act (name, button, x, screen), settings);
                foreach (var name in last.get_keys ())
                    view.update (name, last[name].view);
                var win = new Bar (app, screen, view);
                if (!hidden_now)
                    win.present ();
                windows.add (new Shown (win, view));
            }
            if (tray != null) {
                Gtk.Box[] boxes = {};
                foreach (var s in windows.data)
                    boxes += s.view.tray;
                tray.attach (boxes);
            }
        }

        /* Every bar shown, or hidden: then its room is the windows' (focus mode). A
         * screen plugged in meanwhile gets its bar hidden too. */
        public void shown (bool on) {
            hidden_now = !on;
            foreach (var s in windows.data)
                if (s.win != null)
                    s.win.set_visible (on);
        }

        /* A watcher's view, on GTK's thread: every bar shows it. */
        public bool update (string name, string[] view) {
            var was = last[name];
            if (was == null || !same (was.view, view)) {
                last[name] = new Last (view);
                foreach (var s in windows.data)
                    s.view.update (name, view);
            }
            return Source.REMOVE;
        }

        /* A watcher's view, from its thread, shown on GTK's (Bard.Deliver). */
        public Common.Show @out (string name) {
            var n = name;
            return (view) => {
                string[] v = view;
                Idle.add (() => update (n, v));
            };
        }

        public void watch () {
            var found = Bard.watchers (@out);
            found.add (new Bard.Entry ("weather", Bard.polled ("weather", Weather.view, 900, @out ("weather"))));
            foreach (var e in found.data) {
                if (e.name in hidden)
                    continue;
                var entry = e;
                new Thread<void> (entry.name, () => Bard.keep_running (entry.name, entry.run));
            }
        }

        /* The clock: shown now, then again at the next second or minute. */
        public bool tick () {
            var now = new DateTime.now_local ();
            update ("clock", clock_view (settings, now));
            Timeout.add (until_next (now, Common.truthy (settings.get_member ("clock_seconds"))), tick);
            return Source.REMOVE;
        }

        /* ms until the clock says something new, 5 s at most: a timer stands still while
         * the computer sleeps, and the time doesn't. */
        internal static int until_next (DateTime now, bool seconds) {
            var ms = now.get_microsecond () / 1000;
            return (seconds ? 1000 - ms : (60 - now.get_second ()) * 1000 - ms).clamp (1, 5000);
        }

        public bool poke () {
            Bard.wake ();
            background (() => show_later ("workspaces", {buttons ()}));
            return Source.CONTINUE;
        }

        /* What a click ("1", "2", "3") or a scroll ("up", "down") on `name` asks for. x:
         * where across its bar it was, so a drawer opens under it. */
        public void act (string name, string button, double? x = null, Gdk.Monitor? screen = null) {
            var drawers = DRAWER_OF ();
            var drawer = drawers[name];
            if (button == "1" && drawer != null) {
                Theme.load ();
                if (x != null && screen != null) {
                    double at = (double) x;
                    open_drawer (drawer, Panel.Where () { x = at, monitor = screen });
                } else
                    open_drawer (drawer, null);
            } else if (name == "launcher" || name == "power") {
                if (button == "1")
                    open_menu (name == "launcher" ? "apps" : "power");
            } else if (name.has_prefix ("ws-")) {
                var n = name.substring (3);
                if (n == "special") {
                    spawn (here ("workspaces", {"special"}));
                } else {   // another workspace: go there; the active one: its next layout
                    background (() => {
                        try {
                            click (int.parse (n));
                            show_later ("workspaces", {buttons ()});
                        } catch (Error e) {
                            warning ("%s", e.message);
                        }
                    });
                }
            } else if (name == "weather" && button == "3") {   // look again now
                Weather.load ();
                Common.remove (Weather.CACHE);
                Bard.wake_event ("weather").set ();
            } else {
                var argv = action (name, button);
                if (argv != null)
                    spawn (argv);
            }
        }

        /* The desktop ends: no one is to poke it now, and the tray's names go. */
        public void stop () {
            Common.remove (Common.BAR_PID ());
            if (tray != null)
                tray.close ();
        }
    }
}
