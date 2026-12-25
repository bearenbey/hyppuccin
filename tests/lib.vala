/* What the test tiers share: groups of checks, scratch copies of
 * the project, the environment a test runs in, and the check programs' protocol. The
 * runner (tests/runner.vala, ./test) and quick-test (tests/quick_test.vala) use it.
 *
 * A test never works on the live project or reaches the running desktop: it copies the
 * project into a scratch folder (with a stand-in `rice` that draws nothing and reloads
 * nothing), and gives it its own ~/.local/state, ~/.local/share and ~/.cache. */
namespace Lib {
    /* The project folder: the one above build/tests/, where this program is built. */
    public string ROOT () {
        try {
            var exe = FileUtils.read_link ("/proc/self/exe");
            return Path.get_dirname (Path.get_dirname (Path.get_dirname (exe)));
        } catch (FileError e) {
            return Path.build_filename (Environment.get_home_dir (), ".hyppuccin");
        }
    }

    // Left out of a scratch copy: large, or not part of the desktop; bin and build are the
    // built programs (the runner copies the project's in, with their times, and make in the
    // copy builds what's out of date there)
    public const string[] NOT_COPIED = {"distro", "qemu", "web", "wallpapers", ".git", "__pycache__", "node_modules",
                                        "bin", "build"};
    public const string[] OWN_TABLES = {"input.mice"};   // tables of your own in rice.toml: no defaults, shipped empty
    public const string STUB_RICE = "#!/bin/sh\n# the tests' stand-in: draws nothing, reloads nothing\nexit 0\n";

    public class Result : Object {
        public string name;
        public bool ok;
        public string detail;

        public Result (string name, bool ok, string detail) {
            this.name = name;
            this.ok = ok;
            this.detail = detail;
        }
    }

    /* Checks that belong together: one line of the output, with the failures under it. */
    public class Group : Object {
        public string title;
        public GenericArray<Result> results = new GenericArray<Result> ();
        public string summary = "";
        public string skipped = "";
        public string traceback = "";
        // its lines for the log, written when the group is shown: groups run side by side,
        // and the log keeps them in order, each whole
        public GenericArray<string> logged = new GenericArray<string> ();

        public Group (string title) {
            this.title = title;
        }

        public void log (string[] lines) {
            foreach (var l in lines)
                logged.add (l);
        }

        public bool check (string name, bool ok, string detail = "") {
            results.add (new Result (name, ok, detail));
            return ok;
        }

        public void skip (string why) {
            skipped = why;
        }

        public int failed {
            get {
                var n = 0;
                foreach (var r in results.data)
                    if (!r.ok)
                        n++;
                return n;
            }
        }

        public int passed {
            get {
                return results.length - failed;
            }
        }
    }

    public delegate void GroupFn (Group g) throws Error;

    /* fn (group), with an error counted as a failed check (the whole of it goes to the log). */
    public Group run_group (string title, GroupFn fn) {
        var g = new Group (title);
        run_in (g, fn);
        return g;
    }

    /* run_group's fn, on a group that has checks already. */
    public void run_in (Group g, GroupFn fn) {
        try {
            fn (g);
        } catch (Error e) {   // a test that breaks is a failure, not the end of the run
            g.check ("ran to the end", false, "%s: %s".printf (e.domain.to_string (), e.message));
            g.traceback = "%s: %s (%s, code %d)".printf (g.title, e.message, e.domain.to_string (), e.code);
        }
    }

    // ── Running a program ──

    /* Set by Ctrl + C: a program running now is stopped, and so is the run. */
    public int stopped = 0;

    public void catch_stop () {
        Posix.signal (Posix.Signal.INT, (s) => {
            Lib.stopped = 1;
        });
    }

    public class Ran : Object {
        public int status = 0;   // its exit status, minus the signal that ended it
        public bool late = false;   // past its time (or Ctrl + C): stopped, with its whole process group
        public string out_text = "";
        public string err_text = "";
    }

    /* Run argv to its end, with nothing on its stdin, and keep what it printed: in a process
     * group of its own, so past its time it's stopped with everything it started; a child
     * of its own that keeps the pipes open is read no further once it has ended. merge:
     * stderr into stdout, in order. env: null for ours. A program that can't start gives
     * status 127 and why on err_text. */
    public Ran run (string[] argv, string[]? env = null, string? cwd = null, double timeout = 120, bool merge = false) {
        var r = new Ran ();
        Pid pid;
        int out_fd = -1, err_fd = -1;
        var flags = SpawnFlags.DO_NOT_REAP_CHILD | (env != null ? SpawnFlags.SEARCH_PATH_FROM_ENVP : SpawnFlags.SEARCH_PATH);
        try {
            if (merge)
                Process.spawn_async_with_pipes (cwd, argv, env, flags, () => {
                    Posix.setpgid (0, 0);
                    Posix.dup2 (1, 2);
                }, out pid, null, out out_fd, null);
            else
                Process.spawn_async_with_pipes (cwd, argv, env, flags, () => {
                    Posix.setpgid (0, 0);
                }, out pid, null, out out_fd, out err_fd);
        } catch (SpawnError e) {
            r.status = 127;
            r.err_text = e.message;
            return r;
        }
        var bufs = new ByteArray[] {new ByteArray (), new ByteArray ()};
        int[] fds = {out_fd, err_fd};
        var now = get_monotonic_time ();
        var deadline = now + (int64) (timeout * TimeSpan.SECOND);
        int64 grace = -1;   // once it has ended: how long its pipes are still read
        var ended = false;
        int status = 0;
        var chunk = new uint8[65536];
        while (true) {
            if (!ended) {
                var w = Posix.waitpid ((Posix.pid_t) pid, out status, Posix.WNOHANG);
                if (w == (Posix.pid_t) pid) {
                    ended = true;
                    grace = get_monotonic_time () + 2 * TimeSpan.SECOND;
                }
            }
            var open = fds[0] >= 0 || fds[1] >= 0;
            if (ended && (!open || get_monotonic_time () > grace))
                break;
            if (!ended && (get_monotonic_time () > deadline || AtomicInt.get (ref stopped) != 0)) {
                Posix.kill (-(Posix.pid_t) pid, Posix.Signal.KILL);
                Posix.kill ((Posix.pid_t) pid, Posix.Signal.KILL);
                r.late = true;
                Posix.waitpid ((Posix.pid_t) pid, out status, 0);
                ended = true;
                grace = get_monotonic_time () + TimeSpan.SECOND / 2;
                continue;
            }
            if (!open) {
                Thread.usleep (10000);
                continue;
            }
            Posix.pollfd[] polled = {};
            int[] which = {};
            for (var i = 0; i < 2; i++) {
                if (fds[i] < 0)
                    continue;
                polled += Posix.pollfd () { fd = fds[i], events = Posix.POLLIN };
                which += i;
            }
            var n = Posix.poll (polled, 100);
            if (n <= 0)
                continue;
            for (var k = 0; k < polled.length; k++) {
                if (polled[k].revents == 0)
                    continue;
                var i = which[k];
                var got = Posix.read (fds[i], chunk, chunk.length);
                if (got > 0) {
                    bufs[i].append (chunk[0:got]);
                } else if (got == 0 || (Posix.errno != Posix.EINTR && Posix.errno != Posix.EAGAIN)) {
                    Posix.close (fds[i]);
                    fds[i] = -1;
                }
            }
        }
        foreach (var fd in fds)
            if (fd >= 0)
                Posix.close (fd);
        Process.close_pid (pid);
        r.status = Process.if_exited (status) ? Process.exit_status (status) : -(int) Process.term_sig (status);
        r.out_text = text_of (bufs[0]);
        r.err_text = text_of (bufs[1]);
        return r;
    }

    /* Bytes as text: UTF-8, each piece that isn't a U+FFFD, a zero byte too (the text
     * would end there, and leave out the checks after it). */
    string text_of (ByteArray b) {
        return b.len > 0 ? ((string) b.data).make_valid ((ssize_t) b.len) : "";
    }

    /* The lines of a text, without their ends. */
    public string[] lines_of (string text) {
        string[] out_lines = {};
        foreach (var line in text.replace ("\r\n", "\n").split ("\n"))
            out_lines += line;
        if (out_lines.length > 0 && out_lines[out_lines.length - 1] == "")
            out_lines = out_lines[0:out_lines.length - 1];
        return out_lines;
    }

    // ── Scratch copies ──

    /* rice.toml as hyppuccin ships it, which the tests read instead of yours (hyppuccin's
     * decision, 2026-12-05), so your own settings never fail them: your file with every
     * setting back at its default (Leadfile.DEFAULTS, which the shipped file matches) and
     * your own tables emptied. Its comments, order and keys stay, so a setting the file
     * lacks, or one with no default, still shows. On GitHub the file is the shipped one. */
    public string shipped_lead (string root = ROOT ()) throws Error {
        string text;
        FileUtils.get_contents (Path.build_filename (root, "rice.toml"), out text);
        foreach (var e in Leadfile.key_values (text).entries.data) {
            if (e.section in OWN_TABLES) {
                text = Leadfile.without_key (text, e.section, e.key);
                continue;
            }
            var top = new Json.Node (Json.NodeType.OBJECT);
            top.set_object (Leadfile.DEFAULTS ());
            Json.Node? d = top;
            string[] path = e.section != null ? e.section.split (".") : new string[0];
            path += e.key;
            foreach (var k in path)
                d = d != null && d.get_node_type () == Json.NodeType.OBJECT && d.get_object ().has_member (k)
                    ? d.get_object ().get_member (k) : null;
            if (d != null && d.get_node_type () != Json.NodeType.OBJECT)
                text = Leadfile.with_key (text, e.section, e.key, d);
        }
        return text;
    }

    /* What the rice.toml in root has that isn't as shipped: a setting whose value isn't its
     * default, and what's in your own tables. */
    public string[] not_as_shipped (string root) throws Error {
        var lead = Toml.load (Path.build_filename (root, "rice.toml")).get_object ();
        var off = new GenericArray<string> ();
        differences (lead, Leadfile.DEFAULTS (), "", off);
        string[] names = {};
        foreach (var o in off.data)
            names += o;
        return names;
    }

    void differences (Json.Object have, Json.Object defaults, string prefix, GenericArray<string> off) {
        foreach (var k in have.get_members ()) {
            var v = have.get_member (k);
            var name = prefix + k;
            var d = defaults.has_member (k) ? defaults.get_member (k) : null;
            if (v.get_node_type () == Json.NodeType.OBJECT && (d == null || d.get_node_type () == Json.NodeType.OBJECT))
                differences (v.get_object (), d != null ? d.get_object () : new Json.Object (), name + ".", off);
            else if (d == null || Leadfile.toml_value (v) != Leadfile.toml_value (d))
                off.add ("%s = %s".printf (name, Leadfile.toml_value (v)));
        }
    }

    /* Copy the folder src to dest without the names in skip (null: NOT_COPIED), at any
     * depth: links followed, a dangling one left out, each file with its mode and times. */
    public void copy_tree (string src, string dest, string[]? skip = null) throws Error {
        DirUtils.create_with_parents (dest, 0755);
        var dir = Dir.open (src);
        string? name;
        while ((name = dir.read_name ()) != null) {
            if (skip == null ? name in NOT_COPIED : name in skip)
                continue;
            var s = Path.build_filename (src, name);
            var d = Path.build_filename (dest, name);
            if (!FileUtils.test (s, FileTest.EXISTS))   // a dangling link
                continue;
            if (FileUtils.test (s, FileTest.IS_DIR))
                copy_tree (s, d, skip);
            else if (FileUtils.test (s, FileTest.IS_REGULAR))
                File.new_for_path (s).copy (File.new_for_path (d), FileCopyFlags.OVERWRITE | FileCopyFlags.ALL_METADATA);
        }
        Posix.Stat st;
        if (Posix.stat (src, out st) == 0)
            Posix.chmod (dest, st.st_mode & 07777);
    }

    /* Every generated file of the copy at `tree` drawn from its rice.toml: only drawn, no
     * apply, no reloads. Hyprland isn't asked for its screens (a stand-in hyprctl knows
     * none), so the wallpaper is used as it is, nothing scaled into your cache. */
    public void draw (string tree) throws Error {
        var aside = tree + "-draw";
        var bin = Path.build_filename (aside, "bin");
        DirUtils.create_with_parents (bin, 0755);
        FileUtils.set_contents (Path.build_filename (bin, "hyprctl"), "#!/bin/sh\necho '[]'\n");
        FileUtils.chmod (Path.build_filename (bin, "hyprctl"), 0755);
        string[] names = {"PATH", "XDG_CACHE_HOME", "XDG_STATE_HOME", "HYPPUCCIN_ROOT"};
        string?[] saved = {};
        foreach (var n in names)
            saved += Environment.get_variable (n);
        Environment.set_variable ("PATH", bin + ":" + (saved[0] ?? "/usr/bin"), true);
        Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (aside, "cache"), true);
        Environment.set_variable ("XDG_STATE_HOME", Path.build_filename (aside, "state"), true);
        Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
        Error? failed = null;
        try {
            Rice.render_all (Rice.context ());
        } catch (Rice.Exit e) {   // rice reports a template error by exiting: a failed check, not the end of the run
            failed = new IOError.FAILED ("the copy's templates don't draw: %s", e.message);
        } catch (Error e) {
            failed = e;
        }
        for (var i = 0; i < names.length; i++) {
            if (saved[i] != null)
                Environment.set_variable (names[i], saved[i], true);
            else
                Environment.unset_variable (names[i]);
        }
        if (failed != null)
            throw failed;
    }

    /* A copy of the project in dest, without NOT_COPIED, with rice.toml as shipped
     * (shipped_lead) and every generated file drawn from it, so your theme and fonts never
     * reach a test: Settings' look comes from the drawn desktop/theme.ini, and a wide font
     * of yours wrapped its subtitles. stub_rice: the `rice` script is a stand-in (Settings
     * ran `rice apply` after a save, which would reload the live desktop). Not built: make
     * -C dest test builds its programs. */
    public string scratch_tree (string dest, bool stub_rice = true) throws Error {
        copy_tree (ROOT (), dest);
        FileUtils.set_contents (Path.build_filename (dest, "rice.toml"), shipped_lead ());
        draw (dest);
        if (stub_rice) {
            FileUtils.set_contents (Path.build_filename (dest, "rice"), STUB_RICE);
            FileUtils.chmod (Path.build_filename (dest, "rice"), 0755);
        }
        return dest;
    }

    /* env (default: this one) with its own XDG state, data and cache folders under base;
     * home: its own HOME and config too, and nothing of the desktop session (for tests
     * that need no window). */
    public string[] own_dirs (string base_dir, string[]? env = null, bool home = false) {
        var e = env ?? Environ.get ();
        string[,] names = {{"XDG_STATE_HOME", "state"}, {"XDG_DATA_HOME", "data"}, {"XDG_CACHE_HOME", "cache"},
                           {"HOME", "home"}, {"XDG_CONFIG_HOME", "home/.config"}, {"XDG_RUNTIME_DIR", "run"}};
        var count = home ? 6 : 3;
        if (home) {
            foreach (var k in new string[] {"HYPRLAND_INSTANCE_SIGNATURE", "WAYLAND_DISPLAY", "DISPLAY", "SWAYSOCK"})
                e = Environ.unset_variable (e, k);
            e = Environ.set_variable (e, "GIT_CONFIG_NOSYSTEM", "1", true);
            e = Environ.set_variable (e, "LC_ALL", "C.UTF-8", true);
        }
        for (var i = 0; i < count; i++) {
            var dir = Path.build_filename (base_dir, names[i, 1]);
            e = Environ.set_variable (e, names[i, 0], dir, true);
            DirUtils.create_with_parents (dir, 0755);
        }
        if (home)
            FileUtils.chmod (Path.build_filename (base_dir, "run"), 0700);   // what XDG_RUNTIME_DIR must be
        return e;
    }

    // Hyprland keeps the GTK test windows (class rice-test) on a special workspace nobody
    // looks at: they never show or take focus, and still draw (render_unfocused), so the
    // tests measure and type as on screen. At the size Settings' pop-ups get (hyprland.lua,
    // rice-popup). Added for the run; a config reload drops it.
    public const string HIDE_RULE = "hl.window_rule({ name = \"rice-tests\", match = { class = \"^rice-test$\" }, "
        + "float = true, size = \"900 560\", workspace = \"special:rice-tests silent\", no_initial_focus = true, "
        + "render_unfocused = true, no_anim = true })";

    /* Whether Hyprland took HIDE_RULE. Asked again before each program that opens
     * windows: a config reload (yours, from Settings, while the tests run) drops it. */
    public bool hide_test_windows () {
        var r = run ({"hyprctl", "eval", HIDE_RULE}, null, null, 5);
        return !r.late && r.status == 0 && r.out_text.strip () == "ok";
    }

    /* A session bus of a test's own, where nothing can be started by asking for it (bus.conf) */
    public string[] OWN_BUS (string root = ROOT ()) {
        return {"dbus-run-session", "--config-file=" + Path.build_filename (root, "tests/bus.conf"), "--"};
    }

    public bool has_display () {
        return (Environment.get_variable ("WAYLAND_DISPLAY") ?? "") != "";
    }

    public bool in_hyprland () {
        return (Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") ?? "") != "";
    }

    public bool installed (string tool) {
        return Environment.find_program_in_path (tool) != null;
    }

    /* Run a check program (build/tests/*-test): each line "PASS name" or "FAIL
     * name<TAB>detail" is a check; "SUMMARY text" says what the group's line says when
     * every check passed; "END" is its last line, or it stopped before its last check;
     * everything else it prints goes to the log (the group's lines). */
    public void program_checks (Group g, string name, string[] cmd, string[] env, double timeout = 120,
                                string? cwd = null) {
        var r = run (cmd, env, cwd, timeout);
        string[] logged = {"$ " + string.joinv (" ", cmd)};
        foreach (var l in lines_of (r.out_text))
            logged += l;
        foreach (var l in lines_of (r.err_text))
            logged += l;
        g.log (logged);
        var n = g.results.length;
        var ended = false;
        foreach (var line in lines_of (r.out_text)) {
            ended = line == "END";
            if (line.has_prefix ("PASS ") || line.has_prefix ("FAIL ")) {
                var rest = line.substring (5);
                var tab = rest.index_of_char ('\t');
                g.check (tab < 0 ? rest : rest.substring (0, tab), line.has_prefix ("PASS"),
                         tab < 0 ? "" : rest.substring (tab + 1));
            } else if (line.has_prefix ("SUMMARY ")) {
                g.summary = line.substring (8);
            }
        }
        // something null where the C code wants it (a text, an object): GLib leaves out the call, and a
        // check with it. A handler the checks call themselves has no event to look at: that one's no mistake
        foreach (var l in lines_of (r.err_text))
            if ("-CRITICAL **:" in l.replace (" CRITICAL", "-CRITICAL") && !("'GDK_IS_EVENT (event)'" in l))
                g.check (name + " made every call it meant to", false, l);
        var all_ok = true;
        for (var i = n; i < g.results.length; i++)
            all_ok = all_ok && g.results[i].ok;
        if (r.late) {
            g.check (name + " finished", false, AtomicInt.get (ref stopped) != 0 ? "stopped"
                     : "timed out after %g s".printf (timeout));
        } else if (!ended || g.results.length == n || (r.status != 0 && (all_ok || r.status != 1))) {
            // it stopped before its last line, it reported nothing (an error while its window
            // starts is only printed), it
            // failed without a FAIL line, or it ended otherwise than with the 1 that goes
            // with one (a crash): it didn't finish
            var last = "exit %d%s".printf (r.status, ended ? "" : ", before its last line (END)");
            foreach (var l in lines_of (r.err_text))
                if (l.strip () != "")
                    last = l;
            g.check (name + " ran to the end", false, last);
        }
    }
}
