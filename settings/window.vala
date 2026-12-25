/* The Settings window: the page list, the sidebar's tabs, the pills
 * that switch between a tab's pages, and what happens on the way out.
 *
 * The pages' naming scheme: settings/pages/STEM.vala, `namespace PageStem` (CamelCase
 * of the stem: a11y → PageA11y, health_check → PageHealthCheck, home_cleanup →
 * PageHomeCleanup, input_devices → PageInputDevices, thememaker → PageThememaker),
 * its functions in snake_case; a page builder is
 * a Window.Build: `Gtk.Widget NAME_page (Window.Window win) throws GLib.Error`. Flat
 * names, so that no page's namespace hides one of the desktop's (Weather, Shortcuts). */
namespace Window {
    public delegate Gtk.Widget Build (Window win) throws GLib.Error;   // build (window) → the page's widget

    /* Ctrl+Z alone (not with Shift, Alt or Super). */
    bool ctrl_z (uint keyval, Gdk.ModifierType state) {
        var mods = state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK
                            | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK);
        return (keyval == Gdk.Key.z || keyval == Gdk.Key.Z) && mods == Gdk.ModifierType.CONTROL_MASK;
    }

    public class Page : Object {
        public string id;
        public string title;
        public Build build;

        public Page (string id, string title, owned Build build) {
            this.id = id;
            this.title = title;
            this.build = (owned) build;
        }
    }

    public class Tab : Object {
        public string id;
        public string icon;
        public string title;
        public string[] pages;

        public Tab (string id, string icon, string title, string[] pages) {
            this.id = id;
            this.icon = icon;
            this.title = title;
            this.pages = pages;
        }
    }

    Page[]? pages_made = null;

    public Page[] PAGES () {
        if (pages_made != null)
            return pages_made;
        Page[] p = {
            new Page ("appearance", "Appearance", PageAppearance.appearance_page),
            new Page ("thememaker", "Theme maker", PageThememaker.theme_maker_page),
            new Page ("bar", "Bar", PageBar.bar_page),
            new Page ("launcher", "Launcher", PageLauncher.launcher_page),
            new Page ("defaults", "Default apps", PageDefaultApps.default_apps_page),
            new Page ("input", "Input devices", PageInputDevices.input_page),
            new Page ("shortcuts", "Desktop", PageShortcuts.desktop_page),
            new Page ("kitty", "kitty", PageShortcuts.kitty_page),
            new Page ("tmux", "tmux", PageShortcuts.tmux_page),
            new Page ("nvim", "Neovim", PageShortcuts.nvim_page),
            new Page ("a11y", "Accessibility", PageA11y.a11y_page),
            new Page ("weather", "Weather", PageWeather.weather_page),
            new Page ("displays", "Displays", PageDisplays.displays_page),
            new Page ("graphics", "Graphics", PageGraphics.graphics_page),
            new Page ("power", "Power", PagePower.power_page),
            new Page ("security", "Security", PageSecurity.security_page),
            new Page ("repos", "Repositories", PageRepos.repos_page),
            new Page ("cleanup", "Home cleanup", PageHomeCleanup.home_cleanup_page),
            new Page ("health", "Health check", PageHealthCheck.health_check_page),
            new Page ("printing", "Printing", PagePrinting.page)
        };
        p += new Page ("nightlight", "Night light", PageDisplays.nightlight_page);
        p += new Page ("sound", "Sound", PageSound.sound_page);
        p += new Page ("wifi", "Wi-Fi & VPN", PageNetwork.wifi_page);
        p += new Page ("bluetooth", "Bluetooth", PageNetwork.bluetooth_page);
        p += new Page ("user", "User", PageUser.user_page);
        p += new Page ("about", "About", PageAbout.about_page);
        pages_made = p;
        return p;
    }

    HashTable<string, Page>? page_by_id = null;

    public HashTable<string, Page> PAGE () {
        if (page_by_id == null) {
            page_by_id = new HashTable<string, Page> (str_hash, str_equal);
            foreach (var p in PAGES ())
                page_by_id[p.id] = p;
        }
        return page_by_id;
    }

    // The sidebar: one tab per area. A tab with more than one page switches between them
    // with the pills above the page, and remembers the one it showed last. Pages keep their
    // ids, so `rice-settings graphics` still opens Graphics (in Displays); a tab's id opens
    // its first page.
    Tab[]? tabs_made = null;

    public Tab[] TABS () {
        if (tabs_made != null)
            return tabs_made;
        Tab[] all = {
            new Tab ("appearance", "\xf3\xb0\x8f\x98", "Appearance", {"appearance", "thememaker"}),        // U+F03D8
            new Tab ("desktop", "\xf3\xb1\x94\x93", "Desktop", {"bar", "launcher", "weather"}),            // U+F1513
            new Tab ("defaults", "\xf3\xb0\x8f\x8b", "Default apps", {"defaults"}),                       // U+F03CB
            new Tab ("input", "\xf3\xb0\x8c\x8c", "Input devices", {"input"}),                             // U+F030C
            new Tab ("shortcuts", "\xf3\xb0\x98\xb3", "Shortcuts", {"shortcuts", "kitty", "tmux", "nvim"}), // U+F0633
            new Tab ("a11y", "\xf3\xb0\x96\xa4", "Accessibility", {"a11y"}),                               // U+F05A4
            new Tab ("displays", "\xf3\xb0\x8d\xb9", "Displays", {"displays", "graphics", "nightlight"}),   // U+F0379
            new Tab ("sound", "\xf3\xb0\x95\xbe", "Sound", {"sound"}),                                     // U+F057E
            new Tab ("network", "\xf3\xb0\x96\xa9", "Network", {"wifi", "bluetooth"}),                     // U+F05A9
            new Tab ("power", "\xf3\xb0\x90\xa5", "Power", {"power"}),                                     // U+F0425
            new Tab ("system", "\xf3\xb0\xa2\xbb", "System", {"security", "repos", "cleanup", "health", "printing"}),   // U+F08BB
            new Tab ("user", "\xf3\xb0\x80\x89", "User", {"user"}),                                        // U+F0009
            new Tab ("about", "\xf3\xb0\x8b\xbd", "About", {"about"})                                      // U+F02FD
        };
        Tab[] kept = {};
        foreach (var t in all) {
            string[] there = {};
            foreach (var p in t.pages)
                if (PAGE ().contains (p))
                    there += p;
            if (there.length > 0)
                kept += new Tab (t.id, t.icon, t.title, there);
        }
        tabs_made = kept;
        return kept;
    }

    HashTable<string, Tab>? tab_by_id = null;
    HashTable<string, Tab>? tab_of_page = null;

    public HashTable<string, Tab> TAB () {
        if (tab_by_id == null) {
            tab_by_id = new HashTable<string, Tab> (str_hash, str_equal);
            foreach (var t in TABS ())
                tab_by_id[t.id] = t;
        }
        return tab_by_id;
    }

    public HashTable<string, Tab> TAB_OF () {
        if (tab_of_page == null) {
            tab_of_page = new HashTable<string, Tab> (str_hash, str_equal);
            foreach (var t in TABS ())
                foreach (var p in t.pages)
                    tab_of_page[p] = t;
        }
        return tab_of_page;
    }

    /* where the page's own name repeats the tab's */
    public string? PILL_NAMES (string page_id) {
        switch (page_id) {
        case "appearance":
            return "Look";
        case "displays":
            return "Screens";
        default:
            return null;
        }
    }

    /* Before the window goes away (close, Esc, a signal): never leave Hyprland in the
     * key-capture submap (it has no normal binds), undo an unconfirmed display change,
     * and apply a change that's still waiting. */
    public void cleanup () {
        if (Panel.sh ({"hyprctl", "submap"}, true).strip () == "rice-capture")
            Core.submap ("reset");
        PageDisplays.revert ();
        if (Core.applier != null)
            Core.applier.flush ();
    }

    /* The first Live view in a widget tree, or null. */
    public Panel.Live? find_live (Gtk.Widget w) {
        if (w is Panel.Live)
            return (Panel.Live) w;
        for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ()) {
            var f = find_live (c);
            if (f != null)
                return f;
        }
        return null;
    }

    /* A key a page sees first (a Shortcuts page recording a shortcut, Esc included):
     * true when it took it. */
    public delegate bool KeyHook (uint keyval, uint keycode, Gdk.ModifierType state);

    public class Window : Gtk.ApplicationWindow {
        public Gtk.CssProvider style;   // the app's CssProvider: restyle () swaps its stylesheet
        public HashTable<string, Gtk.Button> navs = new HashTable<string, Gtk.Button> (str_hash, str_equal);
        public HashTable<string, string> last = new HashTable<string, string> (str_hash, str_equal);   // the page each tab showed last
        public Gtk.Stack stack;
        public HashTable<string, Gtk.ScrolledWindow> built = new HashTable<string, Gtk.ScrolledWindow> (str_hash, str_equal);
        public HashTable<string, Panel.Live> lives = new HashTable<string, Panel.Live> (str_hash, str_equal);
        public Gtk.Box subnav;
        public KeyHook? key_hook = null;
        Gtk.Box side;
        string sheet = "";   // the stylesheet follow () gave last

        public Window (Gtk.Application app, Gtk.CssProvider style) {
            Object (application: app, title: "Settings", default_width: 1000, default_height: 700);   // own size: the window's first
            Theme.load ();
            Core.init ();
            this.style = style;
            decorated = false;   // Hyprland draws the border; no CSD title bar
            var status = Panel.label ("", {"status"});
            status.wrap = true;
            Core.applier.status = status;
            Core.applier.applied = follow;

            side = Panel.vbox ({Panel.label ("Settings", {"apptitle"})}, Kit.XXS ());
            side.add_css_class ("sidebar");
            foreach (var tab in TABS ()) {
                var b = new Gtk.Button ();
                b.child = Panel.hbox ({Panel.label (tab.icon, {"nicon"}, 0.5f), Panel.label (tab.title)}, Kit.S ());
                b.add_css_class ("nav");
                var tid = tab.id;
                b.clicked.connect (() => show_tab (tid));
                navs[tab.id] = b;
                side.append (b);
            }
            var gap = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            gap.vexpand = true;
            side.append (gap);
            side.append (status);

            // pages fade over the one duration (DESIGN.md → Motion; 0 with reduce_motion)
            stack = new Gtk.Stack ();
            stack.transition_type = Gtk.StackTransitionType.CROSSFADE;
            stack.hexpand = true;
            stack.vexpand = true;
            subnav = Panel.hbox ({}, 0);   // the pills of a tab with more than one page
            subnav.add_css_class ("subnav");
            var right = Panel.vbox ({subnav, stack});
            right.hexpand = true;
            var root = Panel.hbox ({side, right}, 0);
            root.add_css_class ("root");
            child = root;
            sizes ();

            // key_hook (keyval, keycode, state) sees every key first (a Shortcuts page
            // recording a shortcut, Esc included); Esc otherwise closes the window and
            // Ctrl+Z runs the Undo on screen, after the focused widget had its turn (a
            // search entry clears itself, a text field undoes its own typing)
            var first = new Gtk.EventControllerKey ();
            first.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            first.key_pressed.connect ((kv, code, state) => first_key (kv, code, state));
            ((Gtk.Widget) this).add_controller (first);   // not GtkShortcutManager's
            var later_keys = new Gtk.EventControllerKey ();
            later_keys.key_pressed.connect ((kv, code, state) => on_key (kv, code, state));
            ((Gtk.Widget) this).add_controller (later_keys);
        }

        /* The capture phase (public for the tests). */
        public bool first_key (uint keyval, uint code, Gdk.ModifierType state) {
            if (key_hook != null && key_hook (keyval, code, state))
                return true;
            var field = get_focus ();
            if (ctrl_z (keyval, state) && field is Gtk.Text) {
                // a text field takes every Ctrl+Z, even with none of its typing left to
                // undo: when its text is the same after its turn, the Undo on screen runs
                var text_field = (Gtk.Text) field;
                var was = text_field.get_text ();
                Core.later (() => {
                    if (text_field.get_text () == was)
                        undo ();
                });
            }
            return false;
        }

        /* After the focused widget (public for the tests: their Ctrl + Z). */
        public bool on_key (uint keyval, uint code, Gdk.ModifierType state) {
            if (keyval == Gdk.Key.Escape) {
                close ();   // cleanup () runs as the app shuts down
                return true;
            }
            if (ctrl_z (keyval, state))
                return undo ();
            return false;
        }

        /* The Undo on the page being shown (Ui.undo). */
        bool undo () {
            return Ui.undo (stack.get_visible_child ());
        }

        public void show_tab (string tid) {
            var tab = TAB ()[tid];
            show_page (last[tid] ?? tab.pages[0]);
        }

        /* A page by its id; a tab's id opens that tab's first page (anything else: the
         * first page). */
        public void show_page (string page_id) {
            var pid = page_id;
            if (!PAGE ().contains (pid) && TAB ().contains (pid))
                pid = TAB ()[pid].pages[0];
            var entry = PAGE ()[pid] ?? PAGES ()[0];
            pid = entry.id;
            if (!built.contains (pid))
                build (entry);
            Panel.live = lives[pid];   // drawer callbacks use Panel.live
            if (lives.contains (pid))
                lives[pid].refresh (true);
            stack.set_visible_child_name (pid);
            var tab = TAB_OF ()[pid];
            last[tab.id] = pid;
            navs.foreach ((t, b) => {
                if (t == tab.id)
                    b.add_css_class ("active");
                else
                    b.remove_css_class ("active");
            });
            subnav_for (tab.pages, pid);
        }

        void build (Page entry) {
            Gtk.Widget content;
            try {
                content = entry.build (this);
            } catch (GLib.Error e) {   // a page that can't be built shows why, instead of breaking the window
                printerr ("%s: %s\n", entry.id, e.message);
                var why = Panel.label ("%s. Often a value in rice.toml isn't what it should be: check this ".printf (e.message)
                                       + "page's settings there. The details are in %s, or in the terminal ".printf (
                                           Term.home (Core.LOG ())) + "Settings was started from.", {"note", "bad"});
                why.wrap = true;
                content = Ui.page (entry.title, "Couldn't build this page. The lines below say why.", {why});
            }
            var col = Panel.vbox ({content});   // every page as wide as the window allows
            col.hexpand = true;
            col.add_css_class ("page");
            var sw = new Gtk.ScrolledWindow ();
            sw.hscrollbar_policy = Gtk.PolicyType.NEVER;
            sw.child = col;
            stack.add_named (sw, entry.id);
            built[entry.id] = sw;
            var lv = find_live (content);
            if (lv != null)
                lives[entry.id] = lv;
        }

        void subnav_for (string[] pages, string pid) {
            Ui.clear (subnav);
            subnav.visible = pages.length > 1;
            if (pages.length > 1) {
                Gtk.Widget?[] pills = {};
                foreach (var p in pages) {
                    var name = p;
                    pills += Panel.pill (PILL_NAMES (p) ?? PAGE ()[p].title, () => show_page (name), p == pid);
                }
                var row = Panel.hbox (pills, 0);
                row.add_css_class ("linked");
                row.hexpand = true;
                row.halign = Gtk.Align.CENTER;
                subnav.append (row);
            }
        }

        /* Rebuild a page the next time it is shown (e.g. the theme list changed). */
        public void forget (string pid) {
            var sw = built[pid];
            if (sw != null) {
                built.remove (pid);
                lives.remove (pid);
                stack.remove (sw);
            }
        }

        public void reload (string pid) {
            forget (pid);
            show_page (pid);
        }

        /* After a theme switch: the new colours in this same window (closing and starting
         * it again lost it now and then). The theme is read again, the stylesheet swapped,
         * and every page rebuilt, since pages colour some things in code. */
        public void restyle (string pid) {
            Panel.reload_theme ();
            sheet = Panel.BASE_CSS () + Ui.css ();
            style.load_from_string (sheet);
            sizes ();
            string[] ids = {};   // copies: forget () frees the table's own
            foreach (var p in built.get_keys ())
                ids += p;
            foreach (var p in ids)
                forget (p);
            show_page (pid);
        }

        /* What the stylesheet can't size: the sidebar (16 em), and the pages' fade (0 with
         * reduce motion). */
        void sizes () {
            side.set_size_request (16 * Theme.TYPE["body"], -1);
            stack.transition_duration = (uint) Math.rint (Theme.MOTION * 1000);
        }

        /* After a `rice apply`: this window takes on what it drew (radius, text size, glass,
         * reduce motion), its pages, focus and scroll left as they are. */
        void follow () {
            var body = Theme.TYPE["body"];
            var colours = colours_now ();
            Panel.reload_theme ();
            if (colours_now () != colours) {   // another theme, set by hand in rice.toml
                string at = stack.get_visible_child_name () ?? "";
                restyle (at);
                return;
            }
            var now = Panel.BASE_CSS () + Ui.css ();
            if (now == sheet)
                return;
            sheet = now;
            style.load_from_string (sheet);
            sizes ();
            if (Theme.TYPE["body"] != body)
                foreach (var sw in built.get_values ())
                    resize (sw, body);
        }

        string colours_now () {
            var b = new StringBuilder ();
            foreach (var name in Theme.COLOR_NAMES)
                b.append (Theme.COLORS[name] + " ");
            return b.str;
        }

        /* The widths in em under w (sliders, dropdowns), set when the text was `body` px. */
        void resize (Gtk.Widget w, int body) {
            if ((w is Gtk.Scale || w is Gtk.DropDown) && w.width_request > 0)
                w.width_request = (int) Math.rint ((double) w.width_request / body * Theme.TYPE["body"]);
            for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
                resize (c, body);
        }
    }
}
