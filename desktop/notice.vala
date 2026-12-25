/* One notification, read from what an app sends (the
 * freedesktop.org Desktop Notifications Specification, 1.3): its words, its picture,
 * what can be done with it, and how long it stays on screen. popups.vala and
 * centre.vala show it.
 *
 * What an app sends is never trusted to be right. The markup in it is read tag by tag
 * and written out anew, with only bold, underline and links kept, so a stray < can't
 * hide the text. A picture is checked against its own measures and scaled down at once. */
namespace Notice {
    public const int LOW = 0;
    public const int NORMAL = 1;
    public const int CRITICAL = 2;
    public const int[] SHOWN_MS = {4000, 8000, 0};   // how long it stays on screen, by urgency; 0: until it's put away
    public const int LONGEST = 5000;                 // characters of text kept
    public const int ACTIONS = 30;                   // actions kept: ten rows of three, which fit on any screen
    public const int[] PREVIEW = {200, 100};         // own size: a picture in the text (DESIGN.md → Exceptions)
    // One notification takes the place of another with the same tag from the same app (a level that changes)
    public const string[] TAGS = {"x-canonical-private-synchronous", "private-synchronous", "synchronous",
                                  "x-dunst-stack-tag"};

    Regex? tag_re = null;
    Regex? attr_re = null;
    Regex? code_re = null;
    Regex? about_re = null;
    Regex? web_re = null;
    Regex? charref_re = null;

    Regex compiled (ref Regex? kept, string pattern, RegexCompileFlags flags = 0) {
        if (kept == null) {
            try {
                kept = new Regex (pattern, flags);
            } catch (RegexError e) {
                error ("notifications: a pattern in notice.vala doesn't compile: %s", e.message);   // never: they are this file's own
            }
        }
        return kept;
    }

    public Regex TAG () {
        return compiled (ref tag_re, """<(/?)(b|u|i|a|img|br)\b([^<>]*)>""", RegexCompileFlags.CASELESS);
    }

    public Regex ATTR () {
        return compiled (ref attr_re, """([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')""");
    }

    public Regex CODE () {
        return compiled (ref code_re, """(?<![\w.,:/])(?<!\d-)(\d{3}[ -]\d{3}|\d{4,8})(?![\w:/-]|[.,]\d)""");
    }

    public Regex ABOUT_A_CODE () {
        return compiled (ref about_re, """\b(?:c[oó]d(?:e|ig|ic)\w*|kod\w*|passcode|otp|pin|2fa|verif\w+)\b""",
                         RegexCompileFlags.CASELESS);
    }

    /* Pixels, red green blue alpha, scaled down to cover twice the size they're shown at. */
    public class Picture : Object {
        public int width;
        public int height;
        public int stride;
        public Bytes data;

        public Picture (int width, int height, int stride, Bytes data) {
            this.width = width;
            this.height = height;
            this.stride = stride;
            this.data = data;
        }

        public Gdk.Texture texture () {
            return new Gdk.MemoryTexture (width, height, Gdk.MemoryFormat.R8G8B8A8, data, stride);
        }
    }

    /* One of its actions: what its app calls it, and what its button says. */
    public class Action : Object {
        public string key;
        public string label;

        public Action (string key, string label) {
            this.key = key;
            this.label = label;
        }
    }

    public class Notice : Object {
        public uint id = 0;
        public string app = "";          // its app's name, as people know it
        public string key = "";          // what groups it with others in the centre
        public string summary = "";
        public string body = "";         // Pango markup
        public string plain = "";        // the body as plain text (the screen reader, the code)
        public GenericArray<Action> actions = new GenericArray<Action> ();   // what can be done, without the default one
        [CCode (cname = "default_action")]
        public bool default = false;     // a click on it does something
        public int urgency = NORMAL;
        public string icon = "";         // an icon's name, or a drawing's path (SVG)
        public Picture? picture = null;  // its own picture: a face, a cover, a screenshot
        public Picture? preview = null;  // a picture in its text
        public int? value = null;        // a level or progress, 0 to 100
        public bool transient = false;   // only for the moment: the centre doesn't keep it
        public bool resident = false;    // stays when one of its actions is used
        public int timeout = 0;          // ms on screen; 0: until it's put away
        public string tag = "";
        public double at = 0;            // when it came

        /* The code to type somewhere else ("Your code is 123 456") as its digits, or null. */
        public string? code {
            owned get {
                var text = summary + "\n" + plain;
                string[] found = {};
                if (ABOUT_A_CODE ().match (text)) {
                    MatchInfo m;
                    CODE ().match (text, 0, out m);
                    while (m.matches ()) {
                        var digits = new StringBuilder ();
                        var n = m.fetch (1) ?? "";
                        int i = 0;
                        unichar c;
                        while (n.get_next_char (ref i, out c))
                            if (c.isdigit ())
                                digits.append_unichar (c);
                        found += digits.str;
                        try {
                            m.next ();
                        } catch (RegexError e) {
                            break;
                        }
                    }
                }
                foreach (var f in found)   // six digits, most often
                    if (f.char_count () == 6)
                        return f;
                return found.length > 0 ? found[0] : null;
            }
        }

        /* It as plain data, for the file that brings it back after a restart. */
        public Json.Node saved () {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("id").add_int_value (id);
            b.set_member_name ("app").add_string_value (app);
            b.set_member_name ("key").add_string_value (key);
            b.set_member_name ("summary").add_string_value (summary);
            b.set_member_name ("body").add_string_value (body);
            b.set_member_name ("plain").add_string_value (plain);
            b.set_member_name ("actions").begin_array ();
            foreach (var a in actions) {
                b.begin_array ();
                b.add_string_value (a.key);
                b.add_string_value (a.label);
                b.end_array ();
            }
            b.end_array ();
            b.set_member_name ("default").add_boolean_value (default);
            b.set_member_name ("urgency").add_int_value (urgency);
            b.set_member_name ("icon").add_string_value (icon);
            b.set_member_name ("picture");
            if (picture == null) {
                b.add_null_value ();
            } else {
                b.begin_object ();
                b.set_member_name ("width").add_int_value (picture.width);
                b.set_member_name ("height").add_int_value (picture.height);
                b.set_member_name ("stride").add_int_value (picture.stride);
                b.set_member_name ("data").add_string_value (Base64.encode (picture.data.get_data ()));
                b.end_object ();
            }
            b.set_member_name ("preview").add_null_value ();
            b.set_member_name ("value");
            if (value == null)
                b.add_null_value ();
            else
                b.add_int_value ((int) value);
            b.set_member_name ("transient").add_boolean_value (transient);
            b.set_member_name ("resident").add_boolean_value (resident);
            b.set_member_name ("timeout").add_int_value (timeout);
            b.set_member_name ("tag").add_string_value (tag);
            b.set_member_name ("at").add_double_value (at);
            b.end_object ();
            return b.get_root ();
        }

        /* One from saved () again. Throws when it isn't one. */
        public static Notice from_saved (Json.Node d) throws Error {
            if (d.get_node_type () != Json.NodeType.OBJECT)
                throw new IOError.INVALID_DATA ("one of them isn't a notification");
            var n = new Notice ();
            foreach (var name in d.get_object ().get_members ()) {
                var v = d.get_object ().get_member (name);
                switch (name) {
                case "id": n.id = (uint) whole (v, name); break;
                case "app": n.app = text (v, name); break;
                case "key": n.key = text (v, name); break;
                case "summary": n.summary = text (v, name); break;
                case "body": n.body = text (v, name); break;
                case "plain": n.plain = text (v, name); break;
                case "default": n.default = truth (v, name); break;
                case "urgency": n.urgency = (int) whole (v, name); break;
                case "icon": n.icon = text (v, name); break;
                case "transient": n.transient = truth (v, name); break;
                case "resident": n.resident = truth (v, name); break;
                case "timeout": n.timeout = (int) whole (v, name); break;
                case "tag": n.tag = text (v, name); break;
                case "value":
                    if (v.is_null ())
                        n.value = null;
                    else
                        n.value = (int) whole (v, name);
                    break;
                case "at":
                    if (v.get_value_type () == typeof (int64))
                        n.at = v.get_int ();
                    else if (v.get_value_type () == typeof (double))
                        n.at = v.get_double ();
                    else
                        throw new IOError.INVALID_DATA ("at isn't a time");
                    break;
                case "actions":
                    if (v.get_node_type () != Json.NodeType.ARRAY)
                        throw new IOError.INVALID_DATA ("actions isn't a list");
                    foreach (var pair in v.get_array ().get_elements ()) {
                        if (pair.get_node_type () != Json.NodeType.ARRAY || pair.get_array ().get_length () != 2)
                            throw new IOError.INVALID_DATA ("an action isn't a key and a label");
                        n.actions.add (new Action (text (pair.get_array ().get_element (0), "actions"),
                                                   text (pair.get_array ().get_element (1), "actions")));
                    }
                    break;
                case "picture":
                    if (Common.truthy (v))
                        n.picture = picture_from (v);
                    break;
                case "preview":
                    if (!v.is_null ())
                        throw new IOError.INVALID_DATA ("preview isn't kept");
                    break;
                default:
                    throw new IOError.INVALID_DATA ("a notification has %s, which it never keeps", name);
                }
            }
            return n;
        }

        static Picture picture_from (Json.Node v) throws Error {
            if (v.get_node_type () != Json.NodeType.OBJECT)
                throw new IOError.INVALID_DATA ("a picture isn't a picture");
            int width = 0, height = 0, stride = 0;
            string? data = null;
            foreach (var name in v.get_object ().get_members ()) {
                var m = v.get_object ().get_member (name);
                switch (name) {
                case "width": width = (int) whole (m, name); break;
                case "height": height = (int) whole (m, name); break;
                case "stride": stride = (int) whole (m, name); break;
                case "data": data = text (m, name); break;
                default:
                    throw new IOError.INVALID_DATA ("a picture has %s, which it never keeps", name);
                }
            }
            if (data == null)
                throw new IOError.INVALID_DATA ("a picture has no data");
            return new Picture (width, height, stride, new Bytes (Base64.decode (data)));
        }

        static int64 whole (Json.Node v, string name) throws Error {
            if (v.get_node_type () != Json.NodeType.VALUE || v.get_value_type () != typeof (int64))
                throw new IOError.INVALID_DATA ("%s isn't a whole number", name);
            return v.get_int ();
        }

        static string text (Json.Node v, string name) throws Error {
            if (v.get_node_type () != Json.NodeType.VALUE || v.get_value_type () != typeof (string))
                throw new IOError.INVALID_DATA ("%s isn't a text", name);
            return v.get_string ();
        }

        static bool truth (Json.Node v, string name) throws Error {
            if (v.get_node_type () != Json.NodeType.VALUE || v.get_value_type () != typeof (bool))
                throw new IOError.INVALID_DATA ("%s isn't true or false", name);
            return v.get_boolean ();
        }

    }

    // ── Words ──

    /* Whitespace, Unicode's too, and the separators among the control characters (0x1c to 0x1f, 0x85). */
    bool py_space (unichar c) {
        return c.isspace () || c == '\v' || (c >= 0x1c && c <= 0x1f) || c == 0x85;
    }

    /* s without the whitespace (py_space) at both ends. */
    public string py_strip (string s) {
        int start = 0, end = s.length, i = 0;
        unichar c;
        while (s.get_next_char (ref i, out c) && py_space (c))
            start = i;
        if (start == s.length)
            return "";
        i = s.length;
        while (s.get_prev_char (ref i, out c) && py_space (c))
            end = i;
        return s.substring (start, end - start);
    }

    /* The words of s, one space between. */
    string words_of (string s) {
        var out_text = new StringBuilder ();
        var word = new StringBuilder ();
        int i = 0;
        unichar c;
        bool more = true;
        while (more) {
            more = s.get_next_char (ref i, out c);
            if (!more || py_space (c)) {
                if (word.len > 0) {
                    if (out_text.len > 0)
                        out_text.append_c (' ');
                    out_text.append (word.str);
                    word.truncate ();
                }
            } else {
                word.append_unichar (c);
            }
        }
        return out_text.str;
    }

    /* s without control characters, which markup can't hold (a new line and a tab stay). */
    public string plain_text (string s) {
        var kept = new StringBuilder ();
        int i = 0, n = 0;
        unichar c = 0;
        while (n < LONGEST && s.get_next_char (ref i, out c)) {
            n++;
            var kind = c.type ();
            if (c == '\n' || c == '\t' || (kind != UnicodeType.CONTROL && kind != UnicodeType.SURROGATE))
                kept.append_unichar (c);
        }
        return py_strip (kept.str);
    }

    /* url if a link may open it: the web or an e-mail, never a file or a program. */
    public string? web_address (string url) {
        var web = compiled (ref web_re, """(?:https?://|mailto:)\S""",
                            RegexCompileFlags.CASELESS | RegexCompileFlags.ANCHORED);
        return web.match (url) ? url : null;
    }

    delegate void Say (string s);

    /* Pango markup of a notification's body; plain: it as plain text; image: the first
     * picture's address. Bold, underline and links stay. A slanted style goes (DESIGN.md
     * → Type), and its words stay. Whatever else looks like a tag is shown as it was
     * written. */
    public string markup (string body, out string plain, out string? image) {
        var text = plain_text (body);
        var out_text = new StringBuilder ();
        var plain_text_ = new StringBuilder ();
        var opened = new GenericArray<string> ();
        string? found = null;
        var at = 0;

        // a run of words: shown as they are (escaped), and kept as plain text
        Say words = (s) => {
            var w = unescape (s);
            out_text.append (Common.esc (w));
            plain_text_.append (w);
        };

        MatchInfo m;
        TAG ().match (text, 0, out m);
        while (m.matches ()) {
            int start, end;
            m.fetch_pos (0, out start, out end);
            words (text.substring (at, start - at));
            at = end;
            var closing = (m.fetch (1) ?? "") != "";
            var name = Common.lower (m.fetch (2) ?? "");
            var rest = m.fetch (3) ?? "";
            var attrs = new HashTable<string, string> (str_hash, str_equal);
            MatchInfo a;
            ATTR ().match (rest, 0, out a);
            while (a.matches ()) {
                var quoted = a.fetch (2) ?? "";
                attrs[Common.lower (a.fetch (1) ?? "")] = unescape (quoted != "" ? quoted : (a.fetch (3) ?? ""));
                try {
                    a.next ();
                } catch (RegexError e) {
                    break;
                }
            }
            var src = attrs["src"];
            if (name == "br") {
                words ("\n");
            } else if (name == "img" && !closing) {
                if (found == null || found == "")
                    found = src;
                if (src == null || src == "")
                    words (attrs["alt"] ?? "");
            } else if ((name == "b" || name == "u" || name == "a") && closing) {
                if (has (opened, name)) {
                    string last;
                    while ((last = pop (opened)) != name)   // crossed tags: close what's inside first
                        out_text.append ("</%s>".printf (last));
                    out_text.append ("</%s>".printf (name));
                }
            } else if (name == "b" || name == "u") {
                opened.add (name);
                out_text.append ("<%s>".printf (name));
            } else if (name == "a" && !has (opened, "a") && web_address (attrs["href"] ?? "") != null) {
                opened.add ("a");
                out_text.append ("<a href=\"%s\">".printf (Common.esc (attrs["href"]).replace ("\"", "&quot;")));
            }
            try {
                m.next ();
            } catch (RegexError e) {
                break;
            }
        }
        words (text.substring (at));
        for (var i = (int) opened.length - 1; i >= 0; i--)
            out_text.append ("</%s>".printf (opened[i]));
        plain = py_strip (plain_text_.str);
        image = found;
        return py_strip (out_text.str);
    }

    bool has (GenericArray<string> list, string name) {
        foreach (var s in list)
            if (s == name)
                return true;
        return false;
    }

    string pop (GenericArray<string> list) {
        var last = list[list.length - 1];
        list.remove_index (list.length - 1);
        return last;
    }

    // ── Pictures ──

    /* A Picture of these pixels (Bytes: a screenshot's are 33 MB, so they aren't copied),
     * scaled down to cover `box` {w, h} at twice its size; null when they don't add up. */
    public Picture? scaled (int width, int height, int stride, bool alpha, Bytes data, int[] box) {
        int64 channels = alpha ? 4 : 3;
        if (!(0 < width && width <= 16384 && 0 < height && height <= 16384 && stride >= width * channels
              && (int64) data.get_size () >= (int64) stride * (height - 1) + width * channels))
            return null;
        var pix = new Gdk.Pixbuf.from_bytes (data, Gdk.Colorspace.RGB, alpha, 8, width, height, stride);
        var by = double.max (2.0 * box[0] / width, 2.0 * box[1] / height);
        if (by < 1)
            pix = pix.scale_simple (int.max (1, (int) Math.rint (width * by)), int.max (1, (int) Math.rint (height * by)),
                                    Gdk.InterpType.BILINEAR);
        // a copy, so only its own pixels are kept: rows may be sent with far more after them
        var own = new Gdk.Pixbuf (Gdk.Colorspace.RGB, true, 8, pix.get_width (), pix.get_height ());
        pix.copy_area (0, 0, pix.get_width (), pix.get_height (), own, 0, 0);
        return new Picture (own.get_width (), own.get_height (), own.get_rowstride (), own.read_pixel_bytes ());
    }

    /* The picture in a file, scaled for `box`, or null (gone, too big, not a picture). */
    public Picture? picture_file (string path, int[] box) {
        Gdk.Texture texture;
        if (!Kit.may_open (path))
            return null;
        try {
            texture = Gdk.Texture.from_filename (path);
        } catch (Error e) {
            return null;
        }
        var pixels = new Gdk.TextureDownloader (texture);
        pixels.set_format (Gdk.MemoryFormat.R8G8B8A8);
        size_t stride;
        var data = pixels.download_bytes (out stride);
        return scaled (texture.get_width (), texture.get_height (), (int) stride, true, data, box);
    }

    /* The picture an app sends as pixels (the image-data hint: iiibiiay), or null. */
    public Picture? picture_data (Variant value, int[] box) {
        if (value.get_type_string () != "(iiibiiay)")
            return null;
        var width = value.get_child_value (0).get_int32 ();
        var height = value.get_child_value (1).get_int32 ();
        var stride = value.get_child_value (2).get_int32 ();
        var alpha = value.get_child_value (3).get_boolean ();
        var bits = value.get_child_value (4).get_int32 ();
        var channels = value.get_child_value (5).get_int32 ();
        if (bits != 8 || channels != (alpha ? 4 : 3))
            return null;
        return scaled (width, height, stride, alpha, value.get_child_value (6).get_data_as_bytes (), box);
    }

    /* An address's %XX as the bytes they stand for, read as UTF-8 (what isn't, as U+FFFD). */
    string unquote (string s) {
        var bytes = new ByteArray ();
        var end = s.length;   // counted once: an app may send a very long one
        for (var i = 0; i < end; i++) {
            if (s[i] == '%' && i + 2 < end && s[i + 1].isxdigit () && s[i + 2].isxdigit ()) {
                bytes.append ({(uint8) (s[i + 1].xdigit_value () * 16 + s[i + 2].xdigit_value ())});
                i += 2;
            } else {
                bytes.append ({(uint8) s[i]});
            }
        }
        bytes.append ({0});
        return ((string) bytes.data).make_valid ((ssize_t) bytes.len - 1);
    }

    /* The path `name` gives (a path or a file:// address), or null: it's an icon's name. */
    public string? local_path (string name) {
        if (name.has_prefix ("file://"))
            return unquote (name.substring ("file://".length));
        return name.has_prefix ("/") ? name : null;
    }

    // ── From the bus ──

    /* An app's desktop entry by its name (the desktop-entry hint), or null. */
    public DesktopAppInfo? app_entry (string name) {
        if (name == "" || "/" in name)
            return null;
        DesktopAppInfo? entry = new DesktopAppInfo (name + ".desktop");   // null: there's none
        return entry;
    }

    /* A hint's value when it's a plain one (not a container), else null. */
    Variant? plain_hint (HashTable<string, Variant> hints, string name) {
        var v = hints[name];
        return v == null || v.is_container () ? null : v;
    }

    string text_hint (HashTable<string, Variant> hints, string name, string fallback) {
        var v = plain_hint (hints, name);
        if (v != null && (v.is_of_type (VariantType.STRING) || v.is_of_type (VariantType.OBJECT_PATH)
                          || v.is_of_type (VariantType.SIGNATURE)))
            return short_enough (v.get_string ());
        return fallback;
    }

    /* A name or a path as it is, or none when no name or path is that long: they're kept too. */
    string short_enough (string s) {
        return s.length <= LONGEST ? s : "";
    }

    /* A whole number's hint (any of the bus's whole kinds, not true or false), or null. */
    int64? number_hint (HashTable<string, Variant> hints, string name) {
        var v = plain_hint (hints, name);
        if (v == null)
            return null;
        switch (v.classify ()) {
        case Variant.Class.BYTE: return v.get_byte ();
        case Variant.Class.INT16: return v.get_int16 ();
        case Variant.Class.UINT16: return v.get_uint16 ();
        case Variant.Class.INT32: return v.get_int32 ();
        case Variant.Class.UINT32: return v.get_uint32 ();
        case Variant.Class.INT64: return v.get_int64 ();
        case Variant.Class.UINT64: return v.get_uint64 () > int64.MAX ? int64.MAX : (int64) v.get_uint64 ();
        case Variant.Class.HANDLE: return v.get_handle ();
        default: return null;
        }
    }

    /* true or false (some send 1 for true), or `fallback`. */
    bool truth_hint (HashTable<string, Variant> hints, string name, bool fallback) {
        var v = plain_hint (hints, name);
        if (v != null && v.classify () == Variant.Class.BOOLEAN)
            return v.get_boolean ();
        var n = number_hint (hints, name);
        return n != null ? n != 0 : fallback;
    }

    /* The Notice in a Notify call's parameters (susssasa{sv}i), and the id it replaces.
     * Its hints are read one by one, so a picture's bytes are never copied. */
    public Notice read (Variant params, out uint replaces) {
        Theme.load ();
        var app_name = params.get_child_value (0).get_string ();
        replaces = params.get_child_value (1).get_uint32 ();
        var icon = short_enough (params.get_child_value (2).get_string ());
        var summary = params.get_child_value (3).get_string ();
        var body = params.get_child_value (4).get_string ();
        var actions = params.get_child_value (5).get_strv ();
        var timeout = params.get_child_value (7).get_int32 ();
        var given = params.get_child_value (6);
        var hints = new HashTable<string, Variant> (str_hash, str_equal);
        for (size_t i = 0; i < given.n_children (); i++) {
            var entry = given.get_child_value (i);
            hints[entry.get_child_value (0).get_string ()] = entry.get_child_value (1).get_variant ();
        }

        var entry = app_entry (text_hint (hints, "desktop-entry", ""));
        var n = new Notice ();
        n.at = get_real_time () / 1e6;
        var app = plain_text (app_name);
        n.app = entry != null ? entry.get_display_name () : (app != "" ? app : "Other");
        var desktop_entry = text_hint (hints, "desktop-entry", "");
        n.key = Common.lower (desktop_entry != "" ? desktop_entry : n.app);
        var words = words_of (plain_text (summary));
        n.summary = words != "" ? words : n.app;
        string plain;
        string? image;
        n.body = markup (body, out plain, out image);
        n.plain = plain;
        for (var i = 0; i + 1 < actions.length; i += 2) {
            var label = plain_text (actions[i + 1]);
            if (actions[i] == "default")
                n.default = true;
            else if (label != "" && n.actions.length < ACTIONS && short_enough (actions[i]) == actions[i])
                n.actions.add (new Action (actions[i], label));
        }
        var urgency = number_hint (hints, "urgency") ?? NORMAL;
        n.urgency = (int) int64.min (int64.max (urgency, LOW), CRITICAL);
        n.timeout = timeout < 0 ? SHOWN_MS[n.urgency] : timeout;
        n.transient = truth_hint (hints, "transient", false);
        n.resident = truth_hint (hints, "resident", false);
        var value = number_hint (hints, "value");
        if (value != null)
            n.value = (int) int64.min (int64.max ((int64) value, 0), 100);
        foreach (var k in TAGS) {
            var t = text_hint (hints, k, "");
            if (t != "") {
                n.tag = t;
                break;
            }
        }

        // its picture, in the specification's order: its pixels, its path, the app's icon
        int[] box = {Theme.SIZE["icon_lg"], Theme.SIZE["icon_lg"]};
        foreach (var k in new string[] {"image-data", "image_data"})
            if (n.picture == null && hints.contains (k))
                n.picture = picture_data (hints[k], box);
        var image_path = text_hint (hints, "image-path", "");
        if (image_path == "")
            image_path = text_hint (hints, "image_path", "");
        foreach (var name in new string[] {image_path, icon}) {
            var path = local_path (name);
            if (path == null || Common.lower (path).has_suffix (".svg") || Common.lower (path).has_suffix (".svgz")) {
                if (n.icon == "")
                    n.icon = path == null ? name : FileUtils.test (path, FileTest.IS_REGULAR) ? path : "";
            } else if (n.picture == null) {
                n.picture = picture_file (path, box);
            }
        }
        if (n.picture == null && hints.contains ("icon_data"))
            n.picture = picture_data (hints["icon_data"], box);
        if (n.icon == "" && entry != null) {
            var gicon = entry.get_string ("Icon");
            if (gicon != null && gicon != "")
                n.icon = gicon;
        }
        if (image != null && image != "") {
            var path = local_path (image);
            if (path != null)
                n.preview = picture_file (path, PREVIEW);
        }
        return n;
    }

    // ── HTML's character references ──

    // What the numbers 0x80 to 0x9F stand for (windows-1252, as browsers read them)
    const uint[] WINDOWS = {0x20AC, 0x81, 0x201A, 0x192, 0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160,
                            0x2039, 0x152, 0x8D, 0x17D, 0x8F, 0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022,
                            0x2013, 0x2014, 0x2DC, 0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178};

    HashTable<string, string>? entities = null;   // a name, without its ;, → what it stands for
    HashTable<string, string>? bare = null;       // the old names that need no ;

    void read_entities () {
        entities = new HashTable<string, string> (str_hash, str_equal);
        bare = new HashTable<string, string> (str_hash, str_equal);
        foreach (var item in ENTITIES.replace ("\n", "").split (",")) {
            var colon = item.index_of (":");
            if (colon < 0)
                continue;
            var name = item.substring (0, colon);
            var value = new StringBuilder ();
            foreach (var code in item.substring (colon + 1).split ("+"))
                value.append_unichar ((unichar) uint64.parse (code, 16));
            if (name.has_suffix ("*")) {
                name = name.substring (0, name.length - 1);
                bare[name] = value.str;
            }
            entities[name] = value.str;
        }
    }

    /* What one reference (without its &) stands for. */
    string charref (string s) {
        if (s.has_prefix ("#")) {
            var hex = s.has_prefix ("#x") || s.has_prefix ("#X");
            var digits = s.substring (hex ? 2 : 1);
            if (digits.has_suffix (";"))
                digits = digits.substring (0, digits.length - 1);
            uint64 num = 0;
            for (var i = 0; i < digits.length && num <= 0x10FFFF; i++)
                num = num * (hex ? 16 : 10) + digits[i].xdigit_value ();
            if (num == 0)
                return "\xef\xbf\xbd";   // U+FFFD
            if (num == 0x0d)
                return "\r";
            if (num >= 0x80 && num <= 0x9f)
                return ((unichar) WINDOWS[num - 0x80]).to_string ();
            if ((num >= 0xD800 && num <= 0xDFFF) || num > 0x10FFFF)
                return "\xef\xbf\xbd";
            if ((num >= 0x1 && num <= 0x8) || num == 0xb || (num >= 0xe && num <= 0x1f) || num == 0x7f
                || (num >= 0xfdd0 && num <= 0xfdef) || (num & 0xFFFE) == 0xFFFE)
                return "";
            return ((unichar) num).to_string ();
        }
        if (entities == null)
            read_entities ();
        string? found = s.has_suffix (";") ? entities[s.substring (0, s.length - 1)] : bare[s];
        if (found != null)
            return found;
        // the longest name it starts with (as the standard has it)
        for (var x = s.char_count () - 1; x > 1; x--) {
            var start = s.substring (0, s.index_of_nth_char (x));
            if (bare[start] != null)
                return bare[start] + s.substring (start.length);
        }
        return "&" + s;
    }

    /* Every character reference in s (&amp; &#233; &hellip;), as what it stands for. */
    public string unescape (string s) {
        if (!("&" in s))
            return s;
        var re = compiled (ref charref_re, """&(#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[^\t\n\f <&#;]{1,32};?)""");
        try {
            return re.replace_eval (s, -1, 0, 0, (m, result) => {
                result.append (charref (m.fetch (1)));
                return false;
            });
        } catch (RegexError e) {
            return s;
        }
    }

    // HTML5's named character references: name:code[+code], and name*: one that may also
    // go without its ;
    const string ENTITIES = """
AElig*:C6,AMP*:26,Aacute*:C1,Abreve:102,Acirc*:C2,Acy:410,Afr:1D504,Agrave*:C0,Alpha:391,Amacr:100,And:2A53,
Aogon:104,Aopf:1D538,ApplyFunction:2061,Aring*:C5,Ascr:1D49C,Assign:2254,Atilde*:C3,Auml*:C4,Backslash:2216,
Barv:2AE7,Barwed:2306,Bcy:411,Because:2235,Bernoullis:212C,Beta:392,Bfr:1D505,Bopf:1D539,Breve:2D8,Bscr:212C,
Bumpeq:224E,CHcy:427,COPY*:A9,Cacute:106,Cap:22D2,CapitalDifferentialD:2145,Cayleys:212D,Ccaron:10C,
Ccedil*:C7,Ccirc:108,Cconint:2230,Cdot:10A,Cedilla:B8,CenterDot:B7,Cfr:212D,Chi:3A7,CircleDot:2299,
CircleMinus:2296,CirclePlus:2295,CircleTimes:2297,ClockwiseContourIntegral:2232,CloseCurlyDoubleQuote:201D,
CloseCurlyQuote:2019,Colon:2237,Colone:2A74,Congruent:2261,Conint:222F,ContourIntegral:222E,Copf:2102,
Coproduct:2210,CounterClockwiseContourIntegral:2233,Cross:2A2F,Cscr:1D49E,Cup:22D3,CupCap:224D,DD:2145,
DDotrahd:2911,DJcy:402,DScy:405,DZcy:40F,Dagger:2021,Darr:21A1,Dashv:2AE4,Dcaron:10E,Dcy:414,Del:2207,
Delta:394,Dfr:1D507,DiacriticalAcute:B4,DiacriticalDot:2D9,DiacriticalDoubleAcute:2DD,DiacriticalGrave:60,
DiacriticalTilde:2DC,Diamond:22C4,DifferentialD:2146,Dopf:1D53B,Dot:A8,DotDot:20DC,DotEqual:2250,
DoubleContourIntegral:222F,DoubleDot:A8,DoubleDownArrow:21D3,DoubleLeftArrow:21D0,DoubleLeftRightArrow:21D4,
DoubleLeftTee:2AE4,DoubleLongLeftArrow:27F8,DoubleLongLeftRightArrow:27FA,DoubleLongRightArrow:27F9,
DoubleRightArrow:21D2,DoubleRightTee:22A8,DoubleUpArrow:21D1,DoubleUpDownArrow:21D5,DoubleVerticalBar:2225,
DownArrow:2193,DownArrowBar:2913,DownArrowUpArrow:21F5,DownBreve:311,DownLeftRightVector:2950,
DownLeftTeeVector:295E,DownLeftVector:21BD,DownLeftVectorBar:2956,DownRightTeeVector:295F,
DownRightVector:21C1,DownRightVectorBar:2957,DownTee:22A4,DownTeeArrow:21A7,Downarrow:21D3,Dscr:1D49F,
Dstrok:110,ENG:14A,ETH*:D0,Eacute*:C9,Ecaron:11A,Ecirc*:CA,Ecy:42D,Edot:116,Efr:1D508,Egrave*:C8,Element:2208,
Emacr:112,EmptySmallSquare:25FB,EmptyVerySmallSquare:25AB,Eogon:118,Eopf:1D53C,Epsilon:395,Equal:2A75,
EqualTilde:2242,Equilibrium:21CC,Escr:2130,Esim:2A73,Eta:397,Euml*:CB,Exists:2203,ExponentialE:2147,Fcy:424,
Ffr:1D509,FilledSmallSquare:25FC,FilledVerySmallSquare:25AA,Fopf:1D53D,ForAll:2200,Fouriertrf:2131,Fscr:2131,
GJcy:403,GT*:3E,Gamma:393,Gammad:3DC,Gbreve:11E,Gcedil:122,Gcirc:11C,Gcy:413,Gdot:120,Gfr:1D50A,Gg:22D9,
Gopf:1D53E,GreaterEqual:2265,GreaterEqualLess:22DB,GreaterFullEqual:2267,GreaterGreater:2AA2,GreaterLess:2277,
GreaterSlantEqual:2A7E,GreaterTilde:2273,Gscr:1D4A2,Gt:226B,HARDcy:42A,Hacek:2C7,Hat:5E,Hcirc:124,Hfr:210C,
HilbertSpace:210B,Hopf:210D,HorizontalLine:2500,Hscr:210B,Hstrok:126,HumpDownHump:224E,HumpEqual:224F,
IEcy:415,IJlig:132,IOcy:401,Iacute*:CD,Icirc*:CE,Icy:418,Idot:130,Ifr:2111,Igrave*:CC,Im:2111,Imacr:12A,
ImaginaryI:2148,Implies:21D2,Int:222C,Integral:222B,Intersection:22C2,InvisibleComma:2063,InvisibleTimes:2062,
Iogon:12E,Iopf:1D540,Iota:399,Iscr:2110,Itilde:128,Iukcy:406,Iuml*:CF,Jcirc:134,Jcy:419,Jfr:1D50D,Jopf:1D541,
Jscr:1D4A5,Jsercy:408,Jukcy:404,KHcy:425,KJcy:40C,Kappa:39A,Kcedil:136,Kcy:41A,Kfr:1D50E,Kopf:1D542,
Kscr:1D4A6,LJcy:409,LT*:3C,Lacute:139,Lambda:39B,Lang:27EA,Laplacetrf:2112,Larr:219E,Lcaron:13D,Lcedil:13B,
Lcy:41B,LeftAngleBracket:27E8,LeftArrow:2190,LeftArrowBar:21E4,LeftArrowRightArrow:21C6,LeftCeiling:2308,
LeftDoubleBracket:27E6,LeftDownTeeVector:2961,LeftDownVector:21C3,LeftDownVectorBar:2959,LeftFloor:230A,
LeftRightArrow:2194,LeftRightVector:294E,LeftTee:22A3,LeftTeeArrow:21A4,LeftTeeVector:295A,LeftTriangle:22B2,
LeftTriangleBar:29CF,LeftTriangleEqual:22B4,LeftUpDownVector:2951,LeftUpTeeVector:2960,LeftUpVector:21BF,
LeftUpVectorBar:2958,LeftVector:21BC,LeftVectorBar:2952,Leftarrow:21D0,Leftrightarrow:21D4,
LessEqualGreater:22DA,LessFullEqual:2266,LessGreater:2276,LessLess:2AA1,LessSlantEqual:2A7D,LessTilde:2272,
Lfr:1D50F,Ll:22D8,Lleftarrow:21DA,Lmidot:13F,LongLeftArrow:27F5,LongLeftRightArrow:27F7,LongRightArrow:27F6,
Longleftarrow:27F8,Longleftrightarrow:27FA,Longrightarrow:27F9,Lopf:1D543,LowerLeftArrow:2199,
LowerRightArrow:2198,Lscr:2112,Lsh:21B0,Lstrok:141,Lt:226A,Map:2905,Mcy:41C,MediumSpace:205F,Mellintrf:2133,
Mfr:1D510,MinusPlus:2213,Mopf:1D544,Mscr:2133,Mu:39C,NJcy:40A,Nacute:143,Ncaron:147,Ncedil:145,Ncy:41D,
NegativeMediumSpace:200B,NegativeThickSpace:200B,NegativeThinSpace:200B,NegativeVeryThinSpace:200B,
NestedGreaterGreater:226B,NestedLessLess:226A,NewLine:A,Nfr:1D511,NoBreak:2060,NonBreakingSpace:A0,Nopf:2115,
Not:2AEC,NotCongruent:2262,NotCupCap:226D,NotDoubleVerticalBar:2226,NotElement:2209,NotEqual:2260,
NotEqualTilde:2242+338,NotExists:2204,NotGreater:226F,NotGreaterEqual:2271,NotGreaterFullEqual:2267+338,
NotGreaterGreater:226B+338,NotGreaterLess:2279,NotGreaterSlantEqual:2A7E+338,NotGreaterTilde:2275,
NotHumpDownHump:224E+338,NotHumpEqual:224F+338,NotLeftTriangle:22EA,NotLeftTriangleBar:29CF+338,
NotLeftTriangleEqual:22EC,NotLess:226E,NotLessEqual:2270,NotLessGreater:2278,NotLessLess:226A+338,
NotLessSlantEqual:2A7D+338,NotLessTilde:2274,NotNestedGreaterGreater:2AA2+338,NotNestedLessLess:2AA1+338,
NotPrecedes:2280,NotPrecedesEqual:2AAF+338,NotPrecedesSlantEqual:22E0,NotReverseElement:220C,
NotRightTriangle:22EB,NotRightTriangleBar:29D0+338,NotRightTriangleEqual:22ED,NotSquareSubset:228F+338,
NotSquareSubsetEqual:22E2,NotSquareSuperset:2290+338,NotSquareSupersetEqual:22E3,NotSubset:2282+20D2,
NotSubsetEqual:2288,NotSucceeds:2281,NotSucceedsEqual:2AB0+338,NotSucceedsSlantEqual:22E1,
NotSucceedsTilde:227F+338,NotSuperset:2283+20D2,NotSupersetEqual:2289,NotTilde:2241,NotTildeEqual:2244,
NotTildeFullEqual:2247,NotTildeTilde:2249,NotVerticalBar:2224,Nscr:1D4A9,Ntilde*:D1,Nu:39D,OElig:152,
Oacute*:D3,Ocirc*:D4,Ocy:41E,Odblac:150,Ofr:1D512,Ograve*:D2,Omacr:14C,Omega:3A9,Omicron:39F,Oopf:1D546,
OpenCurlyDoubleQuote:201C,OpenCurlyQuote:2018,Or:2A54,Oscr:1D4AA,Oslash*:D8,Otilde*:D5,Otimes:2A37,Ouml*:D6,
OverBar:203E,OverBrace:23DE,OverBracket:23B4,OverParenthesis:23DC,PartialD:2202,Pcy:41F,Pfr:1D513,Phi:3A6,
Pi:3A0,PlusMinus:B1,Poincareplane:210C,Popf:2119,Pr:2ABB,Precedes:227A,PrecedesEqual:2AAF,
PrecedesSlantEqual:227C,PrecedesTilde:227E,Prime:2033,Product:220F,Proportion:2237,Proportional:221D,
Pscr:1D4AB,Psi:3A8,QUOT*:22,Qfr:1D514,Qopf:211A,Qscr:1D4AC,RBarr:2910,REG*:AE,Racute:154,Rang:27EB,Rarr:21A0,
Rarrtl:2916,Rcaron:158,Rcedil:156,Rcy:420,Re:211C,ReverseElement:220B,ReverseEquilibrium:21CB,
ReverseUpEquilibrium:296F,Rfr:211C,Rho:3A1,RightAngleBracket:27E9,RightArrow:2192,RightArrowBar:21E5,
RightArrowLeftArrow:21C4,RightCeiling:2309,RightDoubleBracket:27E7,RightDownTeeVector:295D,
RightDownVector:21C2,RightDownVectorBar:2955,RightFloor:230B,RightTee:22A2,RightTeeArrow:21A6,
RightTeeVector:295B,RightTriangle:22B3,RightTriangleBar:29D0,RightTriangleEqual:22B5,RightUpDownVector:294F,
RightUpTeeVector:295C,RightUpVector:21BE,RightUpVectorBar:2954,RightVector:21C0,RightVectorBar:2953,
Rightarrow:21D2,Ropf:211D,RoundImplies:2970,Rrightarrow:21DB,Rscr:211B,Rsh:21B1,RuleDelayed:29F4,SHCHcy:429,
SHcy:428,SOFTcy:42C,Sacute:15A,Sc:2ABC,Scaron:160,Scedil:15E,Scirc:15C,Scy:421,Sfr:1D516,ShortDownArrow:2193,
ShortLeftArrow:2190,ShortRightArrow:2192,ShortUpArrow:2191,Sigma:3A3,SmallCircle:2218,Sopf:1D54A,Sqrt:221A,
Square:25A1,SquareIntersection:2293,SquareSubset:228F,SquareSubsetEqual:2291,SquareSuperset:2290,
SquareSupersetEqual:2292,SquareUnion:2294,Sscr:1D4AE,Star:22C6,Sub:22D0,Subset:22D0,SubsetEqual:2286,
Succeeds:227B,SucceedsEqual:2AB0,SucceedsSlantEqual:227D,SucceedsTilde:227F,SuchThat:220B,Sum:2211,Sup:22D1,
Superset:2283,SupersetEqual:2287,Supset:22D1,THORN*:DE,TRADE:2122,TSHcy:40B,TScy:426,Tab:9,Tau:3A4,Tcaron:164,
Tcedil:162,Tcy:422,Tfr:1D517,Therefore:2234,Theta:398,ThickSpace:205F+200A,ThinSpace:2009,Tilde:223C,
TildeEqual:2243,TildeFullEqual:2245,TildeTilde:2248,Topf:1D54B,TripleDot:20DB,Tscr:1D4AF,Tstrok:166,
Uacute*:DA,Uarr:219F,Uarrocir:2949,Ubrcy:40E,Ubreve:16C,Ucirc*:DB,Ucy:423,Udblac:170,Ufr:1D518,Ugrave*:D9,
Umacr:16A,UnderBar:5F,UnderBrace:23DF,UnderBracket:23B5,UnderParenthesis:23DD,Union:22C3,UnionPlus:228E,
Uogon:172,Uopf:1D54C,UpArrow:2191,UpArrowBar:2912,UpArrowDownArrow:21C5,UpDownArrow:2195,UpEquilibrium:296E,
UpTee:22A5,UpTeeArrow:21A5,Uparrow:21D1,Updownarrow:21D5,UpperLeftArrow:2196,UpperRightArrow:2197,Upsi:3D2,
Upsilon:3A5,Uring:16E,Uscr:1D4B0,Utilde:168,Uuml*:DC,VDash:22AB,Vbar:2AEB,Vcy:412,Vdash:22A9,Vdashl:2AE6,
Vee:22C1,Verbar:2016,Vert:2016,VerticalBar:2223,VerticalLine:7C,VerticalSeparator:2758,VerticalTilde:2240,
VeryThinSpace:200A,Vfr:1D519,Vopf:1D54D,Vscr:1D4B1,Vvdash:22AA,Wcirc:174,Wedge:22C0,Wfr:1D51A,Wopf:1D54E,
Wscr:1D4B2,Xfr:1D51B,Xi:39E,Xopf:1D54F,Xscr:1D4B3,YAcy:42F,YIcy:407,YUcy:42E,Yacute*:DD,Ycirc:176,Ycy:42B,
Yfr:1D51C,Yopf:1D550,Yscr:1D4B4,Yuml:178,ZHcy:416,Zacute:179,Zcaron:17D,Zcy:417,Zdot:17B,ZeroWidthSpace:200B,
Zeta:396,Zfr:2128,Zopf:2124,Zscr:1D4B5,aacute*:E1,abreve:103,ac:223E,acE:223E+333,acd:223F,acirc*:E2,
acute*:B4,acy:430,aelig*:E6,af:2061,afr:1D51E,agrave*:E0,alefsym:2135,aleph:2135,alpha:3B1,amacr:101,
amalg:2A3F,amp*:26,and:2227,andand:2A55,andd:2A5C,andslope:2A58,andv:2A5A,ang:2220,ange:29A4,angle:2220,
angmsd:2221,angmsdaa:29A8,angmsdab:29A9,angmsdac:29AA,angmsdad:29AB,angmsdae:29AC,angmsdaf:29AD,angmsdag:29AE,
angmsdah:29AF,angrt:221F,angrtvb:22BE,angrtvbd:299D,angsph:2222,angst:C5,angzarr:237C,aogon:105,aopf:1D552,
ap:2248,apE:2A70,apacir:2A6F,ape:224A,apid:224B,apos:27,approx:2248,approxeq:224A,aring*:E5,ascr:1D4B6,ast:2A,
asymp:2248,asympeq:224D,atilde*:E3,auml*:E4,awconint:2233,awint:2A11,bNot:2AED,backcong:224C,backepsilon:3F6,
backprime:2035,backsim:223D,backsimeq:22CD,barvee:22BD,barwed:2305,barwedge:2305,bbrk:23B5,bbrktbrk:23B6,
bcong:224C,bcy:431,bdquo:201E,becaus:2235,because:2235,bemptyv:29B0,bepsi:3F6,bernou:212C,beta:3B2,beth:2136,
between:226C,bfr:1D51F,bigcap:22C2,bigcirc:25EF,bigcup:22C3,bigodot:2A00,bigoplus:2A01,bigotimes:2A02,
bigsqcup:2A06,bigstar:2605,bigtriangledown:25BD,bigtriangleup:25B3,biguplus:2A04,bigvee:22C1,bigwedge:22C0,
bkarow:290D,blacklozenge:29EB,blacksquare:25AA,blacktriangle:25B4,blacktriangledown:25BE,
blacktriangleleft:25C2,blacktriangleright:25B8,blank:2423,blk12:2592,blk14:2591,blk34:2593,block:2588,
bne:3D+20E5,bnequiv:2261+20E5,bnot:2310,bopf:1D553,bot:22A5,bottom:22A5,bowtie:22C8,boxDL:2557,boxDR:2554,
boxDl:2556,boxDr:2553,boxH:2550,boxHD:2566,boxHU:2569,boxHd:2564,boxHu:2567,boxUL:255D,boxUR:255A,boxUl:255C,
boxUr:2559,boxV:2551,boxVH:256C,boxVL:2563,boxVR:2560,boxVh:256B,boxVl:2562,boxVr:255F,boxbox:29C9,boxdL:2555,
boxdR:2552,boxdl:2510,boxdr:250C,boxh:2500,boxhD:2565,boxhU:2568,boxhd:252C,boxhu:2534,boxminus:229F,
boxplus:229E,boxtimes:22A0,boxuL:255B,boxuR:2558,boxul:2518,boxur:2514,boxv:2502,boxvH:256A,boxvL:2561,
boxvR:255E,boxvh:253C,boxvl:2524,boxvr:251C,bprime:2035,breve:2D8,brvbar*:A6,bscr:1D4B7,bsemi:204F,bsim:223D,
bsime:22CD,bsol:5C,bsolb:29C5,bsolhsub:27C8,bull:2022,bullet:2022,bump:224E,bumpE:2AAE,bumpe:224F,bumpeq:224F,
cacute:107,cap:2229,capand:2A44,capbrcup:2A49,capcap:2A4B,capcup:2A47,capdot:2A40,caps:2229+FE00,caret:2041,
caron:2C7,ccaps:2A4D,ccaron:10D,ccedil*:E7,ccirc:109,ccups:2A4C,ccupssm:2A50,cdot:10B,cedil*:B8,cemptyv:29B2,
cent*:A2,centerdot:B7,cfr:1D520,chcy:447,check:2713,checkmark:2713,chi:3C7,cir:25CB,cirE:29C3,circ:2C6,
circeq:2257,circlearrowleft:21BA,circlearrowright:21BB,circledR:AE,circledS:24C8,circledast:229B,
circledcirc:229A,circleddash:229D,cire:2257,cirfnint:2A10,cirmid:2AEF,cirscir:29C2,clubs:2663,clubsuit:2663,
colon:3A,colone:2254,coloneq:2254,comma:2C,commat:40,comp:2201,compfn:2218,complement:2201,complexes:2102,
cong:2245,congdot:2A6D,conint:222E,copf:1D554,coprod:2210,copy*:A9,copysr:2117,crarr:21B5,cross:2717,
cscr:1D4B8,csub:2ACF,csube:2AD1,csup:2AD0,csupe:2AD2,ctdot:22EF,cudarrl:2938,cudarrr:2935,cuepr:22DE,
cuesc:22DF,cularr:21B6,cularrp:293D,cup:222A,cupbrcap:2A48,cupcap:2A46,cupcup:2A4A,cupdot:228D,cupor:2A45,
cups:222A+FE00,curarr:21B7,curarrm:293C,curlyeqprec:22DE,curlyeqsucc:22DF,curlyvee:22CE,curlywedge:22CF,
curren*:A4,curvearrowleft:21B6,curvearrowright:21B7,cuvee:22CE,cuwed:22CF,cwconint:2232,cwint:2231,
cylcty:232D,dArr:21D3,dHar:2965,dagger:2020,daleth:2138,darr:2193,dash:2010,dashv:22A3,dbkarow:290F,dblac:2DD,
dcaron:10F,dcy:434,dd:2146,ddagger:2021,ddarr:21CA,ddotseq:2A77,deg*:B0,delta:3B4,demptyv:29B1,dfisht:297F,
dfr:1D521,dharl:21C3,dharr:21C2,diam:22C4,diamond:22C4,diamondsuit:2666,diams:2666,die:A8,digamma:3DD,
disin:22F2,div:F7,divide*:F7,divideontimes:22C7,divonx:22C7,djcy:452,dlcorn:231E,dlcrop:230D,dollar:24,
dopf:1D555,dot:2D9,doteq:2250,doteqdot:2251,dotminus:2238,dotplus:2214,dotsquare:22A1,doublebarwedge:2306,
downarrow:2193,downdownarrows:21CA,downharpoonleft:21C3,downharpoonright:21C2,drbkarow:2910,drcorn:231F,
drcrop:230C,dscr:1D4B9,dscy:455,dsol:29F6,dstrok:111,dtdot:22F1,dtri:25BF,dtrif:25BE,duarr:21F5,duhar:296F,
dwangle:29A6,dzcy:45F,dzigrarr:27FF,eDDot:2A77,eDot:2251,eacute*:E9,easter:2A6E,ecaron:11B,ecir:2256,
ecirc*:EA,ecolon:2255,ecy:44D,edot:117,ee:2147,efDot:2252,efr:1D522,eg:2A9A,egrave*:E8,egs:2A96,egsdot:2A98,
el:2A99,elinters:23E7,ell:2113,els:2A95,elsdot:2A97,emacr:113,empty:2205,emptyset:2205,emptyv:2205,
emsp13:2004,emsp14:2005,emsp:2003,eng:14B,ensp:2002,eogon:119,eopf:1D556,epar:22D5,eparsl:29E3,eplus:2A71,
epsi:3B5,epsilon:3B5,epsiv:3F5,eqcirc:2256,eqcolon:2255,eqsim:2242,eqslantgtr:2A96,eqslantless:2A95,equals:3D,
equest:225F,equiv:2261,equivDD:2A78,eqvparsl:29E5,erDot:2253,erarr:2971,escr:212F,esdot:2250,esim:2242,
eta:3B7,eth*:F0,euml*:EB,euro:20AC,excl:21,exist:2203,expectation:2130,exponentiale:2147,fallingdotseq:2252,
fcy:444,female:2640,ffilig:FB03,fflig:FB00,ffllig:FB04,ffr:1D523,filig:FB01,fjlig:66+6A,flat:266D,fllig:FB02,
fltns:25B1,fnof:192,fopf:1D557,forall:2200,fork:22D4,forkv:2AD9,fpartint:2A0D,frac12*:BD,frac13:2153,
frac14*:BC,frac15:2155,frac16:2159,frac18:215B,frac23:2154,frac25:2156,frac34*:BE,frac35:2157,frac38:215C,
frac45:2158,frac56:215A,frac58:215D,frac78:215E,frasl:2044,frown:2322,fscr:1D4BB,gE:2267,gEl:2A8C,gacute:1F5,
gamma:3B3,gammad:3DD,gap:2A86,gbreve:11F,gcirc:11D,gcy:433,gdot:121,ge:2265,gel:22DB,geq:2265,geqq:2267,
geqslant:2A7E,ges:2A7E,gescc:2AA9,gesdot:2A80,gesdoto:2A82,gesdotol:2A84,gesl:22DB+FE00,gesles:2A94,gfr:1D524,
gg:226B,ggg:22D9,gimel:2137,gjcy:453,gl:2277,glE:2A92,gla:2AA5,glj:2AA4,gnE:2269,gnap:2A8A,gnapprox:2A8A,
gne:2A88,gneq:2A88,gneqq:2269,gnsim:22E7,gopf:1D558,grave:60,gscr:210A,gsim:2273,gsime:2A8E,gsiml:2A90,gt*:3E,
gtcc:2AA7,gtcir:2A7A,gtdot:22D7,gtlPar:2995,gtquest:2A7C,gtrapprox:2A86,gtrarr:2978,gtrdot:22D7,
gtreqless:22DB,gtreqqless:2A8C,gtrless:2277,gtrsim:2273,gvertneqq:2269+FE00,gvnE:2269+FE00,hArr:21D4,
hairsp:200A,half:BD,hamilt:210B,hardcy:44A,harr:2194,harrcir:2948,harrw:21AD,hbar:210F,hcirc:125,hearts:2665,
heartsuit:2665,hellip:2026,hercon:22B9,hfr:1D525,hksearow:2925,hkswarow:2926,hoarr:21FF,homtht:223B,
hookleftarrow:21A9,hookrightarrow:21AA,hopf:1D559,horbar:2015,hscr:1D4BD,hslash:210F,hstrok:127,hybull:2043,
hyphen:2010,iacute*:ED,ic:2063,icirc*:EE,icy:438,iecy:435,iexcl*:A1,iff:21D4,ifr:1D526,igrave*:EC,ii:2148,
iiiint:2A0C,iiint:222D,iinfin:29DC,iiota:2129,ijlig:133,imacr:12B,image:2111,imagline:2110,imagpart:2111,
imath:131,imof:22B7,imped:1B5,in:2208,incare:2105,infin:221E,infintie:29DD,inodot:131,int:222B,intcal:22BA,
integers:2124,intercal:22BA,intlarhk:2A17,intprod:2A3C,iocy:451,iogon:12F,iopf:1D55A,iota:3B9,iprod:2A3C,
iquest*:BF,iscr:1D4BE,isin:2208,isinE:22F9,isindot:22F5,isins:22F4,isinsv:22F3,isinv:2208,it:2062,itilde:129,
iukcy:456,iuml*:EF,jcirc:135,jcy:439,jfr:1D527,jmath:237,jopf:1D55B,jscr:1D4BF,jsercy:458,jukcy:454,kappa:3BA,
kappav:3F0,kcedil:137,kcy:43A,kfr:1D528,kgreen:138,khcy:445,kjcy:45C,kopf:1D55C,kscr:1D4C0,lAarr:21DA,
lArr:21D0,lAtail:291B,lBarr:290E,lE:2266,lEg:2A8B,lHar:2962,lacute:13A,laemptyv:29B4,lagran:2112,lambda:3BB,
lang:27E8,langd:2991,langle:27E8,lap:2A85,laquo*:AB,larr:2190,larrb:21E4,larrbfs:291F,larrfs:291D,larrhk:21A9,
larrlp:21AB,larrpl:2939,larrsim:2973,larrtl:21A2,lat:2AAB,latail:2919,late:2AAD,lates:2AAD+FE00,lbarr:290C,
lbbrk:2772,lbrace:7B,lbrack:5B,lbrke:298B,lbrksld:298F,lbrkslu:298D,lcaron:13E,lcedil:13C,lceil:2308,lcub:7B,
lcy:43B,ldca:2936,ldquo:201C,ldquor:201E,ldrdhar:2967,ldrushar:294B,ldsh:21B2,le:2264,leftarrow:2190,
leftarrowtail:21A2,leftharpoondown:21BD,leftharpoonup:21BC,leftleftarrows:21C7,leftrightarrow:2194,
leftrightarrows:21C6,leftrightharpoons:21CB,leftrightsquigarrow:21AD,leftthreetimes:22CB,leg:22DA,leq:2264,
leqq:2266,leqslant:2A7D,les:2A7D,lescc:2AA8,lesdot:2A7F,lesdoto:2A81,lesdotor:2A83,lesg:22DA+FE00,lesges:2A93,
lessapprox:2A85,lessdot:22D6,lesseqgtr:22DA,lesseqqgtr:2A8B,lessgtr:2276,lesssim:2272,lfisht:297C,lfloor:230A,
lfr:1D529,lg:2276,lgE:2A91,lhard:21BD,lharu:21BC,lharul:296A,lhblk:2584,ljcy:459,ll:226A,llarr:21C7,
llcorner:231E,llhard:296B,lltri:25FA,lmidot:140,lmoust:23B0,lmoustache:23B0,lnE:2268,lnap:2A89,lnapprox:2A89,
lne:2A87,lneq:2A87,lneqq:2268,lnsim:22E6,loang:27EC,loarr:21FD,lobrk:27E6,longleftarrow:27F5,
longleftrightarrow:27F7,longmapsto:27FC,longrightarrow:27F6,looparrowleft:21AB,looparrowright:21AC,lopar:2985,
lopf:1D55D,loplus:2A2D,lotimes:2A34,lowast:2217,lowbar:5F,loz:25CA,lozenge:25CA,lozf:29EB,lpar:28,lparlt:2993,
lrarr:21C6,lrcorner:231F,lrhar:21CB,lrhard:296D,lrm:200E,lrtri:22BF,lsaquo:2039,lscr:1D4C1,lsh:21B0,lsim:2272,
lsime:2A8D,lsimg:2A8F,lsqb:5B,lsquo:2018,lsquor:201A,lstrok:142,lt*:3C,ltcc:2AA6,ltcir:2A79,ltdot:22D6,
lthree:22CB,ltimes:22C9,ltlarr:2976,ltquest:2A7B,ltrPar:2996,ltri:25C3,ltrie:22B4,ltrif:25C2,lurdshar:294A,
luruhar:2966,lvertneqq:2268+FE00,lvnE:2268+FE00,mDDot:223A,macr*:AF,male:2642,malt:2720,maltese:2720,map:21A6,
mapsto:21A6,mapstodown:21A7,mapstoleft:21A4,mapstoup:21A5,marker:25AE,mcomma:2A29,mcy:43C,mdash:2014,
measuredangle:2221,mfr:1D52A,mho:2127,micro*:B5,mid:2223,midast:2A,midcir:2AF0,middot*:B7,minus:2212,
minusb:229F,minusd:2238,minusdu:2A2A,mlcp:2ADB,mldr:2026,mnplus:2213,models:22A7,mopf:1D55E,mp:2213,
mscr:1D4C2,mstpos:223E,mu:3BC,multimap:22B8,mumap:22B8,nGg:22D9+338,nGt:226B+20D2,nGtv:226B+338,
nLeftarrow:21CD,nLeftrightarrow:21CE,nLl:22D8+338,nLt:226A+20D2,nLtv:226A+338,nRightarrow:21CF,nVDash:22AF,
nVdash:22AE,nabla:2207,nacute:144,nang:2220+20D2,nap:2249,napE:2A70+338,napid:224B+338,napos:149,napprox:2249,
natur:266E,natural:266E,naturals:2115,nbsp*:A0,nbump:224E+338,nbumpe:224F+338,ncap:2A43,ncaron:148,ncedil:146,
ncong:2247,ncongdot:2A6D+338,ncup:2A42,ncy:43D,ndash:2013,ne:2260,neArr:21D7,nearhk:2924,nearr:2197,
nearrow:2197,nedot:2250+338,nequiv:2262,nesear:2928,nesim:2242+338,nexist:2204,nexists:2204,nfr:1D52B,
ngE:2267+338,nge:2271,ngeq:2271,ngeqq:2267+338,ngeqslant:2A7E+338,nges:2A7E+338,ngsim:2275,ngt:226F,ngtr:226F,
nhArr:21CE,nharr:21AE,nhpar:2AF2,ni:220B,nis:22FC,nisd:22FA,niv:220B,njcy:45A,nlArr:21CD,nlE:2266+338,
nlarr:219A,nldr:2025,nle:2270,nleftarrow:219A,nleftrightarrow:21AE,nleq:2270,nleqq:2266+338,
nleqslant:2A7D+338,nles:2A7D+338,nless:226E,nlsim:2274,nlt:226E,nltri:22EA,nltrie:22EC,nmid:2224,nopf:1D55F,
not*:AC,notin:2209,notinE:22F9+338,notindot:22F5+338,notinva:2209,notinvb:22F7,notinvc:22F6,notni:220C,
notniva:220C,notnivb:22FE,notnivc:22FD,npar:2226,nparallel:2226,nparsl:2AFD+20E5,npart:2202+338,npolint:2A14,
npr:2280,nprcue:22E0,npre:2AAF+338,nprec:2280,npreceq:2AAF+338,nrArr:21CF,nrarr:219B,nrarrc:2933+338,
nrarrw:219D+338,nrightarrow:219B,nrtri:22EB,nrtrie:22ED,nsc:2281,nsccue:22E1,nsce:2AB0+338,nscr:1D4C3,
nshortmid:2224,nshortparallel:2226,nsim:2241,nsime:2244,nsimeq:2244,nsmid:2224,nspar:2226,nsqsube:22E2,
nsqsupe:22E3,nsub:2284,nsubE:2AC5+338,nsube:2288,nsubset:2282+20D2,nsubseteq:2288,nsubseteqq:2AC5+338,
nsucc:2281,nsucceq:2AB0+338,nsup:2285,nsupE:2AC6+338,nsupe:2289,nsupset:2283+20D2,nsupseteq:2289,
nsupseteqq:2AC6+338,ntgl:2279,ntilde*:F1,ntlg:2278,ntriangleleft:22EA,ntrianglelefteq:22EC,
ntriangleright:22EB,ntrianglerighteq:22ED,nu:3BD,num:23,numero:2116,numsp:2007,nvDash:22AD,nvHarr:2904,
nvap:224D+20D2,nvdash:22AC,nvge:2265+20D2,nvgt:3E+20D2,nvinfin:29DE,nvlArr:2902,nvle:2264+20D2,nvlt:3C+20D2,
nvltrie:22B4+20D2,nvrArr:2903,nvrtrie:22B5+20D2,nvsim:223C+20D2,nwArr:21D6,nwarhk:2923,nwarr:2196,
nwarrow:2196,nwnear:2927,oS:24C8,oacute*:F3,oast:229B,ocir:229A,ocirc*:F4,ocy:43E,odash:229D,odblac:151,
odiv:2A38,odot:2299,odsold:29BC,oelig:153,ofcir:29BF,ofr:1D52C,ogon:2DB,ograve*:F2,ogt:29C1,ohbar:29B5,
ohm:3A9,oint:222E,olarr:21BA,olcir:29BE,olcross:29BB,oline:203E,olt:29C0,omacr:14D,omega:3C9,omicron:3BF,
omid:29B6,ominus:2296,oopf:1D560,opar:29B7,operp:29B9,oplus:2295,or:2228,orarr:21BB,ord:2A5D,order:2134,
orderof:2134,ordf*:AA,ordm*:BA,origof:22B6,oror:2A56,orslope:2A57,orv:2A5B,oscr:2134,oslash*:F8,osol:2298,
otilde*:F5,otimes:2297,otimesas:2A36,ouml*:F6,ovbar:233D,par:2225,para*:B6,parallel:2225,parsim:2AF3,
parsl:2AFD,part:2202,pcy:43F,percnt:25,period:2E,permil:2030,perp:22A5,pertenk:2031,pfr:1D52D,phi:3C6,
phiv:3D5,phmmat:2133,phone:260E,pi:3C0,pitchfork:22D4,piv:3D6,planck:210F,planckh:210E,plankv:210F,plus:2B,
plusacir:2A23,plusb:229E,pluscir:2A22,plusdo:2214,plusdu:2A25,pluse:2A72,plusmn*:B1,plussim:2A26,plustwo:2A27,
pm:B1,pointint:2A15,popf:1D561,pound*:A3,pr:227A,prE:2AB3,prap:2AB7,prcue:227C,pre:2AAF,prec:227A,
precapprox:2AB7,preccurlyeq:227C,preceq:2AAF,precnapprox:2AB9,precneqq:2AB5,precnsim:22E8,precsim:227E,
prime:2032,primes:2119,prnE:2AB5,prnap:2AB9,prnsim:22E8,prod:220F,profalar:232E,profline:2312,profsurf:2313,
prop:221D,propto:221D,prsim:227E,prurel:22B0,pscr:1D4C5,psi:3C8,puncsp:2008,qfr:1D52E,qint:2A0C,qopf:1D562,
qprime:2057,qscr:1D4C6,quaternions:210D,quatint:2A16,quest:3F,questeq:225F,quot*:22,rAarr:21DB,rArr:21D2,
rAtail:291C,rBarr:290F,rHar:2964,race:223D+331,racute:155,radic:221A,raemptyv:29B3,rang:27E9,rangd:2992,
range:29A5,rangle:27E9,raquo*:BB,rarr:2192,rarrap:2975,rarrb:21E5,rarrbfs:2920,rarrc:2933,rarrfs:291E,
rarrhk:21AA,rarrlp:21AC,rarrpl:2945,rarrsim:2974,rarrtl:21A3,rarrw:219D,ratail:291A,ratio:2236,rationals:211A,
rbarr:290D,rbbrk:2773,rbrace:7D,rbrack:5D,rbrke:298C,rbrksld:298E,rbrkslu:2990,rcaron:159,rcedil:157,
rceil:2309,rcub:7D,rcy:440,rdca:2937,rdldhar:2969,rdquo:201D,rdquor:201D,rdsh:21B3,real:211C,realine:211B,
realpart:211C,reals:211D,rect:25AD,reg*:AE,rfisht:297D,rfloor:230B,rfr:1D52F,rhard:21C1,rharu:21C0,
rharul:296C,rho:3C1,rhov:3F1,rightarrow:2192,rightarrowtail:21A3,rightharpoondown:21C1,rightharpoonup:21C0,
rightleftarrows:21C4,rightleftharpoons:21CC,rightrightarrows:21C9,rightsquigarrow:219D,rightthreetimes:22CC,
ring:2DA,risingdotseq:2253,rlarr:21C4,rlhar:21CC,rlm:200F,rmoust:23B1,rmoustache:23B1,rnmid:2AEE,roang:27ED,
roarr:21FE,robrk:27E7,ropar:2986,ropf:1D563,roplus:2A2E,rotimes:2A35,rpar:29,rpargt:2994,rppolint:2A12,
rrarr:21C9,rsaquo:203A,rscr:1D4C7,rsh:21B1,rsqb:5D,rsquo:2019,rsquor:2019,rthree:22CC,rtimes:22CA,rtri:25B9,
rtrie:22B5,rtrif:25B8,rtriltri:29CE,ruluhar:2968,rx:211E,sacute:15B,sbquo:201A,sc:227B,scE:2AB4,scap:2AB8,
scaron:161,sccue:227D,sce:2AB0,scedil:15F,scirc:15D,scnE:2AB6,scnap:2ABA,scnsim:22E9,scpolint:2A13,scsim:227F,
scy:441,sdot:22C5,sdotb:22A1,sdote:2A66,seArr:21D8,searhk:2925,searr:2198,searrow:2198,sect*:A7,semi:3B,
seswar:2929,setminus:2216,setmn:2216,sext:2736,sfr:1D530,sfrown:2322,sharp:266F,shchcy:449,shcy:448,
shortmid:2223,shortparallel:2225,shy*:AD,sigma:3C3,sigmaf:3C2,sigmav:3C2,sim:223C,simdot:2A6A,sime:2243,
simeq:2243,simg:2A9E,simgE:2AA0,siml:2A9D,simlE:2A9F,simne:2246,simplus:2A24,simrarr:2972,slarr:2190,
smallsetminus:2216,smashp:2A33,smeparsl:29E4,smid:2223,smile:2323,smt:2AAA,smte:2AAC,smtes:2AAC+FE00,
softcy:44C,sol:2F,solb:29C4,solbar:233F,sopf:1D564,spades:2660,spadesuit:2660,spar:2225,sqcap:2293,
sqcaps:2293+FE00,sqcup:2294,sqcups:2294+FE00,sqsub:228F,sqsube:2291,sqsubset:228F,sqsubseteq:2291,sqsup:2290,
sqsupe:2292,sqsupset:2290,sqsupseteq:2292,squ:25A1,square:25A1,squarf:25AA,squf:25AA,srarr:2192,sscr:1D4C8,
ssetmn:2216,ssmile:2323,sstarf:22C6,star:2606,starf:2605,straightepsilon:3F5,straightphi:3D5,strns:AF,
sub:2282,subE:2AC5,subdot:2ABD,sube:2286,subedot:2AC3,submult:2AC1,subnE:2ACB,subne:228A,subplus:2ABF,
subrarr:2979,subset:2282,subseteq:2286,subseteqq:2AC5,subsetneq:228A,subsetneqq:2ACB,subsim:2AC7,subsub:2AD5,
subsup:2AD3,succ:227B,succapprox:2AB8,succcurlyeq:227D,succeq:2AB0,succnapprox:2ABA,succneqq:2AB6,
succnsim:22E9,succsim:227F,sum:2211,sung:266A,sup1*:B9,sup2*:B2,sup3*:B3,sup:2283,supE:2AC6,supdot:2ABE,
supdsub:2AD8,supe:2287,supedot:2AC4,suphsol:27C9,suphsub:2AD7,suplarr:297B,supmult:2AC2,supnE:2ACC,supne:228B,
supplus:2AC0,supset:2283,supseteq:2287,supseteqq:2AC6,supsetneq:228B,supsetneqq:2ACC,supsim:2AC8,supsub:2AD4,
supsup:2AD6,swArr:21D9,swarhk:2926,swarr:2199,swarrow:2199,swnwar:292A,szlig*:DF,target:2316,tau:3C4,
tbrk:23B4,tcaron:165,tcedil:163,tcy:442,tdot:20DB,telrec:2315,tfr:1D531,there4:2234,therefore:2234,theta:3B8,
thetasym:3D1,thetav:3D1,thickapprox:2248,thicksim:223C,thinsp:2009,thkap:2248,thksim:223C,thorn*:FE,tilde:2DC,
times*:D7,timesb:22A0,timesbar:2A31,timesd:2A30,tint:222D,toea:2928,top:22A4,topbot:2336,topcir:2AF1,
topf:1D565,topfork:2ADA,tosa:2929,tprime:2034,trade:2122,triangle:25B5,triangledown:25BF,triangleleft:25C3,
trianglelefteq:22B4,triangleq:225C,triangleright:25B9,trianglerighteq:22B5,tridot:25EC,trie:225C,
triminus:2A3A,triplus:2A39,trisb:29CD,tritime:2A3B,trpezium:23E2,tscr:1D4C9,tscy:446,tshcy:45B,tstrok:167,
twixt:226C,twoheadleftarrow:219E,twoheadrightarrow:21A0,uArr:21D1,uHar:2963,uacute*:FA,uarr:2191,ubrcy:45E,
ubreve:16D,ucirc*:FB,ucy:443,udarr:21C5,udblac:171,udhar:296E,ufisht:297E,ufr:1D532,ugrave*:F9,uharl:21BF,
uharr:21BE,uhblk:2580,ulcorn:231C,ulcorner:231C,ulcrop:230F,ultri:25F8,umacr:16B,uml*:A8,uogon:173,uopf:1D566,
uparrow:2191,updownarrow:2195,upharpoonleft:21BF,upharpoonright:21BE,uplus:228E,upsi:3C5,upsih:3D2,
upsilon:3C5,upuparrows:21C8,urcorn:231D,urcorner:231D,urcrop:230E,uring:16F,urtri:25F9,uscr:1D4CA,utdot:22F0,
utilde:169,utri:25B5,utrif:25B4,uuarr:21C8,uuml*:FC,uwangle:29A7,vArr:21D5,vBar:2AE8,vBarv:2AE9,vDash:22A8,
vangrt:299C,varepsilon:3F5,varkappa:3F0,varnothing:2205,varphi:3D5,varpi:3D6,varpropto:221D,varr:2195,
varrho:3F1,varsigma:3C2,varsubsetneq:228A+FE00,varsubsetneqq:2ACB+FE00,varsupsetneq:228B+FE00,
varsupsetneqq:2ACC+FE00,vartheta:3D1,vartriangleleft:22B2,vartriangleright:22B3,vcy:432,vdash:22A2,vee:2228,
veebar:22BB,veeeq:225A,vellip:22EE,verbar:7C,vert:7C,vfr:1D533,vltri:22B2,vnsub:2282+20D2,vnsup:2283+20D2,
vopf:1D567,vprop:221D,vrtri:22B3,vscr:1D4CB,vsubnE:2ACB+FE00,vsubne:228A+FE00,vsupnE:2ACC+FE00,
vsupne:228B+FE00,vzigzag:299A,wcirc:175,wedbar:2A5F,wedge:2227,wedgeq:2259,weierp:2118,wfr:1D534,wopf:1D568,
wp:2118,wr:2240,wreath:2240,wscr:1D4CC,xcap:22C2,xcirc:25EF,xcup:22C3,xdtri:25BD,xfr:1D535,xhArr:27FA,
xharr:27F7,xi:3BE,xlArr:27F8,xlarr:27F5,xmap:27FC,xnis:22FB,xodot:2A00,xopf:1D569,xoplus:2A01,xotime:2A02,
xrArr:27F9,xrarr:27F6,xscr:1D4CD,xsqcup:2A06,xuplus:2A04,xutri:25B3,xvee:22C1,xwedge:22C0,yacute*:FD,yacy:44F,
ycirc:177,ycy:44B,yen*:A5,yfr:1D536,yicy:457,yopf:1D56A,yscr:1D4CE,yucy:44E,yuml*:FF,zacute:17A,zcaron:17E,
zcy:437,zdot:17C,zeetrf:2128,zeta:3B6,zfr:1D537,zhcy:436,zigrarr:21DD,zopf:1D56B,zscr:1D4CF,zwj:200D,
zwnj:200C,""";
}
