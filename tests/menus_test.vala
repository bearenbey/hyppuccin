/* The menus' checks (menu.vala, menus.vala), for ./test: the menus, and their part of
 * ./test quick (App drawer list, App drawer tools, Design rules). Each check is a line,
 * "PASS name" or "FAIL name<TAB>detail".
 *
 *   menus-test TREE    TREE: the scratch copy, built there (make test), with its
 *                      drawn kit.css and theme.ini
 *
 * Every window is the tests' kind (RICE_TEST_WINDOWS: class rice-test, which Hyprland
 * keeps on a hidden workspace). The menus read a home, app folders, a cache and a
 * rice.toml of the test's own, and every command a pick would run is a stand-in first
 * on PATH that only notes its words (setsid, which starts them all, among them): nothing
 * starts, copies, focuses, locks or logs out, and your clipboard history is never read. */

string tree;
string base_dir;
string own_root;      // the menus' project folder: rice.toml, apps.txt, emoji.txt of the test's own
string calls_file;    // what the stand-ins were asked, word by word
string? real_hyprctl = null;
int failed = 0;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
        failed++;
    }
    stdout.flush ();   // each line as it's known, should a later one crash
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

void put (string path, string text) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        check ("the test writes its own files", false, e.message);
    }
}

string read_text (string path) {
    string text;
    try {
        FileUtils.get_contents (path, out text);
    } catch (FileError e) {
        return "";
    }
    return text;
}

string joined (string[] words, string sep = ", ") {
    return string.joinv (sep, words);
}

string[] sorted_copy (string[] words) {
    string[] s = words;
    qsort_with_data<string> (s, sizeof (string), (a, b) => strcmp (a, b));
    return s;
}

// ── Stand-ins: each notes its words (unit separator between, record separator after) ──

const string NOTE = "{ printf '%s\\037' \"$(basename \"$0\")\" \"$@\"; printf '\\036'; } >> \"$RICE_TEST_CALLS\"\n";

const string CLIENTS = """[
 {"title": "notes", "class": "kitty", "workspace": {"name": "2"}, "focusHistoryID": 1, "address": "0xb"},
 {"title": "shell", "class": "kitty", "workspace": {"name": "1"}, "focusHistoryID": 0, "address": "0xa"},
 {"title": "hidden test", "class": "rice-test", "workspace": {"name": "special:rice-tests"}, "focusHistoryID": 2, "address": "0xc"},
 {"title": "", "class": "mpv", "workspace": {"name": "3"}, "focusHistoryID": 3, "address": "0xd"}]""";

void stand_in (string dir, string name, string body) {
    var path = Path.build_filename (dir, name);
    put (path, "#!/bin/sh\n" + body);
    FileUtils.chmod (path, 0755);
}

void make_stand_ins (string dir) {
    // setsid starts whatever a pick runs (Common.spawn, the app drawer): it only notes it
    foreach (var name in new string[] {"setsid", "wl-copy", "systemctl", "loginctl", "hyprlock", "hyprshutdown",
                                       "gtk-launch", "gio", "kitty", "setwall", "notify-send", "xdg-open"})
        stand_in (dir, name, NOTE);
    stand_in (dir, "hyprctl", "case \"$*\" in\n" +
              "  '-j clients') cat \"$(dirname \"$0\")/clients.json\" ;;\n" +
              "  '-j activeworkspace') echo '{\"monitor\": \"TEST-1\"}' ;;\n" +
              "  *) " + NOTE + " ;;\nesac\n");
    put (dir + "/clients.json", CLIENTS);
    stand_in (dir, "uptime", "echo 'up 2 hours'\n");
    stand_in (dir, "qalc", NOTE + "case \"$*\" in *'+ 1') echo 37 ;; *) echo 36 ;; esac\n");
    // never your clipboard history: three lines of its own
    stand_in (dir, "cliphist", "if [ \"$1\" = list ]; then printf '3\\tthird\\n2\\tsecond\\n1\\tfirst\\n'; else " +
              NOTE.strip () + "; cat >/dev/null; fi\n");
}

/* One call a stand-in noted: its words, its name first. */
class Call {
    public string[] w;

    public Call (string[] words) {
        w = words;
    }
}

/* What the stand-ins were asked since clear_calls (). */
GenericArray<Call> calls () {
    var out_calls = new GenericArray<Call> ();
    foreach (var record in read_text (calls_file).split ("\x1e")) {
        if (record == "")
            continue;
        var words = record.split ("\x1f");
        out_calls.add (new Call (words[0:words.length - 1]));   // the last one is empty: after the last separator
    }
    return out_calls;
}

void clear_calls () {
    put (calls_file, "");
}

/* What a pick would have started (setsid's words): with -f, as the app drawer runs it,
 * or without, as Common.spawn () was given it. */
GenericArray<Call> ran (bool with_f = false) {
    var out_ran = new GenericArray<Call> ();
    var noted = calls ();
    foreach (var c in noted.data) {
        if (c.w[0] != "setsid")
            continue;
        var from = !with_f && c.w.length > 1 && c.w[1] == "-f" ? 2 : 1;
        out_ran.add (new Call (c.w[from:c.w.length]));
    }
    return out_ran;
}

string said (GenericArray<Call> list) {
    string[] parts = {};
    foreach (var c in list.data)
        parts += "[" + joined (c.w, " | ") + "]";
    return joined (parts, " ");
}

bool same (string[] a, string[] b) {
    if (a.length != b.length)
        return false;
    for (var i = 0; i < a.length; i++)
        if (a[i] != b[i])
            return false;
    return true;
}

// ── Matching (no window) ──

double? score (string q, string title, string words = "") {
    double s;
    int[] marks;
    return Menu.match (q, new Menu.Item (title, "", null, "", "", words), out s, out marks) ? (double?) s : null;
}

bool truthy (double? s) {
    return s != null && (double) s != 0;
}

void matching () {
    check ("search: every word must turn up", truthy (score ("fire fox", "Firefox")) && !truthy (score ("fire cat", "Firefox")));
    check ("search: letters may lie apart in a title", score ("lbw", "LibreWolf") != null);
    var fish = score ("fi", "Fish"), wifi = score ("fi", "Wifi"), island = score ("fi", "Fabric island");
    check ("search: a run that starts a word beats letters apart",
           fish != null && wifi != null && island != null && (double) fish > (double) wifi && (double) wifi > (double) island);
    check ("search: keywords count only as typed, letters apart don't",
           truthy (score ("browse", "LibreWolf", "web browser")) && !truthy (score ("bwsr", "LibreWolf", "web browser")));
    var exact = score ("fire", "fire"), longer = score ("fire", "fire engine");
    check ("search: a tie goes to the shorter title (as in fzf)",
           exact != null && longer != null && (double) exact > (double) longer);
    double s;
    int[] marks;
    var m = Menu.match ("fox", new Menu.Item ("Firefox"), out s, out marks);
    string[] said_marks = {};
    foreach (var p in marks)
        said_marks += p.to_string ();
    check ("search: the letters found are the ones marked (bold accent)", m && joined (said_marks) == "4, 5, 6",
           joined (said_marks));
    check ("search: marks are escaped markup", "&lt;" in Menu.marked ("<b>", {}));
}

/* A program the menus run quietly (ffmpeg for the wallpaper previews) that isn't there, or
 * runs past its time, is said in plain words (desktop/common.vala's). */
void quiet_runs () {
    string missing = "it ran", late = "it finished";
    try {
        Menus.run_quiet ({"no-such-menus-program"}, 5);
    } catch (Error e) {
        missing = e.message;
    }
    try {
        Menus.run_quiet ({"sleep", "5"}, 1);
    } catch (Error e) {
        late = e.message;
    }
    check ("menus: a program that isn't there, or past its time, says so in plain words, and what to do",
           missing == "no-such-menus-program isn't installed. Install it, then try again."
           && late == "sleep didn't answer in 1 second. Try again.", missing + " / " + late);
}

// ── What ./test quick's Design rules read in menu.vala ──

void design_rules () {
    var menu = read_text (Path.build_filename (tree, "desktop/menu.vala"));
    string[] letters = {};
    try {
        MatchInfo found;
        new Regex ("Gdk\\.Key\\.([A-Za-z0-9])\\b").match (menu, 0, out found);
        while (found.matches ()) {
            if (!(found.fetch (1) in letters))
                letters += found.fetch (1);
            found.next ();
        }
    } catch (RegexError e) {
        letters += e.message;
    }
    check ("the menus have no letter keys of their own (Stock keys only)", menu != "" && letters.length == 0,
           menu == "" ? "no desktop/menu.vala" : joined (letters));
    check ("the menus' search icon is the magnify glyph, not an image (Icons)",
           "label (Kit.glyph (0xF0349), \"sicon\")" in menu && !("system-search" in menu));
    string[] names = {"logout"};   // the power menu, on its question
    var menus = read_text (Path.build_filename (tree, "desktop/menus.vala"));
    try {
        MatchInfo found;
        new Regex ("case \"(\\w+)\": return new \\w+ \\(\\);").match (menus, 0, out found);
        while (found.matches ()) {
            names += found.fetch (1);
            found.next ();
        }
    } catch (RegexError e) {
        names += e.message;
    }
    string[] known = Names.MENUS;
    check ("the desktop knows every menu there is, and no other",
           joined (sorted_copy (names)) == joined (sorted_copy (known)), @"$(joined (names)) / $(joined (known))");
}

// ── ./test quick's App drawer tools: the tools are in the app drawer, their scripts run ──

int run_script (string mini, string bins, string home, string drawer_calls, string cmd, out string err,
                out string[] noted) {
    FileUtils.remove (drawer_calls);
    var words = cmd.split (" ");
    string[] argv = {"bash", Path.build_filename (mini, "hypr/scripts", words[0])};
    foreach (var w in words[1:words.length])
        argv += w;
    string[] env = {"PATH=%s:/usr/bin".printf (bins), "HOME=" + home};
    int status = -1;
    string out_text;
    err = "";
    try {
        Process.spawn_sync (null, argv, env, SpawnFlags.SEARCH_PATH_FROM_ENVP, null,
                            out out_text, out err, out status);
    } catch (SpawnError e) {
        err = e.message;
    }
    string[] lines = {};
    foreach (var l in read_text (drawer_calls).strip ().split ("\n"))
        if (l != "")
            lines += l;
    noted = lines;
    return Process.if_exited (status) ? Process.exit_status (status) : -1;
}

void drawer_tools () {
    var install = read_text (Path.build_filename (tree, "install.sh")).replace ("\\\n", " ");
    try {   // $(exec_path "PATH") is PATH, in quotes where it needs them
        install = new Regex ("\\$\\(exec_path \"([^\"]*)\"\\)").replace (install, -1, 0, "\\1");
    } catch (RegexError e) {
        check ("install.sh's app drawer entries read", false, e.message);
    }
    var named = new HashTable<string, string> (str_hash, str_equal);
    string[] named_order = {};
    foreach (var line in install.split ("\n")) {
        if (!line.has_prefix ("desktop_entry hyppuccin-"))
            continue;
        string[] e;
        try {
            Shell.parse_argv (line, out e);
        } catch (ShellError err) {
            check ("install.sh's app drawer entries read", false, err.message);
            return;
        }
        if (e.length < 5 || "NoDisplay=true" in e)   // kept out of the app drawer (the viewer)
            continue;
        named[e[2]] = e[4].replace ("$tools/", "");   // name → its script and what it's given
        named_order += e[2];
    }
    string[] tools = {};
    foreach (var s in Shortcuts.DESKTOP ())
        if (s.desc.has_prefix ("Tools|") && s.name != "wallpaper" && s.name != "vpn_check")
            tools += s.desc.split ("|")[1];
    check ("every tool without a key is in the app drawer, by the same name",
           named_order.length > 0 && joined (sorted_copy (named_order)) == joined (sorted_copy (tools)),
           @"drawer: $(joined (sorted_copy (named_order))); Settings: $(joined (sorted_copy (tools)))");
    string[] missing = {};
    foreach (var cmd in named.get_values ()) {
        var script = cmd.split (" ")[0];
        var path = Path.build_filename (tree, "hypr/scripts", script);
        if (script == "kitty") {   // a program in the terminal: kitty … -e $ROOT/bin/NAME
            var at = cmd.index_of (" -e $ROOT/");
            var words = cmd.substring (at >= 0 ? at + 10 : 0).split (" ");
            script = at >= 0 ? words[0] : cmd.dup ();
            path = Path.build_filename (tree, script);
        }
        if (!FileUtils.test (path, FileTest.IS_EXECUTABLE) && !(script in missing))
            missing += script;
    }
    check ("…and its script is there to run", missing.length == 0, joined (missing));
    string[] long_names = {};
    foreach (var n in named_order)
        if (n.char_count () > 18)
            long_names += n;
    check ("…with a name the drawer shows whole (18 characters)", long_names.length == 0, joined (long_names));

    // the scripts, in a copy of their own with stand-ins for hyprshot, satty and the desktop
    var bins = base_dir + "/drawer/bin", drawer_calls = base_dir + "/drawer/calls";
    var home = base_dir + "/drawer/home", mini = base_dir + "/drawer/tree";
    var log = "echo \"$(basename \"$0\") $*\" >> %s\n".printf (drawer_calls);
    stand_in (bins, "hyprshot", log);
    stand_in (bins, "satty", log + "cat >/dev/null\n");
    stand_in (mini + "/bin", "desktop", log);   // pick.sh's: never the real one, never your screen
    DirUtils.create_with_parents (home, 0755);
    try {
        var dir = Dir.open (Path.build_filename (tree, "hypr/scripts"));
        string? name;
        while ((name = dir.read_name ()) != null) {
            if (!name.has_suffix (".sh"))
                continue;
            var text = read_text (Path.build_filename (tree, "hypr/scripts", name));
            put (Path.build_filename (mini, "hypr/scripts", name), text);
            FileUtils.chmod (Path.build_filename (mini, "hypr/scripts", name), 0755);
        }
    } catch (FileError e) {
        check ("the scripts are copied", false, e.message);
        return;
    }
    var shots = "-o %s/Pictures/Screenshots ".printf (home);
    string[,] cases = {{"screenshot.sh region", "hyprshot " + shots + "-m region", "", "region"},
                       {"screenshot.sh window", "hyprshot " + shots + "-m window", "", "window"},
                       {"screenshot.sh screen", "hyprshot " + shots + "-m active -m output", "", "active -m output"},
                       {"screenshot.sh draw", "hyprshot -m region --raw", "satty --filename -", "satty draws on a region"}};
    for (var i = 0; i < cases.length[0]; i++) {
        string err;
        string[] noted;
        var code = run_script (mini, bins, home, drawer_calls, cases[i, 0], out err, out noted);
        string[] want = {cases[i, 1]};
        if (cases[i, 2] != "")
            want += cases[i, 2];
        check (@"$(cases[i, 0]): $(cases[i, 3])", code == 0 && same (sorted_copy (noted), sorted_copy (want)),
               @"exit $code, ran $(joined (noted))");
    }
    foreach (var menu in new string[] {"clipboard", "emoji", "calculator"}) {
        string err;
        string[] noted;
        var code = run_script (mini, bins, home, drawer_calls, "pick.sh " + menu, out err, out noted);
        check (@"pick.sh $menu: the desktop's $menu menu", code == 0 && noted.length == 1
               && noted[0] == @"desktop show $menu",
               @"exit $code, ran $(joined (noted))");
    }
    foreach (var cmd in new string[] {"screenshot.sh", "pick.sh"}) {
        string err;
        string[] noted;
        var code = run_script (mini, bins, home, drawer_calls, cmd, out err, out noted);
        check (@"$cmd asked for nothing says how to use it, and opens nothing",
               code == 2 && "usage" in err && noted.length == 0, @"exit $code, $err, ran $(joined (noted))");
    }
}

// ── ./test quick's App drawer list: in a process of its own, with app folders of its own ──

/* The app drawer's IDs, as Menus.Apps lists them, for an apps.txt (null: none) and a
 * [launcher] table. */
string drawer_ids (string apps_root, string? text, string launcher) {
    var list = Path.build_filename (apps_root, "desktop/apps.txt");
    FileUtils.remove (list);
    if (text != null)
        put (list, text);
    put (Path.build_filename (apps_root, "rice.toml"), "[launcher]\n" + launcher);
    string[] ids = {};
    var listed = new Menus.Apps ().items ();
    foreach (var item in listed.data)
        ids += Applist.app_id (item.app.get_id ());
    return joined (ids, " ");
}

/* menus-test --app-list DIR: GIO reads the app folders once, at its first look, so
 * these run in a process whose folders are these. */
const int ALL_READ = 7;   // its exit status after its last check; ending early gives 0
int app_list_child (string dir) {
    var apps_root = Path.build_filename (dir, "tree");
    var some = "# a comment\n\nkitty.desktop\nhandler\ngone\n";
    string[] whats = {"an app that isn't in apps.txt stays out, your own entries always show",
                      "without apps.txt it shows every app", "most used first, then A to Z", "your order, then A to Z"};
    string?[] texts = {some, null, null, null};
    string[] launchers = {"sort = \"name\"\n", "sort = \"name\"\n", "",
                          "sort = \"custom\"\norder = [\"okular\", \"gone\", \"vlc.desktop\"]\n"};
    string[] wants = {"kitty mine okular", "kitty mine okular vlc", "vlc mine kitty okular", "okular vlc kitty mine"};
    for (var i = 0; i < whats.length; i++) {
        var got = drawer_ids (apps_root, texts[i], launchers[i]);
        check (@"the app drawer: $(whats[i])", got == wants[i], got);
    }
    return failed > 0 ? 1 : ALL_READ;
}

void app_list () {
    var dir = base_dir + "/apps";
    var system = dir + "/system/applications", yours = dir + "/data/applications";
    string[,] entries = {{"system", "Vlc", ""}, {"system", "Okular", ""}, {"system", "Kitty", ""},
                         {"system", "Handler", "NoDisplay=true\n"}, {"yours", "Mine", ""}, {"yours", "Okular", ""}};
    for (var i = 0; i < entries.length[0]; i++)
        put (@"$(entries[i, 0] == "system" ? system : yours)/$(entries[i, 1].down ()).desktop",
             @"[Desktop Entry]\nType=Application\nName=$(entries[i, 1])\nExec=true\n$(entries[i, 2])");
    put (dir + "/cache/rice/apps-used", "2 mine.desktop\n9 vlc\n");
    put (dir + "/tree/desktop/theme.ini", read_text (Path.build_filename (own_root, "desktop/theme.ini")));
    var env = Environ.get ();
    foreach (var kv in new string[] {"XDG_DATA_HOME=data", "XDG_DATA_DIRS=system", "XDG_CACHE_HOME=cache",
                                     "XDG_STATE_HOME=state", "HOME=home", "XDG_CONFIG_HOME=home/.config",
                                     "HYPPUCCIN_ROOT=tree"}) {
        var pair = kv.split ("=");
        env = Environ.set_variable (env, pair[0], @"$dir/$(pair[1])");
    }
    try {
        stdout.flush ();
        var launcher = new SubprocessLauncher (SubprocessFlags.NONE);   // its lines go straight out
        launcher.set_environ (env);
        var child = launcher.spawnv ({FileUtils.read_link ("/proc/self/exe"), "--app-list", dir});
        child.wait ();
        if (!child.get_if_exited () || child.get_exit_status () != ALL_READ)
            failed++;
    } catch (Error e) {
        check ("the app drawer's list is read in a process of its own", false, e.message);
    }
}

// ── Each menu in a hidden window ──

/* Whether Hyprland took the rule that keeps the tests' windows out of sight
 * (tests/lib.vala's HIDE_RULE); outside Hyprland there's nothing to hide from. */
const string HIDE_RULE = "hl.window_rule({ name = \"rice-tests\", match = { class = \"^rice-test$\" }, float = true, " +
                         "size = \"900 560\", workspace = \"special:rice-tests silent\", no_initial_focus = true, " +
                         "render_unfocused = true, no_anim = true })";

bool hide_test_windows () {
    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") == null)
        return true;
    return real_hyprctl != null && Common.cmd_out ({real_hyprctl, "eval", HIDE_RULE}).strip () == "ok";
}

class Built {
    public Menu.View view;
    public Gtk.Window win;
    public int closed = 0;
}

Built? build (Gtk.Application app, Menu.Source source) {
    var b = new Built ();
    b.win = new Gtk.Window ();
    b.win.application = app;
    b.view = new Menu.View (source, () => b.closed++);
    source.view = b.view;
    b.view.halign = Gtk.Align.START;   // its own size, not the test window's
    b.view.valign = Gtk.Align.START;
    b.win.set_child (b.view);
    b.win.opacity = 0.01;
    try {
        source.fetch ();
    } catch (Error e) {
        check (@"$(source.name): it reads what it lists", false, e.message);
    }
    b.view.load ();
    if (!hide_test_windows ())
        return null;
    b.win.present ();
    return b;
}

string[] titles (Menu.View v) {
    string[] out_titles = {};
    for (uint i = 0; i < v.store.get_n_items (); i++)
        out_titles += ((Menu.Item) v.store.get_item (i)).title;
    return out_titles;
}

string? selected (Menu.View v) {
    var pos = v.sel.get_selected ();
    return pos < v.store.get_n_items () ? ((Menu.Item) v.store.get_item (pos)).title : null;
}

/* Pick the item called title. */
void pick (Menu.View v, string title) {
    var all = titles (v);
    for (var i = 0; i < all.length; i++)
        if (all[i] == title)
            v.pick (i);
}

/* Let go of a click on the item at `at`, as the mouse does. */
void click_on (Menu.View v, int at) {
    var w = v.list.get_first_child ();
    for (var i = 0; i < at && w != null; i++)
        w = w.get_next_sibling ();
    var click = w != null ? controller (w, typeof (Gtk.GestureClick)) as Gtk.GestureClick : null;
    if (click != null)
        click.released (1, 5.0, 5.0);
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

int width (Menu.View v) {
    Graphene.Rect r;
    if (!v.compute_bounds ((Gtk.Widget) v.get_root (), out r))
        return -1;
    return (int) Math.round (r.get_width ());
}

void walk (Gtk.Widget w, GenericArray<Gtk.Widget> into) {
    into.add (w);
    for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
        walk (c, into);
}

Gtk.Widget[] all_under (Gtk.Widget w) {
    var found = new GenericArray<Gtk.Widget> ();
    walk (w, found);
    return found.data;
}

bool theirs (Gtk.Widget w, string[] names) {
    var c = w.get_color ();
    foreach (var name in names) {
        var t = Gdk.RGBA ();
        t.parse (Theme.COLORS[name]);
        if ((c.red - t.red).abs () + (c.green - t.green).abs () + (c.blue - t.blue).abs () < 0.02)
            return true;
    }
    return false;
}

void write_rice (string text) {
    put (Path.build_filename (own_root, "rice.toml"), text);
}

string history () {
    return read_text (Applist.HISTORY ());
}

/* → false when Hyprland would show the windows: then no other opens one */
bool steps (Gtk.Application app) {
    // stand-in apps of the test's own: GLib loads an entry only when its program is there,
    // so they name real ones (never run)
    var folder = base_dir + "/data/applications";
    string[,] apps = {{"Alpha", "true %U", "false"}, {"Beta", "echo --new %f", "false"}, {"Top", "cat", "true"}};
    for (var i = 0; i < apps.length[0]; i++)
        put (@"$folder/rice-test-$(apps[i, 0]).desktop",
             @"[Desktop Entry]\nType=Application\nName=$(apps[i, 0])\nExec=$(apps[i, 1])\nIcon=utilities-terminal\n" +
             @"Keywords=test;\nTerminal=$(apps[i, 2])\n");
    var alpha = new DesktopAppInfo ("rice-test-Alpha.desktop");
    var beta = new DesktopAppInfo ("rice-test-Beta.desktop");
    put (Applist.HISTORY (), "3 rice-test-Top.desktop\n1 rice-test-Beta\n");   // with the ending too, as rofi wrote it
    var walls = Menus.WALLPAPERS ();
    DirUtils.create_with_parents (walls, 0755);
    string[,] pictures = {{"dawn.png", "red"}, {"dusk.png", "blue"}, {"dusk.jpg", "green"}};   // two of one name
    for (var i = 0; i < pictures.length[0]; i++)
        Common.cmd_out ({"ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi", "-i", @"color=$(pictures[i, 1]):s=64x36",
                         "-frames:v", "1", @"$walls/$(pictures[i, 0])"}, 30);
    DirUtils.create_with_parents (Menus.PREVIEWS (), 0755);
    put (Menus.PREVIEWS () + "/gone.png.jpg", "");   // a preview of a wallpaper that's gone
    var plain = "[wallpaper]\npath = \"%s/dusk.png\"\n".printf (walls);
    write_rice (plain);
    put (Menus.EMOJI (), "# The emoji menu's list, a header\n#\n# hot fire, a header too\n" +
         "😀\tSmileys\tface\tgrinning face\tface | grin\n🔥\tTravel\tsky\tfire\tflame | hot\n" +
         "🚒\tTravel\ttransport\tfire engine\tengine | fire | truck\n" +
         "#️⃣\tSymbols\tkeycap\tkeycap: #\tkeycap\n");

    var views = new HashTable<string, Built> (str_hash, str_equal);
    string[] order = {"apps", "power", "windows", "wallpapers", "clipboard", "emoji", "calculator"};
    foreach (var name in order) {
        var source = Menus.SOURCES (name);
        source.mode = name;
        if (name == "power")
            source.opened ();
        var b = build (app, source);
        if (b == null) {
            check ("Hyprland keeps the test windows out of sight", false, "hyprctl eval didn't take the rule");
            return false;
        }
        views[name] = b;
    }
    idle_for (0.8);

    // ── colours: text is the theme's, never GTK's own (white on a light theme) ──
    string[,] colours = {{"windows", "fg", "bright"}, {"emoji", "fg", "bright"}, {"power", "fg", "bright"},
                         {"apps", "subtle", "bright"}};
    for (var i = 0; i < colours.length[0]; i++) {
        var name = colours[i, 0];
        string[] names = {colours[i, 1], colours[i, 2]};
        string[] wrong = {};
        var texts = 0;
        foreach (var w in all_under (views[name].view.list)) {
            if (!(w is Gtk.Label) || !w.visible || !(w.has_css_class ("title") || w.has_css_class ("glyph")))
                continue;
            texts++;
            if (!theirs (w, names))
                wrong += ((Gtk.Label) w).get_label ();
        }
        check (@"$name: its text is the theme's colour ($(names[0]), or bright when selected)", texts > 0 && wrong.length == 0,
               texts == 0 ? "no text" : joined (wrong));
    }

    // ── sizes: each menu's own width (DESIGN.md → Exceptions) and its lines ──
    string[] sized = {"apps", "windows", "wallpapers", "clipboard", "emoji", "calculator"};
    int[] wants = {820, 560, 900, 680, 560, 480};
    for (var i = 0; i < sized.length; i++) {
        var got = width (views[sized[i]].view);
        check (@"$(sized[i]): $(wants[i]) px wide, its own size", got == wants[i], got.to_string ());
    }
    var power = views["power"];
    var pw = width (power.view);
    check ("power menu: as wide as its tiles (100 px, s apart) and its padding",
           pw == 4 * 100 + 3 * Panel.S () + 2 * Panel.L () + 2, pw.to_string ());
    var lv = views["windows"].view;
    var h = lv.scroll.get_min_content_height ();
    var line = 0;   // a row's height, with the gap to the next one
    foreach (var one in all_under (lv.list))
        if (one is Menu.Cell) {
            line = one.get_height () + 2 * Panel.S () + Panel.XXS ();
            break;
        }
    check ("a list keeps one height while you type: its lines' worth (8)",
           h == lv.scroll.get_max_content_height () && line > 0 && h == 8 * line, @"$h for lines of $line");

    // ── the app drawer ──
    var v = views["apps"].view;
    check ("app drawer: most used first, the rest A to Z", joined (titles (v)) == "Top, Beta, Alpha", joined (titles (v)));
    check ("app drawer: the search field says how many", v.count.get_label () == "3", v.count.get_label ());
    v.key (Gdk.Key.Right);
    check ("app drawer: → moves to the next tile", selected (v) == "Beta", selected (v) ?? "nothing");
    v.text.set_text ("alp");
    check ("app drawer: typing searches", joined (titles (v)) == "Alpha" && v.count.get_label () == "1", joined (titles (v)));
    v.text.set_text ("zzz");
    check ("app drawer: no match says so", v.empty_label.visible && v.empty_label.get_label () == "No matches"
           && v.count.get_label () == "0", v.empty_label.get_label ());
    v.text.set_text ("top");
    clear_calls ();
    v.key (Gdk.Key.Return);
    var started = ran (true);
    check ("app drawer: Enter starts the app on its own, in a terminal when it asks for one",
           started.length == 1 && joined (started[0].w, " ") == "-f kitty -e cat", "setsid " + said (started));
    check ("app drawer: a pick closes it", views["apps"].closed > 0);
    var used = Applist.used ();
    check ("app drawer: a start counts in the history (most used first)",
           used.size () == 2 && used["rice-test-Top"] == 4 && used["rice-test-Beta"] == 1, history ());
    var kept_in = Path.get_dirname (Applist.HISTORY ());
    FileUtils.chmod (kept_in, 0500);
    clear_calls ();
    var closes = views["apps"].closed;
    v.pick (0);
    FileUtils.chmod (kept_in, 0755);
    check ("app drawer: a start that can't be counted closes it too (Enter again would start the app twice)",
           ran (true).length == 1 && views["apps"].closed == closes + 1);
    try {
        check ("app drawer: an Exec line's field codes are dropped",
               joined (Menus.command (alpha)) == "true" && joined (Menus.command (beta)) == "echo, --new",
               @"$(joined (Menus.command (alpha))) / $(joined (Menus.command (beta)))");
    } catch (ShellError e) {
        check ("app drawer: an Exec line's field codes are dropped", false, e.message);
    }
    string[] launchers = {"sort = \"name\"\n", "sort = \"custom\"\norder = [\"gone\", \"rice-test-Top\"]\n"};
    string[] orders = {"Alpha, Beta, Top", "Top, Alpha, Beta"};
    string[] whats = {"A to Z", "your order, the rest A to Z"};
    for (var i = 0; i < launchers.length; i++) {
        write_rice (plain + "[launcher]\n" + launchers[i]);
        v.load ();
        check (@"app drawer: $(whats[i]) (Settings → Launcher)", joined (titles (v)) == orders[i], joined (titles (v)));
        var before = history ();
        clear_calls ();
        v.pick (0);
        check ("app drawer: …and a start counts nothing", history () == before && ran ().length == 1, said (ran ()));
    }
    write_rice (plain);
    // an app D-Bus starts, with no Exec line (outside the drawer's folder, so its lists stay)
    var dbus_entry = base_dir + "/dbus-app/org.hyppuccin.RiceTest.desktop";
    put (dbus_entry, "[Desktop Entry]\nType=Application\nName=Rice test\nDBusActivatable=true\n");
    var dbus_app = new DesktopAppInfo.from_filename (dbus_entry);
    var dbus_said = dbus_app == null ? "GLib didn't load it" : "";
    clear_calls ();
    if (dbus_app != null) {
        var dbus_item = new Menu.Item ("Rice test");
        dbus_item.app = dbus_app;
        try {
            v.source.pick (dbus_item, v);
        } catch (Error e) {
            dbus_said = e.message;
        }
    }
    var dbus_ran = ran (true);
    check ("app drawer: an app D-Bus starts, with no Exec line, starts through GIO (gio launch)",
           dbus_said == "" && dbus_ran.length == 1 && joined (dbus_ran[0].w, " ") == "-f gio launch " + dbus_entry,
           dbus_said != "" ? dbus_said : "setsid " + said (dbus_ran));

    // ── the power menu ──
    var pv = power.view;
    check ("power menu: Lock, Log out, Reboot, Shut down (Suspend only when it's on)",
           joined (titles (pv)) == "Lock, Log out, Reboot, Shut down", joined (titles (pv)));
    check ("power menu: says how long it's been up", pv.line_label.visible && pv.line_label.get_label () == "Up 2 hours",
           pv.line_label.get_label ());
    check ("power menu: the first tile is selected", selected (pv) == "Lock");
    pv.key (Gdk.Key.End);
    check ("power menu: End goes to the last tile", selected (pv) == "Shut down", selected (pv) ?? "nothing");
    pv.key (Gdk.Key.Home);
    pv.key (Gdk.Key.Right);
    check ("power menu: → moves along the tiles", selected (pv) == "Log out", selected (pv) ?? "nothing");
    clear_calls ();
    pv.key (Gdk.Key.Return);
    check ("power menu: Log out asks again first, with the action and Cancel (Be considerate)",
           joined (titles (pv)) == "Log out, Cancel" && pv.line_label.get_label () == "Log out?" && calls ().length == 0
           && power.closed == 0, @"$(joined (titles (pv))) / $(pv.line_label.get_label ()) / $(said (calls ()))");
    idle_for (0.3);   // laid out again
    pw = width (pv);
    check ("power menu: the question is as wide as its two tiles", pw == 2 * 100 + Panel.S () + 2 * Panel.L () + 2,
           pw.to_string ());
    pv.key (Gdk.Key.Right);
    pv.key (Gdk.Key.Return);
    check ("power menu: Cancel closes it, and nothing happens", power.closed > 0 && calls ().length == 0, said (calls ()));
    power.closed = 0;
    pv.source.mode = "logout";
    pv.source.opened ();
    pv.load ();
    check ("power menu: Super + M opens straight on the question", joined (titles (pv)) == "Log out, Cancel",
           joined (titles (pv)));
    pv.key (Gdk.Key.Return);
    var r = ran ();
    check ("power menu: yes logs out", r.length > 0 && "hyprshutdown" in joined (r[r.length - 1].w, " ") && power.closed > 0,
           said (r));
    pv.source.mode = "power";
    pv.source.opened ();
    pv.load ();
    clear_calls ();
    pv.key (Gdk.Key.Return);
    r = ran ();
    check ("power menu: Lock locks at once", r.length > 0 && r[r.length - 1].w[0].has_suffix ("hypr/scripts/lock.sh"),
           said (r));
    write_rice ("[power]\nsuspend = true\n");
    pv.load ();
    check ("power menu: Suspend shows when it's on ([power] suspend)", "Suspend" in titles (pv), joined (titles (pv)));
    // what a pick would start only ever reaches the stand-ins, or it isn't picked
    var safe = true;
    foreach (var name in new string[] {"setsid", "systemctl"})
        safe = safe && Environment.find_program_in_path (name) == base_dir + "/bin/" + name;
    check ("power menu: setsid and systemctl are stand-ins here", safe);
    if (safe) {
        power.closed = 0;
        clear_calls ();
        pick (pv, "Suspend");
        r = ran ();
        check ("power menu: Suspend suspends at once (hypridle locks first)",
               asks_systemd (r, "suspend") && power.closed > 0, said (r));
        string[] asks = {"Reboot", "Shut down"}, does = {"reboot", "poweroff"};
        for (var i = 0; i < asks.length; i++) {
            pv.source.opened ();
            pv.load ();
            power.closed = 0;
            clear_calls ();
            pick (pv, asks[i]);
            check (@"power menu: $(asks[i]) asks again first", joined (titles (pv)) == asks[i] + ", Cancel"
                   && pv.line_label.get_label () == asks[i] + "?" && calls ().length == 0 && power.closed == 0,
                   @"$(joined (titles (pv))) / $(said (calls ()))");
            pv.key (Gdk.Key.Return);
            r = ran ();
            check (@"power menu: …and yes does it (systemctl $(does[i]))",
                   asks_systemd (r, does[i]) && power.closed > 0, said (r));
        }
    }
    write_rice (plain);

    // ── the window switcher ──
    v = views["windows"].view;
    check ("windows: the one in use first, then by when each was used; the tests' hidden ones left out",
           joined (titles (v)) == "shell, notes, mpv", joined (titles (v)));
    var row = (Menu.Item) v.store.get_item (0);
    check ("windows: the one in use is marked (States: bright and bold)", row.active && row.right == "1");
    v.key (Gdk.Key.Down);
    clear_calls ();
    v.key (Gdk.Key.Return);
    r = ran ();
    check ("windows: Enter goes to it (Hyprland focus by address)",
           r.length == 1 && same (r[0].w, {"hyprctl", "dispatch", "hl.dsp.focus({ window = \"address:0xb\" })"}), said (r));
    Icon? no_class = new Menus.Windows ().icon ("");
    check ("windows: a window with no class has no icon (never the first app's without a StartupWMClass)",
           no_class == null, no_class != null ? no_class.to_string () : "");

    // an old X11 app's title may not be UTF-8 (Hyprland hands it on as it is)
    var others = new Menus.Windows ();
    put (base_dir + "/bin/clients.json", CLIENTS.replace ("notes", "caf\xe9"));
    try {
        others.fetch ();
    } catch (Error e) {
    }
    put (base_dir + "/bin/clients.json", CLIENTS);
    var listed = others.items ();
    check ("windows: one with a broken title is listed too, and hides none of the others",
           listed.length == 3 && listed[1].title == "caf\uFFFD", @"$(listed.length)");

    // ── the wallpaper picker ──
    v = views["wallpapers"].view;
    string[] previews = {};
    var sizes_ok = true;
    try {
        var dir = Dir.open (Menus.PREVIEWS ());
        string? name;
        while ((name = dir.read_name ()) != null) {
            previews += name;
            Posix.Stat st;
            if (Posix.stat (Path.build_filename (Menus.PREVIEWS (), name), out st) != 0 || st.st_size == 0)
                sizes_ok = false;
        }
    } catch (FileError e) {
    }
    previews = sorted_copy (previews);
    check ("wallpapers: a preview of each picture, dusk.png's and dusk.jpg's apart (a fixed bug)",
           joined (previews) == "dawn.png.jpg, dusk.jpg.jpg, dusk.png.jpg" && sizes_ok, joined (previews));
    check ("wallpapers: a gone wallpaper's preview goes too", !("gone.png.jpg" in previews));
    var pos = v.sel.get_selected ();
    var at = pos < v.store.get_n_items () ? (Menu.Item) v.store.get_item (pos) : null;
    check ("wallpapers: the one in use is selected and marked", at != null && at.data == walls + "/dusk.png" && at.active,
           @"$pos $(selected (v) ?? "nothing")");
    clear_calls ();
    v.key (Gdk.Key.Left);
    v.key (Gdk.Key.Return);
    r = ran ();
    check ("wallpapers: Enter sets it everywhere (setwall)", r.length > 0 && r[r.length - 1].w[0].has_suffix ("setwall.sh")
           && r[r.length - 1].w.length > 1 && r[r.length - 1].w[1] == walls + "/dusk.jpg", said (r));

    v.text.set_text ("zzz");
    check ("wallpapers: a search that finds nothing says that, not that there are no pictures",
           v.empty_label.visible && v.empty_label.get_label () == "No matches", v.empty_label.get_label ());
    v.text.set_text ("");
    var walls_again = new Menus.Wallpapers ();
    new_previews (walls);
    Menus.PREVIEW_WAIT = 1;
    stand_in (base_dir + "/bin", "ffmpeg", "exec sleep 5\n");   // too slow, for the one new picture
    string[] slow_said = {};
    foreach (var alone in new bool[] {false, true}) {
        put (walls + "/slow.png", "a picture");
        if (alone)   // and now for every one
            foreach (var name in new string[] {"dawn.png", "dusk.jpg", "dusk.png"})
                FileUtils.unlink (Path.build_filename (Menus.PREVIEWS (), name + ".jpg"));
        try {
            walls_again.fetch ();
            slow_said += joined (walls_again.files);
        } catch (Error e) {
            slow_said += e.message;
        }
    }
    FileUtils.unlink (walls + "/slow.png");
    FileUtils.unlink (base_dir + "/bin/ffmpeg");
    Menus.PREVIEW_WAIT = 60;
    check ("wallpapers: one picture whose preview takes too long doesn't keep the others away",
           slow_said[0] == "dawn.png, dusk.jpg, dusk.png, slow.png", slow_said[0]);
    check ("wallpapers: …and with no preview at all, the menu says why", "ffmpeg" in slow_said[1], slow_said[1]);

    // ── clipboard, emoji, calculator: what you pick is copied ──
    v = views["clipboard"].view;
    check ("clipboard: what you copied, newest first", joined (titles (v)) == "third, second, first", joined (titles (v)));
    clear_calls ();
    v.key (Gdk.Key.Escape);
    check ("clipboard: Esc closes it and leaves the clipboard alone", views["clipboard"].closed > 0 && calls ().length == 0);
    v.key (Gdk.Key.Down);
    v.key (Gdk.Key.Return);
    r = ran ();
    check ("clipboard: Enter copies it again (cliphist decode)", r.length > 0 && r[r.length - 1].w.length == 5
           && r[r.length - 1].w[4] == "2\tsecond" && "cliphist decode > " in r[r.length - 1].w[2], said (r));
    var picking = r.length > 0 && r[r.length - 1].w.length == 5 ? r[r.length - 1].w[2] : "false";
    string[] copies = {};
    foreach (var decoded in new string[] {"printf 'the entry'", "true", "printf half; exit 1"}) {   // there, gone, failed
        stand_in (base_dir + "/bin", "cliphist", decoded + "\n");
        stand_in (base_dir + "/bin", "wl-copy", "printf 'copied '; cat\n");
        copies += Common.cmd_out ({"sh", "-c", picking, "_", "2\tsecond"}, 10).strip ();
    }
    stand_in (base_dir + "/bin", "wl-copy", "cat > /dev/null\n");   // never the real one: it's your clipboard
    check ("clipboard: an entry that's gone, or can't be read, leaves the clipboard as it is", joined (copies) == "copied the entry, , ",
           joined (copies));
    stand_in (base_dir + "/bin", "cliphist", "printf '9\\tcaf\\351\\n8\\tnext\\n'\n");   // Latin-1, copied from an old app
    var copied = new Menus.Clipboard ();
    try {
        copied.fetch ();
    } catch (Error e) {
    }
    var clips = copied.items ();
    check ("clipboard: one that isn't UTF-8 stays a line of its own", clips.length == 2 && clips[0].title == "caf\uFFFD"
           && clips[1].title == "next" && clips[1].data == "8\tnext", @"$(clips.length)");
    stand_in (base_dir + "/bin", "cliphist", "printf '9\\ta\\034b\\n8\\tnext\\n'\n");   // 0x1C, from an old record file
    try {
        copied.fetch ();
    } catch (Error e) {
    }
    clips = copied.items ();
    check ("clipboard: one with a separator among its control characters is one row", clips.length == 2
           && clips[0].data == "9\ta\x1c" + "b" && clips[1].data == "8\tnext", @"$(clips.length)");
    stand_in (base_dir + "/bin", "cliphist", "printf '9\\ta\\000b\\n8\\tnext\\n'\n");
    try {
        copied.fetch ();
    } catch (Error e) {
    }
    clips = copied.items ();
    check ("clipboard: a NUL in one doesn't hide the ones after it", clips.length == 2 && clips[1].data == "8\tnext",
           @"$(clips.length)");
    string[] histories = {};
    foreach (var answers in new string[] {"echo 'please store something first' >&2; exit 1\n", "echo 'opening db: timeout' >&2; exit 1\n"}) {
        stand_in (base_dir + "/bin", "cliphist", answers);
        try {
            copied.fetch ();
            histories += "%d".printf (copied.items ().length);
        } catch (Error e) {
            histories += e.message;
        }
    }
    stand_in (base_dir + "/bin", "cliphist", "printf '9\\tlast\\n8\\tnext\\n'\n");
    check ("clipboard: a history that's empty is empty, and one that can't be read says why", histories[0] == "0" && "timeout" in histories[1],
           joined (histories));
    v = views["emoji"].view;
    v.text.set_text ("fire");
    var found = titles (v);
    v.text.set_text ("");
    check ("emoji: every one in the list, and none of its header", titles (v).length == 4, joined (titles (v)));
    check ("emoji: found by name, the closest first", found.length >= 2 && found[0] == "fire" && found[1] == "fire engine",
           joined (found));
    v.text.set_text ("hot");
    check ("emoji: found by keyword, never in the list's header", joined (titles (v)) == "fire", joined (titles (v)));
    v.text.set_text ("keycap");
    check ("emoji: #️⃣ is an emoji, not a header line", joined (titles (v)) == "keycap: #", joined (titles (v)));
    v.text.set_text ("fire");
    idle_for (0.1);
    Gtk.Label? lead = null;
    foreach (var w in all_under (v.list))
        if (w is Gtk.Label && w.has_css_class ("lead")) {
            lead = (Gtk.Label) w;
            break;
        }
    check ("emoji: the emoji shows before its name", lead != null && lead.visible && lead.get_label () != ""
           && lead.get_label () in "😀🔥🚒", lead == null ? "no lead" : lead.get_label ());
    clear_calls ();
    v.key (Gdk.Key.Return);
    r = ran ();
    check ("emoji: Enter copies it", r.length == 1 && same (r[0].w, {"wl-copy", "🔥"}), said (r));
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);   // the shipped list
    var every = new Menus.Emoji ().items ();
    Environment.set_variable ("HYPPUCCIN_ROOT", own_root, true);
    Menu.Item? heart = null;
    var whole = true;
    foreach (var i in every.data) {
        if (i.title == "red heart")
            heart = i;
        if (i.glyph == "" || i.title == "" || i.glyph.has_prefix ("# "))
            whole = false;
    }
    check ("emoji: the shipped list (tools/emoji) loads whole: every emoji with its name, keywords too",
           every.length > 3000 && whole && heart != null && "love" in heart.words,
           @"$(every.length) $(heart != null ? heart.words : "no red heart")");
    Environment.set_variable ("HYPPUCCIN_ROOT", own_root + "/no-such-folder", true);   // no list at all
    var lost = new Menus.Emoji ();
    var lost_view = new Menu.View (lost, () => {});   // never in a window
    lost.view = lost_view;
    lost_view.load ();
    Environment.set_variable ("HYPPUCCIN_ROOT", own_root, true);
    check ("emoji: with its list missing, it says so, and how to bring it back",
           lost_view.empty_label.visible
           && lost_view.empty_label.get_label () == "The emoji list is missing. hyppuccin update brings it back.",
           lost_view.empty_label.get_label ());
    v = views["calculator"].view;
    clear_calls ();
    foreach (var text in new string[] {"2", "24", "240 * 15%"})
        v.text.set_text (text);
    check ("calculator: no count (it's a sum, not a search)", !v.count.visible);
    wait_until (() => joined (titles (v)) == "36", 5);
    idle_for (0.2);   // and no second one
    string[] sums = {};
    var noted = calls ();
    foreach (var c in noted.data)
        if (c.w[0] == "qalc")
            sums += c.w[c.w.length - 1];
    check ("calculator: it works the sum out after a pause in typing, once", sums.length == 1 && sums[0] == " 240 * 15%",
           joined (sums, " | "));
    check ("calculator: the result shows", joined (titles (v)) == "36", joined (titles (v)));
    int least, natural, base_least, base_natural;
    v.scroll.measure (Gtk.Orientation.VERTICAL, -1, out least, out natural, out base_least, out base_natural);
    check ("calculator: the answer's line is a row high, with no more room under it",
           least == v.scroll.get_min_content_height (), @"$least, a row is $(v.scroll.get_min_content_height ())");
    clear_calls ();
    v.key (Gdk.Key.Return);
    r = ran ();
    check ("calculator: Enter copies the result", r.length == 1 && same (r[0].w, {"wl-copy", "36"}), said (r));
    clear_calls ();
    views["calculator"].closed = 0;
    v.text.set_text ("240 * 15% + 1");
    v.key (Gdk.Key.Return);
    check ("calculator: Enter never copies the last sum's result for the one just typed",
           ran ().length == 0 && views["calculator"].closed == 0, said (ran ()));
    check ("…and says why it didn't, in the menu", v.line_label.visible && "isn't worked out yet" in v.line_label.get_label (),
           v.line_label.get_label ());
    wait_until (() => !v.line_label.visible, 5);
    check ("…until it's worked out", !v.line_label.visible, v.line_label.get_label ());
    v.key (Gdk.Key.Return);
    r = ran ();
    check ("calculator: …and copies its own once it's worked out", r.length == 1 && same (r[0].w, {"wl-copy", "37"})
           && views["calculator"].closed > 0, said (r));
    foreach (var name in order) {
        views[name].closed = 0;
        views[name].view.key (Gdk.Key.Escape);
        check (@"$name: Esc closes it", views[name].closed > 0);
    }
    foreach (var name in order)
        views[name].win.destroy ();
    return true;
}

/* The colour (#rrggbb) of a menu's row `at`, near its right end, as it's painted now. */
string row_colour (Menu.View v, int at) {
    var w = v.list.get_first_child ();
    for (var i = 0; i < at && w != null; i++)
        w = w.get_next_sibling ();
    if (w == null || w.get_width () == 0)
        return "none";
    var shot = new Gtk.Snapshot ();
    var whole = new Gtk.WidgetPaintable (w);
    int wide = whole.get_intrinsic_width (), high = whole.get_intrinsic_height ();
    whole.snapshot (shot, wide, high);
    var node = shot.to_node ();
    if (node == null)
        return "nothing";   // a row with no fill draws nothing there
    var area = Graphene.Rect ();
    area.init (wide - 8, high / 2, 1, 1);
    size_t stride;
    var down = new Gdk.TextureDownloader (w.get_native ().get_renderer ().render_texture (node, area));
    down.set_format (Gdk.MemoryFormat.R8G8B8A8);
    var px = down.download_bytes (out stride);
    return px[3] == 0 ? "nothing" : "#%02x%02x%02x%s".printf (px[0], px[1], px[2], px[3] == 255 ? "" : " in part");
}

/* The selection fades when it moves, and not when the list is filled again. */
void fades (Gtk.Application app) {
    var source = new Menus.Clipboard ();
    source.lines_seen = {"3\tabc", "2\tabcd", "1\tabcde"};
    var view = new Menu.View (source, () => {});
    var win = new Gtk.Window ();
    win.application = app;
    win.title = "rice-test";
    win.child = view;
    view.load ();
    win.present ();
    wait_until (() => row_colour (view, 0) == Theme.COLORS["selection"], 3);
    idle_for (0.4);
    string[] off = {};
    foreach (var typed in new string[] {"a", "ab", "abc", "abcd", "ab", ""}) {
        view.text.set_text (typed);
        for (var i = 0; i < 8; i++) {
            idle_for (0.02);
            var now = row_colour (view, 0);
            if (now != Theme.COLORS["selection"])
                off += @"“$typed”: $now";
        }
    }
    check ("a menu's selection doesn't blink while you type", off.length == 0, joined (off));
    // a busy computer can miss a whole fade: up to five moves, and one is enough
    string[] seen = {};
    var gone = "";
    for (var move = 0; move < 5 && seen.length < 3; move++) {
        var to = move % 2 == 0 ? 1 : 0;
        idle_for (0.3);
        view.key (to == 1 ? Gdk.Key.Down : Gdk.Key.Up);
        seen = {};
        for (var i = 0; i < 30; i++) {
            idle_for (0.02);
            var now = row_colour (view, to);
            if (!(now in seen))
                seen += now;
        }
        gone = row_colour (view, 1 - to);
    }
    check ("…and it fades when it moves", seen.length > 2 && seen[seen.length - 1] == Theme.COLORS["selection"]
           && gone == "nothing", joined (seen) + ", then " + gone);
    win.destroy ();
}

/* A menu whose better match comes second in its list. */
class Two : Menu.Source {
    public Two () {
        name = "two";
    }

    public override GenericArray<Menu.Item> items () {
        var all = new GenericArray<Menu.Item> ();
        all.add (new Menu.Item ("An old fire engine"));
        all.add (new Menu.Item ("Fire"));
        return all;
    }
}

/* Apps whose icon is there, and three whose icon isn't. */
class Iconed : Menu.Source {
    public Iconed () {
        name = "iconed";
        icon_size = 32;
    }

    public override GenericArray<Menu.Item> items () {
        var all = new GenericArray<Menu.Item> ();
        all.add (new Menu.Item ("there", "", new ThemedIcon ("edit-find-symbolic")));
        all.add (new Menu.Item ("no such name", "", new ThemedIcon ("rice-test-no-such-icon")));
        all.add (new Menu.Item ("a file that's gone", "", new FileIcon (File.new_for_path (base_dir + "/gone.png"))));
        all.add (new Menu.Item ("none"));
        return all;
    }
}

/* Whether the keys can go to v's rows or tiles: "yes", "no", "some", or "none" with no row. */
string rows_take_keys (Menu.View v) {
    int can = 0, cells = 0;
    wait_until (() => v.list.get_first_child () != null, 3);
    foreach (var w in all_under (v.list))
        if (w is Menu.Cell) {
            cells++;
            if (w.get_parent ().focusable)
                can++;
        }
    return cells == 0 ? "none" : can == 0 ? "no" : can == cells ? "yes" : "some";
}

/* What a search puts first, and where the keys go. */
void found_first (Gtk.Application app) {
    var two = build (app, new Two ());
    var power = build (app, Menus.SOURCES ("power"));
    if (two == null || power == null) {
        check ("a menu's search and its keys", false, "Hyprland didn't take the rule that hides the tests' windows");
        return;
    }
    var with_field = rows_take_keys (two.view), without = rows_take_keys (power.view);
    check ("with a search field the keys stay in it; without one they're on the tiles", with_field == "no" && without == "yes",
           @"$with_field $without");
    two.view.text.set_text ("fire");
    check ("a search puts the best match first, wherever it is in the list",
           joined (titles (two.view)) == "Fire, An old fire engine", joined (titles (two.view)));
    two.win.destroy ();
    power.win.destroy ();
    var iconed = build (app, new Iconed ());
    if (iconed == null)
        return;
    wait_until (() => iconed.view.list.get_first_child () != null, 3);
    string[] drawn = {};
    foreach (var w in all_under (iconed.view.list))
        if (w is Menu.Cell) {
            var image = (Gtk.Image) w.get_first_child ();
            var themed = image.gicon as ThemedIcon;
            drawn += image.icon_name ?? (themed != null ? themed.names[0] : "a file");
        }
    check ("an app whose icon isn't there has the plain one", drawn.length == 4 && same (drawn, {"edit-find-symbolic",
           "application-x-executable", "application-x-executable", "application-x-executable"}), joined (drawn));
    iconed.win.destroy ();
}

/* Whether what was started is `systemctl WHAT`, and it says so when systemd refuses. */
bool asks_systemd (GenericArray<Call> r, string what) {
    if (r.length != 1 || r[0].w.length < 5 || r[0].w[0] != "sh")
        return false;
    clear_calls ();
    Common.cmd_out (r[0].w, 10);
    var went = calls ();
    var fine = went.length == 1 && same (went[0].w, {"systemctl", what});
    clear_calls ();
    stand_in (base_dir + "/bin", "systemctl", NOTE + "echo 'Operation inhibited by a backup' >&2; exit 1\n");
    Common.cmd_out (r[0].w, 10);
    went = calls ();
    stand_in (base_dir + "/bin", "systemctl", NOTE);
    clear_calls ();
    return fine && went.length == 2 && went[1].w[0] == "notify-send" && went[1].w[went[1].w.length - 1] == "Operation inhibited by a backup";
}

/* The app a window's class names, when its entry is in small letters, and when it isn't. */
void class_icons () {
    foreach (var id in new string[] {"rice-test-small", "Rice-Test-Exact"})
        put (base_dir + @"/data/applications/$id.desktop",
             @"[Desktop Entry]\nType=Application\nName=$id\nExec=true\nIcon=$id-icon\n");
    wait_until (() => new DesktopAppInfo ("rice-test-small.desktop") != null
                      && new DesktopAppInfo ("Rice-Test-Exact.desktop") != null, 5);
    var windows = new Menus.Windows ();
    windows.icon ("Rice-Test-Late");   // its app isn't installed yet
    put (base_dir + "/data/applications/rice-test-late.desktop",
         "[Desktop Entry]\nType=Application\nName=late\nExec=true\nIcon=late-icon\n");
    wait_until (() => new DesktopAppInfo ("rice-test-late.desktop") != null, 5);
    windows.items ();   // the menu, opened again
    var late = windows.icon ("Rice-Test-Late");
    var late_said = "none";
    if (late != null)
        late_said = late.to_string ();
    check ("windows: an app installed since the last time has its own icon", late_said == "late-icon", late_said);
    string[] got = {};
    foreach (var cls in new string[] {"Rice-Test-Small", "Rice-Test-Exact"}) {
        var icon = windows.icon (cls);
        got += icon != null ? icon.to_string () : "None";
    }
    check ("windows: a class finds its app's icon as it's written, or in small letters",
           joined (got) == "rice-test-small-icon, Rice-Test-Exact-icon", joined (got));
}

/* A preview is of the picture that's there now, and whole. */
void new_previews (string walls) {
    var preview = Menus.PREVIEWS () + "/dawn.png.jpg";
    var before = read_text (walls + "/dawn.png");
    Posix.Stat was;
    Posix.stat (walls + "/dawn.png", out was);
    var ffmpeg = base_dir + "/bin/ffmpeg";
    string[] said = {};
    // an older picture in its place (mv keeps its time), then one ffmpeg stops halfway through
    foreach (var stub in new string[] {"for o; do :; done; printf new > \"$o\"\n",
                                       "for o; do :; done; printf half > \"$o\"; exit 1\n"}) {
        stand_in (base_dir + "/bin", "ffmpeg", stub);
        FileUtils.utime (walls + "/dawn.png", UTimBuf () { actime = (time_t) (1000 + said.length), modtime = (time_t) (1000 + said.length) });
        try {
            Menus.preview ("dawn.png");
            said += read_text (preview) == "new" ? "new" : read_text (preview) == "half" ? "half" : "the old one";
        } catch (Error e) {
            said += "failed, " + (read_text (preview) == "new" ? "new" : "not the last one");
        }
    }
    FileUtils.unlink (ffmpeg);
    FileUtils.utime (walls + "/dawn.png", UTimBuf () { actime = was.st_mtime, modtime = was.st_mtime });
    try {
        Menus.preview ("dawn.png");
    } catch (Error e) {
        said += e.message;
    }
    // the same picture as last time: ffmpeg isn't asked again
    stand_in (base_dir + "/bin", "ffmpeg", "exit 1\n");
    var kept = "";
    try {
        Menus.preview ("dawn.png");
    } catch (Error e) {
        kept = e.message;
    }
    FileUtils.unlink (ffmpeg);
    check ("wallpapers: a picture that has its preview keeps it", kept == "", kept);
    check ("wallpapers: another picture in one's place gets a new preview, and half a preview never passes for one",
           joined (said) == "new, failed, new" && read_text (walls + "/dawn.png") == before
           && !FileUtils.test (Menus.PREVIEWS () + "/.dawn.png.new.jpg", FileTest.EXISTS), joined (said));
    // ffmpeg reads a % in the picture's name as a number to fill in, unless it's told it's one picture
    stand_in (base_dir + "/bin", "ffmpeg", "case \"$*\" in *'-update 1'*) ;; *) exit 1 ;; esac\nfor o; do :; done; printf new > \"$o\"\n");
    put (walls + "/20%discount.png", "a picture");
    var odd = "";
    try {
        Menus.preview ("20%discount.png");
        odd = read_text (Menus.PREVIEWS () + "/20%discount.png.jpg");
    } catch (Error e) {
        odd = e.message;
    }
    FileUtils.unlink (ffmpeg);
    FileUtils.unlink (walls + "/20%discount.png");
    check ("wallpapers: a % in a picture's name stays a %", odd == "new", odd);
}

/* A picture's name and its ending. */
void endings () {
    string[,] names = {{"dawn.png", ".png"}, {"a.b.jpg", ".jpg"}, {"ends.", ""}, {".png", ""}, {"none", ""}};
    for (var i = 0; i < names.length[0]; i++) {
        var name = names[i, 0];
        check (@"wallpapers: the ending of $name", Menus.suffix (name) == names[i, 1]
               && Menus.stem (name) + Menus.suffix (name) == name, Menus.stem (name) + " " + Menus.suffix (name));
    }
}

/* A menu that's slow to read: it notes whether it was read twice at once. */
class Slow : Menu.Source {
    public int inside = 0;
    public int read = 0;
    public bool twice = false;

    public Slow () {
        name = "slow";
    }

    public override void fetch () throws Error {
        if (AtomicInt.add (ref inside, 1) > 0)
            twice = true;
        Thread.usleep (100000);
        AtomicInt.add (ref inside, -1);
        AtomicInt.inc (ref read);
    }
}

/* A menu whose list can't be read. */
class Lost : Menu.Source {
    public Lost () {
        name = "lost";
        empty = "Nothing here yet";
    }

    public override void fetch () throws Error {
        throw new IOError.FAILED ("The list is gone. Bring it back, then try again.");
    }
}

/* A menu's layers, built to be asked and never shown: RICE_TEST_WINDOWS is off only while
 * they're made. */
void layer (Gtk.Application app) {
    Environment.unset_variable ("RICE_TEST_WINDOWS");
    var menu = new Menu.Menu (app, new Slow ());
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    check ("a menu takes every key while it's open (its layer), and the layer under it none",
           GtkLayerShell.is_layer_window (menu) && GtkLayerShell.get_namespace (menu) == "menu"
           && GtkLayerShell.get_layer (menu) == GtkLayerShell.Layer.TOP
           && GtkLayerShell.get_keyboard_mode (menu) == GtkLayerShell.KeyboardMode.EXCLUSIVE
           && GtkLayerShell.is_layer_window (menu.outside)
           && GtkLayerShell.get_keyboard_mode (menu.outside) == GtkLayerShell.KeyboardMode.NONE);
    var middle = true;
    foreach (var e in new GtkLayerShell.Edge[] {GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.BOTTOM,
                                                GtkLayerShell.Edge.LEFT, GtkLayerShell.Edge.RIGHT})
        middle = middle && !GtkLayerShell.get_anchor (menu, e) && GtkLayerShell.get_anchor (menu.outside, e);
    check ("…in the middle of the screen, on no edge", middle);
    menu.outside.destroy ();
    menu.destroy ();
}

/* Menus: built once, one open at a time, its key again closes it. Their windows are the
 * tests' (hidden) ones. */
void toggles (Gtk.Application app) {
    var m = new Menus.Menus (app);
    check ("warm: the app drawer is built ahead, before it's asked for", !m.warm () && m.built.contains ("apps")
           && m.built["apps"].view.source.items ().length == 3 && !m.built["apps"].shown);
    m.show ("apps");
    var apps = m.built["apps"];
    check ("desktop show apps opens the app drawer", wait_until (() => apps.shown, 3) && apps.outside.visible);
    m.show ("apps");
    check ("its key again closes it", !apps.shown && !apps.outside.visible);
    m.show ("apps");
    wait_until (() => apps.shown, 3);
    m.show ("power");
    var power = m.built["power"];
    var closed_first = !apps.shown;
    check ("another menu takes its place: one open at a time",
           closed_first && power != null && wait_until (() => power.shown, 3) && !apps.shown);
    m.show ("logout");
    check ("Super + M while the power menu is open closes it (the same menu)", !power.shown && !apps.shown);
    string[] keys = {};
    foreach (var k in m.built.get_keys ())
        keys += k;
    check ("each menu is built once and kept", joined (sorted_copy (keys)) == "apps, power", joined (keys));
    var slow = new Slow ();
    m.built["slow"] = new Menu.Menu (app, slow);
    m.show ("slow");
    m.show ("slow");   // again, before it's there
    var opened = wait_until (() => m.built["slow"].shown && AtomicInt.get (ref slow.read) == 2, 3);
    check ("a menu asked for twice in a row is never read twice at once", opened && !slow.twice,
           @"opened $opened, twice $(slow.twice)");
    m.built["slow"].close ();
    m.built["lost"] = new Menu.Menu (app, new Lost ());
    m.show ("lost");
    var there = wait_until (() => m.built["lost"].shown, 3);
    var why = m.built["lost"].view.empty_label;
    check ("a menu whose list can't be read opens, and says why", there && why.visible
           && why.get_label () == "The list is gone. Bring it back, then try again.", @"opened $there: $(why.get_label ())");
    m.built["lost"].close ();
    m.show ("logout");
    wait_until (() => power.shown, 3);
    check ("desktop show logout opens the power menu on its question",
           power.shown && joined (titles (power.view)) == "Log out, Cancel", joined (titles (power.view)));
    var pid = ((int) Posix.getpid ()).to_string ();
    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null && real_hyprctl != null) {   // while it's open
        idle_for (0.3);
        var parser = new Json.Parser ();
        string[] where = {};
        try {
            parser.load_from_data (Common.cmd_out ({real_hyprctl, "-j", "clients"}));
            foreach (var node in parser.get_root ().get_array ().get_elements ()) {
                var o = node.get_object ();
                if (o.get_int_member ("pid").to_string () == pid)
                    where += o.get_object_member ("workspace").get_string_member ("name");
            }
        } catch (Error e) {
        }
        var hidden = true;
        foreach (var w in where)
            if (!w.has_prefix ("special:rice-tests"))
                hidden = false;
        check ("an open menu's windows are on the tests' hidden workspace, never on the screen",
               where.length > 0 && hidden, where.length == 0 ? "no window of this test found" : joined (where));
    }
    m.show ("logout");
    clear_calls ();
    m.show ("power");
    wait_until (() => power.shown, 3);
    pick (power.view, "Log out");
    check ("the power menu's question comes in its place, still open", power.shown && power.outside.visible
           && joined (titles (power.view)) == "Log out, Cancel", joined (titles (power.view)));
    idle_for (0.2);   // laid out again
    click_on (power.view, 1);
    check ("a click on a tile picks it (Cancel)", !power.shown && !power.outside.visible && calls ().length == 0,
           said (calls ()));
    m.show ("clipboard");
    var clips = m.built["clipboard"];
    wait_until (() => clips.shown, 3);
    idle_for (0.2);
    var second = ((Menu.Item) clips.view.store.get_item (1)).data;
    click_on (clips.view, 1);
    var r = ran ();
    check ("a click on a row picks it", !clips.shown && r.length == 1 && r[0].w[r[0].w.length - 1] == second, said (r));
    clear_calls ();
    m.show ("clipboard");
    var again = wait_until (() => clips.shown, 3);
    var outside = controller (clips.outside, typeof (Gtk.GestureClick)) as Gtk.GestureClick;
    if (outside != null)
        outside.pressed (1, 5.0, 5.0);
    check ("a click outside a menu closes it, and picks nothing", again && outside != null && !clips.shown
           && !clips.outside.visible && calls ().length == 0, said (calls ()));
    layer (app);
    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null && real_hyprctl != null) {
        string[] mine = {};
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (Common.cmd_out ({real_hyprctl, "-j", "layers"}));
            parser.get_root ().get_object ().foreach_member ((o, mon, node) => {
                node.get_object ().get_object_member ("levels").foreach_member ((l, level, list) => {
                    foreach (var ly in list.get_array ().get_elements ()) {
                        var lo = ly.get_object ();
                        var ns = lo.get_string_member_with_default ("namespace", "");
                        if ((ns == "menu" || ns.has_suffix ("-outside")) && lo.get_int_member_with_default ("pid", 0).to_string () == pid)
                            mine += ns;
                    }
                });
            });
            check ("no menu ever reached the screen", mine.length == 0, joined (mine));
        } catch (Error e) {
            check ("no menu ever reached the screen", false, "couldn't ask Hyprland: " + e.message);
        }
    }
}

int main (string[] args) {
    if (args.length == 3 && args[1] == "--app-list")
        return app_list_child (args[2]);
    if (args.length != 2) {
        printerr ("usage: menus-test TREE\n");
        return 2;
    }
    tree = args[1];
    real_hyprctl = Environment.find_program_in_path ("hyprctl");   // read-only questions, and the hide rule
    try {
        base_dir = DirUtils.make_tmp ("menus-test-XXXXXX");
    } catch (FileError e) {
        printerr ("menus-test: %s\n", e.message);
        return 1;
    }
    // a home, folders and a project folder of its own, before GLib or GTK looks at them
    own_root = base_dir + "/root";
    calls_file = base_dir + "/calls";
    var bins = base_dir + "/bin";
    make_stand_ins (bins);
    foreach (var f in new string[] {"desktop/theme.ini", "desktop/kit.css"})
        put (Path.build_filename (own_root, f), read_text (Path.build_filename (tree, f)));
    put (Path.build_filename (own_root, "desktop/apps.txt"), "# the test's own apps only\n");
    clear_calls ();
    foreach (var kv in new string[] {"HOME=home", "XDG_CONFIG_HOME=home/.config", "XDG_DATA_HOME=data",
                                     "XDG_CACHE_HOME=cache", "XDG_STATE_HOME=state"}) {
        var pair = kv.split ("=");
        DirUtils.create_with_parents (@"$base_dir/$(pair[1])", 0755);
        Environment.set_variable (pair[0], @"$base_dir/$(pair[1])", true);
    }
    Environment.set_variable ("XDG_DATA_DIRS", "/usr/local/share:/usr/share", true);
    Environment.set_variable ("PATH", bins + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin"), true);
    Environment.set_variable ("RICE_TEST_CALLS", calls_file, true);
    Environment.set_variable ("HYPPUCCIN_ROOT", own_root, true);
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    Theme.load ();

    matching ();
    endings ();
    quiet_runs ();
    design_rules ();
    drawer_tools ();
    app_list ();

    Environment.set_prgname ("rice-test");
    var app = new Gtk.Application (null, ApplicationFlags.NON_UNIQUE);
    app.activate.connect (() => {
        app.hold ();
        Kit.load_style ();
        if (steps (app)) {
            fades (app);
            toggles (app);
        }
        found_first (app);
        class_icons ();
        app.release ();
        foreach (var w in app.get_windows ().copy ())
            w.destroy ();
    });
    app.run (null);
    try {
        Process.spawn_sync (null, {"rm", "-rf", base_dir}, null, SpawnFlags.SEARCH_PATH, null);
    } catch (SpawnError e) {
    }
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
