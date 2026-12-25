/* Repositories: where pacman gets packages.
 *
 * Read from /etc/pacman.conf and pacman's package lists (anyone may read both). A change
 * is a whole new pacman.conf: pacman-conf has to read it and find exactly the
 * repositories meant, then a floating kitty shows it as a diff and sudo (your password)
 * puts it in place, but only if pacman.conf didn't change in the meantime. Nothing is
 * installed or downloaded here: a repository turned on gets its package list with the
 * next update (the bar's updates), never with a lone `pacman -Sy`.
 *
 * repos_get ()'s data is JSON: {text, repos: [{name, on, start, end, keys: {"Server":
 * [values], …}, counts: null or [packages, [installed ones]]}], listed, elsewhere, mirrors}. */
namespace PageRepos {
    public string? PACMAN_CONF_;   // the tests' own two; none: the real ones
    public string? PACMAN_DB_;

    public string PACMAN_CONF () {
        return PACMAN_CONF_ ?? "/etc/pacman.conf";
    }

    public string PACMAN_DB () {
        return PACMAN_DB_ ?? "/var/lib/pacman";
    }
    public const string MIRRORLIST = "/etc/pacman.d/mirrorlist";
    public const string REPO_ICON = "\xf3\xb0\x8f\x97";      // U+F03D7
    public const string TESTING_ICON = "\xf3\xb0\x82\x96";   // U+F0096
    public const string OTHER_ICON = "\xf3\xb0\x96\x9f";     // U+F059F
    public const string[] ALWAYS_ON = {"core", "extra"};   // Arch can't update without these: no switch
    public const string[] TESTING = {"core-testing", "extra-testing", "multilib-testing"};
    public const string ARCH_EXAMPLE = "/custompkgs";   // how the Server of pacman.conf's commented [custom] example ends: not a repository
    const string KEYS = "(?:Include|Server|CacheServer|SigLevel|Usage)\\s*=";

    public string RUNTIME () {
        return Common.folder_of ("XDG_RUNTIME_DIR", Environment.get_tmp_dir ());
    }

    public string? REPO_ABOUT (string name) {
        switch (name) {
        case "core":
            return "Arch's base: kernel, pacman, systemd";
        case "extra":
            return "Arch's desktops, apps and tools";
        case "multilib":
            return "32-bit libraries, for Steam and the like";
        case "core-testing":
            return "Core's updates before release: can break";
        case "extra-testing":
            return "Extra's updates before release: can break";
        case "multilib-testing":
            return "Multilib's updates before release: can break";
        case "gnome-unstable":
            return "GNOME before release: can break";
        case "kde-unstable":
            return "KDE before release: can break";
        default:
            return null;
        }
    }

    Regex? repo_head_ = null;
    Regex? repo_head_off_ = null;
    Regex? repo_key_ = null;
    Regex? repo_key_off_ = null;
    Regex? repo_key_kept_ = null;

    void regexes () {
        if (repo_head_ != null)
            return;
        try {
            repo_head_ = new Regex ("^\\s*\\[([^\\]\\s]+)\\]\\s*$");
            repo_head_off_ = new Regex ("^#\\[([^\\]\\s]+)\\]\\s*$");
            repo_key_ = new Regex ("^\\s*" + KEYS);
            repo_key_off_ = new Regex ("^#" + KEYS);
            repo_key_kept_ = new Regex ("^#+" + KEYS);
        } catch (RegexError e) {
            error ("%s", e.message);
        }
    }

    public Regex REPO_HEAD () {
        regexes ();
        return repo_head_;
    }

    public Regex REPO_HEAD_OFF () {
        regexes ();
        return repo_head_off_;
    }

    public Regex REPO_KEY () {
        regexes ();
        return repo_key_;
    }

    public Regex REPO_KEY_OFF () {
        regexes ();
        return repo_key_off_;
    }

    /* A setting commented out, however many # it has. */
    Regex REPO_KEY_KEPT () {
        regexes ();
        return repo_key_kept_;
    }

    /* The lines of text, broken at \n, \r\n and the other line breaks; keepends: each with
     * its own. */
    string[] split_lines (string text, bool keepends = false) {
        string[] out_lines = {};
        var start = 0;
        var i = 0;
        var length = text.length;   // counted once: it's a long text
        while (i < length) {
            var c = text[i];
            if (c == '\n' || c == '\r' || c == '\x0b' || c == '\x0c' || c == '\x1c' || c == '\x1d' || c == '\x1e') {
                var end = i;
                if (c == '\r' && i + 1 < length && text[i + 1] == '\n')
                    i++;
                out_lines += text.substring (start, (keepends ? i + 1 : end) - start);
                start = i + 1;
            }
            i++;
        }
        if (start < length)
            out_lines += text.substring (start);
        return out_lines;
    }

    /* s without the spaces before it. */
    string lstrip (string s) {
        return s.chug ();
    }

    /* The repositories in pacman.conf, on or commented out (`#[name]`, the way Arch ships
     * its optional ones), in file order: {name, on, start, end, keys}. start is the
     * header's line, end the next header's; keys = {"Server": [values], …}. */
    public Json.Node pacman_sections (string text) {
        var lines = split_lines (text);
        int[] head_at = {};
        string[] head_name = {};
        bool[] head_on = {};
        for (var i = 0; i < lines.length; i++) {
            MatchInfo m;
            if (REPO_HEAD ().match (lines[i], 0, out m)) {
                head_at += i;
                head_name += m.fetch (1);
                head_on += true;
            }
            if (REPO_HEAD_OFF ().match (lines[i], 0, out m)) {
                head_at += i;
                head_name += m.fetch (1);
                head_on += false;
            }
        }
        var out_secs = new Json.Array ();
        for (var n = 0; n < head_at.length; n++) {
            var start = head_at[n];
            var name = head_name[n];
            var on = head_on[n];
            var end = n + 1 < head_at.length ? head_at[n + 1] : lines.length;
            var keys = new Json.Object ();
            for (var i = start + 1; i < end; i++) {
                var line = lines[i];
                if ((on ? REPO_KEY () : REPO_KEY_OFF ()).match (line)) {
                    var bare = lstrip (line);
                    while (bare.has_prefix ("#"))
                        bare = bare.substring (1);
                    var eq = bare.index_of ("=");
                    var k = bare.substring (0, eq).strip ();
                    var v = bare.substring (eq + 1).strip ();
                    if (!keys.has_member (k))
                        keys.set_array_member (k, new Json.Array ());
                    keys.get_array_member (k).add_string_element (v);
                }
            }
            var example = false;
            if (keys.has_member ("Server"))
                foreach (var s in keys.get_array_member ("Server").get_elements ())
                    if (s.get_string ().has_suffix (ARCH_EXAMPLE))
                        example = true;
            if (name == "options" || (!on && example))
                continue;
            var sec = new Json.Object ();
            sec.set_string_member ("name", name);
            sec.set_boolean_member ("on", on);
            sec.set_int_member ("start", start);
            sec.set_int_member ("end", end);
            sec.set_object_member ("keys", keys);
            out_secs.add_object_element (sec);
        }
        var node = new Json.Node (Json.NodeType.ARRAY);
        node.set_array (out_secs);
        return node;
    }

    /* A section's settings named k (its "keys" member). */
    string[] key_values (Json.Node s, string k) {
        var keys = Drawers.at (s, "keys");
        string[] out_values = {};
        foreach (var v in Drawers.items (keys, k))
            out_values += Drawers.str (v);
        return out_values;
    }

    /* pacman.conf's text with the repositories in changes ({name: on}) turned on (header
     * and settings uncommented) or off (commented out); the rest untouched. A setting that
     * was commented out while the repository was on (an old Server) gets one # more when it
     * goes off, and loses only that one when it's on again: it never comes to life, and off
     * and on again gives back the same file (but for spaces before a line). */
    public string with_repos (string text, HashTable<string, bool> changes) {
        var lines = split_lines (text, true);
        var done = new GenericSet<string> (str_hash, str_equal);
        foreach (var s in Common.elements (pacman_sections (text))) {
            var name = Drawers.text (s, "name");
            if (!changes.contains (name) || done.contains (name) || changes[name] == Drawers.flag (s, "on"))
                continue;
            done.add (name);
            var to = changes[name];
            for (var i = (int) Drawers.whole (s, "start"); i < (int) Drawers.whole (s, "end"); i++) {
                var line = lines[i];
                if (i == Drawers.whole (s, "start"))
                    lines[i] = to ? line.substring (1) : "#" + lstrip (line);
                else if (to && REPO_KEY_KEPT ().match (line))
                    lines[i] = line.substring (1);
                else if (!to && (REPO_KEY ().match (line) || REPO_KEY_KEPT ().match (line)))
                    lines[i] = "#" + lstrip (line);
            }
        }
        return string.joinv ("", lines);
    }

    /* (packages, [installed ones]) of a list */
    public class Counts : Object {
        public int packages;
        public string[] installed;
        public string when = "";   // the list's and the packages' times it was counted at

        public Counts (int packages, string[] installed) {
            this.packages = packages;
            this.installed = installed;
        }
    }

    HashTable<string, Counts>? repo_counts_ = null;
    Mutex counts_lock;

    int64 mtime (string path) throws GLib.Error {
        var info = File.new_for_path (path).query_info ("time::modified,time::modified-usec", FileQueryInfoFlags.NONE);
        var t = info.get_modification_date_time ();
        return t.to_unix () * 1000000 + t.get_microsecond ();
    }

    /* (packages, [installed ones]) in a repository's package list, null before pacman has
     * downloaded it. Cached until that list or the installed packages change. */
    public Counts? repo_counts (string name) {
        string when;
        try {
            when = "%s\n%s".printf (mtime (Path.build_filename (PACMAN_DB (), "sync", name + ".db")).to_string (),
                                       mtime (Path.build_filename (PACMAN_DB (), "local")).to_string ());
        } catch (GLib.Error e) {
            return null;
        }
        counts_lock.lock ();
        if (repo_counts_ == null)
            repo_counts_ = new HashTable<string, Counts> (str_hash, str_equal);
        var have = repo_counts_[name];
        counts_lock.unlock ();
        if (have != null && have.when == when)
            return have;
        var r = Core.run ({"env", "LC_ALL=C.UTF-8", "LANGUAGE=", "pacman", "-Sl", name}, 30);   // [installed], in English
        if (r.returncode != 0)
            return null;
        var lines = split_lines (r.stdout);
        string[] installed = {};
        foreach (var ln in lines)
            if (" [installed" in ln) {
                var words = words_of (ln);   // multilib steam 1.0.0.85-1 [installed]
                installed += words[1];
            }
        var c = new Counts (lines.length, installed);
        counts_lock.lock ();
        c.when = when;
        repo_counts_[name] = c;
        counts_lock.unlock ();
        return c;
    }

    /* The words of s. */
    string[] words_of (string s) {
        string[] w = {};
        foreach (var x in s.split_set (" \t\n\r\x0b\x0c"))
            if (x != "")
                w += x;
        return w;
    }

    public Json.Node? repos_get () throws GLib.Error {
        var text = Core.read_text (PACMAN_CONF ());
        var sections = Common.elements (pacman_sections (text));
        var on = new GenericSet<string> (str_hash, str_equal);
        foreach (var s in sections)
            if (Drawers.flag (s, "on"))
                on.add (Drawers.text (s, "name"));
        var repos = new Json.Array ();
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (var s in sections) {   // a name twice (on and commented out): the one pacman uses
            var name = Drawers.text (s, "name");
            if (seen.contains (name) || (!Drawers.flag (s, "on") && on.contains (name)))
                continue;
            seen.add (name);
            var o = s.get_object ();
            var c = Drawers.flag (s, "on") ? repo_counts (name) : null;
            if (c == null) {
                o.set_null_member ("counts");
            } else {
                var counts = new Json.Array ();
                counts.add_int_element (c.packages);
                counts.add_element (Drawers.strings (c.installed));
                o.set_array_member ("counts", counts);
            }
            repos.add_object_element (o);
        }
        var listed = words_of (Core.run ({"pacman-conf", "--config", PACMAN_CONF (), "--repo-list"}).stdout);
        string[] servers = {};
        var server_re = new Regex ("^\\s*Server\\s*=");
        foreach (var ln in split_lines (Core.read_text (MIRRORLIST)))
            if (server_re.match (ln))
                servers += ln.substring (ln.index_of ("=") + 1).strip ();
        string[] elsewhere = {};
        foreach (var n in listed)
            if (!on.contains (n))
                elsewhere += n;
        var d = new Json.Object ();
        d.set_string_member ("text", text);
        d.set_array_member ("repos", repos);
        d.set_member ("listed", Drawers.strings (listed));
        d.set_member ("elsewhere", Drawers.strings (elsewhere));
        d.set_member ("mirrors", Drawers.strings (servers));
        return Drawers.node_of (d);
    }

    /* The host of an address ("mirror.example.org"), or all of it when it has none. */
    string host_of (string u) {
        try {
            var uri = Uri.parse (u, UriFlags.NONE);
            var host = uri.get_host ();
            if (host != null && host != "")
                return Common.lower (host);
        } catch (UriError e) {
        }
        return u;
    }

    /* Where a repository that isn't Arch's comes from, in a few words. */
    public string repo_source (Json.Node s) {
        string[] parts = {"Not from Arch"};
        string[] where = {};
        foreach (var u in key_values (s, "Server"))
            where += host_of (u);
        foreach (var inc in key_values (s, "Include"))
            where += inc;
        foreach (var w in where)
            if (!(w in parts[1:parts.length]))   // each once
                parts += w;
        var level = words_of (string.joinv (" ", key_values (s, "SigLevel")));
        if ("Never" in level || "PackageNever" in level)
            parts += "packages aren't signature-checked";
        if ("Optional" in level || "PackageOptional" in level)
            parts += "unsigned packages accepted";
        return string.joinv (" · ", parts);
    }

    /* A set of names. */
    GenericSet<string> set_of (string[] names) {
        var s = new GenericSet<string> (str_hash, str_equal);
        foreach (var n in names)
            s.add (n);
        return s;
    }

    /* The repositories that should be on after turning name on or off. The testing ones
     * move as one: core-testing with extra-testing, and multilib-testing with them while
     * multilib is on, so packages built against each other stay at matching versions. */
    public void wanted_repos (HashTable<string, Json.Node> secs, string name, bool on, out GenericSet<string> active,
                              out GenericSet<string> want) {
        active = new GenericSet<string> (str_hash, str_equal);
        foreach (var n in secs.get_keys ())
            if (Drawers.flag (secs[n], "on"))
                active.add (n);
        want = new GenericSet<string> (str_hash, str_equal);
        foreach (var n in active.get_values ())
            want.add (n);
        if (name in TESTING || name == "multilib") {
            var any_testing = false;
            foreach (var t in TESTING)
                if (active.contains (t))
                    any_testing = true;
            var testing = name in TESTING ? on : any_testing;
            var multilib = name == "multilib" ? on : active.contains ("multilib");
            foreach (var t in TESTING)
                want.remove (t);
            want.remove ("multilib");
            if (multilib)
                want.add ("multilib");
            if (testing) {
                want.add ("core-testing");
                want.add ("extra-testing");
                if (multilib)
                    want.add ("multilib-testing");
            }
        } else if (on) {
            want.add (name);
        } else {
            want.remove (name);
        }
    }

    /* What the popup says about a change besides the diff. */
    public string[] change_notes (HashTable<string, Json.Node> secs, string[] turned_on, string[] turned_off) {
        string[] notes = {};
        foreach (var n in turned_off) {
            string[] installed = {};
            var counts = Drawers.at (secs[n], "counts");
            if (Common.truthy (counts))
                foreach (var x in Common.elements (Common.elements (counts)[1]))
                    installed += Drawers.str (x);
            if (installed.length > 0) {
                var some = string.joinv (", ", installed.length > 6 ? installed[0:6] : installed)
                           + (installed.length > 6 ? " and %d more".printf (installed.length - 6) : "");
                notes += "%s came from %s (%s). While it's off, %s no updates.".printf (
                    Core.plural (installed.length, "installed package"), n, some,
                    installed.length != 1 ? "they get" : "it gets");
            }
        }
        var off_testing = false, on_testing = false;
        foreach (var n in turned_off)
            if (n in TESTING)
                off_testing = true;
        foreach (var n in turned_on)
            if (n in TESTING)
                on_testing = true;
        if (off_testing)
            notes += "Packages you got from testing keep their newer versions until the released ones catch up. "
                     + "To go back to the released versions now: sudo pacman -Syuu";
        if (on_testing)
            notes += "Testing packages aren't released yet: things can break. Turn testing off here to stop.";
        return notes;
    }

    string[] sorted (GenericSet<string> set) {
        string[] out_items = {};
        foreach (var s in set.get_values ())
            out_items += s;
        qsort_with_data<string> (out_items, sizeof (string), (a, b) => strcmp (a, b));
        return out_items;
    }

    /* path and all that's in it, gone; what can't go stays. */
    void remove_tree (string path) {
        try {
            var dir = Dir.open (path);
            string? n;
            while ((n = dir.read_name ()) != null) {
                var p = Path.build_filename (path, n);
                if (FileUtils.test (p, FileTest.IS_DIR) && !FileUtils.test (p, FileTest.IS_SYMLINK))
                    remove_tree (p);
                else
                    FileUtils.unlink (p);
            }
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    }

    public delegate void Tell (string text, string? at);

    /* Turn a repository on or off (with the ones that go with it, see wanted_repos): a new
     * pacman.conf, checked by pacman's own parser, then shown and put in place in a
     * floating kitty. tell (text, group): the status line, under that group. */
    public void repo_change (Json.Node d, string name, bool on, owned Kit.Callback refresh, Tell tell) {
        var secs = new HashTable<string, Json.Node> (str_hash, str_equal);
        string[] order = {};
        foreach (var s in Drawers.items (d, "repos")) {
            var n = Drawers.text (s, "name");
            if (!secs.contains (n))
                order += n;
            secs[n] = s;
        }
        GenericSet<string> active, want;
        wanted_repos (secs, name, on, out active, out want);
        tell ("", null);

        var missing = new GenericSet<string> (str_hash, str_equal);
        foreach (var n in want.get_values ())
            if (!secs.contains (n))
                missing.add (n);
        if (missing.length > 0) {
            refuse ("pacman.conf has no %s to turn on. Add %s with Edit on the pacman.conf row.".printf (
                string.joinv (" and ", sorted (missing)), missing.length > 1 ? "them" : "it"), on, refresh, tell);
            return;
        }
        var testing = new GenericSet<string> (str_hash, str_equal);
        foreach (var n in want.get_values ())
            if (n in TESTING)
                testing.add (n);
        foreach (var t in sorted (testing)) {
            var base_name = t.has_suffix ("-testing") ? t.substring (0, t.length - "-testing".length) : t;
            var @base = secs[base_name];
            if (@base != null && Drawers.whole (secs[t], "start") > Drawers.whole (@base, "start")) {
                refuse ("%s has to come before %s in pacman.conf, or pacman never uses it. ".printf (t, Drawers.text (@base, "name"))
                        + "Move it with Edit on the pacman.conf row.", on, refresh, tell);
                return;
            }
        }
        var changes = new HashTable<string, bool> (str_hash, str_equal);
        string[] turned_on = {}, turned_off = {};
        foreach (var n in order)
            if (want.contains (n) != active.contains (n)) {
                changes[n] = want.contains (n);
                if (want.contains (n))
                    turned_on += n;
                else
                    turned_off += n;
            }
        if (changes.size () == 0) {
            refresh ();
            return;
        }

        // the new file, checked by pacman's own parser before anyone sees it
        string? tmp = null;
        string text;
        try {
            FileUtils.get_contents (PACMAN_CONF (), out text);   // its own bytes: the page's text is made valid UTF-8
            if (text.make_valid () != Drawers.text (d, "text")) {
                refuse (PACMAN_CONF () + " changed in the meantime, so nothing was done. Try again.", on, refresh, tell);
                return;
            }
            tmp = DirUtils.mkdtemp (Path.build_filename (RUNTIME (), "rice-pacman-XXXXXX"));
            FileUtils.set_contents (Path.build_filename (tmp, "pacman.conf.now"), text);
            FileUtils.set_contents (Path.build_filename (tmp, "pacman.conf"), with_repos (text, changes));
        } catch (GLib.Error e) {
            if (tmp != null)
                remove_tree (tmp);
            refuse ("That change didn't come out right, so nothing was changed: %s. ".printf (e.message)
                    + "Try again, or change it by hand with Edit on the pacman.conf row.", on, refresh, tell);
            return;
        }
        var now = Path.build_filename (tmp, "pacman.conf.now");
        var @new = Path.build_filename (tmp, "pacman.conf");
        var r = Core.run ({"pacman-conf", "--config", @new, "--repo-list"});
        var expect = new GenericSet<string> (str_hash, str_equal);
        foreach (var n in Drawers.items (d, "listed"))
            expect.add (Drawers.str (n));
        foreach (var n in turned_on)
            expect.add (n);
        foreach (var n in turned_off)
            expect.remove (n);
        var got = words_of (r.stdout);
        var same = true;
        var got_set = set_of (got);
        if (got_set.length != expect.length)
            same = false;
        foreach (var n in got)
            if (!expect.contains (n))
                same = false;
        if (r.returncode != 0 || !same) {
            remove_tree (tmp);
            var said = got.length > 0 ? string.joinv (", ", got) : "nothing";
            refuse ("That change didn't come out right, so nothing was changed: "
                    + (r.returncode != 0 ? Core.gist (r) : "pacman would see " + said)
                    + ". Try again, or change it by hand with Edit on the pacman.conf row.", on, refresh, tell);
            return;
        }

        string[] said_parts = {};
        if (turned_on.length > 0)
            said_parts += "on " + string.joinv (", ", turned_on);
        if (turned_off.length > 0)
            said_parts += "off " + string.joinv (", ", turned_off);
        var words = string.joinv (" and ", said_parts);
        var notes = change_notes (secs, turned_on, turned_off);
        var done = "Done." + (turned_on.length > 0
                              ? " %s: the package list arrives with your next update from the bar.".printf (
                                  string.joinv (", ", turned_on))
                              : "");
        var target = Common.quote (PACMAN_CONF ());
        var put = "set -- \"$1\" \"$2\" \"$(realpath \"$3\")\"; cmp -s \"$1\" \"$3\" || exit 3; install -m 644 \"$2\" \"$3.rice\" && chown --reference=\"$3\" \"$3.rice\" && mv \"$3.rice\" \"$3\" || { rm -f \"$3.rice\"; exit 1; }";   // 3: changed meanwhile
        string[] script = {   // in the terminal pieces (Core.popup_script)
            "step " + Common.quote ("Turning " + words), "note " + Common.quote ("What changes in " + PACMAN_CONF () + ":"),
            "echo", "diff --color=always -u %s %s | tail -n +3".printf (target, Common.quote (@new))
        };
        foreach (var n in notes)
            script += "echo; info " + Common.quote (n);
        script += "echo";   // no question: the change can be undone (turn it back), and the password is the stop
        script += "sudo sh -c %s sh %s %s %s".printf (Common.quote (put), Common.quote (now), Common.quote (@new), target);
        script += "case $? in 0) last %s ;; ".printf (Common.quote (done))
                  + "3) error %s ;; ".printf (Common.quote (PACMAN_CONF () + " changed in the meantime, so nothing was done. Try again."))
                  + "*) error 'Nothing was changed: the lines above say why. Try again.' ;; esac";
        script += "rm -rf " + Common.quote (tmp);
        Core.in_popup ("rice-popup", "Repositories", string.joinv ("; ", script), () => {
            remove_tree (tmp);   // closing the window is how to say no: the script didn't get to it then
            refresh ();
        }, null);
    }

    void refuse (string msg, bool on, Kit.Callback refresh, Tell tell) {
        tell (msg, on ? "off" : "on");   // under the switch that was used
        refresh ();
    }

    /* sudoedit in a floating kitty, in your own editor; pacman.conf is checked after. */
    public void edit_as_root (string path, owned Kit.Callback refresh) {
        var broken = "pacman can't read it now. Edit it again and fix what it says above.";
        var edit = "SUDO_EDITOR=\"${SUDO_EDITOR:-${VISUAL:-${EDITOR:-nvim}}}\" sudoedit -- " + Common.quote (path);
        var checked = path == PACMAN_CONF ();
        if (checked)
            edit = "if ! %s; then echo; error 'Nothing was saved: the lines above say why. Try again.'; ".printf (edit)
                   + "elif pacman-conf --config %s --repo-list >/dev/null; then last 'pacman reads it fine.'; ".printf (
                         Common.quote (path))
                   + "else echo; error %s; fi".printf (Common.quote (broken));
        Core.in_popup ("rice-popup", "Edit " + Path.get_basename (path), edit, (owned) refresh, checked ? null : "Done.");
    }

    public string repo_about (Json.Node s, bool multilib = true) {
        var n = Drawers.text (s, "name");
        var about = REPO_ABOUT (n);
        var text = about != null && about != "" ? about : repo_source (s);
        if (n in TESTING && !Drawers.flag (s, "on"))   // once on, all three are in the On group
            text += n == "multilib-testing" && !multilib ? " · needs multilib on" : " · turns on with the others";
        if (Drawers.flag (s, "on")) {
            var c = Drawers.at (s, "counts");
            if (!Common.truthy (c))
                text += " · the next update brings its list";
            else
                text += " · %s of %s installed".printf (Core.thousands (Common.elements (Common.elements (c)[1]).length),
                                                        Core.thousands ((int64) Drawers.num (Common.elements (c)[0])));
        }
        return text;
    }

    /* (glyph, colour): Arch's own (teal), Arch's testing ones or someone else's (yellow:
     * worth a look); muted while off. */
    public string repo_icon (Json.Node s, out string color) {
        var n = Drawers.text (s, "name");
        var arch = REPO_ABOUT (n) != null;
        var glyph = arch && !(n in TESTING) ? REPO_ICON : arch ? TESTING_ICON : OTHER_ICON;
        if (!Drawers.flag (s, "on"))
            color = Theme.COLORS["muted"];
        else
            color = arch && !(n in TESTING) ? Theme.COLORS["teal"] : Theme.COLORS["yellow"];
        return glyph;
    }

    /* The status line and the group it's under ("on", "off"), made with the page so it
     * outlives the redraws; tell (text, group) changes it. */
    public class Msg : Object {
        public Ui.Line line;
        public string? at = null;

        public Msg () {
            line = Ui.message (0);
        }

        public void tell (string text, string? at) {
            this.at = at;
            line.say (text, text != "");
        }
    }

    public Gtk.Widget repos_build (Json.Node d, owned Kit.Callback refresh, Msg msg) {
        Gtk.Widget?[] on = {}, off = {};
        var multilib = false;
        foreach (var s in Drawers.items (d, "repos"))
            if (Drawers.text (s, "name") == "multilib")
                multilib = Drawers.flag (s, "on");
        foreach (var s in Drawers.items (d, "repos")) {
            var n = Drawers.text (s, "name");
            var is_on = Drawers.flag (s, "on");
            Gtk.Widget control;
            if (n in ALWAYS_ON && is_on)
                control = Ui.value ("Always on");
            else
                control = Panel.@switch (is_on, (to) => repo_change (d, n, to, () => refresh (), msg.tell));
            string color;
            var glyph = repo_icon (s, out color);
            var r = Ui.row (n, repo_about (s, multilib), {control}, glyph, color, is_on);
            if (is_on)
                on += r;
            else
                off += r;
        }
        foreach (var n in Drawers.items (d, "elsewhere"))
            on += Ui.row (Drawers.str (n), "Set in a file pacman.conf includes", {Ui.value ("On")}, OTHER_ICON,
                          Theme.COLORS["teal"]);
        var m = Drawers.items (d, "mirrors");
        var first = m.length > 0 ? host_of (Drawers.str (m[0])) : "";
        if (off.length == 0)
            off += Ui.empty ("Every repository in pacman.conf is on.");
        var off_count = 0;
        foreach (var s in Drawers.items (d, "repos"))
            if (!Drawers.flag (s, "on"))
                off_count++;
        return Panel.vbox ({
            Ui.group ("On, in order (%d)".printf (on.length), on),
            msg.at == "on" ? Ui.reuse (msg.line) : null,
            Ui.group ("Off (%d)".printf (off_count), off),
            msg.at == "off" ? Ui.reuse (msg.line) : null,
            Ui.group ("By hand", {
                Ui.row ("Arch mirrors", m.length > 0 ? "%d, tried in order from %s".printf (m.length, first)
                                                     : "None in " + MIRRORLIST,
                        {Panel.pill ("Edit", () => edit_as_root (MIRRORLIST, () => refresh ()))}, "\xf3\xb0\x92\x8d",   // U+F048D
                        m.length > 0 ? Theme.COLORS["teal"] : Theme.COLORS["red"]),
                Ui.row ("pacman.conf", "Add a repository someone gave you, or change anything by hand",
                        {Panel.pill ("Edit", () => edit_as_root (PACMAN_CONF (), () => refresh ()))}, "\xf3\xb0\xb7\x89")   // U+F0DC9
            })
        });
    }

    public Gtk.Widget repos_page (Window.Window win) throws GLib.Error {
        var msg = new Msg ();
        Panel.Live? rp = null;
        rp = Ui.embedded (repos_get, (d) => repos_build ((!) d, () => rp.refresh (true), msg), 5000);
        return Ui.page ("Repositories", "Where pacman gets packages from. A change shows what it does before it's made.",
                        {rp});
    }
}
