/* field.vala — the one-line text field of hyppuccin's terminal apps: Notes' list search
 * and its editor's find, and Files' fields (rename, new folder, find, go to). It's a Text
 * (text.vala) kept to one line, so its keys are the editor's own: typing, Backspace,
 * Shift + an arrow selects, Ctrl + an arrow moves by a word, Ctrl + A selects all, with
 * the editor's Undo. It draws nothing itself: an app draws its value (Tui.search_field,
 * or Tui.Screen.put in a row) and then its selection over it (mark_selection). The
 * clipboard keys are the app's, which knows its clipboard: Ctrl + C copies
 * text.selected_text (), Ctrl + X text.cut (), Ctrl + V paste (). */
namespace Notes {

    public class Field : Object {
        public Text text = new Text ();

        /* What it holds. */
        public string value {
            get {
                return text.line (0);
            }
        }

        /* Hold s (made one line), the cursor at its end. */
        public void set_value (string s) {
            text.load (one_line (s));
            text.doc_end ();
        }

        /* s on one line: each line end a space (broken UTF-8, a file's odd name, made U+FFFD). */
        public static string one_line (string s) {
            var t = s.validate () ? s : s.make_valid ();
            return t.replace ("\r\n", " ").replace ("\n", " ").replace ("\r", " ");
        }

        /* The field's part of a key: typing, Backspace (Ctrl: a word), Left and Right
         * (Shift selects, Ctrl by word), Home and End when home_end, Ctrl + A, a paste.
         * → whether it took the key; edited: its value changed. */
        public bool key (Tui.Key k, bool home_end, out bool edited) {
            var before = value;
            edited = false;
            var shift = (k.mods & Tui.Mods.SHIFT) != 0;
            var ctrl = (k.mods & Tui.Mods.CTRL) != 0;
            if (k.is_text ()) {
                text.type_text (k.ch.to_string ());
            } else if (k.kind == Tui.KeyKind.PASTE) {
                text.paste (one_line (k.text));
            } else if (k.kind == Tui.KeyKind.BACKSPACE) {
                if (ctrl || (k.mods & Tui.Mods.ALT) != 0)
                    text.delete_word_back ();
                else
                    text.backspace ();
            } else if (k.kind == Tui.KeyKind.LEFT) {
                if (ctrl)
                    text.word_left (shift);
                else
                    text.left (shift);
            } else if (k.kind == Tui.KeyKind.RIGHT) {
                if (ctrl)
                    text.word_right (shift);
                else
                    text.right (shift);
            } else if (home_end && k.kind == Tui.KeyKind.HOME) {
                text.line_start (shift);
            } else if (home_end && k.kind == Tui.KeyKind.END) {
                text.line_end (shift);
            } else if (k.matches_char ('a', Tui.Mods.CTRL)) {
                text.select_all ();
            } else {
                return false;
            }
            edited = value != before;
            return true;
        }

        /* A field's clipboard and history keys: Ctrl + C, X, V, Z, Y. → whether it took the
         * key; taken: what goes on the clipboard ("": nothing); wants: the app reads the
         * clipboard, then calls paste (). */
        public bool text_key (Tui.Key k, out string taken, out bool wants) {
            taken = "";
            wants = false;
            if (k.kind != Tui.KeyKind.CHAR || k.mods != Tui.Mods.CTRL)
                return false;
            switch (k.ch) {
            case 'c':
                taken = text.selected_text ();
                return true;
            case 'x':
                taken = text.cut ();
                return true;
            case 'v':
                wants = true;
                return true;
            case 'z':
                text.undo ();
                return true;
            case 'y':
                text.redo ();
                return true;
            default:
                return false;
            }
        }

        /* Text put in for Ctrl + V. */
        public void paste (string s) {
            text.paste (one_line (s));
        }

        static bool is_value (Tui.Screen s, int x, int y) {
            return s.style_at (x, y).fg == "bright" || s.is_wide (x - 1, y) && s.style_at (x - 1, y).fg == "bright";
        }

        /* Its selection drawn on the selection background, over the value already drawn
         * on row y of s with the cursor at cell cursor_x (Tui.search_field's answer): its cells
         * from the cursor's cell. In a scrolled text only those that show: a value is
         * `bright`, and what's round it (the glyph, the count, the box) isn't. */
        public void mark_selection (Tui.Screen s, int y, int cursor_x) {
            if (!text.has_selection)
                return;
            Pos a, b;
            text.selection (out a, out b);
            var v = value;
            var cur = text.cursor.col;
            var start_x = cursor_x - Tui.text_width (v.substring (0, cur));
            var x0 = start_x + Tui.text_width (v.substring (0, a.col));
            var x1 = start_x + Tui.text_width (v.substring (0, b.col));
            // from the cursor out, as far as the value shows: another field can be on this row
            var from = cursor_x, to = cursor_x;
            while (from > int.max (x0, 0) && is_value (s, from - 1, y))
                from--;
            while (to < int.min (x1, s.width) && is_value (s, to, y))
                to++;
            for (var x = from; x < to; x++) {
                var st = s.style_at (x, y);
                st.bg = "accent_bg";   // selected text
                var cell = s.cell_text (x, y);
                if (cell != "")
                    s.put (x, y, cell, st, s.is_wide (x, y) ? 2 : 1);
            }
        }
    }
}
