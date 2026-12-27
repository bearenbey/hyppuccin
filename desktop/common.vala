/* What every program shares: where hyppuccin is, its folders,
 * running a command, following an event stream, poking the bar, the bar's settings,
 * Pango markup, asking Hyprland. No GTK here, so the light programs use it too; it
 * needs theme.vala (TEAL, MUTED) and tools/toml.vala (bar_settings) beside it.
 *
 * Each bar script follows one thing (the sound, the network, the battery …) and hands
 * its view to the bar. Run on its own, a script prints its view once (print_view) and
 * takes its commands through command (). */
namespace Common {
    public const int BATTERY_WORN = 80;       // % of its capacity when new: yellow below
    public const int BATTERY_WORN_OUT = 60;   // red below

    /* The project folder (~/.hyppuccin): the folder above bin/, where the programs
     * are built. HYPPUCCIN_ROOT names another (the tests' scratch copy). */
    public string root () {
        var given = Environment.get_variable ("HYPPUCCIN_ROOT");
        if (given != null)
            return given;
        try {
            var exe = FileUtils.read_link ("/proc/self/exe");
            return Path.get_dirname (Path.get_dirname (exe));
        } catch (FileError e) {
            return Path.build_filename (Environment.get_home_dir (), ".hyppuccin");
        }
    }

    // Colours by theme role (see themes/*.toml), for Pango markup in the bar
    public string TEAL () {
        Theme.load ();
        return Theme.COLORS["teal"];
    }

    public string MUTED () {
        Theme.load ();
        return Theme.COLORS["muted"];
    }

    /* The folder a variable names, or the usual one (from home on) when it's empty or isn't set. */
    public string folder_of (string variable, string usual) {
        var dir = Environment.get_variable (variable);
        if (dir != null && Path.is_absolute (dir))   // empty, or beside whoever starts: one that isn't set
            return dir;
        return Path.is_absolute (usual) ? usual : Path.build_filename (Environment.get_home_dir (), usual);
    }

    public string RUNTIME_DIR () {
        return folder_of ("XDG_RUNTIME_DIR", "/tmp");
    }

    public string CACHE_DIR () {
        return folder_of ("XDG_CACHE_HOME", ".cache");
    }

    public string STATE_DIR () {
        return folder_of ("XDG_STATE_HOME", ".local/state");
    }

    /* The desktop's pid file, while it draws the bar. */
    public string BAR_PID () {
        return RUNTIME_DIR () + "/rice-bar/bar.pid";
    }

    public string RICE_TOML () {
        return Path.build_filename (root (), "rice.toml");
    }

    /* This program's command line, from /proc. */
    public string[] argv () {
        return cmdline ("self");
    }

    /* A process's command line, its words split at the NULs (empty if it's gone). */
    internal string[] cmdline (string pid) {
        uint8[] data;
        try {
            FileUtils.get_data ("/proc/%s/cmdline".printf (pid), out data);
        } catch (FileError e) {
            return {};
        }
        string[] words = {};
        var start = 0;
        for (var i = 0; i <= data.length; i++) {
            if (i == data.length || data[i] == 0) {
                if (i == data.length && start == i)
                    break;
                words += ((string) data[start:i]).make_valid (i - start);   // copied by its length
                start = i + 1;
            }
        }
        return words;
    }

    /* What a script run on its own was asked for: null for nothing (it prints its view
     * once), else one of `takes`; words[i] is how many words follow takes[i] (none when
     * it isn't given). --help prints `doc`; anything else is refused on stderr, exit
     * status 2 (DESIGN.md → Programs). */
    public string? command (string[] args, string doc, string[] takes = {}, int[] words = {}) {
        string? cmd = args.length > 1 ? args[1] : null;
        var rest = args.length > 1 ? args.length - 2 : 0;
        if (cmd == "-h" || cmd == "--help") {
            print ("%s\n", doc.strip ());
            Process.exit (0);
        }
        if (cmd == null)
            return null;
        var at = -1;
        for (var i = 0; i < takes.length; i++)
            if (takes[i] == cmd)
                at = i;
        if (at < 0)
            refuse ("%s isn't %s it takes.".printf (cmd, cmd.has_prefix ("-") ? "an option" : "a command"));
        var n = at < words.length ? words[at] : 0;
        if (rest != n)
            refuse ("%s takes %s after it.".printf (cmd, n == 0 ? "nothing" : n == 1 ? "one word" : @"$n words"));
        return cmd;
    }

    /* A script run on its own was given what it doesn't take: say so on stderr, then
     * exit with status 2 (DESIGN.md → Programs). */
    [NoReturn]
    public void refuse (string why) {
        var args = argv ();
        var name = Path.get_basename (args.length > 0 ? args[0] : (Environment.get_prgname () ?? "?"));
        printerr ("%s: %s See %s --help.\n", name, why, name);
        Process.exit (2);
    }

    /* A script run on its own: its view, as it hands it to the bar, as one JSON line. */
    public void print_view (string[] view, string[] names = {"icon", "text", "class"}) {
        print ("%s\n", view_line (view, names));
        stdout.flush ();
    }

    /* print_view's line: names and view side by side, as far as both go. */
    internal string view_line (string[] view, string[] names) {
        var o = new Json.Object ();
        for (var i = 0; i < view.length && i < names.length; i++) {
            if (view[i] == null)
                o.set_null_member (names[i]);
            else
                o.set_string_member (names[i], view[i]);
        }
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (o);
        return dumps (node);
    }

    /* A JSON value as text, on one line: ", " and ": " between, and ü as it is. */
    public string dumps (Json.Node? node) {
        var s = new StringBuilder ();
        dump_to (s, node);
        return s.str;
    }

    void dump_to (StringBuilder s, Json.Node? node) {
        if (node == null || node.is_null ()) {
            s.append ("null");
            return;
        }
        switch (node.get_node_type ()) {
        case Json.NodeType.OBJECT:
            s.append_c ('{');
            var first = true;
            node.get_object ().foreach_member ((o, name, member) => {
                s.append (first ? "" : ", ");
                first = false;
                dump_string (s, name);
                s.append (": ");
                dump_to (s, member);
            });
            s.append_c ('}');
            return;
        case Json.NodeType.ARRAY:
            s.append_c ('[');
            var first = true;
            node.get_array ().foreach_element ((a, i, element) => {
                s.append (first ? "" : ", ");
                first = false;
                dump_to (s, element);
            });
            s.append_c (']');
            return;
        default:
            var t = node.get_value_type ();
            if (t == typeof (string))
                dump_string (s, node.get_string ());
            else if (t == typeof (bool))
                s.append (node.get_boolean () ? "true" : "false");
            else if (t == typeof (int64))
                s.append (node.get_int ().to_string ());
            else {
                var d = node.get_double ();
                s.append (d.is_nan () ? "NaN" : d.is_infinity () != 0 ? (d > 0 ? "Infinity" : "-Infinity")
                          : float_repr (d));
            }
            return;
        }
    }

    void dump_string (StringBuilder s, string text) {
        s.append_c ('"');
        var end = text.length;   // counted once: a notification's picture is a long one
        for (var i = 0; i < end; i++) {
            var c = text[i];
            switch (c) {
            case '"': s.append ("\\\""); break;
            case '\\': s.append ("\\\\"); break;
            case '\n': s.append ("\\n"); break;
            case '\r': s.append ("\\r"); break;
            case '\t': s.append ("\\t"); break;
            case '\b': s.append ("\\b"); break;
            case '\f': s.append ("\\f"); break;
            default:
                if ((uint8) c < 0x20)
                    s.append ("\\u%04x".printf ((uint8) c));
                else
                    s.append_c (c);
                break;
            }
        }
        s.append_c ('"');
    }

    /* A number as text: the shortest digits that read back the same, in
     * plain notation from 1e-4 to 1e16 (with ".0" when whole), else 1e-05, 1.5e+16. */
    public string float_repr (double x) {
        if (x.is_nan ())
            return "nan";
        if (x.is_infinity () != 0)
            return x > 0 ? "inf" : "-inf";
        if (x == 0)
            return (1 / x) < 0 ? "-0.0" : "0.0";
        var buf = new char[double.DTOSTR_BUF_SIZE];
        string e = "";
        for (var p = 0; p <= 17; p++) {
            e = x.format (buf, "%." + p.to_string () + "e");
            if (double.parse (e) == x)
                break;
        }
        var neg = e.has_prefix ("-");
        var mant = e.substring (neg ? 1 : 0, e.index_of ("e") - (neg ? 1 : 0)).replace (".", "");
        var exp = int.parse (e.substring (e.index_of ("e") + 1));
        while (mant.length > 1 && mant.has_suffix ("0"))
            mant = mant.substring (0, mant.length - 1);
        string body;
        if (exp >= -4 && exp < 16) {
            if (exp >= 0) {
                var whole = mant.length > exp + 1 ? mant.substring (0, exp + 1) : mant + string.nfill (exp + 1 - mant.length, '0');
                var frac = mant.length > exp + 1 ? mant.substring (exp + 1) : "0";
                body = whole + "." + frac;
            } else {
                body = "0." + string.nfill (-exp - 1, '0') + mant;
            }
        } else {
            body = mant.substring (0, 1) + (mant.length > 1 ? "." + mant.substring (1) : "")
                   + "e" + (exp < 0 ? "-" : "+") + "%02d".printf (exp.abs ());
        }
        return (neg ? "-" : "") + body;
    }

    // ── Files and commands ──

    /* A small file's stripped contents (/sys, /proc, our state files), or null if it's
     * missing or isn't text. */
    public string? read (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return null;
        }
        return text.validate () ? text.strip () : null;
    }

    /* A text as a whole number (spaces around it, a sign, _ between digits and leading
     * zeros are fine), or null when it isn't one, or is past int64. */
    public int64? to_int (string? text) {
        if (text == null)
            return null;
        var t = text.strip ();
        var neg = t.has_prefix ("-");
        if (neg || t.has_prefix ("+"))
            t = t.substring (1);
        if (t == "" || t.has_prefix ("_") || t.has_suffix ("_") || "__" in t)
            return null;
        uint64 v = 0;
        for (var i = 0; i < t.length; i++) {
            if (t[i] == '_')
                continue;
            if (!t[i].isdigit ())
                return null;
            var d = t[i] - '0';
            if (v > (uint64.MAX - d) / 10)
                return null;
            v = v * 10 + d;
        }
        if (v > (uint64) int64.MAX + (neg ? 1 : 0))
            return null;
        return neg ? (int64) (0 - v) : (int64) v;
    }

    /* read (path) as a whole number, or null. */
    public int64? read_int (string path) {
        return to_int (read (path));
    }

    /* a / b rounded down, and what's left, with b's sign (C's own round towards 0). */
    public int floordiv (int a, int b) {
        var q = a / b;
        return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q;
    }

    public int floormod (int a, int b) {
        var r = a % b;
        return (r != 0 && ((r < 0) != (b < 0))) ? r + b : r;
    }

    int written = 0;   // files write_atomic has written

    /* Write a file so readers never see it half-written. When that fails, the old one
     * stays, and nothing is left beside it. */
    public void write_atomic (string path, string text) throws FileError {
        DirUtils.create_with_parents (Path.get_dirname (path), 0777);
        // a name of its own, for another thread may be writing the same file
        var tmp = "%s.%d-%d.tmp".printf (path, (int) Posix.getpid (), AtomicInt.add (ref written, 1));
        try {
            FileUtils.set_contents_full (tmp, text, -1, FileSetContentsFlags.NONE, 0666);
        } catch (FileError e) {   // a full disk, say
            FileUtils.unlink (tmp);
            throw e;
        }
        if (FileUtils.rename (tmp, path) != 0) {
            var why = Posix.errno;
            FileUtils.unlink (tmp);
            throw new FileError.FAILED ("Couldn't replace %s: %s", path, Posix.strerror (why));
        }
    }

    /* Delete a file if it's there. */
    public void remove (string path) {
        FileUtils.unlink (path);
    }

    // ── What went wrong, in words: what happened, then what to do (DESIGN.md → Words) ──
    // One wording for each failure, wherever it shows: a drawer's or a page's status
    // line, rice's stderr, an installer's last lines.

    // The package each program hyppuccin runs comes with: program, package, …
    const string[] PACKAGES = {
        "nmcli", "networkmanager", "bluetoothctl", "bluez-utils", "wpctl", "wireplumber", "pactl", "libpulse",
        "playerctl", "playerctl", "brightnessctl", "brightnessctl", "ddcutil", "ddcutil",
        "powerprofilesctl", "power-profiles-daemon", "hyprctl", "hyprland", "hyprsunset", "hyprsunset",
        "systemctl", "systemd", "systemd-inhibit", "systemd", "gsettings", "glib2", "gdbus", "glib2",
        "gtk-update-icon-cache", "gtk-update-icon-cache", "rsvg-convert", "librsvg", "ffmpeg", "ffmpeg",
        "ffprobe", "ffmpeg", "curl", "curl", "git", "git", "makepkg", "base-devel", "sudo", "sudo", "ip", "iproute2", "fc-list", "fontconfig",
        "vainfo", "libva-utils", "pacman", "pacman", "pacman-conf", "pacman", "checkupdates", "pacman-contrib",
        "lp", "cups", "lpstat", "cups", "lpinfo", "cups", "lpadmin", "cups", "kitty", "kitty", "tmux", "tmux",
        "udisksctl", "udisks2", "fwupdmgr", "fwupd", "gocryptfs", "gocryptfs", "fusermount3", "fuse3"
    };

    /* The package `program` comes with, or null when hyppuccin doesn't know it. */
    public string? package_of (string program) {
        var name = Path.get_basename (program);
        for (var i = 0; i + 1 < PACKAGES.length; i += 2)
            if (PACKAGES[i] == name)
                return PACKAGES[i + 1];
        return null;
    }

    /* "nmcli isn't installed. Install the networkmanager package, then try again." One
     * of hyppuccin's own programs (bin/x) isn't built yet instead. */
    public string not_installed (string program) {
        var bin = root () + "/bin/";
        if (program.has_prefix (bin))
            return "%s isn't built. Run make in %s, then try again.".printf (program.substring (bin.length - 4),
                                                                              home_path (root ()));
        var name = Path.get_basename (program);
        var pkg = package_of (name);
        if (pkg != null)
            return "%s isn't installed. Install the %s package, then try again.".printf (name, pkg);
        return "%s isn't installed. Install it, then try again.".printf (name);
    }

    /* "nmcli didn't answer in 30 seconds. Try again." */
    public string no_answer (string program, int seconds) {
        return "%s didn't answer in %d second%s. Try again.".printf (Path.get_basename (program), seconds,
                                                                     seconds != 1 ? "s" : "");
    }

    /* An errno's reason, for the middle of a sentence: "permission denied". */
    public string reason (int number) {
        var s = Posix.strerror (number);
        return s.length > 1 && s[1].islower () ? Common.lower (s.substring (0, 1)) + s.substring (1) : s;
    }

    /* "couldn't write ~/.hyppuccin/rice.toml (permission denied)": a file that couldn't
     * be read, written, made or moved, and why. */
    public string couldnt (string doing, string path, int number) {
        return "couldn't %s %s (%s)".printf (doing, home_path (path), reason (number));
    }

    /* The file an argument names: a path, or an address (file:///…). One that's there is a
     * path whatever its letters: GIO takes "Film: part 2.mp4" for an address. */
    public File file_given (string arg) {
        return FileUtils.test (arg, FileTest.EXISTS) ? File.new_for_path (arg) : File.new_for_commandline_arg (arg);
    }

    /* A path as people read it: ~/x for one in your home. */
    public string home_path (string p) {
        var home = Environment.get_variable ("HOME") ?? "";
        return home != "" && home != "/" && p.has_prefix (home + "/") ? "~" + p.substring (home.length) : p;
    }

    /* Whether e (what starting `program` threw) means it isn't there. posix_spawn's
     * failure is only FAILED, so a program that isn't on PATH is looked for too. */
    public bool is_missing (GLib.Error e, string program) {
        if (e is SpawnError.NOENT)
            return true;
        if (!(e is SpawnError) || e is SpawnError.ACCES || e is SpawnError.PERM)
            return false;
        if ("/" in program)   // posix_spawn's FAILED says no more: look
            return !FileUtils.test (program, FileTest.EXISTS);
        foreach (var dir in (Environment.get_variable ("PATH") ?? "").split (":"))
            if (dir != "" && FileUtils.test (Path.build_filename (dir, program), FileTest.EXISTS))
                return false;   // there, but not a program it could start
        return true;
    }

    /* Why a program didn't run, as a sentence: e is what starting it threw (a
     * SpawnError), or IOError.TIMED_OUT when it ran past `timeout` s and was stopped. */
    public string not_run (GLib.Error e, string program, int timeout = 0) {
        var name = Path.get_basename (program);
        if (e is IOError.TIMED_OUT)
            return no_answer (name, timeout);
        if (is_missing (e, program))
            return not_installed (program);
        if (e is SpawnError.ACCES || e is SpawnError.PERM)
            return "%s couldn't start (permission denied). Check its permissions, then try again.".printf (name);
        // GLib's words end with the reason: "Failed to execute child process “x” (Exec format error)"
        var open = e.message.last_index_of_char ('(');
        var why = open >= 0 && e.message.has_suffix (")") ? e.message.substring (open + 1, e.message.length - open - 2)
                                                           : "no reason given";
        if (why == Posix.strerror (Posix.EACCES))
            return "%s couldn't start (permission denied). Check its permissions, then try again.".printf (name);
        return "%s couldn't start (%s). Check it, then try again.".printf (name, why.length > 1 && why[1].islower () ? Common.lower (why.substring (0, 1))
                                                                                              + why.substring (1) : why);
    }

    /* Start argv and read its stdout (and stderr, with want_err), given `timeout` s:
     * past it, it's killed and read no further, even while a child of its own still holds
     * the pipe open, or when it closed the pipe itself and goes on. → its wait status. The desktop's other descriptors are closed for it:
     * a command started in another thread at the same moment would otherwise hold this
     * one's pipe, and this read would wait for it.
     * A program that can't start throws SpawnError, its message not_run ()'s sentence. It reads
     * nothing: its stdin is /dev/null, as GLib gives it. */
    public int spawn_read (string[] argv, int timeout, bool want_err, out string out_text, out string err_text,
                           out bool late) throws SpawnError {
        Pid pid;
        int out_fd, err_fd = -1;
        var flags = SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD;
        try {
            if (want_err)
                Process.spawn_async_with_pipes (null, argv, null, flags, null, out pid, null, out out_fd, out err_fd);
            else
                Process.spawn_async_with_pipes (null, argv, null, flags | SpawnFlags.STDERR_TO_DEV_NULL, null,
                                                out pid, null, out out_fd, null);
        } catch (SpawnError e) {   // posix_spawn's failure is only FAILED: say which, as exec's would
            var program = argv.length > 0 ? argv[0] : "";
            var said = not_run (e, program);
            if (is_missing (e, program))
                throw new SpawnError.NOENT ("%s", said);
            if (e is SpawnError.ACCES)
                throw new SpawnError.ACCES ("%s", said);
            throw new SpawnError.FAILED ("%s", said);
        }
        var texts = new StringBuilder[] {new StringBuilder (), new StringBuilder ()};
        int[] fds = {out_fd, err_fd};
        var buf = new uint8[4096];
        var end = get_monotonic_time () + timeout * TimeSpan.SECOND;
        late = false;
        while (fds[0] >= 0 || fds[1] >= 0) {
            var left = (int) ((end - get_monotonic_time ()) / 1000);
            Posix.pollfd[] polled = {};
            foreach (var fd in fds)
                if (fd >= 0)
                    polled += Posix.pollfd () { fd = fd, events = Posix.POLLIN };
            var ready = left > 0 ? Posix.poll (polled, left) : 0;
            if (ready < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (ready <= 0) {
                late = true;
                break;
            }
            foreach (var p in polled) {
                if (p.revents == 0)
                    continue;
                var which = p.fd == fds[0] ? 0 : 1;
                var n = Posix.read (p.fd, buf, buf.length);
                if (n < 0 && Posix.errno == Posix.EINTR)
                    continue;
                if (n <= 0) {   // the end, or an error
                    Posix.close (p.fd);
                    fds[which] = -1;
                } else {
                    texts[which].append_len ((string) buf, n);
                }
            }
        }
        foreach (var fd in fds)
            if (fd >= 0)
                Posix.close (fd);
        var status = wait_end (pid, end, ref late);
        Process.close_pid (pid);
        out_text = texts[0].str.make_valid (texts[0].len);   // a window's title, or a file's name, may be anything;
        err_text = texts[1].str.make_valid (texts[1].len);   // by its length: a NUL in it isn't its end
        return status;
    }

    /* Wait for a command to end, until `end` (get_monotonic_time's µs). Past it, or when it's
     * late already, it's killed. → its wait status. */
    public int wait_end (Pid pid, int64 end, ref bool late) {
        int status = 0;
        for (var nap = 100; !late && Posix.waitpid (pid, out status, Posix.WNOHANG) == 0; nap = int.min (nap * 2, 20000)) {
            late = get_monotonic_time () >= end;
            Thread.usleep (nap);   // µs: most are gone by the first look
        }
        if (late) {
            Posix.kill (pid, Posix.Signal.KILL);
            while (Posix.waitpid (pid, out status, 0) < 0 && Posix.errno == Posix.EINTR) {
            }
        }
        return status;
    }

    /* stdout of a command, given `timeout` s, or "" on any failure. Past its time it's
     * killed and read no further (spawn_read). */
    public string cmd_out (string[] argv, int timeout = 5) {
        try {
            string text, err;
            bool late;
            spawn_read (argv, timeout, false, out text, out err, out late);
            return late ? "" : text;
        } catch (SpawnError e) {
            return "";
        }
    }

    /* Run a command, given `timeout` s: its exit status (minus the signal that ended it),
     * stdout and stderr. Throws SpawnError when it can't start, IOError.TIMED_OUT past its
     * time (it's killed then); either's message is the sentence that says so (not_run). */
    public int capture (string[] argv, out string out_text, out string err_text, int timeout = 5) throws Error {
        bool late;
        var status = spawn_read (argv, timeout, true, out out_text, out err_text, out late);
        if (late)
            throw new IOError.TIMED_OUT ("%s", no_answer (argv[0], timeout));
        return Process.if_exited (status) ? Process.exit_status (status) : -(int) Process.term_sig (status);
    }

    /* Call a method of a program on the session bus (gdbus: quick to start, so a held
     * key stays smooth). → true if it answered. */
    public bool bus_call (string name, string path, string method, string[] args = {}) {
        string[] argv = {"gdbus", "call", "--session", "--timeout", "2", "--dest", name,
                         "--object-path", path, "--method", method};
        foreach (var a in args)
            argv += a;
        try {
            string o, e;
            return capture (argv, out o, out e, 5) == 0;
        } catch (Error e) {
            return false;
        }
    }

    /* Start a command that carries on by itself (hyprsunset, systemd-inhibit, kitty, a
     * background check) in its own session, output dropped. `setsid -f` forks it off and
     * returns at once, so it never lingers as a zombie of a long-running caller (the
     * desktop, the settings app) once it exits. */
    public void spawn (string[] cmd) {
        string[] argv = {"setsid", "-f"};
        foreach (var c in cmd)
            argv += c;
        try {
            Process.spawn_sync (null, argv, null,
                                SpawnFlags.SEARCH_PATH
                                | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL, null);
        } catch (SpawnError e) {
            warning ("%s", e.message);
        }
    }

    /* Pids of the live processes named `name` (like `pgrep -x`, without a process); with
     * args, only those whose command line has each of them too. */
    public int[] pids_of (string name, string[] args = {}) {
        int[] found = {};
        Dir dir;
        try {
            dir = Dir.open ("/proc");
        } catch (FileError e) {
            return found;
        }
        string? p;
        while ((p = dir.read_name ()) != null) {
            if (!all_digits (p))
                continue;
            // "<pid> (<name>) <state> …"; a zombie (Z) has exited, it just isn't reaped yet
            var stat = read ("/proc/%s/stat".printf (p)) ?? "";
            var open = stat.index_of (" (");
            var after = open < 0 ? "" : stat.substring (open + 2);
            var close = after.last_index_of (") ");
            var comm = close < 0 ? "" : after.substring (0, close);
            var rest = close < 0 ? after : after.substring (close + 2);
            if (comm != name || rest.has_prefix ("Z"))
                continue;
            if (args.length > 0) {
                var words = cmdline (p);
                var all = true;
                foreach (var a in args)
                    if (!(a in words))
                        all = false;
                if (!all)
                    continue;
            }
            found += int.parse (p);
        }
        return found;
    }

    /* End each pid (SIGTERM); one that's gone already is skipped. */
    public void kill (int[] pids) {
        foreach (var pid in pids)
            Posix.kill ((Posix.pid_t) pid, Posix.Signal.TERM);
    }

    // ── Event streams (the bar's watchers) ──

    public delegate void Show (string[] view);   // a watcher hands its view to the bar
    public delegate void Render ();
    public delegate bool Wanted (string text);

    /* Start a long-running command (pactl subscribe, nmcli monitor …) and return it; read
     * its stdout pipe. It gets SIGTERM when the program that started it ends, so it never
     * lingers as an orphan: `setpriv --pdeathsig` sets that up in the child itself. It
     * gets it when only the thread that started it ends, too: start it from one that
     * stays. A missing tool throws IOError.NOT_FOUND here instead of a stream that ends
     * at once. */
    public Subprocess follow (string[] cmd) throws Error {
        if (cmd.length == 0 || Environment.find_program_in_path (cmd[0]) == null)
            throw new IOError.NOT_FOUND ("%s", not_installed (cmd.length > 0 ? cmd[0] : ""));
        string[] argv = {"setpriv", "--pdeathsig", "TERM", "--"};
        foreach (var c in cmd)
            argv += c;
        return new Subprocess.newv (argv, SubprocessFlags.STDOUT_PIPE);
    }

    /* Whether fd has something to read (or has ended) within `seconds` (< 0: no limit). */
    bool ready (int fd, double seconds) {
        while (true) {
            Posix.pollfd[] fds = {Posix.pollfd () { fd = fd, events = Posix.POLLIN }};
            var n = Posix.poll (fds, seconds < 0 ? -1 : (int) (seconds * 1000));
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            return n > 0;
        }
    }

    /* What fd has now (raw reads: no buffer to hide it from poll), or null at its end. */
    string? read_chunk (int fd) {
        var buf = new uint8[65536];
        while (true) {
            var n = Posix.read (fd, buf, buf.length);
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (n <= 0)
                return null;
            return ((string) buf).make_valid ((ssize_t) n);
        }
    }

    /* Call render () now and again whenever the event stream `cmd` (nmcli monitor, gdbus
     * monitor, ...) prints something; wanted (text) can ignore noise. Bursts are merged:
     * render waits until nothing wanted has come for `settle` seconds, four times that at
     * most (a held volume key never goes quiet). With `every`
     * (>= 0), also re-render after that many quiet seconds (for values that change
     * without an event, like Wi-Fi signal). Returns when the stream ends (the bar then
     * starts it again) and never leaves the stream's process behind. */
    public void watch (string[] cmd, Render render, Wanted? wanted = null, double every = -1,
                       double settle = 0.3) throws Error {
        Subprocess proc;
        try {
            proc = follow (cmd);   // before the first render: an event in between isn't missed
        } catch (Error e) {
            render ();             // the module still shows what it can ("no audio" …)
            throw e;
        }
        render ();
        follow_up (((UnixInputStream) proc.get_stdout_pipe ()).get_fd (), render, wanted, every, settle);
        proc.force_exit ();
        try {   // closes the pipe and reaps the process
            proc.get_stdout_pipe ().close ();
            proc.wait ();
        } catch (Error e) {
        }
    }

    /* watch ()'s loop: until the stream ends. */
    void follow_up (int fd, Render render, Wanted? wanted, double every, double settle) {
        while (true) {
            if (ready (fd, every) && wanted != null) {
                var text = read_chunk (fd);
                if (text == null)
                    return;
                if (!wanted (text))
                    continue;
            }
            var quiet = get_monotonic_time () + (int64) (settle * TimeSpan.SECOND);
            var latest = get_monotonic_time () + (int64) (4 * settle * TimeSpan.SECOND);
            int64 left;
            while ((left = int64.min (quiet, latest) - get_monotonic_time ()) > 0
                   && ready (fd, (double) left / TimeSpan.SECOND)) {
                var text = read_chunk (fd);
                if (text == null)
                    return;
                if (wanted == null || wanted (text))
                    quiet = get_monotonic_time () + (int64) (settle * TimeSpan.SECOND);
            }
            render ();
        }
    }

    // ── Poking the bar ──

    /* Have the bar show what's new now: SIGUSR1 to the desktop (its pid in BAR_PID:
     * desktop-shell, or desktop.py, the Python desktop of earlier versions, while one still
     * runs), which re-reads what it polls and
     * redraws the workspace buttons. From the desktop itself as well (a drawer's switch).
     * The pid file is in XDG_RUNTIME_DIR, so a test, with a folder of its own, never
     * reaches the desktop's bar. False if no bar runs. */
    public bool bar_signal () {
        var pid = read_int (BAR_PID ());
        if (pid == null)
            return false;
        var ours = false;
        foreach (var word in cmdline (((int64) pid).to_string ()))
            if ("desktop.py" in word || "desktop-shell" in word)
                ours = true;
        if (!ours)
            return false;
        return Posix.kill ((Posix.pid_t) pid, Posix.Signal.USR1) == 0;
    }

    // ── The bar's settings (rice.toml [bar]) ──

    /* rice.toml [bar] as it is now, or an empty table if it can't be read. The drawers
     * read it when they open, so what Settings → Bar changes shows in the next one
     * opened. The two whose default isn't "none" are filled in, as Leadfile.DEFAULTS () has
     * them: Settings shows a line that's gone from rice.toml at its default too. */
    public Json.Object bar_settings () {
        try {
            var doc = Toml.load (RICE_TOML ());
            var bar = doc.get_object ().get_member ("bar");
            return with_bar_defaults (bar != null && bar.get_node_type () == Json.NodeType.OBJECT ? bar.get_object ()
                                                                                                  : new Json.Object ());
        } catch (Error e) {
        }
        return new Json.Object ();
    }

    Json.Object with_bar_defaults (Json.Object bar) {
        if (!bar.has_member ("clock_seconds"))
            bar.set_boolean_member ("clock_seconds", true);
        if (!bar.has_member ("collapsed")) {
            var list = new Json.Array ();
            foreach (var n in new string[] {"idle", "night", "bright", "audio", "net", "bt", "bat"})
                list.add_string_element (n);
            bar.set_array_member ("collapsed", list);
        }
        return bar;
    }

    /* strftime () format of a time of day as the bar's clock shows it (rice.toml [bar]
     * clock_24h): "%H:%M" (15:05) or "%I:%M %p" (03:05 PM). */
    public string time_format (Json.Object? bar = null) {
        var settings = bar ?? bar_settings ();
        var h24 = settings.get_member ("clock_24h");
        var off = h24 != null && h24.get_value_type () == typeof (bool) && !h24.get_boolean ();
        return off ? "%I:%M %p" : "%H:%M";
    }

    // ── Values and texts ──

    /* Whether a JSON value is there, and not null, false, 0, "", [] or {}. */
    public bool truthy (Json.Node? n) {
        if (n == null || n.is_null ())
            return false;
        switch (n.get_node_type ()) {
        case Json.NodeType.OBJECT: return n.get_object ().get_size () > 0;
        case Json.NodeType.ARRAY: return n.get_array ().get_length () > 0;
        default: return n.get_value_type () == typeof (string) ? n.get_string () != "" : number (n) != 0;
        }
    }

    /* A JSON value's number (true is 1, false 0), or null when it isn't one. */
    public double? number (Json.Node? n) {
        if (n == null || n.get_node_type () != Json.NodeType.VALUE)
            return null;
        var t = n.get_value_type ();
        if (t == typeof (int64))
            return (double) n.get_int ();
        if (t == typeof (double))
            return n.get_double ();
        if (t == typeof (bool))
            return n.get_boolean () ? 1.0 : 0.0;
        return null;
    }

    /* The member's text; "" when it isn't there, or isn't text. */
    public string text_of (Json.Object o, string name) {
        var n = o.get_member (name);
        return n != null && n.get_value_type () == typeof (string) ? n.get_string () : "";
    }

    /* A text as JSON writes it, in its quotes. */
    public string json_string (string s) {
        return dumps (new Json.Node (Json.NodeType.VALUE).init_string (s));
    }

    /* A text's lines, without their ends (\n, or \r\n). */
    public string[] lines (string text) {
        if (text == "")
            return {};
        var out_lines = text.replace ("\r\n", "\n").split ("\n");
        if (text.has_suffix ("\n"))
            out_lines.resize (out_lines.length - 1);
        return out_lines;
    }

    /* Whether s is digits only, one at least. */
    public bool all_digits (string s) {
        for (var i = 0; i < s.length; i++)
            if (!s[i].isdigit ())
                return false;
        return s != "";
    }

    /* A number with that many decimals, after a point whatever the locale. */
    public string fixed (double x, int decimals) {
        return x.format (new char[512], "%." + decimals.to_string () + "f");
    }

    /* A path with every link followed, as far as there are any; what doesn't exist is
     * kept as it's written. */
    public string resolve (string filename) {
        var rest = new GenericArray<string?> ();   // a stack: null marks a link whose target is resolved
        var parts = filename.split ("/");
        for (var i = parts.length - 1; i >= 0; i--)
            rest.add (parts[i]);
        var part_count = parts.length;
        var path = filename.has_prefix ("/") ? "/" : Environment.get_current_dir ();
        var seen = new HashTable<string, string?> (str_hash, str_equal);
        while (part_count > 0) {
            var name = rest[rest.length - 1];
            rest.remove_index (rest.length - 1);
            if (name == null) {   // a link's target is resolved
                var link = rest[rest.length - 1];
                rest.remove_index (rest.length - 1);
                seen[link] = path;
                continue;
            }
            part_count--;
            if (name == "" || name == ".")
                continue;
            if (name == "..") {
                var cut = path.substring (0, path.last_index_of_char ('/'));
                path = cut != "" ? cut : "/";
                continue;
            }
            var newpath = path == "/" ? path + name : path + "/" + name;
            Posix.Stat st;
            if (Posix.lstat (newpath, out st) != 0 || !Posix.S_ISLNK (st.st_mode)) {
                path = newpath;
                continue;
            }
            if (seen.contains (newpath)) {
                var known = seen[newpath];
                path = known ?? newpath;   // null: a loop
                continue;
            }
            string target;
            try {
                target = FileUtils.read_link (newpath);
            } catch (FileError e) {
                path = newpath;
                continue;
            }
            if (target.has_prefix ("/"))
                path = "/";
            seen[newpath] = null;
            rest.add (newpath);
            rest.add (null);
            var tparts = target.split ("/");
            for (var i = tparts.length - 1; i >= 0; i--)
                rest.add (tparts[i]);
            part_count += tparts.length;
        }
        return path;
    }

    /* items from A to Z, by their characters' codes. */
    public string[] sorted (string[] items) {
        var list = new GenericArray<string> ();
        foreach (var item in items)
            list.add (item);
        list.sort (strcmp);
        return list.length > 0 ? list.data : new string[] {};   // an empty list's data is null
    }

    /* A text in small letters, and in capitals, for names a program compares or writes (a
     * key's, an app's, a package's): character by character, the same in every language.
     * GLib's down () and up () follow the locale: in Turkish, "Shift" became "SHİFT". */
    public string lower (string text) {
        var b = new StringBuilder ();
        var valid = text.make_valid ();   // a file's name may stop in the middle of a letter
        int i = 0;
        unichar c;
        while (valid.get_next_char (ref i, out c))
            b.append_unichar (c.tolower ());
        return b.str;
    }

    public string upper (string text) {
        var b = new StringBuilder ();
        var valid = text.make_valid ();
        int i = 0;
        unichar c;
        while (valid.get_next_char (ref i, out c))
            b.append_unichar (c.toupper ());
        return b.str;
    }

    /* The first letter capital, the rest small. */
    public string capitalize (string s) {
        if (s == "")
            return s;
        return s.get_char (0).totitle ().to_string () + Common.lower (s.substring (s.index_of_nth_char (1)));
    }

    /* A text's first n characters. */
    public string first_chars (string text, int n) {
        return text.char_count () <= n ? text : text.substring (0, text.index_of_nth_char (n));
    }

    /* Another program's words without their full stop, to go inside a sentence of ours. */
    public string no_stop (string text) {
        var end = text.length;
        while (end > 0 && text[end - 1] == '.')
            end--;
        return text.substring (0, end);
    }

    /* A path without "." parts, and doubled or trailing slashes. */
    public string tidy_path (string p) {
        if (p == "")
            return ".";
        var lead = p.has_prefix ("//") && !p.has_prefix ("///") ? "//" : p.has_prefix ("/") ? "/" : "";
        string[] kept = {};
        foreach (var part in p.split ("/"))
            if (part != "" && part != ".")
                kept += part;
        var joined = string.joinv ("/", kept);
        return lead + joined == "" ? "." : lead + joined;
    }

    /* The order of two paths, folder by folder: a/z before a-b/c. */
    public int path_cmp (string a, string b) {
        var x = a.split ("/");
        var y = b.split ("/");
        for (var i = 0; i < x.length && i < y.length; i++) {
            var c = strcmp (x[i], y[i]);
            if (c != 0)
                return c;
        }
        return x.length - y.length;
    }

    /* A processor's name as people say it, without the trademarks, the generation and the
     * clock: "Intel Core i7-1165G7". */
    public string cpu_name (string model) {
        try {
            var plain = new Regex ("\\(R\\)|\\(TM\\)|\\d+(st|nd|rd|th) Gen |\\bCPU\\b|@.*").replace (model, -1, 0, "");
            return new Regex ("\\s+").replace (plain, -1, 0, " ").strip ();
        } catch (RegexError e) {   // it isn't UTF-8
            return model.make_valid ().strip ();
        }
    }

    /* The themes in a folder, by name. */
    public string[] theme_names (string folder) {
        var names = new GenericArray<string> ();
        try {
            var dir = Dir.open (folder);
            string? n;
            while ((n = dir.read_name ()) != null)
                if (n.has_suffix (".toml") && n.length > 5)
                    names.add (n.substring (0, n.length - 5));
        } catch (FileError e) {
        }
        names.sort (strcmp);
        return names.steal ();
    }

    /* From here on git goes by the folder it's told, for this program and all it runs. Set for
     * another repository (your dotfiles'), these would turn it away from this one. */
    public void own_git () {
        foreach (var name in new string[] {"GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
                                           "GIT_COMMON_DIR", "GIT_NAMESPACE"})
            Environment.unset_variable (name);
    }

    /* A list's items (none when it isn't one). */
    public Json.Node[] elements (Json.Node? n) {
        Json.Node[] out_items = {};
        if (n != null && n.get_node_type () == Json.NodeType.ARRAY)
            foreach (var e in n.get_array ().get_elements ())
                out_items += e;
        return out_items;
    }

    /* A text as one word for the shell: as it is when it's safe, else in single quotes. */
    public string quote (string s) {
        var safe = s != "";
        for (var i = 0; i < s.length && safe; i++)   // by its bytes: a name may not be UTF-8
            safe = s[i].isalnum () || "@%+=:,./-_".index_of_char (s[i]) >= 0;
        return safe ? s : "'" + string.joinv ("'\"'\"'", s.split ("'")) + "'";
    }

    /* Sort a list; two that are equal keep their order. */
    public void stable_sort<T> (T[] list, CompareDataFunc<T> cmp) {
        for (var i = 1; i < list.length; i++) {
            var x = list[i];
            var j = i - 1;
            while (j >= 0 && cmp (list[j], x) > 0) {
                list[j + 1] = list[j];
                j--;
            }
            list[j + 1] = x;
        }
    }

    // ── Pango markup ──

    /* Text as markup: &, < and > escaped, quotes left as they are. */
    public string esc (string s) {
        return s.replace ("&", "&amp;").replace ("<", "&lt;").replace (">", "&gt;");
    }

    /* <span color='…'>text</span>, without the colour when there's none. */
    public string span (string text, string? color) {
        var c = color != null && color != "" ? " color='%s'".printf (color) : "";
        return "<span%s>%s</span>".printf (c, text);
    }

    /* Every word of query in folded (casefolded already), in any order: a find's match. */
    public bool every_word (string folded, string query) {
        foreach (var w in query.casefold ().split_set (" \t"))
            if (w != "" && !(w in folded))
                return false;
        return true;
    }

    /* "Europe/London" → "London", "America/Argentina/Buenos_Aires" → "Buenos Aires". */
    public string city_of (string zone) {
        var slash = zone.last_index_of ("/");
        return (slash >= 0 ? zone.substring (slash + 1) : zone).replace ("_", " ");
    }

    /* s cut to n characters, its last one … when it's longer. */
    public string trunc (string s, int n) {
        if (s.char_count () <= n)
            return s;
        return s.substring (0, s.index_of_nth_char (n - 1)) + "…";
    }

    /* The app a window's class names, or null; a window with no class has none (every app
     * without a StartupWMClass would match it). */
    public DesktopAppInfo? app_of (string cls) {
        if (cls == "")
            return null;
        foreach (var id in new string[] {cls, lower (cls)}) {
            DesktopAppInfo? found = new DesktopAppInfo (id + ".desktop");   // null: no such entry
            if (found != null)
                return found;
        }
        foreach (var a in AppInfo.get_all ())
            if (a is DesktopAppInfo && (((DesktopAppInfo) a).get_startup_wm_class () ?? "") == cls)
                return (DesktopAppInfo) a;
        return null;
    }

    /* That app's name; without an app, the last word of the class: rice.settings → Settings. */
    public string app_name (string cls) {
        var app = app_of (cls);
        if (app != null)
            return app.get_name ();
        var word = cls.substring (cls.last_index_of (".") + 1);
        if (word == "")
            return cls;
        var first = word.index_of_nth_char (1);
        return word.substring (0, first).up () + word.substring (first);
    }

    // ── Asking Hyprland, and the tests' events ──

    /* The name of the screen in use (DP-3), or null: the volume pop-up and the menus
     * open there. */
    public string? screen () {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (cmd_out ({"hyprctl", "-j", "activeworkspace"}));
        } catch (Error e) {
            return null;
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var node = root.get_object ().get_member ("monitor");
        return node != null && node.get_value_type () == typeof (string) ? node.get_string () : null;
    }

    // ── A log of its own, for a program nobody sees the stderr of ──

    /* Started by Hyprland, a program's stderr is /dev/null, and by systemd the journal, so
     * what it said before a crash is lost or far away. From here on stderr goes to
     * ~/.local/state/rice/NAME.log instead (one older copy kept), with a line when it starts
     * and one when it exits (log_line): a start without an exit is a crash, and what's above
     * it says why. A stderr somebody chose, a terminal or a file, stays; an app that's only ever
     * opened (Settings) keeps its log whenever it has no terminal (app). A program that started
     * itself again (a new build) has the log there already, and goes on with it. GTK, GLib and
     * libwayland write to descriptor 2 themselves, so that's what is pointed there. */
    public void keep_log (string name, string started = "", bool app = false) {
        Posix.Stat err, nowhere;
        if (Posix.stat ("/dev/null", out nowhere) != 0)
            return;
        if (Posix.fstat (2, out err) != 0)
            return;
        var log = Path.build_filename (STATE_DIR (), "rice", name + ".log");
        Posix.Stat st;
        var again = Posix.stat (log, out st) == 0 && st.st_dev == err.st_dev && st.st_ino == err.st_ino;
        if (app ? Posix.isatty (2) : !again && !Posix.S_ISSOCK (err.st_mode)
                                     && !(Posix.S_ISCHR (err.st_mode) && err.st_rdev == nowhere.st_rdev))
            return;
        if (DirUtils.create_with_parents (Path.get_dirname (log), 0777) != 0)
            return;
        if (Posix.stat (log, out st) == 0 && st.st_size > 256000)
            FileUtils.rename (log, log + ".old");
        var fd = Posix.open (log, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_APPEND, 0600);
        if (fd < 0)
            return;
        Posix.dup2 (fd, 2);
        Posix.close (fd);
        log_kept = true;
        log_line ("start", started);
    }

    bool log_kept = false;

    /* A line of the program's own in its log (keep_log); nothing when it keeps none. */
    public void log_line (string what, string more = "") {
        if (log_kept)
            printerr ("── %s %s (pid %d)%s\n", new DateTime.now_local ().format ("%F %T"), what, (int) Posix.getpid (),
                      more != "" ? " " + more : "");
    }

    /* Print a line for the tests (RICE_TEST_EVENTS=1): what happened, and when (µs). */
    public void event (string what) {
        if (Environment.get_variable ("RICE_TEST_EVENTS") == "1") {
            stdout.printf ("%s %" + int64.FORMAT + "\n", what, get_monotonic_time ());
            stdout.flush ();
        }
    }
}
