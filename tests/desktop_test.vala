/* The Vala desktop's checks (desktop-shell, desktop and the volume pop-up), for ./test.
 * Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   desktop-test TREE    TREE: the scratch copy, built there (make test), with its
 *                        drawn kit.css and theme.ini; on a session bus of its own
 *
 * Every window is the tests' kind (RICE_TEST_WINDOWS: class rice-test, which Hyprland
 * keeps on a hidden workspace), and the level and the screen come from stand-ins, so
 * the real volume is never read or changed, and the real desktop never asked. */

string tree;
int failed = 0;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, detail ?? "");
        failed++;
    }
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

// ── The pop-up's pieces, in this process ──

Gtk.Label[] labels_of (Gtk.Widget row) {
    Gtk.Label[] out_labels = {};
    for (var w = row.get_first_child (); w != null; w = w.get_next_sibling ())
        if (w is Gtk.Label)
            out_labels += (Gtk.Label) w;
    return out_labels;
}

Gtk.ProgressBar bar_of (Gtk.Widget row) {
    for (var w = row.get_first_child (); w != null; w = w.get_next_sibling ())
        if (w is Gtk.ProgressBar)
            return (Gtk.ProgressBar) w;
    return new Gtk.ProgressBar ();   // none: the checks on it fail
}

void rows () {
    string[] kinds = {"volume", "volume", "volume", "volume", "mic", "mic"};
    int[] values = {40, 0, 150, 40, 100, 100};
    bool[] mutes = {false, false, false, true, false, true};
    string[] glyphs = {Audio.out_icon (40), Audio.out_icon (0), Audio.out_icon (150), Audio.MUTED (), Audio.MIC (),
                       Audio.MIC_OFF ()};
    string[] texts = {"40%", "0%", "150%", "Muted", "100%", "Muted"};
    for (var i = 0; i < kinds.length; i++) {
        var row = Osd.row (kinds[i], values[i], mutes[i]);
        var labels = labels_of (row);
        var bar = bar_of (row);
        var name = "%s %d%s".printf (kinds[i], values[i], mutes[i] ? " muted" : "");
        var g = labels[0].get_text ();
        var v = labels[labels.length - 1].get_text ();
        check (@"pop-up, $name: the bar's and the drawer's glyph", g == glyphs[i], g);
        check (@"pop-up, $name: its value says $(texts[i])", v == texts[i], v);
        var want = int.min (values[i], 100) / 100.0;
        check (@"pop-up, $name: the level is filled to $(int.min (values[i], 100))%",
               (bar.fraction - want).abs () < 1e-6, bar.fraction.to_string ());
        check (@"pop-up, $name: the level dims $(mutes[i] ? "" : "only ")while muted, like a slider (The kit)",
               bar.has_css_class ("dim") == mutes[i] && bar.has_css_class ("level"),
               string.joinv (" ", bar.get_css_classes ()));
    }
    int w, h;
    bar_of (Osd.row ("volume", 40, false)).get_size_request (out w, out h);
    check ("pop-up: its level is 20 em wide, like every slider (Space and size)",
           w == Kit.wide () && w == 20 * Theme.TYPE["body"], w.to_string ());
    check ("pop-up: the glyph is in the theme's teal, or muted's colour while muted (Colour)",
           labels_of (Osd.row ("volume", 40, false))[0].get_label ().contains (Theme.COLORS["teal"])
           && labels_of (Osd.row ("volume", 40, true))[0].get_label ().contains (Theme.COLORS["muted"])
           && Theme.COLORS["teal"].has_prefix ("#"));
}

void levels () {
    string[] texts = {"Volume: 0.40\n", "Volume: 1.00 [MUTED]\n", "Volume: 0.125\n", "Volume: 1.50\n", "", "nothing"};
    int[] want = {40, 100, 12, 150, -1, -1};
    bool[] want_muted = {false, true, false, false, false, false};
    for (var i = 0; i < texts.length; i++) {
        int v;
        bool m;
        var got = Osd.parse_level (texts[i], out v, out m);
        var said = texts[i].strip ();
        check (@"pop-up: wpctl's \"$said\" reads as $(want[i] < 0 ? "nothing to show" : "%d%%%s".printf (want[i], want_muted[i] ? ", muted" : ""))",
               want[i] < 0 ? !got : (got && v == want[i] && m == want_muted[i]), @"$got $v $m");
    }
}

void reads (Gtk.Application app) {
    var popup = new Osd.Popup (app);
    int release = 0;
    popup.read_level = (kind, out value, out muted) => {
        if (kind == "mic") {   // the older read: it ends after the newer one
            var end = get_monotonic_time () + 2 * TimeSpan.SECOND;
            while (AtomicInt.get (ref release) == 0 && get_monotonic_time () < end)
                Thread.usleep (10000);
            value = 100;
            muted = true;
            return true;
        }
        value = 30;
        muted = false;
        return true;
    };
    popup.read_screen = () => null;
    popup.ask ("mic");
    popup.ask ("volume");
    wait_until (() => popup.box.get_first_child () != null, 3);
    AtomicInt.set (ref release, 1);
    idle_for (0.4);   // the older read finishes and is dropped
    var child = popup.box.get_first_child ();
    var shown = child == null ? "nothing" : labels_of (child)[labels_of (child).length - 1].get_text ();
    check ("pop-up: the latest read is what stays, an older one is dropped", shown == "30%", shown);
    popup.show_level (100, "volume", true, 30, false, null);
    idle_for (0.7);
    var last = get_monotonic_time ();
    popup.show_level (101, "volume", true, 35, false, null);
    var there = popup.visible;
    var went = wait_until (() => !popup.visible, 5);
    var stayed = (get_monotonic_time () - last) / 1000;
    check ("pop-up: it goes after 1.2 s, counted from the last key", Osd.SHOWN_MS == 1200 && there && went && stayed >= 1200,
           @"there $there, went $went, after $stayed ms");
    popup.destroy ();
}

/* On a named screen the pop-up shows as the tests' window: nothing asks for a layer, which
 * the layer library would complain about. */
void on_a_screen (Gtk.Application app) {
    var screen = (Gdk.Monitor) Gdk.Display.get_default ().get_monitors ().get_item (0);
    var complaints = 0;
    Log.set_default_handler ((domain, level, text) => {
        complaints++;
        Log.default_handler (domain, level, text);
    });
    var popup = new Osd.Popup (app);
    popup.show_level (1, "volume", true, 30, false, screen.get_connector ());
    Log.set_default_handler (Log.default_handler);
    check ("pop-up: on the screen in use, and only ever the tests' window here", popup.visible && complaints == 0, @"$complaints complaints");
    popup.show_level (2, "volume", false, 0, false, screen.get_connector ());
    var child = popup.box.get_first_child ();
    var shown = child == null ? "nothing" : labels_of (child)[labels_of (child).length - 1].get_text ();
    check ("pop-up: a level that can't be read changes nothing", shown == "30%", shown);
    popup.destroy ();
}

/* desktop-shell says how it's used, and starts nothing then. */
void shell_options (string[] env) throws Error {
    var help = new Program ({Path.build_filename (tree, "bin/desktop-shell"), "--help"}, env);
    var status = help.finish (5);
    wait_until (() => help.lines.length > 0, 3);
    check ("desktop-shell --help prints how to use it, and starts nothing", status == 0 && help.lines.length > 0
           && help.count ("READY") == 0 && help.err == "", @"$status $(help.err)");
    var odd = new Program ({Path.build_filename (tree, "bin/desktop-shell"), "--no-such-option"}, env);
    status = odd.finish (5);
    wait_until (() => "--no-such-option" in odd.err, 3);
    check ("desktop-shell with an option it doesn't know says so, exit 2", status == 2 && "--no-such-option" in odd.err,
           @"$status $(odd.err)");
    foreach (var p in new Program[] {help, odd})
        p.proc.force_exit ();
}

/* The pop-up's layer, built to be asked and never shown: RICE_TEST_WINDOWS is off only
 * while it's made. */
void layer (Gtk.Application app) {
    Environment.unset_variable ("RICE_TEST_WINDOWS");
    var popup = new Osd.Popup (app);
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    check ("pop-up: over everything, never taking a key (its layer)", GtkLayerShell.is_layer_window (popup)
           && GtkLayerShell.get_layer (popup) == GtkLayerShell.Layer.OVERLAY
           && GtkLayerShell.get_keyboard_mode (popup) == GtkLayerShell.KeyboardMode.NONE
           && GtkLayerShell.get_namespace (popup) == "volume-popup");
    var top_only = GtkLayerShell.get_anchor (popup, GtkLayerShell.Edge.TOP);
    foreach (var e in new GtkLayerShell.Edge[] {GtkLayerShell.Edge.BOTTOM, GtkLayerShell.Edge.LEFT, GtkLayerShell.Edge.RIGHT})
        top_only = top_only && !GtkLayerShell.get_anchor (popup, e);
    check ("pop-up: hung from the top edge alone, the bar's room not counted", top_only
           && GtkLayerShell.get_exclusive_zone (popup) == -1, GtkLayerShell.get_exclusive_zone (popup).to_string ());
    popup.destroy ();
}

// ── The programs, on this session bus: desktop-shell and desktop ──

class Program {
    public Subprocess proc;
    public string[] lines = {};
    public string err = "";

    public Program (string[] argv, string[] env) throws Error {
        var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        launcher.set_environ (env);
        proc = launcher.spawnv (argv);
        read_lines.begin (new DataInputStream (proc.get_stdout_pipe ()));
        read_err.begin (new DataInputStream (proc.get_stderr_pipe ()));
    }

    async void read_lines (DataInputStream s) {
        try {
            string? line;
            while ((line = yield s.read_line_async ()) != null)
                lines += line;
        } catch (Error e) {
        }
    }

    async void read_err (DataInputStream s) {
        try {
            string? line;
            while ((line = yield s.read_line_async ()) != null)
                err += line + "\n";
        } catch (Error e) {
        }
    }

    public int count (string prefix) {
        var n = 0;
        foreach (var l in lines)
            if (l.has_prefix (prefix))
                n++;
        return n;
    }

    public bool wait_for (string prefix, int n = 1, double seconds = 5) {
        return wait_until (() => count (prefix) >= n, seconds);
    }

    /* → its exit status, or -1 if it's still running after `seconds` */
    public int finish (double seconds = 5) {
        var done = false;
        proc.wait_async.begin (null, () => done = true);
        if (!wait_until (() => done, seconds))
            return -1;
        return proc.get_if_exited () ? proc.get_exit_status () : 128 + proc.get_term_sig ();
    }
}

string scratch;   // the programs' own home, XDG folders and stand-ins

void write_program (string dir, string name, string body) throws Error {
    var path = Path.build_filename (dir, name);
    FileUtils.set_contents (path, "#!/bin/sh\n" + body);
    FileUtils.chmod (path, 0755);
}

/* Stand-ins first on the programs' PATH: wpctl says 55%, hyprctl that the screen in use is
 * TEST-1, and everything the bar's watchers and the drawers run answers nothing, so no
 * check reads or changes the real system. A follower (pactl subscribe) stays, as the real
 * one does: a reload must leave no zombie of it. */
string make_stand_ins () throws Error {
    var dir = Path.build_filename (scratch, "bin");
    DirUtils.create_with_parents (dir, 0755);
    write_program (dir, "wpctl", "echo 'Volume: 0.55'\n");
    write_program (dir, "hyprctl", "case \"$*\" in\n  '-j activeworkspace') echo '{\"monitor\": \"TEST-1\"}' ;;\n"
                   + "  -j*) echo '[]' ;;\nesac\n");
    write_program (dir, "pactl", "case \"$*\" in\n  *subscribe*) exec sleep 60 ;;\n  *) echo '[]' ;;\nesac\n");
    foreach (var quiet in new string[] {"nmcli", "bluetoothctl", "playerctl", "checkupdates", "curl",
                                         "brightnessctl", "ddcutil", "powerprofilesctl", "systemctl", "journalctl",
                                         "hyprsunset", "hypridle", "notify-send", "setsid", "nvidia-smi",
                                         "upower", "busctl", "cliphist", "wl-copy", "grim", "qalc"})
        write_program (dir, quiet, "exit 1\n");
    return dir;
}

string[] env_for_programs (string stand_ins) {
    var env = Environ.get ();
    var runtime = Path.build_filename (scratch, "run");
    DirUtils.create_with_parents (runtime, 0700);
    // its own runtime folder (the bar's pid file is the session's), so Wayland's socket by its path
    var wayland = Environment.get_variable ("WAYLAND_DISPLAY") ?? "wayland-0";
    if (!Path.is_absolute (wayland))
        wayland = Path.build_filename (Environment.get_user_runtime_dir (), wayland);
    env = Environ.set_variable (env, "WAYLAND_DISPLAY", wayland);
    env = Environ.set_variable (env, "XDG_RUNTIME_DIR", runtime);
    foreach (var pair in new string[] {"HOME=home", "XDG_CONFIG_HOME=config", "XDG_STATE_HOME=state",
                                       "XDG_CACHE_HOME=cache", "XDG_DATA_HOME=data"}) {
        var kv = pair.split ("=");
        var path = Path.build_filename (scratch, kv[1]);
        DirUtils.create_with_parents (path, 0755);
        env = Environ.set_variable (env, kv[0], path);
    }
    env = Environ.set_variable (env, "PATH", stand_ins + ":" + (Environment.get_variable ("PATH") ?? ""));
    env = Environ.set_variable (env, "RICE_TEST_WINDOWS", "1");
    env = Environ.set_variable (env, "RICE_TEST_EVENTS", "1");
    env = Environ.set_variable (env, "HYPPUCCIN_ROOT", tree);
    return env;
}

/* The Hyprland workspaces of a program's windows, or their titles (the real hyprctl: this
 * process's PATH). */
string[] windows_of (string pid, bool titles = false) {
    string[] out_names = {};
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (Common.cmd_out ({"hyprctl", "-j", "clients"}));
    } catch (Error e) {
        return out_names;
    }
    foreach (var node in parser.get_root ().get_array ().get_elements ()) {
        var o = node.get_object ();
        if (o.get_int_member ("pid").to_string () == pid)
            out_names += titles ? o.get_string_member ("title")
                                : o.get_object_member ("workspace").get_string_member ("name");
    }
    return out_names;
}

/* How many windows of `pid` are bars: they have no title of their own, as the volume pop-up
 * hasn't, so ask once that's gone. */
int bars_of (string pid) {
    var n = 0;
    foreach (var t in windows_of (pid, true))
        if (t != "apps" && t != "audiopanel" && !t.has_suffix (" outside"))
            n++;
    return n;
}

/* Ask until done () says so, or 5 s pass, with a pause between: each look asks Hyprland. */
bool comes (owned SourceFunc done) {
    for (var i = 0; i < 50; i++) {
        if (done ())
            return true;
        idle_for (0.1);
    }
    return done ();
}

bool all_hidden (string[] names) {
    foreach (var n in names)
        if (!n.has_prefix ("special:rice-tests"))
            return false;
    return names.length > 0;
}

/* The children of `pid` that have ended and that nothing waited for. */
int zombies_of (string pid) {
    var n = 0;
    try {
        var dir = Dir.open ("/proc");
        string? name;
        while ((name = dir.read_name ()) != null) {
            string stat;
            try {
                FileUtils.get_contents ("/proc/%s/stat".printf (name), out stat);
            } catch (FileError e) {
                continue;
            }
            var at = stat.last_index_of (") ");
            if (at < 0)
                continue;
            var rest = stat.substring (at + 2).split (" ");
            if (rest.length > 1 && rest[1] == pid && rest[0] == "Z")
                n++;
        }
    } catch (FileError e) {
    }
    return n;
}

int run_desktop (string[] args, string[] env, out string err) {
    err = "";
    try {
        string[] argv = {Path.build_filename (tree, "bin/desktop")};
        foreach (var a in args)
            argv += a;
        var p = new Program (argv, env);
        var status = p.finish (5);
        idle_for (0.05);   // its last lines
        err = p.err;
        return status;
    } catch (Error e) {
        err = e.message;
        return -2;
    }
}

void remove_tree (string path) {
    var dir = File.new_for_path (path);
    try {
        var kids = dir.enumerate_children ("standard::name,standard::type", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        FileInfo? info;
        while ((info = kids.next_file ()) != null) {
            var child = Path.build_filename (path, info.get_name ());
            if (info.get_file_type () == FileType.DIRECTORY)
                remove_tree (child);
            else
                FileUtils.unlink (child);
        }
    } catch (Error e) {
    }
    DirUtils.remove (path);
}

// ── Screenshots: what there is to pick, picking, and the file ──

const string TWO_SCREENS = """[{"id": 0, "activeWorkspace": {"id": 1}, "specialWorkspace": {"id": 0}},
                              {"id": 1, "activeWorkspace": {"id": 4}, "specialWorkspace": {"id": -98}}]""";

string a_window (int at, int workspace, string more) {
    return """{"at": [%d, 10], "size": [100, 80], "workspace": {"id": %d}, %s}""".printf (at, workspace, more);
}

string places (Screenshot.Box[] boxes) {
    string[] xs = {};
    foreach (var b in boxes)
        xs += b.x.to_string ();
    return string.joinv (" ", xs);
}

void windows_to_pick () {
    string[] all = {
        a_window (1, 1, "\"focusHistoryID\": 5, \"floating\": false, \"mapped\": true, \"hidden\": false, \"fullscreen\": 0"),
        a_window (2, 1, "\"focusHistoryID\": 2, \"floating\": false, \"mapped\": true, \"hidden\": false, \"fullscreen\": 0"),
        a_window (3, 1, "\"focusHistoryID\": 6, \"floating\": true, \"mapped\": true, \"hidden\": false, \"fullscreen\": 0"),
        a_window (4, 4, "\"focusHistoryID\": 7, \"floating\": false, \"mapped\": true, \"hidden\": false, \"fullscreen\": 2"),
        a_window (5, -98, "\"focusHistoryID\": 8, \"floating\": false, \"mapped\": true, \"hidden\": false, \"fullscreen\": 0"),
        a_window (6, 2, "\"focusHistoryID\": 0, \"floating\": true, \"mapped\": true, \"hidden\": false, \"fullscreen\": 0"),
        a_window (7, 1, "\"focusHistoryID\": 1, \"floating\": true, \"mapped\": true, \"hidden\": true, \"fullscreen\": 0"),
        a_window (8, 1, "\"focusHistoryID\": 3, \"floating\": true, \"mapped\": false, \"hidden\": false, \"fullscreen\": 0")};
    var got = places (Screenshot.windows ("[" + string.joinv (", ", all) + "]", TWO_SCREENS));
    check ("a window to take: the ones on the screens, the topmost first (scratchpad, fullscreen, floating, last used)",
           got == "5 4 3 2 1", got);
    got = places (Screenshot.windows ("not JSON", TWO_SCREENS)) + places (Screenshot.windows ("[{}, 3, {\"at\": 1}]", "{}"));
    check ("…and none from an answer that makes no sense", got == "", got);
    var b = Screenshot.Box.between (50, 40, 10, 20);
    check ("a region dragged up and to the left is the same region", b.text () == "10,20 40x20", b.text ());
    b = Screenshot.Box (-20, 10, 100, 50).inside (Screenshot.Box (0, 0, 60, 30));
    check ("what's off the screens is left out", b.text () == "0,10 60x20", b.text ());
}

/* What a picker says, driven as its layers drive it. */
class Said : Object {
    public string text = "";

    public Said (Screenshot.Picker p) {
        p.picked.connect (picked);
        p.ended.connect (ended);
    }

    void picked (Screenshot.Box box) {
        text += "[%s]".printf (box.text ());
    }

    void ended () {
        text += "[nothing]";
    }
}

void picking (Gtk.Application app) {
    var p = new Screenshot.Picker (app, null);
    var said = new Said (p);
    p.open ();
    p.press (30, 30);
    p.release (30, 30);
    idle_for (0.3);
    check ("region: a click with no drag takes nothing, and waits for a drag", said.text == "", said.text);
    p.press (40, 50);
    p.drag (20, 20);
    check ("region: the mark follows the drag", p.chosen != null && p.chosen.text () == "20,20 20x30");
    p.enter ();
    p.release (10, 10);
    p.release (90, 90);
    check ("region: its mark goes before the picture is taken", p.chosen == null && said.text == "", said.text);
    wait_until (() => said.text != "", 3);
    idle_for (0.2);
    check ("region: what was dragged over is picked, once", said.text == "[10,10 30x40]", said.text);

    Screenshot.Box[] two = {Screenshot.Box (10, 10, 50, 50), Screenshot.Box (0, 0, 200, 100)};
    p = new Screenshot.Picker (app, two);
    said = new Said (p);
    p.open ();
    check ("window: the topmost has the mark first, for Enter", p.chosen != null && p.chosen.text () == two[0].text ());
    p.hover (150, 90);
    check ("window: the mark follows the pointer", p.chosen != null && p.chosen.text () == two[1].text ());
    p.hover (20, 20);
    check ("window: where two overlap, it's the one on top", p.chosen != null && p.chosen.text () == two[0].text ());
    p.hover (400, 400);
    p.press (400, 400);
    p.release (400, 400);
    idle_for (0.3);
    check ("window: a click beside them all takes nothing", p.chosen == null && said.text == "", said.text);
    p.press (150, 90);
    p.release (150, 90);
    wait_until (() => said.text != "", 3);
    check ("window: the one clicked is picked", said.text == "[0,0 200x100]", said.text);

    p = new Screenshot.Picker (app, two);
    said = new Said (p);
    p.open ();
    p.cancel ();
    p.enter ();
    p.cancel ();
    idle_for (0.3);
    check ("Esc ends it with nothing, once", said.text == "[nothing]", said.text);
}

/* save () with stand-ins for grim and wl-copy, in a home of its own. */
void saving () throws Error {
    var top = DirUtils.make_tmp ("desktop-test-shot-XXXXXX");
    var bins = Path.build_filename (top, "bin"), noted = Path.build_filename (top, "calls");
    DirUtils.create_with_parents (bins, 0755);
    var was_path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", bins + ":" + was_path, true);
    write_program (bins, "grim", "echo \"$1 $2\" >> '%s'\nprintf picture > \"$3\"\n".printf (noted));
    write_program (bins, "wl-copy", "cat >> '%s'\n".printf (noted));
    var dir = Path.build_filename (top, "Pictures/Screenshots");
    var when = new DateTime.local (2026, 12, 27, 13, 5, 1);
    var one = Screenshot.claim (dir, when), two = Screenshot.claim (dir, when);
    check ("a screenshot is named after its moment, in a folder made for it", one == dir + "/2026-12-27-130501.png", one);
    check ("…and two in the same second are two files", two == dir + "/2026-12-27-130501-2.png", two);
    check ("they go to Screenshots in your Pictures folder", Screenshot.folder ().has_suffix ("/Screenshots"), Screenshot.folder ());

    bool copied;
    var path = Screenshot.save ({"-g", "1,2 3x4"}, out copied, dir);
    check ("what's picked is saved as a PNG and copied", copied && path.has_suffix (".png") && Common.read (path) == "picture"
           && Common.read (noted) == "-g 1,2 3x4\npicture", Common.read (noted));
    write_program (bins, "wl-copy", "exit 1\n");
    path = Screenshot.save ({"-o", "TEST-1"}, out copied, dir);
    check ("one that can't be copied is still saved, and it says so", !copied && Common.read (path) == "picture");
    write_program (bins, "grim", "printf half > \"$3\"\necho 'no space left' >&2\nexit 1\n");
    var before = files_in (dir);
    var why = "";
    try {
        Screenshot.save ({"-o", "TEST-1"}, out copied, dir);
    } catch (Error e) {
        why = e.message;
    }
    check ("one that fails leaves no half picture, and says why", why == "no space left" && files_in (dir) == before, why);
    why = "";
    try {
        Screenshot.claim (Path.build_filename (one, "in-a-file"), when);
    } catch (FileError e) {
        why = e.message;
    }
    check ("a folder that can't be made is said, by its name", why.has_prefix ("Couldn't make ") && "in-a-file" in why, why);
    Environment.set_variable ("PATH", was_path, true);
    remove_tree (top);
}

int files_in (string dir) throws Error {
    var n = 0;
    var d = Dir.open (dir);
    while (d.read_name () != null)
        n++;
    return n;
}

void programs () throws Error {
    scratch = DirUtils.make_tmp ("desktop-test-XXXXXX");
    var env = env_for_programs (make_stand_ins ());
    var hyprland = Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null;
    shell_options (env);
    var shell = new Program ({Path.build_filename (tree, "bin/desktop-shell")}, env);
    var pid = shell.proc.get_identifier ();
    check ("desktop-shell starts, takes org.hyppuccin.Desktop and builds the bar", shell.wait_for ("READY", 1, 15),
           shell.err);
    var pidfile = Path.build_filename (scratch, "run/rice-bar/bar.pid");
    var noted = Common.read (pidfile) ?? "";
    check ("the bar's pid file is in its own session's runtime folder", noted.strip () == pid, noted);
    string err;

    var status = run_desktop ({"show", "volume"}, env, out err);
    check ("desktop show volume reaches the running desktop, which shows the pop-up",
           status == 0 && shell.wait_for ("SHOWN volume 55 on"), @"$status $err");
    check ("the pop-up draws its first frame", shell.wait_for ("PAINTED"));

    status = run_desktop ({"show", "apps"}, env, out err);
    check ("desktop show apps opens the app drawer in the running desktop",
           status == 0 && shell.wait_for ("ASKED show apps") && (!hyprland || comes (() => "apps" in windows_of (pid, true))),
           @"$status $err");
    status = run_desktop ({"show", "audio"}, env, out err);
    check ("desktop show audio opens the audio drawer in the running desktop",
           status == 0 && shell.wait_for ("ASKED show audio")
           && (!hyprland || comes (() => "audiopanel" in windows_of (pid, true))), @"$status $err");
    if (hyprland) {
        var where = windows_of (pid);
        check ("its windows (the bar, the pop-up, a menu, a drawer) are on the tests' hidden workspace, never on the screen",
               all_hidden (where), string.joinv (",", where));
    }
    if (!hyprland)
        print ("# not in Hyprland: whether the menu, the drawer and the bar show and go wasn't looked at\n");
    status = run_desktop ({"screenshot", "region"}, env, out err);
    check ("desktop screenshot region opens the picker in the running desktop",
           status == 0 && shell.wait_for ("PICKING"), @"$status $err");
    status = run_desktop ({"screenshot", "screen"}, env, out err);
    check ("…and asked for another, that one goes", status == 0 && shell.wait_for ("PICKED nothing"), @"$status $err");
    status = run_desktop ({"screenshot", "draw"}, env, out err);
    check ("desktop screenshot of something it doesn't take: exit 2", status == 2 && "unknown option" in err, @"$status $err");
    status = run_desktop ({"hide", "drawer"}, env, out err);
    check ("desktop hide drawer closes the open drawer", status == 0 && shell.wait_for ("ASKED hide drawer")
           && (!hyprland || comes (() => !("audiopanel" in windows_of (pid, true)))), @"$status $err");
    shell.wait_for ("HIDDEN");   // the pop-up
    var bars = hyprland ? bars_of (pid) : 0;
    status = run_desktop ({"hide", "bar"}, env, out err);
    check ("desktop hide bar hides every bar", status == 0 && shell.wait_for ("ASKED hide bar")
           && (!hyprland || (bars > 0 && comes (() => bars_of (pid) == 0))), @"$status $err, $bars before");
    status = run_desktop ({"show", "bar"}, env, out err);
    check ("desktop show bar brings them back", status == 0 && shell.wait_for ("ASKED show bar")
           && (!hyprland || comes (() => bars_of (pid) == bars)), @"$status $err, $bars before");

    var conn = Bus.get_sync (BusType.SESSION);
    var refused = "";
    try {
        conn.call_sync (Names.BUS, Names.OBJECT, Names.BUS, "Show", new Variant ("(s)", "speakers"), null,
                        DBusCallFlags.NONE, 2000);
    } catch (Error e) {
        DBusError.strip_remote_error (e);
        refused = e.message;
    }
    check ("the desktop refuses to show what it doesn't have", refused == "Nothing called speakers to show.",
           refused);
    status = run_desktop ({"show", "nothing"}, env, out err);
    check ("desktop show NAME it doesn't know: says so, exit 2", status == 2 && "unknown option show nothing" in err,
           @"$status $err");
    var help = new Program ({Path.build_filename (tree, "bin/desktop"), "--help"}, env);
    status = help.finish (5);
    check ("desktop --help answers", status == 0 && help.wait_for ("  desktop show volume") && help.err == "",
           @"$status $(help.lines.length) lines");

    var second = new Program ({Path.build_filename (tree, "bin/desktop-shell")}, env);
    status = second.finish (10);
    idle_for (0.05);
    var said = second.err;
    check ("a second desktop-shell stops at once, and says so (one at a time)",
           status == 1 && "it's running already" in said, @"$status $said");

    status = run_desktop ({"reload"}, env, out err);
    said = shell.err;
    check ("desktop reload starts the running one again, from what's on disk",
           status == 0 && shell.wait_for ("READY", 2, 15), @"$status $err $said");
    status = run_desktop ({"show", "volume"}, env, out err);
    check ("after a reload, the volume keys still reach it", status == 0 && shell.wait_for ("SHOWN volume", 2));
    idle_for (6);   // the old program's followers end, and the new one reaps them within 5 s
    var left = zombies_of (pid);
    check ("desktop-shell waits for the children its old program left, so a reload leaves no zombies", left == 0,
           @"$left zombies");

    shell.proc.send_signal (Posix.Signal.TERM);
    check ("desktop-shell ends on SIGTERM", shell.finish (10) == 0, shell.err);
    check ("…and its bar's pid file goes with it", !FileUtils.test (pidfile, FileTest.EXISTS));
    status = run_desktop ({"show", "volume"}, env, out err);
    check ("desktop show volume with nothing running: says it isn't, exit 1",
           status == 1 && "it isn't running, so nothing showed" in err, @"$status $err");
    remove_tree (scratch);
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: desktop-test TREE\n");
        return 2;
    }
    tree = args[1];
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    Environment.set_prgname ("rice-test");
    var app = new Gtk.Application (null, ApplicationFlags.DEFAULT_FLAGS);
    app.activate.connect (() => {
        app.hold ();
        Kit.load_style ();
        levels ();
        rows ();
        reads (app);
        on_a_screen (app);
        layer (app);
        windows_to_pick ();
        picking (app);
        try {
            saving ();
        } catch (Error e) {
            check ("a screenshot is saved", false, e.message);
        }
        try {
            programs ();
        } catch (Error e) {
            check ("the programs run", false, e.message);
        }
        app.release ();
    });
    app.run (null);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
