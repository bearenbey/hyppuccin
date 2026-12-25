/* tools/cleanup.vala — bin/cleanup finds what removed apps left in your home folder,
 * and moves it to the Trash (tools/trash.vala, hyppuccin's one Trash). Settings → System
 * → Home cleanup calls leftovers () and size (), and moves and puts back with Trash. */
namespace Cleanup {
    const string HELP = """cleanup finds what removed apps left in your home folder.

  cleanup                  list what each removed app left behind
  cleanup --trash          move all of it to the Trash
  cleanup --trash APP …    move what these apps left to the Trash
  cleanup --help           this text

It looks in ~/.config, ~/.cache, ~/.local/share and ~/.local/state, at the dotfiles
in your home folder, and in ~/.var/app for Flatpaks. An app counts as removed when
pacman's log says so and it isn't installed now. A file or folder counts as what it
left when it has the app's name (kdenlive: ~/.config/kdenliverc, ~/.cache/kdenlive),
and nothing installed goes by that name: no package, no command, no app in the app
drawer. Anything else is left out. And whatever goes, goes to the Trash, so it can
come back.

In a pipe, the list is one line for each thing: the app, a space, then the path.
The Trash keeps it all until you empty it. Settings → System → Home cleanup shows
the same list, with Undo.""";

    // Where it reads (the tests point them at stand-ins)
    public unowned string LOG = "/var/log/pacman.log";
    public unowned string LOCAL_DB = "/var/lib/pacman/local";   // a folder for each installed package: NAME-VERSION-RELEASE
    public unowned string FLATPAK = "/var/lib/flatpak";
    public unowned string FLATPAK_MORE = "/etc/flatpak/installations.d";
    public const string[] APPS_DEFAULT = {"/usr/share/applications", "/usr/local/share/applications"};
    public string[]? APPS = null;   // null: APPS_DEFAULT
    // Names many programs share, and hyppuccin's own: never one app's leftovers
    const string[] KEEP = {
        "Trash", "applications", "autostart", "dconf", "desktop-directories", "environment.d", "fontconfig",
        "fonts", "gtk-2.0", "gtk-3.0", "gtk-4.0", "icons", "keyrings", "menus", "mime", "mimeapps.list", "pulse",
        "recently-used.xbel", "rice", "sounds", "systemd", "themes", "thumbnails", "user-dirs.dirs",
        "user-dirs.locale", "xdg-desktop-portal", ".cache", ".config", ".local", ".var", ".hyppuccin", ".ssh",
        ".gnupg", ".pki", ".face", ".icons", ".themes", ".fonts"
    };
    const string PACKAGE_END = "-(bin|git|stable|beta|nightly|appimage|wayland)$";   // brave-bin is brave
    const string NAME_END = "(staterc|rc|\\.conf|\\.json|\\.toml|\\.ini|\\.ya?ml|\\.kcache|[-_]history)$";
    const string VERSION_END = "-\\d+(\\.\\d+)+$";   // gegl-0.4 is gegl's
    const string LOG_LINE = "^\\[([^\\]]+)\\] \\[ALPM\\] (installed|reinstalled|upgraded|downgraded|removed) (\\S+) ";
    const string[] MONTHS = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};

    /* What a removed app left: the app (its package), the day it was removed ("" for a
     * Flatpak) and the path. */
    public class Leftover : Object {
        public string app;
        public string when;
        public string path;

        public Leftover (string app, string when, string path) {
            this.app = app;
            this.when = when;
            this.path = path;
        }
    }

    /* One app's leftovers, in the order found (by_app ()). */
    public class AppLeftovers : Object {
        public string app;
        public GenericArray<Leftover> items = new GenericArray<Leftover> ();

        public AppLeftovers (string app) {
            this.app = app;
        }
    }

    // ── paths ──

    /* One spelling for a path: no doubled or trailing slashes, no "." parts. */
    string norm (string path) {
        if (path == "")
            return ".";
        var lead = path.has_prefix ("//") && !path.has_prefix ("///") ? "//" : path.has_prefix ("/") ? "/" : "";
        string[] parts = {};
        foreach (var p in path.split ("/"))
            if (p != "" && p != ".")
                parts += p;
        var rest = string.joinv ("/", parts);
        return lead + rest == "" ? "." : lead + rest;
    }

    string join_path (string a, string b) {
        return norm (a + "/" + b);
    }

    /* The last part of a path, "" when it has none. */
    string name_of (string path) {
        var p = norm (path);
        if (p == "/" || p == "//" || p == ".")
            return "";
        return Path.get_basename (p);
    }

    bool is_dir (string path) {
        return FileUtils.test (path, FileTest.IS_DIR);
    }

    bool is_symlink (string path) {
        return FileUtils.test (path, FileTest.IS_SYMLINK);
    }

    /* The names in a folder, A to Z; null when it can't be read. */
    string[]? listdir (string path) {
        Dir dir;
        try {
            dir = Dir.open (path);
        } catch (FileError e) {
            return null;
        }
        var names = new GenericArray<string> ();
        string? name;
        while ((name = dir.read_name ()) != null)
            names.add (name);
        names.sort (strcmp);
        return names.length > 0 ? names.data : new string[] {};   // an empty list's data is null
    }

    bool relative_to (string path, string base_path) {
        return path == base_path || path.has_prefix (base_path == "/" ? "/" : base_path + "/");
    }

    Regex re (string pattern, RegexCompileFlags flags = 0) {
        try {
            return new Regex (pattern, flags | RegexCompileFlags.NEWLINE_LF);
        } catch (RegexError e) {
            assert_not_reached ();
        }
    }

    string sub (string pattern, string text, string with = "") {
        try {
            return re (pattern).replace_literal (text, -1, 0, with);
        } catch (RegexError e) {
            return text;
        }
    }

    /* A file's text, or null: what isn't UTF-8 replaced, every line end a \n. */
    string? read_text (string path) {
        string text;
        size_t size;   // a NUL (a power cut leaves some in a log) isn't its end
        try {
            FileUtils.get_contents (path, out text, out size);
        } catch (FileError e) {
            return null;
        }
        return text.make_valid ((ssize_t) size).replace ("\r\n", "\n").replace ("\r", "\n");
    }

    // ── what's installed, what was removed ──

    public string home () {
        var h = Environment.get_variable ("HOME");
        if (h == null || h == "") {
            unowned Posix.Passwd? pw = Posix.getpwuid (Posix.getuid ());
            h = pw != null ? pw.pw_dir : Environment.get_home_dir ();
        }
        return norm (h);
    }

    string xdg (string variable, string fallback) {
        return norm (Common.folder_of (variable, join_path (home (), fallback)));
    }

    /* Where apps keep their files: ~/.config, ~/.cache, ~/.local/share, ~/.local/state. */
    public string[] places () {
        return {xdg ("XDG_CONFIG_HOME", ".config"), xdg ("XDG_CACHE_HOME", ".cache"),
                xdg ("XDG_DATA_HOME", ".local/share"), xdg ("XDG_STATE_HOME", ".local/state")};
    }

    /* A file or folder's name as an app's name: "kdenliverc" and ".kdenlive" are
     * kdenlive, "org.kde.dolphin" and "dolphinstaterc" are dolphin. "" when too short. */
    public string key (string name) {
        var k = Common.lower (name);
        var i = 0;
        while (i < k.length && k[i] == '.')
            i++;
        k = k.substring (i);
        var parts = k.split (".");
        var all = true;
        foreach (var p in parts)
            if (p == "")
                all = false;
        if (parts.length >= 3 && all)   // a reverse-DNS id: the app is its last part
            k = parts[parts.length - 1];
        k = sub ("[-_ ]", sub (NAME_END, sub (VERSION_END, k)));
        return k.char_count () >= 2 ? k : "";
    }

    public string package_key (string pkg) {
        return sub ("[-_]", sub (PACKAGE_END, Common.lower (pkg)));
    }

    /* "foo-bar-1.0-1" → "foo-bar" */
    string package_name (string folder) {
        var last = folder.last_index_of ("-");
        if (last < 0)
            return folder;
        var before = folder.substring (0, last).last_index_of ("-");
        return before < 0 ? folder.substring (0, last) : folder.substring (0, before);
    }

    /* The names of the packages installed now. */
    public GenericSet<string> installed () {
        var out_set = new GenericSet<string> (str_hash, str_equal);
        var names = listdir (LOCAL_DB);
        if (names != null)
            foreach (var n in names)
                if (is_dir (join_path (LOCAL_DB, n)))
                    out_set.add (package_name (n));
        return out_set;
    }

    /* A removed package and the day it was removed. */
    public class Gone : Object {
        public string package;
        public string day;

        public Gone (string package, string day) {
            this.package = package;
            this.day = day;
        }
    }

    /* {key: (package, the day it was removed)} for every package pacman's log says
     * was removed, and that isn't installed now. known: false when the log or the
     * installed packages can't be read, so it can't be told. */
    public HashTable<string, Gone> removed (out bool known = null) {
        var out_table = new HashTable<string, Gone> (str_hash, str_equal);
        var text = read_text (LOG);
        known = text != null && listdir (LOCAL_DB) != null;
        if (!known)   // what's installed can't be told: nothing is left over
            return out_table;
        var order = new GenericArray<string> ();   // in the order they went
        var last = new HashTable<string, string> (str_hash, str_equal);
        var line_re = re (LOG_LINE);
        foreach (var line in text.split ("\n")) {
            var subject = line + "\n";   // MatchInfo reads the text it was given: kept alive here
            MatchInfo m;
            if (!line_re.match (subject, 0, out m))
                continue;
            var stamp = m.fetch (1);
            var action = m.fetch (2);
            var pkg = m.fetch (3);
            if (action == "removed") {
                if (!last.contains (pkg))
                    order.add (pkg);
                last[pkg] = stamp;
            } else if (last.contains (pkg)) {
                last.remove (pkg);
                for (var i = 0; i < order.length; i++) {
                    if (order[i] == pkg) {
                        order.remove_index (i);
                        break;
                    }
                }
            }
        }
        var now = installed ();
        foreach (var pkg in order)
            if (!now.contains (pkg))
                out_table[package_key (pkg)] = new Gone (pkg, day (last[pkg]));
        return out_table;
    }

    /* pacman.log's time ("2026-12-06T10:47:16+0000") as a day: "6 Dec 2026". */
    public string day (string stamp) {
        var t = new DateTime.from_iso8601 (stamp, null);
        if (t == null)   // "2014-01-05 10:47", as pacman wrote it before: its day
            return Common.first_chars (stamp, 10);
        var local = t.to_local ();
        return "%d %s %04d".printf (local.get_day_of_month (), MONTHS[local.get_month () - 1], local.get_year ());
    }

    /* Where Flatpaks are installed: for everyone, for you, and the places its settings add
     * (another drive). */
    string[] flatpak_places () {
        string[] found = {FLATPAK, Common.folder_of ("FLATPAK_USER_DIR", join_path (xdg ("XDG_DATA_HOME", ".local/share"), "flatpak"))};
        var path_re = re ("^Path[ \\t]*=[ \\t]*(.*\\S)", RegexCompileFlags.MULTILINE);
        foreach (var n in listdir (FLATPAK_MORE) ?? new string[] {}) {
            var text = n.has_suffix (".conf") ? read_text (join_path (FLATPAK_MORE, n)) ?? "" : "";
            MatchInfo m;
            try {
                for (path_re.match (text, 0, out m); m.matches (); m.next ())
                    found += m.fetch (1);
            } catch (RegexError e) {
            }
        }
        return found;
    }

    /* The ids of the Flatpak apps installed now. all_seen: false when a place that's
     * there can't be read, or one its settings add isn't there (its drive isn't mounted), so
     * an app may be missing. */
    public GenericSet<string> flatpaks (out bool all_seen = null) {
        var out_set = new GenericSet<string> (str_hash, str_equal);
        all_seen = true;
        var all = flatpak_places ();
        for (var i = 0; i < all.length; i++) {
            var names = listdir (join_path (all[i], "app"));
            if (names == null) {
                Posix.Stat st;
                if (i >= 2 || Posix.lstat (join_path (all[i], "app"), out st) == 0
                    || (Posix.errno != Posix.ENOENT && Posix.errno != Posix.ENOTDIR))
                    all_seen = false;
                continue;
            }
            foreach (var n in names)
                out_set.add (n);
        }
        return out_set;
    }

    Regex? entry_re = null;

    /* The names an app's desktop entry goes by (its file, window class and icon).
     * An entry whose program is gone counts for nothing: a removed app may leave one
     * behind. When that can't be told, it counts. */
    public string[] desktop_names (string path) {
        var text = read_text (path) ?? "";
        if (text == "" && Posix.access (path, Posix.F_OK) != 0 && Posix.errno == Posix.ENOENT)
            return {};   // a link to an entry that's gone
        if (entry_re == null)
            entry_re = re ("^(Exec|TryExec|StartupWMClass|Icon)[ \\t]*=[ \\t]*(.*)$");
        var entry = new HashTable<string, string> (str_hash, str_equal);
        var its_own = true;   // the app's lines, not its actions' ([Desktop Action …] has an Exec and an Icon too)
        foreach (var line in text.split ("\n")) {
            if (line.has_prefix ("["))
                its_own = line.has_prefix ("[Desktop Entry]");
            MatchInfo m;
            if (entry_re.match (line, 0, out m) && its_own)
                entry[m.fetch (1)] = m.fetch (2);
        }
        var exec = (entry["TryExec"] ?? "") != "" ? entry["TryExec"] : entry["Exec"] ?? "";
        string? program = null;   // null: it can't be told
        try {
            var word_re = re ("^\\w+=");
            string[] words;
            GLib.Shell.parse_argv (exec, out words);
            foreach (var w in words) {
                if (w == "env" || word_re.match (w))   // env FOO=1 app %U → app
                    continue;
                program = w.has_prefix ("-") ? null : w;   // env's own options (-u NAME)
                break;
            }
        } catch (ShellError e) {
        }
        if (program != null && Environment.find_program_in_path (program) == null
            && !FileUtils.test (program, FileTest.EXISTS))
            return {};
        var stem = name_of (path);
        var dot = stem.last_index_of (".");
        if (dot > 0 && dot < stem.length - 1)
            stem = stem.substring (0, dot);
        return {key (stem), key (entry["StartupWMClass"] ?? ""), key (name_of (entry["Icon"] ?? ""))};
    }

    /* The desktop entries in a folder and its own folders (Wine keeps its apps' there). */
    string[] entries_in (string folder) {
        string[] found = {};
        foreach (var n in listdir (folder) ?? new string[] {}) {
            var p = join_path (folder, n);
            if (n.has_suffix (".desktop"))
                found += p;
            else if (is_dir (p) && !is_symlink (p))
                foreach (var e in entries_in (p))
                    found += e;
        }
        return found;
    }

    /* The names something installed still goes by: packages, commands (on your PATH, and
     * in ~/.local/bin, which Settings' PATH may not have), apps in the app drawer, Flatpaks. */
    public GenericSet<string> taken () {
        var out_set = new GenericSet<string> (str_hash, str_equal);
        var packages = installed ();   // kept: get_values () lends its strings
        foreach (var p in packages.get_values ())
            out_set.add (package_key (p));
        foreach (var d in ((Environment.get_variable ("PATH") ?? "") + ":" + join_path (home (), ".local/bin")).split (":")) {
            var names = d == "" ? null : listdir (d);
            if (names != null)
                foreach (var n in names)
                    out_set.add (key (n));
        }
        string[] bases = APPS ?? APPS_DEFAULT;
        bases += join_path (xdg ("XDG_DATA_HOME", ".local/share"), "applications");
        foreach (var f in flatpak_places ())
            bases += join_path (f, "exports/share/applications");
        foreach (var b in bases)
            foreach (var e in entries_in (b))
                foreach (var k in desktop_names (e))
                    out_set.add (k);
        var ids = flatpaks ();
        foreach (var i in ids.get_values ())
            out_set.add (key (i));
        out_set.remove ("");
        return out_set;
    }

    /* What it says when removed ()'s known is false. */
    public string cant_tell () {
        return "What removed apps left can't be told: pacman's log or its list of packages can't be read. "
               + @"Check $LOG and $LOCAL_DB, then try again.";
    }

    /* [(app, the day it was removed or "", path)], app by app, A to Z. known: as removed ()'s. */
    public Leftover[] leftovers (out bool known = null) {
        var gone = removed (out known);
        var used = taken ();
        var project = Common.resolve (Common.root ());
        var found = new GenericArray<Leftover> ();
        var h = home ();
        string[] bases = {};
        foreach (var b in places ())   // two of them can be one folder
            if (!(b in bases))
                bases += b;
        if (!(h in bases))
            bases += h;
        foreach (var b in bases) {
            var names = listdir (b);
            if (names == null)
                continue;
            foreach (var n in names) {
                if ((b == h && !n.has_prefix (".")) || n in KEEP)
                    continue;
                var e = join_path (b, n);
                if (is_symlink (e) && relative_to (Common.resolve (e), project))   // hyppuccin's own configs
                    continue;
                var k = key (n);
                if (gone.contains (k) && !used.contains (k))
                    found.add (new Leftover (gone[k].package, gone[k].day, e));
            }
        }
        var var_app = join_path (h, ".var/app");
        bool all_seen;
        var have = flatpaks (out all_seen);
        if (all_seen && is_dir (var_app))
            foreach (var n in listdir (var_app) ?? new string[] {})
                if (!have.contains (n))
                    found.add (new Leftover (n, "", join_path (var_app, n)));
        found.sort ((a, b) => {
            var c = strcmp (Common.lower (a.app), Common.lower (b.app));
            return c != 0 ? c : strcmp (a.path, b.path);
        });
        return found.data;
    }

    /* How much room path takes on the disk, everything in it counted, links not followed;
     * -1 when nothing in it could be read. */
    public int64 size (string path) {
        Posix.Stat st;
        if (!is_dir (path) || is_symlink (path))
            return Posix.lstat (path, out st) == 0 ? (int64) st.st_blocks * 512 : 0;
        int64 total = 0;
        var read = true;
        var stack = new GenericArray<string> ();
        stack.add (path);
        while (stack.length > 0) {
            var top = stack[stack.length - 1];
            stack.remove_index (stack.length - 1);
            var names = listdir (top);
            if (names == null) {
                read = false;
                continue;
            }
            foreach (var n in names) {
                var p = top + "/" + n;
                if (Posix.lstat (p, out st) == 0)
                    total += (int64) st.st_blocks * 512;
                if (is_dir (p) && !is_symlink (p))
                    stack.add (p);
            }
        }
        return total == 0 && !read ? -1 : total;
    }

    /* A size as About shows it; nothing at all is "Empty", and what can't be read "Unknown". */
    public string room (int64 n) {
        return n < 0 ? "Unknown" : n != 0 ? Sysinfo.human_bytes (n) : "Empty";
    }

    // ── the command ──────────────────────────────────────────

    /* {app: [(day, path)]} in the order found. */
    public AppLeftovers[] by_app (Leftover[] found) {
        var apps = new GenericArray<AppLeftovers> ();
        var index = new HashTable<string, AppLeftovers> (str_hash, str_equal);
        foreach (var f in found) {
            var a = index[f.app];
            if (a == null) {
                a = new AppLeftovers (f.app);
                index[f.app] = a;
                apps.add (a);
            }
            a.items.add (f);
        }
        return apps.data;
    }

    /* leftovers (), or the end when pacman can't tell and there's nothing of a Flatpak's, whose
     * list isn't pacman's. */
    Leftover[] told (out bool known) {
        var found = leftovers (out known);
        if (!known && found.length == 0)
            Term.die (cant_tell ());
        if (!known)
            Term.warn (cant_tell ());
        return found;
    }

    /* Two sizes together; -1, unknown, only when both are. */
    public int64 plus (int64 a, int64 b) {
        return a < 0 && b < 0 ? -1 : int64.max (a, 0) + int64.max (b, 0);
    }

    int show () {
        bool known;
        var found = told (out known);
        if (!Term.TTY) {   // for another program: one thing to a line
            foreach (var f in found)
                stdout.puts (@"$(f.app) $(f.path)\n");
            return 0;
        }
        if (found.length == 0) {
            Term.last ("Removed apps left nothing behind", "", false);
            return 0;
        }
        var apps = by_app (found);
        var sizes = new HashTable<string, int64?> (str_hash, str_equal);
        int64 total = -1;
        foreach (var f in found) {
            if (!sizes.contains (f.path)) {
                int64 n = size (f.path);
                sizes[f.path] = n;
                total = plus (total, n);
            }
        }
        Term.title ("Home cleanup", @"$(apps.length) app$(apps.length != 1 ? "s" : "") · $(room (total))");
        foreach (var a in apps) {
            stdout.puts ("\n");
            Term.caption (a.app);
            foreach (var f in a.items)
                Term.info (@"$(Term.home (f.path))  $(Term.MUTED)$(room (sizes[f.path]))$(Term.R)");
        }
        stdout.puts ("\n");
        Term.note ("cleanup --trash moves it all to the Trash. --trash APP moves one app's.");
        return 0;
    }

    /* Move what these apps left (any case: the list shows them in capitals), or all of it. */
    int move (string[] names) {
        bool known;
        var found = told (out known);
        var apps = new GenericSet<string> (str_hash, str_equal);
        foreach (var a in by_app (found))
            apps.add (Common.lower (a.app));
        string[] unknown = {};
        foreach (var n in names)
            if (!apps.contains (Common.lower (n)))
                unknown += n;
        if (unknown.length > 0 && !known)   // nobody knows what these left
            Term.die (@"Nothing is moved: $(Term.listed (unknown)) can't be looked up until that's fixed.");
        if (unknown.length > 0)
            Term.die (@"$(Term.listed (unknown)) left nothing behind. cleanup lists what's there.", 2);
        var wanted = new GenericSet<string> (str_hash, str_equal);
        foreach (var n in names)
            wanted.add (Common.lower (n));
        Leftover[] chosen = {};
        foreach (var f in found)
            if (names.length == 0 || wanted.contains (Common.lower (f.app)))
                chosen += f;
        if (chosen.length == 0) {
            Term.last ("Removed apps left nothing behind", "", false);
            return 0;
        }
        int64 freed = -1;
        var moved = new GenericSet<string> (str_hash, str_equal);
        var failed = 0;
        foreach (var f in chosen) {
            var taken = size (f.path);
            try {
                Trash.move (f.path);
            } catch (GLib.Error e) {
                Term.error (@"Couldn't move $(Term.home (f.path)) to the Trash ($(e.message)). "
                            + "Fix that, then run cleanup --trash again.");
                failed++;
                continue;
            }
            freed = plus (freed, taken);
            moved.add (f.app);
        }
        if (failed > 0) {   // the result in red, as doctor ends: not all of it went
            if (moved.length > 0)
                Term.did (@"Moved $(chosen.length - failed) of $(chosen.length) to the Trash  "
                          + @"$(Term.MUTED)$(room (freed))$(Term.R)");
            Term.die (@"$failed couldn't be moved. Each one is listed above, with what to do.");
        }
        if (moved.length > 0) {
            var list = new GenericArray<string> ();
            foreach (var a in moved.get_values ())
                list.add (a);
            list.sort (strcmp);
            Term.last (@"Moved what $(Term.listed (list.data)) left to the Trash", room (freed), false);
            Term.note ("Empty the Trash to free the space");
        }
        return 0;
    }

    /* The command: its arguments, without the program's name. */
    public int main_args (string[] args) {
        Term.init ();
        if (args.length > 0 && (args[0] == "-h" || args[0] == "--help")) {
            stdout.puts (HELP + "\n");
            return 0;
        }
        if (args.length > 0 && args[0] == "--trash") {
            foreach (var a in args[1:args.length])
                if (a.has_prefix ("-"))
                    Term.die (@"Unknown option $a. See cleanup --help.", 2);
            return move (args[1:args.length]);
        }
        if (args.length > 0)
            Term.die (@"Unknown option $(args[0]). See cleanup --help.", 2);
        return show ();
    }

#if CLEANUP_MAIN
    int main (string[] argv) {
        return main_args (argv[1:argv.length]);
    }
#endif
}
