/* The desktop's foundation's checks (common.vala, kit.vala, panel.vala, audio.vala),
 * for ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   kit-test TREE    TREE: a copy with its drawn kit.css and theme.ini (read only); on a
 *                    session bus of its own (dbus-run-session), after Hyprland took the
 *                    rule that hides the tests' windows
 *
 * Every window is the tests' kind (RICE_TEST_WINDOWS: class rice-test), but for the
 * drawer layers that are built to be measured and never shown. Commands come from
 * stand-ins first on PATH (hyprctl, pactl, sleeps under other names), so the real
 * desktop is never asked or changed; the bar's poke goes to stand-ins in folders of the
 * test's own. With KIT_TEST_PROBE set it's a probe instead, run by the checks. */

namespace KitChecks {

string tree;
string stand;          // the stand-in commands
string scratch;        // the test's own files
string real_hyprctl;   // Hyprland's, for read-only questions about the test's windows
int failed = 0;
void* main_thread;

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

void write (string path, string text, bool program = false) {
    try {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        FileUtils.set_contents (path, text);
        if (program)
            FileUtils.chmod (path, 0755);
    } catch (FileError e) {
        printerr ("kit-test: %s\n", e.message);
    }
}

Json.Node json (string text) {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (text);
    } catch (Error e) {
        printerr ("kit-test: bad JSON in the test: %s\n", text);
        return new Json.Node (Json.NodeType.NULL);
    }
    return parser.get_root ();
}

bool same (int64? a, int64 b) {
    return a != null && (int64) a == b;
}

bool at_x (double? a, double b) {
    return a != null && (double) a == b;
}

bool on_main () {
    return (void*) Thread.self<void> () == main_thread;
}

string joined (string[] words) {
    return string.joinv (" ", words);
}

/* A copy of sleep under another name: a process the checks can find by it. */
void copy_sleep (string name) {
    try {
        File.new_for_path (Environment.find_program_in_path ("sleep"))
            .copy (File.new_for_path (Path.build_filename (stand, name)), FileCopyFlags.OVERWRITE);
        FileUtils.chmod (Path.build_filename (stand, name), 0755);
    } catch (Error e) {
        printerr ("kit-test: %s\n", e.message);
    }
}

/* Start argv as a child of this process, left unreaped (its zombie stays) until reap (). */
int start (string[] argv) {
    Pid pid;
    try {
        Process.spawn_async (null, argv, null, SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD, null, out pid);
    } catch (SpawnError e) {
        printerr ("kit-test: %s\n", e.message);
        return -1;
    }
    return (int) pid;
}

/* The wait status of a child that ended within `seconds`, else -1. */
int ended (int pid, double seconds) {
    var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
    while (true) {
        int status;
        if (Posix.waitpid ((Posix.pid_t) pid, out status, Posix.WNOHANG) == pid)
            return status;
        if (get_monotonic_time () > end)
            return -1;
        Thread.usleep (5000);
    }
}

/* Delete the test's own folder (a link is removed, never followed). */
void remove_tree (string path) {
    if (!FileUtils.test (path, FileTest.IS_SYMLINK) && FileUtils.test (path, FileTest.IS_DIR)) {
        try {
            var dir = Dir.open (path);
            string? name;
            while ((name = dir.read_name ()) != null)
                remove_tree (Path.build_filename (path, name));
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    } else {
        FileUtils.unlink (path);
    }
}

/* The signal that ended a child (its wait status), or 0. */
int killed_by (int status) {
    return status >= 0 && Process.if_signaled (status) ? (int) Process.term_sig (status) : 0;
}

void stop (int pid) {
    if (pid > 0) {
        Posix.kill ((Posix.pid_t) pid, Posix.Signal.KILL);
        ended (pid, 2);
    }
}

/* What a process was started with (each NAME=value; "" when it can't be read). */
string environment_of (string pid) {
    uint8[] raw;
    try {
        FileUtils.get_data ("/proc/%s/environ".printf (pid), out raw);
    } catch (FileError e) {
        return "";
    }
    for (var i = 0; i < raw.length; i++)
        if (raw[i] == 0)
            raw[i] = '\n';
    raw += 0;
    return (string) raw;
}

/* Processes of this run's named `name`, zombies too: another run of the checks has its own. */
int every_named (string name) {
    var n = 0;
    try {
        var dir = Dir.open ("/proc");
        string? p;
        while ((p = dir.read_name ()) != null) {
            string stat;
            try {
                FileUtils.get_contents ("/proc/%s/stat".printf (p), out stat);
            } catch (FileError e) {
                continue;
            }
            if (!stat.contains (" (%s) ".printf (name)))
                continue;
            var rest = stat.substring (stat.last_index_of (") ") + 2).split (" ");   // its state, its parent
            if (rest[0] == "Z" ? rest[1] == "%d".printf ((int) Posix.getpid ()) : stand in environment_of (p))
                n++;
        }
    } catch (FileError e) {
    }
    return n;
}

void make_stand_ins () {
    // hyprctl: what Hyprland would say, from files the checks change; nothing else
    write (Path.build_filename (stand, "hyprctl"), """#!/bin/sh
d=$(dirname "$0")
case "$*" in
  "cursorpos -j") cat "$d/cursorpos.json" ;;
  "monitors -j") cat "$d/monitors.json" ;;
  "-j activeworkspace") echo '{"monitor": "TEST-1"}' ;;
esac
""", true);
    write (Path.build_filename (stand, "cursorpos.json"), "{\"x\": 1900, \"y\": 10}");
    write (Path.build_filename (stand, "monitors.json"), "[{\"focused\": true, \"x\": 0, \"name\": \"none\"}]");
    // pactl: lists from files, and a short stream of events
    write (Path.build_filename (stand, "pactl"), """#!/bin/sh
d=$(dirname "$0")
case "$*" in
  "-f json list sinks") cat "$d/sinks.json" ;;
  "-f json list sources") cat "$d/sources.json" ;;
  "-f json list sink-inputs") echo '[{"index": 7}]' ;;
  "get-default-sink") cat "$d/default-sink" ;;
  "get-default-source") echo mic ;;
  "subscribe") echo "Event 'change' on card #1"; sleep 0.3; echo "Event 'change' on sink #2"; sleep 0.3 ;;
esac
""", true);
    foreach (var name in new string[] {"kitsleeper", "kitsleeper2", "kitwatcher", "fakepanel", "desktop-shell",
                                       "desktop.py"})
        copy_sleep (name);
    write (Path.build_filename (stand, "burst"), "#!/bin/sh\necho x; sleep 0.05; echo y; sleep 0.7; echo z; sleep 0.6\n", true);
    write (Path.build_filename (stand, "noisy"), "#!/bin/sh\necho noise; sleep 0.5; echo sink; sleep 0.5\n", true);
    write (Path.build_filename (stand, "quiet"), "#!/bin/sh\nsleep 1.2\n", true);
    write (Path.build_filename (stand, "endless"), "#!/bin/sh\nfor i in 1 2 3 4 5 6 7 8 9 10; do echo x; sleep 0.05; done\n", true);
    write (Path.build_filename (stand, "closer"), "#!/bin/sh\necho > \"$0.ran\"\necho a\nexec >&-\nexec kitwatcher 30\n", true);
}

// ── common: files, commands, markup ──

void files () {
    var f = Path.build_filename (scratch, "files", "value");
    write (f, "  42 \n");
    check ("read: a small file's contents, stripped", Common.read (f) == "42", Common.read (f) ?? "null");
    check ("read: a missing file is null", Common.read (f + ".missing") == null);
    try {
        FileUtils.set_data (f + ".bin", {0xff, 0xfe, 0x41});
    } catch (FileError e) {
    }
    check ("read: a file that isn't text is null", Common.read (f + ".bin") == null);
    check ("read_int: a whole number in a file", same (Common.read_int (f), 42));
    string[] texts = {"4.2", "-7", " +8 ", "1_000", "8589934592", "", "x1", "1__0"};
    int64?[] want = {null, -7, 8, 1000, (int64) 1 << 33, null, null, null};
    var ok = true;
    var said = "";
    for (var i = 0; i < texts.length; i++) {
        var got = Common.to_int (texts[i]);
        if ((got == null) != (want[i] == null) || (got != null && !same (got, (int64) want[i]))) {
            ok = false;
            said += @"$(texts[i]) → $(got == null ? "null" : ((int64) got).to_string ()); ";
        }
    }
    check ("to_int: a whole number with its spaces, its sign and _ between its digits, a big one too; anything else is null", ok, said);
    check ("floordiv rounds down, and floormod's remainder takes the divisor's sign",
           Common.floordiv (7, 2) == 3 && Common.floordiv (-7, 2) == -4 && Common.floormod (-7, 2) == 1
           && Common.floormod (7, -2) == -1);

    var deep = Path.build_filename (scratch, "files", "a", "b", "state.txt");
    var wrote = true;
    try {
        Common.write_atomic (deep, "one");
        Common.write_atomic (deep, "two");
    } catch (FileError e) {
        wrote = false;
    }
    var left = 0;
    try {
        var dir = Dir.open (Path.get_dirname (deep));
        string? n;
        while ((n = dir.read_name ()) != null)
            left++;
    } catch (FileError e) {
    }
    check ("write_atomic makes its folder, replaces the file, and leaves no temporary file",
           wrote && Common.read (deep) == "two" && left == 1, @"$wrote $(Common.read (deep)) $left");
    var taken = Path.build_filename (scratch, "files", "taken");   // a folder: no file can take its place
    DirUtils.create_with_parents (taken + "/x", 0755);
    var why = "";
    try {
        Common.write_atomic (taken, "one");
    } catch (FileError e) {
        why = e.message;
    }
    // a disk with no room (here: files of at most 1 block)
    var no_room = -1;
    try {
        Process.spawn_sync (null, {"sh", "-c", "trap '' XFSZ; ulimit -f 1; KIT_TEST_PROBE=write exec \"$0\" \"$1\"",
                                   FileUtils.read_link ("/proc/self/exe"), taken + ".full"}, null, SpawnFlags.SEARCH_PATH,
                            null, null, null, out no_room);
    } catch (Error e) {
    }
    var kept = "";
    try {
        var dir = Dir.open (Path.get_dirname (taken));
        string? n;
        while ((n = dir.read_name ()) != null)
            if (n.has_prefix ("taken."))
                kept += n + " ";
    } catch (FileError e) {
    }
    check ("write_atomic that fails says why, and leaves no temporary file, on a full disk too", kept == ""
           && why.has_suffix (Posix.strerror (Posix.EISDIR)) && Process.if_exited (no_room)
           && Process.exit_status (no_room) == 1, @"$why / $kept / $no_room");
    var failed = 0;
    Thread<void>[] writers = {};
    for (var i = 0; i < 4; i++)   // a drawer and the bar, say, at the same moment
        writers += new Thread<void> ("writer", () => {
            for (var n = 0; n < 200; n++)
                try {
                    Common.write_atomic (deep, "two");
                } catch (FileError e) {
                    AtomicInt.inc (ref failed);
                }
        });
    foreach (var w in writers)
        w.join ();
    check ("…also when two threads write the same one at once", failed == 0 && Common.read (deep) == "two",
           @"$failed of 800 failed");
    check ("cmd_out: always text, whatever a command says (a window's title may be anything)",
           Common.cmd_out ({"printf", "caf\\351 ü"}) == "caf\uFFFD ü", Common.cmd_out ({"printf", "caf\\351 ü"}));
    Common.remove (deep);
    Common.remove (deep);   // gone already: nothing happens
    check ("remove deletes a file, and a missing one quietly", !FileUtils.test (deep, FileTest.EXISTS));
}

void commands () {
    check ("cmd_out: a command's output comes back whole", Common.cmd_out ({"printf", "a\\nb"}) == "a\nb");
    check ("cmd_out: a command that isn't there gives nothing, quietly",
           Common.cmd_out ({"no-such-command-here"}) == "");
    var start_at = get_monotonic_time ();
    var slow = Common.cmd_out ({"sh", "-c", "sleep 30; echo late"}, 1);
    var took = (get_monotonic_time () - start_at) / 1000;
    check ("cmd_out: a command past its time limit is stopped, and gives nothing", slow == "" && took < 3000,
           @"$took ms");
    start_at = get_monotonic_time ();
    slow = Common.cmd_out ({"sh", "-c", "echo x; exec sleep 30 >&-"}, 1);
    took = (get_monotonic_time () - start_at) / 1000;
    check ("…also one that closes its output and goes on", slow == "" && took < 3000, @"$slow, $took ms");

    string o = "", e = "";
    var code = -99;
    try {
        code = Common.capture ({"sh", "-c", "echo out; echo err >&2; exit 3"}, out o, out e);
    } catch (Error err) {
    }
    check ("capture: its exit status, stdout and stderr", code == 3 && o == "out\n" && e == "err\n",
           @"$code [$o] [$e]");
    var missing = false;
    try {
        Common.capture ({"no-such-command-here"}, out o, out e);
    } catch (Error err) {
        missing = err is SpawnError.NOENT;
    }
    check ("capture: a command that isn't there says so (SpawnError.NOENT)", missing);
    var late = false;
    start_at = get_monotonic_time ();
    try {
        Common.capture ({"sleep", "30"}, out o, out e, 1);
    } catch (Error err) {
        late = err is IOError.TIMED_OUT;
    }
    took = (get_monotonic_time () - start_at) / 1000;
    check ("capture: past its time it's stopped, and says so (IOError.TIMED_OUT)", late && took < 3000, @"$took ms");

    var mark = Path.build_filename (scratch, "spawned");
    start_at = get_monotonic_time ();
    Common.spawn ({"sh", "-c", "sleep 1.5; echo done > '%s'".printf (mark)});
    took = (get_monotonic_time () - start_at) / 1000;
    var before_it = Common.read (mark) != "done";
    var came = wait_until (() => Common.read (mark) == "done", 5);
    check ("spawn starts a command on its own and doesn't wait for it", before_it && came, @"$took ms, $came");
}

string under_way_of (Panel.Jobs jobs) {
    var pending = jobs.state ().get_object ().get_object_member ("pending");
    return pending.has_member ("a switch") ? pending.get_string_member ("a switch") : "";
}

void markup () {
    check ("esc: &, < and > only, quotes kept",
           Common.esc ("a<b>&'\"") == "a&lt;b&gt;&amp;'\"", Common.esc ("a<b>&'\""));
    check ("span: with a colour, and without one",
           Common.span ("x", "#ffffff") == "<span color='#ffffff'>x</span>" && Common.span ("x", null) == "<span>x</span>",
           Common.span ("x", "#ffffff") + Common.span ("x", null));
    string[] got = {Common.trunc ("hello", 3), Common.trunc ("hé", 5), Common.trunc ("héllo", 4), Common.trunc ("abc", 3)};
    check ("trunc: cut to n characters (not bytes), ending in …",
           got[0] == "he…" && got[1] == "hé" && got[2] == "hél…" && got[3] == "abc", joined (got));
    check ("TEAL and MUTED are the theme's colours", Common.TEAL () == Theme.COLORS["teal"]
           && Common.MUTED () == Theme.COLORS["muted"] && Common.TEAL ().has_prefix ("#"));
    var runtime = Environment.get_variable ("XDG_RUNTIME_DIR");
    Environment.set_variable ("XDG_RUNTIME_DIR", "/run/kit-test", true);
    var pid_path = Common.BAR_PID ();
    if (runtime != null)
        Environment.set_variable ("XDG_RUNTIME_DIR", runtime, true);
    var state = Environment.get_variable ("XDG_STATE_HOME");
    var cache = Environment.get_variable ("XDG_CACHE_HOME");
    Environment.set_variable ("XDG_STATE_HOME", "", true);
    Environment.set_variable ("XDG_CACHE_HOME", "", true);
    var usual = Common.STATE_DIR () + " " + Common.CACHE_DIR ();
    Environment.set_variable ("XDG_STATE_HOME", "state", true);   // a place beside whoever starts: another for each program
    Environment.set_variable ("XDG_CACHE_HOME", "./cache", true);
    var beside = Common.STATE_DIR () + " " + Common.CACHE_DIR ();
    if (state != null)
        Environment.set_variable ("XDG_STATE_HOME", state, true);
    else
        Environment.unset_variable ("XDG_STATE_HOME");
    if (cache != null)
        Environment.set_variable ("XDG_CACHE_HOME", cache, true);
    else
        Environment.unset_variable ("XDG_CACHE_HOME");
    var home = Environment.get_home_dir ();
    check ("an empty XDG_STATE_HOME or XDG_CACHE_HOME is one that isn't set", usual == @"$home/.local/state $home/.cache", usual);
    check ("…and so is one that isn't a whole path", beside == usual, beside);
    string[] stops = {Common.no_stop ("No space."), Common.no_stop ("No space"), Common.no_stop ("and so on..."), Common.no_stop (".")};
    check ("no_stop: a sentence without its full stop, for the middle of another", joined (stops) == joined ({"No space", "No space", "and so on", ""}),
           joined (stops));
    // on, then off before "on" was done: what's shown as under way is the second one, to its own end
    var jobs = new Panel.Jobs ();
    var go = Path.build_filename (Environment.get_tmp_dir (), "second-job-%d".printf (Posix.getpid ()));
    var first_ended = false;
    jobs.run ("a switch", {"true"}, "on", 60, (code, o, e) => {
        first_ended = true;
        return null;
    });
    jobs.run ("a switch", {"sh", "-c", "until [ -e '%s' ]; do sleep 0.05; done".printf (go)}, "off", 60);
    for (var i = 0; i < 200 && !first_ended; i++)
        Thread.usleep (50000);
    Thread.usleep (200000);   // and what it does after that
    var under_way = under_way_of (jobs);
    try {
        FileUtils.set_contents (go, "");
    } catch (FileError e) {
    }
    var tries = 0;
    while (under_way_of (jobs) != "" && tries++ < 50)
        Thread.usleep (100000);
    check ("jobs: the first one's end doesn't take away the second's, asked for the same thing",
           first_ended && under_way == "off" && tries < 50, under_way);
    FileUtils.unlink (go);
    check ("quote: a name that isn't UTF-8 is quoted like any other", Common.quote ("a \xff;b") == "'a \xff;b'"
           && Common.quote ("a-b/c.d") == "a-b/c.d", Common.quote ("a \xff;b").make_valid ());
    check ("BAR_PID is in XDG_RUNTIME_DIR", pid_path == "/run/kit-test/rice-bar/bar.pid", pid_path);
}

void views () {
    var line = Common.view_line ({"a", "b\"c", "ü\t\x01"}, {"icon", "text", "class", "tooltip"});
    check ("print_view's line: JSON, a space after each colon and comma, its escapes, ü as it is",
           line == "{\"icon\": \"a\", \"text\": \"b\\\"c\", \"class\": \"ü\\t\\u0001\"}", line);
    line = Common.view_line ({"x", "y", "z"}, {"text", "class"});
    var short_line = Common.view_line ({"x"}, {"icon", "text"});
    check ("print_view: names and view as far as both go", line == "{\"text\": \"x\", \"class\": \"y\"}"
           && short_line == "{\"icon\": \"x\"}", line + " " + short_line);
    var dumped = Common.dumps (json ("{\"a\": [1, 2.5, true, null, \"s\"], \"b\": 1.0, \"c\": {}}"));
    check ("dumps: nested, a space after each colon and comma", dumped == "{\"a\": [1, 2.5, true, null, \"s\"], \"b\": 1.0, \"c\": {}}",
           dumped);
    double[] xs = {0.8, 0.1 + 0.2, 1e16, 1e-5, 100.0, 123456789012345.6, 0.0001, -2.5, 0.25};
    string[] want = {"0.8", "0.30000000000000004", "1e+16", "1e-05", "100.0", "123456789012345.6", "0.0001",
                     "-2.5", "0.25"};
    string[] seen = {};
    var ok = true;
    for (var i = 0; i < xs.length; i++) {
        seen += Common.float_repr (xs[i]);
        ok = ok && seen[i] == want[i];
    }
    check ("float_repr writes a float in the fewest digits that read back the same", ok, joined (seen));
}

void settings () {
    var root = Path.build_filename (scratch, "settings");
    var toml = Path.build_filename (root, "rice.toml");
    Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
    write (toml, "[bar]\nclock_24h = false\nheight = 30\n");
    var bar = Common.bar_settings ();
    check ("bar_settings: rice.toml [bar] as it is now", bar.get_int_member_with_default ("height", 0) == 30,
           Common.dumps (bar_node (bar)));
    check ("time_format: 12 hours when [bar] clock_24h = false", Common.time_format () == "%I:%M %p");
    write (toml, "[bar]\nclock_24h = true\n");
    var on = Common.time_format ();
    write (toml, "[bar]\nclock_24h = 0\n");
    var zero = Common.time_format ();
    write (toml, "[shape]\nradius = 8\n");
    var none = Common.time_format ();
    check ("time_format: 24 hours unless clock_24h is false itself (true, 0, not there)",
           on == "%H:%M" && zero == "%H:%M" && none == "%H:%M", @"$on $zero $none");
    write (toml, "[bar\nclock_24h = false\n");
    var broken = Common.bar_settings ().get_size ();
    Common.remove (toml);
    var missing = Common.bar_settings ().get_size ();
    check ("bar_settings: an empty table when rice.toml is broken or missing", broken == 0 && missing == 0);
    var given = new Json.Object ();
    given.set_boolean_member ("clock_24h", false);
    check ("time_format: from the [bar] it's given, without reading rice.toml", Common.time_format (given) == "%I:%M %p");
    check ("RICE_TOML is the project's", Common.RICE_TOML () == toml, Common.RICE_TOML ());
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
}

Json.Node bar_node (Json.Object o) {
    var n = new Json.Node (Json.NodeType.OBJECT);
    n.set_object (o);
    return n;
}

// ── common: processes, event streams, the bar's poke, the bus ──

void processes () {
    var pid = start ({Path.build_filename (stand, "kitsleeper"), "30"});
    idle_for (0.1);
    var named = pid in Common.pids_of ("kitsleeper");
    var with_arg = pid in Common.pids_of ("kitsleeper", {"30"});
    var other_arg = pid in Common.pids_of ("kitsleeper", {"31"});
    check ("pids_of: a process by its name, and by its arguments too", named && with_arg && !other_arg,
           @"$named $with_arg $other_arg");
    var pid_max = (int) (Common.read_int ("/proc/sys/kernel/pid_max") ?? 4194304);
    Common.kill ({pid_max + 1, pid});   // one that can't be there, then ours
    idle_for (0.2);
    var zombie = pid in Common.pids_of ("kitsleeper");
    var status = ended (pid, 2);
    check ("kill: skips a pid that's gone and signals the rest (SIGTERM)",
           status >= 0 && killed_by (status) == Posix.Signal.TERM, @"$status");
    check ("pids_of: one that has ended but isn't reaped (a zombie) isn't counted", !zombie);
}

void streams () {
    var renders = 0;
    var start_at = get_monotonic_time ();
    try {
        Common.watch ({"burst"}, () => renders++);
    } catch (Error e) {
        renders = -1;
    }
    var took = (get_monotonic_time () - start_at) / 1000;
    check ("watch: renders now, once for a burst (merged), once more after it, and returns at the stream's end",
           renders == 3 && took < 3000, @"$renders renders, $took ms");
    renders = 0;
    try {
        Common.watch ({"noisy"}, () => renders++, (text) => "sink" in text);
    } catch (Error e) {
        renders = -1;
    }
    check ("watch: wanted (text) ignores the noise", renders == 2, @"$renders renders");
    renders = 0;
    try {
        Common.watch ({"quiet"}, () => renders++, null, 0.1, 0.05);
    } catch (Error e) {
        renders = -1;
    }
    check ("watch: with every, it renders again when the stream is quiet", renders >= 4, @"$renders renders");
    renders = 0;
    try {
        Common.watch ({"endless"}, () => renders++, null, -1, 0.1);   // a held volume key
    } catch (Error e) {
        renders = -1;
    }
    check ("watch: a stream that never goes quiet doesn't hold a change up", renders >= 2, @"$renders renders");
    renders = 0;
    var missing = false;
    try {
        Common.watch ({"no-such-tool-here"}, () => renders++);
    } catch (Error e) {
        missing = e is IOError.NOT_FOUND && "isn't installed" in e.message;
    }
    check ("watch: a missing tool still renders once, then says it isn't installed", missing && renders == 1,
           @"$missing $renders");
    start_at = get_monotonic_time ();
    try {
        Common.watch ({"closer"}, () => {});
    } catch (Error e) {
    }
    took = (get_monotonic_time () - start_at) / 1000;   // stopped, not waited for: it would stay 30 s
    var ran = FileUtils.test (Path.build_filename (stand, "closer.ran"), FileTest.EXISTS);
    var left = every_named ("kitwatcher");
    check ("watch never leaves the stream's process behind (nor its zombie)", ran && left == 0 && took < 15000,
           @"ran $ran, $left left, $took ms");

    string o, e;
    start_at = get_monotonic_time ();
    var started = probe ({}, {"KIT_TEST_PROBE", "follow"}, out o, out e);
    took = (get_monotonic_time () - start_at) / 1000;   // the command has the probe's stderr: left alone, all its 30 s
    var follower = (int) (Common.to_int (o) ?? 0);
    var gone = wait_until (() => every_named ("kitsleeper2") == 0, 3);
    check ("follow: the command ends (SIGTERM) when the program that started it ends",
           started == 0 && follower > 0 && gone && took < 15000, @"$started $o $e, $took ms");
    var refused = false;
    try {
        Common.follow ({"no-such-tool-here"});
    } catch (Error e) {
        refused = e is IOError.NOT_FOUND;
    }
    check ("follow: a missing tool is refused at once, not a stream that ends", refused);
}

void bar_poke () {
    var base_dir = Path.build_filename (scratch, "bar-signal");
    var shell = Path.build_filename (stand, "desktop-shell");
    var ours = start ({shell, "9"});
    var theirs = start ({shell, "9"});
    var plain = start ({Environment.find_program_in_path ("sleep"), "9"});
    var python = start ({Path.build_filename (stand, "desktop.py"), "9"});
    string[] dirs = {"run", "other", "stale", "py"};
    int[] pids = {ours, theirs, plain, python};
    for (var i = 0; i < dirs.length; i++) {
        write (Path.build_filename (base_dir, dirs[i], "rice-bar", "bar.pid"), pids[i].to_string ());
        FileUtils.chmod (Path.build_filename (base_dir, dirs[i]), 0700);
    }
    idle_for (0.1);
    var runtime = Environment.get_variable ("XDG_RUNTIME_DIR");
    Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (base_dir, "run"), true);
    var said = Common.bar_signal ();
    Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (base_dir, "stale"), true);
    var stale_said = Common.bar_signal ();
    Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (base_dir, "py"), true);
    var py_said = Common.bar_signal ();
    Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (base_dir, "none"), true);
    var none_said = Common.bar_signal ();
    if (runtime != null)
        Environment.set_variable ("XDG_RUNTIME_DIR", runtime, true);
    else
        Environment.unset_variable ("XDG_RUNTIME_DIR");
    var reached = ended (ours, 2);
    var py_reached = ended (python, 2);
    var spared = ended (theirs, 0.1) == -1;
    var left = ended (plain, 0.1) == -1;
    var usr1 = (int) Posix.Signal.USR1;
    check ("the bar's poke reaches the desktop-shell of its own session, never another session's, "
           + "nor a program that isn't the desktop",
           said && killed_by (reached) == usr1 && spared && left && !stale_said,
           @"said $said, reached $reached, spared $spared, stale left $left");
    check ("…and desktop.py's, the Python desktop of earlier versions, while one draws the bar",
           py_said && killed_by (py_reached) == usr1);
    check ("…and says false when no bar runs", !none_said);
    stop (theirs);
    stop (plain);
}

string[] pinged;   // what the stand-in on the bus was given

[DBus (name = "org.hyppuccin.KitTest")]
public class BusStandIn : Object {
    public void ping (string what) throws Error {
        pinged += what;
    }
}

void bus () {
    var address = Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS") ?? "";
    if (address == "" || "/run/user/" in address) {
        check ("bus_call, on a session bus of its own", false, "not on a bus of its own (dbus-run-session): " + address);
        return;
    }
    var stand_in = new BusStandIn ();
    var named = false;
    try {
        var conn = Bus.get_sync (BusType.SESSION);
        conn.register_object ("/org/hyppuccin/KitTest", stand_in);
        Bus.own_name_on_connection (conn, "org.hyppuccin.KitTest", BusNameOwnerFlags.NONE, () => named = true, null);
    } catch (Error e) {
        check ("bus_call, on a session bus of its own", false, e.message);
        return;
    }
    wait_until (() => named, 3);
    var answered = 0;
    var done = false;
    new Thread<void> ("bus-call", () => {   // gdbus waits for the answer; this loop gives it
        answered = Common.bus_call ("org.hyppuccin.KitTest", "/org/hyppuccin/KitTest", "org.hyppuccin.KitTest.Ping",
                                    {"'hello'"}) ? 1 : 2;
        done = true;
    });
    wait_until (() => done, 8);
    check ("bus_call: a program on the session bus answers, with what it was given",
           answered == 1 && pinged.length == 1 && pinged[0] == "hello", @"$answered $(joined (pinged))");
    done = false;
    var start_at = get_monotonic_time ();
    new Thread<void> ("bus-call", () => {
        answered = Common.bus_call ("org.hyppuccin.NobodyHere", "/org/hyppuccin/Nobody", "org.hyppuccin.Nobody.Ping")
            ? 1 : 2;
        done = true;
    });
    wait_until (() => done, 8);
    var took = (get_monotonic_time () - start_at) / 1000;
    check ("bus_call: false when nothing answers", answered == 2 && took < 6000, @"$answered $took ms");
}

/* kit-test run as a probe of command (): its words, its exit status, what it said. */
int probe (string[] args, string[] env_more, out string said, out string err, string? as_name = null) {
    said = err = "";
    try {
        string[] argv = {Path.build_filename (tree, "build/tests/kit-test")};
        try {
            argv[0] = FileUtils.read_link ("/proc/self/exe");
        } catch (FileError e) {
        }
        if (as_name != null) {   // the same program under another name (a symlink)
            var link = Path.build_filename (stand, as_name);
            FileUtils.unlink (link);
            FileUtils.symlink (argv[0], link);
            argv[0] = link;
        }
        foreach (var a in args)
            argv += a;
        var env = Environ.get ();
        for (var i = 0; i + 1 < env_more.length; i += 2)
            env = Environ.set_variable (env, env_more[i], env_more[i + 1]);
        int status;
        Process.spawn_sync (null, argv, env, SpawnFlags.LEAVE_DESCRIPTORS_OPEN, null, out said, out err, out status);
        return Process.if_exited (status) ? Process.exit_status (status) : 128 + Process.term_sig (status);
    } catch (Error e) {
        err = e.message;
        return -1;
    }
}

const string PROBE_DOC = "\n  kit-test's command () probe.\n";

void command_words () {
    string o, e;
    string[] env = {"KIT_TEST_PROBE", "command"};
    var s = probe ({}, env, out o, out e);
    check ("command: nothing asked → null (the view, once)", s == 0 && o == "none\n", @"$s $o $e");
    s = probe ({"--help"}, env, out o, out e);
    check ("command: --help prints its words, stripped, exit 0", s == 0 && o == PROBE_DOC.strip () + "\n", @"$s $o");
    s = probe ({"ctl", "x"}, env, out o, out e);
    check ("command: a command it takes, with its word", s == 0 && o == "ctl\n", @"$s $o $e");
    s = probe ({"ctl"}, env, out o, out e);
    check ("command: a word missing → refused on stderr, exit 2",
           s == 2 && e == "kit-test: ctl takes one word after it. See kit-test --help.\n", @"$s $e");
    s = probe ({"next", "x"}, env, out o, out e);
    var nothing = s == 2 && e == "kit-test: next takes nothing after it. See kit-test --help.\n";
    s = probe ({"pair", "x"}, env, out o, out e);
    var two = s == 2 && e == "kit-test: pair takes 2 words after it. See kit-test --help.\n";
    check ("command: nothing / 2 words after it, said as such", nothing && two, e);
    s = probe ({"nope"}, env, out o, out e);
    var cmd = s == 2 && e == "kit-test: nope isn't a command it takes. See kit-test --help.\n";
    s = probe ({"-x"}, env, out o, out e);
    var opt = s == 2 && e == "kit-test: -x isn't an option it takes. See kit-test --help.\n";
    check ("command: what it doesn't take is refused (a command, an option)", cmd && opt, e);
}

int command_probe (string[] args) {
    var cmd = Common.command (args, PROBE_DOC, {"ctl", "next", "pair"}, {1, 0, 2});
    print ("%s\n", cmd ?? "none");
    return 0;
}

// ── audio ──

void audio () {
    check ("short: a device's name without its [parts] and its chipset's words",
           Audio.short ("Built-in Audio Analog Stereo [HDA Intel PCH]") == "Built-in Audio Analog Stereo"
           && Audio.short ("Raptor Lake High Definition Audio Controller Speaker") == "Raptor Lake Speaker",
           Audio.short ("Raptor Lake High Definition Audio Controller Speaker"));
    var two = json ("{\"volume\": {\"front-left\": {\"value_percent\": \"40%\"}, \"front-right\": {\"value_percent\": \"45%\"}}}");
    check ("vol: the channels' mean, a half to the even number",
           Audio.vol (two.get_object ()) == 42 && Audio.vol (json ("{}").get_object ()) == 0);
    check ("out_icon: low to 33, middle to 66, high from 67",
           Audio.out_icon (33) == ((unichar) 0xF057F).to_string () && Audio.out_icon (34) == ((unichar) 0xF0580).to_string ()
           && Audio.out_icon (66) == ((unichar) 0xF0580).to_string () && Audio.out_icon (67) == ((unichar) 0xF057E).to_string ());
    check ("its glyphs: muted, the microphone, the microphone muted",
           Audio.MUTED () == ((unichar) 0xF075F).to_string () && Audio.MIC () == ((unichar) 0xF036C).to_string ()
           && Audio.MIC_OFF () == ((unichar) 0xF036D).to_string ());

    write (Path.build_filename (stand, "sinks.json"),
           "[{\"name\": \"alsa\", \"mute\": false, \"volume\": {\"fl\": {\"value_percent\": \"20%\"}}},"
           + " {\"name\": \"bluez_output.X\", \"mute\": false, \"volume\": {\"fl\": {\"value_percent\": \"70%\"}}}]");
    write (Path.build_filename (stand, "sources.json"),
           "[{\"name\": \"alsa.monitor\", \"mute\": false}, {\"name\": \"mic\", \"mute\": true}]");
    write (Path.build_filename (stand, "default-sink"), "bluez_output.X\n");
    var st = Audio.state (true).get_object ();
    check ("state: the default sink, sources without monitors, and the apps' streams when asked",
           st.get_object_member ("sink").get_string_member ("name") == "bluez_output.X"
           && st.get_array_member ("sources").get_length () == 1 && st.get_array_member ("inputs").get_length () == 1
           && Audio.state ().get_object ().get_array_member ("inputs").get_length () == 0);
    var v = Audio.view ();
    check ("view: the level's glyph (+ Bluetooth's), its value, and a muted microphone",
           v[0] == Audio.out_icon (70) + ((unichar) 0xF00AF).to_string () && v[1] == "70%  " + Audio.MIC_OFF () && v[2] == "",
           joined (v));
    write (Path.build_filename (stand, "default-sink"), "nobody\n");
    write (Path.build_filename (stand, "sinks.json"),
           "[{\"name\": \"alsa\", \"mute\": true, \"volume\": {\"fl\": {\"value_percent\": \"20%\"}}}]");
    v = Audio.view ();
    check ("view: muted (and no default named: the first sink)", v[0] == Audio.MUTED () && v[1] == "Muted  " + Audio.MIC_OFF ()
           && v[2] == "muted", joined (v));
    write (Path.build_filename (stand, "sinks.json"), "[]");
    v = Audio.view ();
    check ("view: no audio", v[0] == Audio.MUTED () && v[1] == "No audio" && v[2] == "muted", joined (v));
    var shown = 0;
    try {
        Audio.run ((view) => shown++);
    } catch (Error e) {
        shown = -1;
    }
    check ("run: shows now and on a sink's event, not a card's", shown == 2, @"$shown");
}

string heard_text;

/* What GLib, Json-GLib and the modules log while `what` runs ("" when it's quiet). */
string heard (Kit.Callback what) {
    heard_text = "";
    Log.set_default_handler ((domain, level, message) => heard_text += message + "\n");
    what ();
    Log.set_default_handler (Log.default_handler);
    return heard_text;
}

/* The bar's sound item with odd answers, on each event, and as a program. */
void sound () {
    var sinks = Path.build_filename (stand, "sinks.json"), sources = Path.build_filename (stand, "sources.json");
    string[] v = {};
    var texts = "";
    var said = heard (() => {
        foreach (var volume in new string[] {"", ", \"volume\": {}"}) {
            write (sinks, "[{\"name\": \"alsa\", \"mute\": false" + volume + "}]");
            texts += Audio.view ()[1] + "\n";
        }
    });
    check ("view: a sound card without a volume is at 0%", texts == "0%  %s\n0%  %s\n".replace ("%s", Audio.MIC_OFF ()) && said == "",
           texts + said);
    foreach (var text in new string[] {"", "not json", "{}", "5"}) {
        write (sinks, text);
        write (sources, text);
        said = heard (() => v = Audio.view ());
        check (@"view: pactl says $(text == "" ? "nothing" : text): no audio, quietly", v[1] == "No audio" && said == "", said);
    }
    write (sinks, "[{\"name\": \"alsa\", \"mute\": false, \"volume\": {\"fl\": {\"value_percent\": \"33%\"}}}]");
    said = heard (() => v = Audio.view ());
    check ("view: no microphone at all isn't a muted one", v[0] == Audio.out_icon (33) && v[1] == "33%" && said == "", joined (v) + said);
    write (sources, "[{\"name\": \"first\", \"mute\": true}, {\"name\": \"mic\", \"mute\": false}]");
    v = Audio.view ();
    check ("view: a microphone that's on isn't marked", v[1] == "33%", joined (v));
    var st = Audio.state ().get_object ();
    check ("state: every output and input is listed", st.get_array_member ("sinks").get_length () == 1
           && st.get_array_member ("sources").get_length () == 2);

    var pactl = Path.build_filename (stand, "pactl"), was = "";
    try {
        FileUtils.get_contents (pactl, out was);
    } catch (FileError e) {
    }
    foreach (var what in new string[] {"sink", "source", "server"}) {
        write (pactl, was.replace ("on card #1", "on client #1").replace ("on sink #2", @"on $what #2"), true);
        var shown = 0;
        try {
            Audio.run ((view) => shown++);
        } catch (Error e) {
            shown = -1;
        }
        check (@"run: shows again on a $what's event, not an app's", shown == 2, @"$shown");
    }
    write (pactl, was, true);

    string o = "", e = "";
    var status = -1;
    try {
        status = Common.capture ({tree + "/bin/audio"}, out o, out e, 10);
    } catch (Error err) {
        e = err.message;
    }
    check ("audio on its own prints its view once", status == 0 && o == "{\"icon\": \"%s\", \"text\": \"33%%\", \"class\": \"\"}\n".printf (
           Audio.out_icon (33)), o + e);
    try {
        status = Common.capture ({tree + "/bin/audio", "loud"}, out o, out e, 10);
    } catch (Error err) {
        e = err.message;
    }
    check ("audio takes nothing after it: says so, exit 2", status == 2 && o == ""
           && e == "audio: loud isn't a command it takes. See audio --help.\n", e);

    var root = Environment.get_variable ("PATH");
    var empty = Path.build_filename (scratch, "no-programs");
    DirUtils.create_with_parents (empty, 0755);
    Environment.set_variable ("PATH", empty, true);
    var shown = 0;
    var threw = false;
    try {
        Audio.run ((view) => shown++);
    } catch (Error err) {
        threw = true;
    }
    Environment.set_variable ("PATH", root, true);
    check ("run: without pactl it shows once, then fails, to be tried again", shown == 1 && threw, @"$shown");
}

/* What Hyprland says of its screens, whole and in pieces; and a link followed to its end. */
void asked () {
    var usual = Common.screen ();
    var hyprctl = Path.build_filename (stand, "hyprctl"), was = "";
    try {
        FileUtils.get_contents (hyprctl, out was);
    } catch (FileError e) {
    }
    string[] odd = {};
    string said = "";
    foreach (var text in new string[] {"[]", "5", "", "{}", "{\"monitor\": 5}"}) {
        write (hyprctl, was.replace ("{\"monitor\": \"TEST-1\"}", text), true);
        said += heard (() => {
            if (Common.screen () != null)
                odd += text;
        });
    }
    write (hyprctl, was, true);
    check ("screen: the one in use, or none when Hyprland doesn't say", usual == "TEST-1" && odd.length == 0 && said == "",
           (usual ?? "null") + joined (odd) + said);

    var cursor = Path.build_filename (stand, "cursorpos.json"), monitors = Path.build_filename (stand, "monitors.json");
    string cursor_was = "", monitors_was = "";
    try {
        FileUtils.get_contents (cursor, out cursor_was);
        FileUtils.get_contents (monitors, out monitors_was);
    } catch (FileError e) {
    }
    odd = {};
    said = heard (() => {
        foreach (var text in new string[] {"{}", "5", "[5]", "[{}]", "[]"}) {
            string? name;
            write (monitors, text);
            if (Panel.where (out name) != null || name != null)
                odd += text;
        }
        write (monitors, monitors_was);
        foreach (var text in new string[] {"[]", "5", "{}"}) {
            string? name;
            write (cursor, text);
            if (Panel.where (out name) != null)
                odd += text;
        }
    });
    write (cursor, cursor_was);
    check ("a drawer opens nowhere in particular when Hyprland's answer isn't its screens or its pointer",
           odd.length == 0 && said == "", joined (odd) + said);

    var real = Common.resolve (Path.build_filename (scratch, "links"));
    write (Path.build_filename (real, "place", "file"), "x");
    FileUtils.symlink ("place", Path.build_filename (real, "one"));
    FileUtils.symlink (Path.build_filename (real, "one"), Path.build_filename (real, "two"));
    check ("resolve: links are followed, one after another; what isn't there keeps its name",
           Common.resolve (Path.build_filename (real, "two", "file")) == Path.build_filename (real, "place", "file")
           && Common.resolve (Path.build_filename (real, "two", "gone", "..", "new")) == Path.build_filename (real, "place", "new"),
           Common.resolve (Path.build_filename (real, "two", "file")));
}

// ── kit: the stylesheets ──

void kit_css () {
    var h = Theme.COLORS["header"].offset (1);
    var want = "rgba(%d, %d, %d, 0.5)".printf ((int) uint64.parse (h.substring (0, 2), 16),
                                              (int) uint64.parse (h.substring (2, 2), 16),
                                              (int) uint64.parse (h.substring (4, 2), 16));
    check ("glass: a theme colour as see-through rgba()", Kit.glass ("header", 0.5) == want
           && Kit.glass ("base", 1).has_suffix (", 1)") && Kit.glass ("base") == Kit.glass ("base", Theme.GLASS),
           Kit.glass ("header", 0.5));
    check ("WIDE: 20 em", Kit.wide () == 20 * Theme.TYPE["body"]);
    check ("the spacing steps are rice.toml [space]'s",
           Kit.XXS () == Theme.SPACE["xxs"] && Kit.S () == Theme.SPACE["s"] && Kit.XL () == Theme.SPACE["xl"]
           && Panel.M () == Theme.SPACE["m"]);
    string kit_text;
    try {
        FileUtils.get_contents (Path.build_filename (tree, "desktop/kit.css"), out kit_text);
    } catch (FileError e) {
        kit_text = "?";
    }
    check ("base_css is kit.css", Kit.base_css () == kit_text && kit_text.length > 100 && Panel.BASE_CSS () == kit_text);
    string[] names = {};
    foreach (var row in Kit.STATUS)
        names += row.split (" ")[0];
    check ("STATUS: the bar's status items, in its order", joined (names) == "health upd idle night bright audio net bt bat notif vault",
           joined (names));
    var bar = Kit.bar_css ();
    var C = Theme.COLORS;
    var item = Theme.BAR_HEIGHT - 2 - 2 * Theme.SPACE["xxs"];
    var layouts = true;
    foreach (var name in Theme.TILINGS)
        layouts = layouts && ".bar .ws.active.%s { background: %s; }".printf (name, C[Theme.TILING_COLORS[name]]) in bar;
    check ("bar_css: the workspace buttons coloured by their layout, the active one half as wide again",
           layouts && "min-width: %dpx; padding: 0 %dpx".printf (item - 2 * Theme.SPACE["xs"], Theme.SPACE["xs"]) in bar
           && "min-width: %dpx; }".printf (item * 3 / 2 - 2 * Theme.SPACE["xs"]) in bar);
    check ("bar_css: an app's menu: what can't be chosen is black_hi, and a hover fades as everywhere",
           "popover.tray-menu modelbutton:disabled { color: %s; }".printf (C["black_hi"]) in bar
           && /popover\.tray-menu modelbutton \{[^}]*transition: /.match (bar));
    check ("bar_css: a status colours the glyph and the value (net: vpn green)",
           ".bar .status-item.net .vpn { color: %s; }".printf (C["green"]) in bar
           && ".bar .status-item.notif .glyph { color: %s; }".printf (C["subtle"]) in bar);
    check ("bar_css: a critical battery blinks, unless motion is reduced",
           (Theme.MOTION != 0) == ("@keyframes blink" in bar));
    check ("bar_css: the weather's hover is a whole pill, every corner rounded",
           ".bar .weather {" in bar && "border-radius: %dpx;".printf (Theme.RADIUS) in bar.split (".bar .weather {")[1].split ("}")[0]);
    check ("bar_css: the bar's glass is glass.bar", "background: %s;".printf (Kit.glass ("base", Theme.GLASS_BAR)) in bar);
    var notice = Kit.notice_css ();
    check ("notice_css: a notification's glass, and its urgency mark on the left",
           ".panel.notice { background: %s; }".printf (Kit.glass ("base", Theme.GLASS_NOTICE)) in notice
           && ".notice { padding: 0; border-left: 2px solid %s;".printf (C["teal"]) in notice);
    var said = heard (() => bar = Kit.bar_css ());
    check ("bar_css: its status colours are read to their end, no further", said == "", said);
    var provider = new Gtk.CssProvider ();
    var parse_errors = 0;
    provider.parsing_error.connect (() => parse_errors++);
    provider.load_from_string (bar + notice);
    check ("bar_css and notice_css read as CSS, without an error", parse_errors == 0, @"$parse_errors errors");
    // GTK takes a rule inside another without a word, so a } left out is no error to it
    check ("bar_css and notice_css: every { has its }",
           bar.split ("{").length == bar.split ("}").length && notice.split ("{").length == notice.split ("}").length);
    check ("notice_css: a notification's close button waits for the pointer or the keyboard",
           ".notice .close { opacity: 0; }" in notice && ".notice:hover .close, .notice:focus-visible .close" in notice);
}

// ── panel: the pieces ──

Gtk.Widget[] kids (Gtk.Widget w) {
    Gtk.Widget[] out_kids = {};
    for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
        out_kids += c;
    return out_kids;
}

bool has (Gtk.Widget w, string[] classes) {
    foreach (var c in classes)
        if (!w.has_css_class (c))
            return false;
    return true;
}

string cls (Gtk.Widget w) {
    return joined (w.get_css_classes ());
}

bool ellipsized (Gtk.Widget w) {
    return w is Gtk.Label && ((Gtk.Label) w).ellipsize == Pango.EllipsizeMode.END;
}

void pieces () {
    var m = Panel.meter (0.4, "green");
    check ("meter: a read-only bar, its fraction kept within 0..1, in a status colour",
           (m.fraction - 0.4).abs () < 1e-9 && m.hexpand && m.has_css_class ("green")
           && Panel.meter (1.5).fraction == 1 && Panel.meter (-0.5).fraction == 0);
    var l = Panel.label ("x", {"a", "b"}, 0.5f);
    check ("label: its text, classes and alignment", l.label == "x" && has (l, {"a", "b"}) && l.xalign == 0.5f
           && Panel.label ().label == "");
    var c = Panel.colored ("a<b", "#" + "ff0000", {"c"});   // spelt in two: rice check reads this file
    var plain = Panel.colored ("x", null);
    check ("colored: Pango markup in the colour, the text escaped; without a colour, a plain label",
           c.label == "<span color='#" + "ff0000'>a&lt;b</span>" && c.use_markup && c.has_css_class ("c")
           && plain.label == "x" && !plain.use_markup, c.label);
    var card = Panel.card ({Panel.label ("1"), Panel.label ("2")});
    check ("card: one under another, xxs apart, on a card", card.orientation == Gtk.Orientation.VERTICAL
           && card.spacing == Kit.XXS () && card.has_css_class ("card") && kids (card).length == 2);
    var v = Panel.vbox ({Panel.label ("1"), null, Panel.label ("2")});
    var hb = Panel.hbox ({Panel.label ("1"), null});
    check ("vbox and hbox leave out a missing child; hbox is s apart", kids (v).length == 2 && v.spacing == 0
           && v.orientation == Gtk.Orientation.VERTICAL && kids (hb).length == 1 && hb.spacing == Kit.S ()
           && hb.orientation == Gtk.Orientation.HORIZONTAL);

    var head = Panel.header ("I", "Audio", "Default");
    var hk = kids (head);
    check ("header: icon, TITLE, and the right-hand words ending in …",
           head.has_css_class ("head") && hk.length == 3 && has (hk[0], {"icon", "hicon"})
           && ((Gtk.Label) hk[1]).label == "AUDIO" && has (hk[1], {"caption"}) && hk[1].hexpand && ellipsized (hk[1])
           && ((Gtk.Label) hk[2]).label == "Default" && has (hk[2], {"muted"}) && ((Gtk.Label) hk[2]).xalign == 1
           && ellipsized (hk[2]), cls (head));
    var sw = Panel.@switch (true, (on) => {});
    var with_widget = kids (Panel.header ("I", "Network", null, sw));
    check ("header: a widget on the right instead (a switch)", with_widget.length == 3 && with_widget[2] == sw);
    var sec = Panel.section ("Apps");
    check ("section: a caption in capitals", sec.label == "APPS" && has (sec, {"caption", "section"}));
    var hero = Panel.hero ("12°", "Sunny", "#" + "ff0000");
    var hero_kids = kids (hero);
    check ("hero: the big words (in a colour) and the line under them, each ending in …",
           hero_kids.length == 2 && has (hero_kids[0], {"hero-big"}) && ellipsized (hero_kids[0])
           && ("#" + "ff0000") in ((Gtk.Label) hero_kids[0]).label && has (hero_kids[1], {"hero-sub"}) && ellipsized (hero_kids[1])
           && kids (Panel.hero ("x")).length == 1);
    var kv = Panel.kv ("Model", "X1", null, true);
    var kvk = kids (kv);
    check ("kv: the key on the left, the value on the right (mono), l apart, each ending in …",
           kv.has_css_class ("kv") && kv.spacing == Kit.L () && kvk.length == 2
           && ((Gtk.Label) kvk[0]).get_text () == "Model" && ((Gtk.Label) kvk[1]).get_text () == "X1" && has (kvk[0], {"k"}) && ellipsized (kvk[0])
           && has (kvk[1], {"v", "mono"}) && ((Gtk.Label) kvk[1]).xalign == 1 && ellipsized (kvk[1]) && kvk[1].hexpand,
           cls (kvk[1]));

    var pressed = 0;
    var b = Panel.button ("Go", () => pressed++, {}, "Do it", false);
    b.clicked ();
    var pills = Panel.button ("Go", () => {}, {"pill"});
    check ("button: flat unless it's given classes, its tooltip, whether it can be pressed, and what it does",
           b.has_css_class ("flat") && b.tooltip_text == "Do it" && !b.sensitive && pressed == 1
           && pills.has_css_class ("pill") && !pills.has_css_class ("flat"));
    var p_on = Panel.pill ("A", () => {}, true);
    var p_off = Panel.pill ("B", () => {});
    check ("pill: a pill, `on` for the current choice", has (p_on, {"pill", "on"}) && p_off.has_css_class ("pill")
           && !p_off.has_css_class ("on"));
    var row = Panel.pill_row ({p_on, p_off});
    var label_ends = ellipsized (p_on.get_child ()) && ellipsized (p_off.get_child ());
    var p3 = Panel.pill ("Power saver", () => {});
    var p4 = Panel.pill ("Performance", () => {});
    var free_row = Panel.pill_row ({p3, p4}, false);
    check ("pill_row: all as wide, s apart, a long word ending in …; equal = false: each as wide as its word",
           row.homogeneous && row.spacing == Kit.S () && label_ends && !free_row.homogeneous && p3.hexpand && p4.hexpand);
    var a = Panel.label ("a");
    var z = Panel.label ("z");
    var foot = Panel.footer ({a}, {z});
    var fk = kids (foot);
    check ("footer: left, a gap that takes the rest, right", foot.has_css_class ("footer") && fk.length == 3
           && fk[0] == a && fk[1].hexpand && fk[2] == z && foot.spacing == Kit.S ());

    var it = Panel.item ("I", "Title", "Sub", "Right", true, null, "#" + "00ff00");
    var ik = kids (it);
    var text_kids = ik.length > 1 ? kids (ik[1]) : new Gtk.Widget[] {};
    check ("item: its glyph (in a colour), title and line under it, words on the right; active",
           it is Gtk.Box && has (it, {"item", "active"}) && ik.length == 3 && has (ik[0], {"icon", "iicon"})
           && ((Gtk.Label) ik[0]).xalign == 0.5f && ("#" + "00ff00") in ((Gtk.Label) ik[0]).label
           && ik[1].hexpand && ik[1].valign == Gtk.Align.CENTER && text_kids.length == 2
           && ((Gtk.Label) text_kids[0]).get_text () == "Title" && ((Gtk.Label) text_kids[1]).get_text () == "Sub"
           && ((Gtk.Label) ik[2]).get_text () == "Right" && has (text_kids[0], {"title"}) && ellipsized (text_kids[0]) && has (text_kids[1], {"sub"})
           && ellipsized (text_kids[1]) && has (ik[2], {"right"}) && ((Gtk.Label) ik[2]).xalign == 1, cls (it));
    var clicked = 0;
    var click_item = Panel.item ("I", "Title", "", "", false, () => clicked++);
    if (click_item is Gtk.Button)
        ((Gtk.Button) click_item).clicked ();
    var inner = click_item.get_first_child ();
    check ("item: a button when it does something on a click; no line under it, nothing on the right",
           click_item is Gtk.Button && click_item.has_css_class ("item") && !click_item.has_css_class ("active")
           && clicked == 1 && inner != null && kids (inner).length == 2 && kids (kids (inner)[1]).length == 1);
    var empty = Panel.item_list ({});
    var ek = kids (empty);
    var full = Panel.item_list ({Panel.label ("1"), Panel.label ("2")});
    check ("item_list: rows xxs apart in a list, or a centred word when there are none",
           empty.has_css_class ("list") && ek.length == 1 && ((Gtk.Label) ek[0]).label == "Nothing here"
           && has (ek[0], {"empty"}) && ((Gtk.Label) ek[0]).xalign == 0.5f && full.spacing == Kit.XXS ()
           && kids (full).length == 2 && ((Gtk.Label) kids (Panel.item_list ({}, "No devices"))[0]).label == "No devices");
    var child = Panel.label ("long");
    var sc = Panel.scrolled (child);
    var held = sc.get_child () == child || (sc.get_child () is Gtk.Viewport && ((Gtk.Viewport) sc.get_child ()).child == child);
    check ("scrolled: up to eight rows high, then it scrolls (down, never across)",
           sc.hscrollbar_policy == Gtk.PolicyType.NEVER && sc.propagate_natural_height
           && sc.max_content_height == Theme.SIZE["row"] * 8 && held
           && Panel.scrolled (Panel.label ("other"), 99).max_content_height == 99);

    var icon_pressed = 0;
    var scale = Panel.slider (40, (val) => {});
    var ctl = Panel.control ("I", "40%", scale, () => icon_pressed++, "Mute", null);
    var ck = kids (ctl);
    var ib = ck[0] as Gtk.Button;
    if (ib != null)
        ib.clicked ();
    check ("control: [icon button] [slider] [value], the value at hand",
           ctl.has_css_class ("ctl") && ck.length == 3 && ib != null && has (ib, {"flat", "cicon"})
           && ib.tooltip_text == "Mute" && has (ib.get_child (), {"icon"}) && ((Gtk.Label) ib.get_child ()).xalign == 0.5f
           && icon_pressed == 1 && ck[1] == scale && has (ck[2], {"cval", "mono"}) && ((Gtk.Label) ck[2]).xalign == 1
           && ctl.value_label == ck[2] && ctl.scale == scale && ctl.spacing == Kit.S ());
    var bare = kids (Kit.control ("I", "1", Panel.slider (1, (val) => {}), null, null, "#" + "123456"));
    check ("control: without an icon button, a glyph (in its colour)", bare[0] is Gtk.Label
           && has (bare[0], {"icon", "cicon"}) && ("#" + "123456") in ((Gtk.Label) bare[0]).label);
    var tinted = kids (Kit.control ("I", "1", Panel.slider (1, (val) => {}), () => {}, "Mute", "#" + "123456"))[0] as Gtk.Button;
    var glyph = tinted != null ? tinted.get_child () as Gtk.Label : null;
    check ("control: an icon button's glyph in a colour is centred too", glyph != null && has (glyph, {"icon"})
           && ("#" + "123456") in glyph.label && glyph.xalign == 0.5f, glyph != null ? glyph.xalign.to_string () : "no glyph");
}

void sliders () {
    int[] calls = {};
    var s = Panel.slider (40, (val) => calls += val, 0, 100, 5, {"warm"});
    var adj = s.adjustment;
    check ("slider: its value, range, steps, no drawn value, its classes",
           adj.value == 40 && adj.lower == 0 && adj.upper == 100 && adj.step_increment == 5 && adj.page_increment == 25
           && !s.draw_value && s.hexpand && s.has_css_class ("warm"));
    adj.value = 42;
    adj.value = 43;
    wait_until (() => calls.length > 0, 3);
    idle_for (0.1);   // no more than the one
    var first = calls.length == 1 && calls[0] == 45;
    adj.value = 60;
    MainContext.default ().iteration (false);   // the main loop runs between a drag's moves
    adj.value = 70;
    wait_until (() => calls.length > 1, 3);
    idle_for (0.1);
    var string_calls = "";
    foreach (var c in calls)
        string_calls += @"$c ";
    check ("slider: on_change at most every 60 ms while dragging, then once with the last value (to its step)",
           first && calls.length == 2 && calls[1] == 70, string_calls);
    adj.value = 42.5;
    wait_until (() => calls.length > 2, 3);
    check ("slider: a value halfway between steps goes to the even one", calls[calls.length - 1] == 40,
           calls[calls.length - 1].to_string ());

    var moved = -1;
    var row = Panel.slider_row ("I", 30, (val) => moved = val, 0, 100, 1);
    var before = row.value_label.label;
    ((Gtk.Scale) row.scale).adjustment.value = 55;
    wait_until (() => moved != -1, 3);
    check ("slider_row: its value label follows the slider while dragging", before == "30%"
           && row.value_label.label == "55%" && moved == 55, row.value_label.label);
    var k = Panel.slider_row ("I", 3000, (val) => {}, 1000, 6500, 100, {}, (val) => "%d K".printf (val));
    var given = Panel.slider_row ("I", 30, (val) => {}, 0, 100, 1, {}, null, "Muted");
    check ("slider_row: its own words for a value, or words given", k.value_label.label == "3000 K"
           && given.value_label.label == "Muted");
}

bool[] marks_of (Gtk.Switch sw) {
    bool[] shown = {};
    for (var c = sw.get_first_child (); c != null; c = c.get_next_sibling ())
        if (c is Gtk.Image)
            shown += c.visible;
    return shown;
}

string bools (bool[] values) {
    var s = "";
    foreach (var b in values)
        s += b ? "t" : "f";
    return s;
}

void switches () {
    bool[] got = {};
    var sw = Panel.@switch (true, (on) => got += on);
    var live = new Panel.Live (() => json ("1"), (d) => Panel.label ("x"));
    idle_for (1.6);   // the sliders' touches over
    var builds = 0;
    live.build_func = (d) => {
        builds++;
        return Panel.label ("y");
    };
    live.get_func = () => json ("2");
    live.refresh (false, true);
    var untouched = builds;
    sw.state_set (false);
    // right after: nothing is rebuilt for a moment (touched)
    live.get_func = () => json ("3");
    live.refresh (false, true);
    check ("switch: on, centred, and what flipping it does", sw.active && sw.valign == Gtk.Align.CENTER
           && got.length == 1 && !got[0]);
    check ("switch: flipping it counts as a touch (no rebuild under the pointer)", untouched == 1 && builds == 1,
           @"$untouched before, $builds after");

    var settings = Gtk.Settings.get_default ();
    var contrast = settings.gtk_interface_contrast;
    settings.gtk_interface_contrast = Gtk.InterfaceContrast.NO_PREFERENCE;
    Panel.drawer = false;
    var in_settings = marks_of (Panel.@switch (true, (on) => {}));
    Panel.drawer = true;
    var in_drawer = marks_of (Panel.@switch (true, (on) => {}));
    settings.gtk_interface_contrast = Gtk.InterfaceContrast.MORE;
    var high = marks_of (Panel.@switch (true, (on) => {}));
    settings.gtk_interface_contrast = contrast;
    Panel.drawer = false;
    check ("a drawer's switch doesn't load its see-through on/off marks (the icon theme); Settings and high contrast keep them",
           bools (in_settings) == "tt" && bools (in_drawer) == "ff" && bools (high) == "tt",
           @"$(bools (in_settings)) $(bools (in_drawer)) $(bools (high))");
}

// ── panel: Live and Jobs ──

int gets = 0;
int value = 1;
int off_main = 0;

Json.Node fake_get () throws Error {
    AtomicInt.inc (ref gets);
    if (!on_main ())
        AtomicInt.set (ref off_main, 1);
    var v = AtomicInt.get (ref value);
    if (v < 0)
        throw new IOError.FAILED ("no state today");
    return json ("{\"n\": %d}".printf (v));
}

string shown_of (Panel.Live live) {
    var c = live.get_first_child ();
    return (c is Gtk.Label) ? ((Gtk.Label) c).label : "nothing";
}

Gtk.Widget build_n (Json.Node? d) {
    return Panel.label ("n=%lld".printf (d.get_object ().get_int_member ("n")));
}

void lives (Gtk.Application app) {
    idle_for (1.6);   // the touches of the checks before are over
    gets = 0;
    value = 1;
    var builds = 0;
    var live = new Panel.Live (fake_get, (d) => {
        builds++;
        return build_n (d);
    }, 60000);
    check ("Live: fetched before it shows (a drawer opens at its final size), built once",
           gets == 1 && builds == 1 && shown_of (live) == "n=1" && live.data.get_object ().get_int_member ("n") == 1);
    off_main = 0;
    live.refresh ();
    wait_until (() => !live.busy, 3);
    check ("Live: unchanged data isn't rebuilt", gets == 2 && builds == 1, @"$gets $builds");
    check ("Live: its reading runs off GTK's thread", off_main == 1);
    AtomicInt.set (ref value, 2);
    live.refresh ();
    wait_until (() => !live.busy, 3);
    check ("Live: new data is rebuilt", builds == 2 && shown_of (live) == "n=2", shown_of (live));
    Panel.touched ();
    AtomicInt.set (ref value, 3);
    live.refresh ();
    wait_until (() => !live.busy, 3);
    var held = shown_of (live) == "n=2";
    live.refresh (true);
    wait_until (() => !live.busy, 3);
    check ("Live: nothing is rebuilt right after user input, unless forced", held && shown_of (live) == "n=3");
    var before = gets;
    live.refresh ();
    live.refresh (true);   // while it reads: once more as soon as it's in
    wait_until (() => gets >= before + 2 && !live.busy, 3);
    idle_for (0.1);
    check ("Live: a forced refresh asked for while it reads runs once that's in", gets == before + 2, @"$(gets - before)");
    before = gets;
    live.refresh (false, false, 50);
    idle_for (0.02);
    var waited = gets == before;
    wait_until (() => gets > before && !live.busy, 2);
    check ("Live: a refresh with a delay waits for it first", waited && gets == before + 1);
    AtomicInt.set (ref value, -1);
    live.refresh (true);
    wait_until (() => !live.busy, 3);
    check ("Live: a failed reading keeps the last good view", shown_of (live) == "n=3", shown_of (live));

    var failing = new Panel.Live (fake_get, build_n);
    var note = failing.get_first_child () as Gtk.Label;
    check ("Live: a failed reading with nothing shown yet says so, and that it tries again",
           note != null && note.label == "Couldn't read the state. It tries again by itself." && has (note, {"note", "bad"})
           && note.wrap);
    AtomicInt.set (ref value, 5);
    off_main = 0;
    var later = new Panel.Live (fake_get, build_n, 2000, false);
    var loading = later.get_first_child () as Gtk.Label;
    var was_loading = loading != null && loading.label == "Loading…" && loading.has_css_class ("hint");
    wait_until (() => shown_of (later) == "n=5", 3);
    check ("Live (first_sync = false): \"Loading…\", then the view from a reading off GTK's thread",
           was_loading && shown_of (later) == "n=5" && off_main == 1 && kids (later).length == 1);
    before = gets;
    var handed = new Panel.Live (fake_get, build_n, 2000, true, Panel.Live.fetch (fake_get));
    check ("Live: a first reading handed in isn't read again", gets == before + 1 && shown_of (handed) == "n=5");

    // its timer runs only while it's shown
    var timed = new Panel.Live (fake_get, build_n, 100);
    var win = new Gtk.Window ();
    win.application = app;
    win.child = timed;
    win.present ();
    before = gets;
    wait_until (() => gets >= before + 3, 3);
    var ran = gets >= before + 3;
    win.visible = false;
    idle_for (0.15);
    before = gets;
    idle_for (0.4);
    check ("Live: it re-reads every interval while it's shown, and stops when it's hidden",
           ran && gets == before && timed.timer == 0, @"$ran $(gets - before)");
    win.destroy ();
}

/* What the jobs say now, through state (), which takes their lock: read without it, `pending`
 * can be empty already while `error` isn't there yet. */
uint waiting (Panel.Jobs jobs) {
    return jobs.state ().get_object ().get_object_member ("pending").get_size ();
}

string failure (Panel.Jobs jobs) {
    return jobs.state ().get_object ().get_string_member ("error");
}

void jobs () {
    var jobs = new Panel.Jobs ();
    var live = new Panel.Live (() => jobs.state (), (d) => Panel.label (Common.dumps (d)));
    Panel.live = live;
    var shown = Path.build_filename (scratch, "pending-shown");
    jobs.run ("a", {"sh", "-c", "until [ -e '%s' ]; do sleep 0.05; done; echo first >&2; echo oops >&2; exit 3".printf (shown)}, "Connecting…");
    var st = jobs.state ().get_object ();
    var pending = st.get_object_member ("pending").get_string_member_with_default ("a", "") == "Connecting…";
    wait_until (() => "Connecting…" in shown_of (live), 2);
    var shown_pending = "Connecting…" in shown_of (live);
    try {
        FileUtils.set_contents (shown, "");
    } catch (FileError e) {
    }
    wait_until (() => jobs.state ().get_object ().get_string_member ("error") != "", 3);
    wait_until (() => "oops" in shown_of (live), 2);
    st = jobs.state ().get_object ();
    check ("Jobs: pending while it runs, and the drawer shows it", pending && shown_pending);
    check ("Jobs: a failure is its last line on stderr, and the drawer shows it once it's done",
           st.get_object_member ("pending").get_size () == 0 && st.get_string_member ("error") == "oops"
           && "oops" in shown_of (live), Common.dumps (jobs.state ()));
    jobs.run ("b", {"true"});
    check ("Jobs: a new job clears the last failure", failure (jobs) == "");
    wait_until (() => waiting (jobs) == 0, 3);
    check ("Jobs: a job that went well leaves no error", failure (jobs) == "");
    jobs.run ("c", {"sh", "-c", "echo fine"}, "…", 60, (code, o, e) => o.strip () == "fine" ? "said fine" : null);
    wait_until (() => waiting (jobs) == 0, 3);
    var own = failure (jobs);
    jobs.run ("c", {"sh", "-c", "exit 1"});
    wait_until (() => waiting (jobs) == 0, 3);
    check ("Jobs: failed () decides what a failure is; one that says nothing is told in plain words", own == "said fine"
           && failure (jobs) == "That didn't work. Try again.", own + " / " + failure (jobs));
    jobs.run ("d", {"no-such-command-here"});
    wait_until (() => waiting (jobs) == 0, 3);
    var missing = failure (jobs);
    jobs.run ("e", {"sleep", "5"}, "…", 1);
    wait_until (() => waiting (jobs) == 0, 4);
    check ("Jobs: a command that isn't there, or past its time, says so in plain words, and what to do",
           missing == "no-such-command-here isn't installed. Install it, then try again."
           && failure (jobs) == "sleep didn't answer in 1 second. Try again.", missing + " / " + failure (jobs));
    jobs.run ("t", {"true", string.nfill (200000, 'x')});   // more than Linux takes in one word
    wait_until (() => waiting (jobs) == 0, 3);
    check ("Jobs: a command that can't start keeps the reason it was given",
           failure (jobs) == "true couldn't start (argument list too long). Check it, then try again.", failure (jobs));
    jobs.run ("f", {"sh", "-c", "printf '%0200d' 0 >&2; exit 1"});
    wait_until (() => waiting (jobs) == 0, 3);
    check ("Jobs: a long failure is kept to 120 characters", failure (jobs).length == 120);
    Panel.live = null;
}

// ── panel: the drawer's windows ──

Gtk.EventController? controller (Gtk.Widget w, Type kind) {
    var found = w.observe_controllers ();
    for (uint i = 0; i < found.get_n_items (); i++) {
        var c = (Gtk.EventController) found.get_item (i);
        if (c.get_type ().is_a (kind))
            return c;
    }
    return null;
}

/* The Hyprland workspaces of this process's windows, and how many layers it has. */
string[] workspaces_here (out int layers) {
    layers = 0;
    string[] names = {};
    var pid = (int64) Posix.getpid ();
    var clients = json (Common.cmd_out ({real_hyprctl, "-j", "clients"}));
    if (clients.get_node_type () == Json.NodeType.ARRAY)
        foreach (var node in clients.get_array ().get_elements ())
            if (node.get_object ().get_int_member ("pid") == pid)
                names += node.get_object ().get_object_member ("workspace").get_string_member ("name");
    var found = json (Common.cmd_out ({real_hyprctl, "-j", "layers"}));
    if (found.get_node_type () == Json.NodeType.OBJECT)
        foreach (var mon in found.get_object ().get_values ())
            foreach (var level in mon.get_object ().get_object_member ("levels").get_values ())
                foreach (var layer in level.get_array ().get_elements ())
                    if (layer.get_object ().get_int_member_with_default ("pid", 0) == pid)
                        layers++;
    return names;
}

void windows (Gtk.Application app) {
    var screen = Kit.monitor_named (null);
    var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    box.add_css_class ("panel");
    box.append (Panel.label ("beta"));
    var closes = 0;
    uint[] keys = {};
    var win = new Panel.Panel (app, box, (keyval) => {
        keys += keyval;
        return true;
    }, "kitpanel", Panel.Where () { x = 300, monitor = screen }, () => closes++);
    check ("Panel: a drawer opens under the spot on the bar that was clicked, named after its program",
           win.title == "kitpanel" && win.outside.title == "kitpanel outside" && at_x (win.cx, 300) && win.monitor == screen);
    check ("Panel: with RICE_TEST_WINDOWS, ordinary windows (the tests' kind), never a layer",
           !GtkLayerShell.is_layer_window (win) && !GtkLayerShell.is_layer_window (win.outside));
    var key = controller (win, typeof (Gtk.EventControllerKey)) as Gtk.EventControllerKey;
    if (key != null)
        key.key_pressed (Gdk.Key.a, 0, (Gdk.ModifierType) 0);
    check ("Panel: its own keys reach it", keys.length == 1 && keys[0] == Gdk.Key.a);
    var took = key != null && key.key_pressed (Gdk.Key.Escape, 0, (Gdk.ModifierType) 0);
    check ("Escape closes it", took && closes == 1);
    var click = controller (win.outside, typeof (Gtk.GestureClick)) as Gtk.GestureClick;
    if (click != null)
        click.pressed (1, 5.0, 5.0);
    check ("a click outside closes it", closes == 2 && click != null && click.button == 0);
    var closed_by = 0;
    Panel.closer = () => closed_by++;
    Panel.close ();
    Panel.closer = null;
    check ("Panel.close () closes the open drawer (the desktop's way)", closed_by == 1);

    if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null) {
        win.open ();
        wait_until (() => win.get_mapped () && win.outside.get_mapped (), 3);
        int layers = 0;
        string[] where = {};
        wait_until (() => {   // Hyprland lists them a moment later, longer on a busy computer
            where = workspaces_here (out layers);
            return where.length >= 2;
        }, 5);
        var hidden = where.length >= 2;
        foreach (var w in where)
            hidden = hidden && w.has_prefix ("special:rice-tests");
        check ("…opened, both its windows are on the tests' hidden workspace, never on the screen", hidden && layers == 0,
               joined (where));
    }
    win.outside.destroy ();
    win.destroy ();
}

/* Text fields, as DESIGN.md → The kit has them: m at the side, and in use an accent edge,
 * without the ring GTK's own theme draws inside it. */
void fields (Gtk.Application app) {
    var win = new Gtk.Window ();
    win.application = app;
    win.title = "rice-test";
    var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
    Gtk.Widget[] both = {new Gtk.Entry (), new Gtk.SpinButton.with_range (0, 9, 1)};
    string[] names = {"entry", "spinbutton"};
    foreach (var w in both)
        row.append (w);
    win.child = row;
    win.present ();
    wait_until (() => both[1].get_width () > 0, 3);
    string[] insets = {}, ringed = {};
    for (var i = 0; i < both.length; i++) {
        var w = both[i];
        w.set_state_flags (Gtk.StateFlags.FOCUS_WITHIN, false);
        Graphene.Rect edge;
        Graphene.Point text;
        w.compute_bounds (w, out edge);
        var inner = w.get_first_child ();
        while (!(inner is Gtk.Text))
            inner = inner.get_next_sibling ();
        inner.compute_point (w, Graphene.Point () { x = 0, y = 0 }, out text);
        insets += "%.0f".printf (text.x - edge.origin.x);
    }
    // once its fade is over, however long a busy computer takes to draw it
    wait_until (() => {
        ringed = ringed_fields (both, names);
        return ringed.length == 0;
    }, 5);
    var want = (1 + Theme.SPACE["m"]).to_string ();   // past its 1px edge
    check ("a text field's text starts at m, a number's too", insets[0] == want && insets[1] == want, joined (insets));
    check ("a text field in use has its accent edge, and no ring inside it", ringed.length == 0, joined (ringed));
    win.destroy ();
}

/* The fields whose edge isn't the accent, or that have more than that edge. */
string[] ringed_fields (Gtk.Widget[] both, string[] names) {
    string[] ringed = {};
    for (var i = 0; i < both.length; i++) {
        var w = both[i];
        var shot = new Gtk.Snapshot ();
        var whole = new Gtk.WidgetPaintable (w);
        whole.snapshot (shot, whole.get_intrinsic_width (), whole.get_intrinsic_height ());
        var seen = w.get_native ().get_renderer ().render_texture (shot.free_to_node (), null);
        size_t stride;
        var down = new Gdk.TextureDownloader (seen);
        down.set_format (Gdk.MemoryFormat.R8G8B8A8);
        var px = down.download_bytes (out stride);
        var line = (seen.get_height () / 2) * stride;
        string[] colours = {};
        foreach (var at in new int[] {0, 1, 5})
            colours += "#%02x%02x%02x".printf (px[(int) (line + at * 4)], px[(int) (line + at * 4 + 1)],
                                               px[(int) (line + at * 4 + 2)]);
        if (colours[0] != Theme.COLORS["accent"] || colours[1] != colours[2])
            ringed += "%s: %s".printf (names[i], joined (colours));
    }
    return ringed;
}

/* w as it's painted now: each pixel's colour (#rrggbb), row by row, `across` in a row. */
string[] painted (Gtk.Widget w, out int across) {
    var shot = new Gtk.Snapshot ();
    var whole = new Gtk.WidgetPaintable (w);
    whole.snapshot (shot, whole.get_intrinsic_width (), whole.get_intrinsic_height ());
    var seen = w.get_native ().get_renderer ().render_texture (shot.free_to_node (), null);
    size_t stride;
    var down = new Gdk.TextureDownloader (seen);
    down.set_format (Gdk.MemoryFormat.R8G8B8A8);
    var px = down.download_bytes (out stride);
    across = seen.get_width ();
    string[] colours = {};
    for (var y = 0; y < seen.get_height (); y++)
        for (var x = 0; x < across; x++) {
            var at = (int) (y * stride) + x * 4;
            colours += "#%02x%02x%02x".printf (px[at], px[at + 1], px[at + 2]);
        }
    return colours;
}

/* What GTK's own theme would draw, had the kit not said otherwise: a switch's edge, the ring
 * of keyboard focus, a selection's fill, and the size of a notification's text. */
void own_looks (Gtk.Application app) {
    var win = new Gtk.Window ();
    win.application = app;
    win.title = "rice-test";
    var on = new Gtk.Switch ();
    on.active = true;
    on.valign = Gtk.Align.CENTER;
    var off = new Gtk.Switch ();
    off.valign = Gtk.Align.CENTER;
    var pill = Panel.pill ("Pill", () => {});
    var chosen = Panel.pill ("Chosen", () => {}, true);
    var item = Panel.item ("x", "Row", "sub", "", false, () => {});
    var hovered = Panel.item ("x", "Row", "sub", "", false, () => {});
    var text = new Gtk.Text ();
    text.text = "MMMM";
    var field = Panel.hbox ({text});
    field.add_css_class ("field");
    var body = Panel.label ("A notification's text", {"body"});
    var notice = Panel.hbox ({body});
    notice.add_css_class ("panel");
    notice.add_css_class ("notice");
    var css = new Gtk.CssProvider ();
    css.load_from_string (Kit.notice_css ());
    Kit.add_provider_for_display (win.get_display (), css, Gtk.STYLE_PROVIDER_PRIORITY_USER);
    win.child = Panel.vbox ({on, off, pill, chosen, item, hovered, field, notice}, 8);
    win.present ();
    wait_until (() => notice.get_width () > 0, 3);
    text.select_region (0, -1);
    foreach (var w in new Gtk.Widget[] {pill, chosen, item})
        w.set_state_flags (Gtk.StateFlags.FOCUSED | Gtk.StateFlags.FOCUS_VISIBLE, false);
    hovered.set_state_flags (Gtk.StateFlags.PRELIGHT, false);
    idle_for (0.6);   // the fades over

    // GTK's edges round a switch, on and off (in two pieces: `rice check` looks for typed colours)
    string gtk_on = "#" + "185fb4", gtk_off = "#" + "877b6e";
    int across;
    var seen = painted (on, out across);
    var middle = seen[(seen.length / across / 2) * across:(seen.length / across / 2 + 1) * across];
    var on_ok = !(gtk_on in seen) && middle[across - 1] == Theme.COLORS["bright"];
    seen = painted (off, out across);
    check ("a switch has no edge of GTK's own: its knob is the kit's, to the last pixel",
           on_ok && !(gtk_off in seen) && seen[(seen.length / across / 2) * across] == Theme.COLORS["bright"],
           joined ({middle[across - 1], seen[(seen.length / across / 2) * across]}));
    seen = painted (pill, out across);
    var ring = seen[(seen.length / across / 2) * across + 1];
    seen = painted (chosen, out across);
    var ring_on = seen[(seen.length / across / 2) * across + 1];
    check ("keyboard focus is accent, and crust on an accent fill", ring == Theme.COLORS["accent"]
           && ring_on == Theme.COLORS["crust"], joined ({ring, ring_on}));
    seen = painted (item, out across);
    var row = seen[(seen.length / across / 2) * across:(seen.length / across / 2 + 1) * across];
    check ("a drawer's row with keyboard focus has a list row's look: selection, a 2px accent mark on the left",
           row[0] == Theme.COLORS["accent"] && row[1] == Theme.COLORS["accent"] && row[2] == Theme.COLORS["selection"]
           && row[across - 1] == Theme.COLORS["selection"], joined ({row[0], row[1], row[2], row[across - 1]}));
    Gtk.Label? title = null;
    var all_of = new GenericArray<Gtk.Widget> ();
    all_of.add (hovered);
    for (var i = 0; i < all_of.length; i++) {
        if (all_of[i].has_css_class ("title"))
            title = all_of[i] as Gtk.Label;
        for (var c = all_of[i].get_first_child (); c != null; c = c.get_next_sibling ())
            all_of.add (c);
    }
    var bright = Gdk.RGBA ();
    bright.parse (Theme.COLORS["bright"]);
    check ("a hovered row's title is bright", title != null && title.get_color ().equal (bright),
           title != null ? title.get_color ().to_string () : "no title");
    check ("selected text is on accent_bg, in a menu's search too", Theme.COLORS["accent_bg"] in painted (field, out across));
    var font = body.get_pango_context ().get_font_description ();
    check ("a notification's text is body, in the regular weight", font.get_size () / Pango.SCALE == Theme.TYPE["body"]
           && (int) font.get_weight () == Theme.WEIGHT, font.to_string ());
    Kit.remove_provider_for_display (win.get_display (), css);
    win.destroy ();
}

/* The drawer's layers, built to be measured and never shown (./test quick's drawer speed):
 * RICE_TEST_WINDOWS is off only while they're made. */
void layers (Gtk.Application app) {
    write (Path.build_filename (stand, "cursorpos.json"), "{\"x\": 2100, \"y\": 10}");
    write (Path.build_filename (stand, "monitors.json"), "[{\"focused\": true, \"x\": 1920, \"scale\": 1.5}]");
    string? screen;
    var x = Panel.where (out screen);
    check ("a drawer opens under the pointer on a scaled screen (logical px, not divided by the scale)",
           x != null && (double) x == 180, x == null ? "null" : ((double) x).to_string ());
    write (Path.build_filename (stand, "cursorpos.json"), "{\"x\": 1900, \"y\": 10}");
    write (Path.build_filename (stand, "monitors.json"), "[{\"focused\": true, \"x\": 0, \"name\": \"none\"}]");

    var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    box.add_css_class ("panel");
    var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
    content.set_size_request (Theme.SIZE["drawer"], -1);   // as the desktop sets it
    var long_line = Panel.label ();
    var words = new StringBuilder ();
    for (var i = 0; i < 12; i++)
        words.append ("a line of text that wraps ");
    long_line.label = words.str;
    long_line.wrap = true;
    content.append (long_line);
    box.append (content);
    Environment.unset_variable ("RICE_TEST_WINDOWS");
    var win = new Panel.Panel (app, box);
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    var outside = win.outside;
    GtkLayerShell.Edge[] edges = {GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.BOTTOM, GtkLayerShell.Edge.LEFT,
                                  GtkLayerShell.Edge.RIGHT};
    var all = true;
    foreach (var e in edges)
        all = all && GtkLayerShell.get_anchor (outside, e);
    check ("Outside covers the screen under the bar", GtkLayerShell.is_layer_window (outside) && all);
    check ("…on the drawer's layer, made before it (so it stacks under it)",
           GtkLayerShell.get_layer (outside) == GtkLayerShell.Layer.TOP && GtkLayerShell.get_layer (win) == GtkLayerShell.Layer.TOP);
    check ("…takes no keys (Esc goes to the drawer)",
           GtkLayerShell.get_keyboard_mode (outside) == GtkLayerShell.KeyboardMode.NONE
           && GtkLayerShell.get_keyboard_mode (win) == GtkLayerShell.KeyboardMode.ON_DEMAND);
    var mark = outside.get_child ();
    int mw, nw, mh, nh, b1, b2;
    mark.measure (Gtk.Orientation.HORIZONTAL, -1, out mw, out nw, out b1, out b2);
    mark.measure (Gtk.Orientation.VERTICAL, -1, out mh, out nh, out b1, out b2);
    check ("…draws a see-through mark, or it never shows at all", mark.has_css_class ("outside-mark") && nw == 1 && nh == 1,
           @"$nw×$nh");
    check ("the layers are named after the drawer (its program), with -outside under it",
           GtkLayerShell.get_namespace (win) == Panel.NAME () && GtkLayerShell.get_namespace (outside) == Panel.NAME () + "-outside"
           && Panel.NAME () == "kit-test", GtkLayerShell.get_namespace (win));
    bool[] anchored = {};
    foreach (var e in edges)
        anchored += GtkLayerShell.get_anchor (win, e);
    check ("the drawer's layer hangs from the top left only (as big as its panel), a window gap under the bar",
           bools (anchored) == "tftf" && GtkLayerShell.get_margin (win, GtkLayerShell.Edge.TOP) == Theme.GAPS_OUT,
           bools (anchored));
    check ("…under the pointer, on its screen (Hyprland's, when the bar doesn't say)", at_x (win.cx, 1900)
           && win.monitor == Kit.monitor_named (null));
    int cmin, cnat, bmin, bnat, fmin, fnat;
    content.measure (Gtk.Orientation.HORIZONTAL, -1, out cmin, out cnat, out b1, out b2);
    box.measure (Gtk.Orientation.HORIZONTAL, -1, out bmin, out bnat, out b1, out b2);
    win.fit.measure (Gtk.Orientation.HORIZONTAL, -1, out fmin, out fnat, out b1, out b2);
    check ("…as wide as its content is set to be (size.drawer), its long text wrapping inside it",
           cnat > Theme.SIZE["drawer"] && fmin == bmin && fnat == bmin && bmin < bnat, @"content $cnat, fit $fmin–$fnat, box $bmin–$bnat");
    int hmin, hnat, wmin, wnat;
    win.fit.measure (Gtk.Orientation.VERTICAL, -1, out hmin, out hnat, out b1, out b2);
    box.measure (Gtk.Orientation.VERTICAL, bmin, out wmin, out wnat, out b1, out b2);
    check ("…as tall as its panel at its own width (wrapping text isn't measured narrow)", hnat == wnat, @"$hnat $wnat");
    win.limit (1920, 1040);
    content.set_size_request (Theme.SIZE["drawer"], 5000);
    win.fit.measure (Gtk.Orientation.VERTICAL, -1, out hmin, out hnat, out b1, out b2);
    check ("…a tall one kept a window gap above the screen's bottom edge", hnat == 1040 - 2 * Theme.GAPS_OUT, @"$hnat");
    content.set_size_request (Theme.SIZE["drawer"], -1);
    int[] margins = {};
    foreach (var cx in new double[] {1900, 960, 5}) {
        win.cx = cx;
        win.x = null;
        win.place (400);
        margins += GtkLayerShell.get_margin (win, GtkLayerShell.Edge.LEFT);
    }
    var g = Theme.GAPS_OUT;
    check ("…centred under the pointer, kept inside the screen edges",
           margins[0] == 1920 - 400 - g && margins[1] == 760 && margins[2] == g, @"$(margins[0]) $(margins[1]) $(margins[2])");
    outside.destroy ();
    win.destroy ();
}

/* kit-test as a drawer on its own (Panel.run), for the checks: what it saw. */
int drawer_probe () {
    string? pidfile = null;
    string? app_id = "unset";
    Panel.run ((win) => {
        Timeout.add (300, () => {
            pidfile = Common.read (Panel.PIDFILE ());
            app_id = Panel.app.application_id;
            Panel.close ();
            return Source.REMOVE;
        });
        return Panel.label ("x");
    });
    print ("app-id=%s pidfile=%s left=%s\n", app_id ?? "none", pidfile ?? "none",
           Common.read (Panel.PIDFILE ()) ?? "none");
    return 0;
}

void drawer_on_its_own () {
    var runtime = Path.build_filename (scratch, "drawer-runtime");
    DirUtils.create_with_parents (runtime, 0700);
    string[] env = {"KIT_TEST_PROBE", "drawer", "XDG_RUNTIME_DIR", runtime};
    string o, e;
    var s = probe ({}, env, out o, out e, "probepanel");
    var pid_seen = Regex.match_simple ("pidfile=\\d+ probepanel left=none", o);
    check ("a drawer has no app id (with one, GTK loads the whole icon theme before it shows)", s == 0 && "app-id=none" in o,
           @"$s $o $e");
    check ("a drawer on its own notes itself in rice-drawer.pid while it's open, and takes it away after", pid_seen, o);

    var pidfile = Path.build_filename (runtime, "rice-drawer.pid");
    var other = start ({Path.build_filename (stand, "fakepanel"), "30"});
    idle_for (0.1);
    write (pidfile, "%d otherpanel".printf (other));
    s = probe ({}, env, out o, out e, "probepanel");
    var closed = ended (other, 2);
    check ("another drawer open is closed, and this one opens (one at a time)",
           s == 0 && "app-id=" in o && killed_by (closed) == Posix.Signal.TERM, @"$s $closed $o");
    var again = start ({Path.build_filename (stand, "fakepanel"), "30"});
    idle_for (0.1);
    write (pidfile, "%d probepanel".printf (again));
    s = probe ({}, env, out o, out e, "probepanel");
    closed = ended (again, 2);
    check ("run again, a drawer closes the open one and stops (its click again closes it)",
           s == 0 && o == "" && killed_by (closed) == Posix.Signal.TERM, @"$s $closed $o");
    var stranger = start ({Path.build_filename (stand, "kitsleeper"), "30"});
    idle_for (0.1);
    write (pidfile, "%d otherpanel".printf (stranger));
    s = probe ({}, env, out o, out e, "probepanel");
    var spared = ended (stranger, 0.1) == -1;
    check ("a stale rice-drawer.pid (its pid now another program's) is left alone", s == 0 && "app-id=" in o && spared,
           @"$s $spared");
    stop (stranger);
}

/* The follower's pid, and its program ends without stopping it. */
int follow_probe () {
    try {
        var proc = Common.follow ({"kitsleeper2", "30"});
        // until it's the command itself: before that, nothing has asked for the signal yet
        var end = get_monotonic_time () + 10 * TimeSpan.SECOND;
        while (Common.read ("/proc/%s/comm".printf (proc.get_identifier ())) != "kitsleeper2" && get_monotonic_time () < end)
            Thread.usleep (5000);
        print ("%s\n", proc.get_identifier ());
    } catch (Error e) {
        printerr ("%s\n", e.message);
        return 1;
    }
    return 0;
}

int main (string[] args) {
    main_thread = (void*) Thread.self<void> ();
    var probing = Environment.get_variable ("KIT_TEST_PROBE");
    if (probing == "command")
        return command_probe (args);
    if (probing == "follow")
        return follow_probe ();
    if (probing == "write") {   // args[1], on a disk with no room for it
        try {
            Common.write_atomic (args[1], string.nfill (5000, 'x'));
        } catch (FileError e) {
            return 1;
        }
        return 0;
    }
    if (probing == "drawer")
        return drawer_probe ();
    if (args.length != 2) {
        printerr ("usage: kit-test TREE\n");
        return 2;
    }
    tree = args[1];
    real_hyprctl = Environment.find_program_in_path ("hyprctl") ?? "hyprctl";
    try {
        scratch = DirUtils.make_tmp ("kit-test-XXXXXX");
    } catch (FileError e) {
        printerr ("kit-test: %s\n", e.message);
        return 2;
    }
    stand = Path.build_filename (scratch, "bin");
    make_stand_ins ();
    Environment.set_variable ("PATH", stand + ":" + (Environment.get_variable ("PATH") ?? ""), true);
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
    Environment.set_prgname ("rice-test");
    Theme.load ();

    files ();
    commands ();
    markup ();
    views ();
    settings ();
    processes ();
    streams ();
    bar_poke ();
    command_words ();
    audio ();
    sound ();
    asked ();

    var app = new Gtk.Application (null, ApplicationFlags.DEFAULT_FLAGS);
    app.activate.connect (() => {
        app.hold ();
        Kit.load_style ();
        bus ();
        kit_css ();
        pieces ();
        sliders ();
        switches ();
        lives (app);
        jobs ();
        windows (app);
        fields (app);
        own_looks (app);
        layers (app);
        drawer_on_its_own ();
        if (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null) {
            int layer_count;
            workspaces_here (out layer_count);
            check ("no layer of this test ever reached the screen", layer_count == 0, @"$layer_count");
        }
        app.release ();
    });
    app.run (null);
    if (scratch.has_prefix (Environment.get_tmp_dir ()) && "kit-test-" in scratch)
        remove_tree (scratch);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
}
