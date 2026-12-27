/* The bar's and the tray's checks (desktop/bar.vala, desktop/tray.vala), for ./test:
 * the bar, the tray and ./test quick's Bar facts. Each check is a line, "PASS name" or
 * "FAIL name<TAB>detail".
 *
 *   bar-test TREE    TREE: the scratch copy, with its drawn kit.css and theme.ini and
 *                    its built bin/; on a session bus of its own (dbus-run-session), as
 *                    the tray takes org.kde.StatusNotifierWatcher there
 *
 * The bar is built in test windows (RICE_TEST_WINDOWS: ordinary windows of class
 * rice-test, which Hyprland keeps on a hidden workspace), never a layer, and fed the
 * views its watchers would give. What a click would run is only noted (one command,
 * wpctl, runs as a stand-in that notes its words), so nothing opens, mutes or
 * switches. The tray's apps are stand-ins on connections of their own. The pokes go
 * only to this test's own processes, each with a runtime folder of its own.
 *
 *   desktop-shell poke-self   (a copy of this program, for the checks) a bar that pokes
 *                             itself */

string tree;
string scratch;   // this run's own folder, beside the tree
int failed = 0;
int complaints = 0;   // warnings and worse, GTK's too

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, string.joinv (" ", (detail ?? "").split_set ("\t\n")));
        failed++;
    }
    stdout.flush ();
}

/* Run the main loop until done () says so, or `seconds` pass. → done () */
bool wait_until (owned SourceFunc done, double seconds) {
    var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
    while (!done () && get_monotonic_time () < end) {
        if (!MainContext.default ().iteration (false))
            Thread.usleep (5000);
    }
    return done ();
}

void idle_for (double seconds) {
    wait_until (() => false, seconds);
}

string joined (string[] words, string sep = ", ") {
    return string.joinv (sep, words);
}

/* Each of `words` is in `set`, and the other way round. */
bool same_set (string[] words, string[] set) {
    foreach (var w in words)
        if (!(w in set))
            return false;
    foreach (var w in set)
        if (!(w in words))
            return false;
    return true;
}

/* Whether a runtime folder is this session's own (the real desktop's): a poke there
 * reaches the desktop you use. */
bool real_runtime (string? dir) {
    return dir == null || dir == "/run/user/%u".printf ((uint) Posix.getuid ());
}

// ── The bar's widgets ──

string colour (Gtk.Widget w) {
    var c = w.get_color ();
    return "#%02x%02x%02x".printf ((int) Math.round (c.red * 255), (int) Math.round (c.green * 255),
                                   (int) Math.round (c.blue * 255));
}

Object? controller (Gtk.Widget w, Type kind) {
    var found = w.observe_controllers ();
    for (uint i = 0; i < found.get_n_items (); i++) {
        var c = found.get_item (i);
        if (c.get_type ().is_a (kind))
            return c;
    }
    return null;
}

/* (x, y, width, height) of w inside root, or null. */
int[]? bounds (Gtk.Widget w, Gtk.Widget root) {
    Graphene.Rect r;
    if (!w.compute_bounds (root, out r))
        return null;
    return {(int) Math.round (r.origin.x), (int) Math.round (r.origin.y), (int) Math.round (r.size.width),
            (int) Math.round (r.size.height)};
}

string said (int[]? b) {
    return b == null ? "none" : "(%d, %d, %d, %d)".printf (b[0], b[1], b[2], b[3]);
}

bool inside (Gtk.Widget? w, Gtk.Widget ancestor) {
    for (var at = w; at != null; at = at.get_parent ())
        if (at == ancestor)
            return true;
    return false;
}

void walk (Gtk.Widget w, GenericArray<Gtk.Widget> into) {
    into.add (w);
    for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
        walk (c, into);
}

string css (Gtk.Widget w) {
    return joined (w.get_css_classes (), " ");
}

string g (unichar code) {
    return Kit.glyph (code);
}

/* [bar] as the checks have it. */
Json.Object bar_settings (string[] hidden, string[] collapsed, bool clock_24h = true, bool seconds = true) {
    var o = new Json.Object ();
    var h = new Json.Array ();
    foreach (var n in hidden)
        h.add_string_element (n);
    var c = new Json.Array ();
    foreach (var n in collapsed)
        c.add_string_element (n);
    o.set_array_member ("hidden", h);
    o.set_array_member ("collapsed", c);
    o.set_boolean_member ("clock_24h", clock_24h);
    o.set_boolean_member ("clock_seconds", seconds);
    return o;
}

const string[] COLLAPSED = {"upd", "idle", "night", "bright", "bat"};

string workspaces_view () {
    return """{"1": {"text": "1", "class": ["dwindle", "active"]}, "2": {"text": "2", "class": ["master", "occupied"]}, """
           + """"3": {"text": "3", "class": ["dwindle", "empty"]}, "6": {"text": ""}, """
           + "\"special\": {\"text\": \"%s\", \"tooltip\": \"Scratchpad\", \"class\": [\"special\"]}}".printf (
               Workspaces.SPECIAL_ICON);
}

/* What a click noted: the menus, the drawers, the commands, the workspace clicks, the
 * redraws. */
class Noted {
    internal string[] opened = {};
    internal string[] drawn = {};
    internal string[] ran = {};
    internal int[] clicked = {};
    internal string[] later = {};

    public void clear () {
        opened = {};
        drawn = {};
        ran = {};
        clicked = {};
        later = {};
    }
}

/* A bare Bars (Bars.bare), its clicks only noted. */
Bar.Bars noting (Noted n, Gdk.Monitor? screen) {
    var b = new Bar.Bars.bare ((name) => n.opened += name, (name, where) => {
        if (where == null)
            n.drawn += name + " nowhere";
        else
            n.drawn += "%s %g %s".printf (name, where.x, where.monitor == screen ? "on the screen" : "elsewhere");
    });
    b.background = (fn) => fn ();
    b.show_later = (name, view) => n.later += name;
    b.click = (ws) => n.clicked += ws;
    b.buttons = () => "{}";
    b.spawn = (argv) => n.ran += joined (argv, "\t");
    return b;
}

void bar_steps (Gtk.Application app) {
    string[] errors = {};
    var style = new Gtk.CssProvider ();
    style.parsing_error.connect ((section, e) => errors += e.message);
    style.load_from_string (Kit.bar_css ());
    check ("the bar's stylesheet parses (kit.bar_css)", errors.length == 0, joined (errors));
    Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);

    Theme.load ();
    var H = Theme.BAR_HEIGHT;
    var XXS = Kit.XXS (), XS = Kit.XS ();
    var ITEM = H - 2 - 2 * XXS;   // DESIGN.md → Space and size: a bar button's height
    var SETTINGS = bar_settings ({}, COLLAPSED);
    var view = new Bar.BarView ((name, button, x) => {}, SETTINGS);
    view.set_size_request (1900, H);
    var fixed = new Gtk.Fixed ();
    fixed.put (view, 0, 0);
    var win = new Gtk.Window ();
    win.application = app;
    win.child = fixed;
    win.set_opacity (0.01);
    win.present ();
    var any = false;
    foreach (var s in view.status.get_values ())
        any = any || s.get_visible ();
    check ("before its watcher speaks, a status item isn't there (no empty space to hover)", !any);
    view.update ("workspaces", {workspaces_view ()});
    var clock = Bar.clock_view (SETTINGS, new DateTime.local (2026, 12, 17, 15, 5, 9));
    view.update ("clock", clock);
    view.update ("weather", {g (0xF0590) + "  9°", "cloudy stale"});
    view.update ("app", {"Firefox"});
    view.update ("media", {g (0xF075A) + "  A song", g (0xF075A) + "  A song", "playing"});
    foreach (var name in Bar.STATUS)
        view.update (name, {g (0xF0001), name + " value", ""});
    view.update ("upd", {"", "", ""});
    view.update ("health", {g (0xF0001), "Hot", "warning"});
    idle_for (0.7);   // laid out, and every fade (motion.duration) over

    // ── sizes: DESIGN.md → Space and size ──
    var ws = view.ws;
    var active = bounds (ws["1"], view), other = bounds (ws["2"], view);
    check ("a bar button is bar.height − 2 − 2 × xxs high, standing xxs inside the 1px outline",
           active != null && active[3] == ITEM && active[1] == 1 + XXS, "%s %d".printf (said (active), ITEM));
    check ("a workspace button is as wide as it's high, the active one half as wide again",
           other != null && active != null && other[2] == ITEM && active[2] == ITEM * 3 / 2,
           said (other) + " " + said (active));
    var launcher = view.get_first_child ();
    var power = view.get_last_child ();
    var lb = bounds (launcher, view), pb = bounds (power, view);
    check ("the launcher and the power button are squares at the strip's ends, as high as it is inside its outline",
           lb != null && pb != null && lb[0] == 0 && lb[1] == 0 && lb[2] == H && lb[3] == H - 1
           && pb[0] + pb[2] == 1900 && pb[1] == 0 && pb[2] == H && pb[3] == H - 1, said (lb) + " " + said (pb));
    var main_box = launcher.get_next_sibling ();
    var mb = bounds (main_box, view);
    check ("…and the bar's parts fill the room between them", mb != null && pb != null && mb[0] == H && pb[0] == mb[0] + mb[2], said (mb));

    // ── what the watchers said ──
    string[] there = {};
    foreach (var n in view.ws_names)
        if (ws[n].get_visible ())
            there += n;
    check ("workspaces: the ones there show, a gone one doesn't", joined (there) == "1, 2, 3, special", joined (there));
    check ("workspaces: classes are the layout and the state (empty draws nothing, so it's dropped: the "
           + "kit's .empty would pad it)", same_set (ws["2"].get_css_classes (), {"ws", "master", "occupied"})
           && !ws["3"].has_css_class ("empty"), css (ws["2"]) + " / " + css (ws["3"]));
    check ("the scratchpad's button, a glyph alone, is named by its tooltip",
           ws["special"].get_tooltip_text () == "Scratchpad");
    check ("the clock: 24-hour with seconds, the date beside it", "15:05:09" in view.time.get_label ()
           && "Thu 17 Dec" in view.date.get_label (), view.time.get_label () + " " + view.date.get_label ());
    var ab = bounds (view.app, view), sb = bounds (ws["special"], view), wb = bounds (view.weather, view);
    var db = bounds (view.date, view), tb = bounds (view.time, view), cb = bounds (view.media, view);
    check ("the app in use is named after the workspaces", view.app.get_visible () && view.app.get_text () == "Firefox"
           && ab != null && sb != null && ab[0] >= sb[0] + sb[2], said (sb) + " " + said (ab));
    check ("the right end: what's playing, then the weather, the date and the time last", cb != null && wb != null
           && db != null && tb != null && mb != null && cb[0] < wb[0] && wb[0] + wb[2] <= db[0] && db[0] + db[2] <= tb[0]
           && mb[0] + mb[2] - tb[0] - tb[2] == 2 * XS + Kit.S (), @"$(said (cb)) $(said (wb)) $(said (db)) $(said (tb)) $(said (mb))");
    view.update ("app", {"A name that is far too long for a bar"});
    check ("…a long name is cut", view.app.get_text ().char_count () == Bar.APP_LONGEST, view.app.get_text ());
    view.update ("app", {"R&D <b>"});
    check ("…a name with & or < is shown as it is", view.app.get_text () == "R&D <b>", view.app.get_text ());
    view.update ("app", {""});
    check ("…and with no window in use there's no name", !view.app.get_visible ());
    var t12 = Bar.clock_view (bar_settings ({}, {}, false, false),
                              new DateTime.local (2026, 12, 17, 15, 5, 9))[0];
    check ("…or 03:05 PM", t12.has_suffix ("03:05 PM"), t12);
    check ("the weather: old data is marked (stale)", view.weather.has_css_class ("stale"));
    var play = view.player["play"];
    check ("what's playing shows, its play button says Pause", view.media.get_visible ()
           && play.get_label () == Media.PAUSE && play.get_tooltip_text () == "Pause");
    view.update ("media", {"", "", "stopped"});
    check ("…and goes when nothing plays", !view.media.get_visible ());
    var health = view.status["health"], audio = view.status["audio"];
    check ("a status item with nothing to say (no updates waiting) isn't there", !view.status["upd"].get_visible ());
    var C = Theme.COLORS;
    check ("a status glyph is teal, its value fg (DESIGN.md → Colour)",
           colour (audio.glyph) == C["teal"] && colour (audio.value) == C["fg"],
           colour (audio.glyph) + " " + colour (audio.value));
    check ("a state colours glyph and value alike: a warning is yellow",
           colour (health.glyph) == C["yellow"] && colour (health.value) == C["yellow"],
           colour (health.glyph) + " " + colour (health.value));
    var behind_ok = view.more != null;
    foreach (var n in Bar.STATUS)
        behind_ok = behind_ok && inside (view.status[n], view.more) == (n in COLLAPSED);
    check ("the items behind ‹ are [bar] collapsed's, the rest beside it", behind_ok);
    var all = new GenericArray<Gtk.Widget> ();
    walk (view, all);
    string[] tips = {};
    foreach (var w in all.data) {
        var tip = w.get_tooltip_text ();
        if (tip != null && tip != "" && !(tip in tips))
            tips += tip;
    }
    check ("every glyph-only button is named by a tooltip, and nothing else has one (DESIGN.md → Words)",
           same_set (tips, {"App drawer", "Power menu", "Settings", "More icons", "Scratchpad", "Previous", "Play",
                            "Next"}), joined (tips));
    var hover = (Gtk.EventControllerMotion) controller (audio, typeof (Gtk.EventControllerMotion));
    hover.enter (1.0, 1.0);
    var shown = audio.slide.get_reveal_child ();
    hover.leave ();
    check ("a status item's value slides out on hover, and back", shown && !audio.slide.get_reveal_child ());
    string[] scrolls = {};
    foreach (var n in Bar.STATUS)
        if (controller (view.status[n], typeof (Gtk.EventControllerScroll)) != null)
            scrolls += n;
    check ("scrolling changes a level: night light, brightness, volume", same_set (scrolls, {"night", "bright", "audio"}),
           joined (scrolls));

    // its window, set up but never shown, and never a layer here (RICE_TEST_WINDOWS)
    var screen = (Gdk.Monitor) Gdk.Display.get_default ().get_monitors ().get_item (0);
    var layer = new Bar.Bar (app, screen, new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0));
    check ("the bar asks for its height: windows start a gap below it", layer.zone == H, layer.zone.to_string ());
    check ("…and a test's bar is an ordinary window, never a layer (RICE_TEST_WINDOWS)",
           !layer.layered && !GtkLayerShell.is_layer_window (layer) && layer.has_css_class ("bar-window"));
    layer.destroy ();
    layer_settings (app, screen);

    var trimmed = new Bar.BarView ((n, b, x) => {}, bar_settings ({"app", "media", "weather", "tray", "notif"}, {}));
    trimmed.update ("app", {"Firefox"});
    check ("[bar] hidden: those items aren't built", !("notif" in trimmed.status) && trimmed.app == null && trimmed.weather == null
           && trimmed.media == null && trimmed.more == null && trimmed.tray.get_parent () == null);

    // ── clicks: what each would start ──
    var noted = new Noted ();
    var b = noting (noted, screen);
    b.act ("launcher", "1");
    b.act ("power", "1");
    b.act ("launcher", "3");
    check ("the launcher opens the app drawer, the power button the power menu (a left click)",
           joined (noted.opened) == "apps, power", joined (noted.opened));
    b.act ("upd", "1", 100.0, screen);
    b.act ("clock", "1");
    var want_drawn = "updates %g on the screen, clock nowhere".printf (100.0);
    check ("a left click opens its drawer in the desktop, under the spot clicked (the bar is a gap in)",
           joined (noted.drawn) == want_drawn, joined (noted.drawn));
    noted.ran = {};
    b.act ("audio", "2");
    b.act ("audio", "up");
    check ("audio: the middle button mutes, the wheel turns it up (to 100% at most)",
           joined (noted.ran, " | ") == "wpctl\tset-mute\t@DEFAULT_AUDIO_SINK@\ttoggle | "
           + "wpctl\tset-volume\t-l\t1\t@DEFAULT_AUDIO_SINK@\t5%+", joined (noted.ran, " | "));
    b.act ("ws-2", "1");
    check ("a workspace button: go there, or the next layout (Workspaces.click), then redraw",
           noted.clicked.length == 1 && noted.clicked[0] == 2 && joined (noted.later) == "workspaces");
    Weather.load ();
    Weather.CACHE = Path.build_filename (scratch, "weather-test.json");   // the test's own, never yours
    try {
        FileUtils.set_contents (Weather.CACHE, "");
    } catch (FileError e) {
    }
    Bard.wake_event ("weather").clear ();
    b.act ("weather", "3");
    check ("the weather's right click looks again now", !FileUtils.test (Weather.CACHE, FileTest.EXISTS)
           && Bard.wake_event ("weather").is_set ());
    string[] missing = {};
    foreach (var a in Bar.ACTIONS ())
        foreach (var word in a.argv)   // a pop-up's script is among its words
            if (word.has_prefix ("/") && !FileUtils.test (word, FileTest.EXISTS) && !word.has_suffix ("rice-settings")
                && !(word in missing))
                missing += word;
    check ("every script a click starts is there", missing.length == 0, joined (missing));

    // ── one view for all bars ──
    b.windows.add (new Bar.Shown (null, view));
    b.update ("audio", {g (0xF0002), "Muted", "muted"});
    check ("a watcher's view reaches every bar", audio.value.get_label () == "Muted"
           && audio.value.has_css_class ("muted"));
    audio.value.set_label ("touched");
    b.update ("audio", {g (0xF0002), "Muted", "muted"});
    var kept = audio.value.get_label ();
    b.update ("audio", {g (0xF0002), "40%", ""});
    check ("a view that hasn't changed isn't drawn again; a new one is", kept == "touched"
           && audio.value.get_label () == "40%", kept + " " + audio.value.get_label ());

    items (view, SETTINGS);
    clicks (noted, screen);
    idle_for (0.1);
    screens (app, screen);
    plugged_in (app);
    win.destroy ();
    idle_for (0.1);
    real_spawn (screen);
    layers ();
    in_focus ();
}

/* The bar's layer, built to be asked and never shown: RICE_TEST_WINDOWS is off only while
 * it's made. */
void layer_settings (Gtk.Application app, Gdk.Monitor screen) {
    Environment.unset_variable ("RICE_TEST_WINDOWS");
    var bar = new Bar.Bar (app, screen, new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0));
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    string[] edges = {};
    foreach (var e in new GtkLayerShell.Edge[] {GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.LEFT, GtkLayerShell.Edge.RIGHT,
                                                GtkLayerShell.Edge.BOTTOM})
        edges += GtkLayerShell.get_anchor (bar, e) ? GtkLayerShell.get_margin (bar, e).to_string () : "no";
    check ("the bar's layer lies along the top of its screen, from edge to edge, and keeps its height free",
           GtkLayerShell.is_layer_window (bar) && GtkLayerShell.get_monitor (bar) == screen
           && joined (edges) == "0, 0, 0, no" && GtkLayerShell.get_exclusive_zone (bar) == Theme.BAR_HEIGHT,
           @"$(joined (edges)); $(GtkLayerShell.get_exclusive_zone (bar))");
    check ("…under what's full screen, and it never takes a key", GtkLayerShell.get_layer (bar) == GtkLayerShell.Layer.TOP
           && GtkLayerShell.get_keyboard_mode (bar) == GtkLayerShell.KeyboardMode.NONE
           && GtkLayerShell.get_namespace (bar) == "bar");
    bar.destroy ();
}

/* Each item draws its watcher's view: the text, the glyph, the classes and the tooltip. */
void items (Bar.BarView view, Json.Object settings) {
    string[] off = {};
    var i = 0;
    foreach (var name in Bar.STATUS) {
        var icon = g (0xF0100 + i++);
        view.update (name, {icon, name + " says", "state-" + name + " also"});
        var s = view.status[name];
        if (!(s.get_visible () && s.glyph.get_label () == icon && s.value.get_label () == name + " says"
              && same_set (s.glyph.get_css_classes (), {"glyph", "state-" + name, "also"})
              && same_set (s.value.get_css_classes (), {"value", "state-" + name, "also"})
              && s.get_tooltip_text () == null && s.has_css_class ("status-item") && s.has_css_class (name)))
            off += "%s: %s / %s / %s".printf (name, s.glyph.get_label (), s.value.get_label (), css (s.glyph));
    }
    check ("each status item shows its watcher's glyph and value, its state as a class on both, and no tooltip",
           off.length == 0, joined (off, "; "));
    check ("a status item keeps its round corners when its parts are filled (a critical battery)",
           view.status["bat"].overflow == Gtk.Overflow.HIDDEN);
    view.update ("upd", {"", "", ""});
    view.update ("idle", {"", "Off", "deactivated"});
    check ("an item with a value but no glyph is still there; one with neither isn't",
           view.status["idle"].get_visible () && !view.status["upd"].get_visible ());

    view.update ("workspaces", {workspaces_view ()});
    var ws = view.ws;
    check ("a workspace button shows its number, its classes and its tooltip from the view",
           ws["1"].get_text () == "1" && same_set (ws["1"].get_css_classes (), {"ws", "dwindle", "active"})
           && ws["1"].get_tooltip_text () == null && ws["special"].get_text () == Workspaces.SPECIAL_ICON
           && same_set (ws["special"].get_css_classes (), {"ws", "special"})
           && !ws["6"].get_visible () && !ws["10"].get_visible (), css (ws["1"]) + " / " + css (ws["special"]));
    view.update ("workspaces", {"""{"4": {"text": "4", "class": "master occupied"}}"""});
    check ("…a class given as one text works too, and a button the view leaves out goes",
           same_set (ws["4"].get_css_classes (), {"ws", "master", "occupied"}) && ws["4"].get_visible () && !ws["1"].get_visible (), css (ws["4"]));

    var now = new DateTime.local (2026, 1, 2, 9, 3, 4);
    var c = Bar.clock_view (settings, now);
    view.update ("clock", c);
    check ("the clock shows clock_view's time and date", view.time.get_text () == "09:03:04"
           && view.date.get_text () == "Fri 02 Jan",
           view.time.get_label () + " " + view.date.get_label ());
    var plain = Bar.clock_view (new Json.Object (), now)[0];
    check ("…24-hour without seconds when rice.toml [bar] says nothing", plain == "09:03", plain);

    view.update ("weather", {"<span color='#" + "123456'>x</span>  21°", "clear"});   // rice check reads this file
    check ("the weather shows its markup and its kind as a class", view.weather.get_text () == "x  21°"
           && same_set (view.weather.get_css_classes (), {"weather", "clear"}), css (view.weather));

    view.update ("media", {"<b>A</b> song", "A song", "paused"});
    var play = view.player["play"];
    check ("paused: what's playing still shows, its play button says Play, its class is paused",
           view.media.get_visible () && view.now.get_text () == "A song"
           && same_set (view.now.get_css_classes (), {"now", "paused"})
           && play.get_label () == Media.PLAY && play.get_tooltip_text () == "Play", css (view.now));
    view.update ("nothing-of-ours", {"x"});
    check ("a view no item has changes nothing (and doesn't fail)", view.now.get_text () == "A song");
}

/* The bar's DRAWER_OF and ACTIONS, written out by hand: what bar.vala's tables must
 * say. */
const string[] PY_DRAWERS = {"idle=idle", "night=night", "health=health", "upd=updates", "vault=vault", "bat=battery",
                             "bright=bright", "audio=audio", "net=net", "bt=bt", "clock=clock", "weather=weather",
                             "media=media"};
const string[] PY_ACTIONS = {
    "idle 2\t{bin}/idle\ttoggle", "idle 3\t{bin}/idle\thour",
    "night 2\t{bin}/nightlight\ttoggle", "night up\t{bin}/nightlight\twarmer", "night down\t{bin}/nightlight\tcooler",
    "health 2\t{hypr}/popup.sh\tsysmon\tSystem monitor\tbtop",
    "upd 2\t{hypr}/popup.sh\tsysupdate\tSystem update\t{hypr}/sysupdate.sh", "upd 3\t{bin}/updates\tcheck",
    "bright 2\t{bin}/brightness\tpreset", "bright 3\t{bin}/brightness\tsync", "bright up\t{bin}/brightness\tup",
    "bright down\t{bin}/brightness\tdown",
    "audio 2\twpctl\tset-mute\t@DEFAULT_AUDIO_SINK@\ttoggle", "audio 3\twpctl\tset-mute\t@DEFAULT_AUDIO_SOURCE@\ttoggle",
    "audio up\twpctl\tset-volume\t-l\t1\t@DEFAULT_AUDIO_SINK@\t5%+", "audio down\twpctl\tset-volume\t@DEFAULT_AUDIO_SINK@\t5%-",
    "net 2\tkitty\t-e\tnmtui",
    "bt 2\tkitty\t-e\tbluetoothctl",
    "bt 3\tsh\t-c\tif bluetoothctl show | grep -q 'Powered: yes'; then bluetoothctl power off; else bluetoothctl power on; fi",
    "vault 2\t{bin}/vault\tlock",
    "notif 1\t{bin}/notifications\tshow", "notif 3\t{bin}/notifications\tdnd\ttoggle",
    "media 2\t{bin}/media\tctl\tplay-pause", "media 3\t{bin}/media\tctl\tnext",
    "prev 1\t{bin}/media\tctl\tprevious", "play 1\t{bin}/media\tctl\tplay-pause", "next 1\t{bin}/media\tctl\tnext",
    "settings 1\t{home}/.local/bin/rice-settings",
    "ws up\thyprctl\tdispatch\thl.dsp.focus({ workspace = 'e-1' })",
    "ws down\thyprctl\tdispatch\thl.dsp.focus({ workspace = 'e+1' })"
};

string py_words (string line) {
    var words = line.substring (line.index_of ("\t") + 1);
    return words.replace ("{bin}", Path.build_filename (tree, "bin")).replace ("{hypr}",
        Path.build_filename (tree, "hypr/scripts")).replace ("{home}", Environment.get_home_dir ());
}

/* What act () does for (name, button), by the tables above. */
string py_act (string name, string button) {
    foreach (var d in PY_DRAWERS)
        if (button == "1" && d.has_prefix (name + "="))
            return "drawer " + d.substring (name.length + 1);
    if (name == "launcher" || name == "power")
        return button == "1" ? "menu " + (name == "launcher" ? "apps" : "power") : "nothing";
    if (name.has_prefix ("ws-"))
        return name == "ws-special" ? "run " + Path.build_filename (tree, "bin/workspaces") + "\tspecial"
                                    : "click %s, then redraw".printf (name.substring (3));
    if (name == "weather" && button == "3")
        return "look again";
    foreach (var a in PY_ACTIONS)
        if (a.has_prefix ("%s %s\t".printf (name, button)))
            return "run " + py_words (a);
    return "nothing";
}

/* The clicks: from each widget to the bar's act (), and from act () to what it starts. */
void clicks (Noted noted, Gdk.Monitor screen) {
    // the whole table: every name and every button, as the tables above have them
    string[] names = {"launcher", "power", "settings", "ws-2", "ws-special", "prev", "play", "next", "notif",
                      "nothing-here"};
    foreach (var n in Bar.STATUS)
        names += n;
    names += "clock";
    names += "weather";
    names += "media";
    names += "ws";
    string[] off = {};
    foreach (var name in names) {
        foreach (var button in new string[] {"1", "2", "3", "up", "down"}) {
            noted.clear ();
            var b = noting (noted, screen);
            Bard.wake_event ("weather").clear ();
            b.act (name, button);
            string got;
            if (noted.drawn.length > 0)
                got = "drawer " + noted.drawn[0].split (" ")[0];
            else if (noted.opened.length > 0)
                got = "menu " + noted.opened[0];
            else if (noted.ran.length > 0)
                got = "run " + noted.ran[0];
            else if (noted.clicked.length > 0)
                got = "click %d, then redraw".printf (noted.clicked[0]);
            else if (Bard.wake_event ("weather").is_set ())
                got = "look again";
            else
                got = "nothing";
            var want = py_act (name, button);
            if (got != want || noted.drawn.length + noted.opened.length + noted.ran.length + noted.clicked.length > 1)
                off += "%s %s: %s, not %s".printf (name, button, got, want);
        }
    }
    check ("every click and scroll does what the tables say: its drawer, its menu or its command (DRAWER_OF, ACTIONS)",
           off.length == 0, joined (off, "; "));
    string[] drawers = {};
    foreach (var d in PY_DRAWERS)
        drawers += d.split ("=")[1];
    string[] vala_drawers = {};
    var table = Bar.DRAWER_OF ();
    foreach (var d in table.get_values ())
        vala_drawers += d;
    check ("…the drawers are the thirteen", same_set (vala_drawers, drawers), joined (vala_drawers));

    // from each widget: a click (no real button: 0) and a scroll
    string[] acted = {};
    var w = new Bar.BarView ((name, button, x) => acted += "%s %s %s".printf (name, button, x != null ? "x" : "-"),
                             bar_settings ({}, COLLAPSED));
    var fixed = new Gtk.Fixed ();
    fixed.put (w, 0, 0);
    var win = new Gtk.Window ();
    win.child = fixed;   // a root: where a click was is known
    var all = new GenericArray<Gtk.Widget> ();
    walk (w, all);
    foreach (var widget in all.data) {
        var click = controller (widget, typeof (Gtk.GestureClick));
        if (click != null)
            ((Gtk.GestureClick) click).pressed (1, 4.0, 4.0);
    }
    string[] want = {"launcher 0 -", "power 0 -", "settings 0 -", "clock 0 x", "weather 0 x", "media 0 x",
                     "prev 1 -", "play 1 -", "next 1 -"};
    foreach (var n in Workspaces.ALL)
        want += "ws-%d 1 -".printf (n);
    want += "ws-special 1 -";
    foreach (var n in Bar.STATUS)
        want += "%s 0 x".printf (n);
    check ("a click on each item reaches the bar with its name and where it was; a workspace or player button "
           + "takes any button as the left one", same_set (acted, want), joined (acted));
    var more = w.more;
    var m = more.get_parent ().get_last_child ();
    var gesture = (Gtk.GestureClick) controller (m, typeof (Gtk.GestureClick));
    gesture.pressed (1, 4.0, 4.0);   // button 0: not the left one
    check ("‹ opens only on a left click", !more.get_reveal_child ());
    acted = {};
    foreach (var widget in all.data) {
        var scroll = controller (widget, typeof (Gtk.EventControllerScroll));
        if (scroll != null) {
            bool done;
            Signal.emit_by_name (scroll, "scroll", 0.0, -1.0, out done);
            Signal.emit_by_name (scroll, "scroll", 0.0, 1.0, out done);
        }
    }
    check ("the wheel over the workspaces, night light, brightness or volume: up and down",
           same_set (acted, {"ws up -", "ws down -", "night up -", "night down -", "bright up -", "bright down -",
                             "audio up -", "audio down -"}), joined (acted));
    win.destroy ();
}

/* Bars.screens, shown and tick: a bar on every screen, in the tests' windows. */
void screens (Gtk.Application app, Gdk.Monitor screen) {
    var noted = new Noted ();
    var b = noting (noted, screen);
    b.app = app;
    b.settings = bar_settings ({}, {});
    b.update ("audio", {g (0xF0002), "40%", ""});   // before any bar: kept for the bars to come
    b.screens ();
    var n = Gdk.Display.get_default ().get_monitors ().get_n_items ();
    var layered = false;
    foreach (var s in b.windows.data)
        layered = layered || GtkLayerShell.is_layer_window ((Gtk.Window) s.win);
    check ("a bar on every screen, each an ordinary window in a test, never a layer",
           b.windows.length == n && n > 0 && !layered, "%u screens, %d bars".printf (n, b.windows.length));
    var first = b.windows[0].view;
    check ("a screen's new bar shows what the watchers said before it came",
           first.status["audio"].value.get_label () == "40%", first.status["audio"].value.get_label ());
    idle_for (0.3);
    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null) {
        var where = workspaces_of (Posix.getpid ());
        var hidden = where.length > 0;
        foreach (var w in where)
            hidden = hidden && w.has_prefix ("special:rice-tests");
        check ("its windows are on the tests' hidden workspace, never on the screen", hidden, joined (where));
    }
    b.shown (false);
    var vis = false;
    foreach (var s in b.windows.data)
        vis = vis || s.win.get_visible ();
    check ("focus mode: every bar hidden", !vis);
    b.screens ();
    vis = false;
    foreach (var s in b.windows.data)
        vis = vis || s.win.get_visible ();
    check ("…a screen plugged in meanwhile gets its bar hidden too", !vis && b.windows.length == n);
    b.shown (true);
    var all = true;
    foreach (var s in b.windows.data)
        all = all && s.win.get_visible ();
    check ("…and shown again, every bar is back", all);
    b.settings = bar_settings ({}, {}, true, true);
    b.tick ();
    var t = b.windows[0].view.time.get_text ();
    MatchInfo mi;
    var shape = /^\d\d:\d\d:\d\d$/.match (t, 0, out mi);
    check ("the clock ticks: shown at once, as rice.toml [bar] says (seconds)", shape, t);
    var noon = new DateTime.local (2026, 12, 17, 12, 0, 0);
    check ("…again at the next minute, looking every 5 s: after a sleep it's right within that",
           Bar.Bars.until_next (noon, false) == 5000 && Bar.Bars.until_next (noon.add_seconds (57.25), false) == 2750
           && Bar.Bars.until_next (noon.add_seconds (0.25), true) == 750,
           @"$(Bar.Bars.until_next (noon, false)) $(Bar.Bars.until_next (noon.add_seconds (57.25), false))");
    noted.clear ();
    Bard.wake_event ("idle").clear ();
    b.poke ();
    check ("a poke re-reads what's polled now and redraws the workspace buttons",
           Bard.wake_event ("idle").is_set () && joined (noted.later) == "workspaces", joined (noted.later));
    foreach (var s in b.windows.data)
        s.win.destroy ();
}

/* The whole bar, as the desktop makes it, but with every item hidden, so no watcher and no
 * tray start; its pid file goes to a runtime folder of the test's own. */
void plugged_in (Gtk.Application app) {
    var own = Path.build_filename (scratch, "whole");
    string[] names = {"\"tray\"", "\"weather\""};
    var watchers = Bard.watchers ((name) => (view) => {});
    foreach (var e in watchers.data)
        names += "\"%s\"".printf (e.name);
    string?[] saved = {Environment.get_variable ("XDG_RUNTIME_DIR"), Environment.get_variable ("HYPPUCCIN_ROOT")};
    try {
        DirUtils.create_with_parents (Path.build_filename (own, "run"), 0700);
        FileUtils.set_contents (Path.build_filename (own, "rice.toml"), "[bar]\nhidden = [%s]\n".printf (joined (names)));
    } catch (FileError e) {
        check ("a screen plugged in or out: the bars are made again", false, e.message);
        return;
    }
    Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (own, "run"), true);
    Environment.set_variable ("HYPPUCCIN_ROOT", own, true);
    var hidden = names_hidden ();
    if (hidden != names.length) {   // else real watchers would start
        check ("a screen plugged in or out: the bars are made again", false, @"$hidden of $(names.length) items hidden");
    } else {
        var b = new Bar.Bars (app, (n) => {}, (n, w) => {});
        var before = b.windows[0].win;
        b.monitors.items_changed (0, 0, 0);   // GDK's word that the screens changed
        check ("a screen plugged in or out: the bars are made again", b.windows.length == (int) b.monitors.get_n_items ()
               && b.windows[0].win != before && b.windows[0].win.get_visible () && !before.get_visible ());
        foreach (var s in b.windows.data)
            s.win.destroy ();
        b.windows = new GenericArray<Bar.Shown> ();
        b.stop ();
    }
    if (saved[0] != null)
        Environment.set_variable ("XDG_RUNTIME_DIR", saved[0], true);
    else
        Environment.unset_variable ("XDG_RUNTIME_DIR");
    Environment.set_variable ("HYPPUCCIN_ROOT", saved[1] ?? tree, true);
}

/* How many items rice.toml hides now, as the bar reads it. */
int names_hidden () {
    var h = Common.bar_settings ().get_member ("hidden");
    return h != null && h.get_node_type () == Json.NodeType.ARRAY ? (int) h.get_array ().get_length () : 0;
}

/* The Hyprland workspaces of a process's windows (read-only hyprctl). */
string[] workspaces_of (int pid) {
    string[] names = {};
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (Common.cmd_out ({"hyprctl", "-j", "clients"}));
        foreach (var node in parser.get_root ().get_array ().get_elements ()) {
            var o = node.get_object ();
            if (o.get_int_member ("pid") == pid)
                names += o.get_object_member ("workspace").get_string_member ("name");
        }
    } catch (Error e) {
    }
    return names;
}

/* A click's command, really started (Common.spawn, setsid), reaching a stand-in wpctl
 * first on PATH that notes its words. */
void real_spawn (Gdk.Monitor screen) {
    var bins = Path.build_filename (scratch, "stand-ins");
    var log = Path.build_filename (scratch, "wpctl.log");
    DirUtils.create_with_parents (bins, 0755);
    FileUtils.remove (log);   // an earlier run's
    var wpctl = Path.build_filename (bins, "wpctl");
    try {
        FileUtils.set_contents (wpctl, "#!/bin/sh\necho \"$*\" >> '%s'\n".printf (log));
        FileUtils.chmod (wpctl, 0755);
    } catch (FileError e) {
    }
    var path = Environment.get_variable ("PATH") ?? "/usr/bin";
    Environment.set_variable ("PATH", bins + ":" + path, true);
    if (Environment.find_program_in_path ("wpctl") != wpctl) {   // never the real one
        check ("a click's command starts by itself (setsid), with its words", false, "the stand-in isn't first");
    } else {
        var b = new Bar.Bars.bare ((n) => {}, (n, w) => {});
        b.act ("audio", "2", 10.0, screen);
        wait_until (() => FileUtils.test (log, FileTest.EXISTS), 3);
        idle_for (0.1);
        string text = "";
        try {
            FileUtils.get_contents (log, out text);
        } catch (FileError e) {
        }
        check ("a click's command starts by itself (setsid), with its words",
               text == "set-mute @DEFAULT_AUDIO_SINK@ toggle\n", text);
    }
    Environment.set_variable ("PATH", path, true);
}

/* A bar that starts while focus mode is on (a new theme starts the desktop again) stays away. */
void in_focus () {
    var runtime = Environment.get_variable ("XDG_RUNTIME_DIR"), its = Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE");
    var own = Path.build_filename (scratch, "in-focus");
    DirUtils.create_with_parents (own + "/hypr/a-test", 0700);
    Environment.set_variable ("XDG_RUNTIME_DIR", own, true);
    Environment.set_variable ("HYPRLAND_INSTANCE_SIGNATURE", "a-test", true);
    var usual = new Bar.Bars.bare ((n) => {}, (n, w) => {}).hidden_now;
    try {
        FileUtils.set_contents (own + "/hypr/a-test/focus-mode", "");
    } catch (FileError e) {
    }
    var focused = new Bar.Bars.bare ((n) => {}, (n, w) => {}).hidden_now;
    if (runtime != null)
        Environment.set_variable ("XDG_RUNTIME_DIR", runtime, true);
    else
        Environment.unset_variable ("XDG_RUNTIME_DIR");
    if (its != null)
        Environment.set_variable ("HYPRLAND_INSTANCE_SIGNATURE", its, true);
    else
        Environment.unset_variable ("HYPRLAND_INSTANCE_SIGNATURE");
    check ("the bar stays hidden when the desktop starts again in focus mode", !usual && focused, @"$usual $focused");
}

void layers () {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (Common.cmd_out ({"hyprctl", "-j", "layers"}));
        string[] mine = {};
        var mons = parser.get_root ().get_object ();
        foreach (var mon in mons.get_members ()) {
            var levels = mons.get_object_member (mon).get_object_member ("levels");
            foreach (var level in levels.get_members ())
                foreach (var ly in levels.get_array_member (level).get_elements ()) {
                    var o = ly.get_object ();
                    if (o.get_string_member ("namespace") == "bar" && o.get_int_member ("pid") == Posix.getpid ())
                        mine += mon;
                }
        }
        check ("no bar of this test ever reached the screen", mine.length == 0, joined (mine));
    } catch (Error e) {
        check ("no bar of this test ever reached the screen", false, "couldn't ask Hyprland: " + e.message);
    }
}

// ── Bar facts: the bar's poke (./test quick) ──

/* A program, its exit status (128 + a signal) or -1 while it runs. */
class Run {
    public Subprocess proc;
    public string output = "";
    bool done = false;

    public Run (string[] argv, string[]? env = null, bool capture = false) throws Error {
        var launcher = new SubprocessLauncher (capture ? SubprocessFlags.STDOUT_PIPE : SubprocessFlags.NONE);
        if (env != null)
            launcher.set_environ (env);
        proc = launcher.spawnv (argv);
        if (capture)
            read.begin (new DataInputStream (proc.get_stdout_pipe ()));
        proc.wait_async.begin (null, () => done = true);
    }

    async void read (DataInputStream s) {
        try {
            string? line;
            while ((line = yield s.read_line_async ()) != null)
                output += line + "\n";
        } catch (Error e) {
        }
    }

    public int finish (double seconds) {
        if (!wait_until (() => done, seconds))
            return -1;
        idle_for (0.05);
        return proc.get_if_exited () ? proc.get_exit_status () : 128 + proc.get_term_sig ();
    }
}

string self_exe () {
    try {
        return FileUtils.read_link ("/proc/self/exe");
    } catch (FileError e) {
        return "";
    }
}

/* This program with another runtime folder (another session's). */
string[] env_with_runtime (string dir) {
    return Environ.set_variable (Environ.get (), "XDG_RUNTIME_DIR", dir, true);
}

void copy (string from, string to) throws Error {
    File.new_for_path (from).copy (File.new_for_path (to), FileCopyFlags.OVERWRITE);
    FileUtils.chmod (to, 0755);
}

/* A desktop-shell that pokes itself, as a drawer does (kit-test has whom a poke reaches). */
void bar_facts () {
    try {
        var own = Path.build_filename (scratch, "own");   // a desktop-shell with its pid in its own pid file
        DirUtils.create_with_parents (Path.build_filename (own, "rice-bar"), 0700);
        FileUtils.chmod (own, 0700);
        copy (self_exe (), Path.build_filename (own, "desktop-shell"));
        var run = new Run ({Path.build_filename (own, "desktop-shell"), "poke-self"}, env_with_runtime (own), true);
        var status = run.finish (10);
        var lines = run.output.strip ().split ("\n");
        check ("the desktop pokes its own bar too, so a drawer's switch shows at once",
               status == 0 && lines.length == 2 && lines[0] == "poked", "%d %s".printf (status, run.output));
        check ("…and its pid file goes when it stops (Bars.stop): no one pokes it then",
               status == 0 && lines.length == 2 && lines[1] == "removed", run.output);
    } catch (Error e) {
        check ("the bar's poke", false, e.message);
    }
}

/* desktop-shell poke-self: a bar listening as the desktop's does, poked by itself. */
int poke_self () {
    if (real_runtime (Environment.get_variable ("XDG_RUNTIME_DIR"))) {
        printerr ("poke-self: only in a runtime folder of the test's own.\n");
        return 2;
    }
    var poked = false;
    var b = new Bar.Bars.bare ((n) => {}, (n, w) => {});
    b.background = (fn) => poked = true;   // the poke's redraw: noted only
    b.listen ();
    Common.bar_signal ();
    wait_until (() => poked, 2);
    print ("%s\n", poked ? "poked" : "not poked");
    b.stop ();
    print ("%s\n", FileUtils.test (Common.BAR_PID (), FileTest.EXISTS) ? "still there" : "removed");
    return 0;
}

// ── The tray, on this session bus of its own ──

const string W = "org.kde.StatusNotifierWatcher";
const string WP = "/StatusNotifierWatcher";

/* A dbusmenu item: enabled, visible are true or false, toggle-state a number, the rest
 * text ("key=value"). */
Variant node (int cid, Variant[] children = {}, string[] props = {}) {
    var dict = new VariantBuilder (new VariantType ("a{sv}"));
    foreach (var p in props) {
        var k = p.substring (0, p.index_of ("="));
        var v = p.substring (p.index_of ("=") + 1);
        Variant value;
        if (k == "enabled" || k == "visible")
            value = new Variant.boolean (v == "true");
        else if (k == "toggle-state")
            value = new Variant.int32 (int.parse (v));
        else
            value = new Variant.string (v);
        dict.add ("{sv}", k, value);
    }
    var kids = new VariantBuilder (new VariantType ("av"));
    foreach (var c in children)
        kids.add ("v", c);
    return new Variant.tuple ({new Variant.int32 (cid), dict.end (), kids.end ()});
}

Variant LAYOUT () {
    return node (0, {node (1, {}, {"label=_Open"}),
                     node (2, {}, {"label=Mute", "toggle-type=checkmark", "toggle-state=1"}),
                     node (3, {}, {"type=separator"}), node (4, {}, {"label=Gone", "enabled=false"}),
                     node (5, {}, {"label=Hidden", "visible=false"}),
                     node (6, {node (7, {}, {"label=Sub item"})}, {"label=More", "children-display=submenu"})});
}

MenuModel? menu_link (MenuModel? model, int i, string kind) {
    return model != null && i < model.get_n_items () ? model.get_item_link (i, kind) : null;
}

string? label (MenuModel? model, int i) {
    if (model == null || i >= model.get_n_items ())
        return null;
    var v = model.get_item_attribute_value (i, "label", null);
    return v != null ? v.get_string () : null;
}

Variant pixmap (int size, uint8[] argb = {255, 255, 0, 0}) {
    var data = new uint8[size * size * 4];
    for (var i = 0; i < data.length; i++)
        data[i] = argb[i % 4];
    return new Variant.tuple ({new Variant.int32 (size), new Variant.int32 (size),
                               new Variant.from_bytes (new VariantType ("ay"), new Bytes (data), true)});
}

Variant pixmaps (Variant[] each) {
    return new Variant.array (new VariantType ("(iiay)"), each);
}

/* A stand-in app with a tray icon, on a connection of its own. without: methods it
 * doesn't have. */
public class App {
    public DBusConnection conn;
    public string path;
    internal string[] calls = {};
    internal string[] without = {};
    public string[] slow = {};
    public HashTable<string, Variant> props = new HashTable<string, Variant> (str_hash, str_equal);

    public App (string address, string path = "/StatusNotifierItem", bool menu = false, string[] without = {})
                throws Error {
        conn = new DBusConnection.for_address_sync (address, DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                    | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        this.path = path;
        this.without = without;
        set_text ("Id", "app");
        set_text ("Title", "");
        set_text ("Status", "Active");
        set_text ("IconName", "");
        set_text ("IconThemePath", "");
        props["IconPixmap"] = pixmaps ({});
        tip ("");
        props["ItemIsMenu"] = new Variant.boolean (false);
        props["Menu"] = new Variant.object_path (menu ? "/Menu" : "/NO_DBUSMENU");
        conn.register_object (path, new AppItem (this));
        if (menu)
            conn.register_object ("/Menu", new AppMenu (this));
    }

    public App set_text (string key, string value) {
        props[key] = new Variant.string (value);
        return this;
    }

    public App tip (string title) {
        props["ToolTip"] = new Variant.tuple ({new Variant.string (""), pixmaps ({}), new Variant.string (title),
                                               new Variant.string ("what it does")});
        return this;
    }

    public string text (string key) {
        return props[key].get_string ();
    }

    /* A method called: noted, and refused if it's one of without. */
    public void method (string name, string args) throws DBusError {
        calls += name + " " + args;
        if (name in slow)
            throw new DBusError.NO_REPLY ("Not yet.");
        if (name in without)
            throw new DBusError.UNKNOWN_METHOD ("No %s here.", name);
    }

    public void register (string service) {
        conn.call.begin (W, WP, W, "RegisterStatusNotifierItem", new Variant.tuple ({new Variant.string (service)}),
                         null, DBusCallFlags.NONE, -1, null);
    }

    public void say (string signal, string? arg = null) {
        try {
            conn.emit_signal (null, path, Tray.ITEM, signal,
                              arg != null ? new Variant.tuple ({new Variant.string (arg)}) : null);
        } catch (Error e) {
        }
    }

    public string[] named () {
        string[] names = {};
        foreach (var c in calls)
            names += c.split (" ")[0];
        return names;
    }
}

[DBus (name = "org.kde.StatusNotifierItem")]
public class AppItem : Object {
    unowned App app;

    public AppItem (App app) {
        this.app = app;
    }

    public void activate (int x, int y) throws DBusError, IOError {
        app.method ("Activate", "%d %d".printf (x, y));
    }

    public void secondary_activate (int x, int y) throws DBusError, IOError {
        app.method ("SecondaryActivate", "%d %d".printf (x, y));
    }

    public void context_menu (int x, int y) throws DBusError, IOError {
        app.method ("ContextMenu", "%d %d".printf (x, y));
    }

    public void scroll (int delta, string orientation) throws DBusError, IOError {
        app.method ("Scroll", "%d %s".printf (delta, orientation));
    }

    public string id { owned get { return app.text ("Id"); } }
    public string title { owned get { return app.text ("Title"); } }
    public string status { owned get { return app.text ("Status"); } }
    public string icon_name { owned get { return app.text ("IconName"); } }
    public string icon_theme_path { owned get { return app.text ("IconThemePath"); } }
    [DBus (signature = "a(iiay)")]
    public Variant icon_pixmap { owned get { return app.props["IconPixmap"]; } }
    [DBus (signature = "(sa(iiay)ss)")]
    public Variant tool_tip { owned get { return app.props["ToolTip"]; } }
    public bool item_is_menu { get { return app.props["ItemIsMenu"].get_boolean (); } }
    public ObjectPath menu { owned get { return new ObjectPath (app.text ("Menu")); } }
    public signal void new_icon ();
    public signal void new_status (string status);
}

[DBus (name = "com.canonical.dbusmenu")]
public class AppMenu : Object {
    unowned App app;

    public AppMenu (App app) {
        this.app = app;
    }

    public void get_layout (int parent, int depth, string[] names, out uint revision,
                            [DBus (signature = "(ia{sv}av)")] out Variant layout) throws DBusError, IOError {
        revision = 1;
        layout = LAYOUT ();
        app.method ("GetLayout", "%d %d".printf (parent, depth));
    }

    public void event (int id, string kind, Variant data, uint time) throws DBusError, IOError {
        app.method ("Event", "%d %s %s %u".printf (id, kind, data.print (false), time));
    }

    public bool about_to_show (int id) throws DBusError, IOError {
        app.method ("AboutToShow", id.to_string ());
        return false;
    }
}

HashTable<string, Variant> answers;

/* An answer that doesn't block (a blocking one would stop the tray from answering). */
void ask (DBusConnection conn, string dest, string path, string iface, string method, Variant args, string key) {
    conn.call.begin (dest, path, iface, method, args, null, DBusCallFlags.NONE, 3000, null, (o, res) => {
        try {
            answers[key] = conn.call.end (res);
        } catch (Error e) {
            answers[key] = new Variant.string ("error: " + e.message);
        }
    });
}

void watcher_prop (DBusConnection conn, string prop) {
    ask (conn, W, WP, Tray.PROPS, "Get", new Variant.tuple ({new Variant.string (W), new Variant.string (prop)}), prop);
}

/* The watcher's property as the bus answered it (null: no answer). */
Variant? answered_prop (string prop) {
    var a = answers[prop];
    if (a == null || !a.is_of_type (new VariantType ("(v)")))
        return null;
    return a.get_child_value (0).get_variant ();
}

string[] registered () {
    var v = answered_prop ("RegisteredStatusNotifierItems");
    return v != null && v.is_of_type (VariantType.STRING_ARRAY) ? v.dup_strv () : new string[0];
}

/* Wait until the tray holds n apps' icons and has read each of them. */
bool read_all (Tray.Tray t, int n) {
    return wait_until (() => {
        var read = 0;
        foreach (var item in t.items.get_values ())
            if (item.props.contains ("Status"))
                read++;
        return t.items.size () == n && read == n;
    }, 5);
}

/* Wait until `who` is in line for the watcher's name (or has it), as the bus says. */
bool in_line (DBusConnection conn, string who) {
    for (var i = 0; i < 50; i++) {
        answers.remove ("line");
        ask (conn, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListQueuedOwners",
             new Variant.tuple ({new Variant.string (W)}), "line");
        wait_until (() => answers["line"] != null, 3);
        var line = answers["line"];
        if (line != null && @"'$who'" in line.print (false))
            return true;
        idle_for (0.05);
    }
    return false;
}

/* A bar's tray icons, in the order the box shows them. */
Tray.Icon[] icons_in (Tray.Tray t, Gtk.Box box) {
    Tray.Icon[] found = {};
    Tray.Box? tb = null;
    foreach (var b in t.boxes.data)
        if (b.box == box)
            tb = b;
    if (tb == null)
        return found;
    for (var w = box.get_first_child (); w != null; w = w.get_next_sibling ())
        foreach (var icon in tb.icons.get_values ())
            if (icon.image == w)
                found += icon;
    return found;
}

string keys_of (Tray.Icon[] icons) {
    string[] keys = {};
    foreach (var i in icons)
        keys += i.item.key;
    return joined (keys);
}

class Popped {
    public Tray.Icon icon;
    public MenuModel model;
    public SimpleActionGroup actions;

    public Popped (Tray.Icon icon, MenuModel model, SimpleActionGroup actions) {
        this.icon = icon;
        this.model = model;
        this.actions = actions;
    }
}

/* An app comes, its menu is opened in every bar (the real one, in a window that never shows)
 * and it quits, its menus still open: its icons, their images and the menus go, and GTK has
 * nothing to complain about. */
void leaves_nothing (Tray.Tray t, Gtk.Box[] boxes, string bus) throws Error {
    var win = new Gtk.Window ();
    var both = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
    win.child = both;
    foreach (var box in boxes)
        both.append (box);
    t.pop = t.popup;
    var app = new App (bus, "/StatusNotifierItem", true);
    app.set_text ("IconName", "rice-test-icon");
    app.register ("/StatusNotifierItem");
    read_all (t, 1);
    int icons = 0, menus = 0, kept = 0;
    foreach (var box in boxes)
        foreach (var icon in icons_in (t, box)) {
            icons++;
            kept += 2;
            icon.weak_ref ((o) => kept--);
            icon.image.weak_ref ((o) => kept--);
            t.clicked (icon, 3);
        }
    wait_until (() => {
        var opened = 0;
        foreach (var box in boxes)
            foreach (var icon in icons_in (t, box))
                if (icon.image.get_first_child () is Gtk.PopoverMenu)
                    opened++;
        return opened == 2;
    }, 5);
    foreach (var box in boxes)
        foreach (var icon in icons_in (t, box)) {
            var menu = icon.image.get_first_child ();
            if (menu is Gtk.PopoverMenu && !menu.get_mapped ()) {
                menus++;
                kept++;
                menu.weak_ref ((o) => kept--);
            }
        }
    var before = complaints;
    app.conn.close_sync ();
    wait_until (() => kept == 0, 5);
    idle_for (0.1);   // what GTK has to say of it
    check ("an app that quits with its menu open leaves nothing behind: no icon, no image, no menu",
           icons == 2 && menus == 2 && kept == 0, @"$icons icons, $menus menus, $kept kept");
    check ("…and GTK has nothing to complain about", complaints == before, @"$(complaints - before)");
    win.destroy ();
}

/* A screen that's unplugged takes its bar along: nothing of the bar holds on to it. */
void bar_goes () {
    var left = 1;
    var view = new Bar.BarView ((name, button, x) => {}, bar_settings ({}, {}));
    view.weak_ref ((o) => left--);
    view = null;
    idle_for (0.1);
    check ("a bar whose screen is gone is freed", left == 0);
}

/* The tray's icons stand in from the edges of their part (DESIGN.md → Space and size). */
void tray_room (Gtk.Application app) {
    var view = new Bar.BarView ((name, button, x) => {}, bar_settings ({}, {}));
    var win = new Gtk.Window ();
    win.application = app;
    win.child = view;
    win.set_opacity (0.01);
    var icon = new Gtk.Image ();
    icon.pixel_size = Tray.SIZE ();
    view.tray.append (icon);
    view.tray.visible = true;
    win.present ();
    wait_until (() => icon.get_width () > 0, 3);
    var around = bounds (view.tray, view), at = bounds (icon, view);
    check ("the tray's icons stand xs in from its start, and from its end", around != null && at != null
           && at[0] - around[0] == Kit.XS () && around[0] + around[2] - at[0] - at[2] == Kit.XS (),
           said (around) + " " + said (at));
    win.destroy ();
}

/* What an app may send where true or false belongs. */
void truths (Tray.Icon icon) {
    var item = icon.item;
    var was = item.props["ItemIsMenu"];
    Variant[] yes = {new Variant.boolean (true), new Variant.string ("x"), new Variant.int32 (1), new Variant.uint32 (1),
                     new Variant.int64 (1), new Variant.double (1), new Variant.byte (1)};
    Variant[] no = {new Variant.boolean (false), new Variant.string (""), new Variant.int32 (0), new Variant.uint32 (0),
                    new Variant.strv ({}), new Variant.int64 (0), new Variant.uint64 (0), new Variant.int16 (0), new Variant.uint16 (0),
                    new Variant.byte (0), new Variant.double (0)};
    string[] wrong = {};
    foreach (var v in yes) {
        item.props["ItemIsMenu"] = v;
        if (!item.truthy ("ItemIsMenu"))
            wrong += v.print (true);
    }
    foreach (var v in no) {
        item.props["ItemIsMenu"] = v;
        if (item.truthy ("ItemIsMenu"))
            wrong += v.print (true);
    }
    if (was != null)
        item.props["ItemIsMenu"] = was;
    else
        item.props.remove ("ItemIsMenu");
    check ("an app's yes or no counts, whatever kind it's sent as", wrong.length == 0, joined (wrong));
}

/* A press on an icon's image itself reaches the tray (popped: the menus shown so far). */
void pressed (Tray.Icon icon, GenericArray<Popped> popped) {
    var before = popped.length;
    var click = controller (icon.image, typeof (Gtk.GestureClick)) as Gtk.GestureClick;
    if (click != null)
        click.pressed (1, 5.0, 5.0);
    wait_until (() => popped.length > before, 5);
    check ("a press on an icon opens its menu", popped.length == before + 1 && popped[before].icon == icon,
           @"$(popped.length - before) menus");
}

/* A menu with something in it that's no menu item: the rest of it shows, and the desktop runs on. */
void odd_menu (Tray.Tray t) {
    Variant item = new Variant ("(i@a{sv}@av)", 3, new Variant.parsed ("{'label': <'Good'>}"), new Variant.array (VariantType.VARIANT, {}));
    Variant[] children = {new Variant.variant (new Variant.string ("not an item")), new Variant.variant (item)};
    var layout = new Variant ("(i@a{sv}@av)", 0, new Variant.parsed ("@a{sv} {}"), new Variant.array (VariantType.VARIANT, children));
    var model = Tray.build_menu (layout, new SimpleActionGroup (), new Tray.Clicker ((id) => {}));
    var first = menu_link (model, 0, "section");
    check ("a tray menu with something else among its items shows the items", first != null && first.get_n_items () == 1
           && label (first, 0) == "Good");
}

/* The menu an icon opens, in a window that never shows. */
void plain_menu (Tray.Tray t, Popped of) {
    var box = of.icon.image.get_parent () as Gtk.Box;
    var win = new Gtk.Window ();
    win.child = box;
    t.popup (of.icon, of.model, of.actions);
    var menu = of.icon.image.get_first_child () as Gtk.PopoverMenu;
    check ("a tray menu is a plain surface, with no arrow", menu != null && !menu.has_arrow, menu == null ? "no menu" : "");
    if (menu != null)
        menu.unparent ();
    win.child = null;
    win.destroy ();
}

void tray_steps () throws Error {
    var bus = Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS") ?? "";
    if (bus == "" || bus == "unix:path=%s/bus".printf (Environment.get_variable ("XDG_RUNTIME_DIR") ?? "")) {
        check ("runs on a session bus of its own (dbus-run-session)", false, "the session's own bus: not used");
        return;
    }
    answers = new HashTable<string, Variant> (str_hash, str_equal);
    // ── the pixmap chooser and the menu builder, on their own ──
    var pix = new GenericArray<Tray.Pixmap> ();
    foreach (var s in new int[] {16, 32, 64}) {
        var p = pixmap (s);
        pix.add (new Tray.Pixmap (s, s, p.get_child_value (2).get_data_as_bytes ()));
    }
    pix.add (new Tray.Pixmap (8, 8, new Bytes ("short".data)));
    string[] picked = {};
    foreach (var n in new int[] {24, 64, 100})
        picked += Tray.texture (pix, n).get_width ().to_string ();
    check ("an app's picture: the closest one a little bigger, else its biggest; a broken one is skipped",
           joined (picked) == "32, 64, 64", joined (picked));
    var one = new GenericArray<Tray.Pixmap> ();
    one.add (new Tray.Pixmap (1, 1, new Bytes ({255, 255, 0, 0})));
    var d = new Gdk.TextureDownloader (Tray.texture (one, 1));
    d.set_format (Gdk.MemoryFormat.R8G8B8A8);
    size_t stride;
    var rgba = d.download_bytes (out stride).get_data ();
    check ("…read as ARGB in network byte order: red stays red",
           rgba[0] == 255 && rgba[1] == 0 && rgba[2] == 0 && rgba[3] == 255,
           "%d %d %d %d".printf (rgba[0], rgba[1], rgba[2], rgba[3]));

    var actions = new SimpleActionGroup ();
    int[] clicked = {};
    var radio = node (0, {node (1, {}, {"label=One", "toggle-type=radio", "toggle-state=1"}),
                          node (2, {}, {"label=Two", "toggle-type=radio", "toggle-state=0"})});
    var model = Tray.menu_model (radio, actions, (id) => clicked += id);
    var states = actions.lookup_action ("i1").get_state ().get_string () + " "
                 + actions.lookup_action ("i2").get_state ().get_string ();
    var target = menu_link (model, 0, "section").get_item_attribute_value (0, "target", null).get_string ();
    check ("a radio item is on when the app says so, drawn as GTK's radio", states == "on off" && target == "on",
           states + " " + target);

    // ── the watcher ──
    var conn = Bus.get_sync (BusType.SESSION);
    var t = new Tray.Tray (conn);
    Gtk.Box[] boxes = {new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0), new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0)};   // two bars' trays
    foreach (var b in boxes)
        b.visible = false;
    t.attach (boxes);
    var look = new App (bus);   // a client of the watcher: it asks, and hears its signals
    string[] heard = {};
    look.conn.signal_subscribe (W, W, null, WP, null, DBusSignalFlags.NONE, (c, s, p, i, name, args) => {
        heard += name + (args.n_children () > 0 ? " " + args.get_child_value (0).get_string () : "");
    });
    ask (look.conn, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetNameOwner",
         new Variant.tuple ({new Variant.string (W)}), W);
    watcher_prop (look.conn, "IsStatusNotifierHostRegistered");
    wait_until (() => answers[W] != null && answers["IsStatusNotifierHostRegistered"] != null, 5);
    var owner = answers[W];
    check ("the tray is the watcher on the session bus", owner != null && owner.is_of_type (new VariantType ("(s)"))
           && owner.get_child_value (0).get_string () == conn.get_unique_name (), owner != null ? owner.print (false) : "");
    var host = answered_prop ("IsStatusNotifierHostRegistered");
    check ("…and says a host is there (apps wait for one)", host != null && host.get_boolean ());
    check ("an empty tray isn't there", !boxes[0].get_visible () && !boxes[1].get_visible ());

    // ── apps come ──
    var icons = Path.build_filename (scratch, "tray-icons");   // an app's own icon folder (IconThemePath)
    DirUtils.create_with_parents (icons, 0755);
    foreach (var name in new string[] {"rice-test-icon", "rice-test-other"})
        FileUtils.set_contents (Path.build_filename (icons, name + ".svg"),
                                "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\">"
                                + "<rect width=\"16\" height=\"16\"/></svg>");
    var alpha = new App (bus, "/StatusNotifierItem", true);
    alpha.set_text ("IconName", "rice-test-icon").set_text ("IconThemePath", icons).set_text ("Title", "alpha");
    alpha.tip ("Alpha app");
    var named_alpha = false;
    Bus.own_name_on_connection (alpha.conn, "org.kde.StatusNotifierItem-1-1", BusNameOwnerFlags.NONE,
                                (c, n) => named_alpha = true, null);
    var beta = new App (bus, "/org/ayatana/NotificationItem/beta");
    beta.set_text ("Title", "Beta").set_text ("IconName", "rice-test-not-there");
    beta.props["IconPixmap"] = pixmaps ({pixmap (16), pixmap (32), pixmap (64)});
    var gamma = new App (bus);
    gamma.set_text ("Status", "Passive").set_text ("Title", "Gamma");
    var delta = new App (bus, "/StatusNotifierItem", true, {"Activate"});
    delta.set_text ("Title", "Delta").set_text ("IconName", "rice-test-icon");
    var menu_only = new App (bus, "/StatusNotifierItem", true);
    menu_only.set_text ("Title", "Epsilon").set_text ("IconName", "rice-test-icon");
    menu_only.props["ItemIsMenu"] = new Variant.boolean (true);
    wait_until (() => named_alpha, 5);
    alpha.register ("org.kde.StatusNotifierItem-1-1");   // by its bus name
    read_all (t, 1);
    beta.register (beta.path);                            // by its path alone: the bus name is the sender's
    read_all (t, 2);
    var came = 2;
    foreach (var app in new App[] {gamma, delta, menu_only}) {
        app.register ("/StatusNotifierItem");
        read_all (t, ++came);
    }
    watcher_prop (look.conn, "RegisteredStatusNotifierItems");
    var a_key = "org.kde.StatusNotifierItem-1-1/StatusNotifierItem";
    wait_until (() => answers["RegisteredStatusNotifierItems"] != null
                      && ("StatusNotifierItemRegistered " + a_key) in heard, 5);
    var keys = registered ();
    var b_key = beta.conn.get_unique_name () + beta.path;
    check ("an app can register by its bus name or by its icon's path alone", a_key in keys && b_key in keys,
           joined (keys));
    check ("…and the watcher says so to all", ("StatusNotifierItemRegistered " + a_key) in heard, joined (heard));
    var first = icons_in (t, boxes[0]);
    var first_keys = keys_of (first);
    check ("every bar shows every icon, in the order the apps came", first.length == 5 && first[0].item.key == a_key
           && first[1].item.key == b_key && keys_of (icons_in (t, boxes[1])) == first_keys, first_keys);
    // a screen plugged in: its new bar gets every icon at once (Bars.screens builds new boxes)
    boxes = {new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0), new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0)};
    foreach (var b in boxes)
        b.visible = false;
    t.attach (boxes);
    var now = icons_in (t, boxes[0]);
    check ("a new screen's bar gets every icon at once, in the same order",
           keys_of (now) == first_keys && boxes[0].get_visible () && boxes[1].get_visible (), keys_of (now));
    if (now.length != 5) {
        check ("the five apps' icons", false, keys_of (now));
        return;
    }
    var a = now[0], b = now[1], gm = now[2], dl = now[3], mo = now[4];
    check ("a passive icon is hidden", !gm.image.get_visible () && a.image.get_visible () && b.image.get_visible ());
    check ("the tray is there once an icon is", boxes[0].get_visible () && boxes[1].get_visible ());
    var search = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).get_search_path ();
    check ("an icon by name, from the app's own icon folder", a.image.get_storage_type () == Gtk.ImageType.ICON_NAME
           && a.image.get_icon_name () == "rice-test-icon" && icons in search, a.image.get_icon_name () ?? "none");
    var want = 64;
    foreach (var s in new int[] {64, 32, 16})
        if (s >= Tray.SIZE () * b.image.get_scale_factor ())   // a 2× screen takes a bigger one
            want = s;
    var paint = b.image.get_paintable ();
    check ("a name the theme lacks: the app's own picture instead",
           b.image.get_storage_type () == Gtk.ImageType.PAINTABLE && paint is Gdk.Texture
           && ((Gdk.Texture) paint).get_width () == want, b.image.get_storage_type ().to_string ());
    check ("its tooltip is its name: the tooltip's title, else its title",
           a.image.get_tooltip_text () == "Alpha app" && b.image.get_tooltip_text () == "Beta",
           "%s %s".printf (a.image.get_tooltip_text (), b.image.get_tooltip_text ()));
    var whole = b.item.pixmaps["IconPixmap"];
    var broken = new GenericArray<Tray.Pixmap> ();
    broken.add (new Tray.Pixmap (8, 8, new Bytes ("short".data)));
    b.item.pixmaps["IconPixmap"] = broken;
    b.show ();
    check ("…and with only broken pictures there's still an icon to click", b.image.get_storage_type () == Gtk.ImageType.ICON_NAME
           && b.image.get_icon_name () == "image-missing", b.image.get_storage_type ().to_string ());
    b.item.pixmaps["IconPixmap"] = whole;
    var calm = b.item.props["Status"];
    b.item.pixmaps["AttentionIconPixmap"] = broken;
    b.item.props["Status"] = new Variant.string ("NeedsAttention");
    b.show ();
    check ("…and with only its picture for attention broken, its everyday one", b.image.get_storage_type () == Gtk.ImageType.PAINTABLE,
           b.image.get_storage_type ().to_string ());
    var everyday = b.item.props["IconName"];
    b.item.props["IconName"] = new Variant.string ("rice-test-icon");
    b.item.pixmaps["AttentionIconPixmap"] = whole;
    b.show ();
    check ("…and its picture for attention shows, also when its everyday icon has a name", b.image.get_storage_type () == Gtk.ImageType.PAINTABLE,
           b.image.get_storage_type ().to_string ());
    if (everyday != null)
        b.item.props["IconName"] = everyday;
    else
        b.item.props.remove ("IconName");
    b.item.pixmaps.remove ("AttentionIconPixmap");
    if (calm != null)
        b.item.props["Status"] = calm;
    else
        b.item.props.remove ("Status");
    b.show ();

    // ── clicks ──
    var popped = new GenericArray<Popped> ();
    t.pop = (icon, m, acts) => popped.add (new Popped (icon, m, acts));
    t.clicked (a, 1);
    t.clicked (a, 2);
    t.clicked (b, 3);
    t.clicked (mo, 1);
    t.clicked (dl, 1);
    var scroll = controller (a.image, typeof (Gtk.EventControllerScroll));
    bool handled;
    Signal.emit_by_name (scroll, "scroll", 0.0, -1.0, out handled);
    wait_until (() => {   // three calls to one app, one to another, and two menus
        var menus = 0;
        foreach (var p in popped.data)
            if (p.icon == mo || p.icon == dl)
                menus++;
        return alpha.calls.length >= 3 && beta.calls.length >= 1 && menus >= 2;
    }, 5);
    var first3 = alpha.calls.length >= 3 ? joined (alpha.calls[0:3]) : joined (alpha.calls);
    check ("left click: Activate; middle: SecondaryActivate; the wheel: Scroll",
           first3 == "Activate 0 0, SecondaryActivate 0 0, Scroll -1 vertical", first3);
    check ("right click without a menu: the app's own ContextMenu", joined (beta.named ()) == "ContextMenu",
           joined (beta.calls));
    Popped? of_mo = null, of_dl = null;
    foreach (var p in popped.data) {
        if (p.icon == mo && of_mo == null)
            of_mo = p;
        if (p.icon == dl)
            of_dl = p;
    }
    check ("left click on an icon that's only a menu: the menu", !("Activate" in menu_only.named ()) && of_mo != null,
           joined (menu_only.calls));
    check ("an app without Activate: its menu instead", delta.named ().length > 0 && delta.named ()[0] == "Activate"
           && of_dl != null, joined (delta.calls));
    var named = menu_only.named ();
    check ("before its menu shows, the app is told (AboutToShow), then asked for it",
           named.length >= 2 && named[0] == "AboutToShow" && named[1] == "GetLayout", joined (menu_only.calls));
    if (of_mo == null)
        return;
    var menu = of_mo.model;
    string[] sections = {};
    for (var s = 0; s < menu.get_n_items (); s++) {
        var section = menu_link (menu, s, "section");
        string[] labels = {};
        for (var i = 0; section != null && i < section.get_n_items (); i++)
            labels += label (section, i);
        sections += "[" + joined (labels) + "]";
    }
    check ("the menu: a separator starts a section, a hidden item isn't there",
           joined (sections) == "[_Open, Mute], [Gone, More]", joined (sections));
    var sub = menu_link (menu_link (menu, 1, "section"), 1, "submenu");
    check ("…a submenu holds its items", label (menu_link (sub, 0, "section"), 0) == "Sub item");
    var acts = of_mo.actions;
    check ("…a checked item is checked, a disabled one can't be picked",
           acts.lookup_action ("i2").get_state ().get_boolean () && !acts.lookup_action ("i4").get_enabled ());
    menu_only.calls = {};
    acts.activate_action ("i1", null);
    wait_until (() => "Event 1 clicked 0 0" in menu_only.calls, 5);
    check ("picking an item tells the app (Event clicked)", "Event 1 clicked 0 0" in menu_only.calls,
           joined (menu_only.calls));

    odd_menu (t);
    truths (mo);
    pressed (mo, popped);
    plain_menu (t, of_mo);

    // ── apps change ──
    alpha.set_text ("Status", "NeedsAttention");   // an app says it, and answers it when asked again
    alpha.say ("NewStatus", "NeedsAttention");
    alpha.set_text ("IconName", "rice-test-other");
    alpha.say ("NewIcon");
    gamma.set_text ("Status", "Active");
    gamma.say ("NewStatus", "Active");
    var a2 = icons_in (t, boxes[1])[0];
    wait_until (() => a.image.has_css_class ("needs-attention") && a2.image.has_css_class ("needs-attention")
                      && a.image.get_icon_name () == "rice-test-other" && gm.image.get_visible (), 5);
    check ("an icon that needs you is marked, in every bar", a.image.has_css_class ("needs-attention")
           && a2.image.has_css_class ("needs-attention"), css (a.image));
    check ("a new icon is read again (NewIcon)", a.image.get_icon_name () == "rice-test-other",
           a.image.get_icon_name () ?? "none");
    check ("a passive icon that turns active shows", gm.image.get_visible ());

    alpha.set_text ("Title", "alpha again");   // it registers a second time instead of saying what's new
    alpha.set_text ("IconName", "rice-test-icon");
    alpha.register ("org.kde.StatusNotifierItem-1-1");
    wait_until (() => a.image.get_icon_name () == "rice-test-icon", 5);
    check ("an app that registers again is read again", a.image.get_icon_name () == "rice-test-icon" && t.items.size () == 5,
           a.image.get_icon_name () ?? "none");

    // ── apps leave ──
    alpha.conn.close_sync ();
    wait_until (() => !(a_key in t.items) && ("StatusNotifierItemUnregistered " + a_key) in heard, 5);
    answers.remove ("RegisteredStatusNotifierItems");
    watcher_prop (look.conn, "RegisteredStatusNotifierItems");
    wait_until (() => answers["RegisteredStatusNotifierItems"] != null, 5);
    keys = registered ();
    var still = false;
    foreach (var box in boxes)
        foreach (var i in icons_in (t, box))
            still = still || i.item.key == a_key;
    check ("an app that quits: its icon goes from every bar, and from the list", !(a_key in keys) && !still,
           joined (keys));
    check ("…and the watcher says so", ("StatusNotifierItemUnregistered " + a_key) in heard, joined (heard));
    check ("…and its icon folder isn't looked in any more",
           !(icons in Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).get_search_path ()));
    foreach (var app in new App[] {beta, gamma, delta, menu_only})
        app.conn.close_sync ();
    wait_until (() => t.items.size () == 0, 5);
    check ("the last one gone, the tray isn't there", !boxes[0].get_visible () && !boxes[1].get_visible ()
           && t.items.size () == 0, "%u".printf (t.items.size ()));

    // ── an app that registers before its icon is there ──
    var late = new App (bus, "/Early", true);
    late.set_text ("IconName", "rice-test-icon");
    late.slow = {"Activate"};
    late.register ("/Late");
    wait_until (() => t.items.size () == 1, 5);
    idle_for (0.3);   // asked, and nothing there
    late.conn.register_object ("/Late", new AppItem (late));
    wait_until (() => icons_in (t, boxes[0]).length == 1 && icons_in (t, boxes[0])[0].image.get_icon_name () == "rice-test-icon", 5);
    var lates = icons_in (t, boxes[0]);
    check ("an app that registers before its icon is there is asked again", lates.length == 1
           && lates[0].image.get_icon_name () == "rice-test-icon");
    var menus_before = popped.length;
    if (lates.length == 1)
        t.clicked (lates[0], 1);
    wait_until (() => "Activate" in late.named (), 5);
    idle_for (0.6);
    check ("an app that's only slow to open gets no menu on top", "Activate" in late.named () && popped.length == menus_before);
    late.conn.close_sync ();
    wait_until (() => t.items.size () == 0, 5);

    // ── an app that's gone leaves nothing behind ──
    leaves_nothing (t, boxes, bus);

    // ── another watcher waits in line ──
    var other_conn = new DBusConnection.for_address_sync (bus, DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                          | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
    var other = new Tray.Watcher (other_conn, (k) => {}, (k) => {});
    var lined = in_line (look.conn, other_conn.get_unique_name ());
    var waited = other.@owned;
    t.close ();
    wait_until (() => other.@owned, 5);
    check ("while one program is the watcher, another waits in line, and takes over when it goes",
           lined && !waited && other.@owned, "%s %s %s".printf (lined.to_string (), waited.to_string (), other.@owned.to_string ()));
    other.close ();
    look.conn.close_sync ();
}

int main (string[] args) {
    if (args.length == 2 && args[1] == "poke-self")
        return poke_self ();
    if (args.length != 2) {
        printerr ("usage: bar-test TREE\n");
        return 2;
    }
    tree = args[1];
    scratch = Path.build_filename (Path.get_dirname (tree), "bar-test");
    DirUtils.create_with_parents (scratch, 0700);
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    Environment.set_prgname ("rice-test");
    Log.set_writer_func ((level, fields) => {
        if ((level & (LogLevelFlags.LEVEL_WARNING | LogLevelFlags.LEVEL_CRITICAL)) != 0)
            complaints++;
        return Log.writer_default (level, fields);
    });
    var app = new Gtk.Application (null, ApplicationFlags.DEFAULT_FLAGS);
    app.activate.connect (() => {
        app.hold ();
        Kit.load_style ();
        bar_steps (app);
        tray_room (app);
        bar_goes ();
        bar_facts ();
        try {
            tray_steps ();
        } catch (Error e) {
            check ("the tray's checks run to the end", false, e.message);
        }
        app.release ();
    });
    app.run (null);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
