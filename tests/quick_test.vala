/* ./test quick's checks that no part's own check program took (its install.sh, Pop-up
 * quiet, Fixed bugs and Design rules groups), for ./test. Each check is a
 * line, "PASS name" or "FAIL name<TAB>detail", like the other tests/*_test.vala; "SUMMARY
 * text" says what the group's line says when they all pass.
 *
 *   quick-test TREE [GROUP…]   TREE: the scratch copy, its rice.toml as shipped, its files
 *                              drawn and its programs built (tests/lib.vala scratch_tree,
 *                              then make test). GROUP: install, on_screen, fixed_bugs,
 *                              design_rules (all four without one)
 *   quick-test --live CODE     (for the checks) Term.live of a program that ends with CODE
 *   quick-test --term-would    (for the checks) Term.would and Term.did, marked plainly
 *   quick-test --term-fact     (for the checks) Term.fact, marked plainly
 *   quick-test --term-every LOG   (for the checks) every piece of term.vala, logged to LOG
 *   quick-test --term-bytes    (for the checks) Term.warn with text that isn't UTF-8
 *
 * install.sh runs as a dry run with a home of its own, sudo and the session's tools stood
 * in for; Pop-up quiet asks a stand-in hyprctl; setwall, vpncheck and Neovim run in folders
 * of the test's own; the programs' --help and unknown options run with a home of their own, no
 * display, no session bus, and stand-ins first on PATH for every command that acts. What
 * it writes goes to a folder of its own in TMPDIR (./test gives it one in its scratch
 * folder); rice check's planted file is taken out of TREE again. */
namespace QuickTest {
    string tree;
    string base_dir;
    string self;
    int failed = 0;

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.printf ("PASS %s\n", name);
        } else {
            stdout.printf ("FAIL %s\t%s\n", name, (detail ?? "").make_valid ().replace ("\t", " ").replace ("\r", " ").replace ("\n", " / "));
            failed++;
        }
        stdout.flush ();
    }

    // ── small helpers ──

    string read (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text;
        } catch (FileError e) {
            return "";
        }
    }

    void write (string path, string text, int mode = 0644) throws Error {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        FileUtils.set_contents (path, text);
        FileUtils.chmod (path, mode);
    }

    void mkdir (string path) {
        DirUtils.create_with_parents (path, 0755);
    }

    string at (string rel) {
        return Path.build_filename (tree, rel);
    }

    Regex re (string pattern, RegexCompileFlags flags = 0) {
        try {
            return new Regex (pattern, flags);
        } catch (RegexError e) {
            error ("quick-test: %s: %s", pattern, e.message);   // a typo here
        }
    }

    const RegexCompileFlags M = RegexCompileFlags.MULTILINE;
    const RegexCompileFlags S = RegexCompileFlags.DOTALL;

    bool search (string pattern, string text, RegexCompileFlags flags = 0) {
        return re (pattern, flags).match (text);
    }

    /* The next match, if any (a regex that can't go on is at its end). */
    bool next (MatchInfo m) {
        try {
            return m.next ();
        } catch (RegexError e) {
            return false;
        }
    }

    /* Each match's group (0: the whole match). */
    string[] findall (string pattern, string text, RegexCompileFlags flags = 0, int group = 0) {
        string[] found = {};
        MatchInfo m;
        for (re (pattern, flags).match (text, 0, out m); m.matches (); next (m))
            found += m.fetch (group) ?? "";
        return found;
    }

    string joined (string[] items, string sep = ", ") {
        return string.joinv (sep, items);
    }

    string[] head (string[] items, int n) {
        return items.length > n ? items[0:n] : items;
    }

    string tail_of (string text, int n) {
        return text.length > n ? text.substring (text.length - n) : text;
    }

    bool empty_dir (string path) {
        try {
            return Dir.open (path).read_name () == null;
        } catch (FileError e) {
            return true;
        }
    }

    /* Every path under root/rel, relative to root; prune: names left out at
     * any depth. */
    void walk (string root, string rel, GenericArray<string> into, string[]? prune) {
        try {
            var dir = Dir.open (Path.build_filename (root, rel));
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (prune != null && name in prune)
                    continue;
                var r = rel == "" ? name : rel + "/" + name;
                into.add (r);
                var full = Path.build_filename (root, r);
                if (FileUtils.test (full, FileTest.IS_DIR) && !FileUtils.test (full, FileTest.IS_SYMLINK))
                    walk (root, r, into, prune);
            }
        } catch (FileError e) {
        }
    }

    /* Every path under root, sorted. */
    string[] under (string root, string[]? prune = null) {
        var all = new GenericArray<string> ();
        walk (root, "", all, prune);
        all.sort (strcmp);
        return all.steal ();
    }

    Lib.Ran run (string[] argv, string[]? env = null, string? cwd = null, double timeout = 30) {
        return Lib.run (argv, env, cwd, timeout);
    }

    string[] with (string[] env, string[] pairs) {
        var e = env;
        foreach (var kv in pairs) {
            var eq = kv.index_of_char ('=');
            e = Environ.set_variable (e, kv.substring (0, eq), kv.substring (eq + 1), true);
        }
        return e;
    }

    // ── install.sh ──

    // what install.sh may call: stand-ins that only note the call (and fail, like a missing tool)
    const string[] STAND_INS = {"sudo", "systemctl", "gsettings", "hyprctl", "loginctl", "chsh", "pkill", "notify-send",
                                "mkinitcpio", "plymouth-set-default-theme", "busctl", "timedatectl", "usermod"};

    /* Every path of root with its file's sha256 (a folder or a link: "-"), one a line. */
    string tree_state (string root) {
        var b = new StringBuilder ();
        foreach (var rel in under (root)) {
            var p = Path.build_filename (root, rel);
            var sum = "-";
            if (FileUtils.test (p, FileTest.IS_REGULAR) && !FileUtils.test (p, FileTest.IS_SYMLINK)) {
                try {
                    uint8[] data;
                    FileUtils.get_data (p, out data);
                    sum = Checksum.compute_for_data (ChecksumType.SHA256, data);
                } catch (FileError e) {
                    sum = "?";
                }
            }
            b.append ("%s\t%s\n".printf (rel, sum));
        }
        return b.str;
    }

    /* The lines only one of two trees' states has. */
    string changed (string before, string after) {
        string[] lines = {};
        foreach (var line in before.split ("\n"))
            if (!(line in after.split ("\n")))
                lines += "- " + line;
        foreach (var line in after.split ("\n"))
            if (!(line in before.split ("\n")))
                lines += "+ " + line;
        return "\n" + string.joinv ("\n", lines);
    }

    void install () throws Error {
        var bins = Path.build_filename (base_dir, "install/bin");
        var calls = Path.build_filename (base_dir, "install/calls.log");
        mkdir (bins);
        foreach (var name in STAND_INS)
            write (Path.build_filename (bins, name), "#!/bin/sh\necho \"%s $*\" >> \"%s\"\nexit 1\n".printf (name, calls), 0755);
        var before = tree_state (tree);
        string[] env = {"PATH=" + bins + ":/usr/bin", "HOME=", "USER=" + (Environment.get_variable ("USER") ?? "user"),
                        "LANG=C.UTF-8", "TERM=dumb"};
        foreach (var verbose in new bool[] {false, true}) {
            var home = Path.build_filename (base_dir, "install", verbose ? "home-verbose" : "home");
            mkdir (home);
            env = with (env, {"HOME=" + home});
            string[] cmd = {at ("install.sh"), "--dry-run", "--no-packages"};
            if (verbose)
                cmd += "--verbose";
            var r = run (cmd, env, null, 120);
            var out_text = re ("\\x1b\\[[0-9;]*m").replace (r.out_text + r.err_text, -1, 0, "");
            var how = verbose ? " (--verbose)" : "";
            var tail = Lib.lines_of (out_text.strip ());
            check ("runs to the end" + how, r.status == 0 && search ("^\\s+Dry run: nothing was changed$", out_text, M),
                   "exit %d: %s".printf (r.status, joined (tail.length > 4 ? tail[tail.length - 4:tail.length] : tail, " / ")));
            // DESIGN.md: everything it says is true today. A done line says what it would do
            // ("Would link …"); "ok" also marks what's already so ("fish is your shell")
            string[] said_done = {};
            var would = false;
            foreach (var d in findall ("^\\s*ok\\s+(.*)$", out_text, M, 1)) {
                if (search ("^(\\w+ed|Wrote|Made|Set|Built|Drew|Rebuilt|Left|Done)\\b", d))
                    said_done += d;
                would = would || d.has_prefix ("Would ");
            }
            check ("says nothing as done: each done line is what it would do" + how, said_done.length == 0 && would,
                   joined (head (said_done, 3)));
            check ("changes nothing in the home" + how, empty_dir (home), joined (head (under (home), 5)));
            // DESIGN.md → Terminal output: the result, once; the commands only with --verbose
            var commands = findall ("^\\s+\\$ .*$", out_text, M);
            check ("says it's a dry run once, and lists commands only with --verbose" + how,
                   findall ("nothing (?:is|was) changed", out_text).length == 1 && (commands.length > 0) == verbose,
                   joined (head (commands, 2), " / "));
            MatchInfo m;
            var count = 0;
            int64 sum = -1;
            var totals = re ("Would link (\\d+) configs into ~/\\.config and (\\d+) commands into ~/\\.local/bin");
            for (totals.match (out_text, 0, out m); m.matches (); next (m))
                if (count++ == 0)
                    sum = int64.parse (m.fetch (1), 10) + int64.parse (m.fetch (2), 10);
            var each = findall ("Would link ~/\\S+ → ", out_text).length;
            if (verbose)
                check ("--verbose lists each config link, then sums them up", count > 0 && each == sum,
                       "%d listed, %d summed up in %d lines".printf (each, (int) sum, count));
            else
                check ("the config links are one line", count == 1 && each == 0,
                       "%d summing lines, %d listed".printf (count, each));
        }
        // a part of arch-install.sh (--chroot): its own steps, indented under arch-install's last
        var chroot_home = Path.build_filename (base_dir, "install/home-chroot");
        mkdir (chroot_home);
        var r = run ({at ("install.sh"), "--dry-run", "--no-packages", "--chroot"}, with (env, {"HOME=" + chroot_home}),
                     null, 120);
        var said = r.out_text + r.err_text;
        var counted_n = findall ("^( *)==>  .*  (\\d+)/9$", said, M, 2);
        var counted_s = findall ("^( *)==>  .*  (\\d+)/9$", said, M, 1);
        var in_order = counted_n.length == 9;
        for (var i = 0; in_order && i < 9; i++)
            in_order = counted_n[i] == "%d".printf (i + 1) && counted_s[i] == "   ";
        check ("as a part of arch-install.sh (--chroot), its steps are indented under arch-install's, counted 1/9 … 9/9",
               r.status == 0 && in_order && empty_dir (chroot_home), "exit %d: %s".printf (r.status, joined (counted_n)));
        // the packages, with a stand-in pacman: one that came with another app is marked as
        // wanted, or removing that app takes it along (gtk4-layer-shell went with swaync)
        foreach (var came in new string[] {"gtk4-layer-shell", ""}) {
            write (Path.build_filename (bins, "pacman"),
                   "#!/bin/sh\n[ \"$1\" = -Qdq ] && [ -n \"%s\" ] && echo \"%s\"\nexit 0\n".printf (came, came), 0755);
            var home = Path.build_filename (base_dir, "install", "home-packages" + (came != "" ? "-came-along" : ""));
            mkdir (home);
            var user = came != "" ? env : with (env, {"USER=nobody-we-know"});   // one getent doesn't know either
            r = run ({at ("install.sh"), "--dry-run", "--verbose"}, with (user, {"HOME=" + home}), null, 120);
            var marked = findall ("^\\s+\\$ sudo pacman -D --asexplicit (.*)$", r.out_text + r.err_text, M, 1);
            check (came != "" ? "a package that only came with another app is marked as wanted, so it stays when that app goes"
                   : "…and with none, nothing is marked (nor does it stop at a user whose shell nobody knows)",
                   r.status == 0 && (came != "" ? marked.length == 1 && marked[0] == came : marked.length == 0),
                   "exit %d: %s".printf (r.status, joined (marked)));
        }
        check ("changes nothing in the project", tree_state (tree) == before);
        string[] acted = {};
        var asked = Lib.lines_of (read (calls));
        foreach (var c in asked)
            if (!search ("^(systemctl (cat|is-enabled)|gsettings get|timedatectl show) ", c))
                acted += c;
        check ("never calls sudo, and only asks the session, changing nothing in it", asked.length > 0 && acted.length == 0,
               joined (acted));
        install_twice ();
        install_over_old ();
        install_cut_short ();
        install_beside_others ();
        arch_install_again ();
        arch_install_disks ();
        arch_install_cards ();
        arch_live ();
        icon_folders ();
        odd_paths ();
    }

    // ── The installers for real, in a computer of their own ──

    /* A stand-in for every command the installers call that changes a computer or asks about
     * one. $FAKE is that computer: /etc, /boot, /usr and the rest are folders in it. Each
     * call is a line in $FAKE/calls, and a file $FAKE/fail/NAME makes NAME fail. */
    const string FAKE_COMMAND = """#!/bin/bash
me=${0##*/}
echo "$me $*" >> "$FAKE/calls"
if [[ -e $FAKE/fail/$me ]]; then echo "$me: stand-in failure" >&2; exit 1; fi
case "$me $*" in
    "sudo -v"|"sudo -n true") ;;
    "sudo "*) exec "$@" ;;
    "systemctl --user "*|"busctl --user "*) [[ ! -e $FAKE/no-session ]] ;;
    "systemctl cat greetd") [[ -e $FAKE/has-greetd ]] ;;
    "systemctl is-enabled "*) grep -qxF -- "${*: -1}" "$FAKE/units" 2>/dev/null ;;
    "systemctl enable "*) shift; printf '%s\n' "$@" >> "$FAKE/units" ;;
    "systemd-detect-virt "*) [[ -n $CHROOTED ]] ;;
    "timedatectl show "*) cat "$FAKE/ntp" 2>/dev/null ;;
    "timedatectl set-ntp true") echo yes > "$FAKE/ntp" ;;
    "gsettings get "*) cat "$FAKE/icons" 2>/dev/null ;;
    "gsettings set "*) echo "'${*: -1}'" > "$FAKE/icons" ;;
    "getent passwd "*) echo "ann:x:1000:1000::$FAKE/home/ann:$(cat "$FAKE/shell" 2>/dev/null)" ;;
    "usermod -s "*) echo "$2" > "$FAKE/shell" ;;
    "xdg-user-dirs-update "*) mkdir -p "$HOME/.config"; touch "$HOME/.config/user-dirs.dirs" ;;
    "id -nG "*) echo "ann wheel" ;;
    "id -u mail") echo 8 ;;
    "id "*) [[ ! -e $FAKE/no-user ]] ;;
    "passwd -S "*) echo "$2 P" ;;
    "locale-gen "*) touch "$FAKE/generated" ;;
    "locale "*) [[ -e $FAKE/generated ]] || echo "locale: Cannot set LC_ALL to default locale" >&2 ;;
    "findmnt -no SOURCE "*/boot) echo /dev/sdb1 ;;
    "findmnt -no SOURCE "*) echo /dev/mapper/root ;;
    "findmnt -no FSTYPE "*) cat "$FAKE/root-fs" 2>/dev/null || echo ext4 ;;
    "findmnt -no UUID "*) echo cccc ;;
    "findfs UUID=cccc"|"findfs UUID=bbbb"|"findfs "*=right) echo /dev/null ;;
    "findfs "*=wrong) echo /dev/zero ;;
    "findfs "*) exit 1 ;;
    "findmnt -no OPTIONS "*) echo rw,relatime,subvolid=256,subvol=/@ ;;
    "btrfs subvolume get-default /") cat "$FAKE/default-subvolume" 2>/dev/null || echo "ID 5 (FS_TREE)" ;;
    "lsblk -rsno TYPE "*) cat "$FAKE/root-chain" 2>/dev/null || printf 'crypt\npart\ndisk\n' ;;
    "lspci -mm") cat "$FAKE/cards" 2>/dev/null ;;
    "lspci -mm -n -d 10de:") cat "$FAKE/nvidia" 2>/dev/null ;;
    "pacman -Qq "*) grep -xF -- "$2" "$FAKE/old-apps" 2>/dev/null ;;
    "pacman -Rsu "*) for one in "${@:3}"; do sed -i "/^$one\$/d" "$FAKE/old-apps"; done ;;
    "pacman -Q "*) ! grep -qxF -- "$2" "$FAKE/not-installed" 2>/dev/null ;;
    "makepkg "*) [[ -e PKGBUILD ]] ;;
    "git "*" rev-parse --verify -q HEAD") [ ! -e "$FAKE/no-git" ] || exit 128 ;;
    "git "*" diff --quiet HEAD -- rice.toml") [ ! -e "$FAKE/rice-changed" ] && [ ! -e "$FAKE/no-git" ] || exit 1 ;;   # as git does
    "getent group games") echo "games:x:50:" ;;
    "git clone "*) mkdir -p "${*: -1}"; touch "${*: -1}/PKGBUILD" ;;
    "lsblk -rsno UUID,FSTYPE "*) printf 'aaaa ext4\nbbbb crypto_LUKS\n' ;;
    "lsblk -rsno NAME,TYPE /dev/sdb1") printf 'sdb1 part\nsdb disk\n' ;;
    "lsblk -rsno NAME,TYPE "*) printf 'root crypt\nsda2 part\nsda disk\n' ;;
    "bootctl --print-"*) [[ -e $FAKE/no-esp ]] || echo "$FAKE/boot"; [[ ! -e $FAKE/no-esp ]] ;;
    "bootctl install") mkdir -p "$FAKE/boot/loader"; [[ -e $FAKE/boot/loader/loader.conf ]] || printf '#timeout 3\n#console-mode keep\n' > "$FAKE/boot/loader/loader.conf" ;;   # as systemd's does
    "bootctl is-installed") [[ -e $FAKE/boot/loader/loader.conf ]] ;;
    "grub-mkconfig "*) mkdir -p "$FAKE/boot/grub"; touch "$FAKE/boot/grub/grub.cfg" ;;
    "runuser -l "*) [[ ! -e $FAKE/etc/sudoers.d/99-hyppuccin-install ]] || echo "the rule was there" >> "$FAKE/calls"
                    [[ ! -e $FAKE/fail/setup ]] ;;
    "runuser -u "*) [[ ! -e ${*: -1} ]] || exit 128   # git clones into no folder that has something in it
                    mkdir -p "${*: -1}"
                    if [[ -e $FAKE/cut-short ]]; then rm "$FAKE/cut-short"; exit 137; fi
                    touch "${*: -1}/install.sh" ;;
esac
""";
    const string[] FAKE_NAMES = {"sudo", "systemctl", "systemd-detect-virt", "timedatectl", "gsettings", "getent", "usermod",
                                 "useradd", "xdg-user-dirs-update", "update-desktop-database", "busctl", "id", "passwd",
                                 "visudo", "locale", "locale-gen", "hwclock", "findmnt", "findfs", "btrfs", "lsblk", "lspci", "bootctl",
                                 "grub-install", "grub-mkconfig", "mkinitcpio", "runuser", "pacman", "curl", "git", "make", "makepkg",
                                 "fc-list", "gtk-update-icon-cache", "chown", "tty", "stty"};
    // the only real commands they get: ones that work on the files they're given
    const string[] REAL_NAMES = {"bash", "sh", "env", "sed", "grep", "awk", "cat", "cut", "tr", "head", "tail", "sort", "find",
                                 "xargs", "readlink", "dirname", "basename", "mkdir", "rm", "mv", "cp", "ln", "ls", "install",
                                 "cmp", "date", "mktemp", "nproc", "chmod", "touch", "tee", "sleep", "printf", "test"};

    class Computer : Object {
        public string at;
        public string[] env;

        public Computer (string name) throws Error {
            at = Path.build_filename (base_dir, name);
            var bins = in_it ("stand-ins");
            mkdir (bins);
            // locale is asked with an LC_ALL this computer may not have, and bash itself would warn of
            // that, which reads as the answer "not made yet" (GitHub's Arch has no en_US)
            foreach (var n in FAKE_NAMES)
                QuickTest.write (Path.build_filename (bins, n), n != "locale" ? FAKE_COMMAND
                                 : FAKE_COMMAND.replace ("#!/bin/bash\n", "#!/usr/bin/env -S -u LC_ALL bash\n"), 0755);
            foreach (var n in REAL_NAMES) {
                var real = Environment.find_program_in_path (n);
                if (real == null)
                    throw new IOError.NOT_FOUND ("%s isn't installed", n);
                FileUtils.symlink (real, Path.build_filename (bins, n));
            }
            mkdir (in_it ("home/ann"));
            env = {"PATH=" + bins, "HOME=" + in_it ("home/ann"), "USER=ann", "LANG=C.UTF-8", "TERM=dumb", "FAKE=" + at,
                   "DBUS_SESSION_BUS_ADDRESS=unix:path=/nowhere", "TMPDIR=" + in_it ("")};
        }

        public string in_it (string rel) {
            return Path.build_filename (at, rel);
        }

        public void put (string rel, string text = "", int mode = 0644) throws Error {
            QuickTest.write (in_it (rel), text, mode);
        }

        /* A script of the project, in this computer: its folders in place of /etc, /boot…,
         * and RUN_AS in place of EUID, which bash sets itself. */
        public void take (string rel, string into) throws Error {
            var text = read (QuickTest.at (rel));
            text = re ("(?<![\\w./*}])/(?=(etc|boot|var|sys|proc|home|usr/share|usr/bin|dev/tty)\\b(?!/env))")
                   .replace_literal (text, -1, 0, at + "/");
            put (into, re ("\\bEUID\\b").replace_literal (text, -1, 0, "RUN_AS"), 0755);
        }

        /* Runs it and gives what it printed; the calls start afresh. */
        public Lib.Ran go (string rel, string[] args, string[] more = {}) {
            FileUtils.unlink (in_it ("calls"));
            string[] cmd = {"bash", in_it (rel)};
            foreach (var a in args)
                cmd += a;
            return Lib.run (cmd, with (env, more), at, 60, true);
        }

        public bool called (string line) {
            return search ("^" + line, read (in_it ("calls")), M);
        }
    }

    string last_lines (Lib.Ran r) {
        return "exit %d: %s".printf (r.status, tail_of (r.out_text.strip (), 400));
    }

    /* A computer with the project in it, built, and nothing of hyppuccin's in place yet. */
    Computer install_computer (string name) throws Error {
        var c = new Computer (name);
        c.take ("install.sh", "project/install.sh");
        foreach (var d in new string[] {"hypr", "kitty", "nvim", "tmux", "hyprpolkitagent", "gtk-3.0", "qt6ct",
                                        "btop", "starship", "fish", "systemd", "dbus", "logind", "greetd", "tools", "VERSION"})
            FileUtils.symlink (QuickTest.at (d), c.in_it ("project/" + d));
        c.put ("project/gtk-4.0/gtk.css", "the project's\n");
        foreach (var p in new string[] {"rice", "hyppuccin", "rice-settings", "aur", "notes", "files", "viewer", "browser", "music", "videos", "logs"})
            c.put ("project/bin/" + p, p == "rice" ? "#!/bin/sh\necho 'Everything is up to date'\n" : "", 0755);
        c.put ("project/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k.png", "png");
        c.put ("project/rice.toml", read (QuickTest.at ("rice.toml")));
        c.put ("shell", "/bin/bash\n");
        c.put ("usr/bin/fish", "", 0755);
        return c;
    }

    /* install.sh, run through and then a second time: the first keeps what it replaces, and
     * the second finds everything done. */
    void install_twice () throws Error {
        var c = install_computer ("install-real");
        var picture = "~/Pictures/a \\\"b\\\" #1.png";
        c.put ("project/rice.toml", re ("^(path\\s*=\\s*)\".*?\"", M).replace (read (QuickTest.at ("rice.toml")), -1, 0,
                                    "\\1\"" + picture.replace ("\\", "\\\\") + "\""));
        c.put ("home/ann/Pictures/a \"b\" #1.png", "png");
        c.put ("home/ann/.config/kitty/kitty.conf", "mine\n");
        FileUtils.symlink (c.in_it ("project/gtk-4.0"), c.in_it ("home/ann/.config/gtk-4.0"));
        c.put ("boot/loader/entries/arch.conf", "title Arch\nlinux /vmlinuz-linux\noptions root=UUID=1 rw\n");
        c.put ("boot/loader/entries/shell.conf", "title Shell\nefi /shellx64.efi\n");
        c.put ("etc/systemd/logind.conf.d/other.conf");

        var root = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=0"});
        check ("install.sh as root stops, and leaves nothing of root's in the home",
               root.status == 1 && "started as root" in root.out_text && !FileUtils.test (c.in_it ("home/ann/.local"), FileTest.EXISTS),
               last_lines (root));

        var service = "home/ann/.local/share/dbus-1/services/org.freedesktop.Notifications.service";
        c.put (service, "another program's\n");
        var first = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("without greetd's package, install.sh goes on and says greetd isn't installed",
               first.status == 0 && "The lid and sleep key settings take effect after a reboot" in first.out_text
               && "greetd isn't installed, so it isn't turned on. ./install.sh without --no-packages installs it."
               in first.out_text, last_lines (first));
        string[] kept = {};
        foreach (var p in under (c.in_it ("home/ann/.local/state")))
            if (p.has_suffix (".config/kitty/kitty.conf"))
                kept += p;
        check ("what install.sh replaces is kept in its backup folder", kept.length == 1
               && read (c.in_it ("home/ann/.local/state/" + kept[0])) == "mine\n", joined (kept));
        kept = {};
        foreach (var p in under (c.in_it ("home/ann/.local/state")))
            if (p.has_suffix ("services/org.freedesktop.Notifications.service"))
                kept += p;
        check ("…and so is another notification program's file, which hyppuccin's takes the place of", kept.length == 1
               && read (c.in_it ("home/ann/.local/state/" + kept[0])) == "another program's\n"
               && "SystemdService=hyppuccin-notifications.service" in read (c.in_it (service)), joined (kept));
        c.put (service, "[D-BUS Service]\nExec=/an/older/version\nSystemdService=hyppuccin-notifications.service\n");
        var over = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("…but hyppuccin's own from an earlier version isn't kept as yours", over.status == 0
               && !("Moved your old" in over.out_text) && !("older" in read (c.in_it (service))), last_lines (over));
        check ("a config folder that's a link into the project keeps the project's file",
               read (c.in_it ("project/gtk-4.0/gtk.css")) == "the project's\n");
        foreach (var own in new string[] {"files folders", "music music", "videos video", "viewer images"}) {
            var entry = own.split (" ")[0];
            var types = Mimeapps.kind (own.split (" ")[1]).types;
            var text = read (c.in_it ("home/ann/.local/share/applications/hyppuccin-%s.desktop".printf (entry)));
            check ("%s opens every type of its kind in Settings → Default apps, until another app is chosen".printf (entry),
                   search ("^MimeType=" + Regex.escape_string (string.joinv (";", types)) + ";", text, M), text);
        }
        check ("your wallpaper stays, with a # and quotes in its name", ("\"" + picture + "\"") in read (c.in_it ("project/rice.toml")),
               joined (findall (".*wasn't found.*", first.out_text)));
        check ("a boot entry with no kernel options isn't said to have got some",
               " to arch.conf" in first.out_text && !("shell.conf" in first.out_text), joined (findall (".*shell\\.conf.*", first.out_text)));

        c.put ("has-greetd");
        c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});   // greetd's package is there now
        string[] logs = {"home/ann/.local/state/rice"};
        var home = tree_state (c.in_it ("home")), etc = tree_state (c.in_it ("etc")), boot = tree_state (c.in_it ("boot"));
        var again = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        Lib.run ({"rm", "-rf", "--", c.in_it (logs[0])});
        mkdir (c.in_it (logs[0]));
        var without_logs = "";   // a log for each second it was started in
        foreach (var line in home.split ("\n"))
            if (line != "" && !line.has_prefix ("ann/.local/state/rice/install-")
                && !line.has_prefix ("ann/.local/state/rice/before-3.0"))   // went with the logs just now
                without_logs += line + "\n";
        check ("a second install.sh changes nothing and backs up nothing", again.status == 0
               && tree_state (c.in_it ("home")) == without_logs && tree_state (c.in_it ("etc")) == etc
               && tree_state (c.in_it ("boot")) == boot && !search ("^ *ok  (Linked|Wrote|Copied|Set|Added|Turned|Made)", again.out_text, M),
               last_lines (again) + changed (without_logs + etc + boot, tree_state (c.in_it ("home")) + tree_state (c.in_it ("etc"))
                                             + tree_state (c.in_it ("boot"))));

        FileUtils.unlink (c.in_it ("home/ann/Pictures/a \"b\" #1.png"));
        c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("a wallpaper that's gone becomes hyppuccin's own, and rice.toml stays whole",
               search ("^path\\s*=\\s*\"~/Pictures/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k\\.png\"(\\s|$)",
                       read (c.in_it ("project/rice.toml")), M), joined (findall ("^path.*", read (c.in_it ("project/rice.toml")), M)));
    }

    /* What the desktop used before 3.0 goes once, where hyppuccin put it. */
    void install_over_old () throws Error {
        var all = "waybar\nrofi-calc\nrofi-emoji\nrofi\nswaync\nswayosd\nparu-bin\n";
        var removes = "pacman -Rsu ";
        var c = install_computer ("install-old");
        c.put ("old-apps", all);
        var r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        check ("a first install.sh leaves a waybar and a rofi that were there: they're yours", r.status == 0
               && !c.called (removes) && read (c.in_it ("old-apps")) == all, last_lines (r) + read (c.in_it ("calls")));
        r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        check ("…and so does the next one", r.status == 0 && !c.called (removes), read (c.in_it ("calls")));

        var marker = c.in_it ("home/ann/.local/state/rice/before-3.0-removed");
        FileUtils.unlink (marker);   // as after an update from 2.x
        c.put ("home/ann/.config/rofi/config.rasi", "mine\n");
        FileUtils.symlink (c.in_it ("project/waybar"), c.in_it ("home/ann/.config/waybar"));
        r = c.go ("project/install.sh", {"--dry-run"}, {"RUN_AS=1000"});
        check ("a dry run says what would be removed, and removes nothing", r.status == 0
               && "Would remove waybar, swaync, swayosd and paru-bin, which the desktop used before 3.0" in r.out_text
               && !c.called (removes) && read (c.in_it ("old-apps")) == all && !FileUtils.test (marker, FileTest.EXISTS)
               && FileUtils.test (c.in_it ("home/ann/.config/waybar"), FileTest.IS_SYMLINK), last_lines (r));
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("…and --no-packages removes none, and leaves it for the next run", r.status == 0 && !c.called (removes)
               && !FileUtils.test (marker, FileTest.EXISTS), last_lines (r));
        c.put ("fail/pacman");
        c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        FileUtils.unlink (c.in_it ("fail/pacman"));
        check ("a pacman that fails leaves them for the next run", !FileUtils.test (marker, FileTest.EXISTS)
               && read (c.in_it ("old-apps")) == all);
        r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        check ("after an update from 2.x, install.sh removes what the desktop doesn't use any more, but a rofi you've set up stays",
               r.status == 0 && "Removed waybar, swaync, swayosd and paru-bin, which the desktop used before 3.0" in r.out_text
               && read (c.in_it ("old-apps")) == "rofi-calc\nrofi-emoji\nrofi\n", last_lines (r) + read (c.in_it ("old-apps")));
        check ("…and hyppuccin's old link to a folder that's gone goes too", !FileUtils.test (c.in_it ("home/ann/.config/waybar"), FileTest.IS_SYMLINK)
               && read (c.in_it ("home/ann/.config/rofi/config.rasi")) == "mine\n");
        // hyprshot and satty went with 3.03: once, and a satty you've set up stays
        var shots_marker = c.in_it ("home/ann/.local/state/rice/before-3.03-removed");
        var both = "hyprshot\nsatty\n";
        check ("a first install leaves a hyprshot and a satty that were there, and so does every one after it",
               FileUtils.test (shots_marker, FileTest.EXISTS));
        for (var kind = 0; kind < 3; kind++) {   // hyppuccin's link, its copy after an update, a folder of your own
            FileUtils.unlink (shots_marker);     // as after an update from 3.02
            c.put ("old-apps", both);
            var folder = c.in_it ("home/ann/.config/satty");
            if (kind == 0)
                FileUtils.symlink (c.in_it ("project/satty"), folder);
            else
                c.put ("home/ann/.config/satty/config.toml", "mine\n");
            if (kind == 1)
                c.put ("home/ann/.config/satty/config.toml.tmpl", "hyppuccin's\n");
            var what = new string[] {"hyppuccin's link", "hyppuccin's old folder", "a folder of your own"}[kind];
            r = c.go ("project/install.sh", {"--dry-run"}, {"RUN_AS=1000"});
            check (@"satty with $what: a dry run removes nothing", r.status == 0 && !c.called (removes)
                   && (kind == 2 ? "Would remove hyprshot, which the desktop used before 3.03"
                       : "Would remove hyprshot and satty, which the desktop used before 3.03") in r.out_text
                   && read (c.in_it ("old-apps")) == both && !FileUtils.test (shots_marker, FileTest.EXISTS), last_lines (r));
            r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
            check (@"satty with $what: --no-packages removes none", r.status == 0 && !c.called (removes)
                   && !FileUtils.test (shots_marker, FileTest.EXISTS), last_lines (r));
            if (kind == 0)   // --no-packages took the link
                FileUtils.symlink (c.in_it ("project/satty"), folder);
            r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
            check (@"satty with $what: $(kind == 2 ? "only hyprshot goes" : "both go, and the folder too")", r.status == 0
                   && (read (c.in_it ("old-apps")) ?? "") == (kind == 2 ? "satty\n" : "")
                   && FileUtils.test (folder + "/config.toml", FileTest.EXISTS) == (kind == 2)
                   && !FileUtils.test (folder, FileTest.IS_SYMLINK), last_lines (r) + read (c.in_it ("old-apps")));
            c.put ("old-apps", both);
            r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
            check (@"satty with $what: once, so one you install later stays", r.status == 0 && !c.called (removes), last_lines (r));
            Lib.run ({"rm", "-rf", "--", folder});
        }
        // Draw on screenshot, and satty's folder, went in 3.03
        var satty = c.in_it ("home/ann/.config/satty");
        var drawing = "home/ann/.local/share/applications/hyppuccin-screenshot-draw.desktop";
        FileUtils.symlink (c.in_it ("project/satty"), satty);
        c.put (drawing, "[Desktop Entry]\nExec=" + c.in_it ("home/ann/.config") + "/hypr/scripts/screenshot.sh draw\n");
        r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        check ("Draw on screenshot leaves the app drawer, and hyppuccin's link to satty's old folder goes", r.status == 0
               && !FileUtils.test (satty, FileTest.IS_SYMLINK) && !FileUtils.test (c.in_it (drawing), FileTest.EXISTS), last_lines (r));
        c.put ("home/ann/.config/satty/config.toml", "mine\n");
        c.put (drawing, "[Desktop Entry]\nExec=satty --filename -\n");
        r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        check ("…and a satty folder or an entry of your own stays", r.status == 0 && FileUtils.test (satty + "/config.toml", FileTest.EXISTS)
               && FileUtils.test (c.in_it (drawing), FileTest.EXISTS), last_lines (r));
        c.put ("old-apps", "waybar\n");
        r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        check ("…and a waybar you install later stays", r.status == 0 && !c.called (removes) && read (c.in_it ("old-apps")) == "waybar\n",
               last_lines (r));

        // `hyppuccin update` from 2.x makes the old folders copies of your own, and the first 3.01 took them for yours
        foreach (var before in new string[] {null, ""}) {
            if (before == null) FileUtils.unlink (marker);
            else FileUtils.set_contents (marker, before);   // 3.01's install.sh was here already
            var after = before == null ? "after an update from 2.x" : "after 3.01's install.sh";
            foreach (var one in new string[] {"waybar", "swaync", "swayosd"}) {
                Lib.run ({"rm", "-rf", "--", c.in_it ("home/ann/.config/" + one)});
                c.put ("home/ann/.config/%s/theme.css.tmpl".printf (one), "hyppuccin's\n");
                c.put ("home/ann/.config/%s/style.css".printf (one), "changed by ann\n");
            }
            c.put ("home/ann/.config/rofi/config.rasi", "mine\n");
            FileUtils.unlink (c.in_it ("home/ann/.config/rofi/theme.rasi.tmpl"));
            c.put ("old-apps", all);
            r = c.go ("project/install.sh", {"--dry-run"}, {"RUN_AS=1000"});
            check ("%s, a dry run says the copies' programs go, and moves nothing".printf (after), r.status == 0
                   && "Would remove waybar, swaync" in r.out_text && read (c.in_it ("old-apps")) == all
                   && read (c.in_it ("home/ann/.config/waybar/style.css")) == "changed by ann\n", last_lines (r));
            r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
            check ("%s, the programs whose folder is hyppuccin's old one go".printf (after), r.status == 0
                   && read (c.in_it ("old-apps")) == "rofi-calc\nrofi-emoji\nrofi\n" + (before == null ? "" : "paru-bin\n"),
                   last_lines (r) + read (c.in_it ("old-apps")));
            var kept = "";
            try {
                var state = Dir.open (c.in_it ("home/ann/.local/state"));
                string? name;
                while ((name = state.read_name ()) != null)
                    if (name.has_prefix ("rice-install-backup-"))
                        kept += read (c.in_it ("home/ann/.local/state/" + name + "/.config/waybar/style.css"));
            } catch (FileError e) { kept = e.message; }
            check ("…their folders are in the backup, with your changes, and your own rofi stays", "changed by ann" in kept
                   && !FileUtils.test (c.in_it ("home/ann/.config/waybar"), FileTest.EXISTS)
                   && !FileUtils.test (c.in_it ("home/ann/.config/swayosd"), FileTest.EXISTS)
                   && read (c.in_it ("home/ann/.config/rofi/config.rasi")) == "mine\n", kept + last_lines (r));
            r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
            check ("…once", r.status == 0 && !c.called (removes), read (c.in_it ("calls")));
        }
    }

    /* A copy that's cut short: the disk is full, or the power goes. */
    void install_cut_short () throws Error {
        var c = install_computer ("install-cut");
        foreach (var name in new string[] {"install", "cp"}) {   // the first picture gets half there
            var real = FileUtils.read_link (c.in_it ("stand-ins/" + name));
            FileUtils.unlink (c.in_it ("stand-ins/" + name));
            c.put ("stand-ins/" + name, """#!/bin/bash
if [[ "$*" == *hacker-clean* && ! -e $FAKE/was-full ]]; then
    to=${*: -1}; [[ ! -d $to ]] || to=${to%/}/hyppuccin-hacker-clean-catppuccin-mocha-4k.png
    touch "$FAKE/was-full"; mkdir -p "${to%/*}"; echo half > "$to"
    echo "No space left on device" >&2; exit 1
fi
exec REAL "$@"
""".replace ("REAL", real), 0755);
        }
        var r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        var stopped = r.status != 0 && "failed, with the message above" in r.out_text;
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        var picture = "/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k.png";
        check ("a wallpaper copied halfway when the disk was full is whole after the next install.sh", stopped && r.status == 0
               && read (c.in_it ("home/ann/Pictures" + picture)) == read (c.in_it ("project" + picture)), last_lines (r));
    }

    /* install.sh where another login screen is in use and an install was cut short, then as a
     * part of arch-install.sh, then with its packages. */
    void install_beside_others () throws Error {
        var c = install_computer ("install-others");
        var rule = "etc/sudoers.d/99-hyppuccin-install";
        c.put (rule, "ann ALL=(ALL:ALL) NOPASSWD: ALL\n");
        c.put ("has-greetd");
        c.put ("etc/greetd/config.toml", "their own\n");
        c.put ("usr/lib/systemd/system/sddm.service");
        mkdir (c.in_it ("etc/systemd/system"));
        FileUtils.symlink (c.in_it ("usr/lib/systemd/system/sddm.service"), c.in_it ("etc/systemd/system/display-manager.service"));
        c.put ("fail/xdg-user-dirs-update");
        var r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("install.sh takes away the passwordless sudo rule an interrupted install left", r.status == 0
               && !FileUtils.test (c.in_it (rule), FileTest.EXISTS), last_lines (r));
        string[] kept = {};
        foreach (var p in under (c.in_it ("home/ann/.local/state")))
            if (p.has_suffix ("etc/greetd/config.toml"))
                kept += p;
        check ("greetd's settings are kept in the backup folder before hyppuccin's replace them", kept.length == 1
               && read (c.in_it ("home/ann/.local/state/" + kept[0])) == "their own\n"
               && "user = \"ann\"" in read (c.in_it ("etc/greetd/config.toml")), joined (kept) + read (c.in_it ("etc/greetd/config.toml")));
        check ("another login screen is turned off, and greetd turned on", c.called ("systemctl disable sddm\\.service$")
               && c.called ("systemctl enable greetd$"), joined (findall ("^systemctl .*", read (c.in_it ("calls")), M)));
        check ("home folders that couldn't be made are said, and the install goes on", r.status == 0
               && "xdg-user-dirs-update failed, so folders like ~/Downloads may be missing" in r.out_text
               && !("Made your home folders" in r.out_text), last_lines (r));
        check ("with no systemd-boot entries, the kernel options are said, to add by hand",
               "No systemd-boot entries found. Add these to your kernel command line by hand: quiet loglevel=3" in r.out_text, last_lines (r));
        check ("outside a chroot, the session is told, and the clock set over NTP", !("Inside a chroot" in r.out_text)
               && c.called ("systemctl --user daemon-reload$") && c.called ("timedatectl set-ntp true$"), read (c.in_it ("calls")));

        c = install_computer ("install-chroot");
        c.put (rule, "ann ALL=(ALL:ALL) NOPASSWD: ALL\n");
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000", "CHROOTED=1"});
        check ("inside a chroot, found without --chroot: no session is asked, and the clock's unit is turned on", r.status == 0
               && "Inside a chroot" in r.out_text && !c.called ("(systemctl|busctl) --user|timedatectl")
               && c.called ("systemctl enable systemd-timesyncd$"), last_lines (r) + read (c.in_it ("calls")));
        check ("…and arch-install.sh's sudo rule stays while it runs", FileUtils.test (c.in_it (rule), FileTest.EXISTS));

        c = install_computer ("install-bare");   // a console with no session of the user's, and sddm with no greetd
        c.put ("no-session");
        c.put ("stand-ins/dbus-run-session", "#!/bin/bash\necho \"dbus-daemon[7]: [session uid=1000] Activating service\" >&2\nshift; exec \"$@\"\n", 0755);
        c.put ("usr/lib/systemd/system/sddm.service");
        mkdir (c.in_it ("etc/systemd/system"));
        FileUtils.symlink (c.in_it ("usr/lib/systemd/system/sddm.service"), c.in_it ("etc/systemd/system/display-manager.service"));
        c.put ("boot/loader/entries/arch.conf", "title Arch\noptions root=UUID=1 rw loglevel=7\n");
        c.put ("project/rice.toml", re ("^(path\\s*=\\s*)\".*?\"", M).replace (read (QuickTest.at ("rice.toml")), -1, 0,
                                    "\\1'~/Pictures/my own.png'"));
        c.put ("home/ann/Pictures/my own.png", "png");
        c.put ("my-log", "mine\n");
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000", "DBUS_SESSION_BUS_ADDRESS=", "XDG_RUNTIME_DIR="});
        check ("install.sh without a session of yours goes on to its end", r.status == 0 && "Done" in r.out_text, last_lines (r));
        check ("…and what the bus of its own says isn't said to be done", !("dbus-daemon" in r.out_text), joined (findall (".*dbus-daemon.*", r.out_text)));
        check ("the login screen you have stays on while greetd isn't there", !c.called ("systemctl disable")
               && "sddm.service stays your login screen until greetd is there." in r.out_text, last_lines (r));
        check ("a boot option you set stays yours", "loglevel=7 quiet systemd.show_status=auto" in read (c.in_it ("boot/loader/entries/arch.conf")),
               read (c.in_it ("boot/loader/entries/arch.conf")));
        check ("a wallpaper between single quotes is read too", "'~/Pictures/my own.png'" in read (c.in_it ("project/rice.toml"))
               && !("wasn't found" in r.out_text), last_lines (r));
        FileUtils.rename (c.in_it ("home/ann/Pictures/my own.png"), c.in_it ("home/ann/Pictures/moved.png"));
        c.put ("project/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k.png", "png");
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000", "DBUS_SESSION_BUS_ADDRESS=", "XDG_RUNTIME_DIR="});
        check ("…and one that's gone gives way to hyppuccin's own", r.status == 0 && "wasn't found, so it's now" in r.out_text
               && search ("(?s)\\[wallpaper\\][^\\[]*\\bpath\\s*=\\s*\"~/Pictures/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k.png\"", read (c.in_it ("project/rice.toml"))),
               "exit %d ".printf (r.status) + last_lines (r));
        FileUtils.rename (c.in_it ("home/ann/Pictures/moved.png"), c.in_it ("home/ann/Pictures/my own.png"));
        r = c.go ("project/install.sh", {"--dry-run"}, {"RUN_AS=1000"});
        check ("a dry run with the packages doesn't say sddm stays: greetd comes with them",
               r.status == 0 && !("stays your login screen" in r.out_text), last_lines (r));
        r = c.go ("project/install.sh", {"--no-packages", "--dry-run"}, {"RUN_AS=1000", "LOG=" + c.in_it ("my-log")});
        check ("a LOG in your environment isn't written in", r.status == 0 && read (c.in_it ("my-log")) == "mine\n", read (c.in_it ("my-log")));

        FileUtils.rename (c.in_it ("project"), c.in_it ("home/ann/.config/hypr.new"));
        FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
        FileUtils.rename (c.in_it ("home/ann/.config/hypr.new"), c.in_it ("home/ann/.config/hypr"));
        r = c.go ("home/ann/.config/hypr/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("hyppuccin in a folder one of its own links goes to is said, and stays where it is", r.status == 1
               && "Move the folder somewhere else" in r.out_text && FileUtils.test (c.in_it ("home/ann/.config/hypr/rice.toml"), FileTest.EXISTS),
               last_lines (r));

        c = install_computer ("install-grub");   // on GRUB, with a console keyboard that isn't US
        c.put ("etc/default/grub", "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet loglevel=5\"\nGRUB_CMDLINE_LINUX=\"\"\n");
        c.put ("etc/vconsole.conf", "KEYMAP=de-latin1\n");
        c.put ("usr/share/systemd/kbd-model-map", "# a list\nde\tde\tpc105\tnodeadkeys\t-\nde-latin1\t\tde\tpc105\t\t-\t\tterminate:ctrl_alt_bksp\t-\n"
               + "mk-utf\tmk,us\tpc105\t-\t-\nil\til\tpc105\t-\t-\nsr-latin\trs\tpc105\tlatin\t-\nro-cedilla\tro\tpc105\tcedilla\t-\nsg\tch\tpc105\tde_nodeadkeys\t-\n");
        c.put ("usr/share/X11/xkb/rules/base.lst", "! layout\n  fr   French\n\n! variant\n  bepo   fr: French (BEPO)\n  de_nodeadkeys   ch: German\n  latin   rs: Serbian (Latin)\n");
        var shipped = read (c.in_it ("project/rice.toml"));
        r = c.go ("project/install.sh", {"--no-packages", "--dry-run"}, {"RUN_AS=1000"});
        check ("a dry run says the keyboard it would set, and leaves rice.toml", "Would set the keyboard to de," in r.out_text
               && read (c.in_it ("project/rice.toml")) == shipped, last_lines (r));
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("a first install.sh takes over the console's keyboard, or your password isn't yours at the lock screen", r.status == 0
               && "Set the keyboard to de, as the system has it" in r.out_text
               && search ("^layouts\\s*= \\[\"de\"\\]", read (c.in_it ("project/rice.toml")), M), last_lines (r));
        check ("on GRUB, what's missing for a quiet boot is said, and where it goes",
               "put systemd.show_status=auto rd.udev.log_level=3 in GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub".replace ("/etc", c.in_it ("etc"))
               in r.out_text, joined (findall (".*GRUB.*", r.out_text)));
        c.put ("etc/default/grub", "GRUB_CMDLINE_LINUX_DEFAULT=\"quiet loglevel=5 systemd.show_status=auto rd.udev.log_level=3\"\n");
        c.put ("project/rice.toml", shipped);   // you've picked us yourself since
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("…and the next one leaves the keyboard you've picked, and has nothing more to say about GRUB", r.status == 0
               && read (c.in_it ("project/rice.toml")) == shipped && !("quiet boot is yours" in r.out_text) && !("by hand" in r.out_text), last_lines (r));
        string[,] keyboards = {{"us", "\"us\""}, {"mk-utf", "\"us\", \"mk\""}, {"il", "\"us\", \"il\""}, {"sr-latin", "\"rs:latin\""}, {"ro-cedilla", "\"ro\""}, {"sg", "\"ch:de_nodeadkeys\""}, {"fr-bepo", "\"fr:bepo\""},
                               {"fr", "\"fr\""}, {"klingon", "\"us\""}};
        for (var i = 0; i < keyboards.length[0]; i++) {
            c.put ("etc/vconsole.conf", "KEYMAP=%s\n".printf (keyboards[i, 0]));
            c.put ("project/rice.toml", shipped);
            FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
            r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
            check ("…the keyboard %s".printf (keyboards[i, 0]), r.status == 0
                   && search ("^layouts\\s*= \\[%s\\]".printf (keyboards[i, 1]), read (c.in_it ("project/rice.toml")), M)
                   && ("couldn't be told" in r.out_text) == (keyboards[i, 0] == "klingon"), last_lines (r));
        }

        c.put ("etc/vconsole.conf", "KEYMAP=de-latin1\n");
        c.put ("project/rice.toml", shipped);
        FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
        FileUtils.symlink ("/where/hyppuccin/was/hypr", c.in_it ("home/ann/.config/hypr"));
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("a fresh clone is a first install, also where another hyppuccin's folder was", r.status == 0
               && "Set the keyboard to de" in r.out_text, last_lines (r));
        c.put ("project/rice.toml", shipped);
        c.put ("no-git");
        FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
        FileUtils.symlink ("/where/hyppuccin/was/hypr", c.in_it ("home/ann/.config/hypr"));
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        FileUtils.unlink (c.in_it ("no-git"));
        check ("…and so is a copy without git", r.status == 0 && "Set the keyboard to de" in r.out_text, last_lines (r));
        c.put ("project/rice.toml", shipped);
        c.put ("rice-changed");
        FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
        FileUtils.symlink ("/where/hyppuccin/was/hypr", c.in_it ("home/ann/.config/hypr"));
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        FileUtils.unlink (c.in_it ("rice-changed"));
        check ("hyppuccin's folder in a new place, with your settings in it, isn't one: the keyboard you've picked stays", r.status == 0
               && read (c.in_it ("project/rice.toml")) == shipped, last_lines (r));

        FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
        c.put ("home/ann/dotfiles/hypr/hyprland.conf", "mine\n");
        FileUtils.symlink (c.in_it ("home/ann/dotfiles/hypr"), c.in_it ("home/ann/.config/hypr"));
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("…but a ~/.config/hypr that's a link to your own dotfiles is one", r.status == 0
               && "Set the keyboard to de" in r.out_text, last_lines (r));
        c.put ("project/rice.toml", shipped);
        c.put ("etc/X11/xorg.conf.d/00-keyboard.conf", "        Option \"XkbLayout\" \"uz\"\n");
        FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
        r = c.go ("project/install.sh", {"--no-packages"}, {"RUN_AS=1000"});
        check ("localectl's keyboard goes before the console's, and one with other letters after us", r.status == 0
               && "Set the keyboards to us and uz. us comes first, and Alt + Shift switches" in r.out_text, last_lines (r));
        FileUtils.unlink (c.in_it ("etc/X11/xorg.conf.d/00-keyboard.conf"));
        c.put ("project/rice.toml", shipped);
        c.put ("etc/vconsole.conf", "KEYMAP=fr-bepo\n");
        FileUtils.unlink (c.in_it ("home/ann/.config/hypr"));
        FileUtils.unlink (c.in_it ("usr/share/X11/xkb/rules/base.lst"));
        FileUtils.unlink (c.in_it ("usr/bin/fish"));
        c.put ("shell", "/bin/bash\n");
        c.put ("boot/loader/entries/arch.conf", "title Arch\noptions rw\n", 0);
        r = c.go ("project/install.sh", {"--no-packages", "--dry-run"}, {"RUN_AS=1000"});
        check ("a dry run without xkb's list, without fish, and with a boot entry only root can read: each is said, and it ends", r.status == 0
               && "Would set the keyboard to the console's, fr-bepo" in r.out_text && "fish isn't installed, so your shell stays" in r.out_text
               && "arch.conf is read as root on a real run" in r.out_text && "nothing was changed" in r.out_text, last_lines (r));

        c = install_computer ("install-first-dry");   // a clone nobody has built yet, on a bare Arch
        Lib.run ({"rm", "-rf", "--", c.in_it ("project/bin")});
        r = c.go ("project/install.sh", {"--dry-run"}, {"RUN_AS=1000"});
        check ("a dry run on a fresh clone warns about nothing a real one would have built, installed or copied by then", r.status == 0
               && "and 12 commands into ~/.local/bin" in r.out_text && !("isn't linked" in r.out_text) && !("isn't installed" in r.out_text)
               && !("aren't installed" in r.out_text) && !("wasn't found" in r.out_text), joined (findall ("(?m)^.*(Linked|linked|installed|found).*$", r.out_text)));

        c = install_computer ("install-packages");
        r = c.go ("project/install.sh", {}, {"RUN_AS=1000"});
        check ("…less too, which the lists of errors open in", c.called ("pacman -Syu.* less "));
        check ("install.sh takes every package from Arch, none from the AUR", r.status == 0 && c.called ("pacman -Syu") && !c.called ("makepkg|git clone"), last_lines (r));
    }

    Computer arch_computer (string name, bool uefi) throws Error {
        var c = new Computer (name);
        c.take ("arch-install.sh", "arch-install.sh");
        c.put ("etc/locale.gen", "# lists of locales\n#en_US.UTF-8 UTF-8  \n#en_US ISO-8859-1  \n");
        c.put ("etc/mkinitcpio.conf", "MODULES=()\nHOOKS=(base systemd autodetect microcode block filesystems fsck)\n");
        c.put ("etc/pacman.conf", "#ParallelDownloads = 5\n");
        c.put ("etc/default/grub", "GRUB_CMDLINE_LINUX=\"\"\n");
        c.put ("usr/share/zoneinfo/UTC");
        c.put ("usr/share/kbd/keymaps/us.map.gz");
        c.put ("proc/cpuinfo", "vendor_id : GenuineIntel\n");
        mkdir (c.in_it ("etc/sudoers.d"));
        mkdir (c.in_it ("var/log"));
        mkdir (c.in_it ("var/lib"));
        mkdir (c.in_it ("boot"));
        if (uefi)
            mkdir (c.in_it ("sys/firmware/efi/efivars"));
        c.env = with (c.env, {"RUN_AS=0", "CHROOTED=1", "RICE_TZ=UTC", "RICE_LOCALE=en_US.UTF-8", "RICE_KEYMAP=us", "RICE_HOST=box",
                              "RICE_USER=ann", "RICE_GPU=none", "RICE_ROOT=locked"});
        return c;
    }

    /* arch-install.sh, for an encrypted root: a step that fails stops it, and the next run
     * does that step again, though what comes before it is already in place. */
    void arch_install_again () throws Error {
        var c = arch_computer ("arch-uefi", true);
        var nopass = c.in_it ("etc/sudoers.d/99-hyppuccin-install");
        mkdir (c.in_it ("fail"));

        c.put ("fail/useradd");
        c.put ("no-user");
        var r = c.go ("arch-install.sh", {});
        check ("arch-install.sh: a step that fails says so and stops it", r.status != 0 && "error:  useradd failed" in r.out_text
               && !c.called ("bootctl install|runuser"), last_lines (r));
        FileUtils.unlink (c.in_it ("no-user"));

        r = c.go ("arch-install.sh", {}, {"RICE_HOST=MyBox"});
        check ("arch-install.sh: a name it can't take is told what it takes", r.status != 0
               && "MyBox isn't valid here. It takes small letters, digits and -." in r.out_text && "no terminal to answer in" in r.out_text, last_lines (r));
        if (Lib.installed ("script")) {   // in a terminal: what's set already is what Enter keeps
            mkdir (c.in_it ("dev"));
            FileUtils.symlink ("/dev/tty", c.in_it ("dev/tty"));
            c.put ("etc/locale.gen", "#en_US.UTF-8 UTF-8  \n#en_GB.UTF-8 UTF-8  \n");
            c.put ("etc/locale.conf", "LANG=en_GB.UTF-8\n");
            c.put ("etc/vconsole.conf", "KEYMAP=uk\n");
            c.put ("usr/share/kbd/keymaps/uk.map.gz");
            foreach (var typed in new string[] {"\\n\\n", ""}) {
                r = Lib.run ({"/bin/sh", "-c", "printf '%s' | '%s' -qefc 'bash %s' /dev/null".printf (typed, Environment.find_program_in_path ("script"),
                                                                                              c.in_it ("arch-install.sh"))},
                             with (c.env, {"RICE_LOCALE=", "RICE_KEYMAP=", "SHELL=/bin/bash"}), c.at, 60, true);
                if (typed != "")
                    check ("arch-install.sh again, with Enter: the locale and the keyboard set before stay", "Locale [en_GB.UTF-8]" in r.out_text && "[uk]" in r.out_text
                           && "Nothing was changed" in r.out_text, last_lines (r));
                else
                    check ("…and Ctrl + D at a question stops it, and doesn't say there's no terminal", r.status != 0
                           && "Stopped at this question" in r.out_text && !("no terminal" in r.out_text), last_lines (r));
            }
            c.put ("etc/locale.conf", "LANG=C.UTF-8\n");   // the live image's, which locale.gen doesn't have
            c.put ("etc/vconsole.conf", "KEYMAP='uk'\n");
            r = Lib.run ({"/bin/sh", "-c", "printf '\\n\\n' | '%s' -qefc 'bash %s' /dev/null".printf (Environment.find_program_in_path ("script"),
                                                                                                 c.in_it ("arch-install.sh"))},
                         with (c.env, {"RICE_LOCALE=", "RICE_KEYMAP=", "SHELL=/bin/bash"}), c.at, 60, true);
            check ("…a locale that can't be chosen isn't what Enter offers, and a keyboard in quotes is", "[en_US.UTF-8]" in r.out_text
                   && "[uk]" in r.out_text && !("isn't valid" in r.out_text), last_lines (r));
            FileUtils.unlink (c.in_it ("dev/tty"));
            FileUtils.unlink (c.in_it ("etc/locale.conf"));
            FileUtils.unlink (c.in_it ("etc/vconsole.conf"));
        }
        var hooks = read (c.in_it ("etc/mkinitcpio.conf"));
        FileUtils.unlink (c.in_it ("etc/mkinitcpio.conf"));
        r = c.go ("arch-install.sh", {"--dry-run"});
        check ("a dry run before mkinitcpio is there goes by the hooks it comes with, and grep says nothing", r.status == 0
               && "hook sd-encrypt" in r.out_text && !("grep:" in r.out_text), last_lines (r));
        c.put ("etc/mkinitcpio.conf", hooks);

        FileUtils.unlink (c.in_it ("generated"));
        c.put ("etc/locale.gen", "#en_US.UTF-8 UTF-8  \n");
        c.put ("fail/locale-gen");
        r = c.go ("arch-install.sh", {});
        var stopped = r.status != 0 && "locale-gen failed" in r.out_text;
        FileUtils.unlink (c.in_it ("fail/locale-gen"));
        c.put ("no-esp");
        r = c.go ("arch-install.sh", {});
        check ("arch-install.sh: after locale-gen failed, the next run makes the locale", stopped && c.called ("locale-gen"),
               last_lines (r));

        stopped = r.status != 0 && "No EFI system partition" in r.out_text && "sd-encrypt filesystems" in read (c.in_it ("etc/mkinitcpio.conf"));
        FileUtils.unlink (c.in_it ("no-esp"));
        c.put ("fail/mkinitcpio");
        r = c.go ("arch-install.sh", {});
        check ("arch-install.sh: stopped between the encryption hook and the initramfs, the next run rebuilds it",
               stopped && c.called ("mkinitcpio -P"), last_lines (r));
        stopped = r.status != 0 && "couldn't rebuild the initramfs" in r.out_text;
        FileUtils.unlink (c.in_it ("fail/mkinitcpio"));
        c.put ("fail/runuser");
        r = c.go ("arch-install.sh", {});
        check ("…and so it does after a rebuild that failed", stopped && c.called ("mkinitcpio -P"), last_lines (r));
        check ("hyppuccin that can't be downloaded stops it, and says so", r.status != 0 && "couldn't be downloaded" in r.out_text
               && !("Done" in r.out_text) && !FileUtils.test (nopass, FileTest.EXISTS), last_lines (r));
        FileUtils.unlink (c.in_it ("fail/runuser"));

        c.put ("cut-short");
        r = c.go ("arch-install.sh", {});
        stopped = r.status != 0 && "couldn't be downloaded" in r.out_text;
        r = c.go ("arch-install.sh", {});
        check ("a download of hyppuccin that was cut short is started afresh by the next run", stopped && r.status == 0
               && FileUtils.test (c.in_it ("home/ann/.hyppuccin/install.sh"), FileTest.EXISTS), last_lines (r));

        c.put ("fail/setup");
        r = c.go ("arch-install.sh", {});
        check ("a desktop setup that failed stops it, and leaves no passwordless sudo rule", r.status != 0 && c.called ("the rule was there")
               && "The desktop's setup stopped. Fix what it says above, then run arch-install.sh again" in r.out_text
               && !("Done" in r.out_text) && !FileUtils.test (nopass, FileTest.EXISTS), last_lines (r));
        FileUtils.unlink (c.in_it ("fail/setup"));

        r = c.go ("arch-install.sh", {});
        check ("arch-install.sh runs to the end, and its passwordless sudo rule is gone", r.status == 0 && "Done" in r.out_text
               && c.called ("runuser -l ann") && !FileUtils.test (nopass, FileTest.EXISTS), last_lines (r));
        var etc = tree_state (c.in_it ("etc")), boot = tree_state (c.in_it ("boot"));
        r = c.go ("arch-install.sh", {});
        check ("once it's done, another run rebuilds and rewrites nothing", r.status == 0 && !c.called ("mkinitcpio|locale-gen|bootctl install")
               && tree_state (c.in_it ("etc")) == etc && tree_state (c.in_it ("boot")) == boot, last_lines (r));
        check ("…and says so: nothing is said to be done again", !search ("(Installed|Added|Turned on|Rebuilt)", r.out_text),
               joined (findall ("(Installed|Added|Turned on|Rebuilt).*", r.out_text)));
        check ("the boot entry unlocks the encrypted root", "options rw rd.luks.name=bbbb=root root=/dev/mapper/root\n"
               in read (c.in_it ("boot/loader/entries/arch.conf")), read (c.in_it ("boot/loader/entries/arch.conf")));

        c.put ("boot/loader/entries/arch.conf", "title Arch\noptions rw root=UUID=old quiet\n");
        r = c.go ("arch-install.sh", {});
        check ("a boot entry for another root is put aside, and this one's written", r.status == 0
               && "root=UUID=old" in read (c.in_it ("boot/loader/entries/arch.conf.old"))
               && "root=/dev/mapper/root" in read (c.in_it ("boot/loader/entries/arch.conf")), last_lines (r));
        roots_named (c, {"rw rd.luks.uuid=bbbb root=LABEL=right", "rw root=/dev/mapper/root", "rw rd.luks.name=bbbb=mine root=/dev/mapper/mine quiet",
                         "rw rd.luks.uuid=bbbb root=/dev/mapper/luks-bbbb"},
                     {"rw rd.luks.name=aaaa=root root=/dev/mapper/root", "rw root=/dev/mapper/othervg-root", "rw rd.luks.uuid=bbbb root=LABEL=x",
                      "rw cryptdevice=UUID=bbbb:root root=/dev/mapper/root"},
                     "an encrypted one");
        c.put ("root-fs", "btrfs\n");
        roots_named (c, {"rw rd.luks.name=bbbb=root root=/dev/mapper/root rootflags=subvol=@"},
                     {"rw rd.luks.name=bbbb=root root=/dev/mapper/root rootflags=subvol=@old"}, "an encrypted one in a subvolume");
        FileUtils.unlink (c.in_it ("root-fs"));
        c.put ("boot/initramfs-linux.img");
        Lib.run ({"touch", "-d", "2020-01-01", c.in_it ("boot/initramfs-linux.img")});
        r = c.go ("arch-install.sh", {});
        check ("a keymap newer than the initramfs an encrypted disk is unlocked in is built into it", r.status == 0
               && c.called ("mkinitcpio -P"), last_lines (r));
        FileUtils.unlink (c.in_it ("boot/initramfs-linux.img"));
        c.put ("root-chain", "crypt\nlvm\npart\ndisk\n");
        c.put ("fail/hwclock");
        c.put ("etc/mkinitcpio.conf", "HOOKS=(base udev block filesystems)\n");
        r = c.go ("arch-install.sh", {});
        check ("an encrypted root on an LVM volume: the volume comes up first", "block lvm2 encrypt filesystems"
               in read (c.in_it ("etc/mkinitcpio.conf")), read (c.in_it ("etc/mkinitcpio.conf")));
        roots_named (c, {"rw cryptdevice=PARTUUID=right:vg root=/dev/mapper/root quiet"},
                     {"rw cryptdevice=PARTUUID=wrong:vg root=/dev/mapper/root", "rw cryptdevice=UUID=bbbb:vg root=/dev/mapper/vg-old"},
                     "a volume in an encrypted disk");
        check ("a computer without a hardware clock is no reason to stop", r.status == 0
               && "The hardware clock couldn't be set" in r.out_text, last_lines (r));
        FileUtils.unlink (c.in_it ("fail/hwclock"));
        FileUtils.unlink (c.in_it ("root-chain"));

        c.put ("etc/mkinitcpio.conf", "HOOKS=(base systemd block filesystems)\n");
        etc = tree_state (c.in_it ("etc"));
        r = c.go ("arch-install.sh", {"--dry-run"});
        check ("arch-install.sh's dry run says what it would do and changes nothing", r.status == 0
               && "Would add the initramfs hook sd-encrypt" in r.out_text && "Would rebuild the initramfs" in r.out_text
               && tree_state (c.in_it ("etc")) == etc && !c.called ("mkinitcpio|runuser"), last_lines (r));
        c.put ("etc/mkinitcpio.conf", "HOOKS=(base systemd block fsck)\n");
        r = c.go ("arch-install.sh", {});
        check ("a hook that has no place in HOOKS stops it, as that disk couldn't start", r.status != 0 && "sd-encrypt" in r.out_text
               && !("Added the initramfs hook" in r.out_text), last_lines (r));
        r = c.go ("arch-install.sh", {}, {"RICE_LOCALE=en_US.UTF-8 UTF-8"});
        check ("a locale is its name alone, not locale.gen's whole line", r.status != 0 && "isn't valid here" in r.out_text, last_lines (r));

        c = arch_computer ("arch-no", true);   // no terminal to answer in: Enter's answer, which is no here
        etc = tree_state (c.in_it ("etc"));
        r = c.go ("arch-install.sh", {}, {"CHROOTED="});
        check ("a no ends it before anything changes, and it says so", r.status == 1 && "This doesn't look like arch-chroot" in r.out_text
               && r.out_text.strip ().has_suffix ("Nothing was changed") && tree_state (c.in_it ("etc")) == etc, last_lines (r));

        c = arch_computer ("arch-bios", false);
        c.put ("fail/grub-mkconfig");
        r = c.go ("arch-install.sh", {});
        stopped = r.status != 0 && "grub-mkconfig failed" in r.out_text;
        FileUtils.unlink (c.in_it ("fail/grub-mkconfig"));
        r = c.go ("arch-install.sh", {});
        check ("GRUB goes on the disk /boot is on, and only there", c.called ("grub-install --target=i386-pc /dev/sdb$")
               && !c.called ("grub-install.*sda"), read (c.in_it ("calls")));
        check ("…and the summary names that disk before it asks", "GRUB (BIOS) on /dev/sdb" in r.out_text, r.out_text);
        r = c.go ("arch-install.sh", {});
        check ("GRUB is installed once", r.status == 0 && !c.called ("grub-install|grub-mkconfig"), read (c.in_it ("calls")));
        Posix.chmod (c.in_it ("boot"), 0000);
        var closed = c.go ("arch-install.sh", {"--dry-run"});
        Posix.chmod (c.in_it ("boot"), 0755);
        check ("a dry run that can't look in /boot doesn't say it would install GRUB", closed.status == 0 && (Posix.getuid () == 0
               || (!("grub-install" in closed.out_text) && "Only root can look in " in closed.out_text)), "exit %d: %s".printf (closed.status, closed.out_text));
        check ("GRUB's LUKS option is added once, also when it ran twice", stopped && r.status == 0
               && read (c.in_it ("etc/default/grub")) == "GRUB_CMDLINE_LINUX=\" rd.luks.name=bbbb=root\"\n", read (c.in_it ("etc/default/grub")));
    }

    /* Your own boot entries name this root in other ways: they stay as they are. Others don't. */
    void roots_named (Computer c, string[] ours, string[] others, string which) throws Error {
        string[] wrong = {};
        var entry = c.in_it ("boot/loader/entries/arch.conf");
        if (!FileUtils.test (entry, FileTest.EXISTS))
            entry = c.in_it ("boot/loader/entries/arch-zen.conf");
        string[] all = {};
        foreach (var o in ours)
            all += o;
        foreach (var o in others)
            all += o;
        for (var i = 0; i < all.length; i++) {
            FileUtils.unlink (entry + ".old");
            FileUtils.set_contents (entry, "title mine\noptions " + all[i] + "\n");
            var r = c.go ("arch-install.sh", {"--dry-run"});
            if (read (entry) != "title mine\noptions " + all[i] + "\n" || "so it's" in r.out_text)
                wrong += "changed by a dry run: " + all[i];
            r = c.go ("arch-install.sh", {});
            var kept = read (entry).has_prefix ("title mine\n");
            if (r.status != 0 || kept != (i < ours.length) || kept == FileUtils.test (entry + ".old", FileTest.EXISTS))
                wrong += all[i];
        }
        check ("a boot entry of yours that names this root in another way stays, and one for another root doesn't: " + which,
               wrong.length == 0, joined (wrong));
    }

    /* What arch-install.sh writes for other disks, kernels and hooks: what the computer
     * starts with. */
    void arch_install_disks () throws Error {
        var c = arch_computer ("arch-btrfs", true);
        c.put ("root-chain", "part\ndisk\n");
        c.put ("root-fs", "btrfs\n");
        c.put ("etc/mkinitcpio.conf", "MODULES=()\nHOOKS=(base udev autodetect block filesystems fsck)\n");
        c.put ("not-installed", "linux\nlinux-lts\nlinux-hardened\nlinux-firmware\namd-ucode\n");
        var r = c.go ("arch-install.sh", {});
        var entry = read (c.in_it ("boot/loader/entries/arch-zen.conf"));
        check ("a kernel other than linux, on btrfs, with no microcode hook: its boot entry names each",
               r.status == 0 && entry == "title   Arch Linux-zen\nlinux   /vmlinuz-linux-zen\ninitrd  /intel-ucode.img\n"
               + "initrd  /initramfs-linux-zen.img\noptions rw root=UUID=cccc rootflags=subvol=@\n"
               && read (c.in_it ("boot/loader/loader.conf")).has_prefix ("default arch-zen.conf\n"),
               last_lines (r) + entry + read (c.in_it ("boot/loader/loader.conf")));
        var starts = read (c.in_it ("boot/loader/loader.conf"));
        check ("…and the first start waits for you, with its options closed to anyone at the keyboard (bootctl's own file is all comments)",
               search ("^timeout 3$", starts, M) && search ("^console-mode max$", starts, M) && search ("^editor  no$", starts, M), starts);
        check ("…linux-firmware is installed where it's missing, and a kernel that's there is enough",
               c.called ("pacman -Syu .* linux-firmware intel-ucode sof-firmware$") && !c.called ("pacman -Syu .* linux( |$)"),
               joined (findall ("^pacman -Syu.*", read (c.in_it ("calls")), M)));

        roots_named (c, {"rw root=PARTUUID=right rootflags=compress=zstd,subvol=/@", "root=LABEL=right rw quiet rootflags=subvolid=256", "rw root=UUID=cccc rootflags=subvol=@"},
                     {"rw root=PARTUUID=wrong rootflags=subvol=@", "rw root=UUID=cccc rootflags=subvol=@old", "rw root=UUID=gone rootflags=subvol=@",
                      "rw root=UUID=cccc", "rw root=UUID=cccc rootflags=subvolid=257"},
                     "a btrfs one");
        c.put ("default-subvolume", "ID 256 gen 9 top level 5 path @\n");
        roots_named (c, {"rw root=UUID=cccc quiet"}, {}, "the disk's default subvolume");

        // another Arch on the same disk, and settings of your own
        c = arch_computer ("arch-beside", true);
        c.put ("boot/loader/loader.conf", "default  other.conf\n");
        c.put ("boot/loader/entries/arch.conf", "title theirs\noptions root=UUID=gone\n");
        c.put ("boot/loader/entries/arch.conf.old", "the first of all\n");
        c.put ("etc/locale.conf", "LANG=C.UTF-8\nLC_TIME=en_DK.UTF-8\n");
        c.put ("etc/vconsole.conf", "KEYMAP=de\nFONT=ter-v16n\n");
        foreach (var n in new string[] {"mail", "git", "games"}) {   // an account, one to come, only a group
            c.put ("no-user");
            r = c.go ("arch-install.sh", {}, {"RICE_USER=" + n});
            FileUtils.unlink (c.in_it ("no-user"));
            check ("a system account isn't you: " + n, r.status != 0 && n + " isn't valid here" in r.out_text && !c.called ("usermod|useradd"), last_lines (r));
        }
        r = c.go ("arch-install.sh", {"--dry-run"});
        check ("a dry run says it would put the kernel there, and doesn't", "Would put linux" in r.out_text && !c.called ("pacman -S --noconfirm"),
               last_lines (r));
        c.put ("not-installed", "linux\nlinux-lts\nlinux-zen\nlinux-hardened\n");
        r = c.go ("arch-install.sh", {"--dry-run"});
        FileUtils.unlink (c.in_it ("not-installed"));
        check ("…nor says so of a kernel its packages would have put there by then", r.status == 0 && !("Would put linux" in r.out_text), last_lines (r));
        Posix.chmod (c.in_it ("boot"), 0000);   // as it is for you: only root looks in there
        r = c.go ("arch-install.sh", {"--dry-run"});
        Posix.chmod (c.in_it ("boot"), 0755);
        check ("…nor of any, where it can't look", r.status == 0 && (Posix.getuid () == 0
               || (!("Would put linux" in r.out_text) && !("/boot/loader" in r.out_text) && "Only root can look in " in r.out_text)), "exit %d: %s".printf (r.status, r.out_text));
        r = c.go ("arch-install.sh", {});
        check ("arch-install.sh changes its own line of locale.conf and vconsole.conf, and yours stay",
               read (c.in_it ("etc/locale.conf")) == "LANG=en_US.UTF-8\nLC_TIME=en_DK.UTF-8\n"
               && read (c.in_it ("etc/vconsole.conf")) == "KEYMAP=us\nFONT=ter-v16n\n",
               read (c.in_it ("etc/locale.conf")) + read (c.in_it ("etc/vconsole.conf")));
        check ("a boot entry that's replaced never takes an older one's place", r.status == 0
               && read (c.in_it ("boot/loader/entries/arch.conf.old")) == "the first of all\n"
               && read (c.in_it ("boot/loader/entries/arch.conf.old2")).has_prefix ("title theirs"), last_lines (r));
        check ("…and it says when the computer starts something else first", "The computer starts other.conf first." in r.out_text
               && read (c.in_it ("boot/loader/loader.conf")) == "default  other.conf\n", last_lines (r));
        check ("a kernel that isn't in /boot, as before its partition was mounted, is put there", c.called ("pacman -S --noconfirm linux "),
               joined (findall ("^pacman -S .*", read (c.in_it ("calls")), M)));
        foreach (var k in new string[] {"linux", "linux-lts", "linux-zen", "linux-hardened"})
            c.put ("boot/vmlinuz-" + k);
        c.put ("boot/loader/loader.conf", "default arch*\n");
        r = c.go ("arch-install.sh", {});
        check ("…once, and a pattern that means this one is this one", r.status == 0 && !c.called ("pacman -S --noconfirm")
               && !("The computer starts" in r.out_text), last_lines (r));
        c.put ("boot/loader/loader.conf", "default arch-lts.conf\n");
        r = c.go ("arch-install.sh", {});
        check ("…and so is its other kernel", r.status == 0 && !("The computer starts" in r.out_text), last_lines (r));
        c.put ("boot/loader/loader.conf", "timeout 10\n");
        r = c.go ("arch-install.sh", {});
        check ("a loader.conf without a default gets one, and its own lines stay", r.status == 0
               && read (c.in_it ("boot/loader/loader.conf")) == "default arch.conf\ntimeout 10\n", read (c.in_it ("boot/loader/loader.conf")));

        c = arch_computer ("arch-plain", true);
        c.put ("fail/lsblk");
        r = c.go ("arch-install.sh", {});
        check ("a root lsblk knows nothing of is a plain one: found by its UUID, no hook added, and said to be unencrypted",
               r.status == 0 && "\noptions rw root=UUID=cccc\n" in read (c.in_it ("boot/loader/entries/arch.conf"))
               && !("encrypt" in read (c.in_it ("etc/mkinitcpio.conf"))) && "Your root isn't encrypted." in r.out_text,
               last_lines (r) + read (c.in_it ("boot/loader/entries/arch.conf")));
    }

    /* The driver arch-install.sh picks by itself: NVIDIA's own runs its cards from 0x1e00 on. */
    void arch_install_cards () throws Error {
        var intel = "00:02.0 \"VGA compatible controller\" \"Intel Corporation\" \"Raptor Lake-S UHD Graphics\"\n";
        var amd = "03:00.0 \"VGA compatible controller\" \"Advanced Micro Devices, Inc. [AMD/ATI]\" \"Navi 23\"\n";
        var nvidia = "01:00.0 \"3D controller\" \"NVIDIA Corporation\" \"a card\"\n";
        // its name | lspci's cards | NVIDIA's ids | the drivers | nouveau is said
        string[,] cases = {
            {"Intel's", intel, "", "vulkan-intel intel-media-driver", ""},
            {"AMD's", amd, "", "vulkan-radeon libva-mesa-driver", ""},
            {"Intel's with an NVIDIA RTX 3060", intel + nvidia,
             "01:00.0 \"0302\" \"10de\" \"2504\" -ra1 \"1043\" \"8810\"\n01:00.1 \"0403\" \"10de\" \"228e\" -ra1 \"1043\" \"8810\"\n",
             "vulkan-intel intel-media-driver nvidia-open-dkms nvidia-utils libva-nvidia-driver", ""},
            {"NVIDIA's first new one (0x1e00)", nvidia, "01:00.0 \"0300\" \"10de\" \"1e00\"\n",
             "nvidia-open-dkms nvidia-utils libva-nvidia-driver", ""},
            {"an NVIDIA GTX 1050, too old for it", nvidia,
             "01:00.0 \"0300\" \"10de\" \"1c81\" -ra1\n01:00.1 \"0403\" \"10de\" \"228e\" -ra1\n", "", "yes"}
        };
        for (var i = 0; i < cases.length[0]; i++) {
            var c = arch_computer ("arch-card-%d".printf (i), true);
            c.put ("etc/mkinitcpio.conf", "MODULES=()   # mine\nHOOKS=(base systemd autodetect microcode block filesystems fsck)\n");
            c.put ("cards", cases[i, 1]);
            c.put ("nvidia", cases[i, 2]);
            var r = c.go ("arch-install.sh", {}, {"RICE_GPU=auto"});
            var drivers = findall ("^pacman -Syu .* man-db mesa ?(.*?) ?(?=linux|intel-ucode)", read (c.in_it ("calls")), M, 1);
            var modules = "MODULES=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)   # mine\n" in read (c.in_it ("etc/mkinitcpio.conf"));
            check ("arch-install.sh's driver for a graphics card: " + cases[i, 0], r.status == 0 && joined (drivers) == cases[i, 3]
                   && modules == ("nvidia" in cases[i, 3]) && ("runs on Mesa (nouveau)" in r.out_text) == (cases[i, 4] != ""),
                   last_lines (r) + " drivers: " + joined (drivers));
        }
    }

    /* arch-install.sh's own live () in a terminal: a command that fails is one that failed,
     * and its last line is kept, one that isn't ended too. */
    void arch_live () throws Error {
        if (!Lib.installed ("script")) {
            stdout.puts ("# arch-install.sh's live line: script isn't installed\n");
            return;
        }
        var dir = Path.build_filename (base_dir, "arch-live");
        var log = Path.build_filename (dir, "log");
        write (Path.build_filename (dir, "says"), "#!/bin/sh\necho 'a line'\nprintf 'not ended'\nexit 3\n", 0755);
        write (Path.build_filename (dir, "sh"), "shopt -s extglob; TERM_TTY=1 DRY=0 VERBOSE=0 IN='  ' C_muted= R= I_BAD=x I_WARN=x\n"
               + "LOG=%s LIVE_OUT=%s/all\neval \"$(sed -n '/^_log()/,/^}/p; /^_stderr()/,/^}/p; /^live()/,/^}/p; /^_plain()/,/^}/p' %s)\"\n"
                 .printf (log, dir, at ("arch-install.sh"))
               + "live %s/says && echo =0= || echo \"=$?=\"\n".printf (dir));
        var r = run ({"script", "-qec", "bash %s/sh".printf (dir), "/dev/null"},
                     with (Environ.get (), {"TERM=xterm-256color", "LC_ALL=C.UTF-8"}), null, 10);
        check ("arch-install.sh's live line in a terminal: a failure is one, and every line is in the log",
               "=3=" in r.out_text && "a line\nnot ended" in read (log), (r.out_text + read (log)).escape ());
    }

    /* A path with a space or a sign in it: in the app drawer's Exec=, and in the build. */
    void odd_paths () throws Error {
        var r = run ({"bash", "-c", "eval \"$(sed -n '/^exec_path()/,/^}/p' \"$1\")\"; for p in /a/b.c '/a b/c' '/a/$b%'; do exec_path \"$p\"; echo; done",
                      "_", at ("install.sh")}, null, null, 10);
        check ("install.sh: a program's path in Exec= is in quotes when it has a space or a sign in it", r.out_text == "/a/b.c\n\"/a b/c\"\n\"/a/\\\\$b%%\"\n",
               r.out_text + r.err_text);
        r = run ({"make", "-C", tree, "-n", "-B", "bin/logs", "CURDIR=/a b"}, null, null, 20);
        check ("the build takes a project folder with a space in it", "-o \"/a b/bin/logs\"" in r.out_text, r.out_text + r.err_text);
        // an update builds before install.sh has brought WebKit: Browser waits for it, and the rest builds
        var no_webkit = DirUtils.make_tmp ("hyppuccin-no-webkit-XXXXXX");
        write (Path.build_filename (no_webkit, "pkg-config"), "#!/bin/sh\ncase \"$*\" in *webkitgtk*) exit 1;; esac\nexec /usr/bin/pkg-config \"$@\"\n", 0755);
        r = run ({"env", "PATH=" + no_webkit + ":/usr/bin", "make", "-C", tree, "-n", "-B", "all"}, null, null, 20);
        check ("without WebKit, everything but Browser is built", r.status == 0 && "bin/viewer" in r.out_text && !("bin/browser" in r.out_text),
               last_lines (r));
        run ({"rm", "-r", no_webkit});
        r = run ({"bash", "-c", "set -e; . \"$1\"; DRY=0; LOG=/nowhere/at/all.log; did one; did two; echo end", "_", at ("tools/term.sh")}, null, null, 10);
        check ("a log that can't be written is said once, and doesn't end the script", r.status == 0 && "end" in r.out_text
               && (r.out_text + r.err_text).split ("The log can't be written any more").length == 2, r.out_text + r.err_text);
        r = run ({"bash", "-c", "set -euo pipefail; . \"$1\"; DRY=0; export LOG=$(mktemp); live bash -c 'rm $LOG; mkdir $LOG'; live echo two; rmdir $LOG; echo end", "_", at ("tools/term.sh")}, null, null, 10);
        var r2 = run ({"bash", "-c", "set -euo pipefail; eval \"$(sed -n '/^shopt/p; /^TERM_/p; /^LIVE_OUT=/p; /^IN=/p; /^LOG_STOPPED=/p; /^_log()/,/^}/p; /^_line()/p; /^_stderr()/,/^}/p; /^live()/,/^}/p; /^_plain()/,/^}/p' \"$1\")\"; C_yellow= R= I_WARN=! DRY=0 VERBOSE=0 LIVE_OUT=$(mktemp); export LOG=$(mktemp); live bash -c 'rm $LOG; mkdir $LOG'; live echo two; rmdir $LOG; echo end",
                       "_", at ("arch-install.sh")}, null, null, 10);
        check ("…nor when it's a program's output that can't be written to it, in both installers", "end" in r.out_text && "end" in r2.out_text
               && (r.out_text + r.err_text).split ("The log can't be written any more").length == 2
               && (r2.out_text + r2.err_text).split ("The log can't be written any more").length == 2, r.out_text + r.err_text + " / " + r2.out_text + r2.err_text);
        var git_writes = "";
        foreach (var f in new string[] {"tools/aur.vala", "hyppuccin.vala"})
            if ("\"--output" in read (at (f)))
                git_writes += f + " ";
        check ("git writes files through its stdout: its own --output says all is well on a full disk", git_writes == "", git_writes);
    }

    /* tools/icon-folders.sh, with a small Papirus of its own. */
    void icon_folders () throws Error {
        var c = new Computer ("icons");
        c.take ("tools/icon-folders.sh", "project/tools/icon-folders.sh");
        c.put ("project/rice.toml", "theme = \"day\"\n[nvim]\ntheme = \"panda\"\n");
        c.put ("project/themes/day.toml", "variant = \"light\"\n");
        foreach (var t in new string[] {"Papirus", "Papirus-Dark"}) {
            c.put ("usr/share/icons/" + t + "/index.theme", "[Icon Theme]\nName=x\nInherits=x\n");
            foreach (var f in new string[] {"folder-blue", "folder-teal", "folder-bluegrey", "folder-teal-documents", "folder-bluegrey-documents"})
                c.put ("usr/share/icons/%s/64x64/places/%s.svg".printf (t, f));
            FileUtils.symlink ("folder-blue.svg", c.in_it ("usr/share/icons/" + t + "/64x64/places/folder.svg"));
            FileUtils.symlink ("folder.svg", c.in_it ("usr/share/icons/" + t + "/64x64/places/inode-directory.svg"));
        }
        var icons = c.in_it ("home/ann/.local/share/icons/Papirus-Crossing");
        var r = c.go ("project/tools/icon-folders.sh", {});
        string link = "";
        try {
            link = FileUtils.read_link (icons + "/64x64/places/inode-directory.svg");
        } catch (FileError e) {
        }
        check ("the icon theme's folders and their other names have the chosen colour", r.status == 0 && "(2 icons)" in r.out_text
               && link.has_suffix ("Papirus-Dark/64x64/places/folder-bluegrey.svg"), r.out_text + link);
        check ("a light theme gets the light icon theme, with a Neovim theme set too", "Inherits=Papirus,breeze,hicolor\n" in read (icons + "/index.theme"),
               read (icons + "/index.theme"));
        // the small sizes have a real folder.svg, blue, and not a link
        foreach (var f in new string[] {"folder", "folder-teal"})
            c.put ("usr/share/icons/Papirus/16x16/places/" + f + ".svg");
        r = c.go ("project/tools/icon-folders.sh", {"teal"});
        try {
            link = FileUtils.read_link (icons + "/16x16/places/folder.svg");
        } catch (FileError e) {
            link = e.message;
        }
        check ("a small size's own folder.svg has the colour too", r.status == 0
               && link.has_suffix ("Papirus/16x16/places/folder-teal.svg"), last_lines (r) + link);
        var before = tree_state (icons);
        r = c.go ("project/tools/icon-folders.sh", {"pink"});
        var two = c.go ("project/tools/icon-folders.sh", {"teal", "green"});
        check ("icon-folders.sh: a colour there isn't names those there are, two are refused, and nothing is built", r.status == 2
               && "bluegrey teal" in r.out_text && two.status == 2 && "one colour at a time" in two.out_text && tree_state (icons) == before,
               last_lines (r) + last_lines (two));
        FileUtils.rename (c.in_it ("usr/share/icons/Papirus/64x64"), c.in_it ("usr/share/icons/Papirus/away"));
        r = c.go ("project/tools/icon-folders.sh", {});
        FileUtils.rename (c.in_it ("usr/share/icons/Papirus/away"), c.in_it ("usr/share/icons/Papirus/64x64"));
        check ("…and without Papirus it says what to install", r.status == 1 && "papirus-icon-theme isn't installed" in r.out_text
               && tree_state (icons) == before, last_lines (r));
        // a stop while the new one changed places with the old
        var aside = c.in_it ("home/ann/.local/share/icons/.Papirus-Crossing.new.old");
        mkdir (aside);
        r = c.go ("project/tools/icon-folders.sh", {"teal"});
        check ("icon-folders.sh: what a stop left aside goes, and isn't mixed with the new one", r.status == 0
               && !FileUtils.test (aside, FileTest.EXISTS) && tree_state (icons) == before, last_lines (r) + joined (under (aside)));
        FileUtils.unlink (c.in_it ("stand-ins/ln"));
        c.put ("stand-ins/ln", "#!/bin/sh\nexit 1\n", 0755);
        r = c.go ("project/tools/icon-folders.sh", {"teal"});
        check ("an icon theme that couldn't be built leaves the one there was, whole", r.status != 0 && tree_state (icons) == before
               && under (c.in_it ("home/ann/.local/share/icons")).length == under (icons).length + 1, last_lines (r));
        FileUtils.rename (icons, aside);
        r = c.go ("project/tools/icon-folders.sh", {"teal"});
        check ("…also when the one there was still stood aside after a stop", r.status != 0 && tree_state (icons) == before, last_lines (r));
    }

    // ── Pop-up quiet ──

    void on_screen () throws Error {
        var bins = Path.build_filename (base_dir, "on_screen/bin");
        // two monitors: workspace 1 on one, workspace 4 and the special workspace -98 on the other
        var monitors = "[{\"activeWorkspace\": {\"id\": 1}, \"specialWorkspace\": {\"id\": 0}}, "
                       + "{\"activeWorkspace\": {\"id\": 4}, \"specialWorkspace\": {\"id\": -98}}]";
        var clients = "[{\"pid\": 111, \"workspace\": {\"id\": 1}}, {\"pid\": 222, \"workspace\": {\"id\": 9}}, "
                      + "{\"pid\": 333, \"workspace\": {\"id\": -98}}, {\"pid\": 444, \"workspace\": {\"id\": 4}}]";
        write (Path.build_filename (bins, "hyprctl"),
               "#!/bin/sh\ncase \"$2\" in\n  monitors) echo '%s' ;;\n  clients) echo '%s' ;;\nesac\n".printf (monitors, clients),
               0755);
        // hyprlock runs only when the test says so (LOCKED), not when your own screen is locked
        write (Path.build_filename (bins, "pidof"), "#!/bin/sh\n[ -n \"$LOCKED\" ]\n", 0755);
        string[,] cases = {{"on the workspace that's shown", "111", "y"},
                           {"on a monitor's open special workspace", "333", "y"},
                           {"on the other monitor's workspace", "444", "y"},
                           {"not on a workspace that's hidden", "222", ""},
                           {"not when its window is gone", "555", ""},
                           {"not outside kitty", "", ""}};
        for (var i = 0; i < cases.length[0]; i++) {
            var want = cases[i, 2] != "";
            string[] env = {"PATH=" + bins + ":/usr/bin", "HOME=" + base_dir, "LANG=C.UTF-8", "KITTY_PID=" + cases[i, 1]};
            var r = run ({"bash", "-c", ". %s; on_screen".printf (at ("tools/term.sh"))}, env, null, 10);
            check (want ? "on screen " + cases[i, 0] : cases[i, 0], (r.status == 0) == want,
                   "exit %d %s".printf (r.status, tail_of (r.err_text.strip (), 300)));
        }
        string[] locked = {"PATH=" + bins + ":/usr/bin", "HOME=" + base_dir, "LANG=C.UTF-8", "KITTY_PID=111", "LOCKED=1"};
        var r = run ({"bash", "-c", ". %s; on_screen".printf (at ("tools/term.sh"))}, locked, null, 10);
        check ("not while the screen is locked (hyprlock runs)", r.status != 0, "exit %d".printf (r.status));
        write (Path.build_filename (bins, "hyprctl"), "#!/bin/sh\necho \"Couldn't connect\"\n", 0755);
        r = run ({"bash", "-c", ". %s; on_screen".printf (at ("tools/term.sh"))},
                 {"PATH=" + bins + ":/usr/bin", "HOME=" + base_dir, "LANG=C.UTF-8", "KITTY_PID=111"}, null, 10);
        check ("not when Hyprland doesn't answer: the notification goes out", r.status != 0, "exit %d".printf (r.status));
    }

    // ── Fixed bugs ──

    /* setwall with nothing given opens the wallpaper picker, the desktop's menu (a
     * stand-in in a folder of the test's own: never yours, never your screen), and says so
     * in a notification when it can't (the picker has no terminal). The picker's previews
     * are menus-test's. */
    void setwall_picker () throws Error {
        var where = Path.build_filename (base_dir, "setwall");
        var copy = Path.build_filename (where, "tree");
        var bins = Path.build_filename (where, "bin");
        var calls = Path.build_filename (where, "calls");
        mkdir (Path.build_filename (copy, "hypr/scripts"));
        File.new_for_path (at ("hypr/scripts/setwall.sh")).copy (
            File.new_for_path (Path.build_filename (copy, "hypr/scripts/setwall.sh")),
            FileCopyFlags.OVERWRITE | FileCopyFlags.ALL_METADATA);
        var log = "echo \"$(basename \"$0\") $*\" >> %s\n".printf (calls);
        write (Path.build_filename (bins, "notify-send"), "#!/bin/bash\n" + log, 0755);
        write (Path.build_filename (copy, "bin/rice"), "#!/bin/bash\n" + log, 0755);
        write (Path.build_filename (copy, "bin/desktop"), "#!/bin/bash\n" + log + "exit ${ANSWER:-0}\n", 0755);
        for (var answer = 0; answer < 2; answer++) {
            string[] want = {"desktop show wallpapers"};
            if (answer == 1)
                want += "notify-send -a Wallpaper The wallpaper picker didn't open The desktop isn't running. "
                        + "Logging in again starts it.";
            FileUtils.unlink (calls);
            string[] env = {"PATH=" + bins + ":/usr/bin", "HOME=" + Path.build_filename (where, "home"),
                            "ANSWER=%d".printf (answer)};
            var r = run ({"bash", Path.build_filename (copy, "hypr/scripts/setwall.sh")}, env, null, 20);
            var ran = Lib.lines_of (read (calls));
            check (answer == 0 ? "setwall with nothing given opens the wallpaper picker"
                   : "…and says so when the desktop isn't there to open it",
                   r.status == answer && joined (ran, "\n") == joined (want, "\n"),
                   "exit %d, ran %s".printf (r.status, joined (ran, " | ")));
        }
    }

    /* vpncheck, every command it asks stood in for, and nothing sent anywhere: its
     * notification has the public IP when bash.ws says it, and no line for it when it
     * doesn't. */
    void vpn_exit () throws Error {
        var where = Path.build_filename (base_dir, "vpncheck");
        var bins = Path.build_filename (where, "bin");
        var calls = Path.build_filename (where, "calls");
        write (Path.build_filename (bins, "notify-send"), "#!/bin/bash\necho \"${*: -2:1} / ${*: -1}\" >> %s\n".printf (calls), 0755);
        write (Path.build_filename (bins, "nmcli"), """#!/bin/bash
[[ "$*" == *TYPE,DEVICE,NAME* ]] && printf '%s\n' 'wireguard:wg0:Work\: office' '802-11-wireless:wlan0:vpn'
""", 0755);
        foreach (var name in new string[] {"getent", "hyprctl"})
            write (Path.build_filename (bins, name), "#!/bin/bash\n", 0755);
        write (Path.build_filename (bins, "ip"), """#!/bin/bash
if [ "$1" = route ]; then echo "1.1.1.1 dev wg0"
else echo '[{"ifname": "wg0", "flags": ["UP"], "linkinfo": {"info_kind": "wireguard"}}]'; fi
""", 0755);
        write (Path.build_filename (bins, "curl"), """#!/bin/bash
case "${*: -1}" in
    */id) echo abc123 ;;
    *) echo "[$ANSWER{\"type\": \"conclusion\", \"ip\": \"DNS is not leaking.\"}]" ;;
esac
""", 0755);
        var ip = "{\"type\": \"ip\", \"ip\": \"192.0.2.7\", \"country_name\": \"Iceland\", \"asn\": \"AS1\"}, ";
        foreach (var answer in new string[] {ip, ""}) {
            FileUtils.unlink (calls);
            var r = run ({"bash", at ("hypr/scripts/vpncheck.sh")},
                         {"PATH=" + bins + ":/usr/bin", "HOME=" + where, "ANSWER=" + answer}, null, 20);
            var said = read (calls).strip ();
            check (answer != "" ? "vpncheck's notification has your public IP" : "…and no line for it when bash.ws doesn't say it",
                   r.status == 0 && said == ("Protected: VPN up, no DNS leak / " + (answer != "" ? "Exit: 192.0.2.7 (Iceland)" : "")).strip (),
                   "exit %d, said %s".printf (r.status, said));
            check ("…and a VPN with a : in its name by its whole name", "NetworkManager: Work: office (wireguard, wg0)" in r.out_text
                   && !("wlan0" in r.out_text), r.out_text);
        }
    }

    /* setwall IMAGE: the picture's path into rice.toml (~ for home), then rice apply, and
     * the result on stdout. When a step fails, the next one isn't tried, and it says what
     * failed and exits 1: whoever ran it (the picker, the theme maker) goes by that. */
    void setwall_sets () throws Error {
        var where = Path.build_filename (base_dir, "setwall-sets");
        var copy = Path.build_filename (where, "tree");
        var bins = Path.build_filename (where, "bin");
        var home = Path.build_filename (where, "home");
        var calls = Path.build_filename (where, "calls");
        var script = Path.build_filename (copy, "hypr/scripts/setwall.sh");
        write (script, read (at ("hypr/scripts/setwall.sh")), 0755);
        var log = "echo \"$(basename \"$0\") $*\" >> %s\n".printf (calls);
        write (Path.build_filename (bins, "notify-send"), "#!/bin/bash\n" + log, 0755);
        write (Path.build_filename (copy, "bin/rice"), "#!/bin/bash\n" + log + "[[ $1 != set || $# == 3 ]] || echo \"$# words\" >> %s\n".printf (calls)
               + "[ \"$1\" != \"$FAILS\" ]\n", 0755);
        write (Path.build_filename (home, "Pictures/wallpapers/a hill.png"), "");
        write (Path.build_filename (home, "b.png"), "");
        write (home + "body/c.png", "");   // a folder whose name only begins like home's
        var set_hill = "rice set wallpaper.path ~/Pictures/wallpapers/a hill.png";
        // what it's given | which rice command fails | exit status | what it ran | stdout | stderr
        string[,] cases = {
            {"a hill.png", "", "0", set_hill + "\nrice apply", "Set the wallpaper to a hill.png.", ""},
            {home + "/b.png", "", "0", "rice set wallpaper.path ~/b.png\nrice apply", "Set the wallpaper to b.png.", ""},
            {home + "body/c.png", "", "0", "rice set wallpaper.path " + home + "body/c.png\nrice apply", "Set the wallpaper to c.png.", ""},
            {"a hill.png", "set", "1", set_hill + "\nnotify-send -a Wallpaper Couldn't save the wallpaper in rice.toml "
             + "Run setwall in a terminal to see why.", "",
             "setwall: couldn't save the wallpaper in rice.toml. Run setwall in a terminal to see why."},
            {"a hill.png", "apply", "1", set_hill + "\nrice apply\nnotify-send -a Wallpaper The wallpaper is saved, but not on "
             + "screen yet rice apply failed. Run it in a terminal to see why.", "",
             "setwall: the wallpaper is saved, but not on screen yet. rice apply failed. Run it in a terminal to see why."},
            {"gone.png", "", "1", "notify-send -a Wallpaper No such image: gone.png Give its path, or a file name in ~/Pictures/wallpapers.", "",
             "setwall: no such image: gone.png. Give its path, or a file name in ~/Pictures/wallpapers."}};
        string[] names = {"setwall saves a picture from the wallpapers folder by its name, and applies it",
                          "…and one from anywhere by its path, home as ~",
                          "…but not a folder beside home whose name begins the same", "…stops and says so when it can't be saved",
                          "…and when it's saved but can't be shown", "…and changes nothing for a picture that isn't there"};
        for (var i = 0; i < cases.length[0]; i++) {
            FileUtils.unlink (calls);
            var r = run ({"bash", script, cases[i, 0]},
                         {"PATH=" + bins + ":/usr/bin", "HOME=" + home, "LANG=C.UTF-8", "FAILS=" + cases[i, 1]}, "/", 20);
            var ran = read (calls).strip ();
            check (names[i], r.status == int.parse (cases[i, 2]) && ran == cases[i, 3] && r.out_text.strip () == cases[i, 4]
                   && r.err_text.strip () == cases[i, 5],
                   "exit %d, ran %s, said %s%s".printf (r.status, ran, r.out_text, r.err_text));
        }
    }

    /* yes_no, in both its places: Enter takes the default, Ctrl + D is no (as in the
     * programs in Vala), and with no terminal to ask in it's the default. */
    void shell_question () throws Error {
        var script = Environment.find_program_in_path ("script");
        if (script == null) {
            stdout.puts ("# yes_no: script isn't installed\n");
            return;
        }
        var where = Path.build_filename (base_dir, "question");
        string[] wrong = {};
        foreach (var file in new string[] {"tools/term.sh", "arch-install.sh"}) {
            var asks = Path.build_filename (where, "asks");
            write (asks, "set -e; IN=; eval \"$(sed -n '/^tty_there()/p; /^yes_no()/,/^}/p' '%s')\"; if yes_no Sure? y; then echo WENT; else echo STOPPED; fi\n".printf (at (file)));
            string[,] cases = {{"\\n", "WENT"}, {"\\004", "STOPPED"}, {"n\\n", "STOPPED"}, {"y\\n", "WENT"}};
            for (var i = 0; i < cases.length[0]; i++) {
                var said = Path.build_filename (where, "said");
                FileUtils.unlink (said);
                var keys = "n=0; while [ $n -lt 200 ] && ! grep -qF 'Sure?' '%s' 2>/dev/null; do n=$((n+1)); sleep 0.05; done; sleep 0.2; printf '%s'; sleep 0.5"
                           .printf (said, cases[i, 0]);
                var r = run ({"/bin/sh", "-c", "{ %s; } | '%s' -qefc 'bash %s' '%s'".printf (keys, script, asks, said)},
                             {"PATH=/usr/bin:/bin", "SHELL=/bin/bash", "TERM=xterm"}, null, 20);
                if (!(cases[i, 1] in r.out_text))
                    wrong += "%s, %s: %s".printf (file, cases[i, 0], r.out_text.strip ());
            }
            var alone = run ({"setsid", "-w", "bash", asks}, {"PATH=/usr/bin:/bin"}, null, 20);
            if (!("WENT" in alone.out_text) || "/dev/tty" in alone.err_text)   // and bash's own words about it stay out
                wrong += "%s, no terminal: %s".printf (file, (alone.out_text + alone.err_text).strip ());
        }
        check ("a question in the shell: Enter is its default, Ctrl + D is no, in term.sh and arch-install.sh",
               wrong.length == 0, joined (wrong, " | "));
    }

    /* What vpncheck says of a VPN that works, one that leaks, none at all and one that
     * can't be asked about: each line under its step, the count at the end, the exit
     * status, and the notification's urgency. Everything it asks is stood in for. */
    void vpn_report () throws Error {
        var where = Path.build_filename (base_dir, "vpnreport");
        var bins = Path.build_filename (where, "bin");
        var note = Path.build_filename (where, "note");
        write (Path.build_filename (bins, "notify-send"), "#!/bin/bash\necho \"$*\" > %s\n".printf (note), 0755);
        foreach (var name in new string[] {"getent", "hyprctl"})
            write (Path.build_filename (bins, name), "#!/bin/bash\n", 0755);
        // as nmcli's own: only -t gives colons, and -f these three fields
        write (Path.build_filename (bins, "nmcli"), """#!/bin/bash
[ "$1 $2 $3" = "-t -f TYPE,DEVICE,NAME" ] && printf '802-11-wireless:wlan0:Home\nwireguard:wg0:Iceland\n'
""", 0755);
        write (Path.build_filename (bins, "ip"), """#!/bin/bash
if [ "$1" = route ]; then
    case $3 in *:*) dev=$SIX ;; 1.1.1.1) dev=$FOUR ;; *) dev=${FOUR} ;; esac
    [ -n "$dev" ] && echo "$3 dev $dev src 192.0.2.1"
else echo "[{\"ifname\": \"lo\", \"flags\": [\"UP\"]}, {\"ifname\": \"wg1\", \"flags\": [], \"linkinfo\": {\"info_kind\": \"wireguard\"}}$TUNNEL]"; fi
""", 0755);
        write (Path.build_filename (bins, "curl"), """#!/bin/bash
case "${*: -1}" in
    */id) echo "$ID" ;;
    *) echo "$ANSWER" ;;
esac
""", 0755);
        var up = ", {\"ifname\": \"wg0\", \"flags\": [\"UP\"], \"linkinfo\": {\"info_kind\": \"wireguard\"}}";
        var ip = "{\"type\": \"ip\", \"ip\": \"192.0.2.7\", \"country_name\": \"Iceland\", \"asn\": \"AS1\"}";
        var good = "[" + ip + ", {\"type\": \"dns\", \"ip\": \"192.0.2.8\", \"country_name\": \"Ice\\u001bland\", \"asn\": \"AS1\"}, "
                   + "{\"type\": \"conclusion\", \"ip\": \"DNS is not leaking.\"}]";
        var bad = "[" + ip + ", {\"type\": \"dns\", \"ip\": \"198.51.100.9\", \"country_name\": \"Home\", \"asn\": \"AS2\"}, "
                  + "{\"type\": \"conclusion\", \"ip\": \"DNS may be leaking.\"}]";
        string[,] cases = {
            {"works", up, "wg0", "", "abc", good}, {"leaks", up, "wlan0", "wlan0", "abc", bad}, {"none", "", "wlan0", "", "abc", good},
            {"offline", up, "wg0", "wg0", "", ""}, {"empty", up, "wg0", "", "abc", "[]"}, {"no network", up, "wg0", "", "abc",
                "[" + ip + ", {\"type\": \"dns\", \"ip\": \"192.0.2.8\", \"country_name\": \"Iceland\"}]"}, {"an empty network", up, "wg0", "", "abc",
                "[" + ip + ", {\"type\": \"dns\", \"ip\": \"192.0.2.8\", \"country_name\": \"Iceland\", \"asn\": \"\"}]"}, {"no country", up, "wg0", "", "abc",
                "[{\"type\": \"ip\", \"ip\": \"192.0.2.7\", \"asn\": \"AS1\"}, {\"type\": \"dns\", \"ip\": \"192.0.2.8\", \"asn\": \"AS1\"}, "
                + "{\"type\": \"dns\", \"ip\": \"192.0.2.9\"}, {\"type\": \"conclusion\", \"ip\": \"DNS is not leaking.\"}]"},
            {"no network of your own", up, "wg0", "", "abc", "[{\"type\": \"ip\", \"ip\": \"192.0.2.7\"}, {\"type\": \"dns\", \"ip\": \"192.0.2.8\", \"asn\": \"AS1\"}, "
                + "{\"type\": \"conclusion\", \"ip\": \"DNS is not leaking.\"}]"}};
        string[] said = {}, notes = {};
        int[] status = {};
        for (var i = 0; i < cases.length[0]; i++) {
            FileUtils.unlink (note);
            var r = Lib.run ({"bash", at ("hypr/scripts/vpncheck.sh")},
                             {"PATH=" + bins + ":/usr/bin", "HOME=" + where, "LANG=C.UTF-8", "TUNNEL=" + cases[i, 1], "FOUR=" + cases[i, 2],
                              "SIX=" + cases[i, 3], "ID=" + cases[i, 4], "ANSWER=" + cases[i, 5]}, "/", 20, true);
            said += r.out_text;
            status += r.status;
            notes += read (note).strip ();
        }
        // the servers in /etc/resolv.conf are this computer's: their lines are left out
        check ("vpncheck: a VPN that works passes every step, plain in a pipe",
               status[0] == 0 && said[0].has_prefix ("VPN check\n") && "   ok  Tunnel wg0 is up\n" in said[0]
               && "       NetworkManager: Iceland (wireguard, wg0)\n" in said[0]
               && "   ok  IPv4 internet traffic goes through wg0\n" in said[0] && "       IPv6: no route\n" in said[0]
               && "   ok  192.0.2.8  Iceland, AS1\n" in said[0] && "ok  Protected  VPN up, no DNS leak" in said[0]
               && !("wg1" in said[0]) && notes[0].has_prefix ("-a VPN check -u "), said[0] + notes[0]);
        check ("…one that leaks: traffic outside it, a DNS server of another network, each a problem, and exit 1",
               status[1] == 1 && "error:  IPv4 internet traffic goes through wlan0, outside the VPN." in said[1]
               && "error:  IPv6 internet traffic goes through wlan0, outside the VPN." in said[1]
               && "error:  198.51.100.9  Home, AS2  not your VPN's network." in said[1]
               && "error:  bash.ws: DNS may be leaking. Set" in said[1] && "error:  Not safe: 4 problems." in said[1]
               && "-u critical" in notes[1] && "Not safe: 4 problems" in notes[1], said[1] + notes[1]);
        check ("…none at all is a problem",
               status[2] == 1 && "error:  No VPN tunnel is up." in said[2] && "-u critical" in notes[2], said[2] + notes[2]);
        check ("…and so is a leak test that can't be asked: one problem is one",
               status[3] == 1 && "Couldn't reach bash.ws" in said[3] && "Not safe: 1 problem." in said[3], said[3] + notes[3]);
        check ("…a public IP whose network isn't told leaves the DNS servers uncertain, not wrong", status[8] == 0 && "Protected" in said[8]
               && "warning" in said[8] && "can't be compared" in said[8] && !("not your VPN's network" in said[8]), said[8] + notes[8]);
        check ("…and so is an answer with nothing in it: no leak was looked for", status[4] == 1 && !("no DNS leak" in said[4]), said[4] + notes[4]);
        check ("…a DNS server whose network isn't known is named", status[5] == 1 && "error:  192.0.2.8  Iceland  not your" in said[5]
               && status[6] == 1 && "error:  192.0.2.8  Iceland  not your" in said[6], said[5] + said[6]);
        check ("…and one whose country isn't known too, and so is your exit", "   ok  192.0.2.8  AS1\n" in said[7]
               && "error:  192.0.2.9    not your" in said[7] && !("null" in said[7]) && !("null" in notes[7])
               && notes[7].has_suffix ("Exit: 192.0.2.7"), said[7] + notes[7]);
    }

    /* lock.sh: logind is asked first, and hyprlock is started here when nobody does it then;
     * never a second one. lid.sh suspend: only with no other screen. */
    void locking () throws Error {
        var where = Path.build_filename (base_dir, "locking");
        var bins = Path.build_filename (where, "bin");
        var calls = Path.build_filename (where, "calls");
        var locked = Path.build_filename (where, "locked");
        var log = "echo \"$(basename \"$0\") $*\" >> %s\n".printf (calls);
        write (Path.build_filename (bins, "pidof"), "#!/bin/sh\n[ -e %s ]\n".printf (locked), 0755);
        write (Path.build_filename (bins, "sleep"), "#!/bin/sh\n", 0755);
        write (Path.build_filename (bins, "setsid"), "#!/bin/sh\n" + log, 0755);
        write (Path.build_filename (bins, "systemctl"), "#!/bin/sh\n" + log, 0755);
        // hypridle, which hears logind and starts hyprlock, unless it isn't there (IDLE)
        write (Path.build_filename (bins, "loginctl"), "#!/bin/sh\n" + log + "[ -n \"$IDLE\" ] && touch %s\nexit $LOGIND\n".printf (locked), 0755);
        write (Path.build_filename (bins, "hyprctl"), "#!/bin/sh\necho \"$SCREENS\"\n", 0755);
        write (Path.build_filename (where, ".config/hypr/scripts/lock.sh"), "#!/bin/sh\n" + log, 0755);
        // what it says | locked before | logind's answer | hypridle runs | what runs
        string[,] cases = {
            {"lock.sh asks logind, and hypridle locks", "", "0", "1", "loginctl lock-session"},
            {"…locks by itself when nobody hears logind", "", "0", "", "loginctl lock-session\nsetsid -f hyprlock"},
            {"…and when logind refuses", "", "1", "", "loginctl lock-session\nsetsid -f hyprlock"},
            {"…and does nothing when the screen is locked already", "1", "0", "1", ""}
        };
        for (var i = 0; i < cases.length[0]; i++) {
            FileUtils.unlink (calls);
            FileUtils.unlink (locked);
            if (cases[i, 1] != "")
                write (locked, "");
            var r = run ({"sh", at ("hypr/scripts/lock.sh")},
                         {"PATH=" + bins + ":/usr/bin", "LOGIND=" + cases[i, 2], "IDLE=" + cases[i, 3]}, null, 20);
            var ran = read (calls).strip ();
            check (cases[i, 0], r.status == 0 && ran == cases[i, 4], "exit %d, ran %s".printf (r.status, ran));
        }
        string[,] lids = {{"lid.sh suspends with only the laptop's screen", "[{\"name\": \"eDP-1\"}]", "systemctl suspend"},
                          {"…and only locks with another one", "[{\"name\": \"eDP-1\"}, {\"name\": \"DP-1\"}]", "lock.sh"},
                          {"…and when Hyprland doesn't say", "", "lock.sh"}};
        for (var i = 0; i < lids.length[0]; i++) {
            FileUtils.unlink (calls);
            run ({"bash", at ("hypr/scripts/lid.sh"), "suspend"},
                 {"PATH=" + bins + ":/usr/bin", "HOME=" + where, "SCREENS=" + lids[i, 1]}, null, 20);
            check (lids[i, 0], read (calls).strip () == lids[i, 2], read (calls));
        }
    }

    /* The small scripts the app drawer, Settings and Hyprland start: what each runs, with
     * stand-ins that only note it. */
    void small_scripts () throws Error {
        var where = Path.build_filename (base_dir, "small-scripts");
        var bins = Path.build_filename (where, "bin");
        var calls = Path.build_filename (where, "calls");
        var keyboard = Path.build_filename (where, "keyboard");   // there while the on-screen keyboard runs
        var note = "#!/bin/sh\necho \"$(basename \"$0\") $*\" >> %s\n".printf (calls);
        foreach (var name in new string[] {"gsettings", "pkill", "orca"})
            write (Path.build_filename (bins, name), note, 0755);
        write (Path.build_filename (bins, "kitty"), "#!/bin/sh\n{ printf kitty; printf ' <%%s>' \"$@\"; echo; } >> %s\n".printf (calls), 0755);
        // it takes the on-screen keyboard a moment to be there: the first wait for it
        write (Path.build_filename (bins, "sleep"), "#!/bin/sh\n[ -e %s.soon ] && mv %s.soon %s\n".printf (keyboard, keyboard, keyboard), 0755);
        write (Path.build_filename (bins, "squeekboard"), note, 0755);
        write (Path.build_filename (bins, "setsid"), note + "case \"$2\" in squeekboard) touch %s.soon ;; esac\n".printf (keyboard), 0755);
        write (Path.build_filename (bins, "notify-send"), note + "echo \"$ANSWER\"\n", 0755);
        write (Path.build_filename (bins, "pgrep"), "#!/bin/sh\n[ -n \"$RUNS\" ] && echo 77\n", 0755);
        write (Path.build_filename (bins, "ps"), "#!/bin/sh\necho \"  $UP\"\n", 0755);
        write (Path.build_filename (bins, "busctl"), "#!/bin/sh\ncase \"$*\" in *status*) [ -e %s ] ;;\n".printf (keyboard)
               + "*get-property*) echo \"b $SHOWN\" ;;\n*) [ -e %s ] && echo \"busctl $*\" >> %s ;; esac\n".printf (keyboard, calls), 0755);
        write (Path.build_filename (bins, "hyprctl"), "#!/bin/sh\necho '[{\"name\": \"DP-3\", \"make\": \"Dell\", \"model\": \"U27\"},"
               + " {\"name\": \"DP-4\", \"make\": \"\", \"model\": \"\"}]'\n", 0755);
        write (Path.build_filename (where, ".local/bin/rice-settings"), note, 0755);
        var reader = "gsettings set org.gnome.desktop.a11y.applications screen-reader-enabled ";
        var visible = "busctl --user call sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 SetVisible b ";
        var asks = "notify-send -a Displays -i video-display -A open=Display settings ";
        // what it says | the script and its words, one a line | its world | what it runs | its exit
        string[,] cases = {
            {"a11y.sh reader turns the screen reader on", "a11y.sh\nreader", "",
             "gsettings set org.gnome.desktop.interface toolkit-accessibility true\n" + reader + "true\nsetsid -f orca --replace", "0"},
            {"…and off when it runs", "a11y.sh\nreader", "RUNS=1", "pkill -x orca\n" + reader + "false", "0"},
            {"a11y.sh keyboard starts the on-screen keyboard, and shows it", "a11y.sh\nkeyboard", "SHOWN=false",
             "setsid -f squeekboard\n" + visible + "true", "0"},
            {"…shows it again when it's hidden", "a11y.sh\nkeyboard", "SHOWN=false\nKEYBOARD=1", visible + "true", "0"},
            {"…and hides it when it's there", "a11y.sh\nkeyboard", "SHOWN=true\nKEYBOARD=1", visible + "false", "0"},
            {"a11y.sh asked for nothing runs nothing", "a11y.sh", "", "", "2"},
            {"popup.sh opens its command in a kitty window of that class and title, each word whole",
             "popup.sh\nsysmon\nSystem monitor\nbtop\na b", "",
             "kitty <--class> <sysmon> <--title> <System monitor> <-o> <symbol_map=U+F0000-U+F1AF0 Symbols Nerd Font> <-e> <btop> <a b>", "0"},
            {"popup.sh without a command opens nothing", "popup.sh\nsysmon\nSystem monitor", "", "", "2"},
            {"display-notify.sh names the screen, and says the laptop's is off", "display-notify.sh\nadded\nDP-3\noff", "UP=900",
             asks + "Display connected Dell U27 (DP-3). The laptop screen is off while it's connected.", "0"},
            {"…one without a name by its output", "display-notify.sh\nadded\nDP-4\non", "UP=900",
             asks + "Display connected DP-4", "0"},
            {"…one unplugged, with the laptop's screen back", "display-notify.sh\nremoved\nDP-3\non", "UP=900",
             asks + "Display disconnected DP-3. Back to the laptop screen.", "0"},
            {"…and nothing about a laptop's screen on a computer without one", "display-notify.sh\nremoved\nDP-3\nnone", "UP=900",
             asks + "Display disconnected DP-3", "0"},
            {"…nor when it was never off", "display-notify.sh\nremoved\nDP-3\nstill", "UP=900",
             asks + "Display disconnected DP-3", "0"},
            {"…its button opens Settings → Displays", "display-notify.sh\nremoved\nDP-3\noff", "UP=900\nANSWER=open",
             asks + "Display disconnected DP-3\nrice-settings displays", "0"},
            {"…and says nothing in Hyprland's first 30 s, when screens come up late", "display-notify.sh\nadded\nDP-3\noff",
             "UP=29", "", "0"},
            {"display-notify.sh asked for nothing says nothing on the desktop", "display-notify.sh\nadded", "UP=900", "", "2"}
        };
        for (var i = 0; i < cases.length[0]; i++) {
            FileUtils.unlink (calls);
            FileUtils.unlink (keyboard);
            string[] env = {"PATH=" + bins + ":/usr/bin", "HOME=" + where};
            foreach (var e in cases[i, 2].split ("\n"))
                if (e != "")
                    env += e;
            if ("KEYBOARD=1" in env)
                write (keyboard, "");
            var words = cases[i, 1].split ("\n");
            string[] cmd = {"bash", at ("hypr/scripts/" + words[0])};
            foreach (var w in words[1:words.length])
                cmd += w;
            var r = run (cmd, env, null, 20);
            var ran = read (calls).strip ();
            check (cases[i, 0], r.status.to_string () == cases[i, 4] && ran == cases[i, 3]
                   && (r.status != 2 || "usage: " in r.err_text), "exit %d, ran %s".printf (r.status, ran));
        }
        // the program isn't installed: the one notification, and nothing is turned on
        FileUtils.unlink (calls);
        FileUtils.unlink (Path.build_filename (bins, "orca"));
        foreach (var tool in new string[] {"bash", "dirname", "basename"})   // PATH without /usr/bin, where one may be
            FileUtils.symlink (Environment.find_program_in_path (tool), Path.build_filename (bins, tool));
        var r = run ({Path.build_filename (bins, "bash"), at ("hypr/scripts/a11y.sh"), "reader"}, {"PATH=" + bins, "HOME=" + where}, null, 20);
        check ("a11y.sh without its program says which package it needs, and turns nothing on", r.status == 1
               && read (calls).strip () == "notify-send -a Accessibility The screen reader needs the orca package sudo pacman -S orca"
               && "the screen reader needs the orca package" in r.err_text, "exit %d, ran %s".printf (r.status, read (calls)));
        // the boot splash's preview: root's own work isn't tried here, only what it refuses
        r = run ({"bash", at ("plymouth/preview.sh"), "nothing"}, null, null, 20);
        var help = run ({"bash", at ("plymouth/preview.sh"), "--help"}, null, null, 20);
        check ("plymouth/preview.sh: --help is its text, and a word it doesn't know is refused", r.status == 2
               && "usage: " in r.err_text && help.status == 0 && help.out_text.has_prefix ("preview.sh shows the boot splash")
               && !("set -euo" in help.out_text), "exit %d, %d %s".printf (r.status, help.status, help.out_text));
        if (Posix.getuid () != 0) {
            r = run ({"bash", at ("plymouth/preview.sh"), "shutdown"}, null, null, 20);
            check ("plymouth/preview.sh without root changes nothing, and says how to run it",
                   r.status == 1 && "preview.sh shutdown" in r.err_text + r.out_text && "Needs root" in r.err_text + r.out_text,
                   "exit %d %s".printf (r.status, r.err_text));
        }
    }

    /* sysupdate.sh in a terminal: what it says and runs. Its PATH is stand-ins and the few real
     * commands it needs, and nothing else, so aur and sudo are never the real ones. */
    void system_update () throws Error {
        if (!Lib.installed ("script") || !Lib.installed ("jq")) {
            stdout.puts ("# sysupdate.sh: script or jq isn't installed\n");
            return;
        }
        var where = Path.build_filename (base_dir, "sysupdate");
        var bins = Path.build_filename (where, "bin");
        var calls = Path.build_filename (where, "calls");
        var note = "#!/bin/bash\necho \"${0##*/} $*\" >> %s\n".printf (calls);
        DirUtils.create_with_parents (bins, 0755);
        foreach (var tool in new string[] {"bash", "sh", "env", "dirname", "readlink", "rm", "mktemp", "date", "cat", "tail", "head", "sed",
                                           "tr", "jq", "column", "stty", "tee", "mkdir", "wc", "grep", "cut", "sleep", "flock", "true"})
            if (Lib.installed (tool))
                FileUtils.symlink (Environment.find_program_in_path (tool), Path.build_filename (bins, tool));
        write (Path.build_filename (bins, "tty"), "#!/bin/bash\necho /dev/pts/9\n", 0755);
        write (Path.build_filename (bins, "uname"), "#!/bin/bash\necho \"$KERNEL\"\n", 0755);
        foreach (var name in new string[] {"notify-send", "setsid"})
            write (Path.build_filename (bins, name), note, 0755);
        // the bar's list, as `updates check` leaves it
        var updates = Path.build_filename (where, ".config/bin/updates");
        write (updates, note + "flock -n '%s/rice-updates.lock' true || echo 'in the way' >> %s\necho looked\n".printf (where, calls), 0755);
        var aur = Path.build_filename (where, ".config/bin/aur");
        DirUtils.create_with_parents (Path.build_filename (where, ".config/hypr"), 0755);
        var list = Path.build_filename (where, "cache/rice/updates.json");
        const string NONE = "{\"time\": 9999999999, \"repo\": [], \"aur\": [], \"errors\": []}";
        const string TWO = "{\"time\": 9999999999, \"repo\": [{\"name\": \"linux\", \"old\": \"6.1\", \"new\": \"6.2\", \"src\": \"repo\"}], "
                           + "\"aur\": [{\"name\": \"yay\", \"old\": \"1\", \"new\": \"2\", \"src\": \"aur\"}], \"errors\": []}";
        const string ONE = "{\"time\": 9999999999, \"repo\": [{\"name\": \"linux\", \"old\": \"6.1\", \"new\": \"6.2\", \"src\": \"repo\"}], \"aur\": [], \"errors\": []}";
        const string TROUBLE = "{\"time\": 9999999999, \"repo\": [], \"aur\": [], \"errors\": [\"no network\"]}";
        // what it says | the list | the keys | pacman's exit, aur's | the kernel's modules are there | says | not | exit | runs after the look
        string[,] cases = {
            {"nothing to update: it says so, and asks nothing", NONE, "x", "00", "yes", "Up to date", "Update now?", "0", ""},
            {"a list from an earlier check isn't up to date: it says so, and asks", NONE.replace ("9999999999", "1000"), "n\n", "00", "yes",
             "This check got no answer", "Up to date", "0", ""},
            {"a list that can't be read isn't up to date either", "{\"time\": 99", "n\n", "00", "yes",
             "The list of updates can't be read", "Up to date", "0", ""},
            {"…and it doesn't say so after the update: the AUR's part was never looked at", "{\"time\": 99", "y\nx", "00", "yes",
             "Arch's packages are up to date", "Up to date", "0",
             "sudo pacman -Syu|notify-send -a System update -i system-software-update Arch's packages are up to date The AUR's couldn't all be checked.|setsid -f %s check"},
            {"…but it does when only Arch's part wasn't known: pacman has updated that", NONE.replace ("[]}", "[\"couldn't check the official repos\"]}"),
             "y\nx", "00", "yes", "Up to date", "Arch's packages", "0",
             "sudo pacman -Syu|notify-send -a System update -i system-software-update The system is up to date|setsid -f %s check"},
            {"it says what's there, asks, then pacman updates, and aur after it", TWO, "y\nx", "00", "yes", "1 from the repos, 1 from the AUR", "Reboot", "0",
             "sudo pacman -Syu|aur yay|notify-send -a System update -i system-software-update The system is up to date|"
             + "setsid -f %s check"},
            {"…a no runs nothing", TWO, "n\n", "00", "yes", "Update now?", "Up to date", "0", ""},
            {"…and a yes typed before the question isn't one", TWO, "early", "00", "yes", "Update now?", "Up to date", "0", ""},
            {"…a new kernel asks for a restart", TWO, "y\nx", "00", "", "Reboot to use the new kernel", "didn't finish", "0",
             "sudo pacman -Syu|aur yay|notify-send -a System update -i system-reboot The update is done Reboot to use the new kernel.|setsid -f %s check"},
            {"…and one that fails is said, with exit 1, and aur waits", TWO, "y\nx", "30", "yes", "The update didn't finish", "Up to date", "1",
             "sudo pacman -Syu|notify-send -a System update -i dialog-error The update didn't finish Its window says why.|setsid -f %s check"},
            {"a list that couldn't be read isn't up to date: why, and it asks", TROUBLE, "n\n", "00", "yes", "No network", "Up to date", "0", ""},
            {"…and when aur leaves one out, that's said, with exit 1", TWO, "y\nx", "01", "yes", "Not every AUR package is updated", "didn't finish", "1",
             "sudo pacman -Syu|aur yay|notify-send -a System update -i dialog-warning Not every AUR package is updated Its window says why.|setsid -f %s check"},
            {"nothing from the AUR: aur isn't run", ONE, "y\nx", "00", "yes", "1 from the repos, 0 from the AUR", "Reboot", "0",
             "sudo pacman -Syu|notify-send -a System update -i system-software-update The system is up to date|setsid -f %s check"}
        };
        var system = Posix.utsname ();
        string kernel = system.release;   // its own copy: read inside a ? b : c, it would point at a freed one
        var modules = FileUtils.test ("/usr/lib/modules/" + kernel, FileTest.IS_DIR);
        for (var i = 0; i < cases.length[0]; i++) {
            if (cases[i, 4] == "yes" && !modules && "pacman" in cases[i, 8] && cases[i, 3].has_prefix ("0")) {
                stdout.puts ("# sysupdate.sh: no modules of the running kernel here, so an update without a restart isn't checked\n");
                continue;
            }
            write (list, cases[i, 1]);
            write (Path.build_filename (bins, "sudo"), note + "exit %s\n".printf (cases[i, 3].substring (0, 1)), 0755);
            write (aur, note + "exit %s\n".printf (cases[i, 3].substring (1)), 0755);
            FileUtils.unlink (calls);
            if (i == 0) {   // the bar's own check runs while this one begins
                string[] busy = {Environment.find_program_in_path ("flock"), where + "/rice-updates.lock", "sh", "-c",
                                 // until the script is there, and a moment more
                                 @"n=0; until grep -qs 'System update' '$where/said' || [ $$n = 200 ]; do sleep 0.05; n=$$((n + 1)); done; sleep 0.7"};
                Process.spawn_async (null, busy, null, 0, null, null);
                Thread.usleep (200000);
            }
            var keys = Path.build_filename (where, "keys");
            // an answer once its question is up: what's typed before it doesn't count
            var said = Path.build_filename (where, "said");
            FileUtils.unlink (said);
            FileUtils.unlink (said + ".closed");
            write (keys, "#!/bin/bash\n" + (cases[i, 2] == "early" ? "printf 'y\\n'\n" : "") + "for k in %s; do w='[Y/n]: '; [[ $k == x ]] && w='Press any key'; n=0; while ((n++ < 200)) && ! grep -qF \"$w\" '%s' 2>/dev/null; do sleep 0.05; done; sleep 0.3; printf '%%b' \"$k\"; done; n=0; while ((n++ < 100)) && [[ ! -e '%s.closed' ]]; do sleep 0.05; done\n".printf (
                cases[i, 2] == "x" ? "x" : cases[i, 2] in new string[] {"n\n", "early"} ? "'n\\n'" : "'y\\n' x", said, said), 0755);
            string[] env = {"PATH=" + bins, "HOME=" + where, "XDG_CACHE_HOME=" + where + "/cache", "XDG_STATE_HOME=" + where,
                            "TMPDIR=" + where, "XDG_RUNTIME_DIR=" + where, "TERM=xterm-256color", "LC_ALL=C.UTF-8",
                            "KERNEL=" + (cases[i, 4] == "yes" ? kernel : "0-not-there")};
            var r = run ({"/bin/sh", "-c", "'%s' | { '%s' -qefc 'bash %s' '%s'; s=$?; : > '%s.closed'; exit $s; }".printf (
                             keys, Environment.find_program_in_path ("script"), at ("hypr/scripts/sysupdate.sh"), said, said)},
                         with ({"SHELL=" + bins + "/bash"}, env), null, 30);
            var ran = joined (Lib.lines_of (read (calls)), "|");
            var want = "updates check" + (cases[i, 8] != "" ? "|" + cases[i, 8].replace ("%s", where + "/.config/hypr/../bin/updates") : "");
            check ("sysupdate.sh: " + cases[i, 0], cases[i, 5] in r.out_text && !(cases[i, 6] in r.out_text) && ran == want
                   && r.status.to_string () == cases[i, 7], "exit %d, ran %s; %s".printf (r.status, ran, tail_of (r.out_text, 300)));
        }
        string[] left = {};
        foreach (var f in under (where))
            if ("hyppuccin-live." in f)
                left += f;
        check ("sysupdate.sh leaves no scratch file behind", left.length == 0, joined (left));
        // a key pressed while pacman runs isn't the one that closes the window
        write (list, ONE);
        write (Path.build_filename (bins, "sudo"), "#!/bin/bash\nsleep 1\n", 0755);
        var seen = Path.build_filename (where, "said");
        FileUtils.unlink (seen);
        write (Path.build_filename (where, "keys"), ("#!/bin/bash\nup() { n=0; while ((n++ < 200)) && ! grep -qF \"$1\" '%s' 2>/dev/null; do sleep 0.05; done; sleep 0.3; }\n"
               + "up '[Y/n]: '; printf 'y\\n'; sleep 0.3; printf x; up 'Press any key'; [ -e '%s/closed' ] || : > '%s/stayed'; printf x; sleep 2\n").printf (seen, where, where), 0755);
        run ({"/bin/sh", "-c", "'%s/keys' | '%s' -qefc 'bash %s; : > %s/closed' '%s'".printf (where, Environment.find_program_in_path ("script"),
                                                                                    at ("hypr/scripts/sysupdate.sh"), where, seen)},
             with ({"SHELL=" + bins + "/bash", "PATH=" + bins, "HOME=" + where, "XDG_CACHE_HOME=" + where + "/cache", "XDG_STATE_HOME=" + where,
                    "TMPDIR=" + where, "TERM=xterm-256color", "LC_ALL=C.UTF-8", "KERNEL=" + kernel}, {}), null, 30);
        check ("sysupdate.sh: a key pressed during the update doesn't close the window on what it says",
               FileUtils.test (where + "/stayed", FileTest.EXISTS), read (seen));
    }

    /* The lock screen's line at the bottom, run as hyprlock runs it, with a stand-in nmcli
     * (which escapes a : unless it's told not to) and battery. */
    void lock_status () throws Error {
        var where = Path.build_filename (base_dir, "lock");
        var bins = Path.build_filename (where, "bin");
        write (Path.build_filename (bins, "nmcli"), """#!/bin/bash
[[ "$*" == *"-e no"* ]] && echo "802-11-wireless:Tea & Co: Bar" || echo '802-11-wireless:Tea & Co\: Bar'
""", 0755);
        var line = "";
        foreach (var l in Lib.lines_of (read (at ("hypr/hyprlock.conf"))))
            if ("cmd[update:5000]" in l)
                line = l.substring (l.index_of ("cmd[update:5000]") + 16).replace ("##", "#").replace ("\\{", "{").replace ("\\}", "}")   // as hyprlang hands it over
                        .replace ("/sys/class/power_supply", where);
        string[,] cases = {{"8", "Discharging", "red", "F008E"}, {"20", "Discharging", "yellow", "F007B"},
                           {"64", "Discharging", "teal", "F007F"}, {"100", "Discharging", "teal", "F0079"},
                           {"8", "Charging", "green", "F0084"}, {"80", "Not charging", "green", "F06A5"}};
        var colours = new KeyFile ();
        colours.load_from_file (at ("desktop/theme.ini"), KeyFileFlags.NONE);
        string[] off = {};
        var network = "";
        for (var i = 0; i < cases.length[0]; i++) {
            write (Path.build_filename (where, "BAT0/capacity"), cases[i, 0] + "\n");
            write (Path.build_filename (where, "BAT0/status"), cases[i, 1] + "\n");
            var said = run ({"sh", "-c", line}, {"PATH=" + bins + ":/usr/bin"}, null, 20).out_text;
            var glyph = ((unichar) long.parse (cases[i, 3], 16)).to_string ();
            network = said;
            if (!(@">$glyph</span>  <span" in said && @">$(cases[i, 0])%<" in said
                  && "foreground='%s'>%s".printf (colours.get_string ("colors", cases[i, 2]), glyph) in said))
                off += @"$(cases[i, 0])% $(cases[i, 1]): $said";
        }
        write (Path.build_filename (where, "BAT0/capacity"), "100\n");
        write (Path.build_filename (where, "BAT0/status"), "Full\n");
        write (Path.build_filename (where, "BAT1/capacity"), "20\n");
        write (Path.build_filename (where, "BAT1/status"), "Discharging\n");
        var two = run ({"sh", "-c", line}, {"PATH=" + bins + ":/usr/bin"}, null, 20).out_text;
        check ("the lock screen counts two batteries as one, and it's the one that drains that tells", ">60%<" in two
               && @">$(((unichar) 0xF007F).to_string ())</span>" in two, two);
        check ("the lock screen's battery follows its level and its charger, as the bar's does", off.length == 0,
               joined (off, " | "));
        write (Path.build_filename (where, "BAT0/energy_now"), "24000000\n");
        write (Path.build_filename (where, "BAT0/energy_full"), "24000000\n");
        write (Path.build_filename (where, "BAT1/energy_now"), "9600000\n");
        write (Path.build_filename (where, "BAT1/energy_full"), "48000000\n");
        write (Path.build_filename (where, "BAT0/status"), "Unknown\n");
        write (Path.build_filename (where, "BAT1/status"), "Unknown\n");
        write (Path.build_filename (where, "AC/online"), "1\n");
        write (Path.build_filename (bins, "nmcli"), "#!/bin/bash\necho '802-11-wireless:Café Zürich & Söhne <5 GHz> upstairs'\n", 0755);
        two = run ({"sh", "-c", line}, {"PATH=" + bins + ":/usr/bin"}, null, 20).out_text;
        check ("…by how much is in each, as the bar does, and one that says nothing on the charger is plugged in", ">47%<" in two
               && @">$(((unichar) 0xF06A5).to_string ())</span>" in two, two);
        check ("the lock screen cuts a long network name to fit its pill", "  Café Zürich &amp; Söhne…  " in two, two);
        check ("the lock screen names a network as it is, with a : or an & in it", "  Tea &amp; Co: Bar " in network, network);
    }

    /* tmux's status line in a folder whose name is a command to a shell that isn't told
     * it's a name: the branch shows, and nothing in the name runs. */
    void tmux_git () throws Error {
        var dir = Path.build_filename (base_dir, "tmux-git");
        var ran = Path.build_filename (dir, "ran");
        var folder = Path.build_filename (dir, "it's; touch $RAN; echo 'x");
        DirUtils.create_with_parents (folder, 0755);
        run ({"git", "-C", folder, "init", "-q", "-b", "a-branch"});
        MatchInfo m;
        var conf = read (at ("tmux/tmux.conf"));
        var found = /^set -g @git .*$/m.match (conf, 0, out m);
        check ("tmux.conf's @git is where the check looks", found);
        if (!found)
            return;
        write (Path.build_filename (dir, "git.conf"), m.fetch (0) + "\nset -g status-interval 1\n"
               + "set -g status-right-length 200\nset -g status-right \"#{E:@git}\"\n");
        // tmux asks git only while its status line is on a terminal, so script gives it one
        write (Path.build_filename (dir, "attach.sh"), "cd \"$FOLDER\"\nexec tmux -S ../s -f ../git.conf new-session 'sleep 20'\n");
        var env = with (Environ.get (), {"RAN=" + ran, "FOLDER=" + folder, "SHELL=/bin/sh", "TERM=xterm-256color"});
        env = Environ.unset_variable (env, "TMUX");
        var screen = Path.build_filename (dir, "screen");
        Pid pid;
        Process.spawn_async (dir, {"script", "-qfc", "stty cols 200 rows 10; sh attach.sh", screen}, env,
                             SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.DO_NOT_REAP_CHILD, null, out pid);
        var said = false;
        // it ends as soon as the branch shows: a busy computer only takes longer
        for (var end = get_monotonic_time () + 15 * TimeSpan.SECOND; !said && get_monotonic_time () < end;) {
            Thread.usleep (50000);
            said = FileUtils.test (screen, FileTest.EXISTS) && "a-branch" in read (screen);
        }
        run ({"sh", "-c", "cd \"$FOLDER\" && tmux -S ../s kill-server"}, env, null, 10);
        int status;
        Posix.waitpid ((Posix.pid_t) pid, out status, 0);
        Process.close_pid (pid);
        check ("tmux: the status line names the branch in a folder with any name, and runs nothing in it",
               said && !FileUtils.test (ran, FileTest.EXISTS),
               FileUtils.test (ran, FileTest.EXISTS) ? "it ran the folder's name" : "no branch on the status line");
    }

    /* $EDITOR in fish: Neovim's where none is set, and a person's own stays. */
    void editor () throws Error {
        var bins = Path.build_filename (base_dir, "editor-bin");
        DirUtils.create_with_parents (bins, 0755);
        foreach (var one in new string[] {"fish", "nvim"})   // an nvim that's there, whatever this computer has
            FileUtils.symlink (one == "nvim" ? "/bin/true" : Environment.find_program_in_path (one), Path.build_filename (bins, one));
        string[] said = {};
        foreach (var own in new string[] {"", "nano"}) {
            string[] env = {"PATH=" + bins, "HOME=" + bins, "LANG=C.UTF-8"};
            if (own != "")
                env += "EDITOR=" + own;
            said += run ({"fish", "--no-config", "-c", "source $argv[1]; echo $EDITOR", at ("fish/conf.d/hyppuccin.fish")}, env, null, 10).out_text.strip ();
        }
        check ("fish: the editor other programs open is Neovim, unless you set one", said[0] == "nvim" && said[1] == "nano", joined (said));
    }

    /* Selected text is accent_bg in the terminal's programs too (DESIGN.md → Colour). */
    void selected_text () throws Error {
        string[] off = {};
        string[,] lines = {{"kitty/theme.conf.tmpl", "^selection_background\\s+\\{\\{ c\\.accent_bg \\}\\}"},
                           {"fish/theme.fish.tmpl", "^set -g fish_color_selection --background=\\{\\{ c\\.accent_bg\\.hex \\}\\}"},
                           {"tmux/theme.conf.tmpl", "^set -g copy-mode-selection-style\\s+\"bg=\\{\\{ c\\.accent_bg \\}\\}"}};
        for (var i = 0; i < lines.length[0]; i++)
            if (!search (lines[i, 1], read (at (lines[i, 0])), M))
                off += lines[i, 0];
        check ("selected text is accent_bg in kitty, fish and tmux", off.length == 0, joined (off));
    }

    /* A headless Neovim with a copy of nvim/ as its config: a resize keeps the tab in use
     * (:tabdo ended on the last one). */
    void nvim_fixes () throws Error {
        var cfg = Path.build_filename (base_dir, "nvim-fixes");
        Lib.copy_tree (at ("nvim"), Path.build_filename (cfg, "nvim"), {"lazy-lock.json"});
        var script = Path.build_filename (cfg, "fixes.lua");
        write (script, """
vim.opt.rtp:prepend(vim.fn.stdpath("config"))
require("hyppuccin.autocmds")
local out = {}
vim.cmd("tabnew | vsplit | vertical resize 12 | tabnew | tabfirst")
local function apart()   -- how far from even the second tab's splits are
  local wins = vim.api.nvim_tabpage_list_wins(vim.api.nvim_list_tabpages()[2])
  return math.abs(vim.api.nvim_win_get_width(wins[1]) - vim.api.nvim_win_get_width(wins[2]))
end
out.before = apart()
vim.api.nvim_exec_autocmds("VimResized", {})
out.after = apart()
out.tab = vim.fn.tabpagenr()
io.stdout:write(vim.json.encode(out))
""");
        var env = with (Environ.get (), {"XDG_CONFIG_HOME=" + cfg,
                                         "XDG_STATE_HOME=" + Path.build_filename (base_dir, "nvim-state"),
                                         "XDG_DATA_HOME=" + Path.build_filename (base_dir, "nvim-data")});
        var r = run ({"nvim", "--headless", "--clean", "-l", script}, env, null, 20);
        int64 tab = -1, before = -1, after = -1;
        string got = r.out_text.strip ();
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (r.out_text);
            var o = parser.get_root ().get_object ();
            tab = o.get_int_member ("tab");
            before = o.get_int_member ("before");
            after = o.get_int_member ("after");
        } catch (Error e) {
            got = "error: " + tail_of ((r.out_text + r.err_text).strip (), 300);
        }
        check ("Neovim: a resize evens out every tab's splits and stays on the tab in use",
               tab == 1 && before > 1 && (after == 0 || after == 1), got);
    }

    /* More of Neovim, each found by a refactor: one script tries them in a headless Neovim
     * with a copy of nvim/ as its config, a stand-in bin/rice beside it, and stand-ins for
     * the plugins asked for (none is installed here), and says what it saw of each. */
    void nvim_pieces () throws Error {
        var root = Path.build_filename (base_dir, "nvim-pieces");
        Lib.copy_tree (at ("nvim"), Path.build_filename (root, "nvim"), {"lazy-lock.json"});
        Lib.copy_tree (at ("themes"), Path.build_filename (root, "themes"), {});
        write (Path.build_filename (root, "rice.toml"), "theme = \"catppuccin-mocha\"\n");
        write (Path.build_filename (root, "bin/rice"), "#!/bin/sh\necho \"rice $*\"\n", 0755);
        FileUtils.symlink (Path.build_filename (root, "themes/catppuccin-mocha.toml"), Path.build_filename (root, "themes/linked.toml"));
        write (Path.build_filename (root, "work/a.md"), "# A\n- [ ] one\n- [x] two\n- [1](address)\n");
        write (Path.build_filename (root, "work/a.lua"), "local x = 1\n");
        mkdir (Path.build_filename (root, "data/nvim/lazy/lazy.nvim"));   // there, so init.lua fetches nothing
        var script = Path.build_filename (root, "pieces.lua");
        write (script, """
vim.opt.rtp:prepend(vim.fn.stdpath("config"))
vim.cmd("filetype on")
local work = vim.fs.dirname(vim.fn.stdpath("config")) .. "/work"
vim.cmd.cd(work)
local out = {}
local function try(name, fn)
  local ok, got = pcall(fn)
  out[name] = type(got) == "string" and got or vim.inspect(got)
end
package.loaded["nvim-tree.api"] = { tree = { open = function() end } }
local lazy
package.loaded["lazy"] = { setup = function(_, opts) lazy = opts end }
vim.cmd.source(vim.fn.stdpath("config") .. "/init.lua")
local line = require("hyppuccin.statusline")

try("prose", function()
  vim.cmd("edit a.md")
  local prose = vim.wo.wrap and vim.wo.conceallevel > 0
  vim.cmd("edit a.lua")
  return ("%s, then %s %d"):format(prose, vim.wo.wrap, vim.wo.conceallevel)
end)
try("yank", function()
  vim.cmd("messages clear | normal! yy")
  return vim.fn.execute("messages")
end)
try("key", function()
  local keys, before = require("hyppuccin.shortcuts"), {}
  for _, k in ipairs({ "]b", "grn", "gx" }) do before[k] = vim.fn.maparg(k, "n", false, true).desc or "none" end
  local rows = {}
  for k in pairs(before) do rows[#rows + 1] = { lhs = k, cmd = "Cheatsheet", desc = "x", shown = k } end
  rows[#rows + 1] = { lhs = "]b", cmd = "Themes", desc = "x", shown = "]b" }
  keys.apply(rows)
  local ours = vim.fn.maparg("]b", "n")
  keys.apply({})
  local off = {}
  for k, was in pairs(before) do
    if was == "none" or (vim.fn.maparg(k, "n", false, true).desc or "none") ~= was then off[#off + 1] = k end
  end
  return ours .. " " .. table.concat(off, " ")
end)
try("rice", function()
  local _, said = require("hyppuccin.rice").run({ "set", "nvim.theme", "panda" })
  return said
end)
try("linked", function() return vim.tbl_contains(require("hyppuccin.rice").theme_names(), "linked") end)
try("todos", function()
  vim.cmd("edit a.md")
  return line.render():match("%d+/%d+")
end)
try("progress", function()
  local status = vim.lsp.status
  vim.lsp.status = function() return ("a"):rep(59) .. "\u{e9}\u{e9}" end
  local said = line.render():match(("a"):rep(59) .. "[^%%]*")
  vim.lsp.status = status
  return said == ("a"):rep(59) .. "\u{e9}"
end)
try("top", function()
  vim.cmd.cd("/")
  local said = line.render()
  vim.cmd.cd(work)
  return said:match("HyStatus#(/) ")
end)
try("tree", function()
  vim.cmd("silent! only | edit a.lua | topleft vnew")
  vim.bo.filetype = "NvimTree"
  local seen = {}
  for _, c in ipairs({ "Cheatsheet", "Dashboard" }) do
    vim.cmd("1wincmd w")
    vim.cmd("2wincmd w | 1wincmd w")
    vim.cmd(c)
    seen[#seen + 1] = vim.bo[vim.fn.winbufnr(1)].filetype .. "+" .. vim.bo[vim.fn.winbufnr(2)].filetype
  end
  return table.concat(seen, " ")
end)
try("split", function()
  vim.cmd("silent! only | enew | vsplit | Dashboard")
  return vim.fn.winnr("$")
end)
try("narrow", function()
  vim.o.columns = 100
  vim.cmd("silent! only | enew | Cheatsheet")
  local win = vim.api.nvim_get_current_win()
  vim.cmd("vsplit | enew")
  local fits = {}
  for _, w in ipairs({ 60, 32 }) do
    vim.api.nvim_win_set_width(win, w)
    vim.api.nvim_exec_autocmds("WinResized", {}) -- with the other window in use
    local rows = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 4, -1, false)
    local widest = 0
    for _, l in ipairs(rows) do widest = math.max(widest, vim.fn.strdisplaywidth(l)) end
    fits[#fits + 1] = tostring(#rows > 40 and widest <= w)
  end
  return table.concat(fits, " ")
end)
try("roles", function()
  local c = setmetatable({}, { __index = function(_, role) return role end })
  local g = require("hyppuccin.highlights").groups(c, { transparent = false, mix = function(a) return a end })
  local want = {
    Visual = { "bg", "accent_bg" }, TelescopeMultiSelection = { "bg", "accent_bg" },
    PmenuSel = { "bg", "selection" }, TelescopeSelection = { "bg", "selection" }, NvimTreeCursorLine = { "bg", "selection" },
    HyDashSelected = { "bg", "selection" }, BlinkCmpMenuSelection = { "bg", "selection" },
    ErrorMsg = { "fg", "red" }, Error = { "fg", "red" }, DiagnosticError = { "fg", "red" }, DiagnosticWarn = { "fg", "yellow" },
    DiagnosticInfo = { "fg", "teal" }, DiagnosticHint = { "fg", "teal" },
    FloatBorder = { "fg", "border_hi" }, PmenuBorder = { "fg", "border_hi" }, TelescopeBorder = { "fg", "border_hi" },
    BlinkCmpMenuBorder = { "fg", "border_hi" }, BlinkCmpDocBorder = { "fg", "border_hi" },
    BlinkCmpSignatureHelpBorder = { "fg", "border_hi" }, WinSeparator = { "fg", "border" },
  }
  local off = {}
  for name, w in pairs(want) do
    local got = (g[name] or {})[w[1]]
    if got ~= w[2] then off[#off + 1] = name .. " " .. tostring(got) end
  end
  table.sort(off)
  return table.concat(off, ", ")
end)
-- the glyphs lazy.nvim and render-markdown bring from other sets
try("glyphs", function()
  local off = {}
  local function look(where, icons, names)
    for _, n in ipairs(names) do
      local i = icons and icons[n]
      i = type(i) == "table" and (i.icon or table.concat(i)) or i
      if not i or vim.fn.char2nr(i) < 0xF0000 then off[#off + 1] = where .. " " .. n end
    end
  end
  look("lazy.nvim's", lazy.ui.icons, { "cmd", "config", "debug", "event", "favorite", "ft", "init", "import", "keys", "lazy",
    "loaded", "not_loaded", "plugin", "runtime", "require", "source", "start", "task", "list" })
  for _, p in ipairs(require("hyppuccin.plugins")) do
    if p[1]:find("render-markdown", 1, true) then
      look("render-markdown's", (p.opts.link or {}).custom, { "apple", "hackernews", "microsoft", "neovim", "steam", "twitter", "x" })
    end
  end
  return table.concat(off, ", ")
end)
-- the theme picker, with a Telescope that only keeps what it's given
try("picker", function()
  local given
  local any = setmetatable({}, { __index = function() return function() return {} end end })
  for _, m in ipairs({ "finders", "previewers", "actions", "actions.state", "pickers.entry_display" }) do
    package.loaded["telescope." .. m] = any
  end
  package.loaded["telescope.config"] = { values = any }
  package.loaded["telescope.pickers"] = { new = function(_, opts) given = opts return { find = function() end } end }
  vim.cmd("Themes")
  return vim.tbl_get(given, "layout_config", "horizontal", "preview_cutoff")
end)
io.stdout:write("\nPIECES" .. vim.json.encode(out) .. "\n")
""");
        var env = with (Environ.get (), {"XDG_CONFIG_HOME=" + root,
                                         "XDG_STATE_HOME=" + Path.build_filename (root, "state"),
                                         "XDG_CACHE_HOME=" + Path.build_filename (root, "cache"),
                                         "XDG_DATA_HOME=" + Path.build_filename (root, "data")});
        var r = run ({"nvim", "--headless", "--clean", "-l", script}, env, null, 30);
        var o = new Json.Object ();
        var said = r.out_text + r.err_text;
        MatchInfo m;
        if (re ("^PIECES(\\{.*\\})$", M).match (r.out_text, 0, out m)) {
            var parser = new Json.Parser ();
            parser.load_from_data (m.fetch (1));
            o = parser.get_root ().get_object ();
        }
        string[,] want = {
            {"prose", "true, then false 0", "Neovim: Markdown wraps and hides its marks, and the next file in the window doesn't"},
            {"yank", "", "Neovim: copying says nothing (no call Neovim is taking away)"},
            {"key", "<Cmd>Themes<CR> ", "Neovim: a key you gave a command does its own job again once you take it off"},
            {"rice", "rice set nvim.theme panda", "Neovim: the theme picker saves with bin/rice"},
            {"linked", "true", "Neovim: the theme picker has every theme rice theme lists, a linked one too"},
            {"todos", "1/2", "Neovim: the statusline counts todos, and no link"},
            {"progress", "true", "Neovim: a long progress line is cut between two letters, not inside one"},
            {"top", "/", "Neovim: the statusline names the top folder, /"},
            {"tree", "NvimTree+hycheatsheet NvimTree+hydashboard", "Neovim: from the file tree, the cheatsheet and the dashboard open beside it"},
            {"split", "2", "Neovim: the dashboard leaves the other window open"},
            {"narrow", "true true", "Neovim: the cheatsheet follows its window's width, its keys in sight in a narrow one"},
            {"roles", "", "Neovim: selected text, chosen rows, errors and edges have their roles (Colour)"},
            {"glyphs", "", "Neovim: its plugins' own glyphs are Material Design (Icons)"},
            {"picker", "1", "Neovim: the theme picker shows a theme as you move in a narrow window too"}
        };
        for (var i = 0; i < want.length[0]; i++) {
            var got = o.has_member (want[i, 0]) ? o.get_string_member (want[i, 0]) : "no answer: " + tail_of (said.strip (), 300);
            check (want[i, 2], got == want[i, 1], got);
        }
    }

    /* A glyph as Vala spells it (Kit.glyph (0xF038A), (unichar) 0xF038A, its UTF-8 bytes
     * "\xf3\xb0\x8e\x8a", a \U escape): four groups, one of them set; glyph_of reads it. */
    const string GLYPH = "(?:Kit\\.glyph\\s*\\(\\s*0x([0-9A-Fa-f]{4,5})\\s*\\)|\\(\\s*unichar\\s*\\)\\s*0x([0-9A-Fa-f]{4,5})"
                         + "|\"((?:\\\\x[0-9A-Fa-f]{2}){3,4})\"|\"\\\\U000([0-9A-Fa-f]{5})\")";

    /* The glyph in groups first … first + 3 → its code ("F038A"). */
    string glyph_of (MatchInfo m, int first) {
        for (var i = first; i < first + 4; i++) {
            var g = m.fetch (i);
            if (g == null || g == "")
                continue;
            if (i == first + 2) {   // UTF-8 bytes
                var bytes = new uint8[g.length / 4 + 1];
                var n = 0;
                for (var k = 0; k + 3 < g.length; k += 4)
                    bytes[n++] = (uint8) int64.parse (g.substring (k + 2, 2), 16);
                bytes[n] = 0;
                var s = (string) bytes;
                return s.validate () && s.char_count () == 1 ? "%X".printf (s.get_char ()) : g;
            }
            return g.up ();
        }
        return "";
    }

    /* Settings → Sound showed a muted app with another glyph than the audio drawer. */
    void muted_glyph () {
        string[] drawer = {}, settings = {};
        MatchInfo m;
        var panel = read (at ("desktop/audiopanel.vala"));
        for (re ("\"set-sink-input-mute\".*?" + GLYPH, S).match (panel, 0, out m); m.matches (); next (m))
            drawer += glyph_of (m, 1);
        var sound = read (at ("settings/pages/sound.vala"));
        for (re ("\"app\",\\s*" + GLYPH + ",\\s*" + GLYPH).match (sound, 0, out m); m.matches (); next (m))
            settings += glyph_of (m, 5);
        check ("a muted app has the same glyph in Settings → Sound as in the audio drawer",
               drawer.length > 0 && joined (drawer) == joined (settings),
               "drawer: %s, Settings: %s".printf (joined (drawer), joined (settings)));
    }

    /* Each bug a refactor fixed that no part's own checks took, with a check that fails if
     * it comes back (health after boot: data2-test; drawers on a scaled screen and their
     * speed: kit-test; About's disks: tools3-test; the zombies a reload left: desktop-test). */
    void fixed_bugs () throws Error {
        string[] left = {};
        setwall_picker ();
        setwall_sets ();
        vpn_exit ();
        shell_question ();
        vpn_report ();
        lock_status ();
        locking ();
        small_scripts ();
        system_update ();
        if (Lib.installed ("nvim")) {
            nvim_fixes ();
            nvim_pieces ();
        } else {
            left += "Neovim";
        }
        if (Lib.installed ("tmux") && Lib.installed ("git") && Lib.installed ("script"))
            tmux_git ();
        else
            left += "tmux";
        if (Lib.installed ("fish"))
            editor ();
        else
            left += "fish";
        selected_text ();
        muted_glyph ();
        stdout.printf ("SUMMARY setwall, vpncheck, locking, small scripts, sysupdate, Neovim, tmux, the editor, selected text, muted glyph%s\n",
                       left.length > 0 ? " (%s need%s what isn't installed here)".printf (Term.listed (left), left.length == 1 ? "s" : "") : "");
    }

    // ── Design rules ──

    /* What the programs' --help and unknown options run with: a home of their own, no
     * display or session bus, no app folders, and stand-ins first on PATH for every
     * command that acts, so a program that ran instead of refusing changes nothing. */
    string[] programs_env () throws Error {
        var env = Lib.own_dirs (Path.build_filename (base_dir, "programs-home"), null, true);
        var bins = Path.build_filename (base_dir, "programs-bin");
        foreach (var name in new string[] {"sudo", "pkexec", "systemctl", "loginctl", "gsettings", "hyprctl", "pkill",
                                           "killall", "notify-send", "tmux", "kitty", "xdg-open", "setsid",
                                           "systemd-inhibit", "brightnessctl", "wpctl", "pactl", "nmcli", "bluetoothctl",
                                           "rfkill", "playerctl", "hyprsunset", "powerprofilesctl", "gtk-update-icon-cache",
                                           "plymouth-set-default-theme", "mkinitcpio", "pacman", "git", "curl",
                                           "chsh", "hyprpaper", "hypridle", "hyprshutdown", "rofi"})
            write (Path.build_filename (bins, name), "#!/bin/sh\nexit 1\n", 0755);
        return with (Environ.unset_variable (env, "HYPPUCCIN_ROOT"),
                     {"PATH=" + bins + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin"),
                      "DBUS_SESSION_BUS_ADDRESS=unix:path=" + Path.build_filename (base_dir, "no-bus"),
                      "XDG_DATA_DIRS=" + Path.build_filename (base_dir, "no-apps"),
                      "XDG_CONFIG_DIRS=" + Path.build_filename (base_dir, "no-apps"),
                      "TMUX_TMPDIR=" + Path.build_filename (base_dir, "programs-home")});
    }

    /* Every program `make` builds into bin/: each $(call program,NAME,…) of mk/*.mk. */
    string[] built_programs () {
        string[] found = {};
        foreach (var rel in under (at ("mk")))
            if (rel.has_suffix (".mk"))
                foreach (var name in findall ("\\$\\(call program,\\s*([^,)\\s]+)\\s*,", read (at ("mk/" + rel)), 0, 1))
                    found += name;
        return found;
    }

    /* Programs (tools/ too, hyppuccin decided on 2026-12-05): help on stdout (exit 0), an
     * unknown option on stderr (exit 2). Every built program (but notifications, whose
     * own check is notifications-test's), the shell scripts, and the runner (./test). */
    void programs_help (string[] env) {
        var cmds = new GenericArray<string> ();   // a command's words, tab-separated
        foreach (var c in new string[] {"./install.sh", "bash\tarch-install.sh", "build/tests/runner",
                                        "hypr/scripts/setwall.sh", "hypr/scripts/vpncheck.sh", "tools/icon-folders.sh",
                                        "plymouth/preview.sh"})
            cmds.add (c);
        var programs = 0;
        foreach (var name in built_programs ()) {
            if (name == "notifications")
                continue;
            cmds.add ("bin/" + name);
            programs++;
        }
        string[] off = {};
        foreach (var c in cmds.data) {
            var words = c.split ("\t");
            string[] h_cmd = words, u_cmd = words;
            h_cmd += "--help";
            u_cmd += "--no-such-option";
            var h = run (h_cmd, env, tree, 10);
            var u = run (u_cmd, env, tree, 10);
            if (!(!h.late && !u.late && h.status == 0 && h.out_text.strip () != "" && u.status == 2
                  && u.err_text.strip () != "" && u.out_text.strip () == ""))
                off += "%s (%s, %s)".printf (words[words.length - 1], h.late ? "timed out" : "%d".printf (h.status),
                                             u.late ? "timed out" : "%d".printf (u.status));
        }
        check ("--help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)",
               off.length == 0 && programs > 0, programs == 0 ? "no programs in mk/*.mk" : joined (off));
    }

    string[] words_of (string program, string args) {
        string[] cmd = {program};
        foreach (var a in args.split (" "))
            cmd += a;
        return cmd;
    }

    void rice_and_hyppuccin (string[] env) {
        var rice = at ("bin/rice");
        // a subcommand refuses what it doesn't take, before it runs
        string[] off = {};
        foreach (var args in new string[] {"plymouth --nope", "check --nope", "theme a b", "theme --nope", "set x",
                                           "apply --nope"}) {
            var r = run (words_of (rice, args), env, tree, 10);
            if (!(!r.late && r.status == 2 && r.err_text.strip () != "" && r.out_text.strip () == ""))
                off += "%s (%d)".printf (args, r.status);
        }
        check ("rice's subcommands refuse what they don't take: stderr, exit 2, nothing run (Programs)",
               off.length == 0, joined (off));
        // and --help shows rice's help, as hyppuccin's do: the page and nothing else, so
        // nothing ran (rice plymouth --help once redrew the boot splash)
        var page = run ({rice, "--help"}, env, tree, 10).out_text;
        off = {};
        foreach (var args in new string[] {"apply --help", "theme --help", "theme NAME -h", "set --help",
                                           "wallpaper --help", "check --help", "plymouth -h"}) {
            var r = run (words_of (rice, args), env, tree, 10);
            if (!(!r.late && r.status == 0 && page.strip () != "" && r.out_text == page && r.err_text.strip () == ""))
                off += "%s (%d, %s)".printf (args, r.status, r.out_text.length > 40 ? r.out_text.substring (0, 40) : r.out_text);
        }
        check ("rice's subcommands: --help shows rice's help and runs nothing (Programs)", off.length == 0, joined (off));
        // hyppuccin's subcommands: --help shows the help; an unknown option is refused before
        // anything runs (update fetches, doctor checks), and points at the help
        off = {};
        foreach (var sub in new string[] {"update", "source", "doctor", "greeter", "fetch"}) {
            var h = run ({at ("bin/hyppuccin"), sub, "--help"}, env, tree, 10);
            var u = run ({at ("bin/hyppuccin"), sub, "--no-such-option"}, env, tree, 10);
            var said = u.err_text.strip ();
            if (!(!h.late && !u.late && h.status == 0 && ("hyppuccin " + sub) in h.out_text && u.status == 2
                  && said.has_suffix ("See hyppuccin --help.") && u.out_text.strip () == ""))
                off += "%s (%d, %d, %s)".printf (sub, h.status, u.status, tail_of (said, 40));
        }
        check ("hyppuccin's subcommands: --help shows the help, an unknown option says so on stderr, exit 2, "
               + "and points at hyppuccin --help (Programs)", off.length == 0, joined (off));
    }

    /* A time of day is shown as the bar's clock shows it ([bar] clock_24h): through
     * Common.time_format (Settings too), never a typed %H:%M. */
    void time_of_day () {
        string[] typed = {};
        var files = 0;
        var typed_re = re ("(?:\\.format|strftime)\\s*\\([^)]*%[HI]:%M");
        foreach (var rel in under (tree, Lib.NOT_COPIED)) {
            if (!rel.has_suffix (".vala") || rel == "desktop/common.vala")
                continue;
            if (!((rel.has_prefix ("desktop/") && rel.index_of_char ('/', 8) < 0) || rel.has_prefix ("settings/")
                  || (rel.has_prefix ("hypr/scripts/") && rel.index_of_char ('/', 13) < 0)))
                continue;
            files++;
            var n = 0;
            foreach (var line in read (at (rel)).split ("\n")) {
                n++;
                if (typed_re.match (line))
                    typed += "%s:%d".printf (rel, n);
            }
        }
        check ("a time of day follows the bar's 12- or 24-hour clock (Common.time_format)",
               typed.length == 0 && files > 0, files == 0 ? "no Vala files read" : joined (typed));
    }

    /* The live line without a terminal (a pipe, a file, CI): a program that works says
     * nothing (its output is for the log and --verbose); one that fails shows its last lines. */
    void live_line () {
        var sh = ". tools/term.sh; DRY=0 VERBOSE=0 LOG=; LIVE_OUT=$(mktemp); live sh -c \"echo working; printf why; exit $1\"; "
                 + "rm -f \"$LIVE_OUT\"";
        var env = with (Environ.get (), {"HYPPUCCIN_ROOT=" + tree});
        string[] said = {};
        var all = true;
        foreach (var name in new string[] {"term.vala", "term.sh"}) {
            Lib.Ran[] runs = {};
            foreach (var code in new string[] {"0", "3"})
                runs += name == "term.vala" ? run ({self, "--live", code}, env, tree, 10)
                                            : run ({"bash", "-c", sh, "-", code}, env, tree, 10);
            var quiet = runs[0].out_text + runs[0].err_text == "" && "working" in runs[1].err_text
                        && (name == "term.vala" || "why" in runs[1].err_text)   // its last line, not ended
                        && !("working" in runs[1].out_text);
            said += "%s: %s".printf (name, quiet ? "quiet" : "not quiet");
            all = all && quiet;
        }
        check ("the live line runs quietly without a terminal, and a failure shows its last lines", all, joined (said));
    }

    /* term.sh's live line in a terminal: the program's latest line, as wide as the window
     * allows (80 where its size isn't known), and all of it in LIVE_OUT and the log, a last
     * line that isn't ended too; --verbose shows all of it; its exit status comes back. */
    void live_line_terminal () throws Error {
        if (!Lib.installed ("script"))
            return;
        var dir = Path.build_filename (base_dir, "live");
        var log = Path.build_filename (dir, "log"), all = Path.build_filename (dir, "all");
        write (Path.build_filename (dir, "says"), "#!/bin/sh\nprintf '%s\\n' " + string.nfill (100, 'x') + "\nprintf 'not ended'\nexit 3\n", 0755);
        var env = with (Environ.get (), {"HYPPUCCIN_ROOT=" + tree, "TERM=xterm-256color", "COLORTERM=", "HOME=" + dir, "LC_ALL=C.UTF-8"});
        string[] off = {};
        // the window's size | --verbose | how many of the 100 x fit
        string[,] cases = {{"stty cols 50", "0", "50"}, {"stty cols 12", "0", "0"}, {"stty cols 0", "0", "80"}, {"stty cols 50", "1", "100"}};
        for (var i = 0; i < cases.length[0]; i++) {
            write (Path.build_filename (dir, "sh"), """%s; . tools/term.sh; LOG=%s LIVE_OUT=%s VERBOSE=%s; : > "$LOG"
live %s/says; printf '=%%s=' $? ${#IN}; status %s
""".printf (cases[i, 0], log, all, cases[i, 1], dir, string.nfill (100, 'y')));
            var r = run ({"script", "-qec", "bash %s/sh".printf (dir), "/dev/null"}, env, tree, 10);
            MatchInfo m;
            var ended = re ("=3==(\\d)=").match (r.out_text, 0, out m);
            var inset = ended ? int.parse (m.fetch (1)) : 0;
            var most = 0;   // the longest run of x that was shown before the failure's last lines
            foreach (var piece in findall (cases[i, 1] == "1" ? "x+" : "\r\x1b\\[K[^x\r]*(x+)", r.out_text, 0, cases[i, 1] == "1" ? 0 : 1))
                most = int.max (most, (int) piece.length);
            var room = int.parse (cases[i, 2]);
            var want = room == 100 ? 100 : int.max (20, room - inset - 1);
            var line = 0;
            foreach (var piece in findall ("y+", r.out_text))
                line = int.max (line, (int) piece.length);
            var size = int.parse (cases[i, 0].substring (10));
            var line_want = (size > 20 ? size : 80) - 1;
            var kept = string.nfill (100, 'x') + "\nnot ended";
            if (!ended || most != want || line != line_want || !(kept in read (all)) || !(kept in read (log)) || !("not ended" in r.out_text))
                off += "%s, verbose %s: %s, %d x of %d, %d y of %d, kept %s".printf (cases[i, 0], cases[i, 1], ended ? "ended" : "no status",
                                                                                   most, want, line, line_want, read (all).escape ());
        }
        check ("the live line in a terminal: the latest line, cut to the window, and all of it kept", off.length == 0, joined (off, " | "));
    }

    /* DESIGN.md → Terminal output: a dry run's done line is muted, as green marks only
     * what's done (term.sh's did, arch-install.sh's copy, term.vala's would); a fact is the
     * same teal information circle in term.sh and term.vala; under () indents every line
     * of a program that runs under another's step. */
    void terminal_pieces () {
        var fake = "C_green=\"[G]\" C_muted=\"[M]\" R=\"[R]\" I_OK=ok LOG= VERBOSE=0 TERM_IN=; ";
        var shows = "DRY=1; did \"Linked 3 configs\"; DRY=0; did \"Linked 3 configs\"";
        var arch = "_log() { :; }; eval \"$(sed -n '/^_line()/p; /^_would()/,/^}/p; /^_did()/,/^}/p; /^did()/p' "
                   + "arch-install.sh)\"; ";
        var env = with (Environ.get (), {"HYPPUCCIN_ROOT=" + tree});
        var want = "   [M]ok[R]  [M]Would link 3 configs[R]\n   [G]ok[R]  Linked 3 configs\n";
        string[] off = {};
        string[,] pieces = {{"term.sh", ". tools/term.sh; " + fake + shows}, {"arch-install.sh", arch + fake + shows},
                            {"term.vala", ""}};
        for (var i = 0; i < pieces.length[0]; i++) {
            var r = pieces[i, 1] != "" ? run ({"bash", "-c", pieces[i, 1]}, env, tree, 10)
                                       : run ({self, "--term-would"}, env, tree, 10);
            if (r.out_text != want)
                off += "%s: %s".printf (pieces[i, 0], r.out_text.strip ().replace ("\n", " | "));
        }
        check ("a dry run's done line is muted, and green marks what's done (term.sh, arch-install.sh, term.vala)",
               off.length == 0, joined (off));
        off = {};
        var fact_sh = run ({"bash", "-c", ". tools/term.sh; C_teal=\"[T]\" R=\"[R]\" I_FACT=i LOG= TERM_IN=; "
                            + "fact \"Crashes: 1 crash\""}, env, tree, 10);
        if (fact_sh.out_text != "   [T]i[R]  Crashes: 1 crash\n")
            off += "term.sh: " + fact_sh.out_text.strip ();
        var fact_vala = run ({self, "--term-fact"}, env, tree, 10);
        if (fact_vala.out_text != "   [T]i[R]  Crashes: 1 crash\n")
            off += "term.vala: " + fact_vala.out_text.strip ();
        check ("a fact: a teal information circle with normal text, the same in term.sh and term.vala",
               off.length == 0, joined (off));
        var every = "STEPS=2; step Packages; did \"Installed fish\"; ok \"fish is your shell\"; fact \"a fact\"; "
                    + "info \"a detail\"; note \"a note\"; caption \"what's new\"; warn \"a warning\"; "
                    + "error \"an error\"; step Links; die \"it failed\"";
        var plain = Lib.run ({"bash", "-c", ". tools/term.sh; LOG=; " + every}, null, tree, 10);
        var indented = Lib.run ({"bash", "-c", ". tools/term.sh; LOG=; under; " + every}, null, tree, 10);
        var a = Lib.lines_of (plain.out_text + plain.err_text);
        var b = Lib.lines_of (indented.out_text + indented.err_text);
        string[] wrong = {};
        for (var i = 0; i < int.min (a.length, b.length); i++)
            if (b[i] != (a[i] != "" ? "   " + a[i] : a[i]) && wrong.length < 3)
                wrong += b[i];
        check ("under indents every line of a program that runs under another's step",
               a.length > 10 && a.length == b.length && wrong.length == 0,
               wrong.length > 0 ? joined (wrong, " | ") : "%d / %d lines".printf (a.length, b.length));
    }

    /* Each piece of term.vala in turn, as EVERY_PIECE has term.sh show them. */
    void every_piece (string log) {
        Term.init ();
        Term.LOG = log;
        Term.title ("hyppuccin", "2.0");
        Term.steps (2);
        Term.step ("Packages");
        Term.did ("Installed fish");
        Term.each ("Linked one");
        Term.ok ("fish is your shell");
        Term.same ("one");
        Term.same ("two");
        Term.fact ("a fact");
        Term.info ("a detail");
        Term.note ("a note");
        Term.caption ("what's new");
        Term.warn ("a warning");
        Term.error ("an error");
        Term.step ("Links");
        Term.last ("Done", "3 s");
        Term.status ("now");
        Term.status ();
        Term.die ("it failed", 2);
    }

    const string EVERY_PIECE = """. tools/term.sh; LOG=$1; title hyppuccin 2.0; STEPS=2; step Packages; did "Installed fish"
each "Linked one"; ok "fish is your shell"; same one; same two; fact "a fact"; info "a detail"; note "a note"
caption "what's new"; warn "a warning"; error "an error"; step Links; last Done "3 s"; status now; status
die "it failed" 2""";

    /* term.sh and term.vala print the same, in a pipe and in a terminal (the theme's
     * colours and plain ones), and write the same log. */
    void same_pieces () throws Error {
        var dir = Path.build_filename (base_dir, "pieces");
        var log = Path.build_filename (dir, "log");
        write (Path.build_filename (dir, "sh"), EVERY_PIECE);
        var env = with (Environ.get (), {"HYPPUCCIN_ROOT=" + tree, "TERM=xterm-256color", "HOME=" + dir, "LC_ALL=C.UTF-8"});
        string[] off = {};
        string[] ways = {"in a pipe"};
        if (Lib.installed ("script")) {
            ways += "in a terminal";
            ways += "in a terminal with the theme's colours";
        }
        foreach (var way in ways) {
            env = with (env, {"COLORTERM=" + ("theme" in way ? "truecolor" : "")});
            string[] said = {};
            foreach (var cmd in new string[] {"bash %s/sh %s".printf (dir, log), "%s --term-every %s".printf (self, log)}) {
                FileUtils.unlink (log);
                string[] argv = way == "in a pipe" ? new string[] {"sh", "-c", cmd + " 2>&1"}
                                : new string[] {"script", "-qec", cmd, "/dev/null"};
                var r = run (argv, env, tree, 10);
                said += "%d\n%s\n-- log\n%s".printf (r.status, r.out_text, read (log));
            }
            if (said[0] != said[1] || !("it failed" in said[0])) {
                string[] a = said[0].split ("\n"), b = said[1].split ("\n");
                var i = 0;
                while (i < a.length && i < b.length && a[i] == b[i])
                    i++;
                off += "%s: term.sh %s, term.vala %s".printf (way, i < a.length ? a[i].escape () : "ends", i < b.length ? b[i].escape () : "ends");
            }
        }
        check ("term.sh and term.vala print the same pieces, and log the same", off.length == 0, joined (off, " | "));
        var home = run ({"bash", "-c", ". tools/term.sh; for p in /home/ann /home/ann/x /home/annie/x; do tilde $p; echo; done"},
                        with (env, {"HOME=/home/ann"}), tree, 10);
        check ("~ stands for your home, not for one whose name starts the same", home.out_text == "~\n~/x\n/home/annie/x\n", home.out_text);
        if (ways.length > 1) {
            var err = Path.build_filename (dir, "err");
            var r = run ({"script", "-qec", "%s --term-bytes 2>%s".printf (self, err), "/dev/null"}, env, tree, 10);
            uint8[] got = {};
            if (FileUtils.test (err, FileTest.EXISTS))
                FileUtils.get_data (err, out got);
            check ("a problem that names a file whose name isn't UTF-8 is still said, with stderr in a file",
                   r.status == 0 && "caf\xef\xbf\xbd isn't there" in Lib.text_of (new ByteArray.take (got)), "exit %d".printf (r.status));
        }
    }

    /* rice check (the copy's built one) finds a colour typed in any form the apps take,
     * and lets black, white and a terminal's own colours pass: tests/colour-forms.txt
     * planted as a .vala file of the copy, a line per colour, taken out again after. */
    void colour_forms () throws Error {
        string[] found = {}, passing = {};
        foreach (var line in Lib.lines_of (read (at ("tests/colour-forms.txt")))) {
            var sp = line.index_of_char (' ');
            if (line == "" || line.has_prefix ("#") || sp < 0)
                continue;
            if (line.substring (0, sp) == "find")
                found += line.substring (sp + 1);
            else if (line.substring (0, sp) == "pass")
                passing += line.substring (sp + 1);
        }
        var planted = at ("tools/planted.vala");
        var text = new StringBuilder ();
        foreach (var c in found)
            text.append ("x = \"%s\";\n".printf (c.replace ("\\", "\\\\").replace ("\"", "\\\"")));
        foreach (var c in passing)
            text.append ("x = \"%s\";\n".printf (c.replace ("\\", "\\\\").replace ("\"", "\\\"")));
        write (planted, text.str);
        Lib.Ran r;
        try {
            var env = with (Lib.own_dirs (Path.build_filename (base_dir, "colours-home")), {"HYPPUCCIN_ROOT=" + tree});
            r = run ({at ("bin/rice"), "check"}, env, tree, 60);
        } finally {
            FileUtils.unlink (planted);
        }
        var flagged = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var n in findall ("^\\s+tools/planted\\.vala:(\\d+):", r.out_text, M, 1))
            flagged[n] = true;
        string[] missed = {}, wrong = {};
        for (var i = 0; i < found.length; i++)
            if (!flagged.contains ("%d".printf (i + 1)))
                missed += found[i];
        for (var i = 0; i < passing.length; i++)
            if (flagged.contains ("%d".printf (found.length + i + 1)))
                wrong += passing[i];
        check ("rice check finds a colour typed in any form, and lets black, white and the terminal's own pass (Colour)",
               found.length > 0 && passing.length > 0 && missed.length == 0 && wrong.length == 0,
               "missed: %s; flagged: %s%s".printf (joined (missed), joined (wrong),
                                                   r.status == 127 || r.late ? "; " + r.err_text.strip () : ""));
    }

    /* DESIGN.md rules a reading of the files can check, beyond rice check's colours and
     * sizes: what the 2026-12-04 review fixed stays fixed. The menus' keys and search
     * glyph are menus-test's, the notification centre's keys notifications-test's. */
    /* What the runner says of a check program: which of its lines, or its end, fail it. */
    void check_programs () {
        var fine = "echo 'PASS a'; echo END";
        var line = " CRITICAL **: 12:00:00.000: f: assertion 'self != NULL' failed' >&2; ";
        string[,] cases = {
            {fine, "1 of 1", "its checks passed, and END is its last line"},
            {"echo '** (process:1):" + line + fine, "1 of 2", "GLib refused a call (CRITICAL)"},
            {"echo '(x:1): Gdk-" + line.strip () + " " + fine, "1 of 2", "GDK refused one"},
            {"echo \"(x:1): Gdk-CRITICAL **: g: assertion 'GDK_IS_EVENT (event)' failed\" >&2; " + fine, "1 of 1",
             "a handler the checks call themselves has no event: that's fine"},
            {"echo 'PASS a'", "1 of 2", "no END: it stopped early"},
            {"echo 'FAIL a'; echo END; exit 1", "0 of 1", "a check failed"},
            {fine + "; exit 3", "1 of 2", "it ended otherwise"},
            {"echo END", "0 of 1", "it checked nothing"}};
        for (var i = 0; i < cases.length[0]; i++) {
            var g = new Lib.Group ("x");
            Lib.program_checks (g, "x", {"sh", "-c", cases[i, 0]}, Environ.get ());
            var ok = 0;
            foreach (var r in g.results)
                ok += r.ok ? 1 : 0;
            var got = "%d of %d".printf (ok, g.results.length);
            check ("a check program: " + cases[i, 2], got == cases[i, 1], got);
        }
    }

    void design_rules () throws Error {
        check_programs ();
        // the coffee glyph, in any spelling, in the Vala, the scripts and the desktop's templates
        string[] coffee = {};
        var literal = ((unichar) 0xF0176).to_string ();
        foreach (var rel in under (tree, Lib.NOT_COPIED)) {
            var read_it = rel.has_suffix (".vala")
                          || (rel.has_prefix ("hypr/scripts/") && rel.index_of_char ('/', 13) < 0 && rel.has_suffix (".sh"))
                          || (rel.has_prefix ("desktop/") && rel.has_suffix (".tmpl"));
            if (!read_it || rel.has_prefix ("tests/"))   // the checks name it to check it
                continue;
            var t = read (at (rel));
            if ("F0176" in t || "f0176" in t || "\\xf3\\xb0\\x85\\xb6" in t || literal in t)
                coffee += rel;
        }
        check ("the coffee glyph means hyppuccin itself, and nothing else (Icons)",
               joined (coffee) == "settings/pages/about.vala, tools/term.vala", joined (coffee));
        MatchInfo m;
        var hypr = read (at ("hypr/hyprland.lua"));
        var shadow = re ("shadow = \\{\\s*enabled\\s*=\\s*(\\w+)").match (hypr, 0, out m);
        check ("windows cast no shadow (Shape, lines and glass)", shadow && m.fetch (1) == "false",
               shadow ? m.fetch (0) : "no shadow block");
        var tmux = read (at ("tmux/tmux.conf"));
        check ("tmux's copy mode and mouse are its own (Stock keys only)", tmux != ""
               && !search ("^\\s*(setw?|set-option|set-window-option)\\s.*mode-keys|^\\s*bind(-key)?\\s.*Mouse", tmux, M));
        var options = read (at ("nvim/lua/hyppuccin/options.lua"));
        check ("Neovim's keys do their own job: no whichwrap, no clipboard option (Stock keys only)",
               options != "" && !("whichwrap" in options) && !search ("^\\s*o\\.clipboard", options, M));
        var kitty = read (at ("kitty/kitty.conf"));
        check ("kitty copies with its own keys, not on select (Stock keys only)",
               kitty != "" && !search ("^\\s*copy_on_select\\s++(?!no)", kitty, M));
        var theme = read (at ("kitty/theme.conf.tmpl"));
        check ("kitty's margins are in the points it takes, as big as a window's gap",
               search ("^window_padding_width\\s+\\{\\{ layout\\.gaps_out \\| pt \\}\\}", theme, M)
               && !search ("^(window_padding|tab_bar_margin)\\w*\\s+\\{\\{ [\\w.]+ \\}\\}", theme, M));
        var bell = re ("<% if a11y.reduce_motion %>(.*?)<% else %>", S).match (theme, 0, out m);
        check ("kitty's bell doesn't flash with reduce motion (Motion)",
               bell && search ("^visual_bell_duration\\s+0\\s*$", m.fetch (1), M));
        var dash = read (at ("nvim/lua/hyppuccin/dashboard.lua"));
        check ("Neovim: the dashboard forgets its marks with the page they were on",
               re ("nvim_buf_clear_namespace\\(buf, ns, 0, -1\\)\\n\\s+state\\.marks = nil").match (dash));
        check ("the prompt shows C++: starship leaves that one off by itself",
               re ("name == \"cpp\" %>disabled = false").match (read (at ("starship/starship.toml.tmpl"))));
        // glyphs typed in where Material Design has one: the round dot and the prompt's arrows
        string[] typed = {};
        var dots = re ("\\\\u\\{25CF\\}|\\\\u\\{25CC\\}|[●❯❮]");
        foreach (var rel in under (at ("nvim")))
            if (rel.has_suffix (".lua") && dots.match (read (at ("nvim/" + rel))))
                typed += "nvim/" + rel;
        if (dots.match (read (at ("starship/starship.toml.tmpl"))))
            typed += "starship/starship.toml.tmpl";
        check ("Neovim and the prompt draw their dots and arrows from Material Design (Icons)", typed.length == 0,
               joined (typed));
        var env = programs_env ();
        programs_help (env);
        rice_and_hyppuccin (env);
        time_of_day ();
        live_line ();
        live_line_terminal ();
        terminal_pieces ();
        same_pieces ();
        colour_forms ();
    }

    int main (string[] argv) {
        Intl.setlocale (LocaleCategory.ALL, "");
        if (argv.length == 3 && argv[1] == "--live") {   // in a pipe: no terminal
            string[] lines;
            return Term.live ({"sh", "-c", "echo working; exit " + argv[2]}, out lines) == 0 ? 0 : 1;
        }
        if (argv.length == 2 && (argv[1] == "--term-would" || argv[1] == "--term-fact")) {
            Term.init ();
            Term.GREEN = "[G]";
            Term.MUTED = "[M]";
            Term.TEAL = "[T]";
            Term.R = "[R]";
            Term.I_OK = "ok";
            Term.I_FACT = "i";
            if (argv[1] == "--term-would") {
                Term.would ("Would link 3 configs");
                Term.did ("Linked 3 configs");
            } else {
                Term.fact ("Crashes: 1 crash");
            }
            return 0;
        }
        if (argv.length == 3 && argv[1] == "--term-every")
            every_piece (argv[2]);
        if (argv.length == 2 && argv[1] == "--term-bytes") {
            Term.warn ("caf\xe9 isn't there");
            return 0;
        }
        string[] groups = {"install", "on_screen", "fixed_bugs", "design_rules"};
        if (argv.length < 2 || argv[1].has_prefix ("-")) {
            printerr ("usage: quick-test TREE [%s]…\n", string.joinv ("|", groups));
            return 2;
        }
        tree = Posix.realpath (argv[1]) ?? argv[1];
        if (!FileUtils.test (at ("rice.toml"), FileTest.EXISTS)) {
            printerr ("quick-test: %s isn't a copy of the project\n", argv[1]);
            return 2;
        }
        var real_root = Posix.realpath (Path.build_filename (Environment.get_home_dir (), ".hyppuccin")) ?? "";
        if (tree == real_root) {   // install.sh and rice check plant and run things in it
            printerr ("quick-test: %s is the project itself: give it a scratch copy\n", argv[1]);
            return 2;
        }
        string[] chosen = argv.length > 2 ? argv[2:argv.length] : groups;
        foreach (var c in chosen) {
            if (!(c in groups)) {
                printerr ("quick-test: there's no group called %s\n", c);
                return 2;
            }
        }
        try {
            self = FileUtils.read_link ("/proc/self/exe");
            base_dir = DirUtils.make_tmp ("quick-test-XXXXXX");
        } catch (Error e) {
            printerr ("quick-test: %s\n", e.message);
            return 1;
        }
        foreach (var c in chosen) {
            try {
                switch (c) {
                case "install":
                    install ();
                    break;
                case "on_screen":
                    on_screen ();
                    break;
                case "fixed_bugs":
                    fixed_bugs ();
                    break;
                default:
                    design_rules ();
                    break;
                }
            } catch (Error e) {   // a group that breaks is a failure, not the end of the run
                check (c + " ran to the end", false, e.message);
            }
        }
        Lib.run ({"rm", "-rf", "--", base_dir}, null, null, 60);
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
