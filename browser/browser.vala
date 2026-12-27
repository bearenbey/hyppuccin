/* bin/browser [ADDRESS or WORDS]: a small browser, for looking something up and reading
 * it. A window of the kit (DESIGN.md → The kit → Window): back, forward and one field on
 * top (loading.vala), the page, and a status line that lies over it. The field takes words to search for or a site's
 * address, and names the site you're on. No tabs: each page that wants one gets a window,
 * and Hyprland lays them out. WebKit (webkitgtk-6.0) reads and draws the pages, each site
 * in a sandboxed process of its own. Browser keeps cookies, so you stay logged in, and no
 * history. Ads and trackers stay out (blocker.vala); the shield, right of the field, lets
 * them in on a site. Beside it are your bookmarks (saved.vala) and the settings (panels.vala),
 * and between them a button for dark or light websites (dark.vala). */
namespace Browser {
    const int STAYS = 5;   // s, a word about a download or the zoom
    public const string USAGE = """usage: browser [ADDRESS or WORDS]

Opens a site, or searches for the words. Ctrl + L goes to the field, Alt + Left
and Alt + Right go back and forward, Ctrl + R loads the page again, Ctrl + F
finds in it, and Ctrl + plus, Ctrl + minus and Ctrl + 0 zoom. Ctrl + N opens a
window, Ctrl + W closes it, Ctrl + D bookmarks the page, Ctrl + P prints,
Alt + Home opens your homepage, and F11 fills the screen.
""";

    string BACK () { return Kit.glyph (0xF0141); }        // chevron-left
    string FORWARD () { return Kit.glyph (0xF0142); }     // chevron-right
    string SEARCH () { return Kit.glyph (0xF0349); }      // magnify (DESIGN.md → Icons)
    string LOCKED () { return Kit.glyph (0xF033E); }      // lock
    string SHIELD () { return Kit.glyph (0xF0498); }      // shield
    string SHIELD_OFF () { return Kit.glyph (0xF099E); }  // shield-off
    string MARKED () { return Kit.glyph (0xF00C0); }      // bookmark
    string UNMARKED () { return Kit.glyph (0xF00C3); }    // bookmark-outline
    string NIGHT () { return Kit.glyph (0xF0594); }       // weather-night: pages are dark
    string DAY () { return Kit.glyph (0xF0599); }         // weather-sunny: pages are light
    string SETTINGS () { return Kit.glyph (0xF0493); }    // cog
    string OPEN () { return Kit.glyph (0xF0026); }        // alert
    string FILE () { return Kit.glyph (0xF0214); }        // file

    /* Opened by Browser itself; anything else (mailto:, magnet:) is another app's. */
    const string[] OURS = {"http", "https", "about", "data", "blob", "file"};

    Gtk.Button button (string text, string[] classes, owned Kit.Callback clicked) {
        var b = new Gtk.Button.with_label (text);
        foreach (var c in classes)
            b.add_css_class (c);
        b.valign = Gtk.Align.CENTER;
        b.clicked.connect (() => clicked ());
        return b;
    }

    // every window's
    Blocker.Shield? blocker = null;

    /* As you left the button; before that, as the theme is. */
    bool dark_pages () {
        if (settings != null && settings.dark != "")
            return settings.dark == "yes";
        var s = Gtk.Settings.get_default ();
        return s.gtk_interface_color_scheme == Gtk.InterfaceColorScheme.DARK
            || (s.gtk_interface_color_scheme != Gtk.InterfaceColorScheme.LIGHT && dark_theme ());
    }

    bool dark_theme () {
        var c = Gdk.RGBA ();
        c.parse (Theme.COLORS["base"]);
        return c.red * 0.3 + c.green * 0.6 + c.blue * 0.1 < 0.5;
    }
    Saved.Bookmarks? bookmarks = null;
    Saved.Settings? settings = null;

    public class Window : Gtk.ApplicationWindow {
        public WebKit.WebView view;
        public Gtk.Text field;
        public Gtk.Label mark;
        public Gtk.Button back;
        public Gtk.Button forward;
        public Gtk.Button shield;        // ads and trackers: kept out on this site, or let in
        public Gtk.Button marked;        // the bookmarks; filled when this page is one
        public Gtk.Button tone;          // pages dark or light
        public Gtk.Button cog;
        public BookmarkList list;
        public Gtk.Label empty;
        public Gtk.Label says;
        public Gtk.Label side;
        public Gtk.Box asking;
        public Gtk.Box finding;
        public Gtk.Text find_text;
        public Gtk.Label find_count;
        public string page = "";         // the address of the page that's shown
        public string? problem = null;   // why there's none, in words
        public Gtk.Box top;
        public Gtk.Box line;             // over the page, while it has something to say
        public LoadingField box;
        public Gtk.Overlay over;                // the page, and what's said where there's none
        Gtk.Label question;
        WebKit.PermissionRequest? request = null;
        string guessed = "";             // typed, and taken for a site by its looks
        string pointed = "";             // the link under the pointer
        string told = "";                // what a download said last
        string zoomed = "";              // the page's size, just changed
        uint soon = 0;                   // when told and zoomed go
        bool bars = true;                // not the page alone, on all of the screen
        WebKit.UserContentManager content = new WebKit.UserContentManager ();
        bool shielded = false;           // the blocker is on for the page that's loading
        bool typing = false;             // the keys are in the field
        bool filled = false;             // F11, not a page's own full screen

        public Window (Gtk.Application app, WebKit.NetworkSession session, WebKit.WebView? opener = null) {
            Object (application: app, default_width: 1000, default_height: 700, title: "Browser");   // own size: the window's first, when it floats
            decorated = false;   // Hyprland draws the border; no CSD title bar

            back = button (BACK (), {"flat", "icon", "text-title"}, () => view.go_back ());
            back.tooltip_text = "Back: Alt + Left";
            forward = button (FORWARD (), {"flat", "icon", "text-title"}, () => view.go_forward ());
            forward.tooltip_text = "Forward: Alt + Right";
            mark = Kit.label (SEARCH (), {"sicon"});
            field = new Gtk.Text ();
            field.placeholder_text = "Search, or go to a site";
            field.hexpand = true;
            field.input_purpose = Gtk.InputPurpose.URL;
            field.activate.connect (() => go (field.text));
            box = new LoadingField ();
            box.append (mark);
            box.append (field);
            box.hexpand = true;
            shield = button (SHIELD (), {"flat", "icon", "text-title"}, turn_shield);
            marked = button (UNMARKED (), {"flat", "icon", "text-title"}, () => list.show_list ());
            marked.tooltip_text = "Bookmarks. Ctrl + D bookmarks this page";
            list = new BookmarkList (this);
            list.set_parent (marked);
            cog = button (SETTINGS (), {"flat", "icon", "text-title"}, () => new SettingsWindow (this).present ());
            cog.tooltip_text = "Homepage, search engine, filter lists and clearing";
            tone = button ("", {"flat", "icon", "text-title"}, turn_tone);
            show_tone ();
            var follow_tone = Gtk.Settings.get_default ().notify["gtk-interface-color-scheme"].connect (show_tone);
            close_request.connect (() => {
                Gtk.Settings.get_default ().disconnect (follow_tone);
                return false;
            });
            top = Kit.hbox ({back, forward, box, shield, marked, tone, cog}, Kit.XS ());
            top.margin_top = top.margin_bottom = Kit.S ();
            top.margin_start = top.margin_end = Kit.M ();

            question = Kit.label ("", {"bright"});
            question.hexpand = true;
            question.wrap = true;
            asking = Kit.hbox ({question, button ("Don't allow", {"pill"}, () => answer (false)),
                                button ("Allow", {"pill"}, () => answer (true))}, Kit.S ());
            find_text = new Gtk.Text ();
            find_text.placeholder_text = "Find in the page";
            find_text.hexpand = true;
            find_count = Kit.label ("", {"count"});
            finding = Kit.hbox ({Kit.label (SEARCH (), {"sicon"}), find_text, find_count}, Kit.S ());
            finding.add_css_class ("field");
            foreach (var row in new Gtk.Box[] {asking, finding}) {
                row.margin_start = row.margin_end = Kit.M ();
                row.margin_bottom = Kit.S ();
                row.visible = false;
            }

            Dark.put_in (content);
            make_view (session, opener);
            empty = Kit.label ("", {"empty"}, 0.5f);
            empty.wrap = true;
            empty.justify = Gtk.Justification.CENTER;
            empty.halign = Gtk.Align.CENTER;
            empty.valign = Gtk.Align.CENTER;
            over = new Gtk.Overlay ();
            over.child = view;
            over.add_overlay (empty);
            over.vexpand = true;
            over.overflow = Gtk.Overflow.HIDDEN;   // the page is cut to its corners

            says = Kit.label ("", {"text-small", "muted"});
            says.ellipsize = Pango.EllipsizeMode.MIDDLE;
            says.max_width_chars = 80;   // own size: a long address keeps its ends
            side = Kit.label ("", {"text-small", "muted"});
            line = Kit.hbox ({says, side}, Kit.S ());
            line.add_css_class ("over-page");
            line.valign = Gtk.Align.END;
            line.halign = Gtk.Align.START;
            line.margin_bottom = line.margin_start = line.margin_end = Kit.XS ();
            line.can_target = false;   // a click goes to the page
            over.add_overlay (line);
            var pointer = new Gtk.EventControllerMotion ();
            pointer.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            pointer.motion.connect (make_way);
            over.add_controller (pointer);

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            foreach (var w in new Gtk.Widget[] {top, asking, finding, over})
                root.append (w);
            root.add_css_class ("root");
            child = root;
            show_bars (true);
            close_request.connect (() => {
                if (soon != 0)
                    Source.remove (soon);
                soon = 0;
                return false;
            });

            var keys = new Gtk.EventControllerKey ();
            keys.propagation_phase = Gtk.PropagationPhase.CAPTURE;   // before the page, which may keep a key to itself
            keys.key_pressed.connect (on_key);
            ((Gtk.Widget) this).add_controller (keys);
            var mouse = new Gtk.GestureClick ();   // a mouse's own back and forward buttons
            mouse.button = 0;
            mouse.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            mouse.pressed.connect ((n, x, y) => {
                var b = mouse.get_current_button ();
                if (b != 8 && b != 9)
                    return;
                mouse.set_state (Gtk.EventSequenceState.CLAIMED);
                if (b == 8)
                    view.go_back ();
                else
                    view.go_forward ();
            });
            ((Gtk.Widget) this).add_controller (mouse);
            find_text.changed.connect (find);
            find_text.activate.connect (() => view.get_find_controller ().search_next ());

            notify["focus-widget"].connect (field_focus);
            if (blocker != null) {
                var id = blocker.changed.connect (() => {
                    guard (view.uri, true);
                    tell ();
                });
                close_request.connect (() => {
                    blocker.disconnect (id);
                    return false;
                });
            }
            guard (null, true);
            var follow = bookmarks.changed.connect (show_marked);
            close_request.connect (() => {
                bookmarks.disconnect (follow);
                list.unparent ();
                return false;
            });
            nothing_yet ();
            tell ();
        }

        void make_view (WebKit.NetworkSession session, WebKit.WebView? opener) {
            view = opener != null ? (WebKit.WebView) Object.new (typeof (WebKit.WebView), "related-view", opener, "user-content-manager", content)
                                  : (WebKit.WebView) Object.new (typeof (WebKit.WebView), "network-session", session, "user-content-manager", content);
            var s = view.get_settings ();
            s.default_font_family = Theme.FONT_UI;
            s.sans_serif_font_family = Theme.FONT_UI;
            s.monospace_font_family = Theme.FONT_MONO;
            s.enable_back_forward_navigation_gestures = true;
            var base_color = Gdk.RGBA ();   // no white flash before the first page
            base_color.parse (Theme.COLORS["base"]);
            view.set_background_color (base_color);
            view.load_changed.connect (load_changed);
            view.load_failed.connect (load_failed);
            view.load_failed_with_tls_errors.connect (not_proven);
            view.web_process_terminated.connect ((reason) => {
                fail ("This page stopped. Ctrl + R loads it again.");
            });
            view.notify["uri"].connect (() => {
                if (!view.is_loading)   // a page that changes its own address; while loading, it isn't there yet
                    named (view.uri);
            });
            view.notify["title"].connect (() => {
                title = view.title != null && view.title != "" ? view.title : "Browser";
            });
            view.notify["estimated-load-progress"].connect (tell);
            view.notify["is-loading"].connect (tell);
            view.notify["zoom-level"].connect (() => {
                zoomed = "Zoom %d%%".printf ((int) Math.round (view.zoom_level * 100));
                tell ();
                for_a_while ();
            });
            view.get_back_forward_list ().changed.connect (() => steps ());
            view.mouse_target_changed.connect ((hit, mods) => {
                point_at (hit.context_is_link () ? hit.get_link_uri () : "");
            });
            view.decide_policy.connect (decide);
            view.create.connect (wants_window);
            view.close.connect (() => close ());
            view.permission_request.connect (ask);
            view.enter_fullscreen.connect (() => {
                show_bars (false);
                return false;
            });
            view.leave_fullscreen.connect (() => {
                show_bars (!filled);
                return false;
            });
            var found = view.get_find_controller ();
            found.found_text.connect ((n) => {
                find_count.label = n >= MOST_FOUND ? "Many" : "%u".printf (n);
            });
            found.failed_to_find_text.connect (() => {
                find_count.label = "None";
            });
        }

        const uint MOST_FOUND = 1000;

        // ── Going somewhere ──

        public void go (string typed) {
            bool guess;
            var uri = Address.where_to (typed, out guess);
            if (uri == null)
                return;
            guessed = guess ? typed : "";
            open (uri);
        }

        /* A new window's first page: your homepage, or none and the keys in the field. */
        public void start () {
            if (settings.home != "")
                open (settings.home);
            else
                field.grab_focus ();
        }

        public void open (string uri) {
            view.visible = true;
            view.load_uri (uri);
            view.grab_focus ();
        }

        void nothing_yet () {
            view.visible = false;
            empty.remove_css_class ("bad");
            empty.label = "Type some words to search for, or a site's address.";
            empty.visible = true;
            steps ();
        }

        void load_changed (WebKit.LoadEvent event) {
            if (event == WebKit.LoadEvent.STARTED) {
                answer (false);   // the page that asked is going
                told = "";
                guard (view.uri);
            } else if (event == WebKit.LoadEvent.REDIRECTED) {
                guard (view.uri);
            } else if (event == WebKit.LoadEvent.COMMITTED) {
                guard (view.uri);
                problem = null;
                guessed = "";
                empty.visible = false;
                view.visible = true;
                paper ();
                named (view.uri);
            }
            tell ();
            steps ();
        }

        bool load_failed (WebKit.LoadEvent event, string uri, GLib.Error error) {
            if (error is WebKit.NetworkError.CANCELLED || error is WebKit.PolicyError.FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE)
                return true;   // stopped, or a download: the page before it stays
            if (error is ResolverError && guessed != "") {   // node.js isn't a site
                var words = guessed;
                guessed = "";
                open (Address.search_for (words));
                return true;
            }
            var site = Address.site_of (uri);
            named (uri);
            if (error is WebKit.PolicyError && error.code == 104) {   // blocked by the lists; the binding has no name for it
                fail (@"$site is on a list of harmful sites, so it isn't opened. The shield lets it in.");
                guard (uri);
                return true;
            }
            fail ((error is ResolverError) ? @"Couldn't find $site. Check its name, or your connection."
                                         : @"Couldn't open $site. Try again in a minute.");
            printerr ("browser: %s (%s)\n", problem, error.message);
            return true;
        }

        bool not_proven (string uri, TlsCertificate certificate, TlsCertificateFlags errors) {
            named (uri);
            var site = Address.site_of (uri);
            fail (TlsCertificateFlags.EXPIRED in errors
                  ? @"$site's certificate has run out, so nothing proves it's the real one. It isn't shown."
                  : @"Nothing proves this is the real $site, so it isn't shown.");
            return true;
        }

        void fail (string why) {
            problem = why;
            view.visible = false;
            empty.label = why;
            empty.add_css_class ("bad");
            empty.visible = true;
            mark.label = OPEN ();
            color (mark, "red");
            show_marked ();
            tell ();
            steps ();
        }

        /* The page's address changed: its site in the field, and whether the way there is private. */
        void named (string? uri) {
            page = uri ?? "";
            var scheme = Address.scheme_of (page);
            mark.label = scheme == "https" ? LOCKED () : scheme == "http" ? OPEN () : scheme == "file" ? FILE () : SEARCH ();
            color (mark, scheme == "http" ? "yellow" : "muted");
            if (!typing)
                field.text = Address.site_of (page);
            show_marked ();
        }

        // ── Clearing ──

        /* Everything sites left: cookies, their storage, the cache, and where every window has
         * been. The pages open now load again, as a site that doesn't know you shows them.
         * Bookmarks, settings and the sites the shield lets in are yours, and stay.
         * Says why it couldn't, or null. */
        public async string? clear () {
            foreach (var w in application.get_windows ())
                if (w is Window)
                    ((Window) w).view.stop_loading ();
            string? why = null;
            try {
                yield view.network_session.get_website_data_manager ().clear (WebKit.WebsiteDataTypes.ALL, 0);
            } catch (Error e) {
                why = "Couldn't clear it all. Try again in a minute. (%s)".printf (e.message);
            }
            foreach (var w in application.get_windows ())
                if (w is Window)
                    ((Window) w).forget ();
            return why;
        }

        /* Where this window has been goes with its view; a new one takes its place. */
        void forget () {
            if (request != null)
                answer (false);
            make_view (view.network_session, null);
            over.child = view;
            if (page != "")
                open (page);
            steps ();
            tell ();
        }

        // ── Dark or light pages ──

        void turn_tone () {
            settings.set_dark (!dark_pages ());
            Dark.tell (settings.dark == "yes");
        }

        void show_tone () {
            var dark = dark_pages ();
            tone.label = dark ? NIGHT () : DAY ();
            tone.tooltip_text = dark ? "Websites are dark. Click for light" : "Websites are light. Click for dark";
            if (page != "")
                paper ();
        }

        /* What's under a page without a background of its own. */
        void paper () {
            var c = Gdk.RGBA ();
            c.parse (dark_pages () ? Theme.COLORS["base"] : "white");
            view.set_background_color (c);
        }

        // ── Bookmarks ──

        public bool can_bookmark () {
            return problem == null && Address.scheme_of (page) in new string[] {"http", "https", "file"};
        }

        public void turn_bookmark () {
            if (!can_bookmark ())
                return;
            if (bookmarks.find (page) >= 0)
                bookmarks.remove (page);
            else
                bookmarks.add (page, view.title);
        }

        void show_marked () {
            marked.label = can_bookmark () && bookmarks.find (page) >= 0 ? MARKED () : UNMARKED ();
            list.follow ();
        }

        // ── Ads and trackers ──

        /* The blocker on or off, as you left it for the site of uri, and the shield says which. */
        void guard (string? uri, bool again = false) {
            var site = Address.site_of (uri);
            var on = blocker != null && blocker.ready () && blocker.on_for (site);
            if (blocker != null && (again || on != shielded))
                blocker.put_in (content, on);
            shielded = on;
            var web = Address.scheme_of (uri ?? "") in new string[] {"http", "https"};
            var off = blocker != null && web && !blocker.on_for (site);
            shield.label = off || blocker == null || !blocker.installed () ? SHIELD_OFF () : SHIELD ();
            shield.sensitive = web && blocker != null && blocker.ready ();
            if (blocker == null || !blocker.installed ())
                shield.tooltip_text = "Blocking ads needs the ublock-origin package";
            else if (!blocker.ready ())
                shield.tooltip_text = blocker.working ? "The lists of ads and trackers are being read"
                                      : blocker.none ? "No filter list is on. They're in Browser's settings" : "The lists of ads and trackers couldn't be read";
            else if (!web)
                shield.tooltip_text = "Keeps ads and trackers out";
            else
                shield.tooltip_text = off ? @"Ads and trackers are let in on $site. Click to keep them out"
                                          : @"Ads and trackers are kept out on $site. Click to let them in";
        }

        public void turn_shield () {
            var uri = problem != null ? page : view.uri;
            var site = Address.site_of (uri);
            if (site == "" || blocker == null)
                return;
            blocker.turn (site, !blocker.on_for (site));
            guard (uri);
            again ();
        }

        /* A glyph's colour, by its role. */
        void color (Gtk.Label l, string role) {
            var a = new Pango.AttrList ();
            var c = Gdk.RGBA ();
            c.parse (Theme.COLORS[role]);
            a.insert (Pango.attr_foreground_new ((uint16) (c.red * 65535), (uint16) (c.green * 65535), (uint16) (c.blue * 65535)));
            l.attributes = a;
        }

        /* In the field, the whole address, to copy or change; out of it, the site. */
        void field_focus () {
            if (typing == (focus_widget == field))
                return;
            typing = !typing;
            if (typing) {
                field.text = page == "about:blank" ? "" : page;
                Idle.add (() => {   // after the click that brought it here, which would put the cursor down
                    if (typing)
                        field.select_region (0, -1);
                    return Source.REMOVE;
                });
            } else {
                field.text = Address.site_of (page);
            }
        }

        void steps () {
            back.sensitive = view.can_go_back ();
            forward.sensitive = view.can_go_forward ();
        }

        /* The status line: the link under the pointer, else a download; and the page's size, when
         * it changes. How far a page has loaded shows in the field. */
        void tell () {
            if (says == null)
                return;
            says.label = pointed != "" ? pointed : told;
            says.visible = says.label != "";
            side.label = zoomed;
            side.visible = zoomed != "";
            line.visible = bars && (says.visible || side.visible);
            box.tell (view.estimated_load_progress, !view.is_loading);
        }

        public void point_at (string uri) {
            pointed = uri;
            tell ();
        }

        public void say (string text) {
            told = text;
            tell ();
            for_a_while ();
        }

        /* What was said leaves by itself, so it doesn't stay in front of the page. */
        void for_a_while () {
            if (soon != 0)
                Source.remove (soon);
            soon = Timeout.add_seconds (STAYS, () => {
                soon = 0;
                told = zoomed = "";
                tell ();
                return Source.REMOVE;
            });
        }

        /* The pointer comes near the status line: it goes to the other corner. */
        public void make_way (double x, double y) {
            var near = line.visible && y > over.get_height () - line.get_height () - 2 * Kit.S ();
            var left = near && x < line.get_width () + 2 * Kit.S ();
            var to = left ? Gtk.Align.END : Gtk.Align.START;
            if (line.halign != to)
                line.halign = to;
        }

        // ── What a page asks for ──

        bool decide (WebKit.PolicyDecision decision, WebKit.PolicyDecisionType type) {
            if (type == WebKit.PolicyDecisionType.RESPONSE) {
                var r = (WebKit.ResponsePolicyDecision) decision;
                var headers = r.response.get_http_headers ();
                var how = headers != null ? headers.get_one ("Content-Disposition") : null;
                if (r.is_mime_type_supported () && !(how != null && how.down ().has_prefix ("attachment")))
                    return false;
                decision.download ();
                return true;
            }
            var action = ((WebKit.NavigationPolicyDecision) decision).get_navigation_action ();
            var uri = action.get_request ().uri;
            if (!(Address.scheme_of (uri) in OURS)) {
                decision.ignore ();
                if (action.is_user_gesture ())   // a page can't start an app by itself
                    hand_over (uri);
                return true;
            }
            var beside = action.get_mouse_button () == 2 || (action.get_modifiers () & Gdk.ModifierType.CONTROL_MASK) != 0;
            if (type == WebKit.PolicyDecisionType.NAVIGATION_ACTION && beside
                && action.get_navigation_type () == WebKit.NavigationType.LINK_CLICKED) {
                decision.ignore ();
                var w = new Window (application, view.network_session);
                w.open (uri);
                w.present ();
                return true;
            }
            return false;
        }

        void hand_over (string uri) {
            var scheme = Address.scheme_of (uri);
            var app = AppInfo.get_default_for_uri_scheme (scheme);
            try {
                if (app == null)
                    say (@"No app here opens $scheme: links.");
                else
                    app.launch_uris (list_of (uri), get_display ().get_app_launch_context ());
            } catch (GLib.Error e) {
                say (@"$(app.get_name ()) didn't start.");
            }
        }

        List<string> list_of (string one) {
            var l = new List<string> ();
            l.append (one);
            return l;
        }

        /* A link or a page wants a window of its own (with a click: WebKit stops the rest). */
        Gtk.Widget wants_window (WebKit.NavigationAction action) {
            var w = new Window (application, view.network_session, view);
            w.view.ready_to_show.connect (() => {
                w.view.visible = true;
                w.empty.visible = false;
                w.present ();
            });
            return w.view;
        }

        bool ask (WebKit.PermissionRequest asked) {
            string? what = null;
            if (asked is WebKit.GeolocationPermissionRequest)
                what = "know where you are";
            else if (asked is WebKit.NotificationPermissionRequest)
                what = "send you notifications";
            else if (asked is WebKit.UserMediaPermissionRequest) {
                var media = (WebKit.UserMediaPermissionRequest) asked;
                what = media.is_for_video_device ? (media.is_for_audio_device ? "use your camera and microphone" : "use your camera")
                                                 : "use your microphone";
            }
            if (what == null || request != null) {   // the rest, and a second question: no
                asked.deny ();
                return true;
            }
            request = asked;
            question.label = @"$(Address.site_of (page)) wants to $what.";
            asking.visible = true;
            return true;
        }

        public void answer (bool yes) {
            asking.visible = false;
            var r = request;
            request = null;
            if (r == null)
                return;
            if (yes)
                r.allow ();
            else
                r.deny ();
        }

        // ── Finding, zooming, filling the screen ──

        void find () {
            var f = view.get_find_controller ();
            find_count.label = "";
            if (find_text.text == "")
                f.search_finish ();
            else
                f.search (find_text.text, WebKit.FindOptions.CASE_INSENSITIVE | WebKit.FindOptions.WRAP_AROUND, MOST_FOUND);
        }

        void show_find (bool on) {
            finding.visible = on;
            if (on) {
                find_text.grab_focus ();
                find ();
            } else {
                view.get_find_controller ().search_finish ();
                view.grab_focus ();
            }
        }

        /* The page in its frame, with the window's glass around it; or the page alone, on all of the screen. */
        public void show_bars (bool on) {
            top.visible = on;
            bars = on;
            tell ();
            over.margin_start = over.margin_end = over.margin_bottom = on ? Kit.S () : 0;
            if (on)
                over.add_css_class ("sheet");
            else
                over.remove_css_class ("sheet");
        }

        void zoom (int by) {
            view.zoom_level = by == 0 ? 1.0 : (Math.round (view.zoom_level * 10 + by) / 10).clamp (0.3, 5.0);
        }

        void print_page () {
            new WebKit.PrintOperation (view).run_dialog (this);
        }

        public bool on_key (uint kv, uint code, Gdk.ModifierType state) {
            var mods = state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK
                                | Gdk.ModifierType.SUPER_MASK | Gdk.ModifierType.SHIFT_MASK);
            var key = Gdk.keyval_to_lower (kv);
            if (mods == Gdk.ModifierType.CONTROL_MASK || mods == (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK)) {
                switch (key) {   // Ctrl + plus is Shift + = on many keyboards
                case Gdk.Key.plus:
                case Gdk.Key.equal:
                case Gdk.Key.KP_Add:
                    zoom (1);
                    return true;
                case Gdk.Key.minus:
                case Gdk.Key.underscore:
                case Gdk.Key.KP_Subtract:
                    zoom (-1);
                    return true;
                case Gdk.Key.r:
                    if (mods == Gdk.ModifierType.CONTROL_MASK)
                        again ();
                    else
                        view.reload_bypass_cache ();
                    return true;
                default:
                    break;
                }
            }
            if (mods == Gdk.ModifierType.CONTROL_MASK) {
                switch (key) {
                case Gdk.Key.@0:
                case Gdk.Key.KP_0:
                    zoom (0);
                    return true;
                case Gdk.Key.l:
                    field.grab_focus ();
                    return true;
                case Gdk.Key.f:
                    if (problem == null && page != "")
                        show_find (true);
                    return true;
                case Gdk.Key.n:
                    var w = new Window (application, view.network_session);
                    w.present ();
                    w.start ();
                    return true;
                case Gdk.Key.w:
                    close ();
                    return true;
                case Gdk.Key.d:
                    turn_bookmark ();
                    return true;
                case Gdk.Key.p:
                    if (problem == null && page != "")
                        print_page ();
                    return true;
                default:
                    return false;
                }
            }
            if (mods == Gdk.ModifierType.ALT_MASK && (kv == Gdk.Key.Left || kv == Gdk.Key.Right)) {
                if (kv == Gdk.Key.Left)
                    view.go_back ();
                else
                    view.go_forward ();
                return true;
            }
            if (mods == Gdk.ModifierType.ALT_MASK && kv == Gdk.Key.Home && settings.home != "") {
                open (settings.home);
                return true;
            }
            if (mods != 0)
                return false;
            if (kv == Gdk.Key.F5) {
                again ();
                return true;
            }
            if (kv == Gdk.Key.F11) {
                filled = !filled;
                show_bars (!filled);
                if (filled)
                    fullscreen ();
                else
                    unfullscreen ();
                return true;
            }
            if (kv == Gdk.Key.Escape) {   // what's open closes, then what's loading stops; the page gets the rest
                if (finding.visible) {
                    show_find (false);
                    return true;
                }
                if (typing && view.visible) {
                    view.grab_focus ();
                    return true;
                }
                if (view.is_loading) {
                    view.stop_loading ();
                    return true;
                }
            }
            return false;
        }

        void again () {
            if (problem != null && page != "")
                open (page);   // the page before it is what WebKit would load again
            else if (page != "")
                view.reload ();
        }
    }

    // ── Downloads ──

    /* Into your downloads folder (tools/userdirs.vala), under a name that's free. The window it came from says how it
     * goes; it goes on when that window closes. */
    public class Downloads : Object {
        Gtk.Application app;

        public Downloads (Gtk.Application app, WebKit.NetworkSession session) {
            this.app = app;
            session.download_started.connect (started);
        }

        Window? window_of (WebKit.Download d) {
            var v = d.get_web_view ();
            return v != null ? v.get_root () as Window : null;
        }

        void started (WebKit.Download d) {
            app.hold ();
            var failed = false;
            var dir = UserDirs.downloads ();
            var from = window_of (d);
            if (from != null && from.page == "") {   // a window opened for it, with nothing to show
                foreach (var w in app.get_windows ())
                    if (w != from && w is Window) {
                        from.close ();
                        from = (Window) w;
                        break;
                    }
            }
            unowned Window? told = from;
            if (from != null)
                from.weak_ref (() => told = null);
            d.decide_destination.connect ((suggested) => {
                if (DirUtils.create_with_parents (dir, 0755) != 0) {   // on a drive that isn't there
                    dir = UserDirs.usual (UserDirectory.DOWNLOAD);
                    DirUtils.create_with_parents (dir, 0755);
                }
                d.set_destination (Address.free_path (dir, Address.file_name (suggested)));
                return true;
            });
            d.notify["estimated-progress"].connect (() => {
                if (told != null && d.get_destination () != null)
                    told.say ("Downloading %s: %d%%".printf (Path.get_basename (d.get_destination ()),
                                                             (int) (d.estimated_progress * 100)));
            });
            d.failed.connect ((e) => {
                failed = true;
                printerr ("browser: download: %s\n", e.message);
                say (told, "The download didn't finish", "Try it again from the page.");
            });
            d.finished.connect (() => {
                if (!failed)
                    say (told, "Downloaded " + Path.get_basename (d.get_destination () ?? ""), "It's in " + Common.home_path (dir) + ".");
                app.release ();
            });
        }

        /* In its window, or a notification when you're looking somewhere else (on_screen). */
        void say (Window? w, string title, string text) {
            if (w != null)
                w.say (title + ". " + text);
            var on_screen = w != null && w.is_active;
            if (!on_screen && !Kit.test_windows ())
                Common.spawn ({"notify-send", "-a", "Browser", "-i", "folder-download", title, Markup.escape_text (text)});
        }
    }

    string data_dir () {
        return Common.folder_of ("XDG_DATA_HOME", Environment.get_home_dir () + "/.local/share") + "/hyppuccin/browser";
    }

    string cache_dir () {
        return Common.folder_of ("XDG_CACHE_HOME", Environment.get_home_dir () + "/.cache") + "/hyppuccin/browser";
    }

    /* Pages in the size GTK gives text. Left to itself, WebKit goes by the panel's own dots per inch
     * from the second page on, and that one came out half as big again (2026-12-27). */
    void steady_size () {
        var s = Gtk.Settings.get_default ();
        s.gtk_xft_dpi = s.gtk_xft_dpi > 0 ? s.gtk_xft_dpi : 96 * 1024;
    }

    /* Cookies and what sites keep, in a folder only you can read. The tests' keeps nothing. */
    public WebKit.NetworkSession session () {
        steady_size ();
        if (Kit.test_windows ())
            return new WebKit.NetworkSession.ephemeral ();
        var data = data_dir (), cache = cache_dir ();
        DirUtils.create_with_parents (data, 0700);
        DirUtils.create_with_parents (cache, 0700);
        var s = new WebKit.NetworkSession (data, cache);
        s.set_itp_enabled (true);   // sites can't follow you to other sites
        s.get_cookie_manager ().set_persistent_storage (data + "/cookies", WebKit.CookiePersistentStorage.SQLITE);
        s.get_cookie_manager ().set_accept_policy (WebKit.CookieAcceptPolicy.NO_THIRD_PARTY);
        return s;
    }

#if BROWSER_MAIN
    /* A new theme: kit.css is drawn again, and every window takes it. */
    FileMonitor? follow_theme (Gtk.CssProvider style) {
        try {
            var watch = File.new_for_path (Kit.CSS ()).monitor_file (FileMonitorFlags.WATCH_MOVES);
            uint wait = 0;
            watch.changed.connect (() => {
                if (wait != 0)
                    Source.remove (wait);
                wait = GLib.Timeout.add (200, () => {
                    wait = 0;
                    Theme.load (true);
                    if (settings.dark == "")
                        Dark.tell (dark_theme ());
                    style.load_from_string (css ());
                    return Source.REMOVE;
                });
            });
            return watch;
        } catch (GLib.Error e) {
            return null;   // drawn as it is, not followed
        }
    }

    public int main (string[] args) {
        if ("-h" in args || "--help" in args) {
            stdout.puts (USAGE);
            return 0;
        }
        var compiled = cache_dir () + "/blocker";
        var choice = new Lists.Choice (Rules.LISTS, data_dir (), cache_dir () + "/lists");
        if (args.length >= 2 && args[1] == "--blocker")   // Browser's own errand (blocker.vala), not for you
            return Blocker.compile (choice, compiled, "again" in args);
        for (var i = 1; i < args.length && args[i] != "--"; i++) {
            if (args[i].has_prefix ("-")) {
                printerr ("browser: there's no option called %s\n\n%s", args[i], USAGE);
                return 2;
            }
        }
        var tests = Kit.test_windows ();
        if (tests)
            Environment.set_prgname ("rice-test");
        // one process for every window: they share the cookies
        var app = new Gtk.Application (tests ? null : "rice.browser", ApplicationFlags.HANDLES_COMMAND_LINE);
        WebKit.NetworkSession? net = null;
        Downloads? downloads = null;
        FileMonitor? watch = null;
        var style = new Gtk.CssProvider ();
        app.startup.connect (() => {
            Theme.load ();
            style.load_from_string (css ());
            Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
            watch = follow_theme (style);
            net = session ();
            bookmarks = new Saved.Bookmarks (data_dir () + "/bookmarks");
            settings = new Saved.Settings (data_dir () + "/settings");
            Dark.tell (settings.dark != "" ? settings.dark == "yes" : dark_theme ());
            blocker = new Blocker.Shield (choice, compiled, data_dir () + "/let-in");
            blocker.start.begin ({"/proc/self/exe", "--blocker"});
            downloads = new Downloads (app, net);
        });
        app.command_line.connect ((cmd) => {
            string[] words = {};
            var given = cmd.get_arguments ();
            for (var i = 1; i < given.length; i++)
                if (given[i] != "--")
                    words += given[i];
            var w = new Window (app, net);
            w.present ();
            if (words.length == 0) {
                w.start ();
            } else {
                var file = cmd.create_file_for_arg (words[0]);
                if (words.length == 1 && file.get_path () != null && file.query_exists ())
                    w.open (file.get_uri ());
                else
                    w.go (string.joinv (" ", words));
            }
            return 0;
        });
        return app.run (args);
    }
#endif
}
