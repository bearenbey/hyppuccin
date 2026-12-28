/* hyppuccin.vala — the `hyppuccin` command: `hyppuccin update`
 * brings the desktop up to date and leaves your settings yours; `hyppuccin source` says
 * or changes where updates come from; `hyppuccin doctor`, `hyppuccin fetch` and
 * `hyppuccin greeter`. bin/hyppuccin is built from it (mk/hyppuccin.mk).
 *
 * The programs it runs are the built ones (bin/rice,
 * bin/desktop, bin/notifications, bin/plymouth-build); an update that brings new Vala
 * sources builds them (make) before anything reloads; bin/ and build/ are built, never
 * a file of the project's (the updater never sees them). */
namespace Hyppuccin {
    const string HELP = """hyppuccin brings the desktop up to date, and leaves your settings yours. It also
checks the desktop, shows what it runs on, and sets up its login screen.

    hyppuccin update            get the newest hyppuccin, merge it in, then `rice apply`
    hyppuccin update --check    only say whether there's an update (exit status 10 if there is)
    hyppuccin update --dry-run  show what an update would change, and change nothing
    hyppuccin update --verbose  also list each file it updated and drew

    hyppuccin source            say where updates come from
    hyppuccin source ADDRESS [BRANCH]
                                get updates from a fork or a spin of hyppuccin instead
                                (the next `hyppuccin update` brings its version)
    hyppuccin source --reset    get them from hyppuccin's own repository again

    hyppuccin doctor            check the whole desktop: `rice check`, Hyprland's config,
                                each bar program run once (not the weather or the
                                workspaces), the drawers, scripts and paths
                                (exit status 1 when it finds something)
    hyppuccin greeter           print the sudo commands that install the login screen
                                (greetd/config.toml)
    hyppuccin fetch             this desktop and the computer it runs on, beside the mug
                                (in a pipe, one "Label: value" line for each fact)

What an update leaves yours:
    rice.toml          every setting you changed keeps your value. The ones you never
                       changed follow hyppuccin's new defaults, and new ones arrive.
    files you edited   merged with hyppuccin's new version. Where you both changed the
                       same lines, your file stays as it is and hyppuccin's is set aside.
    files you added    your own themes and the like are left alone.
Theme modules (what `rice apply` renders from *.tmpl) and the boot-splash images are
never merged: they're redrawn from your theme afterwards. And nothing is lost. Your
old version of every file an update rewrites, and hyppuccin's version of every file
it leaves alone, wait in ~/.local/state/rice/update-<date>/, with everything it
printed (output.log).

This folder has to be a git clone of hyppuccin. The README's install steps,
arch-install.sh and the ISO all make one. It updates from the repository it came
from, until `hyppuccin source` says otherwise. For themes and settings, there's `rice`.""";

    string? root_dir = null;

    /* The project folder, resolved (the folder above bin/, or HYPPUCCIN_ROOT). */
    public string ROOT () {
        if (root_dir == null)
            root_dir = Common.resolve (Common.root ());
        return root_dir;
    }

    string env_or (string name, string fallback) {
        var v = Environment.get_variable (name);
        return v != null && v != "" ? v : fallback;
    }

    public string STATE () {
        return Common.folder_of ("XDG_STATE_HOME", Environment.get_home_dir () + "/.local/state") + "/rice";
    }

    public string RUNTIME () {
        return Common.folder_of ("XDG_RUNTIME_DIR", Environment.get_tmp_dir ());
    }

    /* the installed login screen (`hyppuccin greeter` puts it there; the tests point elsewhere) */
    public string GREETD () {
        return env_or ("HYPPUCCIN_GREETD", "/etc/greetd/config.toml");
    }

    public const string LEAD = "rice.toml";
    public const string[] UNION = {"desktop/apps.txt"};   // lists of names: where you both added lines, keep both
    public const int UPDATE_AVAILABLE = 10;                // `update --check`'s exit status when there is one

    /* never ask for a password; plain output */
    public string[] GIT_ENV () {
        var env = Environ.get ();
        env = Environ.set_variable (env, "GIT_TERMINAL_PROMPT", "0", true);
        return Environ.set_variable (env, "LC_ALL", "C", true);
    }

    // Set by `hyppuccin source` when updates start coming from somewhere else, cleared by
    // the next update that moves this clone: where its files came from, and their commit.
    // Commits only that source has aren't commits of your own.
    public const string MOVED_FROM = "hyppuccin.movedFrom";   // git config: "ADDRESS BRANCH"
    public const string MOVED_TIP = "refs/hyppuccin/moved-from";

    // An update that isn't finished yet: the commit it started from, and the one it brings.
    // Set before the first file is written, cleared once everything after it is done, so
    // the next `hyppuccin update` knows what's left (cmd_update).
    public const string BEGUN_FROM = "refs/hyppuccin/update-from";
    public const string BEGUN_TO = "refs/hyppuccin/update-to";

    /* What a file operation or a program couldn't do: its message says what and why,
     * then what to do; code the errno (keep_copies says its strerror). */
    public errordomain OSError {
        FAILED
    }

    OSError os_error (string doing, string path, int number = Posix.errno) {
        var e = new OSError.FAILED ("%s. Fix that, then try again.", Common.couldnt (doing, path, number));
        e.code = number;
        return e;
    }

    errordomain RunError {
        TIMEOUT,
        NOT_FOUND,
        FAILED
    }

    // ── Text ──

    /* Each line of a program's output, NUL bytes and all. Only "\n" ends one: a commit's
     * subject can hold any other line separator. */
    GenericArray<Bytes> lines_of (uint8[] d) {
        var out_lines = new GenericArray<Bytes> ();
        var start = 0;
        for (var i = 0; i < d.length; i++) {
            if (d[i] != '\n')
                continue;
            out_lines.add (new Bytes (d[start:i]));
            start = i + 1;
        }
        if (start < d.length)
            out_lines.add (new Bytes (d[start:d.length]));
        return out_lines;
    }

    public string[] splitlines (string text) {
        string[] out_lines = {};
        foreach (var b in lines_of (text.data))
            out_lines += text_of (b.get_data ());
        return out_lines;
    }

    /* Bytes as a string (they hold no NUL). */
    string text_of (uint8[] d) {
        var b = new StringBuilder.sized (d.length + 1);
        b.append_len ((string) d, d.length);
        return b.str;
    }

    /* The pieces between NUL bytes, as text: maxsplit + 1 of them at most (-1: all). */
    string[] fields (uint8[] d, int maxsplit = -1) {
        string[] out_fields = {};
        int start = 0;
        for (var i = 0; i < d.length; i++) {
            if (d[i] != 0 || (maxsplit >= 0 && out_fields.length >= maxsplit))
                continue;
            out_fields += text_of (d[start:i]);
            start = i + 1;
        }
        out_fields += text_of (d[start:d.length]);
        return out_fields;
    }

    /* Whether bytes are UTF-8 text (a NUL isn't). */
    bool is_text (uint8[] d) {
        return d.length == 0 || ((string) d).validate (d.length);
    }

    /* A file's text, "\r\n" and "\r" read as "\n". What isn't UTF-8 is an error, or with
     * replace a U+FFFD. */
    string read_text (string path, bool replace = false) throws GLib.Error {
        uint8[] data;
        FileUtils.get_data (path, out data);
        if (!replace && !is_text (data))
            throw new Leadfile.ValueError.INVALID ("%s isn't UTF-8 text", Term.home (path));
        var text = replace ? Term.decode (data) : text_of (data);
        return text.contains ("\r") ? text.replace ("\r\n", "\n").replace ("\r", "\n") : text;
    }

    // ── Paths ──

    bool is_link (string p) {
        Posix.Stat st;
        return Posix.lstat (p, out st) == 0 && Posix.S_ISLNK (st.st_mode);
    }

    bool exists (string p) {
        Posix.Stat st;
        return Posix.stat (p, out st) == 0;
    }

    bool lexists (string p) {
        Posix.Stat st;
        return Posix.lstat (p, out st) == 0;
    }

    bool is_dir (string p) {
        Posix.Stat st;
        return Posix.stat (p, out st) == 0 && Posix.S_ISDIR (st.st_mode);
    }

    bool is_file (string p) {
        Posix.Stat st;
        return Posix.stat (p, out st) == 0 && Posix.S_ISREG (st.st_mode);
    }

    string? readlink (string p) {
        try {
            return FileUtils.read_link (p);
        } catch (FileError e) {
            return null;
        }
    }

    string join (string a, string b) {
        return a.has_suffix ("/") ? a + b : a + "/" + b;
    }

    string dirname (string p) {
        return Path.get_dirname (p);
    }

    public delegate void Visit (string d, GenericArray<string> dirs, GenericArray<string> files);

    /* Each folder under top, top down, with its folders (links to folders too, not
     * followed) and its other names, in the order the folder lists them. visit may empty
     * dirs to go no deeper. */
    public void walk (string top, Visit visit) {
        var stack = new GenericArray<string> ();
        stack.add (top);
        while (stack.length > 0) {
            var d = stack[stack.length - 1];
            stack.remove_index (stack.length - 1);
            Dir dir;
            try {
                dir = Dir.open (d);
            } catch (FileError e) {
                continue;
            }
            var dirs = new GenericArray<string> ();
            var files = new GenericArray<string> ();
            string? name;
            while ((name = dir.read_name ()) != null)
                (is_dir (join (d, name)) ? dirs : files).add (name);
            visit (d, dirs, files);
            for (var i = (int) dirs.length - 1; i >= 0; i--) {
                var p = join (d, dirs[i]);
                if (!is_link (p))
                    stack.add (p);
            }
        }
    }

    /* How many names deep p is in top. */
    int depth (string p, string top) {
        var t = top.has_suffix ("/") && top != "/" ? top.substring (0, top.length - 1) : top;
        if (p == t)
            return 0;
        var r = p.substring (t.length);
        var n = 0;
        foreach (var part in r.split ("/"))
            if (part != "" && part != ".")
                n++;
        return n;
    }

    /* Your login name. */
    string getuser () {
        foreach (var name in new string[] {"LOGNAME", "USER", "LNAME", "USERNAME"}) {
            var v = Environment.get_variable (name);
            if (v != null && v != "")
                return v;
        }
        unowned Posix.Passwd? pw = Posix.getpwuid (Posix.getuid ());
        return pw != null ? pw.pw_name : Environment.get_user_name ();
    }

    // ── Running programs ──

    /* What a program did: its exit status (minus the signal that ended it), and what it printed. */
    class Ran : Object {
        public int code;
        public uint8[] out_data;
        public uint8[] err_data;
    }

    /* Run argv, with input on its stdin, and read all it prints, given `timeout` s (0: as
     * long as it takes). RunError when it can't start (NOT_FOUND: it isn't there), or past
     * its time (it's killed then). */
    Ran capture (string[] argv, string[]? env, Bytes? input = null, int timeout = 0) throws RunError {
        var flags = SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE;
        flags |= input != null ? SubprocessFlags.STDIN_PIPE : SubprocessFlags.STDIN_INHERIT;
        Subprocess p;
        try {
            var launcher = new SubprocessLauncher (flags);
            if (env != null)
                launcher.set_environ (env);
            p = launcher.spawnv (argv);
        } catch (GLib.Error e) {   // "git isn't installed. …"
            if (Common.is_missing (e, argv[0]))
                throw new RunError.NOT_FOUND ("%s", Common.not_run (e, argv[0]));
            throw new RunError.FAILED ("%s", Common.not_run (e, argv[0]));
        }
        var ctx = new MainContext ();
        ctx.push_thread_default ();
        Bytes? o = null, err = null;
        var done = false;
        var cancel = new Cancellable ();
        p.communicate_async.begin (input, cancel, (obj, res) => {
            try {
                p.communicate_async.end (res, out o, out err);
            } catch (GLib.Error e) {
            }
            done = true;
        });
        var late = false;
        TimeoutSource? t = null;
        if (timeout > 0) {
            t = new TimeoutSource.seconds (timeout);
            t.set_callback (() => {
                late = true;
                return GLib.Source.REMOVE;
            });
            t.attach (ctx);
        }
        while (!done && !late)
            ctx.iteration (true);
        if (t != null)
            t.destroy ();
        if (!done) {   // killed, and waited for (its pipes aren't read any further)
            p.force_exit ();
            cancel.cancel ();
            while (!done)
                ctx.iteration (true);
            wait_quietly (p);
            ctx.pop_thread_default ();
            throw new RunError.TIMEOUT ("%s", Common.no_answer (argv[0], timeout));
        }
        wait_quietly (p);
        ctx.pop_thread_default ();
        var r = new Ran ();
        r.code = p.get_if_exited () ? p.get_exit_status () : -p.get_term_sig ();
        r.out_data = o != null ? o.get_data () : new uint8[0];
        r.err_data = err != null ? err.get_data () : new uint8[0];
        return r;
    }

    void wait_quietly (Subprocess p) {
        try {
            p.wait ();
        } catch (GLib.Error e) {
        }
    }

    /* Wait for p, given `timeout` s: false (and it's killed) when it took longer. */
    bool wait_for (Subprocess p, int timeout) {
        var ctx = new MainContext ();
        ctx.push_thread_default ();
        var done = false;
        p.wait_async.begin (null, (obj, res) => {
            try {
                p.wait_async.end (res);
            } catch (GLib.Error e) {
            }
            done = true;
        });
        var late = false;
        var t = new TimeoutSource.seconds (timeout);
        t.set_callback (() => {
            late = true;
            return GLib.Source.REMOVE;
        });
        t.attach (ctx);
        while (!done && !late)
            ctx.iteration (true);
        t.destroy ();
        if (!done) {
            p.force_exit ();
            while (!done)
                ctx.iteration (true);
        }
        ctx.pop_thread_default ();
        return !late;
    }

    /* git -C ROOT ARGS, with your own settings that would change what it prints turned off →
     * its stdout, as bytes. check: a failure ends hyppuccin with what git said. */
    public uint8[] git_raw (string[] args, Bytes? stdin = null, int timeout = 60, bool check = true) {
        string[] argv = {"git", "-C", ROOT (), "-c", "core.quotepath=off", "-c", "log.showSignature=false"};
        foreach (var a in args)
            argv += a;
        Ran r;
        try {
            r = capture (argv, GIT_ENV (), stdin, timeout);
        } catch (RunError e) {
            if (e is RunError.TIMEOUT)
                Term.die ("git %s took too long. Check your internet connection, then try again.".printf (args[0]));
            if (e is RunError.NOT_FOUND)
                Term.die ("git isn't installed. Install it (sudo pacman -S git), then update again.");
            crash (e);
        }
        if (check && r.code != 0) {
            stop_if_interrupted ();   // Ctrl + C stops git too
            var err = Common.no_stop (Term.decode (r.err_data).strip ());
            Term.die ("git %s failed: %s. Fix what it says, then try again.".printf (args[0], Common.first_chars (err, 400)));
        }
        return r.out_data;
    }

    /* The same, as text. */
    public string git (string[] args, int timeout = 60, bool check = true) {
        return text_of (git_raw (args, null, timeout, check));
    }

    public bool git_ok (string[] args) {
        string[] argv = {"git", "-C", ROOT ()};
        foreach (var a in args)
            argv += a;
        try {
            return capture (argv, GIT_ENV ()).code == 0;
        } catch (RunError e) {
            return false;
        }
    }

    /* Run a program, its output dropped, given 30 s: whether it succeeded. */
    public bool run (string[] cmd) {
        try {
            var p = new Subprocess.newv (cmd, SubprocessFlags.STDIN_INHERIT | SubprocessFlags.STDOUT_SILENCE
                                         | SubprocessFlags.STDERR_SILENCE);
            return wait_for (p, 30) && p.get_if_exited () && p.get_exit_status () == 0;
        } catch (GLib.Error e) {
            return false;
        }
    }

    /* An error nothing else catches: say it, and exit 1. */
    [NoReturn]
    void crash (GLib.Error e) {
        var why = e.message;
        Term.die (why.has_prefix ("couldn't ") ? "C" + why.substring (1) : why);
    }

    /* "%h %s" of each commit in revs (git log's: a list) that other's history doesn't have,
     * under any id. A rewritten commit keeps its author time, and either its subject (files
     * taken out of old history) or its files (a new message).
     * stop: newest first, only those before the first one other has: what's new after a
     * rewrite, even when other's history is shallow (the ISO's copy). */
    public string[] unique_commits (string[] revs, string other, bool stop = false) {
        var known = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var line in lines_of (git_raw ({"log", "--format=s %at %s%x00t %at %T", other})))
            foreach (var part in fields (line.get_data ()))
                known[part] = true;
        string[] out_commits = {};
        string[] args = {"log", "--format=s %at %s%x00t %at %T%x00%h %s"};
        foreach (var r in revs)
            args += r;
        foreach (var line in lines_of (git_raw (args))) {
            var f = fields (line.get_data (), 2);
            if (f.length < 3)
                crash (new OSError.FAILED ("git log gave a line hyppuccin can't read: %s. Try again.",
                                           Term.decode (line.get_data ())));
            if (known.contains (f[0]) || known.contains (f[1])) {
                if (stop)
                    break;
                continue;
            }
            out_commits += f[2];
        }
        return out_commits;
    }

    /* "ADDRESS BRANCH" this clone's files came from when `hyppuccin source` changed where
     * updates come from, until an update moves them; else "". */
    public string moved_from () {
        return git ({"config", "--get", MOVED_FROM}, 60, false).strip ();
    }

    public void forget_move () {
        git ({"config", "--unset", MOVED_FROM}, 60, false);
        git ({"update-ref", "-d", MOVED_TIP}, 60, false);
    }

    /* The commit a ref names, or "". */
    string commit (string name) {
        return git ({"rev-parse", "-q", "--verify", name + "^{commit}"}, 60, false).strip ();
    }

    void begin (string from, string to) {   // both, or neither
        git_raw ({"update-ref", "--stdin"}, new Bytes ("update %s %s\nupdate %s %s\n".printf (BEGUN_FROM, from, BEGUN_TO, to).data));
    }

    void finished () {
        git ({"update-ref", "-d", BEGUN_FROM}, 60, false);
        git ({"update-ref", "-d", BEGUN_TO}, 60, false);
    }

    // ── What changed where ──────────────────────────────────────────────────

    /* bin/ and build/ are what make builds: never one of the project's files. */
    public bool built (string path) {
        return path == "bin" || path == "build" || path.has_prefix ("bin/") || path.has_prefix ("build/");
    }

    /* One file in a commit: its mode and blob id. */
    public class Entry : Object {
        public string mode;
        public string oid;

        public Entry (string mode, string oid) {
            this.mode = mode;
            this.oid = oid;
        }

        public bool equal (Entry? other) {
            return other != null && mode == other.mode && oid == other.oid;
        }
    }

    /* {path: (mode, blob id)} of every file in a commit (but the built ones). */
    public HashTable<string, Entry> tree (string rev) {
        var out_tree = new HashTable<string, Entry> (str_hash, str_equal);
        var raw = git_raw ({"ls-tree", "-r", "-z", "--full-tree", rev});
        foreach (var entry in fields (raw)) {
            if (entry == "")
                continue;
            var tab = entry.index_of_char ('\t');
            var meta = entry.substring (0, tab).split (" ");
            var path = entry.substring (tab + 1);
            if (meta.length == 3 && meta[1] == "blob" && !built (path))
                out_tree[path] = new Entry (meta[0], meta[2]);
        }
        return out_tree;
    }

    /* The paths git sees taken out between two commits (renames as delete + add). */
    public HashTable<string, bool> removed_between (string old, string new_rev) {
        var out_set = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var p in fields (git_raw ({"diff", "--name-only", "-z", "--no-renames", "--diff-filter=D", old, new_rev})))
            if (p != "" && !built (p))
                out_set[p] = true;
        return out_set;
    }

    /* {blob id: content}, read with one `git cat-file --batch`. */
    public HashTable<string, Bytes> blobs (string[] given) {
        var out_blobs = new HashTable<string, Bytes> (str_hash, str_equal);
        var unique = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var o in given)
            unique[o] = true;
        string[] keys = {};
        foreach (var o in unique.get_keys ())
            keys += o;
        if (keys.length == 0)
            return out_blobs;
        var oids = Common.sorted (keys);
        var input = new StringBuilder ();
        foreach (var o in oids)
            input.append (o + "\n");
        var raw = git_raw ({"cat-file", "--batch"}, new Bytes (input.str.data), 300);
        var pos = 0;
        foreach (var o in oids) {
            var nl = pos;
            while (nl < raw.length && raw[nl] != '\n')
                nl++;
            var meta = text_of (raw[pos:nl]).split (" ");
            if (meta.length != 3)
                crash (new OSError.FAILED ("git cat-file gave a line hyppuccin can't read: %s. Try again.",
                                           text_of (raw[pos:nl])));
            var size = (int) int64.parse (meta[2], 10);
            out_blobs[meta[0]] = new Bytes (raw[nl + 1:nl + 1 + size]);
            pos = nl + 1 + size + 1;
        }
        return out_blobs;
    }

    /* A file in this folder as git would see it: its mode ("dir" for a folder) and content. */
    public class Local : Object {
        public string mode;
        public Bytes? data;

        public Local (string mode, Bytes? data) {
            this.mode = mode;
            this.data = data;
        }
    }

    public Local? local (string path) {
        var p = join (ROOT (), path);
        if (is_link (p))
            return new Local ("120000", new Bytes ((readlink (p) ?? "").data));
        Posix.Stat st;
        if (Posix.stat (p, out st) != 0)
            return null;
        if (!Posix.S_ISREG (st.st_mode))   // a folder, or a pipe, which a read would wait for: in the way
            return new Local ("dir", null);
        uint8[] data;
        try {
            FileUtils.get_data (p, out data);
        } catch (FileError e) {
            if (Posix.access (p, Posix.R_OK) != 0)
                crash (os_error ("read", p));
            crash (e);
        }
        return new Local ((st.st_mode & 0100) != 0 ? "100755" : "100644", new Bytes (data));
    }

    /* What's in the way of a new file: the nearest folder of its path that's a file or a
     * link here, or null. A link to a folder is in nobody's way. */
    string? blocked (string path) {
        for (var slash = path.last_index_of_char ('/'); slash > 0; slash = path.substring (0, slash).last_index_of_char ('/')) {
            var parent = path.substring (0, slash);
            if (lexists (join (ROOT (), parent)))
                return is_dir (join (ROOT (), parent)) ? null : parent;
        }
        return null;
    }

    /* A folder of path that the update takes away as a file or a link, or null. */
    string? under (string path, HashTable<string, bool> deleted) {
        for (var slash = path.index_of_char ('/'); slash >= 0; slash = path.index_of_char ('/', slash + 1))
            if (deleted.contains (path.substring (0, slash)))
                return path.substring (0, slash);
        return null;
    }

    /* A git file mode as file permissions. */
    public int perm (string? mode) {
        return mode == "100755" ? 0755 : 0644;
    }

    /* The same for a file that replaces, or copies, the one at path: one you closed to others
     * stays closed. */
    int perm_like (string? mode, string path) {
        Posix.Stat st;
        if (Posix.lstat (path, out st) != 0 || !Posix.S_ISREG (st.st_mode))
            return perm (mode);
        var may = (int) (st.st_mode & 0666);
        return mode == "100755" ? may | ((may & 0444) >> 2) : may;
    }

    /* Images bin/plymouth-build draws from your theme (tracked, like the rendered modules). */
    public bool drawn (string path) {
        return path == "hypr/lock-mug.png" || (path.has_prefix ("plymouth/rice/") && path.has_suffix (".png"));
    }

    public bool same (Json.Node? a, Json.Node? b) {
        return a != null && b != null && Leadfile.toml_value (a) == Leadfile.toml_value (b);
    }

    public string setting (string? sec, string key) {
        return sec != null && sec != "" ? "%s.%s".printf (sec, Leadfile.toml_key (key)) : Leadfile.toml_key (key);
    }

    public string shown (Json.Node v) {
        var s = Leadfile.toml_value (v);
        return s.char_count () <= 60 ? s : Common.first_chars (s, 57) + "…";
    }

    /* One setting of merge_settings' answer: (sec, key, val), and for a kept one hyppuccin's
     * new default when it moved (now; null when it didn't). */
    public class Setting : Object {
        public string? sec;
        public string key;
        public Json.Node val;
        public Json.Node? now;

        public Setting (string? sec, string key, Json.Node val, Json.Node? now = null) {
            this.sec = sec;
            this.key = key;
            this.val = val;
            this.now = now;
        }
    }

    /* The [[names]] that stand more than once in a TOML text. */
    string[] table_lists (string text) {
        var seen = new GenericSet<string> (str_hash, str_equal);
        string[] twice = {};
        foreach (var line in text.split ("\n")) {
            var l = line.strip ();
            var end = l.index_of ("]]");
            if (l.has_prefix ("[[") && end > 0 && !seen.add (l.substring (2, end - 2).strip ()))
                twice += l.substring (2, end - 2).strip ();
        }
        return twice;
    }

    /* hyppuccin's new rice.toml with your settings in it → (text, kept, dropped, new).
     *
     * Per setting: a value you changed (or added) stays yours; one you never changed
     * follows hyppuccin (its new default, or gone if hyppuccin dropped it); one you deleted
     * stays deleted, which keeps it at hyppuccin's default (tools/leadfile.vala DEFAULTS),
     * unless hyppuccin changed its value: then it's back, at the new one. Starting from
     * hyppuccin's file keeps its new comments. Errors: ValueError, saying what doesn't read
     * (Toml.mistake) or which section isn't there. */
    public string merge_settings (string base_text, string ours, string theirs, out GenericArray<Setting> kept,
                                  out GenericArray<Setting> dropped, out GenericArray<Setting> new_settings)
                                  throws Leadfile.ValueError {
        kept = new GenericArray<Setting> ();
        dropped = new GenericArray<Setting> ();
        new_settings = new GenericArray<Setting> ();
        try {
            var b = Leadfile.key_values (base_text);
            var o = Leadfile.key_values (ours);
            var t = Leadfile.key_values (theirs);
            foreach (var name in table_lists (ours))   // twice: the two tables would become one
                throw new Leadfile.ValueError.INVALID ("[[%s]] is a list of tables", name);
            var text = theirs;
            foreach (var e in o.entries) {
                var val = e.value;
                var old = b.get (e.section, e.key);
                var now = t.get (e.section, e.key);
                if (same (val, old) || same (val, now))
                    continue;
                if (old != null && now == null) {   // hyppuccin dropped (or renamed) it
                    dropped.add (new Setting (e.section, e.key, val));
                    continue;
                }
                try {
                    text = Leadfile.with_key (text, e.section, e.key, val);
                } catch (Leadfile.KeyError k) {     // a section only you have
                    try {
                        text = Leadfile.with_key (rstrip_nl (text) + "\n\n[%s]\n".printf (e.section), e.section, e.key, val);
                    } catch (Leadfile.KeyError k2) {
                        throw new Leadfile.ValueError.INVALID ("%s", k2.message);
                    }
                }
                kept.add (new Setting (e.section, e.key, val, old == null || same (now, old) ? null : now));
            }
            foreach (var e in b.entries) {
                if (o.contains (e.section, e.key))
                    continue;
                var now = t.get (e.section, e.key);
                if (now != null && same (now, e.value))
                    text = Leadfile.without_key (text, e.section, e.key);
            }
            foreach (var e in t.entries)
                if (!b.contains (e.section, e.key) && !o.contains (e.section, e.key))
                    new_settings.add (new Setting (e.section, e.key, e.value));
            Toml.parse (text);   // never write a rice.toml that doesn't parse
            return text;
        } catch (Toml.Error e) {   // "yours, line 3: a value TOML can't read (text needs quotes)"
            string[] whose = {ours, "yours", theirs, "hyppuccin's", base_text, "the one before"};
            for (var i = 0; i < whose.length; i += 2) {   // the line in its own file, not in a value
                try {
                    Toml.parse (whose[i]);
                } catch (Toml.Error whole) {
                    throw new Leadfile.ValueError.INVALID ("%s, %s", whose[i + 1], Toml.mistake (whole));
                }
            }
            throw new Leadfile.ValueError.INVALID ("%s", Toml.mistake (e));
        }
    }

    string rstrip_nl (string s) {
        var end = s.length;
        while (end > 0 && s[end - 1] == '\n')
            end--;
        return s.substring (0, end);
    }

    string make_tmp_dir () throws GLib.Error {
        return DirUtils.make_tmp ("tmp.XXXXXXXX");
    }

    /* git merge-file: the merged content, and the number of conflicts. */
    public Bytes merge_file (Bytes ours, Bytes base_data, Bytes theirs, bool union, out int conflicts) {
        string d;
        try {
            d = make_tmp_dir ();
        } catch (GLib.Error e) {
            crash (e);
        }
        string[] argv = {"git", "merge-file", "-p", "-L", "yours", "-L", "before", "-L", "hyppuccin"};
        if (union)
            argv += "--union";
        string[] names = {"yours", "before", "hyppuccin"};
        Bytes[] datas = {ours, base_data, theirs};
        for (var i = 0; i < 3; i++) {
            try {
                FileUtils.set_data (d + "/" + names[i], datas[i].get_data ());
            } catch (FileError e) {
                rmtree (d);
                crash (e);
            }
            argv += d + "/" + names[i];
        }
        Ran r;
        try {
            r = capture (argv, GIT_ENV ());
        } catch (RunError e) {
            crash (e);
        } finally {
            foreach (var n in names)
                FileUtils.unlink (d + "/" + n);
            DirUtils.remove (d);
        }
        conflicts = 0 <= r.code < 128 ? r.code : 1;   // >= 128: it failed
        return new Bytes (r.out_data);
    }

    /* One file of the update. kind: update | delete | chmod | merge | settings | keep |
     * redraw. An update step has is_new for a file the old version didn't have. */
    public class Step : Object {
        public string kind;
        public string path;
        public Bytes? data;
        public string? mode;
        public string why;
        public bool is_new;
        public bool save;   // a redraw step: yours is set aside first
        // a settings step: the two versions it merges yours with, and what it found
        public string base_text;
        public string theirs_text;
        public GenericArray<Setting> kept;
        public GenericArray<Setting> dropped;
        public GenericArray<Setting> new_settings;

        public Step (string kind, string path, Bytes? data = null, string? mode = null, string why = "") {
            this.kind = kind;
            this.path = path;
            this.data = data;
            this.mode = mode;
            this.why = why;
        }
    }

    bool same_data (Bytes? a, Bytes? b) {
        if (a == null || b == null)
            return a == null && b == null;
        return a.compare (b) == 0;
    }

    bool has_nul (Bytes b) {
        foreach (var c in b.get_data ())
            if (c == 0)
                return true;
        return false;
    }

    /* What updating from head to target does to each file it changes. */
    public GenericArray<Step> plan (string head_rev, string target) {
        var base_tree = tree (head_rev), theirs = tree (target);
        string[] paths = {};
        foreach (var p in base_tree.get_keys ())
            if (!base_tree[p].equal (theirs[p]))
                paths += p;
        foreach (var p in theirs.get_keys ())
            if (!base_tree.contains (p))
                paths += p;
        paths = Common.sorted (paths);
        string[] oids = {};
        foreach (var p in paths) {
            if (base_tree.contains (p))
                oids += base_tree[p].oid;
            if (theirs.contains (p))
                oids += theirs[p].oid;
        }
        var content = blobs (oids);
        var steps = new GenericArray<Step> ();
        var deleted = new HashTable<string, bool> (str_hash, str_equal);
        string[] folders = {};   // hyppuccin has a file or a link where a folder is here
        foreach (var p in paths) {   // a folder's own name comes before what's in it
            var b = base_tree[p];
            var t = theirs[p];
            var goes = under (p, deleted);   // a file or a link that makes room for this one's folder
            var o = goes == null ? local (p) : null;
            Bytes? b_data = b != null ? content[b.oid] : null;
            string? t_mode = t != null ? t.mode : null;
            Bytes? t_data = t != null ? content[t.oid] : null;
            string? o_mode = o != null ? o.mode : null;
            Bytes? o_data = o != null ? o.data : null;

            if (o_mode == "dir") {
                folders += p;   // once it's known what leaves it
            } else if (o == null && t != null && goes == null && blocked (p) != null) {
                steps.add (new Step ("keep", p, t_data, t_mode, "a file of yours is in the way"));
            } else if (drawn (p) || theirs.contains (p + ".tmpl")) {   // drawn from your theme: never merged
                if (o != null && t != null) {
                    var s = new Step ("redraw", p);
                    // not drawn until now: what's there is your own, not a rendering
                    s.save = !drawn (p) && !base_tree.contains (p + ".tmpl") && !same_data (o_data, b_data);
                    steps.add (s);
                } else
                    take (steps, p, b, t, o, t_data, t_mode);             // new: a stand-in until it's drawn
            } else if (base_tree.contains (p + ".tmpl")) {   // no longer generated: yours was only a rendering
                take (steps, p, b, t, o, t_data, t_mode);
            } else if (same_data (o_data, t_data)) {          // you have it already (or both deleted it)
                if (t != null && o_mode != t_mode)
                    steps.add (new Step ("chmod", p, null, t_mode));
            } else if (same_data (o_data, b_data)) {          // you never changed it
                take (steps, p, b, t, o, t_data, t_mode);
                if (p == LEAD && b != null && t != null) {   // apply () looks again
                    steps[steps.length - 1].base_text = text_of (b_data.get_data ());
                    steps[steps.length - 1].theirs_text = text_of (t_data.get_data ());
                }
            } else if (o != null && b != null && t != null && "120000" in new string[] {o_mode, b.mode, t_mode}) {
                steps.add (new Step ("keep", p, t_data, t_mode, o_mode == "120000" ? "yours is a link" : "yours isn't a link"));
            } else if (p == LEAD && o != null && t != null && b != null) {
                try {
                    if (!is_text (o_data.get_data ()))
                        throw new Leadfile.ValueError.INVALID ("yours isn't UTF-8 text");
                    if (!is_text (b_data.get_data ()) || !is_text (t_data.get_data ()))
                        throw new Leadfile.ValueError.INVALID ("hyppuccin's isn't UTF-8 text");
                    var base_text = text_of (b_data.get_data ());
                    var ours = text_of (o_data.get_data ());
                    var theirs_text = text_of (t_data.get_data ());
                    GenericArray<Setting> kept, dropped, new_settings;
                    var text = merge_settings (base_text, ours, theirs_text, out kept, out dropped, out new_settings);
                    var s = new Step ("settings", p, new Bytes (text.data), t_mode);
                    s.base_text = base_text;
                    s.theirs_text = theirs_text;
                    s.kept = kept;
                    s.dropped = dropped;
                    s.new_settings = new_settings;
                    steps.add (s);
                } catch (Leadfile.ValueError e) {
                    steps.add (new Step ("keep", p, t_data, t_mode, "couldn't merge the settings: %s".printf (e.message)));
                }
            } else if (o == null) {
                steps.add (new Step ("keep", p, t_data, t_mode, "you deleted it"));
            } else if (t == null) {
                steps.add (new Step ("keep", p, null, null, "hyppuccin removed it, and yours stays"));
            } else if (b == null) {
                steps.add (new Step ("keep", p, t_data, t_mode, "you have a file of your own there"));
            } else if (has_nul (o_data) || has_nul (b_data) || has_nul (t_data)) {
                steps.add (new Step ("keep", p, t_data, t_mode, "you changed it, and it isn't text"));
            } else {
                int conflicts;
                var merged = merge_file (o_data, b_data, t_data, p in UNION, out conflicts);
                if (conflicts != 0)
                    steps.add (new Step ("keep", p, t_data, t_mode, "you and hyppuccin changed the same lines"));
                else
                    steps.add (new Step ("merge", p, merged, t_mode));
            }
            if (steps.length > 0 && steps[steps.length - 1].path == p && steps[steps.length - 1].kind == "delete")
                deleted[p] = true;
        }
        foreach (var p in folders) {   // last: apply () empties the folder before
            var t = theirs[p];
            if (t != null && emptied (p, deleted, {}))
                take (steps, p, base_tree[p], t, null, content[t.oid], t.mode);
            else
                steps.add (new Step ("keep", p, t != null ? content[t.oid] : null, t != null ? t.mode : null,
                                     "a folder of yours is in the way"));
        }
        return steps;
    }

    /* hyppuccin's version (or its deletion) */
    void take (GenericArray<Step> steps, string p, Entry? b, Entry? t, Local? o, Bytes? t_data, string? t_mode) {
        if (t != null) {
            var s = new Step ("update", p, t_data, t_mode);
            s.is_new = b == null;
            steps.add (s);
        } else if (o != null) {
            steps.add (new Step ("delete", p));
        }
    }

    // ── Writing it ──────────────────────────────────────────────────────────

    void write_bytes (string path, Bytes data) throws OSError {
        var fd = Posix.open (path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC | Posix.O_CLOEXEC, 0666);
        if (fd < 0)
            throw os_error ("write", path);
        unowned uint8[] d = data.get_data ();
        size_t done = 0;
        while (done < d.length) {
            var n = Posix.write (fd, (uint8*) d + done, d.length - done);
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (n < 0) {
                var e = os_error ("write", path);
                Posix.close (fd);
                throw e;
            }
            done += n;
        }
        if (Posix.close (fd) != 0)
            throw os_error ("write", path);
    }

    void mkdirs (string dir) throws OSError {
        if (is_dir (dir))
            return;
        if (DirUtils.create_with_parents (dir, 0777) != 0)
            throw os_error ("make", dir);
    }

    /* Write one file in a single step (a running app never sees half of it). like: the file
     * it's a copy of, for its permissions; else the one it replaces. */
    public void put (string path, Bytes data, string? mode, string? root = null, string? like = null) throws OSError {
        var dst = join (root ?? ROOT (), path);
        mkdirs (dirname (dst));
        var tmp = join (dirname (dst), "." + Path.get_basename (dst) + ".hyppuccin-new");
        if (lexists (tmp) && Posix.unlink (tmp) != 0)
            throw os_error ("remove", tmp);
        try {
            if (mode == "120000") {
                if (Posix.symlink (text_of (data.get_data ()), tmp) != 0)
                    throw os_error ("write", tmp);
            } else {
                write_bytes (tmp, data);
                if (Posix.chmod (tmp, (Posix.mode_t) perm_like (mode, like ?? dst)) != 0)
                    throw os_error ("change", tmp);
            }
            if (FileUtils.rename (tmp, dst) != 0)
                throw os_error ("write", dst);
        } catch (OSError e) {
            Posix.unlink (tmp);   // never leave a piece of it behind
            throw e;
        }
    }

    /* Take a file out of the project, and each folder that leaves empty. */
    public void remove (string path) throws OSError {
        var p = join (ROOT (), path);
        Posix.Stat st;
        if (Posix.lstat (p, out st) == 0 && (Posix.S_ISLNK (st.st_mode) || Posix.S_ISREG (st.st_mode))
            && Posix.unlink (p) != 0)
            throw os_error ("remove", p);
        var d = dirname (p);
        while (d != ROOT () && is_dir (d) && !is_link (d) && empty (d)) {   // a folder you linked elsewhere stays
            if (Posix.rmdir (d) != 0)
                throw os_error ("remove", d);
            d = dirname (d);
        }
    }

    bool empty (string dir) {
        try {
            return Dir.open (dir).read_name () == null;
        } catch (FileError e) {
            return false;
        }
    }

    // Ctrl + C while the files are written: said, and the update stops at the next file
    int interrupted = 0;

    void on_interrupt (int sig) {
        interrupted = 1;
    }

    void stop_if_interrupted () {
        if (AtomicInt.get (ref interrupted) != 0)
            Term.die ("The update was interrupted. Run hyppuccin update again to finish it.");
    }

    /* Write the planned files. Your version of a file is saved before it's rewritten or
     * removed. */
    public void apply (GenericArray<Step> steps, string backup) throws OSError {
        foreach (var s in steps) {
            stop_if_interrupted ();
            // rice.toml under its lock, from the look to the write: Settings may have saved
            // something since the plan, or be about to
            Leadfile.Lock? held = null;
            if (s.path == LEAD) {
                try {
                    held = Leadfile.locked ();
                } catch (GLib.Error e) {
                    crash (e);
                }
            }
            if (s.kind == "update" && s.base_text != null) {   // a rice.toml you hadn't changed: still so?
                var now = local (LEAD);
                if (now != null && now.data != null && !same_data (now.data, new Bytes (s.base_text.data)))
                    s.kind = "settings";
            }
            if (s.kind == "update" || s.kind == "merge" || s.kind == "delete" || s.save) {
                var old = local (s.path);
                if (old != null && old.mode != "dir")
                    put (s.path, old.data, old.mode, backup + "/yours", join (ROOT (), s.path));
            }
            if (s.kind == "update" || s.kind == "merge") {
                put (s.path, s.data, s.mode);
            } else if (s.kind == "delete") {
                remove (s.path);
            } else if (s.kind == "chmod") {
                var p = join (ROOT (), s.path);
                if (Posix.chmod (p, (Posix.mode_t) perm_like (s.mode, p)) != 0)
                    throw os_error ("change", p);
            } else if (s.kind == "settings") {
                string ours;
                var was = local (LEAD);   // letter for letter, its line ends too: the copy that's kept
                try {
                    ours = read_text (join (ROOT (), LEAD));
                } catch (GLib.Error e) {
                    crash (e);
                }
                string text;
                try {
                    GenericArray<Setting> kept, dropped, new_settings;
                    text = merge_settings (s.base_text, ours, s.theirs_text, out kept, out dropped, out new_settings);
                    s.kept = kept;
                    s.dropped = dropped;
                    s.new_settings = new_settings;
                } catch (Leadfile.ValueError e) {
                    s.kind = "keep";
                    s.why = "couldn't merge the settings: %s".printf (e.message);
                    s.data = new Bytes (s.theirs_text.data);
                    put (LEAD, s.data, s.mode, backup + "/hyppuccin");
                    continue;
                }
                put (LEAD, was.data, s.mode, backup + "/yours", join (ROOT (), LEAD));
                try {
                    Leadfile.write_atomic (join (ROOT (), LEAD), text);
                } catch (GLib.Error e) {
                    crash (e);
                }
            } else if (s.kind == "keep" && s.data != null) {
                put (s.path, s.data, s.mode, backup + "/hyppuccin");
            }
        }
    }

    /* A link and the path in the project it points at. */
    public class Link : Object {
        public string link;
        public string rel;

        public Link (string link, string rel) {
            this.link = link;
            this.rel = rel;
        }
    }

    [CCode (cname = "renameat2", cheader_filename = "stdio.h", feature_test_macro = "_GNU_SOURCE")]
    extern int renameat2 (int from_dir, string from, int to_dir, string to, uint flags);
    const uint RENAME_EXCHANGE = 2;

    /* The links in ~/.config and ~/.local/share to something in this project (what
     * install.sh made). */
    public GenericArray<Link> project_links () {
        var out_links = new GenericArray<Link> ();
        var home_dir = Environment.get_home_dir ();
        string[] tops = {Common.folder_of ("XDG_CONFIG_HOME", home_dir + "/.config"), Common.folder_of ("XDG_DATA_HOME", home_dir + "/.local/share")};
        var root = ROOT ();
        foreach (var top in tops) {
            walk (top, (d, dirs, files) => {
                string[] names = {};
                foreach (var n in dirs)
                    names += n;
                foreach (var n in files)
                    names += n;
                foreach (var n in names) {
                    var link = join (d, n);
                    if (!is_link (link))
                        continue;
                    var target = Common.resolve (link);
                    if (target != root && target.has_prefix (root + "/"))
                        out_links.add (new Link (normal_path (link), target.substring (root.length + 1)));
                }
                if (depth (d, top) >= 3)
                    dirs.remove_range (0, dirs.length);   // links are made a few folders deep: no need to walk app data
            });
        }
        return out_links;
    }

    /* A path in its plain form: no "//", no "/./", no "/" at the end. */
    string normal_path (string p) {
        string[] parts = {};
        foreach (var part in p.split ("/"))
            if (part != "" && part != ".")
                parts += part;
        return (p.has_prefix ("/") ? "/" : "") + string.joinv ("/", parts);
    }

    void rmtree (string path) {
        if (is_link (path) || !is_dir (path)) {
            FileUtils.unlink (path);
            return;
        }
        try {
            var dir = Dir.open (path);
            string? name;
            while ((name = dir.read_name ()) != null)
                rmtree (join (path, name));
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    }

    /* A link in ~/.config or ~/.local/share to a file (or folder) this update took out of
     * the project becomes a copy of it as it was, so the app, and a config of yours that
     * includes the file, keep working. becomes_copies () predicts it. */
    public void keep_copies (string old) {
        var removed = removed_between (old, "HEAD");
        var before = new HashTable<string, Entry> (str_hash, str_equal);
        string[] order = {};
        if (removed.length > 0) {
            var t = tree (old);
            string[] keys = {};
            foreach (var p in t.get_keys ())
                keys += p;
            foreach (var p in Common.sorted (keys)) {
                if (removed.contains (p)) {
                    before[p] = t[p];
                    order += p;
                }
            }
        }
        if (before.length == 0)
            return;
        foreach (var l in project_links ()) {
            var rel = l.rel;
            if (exists (join (ROOT (), rel)))
                continue;
            string[] gone = {};
            foreach (var p in order)
                if (p == rel || p.has_prefix (rel + "/"))
                    gone += p;
            if (gone.length == 0)
                continue;
            string[] oids = {};
            foreach (var p in gone)
                oids += before[p].oid;
            var data = blobs (oids);
            var new_dir = join (dirname (l.link), "." + Path.get_basename (l.link) + ".hyppuccin-new");
            try {
                if (gone.length == 1 && gone[0] == rel) {   // a file: put () swaps the link for it in one step
                    put (Path.get_basename (l.link), data[before[rel].oid], before[rel].mode, dirname (l.link));
                } else {                                     // a folder: built next to the link, then swapped in
                    rmtree (new_dir);
                    foreach (var p in gone)
                        put (p.substring (rel.length + 1), data[before[p].oid], before[p].mode, new_dir);
                    if (renameat2 (Posix.AT_FDCWD, new_dir, Posix.AT_FDCWD, l.link, RENAME_EXCHANGE) == 0) {   // in one step
                        Posix.unlink (new_dir);   // the link now
                    } else {                      // a filesystem that can't
                        var leads = FileUtils.read_link (l.link);
                        if (Posix.unlink (l.link) != 0)
                            throw os_error ("replace", l.link);
                        if (FileUtils.rename (new_dir, l.link) != 0) {
                            var err = os_error ("replace", l.link);
                            FileUtils.symlink (leads, l.link);
                            throw err;
                        }
                    }
                }
            } catch (GLib.Error e) {
                rmtree (new_dir);
                Term.warn ("%s points at a file hyppuccin removed, and copying it failed (%s). ".printf (Term.home (l.link), (e is OSError) ? Posix.strerror (e.code) : e.message)
                           + "Its last version is in git: git -C %s show %s:%s".printf (in_command (ROOT ()), Common.first_chars (old, 12), rel));
                continue;
            }
            Term.did ("%s is now your own copy %s(hyppuccin removed it)%s".printf (Term.home (l.link), Term.MUTED, Term.R));
        }
    }

    /* Whether the update takes a folder of the project away: remove () deletes a file, then
     * each folder that leaves empty, going up. A file it writes there, or anything else in
     * it (a file of yours, an empty folder), keeps the folder. */
    public bool emptied (string folder, HashTable<string, bool> deleted, string[] written) {
        foreach (var p in written)
            if (p.has_prefix (folder + "/"))
                return false;
        var left = new HashTable<string, HashTable<string, bool>> (str_hash, str_equal);   // each folder under it → the names that stay in it
        string[] order = {};
        var root = ROOT ();
        walk (join (root, folder), (d, dirs, files) => {
            var here = normal_path (d).substring (root.length + 1);
            var names = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var n in dirs)
                if (!deleted.contains (here + "/" + n))
                    names[n] = true;
            foreach (var n in files)
                if (!deleted.contains (here + "/" + n))
                    names[n] = true;
            left[here] = names;
            order += here;
        });
        var up = new HashTable<string, bool> (str_hash, str_equal);   // where remove () looks
        foreach (var p in deleted.get_keys ()) {
            var d = p;
            while (d.contains ("/")) {
                d = d.substring (0, d.last_index_of_char ('/'));
                up[d] = true;
            }
        }
        // deepest first, as remove () goes up
        var sorted = new GenericArray<string> ();
        foreach (var d in order)
            sorted.add (d);
        sorted.sort_with_data ((a, b) => (int) count_slashes (b) - (int) count_slashes (a));
        var gone = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var d in sorted) {
            if (left[d].length == 0 && up.contains (d)) {
                gone[d] = true;
                var slash = d.last_index_of_char ('/');
                var parent = slash < 0 ? "" : d.substring (0, slash);
                var name = d.substring (slash + 1);
                var names = left[parent];
                if (names != null)
                    names.remove (name);
            }
        }
        return gone.contains (folder);
    }

    uint count_slashes (string s) {
        uint n = 0;
        for (var i = 0; i < s.length; i++)
            if (s[i] == '/')
                n++;
        return n;
    }

    /* The links keep_copies () will turn into copies once these steps are written: to
     * something the update takes out of the project (removed: as git sees it) that won't
     * be there afterwards. A file you edited stays, and so does a folder with anything
     * left in it. */
    public string[] becomes_copies (GenericArray<Step> steps, HashTable<string, bool> removed) {
        var deleted = new HashTable<string, bool> (str_hash, str_equal);
        string[] written = {};
        foreach (var s in steps) {
            if (s.kind == "delete")
                deleted[s.path] = true;
            if (s.kind == "update" || s.kind == "merge")
                written += s.path;
        }
        string[] out_links = {};
        if (removed.length == 0)
            return out_links;
        foreach (var l in project_links ()) {
            var rel = l.rel;
            var hit = false;
            var comes = false;   // a folder where the file was, or a file where the folder was
            foreach (var p in written)
                comes = comes || p == rel || (deleted.contains (rel) && p.has_prefix (rel + "/"));
            foreach (var p in removed.get_keys ())
                hit = hit || p == rel || p.has_prefix (rel + "/");
            if (!hit || comes)
                continue;
            var target = join (ROOT (), rel);
            if (is_dir (target) && !is_link (target)) {
                if (emptied (rel, deleted, written))
                    out_links += l.link;
            } else if (deleted.contains (rel) || !lexists (target)) {   // deleted now, or by you before
                out_links += l.link;
            }
        }
        return out_links;
    }

    // ── Reporting ───────────────────────────────────────────────────────────

    string plural (int n, string one = "", string many = "s") {
        return n != 1 ? many : one;
    }

    public void report (GenericArray<Step> steps, string backup, bool dry) {
        var by = new HashTable<string, GenericArray<Step>> (str_hash, str_equal);
        foreach (var s in steps) {
            if (!by.contains (s.kind))
                by[s.kind] = new GenericArray<Step> ();
            by[s.kind].add (s);
        }
        var plain = new GenericArray<Step> ();
        foreach (var kind in new string[] {"update", "delete", "chmod"})
            if (by.contains (kind))
                foreach (var s in by[kind])
                    plain.add (s);
        if (plain.length > 0) {
            var n = (int) plain.length;
            var text = "%s %d file%s you hadn't changed".printf (dry ? "Would update" : "Updated", n, plural (n));
            if (dry)
                Term.would (text);
            else
                Term.did (text);
            foreach (var s in plain) {
                var path = s.path + (s.kind == "chmod" ? " (its permissions)" : "");
                if (dry)
                    Term.info ("%s%s%s %s".printf (Term.MUTED, s.kind == "delete" ? "Remove" : s.is_new ? "New   " : "Update",
                                                   Term.R, path));
                else
                    Term.each ("%s %s".printf (s.kind == "delete" ? "Removed" : s.is_new ? "New" : "Updated", path));
            }
        }
        if (by.contains ("merge")) {
            var n = (int) by["merge"].length;
            var text = "%s hyppuccin's changes into %d file%s you edited".printf (dry ? "Would merge" : "Merged", n, plural (n));
            if (dry)
                Term.would (text);
            else
                Term.did (text);
            foreach (var s in by["merge"]) {   // listed in a dry run, else with --verbose and in the log
                if (dry)
                    Term.info ("%sMerge%s  %s".printf (Term.MUTED, Term.R, s.path));
                else
                    Term.each ("Merged " + s.path);
            }
        }
        if (by.contains ("keep")) {
            var n = (int) by["keep"].length;
            Term.warn ("%s your version of %d file%s".printf (dry ? "Would keep" : "Kept", n, plural (n)));
            var any_data = false;
            foreach (var s in by["keep"]) {   // the warning's lines: on stderr with it
                Term.info ("%s%s%s   %s %s(%s)%s".printf (Term.YELLOW, dry ? "Keep" : "Kept", Term.R, s.path, Term.MUTED, s.why, Term.R), true);
                any_data = any_data || s.data != null;
            }
            if (!dry && any_data)
                Term.info ("%shyppuccin's versions are in %s%s".printf (Term.MUTED, Term.home (backup + "/hyppuccin"), Term.R), true);
        }
        if (by.contains ("settings")) {
            foreach (var s in by["settings"]) {
                var n = (int) s.kept.length;
                var added = s.new_settings.length;
                var text = n == 0 && added == 0 ? "rice.toml: %s".printf (dry ? "would be updated" : "updated")
                           : n == 0 ? "rice.toml: %s%u new setting%s".printf (dry ? "would add " : "", added, plural ((int) added))
                           : "rice.toml: %s your %d setting%s".printf (dry ? "would keep" : "kept", n, plural (n))
                             + (added > 0 ? ", %u new".printf (added) : "");
                if (dry)
                    Term.would (text);
                else
                    Term.did (text);
                foreach (var k in s.kept) {   // all of them in a dry run, else the ones whose default moved
                    if (k.now != null)
                        Term.info ("%sYours%s   %s = %s %s(hyppuccin's default is now %s)%s".printf (
                            Term.YELLOW, Term.R, setting (k.sec, k.key), shown (k.val), Term.MUTED, shown (k.now), Term.R));
                    else if (dry)
                        Term.info ("Yours   %s = %s".printf (setting (k.sec, k.key), shown (k.val)));
                }
                foreach (var k in s.dropped)
                    Term.info ("%sGone%s    %s %sis no longer a setting (yours was %s)%s".printf (
                        Term.YELLOW, Term.R, setting (k.sec, k.key), Term.MUTED, shown (k.val), Term.R));
                foreach (var k in s.new_settings) {   // counted above; listed in a dry run, else with --verbose and in the log
                    if (dry)
                        Term.info ("%sNew%s     %s = %s".printf (Term.MUTED, Term.R, setting (k.sec, k.key), shown (k.val)));
                    else
                        Term.each ("New %s = %s".printf (setting (k.sec, k.key), shown (k.val)));
                }
            }
        }
        if (by.contains ("redraw")) {
            var k = (int) by["redraw"].length;
            Term.info ("%s%d theme file%s %s redrawn from your theme%s".printf (Term.MUTED, k, plural (k),
                                                                                dry ? "would be" : "will be", Term.R));
        }
        if (!dry && is_dir (backup + "/yours"))   // apply () saved something there
            Term.info ("%sYour files from before the update are in %s%s".printf (Term.MUTED, Term.home (backup + "/yours"), Term.R));
    }

    /* The commits you're getting, newest first: ["hash subject", …]. by_subject: when target
     * isn't simply ahead (a rewritten history, another source), the ones you don't have
     * under any id (unique_commits). */
    public string[] news (string head_rev, string target, bool by_subject) {
        if (by_subject)
            return unique_commits ({target, "^" + head_rev}, head_rev, true);
        return splitlines (git ({"log", "--format=%h %s", "%s..%s".printf (head_rev, target)}));
    }

    public void show_news (string[] lines) {
        Term.caption ("What's new");
        if (lines.length == 0)
            Term.note ("The same changes, under new commit ids");
        var room = int.max (40, Term.columns () - (int) Term.IN.char_count () - 12);
        for (var i = 0; i < int.min (15, lines.length); i++) {
            var line = lines[i];
            var sp = line.index_of_char (' ');
            var h = sp < 0 ? line : line.substring (0, sp);
            var subject = sp < 0 ? "" : line.substring (sp + 1);
            Term.info ("%s%s%s  %s".printf (Term.MUTED, h, Term.R,
                                            subject.char_count () <= room ? subject : Common.first_chars (subject, room - 1) + "…"));
        }
        if (lines.length > 15)
            Term.note ("… and %d more".printf (lines.length - 15));
    }

    /* The desktop's version at rev (the VERSION file: 1.7, 2.1 …), or "" before it had one. */
    public string version (string rev = "HEAD") {
        return git ({"show", rev + ":VERSION"}, 60, false).strip ();
    }

    // What to know about a version you update across: said once, by the update that
    // crosses it (version, text).
    public const string[] NOTICES = {
        "2.1", "Every key belongs to its app now, as Hyprland's example config, kitty, tmux and Neovim have them. "
               + "So Super + C closes a window, and Super + Q opens a terminal. hyppuccin keeps three of its own: "
               + "the wallpaper picker (Super + W), the VPN check (Super + D) and the screen reader (Super + Alt + S). "
               + "Its tools (screenshots, clipboard history, emoji…) wait in the app drawer once install.sh has run, "
               + "and Settings → Shortcuts gives anything a key."
    };

    // The desktop's default keys in 2.0 to 2.05, as rice.toml [keybinds] wrote them, with the
    // shortcut each one is now (tools/shortcuts.vala), or what it did if it's gone. A change
    // you made under [keybinds] follows its shortcut by name. Pairs: keys, name.
    public string[] KEYS_2_0 () {
        string[] k = {
            "SUPER + Return", "terminal", "SUPER + space", "app_drawer", "SUPER + E", "file_manager",
            "SUPER + Q", "close_window", "SUPER + F", "fullscreen", "SUPER + V", "float", "SUPER + P", "pseudo_tile",
            "SUPER + J", "toggle_split", "ALT + Tab", "window_switcher"
        };
        foreach (var d in new string[] {"left", "right", "up", "down"}) {
            k += "SUPER + " + d;
            k += "focus_" + d;
        }
        foreach (var d in new string[] {"left", "right", "up", "down"}) {
            k += "SUPER + SHIFT + " + d;
            k += "move_window_" + d;
        }
        string[] more = {
            "SUPER + CTRL + left", "narrower", "SUPER + CTRL + right", "wider",
            "SUPER + CTRL + up", "shorter", "SUPER + CTRL + down", "taller",
            "SUPER + mouse:272", "drag_move", "SUPER + mouse:273", "drag_resize"
        };
        foreach (var m in more)
            k += m;
        for (var i = 1; i <= 10; i++) {
            k += "SUPER + %d".printf (i % 10);
            k += "workspace_%d".printf (i);
        }
        for (var i = 1; i <= 10; i++) {
            k += "SUPER + SHIFT + %d".printf (i % 10);
            k += "move_to_workspace_%d".printf (i);
        }
        string[] rest = {
            "SUPER + mouse_down", "scroll_next_workspace", "SUPER + mouse_up", "scroll_previous_workspace",
            "SUPER + S", "scratchpad", "SUPER + SHIFT + S", "move_to_scratchpad",
            "SUPER + SHIFT + V", "clipboard_history", "SUPER + period", "emoji", "SUPER + equal", "calculator",
            "SUPER + W", "wallpaper", "SUPER + SHIFT + N", "quick_note", "SUPER + D", "vpn_check",
            "SUPER + ALT + S", "screen_reader", "SUPER + ALT + K", "on_screen_keyboard",
            "SUPER + N", "notifications", "SUPER + C", "settings", "SUPER + Z", "focus_mode",
            "SUPER + L", "lock", "SUPER + ESCAPE", "power_menu",
            "Print", "screenshot_region", "SHIFT + Print", "screenshot_window", "CTRL + Print", "screenshot_screen",
            "SUPER + Print", "screenshot_draw",
            "XF86AudioRaiseVolume", "volume_up", "XF86AudioLowerVolume", "volume_down", "XF86AudioMute", "mute",
            "XF86AudioMicMute", "mute_mic", "XF86AudioPlay", "play_pause", "XF86AudioPause", "play_pause",
            "XF86AudioNext", "next_track", "XF86AudioPrev", "previous_track",
            "XF86MonBrightnessUp", "brightness_up", "XF86MonBrightnessDown", "brightness_down"
        };
        foreach (var r in rest)
            k += r;
        return k;
    }

    const string LEFT_OUT = ", so your change to it was left out.";

    public const string[] GONE_2_0 = {
        "SUPER + T", "Next tiling layout", "SUPER + Tab", "Next workspace (loops)",
        "SUPER + SHIFT + Tab", "Previous workspace (loops)", "SUPER + slash", "The shortcut list",
        "SUPER + U", "Update system", "SUPER + ALT + equal", "Zoom in", "SUPER + ALT + minus", "Zoom out",
        "SUPER + ALT + 0", "Zoom off", "ALT + Print", "Region screenshot, clipboard only"
    };

    /* A VERSION to compare: 1.83 < 2.0 < 2.05 < 2.1. From 4 on it's the year, and after the
     * point the month and the round (one digit): 4.12 < 4.43 < 4.105, which is October. None
     * yet (""), or anything that isn't a number, is 0. */
    public double number (string v) {
        var s = v.strip ();
        MatchInfo m;
        if (/^([4-9]|[1-9][0-9]+)\.(1[0-2]|[1-9])([0-9])$/.match (s, 0, out m))
            return int.parse (m.fetch (1)) + int.parse (m.fetch (2)) / 100.0 + int.parse (m.fetch (3)) / 10000.0;
        return Regex.match_simple ("^[0-9]+(\\.[0-9]+)?$", s) ? double.parse (s) : 0.0;
    }

    /* "SUPER + SHIFT + Q" as DESIGN.md writes keys: "Super + Shift + Q" (shortcuts' names:
     * XF86AudioPlay is "Play", period is "."); as it was if it can't be read. */
    public string keys_shown (string keys) {
        try {
            return Shortcuts.shown ("desktop", Shortcuts.from_hypr (keys));
        } catch (Shortcuts.ValueError e) {
            return keys;
        }
    }

    /* What to know about each version between version (old) and this one. */
    public void notices (string old) {
        var was = number (version (old)), now = number (version ());
        for (var i = 0; i + 1 < NOTICES.length; i += 2)
            if (was < number (NOTICES[i]) && number (NOTICES[i]) <= now)
                Term.warn (NOTICES[i + 1]);
    }

    string normal_keys (string keys) {
        try {
            return Shortcuts.normal ("desktop", Shortcuts.from_hypr (keys));
        } catch (Shortcuts.ValueError e) {
            return keys;
        }
    }

    /* Before 2.1, rice.toml [keybinds] held your changes to the desktop's shortcuts under
     * their default keys of the time ("SUPER + Q" = "SUPER + X"). Now [shortcuts.desktop]
     * holds every shortcut by name: each change moves there, under the name of the shortcut
     * it changed (KEYS_2_0), and [keybinds] goes. */
    public void keybinds_to_shortcuts () {
        var lead = join (ROOT (), LEAD);
        Json.Object? mine;
        Json.Node node;
        try {
            var doc = Toml.parse (read_text (lead));
            node = doc.get_object ().get_member ("keybinds");
            if (node == null)
                return;
            mine = node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : null;
        } catch (GLib.Error e) {
            return;
        }
        if (mine == null)
            crash (new OSError.FAILED ("rice.toml has keybinds = %s, not a [keybinds] section. "
                                       + "Fix it, then run hyppuccin update again.", Leadfile.toml_value (node)));
        var names = new HashTable<string, string> (str_hash, str_equal);
        var keys_2_0 = KEYS_2_0 ();
        for (var i = 0; i < keys_2_0.length; i += 2)
            names[normal_keys (keys_2_0[i])] = keys_2_0[i + 1];
        var gone = new HashTable<string, string> (str_hash, str_equal);
        for (var i = 0; i < GONE_2_0.length; i += 2)
            gone[normal_keys (GONE_2_0[i])] = GONE_2_0[i + 1];
        var new_keys = new HashTable<string, HashTable<int, string>> (str_hash, str_equal);   // name → {index: keys}
        string[] new_order = {};
        string[] said = {}, left = {};
        var desktop = Shortcuts.BY_NAME ("desktop");
        foreach (var old in mine.get_members ()) {
            var value = mine.get_member (old);
            var norm = normal_keys (old);
            var name = names[norm];
            if (name == null || !desktop.contains (name)) {
                left += (gone.contains (norm) ? "%s isn't a shortcut any more".printf (gone[norm])
                         : "%s wasn't one of the desktop's shortcuts".printf (keys_shown (old))) + LEFT_OUT;
                continue;
            }
            string keys;
            var given = value.get_node_type () == Json.NodeType.VALUE && value.get_value_type () == typeof (string)
                        ? value.get_string () : Leadfile.toml_value (value);
            try {
                keys = given != "" ? Shortcuts.from_hypr (given) : "";
            } catch (Shortcuts.ValueError e) {
                left += "%s isn't a key hyppuccin can read".printf (given) + LEFT_OUT + " Set it again in Settings → Shortcuts.";
                continue;
            }
            var s = desktop[name];
            string[] defaults = {};   // its keys ("" is none)
            foreach (var k in s.keys)
                if (k.strip () != "")
                    defaults += k;
            var i = 0;
            if (defaults.length > 0) {
                try {
                    var old_keys = Shortcuts.from_hypr (old);
                    for (var j = 0; j < defaults.length; j++) {
                        if (Shortcuts.same ("desktop", defaults[j], old_keys)) {
                            i = j;
                            break;
                        }
                    }
                } catch (Shortcuts.ValueError e) {
                    crash (new OSError.FAILED ("%s", e.message));
                }
            }
            if (!new_keys.contains (name)) {
                var start = new HashTable<int, string> (direct_hash, direct_equal);
                for (var j = 0; j < defaults.length; j++)
                    start[j] = defaults[j];
                new_keys[name] = start;
                new_order += name;
            }
            new_keys[name][i] = keys;
            var bar = s.desc.index_of_char ('|');
            said += "%s: %s".printf (bar < 0 ? "" : s.desc.substring (bar + 1), keys != "" ? Shortcuts.shown ("desktop", keys) : "Off");
        }
        try {
            if (new_order.length > 0) {
                var values = new Json.Object ();
                foreach (var name in new_order) {
                    var by_index = new_keys[name];
                    string[] list = {};
                    for (var j = 0; j < by_index.length + 1; j++)   // by index: the defaults', then i
                        if (by_index.contains (j) && by_index[j] != "")
                            list += by_index[j];
                    values.set_member (name, Shortcuts.as_value (list));
                }
                try {
                    Leadfile.set_keys (lead, "shortcuts.desktop", values);
                } catch (Leadfile.KeyError e) {
                    Leadfile.set_section (lead, "shortcuts.desktop", values);
                }
            }
            Leadfile.drop_section (lead, "keybinds");
        } catch (GLib.Error e) {
            crash (e);
        }
        if (new_order.length > 0) {
            Term.did ("Your changed shortcuts moved to rice.toml [shortcuts.desktop], by name");
            foreach (var line in said)
                Term.info (line);
        }
        foreach (var why in left)
            Term.warn (why);
    }

    /* Your copy of a file as it was before this update, or null. An update that was stopped
     * and run again has more than one folder of them: the first one has the file as you had
     * it. A finished update's log says so, and those before it aren't this one's. */
    string? set_aside (string path) {
        if (Term.LOG == null || Term.LOG == "")
            return null;
        var here = dirname (Term.LOG);
        string[] runs = {};
        try {
            var dir = Dir.open (dirname (here));
            string? name;
            while ((name = dir.read_name ()) != null)
                if (name.has_prefix ("update-") && strcmp (name, Path.get_basename (here)) < 0)
                    runs += name;
        } catch (FileError e) {
        }
        runs = Common.sorted (runs);
        string? found = is_file (here + "/yours/" + path) ? here + "/yours/" + path : null;
        for (var i = runs.length - 1; i >= 0; i--) {
            var run_dir = join (dirname (here), runs[i]);
            string log;
            try {
                log = read_text (run_dir + "/output.log", true);
            } catch (GLib.Error e) {
                break;
            }
            if (log.contains ("\nok  hyppuccin is up to date") || log.contains ("\nok  The update is finished")
                || (log.contains ("\nerror: hyppuccin ") && log.contains (" is in, but ")))
                break;
            if (is_file (run_dir + "/yours/" + path))
                found = run_dir + "/yours/" + path;
        }
        return found;
    }

    /* Before 3.0 the notes folder was Neovim's setting, [nvim] notes. Now it's [notes]
     * folder, and the first half of the update says the old one is gone: a folder of your
     * own moves over (from your rice.toml as it was: the copy that half kept), so Notes and
     * quick notes stay where they are. */
    public void notes_folder_moves (string old) {
        var shipped = tree (old)[LEAD];
        var before = set_aside (LEAD);
        if (shipped == null || before == null)   // null: yours didn't change with this update
            return;
        var lead = join (ROOT (), LEAD);
        try {
            var theirs = notes_in (Term.decode (blobs ({shipped.oid})[shipped.oid].get_data ()), "nvim", "notes");
            var yours = notes_in (read_text (before), "nvim", "notes");
            var now = notes_in (read_text (lead), "notes", "folder");
            if (theirs == null)   // the version before had moved it already
                return;
            if (yours == null || yours == theirs || now == null || now == yours)
                return;
            var value = new Json.Node (Json.NodeType.VALUE);
            value.set_string (yours);
            Leadfile.set_key (lead, "notes", "folder", value);
        } catch (Toml.Error e) {   // one that doesn't read: said when its settings were merged
            return;
        } catch (GLib.Error e) {
            crash (e);
        }
        Term.did ("Your notes folder moved to rice.toml [notes] folder");
    }

    /* A folder rice.toml text names in [section] key, or null. */
    string? notes_in (string text, string section, string key) throws Toml.Error {
        var s = Toml.parse (text).get_object ().get_member (section);
        if (s == null || s.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var v = s.get_object ().get_member (key);
        return v != null && v.get_node_type () == Json.NodeType.VALUE && v.get_value_type () == typeof (string)
               ? v.get_string () : null;
    }

    bool fnmatch_desktop (string name) {
        return name.has_suffix (".desktop");
    }

    /* Before 3.0 the app drawer was rofi's. Its list was rofi/apps.txt, and a filter hid
     * every other app with a copy of its entry in ~/.local/share/applications, kept up by
     * the rofi-apps unit. Now the drawer reads desktop/apps.txt itself: your changes to the
     * list and how often you used each app move over, and the unit and the hidden copies go. */
    public void app_list_moves (string old) {
        var home_dir = Environment.get_home_dir ();
        var units = Common.folder_of ("XDG_CONFIG_HOME", home_dir + "/.config") + "/systemd/user";
        var unit = "rofi-apps.path";
        var service = units + "/rofi-apps.service";
        string service_text = "";
        try {
            if (is_file (service))
                service_text = read_text (service, true);
        } catch (GLib.Error e) {
            crash (e);
        }
        if (is_file (service) && service_text.contains ("rofi/scripts/apps-filter.py")) {
            run ({"systemctl", "--user", "disable", "--now", unit});   // first: it would hide them again
            foreach (var f in new string[] {units + "/default.target.wants/" + unit, units + "/" + unit, service})
                if (Posix.unlink (f) != 0 && Posix.errno != Posix.ENOENT)
                    crash (os_error ("remove", f));
            run ({"systemctl", "--user", "daemon-reload"});
            // it saw its list go, and found no filter to run: not a failure to show anybody
            run ({"systemctl", "--user", "reset-failed", "rofi-apps.service"});
        }
        var apps = Common.folder_of ("XDG_DATA_HOME", home_dir + "/.local/share") + "/applications";
        string[] hidden = {};
        try {
            var dir = Dir.open (apps);
            string? name;
            while ((name = dir.read_name ()) != null) {
                var f = join (apps, name);
                try {
                    if (fnmatch_desktop (name) && is_file (f) && read_text (f, true).contains ("X-Rofi-Hidden=true"))
                        hidden += f;
                } catch (FileError e) {   // one that can't be read isn't ours, and doesn't end the search
                }
            }
        } catch (FileError e) {
        } catch (GLib.Error e) {
            crash (e);
        }
        foreach (var f in hidden)
            if (Posix.unlink (f) != 0)
                crash (os_error ("remove", f));
        if (hidden.length > 0) {
            run ({"update-desktop-database", "-q", apps});
            Term.did ("Removed %d hidden %s of app entries %s(the app drawer reads its list itself now)%s".printf (
                hidden.length, hidden.length != 1 ? "copies" : "copy", Term.MUTED, Term.R));
        }
        var cache = Common.folder_of ("XDG_CACHE_HOME", home_dir + "/.cache");
        var was = cache + "/rofi3.druncache", now = cache + "/rice/apps-used";
        try {
            if (is_file (was) && !exists (now)) {
                mkdirs (dirname (now));
                uint8[] data;
                FileUtils.get_data (was, out data);   // rofi's own stays: it may be yours
                FileUtils.set_data (now, data);
            }
        } catch (GLib.Error e) {
            crash (e);
        }
        var launcher = cache + "/rice/launcher.druncache";
        if (Posix.unlink (launcher) != 0 && Posix.errno != Posix.ENOENT)
            crash (os_error ("remove", launcher));

        var mine = join (ROOT (), "rofi/apps.txt"), new_list = join (ROOT (), "desktop/apps.txt");
        var shipped = tree (old)["rofi/apps.txt"];
        if (shipped == null || !is_file (new_list))
            return;
        if (!is_file (mine)) {
            // either the update took it away just now (then it kept a copy), as you never
            // changed it, or you had deleted it: that shows every app, and still does
            if (Term.LOG != null && Term.LOG != "" && set_aside ("rofi/apps.txt") == null)
                if (Posix.unlink (new_list) != 0)
                    crash (os_error ("remove", new_list));
            return;
        }
        try {
            var before = splitlines (Term.decode (blobs ({shipped.oid})[shipped.oid].get_data ()));
            var yours = splitlines (read_text (mine, true));
            var yours_set = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var line in yours)
                yours_set[line] = true;
            var before_set = new HashTable<string, bool> (str_hash, str_equal);
            var gone = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var line in before) {
                before_set[line] = true;
                if (line.strip () != "" && !yours_set.contains (line))
                    gone[line] = true;
            }
            string[] text = {};
            var text_set = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var line in splitlines (read_text (new_list))) {
                if (!gone.contains (line)) {
                    text += line;
                    text_set[line] = true;
                }
            }
            string[] extra = {};
            foreach (var line in yours)
                if (line.strip () != "" && !before_set.contains (line) && !text_set.contains (line))
                    extra += line;
            foreach (var line in extra)
                text += line;
            Leadfile.write_atomic (new_list, string.joinv ("\n", text) + "\n");
            if (Term.LOG != null && Term.LOG != "") {   // so a second run knows you had one
                var was_yours = local ("rofi/apps.txt");
                put ("rofi/apps.txt", was_yours.data, was_yours.mode, dirname (Term.LOG) + "/yours");
            }
            remove ("rofi/apps.txt");   // and its folder, when nothing of yours is in it
        } catch (GLib.Error e) {
            crash (e);
        }
        Term.did ("Your app list moved to desktop/apps.txt");
    }

    public string theme () {
        try {
            var t = Toml.parse (read_text (join (ROOT (), LEAD))).get_object ().get_member ("theme");
            var named = t != null && t.get_node_type () == Json.NodeType.VALUE && t.get_value_type () == typeof (string);
            return named && t.get_string () != "" ? t.get_string () : "your theme";
        } catch (GLib.Error e) {
            return "your theme";
        }
    }

    /* What `rice apply` did, from what it printed. → the apps it reloaded. */
    public GenericArray<string> drew (string[] out_lines) {
        var reloaded = new GenericArray<string> ();
        foreach (var line in out_lines) {
            if (line.has_prefix ("  wrote ")) {
                Term.each ("Drew " + line.substring (8));
                continue;
            }
            if (line.strip () == "")
                continue;
            if (line.has_prefix ("Everything is up to date")) {
                Term.ok ("Already drawn in " + theme ());
            } else if (line.has_prefix ("Reloaded: ")) {
                reloaded = new GenericArray<string> ();
                foreach (var app in line.substring (10).split (", "))
                    reloaded.add (app);
            } else if (line.has_prefix ("rice: ")) {
                Term.warn (line.substring (6));
            } else {
                Term.did (line);   // fonts set, what's picked up on next start …
            }
        }
        return reloaded;
    }

    // ── Building ────────────────────────────────────────────────────────────

    /* Whether these changes bring new Vala sources to build (a .vala, the Makefile or
     * mk/*.mk). */
    public bool needs_build (string[] changed) {
        foreach (var p in changed)
            if (p.has_suffix (".vala") || p == "Makefile" || (p.has_prefix ("mk/") && p.has_suffix (".mk")))
                return true;
        return false;
    }

    /* Whether valac and make are installed. */
    public bool can_build () {
        return Environment.find_program_in_path ("valac") != null && Environment.find_program_in_path ("make") != null;
    }

    /* The paths that differ between two commits (but the built ones). */
    public string[] changed_between (string old, string new_rev) {
        string[] out_paths = {};
        foreach (var p in fields (git_raw ({"diff", "--name-only", "-z", "--no-renames", old, new_rev})))
            if (p != "" && !built (p))
                out_paths += p;
        return out_paths;
    }

    /* make in the project: the new programs replace the old ones in bin/ (make replaces one
     * only when it builds). Quiet, as rice apply is: its output goes to the log. → whether
     * it built them all. */
    public bool build () {
        string[] lines;
        var code = Term.live ({"make", "-j%u".printf (get_num_processors ())}, out lines, ROOT ());
        if (code != 0) {
            Term.error ("make failed (above)");
            return false;
        }
        var n = 0;
        foreach (var line in lines) {
            if (line.has_prefix ("  valac  ")) {
                Term.each ("Built " + line.substring (9));
                n++;
            }
        }
        if (n > 0)
            Term.did ("Built %d program%s".printf (n, plural (n)));
        else
            Term.ok ("Already built");
        return true;
    }

    /* A path in a command to copy: ~/… where that's enough, else quoted for the shell. */
    string in_command (string path) {
        return Common.quote (path) == path ? Term.home (path) : Common.quote (path);
    }

    // ── The update ──────────────────────────────────────────────────────────

    /* This folder must be a clean-ish git clone of hyppuccin on a branch that follows a
     * repository (GitHub's, or the one `hyppuccin source` set). → branch, remote, merge */
    public void check_checkout (out string branch, out string remote, out string merge) {
        var top = git ({"rev-parse", "--show-toplevel"}, 60, false).strip ();   // git (): says so if git isn't installed
        if (top == "" || Common.resolve (top) != ROOT ())
            Term.die ("%s isn't a git clone of hyppuccin, so GitHub can't update it. ".printf (Term.home (ROOT ()))
                      + "Install from a clone (git clone %s) to get updates, or update this copy by hand.".printf (Source.REPO));
        branch = git ({"symbolic-ref", "-q", "--short", "HEAD"}, 60, false).strip ();
        if (branch == "")
            Term.die ("This clone isn't on a branch (detached HEAD). Run git switch main, then update again.");
        // from the config, not @{upstream}: a fresh clone that never fetched (the ISO's
        // seed) has no origin/main yet, and the fetch below makes it
        remote = git ({"config", "branch.%s.remote".printf (branch)}, 60, false).strip ();
        merge = git ({"config", "branch.%s.merge".printf (branch)}, 60, false).strip ();
        if (remote == "" || merge == "")
            Term.die ("The %s branch doesn't follow a repository. Run git fetch origin && git branch -u origin/main, ".printf (branch)
                      + "then try again.");
        if (git ({"ls-files", "-u"}).strip () != "" || git_ok ({"rev-parse", "-q", "--verify", "MERGE_HEAD"})
            || git_ok ({"rev-parse", "-q", "--verify", "REBASE_HEAD"}))
            Term.die ("A git merge or rebase is half done in this folder. Finish or abort it, then try again.");
    }

    [CCode (cname = "flock", cheader_filename = "sys/file.h")]
    extern int flock (int fd, int operation);
    [CCode (cname = "LOCK_EX", cheader_filename = "sys/file.h")]
    extern const int LOCK_EX;
    [CCode (cname = "LOCK_NB", cheader_filename = "sys/file.h")]
    extern const int LOCK_NB;

    /* One update (or change of source) at a time. → the lock's file, held until it's closed
     * or hyppuccin exits (an exec closes it too). */
    public int hold_lock () {
        var path = join (RUNTIME (), "hyppuccin-update-%u.lock".printf ((uint) Posix.getuid ()));
        var fd = Posix.open (path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_APPEND | Posix.O_CLOEXEC, 0666);
        if (fd < 0)
            crash (os_error ("open", path));
        if (flock (fd, LOCK_EX | LOCK_NB) != 0) {
            if (Posix.errno == Posix.EWOULDBLOCK || Posix.errno == Posix.EAGAIN)
                Term.die ("Another hyppuccin update is running. Wait for it to finish.");
            crash (os_error ("lock", path));
        }
        return fd;
    }

    /* Whether a git runs in this folder now (yours, or an editor's). */
    bool git_runs () {
        try {
            var dir = Dir.open ("/proc");
            string? pid;
            while ((pid = dir.read_name ()) != null) {
                var name = pid[0].isdigit () ? (Common.read ("/proc/%s/comm".printf (pid)) ?? "").strip () : "";
                if (name != "git" && !name.has_prefix ("git-"))   // git-remote-https …, but no gitea
                    continue;
                var cwd = readlink ("/proc/%s/cwd".printf (pid));
                if (cwd == null) {   // it has ended, or it's somebody else's: where that works can't be seen
                    Posix.Stat st;
                    if (Posix.stat ("/proc/" + pid, out st) == 0 && st.st_uid != Posix.getuid ())
                        return true;
                    continue;
                }
                if (cwd == ROOT () || cwd.has_prefix (ROOT () + "/"))   // null: somebody else's, or gone
                    return true;
            }
        } catch (FileError e) {
            return true;
        }
        return false;
    }

    /* git's lock files here: ID.lock beside what it writes. */
    string[] git_locks () {
        var git_dir = git ({"rev-parse", "--absolute-git-dir"}).strip ();
        string[] found = {};
        walk (git_dir, (d, dirs, files) => {
            foreach (var f in files)
                if (f.has_suffix (".lock"))
                    found += join (d, f);
            if (d == git_dir)   // its own files, and refs/: nothing else is locked by an update
                for (var i = dirs.length - 1; i >= 0; i--)
                    if (dirs[i] != "refs")
                        dirs.remove_index (i);
        });
        return found;
    }

    /* A git that was killed leaves its lock, and every git after it stops there. One that's
     * still there after 2 seconds, with no git running, is nobody's. Under hold_lock (). */
    void clear_git_locks () {
        var locks = git_locks ();
        if (locks.length == 0)
            return;
        Thread.usleep (2000000);
        string[] still = {};
        foreach (var l in git_locks ())
            if (l in locks)
                still += l;
        if (still.length == 0 || git_runs ())
            return;
        foreach (var l in still)
            Posix.unlink (l);
        Term.note ("A git that was stopped had left this folder locked. It's open again");
    }

    string joined (string sep, string[] parts) {
        string[] kept = {};
        foreach (var p in parts)
            if (p != "")
                kept += p;
        return string.joinv (sep, kept);
    }

    public int cmd_update (string[] args) {
        var started = get_real_time () / 1e6;
        bool dry = false, check = false, verbose = false;
        foreach (var a in args) {
            dry = dry || a == "--dry-run";
            check = check || a == "--check";
            verbose = verbose || a == "-v" || a == "--verbose";
        }
        Term.VERBOSE = verbose;
        foreach (var a in args)
            if (!(a in new string[] {"--dry-run", "--check", "-v", "--verbose"}))
                Term.die ("Unknown option %s. See hyppuccin --help.".printf (a), 2);
        string branch, remote, merge;
        check_checkout (out branch, out remote, out merge);
        var lock_fd = hold_lock ();
        clear_git_locks ();

        var url = git ({"config", "--get", "remote.%s.url".printf (remote)}, 60, false).strip ();
        var where = Source.short (url != "" ? url : remote);
        Term.status ("Checking %s …".printf (where));
        git ({"fetch", "--quiet", remote}, 180);
        var target = git ({"rev-parse", "-q", "--verify", "@{upstream}"}, 60, false).strip ();
        if (target == "") {   // a remote without the usual fetch refspec: the branch straight from the fetch
            git ({"fetch", "--quiet", remote, merge}, 180);
            target = git ({"rev-parse", "FETCH_HEAD"}).strip ();
        }
        var head_rev = git ({"rev-parse", "HEAD"}).strip ();
        Term.status ();

        // an update that was stopped: before HEAD moved, its files come first (with a newer
        // version's instead, what it had written would look like your edits); after, what's
        // left is the second half
        var from = commit (BEGUN_FROM);
        var tip = target;
        if (from != "") {
            var to = commit (BEGUN_TO);
            if (to != "" && !git_ok ({"merge-base", "--is-ancestor", to, head_rev})) {
                target = to;   // finish () says there's a newer one
            } else if (head_rev == target || git_ok ({"merge-base", "--is-ancestor", target, head_rev})) {
                if (dry || check) {
                    Term.warn ("The last update isn't finished. Run hyppuccin update to finish it.", true);
                    return check ? UPDATE_AVAILABLE : 0;
                }
                if (head_rev == target)
                    forget_move ();
                return finish_stopped (from, started, lock_fd);
            }
        }

        var moved = moved_from () != "";   // `hyppuccin source` changed where updates come from
        if (head_rev == target || git_ok ({"merge-base", "--is-ancestor", target, head_rev})) {
            if (head_rev == target && moved && !(dry || check))
                forget_move ();   // already on exactly what the new source has
            Term.last ("hyppuccin is up to date", version (), false);
            return 0;
        }
        var diverged = !git_ok ({"merge-base", "--is-ancestor", head_rev, target});
        var rewritten = false;
        var lost = 0;
        if (diverged) {
            // Not a plain fast-forward: you made commits of your own, hyppuccin's history was
            // rewritten (same author times, new ids: see unique_commits), or updates come from
            // somewhere new that doesn't have everything this clone has.
            var before = moved && git_ok ({"rev-parse", "-q", "--verify", MOVED_TIP});
            string[] revs = {head_rev, "^" + target};
            if (before)
                revs += "^" + MOVED_TIP;
            var own = unique_commits (revs, target);
            if (own.length > 0) {
                for (var i = 0; i < int.min (10, own.length); i++)   // the error's "(above)": on stderr with it
                    Term.info (own[i], true);
                var keep = before ? "rebase --autostash --onto @{upstream} " + MOVED_TIP : "pull --rebase --autostash";
                Term.die ("This clone has %d commit%s of your own that %s doesn't have ".printf (own.length, plural (own.length), where)
                          + "(above), so the update stops here. To keep them, update it yourself: git -C %s %s".printf (in_command (ROOT ()), keep));
            }
            rewritten = !moved;
            if (moved)   // what the old source had and this one doesn't
                lost = unique_commits ({head_rev, "^" + target}, target).length;
        }

        var lines = news (head_rev, target, diverged);
        var have = version (), new_version = version (target);
        string headline, about;
        if (moved) {
            headline = "Switching to " + where;
            about = joined (", ", {new_version != "" ? "hyppuccin " + new_version : "", have != "" ? "you have " + have : ""});
        } else if (new_version != "" && new_version != have) {
            headline = "hyppuccin %s is available".printf (new_version);
            about = have != "" ? "you have " + have : "";
        } else {
            var n = lines.length;
            headline = "hyppuccin %s has updates".printf (new_version).replace ("  ", " ");
            about = n > 0 ? "%d change%s".printf (n, plural (n)) : "";
        }
        if (rewritten)
            about = joined ("; ", {about, "its history at %s was rewritten".printf (where)});
        Term.title (headline, about, Term.I_UPDATE);
        stdout.puts ("\n");
        stdout.flush ();
        show_news (lines);
        if (lost > 0)
            Term.note ("It doesn't have %d of the changes you have now, and your files follow its version".printf (lost));
        if (check)
            return UPDATE_AVAILABLE;

        var steps = plan (head_rev, target);
        var backup = STATE () + "/update-" + new DateTime.now_local ().format ("%Y%m%d-%H%M%S");
        if (dry) {
            Term.step ("Files");
            report (steps, backup, true);
            foreach (var link in becomes_copies (steps, removed_between (head_rev, target)))   // what keep_copies () does in the second half
                Term.would ("%s would become your own copy %s(hyppuccin removes it)%s".printf (Term.home (link), Term.MUTED, Term.R));
            stdout.puts ("\n");
            stdout.flush ();
            Term.note ("Dry run: nothing was changed");
            return 0;
        }
        try {
            mkdirs (backup);
        } catch (OSError e) {
            crash (e);
        }
        Term.LOG = backup + "/output.log";   // what it prints, and what `rice apply` and make print
        string[] header = {about != "" ? "%s  (%s)".printf (headline, about) : headline, ""};
        foreach (var l in lines)
            header += l;
        Term.log (header);
        if (from == "")
            from = head_rev;
        // new Vala sources are built before anything reloads, and the rest runs from them
        var tree_after = tree (target);
        var building = needs_build (changed_between (from, target)) && tree_after.contains ("Makefile") && can_build ();
        Term.STEPS = building ? 3 : 2;
        Term.step ("Files");
        Posix.signal (Posix.Signal.INT, on_interrupt);
        begin (from, target);
        try {
            apply (steps, backup);
            // HEAD (the version you're on) moves only once every file is written: an
            // interrupted update leaves the old HEAD, and running it again finishes it.
            stop_if_interrupted ();
            git ({"reset", "--quiet", target});
            stop_if_interrupted ();
            if (target == tip)   // else that's still to come
                forget_move ();
        } catch (OSError e) {
            crash (e);
        }
        Posix.signal (Posix.Signal.INT, (Posix.sighandler_t) Posix.SIG_DFL);
        stop_if_interrupted ();
        report (steps, backup, false);
        return second_half (from, building, started, lock_fd);
    }

    /* The files are in, and the update was stopped after that: what's left of it. */
    int finish_stopped (string from, double started, int lock_fd) {
        var headline = "Finishing the update to hyppuccin %s".printf (version ()).strip ();
        Term.title (headline, "", Term.I_UPDATE);
        var backup = STATE () + "/update-" + new DateTime.now_local ().format ("%Y%m%d-%H%M%S");
        try {
            mkdirs (backup);
        } catch (OSError e) {
            crash (e);
        }
        Term.LOG = backup + "/output.log";
        Term.log ({headline, ""});
        var building = needs_build (changed_between (from, "HEAD")) && is_file (join (ROOT (), "Makefile")) && can_build ();
        Term.STEPS = building ? 3 : 2;
        Term.step ("Files");
        Term.ok ("Already in place");
        return second_half (from, building, started, lock_fd);
    }

    /* Build what's new, then hand over to the version just installed (finish ()). old: the
     * commit the update started from. lock_fd: hold_lock ()'s. */
    int second_half (string old, bool building, double started, int lock_fd) {
        var built_all = true;
        if (building) {
            Term.step ("Build");
            built_all = build ();
        }
        // The rest (redraw, reloads, what's left to do) runs from the version just installed
        // and built, so it knows about the files this update brought. The look carries over:
        // the step count, the time it started and the log.
        Environment.set_variable ("HYPPUCCIN_STARTED", started.to_string (), true);
        Environment.set_variable ("HYPPUCCIN_LOG", Term.LOG, true);
        Environment.set_variable ("HYPPUCCIN_VERBOSE", Term.VERBOSE ? "1" : "", true);
        if (building)
            Environment.set_variable ("HYPPUCCIN_STEPS", "%d".printf (Term.STEPS), true);
        else
            Environment.unset_variable ("HYPPUCCIN_STEPS");
        var new_self = join (ROOT (), "bin/hyppuccin");
        if (built_all && is_file (new_self)) {
            Posix.close (lock_fd);
            stdout.flush ();   // exec drops what's still buffered
            stderr.flush ();
            Posix.execv (new_self, {new_self, "update", "--finish", old});
            hold_lock ();   // it didn't start: this one finishes
        }
        return finish (old, !built_all);
    }

    /* After the files are in (and built): redraw from your theme, reload what changed, and
     * say what needs a terminal (sudo) to finish. build_failed: the new programs didn't
     * build (said above), so it ends with what to do about that. */
    public int finish (string old, bool build_failed = false) {
        // what `rice apply` (re)renders is its business: it reloads those apps itself
        string[] changed = {};
        foreach (var p in changed_between (old, "HEAD"))
            if (!drawn (p) && !exists (join (ROOT (), p + ".tmpl")))
                changed += p;

        // set by the first half of the update (cmd_update): not there when an older
        // hyppuccin ran that half
        var started = Environment.get_variable ("HYPPUCCIN_STARTED") ?? "";
        Environment.unset_variable ("HYPPUCCIN_STARTED");
        var log_path = Environment.get_variable ("HYPPUCCIN_LOG");
        var total = (int) int64.parse (Environment.get_variable ("HYPPUCCIN_STEPS") ?? "2", 10);
        Environment.unset_variable ("HYPPUCCIN_STEPS");
        if (log_path != null && log_path != "") {
            Term.LOG = log_path;
            Environment.unset_variable ("HYPPUCCIN_LOG");
            total = total > 1 ? total : 2;
            Term.steps (total, total - 1);
        }
        Term.VERBOSE = (Environment.get_variable ("HYPPUCCIN_VERBOSE") ?? "") != "";
        Environment.unset_variable ("HYPPUCCIN_VERBOSE");
        Term.step ("Theme");
        app_list_moves (old);       // before keep_copies: it takes the rofi folder away
        keep_copies (old);
        keybinds_to_shortcuts ();   // before rice apply, which draws them into Hyprland's theme.lua
        notes_folder_moves (old);
        notices (old);
        string[] cmd = {join (ROOT (), "bin/rice"), "apply"};
        if (Term.VERBOSE)
            cmd += "--verbose";
        string[] out_lines;
        var applied = Term.live (cmd, out out_lines) == 0;
        var done = applied ? drew (out_lines) : new GenericArray<string> ();
        if (!applied)
            Term.error ("rice apply failed (above)");
        var hyprland = Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE");
        if (hyprland != null && hyprland != "") {
            var lua = false;
            foreach (var p in changed)
                lua = lua || (p.has_prefix ("hypr/") && p.has_suffix (".lua"));
            if (lua && run ({"hyprctl", "reload"}))
                done.insert (0, "Hyprland");
            // while they run: new files of theirs, or a build that replaced their program
            // (built from tools/ and the Makefile too, not only desktop/)
            string[] programs = {"desktop", "desktop-shell", "notifications", "notifications"};
            for (var i = 0; i < programs.length; i += 2)
                if ((touched (changed, {"desktop/"}) || runs_old_copy (programs[i + 1]))
                    && run ({join (ROOT (), "bin/" + programs[i]), "reload"}))
                    done.add (programs[i]);
            if (touched (changed, {"kitty/"}) && run ({"pkill", "-SIGUSR1", "-x", "kitty"}))
                done.add ("kitty");
        }
        if (done.length > 0) {
            string[] each_once = {};
            foreach (var app in done)
                if (!(app in each_once))
                    each_once += app;
            Term.did ("Reloaded " + Term.listed (each_once));
        }
        if (touched (changed, {"plymouth/build.vala"})) {   // new drawing code: redraw the images in your theme
            try {
                var held = Leadfile.locked (Leadfile.APPLY_LOCK ());   // not while an apply draws them too
                var drawn = run ({join (ROOT (), "bin/plymouth-build")});
                held.release ();
                if (!drawn)
                    Term.warn ("The boot splash's pictures weren't drawn again. Run rice plymouth to see why.");
            } catch (GLib.Error e) {
                crash (e);
            }
        }

        string[] todo = {};
        var install_why = "";
        if (touched (changed, {"install.sh", "systemd/", "dbus/", "logind/"}))
            install_why = "new packages, links, services or app drawer entries, and it skips what's done";
        if (needs_build (changed) && is_file (join (ROOT (), "Makefile")) && !can_build ())
            install_why = "new programs to build, and it installs valac and make first";
        if (install_why != "") {
            var flags = run ({"systemctl", "is-enabled", "-q", "cups.socket"}) ? " --with-printing" : "";
            todo += "%s%s   %s%s%s".printf (in_command (ROOT () + "/install.sh"), flags, Term.MUTED, install_why, Term.R);
        }
        if (touched (changed, {"greetd/"}) && login_screen_differs ())
            todo += "hyppuccin greeter   %sthe login screen changed, and it prints the sudo commands%s".printf (Term.MUTED, Term.R);
        if (touched (changed, {"plymouth/"}) && is_dir ("/usr/share/plymouth/themes/rice"))
            todo += "rice plymouth   %sthe boot splash changed, and it prints the sudo commands%s".printf (Term.MUTED, Term.R);
        if (todo.length > 0) {
            stdout.puts ("\n");
            stdout.flush ();
            Term.warn ("To finish, run in a terminal:", true);
            foreach (var t in todo)   // the warning's lines: on stderr with it
                Term.info (t, true);
        }
        finished ();   // but for what the next lines say
        if (build_failed)
            Term.die ("hyppuccin %s is in, but its new programs aren't built. Fix what make says above, ".printf (version ())
                      + "then build them: make -C " + in_command (ROOT ()));
        if (!applied)
            Term.die ("hyppuccin %s is in, but it isn't drawn in your theme yet. Fix what rice apply says above, ".printf (version ())
                      + "then run rice apply again.");
        var tip = commit ("@{upstream}");   // newer than this one when an update that was stopped is finished now
        var newer = tip != "" && !git_ok ({"merge-base", "--is-ancestor", tip, "HEAD"});
        Term.last (newer ? "The update is finished" : "hyppuccin is up to date", joined (" · ", {version (), started != "" ? Term.took (double.parse (started)) : ""}));
        if (newer)
            Term.note ("hyppuccin %s is out too. Run hyppuccin update again to get it.".printf (version (tip)).replace ("  ", " "));
        if (Term.LOG != null && Term.LOG != "")
            Term.note ("Everything it printed: " + Term.home (Term.LOG));
        return 0;
    }

    /* Whether bin/NAME runs as an older copy than the file there now. make writes a new file
     * (a running program's own can't be written), so the old one runs on from a file that
     * has gone: /proc/PID/exe is no longer bin/NAME's file. */
    public bool runs_old_copy (string name) {
        var path = join (ROOT (), "bin/" + name);
        Posix.Stat now;
        if (Posix.stat (path, out now) != 0)
            return false;
        Dir proc;
        try {
            proc = Dir.open ("/proc");
        } catch (FileError e) {
            return false;
        }
        string? pid;
        while ((pid = proc.read_name ()) != null) {
            if (!pid[0].isdigit ())
                continue;
            var exe = "/proc/" + pid + "/exe";
            string target;
            try {
                target = FileUtils.read_link (exe);
            } catch (FileError e) {
                continue;   // gone, or someone else's
            }
            if (target != path && target != path + " (deleted)")
                continue;
            Posix.Stat running;
            if (Posix.stat (exe, out running) == 0 && (running.st_ino != now.st_ino || running.st_dev != now.st_dev))
                return true;
        }
        return false;
    }

    bool touched (string[] changed, string[] prefixes) {
        foreach (var p in changed)
            foreach (var x in prefixes)
                if (p.has_prefix (x))
                    return true;
        return false;
    }

    // ── The login screen ────────────────────────────────────────────────────

    /* greetd/config.toml as `hyppuccin greeter` installs it: with user as the login. */
    public string greeter_config (string user) throws GLib.Error {
        var re = new Regex ("^user = .*", RegexCompileFlags.MULTILINE | RegexCompileFlags.NEWLINE_LF);
        return re.replace_literal (read_text (join (ROOT (), "greetd/config.toml")), -1, 0, "user = \"%s\"".printf (user));
    }

    /* Whether two TOML values are equal: tables whatever their keys' order, numbers by value. */
    bool equal (Json.Node? a, Json.Node? b) {
        if (a == null || b == null)
            return a == b;
        var ta = a.get_node_type (), tb = b.get_node_type ();
        if (ta == Json.NodeType.OBJECT || tb == Json.NodeType.OBJECT) {
            if (ta != tb)
                return false;
            var oa = a.get_object (), ob = b.get_object ();
            if (oa.get_size () != ob.get_size ())
                return false;
            foreach (var k in oa.get_members ())
                if (!ob.has_member (k) || !equal (oa.get_member (k), ob.get_member (k)))
                    return false;
            return true;
        }
        if (ta == Json.NodeType.ARRAY || tb == Json.NodeType.ARRAY) {
            if (ta != tb)
                return false;
            var xa = a.get_array (), xb = b.get_array ();
            if (xa.get_length () != xb.get_length ())
                return false;
            for (uint i = 0; i < xa.get_length (); i++)
                if (!equal (xa.get_element (i), xb.get_element (i)))
                    return false;
            return true;
        }
        if (ta == Json.NodeType.NULL || tb == Json.NodeType.NULL)
            return ta == tb;
        var va = a.get_value_type (), vb = b.get_value_type ();
        if (va == typeof (string) || vb == typeof (string))
            return va == vb && a.get_string () == b.get_string ();
        if (va == typeof (int64) && vb == typeof (int64))
            return a.get_int () == b.get_int ();
        return as_number (a) == as_number (b);
    }

    double as_number (Json.Node n) {
        var t = n.get_value_type ();
        if (t == typeof (bool))
            return n.get_boolean () ? 1 : 0;
        if (t == typeof (int64))
            return (double) n.get_int ();
        return n.get_double ();
    }

    /* Whether the installed login screen's settings differ from what `hyppuccin greeter`
     * would install now. A changed comment doesn't count; a file it can't read does (it
     * might need installing). */
    public bool login_screen_differs () {
        try {
            return !equal (Toml.parse (read_text (GREETD ())), Toml.parse (greeter_config (getuser ())));
        } catch (GLib.Error e) {
            return true;
        }
    }

    /* /etc/greetd needs root, so only print the commands. The autologin user is filled in,
     * so the file in the project needn't match this machine's user. */
    public int greeter () {
        var user = getuser ();
        Term.title ("Install the login screen", "needs sudo");
        Term.info ("sed 's/^user = .*/user = \"%s\"/' %s | sudo tee /etc/greetd/config.toml >/dev/null".printf (
            user, Common.quote (join (ROOT (), "greetd/config.toml"))));
        Term.note ("greetd reads it only when it starts, and a logout keeps the old one. Reboot, or");
        Term.info ("sudo systemctl restart greetd   %s(ends the running session)%s".printf (Term.MUTED, Term.R));
        return 0;
    }

    // ── Where updates come from ─────────────────────────────────────────────

    /* git ls-remote / fetch from another repository, with what to do when it fails. */
    public string reach (string where, string[] args) {
        string[] argv = {"git", "-C", ROOT ()};
        foreach (var a in args)
            argv += a;
        Ran r;
        try {
            r = capture (argv, GIT_ENV (), null, 180);
        } catch (RunError e) {
            if (e is RunError.TIMEOUT)
                Term.die ("%s took too long to answer. Check your internet connection, then try again.".printf (where));
            crash (e);
        }
        if (r.code != 0) {
            var err = Term.decode (r.err_data);
            string why;
            if (err.contains ("terminal prompts disabled")) {   // GitHub's answer to a private or misspelt address
                why = "it asks for a login";
            } else {
                why = "no answer";
                foreach (var line in splitlines (err)) {
                    if (line.has_prefix ("fatal: ")) {
                        why = line.substring (7);
                        break;
                    }
                }
            }
            Term.die ("Couldn't read %s (%s). Check the address, then try again. Nothing was changed.".printf (where, why));
        }
        return Term.decode (r.out_data);
    }

    /* Say where updates come from, or (ADDRESS [BRANCH] | --reset) change it. */
    public int cmd_source (string[] args) {
        var bad = args.length > 2 || ("--reset" in args && args.length > 1);
        foreach (var a in args)
            bad = bad || (a.has_prefix ("-") && a != "--reset");
        if (bad)
            Term.die ("Use it as hyppuccin source, hyppuccin source ADDRESS [BRANCH] or hyppuccin source --reset. "
                      + "See hyppuccin --help.", 2);
        string branch, remote, merge;
        check_checkout (out branch, out remote, out merge);
        var url = git ({"config", "--get", "remote.%s.url".printf (remote)}, 60, false).strip ();
        if (url == "")
            url = remote;
        var follows = merge.has_prefix ("refs/heads/") ? merge.substring (11) : merge;
        if (args.length == 0) {
            Term.title ("Updates come from " + Source.short (url), follows, Term.I_UPDATE);
            if (Source.same (url, Source.REPO))
                Term.note ("hyppuccin's own repository. For a fork or a spin: hyppuccin source ADDRESS");
            else
                Term.note ("hyppuccin's own is %s: hyppuccin source --reset goes back to it".printf (Source.short (Source.REPO)));
            return 0;
        }

        string new_url;
        string? want;
        if (args.length == 1 && args[0] == "--reset") {
            new_url = Source.REPO;
            want = null;
        } else {
            new_url = args[0];
            want = args.length > 1 ? args[1] : null;
        }
        if (is_dir (new_url))
            new_url = Common.resolve (new_url);   // a folder: git -C would read it from the hyppuccin folder
        var where = Source.short (new_url);
        var reset = args[0] == "--reset";
        if (Source.same (new_url, url) && (want == follows || want == null && (!reset || follows == "main"))) {
            Term.last ("Updates already come from " + where, follows, false);
            return 0;
        }
        hold_lock ();   // not while an update runs
        clear_git_locks ();
        Term.status ("Checking %s …".printf (where));
        if (want == null) {   // its default branch
            var said = reach (where, {"ls-remote", "--symref", new_url, "HEAD"});
            want = "main";
            try {
                MatchInfo m;
                if (new Regex ("^ref: refs/heads/(\\S+)\\tHEAD$", RegexCompileFlags.MULTILINE | RegexCompileFlags.NEWLINE_LF)
                    .match (said, 0, out m))
                    want = m.fetch (1);
            } catch (RegexError e) {
                GLib.error ("hyppuccin: %s", e.message);   // a typo above
            }
        }
        reach (where, {"fetch", "--quiet", "--no-tags", new_url, "refs/heads/" + want});
        var tip = git ({"rev-parse", "FETCH_HEAD"}).strip ();
        Term.status ();
        string[] missing = {};
        // hyppuccin's updater: hyppuccin.vala since the move to Vala, the hyppuccin script before
        if (!git_ok ({"cat-file", "-e", tip + ":hyppuccin.vala"}) && !git_ok ({"cat-file", "-e", tip + ":hyppuccin"}))
            missing += "hyppuccin";
        if (!git_ok ({"cat-file", "-e", tip + ":rice.toml"}))
            missing += "rice.toml";
        if (missing.length > 0)
            Term.die ("%s doesn't look like hyppuccin: it has no %s. Nothing was changed. ".printf (where, Term.listed (missing))
                      + "Check the address, then run hyppuccin source again.");

        // Remember where this clone's files came from, until an update moves them: what only
        // that source had isn't a commit of yours (cmd_update). Changing again before
        // updating keeps the first; going back there forgets it.
        var came = moved_from ();
        var sp = came.last_index_of_char (' ');
        var came_url = sp < 0 ? "" : came.substring (0, sp);
        var came_branch = sp < 0 ? came : came.substring (sp + 1);
        if (came != "" && Source.same (came_url, new_url) && came_branch == want) {
            forget_move ();
        } else if (came == "") {
            var had = git ({"rev-parse", "-q", "--verify", "@{upstream}"}, 60, false).strip ();
            if (had == "")
                had = git ({"rev-parse", "HEAD"}).strip ();
            git ({"update-ref", MOVED_TIP, had});
            git ({"config", MOVED_FROM, "%s %s".printf (url, follows)});
        }
        // the address last: stopped before it, the same command starts again
        git ({"config", "branch.%s.merge".printf (branch), "refs/heads/" + want});
        git ({"remote", "set-url", remote, new_url});

        var v = version (tip);
        Term.last ("Updates now come from " + where, joined (", ", {want, v != "" ? "hyppuccin " + v : ""}), false);
        if (!Source.same (new_url, Source.REPO))
            Term.warn ("An update runs its code on this computer. Follow only someone you trust.");
        Term.note ("hyppuccin update brings its version, and --dry-run shows first what it changes");
        return 0;
    }

#if HYPPUCCIN_MAIN
    public int main (string[] argv) {
        Term.init ();
        Common.own_git ();
        string[] args = argv[1:argv.length];
        var help = args.length == 0 || args[0] == "help" || args[0] == "-h" || args[0] == "--help";
        if (!help && args[0] in new string[] {"update", "source", "doctor", "greeter", "fetch"})
            foreach (var a in args[1:args.length])
                help = help || a == "-h" || a == "--help";
        if (help) {   // every subcommand's help is this one page
            print ("%s\n", HELP);
            return 0;
        }
        if (args[0] == "update") {
            if (args.length == 3 && args[1] == "--finish") {   // the second half of an update (see second_half)
                hold_lock ();
                return finish (args[2]);
            }
            return cmd_update (args[1:args.length]);
        }
        if (args[0] == "source")
            return cmd_source (args[1:args.length]);
        if (args.length == 1 && args[0] == "doctor")
            return Doctor.run ();
        if (args.length == 1 && args[0] == "greeter")
            return greeter ();
        if (args[0] == "fetch")
            return Fetch.run (args[1:args.length]);
        Term.die ("Unknown command or option %s. See hyppuccin --help.".printf (string.joinv (" ", args)), 2);
    }
#endif
}
