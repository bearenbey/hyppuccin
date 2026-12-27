/* The drawers' checks (desktop/drawers.vala and the thirteen drawers, audiopanel.vala …
 * weatherpanel.vala), for ./test. Each check is a line, "PASS name" or "FAIL
 * name<TAB>detail".
 *
 *   drawers-test TREE   TREE: a copy with its drawn kit.css and theme.ini (read only); on a
 *                       session bus of its own (dbus-run-session), after Hyprland took the
 *                       rule that hides the tests' windows
 *
 * The host's checks use stand-in drawers; then every real
 * drawer opens, and each is built from stand-in data and its controls clicked. Commands
 * come from stand-ins first on PATH (pactl, nmcli, bluetoothctl, playerctl, hyprctl …),
 * which note their calls and answer what the checks set, so the machine is never asked
 * to change anything; what keep-awake and night light would start or stop goes to the
 * drawers' seams. HOME, the XDG folders and the runtime folder are the test's own (the
 * bar's poke, the brightness and keep-awake files), and /sys for the battery, the
 * backlight and the network speed is a folder of its own. Drawers are built but never
 * shown (Drawers.present only notes them), but for one, on the tests' hidden workspace,
 * whose Live refreshes as it's shown; at the end Hyprland is asked whether any window or
 * layer of this process reached the screen. */

namespace Weather {
    /* As in a program that hasn't read its settings yet. */
    public void not_loaded () {
        loaded = false;
    }
}

namespace DrawersChecks {

string tree;
string scratch;        // the test's own files
string stand;          // the stand-in commands
string answers;        // what they say: a file per call (sha1 of its words)
string calls_file;     // what they were asked, a line each (the words tab-joined)
string home;
string sys_root;       // the /sys of the battery, the backlight and the network speed
string real_hyprctl;   // Hyprland's, for read-only questions about the test's windows
string real_runtime;   // the session's runtime folder (Hyprland's socket is there)
int failed = 0;
void* main_thread;
bool finished = false;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, (detail ?? "").make_valid ().replace ("\n", " | "));
        failed++;
    }
    stdout.flush ();
}

/* Run the main loop until done () says so, or `seconds` pass. → done () */
bool wait_until (owned SourceFunc done, double seconds) {
    var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
    while (!done () && get_monotonic_time () < end) {
        if (!MainContext.default ().iteration (false))
            Thread.usleep (2000);
    }
    return done ();
}

void idle_for (double seconds) {
    wait_until (() => false, seconds);
}

/* Back to the main loop for `ms`: a step of the host's checks (the desktop's loop runs on
 * between them). */
async void pause (uint ms) {
    Timeout.add (ms, () => {
        pause.callback ();
        return Source.REMOVE;
    });
    yield;
}

void write (string path, string text, bool program = false) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        FileUtils.set_contents (path, text);
        if (program)
            FileUtils.chmod (path, 0755);
    } catch (FileError e) {
        printerr ("drawers-test: %s\n", e.message);
    }
}

Json.Node json (string text) {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (text);
    } catch (Error e) {
        printerr ("drawers-test: bad JSON in the test: %s\n", text);
        return new Json.Node (Json.NodeType.NULL);
    }
    return parser.get_root ();
}

bool on_main () {
    return (void*) Thread.self<void> () == main_thread;
}

void remove_tree (string path) {
    try {
        var dir = Dir.open (path);
        string? name;
        while ((name = dir.read_name ()) != null) {
            var p = Path.build_filename (path, name);
            if (FileUtils.test (p, FileTest.IS_DIR) && !FileUtils.test (p, FileTest.IS_SYMLINK))
                remove_tree (p);
            else
                FileUtils.remove (p);
        }
    } catch (FileError e) {
    }
    DirUtils.remove (path);
}

// ── Stand-in commands ──

/* A stand-in: notes its call, then says what the checks set for it (stdout, stderr, exit
 * code, after a wait). */
const string STAND_IN = """#!/bin/sh
line=$(basename "$0")
for a in "$@"; do line="$line	$a"; done
printf '%s\n' "$line" >> "$DRAWERS_TEST_CALLS"
key=$(printf '%s' "$line" | sha1sum | cut -c1-40)
a="$DRAWERS_TEST_ANSWERS/$key"
[ -f "$a.wait" ] && sleep "$(cat "$a.wait")"
[ -f "$a" ] && cat "$a"
[ -f "$a.err" ] && cat "$a.err" >&2
[ -f "$a.rc" ] && exit "$(cat "$a.rc")"
exit 0
""";

// Every command a drawer (or its data) runs, and a few more it must never reach
const string[] STAND_INS = {"pactl", "wpctl", "powerprofilesctl", "bluetoothctl", "nmcli", "nmtui", "nmtui-connect",
                            "playerctl", "hyprctl", "hyprsunset", "ddcutil", "brightnessctl", "systemd-inhibit",
                            "systemctl", "journalctl", "curl", "kitty", "checkupdates", "pacman", "nvidia-smi",
                            "btop", "notify-send", "gdbus", "sensors", "rfkill", "loginctl", "hypridle", "swayosd-client",
                            "wl-copy", "xdg-open"};

void make_stand_ins () {
    foreach (var name in STAND_INS)
        write (Path.build_filename (stand, name), STAND_IN, true);
    // what the drawers' pop-ups and the updates check run, in the test's own home and tree
    write (Path.build_filename (home, ".config/hypr/scripts/popup.sh"), STAND_IN, true);
    write (Path.build_filename (home, ".config/hypr/scripts/sysupdate.sh"), STAND_IN, true);
}

string key_of (string[] cmd) {
    return Checksum.compute_for_string (ChecksumType.SHA1, string.joinv ("\t", cmd));
}

/* What stand-in cmd says from now on. */
void answer (string[] cmd, string text, int rc = 0, string err = "", double wait = 0) {
    var a = Path.build_filename (answers, key_of (cmd));
    write (a, text);
    foreach (var end in new string[] {".rc", ".err", ".wait"})
        FileUtils.remove (a + end);
    if (rc != 0)
        write (a + ".rc", rc.to_string ());
    if (err != "")
        write (a + ".err", err);
    if (wait != 0)
        write (a + ".wait", wait.to_string ());
}

string[] calls () {
    var text = Common.read (calls_file) ?? "";
    string[] lines = {};
    foreach (var line in text.split ("\n"))
        if (line != "")
            lines += line;
    return lines;
}

void forget_calls () {
    write (calls_file, "");
}

bool called (string[] cmd) {
    var want = string.joinv ("\t", cmd);
    foreach (var line in calls ())
        if (line == want)
            return true;
    return false;
}

/* Wait (up to `seconds`) for the stand-in call cmd. */
bool wait_called (string[] cmd, double seconds = 3) {
    return wait_until (() => called (cmd), seconds);
}

/* The calls, for a check's detail. */
string said () {
    return string.joinv (" ; ", calls ()).replace ("\t", " ");
}

// ── Widgets ──

void walk (Gtk.Widget w, GenericArray<Gtk.Widget> found) {
    found.add (w);
    for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
        walk (c, found);
}

GenericArray<Gtk.Widget> all (Gtk.Widget w) {
    var found = new GenericArray<Gtk.Widget> ();
    walk (w, found);
    return found;
}

/* Its labels' texts (markup left out), in order. */
string[] texts (Gtk.Widget w) {
    string[] t = {};
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Label)
            t += ((Gtk.Label) x).get_text ();
    return t;
}

/* Its labels as written, markup and all. */
string shown_markup (Gtk.Widget w) {
    string[] t = {};
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Label)
            t += ((Gtk.Label) x).label;
    return string.joinv (" | ", t);
}

/* The networks' SSIDs, in the order get () gives them (Wifi.networks (): the strongest
 * first). */
string ssids (Json.Node d) {
    string[] names = {};
    foreach (var n in Drawers.items (d, "nets"))
        names += Drawers.nth (n, 1);
    return string.joinv (",", names);
}

string shown (Gtk.Widget w) {
    return string.joinv (" | ", texts (w));
}

bool shows (Gtk.Widget w, string text) {
    foreach (var t in texts (w))
        if (t == text)
            return true;
    return false;
}

GenericArray<Gtk.Widget> with_class (Gtk.Widget w, string cls) {
    var found = new GenericArray<Gtk.Widget> ();
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x.has_css_class (cls))
            found.add (x);
    return found;
}

/* The first label with class cls (else null). */
Gtk.Label? label_of (Gtk.Widget w, string cls) {
    var held = with_class (w, cls);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Label)
            return (Gtk.Label) x;
    return null;
}

/* A button that says `text` (a label of it has it in its text) or is named so in its
 * tooltip. */
Gtk.Button? button (Gtk.Widget w, string text) {
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data) {
        if (!(x is Gtk.Button))
            continue;
        if (x.tooltip_text == text)
            return (Gtk.Button) x;
        foreach (var t in texts (x))
            if (t == text || t.has_suffix ("  " + text))
                return (Gtk.Button) x;
    }
    return null;
}

/* The row (Panel.item) titled `title`. */
Gtk.Widget? row (Gtk.Widget w, string title) {
    var held = with_class (w, "item");   // held: .data is the array's own
    foreach (var x in held.data) {
        var t = label_of (x, "title");
        if (t != null && t.get_text () == title)
            return x;
    }
    return null;
}

string row_text (Gtk.Widget? r, string cls) {
    if (r == null)
        return "(no row)";
    var l = label_of (r, cls);
    return l != null ? l.get_text () : "";
}

bool click (Gtk.Widget? w) {
    if (w == null || !(w is Gtk.Button))
        return false;
    ((Gtk.Button) w).clicked ();
    return true;
}

Gtk.Switch? switch_in (Gtk.Widget w) {
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Switch)
            return (Gtk.Switch) x;
    return null;
}

GenericArray<Kit.Control> controls (Gtk.Widget w) {
    var found = new GenericArray<Kit.Control> ();
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Kit.Control)
            found.add ((Kit.Control) x);
    return found;
}

/* A control's glyph (its icon button's or its own label's) and the markup that colours it. */
Gtk.Label? icon_of (Kit.Control c) {
    var first = c.get_first_child ();
    if (first is Gtk.Label)
        return (Gtk.Label) first;
    var held = all (first);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Label)
            return (Gtk.Label) x;
    return null;
}

Gtk.Scale scale_of (Kit.Control c) {
    return (Gtk.Scale) c.scale;
}

/* Move a slider as a drag would; its command goes out once it settles (60 ms). */
void slide (Kit.Control c, double v) {
    scale_of (c).adjustment.value = v;
    idle_for (0.15);
}

Gtk.EventController? controller (Gtk.Widget w, Type kind) {
    var found = w.observe_controllers ();
    for (var i = 0; i < found.get_n_items (); i++) {
        var c = found.get_item (i);
        if (c.get_type ().is_a (kind))
            return (Gtk.EventController) c;
    }
    return null;
}

/* The data a get () gives, or null with the error said. */
Json.Node? got (Panel.GetFunc get, string what) {
    try {
        return get ();
    } catch (Error e) {
        printerr ("drawers-test: %s: %s\n", what, e.message);
        return null;
    }
}

string dumped (Json.Node? d) {
    return d == null ? "null" : Common.dumps (d);
}

/* The Hyprland workspaces of this process's windows, and how many layers it has (asked
 * of Hyprland itself, in the session's runtime folder: read only). */
string[] workspaces_here (out int layers) {
    layers = 0;
    string[] names = {};
    var pid = (int64) Posix.getpid ();
    var clients = json (Common.cmd_out ({"env", "XDG_RUNTIME_DIR=" + real_runtime, real_hyprctl, "-j", "clients"}));
    if (clients.get_node_type () == Json.NodeType.ARRAY)
        foreach (var node in clients.get_array ().get_elements ())
            if (node.get_object ().get_int_member ("pid") == pid)
                names += node.get_object ().get_object_member ("workspace").get_string_member ("name");
    var found = json (Common.cmd_out ({"env", "XDG_RUNTIME_DIR=" + real_runtime, real_hyprctl, "-j", "layers"}));
    if (found.get_node_type () == Json.NodeType.OBJECT)
        foreach (var mon in found.get_object ().get_values ())
            foreach (var level in mon.get_object ().get_object_member ("levels").get_values ())
                foreach (var layer in level.get_array ().get_elements ())
                    if (layer.get_object ().get_int_member_with_default ("pid", 0) == pid)
                        layers++;
    return names;
}

// ── The host, with stand-in drawers ──

bool[] rta_reads_on_main;
string[] rta_state;    // its own state: fresh at every opening
int rta_made = 0;
uint[] rtb_keys;
string[] opened;       // what Drawers.present was given (never shown)

Drawers.Spec? stand_in_drawer (string name) {
    switch (name) {
    case "rta":
        rta_made++;
        rta_state = {};
        return new Drawers.Spec () {
            get = () => {
                rta_reads_on_main += on_main ();
                return json ("{\"n\": 1}");
            },
            build = (d) => Panel.label ("alpha %s".printf (Drawers.str (Drawers.at (d, "n")))),
            interval = 60000
        };
    case "rtb":
        rtb_keys = {};
        return new Drawers.Spec () {
            build_window = (w) => Panel.label ("beta", {"rt-only"}),
            css = ".rt-only { margin: 1px; }",
            on_key = (k) => {
                rtb_keys += k;
                return true;
            }
        };
    case "rtc":
        return new Drawers.Spec () {
            get = () => {
                Thread.usleep (500000);   // a slow reading (nmcli, bluetoothctl …)
                return json ("1");
            },
            build = (d) => Panel.label ("slow"),
            interval = 60000
        };
    default:
        return Drawers.spec_of (name);
    }
}

/* Until that drawer is open: its first reading runs off GTK's thread, and a busy computer takes its time. */
async void opens (Drawers.Drawers d, string name = "rta") {
    for (var i = 0; i < 100 && (d.win == null || d.name != name); i++)
        yield pause (50);
    yield pause (50);
}

async void host (Gtk.Application app) {
    var screen = Kit.monitor_named (null);
    var d = new Drawers.Drawers (app);
    d.module = stand_in_drawer;
    d.present = (w) => opened += w.title;   // never on screen
    var at = Panel.Where () { x = 300, monitor = screen };

    d.show ("rta", at);
    yield opens (d);
    var win = d.win;
    check ("a drawer opens in the running process, named after its script (its layer's name)",
           d.name == "rta" && opened.length == 1 && opened[0] == "rtapanel" && win != null
           && win.outside.title == "rtapanel outside", "%s %s".printf (d.name ?? "none", string.joinv (",", opened)));
    check ("…under the spot on the bar that was clicked", win != null && win.cx != null && (double) win.cx == 300
           && win.monitor == screen);
    check ("…its first reading off GTK's thread, so the bar doesn't stop",
           rta_reads_on_main.length == 1 && !rta_reads_on_main[0]);
    check ("…and its callbacks reach it as Panel.live", Panel.live != null && Panel.live.data != null
           && Common.dumps (Panel.live.data) == "{\"n\": 1}", Panel.live == null ? "none" : dumped (Panel.live.data));
    check ("…its content one drawer wide (rice.toml size.drawer)", Panel.live != null && width_of (Panel.live) == Theme.SIZE["drawer"]);

    rta_state += "left over";
    d.show ("rta");
    yield pause (50);
    check ("its click again closes it", d.win == null && d.name == null && opened.length == 1, string.joinv (",", opened));
    d.show ("rta", at);
    yield opens (d);
    check ("opened again, it starts clean (its DRAWER () run afresh, as a drawer on its own was)",
           rta_state.length == 0 && rta_made == 2 && d.name == "rta");

    d.show ("rtb", at);
    yield opens (d, "rtb");
    check ("another drawer takes its place: one open at a time", d.name == "rtb" && opened.length == 3
           && opened[2] == "rtbpanel", string.joinv (",", opened));
    check ("a drawer's own styles come with it", d.style != null && ".rt-only" in d.style.to_string ());
    var keys = d.win != null ? controller (d.win, typeof (Gtk.EventControllerKey)) as Gtk.EventControllerKey : null;
    if (keys != null)
        keys.key_pressed (Gdk.Key.a, 0, (Gdk.ModifierType) 0);
    check ("its own keys reach it", rtb_keys.length == 1 && rtb_keys[0] == Gdk.Key.a);
    if (keys != null)
        keys.key_pressed (Gdk.Key.Escape, 0, (Gdk.ModifierType) 0);
    yield pause (50);   // the desktop's loop runs on
    check ("Escape closes it, and the desktop runs on", keys != null && d.win == null && d.name == null);
    check ("…its styles go with it", d.style == null);

    d.show ("rta", at);
    yield opens (d);
    var outside = d.win != null ? controller (d.win.outside, typeof (Gtk.GestureClick)) as Gtk.GestureClick : null;
    if (outside != null)
        outside.pressed (1, 5.0, 5.0);
    yield pause (50);
    check ("a click outside closes it, and the desktop runs on", outside != null && d.win == null);
    d.show ("rta", at);
    yield opens (d);
    var was_open = d.win != null;
    Panel.close ();   // what a drawer's own buttons call (Open in a terminal …)
    yield pause (50);
    check ("Panel.close () closes it, and the desktop runs on", was_open && d.win == null);

    d.show ("rta", at);
    yield opens (d);
    var gone = d.win;
    int kept = 2;
    if (gone != null) {
        gone.weak_ref ((o) => kept--);
        gone.outside.weak_ref ((o) => kept--);
        gone = null;
    }
    d.close ();
    yield pause (300);
    check ("nothing of a closed drawer stays: not its window, not the one outside it", kept == 0, @"$kept");
    var before = opened.length;
    d.show ("rtc", at);
    d.show ("rtc", at);
    yield pause (800);
    check ("asked again while it reads, it never opens", d.win == null && opened.length == before);
    d.show ("rtc", at);
    d.show ("rta", at);
    yield pause (800);
    check ("another asked for while it reads: only that one opens", d.name == "rta" && opened.length == before + 1
           && opened[before] == "rtapanel", string.joinv (",", opened[before:opened.length]));
    d.close ();
    d.show ("nothing-of-the-kind", at);
    yield pause (100);
    check ("a name that's no drawer opens nothing", d.win == null && d.name == null && d.wanted == null);

    real_drawers (app, d, at);
}

/* drawers.vala's real drawers: named, said how they open, and each opened from stand-ins. */
void real_drawers (Gtk.Application app, Drawers.Drawers d, Panel.Where at) {
    string[] files = {};
    try {
        var dir = Dir.open (Path.build_filename (tree, "desktop"));
        string? f;
        while ((f = dir.read_name ()) != null)
            if (f.has_suffix ("panel.vala") && f != "panel.vala")
                files += f.substring (0, f.length - "panel.vala".length);
    } catch (FileError e) {
    }
    qsort_with_data<string> (files, sizeof (string), (a, b) => strcmp (a, b));
    check ("the desktop and drawers.vala know every drawer there is, and no other",
           string.joinv (" ", Drawers.NAMES) == string.joinv (" ", files)
           && string.joinv (" ", Names.DRAWERS) == string.joinv (" ", files),
           "%s / %s".printf (string.joinv (" ", Drawers.NAMES), string.joinv (" ", files)));
    string[] bad = {};
    foreach (var name in files) {
        var spec = Drawers.spec_of (name);
        var live = spec != null && spec.get != null && spec.build != null;
        var own = spec != null && spec.build_window != null;
        if (live == own || (live && spec.interval <= 0))
            bad += name;
    }
    check ("each drawer says how it opens (DRAWER (): get, build and interval, or build_window)", bad.length == 0,
           string.joinv (" ", bad));
    string[] unknown = {};
    foreach (var drawer in bar_drawers ())
        if (!(drawer in files))
            unknown += drawer;
    check ("every drawer the bar opens is one", bar_drawers ().length > 0 && unknown.length == 0, string.joinv (" ", unknown));

    // each opens from stand-ins, as the bar opens it
    d.module = (n) => Drawers.spec_of (n);
    string[] wrong = {};
    foreach (var name in Drawers.NAMES) {
        d.show (name, at);
        var shows_it = wait_until (() => d.name == name, 15);
        var content = shows_it ? d.win.get_child () : null;
        var panel_box = shows_it ? find_panel (d.win) : null;
        var first = panel_box != null ? panel_box.get_first_child () : null;
        var want = name == "health" ? 2 * Theme.SIZE["drawer"] : Theme.SIZE["drawer"];
        if (!shows_it || content == null || first == null || width_of (first) != want
            || "Couldn't read the state" in shown (first) || !(name + "panel" in opened))
            wrong += "%s (%s)".printf (name, first == null ? "not open" : @"$(width_of (first)) px: " + shown (first));
        d.close ();
    }
    check ("every drawer opens from what it reads, one drawer wide (health two)", wrong.length == 0,
           string.joinv (" ; ", wrong));
    check ("…its windows closed with it", d.win == null && app.get_windows ().length () == 0,
           @"$(app.get_windows ().length ()) windows");

    // the desktop opens them all day: what one closed leaves behind would add up
    string[] kept = {};
    foreach (var name in Drawers.NAMES) {
        d.show (name, at);
        wait_until (() => d.name == name, 15);
        var watched = watch (d.win);
        d.close ();
        Panel.live = null;      // the last one opened, held until the next
        Clockpanel.cal = null;
        wait_until (() => left_of (watched) == "", 2);
        if (watched.length < 10 || left_of (watched) != "")
            kept += "%s (%s)".printf (name, left_of (watched));
    }
    check ("…and closed, nothing of it is kept", kept.length == 0, string.joinv (" ; ", kept));
}

/* A widget to look for later, not held. */
class Watched : Object {
    public WeakRef widget;
    public string what;
}

GenericArray<Watched> watch (Gtk.Widget w) {
    var watched = new GenericArray<Watched> ();
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data) {
        var one = new Watched () { what = x.get_type ().name () };
        one.widget.set (x);
        watched.add (one);
    }
    return watched;
}

/* The kinds of those still there. */
string left_of (GenericArray<Watched> watched) {
    string[] left = {};
    foreach (var one in watched.data)
        if (one.widget.get () != null)
            left += one.what;
    return string.joinv (" ", left);
}

/* A drawer shown, on the tests' hidden workspace: its Live reads again by itself (once
 * audio () set its stand-ins' answers). */
void shown_drawer (Gtk.Application app) {
    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null) {
        var d = new Drawers.Drawers (app);
        var at = Panel.Where () { x = 300, monitor = Kit.monitor_named (null) };
        d.present = (w) => {
            opened += w.title;
            w.open ();
        };
        d.show ("audio", at);
        var up = wait_until (() => d.win != null && d.win.get_mapped (), 5);
        idle_for (0.3);
        int layers;
        var where = workspaces_here (out layers);
        for (var i = 0; i < 20 && where.length < 2; i++) {   // Hyprland lists them a moment later on a busy machine
            idle_for (0.2);
            where = workspaces_here (out layers);
        }
        var hidden = where.length >= 2;
        foreach (var w in where)
            hidden = hidden && w.has_prefix ("special:rice-tests");
        check ("a drawer shown in the tests is on their hidden workspace, never on the screen", up && hidden && layers == 0,
               string.joinv (" ", where));
        answer ({"pactl", "get-default-sink"}, "alsa_output.analog\n");
        var again = wait_until (() => d.win != null && row_text (row (d.win, "Built-in Audio"), "right") == "Default", 6);
        check ("…and its Live reads again by itself (its interval), the new default output shown", again,
               d.win != null ? shown (d.win) : "closed");
        d.close ();
        answer ({"pactl", "get-default-sink"}, "bluez_output.AA_BB.1\n");
    }
}

/* The drawers the bar opens: bar.vala's DRAWERS pairs. */
string[] bar_drawers () {
    string[] found = {};
    var vala = Common.read (Path.build_filename (tree, "desktop/bar.vala"));
    try {
        MatchInfo m;
        var text = vala ?? "";
        if (new Regex ("const string\\[\\] DRAWERS = \\{([^}]*)\\}").match (text, 0, out m)) {
            MatchInfo w;
            var i = 0;
            var list = m.fetch (1);   // held: the match walks it
            new Regex ("\"([^\"]*)\"").match (list, 0, out w);
            while (w.matches ()) {
                if (i++ % 2 == 1)
                    found += w.fetch (1);
                w.next ();
            }
        }
    } catch (RegexError e) {
    }
    return found;
}

/* The clock drawer shown, on the tests' hidden workspace: its seconds tick, and once it's
 * closed its timer stops, so nothing of the drawer is kept (it ticked for ever before). */
void clock_shown (Gtk.Application app) {
    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") == null)
        return;
    var d = new Drawers.Drawers (app);
    var at = Panel.Where () { x = 300, monitor = Kit.monitor_named (null) };
    d.present = (w) => {
        opened += w.title;
        w.open ();
    };
    d.show ("clock", at);
    var up = wait_until (() => d.win != null && d.win.get_mapped (), 5);
    var here = up ? clock_here (d.win) : null;
    var first = here != null ? here.secs.get_label () : "";
    var ticks = here != null && wait_until (() => here.secs.get_label () != first, 3);
    check ("clock: shown, its seconds tick", ticks, here == null ? "not open" : first);
    var kept = WeakRef (here);
    here = null;
    d.close ();
    var gone = wait_until (() => kept.get () == null, 3);
    check ("clock: closed, its timer stops, and nothing of the drawer is kept", up && gone);
}

Clockpanel.Here? clock_here (Gtk.Widget w) {
    if (w is Clockpanel.Here)
        return (Clockpanel.Here) w;
    for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ()) {
        var found = clock_here (c);
        if (found != null)
            return found;
    }
    return null;
}

Gtk.Widget? find_panel (Gtk.Widget w) {
    var held = with_class (w, "panel");   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Box)
            return x;
    return null;
}

string joined_ints (int[] values) {
    string[] words = {};
    foreach (var v in values)
        words += v.to_string ();
    return string.joinv (",", words);
}

/* A word for the shell, as the drawer quotes it. */
string shlex_quote (string s) {
    if (s == "")
        return "''";
    if (!Regex.match_simple ("[^A-Za-z0-9_@%+=:,./-]", s))
        return s;
    return "'" + s.replace ("'", "'\"'\"'") + "'";
}

int width_of (Gtk.Widget w) {
    int width, height;
    w.get_size_request (out width, out height);
    return width;
}

// ── Each drawer: built from stand-in data, its controls clicked ──

const string VOLUME = "{\"front-left\": {\"value\": 1, \"value_percent\": \"%d%%\", \"db\": \"0\"}, \"front-right\": {\"value\": 1, \"value_percent\": \"%d%%\", \"db\": \"0\"}}";

string vol (int p) {
    return VOLUME.printf (p, p);
}

void audio () {
    answer ({"pactl", "-f", "json", "list", "sinks"},
            "[{\"index\": 50, \"name\": \"alsa_output.analog\", \"description\": \"Built-in Audio [Analog Stereo]\", \"mute\": false, \"volume\": %s},".printf (vol (40))
            + " {\"index\": 51, \"name\": \"bluez_output.AA_BB.1\", \"description\": \"WH-1000XM4\", \"mute\": true, \"volume\": %s}]".printf (vol (71)));
    answer ({"pactl", "-f", "json", "list", "sources"},
            "[{\"index\": 60, \"name\": \"alsa_input.analog\", \"description\": \"Mic\", \"mute\": false, \"volume\": %s},".printf (vol (100))
            + " {\"index\": 61, \"name\": \"alsa_output.analog.monitor\", \"description\": \"Monitor of Built-in\", \"mute\": false, \"volume\": %s}]".printf (vol (100)));
    answer ({"pactl", "-f", "json", "list", "sink-inputs"},
            "[{\"index\": 90, \"mute\": false, \"volume\": %s, \"properties\": {\"application.name\": \"Firefox\", \"media.name\": \"Song\"}},".printf (vol (55))
            + " {\"index\": 91, \"mute\": true, \"volume\": %s, \"properties\": {\"media.name\": \"Playback\"}}]".printf (vol (30)));
    answer ({"pactl", "get-default-sink"}, "bluez_output.AA_BB.1\n");
    answer ({"pactl", "get-default-source"}, "alsa_input.analog\n");

    var d = got (Audiopanel.get, "audio");
    var sink = d != null ? Drawers.at (d, "sink") : null;
    check ("audio: get () reads pactl: the default output and microphone, the monitors left out, the apps playing",
           sink != null && Drawers.text (sink, "name") == "bluez_output.AA_BB.1"
           && Drawers.text (Drawers.at (d, "src"), "name") == "alsa_input.analog"
           && Drawers.items (d, "sources").length == 1 && Drawers.items (d, "inputs").length == 2, dumped (d));
    var w = Audiopanel.build (d);
    var c = controls (w);
    check ("audio: the output, its microphone and each app have a volume row", c.length == 4, shown (w));
    if (c.length != 4)
        return;
    var out_icon = icon_of (c[0]);
    check ("audio: the output, muted: the muted glyph in the muted colour, \"Muted\", Unmute on its button, a dim slider",
           out_icon.get_text () == Audio.MUTED () && Theme.COLORS["muted"] in out_icon.label
           && c[0].value_label.label == "Muted" && c[0].get_first_child ().tooltip_text == "Unmute"
           && scale_of (c[0]).has_css_class ("dim") && scale_of (c[0]).adjustment.value == 71, shown (c[0]));
    check ("audio: the microphone, on: its glyph in teal, its level, Mute on its button",
           icon_of (c[1]).get_text () == Audio.MIC () && Theme.COLORS["teal"] in icon_of (c[1]).label
           && c[1].value_label.label == "100%" && c[1].get_first_child ().tooltip_text == "Mute");
    var dflt = row (w, "WH-1000XM4"), other = row (w, "Built-in Audio");
    check ("audio: the outputs listed by short name, the default one marked (not a button)",
           dflt != null && other != null && row_text (dflt, "right") == "Default" && !(dflt is Gtk.Button)
           && other is Gtk.Button && dflt.has_css_class ("active"), shown (w));
    check ("audio: one microphone: no list of them", row (w, "Mic") == null);
    check ("audio: each app named by its name or what it plays", shows (w, "Firefox  ·  Song") && shows (w, "Playback"));

    forget_calls ();
    click (other);
    check ("audio: another output, clicked, is the default (pactl set-default-sink)",
           wait_called ({"pactl", "set-default-sink", "alsa_output.analog"}), said ());
    click (c[0].get_first_child ());
    check ("audio: its button mutes and unmutes the default output",
           wait_called ({"pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"}), said ());
    slide (c[1], 30);
    check ("audio: the microphone's slider sets its volume",
           wait_called ({"pactl", "set-source-volume", "@DEFAULT_SOURCE@", "30%"}), said ());
    slide (c[2], 25);
    check ("audio: an app's slider sets its stream's volume",
           wait_called ({"pactl", "set-sink-input-volume", "90", "25%"}), said ());
    check ("…its value said beside it as it moves", c[2].value_label.label == "25%", c[2].value_label.label);
    click (c[3].get_first_child ());
    check ("audio: a muted app's button unmutes it", wait_called ({"pactl", "set-sink-input-mute", "91", "toggle"}), said ());

    // Settings → Sound showed a muted app with another glyph than the audio drawer (./test quick)
    var muted_app = icon_of (c[3]).get_text ();
    var settings = settings_app_glyphs ();
    check ("a muted app has the same glyph in Settings → Sound as in the audio drawer",
           muted_app == Kit.glyph (0xF038A) && settings.length == 2 && settings[1] == muted_app
           && settings[0] == icon_of (c[2]).get_text (), "drawer %s, Settings %s".printf (muted_app, string.joinv (" ", settings)));

    var lost = shown (Audiopanel.build (json ("{\"sinks\": [], \"sources\": [], \"sink\": null, \"src\": null, \"inputs\": [{\"index\": 5, \"mute\": false, \"volume\": %s, \"properties\": {\"application.name\": \"Player\"}}, {\"index\": null, \"mute\": false, \"volume\": %s, \"properties\": {\"application.name\": \"Lost\"}}]}".printf (vol (10), vol (20)))));
    check ("audio: an app nothing can be asked of (no index) isn't there", "Player" in lost && !("Lost" in lost), lost);
    lost = shown (Audiopanel.build (json ("{\"sinks\": [], \"sources\": [], \"sink\": null, \"src\": null, \"inputs\": [{\"index\": null, \"mute\": false, \"volume\": %s, \"properties\": {\"application.name\": \"Lost\"}}]}".printf (vol (20)))));
    check ("audio: …and with only such apps there's no heading for them", !("APPS" in lost) && "MICROPHONE" in lost, lost);
    var none = Audiopanel.build (json ("{\"sinks\": [], \"sources\": [], \"sink\": null, \"src\": null, \"inputs\": []}"));
    check ("audio: no devices: it says so", shows (none, "No output device") && shows (none, "No microphone")
           && controls (none).length == 0, shown (none));
}

/* Settings → Sound's app glyphs (playing, muted): sound.vala's. */
string[] settings_app_glyphs () {
    var vala = Common.read (Path.build_filename (tree, "settings/pages/sound.vala"));
    try {
        MatchInfo m;
        var text = vala ?? "";
        if (new Regex ("\"app\",\\s*\"([^\"]+)\",\\s*\"([^\"]+)\"").match (text, 0, out m))
            return {unescaped (m.fetch (1)), unescaped (m.fetch (2))};
    } catch (RegexError e) {
    }
    return {};
}

/* "\xf3\xb0\x8e\x8a" as written in Vala → its text. */
string unescaped (string s) {
    var b = new StringBuilder ();
    var i = 0;
    while (i < s.length) {
        if (s[i] == '\\' && i + 3 < s.length && s[i + 1] == 'x') {
            b.append_c ((char) uint64.parse (s.substring (i + 2, 2), 16));
            i += 4;
        } else {
            b.append_c (s[i]);
            i++;
        }
    }
    return b.str;
}

void battery () {
    var bat = Path.build_filename (sys_root, "sys/class/power_supply/BAT0");
    string[,] files = {{"type", "Battery"}, {"capacity", "23"}, {"status", "Discharging"},
                       {"energy_now", "12300000"}, {"energy_full", "50100000"}, {"energy_full_design", "57000000"},
                       {"power_now", "8400000"}, {"cycle_count", "312"}, {"charge_control_end_threshold", "80"},
                       {"manufacturer", "SMP"}, {"model_name", "5B10W51867"}};
    for (var i = 0; i < files.length[0]; i++)
        write (Path.build_filename (bat, files[i, 0]), files[i, 1] + "\n");
    write (Path.build_filename (sys_root, "sys/class/power_supply/AC/online"), "0\n");
    answer ({"powerprofilesctl", "get"}, "balanced\n");
    var d = got (Batterypanel.get, "battery");
    check ("battery: get () reads the battery and the power profile",
           d != null && Drawers.whole (d, "cap") == 23 && Drawers.text (d, "status") == "Discharging"
           && Drawers.number (d, "now") == 12.3 && Drawers.number (d, "watts") == 8.4 && Drawers.whole (d, "health") == 88
           && Drawers.whole (d, "limit") == 80 && Drawers.text (d, "model") == "SMP 5B10W51867"
           && Drawers.text (d, "profile") == "balanced" && !Drawers.flag (d, "ac"), dumped (d));
    if (d == null)
        return;
    var w = Batterypanel.build (d);
    var hero = label_of (w, "hero-big");
    check ("battery: low on battery: its level, in the warning colour", hero != null && hero.get_text () == "23%"
           && Theme.COLORS["yellow"] in hero.label, hero != null ? hero.label : shown (w));
    var balanced = button (w, "Balanced"), fast = button (w, "Performance");
    check ("battery: the power profiles as pills, the one in use marked", balanced != null && fast != null
           && balanced.has_css_class ("on") && !fast.has_css_class ("on") && button (w, "Saver") != null, shown (w));
    forget_calls ();
    click (fast);
    check ("battery: a profile clicked is set (powerprofilesctl set)",
           wait_called ({"powerprofilesctl", "set", "performance"}), said ());
    var said_once = 0;
    var parts = all (w);
    foreach (var x in parts.data)
        if (x is Gtk.Label && ((Gtk.Label) x).get_text () == "On battery")
            said_once++;
    check ("battery: that it's on battery is said once", said_once == 1, shown (w));
    var no_ppd = Batterypanel.build (json (Common.dumps (d).replace ("\"profile\": \"balanced\"", "\"profile\": null")));
    check ("battery: without power-profiles-daemon, no profiles to pick", button (no_ppd, "Balanced") == null, shown (no_ppd));
    var none = Batterypanel.build (null);
    check ("battery: no battery: it says so", shows (none, "No battery found"), shown (none));
}

void bright () {
    write (Path.build_filename (sys_root, "sys/class/backlight/test_backlight/brightness"), "40\n");
    write (Path.build_filename (sys_root, "sys/class/backlight/test_backlight/max_brightness"), "100\n");
    answer ({"hyprctl", "monitors", "-j"}, "[{\"name\": \"eDP-1\", \"focused\": true}]");
    write (Brightness.CACHE (), "{\"screen\": \"backlight:test_backlight\", \"value\": 40}");
    var d = got (Brightpanel.get, "bright");
    var s = d != null ? Drawers.at (d, "screen") : null;
    check ("bright: get () finds the laptop screen's backlight, its level and the idle dim (hypridle.conf)",
           s != null && Drawers.text (s, "kind") == "backlight" && Drawers.text (s, "device") == "test_backlight"
           && Drawers.text (s, "port") == "eDP-1" && Drawers.whole (d, "v") == 40 && Drawers.whole (d, "dim_after") == 5
           && !Drawers.flag (d, "dimmed"), dumped (d));
    if (d == null)
        return;
    var w = Brightpanel.build (d);
    var c = controls (w);
    check ("bright: its level, a slider in steps of 5, the presets, the screen and its idle dim",
           shows (w, "40%") && c.length == 1 && scale_of (c[0]).adjustment.value == 40
           && scale_of (c[0]).adjustment.step_increment == 5 && button (w, "25%") != null && button (w, "100%") != null
           && shows (w, "eDP-1 · backlight test_backlight") && shows (w, "10% after 5 min"), shown (w));
    forget_calls ();
    click (button (w, "75%"));
    check ("bright: a preset sets it (brightnessctl)",
           wait_called ({"brightnessctl", "-q", "-d", "test_backlight", "set", "75%"}), said ());
    check ("…and the bar's value with it", wait_until (() => "\"value\": 75" in (Common.read (Brightness.CACHE ()) ?? ""), 2),
           Common.read (Brightness.CACHE ()) ?? "none");
    scale_of (c[0]).adjustment.value = 0;
    check ("bright: the slider at its end is 1%, never a backlight at 0 (a black screen)",
           wait_called ({"brightnessctl", "-q", "-d", "test_backlight", "set", "1%"})
           && !called ({"brightnessctl", "-q", "-d", "test_backlight", "set", "0%"}), said ());
    var quiet = Brightpanel.build (json ("{\"screen\": {\"kind\": \"ddc\", \"name\": \"Dell U2720Q\", \"port\": \"DP-3\", \"bus\": \"7\"}, \"v\": null, \"dimmed\": false, \"dim_after\": null}"));
    check ("bright: a monitor that doesn't answer: it says how to turn DDC/CI on, and Look again",
           shows (quiet, "--") && shows (quiet, "Monitor not answering over DDC/CI") && button (quiet, "Look again") != null,
           shown (quiet));
    var none = Brightpanel.build (json ("{\"screen\": null, \"v\": null, \"dimmed\": false, \"dim_after\": null}"));
    check ("bright: no screen to dim: it says so", shows (none, "No screen with adjustable brightness"), shown (none));
}

void bt () {
    answer ({"bluetoothctl", "show"}, "Controller 11:22 (public)\n\tName: laptop\n\tAlias: test-laptop\n\tPowered: yes\n");
    answer ({"bluetoothctl", "devices", "Paired"}, "Device AA:BB WH-1000XM4\nDevice CC:DD MX Keys\nDevice EE:FF phone\n");
    answer ({"bluetoothctl", "info", "AA:BB"}, "Device AA:BB\n\tName: WH-1000XM4\n\tIcon: audio-headphones\n\tConnected: no\n\tTrusted: yes\n");
    answer ({"bluetoothctl", "info", "CC:DD"}, "Device CC:DD\n\tName: MX Keys\n\tIcon: input-keyboard\n\tConnected: yes\n\tTrusted: yes\n\tBattery Percentage: 0x46 (70)\n");
    answer ({"bluetoothctl", "info", "EE:FF"}, "Device EE:FF\n\tName: phone\n\tIcon: phone\n\tConnected: no\n\tTrusted: no\n");
    forget_calls ();
    Btpanel.DRAWER ();
    var d = got (Btpanel.get, "bt");
    string[] order = {};
    if (d != null)
        foreach (var x in Drawers.items (d, "devices"))
            order += Drawers.text (x, "name");
    check ("bt: get () reads bluetoothctl: the connected first, then by name, whatever the case",
           d != null && Drawers.flag (d, "adapter") && Drawers.flag (d, "powered") && Drawers.text (d, "alias") == "test-laptop"
           && string.joinv (",", order) == "MX Keys,phone,WH-1000XM4", dumped (d));
    check ("…and trusts what got paired untrusted", called ({"bluetoothctl", "trust", "EE:FF"})
           && !called ({"bluetoothctl", "trust", "AA:BB"}), said ());
    if (d == null)
        return;
    var w = Btpanel.build (d);
    var sw = switch_in (w);
    var keys = row (w, "MX Keys"), phones = row (w, "WH-1000XM4");
    check ("bt: on: its switch, the adapter, how many are connected",
           sw != null && sw.active && shows (w, "test-laptop") && shows (w, "1 connected"), shown (w));
    check ("bt: a connected device's row: marked, its kind and battery",
           keys != null && keys.has_css_class ("active") && row_text (keys, "sub") == "Connected · keyboard"
           && row_text (keys, "right") == "70%", shown (w));
    check ("bt: another paired one: its kind in a word, greyed", phones != null && row_text (phones, "sub") == "Headphones"
           && Theme.COLORS["muted"] in label_of (phones, "iicon").label, shown (w));

    answer ({"bluetoothctl", "connect", "AA:BB"}, "Attempting to connect to AA:BB\n", 0, "", 2);
    forget_calls ();
    Panel.live = null;   // no drawer's Live to read again with it (Jobs.run refreshes Panel.live)
    click (phones);
    // its command under way first: a reading started at the same moment as it waits for
    // it to end (Common.spawn_read's children inherit each other's pipes)
    var asked = wait_called ({"bluetoothctl", "connect", "AA:BB"});
    idle_for (0.2);
    var pending = got (Btpanel.get, "bt");
    check ("bt: a device clicked connects (bluetoothctl connect), \"Connecting…\" while it does",
           asked && pending != null
           && Drawers.text (Drawers.at (pending, "pending"), "AA:BB") == "Connecting…",
           Common.dumps (Drawers.at (pending, "pending") ?? Drawers.none ()) + " / " + said ());
    if (pending != null) {
        var w2 = Btpanel.build (pending);
        check ("…its row says so, and can't be clicked again meanwhile", row_text (row (w2, "WH-1000XM4"), "sub") == "Connecting…"
               && !(row (w2, "WH-1000XM4") is Gtk.Button), shown (w2));
    }
    var done = wait_until (() => {
        var now = got (Btpanel.get, "bt");
        return now != null && Drawers.at (now, "pending").get_object ().get_size () == 0;
    }, 6);
    check ("…and not once it's done", done);

    answer ({"bluetoothctl", "disconnect", "CC:DD"}, "Attempting to disconnect\nFailed to disconnect: org.bluez.Error.Failed\n");
    click (keys);
    var failed_too = wait_until (() => {
        var now = got (Btpanel.get, "bt");
        return now != null && Drawers.text (now, "error") == "Failed to disconnect: org.bluez.Error.Failed";
    }, 3);
    check ("bt: bluetoothctl's \"Failed to …\" (it exits 0) is said in the drawer", failed_too);
    var with_error = got (Btpanel.get, "bt");
    if (with_error != null)
        check ("…as a note under the devices", shows (Btpanel.build (with_error), "Failed to disconnect: org.bluez.Error.Failed"));

    forget_calls ();
    sw.active = false;
    check ("bt: its switch turns the adapter off (bluetoothctl power off)", wait_called ({"bluetoothctl", "power", "off"}), said ());
    var closed = 0;
    Panel.closer = () => closed++;
    click (button (w, "Pair a device…"));
    Panel.closer = null;
    var bluetooth = Path.build_filename (tree, "bin/bluetooth");
    check ("bt: Pair a device… opens bluetoothctl in a terminal, trusts what it paired after, and closes the drawer",
           wait_called ({"kitty", "-e", "sh", "-c", "bluetoothctl; %s trust".printf (shlex_quote (bluetooth))})
           && closed == 1, said ());

    var off = Btpanel.build (json ("{\"adapter\": true, \"powered\": false, \"alias\": \"x\", \"devices\": [{\"mac\": \"AA:BB\", \"name\": \"WH\", \"kind\": \"headphones\", \"icon\": \"x\", \"connected\": false, \"trusted\": true, \"battery\": null}], \"pending\": {}, \"error\": \"\"}"));
    check ("bt: off: \"Off\", its devices can't be clicked, a hint to turn it on, no pairing",
           shows (off, "Off") && !(row (off, "WH") is Gtk.Button) && shows (off, "Turn Bluetooth on to connect.")
           && button (off, "Pair a device…") == null && !switch_in (off).active, shown (off));
    var none = Btpanel.build (json ("{\"adapter\": false}"));
    check ("bt: no adapter: it says so, no switch", shows (none, "No adapter") && switch_in (none) == null, shown (none));
}

void clock () {
    Clockpanel.DRAWER ();
    var now = new DateTime.now_local ();
    var w = Clockpanel.build (null);
    while (new DateTime.now_local ().format ("%F %H:%M") != now.format ("%F %H:%M")) {   // the minute turned meanwhile
        now = new DateTime.now_local ();
        w = Clockpanel.build (null);
    }
    check ("clock: today's date, and the month's calendar", shows (w, now.format ("%A, %-d %B"))
           && shows (w, now.format ("%B %Y")) && shows (w, "Wk"), shown (w));
    Clockpanel.on_key (Gdk.Key.Right);
    var next = now.add_months (1);
    var turned = shows (w, next.format ("%B %Y"));
    Clockpanel.on_key (Gdk.Key.Home);
    check ("clock: its keys turn the month (→) and come back to today (Home)", turned && shows (w, now.format ("%B %Y")),
           shown (w));
    click (button (w, "Previous month"));
    var back = shows (w, now.add_months (-1).format ("%B %Y"));
    Clockpanel.on_key (Gdk.Key.Home);
    check ("clock: and its arrows", back);
    var time_label = label_of (w, "text-display");
    var before = time_label != null ? time_label.get_text () : "";
    check ("clock: the time, as the bar's clock shows it (rice.toml [bar])", time_label != null
           && before == now.format (Common.time_format ().replace (" %p", "")), before);
}

void health () {
    var w = Healthpanel.build (json ("""{"cpu": 42, "threads": [10, 95, 60, 0], "load": [1.25, 0.5, 0.25], "freq": 3.4,
        "model": "Test CPU", "up": "Up 2h 05m", "psi": {"cpu": 25.4, "memory": 3.2, "io": 0.0},
        "mem": {"total": 15.5, "used": 13.6, "avail": 1.9, "cache": 4.2, "avail_pct": 12, "swap_total": 8.0, "swap_used": 4.5, "swap_pct": 56},
        "temps": [["CPU", 91, [80, 95], "cpu"], ["SSD", 45, [70, 80], "ssd"]],
        "gpu": {"asleep": true, "name": "RTX 3060"},
        "disks": [["/", 400.5, 465.0, 92], ["/home", 100.0, 2048.0, 5]],
        "failed": ["foo.service"],
        "top": [["firefox", 55.5, 2.3, 12]],
        "issues": [["critical", "CPU at 91 °C"], ["warning", "Only 1.9 GiB of RAM left"]]}"""));
    var hero = label_of (w, "hero-big");
    check ("health: trouble: said first, in the critical colour, each thing to look at in a row",
           hero != null && hero.get_text () == "Trouble" && Theme.COLORS["red"] in hero.label
           && shows (w, "2 things to look at") && row (w, "CPU at 91 °C") != null && row (w, "Only 1.9 GiB of RAM left") != null,
           shown (w));
    check ("health: the failed service listed", row_text (row (w, "foo.service"), "sub") == "Failed", shown (w));
    check ("health: its readings: the processor, memory, the asleep graphics, temperatures, disks, the busiest",
           shows (w, "42%  of 4 threads") && shows (w, "13.6 / 16 GiB") && shows (w, "RTX 3060") && shows (w, "Asleep (powered down)")
           && shows (w, "91 °C") && shows (w, "/home") && shows (w, "firefox  ×12"),
           shown (w));
    forget_calls ();
    var closed = 0;
    Panel.closer = () => closed++;
    click (button (w, "Failed services"));
    var popup = Path.build_filename (home, ".config/hypr/scripts/popup.sh");
    check ("health: Failed services opens them in a pop-up, and closes the drawer",
           wait_called ({"popup.sh", "healthlog", "Failed services", "bash", "-c", Health.FAILED_SERVICES ()}) && closed == 1,
           said ());
    click (button (w, "btop"));
    check ("health: btop in its pop-up", wait_called ({"popup.sh", "sysmon", "System monitor", "btop"}), said ());
    click (button (w, "Errors this boot"));
    check ("health: this boot's errors in a pop-up",
           wait_called ({"popup.sh", "healthlog", "Errors this boot", "bash", "-c", Health.ERRORS_THIS_BOOT}), said ());
    Panel.closer = null;
    check ("…the pop-up script the user's (~/.config/hypr/scripts/popup.sh)", Panel.POPUP () == popup, Panel.POPUP ());

    var good = Healthpanel.build (json ("""{"cpu": 3, "threads": [3, 4], "load": [0.1, 0.1, 0.1], "freq": null, "model": "Test CPU",
        "up": "Up 5m", "psi": {"cpu": null, "memory": null, "io": null},
        "mem": {"total": 15.5, "used": 3.0, "avail": 12.5, "cache": 4.2, "avail_pct": 80, "swap_total": 0.0, "swap_used": 0.0, "swap_pct": 0},
        "temps": [], "gpu": null, "disks": [["/", 40.0, 465.0, 9]], "failed": [], "top": [], "issues": []}"""));
    var good_hero = label_of (good, "hero-big");
    check ("health: all good: said plainly, the model under it, no failed services (in green)", good_hero != null
           && good_hero.get_text () == "All good" && !good_hero.use_markup && shows (good, "Test CPU")
           && shows (good, "No failed services") && Theme.COLORS["green"] in shown_markup (good)
           && button (good, "Failed services") == null, shown (good));

    var silent = Healthpanel.build (json ("""{"cpu": 3, "threads": [3, 4], "load": [0.1, 0.1, 0.1], "freq": null, "model": "Test CPU",
        "up": "Up 5m", "psi": {"cpu": null, "memory": null, "io": null},
        "mem": {"total": 15.5, "used": 3.0, "avail": 12.5, "cache": 4.2, "avail_pct": 80, "swap_total": 0.0, "swap_used": 0.0, "swap_pct": 0},
        "temps": [], "gpu": null, "disks": [], "failed": [], "asked": false, "top": [], "issues": []}"""));
    check ("health: a systemd that doesn't answer isn't \"no failed services\"", shows (silent, "It doesn't answer")
           && !shows (silent, "No failed services"), shown (silent));

    // get (), from a /proc and /sys of the test's own
    Health.FS_ROOT = sys_root;
    var stat = Path.build_filename (sys_root, "proc/stat");
    string[,] files = {{"proc/loadavg", "1.50 0.50 0.25 1/100 1"}, {"proc/uptime", "7500.0 1.0"},
                       {"proc/cpuinfo", "model name\t: Test 9000"},
                       {"proc/meminfo", "MemTotal: 16777216 kB\nMemAvailable: 4194304 kB\nCached: 2097152 kB\nBuffers: 0 kB\nSwapTotal: 8388608 kB\nSwapFree: 6291456 kB"},
                       {"proc/pressure/cpu", "some avg10=12.50 avg60=0.00 avg300=0.00 total=1"},
                       {"proc/pressure/memory", "some avg10=3.00 avg60=0.00 avg300=0.00 total=1"},
                       {"proc/pressure/io", "some avg10=1.00 avg60=0.00 avg300=0.00 total=1"},
                       {"proc/mounts", @"/dev/test $scratch ext4 rw 0 0"},
                       {"sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq", "2500000"}};
    for (var i = 0; i < files.length[0]; i++)
        write (Path.build_filename (sys_root, files[i, 0]), files[i, 1] + "\n");
    write (stat, "cpu 100 0 0 100 0 0 0 0\ncpu0 60 0 0 40 0 0 0 0\ncpu1 40 0 0 60 0 0 0 0\n");
    var spec = Healthpanel.DRAWER ();
    write (stat, "cpu 175 0 0 125 0 0 0 0\ncpu0 110 0 0 40 0 0 0 0\ncpu1 65 0 0 85 0 0 0 0\n");
    var asked = get_monotonic_time ();
    var d = got (spec.get, "health");
    check ("health: the first numbers cover more than a moment (0.15 s), or one tick of the clock is a whole thread",
           get_monotonic_time () - asked >= 145000, "%d ms".printf ((int) ((get_monotonic_time () - asked) / 1000)));
    string[] use = {}, load = {};
    foreach (var n in Drawers.items (d, "threads"))
        use += Drawers.str (n);
    foreach (var n in Drawers.items (d, "load"))
        load += Drawers.str (n);
    var mem = Drawers.at (d, "mem"), psi = Drawers.at (d, "psi");
    check ("health: get () reads the processor: its use, each thread's, the load, clock, model and how long it's been up",
           Drawers.whole (d, "cpu") == 75 && string.joinv (" ", use) == "100 50" && string.joinv (" ", load) == "1.5 0.5 0.25"
           && Drawers.number (d, "freq") == 2.5 && Drawers.text (d, "model") == "Test 9000" && Drawers.text (d, "up") == "Up 2h 05m",
           dumped (d));
    check ("health: …the memory, what waits for each, the disks and the busiest programs",
           Drawers.number (mem, "total") == 16 && Drawers.number (mem, "used") == 12 && Drawers.number (mem, "avail") == 4
           && Drawers.number (mem, "cache") == 2 && Drawers.whole (mem, "avail_pct") == 25
           && Drawers.number (mem, "swap_used") == 2 && Drawers.whole (mem, "swap_pct") == 25
           && Drawers.number (psi, "cpu") == 12.5 && Drawers.number (psi, "memory") == 3 && Drawers.number (psi, "io") == 1
           && Drawers.items (d, "disks").length == 1 && Drawers.at (d, "top") != null, dumped (d));

    // opened, closed and opened again before the first reading is in: both run at once
    write (stat, "cpu 100 0 0 100 0 0 0 0\n");
    var first = Healthpanel.DRAWER ();
    write (stat, "cpu 150 0 0 150 0 0 0 0\n");
    var again = Healthpanel.DRAWER ();
    var from_first = got (first.get, "health"), from_again = got (again.get, "health");
    Health.FS_ROOT = null;
    check ("health: opened again while it still reads: each opening's readings are its own",
           Drawers.whole (from_first, "cpu") == 50 && Drawers.whole (from_again, "cpu") == 0,
           "%s / %s".printf (Drawers.text (from_first, "cpu"), Drawers.text (from_again, "cpu")));
}

void idle () {
    answer ({"systemd-inhibit", "--list", "--json=short", "--no-pager"},
            "[{\"who\": \"Firefox\", \"uid\": 1000, \"user\": \"me\", \"pid\": 1, \"comm\": \"firefox\", \"what\": \"idle\", \"why\": \"video\", \"mode\": \"block\"},"
            + " {\"who\": \"hyppuccin keep-awake\", \"uid\": 1000, \"user\": \"me\", \"pid\": 2, \"comm\": \"systemd-inhibit\", \"what\": \"idle\", \"why\": \"bar\", \"mode\": \"block\"}]");
    Idlepanel.DRAWER ();
    var d = got (Idlepanel.get, "idle");
    string[] stages = {};
    if (d != null)
        foreach (var s in Drawers.items (d, "stages"))
            stages += "%s %s".printf (Drawers.nth (s, 0), Drawers.str (s.get_array ().get_element (1)));
    string[] others = {};
    if (d != null)
        foreach (var o in Drawers.items (d, "others"))
            others += Drawers.str (o);
    check ("idle: get () reads hypridle.conf's stages and what else holds the machine awake (not keep-awake itself)",
           string.joinv (",", stages) == "Dim 5,Lock 10" && string.joinv (",", others) == "Firefox", dumped (d));

    int[] kept = {};
    var let_go = 0;
    Idlepanel.keep = (s) => kept += s;
    Idlepanel.let_go = () => let_go++;
    var off = Idlepanel.build (json ("{\"active\": false, \"end\": null, \"duration\": null, \"stages\": [[\"Dim\", 5], [\"Lock\", 10]], \"others\": [\"Firefox\"], \"minute\": 1}"));
    var sw = switch_in (off);
    check ("idle: off: its switch off, the stages it holds off, what else keeps it awake",
           sw != null && !sw.active && shows (off, "Firefox") && shows (off, "Dim") && shows (off, "Lock"), shown (off));
    sw.active = true;
    click (button (off, "1 hour"));
    check ("idle: its switch keeps the machine awake until turned off, a duration for that long",
           kept.length == 2 && kept[0] == 0 && kept[1] == 3600, joined_ints (kept));
    var end = (int64) (get_real_time () / 1000000) + 3000;
    var on = Idlepanel.build (json ("{\"active\": true, \"end\": %s, \"duration\": 3600, \"stages\": [], \"others\": [], \"minute\": 1}".printf (end.to_string ())));
    var hour = button (on, "1 hour");
    var until = new DateTime.from_unix_local (end).format (Idlepanel.TIME ());
    check ("idle: on for an hour: when it stops, the hour marked", switch_in (on).active && hour != null
           && hour.has_css_class ("on") && until in shown (on), shown (on));
    switch_in (on).active = false;
    check ("idle: its switch lets the machine sleep again", let_go == 1);
    Drawers.tick = 1;
    var soon = (int64) (get_real_time () / 1e6) + 10 * 60 + 32;   // over 10.5 min: 11, and 10 a second or two later
    var going = Idlepanel.build (json ("{\"active\": true, \"end\": %s, \"duration\": 3600, \"stages\": [], \"others\": []}".printf (soon.to_string ())));
    var until_then = "Until " + new DateTime.from_unix_local (soon).format (Idlepanel.TIME ());
    var eleven = shows (going, until_then + " · 11 min left");
    check ("idle: the time left goes on while it's open, and isn't in its data (it would build the drawer again each minute)",
           eleven && wait_until (() => shows (going, until_then + " · 10 min left"), 6) && !got (Idlepanel.get, "idle").get_object ().has_member ("minute"));
    Drawers.tick = 20;
    Idlepanel.keep = null;
    Idlepanel.let_go = null;
}

void media () {
    var art = Path.build_filename (scratch, "cover.png");
    var pixels = new uint8[4 * 4 * 4];
    new Gdk.MemoryTexture (4, 4, Gdk.MemoryFormat.R8G8B8A8, new Bytes (pixels), 16).save_to_png (art);
    // a page's player names its own cover: a small file can hold a picture that fills the memory
    var vast = Path.build_filename (scratch, "vast.png");
    new Gdk.MemoryTexture (9000, 9000, Gdk.MemoryFormat.G8, new Bytes.take (new uint8[9000 * 9000]), 9000).save_to_png (vast);
    check ("media: a cover with far too many pixels isn't opened, and the next one is", Mediapanel.cover (vast) == null
           && Mediapanel.cover (art) != null);
    FileUtils.unlink (vast);
    string[] fields = Mediapanel.FIELDS ();
    string[] wanted = {};
    foreach (var f in fields)
        wanted += "{{%s}}".printf (f);
    answer ({"playerctl", "-l"}, "spotify\nfirefox.instance_1_2\n");
    answer ({"playerctl", "-p", "spotify", "status"}, "Playing\n");
    answer ({"playerctl", "-p", "firefox.instance_1_2", "status"}, "Paused\n");
    answer ({"playerctl", "-p", "spotify", "metadata", "--format", string.joinv (Media.SEP, wanted)},
            string.joinv (Media.SEP, {"Playing", "spotify", "Song", "Artist", "Album", "61000000", "245000000", "0.655",
                                      "file://" + art}) + "\n");
    Mediapanel.DRAWER ();
    var d = got (Mediapanel.get, "media");
    var s = d != null ? Drawers.at (d, "s") : null;
    check ("media: get () reads playerctl: the players, the one playing, each one's state, its cover",
           s != null && Drawers.items (d, "players").length == 2 && Drawers.text (s, "player") == "spotify"
           && Drawers.text (s, "title") == "Song" && Drawers.text (s, "art") == art
           && Drawers.text (Drawers.at (s, "statuses"), "firefox.instance_1_2") == "Paused", dumped (d));
    if (s == null)
        return;
    Panel.live = new Panel.Live (() => d, Mediapanel.build, 60000);
    var w = Panel.live.get_first_child ();
    var c = controls (w);
    check ("media: the track, its cover, where it is in it and its length", shows (w, "Song") && shows (w, "Artist")
           && shows (w, "Album") && shows (w, "1:01") && shows (w, "4:05") && with_class (w, "picture").length == 1
           && with_class (w, "picture")[0] is Gtk.Overlay, shown (w));
    check ("media: playing: Pause, and its volume (66%)", button (w, "Pause") != null && c.length == 1
           && c[0].value_label.label == "66%", shown (w));
    check ("media: the volume's glyph follows its level, as the audio drawer's does", shows (w, Audio.out_icon (66))
           && !shows (w, Audio.out_icon (100)), shown (w));
    check ("media: more than one player: each listed, the one shown marked",
           row (w, "Spotify") != null && row (w, "Spotify").has_css_class ("active") && row_text (row (w, "Firefox"), "sub") == "Paused",
           shown (w));
    forget_calls ();
    click (button (w, "Pause"));
    check ("media: Pause pauses that player (playerctl -p … play-pause)",
           wait_called ({"playerctl", "-p", "spotify", "play-pause"}), said ());
    click (button (w, "Next"));
    check ("media: Next", wait_called ({"playerctl", "-p", "spotify", "next"}), said ());
    Mediapanel.on_key (Gdk.Key.Left);
    check ("media: its keys: ← the previous track", wait_called ({"playerctl", "-p", "spotify", "previous"}), said ());
    slide (c[0], 30);
    check ("media: its volume slider sets the player's", wait_called ({"playerctl", "-p", "spotify", "volume", "0.30"}), said ());
    Gtk.Scale? seek = null;
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Scale && x.get_ancestor (typeof (Kit.Control)) == null)
            seek = (Gtk.Scale) x;
    if (seek != null)
        seek.adjustment.value = 120;
    idle_for (0.15);
    check ("media: the seek bar moves it in the track", seek != null
           && wait_called ({"playerctl", "-p", "spotify", "position", "120"}), said ());
    click (row (w, "Firefox"));
    check ("media: another player picked is the one shown", Mediapanel.chosen () == "firefox.instance_1_2");
    Mediapanel.choose (null);

    // a cover on the web: fetched once, in the background, into the cache
    var url = "https://covers.invalid/a.jpg";
    uint8[] png;
    try {
        FileUtils.get_data (art, out png);
    } catch (FileError e) {
        png = {};
    }
    try {
        FileUtils.set_data (Path.build_filename (answers, key_of ({"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", url})), png);
    } catch (FileError e) {
    }
    var first = Mediapanel.art_file (url);
    var cached = Path.build_filename (Mediapanel.ART_DIR (), Checksum.compute_for_string (ChecksumType.SHA1, url));
    var fetched = wait_until (() => FileUtils.test (cached, FileTest.EXISTS), 3);
    check ("media: a cover on the web: none until it's in, then the cached copy (curl, 5 s)", first == null && fetched
           && Mediapanel.art_file (url) == cached && called ({"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", url}), said ());

    var drawn = "https://covers.invalid/drawn.svg";
    string[] drawn_ask = {"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", drawn};
    answer (drawn_ask, "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"9\" height=\"9\"/>");
    Mediapanel.art_file (drawn);
    var drawn_kept = Path.build_filename (Mediapanel.ART_DIR (), Checksum.compute_for_string (ChecksumType.SHA1, drawn));
    check ("media: a cover that's an SVG is kept", wait_until (() => FileUtils.test (drawn_kept, FileTest.EXISTS), 3));
    var page = "https://covers.invalid/login.jpg";
    string[] login = {"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", page};
    answer (login, "\n<!DOCTYPE html>\n<html>Welcome to our Wi-Fi</html>");
    Mediapanel.art_file (page);
    var asked_it = wait_called (login);
    var page_kept = Path.build_filename (Mediapanel.ART_DIR (), Checksum.compute_for_string (ChecksumType.SHA1, page));
    check ("media: a login page isn't kept as a cover", asked_it && !wait_until (() => FileUtils.test (page_kept, FileTest.EXISTS), 1));
    var gone = "https://covers.invalid/gone.jpg";
    string[] ask = {"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", gone};
    answer (ask, "", 22);
    forget_calls ();
    Mediapanel.art_file (gone);
    wait_called (ask);
    idle_for (0.3);
    Mediapanel.art_file (gone);   // the drawer reads every second
    idle_for (0.3);
    var asked = 0;
    foreach (var one in calls ())
        if (gone in one)
            asked++;
    check ("media: a cover that can't be had is asked for once, not at every reading", asked == 1, @"$asked times");

    var stream = Mediapanel.build (json ("{\"players\": [\"mpv\"], \"s\": {\"status\": \"Paused\", \"playerName\": \"mpv\", \"title\": \"\", \"artist\": \"\", \"album\": \"\", \"position\": \"\", \"mpris:length\": \"\", \"volume\": \"\", \"mpris:artUrl\": \"\", \"player\": \"mpv\", \"art\": null, \"statuses\": {\"mpv\": \"Paused\"}}}"));
    check ("media: a paused stream: Play, no seek bar, no volume, the placeholder cover, one player: no list",
           button (stream, "Play") != null && controls (stream).length == 0 && shows (stream, "Unknown title")
           && !(with_class (stream, "picture")[0] is Gtk.Overlay) && row (stream, "Mpv") == null, shown (stream));
    // a live stream in Chromium or Firefox: its length is the largest there is
    var endless = Mediapanel.build (json ("{\"players\": [\"chromium\"], \"s\": {\"status\": \"Playing\", \"playerName\": \"chromium\", \"title\": \"Live\", \"artist\": \"\", \"album\": \"\", \"position\": \"61000000\", \"mpris:length\": \"9223372036854775807\", \"volume\": \"\", \"mpris:artUrl\": \"\", \"player\": \"chromium\", \"art\": null, \"statuses\": {\"chromium\": \"Playing\"}}}"));
    check ("media: a live stream, which has no end: no seek bar", !holds_scale (endless) && shows (endless, "Live"), shown (endless));
    var nothing = Mediapanel.build (json ("{\"players\": [], \"s\": null}"));
    check ("media: nothing playing: it says so", shows (nothing, "Nothing playing"), shown (nothing));
    Panel.live = null;
}

bool holds_scale (Gtk.Widget w) {
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Scale)
            return true;
    return false;
}

const string NETWORKS = "yes:Home:78:5180 MHz:36:540 Mbit/s:WPA2\nno:Cafe\\:Bar:40:2437 MHz:6:54 Mbit/s:\nno:Work:20:5955 MHz:1:1 Gbit/s:WPA3\nno:Neighbour:60:2412 MHz:1:54 Mbit/s:WPA2\n";

int complaints;   // GLib's, while a check counts them

void net () {
    answer ({"nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "dev"}, "wlan0:wifi:connected:Home 1\nwg0:wireguard:connected (externally):vpn-is\nlo:loopback:connected (externally):lo\n");
    answer ({"nmcli", "radio", "wifi"}, "enabled\n");
    answer ({"nmcli", "-t", "-f", "ACTIVE,SSID,SIGNAL,FREQ,CHAN,RATE,SECURITY", "dev", "wifi", "list", "--rescan", "no"}, NETWORKS);
    answer ({"nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"}, "Home 1:802-11-wireless\nWork 2:802-11-wireless\nvpn-is:wireguard\noffice:vpn\nWired:802-3-ethernet\n");
    answer ({"nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", "Home 1"}, "Home\n");
    answer ({"nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", "Work 2"}, "Work\n");
    answer ({"nmcli", "-t", "-g", "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS", "dev", "show", "wlan0"}, "192.168.1.5/24\n192.168.1.1\n1.1.1.1 | 8.8.8.8\n");
    answer ({"nmcli", "-t", "-f", "NAME,TYPE,DEVICE", "connection", "show", "--active"}, "Home 1:802-11-wireless:wlan0\nvpn-is:wireguard:wg0\n");
    answer ({"nmcli", "-t", "-g", "IP4.ADDRESS,IP4.DNS", "dev", "show", "wg0"}, "10.0.0.2/32\n10.0.0.1\n");
    answer ({"nmcli", "-g", "wireguard.peers", "connection", "show", "id", "vpn-is"},
            "public-key = KEY, endpoint=185.1.2.3\\:51820, allowed-ips=0.0.0.0/0\n");
    write (Path.build_filename (sys_root, "sys/class/net/wlan0/statistics/rx_bytes"), "1000\n");
    write (Path.build_filename (sys_root, "sys/class/net/wlan0/statistics/tx_bytes"), "1000\n");
    Netpanel.DRAWER ();
    var d = got (Netpanel.get, "net");
    var info = d != null ? Drawers.at (d, "info") : null;
    var vpns = Drawers.items (d, "vpns");
    var vpn = vpns.length > 0 ? vpns[0] : null;
    check ("net: get () reads nmcli: the Wi-Fi in use, the networks, the saved ones by SSID, the VPNs, the address",
           d != null && Drawers.nth (Drawers.at (d, "active"), 3) == "Home 1" && Drawers.items (d, "nets").length == 4
           && ssids (d) == "Home,Neighbour,Cafe:Bar,Work"
           && Drawers.text (Drawers.at (d, "saved"), "Home") == "Home 1" && Drawers.items (d, "vpn_profiles").length == 2
           && Drawers.text (vpn, "ip") == "10.0.0.2" && Drawers.text (vpn, "dns") == "10.0.0.1"
           && Drawers.text (vpn, "endpoint") == "185.1.2.3" && Drawers.flag (vpn, "full") && Drawers.text (info, "ip") == "192.168.1.5"
           && Drawers.text (info, "dns") == "1.1.1.1, 8.8.8.8", dumped (d));
    if (d == null)
        return;
    var w = Netpanel.build (d);
    var sw = switch_in (w);
    check ("net: Wi-Fi on: its switch, the network in use, its band, signal and rate",
           sw != null && sw.active && shows (w, "Home 1") && shows (w, "Wi-Fi · 5 GHz · 78% · 540 Mbit/s"), shown (w));
    check ("net: its address, gateway, DNS and speed each way", shows (w, "192.168.1.5") && shows (w, "192.168.1.1")
           && shows (w, "1.1.1.1, 8.8.8.8") && Netpanel.DOWN + " " in shown (w), shown (w));
    var vpn_on = row (w, "vpn-is"), vpn_off = row (w, "office");
    check ("net: the VPNs: the one on marked and said, the other off", vpn_on != null && vpn_on.has_css_class ("active")
           && row_text (vpn_on, "sub") == "Connected · WireGuard · 10.0.0.2" && row_text (vpn_off, "sub") == "Off", shown (w));
    var home_row = row (w, "Home"), cafe = row (w, "Cafe:Bar"), work = row (w, "Work"), other = row (w, "Neighbour");
    check ("net: the networks: the one in use marked, saved ones said, a lock on the secured",
           home_row != null && home_row.has_css_class ("active") && !(home_row is Gtk.Button)
           && row_text (home_row, "sub") == "Connected" && row_text (work, "sub") == "Saved" && row_text (cafe, "sub") == "Open"
           && row_text (other, "sub") == "Secured" && row_text (other, "right") == Kit.glyph (0xF033E) + "  60%"
           && row_text (cafe, "right") == "40%", shown (w));

    answer ({"nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", "Corner"}, "Cafe\\:Bar \\\\o/\n");
    check ("net: a saved network's name with a : or a \\ in it (nmcli writes a \\ before each)",
           Netpanel.profile_ssid ("Corner") == "Cafe:Bar \\o/", Netpanel.profile_ssid ("Corner"));
    string[] spaced = {"nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", "Spaced"};
    answer (spaced, "", 1);
    var unasked = Netpanel.profile_ssid ("Spaced");   // no answer yet: its own name, for now
    answer (spaced, "Home \n");
    check ("net: a name that ends in a space keeps it, and one that wasn't answered is asked again", unasked == "Spaced"
           && Netpanel.profile_ssid ("Spaced") == "Home ", "“%s” “%s”".printf (unasked, Netpanel.profile_ssid ("Spaced")));

    answer ({"nmcli", "radio", "wifi"}, "", 8, "Error: NetworkManager is not running.\n");
    var mute = got (Netpanel.get, "net");
    answer ({"nmcli", "radio", "wifi"}, "enabled\n");
    check ("net: an nmcli that doesn't answer isn't Wi-Fi turned off", Drawers.flag (mute, "radio"), dumped (mute));

    // opened again while a reading of it still asks for an SSID: the ones it kept are gone by then
    string[] home_ssid = {"nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", "Home 1"};
    answer (home_ssid, "Home\n", 0, "", 0.5);
    Netpanel.DRAWER ();
    forget_calls ();
    var asking = new Thread<string> ("ssid", () => Netpanel.profile_ssid ("Home 1"));
    var under_way = wait_called (home_ssid);
    Netpanel.DRAWER ();
    complaints = 0;
    var watching = Log.set_handler ("GLib", LogLevelFlags.LEVEL_CRITICAL, () => AtomicInt.inc (ref complaints));
    var ssid = asking.join ();
    Log.remove_handler ("GLib", watching);
    check ("net: opened again while it still reads: the reading before ends well", under_way && ssid == "Home"
           && complaints == 0, @"$ssid, $complaints");

    forget_calls ();
    click (cafe);
    check ("net: an open network clicked connects (nmcli device wifi connect)",
           wait_called ({"nmcli", "device", "wifi", "connect", "Cafe:Bar"}), said ());
    click (work);
    check ("net: a saved one connects by its profile (nmcli connection up id)",
           wait_called ({"nmcli", "connection", "up", "id", "Work 2"}), said ());
    var closed = 0;
    Panel.closer = () => closed++;
    click (other);
    check ("net: a secured one asks for its password in nmtui, and the drawer closes",
           wait_called ({"kitty", "-e", "nmtui-connect", "Neighbour"}) && closed == 1, said ());
    click (button (w, "nmtui"));
    check ("net: nmtui in a terminal", wait_called ({"kitty", "-e", "nmtui"}) && closed == 2, said ());
    Panel.closer = null;
    click (vpn_on);
    check ("net: the VPN on, clicked, goes down", wait_called ({"nmcli", "connection", "down", "id", "vpn-is"}), said ());
    answer ({"nmcli", "connection", "up", "id", "office"}, "", 4, "Error: Connection activation failed: no secrets.\n");
    click (vpn_off);
    var failure = wait_until (() => {
        var now = got (Netpanel.get, "net");
        return now != null && Drawers.text (now, "error") == "Error: Connection activation failed: no secrets.";
    }, 3);
    check ("net: a VPN that won't come up: nmcli's last word said in the drawer", failure);
    var now = got (Netpanel.get, "net");
    if (now != null)
        check ("…as a note", shows (Netpanel.build (now), "Error: Connection activation failed: no secrets."));
    click (button (w, "Rescan"));
    check ("net: Rescan asks for a fresh scan", wait_called ({"nmcli", "dev", "wifi", "rescan"}), said ());
    sw.active = false;
    check ("net: its switch turns Wi-Fi off (nmcli radio wifi off)", wait_called ({"nmcli", "radio", "wifi", "off"}), said ());

    answer ({"nmcli", "radio", "wifi", "on"}, "", 1, "Error: not authorized to turn Wi-Fi on.\n");
    Netpanel.set_radio (true);
    check ("net: a switch that's refused says why, as Bluetooth's does", wait_until (() => {
        var after = got (Netpanel.get, "net");
        return after != null && Drawers.text (after, "error") == "Error: not authorized to turn Wi-Fi on.";
    }, 3));

    // the switch's command ends while the drawer still reads: what was asked goes before what was read
    answer ({"nmcli", "radio", "wifi", "on"}, "", 0, "", 0.3);
    answer ({"nmcli", "radio", "wifi"}, "disabled\n", 0, "", 0.8);
    Netpanel.set_radio (true);
    var meanwhile = got (Netpanel.get, "net");
    check ("net: a switch that's done while the drawer reads isn't thrown back",
           Drawers.asked (meanwhile, Netpanel.RADIO, Drawers.flag (meanwhile, "radio")), Drawers.text (meanwhile, "radio"));
    answer ({"nmcli", "radio", "wifi", "on"}, "");
    answer ({"nmcli", "radio", "wifi"}, "enabled\n");

    var wired = Netpanel.build (json ("{\"active\": [\"enp3s0\", \"ethernet\", \"connected\", \"\"], \"eth\": true, \"radio\": true, \"nets\": [], \"known\": [], \"saved\": {}, \"vpn_profiles\": [], \"vpns\": [], \"info\": {\"ip\": \"10.1.1.2\", \"gw\": \"10.1.1.1\", \"dns\": \"\", \"down\": \"0 B/s\", \"up\": \"0 B/s\"}, \"pending\": {}, \"error\": \"\"}"));
    check ("net: wired: Ethernet and its device, no DNS row without one, \"No networks found\"",
           shows (wired, "Wired") && shows (wired, "Ethernet · enp3s0") && !shows (wired, "DNS") && shows (wired, "No networks found"),
           shown (wired));
    var offline = Netpanel.build (json ("{\"active\": null, \"eth\": false, \"radio\": false, \"nets\": [], \"known\": [], \"saved\": {}, \"vpn_profiles\": [], \"vpns\": [], \"info\": {}, \"pending\": {}, \"error\": \"\"}"));
    check ("net: Wi-Fi turned off: muted, as Bluetooth is, no networks listed", shows (offline, "Offline") && shows (offline, "Wi-Fi off")
           && Theme.COLORS["muted"] in label_of (offline, "hero-big").label
           && !shows (offline, "WI-FI NETWORKS") && !switch_in (offline).active, shown (offline));
    var turning = Netpanel.build (json ("{\"active\": null, \"eth\": false, \"radio\": false, \"nets\": [], \"known\": [], \"saved\": {}, \"vpn_profiles\": [], \"vpns\": [], \"info\": {}, \"pending\": {\"\\nradio\": \"on\"}, \"error\": \"\"}"));
    var turning_bt = Btpanel.build (json ("{\"adapter\": true, \"powered\": true, \"alias\": \"laptop\", \"devices\": [], \"pending\": {\"adapter\": \"off\"}, \"error\": \"\"}"));
    check ("Wi-Fi's and Bluetooth's switch stay where you put them while it's under way", switch_in (turning).active
           && !switch_in (turning_bt).active, "%s %s".printf (switch_in (turning).active.to_string (), switch_in (turning_bt).active.to_string ()));
    answer ({"nmcli", "radio", "wifi", "on"}, "", 0, "", 1);
    Netpanel.set_radio (true);
    var read = got (Netpanel.get, "net");
    check ("…and what's asked of Wi-Fi is in what the drawer reads", read != null
           && Drawers.text (Drawers.at (read, "pending"), "\nradio") == "on", dumped (read));
    var wide = Drawers.wrapped (Panel.label (string.nfill (200, 'W'), {"note"}));
    int least, natural;
    wide.measure (Gtk.Orientation.HORIZONTAL, -1, out least, out natural, null, null);
    check ("a word that's longer than a drawer is wide is broken, and the drawer keeps its width", least < 100, @"$least px");
    check ("net: …and no Rescan, which needs it on", button (offline, "Rescan") == null, shown (offline));
}

void night () {
    bool[] turned = {};
    Nightpanel.turn = (on) => turned += on;
    Nightlight.save (3500);
    var d = got (Nightpanel.get, "night");
    var runs = Common.cmd_out ({"pgrep", "-x", "hyprsunset"}) != "";   // yours, on or off: only looked at
    check ("night: get () reads whether hyprsunset runs (read only) and the warmth kept",
           d != null && Drawers.whole (d, "temp") == 3500 && Drawers.flag (d, "on") == runs, @"$(dumped (d)), runs $runs");
    var on = Nightpanel.build (json ("{\"on\": true, \"temp\": 3500}"));
    var c = controls (on);
    var hero = label_of (on, "hero-big");
    check ("night: on: its warmth in yellow, how it feels, a slider warmer to the right, the presets",
           switch_in (on).active && hero != null && hero.get_text () == "3500K" && Theme.COLORS["yellow"] in hero.label
           && shows (on, Nightlight.feel (3500)) && c.length == 1 && scale_of (c[0]).inverted
           && scale_of (c[0]).adjustment.lower == Nightlight.MIN && scale_of (c[0]).adjustment.upper == Nightlight.MAX
           && c[0].value_label.label == "3500K" && button (on, "3500K").has_css_class ("on")
           && !button (on, "4000K").has_css_class ("on"), shown (on));
    forget_calls ();
    click (button (on, "4500K"));
    check ("night: on, a preset warms the screen now and is kept",
           wait_called ({"hyprctl", "hyprsunset", "temperature", "4500"}) && Nightlight.temp () == 4500, said ());
    slide (c[0], 3000);
    check ("night: and the slider", wait_called ({"hyprctl", "hyprsunset", "temperature", "3000"})
           && Nightlight.temp () == 3000 && c[0].value_label.label == "3000K", said ());
    var off = Nightpanel.build (json ("{\"on\": false, \"temp\": 5250}"));
    check ("night: its header is the bar's: the moon while it's on, the sun while it's off", shows (on, Nightlight.ON)
           && shows (off, Nightlight.OFF) && !shows (off, Nightlight.ON), shown (off));
    forget_calls ();
    click (button (off, "4000K"));
    idle_for (0.3);
    check ("night: off: \"Off\" with the warmth kept, a preset only kept (hyprsunset isn't asked)",
           shows (off, "Off") && shows (off, "Saved warmth 5250K · " + Nightlight.feel (5250).down ())
           && Nightlight.temp () == 4000 && !called ({"hyprctl", "hyprsunset", "temperature", "4000"}), shown (off));
    switch_in (off).active = true;
    switch_in (on).active = false;
    check ("night: its switch turns night light on and off", turned.length == 2 && turned[0] && !turned[1]);
    Nightpanel.turn = null;
}

void updates () {
    write (Updates.CACHE (), "{\"time\": %s, \"repo\": [{\"name\": \"linux\", \"old\": \"6.1-1\", \"new\": \"6.2-1\", \"src\": \"repo\"}], \"aur\": [{\"name\": \"paru\", \"old\": \"2.0-1\", \"new\": \"2.1-1\", \"src\": \"aur\"}], \"errors\": []}".printf (((int64) (get_real_time () / 1000000) - 600).to_string ()));
    Updatespanel.DRAWER ();
    var d = got (Updatespanel.get, "updates");
    var data = d != null ? Drawers.at (d, "data") : null;
    check ("updates: get () reads the last check", data != null && Drawers.items (data, "repo").length == 1
           && Drawers.items (data, "aur").length == 1 && !Drawers.flag (d, "checking"), dumped (d));
    if (d == null)
        return;
    var w = Updatespanel.build (d);
    check ("updates: how many, when it checked, each package from → to, the AUR's said",
           shows (w, "2") && shows (w, "Packages to update") && shows (w, "Checked " + Updates.ago (Drawers.number (data, "time")))
           && row_text (row (w, "linux"), "sub") == "6.1-1  →  6.2-1" && row_text (row (w, "paru"), "right") == "AUR", shown (w));
    forget_calls ();
    var closed = 0;
    Panel.closer = () => closed++;
    click (button (w, "Update now"));
    Panel.closer = null;
    check ("updates: Update now runs the update in its pop-up, and closes the drawer",
           wait_called ({"popup.sh", "sysupdate", "System update", Updatespanel.SYSUPDATE ()}) && closed == 1, said ());

    // Check now: bin/updates check, in a tree of its own (the test's TREE is read only)
    var own = Path.build_filename (scratch, "tree");
    write (Path.build_filename (own, "bin/updates"), STAND_IN, true);
    var real_root = Environment.get_variable ("HYPPUCCIN_ROOT");
    answer ({"updates", "check"}, "", 0, "", 2);
    Environment.set_variable ("HYPPUCCIN_ROOT", own, true);
    click (button (w, "Check now"));
    var asked = wait_called ({"updates", "check"});
    Environment.set_variable ("HYPPUCCIN_ROOT", real_root, true);
    var during = got (Updatespanel.get, "updates");
    check ("updates: Check now runs the check (bin/updates check)", asked, said ());
    check ("…\"Checking…\" while it runs, Check now not clickable again", during != null && Drawers.flag (during, "checking")
           && shows (Updatespanel.build (during), "Checking…") && !button (Updatespanel.build (during), "Check now").sensitive);
    Updatespanel.DRAWER ();
    check ("…also when the drawer is closed and opened meanwhile", Updatespanel.checking ());
    Drawers.tick = 1;
    var minutes = got (Updatespanel.get, "updates").get_object ();
    minutes.set_boolean_member ("checking", false);
    minutes.get_object_member ("data").set_double_member ("time", get_real_time () / 1e6 - 118);
    var open_one = Updatespanel.build (Drawers.node_of (minutes));
    var first_ago = shows (open_one, "Checked 1 min ago");
    check ("updates: how long ago goes on while it's open", first_ago && wait_until (() => shows (open_one, "Checked 2 min ago"), 5));
    Drawers.tick = 20;
    check ("…and the clock alone never builds it again (its list would go back to the top)",
           minutes.get_size () == 2 && minutes.has_member ("data") && minutes.has_member ("checking"), dumped (Drawers.node_of (minutes)));
    check ("…and not once it's done", wait_until (() => !Updatespanel.checking (), 6));
    // the bar's own check has the lock: Check now's ends at once, and that one goes on
    var held = Brightness.@lock (Updates.LOCK ());
    answer ({"updates", "check"}, "", 0);
    Environment.set_variable ("HYPPUCCIN_ROOT", own, true);
    forget_calls ();
    click (button (w, "Check now"));
    asked = wait_called ({"updates", "check"});
    Environment.set_variable ("HYPPUCCIN_ROOT", real_root, true);
    idle_for (0.5);
    var still = Updatespanel.checking ();
    held.close ();
    check ("…nor while the bar's own check is still at it", asked && still && wait_until (() => !Updatespanel.checking (), 6),
           still.to_string ());

    var never = Updatespanel.build (json ("{\"data\": null, \"checking\": false}"));
    check ("updates: never checked: it says so, nothing to update", shows (never, "Not checked yet")
           && button (never, "Update now") == null && button (never, "Check now") != null, shown (never));
    var fine = Updatespanel.build (json ("{\"data\": {\"time\": 1, \"repo\": [], \"aur\": [], \"errors\": []}, \"checking\": false}"));
    check ("updates: up to date: said in green, no Update now", shows (fine, "Up to date") && button (fine, "Update now") == null
           && Theme.COLORS["green"] in label_of (fine, "hero-big").label, shown (fine));
    var broken = Updatespanel.build (json ("{\"data\": {\"time\": 1, \"repo\": [], \"aur\": [], \"errors\": [\"Couldn't check the official repos. Try again in a minute.\"]}, \"checking\": false}"));
    check ("updates: a check that failed: said, and Update now still there", shows (broken, "Couldn't check")
           && shows (broken, "Couldn't check the official repos. Try again in a minute.") && button (broken, "Update now") != null,
           shown (broken));
}

/* wttr.in's answer for today and the next two days. */
string wttr () {
    var b = new StringBuilder ();
    b.append ("{\"current_condition\": [{\"weatherCode\": \"116\", \"temp_C\": \"7\", \"temp_F\": \"45\", \"FeelsLikeC\": \"4\", \"FeelsLikeF\": \"39\", \"weatherDesc\": [{\"value\": \"Partly cloudy \"}], \"humidity\": \"81\", \"windspeedKmph\": \"13\", \"windspeedMiles\": \"8\", \"winddir16Point\": \"WSW\"}], \"weather\": [");
    var today = new DateTime.now_local ();
    for (var i = 0; i < 3; i++) {
        b.append (i > 0 ? ", " : "");
        b.append ("{\"date\": \"%s\", \"maxtempC\": \"%d\", \"maxtempF\": \"48\", \"mintempC\": \"%d\", \"mintempF\": \"28\", \"astronomy\": [{\"sunrise\": \"08:15 AM\", \"sunset\": \"04:05 PM\"}], \"hourly\": [".printf (
            today.add_days (i).format ("%Y-%m-%d"), 9 - i, i - 2));
        for (var h = 0; h < 8; h++)
            b.append ("%s{\"time\": \"%d\", \"weatherCode\": \"113\", \"tempC\": \"%d\", \"tempF\": \"41\", \"chanceofrain\": \"%d\", \"weatherDesc\": [{\"value\": \"Sunny\"}]}".printf (
                h > 0 ? ", " : "", h * 300, 5 + h, h * 10 + i));
        b.append ("]}");
    }
    b.append ("]}");
    return b.str;
}

void weather () {
    Weather.load ();
    write (Weather.CACHE, wttr ());
    Weatherpanel.DRAWER ();
    var w = Weatherpanel.build (null);
    var cards = with_class (w, "hour");
    check ("weather: now, today, the next eight three-hour slots, three days, from the bar's cache",
           shows (w, "WEATHER · " + Weather.CITY.up ()) && shows (w, "Partly cloudy") && shows (w, "81%")
           && shows (w, "13 km/h WSW") && cards.length == 8 && shows (w, "Today") && shows (w, Kit.glyph (0xF058C) + " 72%"),
           shown (w));
    check ("…said fresh: when it was fetched, not \"Refreshing…\"", !shows (w, "Refreshing…") && "Updated " in shown (w), shown (w));
    forget_calls ();
    var closed = 0;
    Panel.closer = () => closed++;
    click (button (w, "Full forecast"));
    Panel.closer = null;
    check ("weather: Full forecast opens wttr.in's in a terminal, and closes the drawer",
           wait_called ({"kitty", "--hold", "-e", "curl", "-s", "wttr.in/%s?mM".printf (Uri.escape_string (Weather.CITY, "/", false))})
           && closed == 1, said ());
    Weather.IMPERIAL = true;
    click (button (Weatherpanel.build (null), "Full forecast"));
    Weather.IMPERIAL = false;
    check ("weather: …in the units you chose, like the drawer",
           wait_called ({"kitty", "--hold", "-e", "curl", "-s", "wttr.in/%s?u".printf (Uri.escape_string (Weather.CITY, "/", false))}),
           said ());
    click (button (w, "Refresh"));
    var refreshing = shows (w, "Refreshing…");
    var back = wait_until (() => !shows (w, "Refreshing…"), 5);
    check ("weather: Refresh fetches again (curl wttr.in), \"Refreshing…\" meanwhile, then the cache's again (offline here)",
           refreshing && back && "curl\t-sfL" in string.joinv ("\n", calls ()) && shows (w, "Partly cloudy"), shown (w));
    check ("…said as offline", shows (w, "Couldn't reach wttr.in. Try again in a minute."), shown (w));
    write (Weather.CACHE, "{\"current_condition\": []}");
    var odd = Weatherpanel.build (null);
    check ("weather: an answer it can't read: said so, nothing else", shows (odd, "Couldn't read wttr.in's answer. Try again in a minute."),
           shown (odd));
}

// ── What each drawer reads and hands to its page ──

void audio_streams () {
    var w = Audiopanel.build (json ("{\"sinks\": [], \"sources\": [], \"sink\": {}, \"src\": {}, \"inputs\": [{\"index\": 5, \"mute\": false, \"volume\": %s, \"properties\": {\"application.name\": null, \"media.name\": \"Song\"}}, {\"index\": 6, \"mute\": false, \"volume\": %s, \"properties\": {}}]}".printf (vol (10), vol (20))));
    check ("audio: a device with nothing said of it is none", shows (w, "No output device") && shows (w, "No microphone"),
           shown (w));
    check ("audio: an app without a name goes by what it plays, and without that is Unknown",
           shows (w, "Song") && shows (w, "Unknown"), shown (w));
}

void battery_page () {
    var d = got (Batterypanel.get, "battery");
    check ("battery: get () reads its charge cycles", Drawers.whole (d, "cycles") == 312, dumped (d));
    if (d == null)
        return;
    var said = Common.dumps (d);
    var w = Batterypanel.build (d);
    check ("battery: its cycles in a row, the power modes under their title, how long it lasts",
           shows (w, "Cycles") && shows (w, "312") && shows (w, "POWER MODE") && shows (w, "Time left"), shown (w));
    var unknown = Batterypanel.build (json (said.replace ("\"cycles\": 312", "\"cycles\": null")));
    check ("battery: no row for cycles it doesn't tell", !shows (unknown, "Cycles"), shown (unknown));
    var still = Batterypanel.build (json (said.replace ("\"watts\": 8.4", "\"watts\": 0.1")));
    check ("battery: drawing next to nothing: a dash, and no time left worked out from it",
           shows (still, "—") && !shows (still, "Time left"), shown (still));
}

void bright_page () {
    write (Brightness.DIMMED (), "{\"screen\": \"backlight:test_backlight\", \"value\": 40}");
    var d = got (Brightpanel.get, "bright");
    FileUtils.remove (Brightness.DIMMED ());
    check ("bright: dimmed while idle: get () says so, and the drawer", Drawers.flag (d, "dimmed")
           && shows (Brightpanel.build (d), "Idle-dimmed right now"), dumped (d));

    var kept = Common.read (Brightness.CACHE ()) ?? "";
    var ddc = json ("{\"screen\": {\"kind\": \"ddc\", \"name\": \"Dell U2720Q\", \"port\": \"DP-3\", \"bus\": \"7\"}, \"v\": 40, \"dimmed\": false, \"dim_after\": null}");
    write (Brightness.CACHE (), "{\"screen\": \"%s\", \"value\": 40}".printf (
        Brightness.key (new Brightness.Screen () { kind = "ddc", name = "Dell U2720Q", port = "DP-3", bus = "7" })));
    forget_calls ();
    click (button (Brightpanel.build (ddc), "75%"));
    check ("bright: a monitor is set over its own I²C bus (ddcutil --bus)",
           wait_called ({"ddcutil", "--bus", "7", "--noverify", "--sleep-multiplier", "0.5", "setvcp", "10", "75"}), said ());
    idle_for (0.2);
    write (Brightness.CACHE (), kept);
}

void clock_page () {
    var own = Path.build_filename (scratch, "clock-tree");
    var real_root = Environment.get_variable ("HYPPUCCIN_ROOT");
    Environment.set_variable ("HYPPUCCIN_ROOT", own, true);
    write (Path.build_filename (own, "rice.toml"), "[bar]\nclock_24h = true\n");
    Clockpanel.DRAWER ();
    var whole_day = Clockpanel.H24 ();
    write (Path.build_filename (own, "rice.toml"), "[bar]\nclock_24h = false\n");
    Clockpanel.DRAWER ();
    var half_day = !Clockpanel.H24 () && Clockpanel.HM () == "%I:%M";
    Environment.set_variable ("HYPPUCCIN_ROOT", real_root, true);
    Clockpanel.DRAWER ();
    check ("clock: opened again, it goes by the bar's clock as it's set now", whole_day && half_day,
           "24 h: %s, then 12 h: %s".printf (whole_day.to_string (), half_day.to_string ()));

    var w = Clockpanel.build (null);
    var here = clock_here (w);
    check ("clock: the time stands over the date", here != null && here.orientation == Gtk.Orientation.VERTICAL);
    Clockpanel.cal.shift (1);   // a month without today in it
    var grid = Clockpanel.cal.grid;
    string[] greyed = {};
    for (var c = 1; c <= 7; c++) {   // the third week: all of it in the month
        var day = grid.get_child_at (c, 3);
        if (day != null && day.has_css_class ("subtle"))
            greyed += c.to_string ();
    }
    check ("clock: Saturday and Sunday are quieter than the working days", string.joinv (",", greyed) == "6,7",
           string.joinv (",", greyed));
}

/* A process in the test's own /proc: its CPU time (jiffies) and its memory (pages). */
void stand_in_process (int pid, string name, int time, int pages) {
    write (Path.build_filename (sys_root, @"proc/$pid/stat"), @"$pid ($name) S 1 2 3 4 5 6 7 8 9 10 $time 0 0 0\n");
    write (Path.build_filename (sys_root, @"proc/$pid/statm"), @"9999999 $pages 0 0 0 0 0\n");
}

void health_page () {
    Health.FS_ROOT = sys_root;
    var stat = Path.build_filename (sys_root, "proc/stat");
    write (stat, "cpu 100 0 0 100 0 0 0 0\n");
    string[] names = {"small", "busy", "large", "calm"};
    int[] before = {5, 5, 5, 5}, after = {5, 55, 5, 15}, pages = {200000, 100000, 300000, 900000};
    for (var i = 0; i < names.length; i++)
        stand_in_process (i + 11, names[i], before[i], pages[i]);
    var spec = Healthpanel.DRAWER ();
    write (stat, "cpu 150 0 0 150 0 0 0 0\n");
    for (var i = 0; i < names.length; i++)
        stand_in_process (i + 11, names[i], after[i], pages[i]);
    var d = got (spec.get, "health");
    Health.FS_ROOT = null;
    string[] top = {};
    foreach (var p in Drawers.items (d, "top"))
        top += Drawers.nth (p, 0);
    check ("health: the busiest programs first, and of those as busy the one with more memory",
           string.joinv (" ", top) == "busy calm large small", string.joinv (" ", top));
    check ("health: get () reads how much swap there is", Drawers.number (Drawers.at (d, "mem"), "swap_total") == 8, dumped (d));

    var disks = Panel.vbox (Healthpanel.disks (json ("{\"disks\": [[\"/\", 435.0, 465.0, 94], [\"/home\", 100.0, 2048.0, 5], [\"/run/media/stick\", 28.0, 28.0, 100]]}")));
    string[] coloured = {};
    var values = with_class (disks, "v");
    foreach (var v in values.data)
        coloured += "<span" in ((Gtk.Label) v).label ? "colour" : "plain";
    check ("health: only a system disk that's nearly full has its size in a colour",
           string.joinv (" ", coloured) == "colour plain plain", shown_markup (disks));

    // three threads' bars on 90 px, drawn on a wider picture
    int[] use = {0, 50, 100};
    var picture = new Cairo.ImageSurface (Cairo.Format.ARGB32, 160, 40);
    Healthpanel.draw_cores (new Cairo.Context (picture), 90, 40, use);
    var step = (90 + Panel.XXS ()) / 3;
    var trough = Theme.COLORS["border"];
    string[] seen = {};
    for (var i = 0; i < 3; i++)
        seen += pixel (picture, i * step + step / 2 - 2, 10) + " " + pixel (picture, i * step + step / 2 - 2, 30);
    check ("health: a bar for each thread, filled from the bottom as far as it's used, an idle one empty",
           seen[0] == @"$trough $trough" && seen[1] == trough + " " + Theme.COLORS[Healthpanel.pct_role (50, 60, 90)]
           && seen[2] == Theme.COLORS[Healthpanel.pct_role (100, 60, 90)] + " " + Theme.COLORS[Healthpanel.pct_role (100, 60, 90)],
           string.joinv (", ", seen));
    var past = 0;
    for (var x = 91; x < 160; x++)
        if (pixel (picture, x, 20) != "")
            past++;
    check ("…and none past the last", past == 0, @"$past px");
}

/* The colour of a picture's pixel, "#rrggbb" ("" where nothing is drawn). */
string pixel (Cairo.ImageSurface picture, int x, int y) {
    picture.flush ();
    unowned uchar[] data = picture.get_data ();
    var at = y * picture.get_stride () + x * 4;   // blue, green, red, alpha
    return data[at + 3] == 0 ? "" : "#%02x%02x%02x".printf (data[at + 2], data[at + 1], data[at]);
}

void idle_page () {
    var end = (int64) (get_real_time () / 1000000) + 86400;   // far off: an end that's past stops every keep-awake there is
    write (Idle.UNTIL (), @"$end 3600");
    var held = false;   // yours, on or off: only looked at
    Json.Node? d = null;
    var looks = 0;
    do {   // another check program's own may come or go in between: then once more
        held = Idle.pids ().length > 0;
        d = got (Idlepanel.get, "idle");
    } while ((Idle.pids ().length > 0) != held && ++looks < 20);
    FileUtils.remove (Idle.UNTIL ());
    var said = d != null ? d.get_object ().get_member ("active") : null;
    check ("idle: get () says whether it's kept awake", said != null && said.get_boolean () == held, dumped (d));
    check ("idle: …and for how long only while it is", Drawers.whole (d, "duration") == (held ? 3600 : 0)
           && Common.truthy (Drawers.at (d, "end")) == held, dumped (d));

    var w = Idlepanel.build (json ("{\"active\": false, \"end\": null, \"duration\": null, \"stages\": [[\"Dim\", 5]], \"others\": [], \"minute\": 1}"));
    string[] missing = {};
    foreach (var name in Idlepanel.DURATION_NAMES)
        if (button (w, name) == null)
            missing += name;
    check ("idle: a button for each duration there is", missing.length == 0, string.joinv (", ", missing));
    var none = Idlepanel.build (json ("{\"active\": false, \"end\": null, \"duration\": null, \"stages\": [], \"others\": [], \"minute\": 1}"));
    check ("idle: hypridle's timers under their title, and no title without any", shows (w, "IDLE TIMERS")
           && !shows (none, "IDLE TIMERS"), shown (w) + " / " + shown (none));
}

int media_reads;

void media_page () {
    var url = "https://covers.invalid/half.jpg";
    answer ({"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", url}, "half a picture", 18);
    var path = Path.build_filename (scratch, "half.jpg");
    Mediapanel.download (url, path);
    check ("media: a cover that broke off half way isn't kept", !FileUtils.test (path, FileTest.EXISTS));
    answer ({"curl", "-sfL", "-m", "5", "-A", "Mozilla/5.0", url}, string.nfill (5000001, 'x'));
    Mediapanel.download (url, path);
    check ("media: …nor one that's too big, cut off", !FileUtils.test (path, FileTest.EXISTS));

    var track = "{\"players\": [\"%s\"], \"s\": {\"status\": \"Playing\", \"playerName\": \"%s\", \"title\": \"Song\", \"artist\": \"\", \"album\": \"\", \"position\": \"\", \"mpris:length\": \"\", \"volume\": \"\", \"mpris:artUrl\": \"\", \"player\": \"%s\", \"art\": null, \"statuses\": {}}}";
    var d = json (track.printf ("spotify", "spotify", "spotify"));
    media_reads = 0;
    Panel.live = new Panel.Live (() => {
        AtomicInt.inc (ref media_reads);
        return d;
    }, Mediapanel.build, 60000);
    var w = Panel.live.get_first_child ();
    check ("media: the player's name on top, and Media for one that gives none", shows (w, "SPOTIFY")
           && shows (Mediapanel.build (json (track.printf ("x", "", "x"))), "MEDIA"), shown (w));
    int width, height;
    with_class (w, "picture")[0].get_size_request (out width, out height);
    check ("media: the placeholder is as large as a cover", width == 88 && height == 88, @"$width × $height");
    var once = AtomicInt.get (ref media_reads);
    click (button (w, "Pause"));
    check ("media: after Pause the player is read again at once",
           wait_until (() => AtomicInt.get (ref media_reads) > once, 3), @"$once, then $media_reads");
    Panel.live = null;
}

void net_page () {
    write (Path.build_filename (sys_root, "sys/class/net/wlan0/statistics/tx_bytes"), "1000\n");
    got (Netpanel.get, "net");
    write (Path.build_filename (sys_root, "sys/class/net/wlan0/statistics/tx_bytes"), "900001000\n");
    var d = got (Netpanel.get, "net");
    var info = Drawers.at (d, "info");
    check ("net: get () reads the speed each way", Drawers.text (info, "down") == "0 B/s"
           && Drawers.text (info, "up").has_suffix ("/s") && Drawers.text (info, "up") != "0 B/s", dumped (info));

    answer ({"nmcli", "connection", "up", "id", "office"}, "", 0, "", 2);
    forget_calls ();
    Panel.live = null;
    Netpanel.nm ("office", {"connection", "up", "id", "office"}, "Connecting…");
    var asked = wait_called ({"nmcli", "connection", "up", "id", "office"});
    idle_for (0.2);
    var pending = got (Netpanel.get, "net");
    check ("net: a VPN on its way up says so in its row", asked && pending != null
           && row_text (row (Netpanel.build (pending), "office"), "sub") == "Connecting…",
           dumped (Drawers.at (pending, "pending")));

    string[] devices = {"nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "dev"};
    var wifi = Common.cmd_out (devices);
    answer (devices, "enp3s0:ethernet:connected:Wired 1\n");
    var wired = got (Netpanel.get, "net");
    answer (devices, wifi);
    check ("net: on a cable: get () says so, and the drawer names the device", Drawers.flag (wired, "eth")
           && !Drawers.flag (d, "eth") && shows (Netpanel.build (wired), "Ethernet · enp3s0"), dumped (wired));
}

int pokes () {
    var n = 0;
    foreach (var line in (Common.read (Path.build_filename (scratch, "poked")) ?? "").split ("\n"))
        if (line == "poked")
            n++;
    return n;
}

void night_bar () {
    // a stand-in bar, its pid where the bar's is: each poke (SIGUSR1) is a line in `poked`
    var poked = Path.build_filename (scratch, "poked");
    Subprocess bar;
    try {
        bar = new Subprocess.newv ({"sh", "-c", @"trap 'echo poked >> \"$poked\"' USR1; echo ready >> \"$poked\"; while :; do sleep 0.05; done",
                                    "desktop-shell"}, SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
    } catch (Error e) {
        check ("night: the bar is told", false, e.message);
        return;
    }
    wait_until (() => FileUtils.test (poked, FileTest.EXISTS), 3);
    write (Common.BAR_PID (), bar.get_identifier () + "\n");
    Nightpanel.turn = (on) => {};
    Nightpanel.set_temp (3500, false);
    check ("night: a warmth set shows in the bar at once", wait_until (() => pokes () == 1, 3), @"$(pokes ()) pokes");
    var before = pokes ();
    Nightpanel.toggle (true);
    check ("night: turned on or off, too", wait_until (() => pokes () > before, 3), @"$(pokes ()) pokes");
    Nightpanel.turn = null;
    FileUtils.remove (Common.BAR_PID ());
    bar.force_exit ();
}

void updates_page () {
    write (Updates.CACHE (), "{\"time\": 1766000000, \"repo\": [{\"name\": \"linux\", \"old\": \"1\", \"new\": \"2\", \"src\": \"repo\"}], \"aur\": [{\"name\": \"paru\", \"old\": \"1\", \"new\": \"2\", \"src\": \"aur\"}], \"errors\": []}");
    var d = got (Updatespanel.get, "updates");
    check ("updates: get () reads when it last checked", Drawers.number (Drawers.at (d, "data"), "time") == 1766000000, dumped (d));
    var w = Updatespanel.build (d);
    var repo = row (w, "linux"), aur = row (w, "paru");
    check ("updates: a package's glyph says where it's from", repo != null && aur != null
           && row_text (repo, "iicon") == Kit.glyph (0xF03D3) && row_text (aur, "iicon") == Kit.glyph (0xF0AB8), shown (w));

    var real_root = Environment.get_variable ("HYPPUCCIN_ROOT");
    answer ({"updates", "check"}, "", 0, "", 2);
    Environment.set_variable ("HYPPUCCIN_ROOT", Path.build_filename (scratch, "tree"), true);
    Panel.live = new Panel.Live (Updatespanel.get, Updatespanel.build, 60000);
    Updatespanel.check ();
    var during = wait_until (() => Drawers.flag (Panel.live.data, "checking"), 2);
    var after = wait_until (() => !Drawers.flag (Panel.live.data, "checking"), 6);
    check ("updates: the open drawer shows the check, and what it found as soon as it's done", during && after,
           dumped (Panel.live.data));
    Panel.live = null;
    Environment.set_variable ("HYPPUCCIN_ROOT", real_root, true);
}

void weather_page () {
    Weather.load ();
    write (Weather.CACHE, wttr ());
    Weatherpanel.DRAWER ();
    var w = Weatherpanel.build (null);
    string[] icons = {};
    foreach (var hour in new int[] {15, 18}) {
        var time = new DateTime.local (2026, 1, 1, hour, 0, 0).format (Weatherpanel.HOUR ());
        var cards = with_class (w, "hour");
        foreach (var card in cards.data)
            if (texts (card)[0] == time)
                icons += texts (card)[1];
    }
    check ("weather: from six in the evening the hours have the night's glyphs", icons.length == 2
           && icons[0] == Weather.icon_for (113) && icons[1] == Weather.icon_for (113, true), string.joinv (" ", icons));

    Weather.CITY = "Elsewhere";
    Weather.not_loaded ();
    forget_calls ();
    Panel.closer = () => {};
    click (button (Weatherpanel.build (null), "Full forecast"));
    Panel.closer = null;
    check ("weather: opened first, it goes by the city that's set", wait_called ({"kitty", "--hold", "-e", "curl", "-s",
               "wttr.in/%s?%s".printf (Uri.escape_string (Theme.WEATHER_CITY, "/", false), Weather.IMPERIAL ? "u" : "mM")}), said ());
}

/* A gocryptfs that opens a plain folder with the password "made-up one", and its way back. */
const string VAULT_OPENS = """#!/bin/sh
[ "$1" = -init ] && exit 0
[ "$(cat)" = "made-up one" ] || { echo "Password incorrect." >&2; exit 12; }
for to in "$@"; do :; done
echo "1 2 0:8 / $to rw - fuse.gocryptfs vault rw" > "$DRAWERS_TEST_VAULT"
""";

string[] vault_asked;   // what its file chooser was opened for

/* The search and the fields, in order. */
GenericArray<Gtk.Entry> entries (Gtk.Widget w) {
    var found = new GenericArray<Gtk.Entry> ();
    var held = all (w);   // held: .data is the array's own
    foreach (var x in held.data)
        if (x is Gtk.Entry)
            found.add ((Gtk.Entry) x);
    return found;
}

bool settled () {
    return wait_until (() => Vaultpanel.working == null, 5);
}

void vault (Gtk.Application app) {
    var mounts = Path.build_filename (scratch, "mounts");
    var folder = Path.build_filename (home, "Documents/Vault");
    Environment.set_variable ("DRAWERS_TEST_VAULT", mounts, true);
    Vault.mounts = mounts;
    write (Path.build_filename (stand, "gocryptfs"), VAULT_OPENS, true);
    write (Path.build_filename (stand, "fusermount3"), "#!/bin/sh\nrm -r \"$2/Logins\" \"$2/Documents\"\n: > \"$DRAWERS_TEST_VAULT\"\n", true);

    var w = new Vaultpanel.View ();
    var typed = entries (w);
    check ("vault: with none yet, it asks for a password twice, in dots, and says nobody can bring it back", typed.length == 2
           && !typed[0].visibility && !typed[1].visibility && "nobody can open the vault" in shown (w) && button (w, "Lock") == null, shown (w));
    typed[0].text = "made-up one";
    typed[1].text = "made-up two";
    click (button (w, "Make the vault"));
    check ("vault: two that differ make nothing, and stay to be mended", "The two aren't the same." in shown (w)
           && typed[0].text == "made-up one" && typed[0].root == w.root && !FileUtils.test (folder, FileTest.EXISTS), shown (w));
    typed[1].text = "made-up one";
    click (button (w, "Make the vault"));
    settled ();
    write (Path.build_filename (folder, "gocryptfs.conf"), "{}");   // the stand-in's -init makes nothing
    check ("vault: made, it's open and empty", w.state == Vault.State.OPEN && shows (w, "No passwords yet") && shows (w, "No documents yet")
           && button (w, "Lock") != null, shown (w));

    // a password
    click (button (w, "Add"));
    var f = entries (w);
    check ("vault: Add asks for the website, the name and the password", f.length == 3 && "ADD A PASSWORD" in shown (w).up () && !f[2].visibility, shown (w));
    f[0].text = "example.org & <b>co</b>";
    f[1].text = "ann";
    click (button (w, "Save"));
    check ("vault: without a password it isn't saved, and what was typed stays", "Type the password." in shown (w)
           && entries (w)[0].text == "example.org & <b>co</b>", shown (w));
    click (button (w, "Make one"));
    var made = f[2].text;
    check ("vault: Make one makes a strong one, and shows it", made.length == 20 && f[2].visibility, made);
    click (button (w, "Save"));
    var r = row (w, "example.org & <b>co</b>");
    check ("vault: saved, the website is listed with its name, and the password isn't on it", r != null && row_text (r, "sub") == "ann"
           && !(made in shown (w)), shown (w));
    forget_calls ();
    click (r);
    check ("vault: a click copies the password, and says when it's gone from the clipboard", wait_called ({"wl-copy", "--foreground", "--sensitive",
           "--type", "text/plain"}) && "30 seconds" in shown (w) && !(made in said ()), said () + shown (w));
    click (button (w, "Copy the username"));
    check ("vault: the person copies the username", "Username copied" in shown (w), shown (w));
    click (button (w, "Show the password"));
    var bare = made in shown (w);
    click (button (w, "Hide the password"));
    check ("vault: the eye shows it, and hides it again", bare && !(made in shown (w)), shown (w));
    entries (w)[0].text = "nothing like it";
    var none = shows (w, "No match");
    entries (w)[0].text = "EXAMPLE an";
    check ("vault: the search goes by website and name", none && row (w, "example.org & <b>co</b>") != null, shown (w));
    click (button (w, "Change it"));
    click (button (w, "Delete"));
    var gone = row (w, "example.org & <b>co</b>") == null;
    w.undo ();
    settled ();
    check ("vault: a deleted one comes back with Undo", gone && row (w, "example.org & <b>co</b>") != null, shown (w));

    // a document, with the drawer closed for the file chooser and opened again
    var file = Path.build_filename (home, "Lease & keys.pdf");
    write (file, "the lease");
    vault_asked = {};
    var closed = 0, reopened = 0;
    Panel.closer = () => { closed++; };
    var before = (owned) Vaultpanel.reopen;
    Vaultpanel.reopen = () => { reopened++; };
    Vaultpanel.ask = (folder, got) => {
        vault_asked += folder ? "folder" : "files";
        got (folder ? new string[] {home} : new string[] {file});
        Vaultpanel.reopen ();
    };
    click (button (w, "Add…"));
    settled ();
    r = row (w, "Lease & keys.pdf");
    check ("vault: Add… closes the drawer, moves the file in, and opens it again", closed == 1 && reopened == 1 && r != null
           && !FileUtils.test (file, FileTest.EXISTS) && "moved in" in shown (w), shown (w));
    w.undo ();
    settled ();
    var undone = FileUtils.test (file, FileTest.EXISTS) && row (w, "Lease & keys.pdf") == null;
    click (button (w, "Add…"));
    settled ();
    click (button (w, "Move it out of the vault"));
    settled ();
    check ("vault: Undo puts it back where it was, and the arrow moves it out", undone && (Common.read (file) ?? "") == "the lease"
           && row (w, "Lease & keys.pdf") == null && "Moved to" in shown (w) && string.joinv (" ", vault_asked) == "files files folder", shown (w));
    click (button (w, "Add…"));
    settled ();
    forget_calls ();
    click (row (w, "Lease & keys.pdf"));
    check ("vault: a click opens a document", wait_called ({"xdg-open", Path.build_filename (Vault.DOCUMENTS (), "Lease & keys.pdf")}), said ());
    var more = Path.build_filename (home, "two.txt");
    write (file, "again");
    write (more, "two");
    Vaultpanel.add_files ({file, more});
    settled ();
    check ("vault: two files are two files", "2 files moved in" in shown (w), shown (w));
    w.undo ();
    settled ();
    check ("vault: …and one Undo puts both back", (Common.read (file) ?? "") == "again" && (Common.read (more) ?? "") == "two", shown (w));
    Vaultpanel.add_files ({more, Path.build_filename (home, "not there")});
    settled ();
    check ("vault: when the second can't go, it says the first did", "1 file moved in, then" in shown (w) && row (w, "two.txt") != null, shown (w));
    var given = 0;
    Vaultpanel.picked ({File.new_for_uri ("http://localhost/x")}, (paths) => { given++; });
    w.fill ();
    check ("vault: a file that isn't on this computer is said, and not tried", given == 0 && "isn't on this computer" in shown (w), shown (w));
    Vaultpanel.picked ({File.new_for_path (more)}, (paths) => { given += paths.length; });
    check ("vault: one that is, is", given == 1);
    Vaultpanel.ask = null;
    Vaultpanel.reopen = (owned) before;
    Panel.closer = null;

    // locked, and nothing of it left in the drawer
    click (button (w, "Lock"));
    settled ();
    check ("vault: Lock leaves only the password's field", w.state == Vault.State.LOCKED && entries (w).length == 1
           && !("example.org" in shown (w)) && !("Lease" in shown (w)), shown (w));
    entries (w)[0].text = "wrong one";
    entries (w)[0].activate ();
    settled ();
    check ("vault: a wrong password is said, and the field is empty again", "That isn't the password." in shown (w)
           && entries (w)[0].text == "" && w.state == Vault.State.LOCKED, shown (w));
    entries (w)[0].text = "made-up one";
    entries (w)[0].activate ();
    settled ();
    check ("vault: Enter opens it", w.state == Vault.State.OPEN, shown (w));

    // shown, on the tests' hidden workspace: it can be typed in at once, and sees that the vault locked by itself
    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null) {
        try {   // the stand-in's lock emptied it
            Vault.save (new Vault.Login ("", "example.org", "ann", "made-up"));
        } catch (Vault.Error e) {
        }
        var d = new Drawers.Drawers (app);
        d.present = (panel) => {
            opened += panel.title;
            panel.open ();
        };
        d.show ("vault", Panel.Where () { x = 300, monitor = Kit.monitor_named (null) });
        var ready = wait_until (() => d.win != null && d.win.get_mapped () && d.win.get_focus () is Gtk.Text, 5);
        var was = d.win != null && button (d.win, "Lock") != null;
        write (mounts, "");
        var seen = wait_until (() => d.win != null && button (d.win, "Lock") == null && entries (d.win).length == 1, 4);
        check ("vault: open, its field is ready to type in, and it sees when the vault locks by itself", ready && was && seen,
               @"$ready $was $seen " + (d.win != null ? shown (d.win) : "closed"));
        d.close ();
    }
    write (mounts, "");
    Vault.mounts = null;
}

string complained;

/* A name that's no drawer: said where the desktop's messages go. */
void no_such_drawer (Gtk.Application app) {
    complained = "";
    var d = new Drawers.Drawers (app);
    set_printerr_handler ((text) => complained += text);
    d.show ("nothing-of-the-kind");
    set_printerr_handler ((text) => stderr.puts (text));
    check ("a name that's no drawer is said", complained == "drawers: there's no drawer called nothing-of-the-kind\n", complained);
}

int main (string[] args) {
    main_thread = (void*) Thread.self<void> ();
    if (args.length != 2) {
        printerr ("usage: drawers-test TREE\n");
        return 2;
    }
    tree = args[1];
    real_hyprctl = Environment.find_program_in_path ("hyprctl") ?? "hyprctl";
    real_runtime = Environment.get_variable ("XDG_RUNTIME_DIR") ?? "/tmp";
    try {
        scratch = DirUtils.make_tmp ("drawers-test-XXXXXX");
    } catch (FileError e) {
        printerr ("drawers-test: %s\n", e.message);
        return 2;
    }
    stand = Path.build_filename (scratch, "bin");
    answers = Path.build_filename (scratch, "answers");
    calls_file = Path.build_filename (scratch, "calls");
    home = Path.build_filename (scratch, "home");
    sys_root = Path.build_filename (scratch, "root");
    DirUtils.create_with_parents (answers, 0755);
    DirUtils.create_with_parents (Path.build_filename (scratch, "run"), 0700);
    make_stand_ins ();
    forget_calls ();
    write (Path.build_filename (home, ".config/hypr/hypridle.conf"),
           "listener {\n    timeout = 300\n    on-timeout = ~/.config/hypr/../bin/brightness dim\n}\nlistener {\n    timeout = 600\n    on-timeout = loginctl lock-session\n}\n");
    // Wayland's socket by its whole path: the runtime folder is the test's own from here
    var display = Environment.get_variable ("WAYLAND_DISPLAY");
    if (display != null && !display.has_prefix ("/"))
        Environment.set_variable ("WAYLAND_DISPLAY", Path.build_filename (real_runtime, display), true);
    Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (scratch, "run"), true);
    Environment.set_variable ("HOME", home, true);
    Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (home, ".config"), true);
    Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (home, ".cache"), true);
    Environment.set_variable ("XDG_STATE_HOME", Path.build_filename (home, ".local/state"), true);
    Environment.set_variable ("DRAWERS_TEST_CALLS", calls_file, true);
    Environment.set_variable ("DRAWERS_TEST_ANSWERS", answers, true);
    Environment.set_variable ("PATH", stand + ":" + (Environment.get_variable ("PATH") ?? ""), true);
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    Environment.set_prgname ("rice-test");
    Battery.FS_ROOT = sys_root;
    Brightness.FS_ROOT = sys_root;
    Wifi.FS_ROOT = sys_root;
    Theme.load ();

    var app = new Gtk.Application (null, ApplicationFlags.DEFAULT_FLAGS);
    app.activate.connect (() => {
        app.hold ();
        Kit.load_style ();
        host.begin (app, (o, r) => {
            host.end (r);
            Panel.drawer = true;   // as in the desktop: a drawer's switches skip their marks
            audio ();
            shown_drawer (app);
            clock_shown (app);
            battery ();
            bright ();
            bt ();
            clock ();
            health ();
            idle ();
            media ();
            net ();
            night ();
            updates ();
            weather ();
            no_such_drawer (app);
            audio_streams ();
            battery_page ();
            bright_page ();
            clock_page ();
            health_page ();
            idle_page ();
            media_page ();
            net_page ();
            night_bar ();
            updates_page ();
            weather_page ();
            vault (app);
            idle_for (0.5);   // the last commands in the background
            if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null) {
                int layers;
                var where = workspaces_here (out layers);
                var hidden = true;
                foreach (var w in where)
                    hidden = hidden && w.has_prefix ("special:rice-tests");
                check ("no drawer of this test ever reached the screen", layers == 0 && hidden,
                       "%d layers, %s".printf (layers, string.joinv (" ", where)));
            }
            finished = true;
            app.quit ();
        });
    });
    app.run (null);
    check ("ran to the end: no drawer ever quit the desktop", finished);
    if (scratch.has_prefix (Environment.get_tmp_dir ()) && "drawers-test-" in scratch)
        remove_tree (scratch);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
}
