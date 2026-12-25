/* Safe edits of rice.toml (and atomic file writes), shared by `rice`, Settings and
 * `hyppuccin`.
 *
 *   settings (path)                       rice.toml read, every missing setting at its default
 *   with_defaults (table)                 the same for a table already read (DEFAULTS)
 *   set_key (path, section, key, value)   change one value, keeping comments and alignment
 *   set_keys (path, section, entries)     the same for several values at once ([shortcuts.desktop])
 *   set_section (path, section, entries, whole)  replace a section's key lines ([input.mice])
 *   drop_section (path, section)          take a section out, its comments too
 *   key_values (text)                     (section, key) → value of every key line
 *   with_key (text, …) / without_key (text, section, key)   the same edits on text (`hyppuccin update`)
 *   toml_value (v) / toml_key (k)         a value / a key as TOML writes it
 *   write_atomic (path, text)             write via a temp file + rename (never half-written)
 *   locked (lock = LOCK)                  exclusive lock: rice.toml edits, or APPLY_LOCK for `rice apply`;
 *                                         held while the Lock it returns lives: `var held = locked ();`
 *
 * Values are Json.Nodes, written as TOML (JSON strings are valid TOML basic strings), and
 * the whole file is read with Toml before it replaces the old one, so a bad edit can
 * never leave a broken rice.toml behind. A section that isn't there: KeyError. */
namespace Leadfile {
    public errordomain KeyError {
        MISSING
    }

    /* A quoted key that JSON can't read (a TOML \U escape, a tab). */
    public errordomain ValueError {
        INVALID
    }

    string runtime () {
        return Common.folder_of ("XDG_RUNTIME_DIR", Environment.get_tmp_dir ());
    }

    /* read-modify-write of rice.toml */
    public string LOCK () {
        return Path.build_filename (runtime (), "rice-toml-%u.lock".printf ((uint) Posix.getuid ()));
    }

    /* one `rice apply` at a time */
    public string APPLY_LOCK () {
        return Path.build_filename (runtime (), "rice-apply-%u.lock".printf ((uint) Posix.getuid ()));
    }

    Regex? key_re = null;
    Regex? header_re = null;

    /* A space, \x1c-\x1f among them, and a character of a bare key: letters and digits of any
     * alphabet, "_" and "-" (not combining marks, which PCRE's \w takes). */
    const string S = "[\\s\\x{1c}-\\x{1f}]";
    const string W = "[\\p{L}\\p{N}_-]";

    /* One part of a key: bare, "quoted" or 'literal'. */
    const string PART = "(?:\"(?:[^\"\\\\]|\\\\.)*\"|'[^']*'|" + W + "+)";

    /* A key line's start: its key (group 2; group 1: the parts with dots before it, as in
     * bar.height) and the "=". Anchored: it matches only at the start. */
    Regex KEY_RE () {
        if (key_re == null)
            key_re = compile (S + "*((?:" + PART + S + "*\\." + S + "*)*)(" + PART + ")" + S + "*=", RegexCompileFlags.ANCHORED);
        return key_re;
    }

    /* A [section] line (group 1: its name), or an array table's [[name]] (group 1: [name],
     * so its keys are never taken for a section's). */
    public Regex HEADER_RE () {
        if (header_re == null)
            header_re = compile (S + "*\\[" + S + "*([^\\]\\[]+?|\\[[^\\]\\[]+\\])" + S + "*\\]" + S + "*(#.*)?$", RegexCompileFlags.ANCHORED);
        return header_re;
    }

    /* A pattern to which only "\n" ends a line. */
    Regex compile (string pattern, RegexCompileFlags flags = 0) {
        try {
            return new Regex (pattern, flags | RegexCompileFlags.NEWLINE_LF);
        } catch (RegexError e) {
            error ("leadfile: %s", e.message);   // a typo here, not in anything read
        }
    }

    Json.Object? defaults = null;
    Mutex reading;   // held while defaults is copied: a Json.Object counts its holders without a lock, and
                     // Settings reads rice.toml in more than one thread

    /* hyppuccin's value for every setting: the rice.toml it ships. A setting missing from
     * rice.toml (deleted by hand, or a deletion `hyppuccin update` kept) is at its value
     * here. Tables of your own ([input.mice]) have none. Keep it in step with the shipped
     * rice.toml: ./test checks that every setting there has one here. Built once. */
    public Json.Object DEFAULTS () {
        if (defaults != null)
            return defaults;
        var parser = new Json.Parser ();
        try {
            parser.load_from_data ("""{
    "theme": "catppuccin-mocha",
    "font": {"ui": "Ubuntu Nerd Font", "mono": "UbuntuMono Nerd Font Mono", "size": 13,
             "gtk_size": 16, "qt_size": 16, "term_size": 16, "weight": 500},
    "shape": {"radius": 4, "border_opacity": 0.6},
    "space": {"xxs": 2, "xs": 4, "s": 8, "m": 12, "l": 16, "xl": 24},
    "size": {"control": 28, "row": 32, "track": 6, "icon": 24, "icon_lg": 48, "drawer": 360},
    "motion": {"duration": 0.25},
    "layout": {"gaps_in": 5, "gaps_out": 10, "border_size": 1},
    "tiling": {"default": "dwindle", "colors": {"dwindle": "accent", "master": "magenta", "scrolling": "green"}},
    "glass": {"opacity": 0.7, "notifications": 0.95, "bar": 0.9, "blur_size": 12, "blur_passes": 3},
    "bar": {"height": 30, "clock_24h": true, "clock_seconds": true, "second_clock": "", "second_clock_name": "",
            "hidden": [],
            "collapsed": ["idle", "night", "bright", "audio", "net", "bt", "bat"]},
    "idle": {"dim": 5, "lock": 10, "screen_off": 15},
    "power": {"suspend": false, "suspend_after": 0},
    "weather": {"city": "London", "units": "metric"},
    "wallpaper": {"path": "~/Pictures/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k.png"},
    "launcher": {"sort": "used", "order": []},
    "displays": {"main": "", "laptop_screen": false},
    "graphics": {"video_decoding": true},
    "input": {"layouts": ["us"], "switch": "grp:alt_shift_toggle", "caps": "", "repeat_delay": 600,
              "repeat_rate": 25, "numlock": false, "sensitivity": 0.0, "accel": "adaptive",
              "left_handed": false, "natural_scroll": false, "cursor_theme": "Adwaita",
              "touchpad": {"natural_scroll": false, "tap_to_click": true, "disable_while_typing": true,
                           "scroll_factor": 1.0}},
    "accessibility": {"text_scale": 1.0, "cursor_size": 18, "reduce_motion": false,
                      "screen_reader": false, "keyboard": false},
    "nvim": {"theme": "", "transparent": true},
    "notes": {"folder": "~/Notes"}
}""");
        } catch (GLib.Error e) {
            error ("leadfile: DEFAULTS: %s", e.message);   // a typo above
        }
        defaults = parser.get_root ().get_object ();
        defaults.set_object_member ("shortcuts", Shortcuts.defaults ());   // every shortcut's default keys, by app and name
        return defaults;
    }

    /* A copy all the way down, for another thread too: Json.Node.copy () shares the tables, the
     * arrays and the values, and counts who holds them without a lock. */
    public Json.Node deep_copy (Json.Node node) {
        switch (node.get_node_type ()) {
        case Json.NodeType.OBJECT:
            var o = new Json.Object ();
            node.get_object ().foreach_member ((from, name, member) => o.set_member (name, deep_copy (member)));
            var copy = new Json.Node (Json.NodeType.OBJECT);
            copy.set_object (o);
            return copy;
        case Json.NodeType.ARRAY:
            var a = new Json.Array ();
            node.get_array ().foreach_element ((from, i, item) => a.add_element (deep_copy (item)));
            var copy = new Json.Node (Json.NodeType.ARRAY);
            copy.set_array (a);
            return copy;
        case Json.NodeType.VALUE:
            var copy = new Json.Node (Json.NodeType.VALUE);
            copy.set_value (node.get_value ());
            return copy;
        default:
            return new Json.Node (Json.NodeType.NULL);
        }
    }

    /* rice.toml's table (as Toml reads it) with every setting it lacks at its default,
     * table by table; your own keys and tables stay. A new copy each time. defaults:
     * null for DEFAULTS. */
    public Json.Object with_defaults (Json.Object table, Json.Object? defaults = null) {
        Json.Object out_;
        if (defaults == null) {
            reading.lock ();
            out_ = deep_copy (object_node (DEFAULTS ())).get_object ();
            reading.unlock ();
        } else {
            out_ = deep_copy (object_node (defaults)).get_object ();
        }
        foreach (var k in table.get_members ()) {
            var v = table.get_member (k);
            var d = out_.has_member (k) ? out_.get_member (k) : null;
            if (v.get_node_type () == Json.NodeType.OBJECT && d != null && d.get_node_type () == Json.NodeType.OBJECT)
                out_.set_object_member (k, with_defaults (v.get_object (), d.get_object ()));
            else
                out_.set_member (k, deep_copy (v));
        }
        return out_;
    }

    Json.Node object_node (Json.Object o) {
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (o);
        return node;
    }

    /* rice.toml at path, every missing setting at its default. */
    public Json.Object settings (string path) throws GLib.Error {
        return with_defaults (Toml.load (path).get_object ());
    }

    public string toml_value (Json.Node? v) {
        if (v == null || v.get_node_type () == Json.NodeType.NULL)
            return json_dumps ("None");   // TOML has no null: the word, as rice.toml has always had it
        if (v.get_node_type () == Json.NodeType.ARRAY) {
            string[] items = {};
            foreach (var x in v.get_array ().get_elements ())
                items += toml_value (x);
            return "[" + string.joinv (", ", items) + "]";
        }
        if (v.get_node_type () == Json.NodeType.OBJECT) {   // an inline table, on one line
            string[] items = {};
            var o = v.get_object ();
            foreach (var k in o.get_members ())
                items += "%s = %s".printf (toml_key (k), toml_value (o.get_member (k)));
            return "{ " + string.joinv (", ", items) + " }";
        }
        var t = v.get_value_type ();
        if (t == typeof (bool))
            return v.get_boolean () ? "true" : "false";
        if (t == typeof (double)) {
            var f = v.get_double ();
            if (f.is_nan ())
                return "nan";
            if (f.is_infinity () != 0)
                return f > 0 ? "inf" : "-inf";
            return f != Math.trunc (f) ? Common.float_repr (f) : c_format ("%.1f", f);
        }
        if (t == typeof (int64))
            return v.get_int ().to_string ();
        return json_dumps (v.get_string () ?? "");
    }

    /* A key as TOML wants it: bare when it can be (only ASCII's letters and digits),
     * quoted otherwise. */
    public string toml_key (string k) {
        return bare_re ().match (k) ? k : json_dumps (k);
    }

    Regex? bare_key = null;

    Regex bare_re () {
        if (bare_key == null)
            bare_key = compile ("^[A-Za-z0-9_-]+$", RegexCompileFlags.DOLLAR_ENDONLY);
        return bare_key;
    }

    /* A number in a printf format, its point always a "." (printf writes a "," in German,
     * Turkish and other locales once GTK has taken the language on). */
    string c_format (string format, double f) {
        var buf = new char[400];   // the longest whole number has 309 digits
        string text = f.format (buf, format);
        return text;
    }

    /* Text as a JSON string: ensure_ascii = false (rice.toml) keeps every character but
     * the quote, the backslash and control characters; true writes \uXXXX for all but
     * printable ASCII (an emoji in two halves, which JSON reads and TOML refuses). */
    public string json_dumps (string s, bool ensure_ascii = false) {
        var b = new StringBuilder ("\"");
        int i = 0;
        unichar c;
        while (s.get_next_char (ref i, out c)) {
            switch (c) {
            case '"':
                b.append ("\\\"");
                break;
            case '\\':
                b.append ("\\\\");
                break;
            case '\n':
                b.append ("\\n");
                break;
            case '\r':
                b.append ("\\r");
                break;
            case '\t':
                b.append ("\\t");
                break;
            case '\b':
                b.append ("\\b");
                break;
            case '\f':
                b.append ("\\f");
                break;
            default:
                if (c < 0x20 || c == 0x7f || (ensure_ascii && c > '~')) {
                    if (c > 0xffff) {   // a surrogate pair
                        var u = c - 0x10000;
                        b.append_printf ("\\u%04x\\u%04x", 0xd800 | (u >> 10), 0xdc00 | (u & 0x3ff));
                    } else {
                        b.append_printf ("\\u%04x", c);
                    }
                } else {
                    b.append_unichar (c);
                }
                break;
            }
        }
        b.append_c ('"');
        return b.str;
    }

    /* What a quoted key says ("…", as KEY_RE found it). */
    string json_loads (string s) throws ValueError {
        var b = new StringBuilder ();
        var end = s.length - 1;   // the closing quote
        var i = 1;
        while (i < end) {
            var c = s[i];
            if ((uchar) c < 0x20)
                throw json_error ("Invalid control character at", s, i);
            if (c != '\\') {
                b.append_c (c);
                i++;
                continue;
            }
            var e = s[i + 1];
            switch (e) {
            case '"':
            case '\\':
            case '/':
                b.append_c (e);
                break;
            case 'b':
                b.append_c ('\b');
                break;
            case 'f':
                b.append_c ('\f');
                break;
            case 'n':
                b.append_c ('\n');
                break;
            case 'r':
                b.append_c ('\r');
                break;
            case 't':
                b.append_c ('\t');
                break;
            case 'U':   // TOML's, for what's past \uFFFF
                var high = hex4 (s, i + 2);
                var rest = high < 0 ? -1 : hex4 (s, i + 6);
                if (rest < 0 || high > 0x10 || (high == 0 && 0xd800 <= rest <= 0xdfff))
                    throw json_error ("Invalid \\UXXXXXXXX escape", s, i + 1);
                b.append_unichar ((unichar) ((high << 16) + rest));
                i += 8;
                break;
            case 'u':
                var u = hex4 (s, i + 2);
                if (u < 0)
                    throw json_error ("Invalid \\uXXXX escape", s, i + 1);
                if (0xd800 <= u <= 0xdbff && s[i + 6] == '\\' && s[i + 7] == 'u') {
                    var low = hex4 (s, i + 8);
                    if (0xdc00 <= low <= 0xdfff) {
                        u = 0x10000 + ((u - 0xd800) << 10) + (low - 0xdc00);
                        i += 6;
                    }
                }
                if (0xd800 <= u <= 0xdfff)
                    throw json_error ("A lone surrogate", s, i);
                b.append_unichar ((unichar) u);
                i += 4;
                break;
            default:
                throw json_error ("Invalid \\escape", s, i);
            }
            i += 2;
        }
        return b.str;
    }

    int hex4 (string s, int at) {
        var v = 0;
        for (var k = 0; k < 4; k++) {
            var c = s[at + k];
            if (!c.isxdigit ())
                return -1;
            v = v * 16 + c.xdigit_value ();
        }
        return v;
    }

    ValueError json_error (string msg, string s, int at) {
        var pos = s.substring (0, at).char_count ();
        return new ValueError.INVALID ("%s: line 1 column %d (char %d)", msg, (int) pos + 1, (int) pos);
    }

    /* text to fd, all of it. false: errno says why not. */
    bool write_all (int fd, string text) {
        unowned uint8[] data = text.data;
        var done = 0;
        while (done < data.length) {
            var n = Posix.write (fd, (void*) ((uint8*) data + done), data.length - done);
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (n < 0)
                return false;
            done += (int) n;
        }
        return true;
    }

    /* text over what's in the file at path. → whether all of it is there (else write_atomic
     * puts the whole one in its place) */
    bool write_in_place (string path, string text) {
        var fd = Posix.open (path, Posix.O_WRONLY | Posix.O_CLOEXEC);
        if (fd < 0)
            return false;
        var ok = write_all (fd, text) && Posix.ftruncate (fd, text.length) == 0;
        return Posix.close (fd) == 0 && ok;
    }

    /* Replace path with text in one step. mode: the new file's permissions (-1: keep the
     * old file's; a new file gets 0600 from mkstemp). A link stays one: the file it names is
     * written (settings.ini kept with your dotfiles). So does a file with a second name (a
     * hard link), or one that's somebody else's: it's written where it is, once the whole
     * text is safe beside it. */
    public void write_atomic (string path, string text, int mode = -1) throws GLib.Error {
        string real = path;
        if (FileUtils.test (path, FileTest.IS_SYMLINK)) {
            var there = Posix.realpath (path);
            for (var i = 0; there == null && i < 40 && FileUtils.test (real, FileTest.IS_SYMLINK); i++) {   // it isn't there yet
                var next = FileUtils.read_link (real);
                real = Path.is_absolute (next) ? next : Path.build_filename (Path.get_dirname (real), next);
            }
            real = there ?? real;
        }
        var name = Path.get_basename (real);
        if (name.length > 240)   // a name has 255 bytes at most
            name = "%08x".printf (name.hash ());
        var tmp = Path.build_filename (Path.get_dirname (real), "." + name + ".XXXXXX");
        var fd = FileUtils.mkstemp (tmp);
        if (fd < 0)
            throw os_error (path);
        try {
            if (!write_all (fd, text)) {
                var e = os_error (path);
                Posix.close (fd);
                throw e;
            }
            if (Posix.close (fd) != 0)
                throw os_error (path);
            Posix.Stat st;
            var was = Posix.stat (path, out st) == 0;
            if (was && (st.st_nlink > 1 || st.st_uid != Posix.geteuid ()) && write_in_place (real, text)) {
                if (mode >= 0)
                    Posix.chmod (real, (Posix.mode_t) mode);
                FileUtils.unlink (tmp);
                return;
            }
            if (was && mode < 0)
                mode = (int) (st.st_mode & 07777);
            if (mode >= 0 && Posix.chmod (tmp, (Posix.mode_t) mode) != 0)
                throw os_error (path);
            if (FileUtils.rename (tmp, real) != 0)
                throw os_error (path);
        } catch (GLib.Error e) {
            FileUtils.unlink (tmp);   // never leave the temp file behind
            throw e;
        }
    }

    /* "couldn't write ~/.hyppuccin/rice.toml (permission denied)": the file meant, not
     * the temp file beside it. */
    FileError os_error (string path) {
        return new FileError.FAILED ("%s", Common.couldnt ("write", path, Posix.errno));
    }

    [CCode (cname = "flock", cheader_filename = "sys/file.h")]
    extern int flock (int fd, int operation);
    [CCode (cname = "LOCK_EX", cheader_filename = "sys/file.h")]
    extern const int LOCK_EX;
    [CCode (cname = "LOCK_UN", cheader_filename = "sys/file.h")]
    extern const int LOCK_UN;

    /* An exclusive lock (flock) on a lock file, held until release () or until the object
     * is gone: `var held = Leadfile.locked ();` holds it to the end of the block. */
    public class Lock : Object {
        int fd;

        internal Lock (string path) throws GLib.Error {
            // append: never truncates whatever the path points at
            fd = Posix.open (path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_APPEND | Posix.O_CLOEXEC, 0666);
            if (fd < 0)
                throw os_error (path);
            while (flock (fd, LOCK_EX) != 0) {
                if (Posix.errno != Posix.EINTR) {
                    var e = os_error (path);
                    Posix.close (fd);
                    fd = -1;
                    throw e;
                }
            }
        }

        public void release () {
            if (fd < 0)
                return;
            flock (fd, LOCK_UN);
            Posix.close (fd);
            fd = -1;
        }

        ~Lock () {
            release ();
        }
    }

    /* Hold the lock (null: LOCK, rice.toml's) while the Lock returned lives. */
    public Lock locked (string? lock_path = null) throws GLib.Error {
        return new Lock (lock_path ?? LOCK ());
    }

    /* Index just past a TOML value starting at text[start] (strings, arrays and inline
     * tables may span lines; a trailing comment is not part of it), and whether a comment
     * follows it on its line. */
    int value_end (string text, int start, out bool commented) {
        int i = start, n = text.length, depth = 0;
        commented = false;
        while (i < n) {
            var c = text[i];
            if (text.offset (i).has_prefix ("\"\"\"") || text.offset (i).has_prefix ("'''")) {
                i += 3;
                while (i < n && !(text[i] == c && text[i + 1] == c && text[i + 2] == c))
                    i += c == '"' && text[i] == '\\' ? 2 : 1;
                i += 3;
                for (var more = 0; more < 2 && i < n && text[i] == c; more++)   // quotes of its own at its end
                    i++;
                continue;
            }
            if (c == '"') {
                i++;
                while (i < n && text[i] != '"')
                    i += text[i] == '\\' ? 2 : 1;
                i++;
                continue;
            }
            if (c == '\'') {
                var j = text.index_of_char ('\'', i + 1);
                i = j < 0 ? n : j + 1;
                continue;
            }
            if (c == '[' || c == '{') {
                depth++;
            } else if (c == ']' || c == '}') {
                depth--;
            } else if (c == '#') {
                if (depth == 0) {
                    commented = true;
                    return i;
                }
                var j = text.index_of_char ('\n', i);   // a comment inside a multi-line array
                i = j < 0 ? n : j;
                continue;
            } else if (c == '\n' && depth <= 0) {
                return i;
            }
            i++;
        }
        return n;
    }

    /* A key line: its section (null: the top level), key, where its value starts and ends,
     * and whether a comment follows. error: why its quoted key can't be read (then key is
     * the key as written). */
    class Span : Object {
        public string? section;
        public string key;
        public int start;   // of its line
        public int vstart;
        public int vend;
        public bool commented;
        public bool dotted;   // bar.height = 34, wherever it stands: bar's height
        public string? error;
    }

    /* A section's header: its name, and where its line starts and ends (before the "\n"). */
    class Header : Object {
        public string name;
        public int start;
        public int end;
    }

    /* Each key line, skipping lines that belong to a multi-line value; and each section's
     * header, into `headers`. */
    GenericArray<Span> entries (string text, GenericArray<Header>? headers = null) {
        var out_ = new GenericArray<Span> ();
        string? section = null;
        int pos = 0, n = text.length;
        while (pos < n) {
            var eol = text.index_of_char ('\n', pos);
            eol = eol < 0 ? n : eol;
            var line = text.substring (pos, eol - pos);
            MatchInfo m;
            if (HEADER_RE ().match (line, 0, out m)) {
                section = py_strip (m.fetch (1));
                if (headers != null) {
                    var header = new Header ();
                    header.name = section;
                    header.start = pos;
                    header.end = eol;
                    headers.add (header);
                }
                pos = eol + 1;
                continue;
            }
            if (KEY_RE ().match (line, 0, out m)) {
                var span = new Span ();
                span.section = section;
                span.start = pos;
                var before = m.fetch (1);
                if (before != "") {
                    span.dotted = true;
                    before = py_strip (before);
                    before = py_strip (before.substring (0, before.length - 1));   // its last dot
                    span.section = section == null ? before : section + "." + before;
                }
                var key = m.fetch (2);
                if (key.has_prefix ("\"")) {
                    try {
                        span.key = json_loads (key);
                    } catch (ValueError e) {
                        span.key = key;
                        span.error = e.message;
                    }
                } else {
                    span.key = strip_quotes (key);
                }
                int mstart, mend;
                m.fetch_pos (0, out mstart, out mend);
                var vstart = pos + mend;
                while (vstart < n && (text[vstart] == ' ' || text[vstart] == '\t'))
                    vstart++;
                span.vstart = vstart;
                span.vend = value_end (text, vstart, out span.commented);
                out_.add (span);
                var nxt = text.index_of_char ('\n', span.vend);
                pos = nxt < 0 ? n : nxt + 1;
                continue;
            }
            pos = eol + 1;
        }
        return out_;
    }

    /* A 'literal' key without its quotes */
    string strip_quotes (string key) {
        int a = 0, b = key.length;
        while (a < b && key[a] == '\'')
            a++;
        while (b > a && key[b - 1] == '\'')
            b--;
        return key.substring (a, b - a);
    }

    /* Whether c is white space, Unicode's too: what py_strip () takes away. */
    bool py_space (unichar c) {
        if ((0x09 <= c <= 0x0d) || (0x1c <= c <= 0x20) || c == 0x85)
            return true;
        var t = c.type ();
        return t == UnicodeType.SPACE_SEPARATOR || t == UnicodeType.LINE_SEPARATOR
               || t == UnicodeType.PARAGRAPH_SEPARATOR;
    }

    /* s without the white space at its ends (or at one of them). */
    string py_strip (string s, bool left = true, bool right = true) {
        int a = 0, b = s.length;
        unichar c = 0;
        if (left) {
            int i = 0;
            while (s.get_next_char (ref i, out c) && py_space (c))
                a = i;
        }
        if (right) {
            int i = b;
            while (i > a) {
                s.get_prev_char (ref i, out c);
                if (!py_space (c))
                    break;
                b = i;
            }
        }
        return s.substring (a, b - a);
    }

    /* One key line's place and value (key_values). */
    public class Entry : Object {
        public string? section;   // null: the top level
        public string key;
        public Json.Node value;
    }

    /* (section, key) → value for every key line, in the file's order,
     * a key given twice keeping its first place and its last value. */
    public class KeyValues : Object {
        public GenericArray<Entry> entries = new GenericArray<Entry> ();
        HashTable<string, Entry> index = new HashTable<string, Entry> (str_hash, str_equal);

        static string id (string? section, string key) {
            return (section == null ? "\x01" : section + "\x02") + key;
        }

        public new void set (string? section, string key, Json.Node value) {
            var e = index[id (section, key)];
            if (e == null) {
                e = new Entry ();
                e.section = section;
                e.key = key;
                entries.add (e);
                index[id (section, key)] = e;
            }
            e.value = value;
        }

        public new Json.Node? get (string? section, string key) {
            var e = index[id (section, key)];
            return e == null ? null : e.value;
        }

        public bool contains (string? section, string key) {
            return index.contains (id (section, key));
        }

        public uint size {
            get {
                return entries.length;
            }
        }
    }

    /* (section, key) → value for every key line (section null = top level). */
    public KeyValues key_values (string text) throws Toml.Error, ValueError {
        var out_ = new KeyValues ();
        foreach (var s in entries (text)) {
            if (s.error != null)
                throw new ValueError.INVALID ("%s", s.error);
            var value = Toml.parse ("v = " + py_strip (text.substring (s.vstart, s.vend - s.vstart), false, true));
            out_.set (s.section, s.key, value.get_object ().get_member ("v"));
        }
        return out_;
    }

    /* text with one value changed in place (section null = top level). Adds the key at
     * the end of the section if it isn't there (a top-level one above the first table).
     * KeyError if the section doesn't exist. */
    public string with_key (string text, string? section, string key, Json.Node? value) throws KeyError, ValueError {
        var new_val = toml_value (value);
        int last_end = 0;
        bool have_end = false;
        var headers = new GenericArray<Header> ();
        foreach (var s in entries (text, headers)) {
            if (s.error != null)
                throw new ValueError.INVALID ("%s", s.error);
            if (s.section != section)
                continue;
            if (!s.dotted) {   // a new key can't go under it: that's another section
                last_end = text.index_of_char ('\n', s.vend);
                have_end = true;
            }
            if (s.key == key) {
                if (s.commented) {   // keep the comment column: a longer value takes of the space before it
                    var old = py_strip (text.substring (s.vstart, s.vend - s.vstart), false, true);
                    var gap = text.substring (s.vstart + old.length, s.vend - s.vstart - old.length);
                    var longer = old.contains ("\n") ? 0 : new_val.char_count () - old.char_count ();
                    if (longer > 0 && gap != "")
                        gap = gap.substring (0, gap.index_of_nth_char (int.max (1, gap.char_count () - longer)));
                    return text.substring (0, s.vstart) + new_val + string.nfill (int.max (0, -longer), ' ') + gap
                           + text.substring (s.vend);
                }
                return text.substring (0, s.vstart) + new_val + text.substring (s.vend);
            }
        }
        var line = "%s = %s".printf (toml_key (key), new_val);
        MatchInfo m;
        if (section == null && !have_end) {   // no top-level keys yet: above the first table
            var first = compile ("^[ \\t]*\\[", RegexCompileFlags.MULTILINE).match (text, 0, out m);
            int ins = text.length, e;
            if (first) {
                m.fetch_pos (0, out ins, out e);
                ins = above_comment (text, ins, 0);   // and above the comment that's the table's
            }
            var sep = ins == 0 || text[ins - 1] == '\n' ? "" : "\n";
            return text.substring (0, ins) + sep + line + (first ? "\n\n" : "\n") + text.substring (ins);
        }
        if (!have_end) {   // no keys in the section yet: under its header
            var header = header_of (headers, section);
            if (header < 0)
                throw new KeyError.MISSING ("[%s] not found", section);
            last_end = headers[header].end;
        }
        // a new line right after the section's last entry (or its header)
        var ins = last_end < 0 ? text.length : last_end;
        return text.substring (0, ins) + "\n" + line + text.substring (ins);
    }

    /* Which header is [section]'s, or -1. */
    int header_of (GenericArray<Header> headers, string section) {
        for (var i = 0; i < headers.length; i++)
            if (headers[i].name == section)
                return i;
        return -1;
    }

    /* text without one key line (and its comment); unchanged if the key isn't there. */
    public string without_key (string text, string? section, string key) throws ValueError {
        foreach (var s in entries (text)) {
            if (s.error != null)
                throw new ValueError.INVALID ("%s", s.error);
            if (s.section == section && s.key == key) {
                var nl = text.index_of_char ('\n', s.vend);
                return text.substring (0, s.start) + (nl < 0 ? "" : text.substring (nl + 1));
            }
        }
        return text;
    }

    /* A text file: UTF-8, each "\r\n" and "\r" made a "\n". */
    string read_text (string path) throws GLib.Error {
        string text;
        FileUtils.get_contents (path, out text);
        if (!text.validate ())
            throw new ConvertError.ILLEGAL_SEQUENCE ("%s isn't UTF-8 text", Common.home_path (path));
        if (text.contains ("\r"))
            text = text.replace ("\r\n", "\n").replace ("\r", "\n");
        return text;
    }

    /* rice.toml's new text in place of the old, once it's known to read. */
    void save (string path, string text) throws GLib.Error {
        Toml.parse (text);
        write_atomic (path, text);
    }

    /* Change one value in rice.toml in place (see with_key). KeyError if the section
     * doesn't exist. */
    public void set_key (string path, string? section, string key, Json.Node? value) throws GLib.Error {
        var held = locked ();
        string text;
        try {
            text = with_key (read_text (path), section, key, value);
        } catch (KeyError e) {
            throw new KeyError.MISSING ("[%s] not in %s", section ?? "None", Path.get_basename (path));
        }
        save (path, text);
        held.release ();
    }

    /* Change several values of one section in place, in one write (see with_key). */
    public void set_keys (string path, string? section, Json.Object entries) throws GLib.Error {
        var held = locked ();
        var text = read_text (path);
        try {
            foreach (var key in entries.get_members ())
                text = with_key (text, section, key, entries.get_member (key));
        } catch (KeyError e) {
            throw new KeyError.MISSING ("[%s] not in %s", section ?? "None", Path.get_basename (path));
        }
        save (path, text);
        held.release ();
    }

    /* Where section headers[i] ends: where the next one starts, or the comment that stands
     * right above it, after an empty line. */
    int section_end (string text, GenericArray<Header> headers, int i) {
        if (i + 1 >= headers.length)
            return text.length;
        return above_comment (text, headers[i + 1].start, headers[i].end + 1);
    }

    /* Where the comment right above the header at `end` starts, when it has an empty line above
     * it, after `from`; else end. */
    int above_comment (string text, int end, int from) {
        var at = end;
        while (at > from) {   // the line above at, while it's a comment
            var above = at - 1;
            while (above > 0 && text[above - 1] != '\n')
                above--;
            var line = text.substring (above, at - above).strip ();
            if (line == "")
                return at;
            if (!line.has_prefix ("#") || above < from)
                break;
            at = above;
        }
        return end;
    }

    /* text without the blank lines at its end, its last line ended ("" if all are blank). */
    string without_blank_end (string text) {
        var words = py_strip (text, false, true).length;
        if (words == 0)
            return "";
        var eol = text.index_of_char ('\n', words);
        return eol < 0 ? text + "\n" : text.substring (0, eol + 1);
    }

    /* Take [section] out of the file: its header, keys and comments, up to the next
     * section. Nothing happens if it isn't there. */
    public void drop_section (string path, string section) throws GLib.Error {
        var held = locked ();
        var text = read_text (path);
        var headers = new GenericArray<Header> ();
        entries (text, headers);
        var i = header_of (headers, section);
        if (i < 0)
            return;
        var before = without_blank_end (text.substring (0, headers[i].start));   // the blank lines before it go too
        var after = text.substring (section_end (text, headers, i));
        save (path, before + (before != "" && after != "" ? "\n" : "") + after);
        held.release ();
    }

    /* The first key of a dotted one's table, inside section: "MX 3" of mice."MX 3".speed */
    string first_of (string dotted, string section) {
        var rest = dotted.has_prefix (section + ".") ? dotted.substring (section.length + 1) : dotted;
        var quote = rest.has_prefix ("\"") || rest.has_prefix ("'") ? rest.substring (0, 1) : "";
        var end = quote != "" ? rest.index_of (quote, 1) : rest.index_of_char ('.');
        var name = py_strip (end < 0 ? rest : rest.substring (0, end + quote.length));
        try {
            return quote == "\"" ? json_loads (name) : strip_quotes (name);
        } catch (ValueError e) {
            return name;
        }
    }

    /* text without section's tables that aren't under its own header: each [section.NAME], and
     * each dotted key that leads into it. The comments between their keys stay. (With spaces round
     * its dots, or as { … } in the section above, one isn't found: the file is then left as it is.) */
    string without_tables (string text, string section) {
        var headers = new GenericArray<Header> ();
        var spans = entries (text, headers);
        var b = new StringBuilder ();
        var at = 0;
        var h = 0;
        for (var i = 0; i <= spans.length; i++) {
            for (; h < headers.length && (i == spans.length || headers[h].start < spans[i].start); h++) {
                if (!headers[h].name.has_prefix (section + "."))
                    continue;
                b.append (text.substring (at, headers[h].start - at));
                at = int.min (headers[h].end + 1, text.length);
            }
            if (i == spans.length)
                break;
            var s = spans[i];
            if (s.section == null || !(s.section.has_prefix (section + ".") || (s.dotted && s.section == section)))
                continue;
            b.append (text.substring (at, s.start - at));
            var eol = text.index_of_char ('\n', s.vend);
            at = eol < 0 ? text.length : eol + 1;
        }
        b.append (text.substring (at));
        return b.str;
    }

    /* Replace every key line of [section] with `values` (key → value); its comments stay.
     * Creates the section at the end if it's missing. whole: values are all it has, so its
     * tables written any other way (a [section.NAME] of its own, a dotted key) go too. */
    public void set_section (string path, string section, Json.Object values, bool whole = false) throws GLib.Error {
        var held = locked ();
        var text = read_text (path);
        if (whole)
            text = without_tables (text, section);
        var headers = new GenericArray<Header> ();
        var spans = entries (text, headers);
        var i = header_of (headers, section);
        var b = new StringBuilder ();
        var after = "";
        if (i < 0) {
            b.append (text + "\n[%s]\n".printf (section));
        } else {
            var end = section_end (text, headers, i);
            var at = int.min (headers[i].end + 1, end);
            b.append (text.substring (0, headers[i].end) + "\n");
            var comments = new StringBuilder ();   // the section's lines between its keys' lines
            foreach (var s in spans) {
                if (s.start < at || s.start >= end)
                    continue;
                if (s.dotted && !values.has_member (first_of (s.section, section)))   // another section's: it stays
                    continue;
                comments.append (text.substring (at, s.start - at));
                var eol = text.index_of_char ('\n', s.vend);
                at = eol < 0 ? end : eol + 1;
            }
            comments.append (text.substring (at, end - at));
            b.append (without_blank_end (comments.str));
            after = text.substring (end);
        }
        foreach (var k in values.get_members ())
            b.append ("%s = %s\n".printf (json_dumps (k), toml_value (values.get_member (k))));
        if (after != "")
            b.append ("\n");
        b.append (after);
        save (path, b.str);
        held.release ();
    }
}
