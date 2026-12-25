/* layout.vala — a Text soft-wrapped for a width in terminal cells: its visual rows, the
 * cursor's cell, and the moves that go by what's on the screen (Up and Down keep the
 * column they started at, Home and End go to the row's ends, Page Up and Down by a
 * screen), and a cell back to a place in the text for a mouse click.
 *
 * A row breaks after spaces where it can, else at the width; a wide character (CJK, an
 * emoji) is never split, and zero-width marks stay with the character before them.
 * A tab is drawn to the next multiple of 4 cells (from the row's start), a control
 * character as its picture (␛ for Esc), so nothing in the text is invisible. Rows hold
 * at most width - 1 cells: the last column is left for the cursor at a row's end.
 * Spaces at a break hang past it (they show where they fit).
 *
 * Widths are Tui.cluster_width's: what tools/tui.vala's Screen draws, as the terminal does. */
namespace Notes {

    /* A visual row: bytes start to end of a line. */
    public struct Row {
        public int line;
        public int start;
        public int end;
    }

    /* Each cluster of a row, for drawing: its cell x in the row, the cells it takes, its
     * bytes in the line, and what to draw (a tab's spaces, a control character's picture). */
    public delegate void ClusterFn (int x, int cells, int start, int end, string shown);

    /* The row starts of a line at one width (the first is 0). */
    class Breaks {
        public int[] starts;
    }

    public class Layout : Object {
        public Text text { get; private set; }

        int width_;
        Row[] rows = {};
        int[] first_row = {};    // per line, its first row; one more at the end: the row count
        uint built_serial = uint.MAX;
        int built_width = -1;
        HashTable<string, Breaks> cache = new HashTable<string, Breaks> (str_hash, str_equal);
        Breaks[] per_line = {};   // each line's row starts, as built last

        // Up and Down keep the column they started at, while the cursor only moves by them
        int goal_x = -1;
        uint goal_serial = uint.MAX;
        // the cursor at a row's end is drawn there, not at the next row's start (End, Up and
        // Down to a short row, a click past a row's end), while it stays where it was put
        bool sticky_end;
        uint sticky_serial = uint.MAX;

        public Layout (Text text, int width) {
            this.text = text;
            width_ = int.max (width, 1);
        }

        /* The cells a row has, the cursor's column included. */
        public int width {
            get {
                return width_;
            }
            set {
                width_ = int.max (value, 1);
            }
        }

        /* The cells a row's text may take: one is left for the cursor. */
        int room {
            get {
                return int.max (width_ - 1, 1);
            }
        }

        // ── Clusters' cells ──

        /* The cells the cluster s[i:j] takes at cell x of its row. */
        static int cells_at (string s, int i, int j, int x) {
            var c = s.get_char (i);
            if (c == '\t')
                return 4 - x % 4;
            if (Tui.is_control (c))
                return 1;
            return int.max (Tui.cluster_width (s, i, j), 1);   // marks with nothing before them: on a space
        }

        /* The same, and what's drawn. */
        static int cells_of (string s, int i, int j, int x, out string shown) {
            var w = cells_at (s, i, j, x);
            var c = s.get_char (i);
            if (c == '\t') {
                shown = string.nfill (w, ' ');
            } else if (Tui.is_control (c)) {
                unichar pic = c < 0x20 ? 0x2400 + c : (c == 0x7f ? 0x2421 : 0xFFFD);
                shown = pic.to_string ();
            } else {
                shown = (Tui.cluster_width (s, i, j) == 0 ? " " : "") + s.substring (i, j - i);
            }
            return w;
        }

        static bool is_space (string s, int i) {
            return s[i] == ' ' || s[i] == '\t';
        }

        /* Where the rows of s start, for rows of at most `room` cells. */
        static int[] wrap (string s, int room) {
            int[] starts = {0};
            var start = 0;
            var x = 0;
            var brk = -1;   // just after the last spaces in this row: a place to break
            var i = 0;
            var n = s.length;
            while (i < n) {
                var j = Tui.cluster_end (s, i);
                var w = cells_at (s, i, j, x);
                if (is_space (s, i)) {   // spaces hang past the edge; a row may break after them
                    x += w;
                    brk = j;
                    i = j;
                    continue;
                }
                if (x + w > room && i > start) {
                    start = brk > start ? brk : i;
                    starts += start;
                    x = 0;
                    brk = -1;
                    i = start;
                    continue;
                }
                x += w;
                i = j;
            }
            return starts;
        }

        /* The rows, made again if the text or the width changed: after an edit, only the
         * lines it changed are wrapped again (Text.changes_since). */
        void build () {
            if (built_serial == text.content_serial && built_width == width_)
                return;
            var n = text.line_count;
            var count = 0;
            var lines = new Breaks[n];
            var first = 0, same_end = 0;
            if (built_width == width_ && per_line.length > 0 && text.changes_since (built_serial, out first, out same_end)) {
                same_end = int.min (same_end, int.min (n - first, per_line.length - first));
                var shift = n - per_line.length;
                for (var l = 0; l < n; l++) {
                    if (l < first) {
                        lines[l] = per_line[l];
                    } else if (l >= n - same_end) {
                        lines[l] = per_line[l - shift];
                    } else {
                        lines[l] = new Breaks ();
                        lines[l].starts = wrap (text.line (l), room);
                    }
                    count += lines[l].starts.length;
                }
            } else {
                if (built_width != width_)
                    cache = new HashTable<string, Breaks> (str_hash, str_equal);
                var fresh = new HashTable<string, Breaks> (str_hash, str_equal);
                for (var l = 0; l < n; l++) {
                    unowned string s = text.line (l);
                    Breaks? b = fresh.lookup (s) ?? cache.lookup (s);
                    if (b == null) {
                        b = new Breaks ();
                        b.starts = wrap (s, room);
                    }
                    fresh.insert (s, b);
                    lines[l] = b;
                    count += b.starts.length;
                }
                cache = fresh;
            }
            per_line = lines;
            rows = new Row[count];
            first_row = new int[n + 1];
            var r = 0;
            for (var l = 0; l < n; l++) {
                first_row[l] = r;
                unowned int[] starts = per_line[l].starts;
                var len = text.line (l).length;
                for (var k = 0; k < starts.length; k++) {
                    rows[r].line = l;
                    rows[r].start = starts[k];
                    rows[r].end = k + 1 < starts.length ? starts[k + 1] : len;
                    r++;
                }
            }
            first_row[n] = r;
            built_serial = text.content_serial;
            built_width = width_;
        }

        // ── Rows ──

        public int row_count {
            get {
                build ();
                return rows.length;
            }
        }

        /* Visual row i. */
        public Row row (int i) {
            build ();
            return rows[i.clamp (0, rows.length - 1)];
        }

        /* Whether row r is a line's last. */
        public bool ends_line (int r) {
            build ();
            return r + 1 >= rows.length || rows[r + 1].line != rows[r].line;
        }

        /* The row p is on (a place where a line wraps is at the start of the next row). */
        public int row_of (Pos p) {
            build ();
            var l = p.line.clamp (0, text.line_count - 1);
            var r = first_row[l];
            while (r + 1 < first_row[l + 1] && rows[r + 1].start <= p.col)
                r++;
            return r;
        }

        /* Each cluster of row r, for drawing. */
        public void clusters (int r, ClusterFn fn) {
            build ();
            var row = rows[r.clamp (0, rows.length - 1)];
            unowned string s = text.line (row.line);
            var x = 0;
            var i = row.start;
            while (i < row.end) {
                var j = Tui.cluster_end (s, i);
                string shown;
                var w = cells_of (s, i, j, x, out shown);
                fn (x, w, i, j, shown);
                x += w;
                i = j;
            }
        }

        /* The cell x of p in row r (p in it): past a row's end when spaces hang there. */
        public int x_of (Pos p, int r) {
            build ();
            var row = rows[r.clamp (0, rows.length - 1)];
            unowned string s = text.line (row.line);
            var x = 0;
            var i = row.start;
            while (i < row.end && i < p.col) {
                var j = Tui.cluster_end (s, i);
                x += cells_at (s, i, j, x);
                i = j;
            }
            return x;
        }

        /* The cells row r's text takes. */
        public int row_cells (int r) {
            var row = this.row (r);
            return x_of (Pos (row.line, row.end), r);
        }

        /* The place in row r nearest cell x: the start of the cluster x falls in, or the
         * row's end past its text (a click, or Up and Down). */
        public Pos pos_at (int r, int x) {
            build ();
            var row = rows[r.clamp (0, rows.length - 1)];
            unowned string s = text.line (row.line);
            var cx = 0;
            var i = row.start;
            while (i < row.end) {
                var j = Tui.cluster_end (s, i);
                var w = cells_at (s, i, j, cx);
                if (x < cx + w)
                    return Pos (row.line, i);
                cx += w;
                i = j;
            }
            return Pos (row.line, row.end);
        }

        // ── The cursor ──

        bool sticking () {
            return sticky_end && sticky_serial == text.serial;
        }

        /* The row the cursor is drawn on. */
        public int cursor_row () {
            var p = text.cursor;
            var r = row_of (p);
            if (sticking () && r > first_row[p.line] && rows[r].start == p.col)
                return r - 1;
            return r;
        }

        /* The cursor's cell: its row, and its x in the row (at most width - 1). */
        public void cursor_cell (out int r, out int x) {
            r = cursor_row ();
            x = int.min (x_of (text.cursor, r), width_ - 1);
        }

        /* The cursor to p in row r; at r's end (before the next row's start), drawn there. */
        void put (Pos p, int r, bool extend) {
            text.move_to (p, extend);
            sticky_end = !ends_line (r) && text.cursor.col == rows[r].end;
            sticky_serial = text.serial;
        }

        /* The column Up and Down aim for: where the first of them started. */
        int goal () {
            if (goal_serial != text.serial || goal_x < 0)
                goal_x = x_of (text.cursor, cursor_row ());
            return goal_x;
        }

        void vertical (int to, bool extend) {
            var x = goal ();
            put (pos_at (to, x), to, extend);
            goal_x = x;
            goal_serial = text.serial;
        }

        /* Up: the row above, at the column it started from; on the first row, the start. */
        public void up (bool extend = false) {
            var r = cursor_row ();
            if (r == 0) {
                text.move_to (Pos (0, 0), extend);
                return;
            }
            vertical (r - 1, extend);
        }

        /* Down: the row below, at the column it started from; on the last row, the end. */
        public void down (bool extend = false) {
            var r = cursor_row ();
            if (r + 1 >= row_count) {
                text.move_to (text.end_pos (), extend);
                return;
            }
            vertical (r + 1, extend);
        }

        /* Page Up: rows (a screen) up, at the column it started from. */
        public void page_up (int rows, bool extend = false) {
            var r = cursor_row ();
            if (r == 0) {
                text.move_to (Pos (0, 0), extend);
                return;
            }
            vertical (int.max (r - int.max (rows, 1), 0), extend);
        }

        /* Page Down: rows (a screen) down, at the column it started from. */
        public void page_down (int rows, bool extend = false) {
            var r = cursor_row ();
            if (r + 1 >= row_count) {
                text.move_to (text.end_pos (), extend);
                return;
            }
            vertical (int.min (r + int.max (rows, 1), row_count - 1), extend);
        }

        /* Home: the start of the cursor's row. */
        public void home (bool extend = false) {
            var r = cursor_row ();
            put (Pos (rows[r].line, rows[r].start), r, extend);
        }

        /* End: the end of the cursor's row. */
        public void end (bool extend = false) {
            var r = cursor_row ();
            put (Pos (rows[r].line, rows[r].end), r, extend);
        }

        /* A click (or a drag, extend) at cell x of row r. */
        public void click (int r, int x, bool extend = false) {
            build ();
            var to = r.clamp (0, rows.length - 1);
            put (pos_at (to, x), to, extend);
        }

        /* The first row to show, for a view `height` rows high whose first row is now
         * `top`, so that the cursor's row is in it. */
        public int scroll (int top, int height) {
            var r = cursor_row ();
            var h = int.max (height, 1);
            var t = top.clamp (0, int.max (row_count - 1, 0));
            if (r < t)
                return r;
            if (r >= t + h)
                return r - h + 1;
            return t;
        }
    }
}
