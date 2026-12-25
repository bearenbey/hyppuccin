/* The colour profiles a screen can have (Settings → Displays): three colour spaces
 * Hyprland knows by name, the screen's own colours as its EDID gives them, and the
 * ICC files on this computer that Hyprland can use.
 *
 * A profile is kept as one word or one path: "" is sRGB, "dp3" and the others are
 * Hyprland's own names (its cm field), and "/…" is an ICC file (its icc field).
 *
 * "edid" converts colours with a formula, so greys stay as they are. Hyprland 0.57 puts
 * an ICC file through a table spaced in linear light, which shows the darkest greys
 * darker than the file asks; its main branch has that fixed. A screen whose EDID gives
 * no colours is sRGB, and Hyprland says so.
 *
 * Hyprland says "ok" to any file, and covers the screen with an error when it can't
 * use it. So problem () reads a file first, and refuses what Hyprland would
 * (src/helpers/cm/ICC.cpp in its source). */
namespace Profiles {
    public const string[] SPACES = {"", "dp3", "adobe", "edid"};
    const string[] SPACE_NAMES = {"sRGB", "Display P3", "Adobe RGB", "From the screen"};

    const int HEAD = 128;    // an ICC file's header; the list of its tags follows
    const int DEEP = 3;      // folders in folders: packages keep theirs in one of their own

    public class Profile : Object {
        public string id;    // as it's kept: see above
        public string name;

        public Profile (string id, string name) {
            this.id = id;
            this.name = name;
        }
    }

    public bool is_file (string id) {
        return id.has_prefix ("/");
    }

    /* Your own profiles' folder, where other apps look for them too. */
    public string FOLDER () {
        return Path.build_filename (Common.folder_of ("XDG_DATA_HOME", ".local/share"), "icc");
    }

    /* Every folder profiles are kept in: yours, then the system's. */
    string[] folders () {
        string[] all = {FOLDER (), Path.build_filename (Environment.get_home_dir (), ".color/icc")};
        var dirs = Environment.get_variable ("XDG_DATA_DIRS") ?? "";
        foreach (var data in (dirs != "" ? dirs : "/usr/local/share:/usr/share").split (":")) {
            var f = Path.build_filename (data, "color/icc");
            if (data != "" && !(f in all))
                all += f;
        }
        return all;
    }

    // ── reading an ICC file ──

    uint32 number (uint8[] d, int64 at, int bytes = 4) {
        if (at < 0 || at + bytes > d.length)
            return 0;
        uint32 n = 0;
        for (var i = 0; i < bytes; i++)
            n = n << 8 | d[(int) at + i];
        return n;
    }

    /* Whether four letters are at a place. */
    bool says (uint8[] d, int64 at, string letters) {
        if (at < 0 || at + 4 > d.length)
            return false;
        for (var i = 0; i < 4; i++)
            if (d[(int) at + i] != (uint8) letters[i])
                return false;
        return true;
    }

    /* Where a tag's data starts and how long it is; false when the file hasn't got it whole. */
    bool tag (uint8[] d, string letters, out int64 at, out int64 length) {
        at = length = 0;
        var n = number (d, HEAD);
        for (int64 i = 0; i < n; i++) {
            var entry = HEAD + 4 + 12 * i;
            if (entry + 12 > d.length)
                return false;
            if (says (d, entry, letters)) {
                at = number (d, entry + 4);
                length = number (d, entry + 8);
                return length >= 8 && at + length <= d.length;
            }
        }
        return false;
    }

    bool has (uint8[] d, string[] tags) {
        int64 at, length;
        foreach (var t in tags)
            if (!tag (d, t, out at, out length))
                return false;
        return true;
    }

    /* Whether the header is a screen's profile, in RGB. */
    bool for_screens (uint8[] head) {
        return says (head, 12, "mntr") && says (head, 16, "RGB ");
    }

    /* Whether Hyprland can load its calibration curves (vcgt), or it has none: a table of
     * three channels in 16 bits, its brightest red near the top. */
    bool curves_fit (uint8[] d) {
        int64 at, length;
        if (!tag (d, "vcgt", out at, out length))
            return true;
        var entries = number (d, at + 14, 2);
        return length >= 20 && number (d, at + 8) == 0 && number (d, at + 12, 2) == 3 && number (d, at + 16, 2) == 2
               && entries > 0 && length >= 18 + 6 * (int64) entries
               && number (d, at + 18 + 2 * ((int64) entries - 1), 2) >= 30000;
    }

    /* Whether a profile is a file with calibration curves, which go to the graphics card.
     * One that can't be read might have been. */
    public bool has_curves (string id) {
        if (!is_file (id))
            return false;
        var d = data_of (id);
        return d == null || has (d, {"vcgt"});
    }

    /* Why Hyprland can't use a file's data as a screen's profile, and what to do; null
     * when it can. */
    public string? problem (uint8[] d) {
        if (d.length < HEAD + 4 || !says (d, 36, "acsp"))
            return "That isn't a colour profile. Choose an ICC file: its name ends in .icc or .icm.";
        if (!for_screens (d))
            return "That profile isn't for a screen. Choose one made for this display.";
        if (number (d, 0) > d.length)
            return "Part of that profile is missing. Download it again.";
        var tables = (has (d, {"A2B0"}) || has (d, {"A2B1"})) && (has (d, {"B2A0"}) || has (d, {"B2A1"}));
        if (!tables && !has (d, {"rXYZ", "gXYZ", "bXYZ", "rTRC", "gTRC", "bTRC"}))
            return "That profile doesn't say how the screen shows its colours. Choose another one.";
        if (!curves_fit (d))
            return "Hyprland can't read that profile's calibration curves. Choose another one.";
        return null;
    }

    /* The name a profile gives itself, or null. */
    string? own_name (uint8[] d) {
        int64 at, length;
        if (!tag (d, "desc", out at, out length))
            return null;
        string? text = null;
        if (says (d, at, "desc")) {           // ICC 2: its length, then ASCII
            var n = number (d, at + 8);
            if (n > 0 && 12 + (int64) n <= length)
                text = text_of (d[(int) at + 12 : (int) (at + 12 + n)]);
        } else if (says (d, at, "mluc")) {    // ICC 4: one per language, in UTF-16; English, or the first
            var records = number (d, at + 8);
            for (int64 i = 0; i < records && 16 + 12 * (i + 1) <= length; i++) {
                var r = at + 16 + 12 * i;
                int64 n = number (d, r + 4), from = number (d, r + 8);
                if (from + n > length || (text != null && number (d, r, 2) != 0x656E))   // "en"
                    continue;
                try {
                    text = text_of (convert ((string) d[(int) (at + from) : (int) (at + from + n)], (ssize_t) n,
                                             "UTF-8", "UTF-16BE").data);
                } catch (ConvertError e) {
                    continue;
                }
                if (number (d, r, 2) == 0x656E)
                    break;
            }
        }
        return text != "" ? text : null;
    }

    /* Bytes as one line of text, up to their first NUL. */
    string text_of (uint8[] bytes) {
        var s = new StringBuilder ();
        foreach (var b in bytes) {
            if (b == 0)
                break;
            s.append_c (b < 32 || b == 127 ? ' ' : (char) b);
        }
        return s.str.make_valid ().strip ();
    }

    /* A file's data when it's a screen's profile. Its header is read first: a printer's
     * can be megabytes. */
    uint8[]? data_of (string path) {
        var f = FileStream.open (path, "rb");
        var head = new uint8[HEAD];
        if (f == null || f.read (head) < HEAD || !for_screens (head))
            return null;
        uint8[] d;
        try {
            FileUtils.get_data (path, out d);
        } catch (FileError e) {
            return null;
        }
        return d;
    }

    // ── the ones there are ──

    /* A path that fits on a line of the saved settings, and in JSON. */
    bool plain (string path) {
        if (!path.validate ())
            return false;
        for (var i = 0; i < path.length; i++)
            if (path[i] > 0 && path[i] < 32 || path[i] == 127)
                return false;
        return true;
    }

    void look_in (string folder, int deep, GenericArray<Profile> found) {
        Dir dir;
        try {
            dir = Dir.open (folder);
        } catch (FileError e) {   // most of them aren't there
            return;
        }
        string? file;
        while ((file = dir.read_name ()) != null) {
            var path = Path.build_filename (folder, file);
            if (FileUtils.test (path, FileTest.IS_DIR)) {
                if (deep > 1)
                    look_in (path, deep - 1, found);
                continue;
            }
            var end = Common.lower (file);   // a name may stop in the middle of a letter
            if (!(end.has_suffix (".icc") || end.has_suffix (".icm")) || !plain (path))
                continue;
            var d = data_of (path);
            if (d != null && problem (d) == null)
                found.add (new Profile (path, own_name (d) ?? file.substring (0, file.length - 4)));
        }
    }

    /* Every profile a screen can have: Hyprland's own, then the files by name. Two of the
     * same name say which file each is. */
    public GenericArray<Profile> list () {
        var files = new GenericArray<Profile> ();
        foreach (var folder in folders ())
            look_in (folder, DEEP, files);
        files.sort ((a, b) => {
            var by_name = a.name.casefold ().collate (b.name.casefold ());
            return by_name != 0 ? by_name : strcmp (a.id, b.id);
        });
        var times = new HashTable<string, int> (str_hash, str_equal);
        foreach (var n in SPACE_NAMES)
            times[n] = 1;
        foreach (var p in files.data)
            times[p.name] = times[p.name] + 1;
        var all = new GenericArray<Profile> ();
        for (var i = 0; i < SPACES.length; i++)
            all.add (new Profile (SPACES[i], SPACE_NAMES[i]));
        foreach (var p in files.data) {
            if (times[p.name] > 1)
                p.name = "%s (%s)".printf (p.name, Path.get_basename (p.id));
            all.add (p);
        }
        return all;
    }

    /* A profile's name, for a line of text. */
    public string name_of (string id) {
        for (var i = 0; i < SPACES.length; i++)
            if (SPACES[i] == id)
                return SPACE_NAMES[i];
        if (!is_file (id))
            return id;   // another of Hyprland's, set by hand
        var d = data_of (id);
        var file = Path.get_basename (id);
        return (d != null ? own_name (d) : null) ?? file;
    }

    /* Copy a file into your folder, so it stays when the one you chose goes (Downloads
     * gets cleaned), and return where it is. One that's in a profile folder already is
     * used where it is. What's wrong with a file is thrown, as a sentence. */
    public string add (string from) throws Error {
        uint8[] d;
        try {
            FileUtils.get_data (from, out d);
        } catch (FileError e) {
            throw new IOError.FAILED ("Couldn't read %s. Choose it again.", Path.get_basename (from).make_valid ());
        }
        var wrong = problem (d);
        if (wrong != null)
            throw new IOError.FAILED ("%s", wrong);
        foreach (var folder in folders ())
            if (from.has_prefix (folder + "/") && plain (from))
                return from;
        var file = Path.get_basename (from).make_valid ();
        var name = new StringBuilder ();
        for (var i = 0; i < file.length; i++)
            name.append_c (file[i] > 0 && file[i] < 32 || file[i] == 127 ? ' ' : file[i]);
        file = name.str;
        var end = Common.lower (file).has_suffix (".icm") ? ".icm" : ".icc";
        var stem = Common.lower (file).has_suffix (end) ? file.substring (0, file.length - 4) : file;
        for (var n = 1;; n++) {
            var to = Path.build_filename (FOLDER (), n == 1 ? stem + end : @"$stem $n$end");
            uint8[] there;
            if (!FileUtils.test (to, FileTest.EXISTS)) {
                if (DirUtils.create_with_parents (FOLDER (), 0755) != 0)
                    throw new IOError.FAILED ("Couldn't make the folder %s.", Common.home_path (FOLDER ()));
                FileUtils.set_data (to, d);
                return to;
            }
            try {
                FileUtils.get_data (to, out there);
            } catch (FileError e) {
                continue;
            }
            if (there.length == d.length && Memory.cmp (there, d, d.length) == 0)   // the same one, added before
                return to;
        }
    }
}
