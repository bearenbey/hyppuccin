/* The checks of tools/make-themes.vala, tools/wallpaper.vala and tools/pyrandom.vala, and of
 * what tools/themekit.vala does with a theme that isn't as it should be, for ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   themetools-test TREE    TREE: the scratch copy, built there (make test)
 *
 * The programs run in a folder of the checks' own: a root (HYPPUCCIN_ROOT) holding
 * catppuccin-mocha.toml as hyppuccin shipped it on 2026-12-19 (tests/themetools-mocha.txt)
 * and a rice.toml naming it (every other setting at its default), a home of its own, and
 * a stand-in rsvg-convert whose "PNG" is the SVG it was given. TREE gives the programs
 * (TREE/bin) and the recorded themes (TREE/tests/themetools-*.txt). Every expected
 * text and hash here was recorded on 2026-12-19 from what the two programs made of the
 * same files, so a change in what they make is found, character for character. */

namespace ThemetoolsTest {
    int failed = 0;

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            print ("PASS %s\n", name);
        } else {
            print ("FAIL %s\t%s\n", name, (detail ?? "").make_valid ().replace ("\n", "\\n").replace ("\t", " "));
            failed++;
        }
    }

    // ── What they made ───────────────────────────────────────────────────────

    /* themes/catppuccin-mocha.toml as hyppuccin shipped it on 2026-12-19, the template every
       made theme follows (MOCHA), and themes/catppuccin-latte.toml as make-themes made it
       from MOCHA (LATTE). Fixed, as the sums below are: main () reads them from
       TREE's tests/themetools-mocha.txt and tests/themetools-latte.txt, .txt files, which
       rice check doesn't read, so their colours aren't problems of the project. */
    string MOCHA;
    string LATTE;

    /* sha256 of the themes folder after make-themes ran in it (each file sorted by
       name: name, NUL, its bytes, NUL), and how many files that is (MOCHA + 48 made). */
    const string THEMES_HASH = "77b48a80bce4e9c505fb15eff5b27c8a710d5c69a42063aed60a9fd60c3ddbe2";
    const int THEMES_COUNT = 49;

    /* sha256 of each --help. */
    const string WALLPAPER_HELP = "f152bcdccfef76276e0e06ca8563a901d0c809228d7a434fe01c50537fc3c4ab";
    const string MAKE_THEMES_HELP = "6ed69fc6a66067d033cb9db2cb6758de5d703ac2643da4e35ef2066ed03c7d60";

    /* sha256 of the SVG wallpaper drew: the scene, the theme. */
    const string[] SVGS = {
        "", "", "eccaea94907f7ab9995c8442b47a9bf1b36f0b27afb765086051aed9e3eb9a83",
        "--lofi", "", "663f35d9a9594db773e080717b67ccfb95691dd138d3937519aa1a943988cd95",
        "--space", "", "df2c647663a8f8e6fa460357eb5efd752b2060b783c125e93c21341084c74c3f",
        "--hacker", "", "8f93f70c5a702aea92e3e058716d04e55618525dc414a8bc6b351a5f1215eca3",
        "--hacker-clean", "", "ce6ddf9be8a8b6beef1814d159b3c792889f4e416b5dfbf18d228f79eaea544e",
        "", "catppuccin-latte", "a3bd6bcf03a110a7039fd7b5215735e221bf018ea2f895af8176444b60243fc1",
        "--hacker", "catppuccin-latte", "1bd6de88482eaa8ee9671196dbec61581db959cc2f03522335ac41df7776afd8",
        "", "dracula", "14d11f60904185d8bd615c3e375d3aa2735b69036f45c878ee274246da1765cb",
        "--hacker", "dracula", "d96fd309324e613b223839adb10854a48990e5d1855100dcf51a909d8e013060",
    };

    /* For each seed, recorded from Python's random module: five random (), five randint (8, 24),
       five choice () of a … g, three uniform (0, 2π), three uniform (0.2, 0.6). */
    const int64[] SEEDS = { 0, 1, 7, 11, 23, 42, 1337, 4294967296, 123456789012, -5 };
    const string[] PYRANDOM = {
        "0.84442185152504812 0.75795440294030247 0.420571580830845 0.25891675029296335 0.51127472136860852 20 17 23 19 14 e b c b g 0.59583925974640373 5.0227945079874114 6.2031325063084841 0.41302545363541088 0.48206890168850786 0.44076082975317821",
        "0.13436424411240122 0.84743373693723267 0.76377461897661403 0.2550690257394217 0.49543508709194095 22 23 20 14 11 d a g d d 3.8166454932821554 4.8201935437532013 4.372046844732135 0.30653222418290382 0.52073054679859343 0.43646137400052154",
        "0.32383276483316237 0.15084917392450192 0.65093447303985374 0.07243628666754276 0.5358820043066892 19 9 24 14 9 a d d a b 0.56996667261215872 2.6673327318360354 5.195265120949573 0.24952078445985826 0.28929558584280579 0.45097328896223571",
        "0.45237955350981862 0.55977238608049595 0.92421058402372935 0.46565007009977333 0.50784127306227111 14 13 24 23 13 a d c b a 3.3847111381682899 5.594425625212204 3.9863844035118552 0.43817460233626782 0.35846399058329392 0.38119794623232639",
        "0.92486525162594524 0.94860577799317713 0.89243334404857932 0.083550676830683623 0.59202722688573528 21 20 24 19 12 f b c d a 1.3888300850925634 2.8590564013144251 0.15561544623385143 0.23430963451050046 0.48400328009796401 0.36849934464567763",
        "0.63942679845788375 0.025010755222666936 0.27502931836911926 0.22321073814882275 0.7364712141640124 10 21 9 8 10 b b e e a 3.5264067331829754 4.4988839115664598 4.406554769620282 0.36780792838466347 0.37968361851354143 0.31127628329226509",
        "0.61775285695147064 0.53326557360500082 0.36584835924937553 0.58578735390227155 0.16568728368878083 18 20 19 17 20 f b g f g 5.7321835261039622 0.68667925417917297 5.1549616609106375 0.35949562162198578 0.22613725216803859 0.47968333264625712",
        "0.11299430095636409 0.41782886486292836 0.016676366499229101 0.6117214625782752 0.80564702125141852 18 22 8 12 10 g d e c c 4.6310206520256356 3.0105336815728525 2.9043180221269802 0.56294344037673927 0.47665554320238135 0.46455313232099599",
        "0.37701448538609916 0.02069602357922562 0.14040538980009454 0.2000884797205128 0.82700719514172538 22 15 20 20 24 b b c a c 0.90113311514278926 3.286452492502379 0.41315344446390379 0.49281326834013134 0.46541887912565505 0.53387516294542392",
        "0.62290169488970193 0.74178698926072939 0.79519356556569665 0.94245028377705031 0.7398985747399307 24 8 22 15 9 b a c d g 1.5492627990665693 3.4165502413705453 3.6061788391750405 0.20524567583556089 0.28669192018553924 0.3117929464044441",
    };

    // ── Running the programs ────────────────────────────────────────────────

    string tree;
    string dir;     // the checks' own folder
    string root;    // HYPPUCCIN_ROOT for the programs
    string home;

    class Ran {
        public int status;
        public string out_text;
        public string err_text;
    }

    Ran run (string program, string[] args, string path, string cwd) {
        var ran = new Ran ();
        string[] argv = { program == "sh" ? "/bin/sh" : Path.build_filename (tree, "bin", program) };
        foreach (var a in args)
            argv += a;
        var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        string[] env = Environ.get ();
        foreach (var k in new string[] { "WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "DISPLAY" })
            env = Environ.unset_variable (env, k);
        env = Environ.set_variable (env, "HYPPUCCIN_ROOT", root);
        env = Environ.set_variable (env, "HOME", home);
        env = Environ.set_variable (env, "XDG_CONFIG_HOME", Path.build_filename (home, ".config"));
        env = Environ.set_variable (env, "XDG_CACHE_HOME", Path.build_filename (dir, "cache"));
        env = Environ.set_variable (env, "XDG_STATE_HOME", Path.build_filename (dir, "state"));
        env = Environ.set_variable (env, "XDG_DATA_HOME", Path.build_filename (dir, "data"));
        env = Environ.set_variable (env, "PATH", path);
        env = Environ.set_variable (env, "LC_ALL", "C.UTF-8");
        launcher.set_environ (env);
        launcher.set_cwd (cwd);
        try {
            var p = launcher.spawnv (argv);
            p.communicate_utf8 (null, null, out ran.out_text, out ran.err_text);
            ran.status = p.get_if_exited () ? p.get_exit_status () : -1;
        } catch (Error e) {
            ran.status = -2;
            ran.out_text = "";
            ran.err_text = e.message;
        }
        return ran;
    }

    string read (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text;
        } catch (FileError e) {
            return "";
        }
    }

    void write (string path, string text, int mode = 0644) {
        try {
            DirUtils.create_with_parents (Path.get_dirname (path), 0755);
            FileUtils.set_contents (path, text);
            FileUtils.chmod (path, mode);
        } catch (FileError e) {
            check (@"the checks' folder takes $path", false, e.message);
        }
    }

    string sha256 (string text) {
        return Checksum.compute_for_string (ChecksumType.SHA256, text);
    }

    string[] names_in (string folder) {
        string[] names = {};
        try {
            var d = Dir.open (folder);
            for (string? n = d.read_name (); n != null; n = d.read_name ())
                names += n;
        } catch (FileError e) {
        }
        qsort_with_data<string> (names, sizeof (string), (a, b) => strcmp (a, b));
        return names;
    }

    /* THEMES_HASH's sum of a folder. */
    string folder_hash (string folder, out int count) {
        var sum = new Checksum (ChecksumType.SHA256);
        var names = names_in (folder);
        count = names.length;
        foreach (var n in names) {
            uint8[] data;
            try {
                FileUtils.get_data (Path.build_filename (folder, n), out data);
            } catch (FileError e) {
                data = {};
            }
            sum.update (n.data, n.length);
            sum.update ({ 0 }, 1);
            sum.update (data, data.length);
            sum.update ({ 0 }, 1);
        }
        return sum.get_string ();
    }

    int64 mtime (string path) {
        Posix.Stat st;
        return Posix.stat (path, out st) == 0 ? (int64) st.st_mtime : -1;
    }

    void set_mtime (string path, int64 t) {
        Posix.timespec[] times = { Posix.timespec () { tv_sec = (time_t) t, tv_nsec = 0 },
                                    Posix.timespec () { tv_sec = (time_t) t, tv_nsec = 0 } };
        Posix.utimensat (Posix.AT_FDCWD, path, times, 0);
    }

    // ── The checks ──────────────────────────────────────────────────────────

    /* ./test quick's check of every program: help on stdout (exit 0), an unknown option on
       stderr (exit 2), and nothing on stdout then. */
    void programs (string fake, string cwd) {
        string[] off = {};
        foreach (var program in new string[] { "wallpaper", "make-themes" }) {
            var h = run (program, { "--help" }, fake, cwd);
            var u = run (program, { "--no-such-option" }, fake, cwd);
            if (!(h.status == 0 && h.out_text.strip () != "" && u.status == 2 && u.err_text.strip () != ""
                  && u.out_text.strip () == ""))
                off += @"$program: $(h.status) $(u.status)";
        }
        check ("--help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)",
               off.length == 0, string.joinv ("; ", off));
    }

    void pyrandom () {
        string[] off = {};
        for (int s = 0; s < SEEDS.length; s++) {
            var r = new Pyrandom.Random (SEEDS[s]);
            var b = new StringBuilder ();
            for (int i = 0; i < 5; i++)
                b.append ("%.17g ".printf (r.random ()));
            for (int i = 0; i < 5; i++)
                b.append ("%d ".printf (r.randint (8, 24)));
            for (int i = 0; i < 5; i++)
                b.append (r.choice ({ "a", "b", "c", "d", "e", "f", "g" }) + " ");
            for (int i = 0; i < 3; i++)
                b.append ("%.17g ".printf (r.uniform (0, 2 * Math.PI)));
            for (int i = 0; i < 3; i++)
                b.append ("%.17g ".printf (r.uniform (0.2, 0.6)));
            if (b.str.chomp () != PYRANDOM[s])
                off += @"seed $(SEEDS[s]): $(b.str)";
        }
        check ("pyrandom: random (), randint (), choice () and uniform () give the recorded numbers for each seed",
               off.length == 0, string.joinv ("; ", off));
        // past its 624 numbers, where it makes the next ones out of the last (python3: random.Random (7), the 2000th)
        double[] far = {0, 0};
        int64[] seeds = {7, 42};
        for (int s = 0; s < 2; s++) {
            var r = new Pyrandom.Random (seeds[s]);
            for (int i = 0; i < 2000; i++)
                far[s] = r.random ();
        }
        check ("pyrandom: the 2000th number is Python's too", far[0] == 0.034373654913951945 && far[1] == 0.30176443514420326,
               "%.17g %.17g".printf (far[0], far[1]));
    }

    void make_themes (string fake, string cwd) {
        string themes = Path.build_filename (root, "themes");
        var h = run ("make-themes", { "--help" }, fake, cwd);
        check ("make-themes --help is its help, on stdout, exit 0",
               h.status == 0 && sha256 (h.out_text) == MAKE_THEMES_HELP && h.err_text == "", @"$(h.status) $(h.out_text)");
        var u = run ("make-themes", { "--nope" }, fake, cwd);
        var u2 = run ("make-themes", { "--help", "x" }, fake, cwd);
        check ("make-themes takes no arguments: says so on stderr, exit 2, nothing written; --help is known beside another",
               u.status == 2 && u.out_text == "" && u.err_text == "make-themes: unknown option --nope. See make-themes --help.\n"
               && u2.status == 0 && u2.out_text == h.out_text && u2.err_text == ""
               && names_in (themes).length == 1, @"$(u.status) $(u.err_text) $(u2.status) $(u2.err_text)");

        var r = run ("make-themes", {}, fake, cwd);
        int count;
        string sum = folder_hash (themes, out count);
        check ("make-themes writes the 48 published themes, byte for byte as recorded",
               r.status == 0 && r.out_text == "" && r.err_text == "" && sum == THEMES_HASH && count == THEMES_COUNT,
               @"exit $(r.status), $count files, $sum $(r.err_text)");
        string latte = read (Path.build_filename (themes, "catppuccin-latte.toml"));
        string[] want = LATTE.split ("\n"), got = latte.split ("\n");
        string first = "";
        for (int i = 0; i < int.max (want.length, got.length) && first == ""; i++)
            if (i >= want.length || i >= got.length || want[i] != got[i])
                first = @"line $(i + 1): $(i < got.length ? got[i] : "(none)")";
        check ("make-themes: Catppuccin Latte, a light theme, is as recorded, line for line", latte == LATTE, first);

        // a second run: what's unchanged keeps its mtime; what changed or went is written again
        foreach (var n in names_in (themes))
            set_mtime (Path.build_filename (themes, n), 1000000000);
        write (Path.build_filename (themes, "dracula.toml"), "changed\n");
        set_mtime (Path.build_filename (themes, "dracula.toml"), 1000000000);
        FileUtils.unlink (Path.build_filename (themes, "panda.toml"));
        r = run ("make-themes", {}, fake, cwd);
        string[] rewritten = {};
        foreach (var n in names_in (themes))
            if (mtime (Path.build_filename (themes, n)) != 1000000000)
                rewritten += n;
        sum = folder_hash (themes, out count);
        check ("make-themes leaves an unchanged theme alone (its mtime), and writes a changed or missing one again",
               r.status == 0 && sum == THEMES_HASH && string.joinv (" ", rewritten) == "dracula.toml panda.toml",
               @"exit $(r.status), rewritten: $(string.joinv (" ", rewritten))");

        string mine = Path.build_filename (themes, "panda.toml");
        string was = read (mine);
        string own = "# Made with Settings → Theme maker\n" + was;
        write (mine, own);
        r = run ("make-themes", {}, fake, cwd);
        check ("make-themes leaves a theme of your own with one of its names, and says so", r.status == 0 && read (mine) == own
               && r.err_text == "make-themes: themes/panda.toml is one of your own, so it stays as it is.\n", @"$(r.status) $(r.err_text)");
        write (mine, was);

        // what stops it: said with its name, what's wrong and what to do; exit 1
        string mocha = Path.build_filename (themes, "catppuccin-mocha.toml");
        FileUtils.rename (mocha, mocha + ".away");
        r = run ("make-themes", {}, fake, cwd);
        check ("make-themes without catppuccin-mocha.toml says it couldn't read it, and to put it back, exit 1",
               r.status == 1 && r.out_text == "" && r.err_text == "make-themes: couldn't read themes/catppuccin-mocha.toml "
               + "(no such file or directory). Put it back, then run make-themes again.\n", @"$(r.status) $(r.err_text)");
        write (mocha, "[other]\nx = 1\n");
        r = run ("make-themes", {}, fake, cwd);
        check ("make-themes with a catppuccin-mocha.toml that has no [colors] says so, exit 1",
               r.status == 1 && r.out_text == "" && r.err_text == "make-themes: themes/catppuccin-mocha.toml has no [colors] section, "
               + "and every theme is written from it. Put it back, then run make-themes again.\n", @"$(r.status) $(r.err_text)");
        FileUtils.rename (mocha + ".away", mocha);
        FileUtils.unlink (Path.build_filename (themes, "panda.toml"));
        FileUtils.chmod (themes, 0555);
        r = run ("make-themes", {}, fake, cwd);
        FileUtils.chmod (themes, 0755);
        check ("make-themes that can't write a theme names it, why, and what to do, exit 1",
               r.status == 1 && r.out_text == "" && r.err_text == "make-themes: couldn't write themes/panda.toml (permission denied). "
               + "Check the folder, then run make-themes again.\n", @"$(r.status) $(r.err_text)");
        // a theme file that isn't UTF-8 is written again; the template says so, as itself
        write (Path.build_filename (themes, "panda.toml"), "# \xff\n");
        r = run ("make-themes", {}, fake, cwd);
        sum = folder_hash (themes, out count);
        check ("make-themes writes a theme that isn't UTF-8 again", r.status == 0 && r.err_text == "" && sum == THEMES_HASH,
               @"exit $(r.status) $(r.err_text)");
        write (mocha, MOCHA + "# \xff\n");
        r = run ("make-themes", {}, fake, cwd);
        check ("make-themes with a catppuccin-mocha.toml that isn't UTF-8 says that, exit 1",
               r.status == 1 && r.out_text == "" && r.err_text == "make-themes: couldn't read themes/catppuccin-mocha.toml "
               + "(it isn't UTF-8 text). Fix it, then run make-themes again.\n", @"$(r.status) $(r.err_text)");
        write (mocha, MOCHA);

        // a folder where a theme belongs: it can't be read, and that's what's said
        string panda = Path.build_filename (themes, "panda.toml");
        FileUtils.unlink (panda);
        DirUtils.create (panda, 0755);
        r = run ("make-themes", {}, fake, cwd);
        DirUtils.remove (panda);
        check ("make-themes that can't read a theme there names it, why, and what to do, exit 1",
               r.status == 1 && r.out_text == "" && r.err_text.has_prefix ("make-themes: couldn't read themes/panda.toml (")
               && r.err_text.has_suffix ("). Check the folder, then run make-themes again.\n"), @"$(r.status) $(r.err_text)");

        // a write that fails halfway (files may be 1 KiB at most here) leaves the old theme whole
        write (Path.build_filename (themes, "panda.toml"), "the old one\n");
        r = run ("sh", { "-c", "trap '' XFSZ; ulimit -f 1; exec \"$0\"", Path.build_filename (tree, "bin/make-themes") }, fake, cwd);
        check ("make-themes that can't write a whole theme keeps the old one, says why, and leaves nothing behind, exit 1",
               r.status == 1 && r.err_text == "make-themes: couldn't write themes/panda.toml (file too large). Check the folder, "
               + "then run make-themes again.\n" && read (Path.build_filename (themes, "panda.toml")) == "the old one\n"
               && names_in (themes).length == THEMES_COUNT,
               @"$(r.status) $(r.err_text) $(read (Path.build_filename (themes, "panda.toml")).length) bytes");
        r = run ("make-themes", {}, fake, cwd);   // as it was, for what comes next
    }

    void wallpaper (string fake, string fail, string none, string cwd) {
        var h = run ("wallpaper", { "--help" }, fake, cwd);
        var h2 = run ("wallpaper", { "x.png", "-h" }, fake, cwd);
        check ("wallpaper --help (or -h, anywhere) is its help, on stdout, exit 0",
               h.status == 0 && sha256 (h.out_text) == WALLPAPER_HELP && h2.out_text == h.out_text && h2.status == 0,
               @"$(h.status) $(h.out_text)");

        for (int i = 0; i < SVGS.length; i += 3) {
            string[] args = {};
            if (SVGS[i] != "")
                args += SVGS[i];
            if (SVGS[i + 1] != "") {
                args += "--theme";
                args += SVGS[i + 1];
            }
            args += "x.png";
            args += "640";
            args += "360";
            var r = run ("wallpaper", args, fake, cwd);
            string svg = read (Path.build_filename (cwd, "x.png"));
            string what = (SVGS[i] == "" ? "the default scene" : SVGS[i].substring (2)) + (SVGS[i + 1] != "" ? " in " + SVGS[i + 1] : "");
            check (@"wallpaper: $what is the recorded SVG, character for character",
                   r.status == 0 && sha256 (svg) == SVGS[i + 2] && r.out_text == "x.png\n",
                   @"exit $(r.status) $(r.err_text) $(sha256 (svg))");
        }
        check ("wallpaper hands rsvg-convert the size and a temp file beside OUT.png, and leaves none behind",
               read (Path.build_filename (cwd, ".x.png.tmp.args")) == "-w 640 -h 360 -o .x.png.tmp\n"
               && !FileUtils.test (Path.build_filename (cwd, ".x.png.tmp"), FileTest.EXISTS),
               read (Path.build_filename (cwd, ".x.png.tmp.args")));
        var r = run ("wallpaper", { "sub//dir/./y.png", "007", "10" }, fake, cwd);
        check ("wallpaper: WIDTH and HEIGHT as int() reads them, OUT.png as pathlib writes it, its folder made",
               r.status == 0 && r.out_text == "sub/dir/y.png\n"
               && read (Path.build_filename (cwd, "sub/dir/.y.png.tmp.args")) == "-w 7 -h 10 -o sub/dir/.y.png.tmp\n",
               @"$(r.status) $(r.out_text) $(r.err_text)");

        string walls = Path.build_filename (home, "Pictures/wallpapers");
        r = run ("wallpaper", { "--lofi" }, fake, cwd);
        string out_png = Path.build_filename (walls, "hyppuccin-lofi-catppuccin-mocha-4k.png");
        check ("wallpaper with no OUT.png: ~/Pictures/wallpapers/hyppuccin-lofi-<theme>-4k.png at 3840x2160, said on stdout",
               r.status == 0 && r.out_text == out_png + "\n" && FileUtils.test (out_png, FileTest.EXISTS)
               && read (Path.build_filename (walls, ".hyppuccin-lofi-catppuccin-mocha-4k.png.tmp.args"))
                  == @"-w 3840 -h 2160 -o $walls/.hyppuccin-lofi-catppuccin-mocha-4k.png.tmp\n",
               @"$(r.status) $(r.out_text) $(r.err_text)");
        r = run ("wallpaper", { "--theme", "dracula", "--space" }, fake, cwd);
        check ("wallpaper --theme NAME names the picture after that theme, and the active one stays",
               r.status == 0 && r.out_text == Path.build_filename (walls, "hyppuccin-space-dracula-4k.png") + "\n",
               @"$(r.status) $(r.out_text) $(r.err_text)");

        // mistakes in the arguments: said, exit 2, nothing drawn
        string see = " See wallpaper --help.\n";
        string[] usage = {
            "--theme", "wallpaper: --theme needs a theme name: `rice theme` lists them." + see,
            "--theme  x.png", "wallpaper: --theme needs a theme name: `rice theme` lists them." + see,   // an empty name
            "--theme --lofi", "wallpaper: --theme needs a theme name: `rice theme` lists them." + see,
            "--nope", "wallpaper: unknown option --nope." + see,
            "--theme panda --theme dracula", "wallpaper: unknown option --theme." + see,
            "--lofi --space --hacker", "wallpaper: one scene at a time: pick --lofi or --space or --hacker." + see,
            "a b", "wallpaper: give OUT.png, or OUT.png WIDTH HEIGHT (in pixels), or neither." + see,
            "a 0 5", "wallpaper: give OUT.png, or OUT.png WIDTH HEIGHT (in pixels), or neither." + see,
            "a 5 x", "wallpaper: give OUT.png, or OUT.png WIDTH HEIGHT (in pixels), or neither." + see,
            "a 1 2 3", "wallpaper: give OUT.png, or OUT.png WIDTH HEIGHT (in pixels), or neither." + see,
        };
        string[] off = {};
        for (int i = 0; i < usage.length; i += 2) {
            var u = run ("wallpaper", usage[i].split (" "), fake, cwd);
            if (u.status != 2 || u.out_text != "" || u.err_text != usage[i + 1])
                off += @"$(usage[i]): $(u.status) $(u.err_text)";
        }
        check ("wallpaper: a mistake in the arguments is said on stderr, exit 2",
               off.length == 0, string.joinv ("; ", off));

        r = run ("wallpaper", { "--theme", "nosuch", "n.png" }, fake, cwd);
        check ("wallpaper --theme NAME that isn't there: rice's words, exit 1, nothing drawn",
               r.status == 1 && r.out_text == "" && r.err_text == @"wallpaper: there's no theme 'nosuch'. rice theme lists the $THEMES_COUNT there are.\n"
               && !FileUtils.test (Path.build_filename (cwd, "n.png"), FileTest.EXISTS),
               @"$(r.status) $(r.err_text)");

        r = run ("wallpaper", { "--theme", "no\xf0", "n.png" }, fake, cwd);
        check ("wallpaper --theme NAME that stops in the middle of a letter: said with a mark in the letter's place",
               r.status == 1 && r.err_text == @"wallpaper: there's no theme 'no\uFFFD'. rice theme lists the $THEMES_COUNT there are.\n",
               @"$(r.status) $(r.err_text.escape ())");

        // a theme that doesn't read, or lacks a colour: the file, what's wrong, what to do; exit 1
        string themes = Path.build_filename (root, "themes");
        write (Path.build_filename (themes, "broken.toml"), "[colors]\naccent = nope\n");
        r = run ("wallpaper", { "--theme", "broken", "b.png" }, fake, cwd);
        check ("wallpaper --theme NAME that doesn't read: the file, the line, what's wrong, exit 1, nothing drawn",
               r.status == 1 && r.out_text == "" && r.err_text == "wallpaper: themes/broken.toml, line 2: a value TOML can't read "
               + "(text needs quotes). Fix it, then run this again.\n" && !FileUtils.test (Path.build_filename (cwd, "b.png"), FileTest.EXISTS),
               @"$(r.status) $(r.err_text)");
        FileUtils.unlink (Path.build_filename (themes, "broken.toml"));
        string[] kept = {};
        foreach (var l in MOCHA.split ("\n"))
            if (!l.has_prefix ("base "))
                kept += l;
        write (Path.build_filename (themes, "partial.toml"), string.joinv ("\n", kept));
        r = run ("wallpaper", { "--theme", "partial", "p.png" }, fake, cwd);
        check ("wallpaper --theme NAME without a colour it draws with: which, and what to do, exit 1, nothing drawn",
               r.status == 1 && r.out_text == "" && r.err_text == "wallpaper: themes/partial.toml has no base colour. Add it, then run this again.\n"
               && !FileUtils.test (Path.build_filename (cwd, "p.png"), FileTest.EXISTS), @"$(r.status) $(r.err_text)");
        FileUtils.unlink (Path.build_filename (themes, "partial.toml"));

        int names_before = names_in (cwd).length;
        r = run ("wallpaper", { "m.png" }, none, cwd);
        check ("wallpaper without rsvg-convert: says what to install, exit 1, nothing left behind",
               r.status == 1 && r.out_text == "" && r.err_text == "wallpaper: rsvg-convert isn't installed. Install the librsvg "
               + "package, then try again.\n" && names_in (cwd).length == names_before,
               @"$(r.status) $(r.err_text)");

        write (Path.build_filename (cwd, "old.png"), "the old picture");
        r = run ("wallpaper", { "old.png" }, fail, cwd);
        check ("wallpaper when rsvg-convert fails: its words (stripped, 200 characters), exit 1, the old picture untouched",
               r.status == 1 && r.out_text == "" && r.err_text == "wallpaper: rsvg-convert couldn't draw it: rsvg-convert: Error reading "
               + "SVG: XML parse error: something went wrong with a long message that goes on and on and on and on and on and on and on "
               + "and on and on and on and on and on and on and on and o. Fix that, then run this again.\n"
               && read (Path.build_filename (cwd, "old.png")) == "the old picture"
               && !FileUtils.test (Path.build_filename (cwd, ".old.png.tmp"), FileTest.EXISTS),
               @"$(r.status) $(r.err_text)");

        // rsvg-convert that ends in other ways: what it said, or how it ended; never "couldn't start"
        string[] ends = {
            "echo 'Too big. Pick a smaller size.' >&2; exit 1",   // without reading the drawing
            "rsvg-convert couldn't draw it: Too big. Pick a smaller size. Fix that, then run this again.",
            "cat > /dev/null; exit 3",
            "rsvg-convert failed (exit status 3). Check that the librsvg package is installed whole, then try again.",
            "cat > /dev/null; kill -9 $$", "rsvg-convert was stopped (signal 9). Try again.",
        };
        string fails = Path.build_filename (dir, "ends");
        for (int i = 0; i < ends.length; i += 2) {
            write (Path.build_filename (fails, "rsvg-convert"), "#!/bin/sh\n" + ends[i] + "\n", 0755);
            r = run ("wallpaper", { "--hacker", "old.png" }, fails + ":/usr/local/bin:/usr/bin:/bin", cwd);
            check (@"wallpaper when rsvg-convert ends with: $(ends[i])", r.status == 1 && r.out_text == ""
                   && r.err_text == @"wallpaper: $(ends[i + 1])\n" && read (Path.build_filename (cwd, "old.png")) == "the old picture",
                   @"$(r.status) $(r.err_text)");
        }

        // rice.toml: a font's name with & and quotes in it, and a font that isn't a section
        string rice_toml = Path.build_filename (root, "rice.toml"), was = read (rice_toml);
        write (rice_toml, was + "[font]\nui = 'Salt & \"Pepper\"'\n");
        r = run ("wallpaper", { "f.png" }, fake, cwd);
        check ("wallpaper: a font's name with & and quotes in it is escaped in the SVG",
               r.status == 0 && read (Path.build_filename (cwd, "f.png")).contains ("font-family=\"Salt &amp; &quot;Pepper&quot;\""),
               @"$(r.status) $(r.err_text)");
        write (rice_toml, "font = \"x\"\n" + was);
        r = run ("wallpaper", { "g.png" }, fake, cwd);
        check ("wallpaper: a font in rice.toml that isn't a section is said, exit 1, nothing drawn",
               r.status == 1 && r.out_text == "" && r.err_text == "wallpaper: rice.toml: font = 'x' isn't a section. Fix it, then run this again.\n"
               && !FileUtils.test (Path.build_filename (cwd, "g.png"), FileTest.EXISTS), @"$(r.status) $(r.err_text)");
        write (rice_toml, was + "[shape]\nradius = \"big\"\n");
        r = run ("wallpaper", { "r.png" }, fake, cwd);
        check ("wallpaper: a radius that isn't a number is said, exit 1, nothing drawn", r.status == 1 && r.out_text == ""
               && r.err_text == "wallpaper: rice.toml: shape.radius = 'big' isn't a number. Fix it, then run this again.\n"
               && !FileUtils.test (Path.build_filename (cwd, "r.png"), FileTest.EXISTS), r.err_text);
        // the theme rice.toml names, when it isn't one: as it's written, what can't be seen in it spelt out
        string[] named = { "5", "5", "'a b'", "a b", "\"a\\u0001b\"", "a\\x01b", "\"a\\u007fb\"", "a\\x7fb",
                           "\"é\\u00a0ü\"", "é\\xa0ü", "\"a\\u2003b\"", "a\\u2003b" };
        off = {};
        for (int i = 0; i < named.length; i += 2) {
            write (rice_toml, "theme = " + named[i] + "\n");
            r = run ("wallpaper", { "h.png" }, fake, cwd);
            if (r.status != 1 || r.out_text != ""
                || r.err_text != @"wallpaper: there's no theme '$(named[i + 1])'. rice theme lists the $THEMES_COUNT there are.\n")
                off += @"$(named[i]): $(r.status) $(r.err_text)";
        }
        check ("wallpaper: a theme in rice.toml that isn't there is said as it's written, what can't be seen in it spelt out, exit 1",
               off.length == 0, string.joinv ("; ", off));
        write (rice_toml, "theme = nope\n");
        r = run ("wallpaper", { "h.png" }, fake, cwd);
        check ("wallpaper: a rice.toml that doesn't read: the line, what's wrong and what to do, exit 1, nothing drawn",
               r.status == 1 && r.out_text == "" && r.err_text == "wallpaper: rice.toml, line 1: a value TOML can't read "
               + "(text needs quotes). Fix it, then run this again.\n" && !FileUtils.test (Path.build_filename (cwd, "h.png"), FileTest.EXISTS),
               @"$(r.status) $(r.err_text)");

        // a theme's variant is "dark" or "light", as rice says it
        string[] variants = { "\"dark\"", "", "\"light\"", "", "\"darkish\"", "'darkish'", "5", "5" };
        off = {};
        write (rice_toml, "theme = \"variant\"\n");
        for (int i = 0; i < variants.length; i += 2) {
            write (Path.build_filename (themes, "variant.toml"), "variant = " + variants[i] + "\n" + MOCHA);
            r = run ("wallpaper", { "v.png" }, fake, cwd);
            string want = variants[i + 1] == "" ? "" : "wallpaper: themes/variant.toml has variant = " + variants[i + 1]
                          + ". Set it to \"dark\" or \"light\", then try again.\n";
            if (r.status != (want == "" ? 0 : 1) || r.err_text != want)
                off += @"$(variants[i]): $(r.status) $(r.err_text)";
        }
        check ("wallpaper: a theme is dark or light; another variant is said, and what to set, exit 1", off.length == 0,
               string.joinv ("; ", off));
        FileUtils.unlink (Path.build_filename (themes, "variant.toml"));
        write (rice_toml, was);

        // OUT.png in the home folder, or in that of a user there isn't
        r = run ("wallpaper", { "~/out.png", "7", "7" }, fake, cwd);
        check ("wallpaper: OUT.png starting with ~/ is in the home folder",
               r.status == 0 && r.out_text == Path.build_filename (home, "out.png") + "\n"
               && FileUtils.test (Path.build_filename (home, "out.png"), FileTest.EXISTS), @"$(r.status) $(r.out_text) $(r.err_text)");
        write (Path.build_filename (cwd, "real.png"), "old");
        FileUtils.symlink ("real.png", Path.build_filename (cwd, "link.png"));
        r = run ("wallpaper", { "link.png", "7", "7" }, fake, cwd);
        check ("wallpaper: an OUT.png that's a link stays one, and its picture is the new one",
               r.status == 0 && FileUtils.test (Path.build_filename (cwd, "link.png"), FileTest.IS_SYMLINK)
               && read (Path.build_filename (cwd, "real.png")) != "old", @"$(r.status) $(r.err_text)");
        r = run ("wallpaper", { "~no-such-user/x.png" }, fake, cwd);
        check ("wallpaper: OUT.png in the home folder of a user there isn't: their name, and what to do, exit 1",
               r.status == 1 && r.out_text == "" && r.err_text == "wallpaper: there's no user called no-such-user, so ~no-such-user "
               + "isn't a folder. Give another OUT.png, then run this again.\n", @"$(r.status) $(r.err_text)");
    }

    /* Themekit, which Settings → Theme maker and Start from use too, with what isn't as it should be. */
    void themekit () {
        Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
        string themes = Path.build_filename (root, "themes");
        try {
            var seeds = new HashTable<string, string> (str_hash, str_equal);
            foreach (var seed in Themekit.SEEDS)
                seeds[seed.name] = MOCHA.substring (MOCHA.index_of ("\nbase ") + 16, 7);
            string text = Themekit.render ("My\ntheme", "", "dark", Themekit.derive (seeds), Themekit.MADE_MARK + "\n");
            check ("themekit: a name with a line's end in it stays on the theme's first line, so the theme still reads",
                   text.has_prefix ("# My theme\n" + Themekit.MADE_MARK + "\n"), text.substring (0, 60));
        } catch (Error e) {
            check ("themekit: a name with a line's end in it", false, e.message);
        }
        // Mocha without a line above its colours: every theme is still written from it
        string mocha = Path.build_filename (themes, "catppuccin-mocha.toml");
        write (mocha, MOCHA.substring (MOCHA.index_of ("[colors]")));
        try {
            var seeds = new HashTable<string, string> (str_hash, str_equal);
            foreach (var seed in Themekit.SEEDS)
                seeds[seed.name] = MOCHA.substring (MOCHA.index_of ("\nbase ") + 16, 7);
            check ("themekit: a template that starts at its colours is one too",
                   Themekit.render ("Mine", "", "dark", Themekit.derive (seeds)).contains ("\n[colors]"));
        } catch (Error e) {
            check ("themekit: a template that starts at its colours is one too", false, e.message);
        }
        write (mocha, MOCHA);
        try {
            var colours = new Json.Object ();
            foreach (var role in new string[] { "base", "fg", "accent", "red", "yellow_hi", "yellow", "green", "teal", "blue", "magenta" })
                colours.set_string_member (role, "x");
            colours.set_int_member ("teal", 5);
            Themekit.seeds_of (colours);
            check ("themekit: a colour that isn't text counts as missing, by its name", false, "it read");
        } catch (Themekit.KeyError e) {
            check ("themekit: a colour that isn't text counts as missing, by its name", e.message == "teal", e.message);
        }
        // a byte that isn't UTF-8 at the end of the text, and more after the NUL it hides
        uint8[] bytes = (Themekit.MADE_MARK + "\n\xf8").data;
        bytes += 0;
        for (int i = 0; i < 500; i++)
            bytes += 'x';
        string made = Path.build_filename (themes, "made.toml");
        try {
            FileUtils.set_data (made, bytes);
        } catch (FileError e) {
        }
        check ("themekit: user_made () reads no further than the text, whatever its last byte is", Themekit.user_made ("made"));
        FileUtils.unlink (made);
    }

    /* The checks' folder goes when they're done: nothing in it was anyone's. */
    void remove_tree (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK))
            foreach (var n in names_in (path))
                remove_tree (Path.build_filename (path, n));
        FileUtils.remove (path);
    }

    int main (string[] args) {
        if (args.length != 2) {
            printerr ("usage: themetools-test TREE\n");
            return 2;
        }
        tree = args[1];
        MOCHA = read (Path.build_filename (tree, "tests/themetools-mocha.txt"));
        LATTE = read (Path.build_filename (tree, "tests/themetools-latte.txt"));
        if (MOCHA == "" || LATTE == "") {
            check ("the recorded themes are there: tests/themetools-mocha.txt and tests/themetools-latte.txt",
                   false, "not in " + tree);
            return 1;
        }
        try {
            dir = DirUtils.make_tmp ("themetools-test-XXXXXX");
        } catch (FileError e) {
            printerr ("themetools-test: %s\n", e.message);
            return 1;
        }
        root = Path.build_filename (dir, "root");
        home = Path.build_filename (dir, "home");
        string cwd = Path.build_filename (dir, "work");
        string fake = Path.build_filename (dir, "fake"), fail = Path.build_filename (dir, "fail");
        string none = Path.build_filename (dir, "none");
        write (Path.build_filename (root, "rice.toml"), "theme = \"catppuccin-mocha\"\n");
        write (Path.build_filename (root, "themes/catppuccin-mocha.toml"), MOCHA);
        write (Path.build_filename (fake, "rsvg-convert"),
               "#!/bin/sh\n# stand-in: the \"PNG\" is the SVG it was given; its arguments go beside it\n"
               + "out=\"\"; args=\"$*\"\n"
               + "while [ $# -gt 0 ]; do case \"$1\" in -o) out=\"$2\"; shift 2;; *) shift;; esac; done\n"
               + "cat > \"$out\"\nprintf '%s\\n' \"$args\" > \"$out.args\"\n", 0755);
        write (Path.build_filename (fail, "rsvg-convert"),
               "#!/bin/sh\ncat > /dev/null\nprintf '  \\n rsvg-convert: Error reading SVG: XML parse error: something went wrong with "
               + "a long message that goes on and on and on and on and on and on and on and on and on and on and on and on and on and "
               + "on and on and on and on and on and on and on and on and on and on and on and on \\n\\n' >&2\nexit 1\n", 0755);
        DirUtils.create_with_parents (none, 0755);
        DirUtils.create_with_parents (home, 0755);
        DirUtils.create_with_parents (cwd, 0755);
        string sys_path = "/usr/local/bin:/usr/bin:/bin";
        fake = fake + ":" + sys_path;
        fail = fail + ":" + sys_path;

        pyrandom ();
        programs (fake, cwd);
        make_themes (fake, cwd);
        wallpaper (fake, fail, none, cwd);
        themekit ();
        remove_tree (dir);
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
