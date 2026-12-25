/* `hyppuccin doctor`: check the whole desktop, reading only.
 * `rice check` (colours, sizes, themes, shortcuts), Hyprland's config errors, each
 * program desktop/bard.vala's SCRIPTS names run once (not the weather or the workspace
 * buttons), the names each drawer takes from the other desktop files, and every shell
 * script and ~/.config path the configs mention. What can't be read is a problem too.
 * hyppuccin builds this in: Doctor.run (). */
namespace Doctor {
    public string ROOT () {
        return Common.root ();
    }

    // distro/ builds the ISO: no installed hyppuccin has it
    public const string[] SKIP_DIRS = {".git", "__pycache__", "node_modules", "distro"};

    /* first_line ()'s command failed without a line: its last word on stderr, or its
     * exit status. */
    public errordomain Failed {
        SILENTLY
    }

    // ── Paths ──

    /* items, sorted by cmp. */
    string[] sorted_by (string[] items, CompareFunc<string> cmp) {
        var list = new GenericArray<string> ();
        foreach (var item in items)
            list.add (item);
        list.sort (cmp);
        return list.data;
    }

    GenericSet<string> unread_folders;   // what walk () and glob () couldn't read, each said once

    void unread_folder (string dir) {
        if (unread_folders.add (dir))
            unread (dir);
    }

    void walk (string dir, GenericArray<string> found) {
        Dir d;
        try {
            d = Dir.open (dir);
        } catch (FileError e) {
            unread_folder (dir);
            return;
        }
        string? name;
        string[] dirs = {};
        while ((name = d.read_name ()) != null) {
            var path = dir + "/" + name;
            if (FileUtils.test (path, FileTest.IS_DIR)) {   // a link to a folder is listed, not walked into
                if (!(name in SKIP_DIRS) && !FileUtils.test (path, FileTest.IS_SYMLINK))
                    dirs += path;
            } else {
                found.add (path);
            }
        }
        foreach (var sub in dirs)
            walk (sub, found);
    }

    /* Every file in the project, minus SKIP_DIRS. */
    public string[] project_files () {
        var found = new GenericArray<string> ();
        walk (ROOT (), found);
        return found.data;
    }

    public string rel (string p) {
        var root = ROOT ();
        return p.has_prefix (root + "/") ? p.substring (root.length + 1) : p;
    }

    /* The files in a folder whose names end so, in the folder's own order. */
    string[] glob (string dir, string suffix) {
        string[] found = {};
        try {
            var d = Dir.open (dir);
            string? name;
            while ((name = d.read_name ()) != null)
                if (name.has_suffix (suffix) && !FileUtils.test (dir + "/" + name, FileTest.IS_DIR))
                    found += dir + "/" + name;
        } catch (FileError e) {
            unread_folder (dir);
        }
        return found;
    }

    /* The next match (none after an error). */
    void next (MatchInfo m) {
        try {
            m.next ();
        } catch (RegexError e) {
        }
    }

    string[] sorted (string[] items) {
        return sorted_by (items, strcmp);
    }

    /* Say that a project file or folder can't be read, and why (asked again: GLib's own
     * calls may have changed errno since). */
    void unread (string path) {
        var number = Posix.access (path, Posix.R_OK) != 0 ? Posix.errno : Posix.EIO;
        Term.error (Common.couldnt ("read", rel (path), number));
    }

    /* A project file's text, or null: it can't be read (and that's said). */
    string? text_of (string path) {
        uint8[] data;
        try {
            FileUtils.get_data (path, out data);
        } catch (FileError e) {
            unread (path);
            return null;
        }
        return decode (data);
    }

    /* The lines of a text without the white space around it, whichever ends they have
     * (\n, \r\n or \r); none when it's empty. */
    string[] lines_of (string text) {
        var t = text.replace ("\r\n", "\n").replace ("\r", "\n");
        string[] out_lines = {};
        foreach (var line in t.strip ().split ("\n"))
            out_lines += line;
        return t.strip () == "" ? new string[] {} : out_lines;
    }

    // ── Running a module's program ──

    /* The first line from the pipe fd, with its newline ("" when it closes with
     * nothing), or null if it isn't whole within `timeout` s: a
     * script that stops half way through its line can't keep doctor waiting. */
    public string? line_within (int fd, double timeout) {
        var data = new ByteArray ();
        var deadline = get_monotonic_time () + (int64) (timeout * TimeSpan.SECOND);
        var buf = new uint8[4096];
        while (newline (data.data) < 0) {
            var left = (int) ((deadline - get_monotonic_time ()) / 1000);
            if (left <= 0)
                return null;
            Posix.pollfd[] fds = {Posix.pollfd () { fd = fd, events = Posix.POLLIN }};
            var ready = Posix.poll (fds, left);
            if (ready < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (ready <= 0)
                return null;
            var n = Posix.read (fd, buf, buf.length);
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (n <= 0)   // closed: what came is all there is
                return decode (data.data);
            data.append (buf[0:n]);
        }
        return decode (data.data[0:newline (data.data) + 1]);
    }

    int newline (uint8[] bytes) {
        for (var i = 0; i < bytes.length; i++)
            if (bytes[i] == '\n')
                return i;
        return -1;
    }

    string decode (uint8[] bytes) {
        var copy = new uint8[bytes.length + 1];
        Memory.copy (copy, bytes, bytes.length);
        copy[bytes.length] = 0;
        return ((string) copy).make_valid (bytes.length);
    }

    /* Everything left in a pipe. */
    string read_all (int fd) {
        var data = new ByteArray ();
        var buf = new uint8[4096];
        while (true) {
            var n = Posix.read (fd, buf, buf.length);
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (n <= 0)
                break;
            data.append (buf[0:n]);
        }
        return decode (data.data);
    }

    /* Stop a program that runs in its own session, with whatever it started: asked first,
     * then, a second later, made to. → its wait status. */
    int stop (Posix.pid_t pid) {
        int status;
        Posix.kill (-pid, Posix.Signal.TERM);
        for (var i = 0; i < 100; i++) {
            if (Posix.waitpid (pid, out status, Posix.WNOHANG) != 0) {
                Posix.kill (-pid, Posix.Signal.KILL);   // what it started and left
                return status;
            }
            Thread.usleep (10000);
        }
        Posix.kill (-pid, Posix.Signal.KILL);
        Posix.waitpid (pid, out status, 0);
        return status;
    }

    /* First stdout line of a shell command, which is then stopped with everything it
     * started: null if nothing came within `timeout` s, Failed if it failed silently. */
    public string? first_line (string cmd, double timeout = 10) throws Failed {
        Pid pid;
        int out_fd, err_fd;
        try {
            Process.spawn_async_with_pipes (null, {"sh", "-c", "exec " + cmd}, null,
                                            SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD,
                                            () => { Posix.setsid (); }, out pid, null, out out_fd, out err_fd);
        } catch (SpawnError e) {
            throw new Failed.SILENTLY (Common.not_run (e, "sh"));
        }
        var line = line_within (out_fd, timeout);
        var status = stop ((Posix.pid_t) pid);
        Posix.close (out_fd);
        string? failed = null;
        if (line == "") {   // stdout closed without a line: did it fail?
            var code = Process.if_exited (status) ? Process.exit_status (status) : -(int) Process.term_sig (status);
            if (code != 0) {
                var err = lines_of (read_all (err_fd));
                failed = err.length > 0 ? err[err.length - 1] : @"exit $code";
            }
        }
        Posix.close (err_fd);
        Process.close_pid (pid);
        if (failed != null)
            throw new Failed.SILENTLY (failed);
        return line;
    }

    // ── The checks: each says its result, → its problems ──

    public int doctor_hypr () {
        string out_text, err_text;
        int status;
        try {
            status = Common.capture ({"hyprctl", "configerrors"}, out out_text, out err_text, 10);
        } catch (Error e) {   // it isn't installed, or didn't answer: the message says so
            Term.error (e.message);
            return 1;
        }
        string[] lines = {};
        foreach (var line in lines_of (out_text))
            if (line.strip () != "")
                lines += line.strip ();
        if (status != 0) {   // it couldn't ask: that says nothing about the config
            Term.error ("hyprctl couldn't ask Hyprland (%s). Run hyppuccin doctor from a terminal opened in this session."
                        .printf (lines.length > 0 ? lines[lines.length - 1] : @"exit $status"));
            return 1;
        }
        if (lines.length > 0 && !(lines.length == 1 && lines[0] == "no errors")) {
            foreach (var line in lines)
                Term.error (line);
            return lines.length;
        }
        Term.ok ("No config errors");
        return 0;
    }

    /* The module programs behind the bar's watchers, as desktop/bard.vala lists them
     * (its SCRIPTS: audio, battery …), sorted. read: false when it can't be (and that's said). */
    public string[] bar_scripts (out bool read) {
        string text;
        read = true;
        try {
            FileUtils.get_contents (ROOT () + "/desktop/bard.vala", out text);
        } catch (FileError e) {
            unread (ROOT () + "/desktop/bard.vala");
            read = false;
            return {};
        }
        string[] names = {};
        MatchInfo m;
        try {
            if (new Regex ("\\bSCRIPTS\\s*=\\s*\\{([^}]*)\\}").match (text, 0, out m)) {
                var list = m.fetch (1);
                MatchInfo q;
                var quoted = new Regex ("\"([^\"]+)\"");
                quoted.match (list, 0, out q);
                for (; q.matches (); next (q)) {
                    var name = q.fetch (1);
                    if (!(name in names))
                        names += name;
                }
            }
        } catch (RegexError e) {
        }
        return sorted (names);
    }

    /* Run every bar module's program once, in its own default mode, and check it
     * prints its update. */
    public int doctor_bar () {
        var problems = 0;
        bool read;
        var scripts = bar_scripts (out read);
        if (!read)
            return 1;
        foreach (var name in scripts) {
            string? res;
            try {
                res = first_line (Shell.quote (ROOT () + "/bin/" + name));
            } catch (Failed e) {
                Term.error (@"$name failed: $(e.message)");
                problems++;
                continue;
            }
            if (res == null) {
                Term.error (@"$name printed nothing within 10 s");
                problems++;
                continue;
            }
            var why = Update.why_bad (res);
            if (why != null) {
                var said = res.strip ();
                if (said.char_count () > 80)
                    said = said.substring (0, said.index_of_nth_char (80));
                Term.error (@"$name printed bad JSON ($why): $said");
                problems++;
            }
        }
        if (scripts.length == 0) {
            Term.error ("desktop/bard.vala names no module programs");
            return 1;
        }
        if (problems == 0)
            Term.ok (@"Each of the $(scripts.length) module programs printed its update");
        return problems;
    }

    /* Without opening anything: every name a drawer takes from another desktop file
     * (Panel.x, Wifi.x: each desktop/*.vala's namespace) must exist there. */
    public int doctor_drawers () {
        int problems;
        foreach (var problem in ValaNames.problems (ROOT () + "/desktop", out problems)) {
            Term.error (problem);
            problems++;
        }
        if (problems == 0)
            Term.ok ("Every name they use exists");
        return problems;
    }

    /* bash -n every shell script; every ~/.config path the configs mention must exist. */
    public int doctor_scripts () {
        var problems = 0;
        unread_folders = new GenericSet<string> (str_hash, str_equal);
        string[] scripts = {};
        foreach (var p in project_files ())
            if (p.has_suffix (".sh"))
                scripts += p;
        scripts = sorted_by (scripts, Common.path_cmp);
        foreach (var path in scripts) {
            string err;
            int status;
            try {
                Process.spawn_sync (null, {"bash", "-n", path}, null, SpawnFlags.SEARCH_PATH, null, null,
                                    out err, out status);
            } catch (SpawnError e) {
                err = Common.not_run (e, "bash");
                status = 1 << 8;
            }
            if (status != 0) {
                var lines = lines_of (err.make_valid ());
                Term.error ("%s: %s".printf (rel (path), lines.length > 0 ? lines[lines.length - 1] : ""));
                problems++;
            }
            if (Posix.access (path, Posix.X_OK) != 0) {   // sourced files may skip it
                uint8[] head = {};
                try {
                    FileUtils.get_data (path, out head);
                } catch (FileError e) {
                }
                if (head.length >= 2 && head[0] == '#' && head[1] == '!') {
                    Term.error (@"$(rel (path)) isn't executable");
                    problems++;
                }
            }
        }
        Regex refs;
        try {
            refs = new Regex ("(*UCP)~/\\.config/[\\w./-]+");
        } catch (RegexError e) {
            assert_not_reached ();
        }
        var config_home = Environment.get_home_dir () + "/.config";
        string[] files = {ROOT () + "/hypr/hyprland.lua", ROOT () + "/hypr/hypridle.conf"};
        foreach (var p in glob (ROOT () + "/hypr/scripts", ".sh"))
            files += p;
        foreach (var p in glob (ROOT () + "/desktop", ".vala"))
            files += p;
        problems += (int) unread_folders.length;
        foreach (var p in files) {
            var text = text_of (p);
            if (text == null) {
                problems++;
                continue;
            }
            string[] found = {};
            MatchInfo m;
            refs.match (text, 0, out m);
            for (; m.matches (); next (m)) {
                var r = m.fetch (0);
                if (!(r in found))
                    found += r;
            }
            foreach (var r in sorted (found)) {
                var target = config_home + "/" + r.substring ("~/.config/".length);
                while (target.has_suffix ("."))
                    target = target.substring (0, target.length - 1);
                if (!FileUtils.test (target, FileTest.EXISTS)) {
                    Term.error ("%s: ~/.config/%s doesn't exist".printf (rel (p), target.substring (config_home.length + 1)));
                    problems++;
                }
            }
        }
        if (problems == 0)
            Term.ok ("Every script reads, and every ~/.config path exists");
        return problems;
    }

    /* `rice check`, as its own program: each problem it prints, then its result line. */
    public int rice_check () {
        string out_text, err_text;
        int status;
        try {
            Process.spawn_sync (null, {ROOT () + "/bin/rice", "check"}, null, 0, null, out out_text, out err_text,
                                out status);
        } catch (SpawnError e) {
            Term.error (Common.not_run (e, ROOT () + "/bin/rice"));
            return 1;
        }
        string[] lines = {};
        foreach (var line in lines_of ((out_text + err_text).make_valid ()))
            if (line.strip () != "")
                lines += line.strip ();
        if (Process.if_exited (status) && Process.exit_status (status) == 0) {
            Term.ok (lines.length > 0 ? lines[lines.length - 1] : "No problems");
            return 0;
        }
        var problems = lines;
        try {
            if (lines.length > 0 && new Regex ("^\\d+ problems?$").match (lines[lines.length - 1]))
                problems = lines[0:lines.length - 1];
        } catch (RegexError e) {
        }
        foreach (var line in problems)
            Term.error (line);
        if (problems.length == 0) {   // stopped before it said why
            Term.error ("rice check stopped without a word (%s). Run rice check to see why.".printf (
                Process.if_exited (status) ? "exit %d".printf (Process.exit_status (status))
                                           : "signal %d".printf (Process.term_sig (status))));
            return 1;
        }
        return problems.length;
    }

    delegate int Check ();

    class Step : Object {
        public string title;
        public Check fn;

        public Step (string title, owned Check fn) {
            this.title = title;
            this.fn = (owned) fn;
        }
    }

    /* `hyppuccin doctor`: every check, step by step, in hyppuccin's terminal pieces.
     * → the exit status (1: problems). Each check says its own result. */
    public int run () {
        var started = get_real_time () / 1e6;
        var total = 0;
        var in_hyprland = Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != null
                          && Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") != "";
        Step[] steps = {new Step ("Theme and colours typed in by hand (rice check)", rice_check)};
        if (in_hyprland)
            steps += new Step ("Hyprland config", doctor_hypr);
        steps += new Step ("Bar modules (each program run once)", doctor_bar);
        steps += new Step ("Drawers (names they use from the other desktop files)", doctor_drawers);
        steps += new Step ("Shell scripts and ~/.config paths", doctor_scripts);
        Term.STEPS = steps.length;
        Term.title ("Check the desktop", "hyppuccin doctor · " + Term.home (ROOT ()));
        foreach (var s in steps) {
            Term.step (s.title);
            total += s.fn ();
        }
        if (!in_hyprland)
            Term.note ("Hyprland's config was left out: only a Hyprland session can read it");
        if (total != 0)
            Term.die ("%d problem%s (%s). Each one is listed above, with where it is. Fix them, then run hyppuccin doctor again."
                      .printf (total, total != 1 ? "s" : "", Term.took (started)));
        Term.last ("No problems", Term.took (started));
        return 0;
    }
}

/* The drawers' names: a desktop/*.vala's Ns.name, where Ns is the namespace of another
 * (or the same) desktop/*.vala, must be declared there (public, internal or
 * protected; a class, struct, enum … of any kind). Strings and comments are left out;
 * a template's $(…) is code. */
namespace Doctor.ValaNames {
    /* The source with its strings and comments as spaces (line ends kept). */
    class Blanker : Object {
        uint8[] c;
        int n;

        public Blanker (string src) {
            c = src.data;
            n = c.length;
        }

        public string run () {
            scan_code (0, false);
            var copy = new uint8[n + 1];
            Memory.copy (copy, c, n);
            copy[n] = 0;
            return ((string) copy).dup ();
        }

        void blank (int at) {
            if (at < n && c[at] != '\n')
                c[at] = ' ';
        }

        bool at (int i, string s) {
            for (var k = 0; k < s.length; k++)
                if (i + k >= n || c[i + k] != s[k])
                    return false;
            return true;
        }

        int scan_code (int i, bool in_template) {
            var depth = 0;
            while (i < n) {
                if (at (i, "//")) {
                    while (i < n && c[i] != '\n')
                        blank (i++);
                    continue;
                }
                if (at (i, "/*")) {
                    blank (i++);
                    blank (i++);
                    while (i < n && !at (i, "*/"))
                        blank (i++);
                    blank (i++);
                    blank (i++);
                    continue;
                }
                if (at (i, "\"\"\"")) {   // verbatim: no escapes
                    for (var k = 0; k < 3; k++)
                        blank (i++);
                    while (i < n && !at (i, "\"\"\""))
                        blank (i++);
                    for (var k = 0; k < 3; k++)
                        blank (i++);
                    continue;
                }
                if (c[i] == '@' && i + 1 < n && c[i + 1] == '"') {
                    blank (i++);
                    i = scan_string (i, true);
                    continue;
                }
                if (c[i] == '"') {
                    i = scan_string (i, false);
                    continue;
                }
                if (c[i] == '\'') {   // a character
                    blank (i++);
                    while (i < n && c[i] != '\'' && c[i] != '\n') {
                        if (c[i] == '\\')
                            blank (i++);
                        blank (i++);
                    }
                    blank (i++);
                    continue;
                }
                if (in_template) {
                    if (c[i] == '(') {
                        depth++;
                    } else if (c[i] == ')') {
                        if (depth == 0) {
                            blank (i);
                            return i + 1;
                        }
                        depth--;
                    }
                }
                i++;
            }
            return i;
        }

        int scan_string (int i, bool template) {
            blank (i++);
            while (i < n && c[i] != '"' && c[i] != '\n') {
                if (c[i] == '\\') {
                    blank (i++);
                    blank (i++);
                    continue;
                }
                if (template && c[i] == '$' && i + 1 < n && c[i + 1] == '(') {
                    blank (i++);
                    blank (i++);
                    i = scan_code (i, true);
                    continue;
                }
                blank (i++);
            }
            blank (i);
            return i + 1;
        }
    }

    Regex re (string pattern) {
        try {
            return new Regex (pattern, RegexCompileFlags.MULTILINE);
        } catch (RegexError e) {
            assert_not_reached ();
        }
    }

    /* Every name a file declares for others. */
    void declared (string code, GenericSet<string> into) {
        string[] patterns = {
            "\\b(?:class|struct|enum|interface|errordomain|namespace)\\s+(\\w+)",
            "\\b(?:public|internal|protected)\\s+"
            + "(?:(?:static|const|abstract|virtual|override|async|unowned|owned|extern|inline|sealed|new|weak|signal|delegate|class)\\s+)*"
            + "[\\w.]+(?:<[^;{()=]*?>)?[?*]?(?:\\[[,\\s]*\\])?[?*]?\\s+(\\w+)(?:<[\\w\\s,]+>)?\\s*(?:\\(|=|;|\\{|\\[)"
        };
        foreach (var p in patterns) {
            MatchInfo m;
            re (p).match (code, 0, out m);
            for (; m.matches (); next (m))
                into.add (m.fetch (1));
        }
    }

    /* Each name a desktop/*.vala takes from a namespace there that doesn't declare it:
     * "desktop/F:LINE: Ns has no NAME". unread_files: how many files (or the folder)
     * couldn't be read, each said here. */
    public string[] problems (string dir, out int unread_files) {
        unread_files = 0;
        string[] files = {};
        try {
            var d = Dir.open (dir);
            string? name;
            while ((name = d.read_name ()) != null)
                if (name.has_suffix (".vala") && !FileUtils.test (@"$dir/$name", FileTest.IS_DIR))
                    files += name;
        } catch (FileError e) {
            unread (dir);
            unread_files++;
        }
        files = sorted (files);
        var code = new HashTable<string, string> (str_hash, str_equal);
        var decls = new HashTable<string, GenericSet<string>> (str_hash, str_equal);   // namespace → its names
        foreach (var f in files) {
            var text = text_of (@"$dir/$f");
            if (text == null) {
                unread_files++;
                continue;
            }
            code[f] = new Blanker (text).run ();
            MatchInfo m;
            if (!re ("^\\s*namespace\\s+(\\w+)").match (code[f], 0, out m))
                continue;
            var ns = m.fetch (1);
            if (!(ns in decls))
                decls[ns] = new GenericSet<string> (str_hash, str_equal);
            declared (code[f], decls[ns]);
        }
        string[] found = {};
        if (decls.size () == 0)
            return found;
        string[] alts = {};
        decls.foreach ((k, v) => alts += k);
        var refs = re ("(?<![\\w.])(" + string.joinv ("|", alts) + ")\\s*\\.\\s*([A-Za-z_]\\w*)");
        foreach (var f in files) {
            if (!(f in code))
                continue;
            var text = code[f];
            MatchInfo m;
            refs.match (text, 0, out m);
            for (; m.matches (); next (m)) {
                var ns = m.fetch (1);
                var name = m.fetch (2);
                if (decls[ns].contains (name))
                    continue;
                int s, e;
                m.fetch_pos (1, out s, out e);
                var line = 1;
                for (var k = 0; k < s; k++)
                    if (text[k] == '\n')
                        line++;
                found += @"desktop/$f:$line: $ns has no $name";
            }
        }
        return found;
    }
}

/* Whether a bar program's line is an update, read as strict JSON (but for NaN and
 * Infinity), and if not, what's wrong and where: "Expecting value: line 1 column 1
 * (char 0)", the characters counted from 0. */
namespace Doctor.Update {
    errordomain Bad {
        JSON
    }

    class Reader : Object {
        unichar[] s;
        int len;
        public bool has_text = false;   // the top level is an object with "text"

        public Reader (string text) {
            unichar[] chars = {};
            unichar c;
            for (int i = 0; text.get_next_char (ref i, out c);)
                chars += c;
            s = chars;
            len = chars.length;
        }

        Bad fail (string msg, int pos) {
            var line = 1;
            var last = -1;
            for (var i = 0; i < pos && i < len; i++)
                if (s[i] == '\n') {
                    line++;
                    last = i;
                }
            return new Bad.JSON ("%s: line %d column %d (char %d)", msg, line, pos - last, pos);
        }

        bool ws (unichar c) {
            return c == ' ' || c == '\t' || c == '\n' || c == '\r';
        }

        int skip (int i) {
            while (i < len && ws (s[i]))
                i++;
            return i;
        }

        bool word (int i, string w) {
            for (var k = 0; k < w.length; k++)
                if (i + k >= len || s[i + k] != w[k])
                    return false;
            return true;
        }

        bool digit (int i) {
            return i < len && s[i] >= '0' && s[i] <= '9';
        }

        public void decode () throws Bad {
            if (len > 0 && s[0] == 0xFEFF)
                throw fail ("Unexpected UTF-8 BOM (decode using utf-8-sig)", 0);
            int end;
            var top = skip (0);
            var is_object = top < len && s[top] == '{';
            var keys = new GenericArray<string> ();
            end = value (top, is_object ? keys : null);
            end = skip (end);
            if (end != len)
                throw fail ("Extra data", end);
            foreach (var k in keys.data)
                if (k == "text")
                    has_text = true;
        }

        /* One value from i, → where it ends. Nothing there: "Expecting value". */
        int value (int i, GenericArray<string>? keys = null) throws Bad {
            if (i >= len)
                throw fail ("Expecting value", i);
            var c = s[i];
            if (c == '"') {
                string text;
                return str (i + 1, out text);
            }
            if (c == '{')
                return object (i + 1, keys);
            if (c == '[')
                return array (i + 1);
            if (c == 'n' && word (i, "null"))
                return i + 4;
            if (c == 't' && word (i, "true"))
                return i + 4;
            if (c == 'f' && word (i, "false"))
                return i + 5;
            if (c == 'N' && word (i, "NaN"))
                return i + 3;
            if (c == 'I' && word (i, "Infinity"))
                return i + 8;
            if (c == '-' && word (i + 1, "Infinity"))
                return i + 9;
            return number (i);
        }

        int number (int start) throws Bad {
            var i = start;
            if (i < len && s[i] == '-') {
                i++;
                if (i >= len)
                    throw fail ("Expecting value", start);
            }
            if (i < len && s[i] >= '1' && s[i] <= '9') {
                i++;
                while (digit (i))
                    i++;
            } else if (i < len && s[i] == '0') {
                i++;
            } else {
                throw fail ("Expecting value", start);
            }
            if (i < len - 1 && s[i] == '.' && digit (i + 1)) {
                i += 2;
                while (digit (i))
                    i++;
            }
            if (i < len - 1 && (s[i] == 'e' || s[i] == 'E')) {
                var e = i;
                i++;
                if (i < len - 1 && (s[i] == '-' || s[i] == '+'))
                    i++;
                while (digit (i))
                    i++;
                if (!digit (i - 1))
                    i = e;
            }
            return i;
        }

        int hex4 (int from, int end, out unichar v) throws Bad {
            v = 0;
            for (var k = from; k < end; k++) {
                var d = s[k];
                v <<= 4;
                if (d >= '0' && d <= '9')
                    v |= d - '0';
                else if (d >= 'a' && d <= 'f')
                    v |= d - 'a' + 10;
                else if (d >= 'A' && d <= 'F')
                    v |= d - 'A' + 10;
                else
                    throw fail ("Invalid \\uXXXX escape", end - 5);
            }
            return end;
        }

        /* A string, from just after the opening quote, → past the closing one. */
        int str (int end, out string text) throws Bad {
            var begin = end - 1;
            var b = new StringBuilder ();
            while (true) {
                var next = end;
                unichar c = 0;
                for (; next < len; next++) {
                    c = s[next];
                    if (c == '"' || c == '\\')
                        break;
                    if (c <= 0x1f)
                        throw fail ("Invalid control character at", next);
                    b.append_unichar (c);
                }
                if (next >= len || !(c == '"' || c == '\\'))
                    throw fail ("Unterminated string starting at", begin);
                if (c == '"') {
                    text = b.str;
                    return next + 1;
                }
                next++;   // past the backslash
                if (next == len)
                    throw fail ("Unterminated string starting at", begin);
                c = s[next];
                if (c != 'u') {
                    end = next + 1;
                    switch (c) {
                        case '"': case '\\': case '/':
                            b.append_unichar (c);
                            break;
                        case 'b': b.append_c ('\b'); break;
                        case 'f': b.append_c ('\f'); break;
                        case 'n': b.append_c ('\n'); break;
                        case 'r': b.append_c ('\r'); break;
                        case 't': b.append_c ('\t'); break;
                        default:
                            throw fail ("Invalid \\escape", end - 2);
                    }
                    continue;
                }
                next++;
                end = next + 4;
                if (end >= len)
                    throw fail ("Invalid \\uXXXX escape", next - 1);
                unichar v;
                next = hex4 (next, end, out v);
                if (v >= 0xD800 && v <= 0xDBFF && end + 6 < len && s[next] == '\\' && s[next + 1] == 'u') {
                    unichar v2;
                    end += 6;
                    hex4 (next + 2, end, out v2);
                    if (v2 >= 0xDC00 && v2 <= 0xDFFF)
                        v = 0x10000 + (((v - 0xD800) << 10) | (v2 - 0xDC00));
                    else
                        end -= 6;
                }
                if (v < 0xD800 || v > 0xDFFF)
                    b.append_unichar (v);
            }
        }

        int object (int idx, GenericArray<string>? keys) throws Bad {
            idx = skip (idx);
            if (idx >= len || s[idx] != '}') {
                while (true) {
                    if (idx >= len || s[idx] != '"')
                        throw fail ("Expecting property name enclosed in double quotes", idx);
                    string key;
                    idx = str (idx + 1, out key);
                    if (keys != null)
                        keys.add (key);
                    idx = skip (idx);
                    if (idx >= len || s[idx] != ':')
                        throw fail ("Expecting ':' delimiter", idx);
                    idx = skip (idx + 1);
                    idx = value (idx);
                    idx = skip (idx);
                    if (idx < len && s[idx] == '}')
                        break;
                    if (idx >= len || s[idx] != ',')
                        throw fail ("Expecting ',' delimiter", idx);
                    var comma = idx;
                    idx = skip (idx + 1);
                    if (idx < len && s[idx] == '}')
                        throw fail ("Illegal trailing comma before end of object", comma);
                }
            }
            return idx + 1;
        }

        int array (int idx) throws Bad {
            idx = skip (idx);
            if (idx >= len || s[idx] != ']') {
                while (true) {
                    idx = value (idx);
                    idx = skip (idx);
                    if (idx < len && s[idx] == ']')
                        break;
                    if (idx >= len || s[idx] != ',')
                        throw fail ("Expecting ',' delimiter", idx);
                    var comma = idx;
                    idx = skip (idx + 1);
                    if (idx < len && s[idx] == ']')
                        throw fail ("Illegal trailing comma before end of array", comma);
                }
            }
            return idx + 1;
        }
    }

    /* Why a line isn't an update ({"text": …}), as doctor says it; null if it is. */
    public string? why_bad (string line) {
        var r = new Reader (line);
        try {
            r.decode ();
        } catch (Bad e) {
            return e.message;
        }
        return r.has_text ? null : "no \"text\"";
    }
}
