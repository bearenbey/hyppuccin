/* bin/emoji writes desktop/emoji.txt, the emoji menu's list, from Unicode's own data:
 * every emoji of emoji-test.txt, with its keywords from CLDR's English annotations.
 * The help below says how to run it. */
namespace Emoji {
    public const string HELP = """emoji writes the emoji menu's list (desktop/emoji.txt) from Unicode's own data.

  emoji EMOJI_TEST ANNOTATIONS DERIVED LICENCE   write it from these four files
  emoji --help                                   this text

The four files:
  EMOJI_TEST   https://www.unicode.org/Public/emoji/latest/emoji-test.txt
  ANNOTATIONS  common/annotations/en.xml from CLDR's latest release
               (github.com/unicode-org/cldr)
  DERIVED      common/annotationsDerived/en.xml from the same release
  LICENCE      https://www.unicode.org/license.txt, which heads the list

Every emoji of emoji-test.txt goes in, with its keywords from CLDR's English
annotations. One line per emoji, split by tabs: the emoji, its group, subgroup and
name, then its keywords joined by " | ". Run it when a new emoji version is out and
the emoji font (noto-fonts-emoji) draws it, then ./test.""";

    public string OUT () {
        return Common.root () + "/desktop/emoji.txt";
    }

    // ── Text, as the list is written ──

    /* White space: Unicode's, and the separators 0x1c to 0x1f and 0x85. */
    bool is_space (unichar c) {
        return c.isspace () || (c >= 0x1c && c <= 0x1f) || c == 0x85;
    }

    /* s without the white space at both ends, or (left = false) only at its end. */
    string stripped (string s, bool left = true) {
        int i = 0, first = -1, last = 0;
        unichar c;
        while (true) {
            var at = i;
            if (!s.get_next_char (ref i, out c))
                break;
            if (!is_space (c)) {
                if (first < 0)
                    first = at;
                last = i;
            }
        }
        if (first < 0)
            return "";
        if (!left)
            first = 0;
        return s.substring (first, last - first);
    }

    /* The lines of s, without their ends: \n, \r, \r\n, and Unicode's other ones. */
    string[] split_lines (string s) {
        string[] out_lines = {};
        int start = 0, i = 0;
        unichar c;
        while (i < s.length) {
            var at = i;
            s.get_next_char (ref i, out c);
            if (c == '\n' || c == '\r' || c == 0x0b || c == 0x0c || (c >= 0x1c && c <= 0x1e) || c == 0x85
                    || c == 0x2028 || c == 0x2029) {
                out_lines += s.substring (start, at - start);
                if (c == '\r' && i < s.length && s[i] == '\n')
                    i++;
                start = i;
            }
        }
        if (start < s.length)
            out_lines += s.substring (start);
        return out_lines;
    }

    /* A text file's text, which must be UTF-8. */
    string read_utf8 (string path) throws Error {
        string text;
        FileUtils.get_contents (path, out text);
        if (!text.validate ())
            throw new ConvertError.ILLEGAL_SEQUENCE ("%s isn't UTF-8 text", path);
        return text;
    }

    // ── CLDR's annotations ──

    class Annotations : Object {
        public HashTable<string, GenericArray<string>> keywords =
            new HashTable<string, GenericArray<string>> (str_hash, str_equal);
        int taken = 0;   // annotations with keywords in the file being read
        string? cp;
        string? type;
        StringBuilder? text;
        int depth = 0;       // elements open inside the annotation
        bool past = false;   // its first child has started: its text has ended

        /* Take a file's keywords in. One that doesn't read, or has none, is an error that
         * names it. */
        public void read (string path) throws Error {
            string data;
            FileUtils.get_contents (path, out data);
            taken = 0;
            MarkupParser parser = {start, end, on_text, null, null};
            var ctx = new MarkupParseContext (parser, MarkupParseFlags.TREAT_CDATA_AS_TEXT, this, null);
            try {
                ctx.parse (data, data.length);
                ctx.end_parse ();
            } catch (MarkupError e) {
                throw new MarkupError.PARSE ("%s: %s", path, e.message);
            }
            if (taken == 0)
                throw new MarkupError.EMPTY ("no keywords in %s. Is it CLDR's en.xml?", path);
        }

        void start (MarkupParseContext ctx, string name, string[] names, string[] values) throws MarkupError {
            if (text != null) {
                depth++;
                past = true;
                return;
            }
            if (name != "annotation")
                return;
            cp = type = null;
            for (var i = 0; i < names.length; i++) {
                if (names[i] == "cp")
                    cp = values[i];
                else if (names[i] == "type")
                    type = values[i];
            }
            text = new StringBuilder ();
            depth = 0;
            past = false;
        }

        void on_text (MarkupParseContext ctx, string t, size_t len) throws MarkupError {
            if (text != null && !past)
                text.append_len (t, (ssize_t) len);
        }

        void end (MarkupParseContext ctx, string name) throws MarkupError {
            if (text == null)
                return;
            if (depth > 0) {
                depth--;
                return;
            }
            var said = text.str;
            text = null;
            depth = 0;
            if (type == "tts" || said == "")
                return;
            taken++;
            if (!keywords.contains (cp ?? "")) {
                var keys = new GenericArray<string> ();
                foreach (var k in said.split ("|")) {
                    var w = stripped (k);
                    if (w != "")
                        keys.add (w);
                }
                keywords[cp ?? ""] = keys;
            }
        }
    }

    // ── The list ──

    int main (string[] args) {
        if (args.length == 2 && (args[1] == "-h" || args[1] == "--help")) {
            stdout.printf ("%s\n", HELP);
            return 0;
        }
        if (args.length != 5) {
            stderr.printf ("usage: emoji EMOJI_TEST ANNOTATIONS DERIVED LICENCE (see emoji --help)\n");
            return 2;
        }
        var test = args[1];
        var notes = new Annotations ();
        string text, licence;
        try {
            notes.read (args[2]);
            notes.read (args[3]);
            text = read_utf8 (test);
        } catch (Error e) {
            stderr.printf ("emoji: %s\n", e.message);
            return 1;
        }
        Regex version_re, group_re, sub_re, row_re;
        try {
            version_re = new Regex ("# Version: (\\S+)", RegexCompileFlags.ANCHORED);
            group_re = new Regex ("# group: (.+)", RegexCompileFlags.ANCHORED);
            sub_re = new Regex ("# subgroup: (.+)", RegexCompileFlags.ANCHORED);
            row_re = new Regex ("[0-9A-F ]+;\\s*fully-qualified\\s*#\\s*(\\S+)\\s+E\\d+\\.\\d+\\s+(.+)",
                                RegexCompileFlags.ANCHORED);
        } catch (RegexError e) {
            assert_not_reached ();
        }
        string version = "?", group = "", sub = "";
        var rows = new GenericArray<string> ();
        MatchInfo m;
        foreach (var line in split_lines (text)) {
            if (version_re.match (line, 0, out m)) {
                version = m.fetch (1);
            } else if (group_re.match (line, 0, out m)) {
                group = stripped (m.fetch (1));
            } else if (sub_re.match (line, 0, out m)) {
                sub = stripped (m.fetch (1));
            } else if (row_re.match (line, 0, out m)) {
                var e = m.fetch (1);
                var name = stripped (m.fetch (2));
                var keys = notes.keywords[e];
                if (keys == null || keys.length == 0)
                    keys = notes.keywords[e.replace ("\uFE0F", "")];
                string[] words = {};
                if (keys != null)
                    foreach (var k in keys)
                        words += k;
                rows.add (string.joinv ("\t", {e, group, sub, name, string.joinv (" | ", words)}));
            }
        }
        if (rows.length < 3000) {   // a wrong file, not a smaller emoji set
            stderr.printf ("emoji: only %u emoji in %s. Is it emoji-test.txt?\n", rows.length, Common.tidy_path (test));
            return 1;
        }
        try {
            licence = read_utf8 (args[4]);
        } catch (Error e) {
            stderr.printf ("emoji: %s\n", e.message);
            return 1;
        }
        var out_text = new StringBuilder ();
        out_text.append ("# The emoji menu's list (desktop/menus.vala): Emoji %s, with keywords\n".printf (version));
        out_text.append ("# from CLDR's English annotations. Written by bin/emoji: don't edit it by hand.\n");
        out_text.append ("#\n");
        foreach (var t in split_lines (stripped (licence)))
            out_text.append (stripped ("# " + t, false) + "\n");
        foreach (var row in rows)
            out_text.append (row + "\n");
        try {   // whole, or not at all: the list there stays until then
            FileUtils.set_contents_full (OUT (), out_text.str, -1, FileSetContentsFlags.CONSISTENT, 0644);
        } catch (FileError e) {
            stderr.printf ("emoji: couldn't write %s: %s\n", OUT (), e.message);
            return 1;
        }
        stdout.printf ("Wrote %u emoji (Emoji %s) to %s\n", rows.length, version, OUT ());
        return 0;
    }
}
