/* TOML 1.0, read into json-glib: rice.toml, the themes and every other .toml hyppuccin
 * reads. Tables are Json.Objects (their keys in the file's order), arrays Json.Arrays,
 * strings strings, integers int64, floats double (inf and nan too), booleans booleans;
 * a date or a time is its text, as written ("1979-05-27T07:32:00Z"). An error is what's
 * wrong and where, "Invalid value (at line 3, column 7)"; said () puts it plainly. What
 * can't be held is an error too, never a wrong value: an integer past int64, a NUL in
 * text (\u0000), and lists and tables more than DEEPEST deep.
 *
 *   Toml.parse (text)    a document's text → its table (a Json.Node holding an object)
 *   Toml.load (path)     the same for a file; GLib.FileError when it can't be read
 *   Toml.said (e, name)  what went wrong, for people: "rice.toml, line 3: …."
 *   Toml.mistake (e)     the same without the file's name: "line 3: …" */
namespace Toml {
    public errordomain Error {
        PARSE
    }

    public Json.Node parse (string text) throws Toml.Error {
        return new Parser (text.data).document ();
    }

    public Json.Node load (string path) throws GLib.Error {
        uint8[] data;
        FileUtils.get_data (path, out data);
        return new Parser (data).document ();
    }

    const int DEEPEST = 100;   // each level is a call within a call: without an end, the stack runs out

    // the parser's words → plain ones, by how its message starts (DESIGN.md → Words)
    const string[] PLAIN = {
        "Invalid value", "a value TOML can't read (text needs quotes)",
        "Invalid statement", "a line TOML can't read",
        "Expected newline or end of document after a statement", "more after a value, on the same line",
        "Expected '=' after a key in a key/value pair", "a name without = and a value",
        "Expected ']' at the end of a table declaration", "a [section] without its ]",
        "Expected ']]' at the end of an array declaration", "a [[section]] without its ]]",
        "Unclosed array", "a list without its ]",
        "Unclosed inline table", "a { … } without its }",
        "Unterminated string", "text without its closing quote",
        "Unescaped '\\' in a string", "a \\ in text (write \\\\ for one)",
        "Invalid hex value", "an escape that isn't a character",
        "Escaped character is not a Unicode scalar value", "an escape that isn't a character",
        "Integer out of range", "a number too big for TOML",
        "Nested too deeply", "lists and tables more than 100 deep",
        "Invalid date or datetime", "a date that isn't one",
        "Invalid initial character for a key part", "a name with a character names can't have",
        "Cannot overwrite a value", "a value set twice",
        "Found invalid character '\\n'", "text without its closing quote",   // the line ended first
        "Illegal character '\\n'", "text without its closing quote",
        "Found invalid character ", "a character that can't be there: ",
        "Illegal character ", "a character that can't be there: ",
        "Expected ", "no closing "
    };

    /* "('fruit', 'apple')", a key as a message names it → "fruit.apple". */
    string dotted (string key) {
        var parts = new StringBuilder ();
        try {
            MatchInfo m;
            for (var ok = new Regex ("'((?:[^'\\\\]|\\\\.)*)'|\"((?:[^\"\\\\]|\\\\.)*)\"").match (key, 0, out m); ok;
                 ok = m.next ()) {
                if (parts.len > 0)
                    parts.append_c ('.');
                var one = m.fetch (1);
                parts.append (one != null && one != "" ? one : m.fetch (2) ?? "");
            }
        } catch (RegexError e) {
            GLib.error ("toml: %s", e.message);   // a typo here
        }
        return parts.len > 0 ? parts.str : key;
    }

    /* What the parser's message `what` says, in plain words. */
    string plain (string what) {
        string[] named = {"Cannot declare ", " twice", "Cannot redefine namespace ", "",
                          "Cannot mutate immutable namespace ", "", "Duplicate inline table key ", ""};
        for (var i = 0; i < named.length; i += 2) {
            if (what.has_prefix (named[i]) && what.has_suffix (named[i + 1])) {
                var key = dotted (what.substring (named[i].length, what.length - named[i].length - named[i + 1].length));
                if (i == 4)
                    return "more for %s, which was given whole already".printf (key);
                return (i == 6 ? "%s appears twice" : "[%s] appears twice").printf (key);
            }
        }
        for (var i = 0; i + 1 < PLAIN.length; i += 2) {
            if (what == PLAIN[i])
                return PLAIN[i + 1];
            if (PLAIN[i].has_suffix (" ") && what.has_prefix (PLAIN[i]))   // a character or a quote follows
                return PLAIN[i + 1] + what.substring (PLAIN[i].length);
        }
        return what.length > 1 && what[1].islower () ? what.get_char (0).tolower ().to_string () + what.substring (1) : what;
    }

    /* What went wrong reading a TOML file, for people: where, and what's wrong, in plain
     * words. "rice.toml, line 3: a value TOML can't read (text needs quotes)." e: what
     * load () or parse () threw; name: the file as people know it; path: where it is, to
     * find the line of a byte that isn't UTF-8. The caller says what to do next. */
    public string said (GLib.Error e, string name, string? path = null) {
        if (!(e is Toml.Error)) {   // it couldn't be read: GLib's words end with the reason
            var msg = e.message;
            var colon = msg.last_index_of (": ");
            var why = colon >= 0 ? msg.substring (colon + 2) : msg;
            if (why.length > 1 && why[1].islower ())
                why = why.get_char (0).tolower ().to_string () + why.substring (1);
            return "couldn't read %s (%s).".printf (name, why);
        }
        var m = mistake (e, path);
        return (m.has_prefix ("line ") || m.has_prefix ("at the end:") ? "%s, %s." : "%s: %s.").printf (name, m);
    }

    /* A Toml.Error's mistake, where it is first: "line 3: a value TOML can't read (text
     * needs quotes)", "at the end: a list without its ]", or what it is alone. */
    public string mistake (GLib.Error e, string? path = null) {
        var msg = e.message;
        MatchInfo m;
        try {
            if (new Regex ("^(.*) \\(at line (\\d+), column \\d+\\)$", RegexCompileFlags.DOTALL).match (msg, 0, out m))
                return "line %s: %s".printf (m.fetch (2), plain (m.fetch (1)));
            if (new Regex ("^(.*) \\(at end of document\\)$", RegexCompileFlags.DOTALL).match (msg, 0, out m))
                return "at the end: %s".printf (plain (m.fetch (1)));
            if (new Regex ("^'utf-8' codec can't decode bytes? (?:0x[0-9a-f]+ )?in position (\\d+)").match (msg, 0, out m)) {
                var at = int.parse (m.fetch (1));
                uint8[] data = {};
                if (path != null) {
                    try {
                        FileUtils.get_data (path, out data);
                    } catch (FileError fe) {
                    }
                }
                var line = 1;
                for (var i = 0; i < at && i < data.length; i++)
                    if (data[i] == '\n')
                        line++;
                return data.length > at ? "line %d: a character that isn't UTF-8".printf (line) : "a character that isn't UTF-8";
            }
        } catch (RegexError re) {
            GLib.error ("toml: %s", re.message);   // a typo here
        }
        return plain (msg);
    }

    const int FROZEN = 1;          // an inline table or array: nothing may add to it
    const int EXPLICIT_NEST = 2;   // a table made by its header or a dotted key: no header may make it again

    /* What's been declared, by key path (array items share one). */
    class FlagNode : Object {
        public int flags = 0;
        public int recursive = 0;
        public HashTable<string, FlagNode> nested = new HashTable<string, FlagNode> (str_hash, str_equal);
    }

    class Pending : Object {
        public string[] key;
        public int flag;

        public Pending (string[] key, int flag) {
            this.key = key;
            this.flag = flag;
        }
    }

    class Flags : Object {
        HashTable<string, FlagNode> top = new HashTable<string, FlagNode> (str_hash, str_equal);
        GenericArray<Pending> pending = new GenericArray<Pending> ();

        public void add_pending (string[] key, int flag) {
            pending.add (new Pending (key, flag));
        }

        public void finalize_pending () {
            foreach (var p in pending)
                set (p.key, p.flag, false);
            pending = new GenericArray<Pending> ();
        }

        public void unset_all (string[] key) {
            unowned HashTable<string, FlagNode> cont = top;
            for (var i = 0; i < key.length - 1; i++) {
                unowned FlagNode? node = cont[key[i]];
                if (node == null)
                    return;
                cont = node.nested;
            }
            cont.remove (key[key.length - 1]);
        }

        public new void set (string[] key, int flag, bool recursive) {
            unowned HashTable<string, FlagNode> cont = top;
            for (var i = 0; i < key.length - 1; i++) {
                if (!cont.contains (key[i]))
                    cont[key[i]] = new FlagNode ();
                cont = cont[key[i]].nested;
            }
            var stem = key[key.length - 1];
            if (!cont.contains (stem))
                cont[stem] = new FlagNode ();
            unowned FlagNode node = cont[stem];
            if (recursive)
                node.recursive |= flag;
            else
                node.flags |= flag;
        }

        public bool is_ (string[] key, int flag) {
            if (key.length == 0)
                return false;   // the document's root has none
            unowned HashTable<string, FlagNode> cont = top;
            for (var i = 0; i < key.length - 1; i++) {
                unowned FlagNode? node = cont[key[i]];
                if (node == null)
                    return false;
                if ((node.recursive & flag) != 0)
                    return true;
                cont = node.nested;
            }
            unowned FlagNode? stem = cont[key[key.length - 1]];
            return stem != null && ((stem.flags | stem.recursive) & flag) != 0;
        }
    }

    string[] slice (string[] a, int from, int to) {
        string[] out_ = {};
        for (var i = from; i < to; i++)
            out_ += a[i];
        return out_;
    }

    string[] join (string[] a, string[] b) {
        string[] out_ = {};
        foreach (var s in a)
            out_ += s;
        foreach (var s in b)
            out_ += s;
        return out_;
    }

    /* A string in quotes, what doesn't print as an escape: 'a', "it's", 'a\n'. Messages name
     * keys and text so, and so does a template that writes a list. */
    public string py_repr (string text) {
        var s = text.make_valid ();   // half a letter at the end would read past it
        var quote = s.contains ("'") && !s.contains ("\"") ? '"' : '\'';
        var b = new StringBuilder ();
        b.append_c (quote);
        int i = 0;
        unichar c;
        while (s.get_next_char (ref i, out c)) {
            if (c == quote || c == '\\') {
                b.append_c ('\\');
                b.append_unichar (c);
            } else if (c == '\t') {
                b.append ("\\t");
            } else if (c == '\n') {
                b.append ("\\n");
            } else if (c == '\r') {
                b.append ("\\r");
            } else if (c < ' ' || c == 0x7f) {
                b.append_printf ("\\x%02x", c);
            } else if (c < 0x7f || printable (c)) {
                b.append_unichar (c);
            } else if (c <= 0xff) {
                b.append_printf ("\\x%02x", c);
            } else if (c <= 0xffff) {
                b.append_printf ("\\u%04x", c);
            } else {
                b.append_printf ("\\U%08x", c);
            }
        }
        b.append_c (quote);
        return b.str;
    }

    /* The one ASCII character a message names, in quotes: '\n', '\x01'. */
    string char_repr (int c) {
        if (c == '\t')
            return "'\\t'";
        if (c == '\n')
            return "'\\n'";
        if (c == '\r')
            return "'\\r'";
        if (c < 32 || c >= 127)
            return "'\\x%02x'".printf (c);
        return py_repr (((char) c).to_string ());
    }

    bool printable (unichar c) {
        switch (c.type ()) {
        case UnicodeType.CONTROL:
        case UnicodeType.FORMAT:
        case UnicodeType.SURROGATE:
        case UnicodeType.PRIVATE_USE:
        case UnicodeType.UNASSIGNED:
        case UnicodeType.LINE_SEPARATOR:
        case UnicodeType.PARAGRAPH_SEPARATOR:
        case UnicodeType.SPACE_SEPARATOR:
            return false;
        default:
            return true;
        }
    }

    /* A key as messages name it: ('a', 'b'), ('a',), (). */
    string key_repr (string[] key) {
        string[] parts = {};
        foreach (var k in key)
            parts += py_repr (k);
        return "(" + string.joinv (", ", parts) + (key.length == 1 ? ",)" : ")");
    }

    bool bare (int c) {
        return ('a' <= c <= 'z') || ('A' <= c <= 'Z') || ('0' <= c <= '9') || c == '-' || c == '_';
    }

    bool digit (int c) {
        return '0' <= c <= '9';
    }

    bool hex (int c) {
        return digit (c) || ('a' <= c <= 'f') || ('A' <= c <= 'F');
    }

    /* ASCII control characters a string or a comment may not hold (a tab may be in any;
     * a newline only in a multi-line string). */
    bool illegal (int c, bool multiline) {
        if (c == '\t' || (multiline && c == '\n'))
            return false;
        return (0 <= c < 32) || c == 127;
    }

    bool container (Json.Node node) {
        var t = node.get_node_type ();
        return t == Json.NodeType.OBJECT || t == Json.NodeType.ARRAY;
    }

    Json.Node object_node (Json.Object o) {
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (o);
        return node;
    }

    /* The table at key, made on the way; the last item of an array
     * of tables. null where a value is in the way. */
    Json.Object? nest (Json.Object root, string[] key, bool access_lists = true) {
        Json.Object cont = root;
        foreach (var k in key) {
            if (!cont.has_member (k))
                cont.set_object_member (k, new Json.Object ());
            Json.Node node = cont.get_member (k);
            if (access_lists && node.get_node_type () == Json.NodeType.ARRAY) {
                var items = node.get_array ();
                if (items.get_length () == 0)
                    return null;
                node = items.get_element (items.get_length () - 1);
            }
            if (node.get_node_type () != Json.NodeType.OBJECT)
                return null;
            cont = node.get_object ();
        }
        return cont;
    }

    bool append_nest_to_list (Json.Object root, string[] key) {
        var cont = nest (root, slice (key, 0, key.length - 1));
        if (cont == null)
            return false;
        var last = key[key.length - 1];
        if (cont.has_member (last)) {
            var node = cont.get_member (last);
            if (node.get_node_type () != Json.NodeType.ARRAY)
                return false;
            node.get_array ().add_object_element (new Json.Object ());
        } else {
            var items = new Json.Array ();
            items.add_object_element (new Json.Object ());
            cont.set_array_member (last, items);
        }
        return true;
    }

    /* The parser, on the UTF-8 bytes. Positions are bytes; the column a message names
     * counts characters. */
    class Parser : Object {
        uint8[] src;     // the text, each "\r\n" made "\n", then a NUL
        int n;
        uint8[] given;   // the bytes as given, checked as UTF-8 first
        string[] header = {};
        int depth = 0;   // how many names and lists what's being read is inside

        public Parser (uint8[] data) {
            given = data;
            src = new uint8[data.length + 1];
            var j = 0;
            for (var i = 0; i < data.length; i++) {
                if (data[i] == '\r' && i + 1 < data.length && data[i + 1] == '\n')
                    continue;
                src[j++] = data[i];
            }
            src[j] = 0;
            n = j;
        }

        int at (int pos) {
            return 0 <= pos < n ? (int) src[pos] : -1;
        }

        bool starts (int pos, string s) {
            for (var i = 0; i < s.length; i++)
                if (at (pos + i) != s[i])
                    return false;
            return true;
        }

        int find (string s, int pos) {
            for (var i = pos; i + s.length <= n; i++)
                if (starts (i, s))
                    return i;
            return -1;
        }

        string sub (int a, int b) {
            var s = new StringBuilder.sized (b - a + 1);
            s.append_len (((string) src).offset (a), b - a);
            return s.str;
        }

        /* The length in bytes of the character at pos (1 past the end). */
        int char_len (int pos) {
            var c = at (pos);
            return c < 0xc0 ? 1 : c < 0xe0 ? 2 : c < 0xf0 ? 3 : 4;
        }

        Toml.Error fail (string msg, int pos) {
            if (pos >= n)
                return new Toml.Error.PARSE ("%s (at end of document)", msg);
            int line = 1, start = 0;
            for (var i = 0; i < pos; i++) {
                if (src[i] == '\n') {
                    line++;
                    start = i + 1;
                }
            }
            var col = 1;
            for (var i = start; i < pos; i++)
                if ((src[i] & 0xc0) != 0x80)
                    col++;
            return new Toml.Error.PARSE ("%s (at line %d, column %d)", msg, line, col);
        }

        /* Stops at bytes that aren't UTF-8, saying where the first is. */
        void check_utf8 () throws Toml.Error {
            var d = given;
            var i = 0;
            while (i < d.length) {
                var b = d[i];
                if (b < 0x80) {
                    i++;
                    continue;
                }
                if (b < 0xc2 || b > 0xf4)
                    throw decode_error (i, i + 1, "invalid start byte");
                var need = b < 0xe0 ? 1 : b < 0xf0 ? 2 : 3;
                uint8 lo = b == 0xe0 ? 0xa0 : b == 0xf0 ? 0x90 : 0x80;
                uint8 hi = b == 0xed ? 0x9f : b == 0xf4 ? 0x8f : 0xbf;
                for (var k = 1; k <= need; k++) {
                    if (i + k >= d.length)
                        throw decode_error (i, d.length, "unexpected end of data");
                    var c = d[i + k];
                    if (k == 1 ? (c < lo || c > hi) : (c < 0x80 || c > 0xbf))
                        throw decode_error (i, i + k, "invalid continuation byte");
                }
                i += need + 1;
            }
        }

        Toml.Error decode_error (int start, int end, string why) {
            if (end - start == 1)
                return new Toml.Error.PARSE ("'utf-8' codec can't decode byte 0x%02x in position %d: %s",
                                             given[start], start, why);
            return new Toml.Error.PARSE ("'utf-8' codec can't decode bytes in position %d-%d: %s", start, end - 1, why);
        }

        int skip_ws (int pos) {
            while (at (pos) == ' ' || at (pos) == '\t')
                pos++;
            return pos;
        }

        int skip_ws_nl (int pos) {
            while (at (pos) == ' ' || at (pos) == '\t' || at (pos) == '\n')
                pos++;
            return pos;
        }

        int skip_until (int pos, string expect, bool multiline, bool error_on_eof) throws Toml.Error {
            var end = find (expect, pos);
            if (end < 0) {
                end = n;
                if (error_on_eof)
                    throw fail ("Expected " + py_repr (expect), end);
            }
            for (var i = pos; i < end; i++)
                if (illegal (src[i], multiline))
                    throw fail ("Found invalid character " + char_repr (src[i]), i);
            return end;
        }

        int skip_comment (int pos) throws Toml.Error {
            if (at (pos) == '#')
                return skip_until (pos + 1, "\n", false, false);
            return pos;
        }

        int skip_comments_and_array_ws (int pos) throws Toml.Error {
            while (true) {
                var before = pos;
                pos = skip_ws_nl (pos);
                pos = skip_comment (pos);
                if (pos == before)
                    return pos;
            }
        }

        public Json.Node document () throws Toml.Error {
            check_utf8 ();
            var root = new Json.Object ();
            var flags = new Flags ();
            var pos = 0;
            while (true) {   // one statement (a line, mostly) at a time
                pos = skip_ws (pos);
                var c = at (pos);
                if (c < 0)
                    break;
                if (c == '\n') {
                    pos++;
                    continue;
                }
                if (bare (c) || c == '"' || c == '\'') {
                    pos = key_value_rule (pos, root, flags);
                    pos = skip_ws (pos);
                } else if (c == '[') {
                    flags.finalize_pending ();
                    pos = at (pos + 1) == '[' ? create_list_rule (pos, root, flags) : create_dict_rule (pos, root, flags);
                    pos = skip_ws (pos);
                } else if (c != '#') {
                    throw fail ("Invalid statement", pos);
                }
                pos = skip_comment (pos);
                c = at (pos);
                if (c < 0)
                    break;
                if (c != '\n')
                    throw fail ("Expected newline or end of document after a statement", pos);
                pos++;
            }
            return object_node (root);
        }

        int create_dict_rule (int pos, Json.Object root, Flags flags) throws Toml.Error {
            depth = 0;
            pos = skip_ws (pos + 1);
            string[] key;
            pos = parse_key (pos, out key);
            if (flags.is_ (key, EXPLICIT_NEST) || flags.is_ (key, FROZEN))
                throw fail ("Cannot declare %s twice".printf (key_repr (key)), pos);
            flags.set (key, EXPLICIT_NEST, false);
            if (nest (root, key) == null)
                throw fail ("Cannot overwrite a value", pos);
            if (at (pos) != ']')
                throw fail ("Expected ']' at the end of a table declaration", pos);
            header = key;
            return pos + 1;
        }

        int create_list_rule (int pos, Json.Object root, Flags flags) throws Toml.Error {
            depth = 0;
            pos = skip_ws (pos + 2);
            string[] key;
            pos = parse_key (pos, out key);
            if (flags.is_ (key, FROZEN))
                throw fail ("Cannot mutate immutable namespace %s".printf (key_repr (key)), pos);
            flags.unset_all (key);              // a new item: its namespace is free again…
            flags.set (key, EXPLICIT_NEST, false);   // …but not for a [table] of the same name
            if (!append_nest_to_list (root, key))
                throw fail ("Cannot overwrite a value", pos);
            if (!starts (pos, "]]"))
                throw fail ("Expected ']]' at the end of an array declaration", pos);
            header = key;
            return pos + 2;
        }

        int key_value_rule (int pos, Json.Object root, Flags flags) throws Toml.Error {
            string[] key;
            Json.Node value;
            depth = header.length;
            pos = parse_key_value_pair (pos, out key, out value);
            var stem = key[key.length - 1];
            var parent = join (header, slice (key, 0, key.length - 1));
            for (var i = 1; i < key.length; i++) {
                var cont_key = join (header, slice (key, 0, i));
                if (flags.is_ (cont_key, EXPLICIT_NEST))   // a dotted key may not reopen a table
                    throw fail ("Cannot redefine namespace %s".printf (key_repr (cont_key)), pos);
                flags.add_pending (cont_key, EXPLICIT_NEST);   // nor may a later header or dotted key
            }
            if (flags.is_ (parent, FROZEN))
                throw fail ("Cannot mutate immutable namespace %s".printf (key_repr (parent)), pos);
            var table = nest (root, parent);
            if (table == null || table.has_member (stem))
                throw fail ("Cannot overwrite a value", pos);
            if (container (value))   // inline tables and arrays can't be added to
                flags.set (join (header, key), FROZEN, true);
            table.set_member (stem, value);
            return pos;
        }

        int parse_key_value_pair (int pos, out string[] key, out Json.Node value) throws Toml.Error {
            pos = parse_key (pos, out key);
            if (at (pos) != '=')
                throw fail ("Expected '=' after a key in a key/value pair", pos);
            pos = skip_ws (pos + 1);
            depth += key.length;
            pos = parse_value (pos, out value);
            depth -= key.length;
            return pos;
        }

        int parse_key (int pos, out string[] key) throws Toml.Error {
            string part;
            string[] parts = {};
            pos = parse_key_part (pos, out part);
            parts += part;
            if (depth + parts.length > DEEPEST)
                throw fail ("Nested too deeply", pos);
            pos = skip_ws (pos);
            while (at (pos) == '.') {
                pos = skip_ws (pos + 1);
                pos = parse_key_part (pos, out part);
                parts += part;
                if (depth + parts.length > DEEPEST)
                    throw fail ("Nested too deeply", pos);
                pos = skip_ws (pos);
            }
            key = parts;
            return pos;
        }

        int parse_key_part (int pos, out string part) throws Toml.Error {
            var c = at (pos);
            part = "";
            if (bare (c)) {
                var start = pos;
                while (bare (at (pos)))
                    pos++;
                part = sub (start, pos);
                return pos;
            }
            if (c == '\'')
                return parse_literal_str (pos, out part);
            if (c == '"')
                return parse_basic_str (pos + 1, false, out part);
            throw fail ("Invalid initial character for a key part", pos);
        }

        int parse_array (int pos, out Json.Node node) throws Toml.Error {
            var items = new Json.Array ();
            node = new Json.Node (Json.NodeType.ARRAY);
            node.set_array (items);
            pos = skip_comments_and_array_ws (pos + 1);
            if (at (pos) == ']')
                return pos + 1;
            while (true) {
                Json.Node value;
                pos = parse_value (pos, out value);
                items.add_element (value);
                pos = skip_comments_and_array_ws (pos);
                var c = at (pos);
                if (c == ']')
                    return pos + 1;
                if (c != ',')
                    throw fail ("Unclosed array", pos);
                pos = skip_comments_and_array_ws (pos + 1);
                if (at (pos) == ']')
                    return pos + 1;
            }
        }

        int parse_inline_table (int pos, out Json.Node node) throws Toml.Error {
            var table = new Json.Object ();
            var flags = new Flags ();
            node = object_node (table);
            pos = skip_ws (pos + 1);
            if (at (pos) == '}')
                return pos + 1;
            while (true) {
                string[] key;
                Json.Node value;
                pos = parse_key_value_pair (pos, out key, out value);
                var stem = key[key.length - 1];
                if (flags.is_ (key, FROZEN))
                    throw fail ("Cannot mutate immutable namespace %s".printf (key_repr (key)), pos);
                var inner = nest (table, slice (key, 0, key.length - 1), false);
                if (inner == null)
                    throw fail ("Cannot overwrite a value", pos);
                if (inner.has_member (stem))
                    throw fail ("Duplicate inline table key %s".printf (py_repr (stem)), pos);
                inner.set_member (stem, value);
                pos = skip_ws (pos);
                var c = at (pos);
                if (c == '}')
                    return pos + 1;
                if (c != ',')
                    throw fail ("Unclosed inline table", pos);
                if (container (value))
                    flags.set (key, FROZEN, true);
                pos = skip_ws (pos + 1);
            }
        }

        int parse_escape (int pos, bool multiline, StringBuilder result) throws Toml.Error {
            var c = at (pos + 1);
            pos += 1 + char_len (pos + 1);   // the backslash and the character after it
            if (multiline && (c == ' ' || c == '\t' || c == '\n')) {
                // a line-ending backslash: whitespace up to the next text goes
                if (c != '\n') {
                    pos = skip_ws (pos);
                    if (at (pos) < 0)
                        return pos;
                    if (at (pos) != '\n')
                        throw fail ("Unescaped '\\' in a string", pos);
                    pos++;
                }
                return skip_ws_nl (pos);
            }
            switch (c) {
            case 'u':
                return parse_hex_char (pos, 4, result);
            case 'U':
                return parse_hex_char (pos, 8, result);
            case 'b':
                result.append_c ('\b');
                return pos;
            case 't':
                result.append_c ('\t');
                return pos;
            case 'n':
                result.append_c ('\n');
                return pos;
            case 'f':
                result.append_c ('\f');
                return pos;
            case 'r':
                result.append_c ('\r');
                return pos;
            case '"':
                result.append_c ('"');
                return pos;
            case '\\':
                result.append_c ('\\');
                return pos;
            default:
                throw fail ("Unescaped '\\' in a string", pos);
            }
        }

        int parse_hex_char (int pos, int len, StringBuilder result) throws Toml.Error {
            uint64 code = 0;
            for (var i = 0; i < len; i++) {
                var c = at (pos + i);
                if (!hex (c))
                    throw fail ("Invalid hex value", pos);
                code = code * 16 + (digit (c) ? c - '0' : (c | 0x20) - 'a' + 10);
            }
            pos += len;
            if (!(code <= 55295 || (57344 <= code <= 1114111)))
                throw fail ("Escaped character is not a Unicode scalar value", pos);
            if (code == 0)   // a string would end there, its rest lost
                throw fail ("Found invalid character '\\x00'", pos);
            result.append_unichar ((unichar) code);
            return pos;
        }

        int parse_literal_str (int pos, out string result) throws Toml.Error {
            var start = pos + 1;
            var line_end = find ("\n", start);
            if (line_end >= 0 && find ("'", start) < 0)   // no quote closes it: the mistake is on its own line
                throw fail ("Found invalid character '\\n'", line_end);
            pos = skip_until (start, "'", false, true);
            result = sub (start, pos);
            return pos + 1;
        }

        int parse_multiline_str (int pos, bool literal, out string result) throws Toml.Error {
            pos += 3;
            if (at (pos) == '\n')   // a newline right after the quotes isn't part of it
                pos++;
            char delim;
            if (literal) {
                delim = '\'';
                var end = skip_until (pos, "'''", true, true);
                result = sub (pos, end);
                pos = end + 3;
            } else {
                delim = '"';
                pos = parse_basic_str (pos, true, out result);
            }
            // up to two more quotes: the end was 4 or 5 of them, not just 3
            if (at (pos) != delim)
                return pos;
            pos++;
            if (at (pos) != delim) {
                result += delim.to_string ();
                return pos;
            }
            result += delim.to_string () + delim.to_string ();
            return pos + 1;
        }

        /* pos: just after the opening quote(s). */
        int parse_basic_str (int pos, bool multiline, out string result) throws Toml.Error {
            var b = new StringBuilder ();
            var start = pos;
            while (true) {
                var c = at (pos);
                if (c < 0)
                    throw fail ("Unterminated string", pos);
                if (c == '"') {
                    if (!multiline) {
                        b.append_len (((string) src).offset (start), pos - start);
                        result = b.str;
                        return pos + 1;
                    }
                    if (starts (pos, "\"\"\"")) {
                        b.append_len (((string) src).offset (start), pos - start);
                        result = b.str;
                        return pos + 3;
                    }
                    pos++;
                    continue;
                }
                if (c == '\\') {
                    b.append_len (((string) src).offset (start), pos - start);
                    pos = parse_escape (pos, multiline, b);
                    start = pos;
                    continue;
                }
                if (illegal (c, multiline))
                    throw fail ("Illegal character " + char_repr (c), pos);
                pos++;
            }
        }

        int parse_value (int pos, out Json.Node node) throws Toml.Error {
            var c = at (pos);
            node = new Json.Node (Json.NodeType.VALUE);
            string text;
            if (c == '"') {
                pos = starts (pos, "\"\"\"") ? parse_multiline_str (pos, false, out text)
                                             : parse_basic_str (pos + 1, false, out text);
                node.set_string (text);
                return pos;
            }
            if (c == '\'') {
                pos = starts (pos, "'''") ? parse_multiline_str (pos, true, out text) : parse_literal_str (pos, out text);
                node.set_string (text);
                return pos;
            }
            if (c == 't' && starts (pos, "true")) {
                node.set_boolean (true);
                return pos + 4;
            }
            if (c == 'f' && starts (pos, "false")) {
                node.set_boolean (false);
                return pos + 5;
            }
            if (c == '[') {
                if (++depth > DEEPEST)
                    throw fail ("Nested too deeply", pos);
                pos = parse_array (pos, out node);
                depth--;
                return pos;
            }
            if (c == '{')
                return parse_inline_table (pos, out node);
            bool valid;
            var end = match_datetime (pos, out valid);
            if (end > 0) {
                if (!valid)
                    throw fail ("Invalid date or datetime", pos);
                node.set_string (sub (pos, end));
                return end;
            }
            end = match_time (pos);
            if (end > 0) {
                node.set_string (sub (pos, end));
                return end;
            }
            bool is_float;
            end = match_number (pos, out is_float);
            if (end > 0) {
                var digits = sub (pos, end).replace ("_", "");
                if (is_float) {
                    node.set_double (double.parse (digits));
                } else {
                    int64 v;
                    if (!integer (digits, out v))
                        throw fail ("Integer out of range", pos);
                    node.set_int (v);
                }
                return end;
            }
            foreach (var special in new string[] {"inf", "nan", "+inf", "+nan", "-inf", "-nan"}) {
                if (starts (pos, special)) {
                    var v = special.has_suffix ("inf") ? double.INFINITY : double.NAN;
                    node.set_double (special[0] == '-' ? -v : v);
                    return pos + special.length;
                }
            }
            throw fail ("Invalid value", pos);
        }

        /* An integer as TOML writes it (no underscores left): 42, -17, 0xff, 0o755, 0b1101. */
        bool integer (string digits, out int64 v) {
            v = 0;
            var s = digits;
            var negative = s[0] == '-';
            if (s[0] == '-' || s[0] == '+')
                s = s.substring (1);
            uint64 b = 10;
            if (s.has_prefix ("0x") || s.has_prefix ("0o") || s.has_prefix ("0b")) {
                b = s[1] == 'x' ? 16 : s[1] == 'o' ? 8 : 2;
                s = s.substring (2);
            }
            uint64 u = 0;
            for (var i = 0; i < s.length; i++) {
                var c = s[i];
                uint64 d = digit (c) ? c - '0' : (c | 0x20) - 'a' + 10;
                if (u > (uint64.MAX - d) / b)
                    return false;
                u = u * b + d;
            }
            if (negative) {
                if (u > (uint64) int64.MAX + 1)
                    return false;
                v = u == (uint64) int64.MAX + 1 ? int64.MIN : -(int64) u;
            } else {
                if (u > int64.MAX)
                    return false;
                v = (int64) u;
            }
            return true;
        }

        /* A number at pos → where it ends (0 or less: there's none); is_float when it
         * has a fraction or an exponent. */
        int match_number (int pos, out bool is_float) {
            is_float = false;
            if (at (pos) == '0') {
                var kind = at (pos + 1);
                if (kind == 'x' || kind == 'b' || kind == 'o') {
                    var end = run (pos + 2, kind);
                    if (end > pos + 2)
                        return end;
                }
            }
            var i = pos;
            if (at (i) == '+' || at (i) == '-')
                i++;
            if (at (i) == '0')
                i++;
            else if ('1' <= at (i) <= '9')
                i = run (i, 'd');
            else
                return -1;
            var whole = i;
            if (at (i) == '.' && digit (at (i + 1)))
                i = run (i + 1, 'd');
            if (at (i) == 'e' || at (i) == 'E') {
                var j = i + 1;
                if (at (j) == '+' || at (j) == '-')
                    j++;
                if (digit (at (j)))
                    i = run (j, 'd');
            }
            is_float = i > whole;
            return i;
        }

        /* Digits of a kind (x, o, b, d) from pos, single underscores between them → the end. */
        int run (int pos, int kind) {
            if (!of_kind (at (pos), kind))
                return pos;
            pos++;
            while (true) {
                if (of_kind (at (pos), kind))
                    pos++;
                else if (at (pos) == '_' && of_kind (at (pos + 1), kind))
                    pos += 2;
                else
                    return pos;
            }
        }

        bool of_kind (int c, int kind) {
            switch (kind) {
            case 'x':
                return hex (c);
            case 'o':
                return '0' <= c <= '7';
            case 'b':
                return c == '0' || c == '1';
            default:
                return digit (c);
            }
        }

        int two (int pos) {
            return (at (pos) - '0') * 10 + at (pos + 1) - '0';
        }

        /* A time: HH:MM:SS, then .fraction → its end, or -1. */
        int match_time (int pos) {
            var h0 = at (pos);
            if (!((h0 == '0' || h0 == '1') && digit (at (pos + 1))) && !(h0 == '2' && '0' <= at (pos + 1) <= '3'))
                return -1;
            if (at (pos + 2) != ':' || !('0' <= at (pos + 3) <= '5') || !digit (at (pos + 4)))
                return -1;
            if (at (pos + 5) != ':' || !('0' <= at (pos + 6) <= '5') || !digit (at (pos + 7)))
                return -1;
            var i = pos + 8;
            if (at (i) == '.' && digit (at (i + 1))) {
                i += 2;
                while (digit (at (i)))
                    i++;
            }
            return i;
        }

        /* A date or date-time → its end, or -1; valid: a real day (no 30 February). */
        int match_datetime (int pos, out bool valid) {
            valid = false;
            for (var i = 0; i < 4; i++)
                if (!digit (at (pos + i)))
                    return -1;
            if (at (pos + 4) != '-' || at (pos + 7) != '-')
                return -1;
            var m0 = at (pos + 5);
            var m1 = at (pos + 6);
            if (!((m0 == '0' && '1' <= m1 <= '9') || (m0 == '1' && '0' <= m1 <= '2')))
                return -1;
            var d0 = at (pos + 8);
            var d1 = at (pos + 9);
            if (!((d0 == '0' && '1' <= d1 <= '9') || ((d0 == '1' || d0 == '2') && digit (d1))
                  || (d0 == '3' && (d1 == '0' || d1 == '1'))))
                return -1;
            var year = (at (pos) - '0') * 1000 + (at (pos + 1) - '0') * 100 + two (pos + 2);
            var month = two (pos + 5);
            var day = two (pos + 8);
            valid = year >= 1 && day <= Date.get_days_in_month ((DateMonth) month, (DateYear) year);
            var end = pos + 10;
            var t = at (end);
            if (t != 'T' && t != 't' && t != ' ')
                return end;
            var tend = match_time (end + 1);
            if (tend < 0)
                return end;
            var z = at (tend);
            if (z == 'Z' || z == 'z')
                return tend + 1;
            if (z == '+' || z == '-') {
                var o0 = at (tend + 1);
                var o1 = at (tend + 2);
                if ((((o0 == '0' || o0 == '1') && digit (o1)) || (o0 == '2' && '0' <= o1 <= '3'))
                    && at (tend + 3) == ':' && '0' <= at (tend + 4) <= '5' && digit (at (tend + 5)))
                    return tend + 6;
            }
            return tend;
        }
    }
}
