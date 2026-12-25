/* The checks of hyppuccin doctor, hyppuccin fetch and the small tools (tools/doctor.vala,
 * tools/fetch.vala, tools/sysinfo.vala, hypr/scripts/file-manager.vala, tools/emoji.vala,
 * plymouth/build.vala, plymouth/xallow.vala), for ./test, with About → Storage's disks
 * (about_disks) and ./test's own way with a check program (tests/lib.vala, the_runner).
 * Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   tools3-test TREE    TREE: the scratch copy, its rice.toml as shipped, its files drawn
 *                       and its programs built (tests/lib.vala scratch_tree, then make)
 *
 * Run it on a session bus of its own (tests/lib.vala OWN_BUS). Nothing real is changed: the
 * apps Super + E opens and the notification it sends are stand-ins, the emoji list and the
 * images are written into folders of the test's own, and doctor and fetch only read.
 * Doctor and fetch run as this program again (--doctor, --fetch, …), so what they print is
 * read from a pipe or a terminal of the test's own, as ./hyppuccin's would be. */

[CCode (cname = "openpty", cheader_filename = "pty.h")]
extern int openpty (out int amaster, out int aslave, void* name, void* termp, void* winp);


namespace Tools3Test {
string tree;
string tmp;    // the test's own folder, removed at the end
string self;   // this program, for --doctor and --fetch
int failed = 0;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        stdout.printf ("PASS %s\n", name);
    } else {
        stdout.printf ("FAIL %s\t%s\n", name.replace ("\n", " "), (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
        failed++;
    }
    stdout.flush ();
}

// ── small helpers ──

void write (string path, string text, int mode = 0644) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        stderr.printf ("tools3-test: %s\n", e.message);
    }
    Posix.chmod (path, (Posix.mode_t) mode);
}

string read (string path) {
    string text;
    try {
        FileUtils.get_contents (path, out text);
    } catch (FileError e) {
        return "";
    }
    return text;
}

bool exists (string path) {
    Posix.Stat st;
    return Posix.lstat (path, out st) == 0;
}

string[] listdir (string path) {
    var names = new GenericArray<string> ();
    try {
        var dir = Dir.open (path);
        string? n;
        while ((n = dir.read_name ()) != null)
            names.add (n);
    } catch (FileError e) {
    }
    names.sort (strcmp);
    return names.data;
}

void remove_tree (string path) {
    Posix.Stat st;
    if (Posix.lstat (path, out st) != 0)
        return;
    if (Posix.S_ISDIR (st.st_mode))
        foreach (var n in listdir (path))
            remove_tree (path + "/" + n);
    if (Posix.S_ISDIR (st.st_mode))
        DirUtils.remove (path);
    else
        FileUtils.unlink (path);
}

string[] lines_of (string text) {   // without their ends (\n or \r\n)
    string[] lines = {};
    foreach (var l in text.split ("\n"))
        lines += l.has_suffix ("\r") ? l.substring (0, l.length - 1) : l;
    if (lines.length > 0 && lines[lines.length - 1] == "")
        lines = lines[0:lines.length - 1];
    return lines;
}

string last_line (string text) {
    var lines = lines_of (text.strip ());
    return lines.length > 0 ? lines[lines.length - 1] : "";
}

string tail (string text, int n = 300) {
    var t = text.strip ();
    return t.char_count () > n ? t.substring (t.index_of_nth_char (t.char_count () - n)) : t;
}

string[] with_env (string[] env, string[] pairs) {   // "KEY=value", each set
    var e = env;
    foreach (var p in pairs) {
        var at = p.index_of ("=");
        e = Environ.set_variable (e, p.substring (0, at), p.substring (at + 1), true);
    }
    return e;
}

bool matches (string pattern, string text, out MatchInfo m, RegexCompileFlags flags = 0) {
    m = null;
    try {
        return new Regex (pattern, flags).match (text, 0, out m);
    } catch (RegexError e) {
        return false;
    }
}

bool has (string pattern, string text) {
    MatchInfo m;
    return matches (pattern, text, out m, RegexCompileFlags.MULTILINE);
}

string text_of (Bytes? b) {   // what a program printed, as text
    if (b == null || b.get_size () == 0)
        return "";
    var s = new StringBuilder.sized (b.get_size () + 1);
    s.append_len ((string) b.get_data (), (ssize_t) b.get_size ());
    return s.str.make_valid ();
}

class Ran {
    public int status = -1;   // its exit status; -1: stopped when its time was up, or killed
    public string out_text = "";
    public string err_text = "";
}

/* argv run to its end (stdin /dev/null), its output as text; merge: stderr into stdout, in
 * order. Stopped after timeout s. */
Ran run (string[] argv, string[]? env = null, string? cwd = null, double timeout = 60, bool merge = false) {
    var r = new Ran ();
    try {
        var l = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE
                                        | (merge ? SubprocessFlags.STDERR_MERGE : SubprocessFlags.STDERR_PIPE));
        if (env != null)
            l.set_environ (env);
        if (cwd != null)
            l.set_cwd (cwd);
        var p = l.spawnv (argv);
        var loop = new MainLoop ();
        Bytes? o = null, e = null;
        var late = false;
        var timer = Timeout.add ((uint) (timeout * 1000), () => {
            late = true;
            p.force_exit ();
            return false;
        });
        p.communicate_async.begin (null, null, (obj, res) => {
            try {
                p.communicate_async.end (res, out o, out e);
            } catch (Error err) {
            }
            loop.quit ();
        });
        loop.run ();
        if (!late)
            Source.remove (timer);
        r.out_text = text_of (o);
        r.err_text = text_of (e);
        p.wait ();
        if (!late && p.get_if_exited ())
            r.status = p.get_exit_status ();
    } catch (Error e) {
        r.err_text = e.message;
        r.status = 127;
    }
    return r;
}

/* What argv prints in a terminal cols wide (a pty of the test's own), as text. */
string in_terminal (string[] argv, string[] env, string cwd, int cols) {
    ushort ws[4] = {40, (ushort) cols, 0, 0};   // a struct winsize: rows, columns, then pixels
    int master, slave;
    if (openpty (out master, out slave, null, null, ws) != 0)
        return "openpty: " + strerror (errno);
    var e = Environ.unset_variable (Environ.unset_variable (env, "COLUMNS"), "LINES");
    var l = new SubprocessLauncher (SubprocessFlags.NONE);
    l.set_environ (e);
    l.set_cwd (cwd);
    l.take_stdin_fd (Posix.dup (slave));
    l.take_stdout_fd (Posix.dup (slave));
    l.take_stderr_fd (slave);
    Subprocess p;
    try {
        p = l.spawnv (argv);
    } catch (Error err) {
        Posix.close (master);
        return err.message;
    }
    l.close ();   // this side's copies of the terminal: the program's end closes it
    var out_bytes = new ByteArray ();
    var buf = new uint8[65536];
    var until = get_monotonic_time () + 20 * 1000000;
    while (get_monotonic_time () < until) {
        Posix.pollfd[] fds = {Posix.pollfd () { fd = master, events = Posix.POLLIN }};
        if (Posix.poll (fds, 1000) <= 0)
            continue;
        var n = Posix.read (master, buf, buf.length);
        if (n <= 0)   // the program has finished: the pty is closed
            break;
        out_bytes.append (buf[0:n]);
    }
    Posix.close (master);
    try {
        p.wait ();
    } catch (Error err) {
    }
    out_bytes.append ({0});
    return ((string) out_bytes.data).make_valid ();
}

// ── hyppuccin doctor ──

/* doctor, run on the scratch copy: so it reads rice.toml as shipped
 * (rice check reads its shortcuts) and your own keys never fail it. The installed
 * desktop it looks at is the same. stderr into stdout, in order: each problem (an error
 * line, on stderr) under its step. */
void doctor () {
    var r = run ({self, "--doctor"}, with_env (Environ.get (), {"HYPPUCCIN_ROOT=" + tree}), tree, 180, true);
    // Outside a Hyprland session (GitHub's tests, a TTY) there's no installed desktop to
    // look at: the ~/.config paths it looks for aren't there, so only what it reads from
    // the project counts. The bar programs ask the desktop's services: on a bus of the
    // test's own (no notifications program on it) they can't, so their step is left out
    // there too (doctor_bar_step checks it with stand-ins). rice check runs bin/rice:
    // until rice is built, its step is left out.
    var live = (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") ?? "") != "";
    var bar_live = live;
    try {
        var bus = Bus.get_sync (BusType.SESSION);
        var owner = bus.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                   "NameHasOwner", new Variant ("(s)", "org.hyppuccin.Notifications"),
                                   new VariantType ("(b)"), DBusCallFlags.NONE, 5000);
        bar_live = live && owner.get_child_value (0).get_boolean ();
    } catch (Error e) {
        bar_live = false;
    }
    var rice_built = exists (tree + "/bin/rice");
    var section = "";
    var left_out = 0;
    var problems = 0;
    foreach (var line in lines_of (r.out_text)) {   // not a terminal: plain marks (==>, ok, error:)
        MatchInfo m;
        if (matches ("^==>\\s+(.*?)(?:\\s+\\d+/\\d+)?$", line, out m)) {
            section = m.fetch (1);
        } else if (matches ("^\\s+error:\\s+(.*)", line, out m)) {   // a problem under a step
            var what = m.fetch (1);
            if ((!bar_live && section.has_prefix ("Bar modules"))
                || (!live && has (": ~/\\.config/\\S+ doesn't exist$", what))
                || (!rice_built && section.has_prefix ("Theme and colours"))) {
                left_out++;
            } else {
                check (@"the installed desktop, $section", false, what);
                problems++;
            }
        }
    }
    MatchInfo t;
    var total = matches ("^error:\\s+(\\d+) problems? \\(", r.out_text, out t, RegexCompileFlags.MULTILINE)
                ? int.parse (t.fetch (1)) : -1;
    check ("hyppuccin doctor finds no problem on the installed desktop",
           r.status == 0 || (problems == 0 && total > 0 && total == left_out),
           last_line (r.out_text) + (r.status == -1 ? " (still running after 180 s)" : ""));
    // a bar script that stops half way through its line: doctor gives up when its time is
    // up, as with one that prints nothing (in a process of its own, so a hang can't stall it)
    var p = run ({self, "--first-line"}, null, null, 40);
    var said = p.out_text.strip ().split (" ");
    check ("doctor gives up on a bar script that stops half way through its line",
           p.status == 0 && said.length == 2 && said[0] == "None" && double.parse (said[1]) < 30,
           p.status == -1 ? "still waiting after 40 s" : (p.out_text.strip () != "" ? p.out_text.strip () : tail (p.err_text, 200)));
}

/* One of doctor's steps in a stand-in project of the test's own: what it says. */
string[] doctor_step (string step, string root, string home, out string[] oks, string? path = null) {
    var env = with_env (Environ.get (), {"HYPPUCCIN_ROOT=" + root, "HOME=" + home});
    if (path != null)
        env = with_env (env, {"PATH=" + path});
    var r = run ({self, "--doctor-step", step}, env, root, 60, true);
    string[] errors = {};
    string[] said_ok = {};
    foreach (var line in lines_of (r.out_text)) {
        MatchInfo m;
        if (matches ("^\\s+error:\\s+(.*)", line, out m))
            errors += m.fetch (1);
        else if (matches ("^\\s+ok\\s+(.*)", line, out m))
            said_ok += m.fetch (1);
        else if (line.strip () != "")
            errors += "(not a step's line) " + line;
    }
    oks = said_ok;
    return errors;
}

string listed (string[] items) {
    return string.joinv (" / ", items);
}

bool same (string[] a, string[] b) {
    if (a.length != b.length)
        return false;
    for (var i = 0; i < a.length; i++)
        if (a[i] != b[i])
            return false;
    return true;
}

/* Bar modules: each program of desktop/bard.vala's SCRIPTS run once (stand-ins in bin/),
 * by name, each once; of bad JSON, doctor says what's wrong and where. */
void doctor_bar_step () {
    var root = tmp + "/doctor-bar";
    string[,] programs = {
        {"good", "printf '%s\\n' '{\"icon\": \"\\u09fA\", \"text\": \"40%\", \"class\": \"\"}'"},
        {"notjson", "echo not json at all"},
        {"notext", "echo '{\"icon\": \"x\"}'"},
        {"fails", "echo first >&2; echo 'bluetoothctl: no adapter' >&2; exit 3"},
        {"quiet", "exit 4"},
        {"list", "echo '[1, 2]'"},
        {"cut", "echo '{\"text\": \"x\"'"},
        {"nocomma", "echo '[1 2]'"},
        {"noquotes", "echo '{text: 1}'"},
        {"halflist", "echo '[1'"},
        {"halfpower", "echo '{\"text\": \"\", \"n\": 1e}'"},
        {"long", "printf '{\"text\": \"%s\"\\n' $(printf 'x%.0s' $(seq 1 120))"}
    };
    string[] names = {};
    for (var i = 0; i < programs.length[0]; i++) {
        write (@"$root/bin/$(programs[i, 0])", "#!/bin/sh\n" + programs[i, 1] + "\n", 0755);
        names += "\"" + programs[i, 0] + "\"";
    }
    write (root + "/desktop/bard.vala", "namespace Bard {\n    public const string[] SCRIPTS = {%s};\n}\n"
           .printf (string.joinv (", ", names)));
    string[] oks;
    var errors = doctor_step ("bar", root, tmp, out oks);
    string[] want = {
        "cut printed bad JSON (Expecting ',' delimiter: line 2 column 1 (char 13)): {\"text\": \"x\"",
        "fails failed: bluetoothctl: no adapter",
        "halflist printed bad JSON (Expecting ',' delimiter: line 2 column 1 (char 3)): [1",
        "halfpower printed bad JSON (Expecting ',' delimiter: line 1 column 20 (char 19)): {\"text\": \"\", \"n\": 1e}",
        "list printed bad JSON (no \"text\"): [1, 2]",
        "long printed bad JSON (Expecting ',' delimiter: line 2 column 1 (char 132)): {\"text\": \""
        + string.nfill (70, 'x'),
        "nocomma printed bad JSON (Expecting ',' delimiter: line 1 column 4 (char 3)): [1 2]",
        "noquotes printed bad JSON (Expecting property name enclosed in double quotes: line 1 column 2 (char 1)): {text: 1}",
        "notext printed bad JSON (no \"text\"): {\"icon\": \"x\"}",
        "notjson printed bad JSON (Expecting value: line 1 column 1 (char 0)): not json at all",
        "quiet failed: exit 4"
    };
    check ("bar modules: each program that fails or prints no update is named, with why, in json's words",
           same (errors, want) && oks.length == 0, listed (errors));
    write (root + "/bin/fine", "#!/bin/sh\necho '{\"text\": \"\"}'\n", 0755);
    write (root + "/bin/powers", "#!/bin/sh\necho '{\"text\": \"\", \"n\": [1e+5, 1E5, 25e-3, -0.5]}'\n", 0755);
    write (root + "/desktop/bard.vala",
           "namespace Bard {\n    public const string[] SCRIPTS = {\"good\", \"fine\", \"powers\", \"good\"};\n}\n");
    errors = doctor_step ("bar", root, tmp, out oks);
    check ("bar modules: when each prints its update, it says how many ran (each once)",
           errors.length == 0 && same (oks, {"Each of the 3 module programs printed its update"}),
           listed (errors) + listed (oks));
    write (root + "/desktop/bard.vala", "namespace Bard {\n    public const string[] SCRIPTS = {};\n}\n");
    errors = doctor_step ("bar", root, tmp, out oks);
    check ("bar modules: a bard.vala with no programs named is a problem",
           same (errors, {"desktop/bard.vala names no module programs"}), listed (errors));
    FileUtils.unlink (root + "/desktop/bard.vala");
    errors = doctor_step ("bar", root, tmp, out oks);
    check ("bar modules: a bard.vala that can't be read is said to be so", errors.length == 1 && "bard.vala" in errors[0]
           && !("names no module" in errors[0]), listed (errors));
    var spaced = tmp + "/doctor bar's";
    write (spaced + "/bin/good", "#!/bin/sh\necho '{\"text\": \"\"}'\n", 0755);
    write (spaced + "/desktop/bard.vala", "namespace Bard {\n    public const string[] SCRIPTS = {\"good\"};\n}\n");
    errors = doctor_step ("bar", spaced, tmp, out oks);
    check ("bar modules: they run in a project folder with a space and a quote in its name",
           errors.length == 0 && oks.length == 1, listed (errors));
    // one that ignores being asked to stop: doctor stops it all the same
    var t = get_monotonic_time ();
    var p = run ({self, "--stubborn"}, null, null, 15);
    var took = (get_monotonic_time () - t) / 1e6;
    check ("doctor doesn't wait for a program that won't stop", p.status == 0 && took < 5, "%.1f s".printf (took));
}

/* rice check's step, and Hyprland's: what's said when the program doesn't answer. */
void doctor_answers () {
    var root = tmp + "/doctor-answers";
    var bins = root + "/path";
    string[] oks;
    write (root + "/bin/rice", "#!/bin/sh\nkill -9 $$\n", 0755);
    var errors = doctor_step ("rice", root, tmp, out oks);
    check ("rice check: one that's stopped before it says anything is a problem that's said",
           errors.length == 1 && errors[0].has_prefix ("rice check stopped") && oks.length == 0,
           listed (errors) + listed (oks));
    write (root + "/bin/rice", "#!/bin/sh\necho '  a colour typed in by hand'\necho '1 problem'\nexit 1\n", 0755);
    errors = doctor_step ("rice", root, tmp, out oks);
    check ("rice check: each problem is said, its count left out",
           same (errors, {"a colour typed in by hand"}) && oks.length == 0, listed (errors));
    DirUtils.create_with_parents (bins, 0755);
    errors = doctor_step ("hypr", root, tmp, out oks, bins);
    check ("Hyprland: without hyprctl, doctor says so, never \"No config errors\"",
           same (errors, {"hyprctl isn't installed. Install the hyprland package, then try again."}) && oks.length == 0,
           listed (errors) + listed (oks));
    write (bins + "/hyprctl", "#!/bin/sh\nexit 4\n", 0755);
    errors = doctor_step ("hypr", root, tmp, out oks, bins);
    check ("Hyprland: a hyprctl that fails without a word is a problem too",
           errors.length == 1 && "exit 4" in errors[0] && oks.length == 0, listed (errors) + listed (oks));
    write (bins + "/hyprctl", "#!/bin/sh\necho\necho 'line 3: no such setting'\necho 'line 9: bad value'\n", 0755);
    errors = doctor_step ("hypr", root, tmp, out oks, bins);
    check ("Hyprland: each config error is a problem",
           same (errors, {"line 3: no such setting", "line 9: bad value"}) && oks.length == 0, listed (errors));
    write (bins + "/hyprctl", "#!/bin/sh\necho\n", 0755);
    errors = doctor_step ("hypr", root, tmp, out oks, bins);
    check ("Hyprland: with no config errors, it says so",
           errors.length == 0 && same (oks, {"No config errors"}), listed (errors));
}

/* Drawers: every Namespace.name a desktop file uses from another's exists; not in
 * comments or strings. */
void doctor_drawers_step () {
    var root = tmp + "/doctor-drawers";
    write (root + "/desktop/wifi.vala", "namespace Wifi {\n    public const string ICON = \"x\";\n"
           + "    public string state () {\n        return \"\";\n    }\n"
           + "    public void sorted<T> (T[] list) {\n    }\n}\n");
    write (root + "/desktop/netpanel.vala", "namespace Netpanel {\n    void build () {\n"
           + "        var s = Wifi.state ();   // Wifi.not_in_a_comment ()\n"
           + "        var t = \"Wifi.not_in_a_string ()\";\n"
           + "        print (Wifi.ICON + Wifi.no_such_icon + s + t);\n    }\n}\n");
    string[] oks;
    var errors = doctor_step ("drawers", root, tmp, out oks);
    check ("drawers: each name that isn't there, with its file and line",
           same (errors, {"desktop/netpanel.vala:5: Wifi has no no_such_icon"}), listed (errors));
    write (root + "/desktop/netpanel.vala", "namespace Netpanel {\n    void build () {\n"
           + "        Wifi.sorted<string> ({});\n        print (Wifi.ICON + Wifi.state ());\n    }\n}\n");
    errors = doctor_step ("drawers", root, tmp, out oks);
    check ("drawers: when every name is there, it says so",
           errors.length == 0 && same (oks, {"Every name they use exists"}), listed (errors));
    write (root + "/desktop/netpanel.vala", "namespace Netpanel {\n    public /* a */ int own;\n    void build () {\n"
           + "        /* b *//* c */ Wifi.gone ();\n        print (Wifi.ICON + Netpanel.own.to_string ());\n    }\n}\n");
    errors = doctor_step ("drawers", root, tmp, out oks);
    check ("drawers: a name right after a comment is read, two comments in a row too",
           same (errors, {"desktop/netpanel.vala:4: Wifi has no gone"}), listed (errors));
    write (root + "/desktop/netpanel.vala", "namespace Netpanel {\n}\n");
    if (Posix.getuid () != 0) {
        Posix.chmod (root + "/desktop/netpanel.vala", 0);
        errors = doctor_step ("drawers", root, tmp, out oks);
        Posix.chmod (root + "/desktop/netpanel.vala", 0644);
        check ("drawers: a file that can't be read is a problem, not \"every name exists\"",
               same (errors, {"couldn't read desktop/netpanel.vala (permission denied)"}) && oks.length == 0,
               listed (errors) + listed (oks));
    } else {
        stdout.puts ("# drawers: a file that can't be read isn't checked, as root reads them all\n");
    }
    DirUtils.create_with_parents (tmp + "/empty-project", 0755);
    errors = doctor_step ("drawers", tmp + "/empty-project", tmp, out oks);
    check ("drawers: no desktop folder is a problem",
           same (errors, {"couldn't read desktop (no such file or directory)"}) && oks.length == 0,
           listed (errors) + listed (oks));
}

/* Shell scripts and ~/.config paths: each *.sh reads (bash -n), one with #! can run,
 * and each ~/.config path the config, scripts and desktop files name exists. */
void doctor_scripts_step () {
    var root = tmp + "/doctor-scripts";
    var home = tmp + "/doctor-home";
    write (home + "/.config/hypr/x.conf", "");
    write (root + "/hypr/hyprland.lua", "-- reads ~/.config/hypr/x.conf\n");
    write (root + "/hypr/hypridle.conf", "");
    write (root + "/hypr/scripts/good.sh", "#!/bin/bash\n# reads ~/.config/hypr/x.conf.\necho hi\n", 0755);
    write (root + "/hypr/scripts/bad.sh", "#!/bin/bash\nif then fi\n", 0755);
    write (root + "/hypr/scripts/noexec.sh", "#!/bin/bash\necho hi\n", 0644);
    write (root + "/tools/sourced.sh", "# sourced: no #!, so no x bit needed\nx=1\n", 0644);
    write (root + "/desktop/thing.vala", "// ~/.config/hypr/x.conf, ~/.config/no-such-app/settings.conf., and ~/.config/vala-only-missing\n");
    string[] oks;
    var errors = doctor_step ("scripts", root, home, out oks);
    var bad_said = errors.length > 0 && errors[0].has_prefix ("hypr/scripts/bad.sh: ") && "line 2" in errors[0];
    check ("scripts: one that doesn't read, one with #! that can't run, each ~/.config path that isn't there",
           errors.length == 4 && bad_said && errors[1] == "hypr/scripts/noexec.sh isn't executable"
           && errors[2] == "desktop/thing.vala: ~/.config/no-such-app/settings.conf doesn't exist"
           && errors[3] == "desktop/thing.vala: ~/.config/vala-only-missing doesn't exist", listed (errors));
    FileUtils.unlink (root + "/hypr/scripts/bad.sh");
    Posix.chmod (root + "/hypr/scripts/noexec.sh", 0755);
    write (root + "/desktop/thing.vala", "// ~/.config/hypr/x.conf, and ~/.config/hypr\n");
    errors = doctor_step ("scripts", root, home, out oks);
    check ("scripts: when each reads and each path is there, it says so",
           errors.length == 0 && same (oks, {"Every script reads, and every ~/.config path exists"}), listed (errors));
    // what can't be read is said (root reads it all), and a file with a letter cut in half is still read
    string[] unread = {};
    if (Posix.getuid () != 0) {
        Posix.chmod (root + "/hypr/hyprland.lua", 0);
        unread += "couldn't read hypr/hyprland.lua (permission denied)";
    } else {
        stdout.puts ("# scripts: a config that can't be read isn't checked, as root reads them all\n");
    }
    unread += "couldn't read hypr/hypridle.conf (no such file or directory)";
    unread += "desktop/thing.vala: ~/.config/cut-missing doesn't exist";
    FileUtils.unlink (root + "/hypr/hypridle.conf");
    try {
        FileUtils.set_data (root + "/desktop/thing.vala", "// \xc3 ~/.config/cut-missing\n".data);
    } catch (FileError e) {
    }
    if (Posix.getuid () != 0) {
        write (root + "/hypr/shut/broken.sh", "if then fi\n");
        Posix.chmod (root + "/hypr/shut", 0);
        unread = {"couldn't read hypr/shut (permission denied)"};
        foreach (var u in new string[] {"couldn't read hypr/hyprland.lua (permission denied)",
                                        "couldn't read hypr/hypridle.conf (no such file or directory)",
                                        "desktop/thing.vala: ~/.config/cut-missing doesn't exist"})
            unread += u;
    }
    errors = doctor_step ("scripts", root, home, out oks);
    Posix.chmod (root + "/hypr/shut", 0755);
    check ("scripts: a folder or a config that can't be read, or isn't there, is a problem; one that isn't UTF-8 is still read",
           same (errors, unread) && oks.length == 0,
           listed (errors) + listed (oks));
}

// ── hyppuccin fetch ──

const string[] FETCH_LABELS = {"Desktop", "Theme", "Operating system", "Kernel", "Compositor", "Shell", "Uptime",
                               "Packages", "Device", "Processor", "Graphics", "Memory", "Storage", "Battery"};

bool any_mug (string text) {
    return "█" in text || "▀" in text || "▄" in text;
}

int widest (string text) {
    var w = 0;
    foreach (var line in lines_of (text)) {
        string plain;
        try {
            plain = new Regex ("\x1b\\[[0-9;?]*[a-zA-Z]").replace (line, -1, 0, "");
        } catch (RegexError e) {
            plain = line;
        }
        w = int.max (w, plain.char_count ());
    }
    return w;
}

/* hyppuccin fetch, in the scratch copy with a home of its own: in a pipe, a line for each
 * fact; in a terminal, the mug beside them; in a narrow one, the facts alone. */
void fetch () {
    var base_dir = tmp + "/fetch-home";
    var env = Environ.get ();
    foreach (var k in new string[] {"HYPRLAND_INSTANCE_SIGNATURE", "WAYLAND_DISPLAY", "DISPLAY", "SWAYSOCK"})
        env = Environ.unset_variable (env, k);
    foreach (var d in new string[] {"state", "data", "cache", "home/.config", "run"})
        DirUtils.create_with_parents (@"$base_dir/$d", 0700);
    env = with_env (env, {@"XDG_STATE_HOME=$base_dir/state", @"XDG_DATA_HOME=$base_dir/data",
                          @"XDG_CACHE_HOME=$base_dir/cache", @"HOME=$base_dir/home",
                          @"XDG_CONFIG_HOME=$base_dir/home/.config", @"XDG_RUNTIME_DIR=$base_dir/run",
                          "GIT_CONFIG_NOSYSTEM=1", "LC_ALL=C.UTF-8", "HYPPUCCIN_ROOT=" + tree});
    // a hyprctl outside Hyprland: it says why on stdout, and exits 1
    write (base_dir + "/bin/hyprctl", "#!/bin/sh\necho 'HYPRLAND_INSTANCE_SIGNATURE not set! (is hyprland running?)'\nexit 1\n", 0755);
    env = with_env (env, {@"PATH=$base_dir/bin:" + (Environment.get_variable ("PATH") ?? "/usr/bin")});
    var r = run ({self, "--fetch"}, env, tree, 20);
    var lines = lines_of (r.out_text);
    string[] odd = {};
    var facts = new HashTable<string, string> (str_hash, str_equal);
    for (var i = 1; i < lines.length; i++) {
        var at = lines[i].index_of (": ");
        var label = at >= 0 ? lines[i].substring (0, at) : "";
        var value = at >= 0 ? lines[i].substring (at + 2) : "";
        if (at < 0 || !(label in FETCH_LABELS) || value == "")
            odd += lines[i];
        else if (!facts.contains (label))
            facts[label] = value;
    }
    MatchInfo m;
    check ("in a pipe: who@computer, then one \"Label: value\" line for each fact, no colours or mug (Programs)",
           r.status == 0 && r.err_text == "" && lines.length > 0 && matches ("^\\S+@\\S+$", lines[0], out m)
           && odd.length == 0 && !("\x1b" in r.out_text) && !any_mug (r.out_text),
           odd.length > 0 ? listed (odd) : tail (r.err_text, 200));
    string theme = "";
    try {
        theme = Toml.load (tree + "/rice.toml").get_object ().get_string_member ("theme");
    } catch (Error e) {
    }
    var uts = Posix.utsname ();
    string[,] want = {
        {"Desktop", "hyppuccin " + read (tree + "/VERSION").strip ()},
        {"Theme", theme},
        {"Kernel", uts.release}
    };
    var ok = true;
    string[] seen = {};
    for (var i = 0; i < want.length[0]; i++) {
        ok = ok && facts[want[i, 0]] == want[i, 1];
        seen += "%s: %s".printf (want[i, 0], facts[want[i, 0]] ?? "None");
    }
    check ("the facts are this desktop's: its version, its theme, the kernel", ok, listed (seen));
    check ("outside Hyprland there's no compositor to name, so that fact is left out",
           r.status == 0 && facts.contains ("Kernel") && !facts.contains ("Compositor"), facts["Compositor"] ?? "");
    write (base_dir + "/in/hyprctl", "#!/bin/sh\necho 'Hyprland 0.57.2 built from branch v0.57.2 at commit 1'\necho 'Date: today'\n", 0755);
    var inside = run ({self, "--fetch"}, with_env (env, {@"PATH=$base_dir/in:/usr/bin"}), tree, 20);
    check ("in Hyprland, the compositor and its version", "\nCompositor: Hyprland 0.57.2\n" in inside.out_text,
           tail (inside.out_text));
    write (base_dir + "/mute/hyprctl", "#!/bin/sh\n", 0755);
    var mute = run ({self, "--fetch"}, with_env (env, {@"PATH=$base_dir/mute:/usr/bin"}), tree, 20);
    check ("a hyprctl that answers with nothing: the compositor's fact is left out, and nothing is said",
           mute.status == 0 && mute.err_text == "" && !("Compositor" in mute.out_text) && "\nKernel: " in mute.out_text,
           "exit %d %s".printf (mute.status, tail (mute.err_text)));
    // a user with no passwd entry, as in a container (where one can be made)
    string[] nobody = {"unshare", "--user", "--map-user=54321"};
    string[] probe = nobody, as_nobody = nobody;
    probe += "true";
    if (run (probe).status == 0) {
        as_nobody += self;
        as_nobody += "--fetch";
        var u = run (as_nobody, env, tree, 20);
        check ("a user with no passwd entry: their number, and no shell",
               u.status == 0 && u.err_text == "" && u.out_text.has_prefix ("54321@") && !("Shell:" in u.out_text),
               tail (u.out_text, 100) + tail (u.err_text));
    }

    // in a terminal: the mug's heart in the theme's magenta, its cup in accent (the
    // copy's theme.sh, as rice apply drew it), and no line wider than the terminal
    var colours = new HashTable<string, string> (str_hash, str_equal);
    try {
        MatchInfo c;
        new Regex ("^C_(\\w+)=\\$'\\\\e\\[([\\d;]+)m'", RegexCompileFlags.MULTILINE)
            .match (read (tree + "/hypr/scripts/theme.sh"), 0, out c);
        for (; c.matches (); c.next ())
            colours[c.fetch (1)] = c.fetch (2);
    } catch (RegexError e) {
    }
    var term_env = with_env (env, {"TERM=xterm-256color", "COLORTERM=truecolor"});
    var wide = in_terminal ({self, "--fetch"}, term_env, tree, 100);
    var drawn = 0;
    foreach (var line in lines_of (wide))
        if (any_mug (line))
            drawn++;
    var heart = "\x1b[%sm".printf (colours["magenta"] ?? "");
    var cup = "\x1b[%sm".printf (colours["accent"] ?? "");
    var w = widest (wide);
    check ("in a terminal: the mug beside the facts, its heart magenta and its cup accent (Terminal output)",
           drawn == 9 && colours.contains ("magenta") && (heart + "▄") in wide && (cup + "█") in wide
           && "Kernel" in wide && w <= 100, @"$drawn lines drawn, widest $w");
    var narrow = in_terminal ({self, "--fetch"}, term_env, tree, 50);
    w = widest (narrow);
    check ("in a narrow terminal: the facts alone, each cut to fit",
           !any_mug (narrow) && "Kernel" in narrow && w <= 50, @"widest $w");
    fetch_elsewhere (env, term_env, heart, cup);
}

/* What a terminal shows, without its colours, a line each. */
string[] plain_lines (string text) {
    try {
        return lines_of (new Regex ("\x1b\\[[0-9;?]*[a-zA-Z]").replace (text, -1, 0, ""));
    } catch (RegexError e) {
        return {};
    }
}

/* fetch on a stand-in computer (a folder with its /proc, /sys and pacman's database): each
 * fact as it's read from there, and the mug's picture and the values' room to the cell. */
void fetch_elsewhere (string[] env, string[] term_env, string heart, string cup) {
    var pc = tmp + "/pc";
    var mount = tmp + "/a disk";
    DirUtils.create_with_parents (mount, 0755);
    write (pc + "/proc/uptime", "93784.50 1.00\n");
    write (pc + "/proc/meminfo", "MemTotal: 16777216 kB\nMemAvailable: 4194304 kB\nSwapTotal: 0 kB\n");
    write (pc + "/proc/cpuinfo", "model name\t: ACME(R) Eight CPU @ 3.00GHz\n");
    write (pc + "/proc/driver/nvidia/version",
           "NVRM version: NVIDIA UNIX x86_64 Kernel Module  595.10.1  Tue Jan  6 10:00:00 UTC 2026\n");
    foreach (var p in new string[] {"fish-4.9.3-1", "kitty-0.45.0-1", "spin-1.0-1"})
        write (@"$pc/var/lib/pacman/local/$p/desc", "");
    write (pc + "/var/lib/pacman/local/ALPM_DB_VERSION", "9\n");
    write (pc + "/sys/class/dmi/id/sys_vendor", "ACME\n");
    write (pc + "/sys/class/dmi/id/product_name", "To Be Filled By O.E.M.\n");
    write (pc + "/usr/share/hwdata/pci.ids", "10de  NVIDIA Corporation\n\t25a0  GA107M [GeForce RTX 3050 Ti]\n"
           + "8086  Intel Corporation\n\t9a49  TigerLake-LP GT2 [Iris Xe Graphics]\n");
    string[,] cards = {{"0000:00:02.0", "0x030000", "0x8086", "0x9a49", "i915"},
                       {"0000:01:00.0", "0x030200", "0x10de", "0x25a0", "nvidia"},
                       {"0000:02:00.0", "0x010802", "0x144d", "0xa808", "nvme"}};   // a drive: no graphics
    for (var i = 0; i < cards.length[0]; i++) {
        var dev = @"$pc/sys/bus/pci/devices/$(cards[i, 0])";
        write (dev + "/class", cards[i, 1] + "\n");
        write (dev + "/vendor", cards[i, 2] + "\n");
        write (dev + "/device", cards[i, 3] + "\n");
        var driver = @"$pc/sys/bus/pci/drivers/$(cards[i, 4])";
        DirUtils.create_with_parents (driver, 0755);
        FileUtils.symlink (driver, dev + "/driver");
    }
    // stand0: mounted; stand1: not; stand2: an empty card slot; stand3: a USB stick
    string[,] drives = {{"stand0", "0", "1000000000", "0"}, {"stand1", "0", "2000000000", "1"}, {"stand2", "0", "0", "0"},
                        {"stand3", "1", "1000", "0"}};
    for (var i = 0; i < drives.length[0]; i++) {
        var blk = @"$pc/sys/block/$(drives[i, 0])";
        write (blk + "/device/model", @"Model $i\n");
        write (blk + "/removable", drives[i, 1] + "\n");
        write (blk + "/size", drives[i, 2] + "\n");
        write (blk + "/queue/rotational", drives[i, 3] + "\n");
    }
    write (pc + "/sys/block/stand0/stand0p2/partition", "2\n");
    DirUtils.create_with_parents (pc + "/sys/class/block", 0755);
    FileUtils.symlink (pc + "/sys/block/stand0/stand0p2", pc + "/sys/class/block/stand0p2");
    write (pc + "/proc/self/mounts", "proc /proc proc rw 0 0\n/dev/stand0p2 %s btrfs rw 0 0\n"
           .printf (mount.replace (" ", "\\040")));

    Sysinfo.FS_ROOT = Gpu.FS_ROOT = pc;
    string[] said = {};
    foreach (var g in Sysinfo.gpus ())
        said += @"$(g.name): $(g.driver)";
    check ("About: every graphics card, its name and driver, with NVIDIA's version",
           same (said, {"Intel Iris Xe Graphics: i915", "NVIDIA GeForce RTX 3050 Ti: nvidia 595.10.1"}), listed (said));
    said = {};
    foreach (var d in Sysinfo.disks ())
        said += @"$(d.model), $(d.size), " + (d.use.has_prefix (mount + ": ") && " of " in d.use && d.use.has_suffix (" used")
                                             ? "in use" : d.use);
    check ("About: each built-in drive, its size and use, no empty card slot or USB stick",
           same (said, {"Model 0, 512 GB SSD, in use", "Model 1, 1.0 TB HDD, Not mounted"}), listed (said));
    var odd = tmp + "/caf\xe9";   // not UTF-8
    DirUtils.create_with_parents (odd, 0755);
    write (pc + "/proc/self/mounts", @"/dev/stand0p2 $odd btrfs rw 0 0\n");
    var use = Sysinfo.disks ()[0].use.dup ();
    check ("About: a drive mounted on a folder whose name isn't UTF-8 is in use too", " of " in use && use.validate (), use.make_valid ());
    write (pc + "/proc/self/mounts", "proc /proc proc rw 0 0\n/dev/stand0p2 %s btrfs rw 0 0\n"
           .printf (mount.replace (" ", "\\040")));
    Sysinfo.FS_ROOT = Gpu.FS_ROOT = null;
    said = {};
    foreach (var n in new double[] {5, 999, 1000, 1500, 150000, 2e9})
        said += Sysinfo.human_bytes (n);
    check ("sizes: bytes whole, a decimal under 100, the next unit from 1000",
           same (said, {"5 B", "999 B", "1.0 kB", "1.5 kB", "150 kB", "2.0 GB"}), listed (said));

    check ("threads: one is 1 thread", Sysinfo.threads (1) == "1 thread" && Sysinfo.threads (16) == "16 threads");

    var bins = tmp + "/pc-bin";
    write (bins + "/pacman", "#!/bin/sh\n[ \"$*\" = -Qmq ] && echo spin\n", 0755);
    write (bins + "/hyprctl", "#!/bin/sh\nexit 1\n", 0755);
    string[] here = {self, "--fetch-in", pc};
    var path = @"PATH=$bins:/usr/bin";
    var r = run (here, with_env (env, {path}), tree, 20);
    string[] missing = {};
    foreach (var want in new string[] {"Uptime: 1 day 2 h", "Packages: 3 · 1 from the AUR", "Device: ACME",
                                       "Graphics: Intel Iris Xe Graphics", "Graphics: NVIDIA GeForce RTX 3050 Ti",
                                       "Memory: 12.0 GiB of 16.0 GiB in use", "Storage: Not mounted"})
        if (!(@"\n$want\n" in r.out_text))
            missing += want;
    check ("fetch: the uptime, the packages and those from the AUR, the device, the graphics, the memory and the drives",
           r.status == 0 && missing.length == 0 && !("Battery" in r.out_text) && !("O.E.M" in r.out_text),
           listed (missing) + " " + tail (r.out_text, 400));
    write (bins + "/pacman", "#!/bin/sh\nexit 1\n", 0755);
    var bat = pc + "/sys/class/power_supply/BAT0";
    write (bat + "/type", "Battery\n");
    write (bat + "/capacity", "57\n");
    write (bat + "/status", "Discharging\n");
    r = run (here, with_env (env, {path}), tree, 20);
    check ("fetch: with none from the AUR, the packages' number alone; a battery and what it's doing",
           "\nPackages: 3\n" in r.out_text && "\nBattery: 57% · on battery\n" in r.out_text, tail (r.out_text, 400));

    // 22 cells for the mug and its gap, 18 for the labels: from 64 columns on there's room for both
    const string[] PICTURE = {
        "▄███▄▄███▄        ",
        "▀████████▀        ",
        "  ▀████▀          ",
        "    ▀▀            ",
        "██████████████▄▄  ",
        "██████████████▀▀██",
        "██████████████  ██",
        "▀███████████████▀▀",
        " ▀▀████████▀▀     "
    };
    write (pc + "/sys/class/dmi/id/product_name", "Nineteen letters: x\n");   // with its maker: 24, and the room is 23
    var env_in = with_env (term_env, {path});
    var both = in_terminal (here, env_in, tree, 64);
    var rows = plain_lines (both);
    string[] off = {};
    for (var i = 0; i < PICTURE.length; i++)
        if (i >= rows.length || !(rows[i] + string.nfill (22, ' ')).has_prefix (PICTURE[i] + "    "))
            off += i < rows.length ? rows[i] : "(none)";
    check ("fetch: from 64 columns on, the mug, each cell of it, four spaces from the facts", off.length == 0, listed (off));
    var coloured = lines_of (both);
    check ("fetch: the mug's heart is magenta, its cup accent",
           coloured.length > 8 && coloured[0].has_prefix (heart + "▄") && coloured[8].has_prefix (" " + cup + "▀"),
           coloured.length > 8 ? coloured[0].escape () + " / " + coloured[8].escape () : tail (both));
    check ("fetch: a value a cell too long is cut with …, and nothing follows the last fact",
           "Device            ACME Nineteen letters:…\r\n" in string.joinv ("\r\n", rows) + "\r\n"
           && rows.length > 0 && rows[rows.length - 1].contains ("Battery") && widest (both) <= 64, listed (rows));
    write (pc + "/sys/class/dmi/id/product_name", "Eighteen letters:x\n");   // 23 with its maker
    rows = plain_lines (in_terminal (here, env_in, tree, 64));
    check ("fetch: a value that just fits is whole", "Device            ACME Eighteen letters:x" in string.joinv ("\n", rows),
           listed (rows));
    FileUtils.unlink (pc + "/sys/class/dmi/id/product_name");
    rows = plain_lines (in_terminal (here, env_in, tree, 64));
    check ("fetch: a firmware that names only the maker: the maker", "Device            ACME" in string.joinv ("\n", rows), listed (rows));
    write (pc + "/sys/class/dmi/id/product_name", "Eighteen letters:x\n");
    check ("fetch: at 63 columns, the facts alone", !any_mug (in_terminal (here, env_in, tree, 63)));
}

// ── Super + E (hypr/scripts/file-manager.vala) ──

string[] app (string name) {   // Exec, Categories, more
    switch (name) {
        case "kitty-open":
            return {"kitty +open %U", "System;TerminalEmulator;", ""};
        case "org.kde.dolphin":
            return {"dolphin %u", "Qt;KDE;System;FileTools;FileManager;", ""};
        case "thunar":
            return {"thunar %F", "System;FileTools;FileManager;", ""};
        case "hyppuccin-files":   // as install.sh writes it: no FileManager
            return {"kitty --class files -e files %f", "Utility;", ""};
        default:   // yazi
            return {"yazi %u", "Utility;Core;System;FileTools;FileManager;ConsoleOnly;", "Terminal=true\n"};
    }
}

void file_manager () {
    var base_dir = tmp + "/files";
    var bins = base_dir + "/bin";
    var calls = base_dir + "/calls.log";
    foreach (var name in new string[] {"kitty", "notify-send", "dolphin", "thunar", "yazi"})   // each says how it was run
        write (@"$bins/$name", @"#!/bin/sh\necho \"$name $$*\" >> \"$calls\"\n", 0755);
    string[,] cases = {   // check, installed apps, default for folders, what runs: start of the line
        {"with no file manager, a notification says so, and stderr and exit status 1", "kitty-open", "", "notify-send -a File manager"},
        {"opens dolphin, not kitty (which opens folders too)", "kitty-open org.kde.dolphin", "", "dolphin HOME"},
        {"a file manager for the terminal opens in kitty, at home", "kitty-open yazi", "", "kitty --directory HOME -e yazi"},
        {"your default for folders comes first", "org.kde.dolphin thunar", "thunar", "thunar HOME"},
        {"never kitty, even as the default for folders", "kitty-open thunar", "kitty-open", "thunar HOME"},
        {"Files, once it's your default for folders (Settings → Default apps)", "kitty-open hyppuccin-files",
         "hyppuccin-files", "kitty --class files -e files HOME"},
        {"Files by itself, as it comes: kitty opens folders too", "hyppuccin-files", "", "kitty --class files -e files HOME"},
        {"another file manager you chose, with Files there", "hyppuccin-files thunar", "thunar", "thunar HOME"}
    };
    for (var i = 0; i < cases.length[0]; i++) {
        var c = @"$base_dir/case-$i";
        var home = c + "/home";
        var apps_dir = c + "/share/applications";
        var config = c + "/config";
        var empty = c + "/empty";
        foreach (var d in new string[] {home, apps_dir, config, empty})
            DirUtils.create_with_parents (d, 0755);
        foreach (var a in cases[i, 1].split (" ")) {
            var how = app (a);
            write (@"$apps_dir/$a.desktop", @"[Desktop Entry]\nType=Application\nName=$a\nExec=$(how[0])\n"
                   + @"Categories=$(how[1])\nMimeType=inode/directory;\n" + how[2]);
        }
        if ("hyppuccin-files" in cases[i, 1])   // as update-desktop-database writes it: install.sh runs it
            write (@"$apps_dir/mimeinfo.cache", "[MIME Cache]\ninode/directory=hyppuccin-files.desktop;\n");
        if (cases[i, 2] != "")
            write (config + "/mimeapps.list", @"[Default Applications]\ninode/directory=$(cases[i, 2]).desktop\n");
        FileUtils.unlink (calls);
        string[] env = {@"PATH=$bins:/usr/bin", "HOME=" + home, "LANG=C.UTF-8", "XDG_DATA_HOME=" + empty,
                        @"XDG_DATA_DIRS=$c/share", "XDG_CONFIG_HOME=" + config, "XDG_CONFIG_DIRS=" + empty};
        var r = run ({tree + "/bin/file-manager"}, env, null, 30);
        for (var t = 0; t < 60; t++) {   // an app starts in the background
            if (read (calls).strip () != "")
                break;
            Thread.usleep (50000);
        }
        var ran = read (calls).strip ();
        // none installed is a problem: stderr and exit status 1 say it too (DESIGN.md → Programs)
        var want = cases[i, 3];
        var problem = want.has_prefix ("notify-send");
        var said = !problem || "no file manager chosen" in r.err_text;
        check (cases[i, 0], r.status == (problem ? 1 : 0) && said && ran.has_prefix (want.replace ("HOME", home)),
               "exit %d, ran: %s %s".printf (r.status, ran != "" ? ran : "nothing", tail (r.err_text)));
    }
}

// ── About → Storage (tools/sysinfo.vala) ──

/* About → Storage (and hyppuccin fetch) names the disk under an encrypted (LUKS) or LVM
 * root: a stand-in /sys/class/block, LVM in LUKS on nvme0n1p2. */
void about_disks () {
    var fake = tmp + "/about/sys/class/block";
    var part = fake + "/devices/nvme0n1/nvme0n1p2";
    write (part + "/partition", "2\n");
    FileUtils.symlink (fake + "/devices/nvme0n1", fake + "/nvme0n1");
    FileUtils.symlink (part, fake + "/nvme0n1p2");
    string[,] dms = {{"dm-0", "nvme0n1p2"}, {"dm-1", "dm-0"}};   // LUKS on the partition, LVM in LUKS
    for (var i = 0; i < 2; i++) {
        DirUtils.create_with_parents (@"$fake/$(dms[i, 0])/slaves", 0755);
        FileUtils.symlink (@"$fake/$(dms[i, 1])", @"$fake/$(dms[i, 0])/slaves/$(dms[i, 1])");
    }
    Sysinfo.FS_ROOT = tmp + "/about";
    string[] said = {};
    foreach (var dev in new string[] {"/dev/dm-1", "/dev/dm-0", "/dev/nvme0n1p2"}) {
        var disks = new GenericArray<string> ();
        foreach (var d in Sysinfo.disks_of (dev))
            disks.add ("'%s'".printf (d));
        disks.sort (strcmp);
        said += "[" + string.joinv (", ", disks.data) + "]";
    }
    Sysinfo.FS_ROOT = null;
    var out_text = string.joinv (" ", said);
    check ("About → Storage finds the disk under LUKS and LVM", out_text == "['nvme0n1'] ['nvme0n1'] ['nvme0n1']",
           out_text);
}

// ── the emoji list (tools/emoji.vala) ──

string hex_points (string e) {
    string[] cps = {};
    unichar c;
    for (int i = 0; e.get_next_char (ref i, out c);)
        cps += "%04X".printf (c);
    return string.joinv (" ", cps);
}

/* Unicode's data as stand-ins, made from the shipped list: written again, the list comes
 * out as it is, byte for byte (its emoji, groups, names, keywords and licence). */
void emoji () {
    var shipped = read (tree + "/desktop/emoji.txt");
    var lines = lines_of (shipped);
    var at = 3;   // after the two lines that say what it is, and "#"
    string[] licence = {};
    for (; at < lines.length && (lines[at] == "#" || lines[at].has_prefix ("# ")); at++)
        licence += lines[at] == "#" ? "" : lines[at].substring (2);
    MatchInfo m;
    var version = matches ("Emoji (\\S+), with keywords", lines.length > 0 ? lines[0] : "", out m) ? m.fetch (1) : "?";
    var test = new StringBuilder ("# emoji-test.txt\n# Date: 2025-08-04\n# Version: " + version + "\n#\n");
    var notes = new StringBuilder ();
    var derived = new StringBuilder ();
    var rows = new HashTable<string, bool> (str_hash, str_equal);
    for (var i = at; i < lines.length; i++)
        rows[lines[i].split ("\t")[0]] = true;
    string group = null, sub = null;
    var n = 0;
    for (var i = at; i < lines.length; i++, n++) {
        var f = lines[i].split ("\t");
        if (f.length != 5) {
            check ("the shipped emoji list has five fields a line", false, lines[i]);
            return;
        }
        if (f[1] != group) {
            test.append (@"\n# group: $(f[1])\n");
            group = f[1];
        }
        if (f[2] != sub) {
            test.append (@"\n# subgroup: $(f[2]) \n");
            sub = f[2];
        }
        var cps = hex_points (f[0]);
        var end = n == 10 ? "\x1c" : n == 11 ? "\u2028" : "\n";   // Unicode has more than one line end
        test.append ("%-40s; fully-qualified     # %s E%d.%d %s".printf (cps, f[0], 1 + n % 15, n % 2, f[3]) + end);
        if ("\uFE0F" in f[0])   // what the list leaves out
            test.append ("%-40s; unqualified         # %s E1.0 %s\n".printf (
                hex_points (f[0].replace ("\uFE0F", "")), f[0].replace ("\uFE0F", ""), f[3]));
        if (n % 97 == 0)
            test.append ("%-40s; component           # %s E1.0 %s\n".printf (cps, f[0], f[3]));
        if (f[4] == "")
            continue;
        var cp = f[0];
        var bare = cp.replace ("\uFE0F", "");
        if (n % 3 == 0 && !rows.contains (bare)) {   // CLDR leaves FE0F out
            cp = bare;
            rows[bare] = true;
        }
        unowned StringBuilder into = n % 2 == 1 ? notes : derived;   // en.xml is read first
        var spoken = @"\t\t<annotation cp=\"$(Markup.escape_text (cp))\" type=\"tts\">$(Markup.escape_text (f[3]))</annotation>\n";
        if (n % 5 == 0)   // the name read out loud isn't a keyword, wherever it stands
            into.append (spoken);
        into.append (@"\t\t<annotation cp=\"$(Markup.escape_text (cp))\">$(Markup.escape_text (f[4]))</annotation>\n");
        if (n % 5 != 0)
            into.append (spoken);
        if (n % 50 == 0) {   // again, later in the file and in the file read after it: the first one wins
            var again = @"\t\t<annotation cp=\"$(Markup.escape_text (cp))\">other &amp; words | x</annotation>\n";
            into.append (again);
            derived.append (again);
        }
    }
    test.append ("\n#EOF\n");
    var head = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n<!DOCTYPE ldml SYSTEM \"../../common/dtd/ldml.dtd\">\n"
               + "<!-- Copyright © 1991-2025 Unicode, Inc. -->\n<ldml>\n\t<identity>\n\t\t<version number=\"$Revision$\"/>\n"
               + "\t\t<language type=\"en\"/>\n\t</identity>\n\t<annotations>\n";
    var foot = "\t</annotations>\n</ldml>\n";
    var inputs = tmp + "/emoji-in";
    write (inputs + "/emoji-test.txt", test.str);
    write (inputs + "/en.xml", head + notes.str + foot);
    write (inputs + "/en-derived.xml", head + derived.str + foot);
    write (inputs + "/license.txt", "\n\n" + string.joinv ("\n", licence) + "\n   \n\n");
    var root = tmp + "/emoji-root";
    DirUtils.create_with_parents (root + "/desktop", 0755);
    var env = with_env (Environ.get (), {"HYPPUCCIN_ROOT=" + root});
    string[] args = {tree + "/bin/emoji", inputs + "/emoji-test.txt", inputs + "/en.xml", inputs + "/en-derived.xml",
                     inputs + "/license.txt"};
    var r = run (args, env, root);
    var written = read (root + "/desktop/emoji.txt");
    var first_off = "";
    var a = lines_of (written);
    for (var i = 0; i < int.max (a.length, lines.length); i++)
        if (i >= a.length || i >= lines.length || a[i] != lines[i]) {
            first_off = "line %d: %s".printf (i + 1, i < a.length ? a[i] : "(none)");
            break;
        }
    check ("emoji: from Unicode's data, the list as shipped: every emoji, its group, name and keywords, the licence",
           r.status == 0 && r.err_text == "" && lines.length > 3000 && written == shipped,
           "exit %d %s %s".printf (r.status, first_off, tail (r.err_text)));
    // a wrong file: said, and the list as it was
    write (root + "/desktop/emoji.txt", "kept\n");
    write (inputs + "/short.txt", "# Version: 1.0\n# group: G\n# subgroup: S\n"
           + "1F600 ; fully-qualified # 😀 E1.0 grinning face\n1F525 ; fully-qualified # 🔥 E1.0 fire\n");
    args[1] = inputs + "/short.txt";
    r = run (args, env, root);
    check ("emoji: a file with too few emoji is said, exit 1, the list left as it was",
           r.status == 1 && r.err_text == @"emoji: only 2 emoji in $inputs/short.txt. Is it emoji-test.txt?\n"
           && read (root + "/desktop/emoji.txt") == "kept\n", "exit %d %s".printf (r.status, tail (r.err_text)));
    // a disk with no room (here: files of at most 1 block): said, and the list as it was
    args[1] = inputs + "/emoji-test.txt";
    string[] full = {"sh", "-c", "trap '' XFSZ; ulimit -f 1; exec \"$@\"", "sh"};
    foreach (var arg in args)
        full += arg;
    r = run (full, env, root);
    check ("emoji: a list that can't be written whole is said, exit 1, the old one left as it was",
           r.status == 1 && r.out_text == "" && r.err_text.has_prefix ("emoji: couldn't write ")
           && read (root + "/desktop/emoji.txt") == "kept\n" && listdir (root + "/desktop").length == 1,
           "exit %d %s %s".printf (r.status, r.out_text, tail (r.err_text)));
    // annotations that don't read, or hold no keywords: said, with the file's name
    write (inputs + "/broken.xml", "<ldml><annotations>");
    args[3] = inputs + "/broken.xml";
    r = run (args, env, root);
    check ("emoji: annotations that don't read are said with their file, exit 1",
           r.status == 1 && r.err_text.has_prefix (@"emoji: $inputs/broken.xml: ")
           && read (root + "/desktop/emoji.txt") == "kept\n", "exit %d %s".printf (r.status, tail (r.err_text)));
    write (inputs + "/empty.xml", "<ldml><annotations></annotations></ldml>");
    args[3] = inputs + "/empty.xml";
    r = run (args, env, root);
    check ("emoji: a file with no annotations is said, exit 1, the list left as it was",
           r.status == 1 && r.err_text == @"emoji: no keywords in $inputs/empty.xml. Is it CLDR's en.xml?\n"
           && read (root + "/desktop/emoji.txt") == "kept\n", "exit %d %s".printf (r.status, tail (r.err_text)));
    var h = run ({tree + "/bin/emoji", "--help"}, env, root);
    var u = run ({tree + "/bin/emoji", "--no-such-option"}, env, root);
    check ("emoji: --help prints how to use it; a mistake in the arguments says so on stderr, exit 2 (Programs)",
           h.status == 0 && h.out_text.has_prefix ("emoji writes the emoji menu's list") && u.status == 2
           && u.err_text.has_prefix ("usage: emoji ") && u.out_text == ""
           && read (root + "/desktop/emoji.txt") == "kept\n", @"exit $(h.status), $(u.status)");
}

// ── the boot splash's images (plymouth/build.vala) ──

/* The colour of a PNG's pixel, "#rrggbb", or why there's none. */
string pixel (string path, int x, int y, out int w, out int h) {
    w = h = 0;
    try {
        var p = new Gdk.Pixbuf.from_file (path);
        w = p.width;
        h = p.height;
        if (x >= w || y >= h)
            return "outside";
        unowned uint8[] px = p.get_pixels_with_length ();
        var at = y * p.rowstride + x * p.n_channels;
        return "#%02x%02x%02x".printf (px[at], px[at + 1], px[at + 2]);
    } catch (Error e) {
        return e.message;
    }
}

/* Every image plymouth-build draws under root, each with its checksum. */
string images_in (string root) {
    var b = new StringBuilder ();
    var paths = new GenericArray<string> ();
    foreach (var n in listdir (root + "/plymouth/rice"))
        paths.add (root + "/plymouth/rice/" + n);
    paths.add (root + "/hypr/lock-mug.png");
    foreach (var p in paths) {
        uint8[] data = {};
        try {
            FileUtils.get_data (p, out data);
        } catch (FileError e) {
        }
        b.append (p + " " + Checksum.compute_for_data (ChecksumType.SHA256, data) + "\n");
    }
    return b.str;
}

void plymouth () {
    if (Environment.find_program_in_path ("rsvg-convert") == null) {
        check ("plymouth: rsvg-convert, which draws the images, is installed", false, "librsvg isn't installed");
        return;
    }
    // a project of the test's own: the copy's rice.toml, themes and mug
    var root = tmp + "/plymouth-root";
    write (root + "/rice.toml", read (tree + "/rice.toml"));
    foreach (var t in listdir (tree + "/themes"))
        if (t.has_suffix (".toml"))
            write (@"$root/themes/$t", read (@"$tree/themes/$t"));
    write (root + "/desktop/mug.svg", read (tree + "/desktop/mug.svg"));
    write (root + "/plymouth/rice/old.png", "an image from before");
    DirUtils.create_with_parents (root + "/hypr", 0755);
    var env = with_env (Environ.get (), {"HYPPUCCIN_ROOT=" + root});
    var r = run ({tree + "/bin/plymouth-build"}, env, root, 120);
    string theme = "";
    string accent = "", field = "";
    try {
        theme = Toml.load (root + "/rice.toml").get_object ().get_string_member ("theme");
        var colors = Toml.load (@"$root/themes/$theme.toml").get_object ().get_object_member ("colors");
        accent = colors.get_string_member ("accent").down ();
        field = colors.get_string_member ("field").down ();
    } catch (Error e) {
    }
    var images = listdir (root + "/plymouth/rice");
    check ("plymouth: draws the boot splash's 75 images from the theme, and none from before",
           r.status == 0 && r.out_text == @"plymouth-build: drew 75 images ($theme)\n" && images.length == 75
           && !("old.png" in images), "exit %d: %s %s".printf (r.status, r.out_text.strip (), tail (r.err_text)));
    string[] off = {};
    int w, h;
    string[,] sizes = {{"logo.png", "240", "196"}, {"spin-00.png", "118", "24"}, {"spin-71.png", "118", "24"},
                       {"entry.png", "300", "44"}, {"bullet.png", "10", "10"}};
    for (var i = 0; i < sizes.length[0]; i++) {
        pixel (@"$root/plymouth/rice/$(sizes[i, 0])", 0, 0, out w, out h);
        if (@"$w" != sizes[i, 1] || @"$h" != sizes[i, 2])
            off += @"$(sizes[i, 0]) $(w)×$h";
    }
    pixel (root + "/hypr/lock-mug.png", 0, 0, out w, out h);
    if (w != 177 || h != 192)
        off += @"lock-mug.png $(w)×$h";
    var bullet = pixel (root + "/plymouth/rice/bullet.png", 5, 5, out w, out h);
    var entry = pixel (root + "/plymouth/rice/entry.png", 150, 22, out w, out h);
    if (bullet != accent)
        off += @"bullet $bullet, not $accent";
    if (entry != field)
        off += @"entry $entry, not $field";
    check ("plymouth: each image its size, the lock screen's mug too, in the theme's colours", off.length == 0,
           listed (off));
    write (root + "/rice.toml", read (root + "/rice.toml").replace ("[font]\n", "[font]\nui = \"R&D <Sans>\"\n# "));
    var odd = run ({tree + "/bin/plymouth-build"}, env, root, 120);
    check ("plymouth: a font whose name has an & or a < in it", odd.status == 0, "exit %d %s".printf (odd.status, tail (odd.err_text)));
    write (root + "/rice.toml", read (tree + "/rice.toml"));
    var h_run = run ({tree + "/bin/plymouth-build", "--help"}, env, root);
    var u = run ({tree + "/bin/plymouth-build", "--no-such-option"}, env, root);
    check ("plymouth: --help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)",
           h_run.status == 0 && h_run.out_text.has_prefix ("plymouth-build draws the boot splash") && u.status == 2
           && u.err_text == "plymouth-build: it takes no arguments. See plymouth-build --help.\n" && u.out_text == "",
           @"exit $(h_run.status), $(u.status)");
    write (root + "/rice.toml", read (root + "/rice.toml").replace (@"theme = \"$theme\"", "theme = \"no-such-theme\""));
    var themes = 0;
    foreach (var t in listdir (root + "/themes"))
        if (t.has_suffix (".toml"))
            themes++;
    r = run ({tree + "/bin/plymouth-build"}, env, root);
    check ("plymouth: a theme that isn't there is said, and where to find one, exit 1",
           r.status == 1 && r.err_text == @"plymouth-build: there's no theme 'no-such-theme'. rice theme lists the $themes there are.\n",
           "exit %d %s".printf (r.status, tail (r.err_text)));
    var lead = read (tree + "/rice.toml");
    write (root + "/rice.toml", "theme = no-such-theme\n");
    r = run ({tree + "/bin/plymouth-build"}, env, root);
    check ("plymouth: a rice.toml that doesn't read: the line, what's wrong and what to do, exit 1",
           r.status == 1 && r.err_text == "plymouth-build: rice.toml, line 1: a value TOML can't read (text needs quotes). "
           + "Fix it, then try again.\n", "exit %d %s".printf (r.status, tail (r.err_text)));
    write (root + "/rice.toml", lead);
    r = run ({tree + "/bin/plymouth-build"}, with_env (env, {"PATH=" + root + "/no-programs-here"}), root);
    check ("plymouth: without rsvg-convert, says which package it comes with, exit 1",
           r.status == 1 && r.err_text == "plymouth-build: couldn't draw the images: rsvg-convert isn't installed. "
           + "Install the librsvg package, then try again.\n", "exit %d %s".printf (r.status, tail (r.err_text)));
    // what a run that was killed left goes with the next one
    write (root + "/plymouth/rice/.new-abc123/spin-00.png", "half");
    run ({tree + "/bin/plymouth-build"}, env, root, 120);
    check ("plymouth: what a run that was killed left goes with the next one",
           !FileUtils.test (root + "/plymouth/rice/.new-abc123", FileTest.EXISTS) && listdir (root + "/plymouth/rice").length == 75,
           "%d left".printf (listdir (root + "/plymouth/rice").length));
    plymouth_drawings (root, theme, lead);
    // drawing fails: the images from before stay as they were
    var before = images_in (root);
    r = run ({tree + "/bin/plymouth-build"}, with_env (env, {"PATH=" + root + "/no-programs-here"}), root);
    check ("plymouth: without rsvg-convert, the images from before stay",
           r.status == 1 && images_in (root) == before && listdir (root + "/plymouth/rice").length == 75,
           "%d left".printf (listdir (root + "/plymouth/rice").length));
    write (root + "/rice.toml", lead.replace (@"theme = \"$theme\"", "theme = \"gruvbox-dark\""));   // other colours
    write (root + "/path/rsvg-convert", "#!/bin/sh\ncase \"$*\" in *lock-mug.png*) exit 3 ;; esac\n"
           + "exec '%s' \"$@\"\n".printf (Environment.find_program_in_path ("rsvg-convert")), 0755);
    r = run ({tree + "/bin/plymouth-build"}, with_env (env, {@"PATH=$root/path:" + Environment.get_variable ("PATH")}),
             root, 120);
    check ("plymouth: when the last image can't be drawn, all from before stay, and nothing half done",
           r.status == 1 && "exit status 3" in r.err_text && images_in (root) == before
           && listdir (root + "/plymouth/rice").length == 75,
           "exit %d %s, %d left".printf (r.status, tail (r.err_text), listdir (root + "/plymouth/rice").length));
}

/* What it hands rsvg-convert, by a stand-in that keeps the drawing instead of drawing it, and
 * what it says of a theme or a mug it can't draw from. The project is as it was after. */
void plymouth_drawings (string root, string theme, string lead) {
    var bins = root + "/keeps";
    write (bins + "/rsvg-convert", "#!/bin/sh\nexec cat > \"$6\"\n", 0755);   // -w W -h H -o FILE
    var env = with_env (Environ.get (), {"HYPPUCCIN_ROOT=" + root, @"PATH=$bins:/usr/bin"});
    string[] argv = {tree + "/bin/plymouth-build"};
    string[] off = {};
    foreach (var radius in new string[] {"4", "4.25"}) {
        try {
            write (root + "/rice.toml", new Regex ("^radius\\s*=\\s*[\\d.]+", RegexCompileFlags.MULTILINE)
                   .replace (lead, -1, 0, "radius = " + radius));
        } catch (RegexError e) {
        }
        var r = run (argv, env, root, 60);
        var entry = read (root + "/plymouth/rice/entry.png");
        if (r.status != 0 || !(@"width=\"299\" height=\"43\" rx=\"$radius\"" in entry))
            off += entry + tail (r.err_text);
    }
    check ("plymouth: the password's field has rice.toml's radius, a fraction too, and its outline inside the picture",
           off.length == 0, listed (off));
    var spin = read (root + "/plymouth/rice/spin-00.png");
    check ("plymouth: the first dot rests a pixel above the bottom", "<circle cx=\"5.00\" cy=\"18.00\" r=\"5.0\"" in spin,
           spin);
    var themes = @"$root/themes/$theme.toml";
    var colours = read (themes);
    off = {};
    string[,] wrong = {{"\"red\"", "'red'"}, {"5", "5"}, {"[\"red\"]", "[…]"}, {"{r = 1}", "{…}"}};
    for (var i = 0; i < wrong.length[0]; i++) {
        try {
            write (themes, new Regex ("^accent(\\s*)=.*$", RegexCompileFlags.MULTILINE)
                   .replace_literal (colours, -1, 0, "accent = " + wrong[i, 0]));
        } catch (RegexError e) {
        }
        var r = run (argv, env, root, 60);
        if (r.status != 1 || r.err_text != @"plymouth-build: $theme.toml: accent = $(wrong[i, 1]) isn't a #rrggbb colour. "
                                          + @"Fix it in themes/$theme.toml, then try again.\n")
            off += "exit %d %s".printf (r.status, tail (r.err_text));
    }
    write (themes, colours);
    check ("plymouth: a colour that isn't one is said as it's written, exit 1", off.length == 0, listed (off));
    off = {};
    string[] broken = {"colors = 5\n", @"plymouth-build: $theme.toml: colors = 5 isn't a [colors] section. Fix it in themes/$theme.toml, then try again.\n",
                       "[colors]\nred = \"#" + "ff0000\"\n", @"plymouth-build: themes/$theme.toml has no accent colour. Add it, then try again.\n"};
    for (var i = 0; i < broken.length; i += 2) {
        write (themes, broken[i]);
        var half = run (argv, env, root, 60);
        if (half.status != 1 || half.err_text != broken[i + 1])
            off += "exit %d %s".printf (half.status, tail (half.err_text));
    }
    write (themes, colours);
    check ("plymouth: a theme without the colours it draws with isn't drawn: which one, and what to do, exit 1", off.length == 0, listed (off));
    write (bins + "/rsvg-convert", "#!/bin/sh\ncat > /dev/null\necho 'No space left on device.' >&2\nexit 1\n", 0755);
    var full = run (argv, env, root, 60);
    check ("plymouth: when a picture can't be drawn, rsvg-convert's own reason is said, exit 1",
           full.status == 1 && full.err_text.has_suffix ("rsvg-convert couldn't draw it: No space left on device. Fix that, then try again.\n"),
           "exit %d %s".printf (full.status, tail (full.err_text)));
    write (bins + "/rsvg-convert", "#!/bin/sh\nexec cat > \"$6\"\n", 0755);
    write (root + "/rice.toml", lead.replace (@"theme = \"$theme\"", "theme = \"a\\u0001b\""));
    var r = run (argv, env, root, 60);
    check ("plymouth: what can't be seen in a theme's name is spelt out",
           r.status == 1 && r.err_text.has_prefix ("plymouth-build: there's no theme 'a\\x01b'. "), tail (r.err_text));
    write (root + "/rice.toml", lead);
    var mug = read (root + "/desktop/mug.svg");
    FileUtils.unlink (root + "/desktop/mug.svg");
    r = run (argv, env, root, 60);
    check ("plymouth: a mug that isn't there is said, and what to do, exit 1",
           r.status == 1 && r.err_text.has_prefix ("plymouth-build: couldn't read ")
           && r.err_text.has_suffix ("desktop/mug.svg (no such file or directory). Fix that, then try again.\n"),
           "exit %d %s".printf (r.status, tail (r.err_text)));
    write (root + "/desktop/mug.svg", mug);
    run (argv, with_env (Environ.get (), {"HYPPUCCIN_ROOT=" + root}), root, 120);   // the real images again
}

// ── notesdir (hypr/scripts/notesdir.vala) ──

void notesdir () {
    var root = tmp + "/notesdir-root";
    var env = with_env (Environ.get (), {"HYPPUCCIN_ROOT=" + root});
    write (root + "/rice.toml", "[notes]\nfolder = \"/somewhere/Mine\"\n");
    var r = run ({tree + "/bin/notesdir"}, env, root);
    check ("notesdir: prints the notes folder rice.toml names", r.status == 0 && r.out_text == "/somewhere/Mine\n",
           "exit %d %s %s".printf (r.status, r.out_text, tail (r.err_text)));
    // what's written there, HOME, and the folder it is
    string[,] folders = {{"~/Mine", "/home/x", "/home/x/Mine"}, {"~", "/home/x", "/home/x"}, {"~/Mine", "/home/x/", "/home/x/Mine"},
                         {"~/Mine", "/", "/Mine"}, {"~", "/", "/"}, {"", "/home/x", "/home/x/Notes"},
                         {"~root/a/b", "/home/x", "/root/a/b"}, {"~nobody-here/a", "/home/x", "~nobody-here/a"},
                         {"$HOME/${WHERE}/$WHERE_ELSE", "/home/x", "/home/x/my notes/$WHERE_ELSE"}, {"/a/${}/$é", "/home/x", "/a/${}/$é"}};
    string[] wrong = {};
    for (var i = 0; i < folders.length[0]; i++) {
        write (root + "/rice.toml", "[notes]\nfolder = \"%s\"\n".printf (folders[i, 0]));
        r = run ({tree + "/bin/notesdir"}, Environ.unset_variable (with_env (env, {"HOME=" + folders[i, 1], "WHERE=my notes"}), "WHERE_ELSE"), root);
        if (r.out_text != folders[i, 2] + "\n")
            wrong += "%s: %s".printf (folders[i, 0], r.out_text.strip ());
    }
    foreach (var text in new string[] {"", "[notes]\n", "[notes]\nfolder = 3\n"}) {
        write (root + "/rice.toml", text);
        r = run ({tree + "/bin/notesdir"}, with_env (env, {"HOME=/home/x"}), root);
        if (r.out_text != "/home/x/Notes\n")
            wrong += "%s: %s".printf (text.escape (), r.out_text.strip ());
    }
    r = run ({tree + "/bin/notesdir", "--help"}, env, root);
    check ("notesdir: ~, ~USER and $VARIABLES filled in, what isn't there left as it is, and ~/Notes when it's unset",
           wrong.length == 0 && r.out_text.has_prefix ("notesdir prints the notes folder"), listed (wrong));
    write (root + "/rice.toml", "[notes]\nfolder = nope\n");
    r = run ({tree + "/bin/notesdir"}, env, root);
    check ("notesdir: a rice.toml that doesn't read: the line, what's wrong and what to do, exit 1",
           r.status == 1 && r.out_text == "" && r.err_text == "notesdir: rice.toml, line 2: a value TOML can't read "
           + "(text needs quotes). Fix it, then try again.\n", "exit %d %s".printf (r.status, tail (r.err_text)));
}

// ── xallow (plymouth/xallow.vala) ──

void xallow () {
    string[] off = {};
    foreach (var args in new string[] {"", "add", "bogus user", "add a b", "--nope"}) {   // split at spaces
        string[] argv = {tree + "/bin/xallow"};
        foreach (var a in args.split (" "))
            if (a != "")
                argv += a;
        var r = run (argv, with_env (Environ.get (), {"DISPLAY=:4242"}));
        if (!(r.status == 2 && r.err_text == "usage: xallow add|remove USER\n" && r.out_text == ""))
            off += args + @" → $(r.status)";
    }
    check ("xallow: a mistake in the arguments says how to use it, exit 2 (Programs)", off.length == 0, listed (off));
    var h = run ({tree + "/bin/xallow", "--help"}, Environ.get ());
    check ("xallow: --help says how to use it on stdout, exit 0 (Programs)",
           h.status == 0 && h.out_text.has_prefix ("xallow lets ") && h.out_text.contains ("xallow add USER")
           && h.err_text == "", "%d %s".printf (h.status, tail (h.err_text)));
    var r = run ({tree + "/bin/xallow", "add", "nobody"}, with_env (Environ.get (), {"DISPLAY=nonsense"}));
    check ("xallow: a DISPLAY that names no display is said, exit 1",
           r.status == 1 && r.err_text == "xallow: DISPLAY=nonsense names no display.\n", tail (r.err_text));
    var sock = "/tmp/.X11-unix/X4242";
    if (!exists (sock)) {   // no X there: said, nothing else (it only tries to connect)
        r = run ({tree + "/bin/xallow", "add", "nobody"}, with_env (Environ.get (), {"DISPLAY=:4242.0"}));
        check ("xallow: no X to talk to is said, exit 1",
               r.status == 1 && r.err_text.has_prefix ("xallow: ") && r.out_text == "", tail (r.err_text));
    }
    if (!FileUtils.test ("/tmp/.X11-unix", FileTest.IS_DIR)) {
        stdout.puts ("# xallow: what it asks X isn't checked, as there's no /tmp/.X11-unix\n");
        return;
    }
    string[] said = {};
    string[] want = {};
    foreach (var mode in new string[] {"add", "remove"}) {
        int status = -1;
        said += asked_x (mode, 1, out status) + @" $status";
        // ChangeHosts (109), 0 to add or 1 to remove, 6 words; server-interpreted (5), 14 bytes,
        // "localuser", a zero, the name, up to a whole word; then GetInputFocus (43)
        want += "6d%s0600 05000e00 6c6f63616c75736572 00 67617374 0000 2b000100".printf (mode == "add" ? "00" : "01")
                .replace (" ", "") + " 0";
    }
    check ("xallow: add asks X to let the user in, remove to take that back, exit 0", same (said, want), listed (said));
    int refused = -1;
    asked_x ("add", 0, out refused);
    check ("xallow: X saying no is exit 1", refused == 1, @"exit $refused");
}

/* What `xallow MODE gast` asks of a stand-in X (after its setup), in hex, and its exit
 * status; answer: the first byte of the stand-in's reply (0: an error). */
string asked_x (string mode, uint8 answer, out int status) {
    var number = 100000 + (int) Posix.getpid ();   // no display has it
    var sock = @"/tmp/.X11-unix/X$number";
    status = -1;
    FileUtils.unlink (sock);
    try {
        var x = new Socket (SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
        x.bind (new UnixSocketAddress (sock), false);
        x.listen ();
        x.timeout = 20;
        var server = new Thread<string> ("x", () => {
            try {
                var c = x.accept ();
                c.timeout = 20;
                taken (c, 12);   // its setup
                c.send ({1, 0, 11, 0, 0, 0, 2, 0, 9, 9, 9, 9, 9, 9, 9, 9});   // welcome, and two words more
                var asked = taken (c, 28);
                var reply = new uint8[32];
                reply[0] = answer;
                reply[1] = 10;
                c.send (reply);
                return asked;
            } catch (Error e) {
                return e.message;
            }
        });
        var r = run ({tree + "/bin/xallow", mode, "gast"}, with_env (Environ.get (), {@"DISPLAY=:$number.0"}));
        status = r.status;
        FileUtils.unlink (sock);
        return server.join ();
    } catch (Error e) {
        FileUtils.unlink (sock);
        return e.message;
    }
}

/* n bytes from a socket (fewer when it closes), in hex. */
string taken (Socket c, int n) throws Error {
    var b = new StringBuilder ();
    var one = new uint8[1];
    for (var i = 0; i < n && c.receive (one) > 0; i++)
        b.append ("%02x".printf (one[0]));
    return b.str;
}

// ── ./test itself (tests/lib.vala, tests/runner.vala) ──

/* ./test to its last line, in a project of two check programs, scripts here; make and valac are
 * stand-ins, and there's no Hyprland, so Settings' groups are skipped. */
void the_runners_ending () {
    var root = tmp + "/small", bins = tmp + "/small-bin";
    foreach (var name in new string[] {"make", "valac"})
        write (@"$bins/$name", "#!/bin/sh\n", 0755);
    write (root + "/rice.toml", read (tree + "/rice.toml"));
    write (root + "/tests/bus.conf", read (tree + "/tests/bus.conf"));
    run ({"cp", "-a", tree + "/themes", root + "/themes"}, Environ.get (), tree, 20);
    run ({"install", "-D", Path.get_dirname (self) + "/runner", root + "/build/tests/runner"}, Environ.get (), tree, 20);
    var env = with_env (Environ.get (), {@"PATH=$bins:/usr/bin", @"XDG_STATE_HOME=$tmp/small-state", @"TMPDIR=$tmp"});
    env = Environ.unset_variable (env, "HYPRLAND_INSTANCE_SIGNATURE");
    env = Environ.unset_variable (env, "GITHUB_ACTIONS");
    var three = "update-test settings-test settings2-test";
    string[,] cases = {   // what happens | the tier | mk's programs | update-test | exit | said | not said
        {"where every check passes says All", "update", three, "echo 'PASS a'; echo END", "0", "All [0-9]+ checks passed", "skipped"},
        {"with groups skipped counts them, and doesn't say All", "settings", three, "", "0",
         "[0-9]+ checks passed, 2 groups skipped", "All [0-9]"},
        {"with a failed check exits 1 and says how many", "update", three, "printf 'FAIL a\\tx\\n'; echo END; exit 1", "1",
         "1 of [0-9]+ checks failed", "checks passed"},
        {"with a program whose line in mk is gone fails, though one built before is there", "update", "settings-test settings2-test",
         "echo 'PASS a'; echo END", "1", "no mk/", "checks passed"},
        {"with a check program in no tier names it", "update", three + " stray-test", "echo 'PASS a'; echo END", "1",
         "every check program is in a tier", "checks passed"}
    };
    for (var i = 0; i < cases.length[0]; i++) {
        var mk = "";
        var names = cases[i, 2].split (" ");
        foreach (var name in names) {
            mk += "$(eval $(call checks," + name + ",tests/" + name + ".vala,))\n";
            write (@"$root/build/tests/$name", "#!/bin/sh\necho 'PASS a'; echo END\n", 0755);
        }
        write (root + "/mk/small.mk", mk);
        write (root + "/build/tests/update-test", "#!/bin/sh\n" + cases[i, 3] + "\n", 0755);
        var r = run ({root + "/build/tests/runner", cases[i, 1]}, env, root, 60, true);
        check ("./test " + cases[i, 0], @"$(r.status)" == cases[i, 4] && Regex.match_simple (cases[i, 5], r.out_text)
               && !Regex.match_simple (cases[i, 6], r.out_text), @"exit $(r.status): " + tail (r.out_text, 600));
    }
    // rice.toml: on GitHub, a value that isn't its default is named
    var lead = read (tree + "/rice.toml");
    string[] shipped = {}, changed = {};
    try {
        shipped = Lib.not_as_shipped (tree);
        write (root + "/rice.toml", new Regex ("\nradius( *)= [0-9]+").replace (lead, -1, 0, "\nradius\\1= 99"));
        changed = Lib.not_as_shipped (root);
    } catch (GLib.Error e) {
        changed += e.message;
    }
    check ("./test tells a rice.toml that isn't as shipped", shipped.length == 0 && listed (changed) == listed ({"shape.radius = 99"}),
           listed (shipped) + " / " + listed (changed));
    foreach (var github in new bool[] {false, true}) {
        write (root + "/build/tests/update-test", "#!/bin/sh\necho 'PASS a'; echo END\n", 0755);
        var e = github ? with_env (env, {"GITHUB_ACTIONS=true"}) : env;
        var r = run ({root + "/build/tests/runner", "update"}, e, root, 60, true);
        check (github ? "…on GitHub that fails the run" : "…and yours, changed as you like, never does",
               ("rice.toml is shipped with every setting at its default" in r.out_text) == github
               && ("shape.radius = 99" in r.out_text) == github, tail (r.out_text, 600));
    }
}

/* What ./test makes of a check program that says this and ends so within limit s: its group. */
Lib.Group group_of (string script, double limit) {
    var g = new Lib.Group ("stand-in");
    var path = tmp + "/stand-in-test";
    write (path, "#!/bin/sh\n" + script, 0755);
    var cmd = Lib.installed ("dbus-run-session") ? Lib.OWN_BUS (tree) : new string[0];   // as the runner does
    cmd += path;
    Lib.program_checks (g, "stand-in", cmd, Environ.get (), limit);
    return g;
}

void the_runner () {
    string[,] cases = {   // what it does, its script, checks counted, how many failed
        {"passes", "echo 'PASS a'; echo 'PASS b'; echo END\n", "2", "0"},
        {"ends early, with nothing wrong", "echo 'PASS a'\n", "2", "1"},
        {"goes on after its last line", "echo 'PASS a'; echo END; echo 'PASS b'\n", "3", "1"},
        {"prints nothing", "echo END\n", "1", "1"},
        {"crashes after a check that passed", "echo 'PASS a'; kill -KILL $$\n", "2", "1"},
        {"crashes after a check that failed", "printf 'FAIL a\\tx\\n'; kill -KILL $$\n", "2", "2"},
        {"is still running when its time is up", "echo 'PASS a'; sleep 60\n", "2", "1"},
        {"exits 1 with no check failed", "echo 'PASS a'; echo END; exit 1\n", "2", "1"},
        {"leaves out a check whose text is null", "echo 'PASS a'; echo \"x-CRITICAL **: check: assertion 'detail != NULL' failed\" >&2; echo END\n", "2", "1"},
        {"prints a zero byte before a failure", "printf 'PASS a\\n\\000\\nFAIL b\\tx\\nEND\\n'\n", "2", "1"}
    };
    for (var i = 0; i < cases.length[0]; i++) {
        var g = group_of (cases[i, 1], "sleep" in cases[i, 1] ? 5 : 60);   // the rest end by themselves
        string[] seen = {};
        foreach (var r in g.results.data)
            seen += (r.ok ? "PASS " : "FAIL ") + r.name + " " + r.detail;
        check (@"./test, a check program that $(cases[i, 0])", @"$(g.results.length)" == cases[i, 2]
               && @"$(g.failed)" == cases[i, 3], listed (seen));
    }
    // no valac: nothing can run, and nothing passed (the runner of the copy, stopped before it builds)
    DirUtils.create_with_parents (tmp + "/runner/state", 0755);
    var r = run ({tree + "/build/tests/runner", "update"},
                 with_env (Environ.get (), {@"PATH=$tmp/no-programs-here", @"XDG_STATE_HOME=$tmp/runner/state",
                                            @"TMPDIR=$tmp/runner"}), tree, 60, true);
    check ("./test that could run no check doesn't say they passed, exit 1",
           r.status == 1 && "valac isn't installed" in r.out_text && !("passed" in r.out_text), tail (r.out_text));
}

// ── as hyppuccin doctor / fetch (this program again) ──

int as_program (string[] argv) {
    switch (argv[1]) {
        case "--doctor":
            Term.init ();
            return Doctor.run ();
        case "--doctor-step":
            Term.init ();
            switch (argv[2]) {
                case "bar":
                    Doctor.doctor_bar ();
                    break;
                case "drawers":
                    Doctor.doctor_drawers ();
                    break;
                case "rice":
                    Doctor.rice_check ();
                    break;
                case "hypr":
                    Doctor.doctor_hypr ();
                    break;
                default:
                    Doctor.doctor_scripts ();
                    break;
            }
            return 0;
        case "--fetch":
            return Fetch.run (argv[2:argv.length]);
        case "--fetch-in":   // on the stand-in computer in this folder
            Sysinfo.FS_ROOT = Gpu.FS_ROOT = Battery.FS_ROOT = argv[2];
            return Fetch.run ({});
        case "--stubborn":
            try {
                Doctor.first_line ("sh -c 'trap \"\" TERM; echo hi; sleep 9'", 5);
            } catch (Doctor.Failed e) {
            }
            return 0;
        default:   // --first-line
            var t = get_monotonic_time ();
            string? r;
            try {
                r = Doctor.first_line ("sh -c 'printf half; sleep 60'", 1);
            } catch (Doctor.Failed e) {
                r = "Failed";
            }
            char[] buf = new char[double.DTOSTR_BUF_SIZE];
            stdout.printf ("%s %s\n", r == null ? "None" : "'%s'".printf (r),
                           ((get_monotonic_time () - t) / 1e6).format (buf, "%.3f"));
            return 0;
    }
}

int main (string[] argv) {
    if (argv.length >= 2 && argv[1] in new string[] {"--doctor", "--doctor-step", "--fetch", "--fetch-in", "--first-line", "--stubborn"})
        return as_program (argv);
    if (argv.length < 2 || !FileUtils.test (argv[1] + "/rice.toml", FileTest.EXISTS)) {
        stderr.printf ("usage: tools3-test TREE (a scratch copy of the project, drawn and built)\n");
        return 2;
    }
    tree = argv[1].has_prefix ("/") ? argv[1] : Environment.get_current_dir () + "/" + argv[1];
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);   // Common.root (): the copy, never the live project
    try {
        self = FileUtils.read_link ("/proc/self/exe");
        tmp = DirUtils.make_tmp ("tools3-test-XXXXXX");
    } catch (FileError e) {
        stderr.printf ("tools3-test: %s\n", e.message);
        return 2;
    }
    doctor ();
    doctor_answers ();
    doctor_bar_step ();
    doctor_drawers_step ();
    doctor_scripts_step ();
    fetch ();
    file_manager ();
    about_disks ();
    emoji ();
    plymouth ();
    notesdir ();
    xallow ();
    the_runner ();
    the_runners_ending ();
    remove_tree (tmp);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
}
