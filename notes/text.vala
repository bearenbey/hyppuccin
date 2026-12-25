/* text.vala — a note as Notes edits it: its lines, the cursor and the selection, the
 * edits a text field makes (typing, pasting, deleting, lists carried on by Enter), Undo
 * and Redo, and Find. No terminal here: layout.vala wraps it for a width, markdown.vala
 * styles it, store.vala reads and saves it.
 *
 * What the person wrote is never changed by itself: tabs and trailing spaces stay, a
 * file without a newline at its end is saved without one, and Windows line ends (CR LF)
 * are written back as they came. Only text typed or pasted is tidied: CR LF and CR
 * become LF as it goes in.
 *
 * Positions are a line (from 0) and a byte offset in it, always at the start of a
 * cluster: what the terminal draws as one (a character with its accents, an emoji with
 * its selector or skin tone, joined emoji, a flag's two letters; tools/tui.vala says
 * which). The cursor steps over a cluster as one, and Backspace removes one whole. */
namespace Notes {

    /* A place in the text: line from 0, col a byte offset in that line. */
    public struct Pos {
        public int line;
        public int col;

        public Pos (int line, int col) {
            this.line = line;
            this.col = col;
        }

        /* -1, 0 or 1: before, at or after o */
        public int compare (Pos o) {
            if (line != o.line)
                return line < o.line ? -1 : 1;
            return col < o.col ? -1 : (col > o.col ? 1 : 0);
        }

        public bool equal (Pos o) {
            return line == o.line && col == o.col;
        }
    }

    // ── Clusters ──
    // What the terminal draws as one (a character with its accents, an emoji with its
    // skin tone, joined emoji, a flag) is tools/tui.vala's to say: Tui.cluster_end,
    // Tui.cluster_start, Tui.is_boundary. These are only UTF-8 steps.

    unichar char_at (string s, int i) {
        return i < s.length ? s.get_char (i) : 0;
    }

    int next_char (string s, int i) {
        unichar c;
        var j = i;
        if (!s.get_next_char (ref j, out c))
            return s.length;
        return j;
    }

    /* (Public: Markdown uses it, and Files builds this file without Markdown.) */
    public int prev_char (string s, int i) {
        var j = i - 1;
        while (j > 0 && (((uchar) s[j]) & 0xC0) == 0x80)
            j--;
        return int.max (j, 0);
    }

    /* A cluster that's part of a word: a letter, a digit or _. */
    bool word_at (string s, int i) {
        var c = char_at (s, i);
        return c.isalnum () || c == '_';
    }

    // ── Lists: what Enter carries on and Tab indents ──

    /* A list item or a quote line, as Enter and Tab read it: "> " quote markers, the
     * item's indentation, its marker ("-", "*", "+", "1.", "1)") with the spaces after it,
     * and a task box ("[ ]", "[x]"). Byte offsets in the line. */
    public class ListItem : Object {
        public int quote_end;      // after the quote markers ("> > "), 0 without
        public int marker_start;   // the marker, after the indentation; -1: a quote line only
        public int marker_end;     // after the marker itself ("-", "12.")
        public int content;        // where the item's own text starts (after the spaces and a task box)
        public int number = -1;    // an ordered item's number
        public bool task;          // it has a task box
        public int box = -1;       // where the task box starts
        public string marker = ""; // "-", "*", "+", "1." …

        /* The empty item that follows this one: same quote markers and indentation, the next
         * number, an empty task box. line: the line it was read from. */
        public string next (string line) {
            if (marker_start < 0)
                return line.substring (0, quote_end);
            var lead = line.substring (0, marker_start);
            var m = marker;
            if (number >= 0) {
                var digits = marker.substring (0, marker.length - 1);
                var n = (number + 1).to_string ();
                if (digits.has_prefix ("0"))   // 01. → 02.
                    while (n.length < digits.length)
                        n = "0" + n;
                m = n + marker.substring (marker.length - 1);
            }
            var gap = line.substring (marker_end, (task ? box : content) - marker_end);
            return lead + m + gap + (task ? "[ ] " : "");
        }
    }

    /* The list item or quote line that line is, or null. A thematic break ("* * *") isn't
     * an item. */
    public ListItem? list_item (string line) {
        var it = new ListItem ();
        var i = 0;
        var n = line.length;
        while (true) {   // "> " markers, each after up to 3 spaces
            var j = i;
            var spaces = 0;
            while (j < n && line[j] == ' ' && spaces < 3) {
                j++;
                spaces++;
            }
            if (j < n && line[j] == '>') {
                j++;
                if (j < n && line[j] == ' ')
                    j++;
                i = j;
                it.quote_end = i;
                continue;
            }
            break;
        }
        var rest = line.substring (it.quote_end);
        if (is_rule (rest)) {
            return null;
        }
        while (i < n && (line[i] == ' ' || line[i] == '\t'))
            i++;
        var m = i;
        var k = -1;
        if (i < n && (line[i] == '-' || line[i] == '*' || line[i] == '+')) {
            k = i + 1;
        } else {
            var d = i;
            while (d < n && line[d].isdigit () && d - i < 9)
                d++;
            if (d > i && d < n && (line[d] == '.' || line[d] == ')')) {
                k = d + 1;
                it.number = int.parse (line.substring (i, d - i));
            }
        }
        if (k < 0 || !(k == n || line[k] == ' ' || line[k] == '\t')) {
            if (it.quote_end == 0)
                return null;
            it.marker_start = -1;   // a quote line
            it.marker_end = it.quote_end;
            it.content = it.quote_end;
            return it;
        }
        it.marker_start = m;
        it.marker_end = k;
        it.marker = line.substring (m, k - m);
        var c = k;
        while (c < n && (line[c] == ' ' || line[c] == '\t'))
            c++;
        if (c + 3 <= n && line[c] == '[' && line[c + 2] == ']'
            && (line[c + 1] == ' ' || line[c + 1] == 'x' || line[c + 1] == 'X')
            && (c + 3 == n || line[c + 3] == ' ' || line[c + 3] == '\t')) {
            it.task = true;
            it.box = c;
            c += 3;
            if (c < n && (line[c] == ' ' || line[c] == '\t'))
                c++;
        }
        it.content = c;
        return it;
    }

    /* A thematic break: three or more of one of - * _, with spaces between, nothing else
     * (after up to 3 spaces). */
    public bool is_rule (string s) {
        var i = 0;
        var n = s.length;
        while (i < n && i < 3 && s[i] == ' ')
            i++;
        if (i >= n || !(s[i] == '-' || s[i] == '*' || s[i] == '_'))
            return false;
        var ch = s[i];
        var count = 0;
        for (; i < n; i++) {
            if (s[i] == ch)
                count++;
            else if (s[i] != ' ' && s[i] != '\t')
                return false;
        }
        return count >= 3;
    }

    // ── Undo ──

    /* What an undo step is made of: at `at`, `removed` gave way to `inserted`. */
    class Change {
        public Pos at;
        public string removed;
        public string inserted;

        public Change (Pos at, string removed, string inserted) {
            this.at = at;
            this.removed = removed;
            this.inserted = inserted;
        }
    }

    /* The kinds of edit that typing groups: a run of one kind is one undo step. */
    enum Kind {
        TYPING,
        BACKSPACE,
        DELETE,
        OTHER   // pasting, cutting, Enter, Tab, word deletes: a step each
    }

    /* One undo step: its changes in the order they were made, and the cursor and
     * selection before and after. */
    class Step {
        public GenericArray<Change> changes = new GenericArray<Change> ();
        public Kind kind;
        public Pos cursor_before;
        public Pos anchor_before;
        public bool selected_before;
        public Pos cursor_after;
        public Pos anchor_after;
        public bool selected_after;
        public int64 last;        // when its last edit was made (µs, Text.clock)
        public uint serial;       // Text.serial after its last edit: anything since breaks the group
        public bool open = true;  // typing may still join it
    }

    /* The time, in µs; a test gives Text its own clock. */
    public delegate int64 Clock ();

    // ── The text ──

    public class Text : Object {
        /* A pause in typing this long (µs) starts a new undo step. */
        public const int64 PAUSE = 1000000;
        /* The undo steps kept; the oldest go first. */
        public const int HISTORY = 10000;

        GenericArray<string> lines = new GenericArray<string> ();
        Pos cursor_;
        Pos anchor_;
        bool anchored;   // anchor_ is set (a selection, if it isn't where the cursor is)
        GenericArray<Step> undo_steps = new GenericArray<Step> ();
        GenericArray<Step> redo_steps = new GenericArray<Step> ();
        Step? building;   // the step the edits being made go into (between begin and finish)
        string saved = "";
        uint changed_serial = uint.MAX;
        bool changed_cached;

        /* Whether the text ends with a line end when saved (a file read without one keeps
         * none). A new, empty text has it: what's typed is saved with one. */
        public bool final_newline = true;
        bool lone_newline;   // a file that was one line end only ("\n")
        /* Whether lines end with CR LF when saved: a file read with CR LF everywhere. */
        public bool crlf = false;

        uint serial_;
        uint content_serial_;
        // the edits since the text was loaded, for what's drawn from it (Markdown, Layout):
        // per edit, the content serial it made, its first line, the lines it took the
        // place of and the lines there were before it
        uint[] log_serial = {};
        int[] log_first = {};
        int[] log_took = {};
        int[] log_before = {};
        uint loaded_serial;
        const int LOG = 512;   // edits kept: an older serial is told "can't say"

        /* Goes up on any change to the text, the cursor or the selection. */
        public uint serial {
            get {
                return serial_;
            }
        }

        /* Goes up on any change to the text itself. */
        public uint content_serial {
            get {
                return content_serial_;
            }
        }
        /* The time for undo grouping, in µs (monotonic). */
        public Clock clock = () => get_monotonic_time ();

        /* The text changed (an edit, Undo or Redo). */
        public signal void edited ();

        public Text (string contents = "") {
            if (contents != "")
                load (contents);
            else
                lines.add ("");
        }

        /* Start over with contents, as a file holds them: the cursor at the start, no
         * selection, no undo, nothing changed. They're UTF-8 (Store.read refuses a file
         * that isn't; anything else has its broken bytes shown as U+FFFD). */
        public void load (string contents) {
            var given = contents.validate () ? contents : contents.make_valid ();
            var body = given;
            final_newline = body.has_suffix ("\n");
            if (final_newline)
                body = body.substring (0, body.length - 1);
            crlf = false;
            if (final_newline || "\n" in body) {   // CR LF everywhere (and at the end): written back the same
                var all = (final_newline ? body + "\n" : body);
                var lf = 0, crlfs = 0;
                for (var i = 0; i < all.length; i++)
                    if (all[i] == '\n') {
                        lf++;
                        if (i > 0 && all[i - 1] == '\r')
                            crlfs++;
                    }
                crlf = lf > 0 && crlfs == lf;
            }
            lines = new GenericArray<string> ();
            foreach (var l in body.split ("\n"))
                lines.add (crlf && l.has_suffix ("\r") ? l.substring (0, l.length - 1) : l);
            if (crlf && !final_newline && lines.length > 0) {   // the last line had no line end: its CR (if any) is text
                var last = body.substring (body.last_index_of ("\n") + 1);
                lines[lines.length - 1] = last;
            }
            if (lines.length == 0)
                lines.add ("");
            lone_newline = final_newline && lines.length == 1 && lines[0] == "";
            cursor_ = Pos (0, 0);
            anchored = false;
            undo_steps = new GenericArray<Step> ();
            redo_steps = new GenericArray<Step> ();
            building = null;
            saved = given;
            changed_serial = uint.MAX;
            content_serial_++;
            loaded_serial = content_serial_;
            log_serial = {};
            log_first = {};
            log_took = {};
            log_before = {};
            serial_++;
            edited ();
        }

        /* The lines the edits since content serial `since` can have changed: from line
         * first on, all but the last same_end lines (which are as they were then, counted
         * from the end). false: it can't be told (it was loaded since, or that's too many
         * edits ago), so every line may have changed. */
        public bool changes_since (uint since, out int first, out int same_end) {
            var n = lines.length;
            first = n;
            same_end = 0;
            if (since == content_serial_)
                return true;
            if (since < loaded_serial || since > content_serial_)
                return false;
            var k = log_serial.length - (int) (content_serial_ - since);
            if (k < 0 || log_serial[k] != since + 1)
                return false;
            var lo = n;
            var tail = n;
            for (var i = k; i < log_serial.length; i++) {
                lo = int.min (lo, log_first[i]);
                tail = int.min (tail, log_before[i] - log_first[i] - log_took[i]);
            }
            first = int.min (lo, n);
            same_end = int.max (int.min (tail, n - first), 0);
            return true;
        }

        /* An edit made: lines first to first + took (of before) were replaced. */
        void log_edit (int first, int took, int before) {
            if (log_serial.length >= 2 * LOG) {   // the older half goes
                log_serial = log_serial[LOG:log_serial.length];
                log_first = log_first[LOG:log_first.length];
                log_took = log_took[LOG:log_took.length];
                log_before = log_before[LOG:log_before.length];
            }
            log_serial += content_serial_;
            log_first += first;
            log_took += took;
            log_before += before;
        }

        /* The text as a file holds it. */
        public string contents () {
            var sb = new StringBuilder.sized (64);
            var eol = crlf ? "\r\n" : "\n";
            for (var i = 0; i < lines.length; i++) {
                if (i > 0)
                    sb.append (eol);
                sb.append (lines[i]);
            }
            if (final_newline && (sb.len > 0 || lone_newline))
                sb.append (eol);
            return sb.str;
        }

        /* Whether the text differs from what was read or last saved. */
        public bool changed {
            get {
                if (changed_serial != content_serial) {
                    changed_cached = contents () != saved;
                    changed_serial = content_serial;
                }
                return changed_cached;
            }
        }

        /* The text was saved: `changed` is false until it's edited again (Undo back to
         * here makes it false again). what: the contents saved, if they're at hand. */
        public void mark_saved (string? what = null) {
            saved = what ?? contents ();
            changed_serial = uint.MAX;
        }

        // ── Reading ──

        public int line_count {
            get {
                return lines.length;
            }
        }

        /* Line i (no line end). */
        public unowned string line (int i) {
            return lines[i];
        }

        public Pos cursor {
            get {
                return cursor_;
            }
        }

        /* The selection's other end (where Shift + a key started); the cursor when nothing
         * is selected. */
        public Pos anchor {
            get {
                return anchored ? anchor_ : cursor_;
            }
        }

        public bool has_selection {
            get {
                return anchored && !anchor_.equal (cursor_);
            }
        }

        /* The selection's start and end, in order (both the cursor when nothing is
         * selected). */
        public void selection (out Pos start, out Pos end) {
            var a = anchor;
            if (a.compare (cursor_) <= 0) {
                start = a;
                end = cursor_;
            } else {
                start = cursor_;
                end = a;
            }
        }

        /* The selected text ("" when nothing is). */
        public string selected_text () {
            Pos a, b;
            selection (out a, out b);
            return range (a, b);
        }

        /* The text from a to b (a before b), lines joined by "\n". */
        public string range (Pos a, Pos b) {
            if (a.line == b.line)
                return lines[a.line].substring (a.col, b.col - a.col);
            var sb = new StringBuilder (lines[a.line].substring (a.col));
            for (var i = a.line + 1; i < b.line; i++) {
                sb.append_c ('\n');
                sb.append (lines[i]);
            }
            sb.append_c ('\n');
            sb.append (lines[b.line].substring (0, b.col));
            return sb.str;
        }

        /* The end of the text. */
        public Pos end_pos () {
            return Pos (lines.length - 1, lines[lines.length - 1].length);
        }

        /* p made valid: inside the text, at a cluster's start (the one it falls in). */
        public Pos clamp (Pos p) {
            if (p.line < 0)
                return Pos (0, 0);
            if (p.line >= lines.length)
                return end_pos ();
            unowned string s = lines[p.line];
            var col = p.col.clamp (0, s.length);
            while (col > 0 && !Tui.is_boundary (s, col))
                col--;
            return Pos (p.line, col);
        }

        // ── Moving ──

        /* The cursor to p; extend: the selection grows (Shift), else it goes. */
        public void move_to (Pos p, bool extend = false) {
            var to = clamp (p);
            if (extend && !anchored) {
                anchor_ = cursor_;
                anchored = true;
            } else if (!extend) {
                anchored = false;
            }
            cursor_ = to;
            serial_++;
        }

        /* The cursor and the anchor both, for a selection made at once. */
        public void select (Pos from, Pos to) {
            anchor_ = clamp (from);
            anchored = true;
            cursor_ = clamp (to);
            serial_++;
        }

        /* Ctrl + A */
        public void select_all () {
            select (Pos (0, 0), end_pos ());
        }

        /* Whether Backspace takes a cluster that starts with c a sign at a time, as text
         * fields do: a letter of Hindi, Thai and their like, where a syllable is typed sign
         * by sign. An emoji, or a letter with its accent, goes whole. */
        static bool by_sign (unichar c) {
            return c >= 0x900 && c <= 0xAAFF && c.type () == UnicodeType.OTHER_LETTER;
        }

        Pos before (Pos p) {
            if (p.col > 0)
                return Pos (p.line, Tui.cluster_start (lines[p.line], p.col));
            if (p.line > 0)
                return Pos (p.line - 1, lines[p.line - 1].length);
            return p;
        }

        Pos after (Pos p) {
            if (p.col < lines[p.line].length)
                return Pos (p.line, Tui.cluster_end (lines[p.line], p.col));
            if (p.line < lines.length - 1)
                return Pos (p.line + 1, 0);
            return p;
        }

        /* Left: one cluster back, or to the selection's start when there is one. */
        public void left (bool extend = false) {
            if (!extend && has_selection) {
                Pos a, b;
                selection (out a, out b);
                move_to (a);
                return;
            }
            move_to (before (cursor_), extend);
        }

        /* Right: one cluster on, or to the selection's end when there is one. */
        public void right (bool extend = false) {
            if (!extend && has_selection) {
                Pos a, b;
                selection (out a, out b);
                move_to (b);
                return;
            }
            move_to (after (cursor_), extend);
        }

        /* Where Ctrl + Left goes from p: the start of the word before it (across lines). */
        public Pos word_before (Pos p) {
            var q = p;
            while (!(q.line == 0 && q.col == 0)) {   // what isn't a word
                var b = before (q);
                if (b.line == q.line && word_at (lines[b.line], b.col))
                    break;
                q = b;
            }
            while (q.col > 0) {   // the word
                var b = before (q);
                if (!word_at (lines[b.line], b.col))
                    break;
                q = b;
            }
            return q;
        }

        /* Where Ctrl + Right goes from p: the end of the word after it (across lines). */
        public Pos word_after (Pos p) {
            var q = p;
            var end = end_pos ();
            while (!q.equal (end)) {
                if (q.col < lines[q.line].length && word_at (lines[q.line], q.col))
                    break;
                q = after (q);
            }
            while (q.col < lines[q.line].length && word_at (lines[q.line], q.col))
                q = after (q);
            return q;
        }

        /* Ctrl + Left */
        public void word_left (bool extend = false) {
            move_to (word_before (cursor_), extend);
        }

        /* Ctrl + Right */
        public void word_right (bool extend = false) {
            move_to (word_after (cursor_), extend);
        }

        /* The start of the cursor's line (layout.vala's Home goes to the visual row's). */
        public void line_start (bool extend = false) {
            move_to (Pos (cursor_.line, 0), extend);
        }

        /* The end of the cursor's line. */
        public void line_end (bool extend = false) {
            move_to (Pos (cursor_.line, lines[cursor_.line].length), extend);
        }

        /* Ctrl + Home */
        public void doc_start (bool extend = false) {
            move_to (Pos (0, 0), extend);
        }

        /* Ctrl + End */
        public void doc_end (bool extend = false) {
            move_to (end_pos (), extend);
        }

        /* The word at p selected (a double click); nothing when p isn't in one. */
        public void select_word_at (Pos p) {
            var q = clamp (p);
            unowned string s = lines[q.line];
            if (!word_at (s, q.col) && !(q.col > 0 && word_at (s, Tui.cluster_start (s, q.col)))) {
                move_to (q);
                return;
            }
            var a = q.col;
            while (a > 0 && word_at (s, Tui.cluster_start (s, a)))
                a = Tui.cluster_start (s, a);
            var b = q.col;
            while (b < s.length && word_at (s, b))
                b = Tui.cluster_end (s, b);
            select (Pos (q.line, a), Pos (q.line, b));
        }

        /* Line p.line selected, with its line end (a triple click). */
        public void select_line_at (Pos p) {
            var l = p.line.clamp (0, lines.length - 1);
            select (Pos (l, 0), l + 1 < lines.length ? Pos (l + 1, 0) : Pos (l, lines[l].length));
        }

        // ── Changing the text ──

        /* The position after s, put in at at. */
        static Pos end_of (Pos at, string s) {
            var nl = s.last_index_of_char ('\n');
            if (nl < 0)
                return Pos (at.line, at.col + s.length);
            var count = 0;
            for (var i = 0; i < s.length; i++)
                if (s[i] == '\n')
                    count++;
            return Pos (at.line + count, s.length - nl - 1);
        }

        /* a to b becomes s, without undo. → the end of s */
        Pos splice (Pos a, Pos b, string s) {
            var prefix = lines[a.line].substring (0, a.col);
            var suffix = lines[b.line].substring (b.col);
            var before = lines.length;
            if (!("\n" in s)) {
                lines[a.line] = prefix + s + suffix;
                if (b.line > a.line)
                    lines.remove_range (a.line + 1, b.line - a.line);
                content_serial_++;
                log_edit (a.line, b.line - a.line + 1, before);
                return Pos (a.line, a.col + s.length);
            }
            var pieces = s.split ("\n");
            var last = pieces.length - 1;
            var fresh = new GenericArray<string> (lines.length + last);
            for (var i = 0; i < a.line; i++)
                fresh.add (lines[i]);
            fresh.add (prefix + pieces[0]);
            for (var i = 1; i < last; i++)
                fresh.add (pieces[i]);
            fresh.add (pieces[last] + suffix);
            for (var i = b.line + 1; i < lines.length; i++)
                fresh.add (lines[i]);
            lines = fresh;
            content_serial_++;
            log_edit (a.line, b.line - a.line + 1, before);
            return Pos (a.line + last, pieces[last].length);
        }

        /* Edits from here to finish () make one undo step of this kind, or join the open
         * one: typing joins typing at the same place, until a pause, a move or another kind. */
        void begin (Kind kind) {
            var now = clock ();
            var top = undo_steps.length > 0 ? undo_steps[undo_steps.length - 1] : null;
            if (top != null && top.open && kind != Kind.OTHER && top.kind == kind && top.serial == serial_
                && now - top.last < PAUSE && !has_selection) {
                building = top;
            } else {
                if (top != null)
                    top.open = false;
                var step = new Step ();
                step.kind = kind;
                step.cursor_before = cursor_;
                step.anchor_before = anchor;
                step.selected_before = has_selection;
                undo_steps.add (step);
                if (undo_steps.length > HISTORY)
                    undo_steps.remove_index (0);
                building = step;
            }
            building.last = now;
        }

        /* a to b (a before b) becomes s, into the step being built. → the end of s */
        Pos change (Pos a, Pos b, string s) {
            var removed = range (a, b);
            if (removed == "" && s == "")
                return a;
            var changes = building.changes;
            var last = changes.length > 0 ? changes[changes.length - 1] : null;
            if (building.kind == Kind.TYPING && last != null && removed == "" && last.removed == ""
                && end_of (last.at, last.inserted).equal (a))
                last.inserted += s;   // one change for a run of typing
            else
                changes.add (new Change (a, removed, s));
            return splice (a, b, s);
        }

        /* The step is built: the cursor goes to `to`; keep: the selection's other end, when
         * the edit keeps a selection (indenting lines), else nothing is selected. */
        void finish (Pos to, Pos? keep = null) {
            cursor_ = to;
            unowned string at = lines[to.line];
            if (!Tui.is_boundary (at, to.col))   // a mark typed in front of joined the cluster: after it
                cursor_.col = Tui.cluster_end (at, Tui.cluster_start (at, to.col));
            anchored = keep != null && !keep.equal (to);
            if (anchored)
                anchor_ = keep;
            serial_++;
            var step = building;
            building = null;
            step.cursor_after = cursor_;
            step.anchor_after = anchor;
            step.selected_after = anchored;
            step.serial = serial_;
            if (step.kind == Kind.OTHER)
                step.open = false;
            if (step.changes.length == 0) {   // nothing changed after all
                undo_steps.remove (step);
                return;
            }
            redo_steps = new GenericArray<Step> ();
            edited ();
        }

        /* The selection removed (into the step being built). → where it was */
        Pos remove_selection () {
            Pos a, b;
            selection (out a, out b);
            if (!a.equal (b))
                change (a, b, "");
            return a;
        }

        /* Typed or pasted text as it goes in: valid UTF-8 (broken bytes become U+FFFD), and
         * CR LF and CR made LF. */
        static string plain_line_ends (string s) {
            var t = s.validate () ? s : s.make_valid ();
            if (!("\r" in t))
                return t;
            return t.replace ("\r\n", "\n").replace ("\r", "\n");
        }

        /* Typed text, in place of the selection. A run of typing is one undo step. */
        public void type_text (string s) {
            var text = plain_line_ends (s);
            if (text == "")
                return;
            begin ("\n" in text ? Kind.OTHER : Kind.TYPING);
            var at = remove_selection ();
            finish (change (at, at, text));
        }

        /* Pasted text, in place of the selection: an undo step of its own. CR LF and CR
         * become LF. */
        public void paste (string s) {
            var text = plain_line_ends (s);
            if (text == "" && !has_selection)
                return;
            begin (Kind.OTHER);
            var at = remove_selection ();
            finish (change (at, at, text));
        }

        /* Ctrl + X: the selected text, taken out ("" when nothing is selected). */
        public string cut () {
            var s = selected_text ();
            if (s == "")
                return "";
            begin (Kind.OTHER);
            finish (remove_selection ());
            return s;
        }

        /* Backspace: the selection, or the cluster before the cursor (at a line's start, the
         * line joins the one above). */
        public void backspace () {
            if (has_selection) {
                begin (Kind.OTHER);
                finish (remove_selection ());
                return;
            }
            var b = before (cursor_);
            if (b.equal (cursor_))
                return;
            if (b.line == cursor_.line && by_sign (lines[b.line].get_char (b.col)))
                b.col = prev_char (lines[b.line], cursor_.col);
            begin (Kind.BACKSPACE);
            finish (change (b, cursor_, ""));
        }

        /* Delete: the selection, or the cluster after the cursor (at a line's end, the next
         * line joins this one). */
        public void delete_forward () {
            if (has_selection) {
                begin (Kind.OTHER);
                finish (remove_selection ());
                return;
            }
            var a = after (cursor_);
            if (a.equal (cursor_))
                return;
            begin (Kind.DELETE);
            var at = cursor_;
            change (at, a, "");
            finish (at);
        }

        /* Ctrl + Backspace: the selection, or back to the start of the word before. */
        public void delete_word_back () {
            if (has_selection) {
                backspace ();
                return;
            }
            var b = word_before (cursor_);
            if (b.equal (cursor_))
                return;
            begin (Kind.OTHER);
            finish (change (b, cursor_, ""));
        }

        /* Ctrl + Delete: the selection, or on to the end of the word after. */
        public void delete_word_forward () {
            if (has_selection) {
                delete_forward ();
                return;
            }
            var a = word_after (cursor_);
            if (a.equal (cursor_))
                return;
            begin (Kind.OTHER);
            var at = cursor_;
            change (at, a, "");
            finish (at);
        }

        /* Enter. lists: a list item goes on ("- " → "- ", "1. " → "2. ", "- [x] " →
         * "- [ ] ", "> " → "> "), and an empty one ends instead (its marker goes); false in
         * a code block, where Enter is only a line end. An undo step of its own. */
        public void newline (bool lists = true) {
            begin (Kind.OTHER);
            var at = remove_selection ();
            unowned string l = lines[at.line];
            var item = lists ? list_item (l) : null;
            if (item == null || at.col < item.content || at.col < item.quote_end) {
                finish (change (at, at, "\n"));
                return;
            }
            var empty = l.substring (item.content).strip () == "";
            // a marker with no space after it is what's written there ("in" / "2026."), as yet
            if (empty && item.marker_start >= 0 && item.content == item.marker_end) {
                finish (change (at, at, "\n"));
                return;
            }
            if (empty) {   // an empty item: the list ends here
                var keep = item.marker_start >= 0 ? item.quote_end : quote_without_last (l, item.quote_end);
                var line_end = Pos (at.line, l.length);
                change (Pos (at.line, keep), line_end, "");
                finish (Pos (at.line, keep));
                return;
            }
            finish (change (at, at, "\n" + item.next (l)));
        }

        /* Where the quote markers of a quote line end with the last "> " taken off (the
         * ones before keep their space): where an empty quote line ends the quote. */
        static int quote_without_last (string l, int quote_end) {
            var i = quote_end;
            while (i > 0 && l[i - 1] == ' ')
                i--;
            if (i > 0 && l[i - 1] == '>')
                i--;
            return i;
        }

        /* The lines a selection covers, for indenting: first to last (a selection that ends
         * at a line's start leaves that line out). */
        void covered_lines (out int first, out int last) {
            Pos a, b;
            selection (out a, out b);
            first = a.line;
            last = b.line > a.line && b.col == 0 ? b.line - 1 : b.line;
        }

        /* Tab. lists: a list item (or every line of a selection over several lines) goes in
         * by two spaces; elsewhere Tab puts in two spaces. */
        public void tab (bool lists = true) {
            int first, last;
            covered_lines (out first, out last);
            var item = lists ? list_item (lines[first]) : null;
            if (first != last || (item != null && item.marker_start >= 0)) {
                indent (first, last, true);
                return;
            }
            begin (Kind.TYPING);
            var at = remove_selection ();
            finish (change (at, at, "  "));
        }

        /* Shift + Tab: the list item, the line or the selected lines come out by two spaces
         * (or a tab), where they have them. */
        public void untab () {
            int first, last;
            covered_lines (out first, out last);
            indent (first, last, false);
        }

        /* Where a line's indentation starts: after its quote markers. */
        static int indent_at (string l) {
            var it = list_item (l);
            return it != null ? it.quote_end : 0;
        }

        void indent (int first, int last, bool deeper) {
            var cur = cursor_;
            var anc = anchor_;
            var had = anchored;
            begin (Kind.OTHER);
            for (var i = first; i <= last; i++) {
                unowned string l = lines[i];
                var at = indent_at (l);
                int delta;
                if (deeper) {
                    if (l.length == 0 && first != last)
                        continue;   // empty lines in a selection stay empty
                    change (Pos (i, at), Pos (i, at), "  ");
                    delta = 2;
                } else {
                    var n = 0;
                    if (at < l.length && l[at] == '\t')
                        n = 1;
                    else
                        while (n < 2 && at + n < l.length && l[at + n] == ' ')
                            n++;
                    if (n == 0)
                        continue;
                    change (Pos (i, at), Pos (i, at + n), "");
                    delta = -n;
                }
                if (cur.line == i && cur.col >= at)
                    cur.col = int.max (at, cur.col + delta);
                if (anc.line == i && anc.col >= at)
                    anc.col = int.max (at, anc.col + delta);
            }
            if (had)   // the selection stays over the lines
                finish (cur, anc);
            else
                finish (cur);
        }

        // ── Undo and Redo ──

        public bool can_undo {
            get {
                return undo_steps.length > 0;
            }
        }

        public bool can_redo {
            get {
                return redo_steps.length > 0;
            }
        }

        void restore (Pos cursor, Pos anchor, bool selected) {
            cursor_ = clamp (cursor);
            anchor_ = clamp (anchor);
            anchored = selected;
            serial_++;
        }

        /* Ctrl + Z: the last step taken back; the cursor and selection as they were before
         * it. → false when there's nothing to undo */
        public bool undo () {
            if (undo_steps.length == 0)
                return false;
            var step = undo_steps[undo_steps.length - 1];
            undo_steps.remove_index (undo_steps.length - 1);
            step.open = false;
            for (var i = step.changes.length - 1; i >= 0; i--) {
                var c = step.changes[i];
                splice (c.at, end_of (c.at, c.inserted), c.removed);
            }
            restore (step.cursor_before, step.anchor_before, step.selected_before);
            redo_steps.add (step);
            edited ();
            return true;
        }

        /* Ctrl + Y: the last undone step made again. → false when there's nothing to redo */
        public bool redo () {
            if (redo_steps.length == 0)
                return false;
            var step = redo_steps[redo_steps.length - 1];
            redo_steps.remove_index (redo_steps.length - 1);
            foreach (var c in step.changes.data)
                splice (c.at, end_of (c.at, c.removed), c.inserted);
            restore (step.cursor_after, step.anchor_after, step.selected_after);
            step.serial = serial_;
            undo_steps.add (step);
            edited ();
            return true;
        }

        // ── Find ──

        static unichar[] folded (string s) {
            unichar[] out_chars = {};
            var i = 0;
            unichar c;
            while (s.get_next_char (ref i, out c))
                out_chars += c.tolower ();
            return out_chars;
        }

        /* The end of a match of q at byte i of s, or -1 (case left aside; a match starts and
         * ends where clusters do). */
        static int match_at (string s, int i, unichar[] q) {
            var j = i;
            foreach (var qc in q) {
                unichar c;
                if (!s.get_next_char (ref j, out c) || c.tolower () != qc)
                    return -1;
            }
            return Tui.is_boundary (s, i) && Tui.is_boundary (s, j) ? j : -1;
        }

        /* Every match of query in line l, as start, end pairs (not overlapping). */
        int[] matches_in (int l, unichar[] q) {
            int[] found = {};
            unowned string s = lines[l];
            var n = s.length;
            var i = 0;
            while (i < n) {
                var e = match_at (s, i, q);
                if (e > i) {
                    found += i;
                    found += e;
                    i = e;
                } else {
                    i = next_char (s, i);
                }
            }
            return found;
        }

        /* Ctrl + F: the next match of query after the selection (before it, backward),
         * found whatever the case, round past the end, and selected. → false when there's
         * none */
        public bool find (string query, bool backward = false) {
            if (query == "")
                return false;
            var q = folded (query);
            Pos a, b;
            selection (out a, out b);
            var n = lines.length;
            for (var k = 0; k <= n; k++) {
                if (!backward) {   // from the selection's end; back round to the line it's on
                    var l = (b.line + k) % n;
                    var m = matches_in (l, q);
                    for (var i = 0; i < m.length; i += 2) {
                        if ((k == 0 && m[i] < b.col) || (k == n && m[i] >= b.col))
                            continue;
                        select (Pos (l, m[i]), Pos (l, m[i + 1]));
                        return true;
                    }
                } else {   // from the selection's start, backward
                    var l = ((a.line - k) % n + n) % n;
                    var m = matches_in (l, q);
                    for (var i = m.length - 2; i >= 0; i -= 2) {
                        if ((k == 0 && m[i + 1] > a.col) || (k == n && m[i + 1] <= a.col))
                            continue;
                        select (Pos (l, m[i]), Pos (l, m[i + 1]));
                        return true;
                    }
                }
            }
            return false;
        }

        /* How many matches of query there are (whatever the case). */
        public int count_matches (string query) {
            if (query == "")
                return 0;
            var q = folded (query);
            var count = 0;
            for (var l = 0; l < lines.length; l++)
                count += matches_in (l, q).length / 2;
            return count;
        }

        /* Which match of query the selection is, from 1 ("2 of 5"); 0 when it isn't one. */
        public int match_number (string query) {
            if (query == "" || !has_selection)
                return 0;
            Pos a, b;
            selection (out a, out b);
            if (a.line != b.line)
                return 0;
            var q = folded (query);
            var count = 0;
            for (var l = 0; l <= a.line; l++) {
                var m = matches_in (l, q);
                for (var i = 0; i < m.length; i += 2) {
                    count++;
                    if (l == a.line && m[i] == a.col)
                        return m[i + 1] == b.col ? count : 0;
                }
            }
            return 0;
        }
    }
}
