/* The bar's updates item (pacman repos + AUR). The help below says
 * how to run it.
 *
 * Repo updates come from `checkupdates` (pacman-contrib: syncs a private copy of the
 * database, so no root and no partial-upgrade risk); AUR updates from the AUR itself
 * (tools/aurweb.vala). The item hides itself when there's nothing to update. A click
 * opens the updates drawer; a middle click runs the update. */
namespace Updates {
    public const string DOC = """updates prints the bar's updates item: the packages waiting in the repositories and the AUR.

  updates           print it once, as the bar shows it: one JSON line. It reads the
                    cache, and one older than 30 minutes starts a check behind it
  updates check     check now, write the cache and refresh the bar. A check that
                    failed says why on stderr, and exits 1
  updates --help    this text

Repository updates come from checkupdates (pacman-contrib), which syncs a private copy
of the database: no root, and no partial upgrade. AUR updates come from the AUR itself,
which is asked for the versions of what pacman -Qm lists. The item hides itself when
there's nothing to update. A click opens the updates drawer, and a middle click runs the
update.""";

    public const int MAX_AGE = 30 * 60;
    public const int MAX_AGE_FAILED = 5 * 60;   // a check that got no answer (no network yet) is made again sooner

    public string CACHE () {
        return Path.build_filename (Common.CACHE_DIR (), "rice", "updates.json");
    }

    public string LOCK () {
        return Path.build_filename (Common.RUNTIME_DIR (), "rice-updates.lock");
    }

    public const string ICON = "\xf3\xb0\x9a\xb0";   // U+F06B0: md-update

    /* A package with a newer version (parse ()). */
    public class Pkg : Object {
        public string name;
        public string old;
        public new string @new;
        public string src;    // "repo" or "aur"
    }

    /* The last check's result (load ()). */
    public class Data : Object {
        public double time;   // when (epoch seconds)
        public GenericArray<Pkg> repo = new GenericArray<Pkg> ();
        public GenericArray<Pkg> aur = new GenericArray<Pkg> ();
        public string[] errors = {};
    }

    double now () {
        return get_real_time () / 1e6;
    }

    /* checkupdates' "name old -> new" lines. */
    public GenericArray<Pkg> parse (string text, string source) {
        var pkgs = new GenericArray<Pkg> ();
        foreach (var line in text.split ("\n")) {
            string[] p = {};
            foreach (var w in line.split_set (" \t\r\x0b\x0c"))
                if (w != "")
                    p += w;
            if (p.length >= 4 && p[2] == "->")
                pkgs.add (new Pkg () { name = p[0], old = p[1], @new = p[3], src = source });
        }
        return pkgs;
    }

    /* The exit status and stdout of a slow check; the status is null if it didn't finish
     * (120 s) or couldn't start. */
    int? run (string[] cmd, out string text) {
        text = "";
        try {
            string err;
            return Common.capture (cmd, out text, out err, 120);
        } catch (Error e) {
            return null;
        }
    }

    [CCode (cname = "flock", cheader_filename = "sys/file.h")]
    extern int c_flock (int fd, int operation);
    [CCode (cname = "LOCK_EX", cheader_filename = "sys/file.h")]
    extern const int LOCK_EX;
    [CCode (cname = "LOCK_NB", cheader_filename = "sys/file.h")]
    extern const int LOCK_NB;

    Json.Node pkgs_json (GenericArray<Pkg> pkgs) {
        var b = new Json.Builder ();
        b.begin_array ();
        foreach (var p in pkgs.data) {
            b.begin_object ();
            b.set_member_name ("name").add_string_value (p.name);
            b.set_member_name ("old").add_string_value (p.old);
            b.set_member_name ("new").add_string_value (p.@new);
            b.set_member_name ("src").add_string_value (p.src);
            b.end_object ();
        }
        b.end_array ();
        return b.get_root ();
    }

    /* Run the (slow, network) checks under a lock and write the cache. The problems
     * found (the cache's "errors"), or none when it went well. */
    public string[] check () {
        var fd = Posix.open (LOCK (), Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC | Posix.O_CLOEXEC, 0666);
        if (fd < 0)
            return {"Couldn't check for updates: %s. Fix that, then try again.".printf (Common.couldnt ("write", LOCK (), Posix.errno))};
        var r = 0;
        do {
            r = c_flock (fd, LOCK_EX | LOCK_NB);
        } while (r != 0 && Posix.errno == Posix.EINTR);
        if (r != 0) {
            Posix.close (fd);
            return {};                                // another check is running
        }
        var data = new Data () { time = now () };
        string[] errors = {};
        if (Environment.find_program_in_path ("checkupdates") != null) {
            string text;
            var code = run ({"checkupdates", "--nocolor"}, out text);
            // exit 2 = no updates; anything else is a real failure
            if (code == null || (code != 0 && code != 2))
                errors += "Couldn't check the official repos. Try again in a minute.";
            data.repo = parse (text, "repo");
        } else {
            errors += "Checking the official repos needs the pacman-contrib package.";
        }
        try {
            foreach (var line in Aurweb.waiting ()) {
                var p = line.split (" ");
                data.aur.add (new Pkg () { name = p[0], old = p[1], @new = p[2], src = "aur" });
            }
        } catch (Error e) {
            errors += "Couldn't check the AUR. Try again in a minute.";
        }
        data.errors = errors;
        var b = new Json.Builder ();
        b.begin_object ();
        b.set_member_name ("time").add_double_value (data.time);
        b.set_member_name ("repo").add_value (pkgs_json (data.repo));
        b.set_member_name ("aur").add_value (pkgs_json (data.aur));
        b.set_member_name ("errors").begin_array ();
        foreach (var e in data.errors)
            b.add_string_value (e);
        b.end_array ();
        b.end_object ();
        var kept = true;
        try {
            Common.write_atomic (CACHE (), Common.dumps (b.get_root ()));
        } catch (FileError e) {
            warning ("%s", e.message);
            kept = false;
        }
        Posix.close (fd);
        if (kept)   // else view () would find the old one, and start another check at once, for ever
            Common.bar_signal ();
        return data.errors;
    }

    GenericArray<Pkg>? pkgs_of (Json.Node node) {
        if (node.get_node_type () != Json.NodeType.ARRAY)
            return null;
        var pkgs = new GenericArray<Pkg> ();
        foreach (var e in node.get_array ().get_elements ()) {
            var o = e.get_node_type () == Json.NodeType.OBJECT ? e.get_object () : new Json.Object ();
            pkgs.add (new Pkg () { name = Common.text_of (o, "name"), old = Common.text_of (o, "old"),
                                   @new = Common.text_of (o, "new"), src = Common.text_of (o, "src") });
        }
        return pkgs;
    }

    /* The last check's result, or null. */
    public Data? load () {
        var text = Common.read (CACHE ());
        if (text == null)
            return null;
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text);
        } catch (Error e) {
            return null;
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var o = root.get_object ();
        var t = o.get_member ("time");
        var repo = o.get_member ("repo");
        var aur = o.get_member ("aur");
        if (t == null || repo == null || aur == null)
            return null;
        var data = new Data ();
        var type = t.get_value_type ();
        data.time = type == typeof (double) || type == typeof (int64) ? t.get_double () : 0;
        data.repo = pkgs_of (repo) ?? data.repo;
        data.aur = pkgs_of (aur) ?? data.aur;
        var said = o.get_member ("errors");
        string[] errors = {};
        if (said != null && said.get_node_type () == Json.NodeType.ARRAY)
            foreach (var e in said.get_array ().get_elements ())
                if (e.get_value_type () == typeof (string))
                    errors += e.get_string ();
        data.errors = errors;
        return data;
    }

    public string ago (double t) {
        var m = (int64) Math.floor ((now () - t) / 60);
        return m < 1 ? "just now" : m < 60 ? @"$m min ago" : @"$(m / 60) h ago";
    }

    /* {icon, text, class} for the bar (bard reads it every 10 min and when poked). A
     * cache older than MAX_AGE (MAX_AGE_FAILED without a whole answer) starts a check in the background, which pokes the bar
     * again when it's done. */
    public string[] view () {
        var data = load ();
        // from the future: the clock was ahead when it was written
        if (data == null || !(0 <= now () - data.time <= (data.errors.length > 0 ? MAX_AGE_FAILED : MAX_AGE)))
            Common.spawn ({Common.root () + "/bin/updates", "check"});
        if (data == null)
            return {"", "", "none"};                    // nothing known yet: stay hidden
        var n = data.repo.length + data.aur.length;
        if (n == 0 && data.errors.length == 0)
            return {"", "", "none"};                    // up to date: hide the item
        return {ICON, n > 0 ? n.to_string () : "?", n >= 25 ? "many" : n > 0 ? "some" : "error"};
    }

#if UPDATES_MAIN
    int main (string[] args) {
        if (Common.command (args, DOC, {"check"}) == "check") {
            var problems = check ();   // the drawer shows them from the cache
            foreach (var p in problems)
                printerr ("updates: %s%s\n", Common.lower (p.substring (0, 1)), p.substring (1));
            return problems.length > 0 ? 1 : 0;
        }
        Common.print_view (view ());
        return 0;
    }
#endif
}
