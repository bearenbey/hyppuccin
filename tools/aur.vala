/* tools/aur.vala — bin/aur installs packages from the AUR, and lists the ones installed
 * (the help below says how to run it). pacman removes them, and the bar's updates item
 * (desktop/updates.vala) counts those with a newer version, which
 * hypr/scripts/sysupdate.sh hands to this.
 *
 * A package's folder on the AUR is a git repository with a PKGBUILD, a script that
 * downloads, builds and packs the program. In order:
 *   Looking      each folder is fetched into ~/.cache/rice/aur, and what its .SRCINFO
 *                needs is found: installed, in Arch's repositories, or in the AUR too
 *   Reading      every file is shown, or what changed since you last said yes (the
 *                folder's git ref refs/read), and nothing goes on without a yes
 *   Installing   makepkg builds, as you; only pacman runs with sudo, in full, and asks
 *                its own questions. Then what was downloaded and built is deleted, and
 *                the git folder stays, for the next Reading
 * Nothing from the AUR runs before the yes: .SRCINFO is read as text. */
namespace Aur {
    const string HELP = """aur installs packages from the AUR, and lists the ones you have.

  aur           what's installed from the AUR: its version, and the newer one if there is
  aur NAME …    build and install these. One that's installed already is built again,
                at the AUR's newest version
  aur --help    this text

Anyone can put a package in the AUR. So aur shows you the files a package is built from,
or what changed in them since you last said yes, and builds nothing until you do. What a
package needs from Arch's repositories, pacman installs with it. What it needs from the
AUR, you read too. Once it's in, what was downloaded and built is deleted.

In a pipe, the list is one line for each package: its name, its version, and the newer
one if there is. A -git package counts as newer only when its version on the AUR is.

Look for packages at https://aur.archlinux.org. sudo pacman -Rs NAME removes one. The bar
says when one has a newer version, and Update now installs it.""";

    // ── .SRCINFO ──

    /* What a folder's .SRCINFO says: "key = value" lines, the folder's own (pkgbase), then
     * each package's (pkgname), whose lines take the place of the folder's. */
    public class Srcinfo : Object {
        public string[] names = {};
        HashTable<string, GenericArray<string>> said = new HashTable<string, GenericArray<string>> (str_hash, str_equal);

        public Srcinfo (string text) {
            var part = "";
            string[] made = {};
            foreach (var line in text.split ("\n")) {
                var at = line.index_of_char ('=');
                if (at < 0 || line.strip ().has_prefix ("#"))
                    continue;
                var key = line.substring (0, at).strip (), value = line.substring (at + 1).strip ();
                if (key == "pkgname") {
                    part = value;
                    if (Aurweb.is_name (value))   // it's asked about, by that name
                        made += value;
                    continue;
                }
                var k = part + "\n" + key;
                if (!said.contains (k))
                    said[k] = new GenericArray<string> ();
                if (value != "")
                    said[k].add (value);
            }
            names = made;
        }

        /* Every value of key, for this computer's kind too (depends_x86_64). name: a
         * package's, else (null) the folder's own. */
        public string[] all (string key, string? name = null) {
            string[] found = {};
            foreach (var k in new string[] {key, key + "_" + Posix.utsname ().machine}) {
                var values = name != null ? said[name + "\n" + k] : null;
                if (values == null)
                    values = said["\n" + k];
                if (values != null)
                    foreach (var v in values.data)
                        found += v;
            }
            return found;
        }

        public string version () {
            var epoch = all ("epoch"), ver = all ("pkgver"), rel = all ("pkgrel");
            return (epoch.length > 0 ? epoch[0] + ":" : "") + (ver.length > 0 ? ver[0] : "")
                   + "-" + (rel.length > 0 ? rel[0] : "");
        }
    }

    /* A need, "name>=2", in its parts: the name, then "" and "" when any version will do. */
    public bool parts (string need, out string name, out string op, out string version) {
        MatchInfo m;
        name = op = version = "";
        try {
            if (!new Regex ("^([A-Za-z0-9@_+][A-Za-z0-9@._+-]*)(?:(<=|>=|=|<|>)([A-Za-z0-9:._+~-]+))?$",
                            RegexCompileFlags.DOLLAR_ENDONLY).match (need, 0, out m))
                return false;
        } catch (RegexError e) {
            GLib.error ("aur: %s", e.message);   // a typo above
        }
        name = m.fetch (1);
        op = m.fetch (2) ?? "";
        version = m.fetch (3) ?? "";
        return true;
    }

    /* Whether a package (its name, version and provides) is what `need` asks for. */
    public bool meets (string need, string name, string version, string[] provides) {
        string n, op, v;
        if (!parts (need, out n, out op, out v))
            return false;
        if (n == name && right (version, op, v))
            return true;
        foreach (var p in provides) {
            string pn, pop, pv;
            if (parts (p, out pn, out pop, out pv) && pn == n && (op == "" || (pop == "=" && right (pv, op, v))))
                return true;
        }
        return false;
    }

    bool right (string have, string op, string want) {
        if (op == "")
            return true;
        // a need without a release ("=2.0") is met by any release of it (2.0-3)
        var h = !("-" in want) && "-" in have ? have.substring (0, have.last_index_of_char ('-')) : have;
        var c = Aurweb.compare (h, want) ?? 0;
        return c == 0 ? op != "<" && op != ">" : c < 0 ? op.has_prefix ("<") : op.has_prefix (">");
    }

    // ── What's shown before the yes ──

    /* Letters and marks that draw nothing, though Unicode doesn't call them controls. */
    bool unseen (unichar c) {
        return c == 0x034F || c == 0x115F || c == 0x1160 || c == 0x17B4 || c == 0x17B5 || c == 0x2065 || c == 0x2800 || c == 0x3164
               || c == 0xFFA0 || (c >= 0x180B && c <= 0x180F) || (c >= 0xFE00 && c <= 0xFE0F) || (c >= 0xFFF0 && c <= 0xFFF8)
               || (c >= 0xE0000 && c <= 0xE0FFF);
    }

    /* Text as it is: whatever a terminal would act on or hide (escape codes, text that runs
     * backwards, letters with no width) is written out as ‹U+202E›. */
    public string visible (string text) {
        var b = new StringBuilder ();
        int i = 0;
        unichar c;
        while (text.get_next_char (ref i, out c)) {
            var t = c.type ();
            if (c != '\t' && (t == UnicodeType.CONTROL || t == UnicodeType.FORMAT || t == UnicodeType.LINE_SEPARATOR
                              || t == UnicodeType.PARAGRAPH_SEPARATOR || unseen (c)))
                b.append ("‹U+%04X›".printf ((uint) c));
            else
                b.append_unichar (c);
        }
        return b.str;
    }

    /* git's diff as lines to read: each file's name, then its lines. A file that's all new
     * is shown as it is, a changed one with + and -. Only a picture, a font or an archive, by its
     * name and by how it begins, is named and not shown: bash runs what comes after a NUL
     * too, so any other file is shown.
     * dir: where the files are, as the diff leaves them. run: files that are always shown.
     * changed: which files aren't as you last saw them (null: you saw none). */
    public string[] readable (uint8[] diff, string dir, string[] run = {}, string[]? changed = null) {
        string[] shown = {}, held = {};
        var file = "";
        var fresh = false, in_file = false, binary = false, deleted = false;
        var start = 0;
        for (var i = 0; i <= diff.length; i++) {
            if (i < diff.length && diff[i] != '\n')
                continue;
            var nul = false;
            for (var j = start; j < i; j++)
                if (diff[j] == 0)
                    nul = true;
            var line = start < i ? Term.decode (diff, start, i) : "";
            start = i + 1;
            if (line.has_prefix ("diff --git ") || i == diff.length) {
                foreach (var l in finished (visible (file), held,
                                             binary && (deleted || (!(file in run) && is_picture (dir, file))),
                                             changed == null ? "" : file in changed ? "It changed since you said yes. "
                                             : "It's the same as when you said yes. "))
                    shown += l;
                held = {};
                file = line != "" ? file_in (line) : "";
                fresh = in_file = binary = deleted = false;
            } else if (line.has_prefix ("@@")) {
                in_file = true;
                if (!fresh)
                    held += Term.TEAL + visible (line) + Term.R;
            } else if (!in_file) {
                if (line.has_prefix ("new file"))
                    fresh = true;
                if (line.has_prefix ("new file mode 120000"))
                    held += Term.YELLOW + "a link to:" + Term.R;
                if (line.has_prefix ("new mode "))
                    held += Term.MUTED + (line.has_suffix ("755") ? "it can be run now" : "it can't be run any more") + Term.R;
                if (line.has_prefix ("deleted file")) {
                    deleted = true;
                    held += Term.MUTED + "deleted" + Term.R;
                }
            } else if (line != "") {
                binary = binary || nul;
                var text = visible (line);
                if (fresh)
                    held += line.has_prefix ("+") ? text.substring (1) : Term.MUTED + text + Term.R;
                else
                    held += line.has_prefix ("+") ? Term.GREEN + text + Term.R
                            : line.has_prefix ("-") ? Term.RED + text + Term.R : text;
            }
        }
        return shown;
    }

    /* The file's name in "diff --git a/NAME b/NAME": the same one twice, so it's half of it,
     * whatever is in it. git puts one with a tab or a quote in quotes, with \t for the tab. */
    string file_in (string line) {
        var both = line.substring ("diff --git ".length);
        var quote = both.has_prefix ("\"") ? 1 : 0;
        return both.substring (quote + 2, (both.length - 1) / 2 - 2 - 2 * quote);
    }

    /* Whether a file is a picture, a font or an archive, by its name and by how it begins: a
     * script can begin like one. Not when git couldn't write its name as it is: another file
     * may have that name. */
    bool is_picture (string dir, string file) {
        const string[] ENDINGS = {".png", ".jpg", ".jpeg", ".gif", ".ico", ".webp", ".gz", ".tgz", ".zip", ".jar", ".xz", ".txz", ".zst",
                                  ".bz2", ".ttf", ".otf", ".woff", ".woff2"};
        var ends = false;
        foreach (var e in ENDINGS)
            ends = ends || Common.lower (file).has_suffix (e);
        if (!ends || "\\" in file || "\uFFFD" in file)
            return false;
        var path = Path.build_filename (dir, file);
        Posix.Stat st;
        if (Posix.lstat (path, out st) != 0 || !Posix.S_ISREG (st.st_mode))
            return false;
        var f = FileStream.open (path, "r");
        if (f == null)
            return false;
        var head = new uint8[8];
        var n = f.read (head);
        // PNG, JPEG, GIF, icon, RIFF (WebP), gzip, zip, xz, zstd, bzip2, TrueType, OpenType, WOFF
        const string[] BEGINNINGS = {"89504e470d0a1a0a", "ffd8ff", "47494638", "00000100", "52494646", "1f8b", "504b0304", "fd377a585a00",
                                     "28b52ffd", "425a68", "00010000", "4f54544f", "774f46"};
        var hex = "";
        for (var i = 0; i < n; i++)
            hex += "%02x".printf (head[i]);
        foreach (var b in BEGINNINGS)
            if (hex.has_prefix (b))
                return true;
        return false;
    }

    string[] finished (string file, string[] lines, bool hide, string since) {
        if (file == "")
            return {};
        string[] all = {"", Term.B + Term.TEAL + file + Term.R};
        if (hide) {
            all += Term.YELLOW + since + "This isn't text, so it isn't shown. If a script above runs it, or something in it, or names it after install=, say no."
                   + Term.R;
            return all;
        }
        if (lines.length == 0)
            all += Term.MUTED + "empty" + Term.R;
        foreach (var l in lines)
            all += l;
        return all;
    }

    // ── A folder of the AUR ──

    /* What a need is met by: a package of a folder (from), or Arch (from is null). */
    class Met : Object {
        public Build? from;
        public string name;
    }

    public class Build : Object {
        public string base_name;
        public string dir;
        public string commit;
        public string read_at = "";       // the commit you last said yes to
        public Srcinfo info;
        public string[] names = {};       // the packages wanted of it
        internal HashTable<string, GenericArray<string>> needs_of   // what each needs ("": the folder's own, for all of them), and
            = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
        internal HashTable<string, Met> met = new HashTable<string, Met> (str_hash, str_equal);   // what each need that's missing is met by
        public GenericArray<Build> needs = new GenericArray<Build> ();   // built before it
        internal string[] all_needs = {};
        public GenericSet<string> looked = new GenericSet<string> (str_hash, str_equal);
        public int mark = 0;              // in_order (): 1 on the way down, 2 placed
        public bool skipped = false;
        public bool done = false;         // it's installed

        public string title () {
            return Term.listed (names);
        }

        /* What isn't installed of what `name` needs ("": the folder's own needs). */
        internal Met[] needed_by (string name) {
            Met[] out_ = {};
            if (needs_of.contains (name))
                foreach (var need in needs_of[name].data)
                    if (met.contains (need))
                        out_ += met[need];
            return out_;
        }

        /* What pacman installs first, for the packages still wanted. */
        public string[] from_arch () {
            string[] out_ = {};
            string[] of = {""};
            foreach (var name in names)
                of += name;
            foreach (var name in of)
                foreach (var m in needed_by (name))
                    if (m.from == null && !(m.name in out_))
                        out_ += m.name;
            return out_;
        }
    }

    GenericArray<Build> builds;

    string FOLDER () {
        return Path.build_filename (Common.CACHE_DIR (), "rice", "aur");
    }

    [NoReturn]
    void no_aur (Error e) {
        Term.log ({e.message});
        Term.die ("The AUR didn't answer. Check your internet connection, then try again.");
    }

    /* git in a folder: what it printed. ok: whether it went well. */
    string git (string dir, string[] args, out bool ok) {
        string[] cmd = {"git", "-C", dir};
        foreach (var a in args)
            cmd += a;
        string text = "", err = "";
        try {
            ok = Common.capture (cmd, out text, out err, 300) == 0;
        } catch (Error e) {
            ok = false;
            err = e.message;
        }
        if (!ok)
            Term.log ({"$ " + string.joinv (" ", cmd), err.strip ()});
        // only the last line end goes: a file's name can begin or end with a space
        return text.has_suffix ("\n") ? text.substring (0, text.length - 1) : text;
    }

    /* The folder's files as they are in its commit, byte for byte: what's shown is the commit's,
     * and what makepkg runs is what's on the disk. A .gitattributes in the folder could have
     * git change them on the way (another encoding turns a letter into a quote), so git is
     * told to leave them alone, which goes before the folder's own word. */
    bool put_there (Build b) {
        bool ok;
        var info = b.dir + "/.git/info";
        DirUtils.create_with_parents (info, 0755);
        try {
            FileUtils.set_contents (info + "/attributes", "* -working-tree-encoding -text -eol -ident -filter\n");
        } catch (FileError e) {
            Term.log ({e.message});
            return false;
        }
        git (b.dir, {"reset", "-q", "--hard", b.commit}, out ok);   // this takes away what's no longer in it…
        if (!ok)
            return false;
        FileUtils.unlink (b.dir + "/.git/index");                   // …and without its list, git writes every file again
        git (b.dir, {"reset", "-q", "--hard", b.commit}, out ok);
        return ok;
    }

    /* A folder as it is on the AUR now, fetched, with nothing in it run. */
    Build fetch (string base_name) {
        foreach (var b in builds.data)
            if (b.base_name == base_name)
                return b;
        Term.status (Term.IN + "Fetching " + base_name);
        var b = new Build () { base_name = base_name, dir = Path.build_filename (FOLDER (), base_name) };
        bool ok;
        if (FileUtils.test (b.dir + "/.git", FileTest.IS_DIR)) {
            git (b.dir, {"fetch", "-q", "--no-tags", "origin"}, out ok);
        } else {
            DirUtils.create_with_parents (FOLDER (), 0755);
            git (FOLDER (), {"clone", "-q", "--no-checkout", "--no-tags", "--origin", "origin", "--", Aurweb.SITE + "/" + base_name + ".git", base_name}, out ok);
        }
        if (!ok)
            Term.die ("%s couldn't be fetched from the AUR. Check your internet connection, then try again. ".printf (base_name)
                      + "If it stays, delete %s first.".printf (Term.home (b.dir)));
        b.commit = git (b.dir, {"rev-parse", "--verify", "-q", "refs/remotes/origin/HEAD^{commit}"}, out ok);
        if (ok)
            ok = put_there (b);
        var text = ok ? git (b.dir, {"show", b.commit + ":.SRCINFO"}, out ok) : "";
        if (!ok)
            Term.die ("%s can't be read: its folder on the AUR isn't complete. Delete %s, then try again."
                      .printf (base_name, Term.home (b.dir)));
        b.info = new Srcinfo (text);
        // this ref and no other: rev-parse would take a tag of that name, which came with the folder
        b.read_at = git (b.dir, {"show-ref", "--verify", "--hash", "refs/read"}, out ok);
        builds.add (b);
        return b;
    }

    /* Have `name` installed from b, and find what that needs. */
    void want (Build b, string name) {
        if (name in b.names)
            return;
        if (!(name in b.info.names))
            Term.die ("%s's folder on the AUR no longer makes %s. Tell its maintainer, at %s/pkgbase/%s."
                      .printf (b.base_name, name, Aurweb.SITE, b.base_name));
        string[] names = b.names;
        names += name;
        b.names = names;
        var own = new GenericArray<string> ();
        foreach (var key in new string[] {"depends", "makedepends", "checkdepends"})
            foreach (var n in b.info.all (key))
                own.add (n);
        b.needs_of[""] = own;
        var its = new GenericArray<string> ();
        foreach (var n in b.info.all ("depends", name))
            its.add (n);
        b.needs_of[name] = its;
        string[] needs = {};
        foreach (var n in own.data)
            needs += n;
        foreach (var n in its.data)
            needs += n;
        string[] cmd = {"pacman", "-T", "--"};
        foreach (var n in needs) {
            string pn, op, v;
            if (b.looked.contains (n))
                continue;
            b.looked.add (n);
            if (!parts (n, out pn, out op, out v))
                Term.die ("%s says it needs “%s”, which isn't a package's name. Tell its maintainer, at %s/pkgbase/%s."
                          .printf (b.base_name, visible (n), Aurweb.SITE, b.base_name));
            cmd += n;
        }
        string[] so_far = b.all_needs;
        foreach (var n in cmd[3:cmd.length])
            so_far += n;
        b.all_needs = so_far;
        if (cmd.length == 3)
            return;
        string missing, err;
        try {   // pacman -T prints what isn't installed, and exits 127 for it
            var code = Common.capture (cmd, out missing, out err, 30);
            if (code != 0 && code != 127)
                Term.die ("pacman couldn't say what's installed: %s. Fix that, then try again.".printf (
                              err.strip () != "" ? Common.no_stop (err.strip ()) : "it ended with status %d".printf (code)));
        } catch (Error e) {
            Term.die (e.message);
        }
        foreach (var n in Common.lines (missing))
            if (n.strip () != "")
                find (b, n.strip ());
    }

    /* Where b's need comes from: a package that's coming anyway, Arch, or the AUR. */
    void find (Build b, string need) {
        foreach (var other in builds.data)
            foreach (var name in other.info.names)
                if (meets (need, name, other.info.version (), other.info.all ("provides", name))) {
                    b.met[need] = new Met () { from = other, name = name };
                    want (other, name);
                    if (other != b)
                        b.needs.add (other);
                    return;
                }
        Term.status (Term.IN + "Looking for " + need);
        try {
            string o, e;
            if (Common.capture ({"pacman", "-Spdd", "--noconfirm", "--print-format", "%n", "--", need}, out o, out e, 30) == 0) {
                b.met[need] = new Met () { name = need };
                return;
            }
        } catch (Error e) {
            Term.die (e.message);
        }
        string name, op, version;
        parts (need, out name, out op, out version);
        var fit = new GenericArray<Aurweb.Package> ();
        try {
            var same_name = Aurweb.info ({name});
            foreach (var p in same_name.data)
                if (meets (need, p.name, p.version, p.provides))
                    fit.add (p);
            if (fit.length == 0) {
                var stand_ins = Aurweb.providers (name);
                foreach (var p in stand_ins.data)
                    if (meets (need, p.name, p.version, p.provides))
                        fit.add (p);
            }
        } catch (Error e) {
            no_aur (e);
        }
        if (fit.length == 0)
            Term.die ("%s needs %s, and neither Arch nor the AUR has it.".printf (b.base_name, need));
        if (fit.length > 1) {
            string[] names = {};
            foreach (var p in fit.data)
                names += p.name;
            Term.die ("%s needs %s, and %s each stand in for it. Install the one you want with aur, then try again."
                      .printf (b.base_name, need, Term.listed (names)));
        }
        about (fit[0]);
        var other = fetch (fit[0].base_name);
        b.needs.add (other);
        b.met[need] = new Met () { from = other, name = fit[0].name };
        want (other, fit[0].name);
    }

    void about (Aurweb.Package p) {
        Term.status ();
        if (p.out_of_date)
            Term.warn ("%s is marked out of date on the AUR".printf (p.name));
        if (p.maintainer == "")
            Term.warn ("Nobody looks after %s on the AUR".printf (p.name));
    }

    /* The package's name in a built file's: NAME-VERSION-RELEASE-ARCH.pkg.tar.zst */
    public string name_in (string path) {
        var name = Path.get_basename (path);
        for (var i = 0; i < 3; i++) {
            var at = name.last_index_of_char ('-');
            if (at < 0)
                return "";
            name = name.substring (0, at);
        }
        return name;
    }

#if AUR_MAIN
    /* git's answer into a file, byte for byte. git writes it to its stdout: its own --output says
     * all is well on a full disk, with half of it there. */
    bool git_into (string file, string dir, string[] args) {
        string[] cmd = {"sh", "-c", "f=$1; shift; exec git -C \"$@\" > \"$f\"", "sh", file, dir};
        foreach (var a in args)
            cmd += a;
        string text, err;
        try {
            if (Common.capture (cmd, out text, out err, 300) == 0)
                return true;
        } catch (Error e) {
            err = e.message;
        }
        Term.log ({"git into " + file, err.strip ()});
        return false;
    }

    // ── The steps ──

    [CCode (cname = "flock", cheader_filename = "sys/file.h")]
    extern int flock (int fd, int operation);
    [CCode (cname = "LOCK_EX", cheader_filename = "sys/file.h")]
    extern const int LOCK_EX;
    [CCode (cname = "LOCK_NB", cheader_filename = "sys/file.h")]
    extern const int LOCK_NB;

    string[] asked;

    /* Whether `from` is, or needs, `to`: the other way round would then be a circle. before:
     * the folders looked at, each once, as they can need each other. */
    bool leads (Build from, Build to, GenericSet<Build>? before = null) {
        var seen = before ?? new GenericSet<Build> (direct_hash, direct_equal);
        if (from == to)
            return true;
        if (!seen.add (from))
            return false;
        foreach (var n in from.needs.data)
            if (leads (n, to, seen))
                return true;
        return false;
    }

    /* b after everything it needs. */
    void in_order (Build b, GenericArray<Build> order) {
        if (b.mark == 2)
            return;
        if (b.mark == 1)
            Term.die ("%s needs itself to be built first, so aur can't build it.".printf (b.base_name));
        b.mark = 1;
        foreach (var n in b.needs.data)
            in_order (n, order);
        b.mark = 2;
        order.add (b);
    }

    /* Show lines: through less when they're more than the window holds, where it's installed. */
    void page (string[] lines) {
        var size = new ushort[4];
        var rows = Term.ioctl_winsize (1, Term.TIOCGWINSZ, size) == 0 && size[0] > 0 ? size[0] : 24;
        var width = Term.columns ();
        var tall = 2;
        foreach (var l in lines)
            tall += 1 + Term.strip_esc (l).char_count () / width;
        var text = string.joinv ("\n", lines) + "\n";
        if (tall > rows && Environment.find_program_in_path ("less") != null) {
            Subprocess? less = null;
            try {
                var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE);
                launcher.set_environ (less_environ ());
                less = launcher.spawnv ({"less", "-R", "-Ps Arrows and Space to read, q when you're done"});
            } catch (Error e) {   // it's printed instead
            }
            if (less != null) {
                try {
                    less.communicate_utf8 (text, null, null, null);
                } catch (Error e) {   // q before it had taken all of it
                }
                try {
                    less.wait ();
                } catch (Error e) {
                }
                if (less.get_if_exited () && less.get_exit_status () == 0)
                    return;   // else it broke down, and may have shown nothing
            }
        }
        stdout.puts (text);
        stdout.flush ();
    }

    /* less with none of your own settings, which could leave lines out, and no commands. */
    string[] less_environ () {
        var env = Environ.unset_variable (Environ.get (), "LESS");
        env = Environ.unset_variable (env, "LESSOPEN");
        return Environ.set_variable (env, "LESSSECURE", "1");
    }

    GenericArray<Build> look () {
        Term.step ("Looking");
        Term.status (Term.IN + "Asking the AUR");
        var found = new HashTable<string, Aurweb.Package> (str_hash, str_equal);
        try {
            var theirs = Aurweb.info (asked);
            foreach (var p in theirs.data)
                found[p.name] = p;
        } catch (Error e) {
            no_aur (e);
        }
        foreach (var name in asked) {
            if (found.contains (name))
                continue;
            string o, e;
            forget_log ();   // the line it ends with says it all
            var arch = false;
            try {
                arch = Common.capture ({"pacman", "-Si", "--", name}, out o, out e, 30) == 0;
            } catch (Error e) {
            }
            Term.die (arch ? "%s isn't in the AUR: pacman has it. Install it with sudo pacman -S %s.".printf (name, name)
                           : "The AUR has no %s. Look for its name at %s.".printf (name, Aurweb.SITE));
        }
        foreach (var name in asked) {   // all of them first: one may be what another needs
            about (found[name]);
            fetch (found[name].base_name);
        }
        foreach (var name in asked)
            want (fetch (found[name].base_name), name);
        Term.status ();
        // what's installed already, and asked for: its new version first, then what's built on it
        foreach (var b in builds.data)
            foreach (var need in b.all_needs)
                foreach (var other in builds.data)
                    foreach (var name in other.names)
                        if (meets (need, name, other.info.version (), other.info.all ("provides", name))
                            && !b.needs.find (other) && !leads (other, b))
                            b.needs.add (other);
        var order = new GenericArray<Build> ();
        foreach (var b in builds.data)
            in_order (b, order);
        foreach (var b in order.data) {
            Term.fact ("%s %s%s%s".printf (b.title (), Term.MUTED, visible (b.info.version ()), Term.R));
            var arch = b.from_arch ();
            if (arch.length > 0)
                Term.note ("From Arch: " + string.joinv (", ", arch));
        }
        return order;
    }

    /* Whether something `name` of b needs isn't coming any more; which: its name. */
    bool lost (Build b, string name, out string which) {
        which = "";
        foreach (var m in b.needed_by (name))
            if (m.from != null && (m.from.skipped || !(m.name in m.from.names))) {
                which = m.name;
                return true;
            }
        return false;
    }

    /* Take packages out of a folder's: all of them, and it's skipped. */
    void drop (Build b, string[] gone) {
        string[] kept = {};
        foreach (var name in b.names)
            if (!(name in gone))
                kept += name;
        if (kept.length == 0)
            b.skipped = true;   // its names stay, to say it by
        else
            b.names = kept;
    }

    /* Mark a package and all it needs as needed. */
    void mark_needed (Build b, string name, GenericSet<string> needed) {
        if (!needed.add (b.base_name + "/" + name))
            return;
        foreach (var part in new string[] {"", name})
            foreach (var m in b.needed_by (part))
                if (m.from != null)
                    mark_needed (m.from, m.name, needed);
    }

    string are (int n) {   // n packages
        return n == 1 ? "it's" : "they're";
    }

    /* After one is skipped, so is what needs it, and then what nothing needs any more: that
     * was only coming for the others. By package, not by folder: a folder can make several,
     * each with needs of its own. */
    void leave_out (GenericArray<Build> order) {
        var again = true;
        while (again) {   // what's left out here can be what another needs
            again = false;
            foreach (var b in order.data) {
                string which;
                if (b.skipped || b.done)
                    continue;
                if (lost (b, "", out which)) {
                    Term.note ("%s need%s %s, so %s left out too".printf (b.title (), b.names.length > 1 ? "" : "s", which, are (b.names.length)));
                    b.skipped = again = true;
                    continue;
                }
                foreach (var name in b.names)
                    if (lost (b, name, out which)) {
                        Term.note ("%s needs %s, so it's left out too".printf (name, which));
                        drop (b, {name});
                        again = true;
                        break;   // its names have changed: the next turn looks at the rest
                    }
            }
        }
        var needed = new GenericSet<string> (str_hash, str_equal);
        foreach (var b in order.data)
            if (!b.skipped)
                foreach (var name in b.names)
                    if (name in asked)
                        mark_needed (b, name, needed);
        for (var i = order.length - 1; i >= 0; i--) {
            var b = order[i];
            if (b.skipped || b.done)
                continue;
            string[] gone = {};
            foreach (var name in b.names)
                if (!needed.contains (b.base_name + "/" + name))
                    gone += name;
            if (gone.length > 0) {
                Term.note ("Nothing needs %s now, so %s left out too".printf (Term.listed (gone), are (gone.length)));
                drop (b, gone);
            }
        }
    }

    /* The file a name in the folder leads to, through any links, as git names it; "" when it's
     * not there, or outside the folder. "./x" and "a/../x" are x. */
    string leads_to (string dir, string name) {
        var real = Posix.realpath (Path.build_filename (dir, name));
        var home = Posix.realpath (dir);
        return real != null && home != null && real.has_prefix (home + "/") ? real.substring (home.length + 1) : "";
    }

    /* The folder's files in its commit: its pictures and archives, which readable () may hide,
     * and those that run, which it never does. */
    bool sort_files (Build b, out string[] pictures, out string[] run) {
        string[] pics = {}, runs = {"PKGBUILD", leads_to (b.dir, "PKGBUILD")};
        pictures = run = {};
        bool ok;
        var list = git (b.dir, {"-c", "core.quotePath=false", "ls-tree", "-r", "--full-tree", "--format=%(objectmode)/%(path)", b.commit}, out ok);
        if (!ok)
            return false;
        foreach (var line in Common.lines (list)) {
            var at = line.index_of_char ('/');
            var name = line.substring (at + 1);
            if (line.has_prefix ("120000"))
                runs += leads_to (b.dir, name);   // what a link leads to can run by the link's name
            else if (is_picture (b.dir, name))
                pics += name;
        }
        string[] installs = b.info.all ("install");   // pacman runs it, as root
        foreach (var name in b.info.names)
            foreach (var f in b.info.all ("install", name))
                installs += f;
        foreach (var f in installs) {
            runs += f;
            runs += leads_to (b.dir, f);
        }
        pictures = pics;
        run = runs;
        return true;
    }

    void read (GenericArray<Build> order) {
        Term.step ("Reading");
        Term.note ("Anyone can put a package in the AUR. Read what it does before you say yes.");
        foreach (var b in order.data) {
            if (b.skipped)
                continue;
            bool ok = true;
            if (b.read_at == b.commit) {
                Term.ok ("%s hasn't changed since you said yes to it".printf (b.base_name));
            } else {
                var nothing = git (b.dir, {"hash-object", "-t", "tree", "/dev/null"}, out ok);
                var from = b.read_at != "" ? b.read_at : nothing;
                string[] lines = {Term.B + b.base_name + Term.R + Term.MUTED
                                  + (b.read_at != "" ? "  what changed since you said yes" : "  every file it's built from") + Term.R};
                // the script first, what the AUR copies out of it last. --text and --no-…: a
                // .gitattributes in the folder can't hide a file from the diff
                var file = b.dir + "/.git/to-read";
                string[] pictures = {}, run = {};
                ok = ok && sort_files (b, out pictures, out run);
                string[]? changed = null;
                if (ok && b.read_at != "") {
                    changed = {};
                    foreach (var name in Common.lines (git (b.dir, {"-c", "core.quotePath=false", "diff", "--name-only", "--no-renames",
                                                                    from, b.commit, "--"}, out ok)))
                        changed += name;
                }
                string[] middle = {".", ":!PKGBUILD", ":!.SRCINFO"}, named = {};
                foreach (var p in pictures) {
                    middle += ":(exclude,literal)" + p;
                    named += ":(literal)" + p;
                }
                for (var i = 0; i < 4 && ok; i++) {
                    // a picture is named each time, changed or not: a script may only now begin to run it
                    if (i == 2 && named.length == 0)
                        continue;
                    string[] args = {"-c", "core.quotePath=false", "diff", "--text", "--no-textconv", "--no-ext-diff", "--no-renames",
                                     "--no-color", "--src-prefix=a/", "--dst-prefix=b/", i == 2 ? nothing : from, b.commit, "--"};
                    string[] what = {i == 0 ? "PKGBUILD" : ".SRCINFO"};
                    if (i == 1)
                        what = middle;
                    else if (i == 2)
                        what = named;
                    foreach (var w in what)
                        args += w;
                    ok = git_into (file, b.dir, args);
                    uint8[] diff = {};
                    try {
                        if (ok)
                            FileUtils.get_data (file, out diff);
                    } catch (FileError e) {
                        ok = false;
                    }
                    foreach (var l in readable (diff, b.dir, run, changed))
                        lines += l;
                }
                FileUtils.unlink (file);
                if (!ok)
                    Term.die ("%s's files couldn't be shown, so nothing was built. Delete %s, then try again."
                              .printf (b.base_name, Term.home (b.dir)));
                stdout.puts ("\n");
                page (lines);
                stdout.puts ("\n");
            }
            if (Term.yes_no ("Build and install %s?".printf (b.title ()), false)) {
                git (b.dir, {"update-ref", "refs/read", b.commit}, out ok);
            } else {
                b.skipped = true;
                Term.note ("%s %s left out".printf (b.title (), b.names.length > 1 ? "are" : "is"));
                leave_out (order);
            }
        }
    }

    /* pacman, as root and in full: it asks for the password, and its own questions. */
    bool pacman (string[] args) {
        string[] cmd = {"sudo", "pacman"};
        foreach (var a in args)
            cmd += a;
        Term.log ({"$ " + string.joinv (" ", cmd)});
        stdout.flush ();
        try {
            int status;
            Process.spawn_sync (null, cmd, null, SpawnFlags.SEARCH_PATH | SpawnFlags.CHILD_INHERITS_STDIN, null, null, null,
                                out status);
            return Process.if_exited (status) && Process.exit_status (status) == 0;
        } catch (SpawnError e) {
            Term.error (Common.not_run (e, "sudo"));
            return false;
        }
    }

    bool installed (string name) {
        return Common.cmd_out ({"pacman", "-Qq", "--", name}).strip () == name;
    }

    /* makepkg's words for a key you don't have, in your language, asked as makepkg asks. */
    string unknown_key () {
        const string WORDS = "unknown public key";
        string text, err;
        try {
            if (Common.capture ({"env", "TEXTDOMAIN=pacman-scripts", "TEXTDOMAINDIR=/usr/share/locale", "gettext", WORDS}, out text, out err) == 0
                && text.strip () != "")
                return text.strip ();
        } catch (Error e) {
        }
        return WORDS;
    }

    bool install (Build b) {
        var arch = b.from_arch ();
        if (arch.length > 0) {
            // one that's installed and too old may be one you chose: it stays that
            string[] args = {"-S", "--needed", "--asdeps", "--"}, older = {"-S", "--needed", "--"};
            foreach (var n in arch) {
                string pn, op, v;
                if (parts (n, out pn, out op, out v) && installed (pn))
                    older += n;
                else
                    args += n;
            }
            if ((older.length > 3 && !pacman (older)) || (args.length > 4 && !pacman (args))) {
                Term.error ("pacman didn't install what %s need%s. If it couldn't find a file, update the system, then try again."
                            .printf (b.title (), b.names.length > 1 ? "" : "s"));
                return false;
            }
        }
        string[] lines;
        if (Term.live ({"makepkg", "-f", "-C", "-c"}, out lines, b.dir) != 0) {
            Term.error ("%s didn't build. makepkg says why above.".printf (b.title ()));
            var words = "(" + unknown_key () + " ";
            foreach (var l in lines) {   // "(unknown public key 1A2B…)". A bad signature names its key too: no new key mends that
                var from = l.index_of (words);
                if (from < 0)
                    continue;
                var key = l.substring (from + words.length);
                var end = key.index_of_char (')');
                key = key.substring (0, end < 0 ? key.length : end);
                if (/^[0-9A-F]{16,40}$/.match (key))
                    Term.info ("If you trust its author's key: gpg --recv-keys " + key, true);
            }
            return false;
        }
        string list;
        try {   // asked after the build: a -git package's version is only known then
            list = run_in (b.dir, {"makepkg", "--packagelist"});
        } catch (Error e) {
            Term.log ({e.message});
            list = "";
        }
        string[] files = {}, new_needs = {};
        foreach (var path in Common.lines (list)) {
            var name = name_in (path);
            if (!(name in b.names) || !FileUtils.test (path, FileTest.IS_REGULAR))
                continue;
            files += path;
            if (!(name in asked) && !installed (name))
                new_needs += name;
        }
        if (files.length < b.names.length) {
            Term.error ("%s built, but not every package it should make is there. Tell its maintainer, at %s/pkgbase/%s."
                        .printf (b.title (), Aurweb.SITE, b.base_name));
            return false;
        }
        string[] args = {"-U", "--"};
        foreach (var f in files)
            args += f;
        if (!pacman (args)) {
            Term.error ("pacman didn't install %s. It says why above.".printf (b.title ()));
            return false;
        }
        if (new_needs.length > 0) {   // pacman -Rs takes these along with what needed them
            string[] mark = {"-D", "--asdeps", "-q", "--"};
            foreach (var n in new_needs)
                mark += n;
            pacman (mark);
        }
        Term.did ("Installed " + b.title ());
        bool ok;
        git (b.dir, {"clean", "-ffdxq"}, out ok);   // all but the AUR's own files and .git
        if (!ok)
            Term.warn ("What it was built from couldn't all be deleted: " + Term.home (b.dir));
        return true;
    }

    string run_in (string dir, string[] cmd) throws Error {
        var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
        launcher.set_cwd (dir);
        string text;
        launcher.spawnv (cmd).communicate_utf8 (null, null, out text, null);
        return text ?? "";
    }

    // ── Its logs: ~/.local/state/rice/aur-<date>.log, the last five that installed something ──

    const int LOGS_KEPT = 5;

    string LOGS () {
        return Path.build_filename (Common.STATE_DIR (), "rice");
    }

    /* A run that ends before anything is built leaves no log. */
    void forget_log () {
        FileUtils.unlink (Term.LOG);
        Term.LOG = null;
    }

    void old_logs () {
        string[] logs = {};
        try {
            var dir = Dir.open (LOGS ());
            string? name;
            while ((name = dir.read_name ()) != null)
                if (Regex.match_simple ("^aur-[0-9]{8}-[0-9]{6}\\.log$", name))
                    logs += name;
        } catch (FileError e) {
            return;
        }
        logs = Common.sorted (logs);   // their dates put them in order
        for (var i = 0; i < logs.length - LOGS_KEPT; i++)
            FileUtils.unlink (Path.build_filename (LOGS (), logs[i]));
    }

    /* What's installed from the AUR, and what's newer there. → the exit status. */
    int list () {
        GenericArray<Aurweb.Installed> have;
        try {
            have = Aurweb.installed ();
        } catch (Error e) {
            Term.die ("What's installed from the AUR can't be told (%s). Fix that, then try again.".printf (e.message));
        }
        var why = "";
        Term.status (Term.IN + "Asking the AUR");
        try {
            Aurweb.look_up (have);
        } catch (Aurweb.Vercmp e) {
            why = e.message;
        } catch (Error e) {
            why = "The AUR didn't answer, so newer versions aren't shown. Check your internet connection, then try again.";
        }
        Term.status ();
        if (!Term.TTY) {
            foreach (var one in have.data)
                print ("%s %s%s\n", one.name, one.version, one.newer != "" ? " " + one.newer : "");
            if (why != "")
                Term.warn (why, true);
            return why != "" ? 1 : 0;
        }
        Term.title ("AUR", "%d package%s".printf (have.length, have.length != 1 ? "s" : ""), Term.I_UPDATE);
        var wide = 0;
        foreach (var one in have.data)
            wide = int.max (wide, one.name.length);
        string[] newer = {};
        if (have.length > 0)
            stdout.puts ("\n");
        foreach (var one in have.data) {
            var after = "";
            if (one.newer != "")   // as sysupdate.sh shows it: the new one plain, the old one muted
                after = "  →  " + one.newer;
            if (one.held)
                after += Term.MUTED + "  held back in pacman.conf" + Term.R;
            else if (one.newer != "")
                newer += one.name;
            if (why == "" && !one.listed)
                after += Term.MUTED + "  not in the AUR" + Term.R;
            Term.info ("%s%s  %s%s%s%s".printf (one.name, string.nfill (wide - one.name.length, ' '),
                                                one.newer != "" ? Term.MUTED : "", one.version, Term.R, after));
        }
        stdout.puts ("\n");
        if (why != "")
            Term.warn (why);
        else if (newer.length > 0) {
            Term.fact (newer.length == 1 ? "1 has a newer version" : "%d have a newer version".printf (newer.length));
            Term.note ("Update now in the bar installs %s, or: aur %s"
                       .printf (newer.length == 1 ? "it" : "them", string.joinv (" ", newer)));
        } else {
            Term.ok (have.length > 0 ? "Nothing newer in the AUR" : "Nothing from the AUR is installed");
        }
        return why != "" ? 1 : 0;
    }

    int main (string[] args) {
        Intl.setlocale ();
        string[] names = {};
        foreach (var a in args[1:args.length]) {
            if (a == "-h" || a == "--help" || (a == "help" && args.length == 2)) {
                print ("%s\n", HELP);
                return 0;
            }
            if (a.has_prefix ("-"))
                Term.die ("Unknown option %s. See aur --help.".printf (a), 2);
            if (!Aurweb.is_name (a))
                Term.die ("“%s” isn't a package's name. See aur --help.".printf (visible (a.make_valid ())), 2);
            if (!(a in names))
                names += a;
        }
        Term.init ();
        if (names.length == 0)
            return list ();
        if (Posix.geteuid () == 0)
            Term.die ("Run aur as yourself, not as root. It asks for your password when pacman needs it.");
        if (!Posix.isatty (0) || !Posix.isatty (1))
            Term.die ("aur shows you what it builds and asks first, so it needs a terminal.");
        foreach (var p in new string[] {"git", "curl", "makepkg", "sudo"})
            if (Environment.find_program_in_path (p) == null)
                Term.die (Common.not_installed (p));
        asked = names;
        builds = new GenericArray<Build> ();
        Environment.set_variable ("GIT_TERMINAL_PROMPT", "0", true);
        Common.own_git ();
        var start = get_real_time () / 1e6;
        DirUtils.create_with_parents (FOLDER (), 0755);
        // held until aur ends: another one would change the files this one shows and builds
        var lock_fd = Posix.open (FOLDER () + "/.lock", Posix.O_WRONLY | Posix.O_CREAT | Posix.O_CLOEXEC, 0644);
        if (lock_fd < 0)
            Term.die ("%s. Fix that, then try again.".printf (Common.couldnt ("write", FOLDER () + "/.lock", Posix.errno)));
        if (flock (lock_fd, LOCK_EX | LOCK_NB) != 0 && Posix.errno == Posix.EWOULDBLOCK)
            Term.die ("Another aur is running. Wait for it to finish.");
        Term.LOG = Path.build_filename (LOGS (), "aur-%s.log".printf (new DateTime.now_local ().format ("%Y%m%d-%H%M%S")));
        DirUtils.create_with_parents (LOGS (), 0755);

        Term.title ("AUR", Term.listed (names), Term.I_UPDATE);
        Term.steps (3);
        var order = look ();
        read (order);
        string[] did = {};
        var wrong = false, any = false;
        foreach (var b in order.data)
            any = any || !b.skipped;
        if (!any) {
            forget_log ();
            Term.last ("Nothing was installed");
            return 1;
        }
        Term.step ("Installing");
        old_logs ();
        foreach (var b in order.data) {
            if (b.skipped)
                continue;
            if (install (b)) {
                b.done = true;
                foreach (var n in b.names)
                    did += n;
            } else {
                b.skipped = wrong = true;
                leave_out (order);
            }
        }
        if (wrong)
            Term.die (did.length > 0 ? "Only %s went in.".printf (Term.listed (did)) : "Nothing from the AUR was installed.");
        Term.last ("Installed " + (did.length < 4 ? Term.listed (did) : "%d packages".printf (did.length)), Term.took (start));
        foreach (var n in asked)
            if (!(n in did))
                return 1;   // a no is an answer, but what was asked for isn't all there
        return 0;
    }
#endif
}
