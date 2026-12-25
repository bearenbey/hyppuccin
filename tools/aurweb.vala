/* tools/aurweb.vala — what the AUR says about its packages (https://aur.archlinux.org/rpc):
 * `aur` (tools/aur.vala) finds what it installs with it, and the bar's updates item
 * (desktop/updates.vala) what's waiting. It only reads. curl asks, and pacman's vercmp
 * compares versions. */
namespace Aurweb {
    public const string SITE = "https://aur.archlinux.org";
    const int AT_ONCE = 100;   // names in one question

    /* A package, as the AUR lists it. */
    public class Package : Object {
        public string name;
        public string base_name;    // the folder it's built from: one can make several packages
        public string version;
        public string maintainer;   // "" when nobody looks after it
        public bool out_of_date;
        public string[] provides = {};
    }

    /* A name pacman takes, so one that's safe as an argument and as a folder's name. */
    public bool is_name (string text) {
        return Regex.match_simple ("^[A-Za-z0-9@_+][A-Za-z0-9@._+-]*$", text, RegexCompileFlags.DOLLAR_ENDONLY);
    }

    string text_in (Json.Object o, string key) {
        var n = o.get_member (key);
        return n != null && n.get_value_type () == typeof (string) ? n.get_string () : "";
    }

    /* A version as pacman's are: one word of ASCII. Anything else in it would reach the terminal. */
    string plain (string version) {
        var b = new StringBuilder ();
        for (var i = 0; i < version.length; i++)
            b.append_c (version[i] > ' ' && version[i] < 127 ? version[i] : '?');
        return b.str;
    }

    /* The packages in an answer. One whose names pacman wouldn't take is left out. */
    public GenericArray<Package> read (string text) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            throw new IOError.INVALID_DATA ("the AUR's answer wasn't one");
        var results = root.get_object ().get_member ("results");
        if (text_in (root.get_object (), "type") == "error" || results == null
            || results.get_node_type () != Json.NodeType.ARRAY)
            throw new IOError.INVALID_DATA ("the AUR's answer wasn't one");
        var found = new GenericArray<Package> ();
        foreach (var e in results.get_array ().get_elements ()) {
            if (e.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var o = e.get_object ();
            var p = new Package () { name = text_in (o, "Name"), base_name = text_in (o, "PackageBase"),
                                     version = plain (text_in (o, "Version")), maintainer = text_in (o, "Maintainer") };
            if (!is_name (p.name) || !is_name (p.base_name))
                continue;
            var flagged = o.get_member ("OutOfDate");
            p.out_of_date = flagged != null && !flagged.is_null ();
            var provides = o.get_member ("Provides");
            string[] names = {};
            if (provides != null && provides.get_node_type () == Json.NodeType.ARRAY)
                foreach (var n in provides.get_array ().get_elements ())
                    if (n.get_value_type () == typeof (string))
                        names += n.get_string ();
            p.provides = names;
            found.add (p);
        }
        return found;
    }

    string ask (string[] args) throws Error {
        string[] cmd = {"curl", "-sSf", "-m", "30"};
        foreach (var a in args)
            cmd += a;
        string text, err;
        if (Common.capture (cmd, out text, out err, 40) != 0)
            throw new IOError.FAILED ("%s", err.strip ());
        return text;
    }

    /* The packages with these names, those the AUR has. */
    public GenericArray<Package> info (string[] names) throws Error {
        var found = new GenericArray<Package> ();
        for (var i = 0; i < names.length; i += AT_ONCE) {
            string[] args = {};
            foreach (var n in names[i:int.min (i + AT_ONCE, names.length)]) {
                args += "--data-urlencode";
                args += "arg[]=" + n;
            }
            args += SITE + "/rpc/v5/info";
            var answer = read (ask (args));   // a local, here and below: the list must outlive the loop
            foreach (var p in answer.data)
                found.add (p);
        }
        return found;
    }

    /* The packages that stand in for `name` (a "provides" of theirs). */
    public GenericArray<Package> providers (string name) throws Error {
        string[] names = {};
        var found = read (ask ({SITE + "/rpc/v5/search/" + Uri.escape_string (name) + "?by=provides"}));
        foreach (var p in found.data)
            names += p.name;
        return info (names);   // a search leaves out what each provides
    }

    /* Below, at or above 0: version a is older than b, the same, or newer. Null: vercmp didn't say. */
    public int? compare (string a, string b) {
        if (a == b)
            return 0;
        var said = Common.cmd_out ({"vercmp", a, b}).strip ();
        return said != "" ? (int?) int.parse (said) : null;
    }

    /* An installed package that no repository has. */
    public class Installed : Object {
        public string name;
        public string version;
        public string newer = "";        // the AUR's version, when it's newer (look_up ())
        public bool listed = false;      // the AUR has it (look_up ())
        public bool held = false;        // pacman.conf's IgnorePkg holds it back
    }

    /* The installed packages no repository has, by name: what came from the AUR, and what
     * was built by hand. pacman that doesn't answer isn't "none": it throws. */
    public GenericArray<Installed> installed () throws Error {
        string[] held = {};
        string text, err;
        if (Common.capture ({"pacman-conf", "IgnorePkg"}, out text, out err, 20) != 0)
            throw new IOError.FAILED ("%s", err.strip () != "" ? err.strip () : "pacman-conf stopped halfway");
        foreach (var line in Common.lines (text))
            if (line.strip () != "")
                held += line.strip ();
        var found = new GenericArray<Installed> ();
        // exit status 1: there's none, or it failed. Only an error: line tells which, as it
        // warns on stderr too (in English, whatever yours is)
        int status;
        try {
            status = Common.capture ({"env", "LC_ALL=C", "pacman", "-Qm"}, out text, out err, 20);
        } catch (IOError.TIMED_OUT e) {
            throw new IOError.TIMED_OUT ("%s", Common.no_answer ("pacman", 20));
        }
        foreach (var line in Common.lines (err))
            if (line.has_prefix ("error:"))
                throw new IOError.FAILED ("%s", line.substring (6).strip ());
        if (status != 0 && status != 1)   // killed, or not there at all
            throw new IOError.FAILED ("%s", err.strip () != "" ? err.strip () : "pacman stopped halfway");
        foreach (var line in Common.lines (text)) {
            var p = line.strip ().split (" ");
            if (p.length != 2)
                continue;
            var one = new Installed () { name = p[0], version = p[1] };
            foreach (var h in held)
                if (PatternSpec.match_simple (h, p[0]))
                    one.held = true;
            found.add (one);
        }
        return found;
    }

    public errordomain Vercmp {   // the AUR did answer: it's this computer's vercmp that didn't
        SILENT
    }

    /* Ask the AUR about them: which it has, and which are newer there. */
    public void look_up (GenericArray<Installed> have) throws Error {
        string[] names = {};
        foreach (var one in have.data)
            names += one.name;
        var theirs = info (names);
        foreach (var p in theirs.data)
            foreach (var one in have.data)
                if (one.name == p.name) {
                    one.listed = true;
                    var c = compare (one.version, p.version);
                    if (c == null)
                        throw new Vercmp.SILENT ("vercmp didn't answer, so what's newer isn't known. Try again.");
                    one.newer = c < 0 ? p.version : "";
                }
    }

    /* What's installed from the AUR and has a newer version there, but what's held back:
     * "name old new" each. */
    public string[] waiting () throws Error {
        var have = new GenericArray<Installed> ();
        var every = installed ();
        foreach (var one in every.data)
            if (!one.held)
                have.add (one);
        look_up (have);
        string[] found = {};
        foreach (var one in have.data)
            if (one.newer != "")
                found += "%s %s %s".printf (one.name, one.version, one.newer);
        return found;
    }
}
