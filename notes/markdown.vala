/* markdown.vala — Markdown's styles for every line of a Text, as hyppuccin's Neovim
 * draws them (nvim/lua/hyppuccin/highlights.lua, the treesitter groups its Markdown
 * queries give): headings 1–6 accent, magenta, teal, green, yellow, red, all bold;
 * strong bright and bold; emphasis no style at all (there's no italic); strikethrough
 * comment and struck through; a quote subtle with its > markers cyan; a link teal with
 * its URL overlay and underlined (bare URLs too); inline code green; a code block fg, its
 * language teal, and what's in it in that language's colours (code.vala); list markers accent; task boxes green when checked, overlay when
 * not; rules, table pipes and backslash escapes cyan; a table's header accent and bold;
 * front matter magenta. A file of code has no Markdown in it: all of it is read as its
 * language (lang).
 *
 * Blocks carry on from line to line: a fenced code block (``` or ~~~) runs until its
 * closing fence, so a # inside one isn't a heading; a paragraph's strong or code can run
 * over a line end; a quote takes in the lines that carry on its paragraph. After an
 * edit it reads again only from the last line before it where no block was open (no
 * paragraph, list, quote, code block or table) to the first one after it where none is
 * open again, before or after: what lies beyond reads as it did. The whole text is read
 * as it was when that can't be told (front matter at the top), so the styles are always
 * a full read's (notes-core-test checks that, edit by edit).
 *
 * Styles are Tui.Styles by colour role; what isn't marked up gets no span (the text's
 * own colour, fg). */
namespace Notes {

    /* A styled stretch of a line: bytes start to end. */
    public struct Span {
        public int start;
        public int end;
        public Tui.Style style;
    }

    /* What a line is, as Markdown reads it. */
    public enum LineKind {
        TEXT,          // a paragraph's line (or nothing at all)
        BLANK,
        HEADING,       // an ATX heading, or a setext heading's text or underline
        CODE,          // a code block's line, its fences included
        LIST,          // a list item's first line
        RULE,          // a thematic break
        TABLE,         // a table's header, delimiter row or row
        FRONT_MATTER   // the --- block at the top
    }

    // Styles as small codes: a colour role and three attributes
    const uint16 BOLD = 1 << 5;
    const uint16 UNDERLINE = 1 << 6;
    const uint16 STRIKE = 1 << 7;
    const uint16 FG_MASK = 0x1f;

    // the roles, by code (0: none, the text's own)
    const string[] ROLES = {"", "fg", "accent", "magenta", "teal", "green", "yellow", "red", "bright", "comment",
                            "subtle", "overlay", "cyan", "yellow_hi", "red_hi"};
    const uint16 FG = 1;
    const uint16 ACCENT = 2;
    const uint16 MAGENTA = 3;
    const uint16 TEAL = 4;
    const uint16 GREEN = 5;
    const uint16 YELLOW = 6;
    const uint16 RED = 7;
    const uint16 BRIGHT = 8;
    const uint16 COMMENT = 9;
    const uint16 SUBTLE = 10;
    const uint16 OVERLAY = 11;
    const uint16 CYAN = 12;
    const uint16 YELLOW_HI = 13;
    const uint16 RED_HI = 14;

    // code's styles (code.vala)
    const uint16 KEYWORD = MAGENTA;
    const uint16 STRING = GREEN;
    const uint16 CHARACTER = TEAL;
    const uint16 NUMBER = YELLOW_HI;
    const uint16 CONSTANT = YELLOW_HI;
    const uint16 CONSTANT_BUILTIN = YELLOW_HI | BOLD;   // true, null
    const uint16 FUNCTION = ACCENT;
    const uint16 BUILTIN = CYAN;
    const uint16 MACRO = RED_HI;
    const uint16 SELF = RED_HI;          // @variable.builtin: this, self
    const uint16 TYPE = YELLOW;
    const uint16 PROPERTY = TEAL;
    const uint16 ATTRIBUTE = YELLOW_HI;
    const uint16 OPERATOR = CYAN;
    const uint16 BRACKETS = SUBTLE;
    const uint16 DELIMITER = OVERLAY;
    const uint16 REGEX = CYAN;
    const uint16 TAG = ACCENT;
    const uint16 TAG_ATTRIBUTE = YELLOW;
    const uint16 ADDED = GREEN;
    const uint16 REMOVED = RED;

    /* The groups Notes draws, as highlights.lua names them, and each one's style. */
    public const string[] GROUPS = {"@markup.heading.1", "@markup.heading.2", "@markup.heading.3",
                                    "@markup.heading.4", "@markup.heading.5", "@markup.heading.6",
                                    "@markup.heading", "@markup.strong", "@markup.italic",
                                    "@markup.strikethrough", "@markup.quote", "@markup.link",
                                    "@markup.link.label", "@markup.link.url", "@markup.raw",
                                    "@markup.raw.block", "@markup.list", "@markup.list.checked",
                                    "@markup.list.unchecked", "@punctuation.special", "@label",
                                    "@string.escape", "@keyword.directive",
                                    "@keyword", "@string", "@character", "@number", "@constant",
                                    "@constant.builtin", "@boolean", "@function", "@function.builtin",
                                    "@function.macro", "@variable.builtin", "@type", "@property", "@attribute",
                                    "@operator", "@punctuation.bracket", "@punctuation.delimiter",
                                    "@string.regexp", "@comment", "@tag", "@tag.attribute", "@tag.delimiter",
                                    "@diff.plus", "@diff.minus"};
    const uint16[] GROUP_CODES = {ACCENT | BOLD, MAGENTA | BOLD, TEAL | BOLD, GREEN | BOLD, YELLOW | BOLD, RED | BOLD,
                                  ACCENT | BOLD, BRIGHT | BOLD, 0, COMMENT | STRIKE, SUBTLE, TEAL, TEAL,
                                  OVERLAY | UNDERLINE, GREEN, FG, ACCENT, GREEN, OVERLAY, CYAN, TEAL, CYAN, MAGENTA,
                                  KEYWORD, STRING, CHARACTER, NUMBER, CONSTANT, CONSTANT_BUILTIN, CONSTANT_BUILTIN,
                                  FUNCTION, BUILTIN, MACRO, SELF, TYPE, PROPERTY, ATTRIBUTE, OPERATOR, BRACKETS,
                                  DELIMITER, REGEX, COMMENT, TAG, TAG_ATTRIBUTE, DELIMITER, ADDED, REMOVED};

    // the headings' codes are GROUP_CODES[level - 1]
    const uint16 TABLE_HEAD = ACCENT | BOLD;
    const uint16 STRONG = BRIGHT | BOLD;
    const uint16 EMPHASIS = 0;          // @markup.italic is cleared: no style
    const uint16 STRUCK = COMMENT | STRIKE;
    const uint16 QUOTE = SUBTLE;
    const uint16 LINK = TEAL;
    const uint16 LABEL = TEAL;
    const uint16 URL = OVERLAY | UNDERLINE;
    const uint16 RAW = GREEN;
    const uint16 RAW_BLOCK = FG;
    const uint16 LIST_MARKER = ACCENT;
    const uint16 CHECKED = GREEN;
    const uint16 UNCHECKED = OVERLAY;
    const uint16 SPECIAL = CYAN;        // @punctuation.special: > markers, rules, table pipes
    const uint16 LANGUAGE = TEAL;       // @label: a code block's language
    const uint16 ESCAPE = CYAN;         // @string.escape
    const uint16 DIRECTIVE = MAGENTA;   // @keyword.directive: front matter

    /* op drawn over under, as Neovim combines highlights: op's colour if it has one, the
     * attributes of both. */
    uint16 over (uint16 under, uint16 op) {
        var fg = (op & FG_MASK) != 0 ? op & FG_MASK : under & FG_MASK;
        return (uint16) (fg | ((under | op) & ~FG_MASK));
    }

    void paint (uint16[] st, int a, int b, uint16 op) {
        var end = int.min (b, st.length);
        for (var i = int.max (a, 0); i < end; i++)
            st[i] = over (st[i], op);
    }

    /* A line's facts while it's read, and its styles after. */
    class LineInfo {
        public uint16[] st;          // a code per byte, while reading
        public int[] runs = {};      // start, end, code: the styled stretches
        public LineKind kind;
        public int heading;

        /* The codes as runs, once they're all in. */
        public void close () {
            int[] found = {};
            var a = 0;
            while (a < st.length) {
                var b = a + 1;
                while (b < st.length && st[b] == st[a])
                    b++;
                if (st[a] != 0) {
                    found += a;
                    found += b;
                    found += st[a];
                }
                a = b;
            }
            runs = found;
            st = null;
        }
    }

    /* Text that's read inline as one: a paragraph (its lines), a heading's text, a table
     * cell. Each piece is a line, a start and an end. */
    class Unit {
        public int[] pieces = {};
        public int depth;   // the quote depth and the list depth it started at (setext headings)
        public int lists;

        public void add (int line, int start, int end) {
            pieces += line;
            pieces += start;
            pieces += end;
        }
    }

    /* A styled stretch of a unit's text, while inline styles are worked out. */
    class Op {
        public int start;
        public int end;
        public uint16 code;

        public Op (int start, int end, uint16 code) {
            this.start = start;
            this.end = end;
            this.code = code;
        }
    }

    /* A run of * _ or ~~ that may open or close emphasis. */
    class Delim {
        public int pos;     // where what's left of the run starts
        public int count;   // what's left of it
        public int orig;    // its length at first
        public char ch;
        public bool can_open;
        public bool can_close;
        public bool gone;
    }

    /* A [ or ![ that may start a link. */
    class Bracket {
        public int pos;
        public bool image;
        public bool active = true;
        public int delims;   // the delimiters before it
    }

    public class Markdown : Object {
        LineInfo[] info = {};
        uint parsed_serial = uint.MAX;
        Text? parsed_text;   // held: another text can't take its place unseen
        bool[] open_free = {};      // per line, and one more: no block open where it starts
        bool read_front_matter;     // line 0 was "---" when it was read last

        string[] states = {};       // a file of code: per line, and one more, the state it's read from

        /* The language of a file of code; null: Markdown. Set before the first parse. */
        public Lang? lang;

        // ── What the app asks ──

        /* The styles read again from text, if it changed since: the part an edit can
         * change, when that can be told. */
        public void parse (Text text) {
            if (parsed_text == text && parsed_serial == text.content_serial)
                return;
            var lines = new (unowned string)[text.line_count];
            for (var i = 0; i < lines.length; i++)
                lines[i] = text.line (i);
            if (lang != null)
                read_code (text, lines);
            else if (parsed_text != text || !read_again (text, lines))
                read (lines);
            read_front_matter = front_matter_at_top (lines);
            parsed_text = text;
            parsed_serial = text.content_serial;
        }

        /* A file of code, read as its language: after an edit, from the first line it changed
         * until the state a line starts from is what it was. */
        void read_code (Text text, (unowned string)[] now) {
            var n = now.length;
            var old_n = info.length;
            int a = 0, same_end = 0;
            if (parsed_text != text || states.length != old_n + 1 || !text.changes_since (parsed_serial, out a, out same_end)) {
                a = 0;
                same_end = 0;
            }
            a = int.min (a, int.min (n, old_n));
            same_end = int.min (same_end, int.min (n - a, old_n - a));
            var shift = n - old_n;
            var fresh = new LineInfo[n];
            var from = new string[n + 1];
            for (var i = 0; i < a; i++) {
                fresh[i] = info[i];
                from[i] = states[i];
            }
            var state = a > 0 ? states[a] : "";
            var upto = a;
            for (; upto < n; upto++) {
                if (upto >= n - same_end && state == states[upto - shift])
                    break;
                var li = new LineInfo ();
                li.st = new uint16[now[upto].length];
                li.kind = LineKind.CODE;
                from[upto] = state;
                state = Code.read (lang, now[upto], 0, now[upto].length, state, li);
                li.close ();
                fresh[upto] = li;
            }
            for (var i = upto; i < n; i++) {
                fresh[i] = info[i - shift];
                from[i] = states[i - shift];
            }
            from[n] = upto < n ? states[old_n] : state;
            info = fresh;
            states = from;
        }

        /* Whether line 0 opens front matter (or might): what's read then depends on a
         * line far below, so all is read again. */
        static bool front_matter_at_top ((unowned string)[] lines) {
            return lines.length > 0 && lines[0].chomp () == "---";
        }

        /* Read again only around what changed since the last read. false: it can't be
         * told what an edit reaches (the whole text is read). */
        bool read_again (Text text, (unowned string)[] now) {
            var n = now.length;
            var old_n = info.length;
            if (open_free.length != old_n + 1 || front_matter_at_top (now) || read_front_matter)
                return false;
            int a, same_end;   // the first line that changed, and the lines as they were at the end
            if (!text.changes_since (parsed_serial, out a, out same_end))
                return false;
            if (a >= n && n == old_n)
                return true;
            same_end = int.min (same_end, int.min (n - a, old_n - a));
            var shift = n - old_n;
            // from the last line before the edit where nothing was open
            var from = int.max (a - 1, 0);
            while (from > 0 && !open_free[from])
                from--;
            var fresh = new LineInfo[n];
            var free = new bool[n + 1];
            for (var i = 0; i < from; i++) {
                fresh[i] = info[i];
                free[i] = open_free[i];
            }
            var old_info = info;
            info = fresh;
            begin (now);
            var upto = n;   // where it reads as it did again
            for (var i = from; i < n; i++) {
                var nothing_open = state_free ();
                if (i >= n - same_end && nothing_open && open_free[i - shift]) {
                    upto = i;
                    break;
                }
                free[i] = nothing_open;
                var li = new LineInfo ();
                li.st = new uint16[now[i].length];
                info[i] = li;
                block (i);
            }
            if (upto < n) {
                for (var i = upto; i < n; i++) {
                    info[i] = old_info[i - shift];
                    free[i] = open_free[i - shift];
                }
                free[n] = open_free[old_n];
            } else {
                free[n] = state_free ();
            }
            finish (from, upto);
            open_free = free;
            return true;
        }

        /* The style for a code (a colour role and attributes). */
        static Tui.Style style_of (uint16 code) {
            var role = ROLES[code & FG_MASK];
            var s = Tui.Style (role != "" ? role : null);
            s.bold = (code & BOLD) != 0;
            s.underline = (code & UNDERLINE) != 0;
            s.strike = (code & STRIKE) != 0;
            return s;
        }

        /* The style Notes gives one of highlights.lua's groups (GROUPS): for the checks. */
        public static Tui.Style group (string name) {
            for (var i = 0; i < GROUPS.length; i++)
                if (GROUPS[i] == name)
                    return style_of (GROUP_CODES[i]);
            return Tui.Style ();
        }

        /* Line l's styled stretches, in order; what's between them is plain text. */
        public Span[] spans (int l) {
            Span[] out_spans = {};
            if (l < 0 || l >= info.length)
                return out_spans;
            unowned int[] runs = info[l].runs;
            for (var i = 0; i < runs.length; i += 3)
                out_spans += Span () {start = runs[i], end = runs[i + 1], style = style_of ((uint16) runs[i + 2])};
            return out_spans;
        }

        /* The style at byte col of line l (no colour, no attributes: plain text): for the
         * checks. */
        public Tui.Style style_at (int l, int col) {
            if (l >= 0 && l < info.length) {
                unowned int[] runs = info[l].runs;
                for (var i = 0; i < runs.length; i += 3)
                    if (runs[i] <= col && col < runs[i + 1])
                        return style_of ((uint16) runs[i + 2]);
            }
            return Tui.Style ();
        }

        /* What line l is. */
        public LineKind kind (int l) {
            return l >= 0 && l < info.length ? info[l].kind : LineKind.TEXT;
        }

        /* Line l's heading level, 1–6; 0 when it isn't a heading: for the checks. */
        public int heading (int l) {
            return l >= 0 && l < info.length ? info[l].heading : 0;
        }

        /* Whether line l is in a code block (where Enter doesn't carry lists on). */
        public bool in_code (int l) {
            return kind (l) == LineKind.CODE;
        }

        // ── Reading the blocks ──

        // the state carried from line to line
        (unowned string)[] lines;
        GenericArray<Unit> units;
        Unit? para;           // the paragraph that's open
        int[] lists = {};     // the open list items' content columns (after the quote markers)
        int list_depth;       // how many of them are open (lists may hold more, unused)
        int quote_depth;
        bool fence;           // a fenced code block is open
        char fence_ch;
        int fence_len;
        int fence_depth;      // the quote depth it's in
        int fence_base;       // the list content column it's in
        Lang? fence_lang;     // the language it names, when Notes knows it
        string fence_state;   // what the code's last line left open
        bool table;           // a table's rows go on
        bool table_delims;    // the next line is a table's delimiter row
        bool front_matter;

        /* No block open: what's read from here on doesn't hang on what came before. */
        bool state_free () {
            return para == null && list_depth == 0 && quote_depth == 0 && !fence && !table && !table_delims && !front_matter;
        }

        /* The state at the start of a text. */
        void begin ((unowned string)[] lines) {
            this.lines = lines;
            units = new GenericArray<Unit> ();
            para = null;
            list_depth = 0;
            quote_depth = 0;
            fence = false;
            table = false;
            table_delims = false;
            front_matter = false;
        }

        void read ((unowned string)[] lines) {
            begin (lines);
            info = new LineInfo[lines.length];
            for (var i = 0; i < lines.length; i++) {
                var li = new LineInfo ();
                li.st = new uint16[lines[i].length];
                info[i] = li;
            }
            if (lines.length > 1 && lines[0].chomp () == "---")
                for (var i = 1; i < lines.length; i++) {
                    var t = lines[i].chomp ();
                    if (t == "---" || t == "...") {
                        front_matter = true;
                        break;
                    }
                }
            var free = new bool[lines.length + 1];
            for (var i = 0; i < lines.length; i++) {
                free[i] = state_free ();
                block (i);
            }
            free[lines.length] = state_free ();
            finish (0, lines.length);
            open_free = free;
        }

        /* Lines from to upto read: their inline styles, then their codes as runs. */
        void finish (int from, int upto) {
            foreach (var u in units.data)
                inline_unit (u);
            for (var i = from; i < upto; i++)
                info[i].close ();
            this.lines = null;
            units = null;
            para = null;
        }

        /* Columns from byte a to b of s (a tab to the next multiple of 4), counted from
         * column col. */
        static int columns (string s, int a, int b, int col = 0) {
            var c = col;
            for (var i = a; i < b; i++)
                c = s[i] == '\t' ? (c + 4) & ~3 : c + 1;
            return c;
        }

        /* The quote markers at the start of s: → where they end; depth, and the >'s places. */
        static int quote_markers (string s, out int depth, out int[] marks) {
            depth = 0;
            int[] found = {};
            var i = 0;
            while (true) {
                var j = i;
                var sp = 0;
                while (j < s.length && s[j] == ' ' && sp < 3) {
                    j++;
                    sp++;
                }
                if (j < s.length && s[j] == '>') {
                    found += j;
                    depth++;
                    j++;
                    if (j < s.length && (s[j] == ' ' || s[j] == '\t'))
                        j++;
                    i = j;
                    continue;
                }
                marks = found;
                return i;
            }
        }

        static int skip_spaces (string s, int i) {
            while (i < s.length && (s[i] == ' ' || s[i] == '\t'))
                i++;
            return i;
        }

        /* A fence at i: its character and length (0 when there's none). */
        static int fence_at (string s, int i, out char ch) {
            ch = 0;
            if (i >= s.length || (s[i] != '`' && s[i] != '~'))
                return 0;
            var c = s[i];
            var j = i;
            while (j < s.length && s[j] == c)
                j++;
            if (j - i < 3)
                return 0;
            if (c == '`' && s.index_of_char ('`', j) >= 0)   // a backtick fence's info has none
                return 0;
            ch = c;
            return j - i;
        }

        /* An ATX heading at i: its level (0 when there's none). */
        static int atx_at (string s, int i) {
            var j = i;
            while (j < s.length && s[j] == '#' && j - i < 7)
                j++;
            var level = j - i;
            if (level < 1 || level > 6)
                return 0;
            return j == s.length || s[j] == ' ' || s[j] == '\t' ? level : 0;
        }

        /* A setext underline at i: 1 for ===, 2 for ---, else 0. */
        static int setext_at (string s, int i) {
            if (i >= s.length || (s[i] != '=' && s[i] != '-'))
                return 0;
            var c = s[i];
            var j = i;
            while (j < s.length && s[j] == c)
                j++;
            return skip_spaces (s, j) == s.length ? (c == '=' ? 1 : 2) : 0;
        }

        /* A list marker at i: → where it ends (0 when there's none); its number (-1 for a
         * bullet) and whether the item is empty. */
        static int marker_at (string s, int i, out int number, out bool empty) {
            number = -1;
            empty = false;
            var n = s.length;
            int k;
            if (i < n && (s[i] == '-' || s[i] == '*' || s[i] == '+')) {
                k = i + 1;
            } else {
                var d = i;
                while (d < n && s[d].isdigit () && d - i < 9)
                    d++;
                if (d == i || d >= n || (s[d] != '.' && s[d] != ')'))
                    return 0;
                number = int.parse (s.substring (i, d - i));
                k = d + 1;
            }
            if (k < n && s[k] != ' ' && s[k] != '\t')
                return 0;
            empty = skip_spaces (s, k) == n;
            return k;
        }

        /* Whether a block starts at i (after up to 3 spaces): what ends a paragraph's lazy
         * lines. */
        bool starts_block (string s, int i, bool in_list) {
            char ch;
            int number;
            bool empty;
            if (i >= s.length)
                return true;
            if (atx_at (s, i) > 0 || fence_at (s, i, out ch) > 0 || is_rule (s.substring (i)) || s[i] == '>')
                return true;
            if (marker_at (s, i, out number, out empty) > 0 && !empty && (in_list || number < 0 || number == 1))
                return true;
            return false;
        }

        /* The cells of a table row at byte i of s: start, end pairs (trimmed), between the
         * unescaped pipes; pipes: where they are. */
        static int[] cells (string s, int i, out int[] pipes) {
            int[] bars = {};
            int[] bounds = {};
            var start = skip_spaces (s, i);
            var end = s.length;
            while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t'))
                end--;
            var j = start;
            var cell = start;
            if (j < end && s[j] == '|') {
                bars += j;
                j++;
                cell = j;
            }
            while (j < end) {
                if (s[j] == '\\' && j + 1 < end) {
                    j += 2;
                    continue;
                }
                if (s[j] == '|') {
                    bars += j;
                    bounds += cell;
                    bounds += j;
                    cell = j + 1;
                }
                j++;
            }
            if (cell < end) {
                bounds += cell;
                bounds += end;
            }
            pipes = bars;
            int[] trimmed = {};
            for (var k = 0; k < bounds.length; k += 2) {
                var a = skip_spaces (s, bounds[k]);
                var b = bounds[k + 1];
                while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t'))
                    b--;
                trimmed += a;
                trimmed += b;
            }
            return trimmed;
        }

        /* Whether s (from byte i) is a table's delimiter row with `want` cells. */
        static bool delimiter_row (string s, int i, int want) {
            int[] pipes;
            var c = cells (s, i, out pipes);
            if (c.length / 2 != want || want == 0)
                return false;
            for (var k = 0; k < c.length; k += 2) {
                var a = c[k];
                var b = c[k + 1];
                if (a < b && s[a] == ':')
                    a++;
                if (b > a && s[b - 1] == ':')
                    b--;
                if (a >= b)
                    return false;
                for (var j = a; j < b; j++)
                    if (s[j] != '-')
                        return false;
            }
            return true;
        }

        void close_paragraph () {
            para = null;
        }

        Unit new_unit () {
            var u = new Unit ();
            units.add (u);
            return u;
        }

        void block (int i) {
            unowned string s = lines[i];
            var li = info[i];
            unowned uint16[] st = li.st;
            var n = s.length;

            if (front_matter) {
                paint (st, 0, n, DIRECTIVE);
                li.kind = LineKind.FRONT_MATTER;
                var t = s.chomp ();
                if (i > 0 && (t == "---" || t == "..."))
                    front_matter = false;
                return;
            }

            int depth;
            int[] marks;
            var q = quote_markers (s, out depth, out marks);

            if (fence) {   // a code block's line, its closing fence, or the end of its container
                var inside = depth >= fence_depth;
                var at = skip_spaces (s, q);
                if (inside && fence_base > 0 && at < n && columns (s, q, at) < fence_base)
                    inside = false;   // its list item ended
                if (inside) {
                    if (fence_depth > 0)
                        paint (st, 0, n, QUOTE);
                    for (var k = 0; k < int.min (marks.length, fence_depth); k++)
                        paint (st, marks[k], marks[k] + 1, SPECIAL);
                    paint (st, q, n, RAW_BLOCK);
                    li.kind = LineKind.CODE;
                    char ch;
                    var len = fence_at (s, at, out ch);
                    if (len >= fence_len && ch == fence_ch && columns (s, q, at) - fence_base < 4
                        && skip_spaces (s, at + len) == n) {
                        fence = false;
                    } else if (fence_lang != null) {
                        var from = q;   // the code starts where its list item's text does
                        while (from < at && columns (s, q, from) < fence_base)
                            from++;
                        fence_state = Code.read (fence_lang, s, from, n, fence_state, li);
                    }
                    return;
                }
                fence = false;
            }

            var at = skip_spaces (s, q);
            var blank = at == n;
            var lazy_quote = false;
            if (depth < quote_depth && para != null && !blank && !starts_block (s, at, list_depth > 0)) {
                lazy_quote = para.depth > 0;   // the quote's paragraph goes on
                depth = quote_depth;
            }
            if (depth != quote_depth && !lazy_quote) {   // another quote: lists start again
                list_depth = 0;
                if (para != null)
                    close_paragraph ();
                table = false;
            }
            quote_depth = depth;
            if (depth > 0) {
                paint (st, 0, n, QUOTE);
                foreach (var m in marks)
                    paint (st, m, m + 1, SPECIAL);
            }

            if (blank) {
                li.kind = LineKind.BLANK;
                close_paragraph ();
                table = false;
                table_delims = false;
                return;
            }

            // the list item this line's indentation puts it in
            var ind = columns (s, q, at);
            var k = list_depth;
            while (k > 0 && lists[k - 1] > ind)
                k--;
            var base_col = k > 0 ? lists[k - 1] : 0;
            var rel = ind - base_col;

            if (table_delims) {   // a table's delimiter row: all cyan
                table_delims = false;
                paint (st, at, n, SPECIAL);
                li.kind = LineKind.TABLE;
                return;
            }

            // a paragraph's next line, even when it isn't indented enough (lazily)
            var continues = para != null && (rel >= 4 || !starts_block (s, at, list_depth > 0));

            if (rel >= 4 && !continues && !table) {   // indented code
                list_depth = k;
                paint (st, q, n, RAW_BLOCK);
                li.kind = LineKind.CODE;
                return;
            }

            if (rel < 4) {
                // a setext heading's underline: the paragraph above becomes a heading
                var level = setext_at (s, at);
                if (level > 0 && para != null && !lazy_quote && para.depth == depth && para.lists == k) {
                    var code = GROUP_CODES[level - 1];
                    unowned int[] p = para.pieces;
                    for (var j = 0; j < p.length; j += 3) {
                        paint (info[p[j]].st, p[j + 1], p[j + 2], code);
                        info[p[j]].kind = LineKind.HEADING;
                        info[p[j]].heading = level;
                    }
                    paint (st, at, n, code);
                    li.kind = LineKind.HEADING;
                    li.heading = level;
                    close_paragraph ();
                    return;
                }
                if (!continues && opens_block (i, s, q, at, k, depth, false))
                    return;
            }

            if (table) {   // a table's row
                list_depth = k;
                table_row (i, s, at, false);
                return;
            }

            // a table's header: the next line is its delimiter row (it ends a paragraph)
            if (!lazy_quote && rel < 4 && "|" in s.substring (at) && i + 1 < lines.length) {
                int[] pipes;
                var want = cells (s, at, out pipes).length / 2;
                unowned string next = lines[i + 1];
                int nd;
                int[] nm;
                var nq = quote_markers (next, out nd, out nm);
                if (nd == depth && delimiter_row (next, nq, want)) {
                    list_depth = k;
                    close_paragraph ();
                    table_row (i, s, at, true);
                    table = true;
                    table_delims = true;
                    return;
                }
            }

            // a paragraph's line
            if (continues) {
                para.add (i, at, n);
            } else {
                list_depth = k;
                para = new_unit ();
                para.depth = depth;
                para.lists = k;
                para.add (i, at, n);
            }
            li.kind = LineKind.TEXT;
        }

        /* A block that opens at byte at of line i (a fence, a heading, a rule, a list
         * item): styled, with its state. q: where the line's quote markers end; k: the list
         * items it's in. → false when none does. in_item: right after a list marker (no
         * list item or rule there). */
        bool opens_block (int i, string s, int q, int at, int k, int depth, bool in_item) {
            var li = info[i];
            unowned uint16[] st = li.st;
            var n = s.length;
            char ch;
            var len = fence_at (s, at, out ch);
            if (len > 0) {
                list_depth = k;
                close_paragraph ();
                table = false;
                fence = true;
                fence_ch = ch;
                fence_len = len;
                fence_depth = depth;
                fence_base = k > 0 ? lists[k - 1] : 0;
                paint (st, at, n, RAW_BLOCK);
                var lang = skip_spaces (s, at + len);
                var lang_end = lang;
                while (lang_end < n && s[lang_end] != ' ' && s[lang_end] != '\t')
                    lang_end++;
                paint (st, lang, lang_end, LANGUAGE);
                fence_lang = Langs.labelled (s.substring (lang));
                fence_state = "";
                li.kind = LineKind.CODE;
                return true;
            }
            var level = atx_at (s, at);
            if (level > 0) {
                list_depth = k;
                close_paragraph ();
                table = false;
                paint (st, at, n, GROUP_CODES[level - 1]);
                li.kind = LineKind.HEADING;
                li.heading = level;
                var a = skip_spaces (s, at + level);
                var b = n;
                while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t'))
                    b--;
                var c = b;   // a closing run of # (after a space) isn't the heading's text
                while (c > a && s[c - 1] == '#')
                    c--;
                if (c < b && (c == a || s[c - 1] == ' ' || s[c - 1] == '\t')) {
                    b = c;
                    while (b > a && (s[b - 1] == ' ' || s[b - 1] == '\t'))
                        b--;
                }
                if (b > a) {
                    var u = new_unit ();
                    u.add (i, a, b);
                }
                return true;
            }
            if (in_item)
                return false;
            if (is_rule (s.substring (at))) {
                list_depth = k;
                close_paragraph ();
                table = false;
                paint (st, at, n, SPECIAL);
                li.kind = LineKind.RULE;
                return true;
            }
            int number;
            bool empty;
            var m = marker_at (s, at, out number, out empty);
            if (m > 0 && (para == null || list_depth > 0 || (!empty && (number < 0 || number == 1)))) {
                close_paragraph ();
                table = false;
                paint (st, at, m, LIST_MARKER);
                li.kind = LineKind.LIST;
                // its content's column (from the quote markers): after the marker and 1–4
                // spaces; one space on when it's empty or more follow (indented code)
                var ind = columns (s, q, at);
                var mw = m - at;
                var content = skip_spaces (s, m);
                var gap = columns (s, m, content, ind + mw) - (ind + mw);
                var content_col = empty || gap > 4 ? ind + mw + 1 : ind + mw + gap;
                // the item opens, inside the ones it's indented under
                if (lists.length < k + 1)
                    lists += content_col;
                else
                    lists[k] = content_col;
                list_depth = k + 1;
                if (empty)
                    return true;
                if (gap > 4)
                    content = m + 1;
                // a task box
                if (content + 3 <= n && s[content] == '[' && s[content + 2] == ']'
                    && (s[content + 1] == ' ' || s[content + 1] == 'x' || s[content + 1] == 'X')
                    && (content + 3 == n || s[content + 3] == ' ' || s[content + 3] == '\t')) {
                    paint (st, content, content + 3, s[content + 1] == ' ' ? UNCHECKED : CHECKED);
                    content = skip_spaces (s, content + 3);
                    if (content == n)
                        return true;
                }
                if (opens_block (i, s, q, content, list_depth, depth, true))
                    return true;   // a heading or a fence in the item
                para = new_unit ();
                para.depth = depth;
                para.lists = list_depth;
                para.add (i, content, n);
                li.kind = LineKind.LIST;
                return true;
            }
            return false;
        }

        /* A table's header or row at byte at of line i: pipes cyan, a header's cells accent
         * and bold, each cell read inline. */
        void table_row (int i, string s, int at, bool header) {
            var li = info[i];
            int[] pipes;
            var c = cells (s, at, out pipes);
            foreach (var p in pipes)
                paint (li.st, p, p + 1, SPECIAL);
            for (var k = 0; k < c.length; k += 2) {
                if (header)
                    paint (li.st, c[k], c[k + 1], TABLE_HEAD);
                if (c[k + 1] > c[k]) {
                    var u = new_unit ();
                    u.add (i, c[k], c[k + 1]);
                }
            }
            li.kind = LineKind.TABLE;
        }

        // ── Reading inline: code, links, emphasis ──

        // the unit's text, and its length: counted once, and read through an unowned b (`var`
        // would copy it), so a long line's time goes with its length
        string buf;
        int buf_len;
        GenericArray<Op> ops;
        GenericArray<Delim> delims;
        GenericArray<Bracket> brackets;

        void inline_unit (Unit u) {
            unowned int[] p = u.pieces;
            var sb = new StringBuilder ();
            int[] offs = {};
            for (var j = 0; j < p.length; j += 3) {
                if (j > 0)
                    sb.append_c ('\n');
                offs += (int) sb.len;
                sb.append_len (((string) lines[p[j]]).offset (p[j + 1]), p[j + 2] - p[j + 1]);
            }
            buf = sb.str;
            buf_len = (int) sb.len;
            ops = new GenericArray<Op> ();
            delims = new GenericArray<Delim> ();
            brackets = new GenericArray<Bracket> ();
            scan ();
            if (ops.length == 0)
                return;
            // outer before inner: what's inside is drawn over what holds it
            ops.sort ((a, b) => a.start != b.start ? (a.start < b.start ? -1 : 1) : (a.end > b.end ? -1 : (a.end < b.end ? 1 : 0)));
            var first = 0;   // the first piece this op, or a later one, can be in
            foreach (var op in ops.data) {
                while (first < offs.length && offs[first] + p[first * 3 + 2] - p[first * 3 + 1] <= op.start)
                    first++;
                for (var j = first; j < offs.length && offs[j] < op.end; j++) {
                    var len = p[j * 3 + 2] - p[j * 3 + 1];
                    var a = int.max (op.start, offs[j]);
                    var b = int.min (op.end, offs[j] + len);
                    if (a < b)
                        paint (info[p[j * 3]].st, p[j * 3 + 1] + a - offs[j], p[j * 3 + 1] + b - offs[j], op.code);
                }
            }
            buf = null;
        }

        void add_op (int a, int b, uint16 code) {
            if (a < b && code != 0)
                ops.add (new Op (a, b, code));
        }

        static bool ascii_punct (char c) {
            return (c >= '!' && c <= '/') || (c >= ':' && c <= '@') || (c >= '[' && c <= '`') || (c >= '{' && c <= '~');
        }

        unichar char_before (int i) {
            if (i <= 0)
                return '\n';
            var j = prev_char (buf, i);
            return buf.get_char (j);
        }

        unichar char_from (int i) {
            return i < buf_len ? buf.get_char (i) : '\n';
        }

        static bool space (unichar c) {
            return c.isspace ();
        }

        static bool punct (unichar c) {
            return c < 128 ? ascii_punct ((char) c) : c.ispunct ();
        }

        void scan () {
            unowned string b = buf;
            var n = buf_len;
            var i = 0;
            while (i < n) {
                var c = b[i];
                switch (c) {
                case '\\':
                    if (i + 1 < n && ascii_punct (b[i + 1])) {
                        add_op (i, i + 2, ESCAPE);
                        i += 2;
                    } else if (i + 1 < n && b[i + 1] == '\n') {   // a hard line break
                        add_op (i, i + 1, ESCAPE);
                        i++;
                    } else {
                        i++;
                    }
                    continue;
                case '`':
                    i = code_span (i);
                    continue;
                case '<':
                    var e = autolink (i);
                    if (e > i) {
                        add_op (i, e, URL);
                        i = e;
                    } else {
                        i++;
                    }
                    continue;
                case '!':
                    if (i + 1 < n && b[i + 1] == '[') {
                        brackets.add (new Bracket () {pos = i, image = true, delims = delims.length});
                        i += 2;
                    } else {
                        i++;
                    }
                    continue;
                case '[':
                    brackets.add (new Bracket () {pos = i, image = false, delims = delims.length});
                    i++;
                    continue;
                case ']':
                    i = close_bracket (i);
                    continue;
                case '*':
                case '_':
                case '~':
                    var j = i;
                    while (j < n && b[j] == c)
                        j++;
                    if (c != '~' || j - i == 2)
                        push_delim (i, j, c);
                    i = j;
                    continue;
                case 'h':
                case 'w':
                    var e = bare_url (i);
                    if (e > i) {
                        add_op (i, e, URL);
                        i = e;
                    } else {
                        i++;
                    }
                    continue;
                default:
                    i++;
                    continue;
                }
            }
            emphasis (0);
        }

        /* A code span from the backticks at i, to a run of as many: → where it ends (or just
         * past the run, when nothing closes it). */
        int code_span (int i) {
            unowned string b = buf;
            var n = buf_len;
            var j = i;
            while (j < n && b[j] == '`')
                j++;
            var len = j - i;
            var m = j;
            while (m < n) {
                if (b[m] != '`') {
                    m++;
                    continue;
                }
                var r = m;
                while (r < n && b[r] == '`')
                    r++;
                if (r - m == len) {
                    add_op (i, r, RAW);
                    return r;
                }
                m = r;
            }
            return j;
        }

        /* An autolink at i (<https://…>, <name@host>): → where it ends, or i. */
        int autolink (int i) {
            unowned string b = buf;
            var n = buf_len;
            var j = i + 1;
            var s = j;
            if (j < n && b[j].isalpha ()) {
                while (j < n && (b[j].isalnum () || b[j] == '+' || b[j] == '.' || b[j] == '-'))
                    j++;
                if (j < n && b[j] == ':' && j - s >= 2 && j - s <= 32) {
                    j++;
                    while (j < n && b[j] != '>' && b[j] != '<' && (uchar) b[j] > ' ')
                        j++;
                    if (j < n && b[j] == '>')
                        return j + 1;
                }
            }
            j = s;   // an e-mail address
            while (j < n && (b[j].isalnum () || ".!#$%&'*+/=?^_`{|}~-".index_of_char (b[j]) >= 0))
                j++;
            if (j == s || j >= n || b[j] != '@')
                return i;
            j++;
            var host = j;
            while (j < n && (b[j].isalnum () || b[j] == '-' || b[j] == '.'))
                j++;
            return j > host && j < n && b[j] == '>' ? j + 1 : i;
        }

        /* A bare URL at i (https://…, http://…, www.…) after a space or the start: → where
         * it ends (trailing punctuation left out), or i. */
        int bare_url (int i) {
            unowned string b = buf;
            var n = buf_len;
            if (i > 0 && !(b[i - 1] == ' ' || b[i - 1] == '\t' || b[i - 1] == '\n' || "*_~(\"'".index_of_char (b[i - 1]) >= 0))
                return i;
            unowned string rest = (string) b.offset (i);
            int head;   // (strncmp: has_prefix counts the whole text at each look)
            if (Posix.strncmp (rest, "https://", 8) == 0)
                head = 8;
            else if (Posix.strncmp (rest, "http://", 7) == 0)
                head = 7;
            else if (Posix.strncmp (rest, "www.", 4) == 0)
                head = 4;
            else
                return i;
            var e = i + head;
            while (e < n && (uchar) b[e] > ' ' && b[e] != '<')
                e++;
            while (e > i + head && "?!.,:*_~'\";".index_of_char (b[e - 1]) >= 0)
                e--;
            if (e > i + head && b[e - 1] == ')') {   // a closing ) that isn't the URL's own
                var open = 0, close = 0;
                for (var k = i; k < e; k++) {
                    if (b[k] == '(')
                        open++;
                    else if (b[k] == ')')
                        close++;
                }
                while (close > open && e > i + head && b[e - 1] == ')') {
                    e--;
                    close--;
                }
            }
            return e > i + head ? e : i;
        }

        void push_delim (int i, int j, char c) {
            var before = char_before (i);
            var after = char_from (j);
            var left = !space (after) && (!punct (after) || space (before) || punct (before));
            var right = !space (before) && (!punct (before) || space (after) || punct (after));
            var d = new Delim ();
            d.pos = i;
            d.count = j - i;
            d.orig = j - i;
            d.ch = c;
            if (c == '_') {   // inside a word, _ is only a character
                d.can_open = left && (!right || punct (before));
                d.can_close = right && (!left || punct (after));
            } else {
                d.can_open = left;
                d.can_close = right;
            }
            delims.add (d);
        }

        /* ] at i: a link with what's before it, if one is there. → where reading goes on */
        int close_bracket (int i) {
            if (brackets.length == 0)
                return i + 1;
            var br = brackets[brackets.length - 1];
            brackets.remove_index (brackets.length - 1);
            if (!br.active)
                return i + 1;
            unowned string b = buf;
            var n = buf_len;
            var label = br.pos + (br.image ? 2 : 1);
            var j = i + 1;
            int e = -1;
            if (j < n && b[j] == '(') {   // [label](url "title")
                int da, db, ta, tb;
                e = destination (j, out da, out db, out ta, out tb);
                if (e > 0) {
                    add_op (j, j + 1, LINK);
                    add_op (da, db, URL);
                    add_op (ta, tb, LABEL);
                    add_op (e - 1, e, LINK);
                }
            } else if (j < n && b[j] == '[') {   // [label][ref], [label][]
                var k = j + 1;
                while (k < n && b[k] != ']' && b[k] != '[' && k - j < 1000)
                    k++;
                if (k < n && b[k] == ']') {
                    add_op (j, k + 1, LINK);
                    e = k + 1;
                }
            }
            if (e < 0) {   // [label]: a shortcut link, when it has text
                var has_text = false;
                for (var k = label; k < i; k++)
                    if (b[k] != ' ' && b[k] != '\t' && b[k] != '\n')
                        has_text = true;
                if (!has_text)
                    return i + 1;
                e = i + 1;
            } else if (!br.image) {   // no link inside a link
                for (var o = brackets.length - 1; o >= 0; o--)
                    if (!brackets[o].image) {
                        if (!brackets[o].active)   // the ones before it aren't either
                            break;
                        brackets[o].active = false;
                    }
            }
            add_op (br.pos, label, LINK);
            add_op (label, i, LABEL);
            add_op (i, i + 1, LINK);
            emphasis (br.delims);
            return e;
        }

        /* A link's (destination "title") from the ( at j: → past the ), or -1; the
         * destination's and the title's bytes. */
        int destination (int j, out int da, out int db, out int ta, out int tb) {
            unowned string b = buf;
            var n = buf_len;
            da = db = ta = tb = 0;
            var k = j + 1;
            while (k < n && (b[k] == ' ' || b[k] == '\t' || b[k] == '\n'))
                k++;
            if (k < n && b[k] == '<') {
                var m = k + 1;
                while (m < n && b[m] != '>' && b[m] != '\n' && b[m] != '<')
                    m += b[m] == '\\' && m + 1 < n ? 2 : 1;
                if (m >= n || b[m] != '>')
                    return -1;
                da = k;
                db = m + 1;
                k = m + 1;
            } else {
                da = k;
                var level = 0;
                while (k < n) {
                    var c = b[k];
                    if (c == '\\' && k + 1 < n && ascii_punct (b[k + 1])) {
                        k += 2;
                        continue;
                    }
                    if ((uchar) c <= ' ')   // (a char is signed: é is below a space)
                        break;
                    if (c == '(')
                        level++;
                    if (c == ')') {
                        if (level == 0)
                            break;
                        level--;
                    }
                    k++;
                }
                if (level != 0)
                    return -1;
                db = k;
            }
            var gap = k;
            while (k < n && (b[k] == ' ' || b[k] == '\t' || b[k] == '\n'))
                k++;
            if (k < n && (b[k] == '"' || b[k] == '\'' || b[k] == '(') && (k > gap || db == da)) {
                var close = b[k] == '(' ? ')' : b[k];
                var m = k + 1;
                while (m < n && b[m] != close)
                    m += b[m] == '\\' && m + 1 < n ? 2 : 1;
                if (m >= n)
                    return -1;
                ta = k;
                tb = m + 1;
                k = m + 1;
                while (k < n && (b[k] == ' ' || b[k] == '\t' || b[k] == '\n'))
                    k++;
            }
            if (k >= n || b[k] != ')')
                return -1;
            return k + 1;
        }

        /* Emphasis, strong and strikethrough from the delimiters from `bottom` on
         * (CommonMark's rules: flanking runs, the rule of 3); they're used up after. */
        void emphasis (int bottom) {
            // where looking back for an opener stops, by character, by whether the closer can
            // open, and by its length mod 3
            var stop = new int[18];
            for (var k = 0; k < 18; k++)
                stop[k] = bottom;
            var ci = bottom;
            while (ci < delims.length) {
                var closer = delims[ci];
                if (closer.gone || !closer.can_close || closer.count == 0) {
                    ci++;
                    continue;
                }
                var key = (closer.ch == '*' ? 0 : (closer.ch == '_' ? 1 : 2)) * 6 + (closer.can_open ? 3 : 0)
                          + closer.orig % 3;
                var found = -1;
                for (var oi = ci - 1; oi >= stop[key]; oi--) {
                    var o = delims[oi];
                    if (o.gone || o.count == 0 || o.ch != closer.ch || !o.can_open)
                        continue;
                    if (closer.ch != '~' && (o.can_close || closer.can_open) && (o.orig + closer.orig) % 3 == 0
                        && !(o.orig % 3 == 0 && closer.orig % 3 == 0))
                        continue;
                    found = oi;
                    break;
                }
                if (found < 0) {
                    stop[key] = ci;
                    if (!closer.can_open)
                        closer.gone = true;
                    ci++;
                    continue;
                }
                var o = delims[found];
                var use = closer.ch == '~' ? 2 : (o.count >= 2 && closer.count >= 2 ? 2 : 1);
                var a = o.pos + o.count - use;
                var e = closer.pos + use;
                add_op (a, e, closer.ch == '~' ? STRUCK : (use == 2 ? STRONG : EMPHASIS));
                for (var k = found + 1; k < ci; k++)
                    delims[k].gone = true;
                o.count -= use;
                closer.count -= use;
                closer.pos += use;
                if (o.count == 0)
                    o.gone = true;
                if (closer.count == 0) {
                    closer.gone = true;
                    ci++;
                }
            }
            if (delims.length > bottom)
                delims.remove_range (bottom, delims.length - bottom);
        }
    }
}
