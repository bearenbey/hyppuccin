/* ./test, in Vala (tests/test.sh builds the project with make, then runs this): checks
 * hyppuccin after a change. Each tier makes a scratch copy of the project (tests/lib.vala
 * scratch_tree) with the programs test.sh's make just built (make test in the copy then
 * has nothing to do), and runs the check programs in build/tests/ side by side, each on a
 * session bus of its own, with its own folders; each program's lines "PASS name" /
 * "FAIL name<TAB>detail" are its checks, and a group is one line of the output, with the
 * failures under it (every check with --verbose), shown in the order below as each is done.
 *
 * quick (after any change): the build itself (Vala: every program and test program
 * builds, and valac warns about nothing), then one group per check program, named after
 * what it checks; quick-test's four groups keep ./test quick's old names (install.sh,
 * Pop-up quiet, Fixed bugs, Design rules). Settings' checks (settings-test, settings2-test)
 * are part of quick, and the settings tier on its own (it isn't run twice when quick is
 * named too); `hyppuccin update`'s (update-test) are the update tier. A program that
 * opens windows runs only in a Hyprland session, once Hyprland took the rule that keeps
 * them on a hidden workspace (tests/lib.vala HIDE_RULE). --shots (the Settings checks'
 * screenshots) is refused: no check takes screenshots yet. */
namespace Runner {
    const string DOC = """./test checks hyppuccin after a change.

    ./test                 the quick tier: after any change (about 50 s); Settings
                           clicked through is part of it (a hidden Settings window
                           opens)
    ./test update          `hyppuccin update` against a stand-in GitHub (about 25 s)
    ./test settings        only Settings clicked through: its pages, Undo, Ctrl + Z,
                           saving (about 35 s)
    ./test all             every tier; tiers can be named together (./test quick update)
    -v, --verbose          list every check, not only the failures
    --keep                 keep the scratch folders, and say where they are

What each tier runs is at the top of tests/runner.vala, and what each check program
checks at the top of its tests/*_test.vala. Tests work on scratch copies of the project,
built there with make, with their own state and a stand-in `rice`, so they don't change
your settings or reach the running desktop; `hyppuccin doctor` (in quick) only reads
them. A window opens only on a workspace nobody looks at. Everything it prints goes to
~/.local/state/rice/test-<date>.log (it keeps the last five). Exit status: 0 when no
check failed. A group that can't run here is skipped, and the last line counts those.""";

    [Flags]
    enum Needs {
        NONE = 0,
        DISPLAY = 1,    // opens windows: a Hyprland session, and the hide rule first
        BUS = 2,        // a session bus of its own (OWN_BUS), or it isn't run
        REAL_RICE = 4,  // the copy's built bin/rice, not the stand-in
        OWN_TREE = 8    // writes into the copy: a copy of the built copy of its own
    }

    /* A check program, and the group it makes. */
    class Prog : Object {
        public string title;
        public string name;
        public string[] args;
        public Needs needs;
        public string what;
        public double timeout;

        public Prog (string title, string name, string[] args, Needs needs, string what, double timeout = 240) {
            this.title = title;
            this.name = name;
            this.args = args;
            this.needs = needs;
            this.what = what;
            this.timeout = timeout;
        }
    }

    const Needs WINDOWS = Needs.DISPLAY | Needs.BUS;

    /* Each tier's programs, in order; the build comes first in each. */
    GenericArray<Prog> programs_of (string tier) {
        var p = new GenericArray<Prog> ();
        if (tier == "quick") {
            p.add (new Prog ("hyppuccin doctor and fetch, small tools", "tools3-test", {}, Needs.BUS | Needs.REAL_RICE,
                             "doctor, fetch, Super + E, About's disks, emoji, the boot splash, xallow"));
            p.add (new Prog ("The tools' foundation", "tools-test", {}, Needs.NONE,
                             "TOML, rice.toml's edits and defaults, the terminal's look, the source, theme maths"));
            p.add (new Prog ("rice", "ricecmd-test", {}, Needs.NONE,
                             "defaults, every template drawn and read back, rice check, set, its commands, reloads"));
            p.add (new Prog ("Templates' language", "rice-test", {}, Needs.NONE,
                             "the templates' language as Jinja2's, every template drawn as recorded"));
            p.add (new Prog ("Theme tools", "themetools-test", {}, Needs.NONE,
                             "make-themes and wallpaper, as recorded"));
            p.add (new Prog ("The kit", "kit-test", {}, WINDOWS, "common, theme, kit, panel and the sound item"));
            p.add (new Prog ("The desktop", "desktop-test", {}, WINDOWS, "desktop-shell, its front door, its pop-up"));
            p.add (new Prog ("The menus", "menus-test", {}, WINDOWS, "every menu, the app drawer's list and tools"));
            p.add (new Prog ("The bar", "bar-test", {}, WINDOWS, "the bar, its tray, what its scripts work out"));
            p.add (new Prog ("The drawers", "drawers-test", {}, WINDOWS, "the drawers' host and every drawer"));
            p.add (new Prog ("The notifications", "notifications-test", {}, WINDOWS,
                             "the service, its pop-ups, the centre, focus mode"));
            var settings = programs_of ("settings");   // a local: the array must outlive the loop
            foreach (var s in settings.data)
                p.add (s);
            p.add (new Prog ("Default apps", "mimeapps-test", {}, Needs.NONE,
                             "the kinds, the apps for each, choosing, a desktop's own list, Undo"));
            p.add (new Prog ("The viewer", "viewer-test", {"core"}, Needs.NONE,
                             "a folder's pictures in order, fitting and zooming, pictures and PDFs read, the words"));
            p.add (new Prog ("The viewer's window", "viewer-test", {"window"}, WINDOWS,
                             "the keys, the status line, what's drawn, changes on disk"));
            p.add (new Prog ("Browser", "browser-test", {"core"}, Needs.NONE,
                             "what's typed and where it goes, a site's name, the names downloads get"));
            p.add (new Prog ("Browser's window", "browser-test", {"window"}, WINDOWS,
                             "back and forward, the field, finding, zooming, downloads, permissions, new windows"));
            p.add (new Prog ("The desktop's data", "data-test", {}, Needs.BUS,
                             "battery, Bluetooth, brightness, keep-awake, media, night light, the bell, updates, "
                             + "the network, the app list, the screens"));
            p.add (new Prog ("The vault", "vault-test", {}, Needs.NONE,
                             "opening and locking, passwords kept, files moved in and out, nothing left unencrypted"));
            p.add (new Prog ("The bar's data", "data2-test", {}, Needs.NONE,
                             "graphics cards, health, weather, workspaces, bard"));
            p.add (new Prog ("Health check, home cleanup, shortcuts", "tools2-test", {}, Needs.NONE,
                             "the health check, the home cleanup, shortcuts, stock keys, shortcut keys"));
            p.add (new Prog ("aur", "aur-test", {}, Needs.NONE,
                             "what's waiting, needs found, files shown before the yes, building in order, refusals"));
            p.add (new Prog ("The terminal kit", "tui-test", {}, Needs.NONE,
                             "keys, the screen, drawing by difference, theme colours, the pieces, the terminal given back"));
            p.add (new Prog ("Notes' editing", "notes-core-test", {}, Needs.NONE,
                             "typing, undo, wrapping, Markdown colours, the notes folder"));
            p.add (new Prog ("Notes", "notes-test", {}, Needs.NONE,
                             "the list, the editor, every key, saving, changes elsewhere, the clipboard, Quick note"));
            p.add (new Prog ("Files' jobs and the Trash", "files-jobs-test", {}, Needs.NONE,
                             "the Trash, copy, move, rename, new folder, replacing, stopping, undo and redo"));
            p.add (new Prog ("Files' core", "files-core-test", {}, Needs.NONE,
                             "folders, finding, watching, glyphs, places, drives, the clipboard, what it remembers, opening"));
            p.add (new Prog ("Files", "files-test", {}, Needs.NONE,
                             "the two panes, every key, finding, renaming, copying with Undo, the Trash, go to, picking"));
            p.add (new Prog ("Music's core", "music-core-test", {}, Needs.BUS,
                             "the library and its cache, tags, covers, playlists, playing, gapless, what it remembers, the bar's player"));
            p.add (new Prog ("Music", "music-test", {}, Needs.BUS,
                             "the list, every key, finding, playlists, the time line, a song that can't play, the media keys, its place kept"));
            p.add (new Prog ("Videos", "videos-test", {}, Needs.NONE,
                             "folders and videos, finding, every key, playing in mpv, a file it can't play, changes on disk"));
            p.add (new Prog ("Logs", "logs-test", {}, Needs.NONE,
                             "the list, a log, finding, copying, long lines, a log being written, in a pipe, a program's own log"));
            p.add (new Prog ("install.sh", "quick-test", {"install"}, Needs.NONE,
                             "a dry run in a scratch copy runs to the end and changes nothing"));
            p.add (new Prog ("Pop-up quiet", "quick-test", {"on_screen"}, Needs.NONE,
                             "a pop-up's notification goes out only when its window isn't on screen"));
            p.add (new Prog ("Fixed bugs", "quick-test", {"fixed_bugs"}, Needs.NONE, "setwall, vpncheck, Neovim, tmux, selected text, muted glyph"));
            p.add (new Prog ("Design rules", "quick-test", {"design_rules"}, Needs.REAL_RICE,
                             "coffee glyph, shadow, tmux, Neovim, kitty, glyphs, help, subcommands, time of day, "
                             + "live line, dry run and under, colour forms"));
        } else if (tier == "update") {
            p.add (new Prog ("hyppuccin update and source", "update-test", {}, Needs.NONE,
                             "update and source against a stand-in GitHub"));
        } else if (tier == "settings") {
            p.add (new Prog ("Settings, first half", "settings-test", {}, WINDOWS | Needs.OWN_TREE,
                             "the first half's pages, the window, Undo, saving, Ctrl + Z, the words", 600));
            p.add (new Prog ("Settings, second half", "settings2-test", {}, WINDOWS | Needs.OWN_TREE,
                             "the second half's pages, Undo, saving, keys, the words", 600));
        }
        return p;
    }

    const string[] TIERS = {"quick", "update", "settings"};
    const string[] TIER_TITLES = {"Quick", "Update", "Settings"};

    /* The check programs among targets that no tier runs. */
    string[] in_no_tier (string[] targets) {
        string[] run = {"build/tests/runner"};
        foreach (var tier in TIERS) {
            var progs = programs_of (tier);
            foreach (var p in progs.data)
                run += "build/tests/" + p.name;
        }
        string[] left = {};
        foreach (var t in targets)
            if (t.has_prefix ("build/tests/") && !(t in run))
                left += t;
        return left;
    }

    string ROOT;

    /* What a tier's build gave: its copy, each target built (or why not), and why nothing
     * can run (no copy, no valac). */
    class Built : Object {
        public string tree = "";
        public string? none = null;   // why there's nothing to run
        public HashTable<string, string> why_not = new HashTable<string, string> (str_hash, str_equal);
        public bool real_rice = false;   // a built bin/rice is kept aside (build/rice.real)
        // for the build's checks (build_checks): every target, the ones make built in the
        // copy, valac's warnings there, and make's last line when it failed
        public string[] targets = {};
        public HashTable<string, bool> made = new HashTable<string, bool> (str_hash, str_equal);
        public GenericArray<string> warnings = new GenericArray<string> ();
        public string? make_failed = null;
    }

    /* A command run beside others (run_all), and what it gave. */
    class Cmd : Object {
        public string target;
        public string[] argv;
        public Lib.Ran? ran = null;

        public Cmd (string target, string[] argv) {
            this.target = target;
            this.argv = argv;
        }
    }

    /* The commands, at most `width` at once, each in cwd, stdout and stderr together. */
    void run_all (GenericArray<Cmd> cmds, string cwd, int width) {
        int next = 0;
        Thread<void>[] threads = {};
        for (var k = 0; k < int.min (width, cmds.length); k++) {
            threads += new Thread<void> (null, () => {
                int i;
                while ((i = AtomicInt.add (ref next, 1)) < cmds.length)
                    cmds[i].ran = Lib.run (cmds[i].argv, null, cwd, 300, true);
            });
        }
        foreach (var t in threads)
            t.join ();
    }

    /* Every target the copy's mk/*.mk name: bin/NAME for a program, build/tests/NAME for
     * a check program. */
    string[] targets_of (string tree) {
        string[] found = {};
        try {
            var re = new Regex ("\\$\\(call (program|checks),\\s*([^,)\\s]+)\\s*,");
            var dir = Dir.open (Path.build_filename (tree, "mk"));
            string? name;
            string[] files = {};
            while ((name = dir.read_name ()) != null)
                if (name.has_suffix (".mk"))
                    files += name;
            qsort_with_data<string> (files, sizeof (string), (a, b) => strcmp (a, b));
            foreach (var f in files) {
                string text;
                FileUtils.get_contents (Path.build_filename (tree, "mk", f), out text);
                MatchInfo m;
                for (re.match (text, 0, out m); m.matches (); m.next ())
                    found += (m.fetch (1) == "program" ? "bin/" : "build/tests/") + m.fetch (2);
            }
        } catch (Error e) {
        }
        return found;
    }

    /* The tier's copy, drawn, with the project's bin/ and build/ as test.sh's make (make
     * test) just built them: copied with their times, so make test in the copy (its output to
     * the log) has nothing to do, unless something there is out of date (the runner run on
     * its own), which it builds as before. What make said is kept for build_checks. */
    void build (Lib.Group g, string tier_dir, Built b) throws Error {
        foreach (var tool in new string[] {"valac", "make"}) {
            if (!Lib.installed (tool)) {
                b.none = tool + " isn't installed";
                g.skip (b.none);
                return;
            }
        }
        b.none = "there's no built copy (Vala, above)";
        b.tree = Lib.scratch_tree (Path.build_filename (tier_dir, "tree"));
        foreach (var d in new string[] {"bin", "build"}) {
            var from = Path.build_filename (ROOT, d);
            if (FileUtils.test (from, FileTest.IS_DIR))
                Lib.copy_tree (from, Path.build_filename (b.tree, d), {});
        }
        var jobs = (int) get_num_processors ();
        string[] cmd = {"make", "-k", "-j%d".printf (jobs), "--output-sync=target", "-C", b.tree, "test"};
        var r = Lib.run (cmd, null, null, 900, true);
        string[] logged = {"$ " + string.joinv (" ", cmd)};
        var lines = Lib.lines_of (r.out_text);
        foreach (var l in lines)
            logged += l;
        g.log (logged);
        // with --output-sync, a target's lines come together, after its "  valac  TARGET"
        var errors = new HashTable<string, string> (str_hash, str_equal);
        var target = "";
        MatchInfo m;
        var missing = new Regex ("^make(?:\\[\\d+\\])?: \\*\\*\\* No rule to make target '([^']+)', needed by '([^']+)'");
        var failed = new Regex ("^make(?:\\[\\d+\\])?: \\*\\*\\* \\[[^\\]]*: ([^\\]]+)\\] Error");
        var unmade = new HashTable<string, bool> (str_hash, str_equal);   // make couldn't build them here
        foreach (var line in lines) {
            if (line.has_prefix ("  valac  ")) {
                target = line.substring (9).strip ();
                b.made[target] = true;
            } else if (missing.match (line, 0, out m)) {
                unmade[m.fetch (2)] = true;
                if (!errors.contains (m.fetch (2)))
                    errors[m.fetch (2)] = m.fetch (1) + " isn't there";
            } else if (failed.match (line, 0, out m)) {
                unmade[m.fetch (1)] = true;
                target = "";
            } else if (line.has_prefix ("make")) {
                target = "";
            } else if (target != "" && line.contains ("error:") && !errors.contains (target)) {
                errors[target] = line.replace (b.tree + "/", "").strip ();
            } else if (line.contains ("warning:")) {
                b.warnings.add ((target != "" ? target + ": " : "") + line.replace (b.tree + "/", "").strip ());
            }
        }
        if (r.late) {
            g.check ("make test finished", false, "timed out after 900 s");
            return;
        }
        var all_built = true;
        b.targets = targets_of (b.tree);
        foreach (var t in b.targets) {
            var path = Path.build_filename (b.tree, t);
            if (t in unmade)   // what's there is the project's build of older sources: gone, as in a new copy
                FileUtils.remove (path);
            if (!FileUtils.test (path, FileTest.IS_EXECUTABLE)) {
                b.why_not[t] = errors[t] ?? "not built: what make said is in the log";
                all_built = false;
            }
        }
        if (r.status != 0 && all_built) {
            b.make_failed = "exit %d".printf (r.status);
            foreach (var l in lines)
                if (l.has_prefix ("make"))
                    b.make_failed = l;
        }
        // the copy's `rice` is a stand-in (lib.vala STUB_RICE), and so is its built bin/rice
        // but for the programs that need it (REAL_RICE, in a copy of their own): kept aside
        var rice = Path.build_filename (b.tree, "bin/rice");
        if (FileUtils.test (rice, FileTest.IS_EXECUTABLE)) {
            File.new_for_path (rice).copy (File.new_for_path (Path.build_filename (b.tree, "build/rice.real")),
                                           FileCopyFlags.OVERWRITE | FileCopyFlags.ALL_METADATA);
            b.real_rice = true;
        }
        stub_rice (b.tree, false, b.real_rice);
        b.none = null;
    }

    /* The build's checks, beside the check programs (it writes nothing in the copy): one
     * per program, and none of valac's warnings. A program make built in the copy, make
     * spoke for (build); the rest, test.sh's make built, so valac reads each one's sources
     * again, with make test's own command (make -n -B) but for its C only (-C: no C
     * compiler, the slow part, whose warnings -w hides anyway). So the warnings are this
     * run's, of the sources as they are now, and a valac that can't read them fails the
     * program's check. */
    void build_checks (Lib.Group g, string tier_dir, Built b) throws Error {
        var listed = Lib.run ({"make", "-n", "-B", "-C", b.tree, "test"}, null, null, 120);
        if (listed.status != 0)
            throw new IOError.FAILED ("make -n -B test: exit %d %s", listed.status, listed.err_text.strip ());
        var curdir = Posix.realpath (b.tree) ?? b.tree;
        var cmds = new GenericArray<Cmd> ();
        var niced = Lib.installed ("nice");   // the check programs beside it come first
        foreach (var line in Lib.lines_of (listed.out_text)) {
            string[] argv;
            try {
                Shell.parse_argv (line, out argv);
            } catch (ShellError e) {
                continue;
            }
            if (argv.length == 0 || Path.get_basename (argv[0]) != "valac")
                continue;
            string? target = null;
            string[] c = niced ? new string[] {"nice", "-n", "10"} : new string[0];
            c += argv[0];
            c += "-C";
            c += "-d";
            c += Path.build_filename (tier_dir, "C", "%02d".printf (cmds.length + 1));
            for (var i = 1; i < argv.length; i++) {
                if (argv[i] in new string[] {"-X", "-o", "-d"} && i + 1 < argv.length) {
                    if (argv[i] == "-o")
                        target = argv[i + 1].has_prefix (curdir + "/") ? argv[i + 1].substring (curdir.length + 1)
                                 : argv[i + 1];
                    i++;
                    continue;
                }
                c += argv[i];
            }
            if (target != null && !b.made.contains (target) && !b.why_not.contains (target))
                cmds.add (new Cmd (target, c));
        }
        run_all (cmds, b.tree, (int) get_num_processors ());
        g.log ({"$ valac -C …: each program test.sh's make built, read again (make -n -B -C %s test)".printf (b.tree)});
        var errors = new HashTable<string, string> (str_hash, str_equal);
        foreach (var c in cmds.data) {
            g.log ({"  valac  " + c.target});
            foreach (var line in Lib.lines_of (c.ran.out_text)) {
                g.log ({line});
                if (line.contains ("error:") && !errors.contains (c.target))
                    errors[c.target] = line.replace (b.tree + "/", "").strip ();
                else if (line.contains ("warning:"))
                    b.warnings.add (c.target + ": " + line.replace (b.tree + "/", "").strip ());
            }
            if (c.ran.late || (c.ran.status != 0 && !errors.contains (c.target)))
                errors[c.target] = c.ran.late ? "valac timed out after 300 s" : "valac: exit %d".printf (c.ran.status);
        }
        int programs = 0, tests = 0;
        foreach (var t in b.targets) {
            var why = b.why_not[t] ?? errors[t];
            if (why != null) {
                // nothing
            } else if (t.has_prefix ("bin/")) {
                programs++;
            } else {
                tests++;
            }
            g.check (t + " builds", why == null, why ?? "");
        }
        var left = in_no_tier (b.targets);
        g.check ("every check program is in a tier", left.length == 0, string.joinv (", ", left));
        // on GitHub the project's rice.toml is the shipped one; here it's yours, which never fails a check
        if (Environment.get_variable ("GITHUB_ACTIONS") == "true") {
            var off = Lib.not_as_shipped (ROOT);
            g.check ("rice.toml is shipped with every setting at its default", off.length == 0, string.joinv (", ", off));
        }
        if (b.make_failed != null)
            g.check ("make test ends well", false, b.make_failed);
        var warnings = b.warnings.data;
        g.check ("valac warns about nothing", warnings.length == 0,
                 string.joinv (" / ", warnings.length > 3 ? warnings[0:3] : warnings)
                 + (warnings.length > 3 ? " (%d in all)".printf (warnings.length) : ""));
        g.summary = "%d programs and %d check programs build, with no warnings".printf (programs, tests);
    }

    /* The copy's bin/rice: the stand-in, or (real) the one it built. */
    void stub_rice (string tree, bool real, bool have_real) throws Error {
        var rice = Path.build_filename (tree, "bin/rice");
        FileUtils.unlink (rice);
        if (real && have_real) {
            File.new_for_path (Path.build_filename (tree, "build/rice.real")).copy (
                File.new_for_path (rice), FileCopyFlags.OVERWRITE | FileCopyFlags.ALL_METADATA);
        } else {
            DirUtils.create_with_parents (Path.get_dirname (rice), 0755);
            FileUtils.set_contents (rice, Lib.STUB_RICE);
            FileUtils.chmod (rice, 0755);
        }
    }

    /* Each file under root (relative) → its size and time: what a program changed. */
    void snapshot (string root, string rel, HashTable<string, string> into) {
        try {
            var dir = Dir.open (Path.build_filename (root, rel));
            string? name;
            while ((name = dir.read_name ()) != null) {
                var r = rel == "" ? name : rel + "/" + name;
                Posix.Stat st;
                if (Posix.lstat (Path.build_filename (root, r), out st) != 0)
                    continue;
                if (Posix.S_ISDIR (st.st_mode))
                    snapshot (root, r, into);
                else
                    into[r] = "%lld %lld.%09ld".printf ((int64) st.st_size, (int64) st.st_mtim.tv_sec,
                                                        st.st_mtim.tv_nsec);
            }
        } catch (FileError e) {
        }
    }

    /* The files that differ between two snapshots, sorted. */
    string[] changed (HashTable<string, string> before, HashTable<string, string> after) {
        var out_paths = new GenericArray<string> ();
        foreach (var k in after.get_keys ())
            if (before[k] != after[k])
                out_paths.add (k);
        foreach (var k in before.get_keys ())
            if (!after.contains (k))
                out_paths.add (k);
        out_paths.sort (strcmp);
        return out_paths.steal ();
    }

    /* One check program, as its group: what it needs first, then its lines. A program
     * that shares the copy must leave it as it was; one that writes there (OWN_TREE), or
     * runs the copy's real bin/rice (REAL_RICE: the shared copy keeps its stand-in for the
     * programs beside it), gets a copy of its own. It runs beside the others, so it writes
     * only into its group (its lines for the log too), never on the terminal. */
    void run_program (Lib.Group g, Prog p, Built b, string base_dir) throws Error {
        if (b.none != null) {
            g.skip (b.none);
            return;
        }
        var exe = Path.build_filename (b.tree, "build/tests", p.name);
        if (b.why_not.contains ("build/tests/" + p.name)) {
            g.skip ("build/tests/%s didn't build (Vala, above)".printf (p.name));
            return;
        }
        // one built before its line in mk/*.mk went is still there, and checks what was
        if (!(("build/tests/" + p.name) in b.targets) || !FileUtils.test (exe, FileTest.IS_EXECUTABLE)) {
            g.check (p.name + " is built", false, "no mk/*.mk builds build/tests/" + p.name);
            return;
        }
        if (Needs.DISPLAY in p.needs && !(Lib.has_display () && Lib.in_hyprland ())) {
            g.skip ("only a Hyprland session keeps their windows out of sight");
            return;
        }
        var own_bus = Lib.installed ("dbus-run-session");
        if (Needs.BUS in p.needs && !own_bus) {
            g.skip ("dbus-run-session isn't installed");
            return;
        }
        if (Needs.DISPLAY in p.needs
            && !g.check ("Hyprland keeps the test windows out of sight", Lib.hide_test_windows (),
                         "hyprctl eval didn't take the rule, so no window was opened"))
            return;
        var tree = b.tree;
        DirUtils.create_with_parents (base_dir, 0755);
        var real = Needs.REAL_RICE in p.needs;
        if (Needs.OWN_TREE in p.needs || real) {   // a copy of the built copy (cp -a: as it is)
            tree = Path.build_filename (base_dir, "tree");
            var r = Lib.run ({"cp", "-a", b.tree, tree}, null, null, 120);
            if (!g.check ("a copy of the built copy of its own", r.status == 0, r.err_text.strip ()))
                return;
        }
        if (real)
            stub_rice (tree, true, b.real_rice);
        var env = Lib.own_dirs (base_dir);
        // else GTK starts the portals, gvfs and the accessibility bus on the private bus
        env = Environ.set_variable (env, "GDK_DEBUG", "no-portals", true);
        env = Environ.set_variable (env, "GIO_USE_VFS", "local", true);
        env = Environ.set_variable (env, "GTK_A11Y", "none", true);
        var tmp = Path.build_filename (base_dir, "tmp");   // what it leaves goes with the scratch folder
        DirUtils.create_with_parents (tmp, 0700);
        env = Environ.set_variable (env, "TMPDIR", tmp, true);
        string[] cmd = own_bus ? Lib.OWN_BUS (ROOT) : new string[0];
        cmd += exe;
        cmd += tree;
        foreach (var a in p.args)
            cmd += a;
        // the copy it was given stays as it was (one that writes there by design has its own)
        var guarded = !(Needs.OWN_TREE in p.needs);
        var before = new HashTable<string, string> (str_hash, str_equal);
        if (guarded)
            snapshot (tree, "", before);
        Lib.program_checks (g, p.name, cmd, env, p.timeout);
        if (guarded) {
            var after = new HashTable<string, string> (str_hash, str_equal);
            snapshot (tree, "", after);
            var touched = changed (before, after);
            g.check (tree == b.tree ? "leaves the scratch copy the other checks share as it was"
                     : "leaves its scratch copy as it was", touched.length == 0,
                     string.joinv (", ", touched.length > 5 ? touched[0:5] : touched)
                     + (touched.length > 5 ? " (%d in all)".printf (touched.length) : ""));
        }
        if (g.summary == "")
            g.summary = p.what;
        g.summary = "%d check%s: %s".printf (g.results.length, g.results.length != 1 ? "s" : "", g.summary);
    }

    /* A group as one line, after its lines in the log; its failures under it (every check
     * with --verbose). */
    void show (Lib.Group g) {
        Term.log (g.logged.data);
        var n = g.results.length;
        if (g.skipped != "" && n == 0) {
            Term.warn ("%s  %sskipped: %s%s".printf (g.title, Term.MUTED, g.skipped, Term.R));
            return;
        }
        if (g.failed == 0) {
            Term.ok ("%s  %s%s%s".printf (g.title, Term.MUTED,
                                         g.summary != "" ? g.summary : "%d check%s".printf (n, n != 1 ? "s" : ""), Term.R));
            if (Term.VERBOSE)
                foreach (var r in g.results.data)
                    Term.note (r.name);
            return;
        }
        Term.error ("%s  %s%d of %d checks failed%s".printf (g.title, Term.MUTED, g.failed, n, Term.R));
        foreach (var r in g.results.data) {   // on stderr, with the line above
            if (!r.ok) {
                Term.info (r.name, true);
                if (r.detail != "")
                    Term.note (r.detail, true);
            } else if (Term.VERBOSE) {
                Term.note (r.name, true);
            }
        }
        if (g.traceback != "")
            Term.log ({g.traceback});
    }

    /* A group to show, and the work that fills it, on a thread of its own. */
    class Job : Object {
        public Lib.Group group;
        public Lib.GroupFn work;
        public int first;   // the order jobs start in: the lowest first
        public bool finished = false;   // the main thread's
        public Thread<void>? thread = null;

        public Job (Lib.Group group, owned Lib.GroupFn work, int first) {
            this.group = group;
            this.work = (owned) work;
            this.first = first;
        }
    }

    /* Ctrl + C: the scratch folders go (or are kept), and the run ends. */
    [NoReturn]
    void stop_now (string scratch, bool keep) {
        Term.status ();
        AtomicInt.set (ref Lib.stopped, 0);   // or the clean-up is stopped too
        if (keep)
            Term.note ("Scratch folders: " + scratch);
        else
            remove_tree (scratch);
        Term.die ("Stopped.");
    }

    /* The jobs side by side, at most `width` at once, started by their `first` (then in
     * their order), each group shown once it and the ones before it are done: the order
     * and the log are as if they ran one after another. Each has its own bus, folders and
     * TMPDIR, and only the build's copy in common, which none of them changes. */
    void side_by_side (GenericArray<Job> jobs, int width, string scratch, bool keep, ref int total, ref int failed,
                       ref int skipped) {
        var order = new GenericArray<Job> ();
        foreach (var j in jobs.data)
            order.add (j);
        order.sort ((a, b) => a.first - b.first);   // stable
        var done = new AsyncQueue<Job> ();
        int next = 0, running = 0, shown = 0;
        var stopping = false;
        while (true) {
            while (!stopping && running < width && next < order.length) {
                var job = order[next++];
                running++;
                job.thread = new Thread<void> (null, () => {
                    Lib.run_in (job.group, job.work);
                    done.push (job);
                });
            }
            while (!stopping && shown < jobs.length && jobs[shown].finished) {
                if (Term.TTY)
                    Term.status ();
                show (jobs[shown].group);
                total += jobs[shown].group.results.length;
                failed += jobs[shown].group.failed;
                if (jobs[shown].group.skipped != "")
                    skipped++;
                shown++;
            }
            if (running == 0 && (stopping || shown == jobs.length))
                break;
            if (Term.TTY && !stopping)   // the next to show, replaced by its result
                Term.status (jobs[shown].group.title + " …");
            var j = done.pop ();
            j.thread.join ();
            j.finished = true;
            running--;
            if (AtomicInt.get (ref Lib.stopped) != 0)
                stopping = true;   // each program running is stopped (Lib.run): wait for them, show nothing more
        }
        if (stopping)
            stop_now (scratch, keep);
    }

    string state_dir () {
        var s = Environment.get_variable ("XDG_STATE_HOME");
        return Path.build_filename (s != null && s != "" ? s : Path.build_filename (Environment.get_home_dir (), ".local/state"),
                                    "rice");
    }

    void remove_tree (string path) {
        Lib.run ({"rm", "-rf", "--", path}, null, null, 120);
    }

    int main (string[] argv) {
        Intl.setlocale (LocaleCategory.ALL, "");
        ROOT = Lib.ROOT ();
        // Term reads the theme's colours from the project (Common.root)
        var given_root = Environment.get_variable ("HYPPUCCIN_ROOT");
        Environment.set_variable ("HYPPUCCIN_ROOT", ROOT, true);
        Term.init ();
        if (given_root != null)
            Environment.set_variable ("HYPPUCCIN_ROOT", given_root, true);
        else
            Environment.unset_variable ("HYPPUCCIN_ROOT");

        string[] args = argv[1:argv.length];
        foreach (var a in args) {
            if (a == "-h" || a == "--help" || a == "help") {
                stdout.puts (DOC.strip () + "\n");
                return 0;
            }
        }
        string[] rest = {};
        var keep = false;
        for (var i = 0; i < args.length; i++) {
            if (args[i] == "--shots") {
                Term.die ("--shots isn't there yet: no check here takes screenshots.", 2);
            } else if (args[i] == "-v" || args[i] == "--verbose") {
                Term.VERBOSE = true;
            } else if (args[i] == "--keep") {
                keep = true;
            } else {
                rest += args[i];
            }
        }
        foreach (var a in rest) {
            if (a in TIERS || a == "all")
                continue;
            if (a.has_prefix ("-"))
                Term.die ("Unknown option %s. See ./test --help.".printf (a), 2);
            Term.die ("There's no tier called %s. The tiers: %s, all.".printf (a, string.joinv (", ", TIERS)), 2);
        }
        string[] tiers = {};
        foreach (var t in TIERS)
            if ("all" in rest || t in rest)
                tiers += t;
        if (tiers.length == 0)
            tiers = {"quick"};
        if ("quick" in tiers && "settings" in tiers) {   // quick has Settings' checks: not twice
            string[] once = {};
            foreach (var t in tiers)
                if (t != "settings")
                    once += t;
            tiers = once;
        }

        var state = state_dir ();
        DirUtils.create_with_parents (state, 0755);
        try {   // the last five, with this one (like install.sh)
            string[] old = {};
            var dir = Dir.open (state);
            string? name;
            while ((name = dir.read_name ()) != null)
                if (name.has_prefix ("test-") && name.has_suffix (".log"))
                    old += name;
            qsort_with_data<string> (old, sizeof (string), (a, b) => strcmp (a, b));
            for (var i = 0; i < old.length - 4; i++)
                FileUtils.unlink (Path.build_filename (state, old[i]));
        } catch (FileError e) {
        }
        Term.LOG = Path.build_filename (state, "test-%s.log".printf (new DateTime.now_local ().format ("%Y%m%d-%H%M%S")));
        Term.STEPS = tiers.length > 1 ? tiers.length : 0;
        Term.title ("hyppuccin tests", "%s · %s".printf (Term.listed (tiers), Term.home (ROOT)));
        string scratch;
        try {
            scratch = DirUtils.make_tmp ("hyppuccin-test-XXXXXX");
        } catch (FileError e) {
            Term.die ("There's no room for the scratch folders: %s.".printf (e.message));
        }
        Lib.catch_stop ();
        var started = get_real_time () / 1e6;
        int total = 0, failed = 0, skipped = 0;
        foreach (var tier in tiers) {
            var title = "";
            for (var i = 0; i < TIERS.length; i++)
                if (TIERS[i] == tier)
                    title = TIER_TITLES[i];
            Term.step (title);
            var tier_dir = Path.build_filename (scratch, tier);
            var b = new Built ();
            var progs = programs_of (tier);
            if (Term.TTY)   // what's running now, replaced by its result
                Term.status ("Vala …");
            var built = Lib.run_group ("Vala", (grp) => build (grp, tier_dir, b));   // the copy, first
            if (AtomicInt.get (ref Lib.stopped) != 0)
                stop_now (scratch, keep);
            var jobs = new GenericArray<Job> ();
            if (b.none == null)
                jobs.add (new Job (built, (grp) => build_checks (grp, tier_dir, b), 0));
            else
                jobs.add (new Job (built, (grp) => {}, 0));
            for (var n = 0; n < progs.length; n++) {
                var p = progs[n];
                var base_dir = Path.build_filename (tier_dir, "%02d".printf (n + 2));
                // the longest first: Settings' (a copy of their own), then the ones with windows
                var first = Needs.OWN_TREE in p.needs ? 1 : Needs.DISPLAY in p.needs ? 2 : 3;
                jobs.add (new Job (new Lib.Group (p.title), (grp) => run_program (grp, p, b, base_dir), first));
            }
            side_by_side (jobs, int.max (1, (int) get_num_processors ()), scratch, keep, ref total, ref failed, ref skipped);
        }
        if (keep)
            Term.note ("Scratch folders: " + scratch);
        else
            remove_tree (scratch);
        if (failed > 0)
            Term.die ("%d of %d checks failed (%s). What went wrong is listed above: fix it, then run ./test again."
                      .printf (failed, total, Term.took (started)));
        if (total == 0)
            Term.die ("No check could run: why is said above. Fix that, then run ./test again.");
        Term.last (skipped == 0 ? "All %d checks passed".printf (total)
                   : "%d checks passed, %d group%s skipped".printf (total, skipped, skipped != 1 ? "s" : ""),
                   Term.took (started));
        Term.note ("Everything it printed: " + Term.home (Term.LOG));
        return 0;
    }
}
