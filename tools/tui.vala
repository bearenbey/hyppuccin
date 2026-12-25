/* tui.vala — the kit in terminal cells (DESIGN.md › The kit, Exceptions › Terminal and
 * editor colours): hyppuccin's own terminal apps (Notes, Files, Music, Videos, Logs) draw
 * with it. It talks to the terminal itself, with GLib and termios only: raw mode, the alternate screen, keys
 * and the mouse, a screen of cells drawn by difference, the theme's colour roles (live,
 * from desktop/theme.ini) and the pieces: box, caption, row (chosen, marked), search
 * field, status line, meter, the confirm pill, empty state; and when, a time in words.
 * Keys on screen: a hint ("Undo Ctrl + Z", the status line's Undo is one), the Key bar
 * (the last line: the keys for what can be done now) and the cheatsheet (F1: every key,
 * as Neovim's), both fed by one table of an app's keys (Tui.Keys).
 *
 * How an app uses it:
 *
 *   var term = new Tui.Terminal ();          // stdin and stdout
 *   term.start ();                           // raw mode, the alternate screen, the mouse
 *   var screen = new Tui.Screen (term.width, term.height);
 *   term.key.connect ((k) => { … draw (); });            // every key, paste and click
 *   term.resized.connect ((w, h) => { screen.resize (w, h); draw (); });
 *   term.ending.connect ((sig) => { … save … });         // SIGTERM, SIGHUP, SIGINT
 *   draw () { screen.clear (); Tui.row (screen, …); …; screen.set_cursor (x, y);
 *             term.present (screen); }                    // only what changed is sent
 *   new MainLoop ().run ();  …  term.stop ();
 *
 * Colours are roles of the theme (Tui.Style's fg and bg: "accent", "muted"…), never
 * colours: a theme change redraws by itself. Whatever ends the program (stop (), exit (),
 * a signal, a crash), the terminal gets its modes back. */

namespace Tui {

    /* How a cell looks. fg and bg name a colour role of the theme (desktop/theme.ini
     * [colors]: "accent", "teal", "muted", "base"…); null is the terminal's own. There's
     * no italic (DESIGN.md › Type). */
    public struct Style {
        public string? fg;
        public string? bg;
        public bool bold;
        public bool underline;
        public bool strike;

        public Style (string? fg = null, string? bg = null, bool bold = false) {
            this.fg = fg;
            this.bg = bg;
            this.bold = bold;
            this.underline = false;
            this.strike = false;
        }
    }

    const unichar SOFT_HYPHEN = 0xAD;   // where a word may break: kitty draws nothing for it, tmux a cell

    /* The cells a character takes on its own: 0 for a combining mark or another
     * zero-width character (it joins the one before; in kitty's count a soft hyphen and a
     * vowel sign that takes room, as Hindi's ा, are too: cells_rule), 2 for a wide one (CJK, emoji, and
     * the hands and people a skin tone can follow, ☝ ✌ ⛹, which kitty and tmux draw wide
     * too), 1 for the rest. A control character takes none: it isn't drawn. What a
     * terminal draws is clusters (cluster_width); this is a cluster's first character. */
    public int cell_width (unichar c) {
        if (c < 0x20 || (c >= 0x7f && c < 0xa0))
            return 0;
        if (c.iszerowidth ())
            return 0;
        if ((c == SOFT_HYPHEN || (c >= 0x900 && c.type () == UnicodeType.SPACING_MARK)) && cells_rule () == Cells.KITTY)
            return 0;
        if (c.iswide ())
            return 2;
        return c >= 0x261D && c.break_type () == UnicodeBreakType.EMOJI_BASE ? 2 : 1;
    }


    // ── Clusters: what the terminal draws as one ─────────────────────────
    //
    // A terminal draws a character together with what joins it: combining accents, emoji
    // selectors (U+FE0F, U+FE0E), a skin tone, emoji joined by a zero-width joiner (U+200D),
    // a flag's two letters. Such a cluster takes one or two cells, never more, and is never
    // split: the cursor steps over it, a row never breaks in it, and Backspace takes it whole
    // (a syllable of Hindi and its like goes sign by sign: notes/text.vala).
    //
    // kitty and tmux agree on what notes hold (an accent; 👍🏽, 👨‍👩‍👧 and 🇬🇧 in 2 cells;
    // ❤️ widened by its selector), and differ at the edges. kitty groups as Unicode does: a
    // skin tone joins whatever is before it, a lone flag letter takes 2 cells, U+FE0E makes
    // an emoji narrow, U+FE0F widens only what can be an emoji, a joiner joins emoji only, a
    // vowel sign joins its letter, letters round a virama are one (क्ष), and a soft hyphen
    // takes no cell. tmux 3.8 joins a skin tone to an emoji only, takes 1 cell for a lone flag
    // letter, widens anything before U+FE0F, joins anything but ASCII to a joiner, and gives
    // a vowel sign and a soft hyphen a cell each. Inside tmux what counts is tmux's count (it
    // draws the screen kitty shows); elsewhere kitty's.

    /* Whose count of a cluster's cells: kitty's (and other terminals', which group as
     * Unicode does) or tmux's. */
    public enum Cells {
        KITTY,
        TMUX
    }

    int cells_state = -1;   // -1: not looked at yet

    /* The count this terminal keeps: inside tmux ($TMUX, or TERM tmux… or screen…),
     * tmux's; elsewhere kitty's. */
    public Cells detect_cells () {
        var term = Environment.get_variable ("TERM") ?? "";
        var in_tmux = (Environment.get_variable ("TMUX") ?? "") != "" || term.has_prefix ("tmux")
                      || term.has_prefix ("screen");
        return in_tmux ? Cells.TMUX : Cells.KITTY;
    }

    /* The count followed (detect_cells (), looked at once). */
    public Cells cells_rule () {
        if (cells_state < 0)
            cells_state = detect_cells ();
        return (Cells) cells_state;
    }

    /* Count as rule says, whatever the environment says (for checks). */
    public void set_cells_rule (Cells rule) {
        cells_state = rule;
    }

    const unichar ZWJ = 0x200D;

    /* A control character (C0, DEL, C1): it isn't drawn, and it's a cluster of its own. */
    public bool is_control (unichar c) {
        return c < 0x20 || (c >= 0x7f && c < 0xa0);
    }

    /* A zero-width mark: it joins the character before it (a combining accent, an emoji
     * selector, the zero-width joiner). */
    public bool is_mark (unichar c) {
        return !is_control (c) && cell_width (c) == 0;
    }

    bool is_tone (unichar c) {   // an emoji skin tone (Fitzpatrick 1–2 to 6)
        return c >= 0x1F3FB && c <= 0x1F3FF;
    }

    bool is_regional (unichar c) {   // a flag's letter
        return c >= 0x1F1E6 && c <= 0x1F1FF;
    }

    // Unicode's Extended_Pictographic below U+1F000, as first, last pairs (the Dingbats
    // and Miscellaneous Symbols blocks whole)
    const unichar[] PICTOGRAPHS = {0xA9, 0xA9, 0xAE, 0xAE, 0x203C, 0x203C, 0x2049, 0x2049, 0x2122, 0x2122,
                                   0x2139, 0x2139, 0x2194, 0x2199, 0x21A9, 0x21AA, 0x231A, 0x231B, 0x2328, 0x2328,
                                   0x2388, 0x2388, 0x23CF, 0x23CF, 0x23E9, 0x23F3, 0x23F8, 0x23FA, 0x24C2, 0x24C2,
                                   0x25AA, 0x25AB, 0x25B6, 0x25B6, 0x25C0, 0x25C0, 0x25FB, 0x25FE, 0x2600, 0x27BF,
                                   0x2934, 0x2935, 0x2B05, 0x2B07, 0x2B1B, 0x2B1C, 0x2B50, 0x2B50, 0x2B55, 0x2B55,
                                   0x3030, 0x3030, 0x303D, 0x303D, 0x3297, 0x3297, 0x3299, 0x3299};

    /* A character that can be an emoji (Unicode's Extended_Pictographic, near enough):
     * what a joiner joins, and what U+FE0F widens in kitty. */
    bool is_pictograph (unichar c) {
        if (c >= 0x1F000 && c <= 0x1FAFF)
            return !is_regional (c) && !is_tone (c);
        if (c < 0xA9 || c > 0x3299)
            return false;
        for (var k = 0; k < PICTOGRAPHS.length; k += 2)
            if (c >= PICTOGRAPHS[k] && c <= PICTOGRAPHS[k + 1])
                return true;
        return false;
    }

    // Unicode's conjunct linkers: the viramas (Devanagari, Bengali, Gujarati, Oriya, Telugu,
    // Malayalam, Myanmar, Khmer, Tai Tham, Balinese, Sundanese, Javanese, Meetei Mayek) that
    // make one of the letters around them
    const unichar[] LINKERS = {0x94D, 0x9CD, 0xACD, 0xB4D, 0xC4D, 0xD4D, 0x1039, 0x17D2, 0x1A60, 0x1B44, 0x1BAB,
                               0xA9C0, 0xAAF6};

    /* Whether the letter c at byte i of s joins the letter before it by a virama (Unicode's
     * GB9c, near enough): between them only marks, one of them a linker of their script. */
    bool conjunct (string s, int i, unichar c) {
        if (c < 0x900 || c > 0xAAFF || c.type () != UnicodeType.OTHER_LETTER)
            return false;
        var linked = false;
        var p = i;
        while (p > 0) {
            p = utf8_prev (s, p);
            var b = s.get_char (p);
            if (b.type () == UnicodeType.OTHER_LETTER)
                return linked && b.get_script () == c.get_script ();
            if (b != ZWJ && b.type () != UnicodeType.NON_SPACING_MARK && !(b in LINKERS))
                return false;
            linked = linked || b in LINKERS;
        }
        return false;
    }

    // a character's bytes only: a cut-off one at the end of s is never stepped past it. The
    // loops below look for the text's end as they go: s.length counts it all, each time
    int utf8_next (string s, int i) {
        if (s[i] == '\0')
            return i;
        var j = i + 1;
        while ((((uchar) s[j]) & 0xC0) == 0x80)
            j++;
        return j;
    }

    int utf8_prev (string s, int i) {
        var j = i - 1;
        while (j > 0 && (((uchar) s[j]) & 0xC0) == 0x80)
            j--;
        return int.max (j, 0);
    }

    /* Whether the character at byte i of s (a character's start, i > 0) joins the cluster
     * before it: a zero-width mark does, and so do a skin tone, an emoji after a joiner, a
     * letter after a virama and a flag's second letter, as the terminal counts them (cells_rule); nothing joins a tab
     * or a control character, and they join nothing. */
    bool joins (string s, int i) {
        var c = s.get_char (i);
        if (c == '\t' || is_control (c))
            return false;
        var p = utf8_prev (s, i);
        var pc = s.get_char (p);
        if (pc == '\t' || is_control (pc))
            return false;
        if (is_mark (c))
            return true;
        var tmux = cells_rule () == Cells.TMUX;
        if (!tmux && ((c == 0xFF9E || c == 0xFF9F) || conjunct (s, i, c)))   // and ｶﾞ's halfwidth voice marks
            return true;
        if (pc == ZWJ) {
            if (tmux)   // tmux joins anything but ASCII to a joiner
                return c >= 0x80;
            if (!is_pictograph (c))   // kitty: emoji, marks, a joiner, emoji (Unicode's GB11)
                return false;
            while (p > 0) {
                p = utf8_prev (s, p);
                var b = s.get_char (p);
                if (!is_mark (b) && !is_tone (b))
                    return is_pictograph (b);
            }
            return false;
        }
        if (is_tone (c))   // kitty: after anything; tmux: after an emoji (or a tone)
            return !tmux || is_tone (pc) || (cell_width (pc) == 2 && is_pictograph (pc));
        if (is_regional (c) && is_regional (pc)) {   // letters pair up into flags, from the first
            var count = 1;
            while (p > 0) {
                p = utf8_prev (s, p);
                if (!is_regional (s.get_char (p)))
                    break;
                count++;
            }
            return count % 2 == 1;
        }
        return false;
    }

    /* The end of the cluster that starts at byte i of s (i at most s.length). */
    public int cluster_end (string s, int i) {
        var j = utf8_next (s, i);
        while (s[j] != '\0' && joins (s, j))
            j = utf8_next (s, j);
        return j;
    }

    /* The start of the cluster that ends at byte i of s (i > 0, a cluster boundary). */
    public int cluster_start (string s, int i) {
        if (i <= 0)
            return 0;
        var j = utf8_prev (s, i);
        while (j > 0 && joins (s, j))
            j = utf8_prev (s, j);
        return j;
    }

    /* Whether byte i of s is where a cluster starts (or the end of s). */
    public bool is_boundary (string s, int i) {
        if (i <= 0 || s[i] == '\0')   // (its end looked for, not counted: as above)
            return true;
        if ((((uchar) s[i]) & 0xC0) == 0x80)
            return false;
        return !joins (s, i);
    }

    /* The cells the cluster s[i:j] takes, as the terminal draws it (cells_rule): its first
     * character's, but 2 for a flag, 2 for a narrow character that U+FE0F makes an emoji,
     * and in kitty 1 for an emoji that U+FE0E makes text. 0 for a control character and
     * for marks with nothing before them. */
    public int cluster_width (string s, int i, int j) {
        if (i >= j)
            return 0;
        var c = s.get_char (i);
        var w = cell_width (c);
        if (w == 0)
            return 0;
        var kitty = cells_rule () == Cells.KITTY;
        var k = utf8_next (s, i);
        var next = k < j ? s.get_char (k) : 0;
        if (is_regional (c))
            return kitty || is_regional (next) ? 2 : 1;
        if (next == 0xFE0F && w == 1 && (!kitty || is_pictograph (c) || (c >= '0' && c <= '9') || c == '#' || c == '*'))
            return 2;
        if (next == 0xFE0E && w == 2 && kitty && is_pictograph (c))
            return 1;
        return w;
    }

    /* The cells a text takes, cluster by cluster, as Screen.put draws it (a tab: one). */
    public int text_width (string text) {
        if (!text.validate ())
            return text_width (text.make_valid ());
        int width = 0, i = 0;
        while (text[i] != '\0') {
            var j = cluster_end (text, i);
            width += text[i] == '\t' ? 1 : cluster_width (text, i, j);
            i = j;
        }
        return width;
    }

    /* text cut to fit `cells`, with … at the end when it was cut (never in a cluster). */
    public string fit (string text, int cells) {
        if (!text.validate ())
            return fit (text.make_valid (), cells);
        if (cells <= 0)
            return "";
        if (text_width (text) <= cells)
            return text;
        int used = 0, i = 0;
        while (text[i] != '\0') {
            var j = cluster_end (text, i);
            var w = text[i] == '\t' ? 1 : cluster_width (text, i, j);
            if (used + w > cells - 1)
                break;
            used += w;
            i = j;
        }
        return text.substring (0, i) + "\u2026";
    }

    /* text cut to fit `cells` from its start, with … there when it was cut: for a folder,
     * whose end says most. */
    public string fit_start (string text, int cells) {
        if (!text.validate ())
            return fit_start (text.make_valid (), cells);
        if (cells <= 0)
            return "";
        if (text_width (text) <= cells)
            return text;
        int used = 0, i = text.length;
        while (i > 0) {
            var j = cluster_start (text, i);
            var w = text[j] == '\t' ? 1 : cluster_width (text, j, i);
            if (used + w > cells - 1)
                break;
            used += w;
            i = j;
        }
        return "\u2026" + text.substring (i);
    }

    string repeat (string piece, int times) {
        var b = new StringBuilder ();
        for (var i = 0; i < times; i++)
            b.append (piece);
        return b.str;
    }


    // ── Glyphs and the Linux console ─────────────────────────────────────

    int console_state = -1;   // -1: not looked at yet

    /* Whether this is the Linux console (TERM=linux): 16 colours, square corners and
     * plain marks in place of glyphs, which its font hasn't got (DESIGN.md › Terminal
     * output). */
    public bool linux_console () {
        if (console_state < 0)
            console_state = Environment.get_variable ("TERM") == "linux" ? 1 : 0;
        return console_state == 1;
    }

    /* Draw as on the Linux console, or not, whatever TERM says (for checks). */
    public void set_linux_console (bool yes) {
        console_state = yes ? 1 : 0;
    }

    /* A Material Design glyph (DESIGN.md › Icons: U+F0000 and up, Symbols Nerd Font; give
     * it as a number, 0xF0349), or its plain mark on the Linux console. */
    public string glyph (unichar code, string plain) {
        return linux_console () ? plain : code.to_string ();
    }

    public const unichar SEARCH = 0xF0349;    // magnify: a search field (DESIGN.md › Icons)
    public const unichar MARK = 0x258E;       // ▎ the 2px keyboard-selection mark, in cells
    const unichar MARK_PLAIN = 0x258C;        // ▌ the same on the Linux console (its font has it)

    // the edges of a box: corners ╭ ╮ ╰ ╯ (square on the console), lines ─ │, tees ├ ┤
    const string[] ROUND = {"\u256d", "\u256e", "\u2570", "\u256f", "\u2500", "\u2502", "\u251c", "\u2524"};
    const string[] SQUARE = {"\u250c", "\u2510", "\u2514", "\u2518", "\u2500", "\u2502", "\u251c", "\u2524"};

    string edge_mark (int which) {
        return linux_console () ? SQUARE[which] : ROUND[which];
    }


    // ── Keys ─────────────────────────────────────────────────────────────

    /* What a Key is: CHAR is a character (Key.ch), PASTE is pasted text (Key.text), MOUSE
     * is the mouse (Key.action, button, x, y); the rest are the keys they name. */
    public enum KeyKind {
        CHAR, ENTER, TAB, BACKSPACE, DELETE, INSERT, ESC,
        UP, DOWN, LEFT, RIGHT, HOME, END, PAGE_UP, PAGE_DOWN,
        F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
        PASTE, MOUSE
    }

    /* The modifiers held with a key or a click. */
    [Flags]
    public enum Mods {
        NONE = 0,
        SHIFT = 1,
        ALT = 2,
        CTRL = 4,
        SUPER = 8
    }

    /* What the mouse did. A drag is a move with a button held; MOVE has none. */
    public enum MouseAction {
        PRESS, RELEASE, DRAG, MOVE, WHEEL_UP, WHEEL_DOWN, WHEEL_LEFT, WHEEL_RIGHT
    }

    /* A key pressed, text pasted or the mouse used: what Decoder makes of the bytes a
     * terminal sends, and what Terminal.key gives. A letter typed with Ctrl or Alt is the
     * lower-case letter, with SHIFT in mods when Shift was held too (Ctrl + Shift + Z is
     * 'z' with CTRL | SHIFT); a letter typed alone is the character itself ('Z'). */
    public class Key : Object {
        public KeyKind kind;
        public Mods mods;
        public unichar ch;              // CHAR: the character
        public string text = "";        // PASTE: the pasted text, whole, as it came
        public MouseAction action;      // MOUSE
        public int button;              // MOUSE: 1 left, 2 middle, 3 right, 8 and up the side buttons; 0 none
        public int x;                   // MOUSE: the cell, from 0 at the left
        public int y;                   // MOUSE: the row, from 0 at the top

        /* A named key (Enter, Up, F5…). */
        public Key (KeyKind kind, Mods mods = Mods.NONE) {
            this.kind = kind;
            this.mods = mods;
        }

        /* A character, as Decoder gives it (see the class's comment). */
        public Key.typed (unichar ch, Mods mods = Mods.NONE) {
            kind = KeyKind.CHAR;
            if ((mods & (Mods.CTRL | Mods.ALT | Mods.SUPER)) != 0) {
                if (ch >= 'A' && ch <= 'Z') {
                    ch = ch.tolower ();
                    mods |= Mods.SHIFT;
                }
            } else if (Mods.SHIFT in mods && ch.isalpha ()) {
                ch = ch.toupper ();
                mods &= ~Mods.SHIFT;
            }
            this.ch = ch;
            this.mods = mods;
        }

        /* Pasted text (bracketed paste: it never comes as keys). */
        public Key.pasted (string text) {
            kind = KeyKind.PASTE;
            this.text = text;
        }

        /* The mouse: what it did, its button, and the cell. */
        public Key.mouse (MouseAction action, int button, int x, int y, Mods mods = Mods.NONE) {
            kind = KeyKind.MOUSE;
            this.action = action;
            this.button = button;
            this.x = x;
            this.y = y;
            this.mods = mods;
        }

        /* This named key with exactly these modifiers: k.matches (KeyKind.UP, Mods.SHIFT). */
        public bool matches (KeyKind kind, Mods mods = Mods.NONE) {
            return this.kind == kind && this.mods == mods;
        }

        /* This character with exactly these modifiers: k.matches_char ('z', Mods.CTRL). */
        public bool matches_char (unichar ch, Mods mods = Mods.NONE) {
            return kind == KeyKind.CHAR && this.ch == ch && this.mods == mods;
        }

        /* A character to type: CHAR without Ctrl, Alt or Super. */
        public bool is_text () {
            return kind == KeyKind.CHAR && (mods & (Mods.CTRL | Mods.ALT | Mods.SUPER)) == 0;
        }

        /* The key as DESIGN.md › Words writes keys: "Ctrl + C", "Shift + Up", "Page Down",
         * "a"; "Paste"; a click as "Press left at 3, 4". */
        public string name () {
            string what;
            switch (kind) {
            case KeyKind.CHAR:
                if (ch == ' ')
                    what = "Space";
                else if ((mods & (Mods.CTRL | Mods.ALT | Mods.SUPER)) != 0 && ch >= 'a' && ch <= 'z')
                    what = ch.toupper ().to_string ();
                else
                    what = ch.to_string ();
                break;
            case KeyKind.ENTER: what = "Enter"; break;
            case KeyKind.TAB: what = "Tab"; break;
            case KeyKind.BACKSPACE: what = "Backspace"; break;
            case KeyKind.DELETE: what = "Delete"; break;
            case KeyKind.INSERT: what = "Insert"; break;
            case KeyKind.ESC: what = "Esc"; break;
            case KeyKind.UP: what = "Up"; break;
            case KeyKind.DOWN: what = "Down"; break;
            case KeyKind.LEFT: what = "Left"; break;
            case KeyKind.RIGHT: what = "Right"; break;
            case KeyKind.HOME: what = "Home"; break;
            case KeyKind.END: what = "End"; break;
            case KeyKind.PAGE_UP: what = "Page Up"; break;
            case KeyKind.PAGE_DOWN: what = "Page Down"; break;
            case KeyKind.PASTE: what = "Paste"; break;
            case KeyKind.MOUSE: what = mouse_name (); break;
            default:
                what = "F%d".printf ((int) kind - (int) KeyKind.F1 + 1);
                break;
            }
            var b = new StringBuilder ();
            if (Mods.SUPER in mods)
                b.append ("Super + ");
            if (Mods.CTRL in mods)
                b.append ("Ctrl + ");
            if (Mods.ALT in mods)
                b.append ("Alt + ");
            if (Mods.SHIFT in mods)
                b.append ("Shift + ");
            b.append (what);
            return b.str;
        }

        string mouse_name () {
            string[] actions = {"Press", "Release", "Drag", "Move", "Wheel up", "Wheel down", "Wheel left", "Wheel right"};
            string[] buttons = {"", " left", " middle", " right"};
            var b = button >= 0 && button < 4 ? buttons[button] : " button %d".printf (button);
            return "%s%s at %d, %d".printf (actions[(int) action], b, x, y);
        }
    }


    // ── Decoder: bytes in, keys out ─────────────────────────────────────

    /* What a terminal sends, as keys: UTF-8 text, Ctrl + a letter (C0 controls), CSI and
     * SS3 sequences with xterm's modifiers (CSI 1;5C), the ~ keys (CSI 3~), xterm's
     * modifyOtherKeys (CSI 27;5;127~, which tmux sends with extended-keys on), the kitty
     * keyboard protocol (CSI 99;5u), bracketed paste (CSI 200~ … CSI 201~: the text taken
     * whole, never as keys), SGR mouse (CSI <0;3;4M) and X10 mouse (the Linux console's),
     * the Linux console's F1–F5 (ESC [ [ A). A sequence may come over many reads: what's
     * unfinished is held. A lone Esc can't be told from a sequence's start until a little
     * while passes: Terminal calls flush () after wait () ms without input (25 ms; with
     * the kitty protocol on, Esc comes as CSI 27u, so a lone ESC byte is always a start).
     * Pure: no terminal, no clock. Terminal's answers to its questions (CSI ? u, CSI c)
     * set kitty_flags and answered, and aren't keys. */
    public class Decoder : Object {
        public const int ESC_WAIT = 25;          // ms: a lone Esc, when CSI u isn't on
        public const int SEQUENCE_WAIT = 250;    // ms: half a sequence, or Esc with CSI u on
        public const int PASTE_WAIT = 2000;      // ms: a paste whose end never came

        /* The kitty keyboard protocol is on (Terminal sets it). */
        public bool csi_u { get; set; default = false; }
        /* The terminal's answer to CSI ? u (its keyboard flags), -1 while there's none. */
        public int kitty_flags { get; private set; default = -1; }
        /* The terminal answered CSI c (primary device attributes). */
        public bool answered { get; private set; default = false; }

        ByteArray held = new ByteArray ();       // bytes not decoded yet
        ByteArray? pasting = null;               // inside a bracketed paste: its text so far
        GenericArray<Key> made = new GenericArray<Key> ();

        /* Bytes are held: an unfinished sequence, a lone Esc or a paste. */
        public bool pending {
            get {
                return held.len > 0 || pasting != null;
            }
        }

        /* How long to wait for more before flush (), in ms. */
        public int wait () {
            if (pasting != null)
                return PASTE_WAIT;
            if (held.len == 1 && held.data[0] == 0x1b && !csi_u)
                return ESC_WAIT;
            return SEQUENCE_WAIT;
        }

        /* The keys in these bytes (and in what was held), in order. */
        public GenericArray<Key> feed (uint8[] data) {
            made = new GenericArray<Key> ();
            held.append (data);
            while (held.len > 0) {
                var used = pasting != null ? take_paste () : take_one ();
                if (used == 0)
                    break;   // unfinished: more is on its way
                held.remove_range (0, used);
            }
            return made;
        }

        /* No more came: what's held, as keys. A lone ESC is Esc, ESC [ is Alt + [, and
         * ESC O is Alt + Shift + O; a paste ends; half a sequence is dropped. */
        public GenericArray<Key> flush () {
            made = new GenericArray<Key> ();
            if (pasting != null) {
                pasting.append (held.data);
                end_paste ();
            } else if (held.len == 1 && held.data[0] == 0x1b) {
                made.add (new Key (KeyKind.ESC));
            } else if (held.len == 2 && held.data[0] == 0x1b && (held.data[1] == '[' || held.data[1] == 'O')) {
                made.add (new Key.typed (held.data[1], Mods.ALT));
            }
            if (held.len > 0)
                held.remove_range (0, held.len);
            return made;
        }

        void end_paste () {
            // an empty one has no bytes at all: pasting.data is null
            made.add (new Key.pasted (pasting.len == 0 ? "" : ((string) pasting.data).make_valid ((ssize_t) pasting.len)));
            pasting = null;
        }

        const uint8[] PASTE_END = {0x1b, '[', '2', '0', '1', '~'};

        // inside a paste: everything up to ESC [ 201 ~ is its text
        int take_paste () {
            unowned uint8[] d = held.data;
            var n = (int) held.len;
            for (var i = 0; i + PASTE_END.length <= n; i++) {
                if (d[i] != 0x1b)
                    continue;
                var all = true;
                for (var k = 1; k < PASTE_END.length && all; k++)
                    all = d[i + k] == PASTE_END[k];
                if (all) {
                    pasting.append (d[0:i]);
                    end_paste ();
                    return i + PASTE_END.length;
                }
            }
            // keep a tail that may be the start of the end marker
            var keep = 0;
            for (var k = int.min (PASTE_END.length - 1, n); k > 0 && keep == 0; k--) {
                var prefix = true;
                for (var j = 0; j < k && prefix; j++)
                    prefix = d[n - k + j] == PASTE_END[j];
                if (prefix)
                    keep = k;
            }
            if (n - keep == 0)
                return 0;
            pasting.append (d[0:n - keep]);
            return n - keep;
        }

        int take_one () {
            unowned uint8[] d = held.data;
            var n = (int) held.len;
            var b = d[0];
            if (b == 0x1b)
                return take_escape (d, n);
            if (b < 0x20 || b == 0x7f) {
                made.add (control_key (b));
                return 1;
            }
            unichar c;
            var len = utf8_char (d, n, 0, out c);
            if (len == 0)
                return 0;
            if (len < 0)
                return 1;   // not UTF-8: dropped
            made.add (new Key.typed (c));
            return len;
        }

        /* One UTF-8 character at d[at]: its length, 0 if it's unfinished, -1 if it isn't
         * UTF-8. */
        static int utf8_char (uint8[] d, int n, int at, out unichar c) {
            c = 0;
            var b = d[at];
            int len;
            unichar v;
            if (b < 0x80) {
                c = b;
                return 1;
            } else if (b >= 0xc2 && b <= 0xdf) {
                len = 2;
                v = b & 0x1f;
            } else if (b >= 0xe0 && b <= 0xef) {
                len = 3;
                v = b & 0x0f;
            } else if (b >= 0xf0 && b <= 0xf4) {
                len = 4;
                v = b & 0x07;
            } else {
                return -1;
            }
            for (var k = 1; k < len; k++) {
                if (at + k >= n)
                    return 0;
                var x = d[at + k];
                if ((x & 0xc0) != 0x80)
                    return -1;
                v = (v << 6) | (x & 0x3f);
            }
            if (!v.validate () || (len == 3 && v < 0x800) || (len == 4 && v < 0x10000))
                return -1;
            c = v;
            return len;
        }

        /* A C0 control byte as the key that sends it. */
        static Key control_key (uint8 b) {
            switch (b) {
            case 0x0d:
            case 0x0a:
                return new Key (KeyKind.ENTER);
            case 0x09:
                return new Key (KeyKind.TAB);
            case 0x7f:
                return new Key (KeyKind.BACKSPACE);
            case 0x08:
                return new Key (KeyKind.BACKSPACE, Mods.CTRL);   // kitty, xterm and tmux send ^H for it
            case 0x1b:
                return new Key (KeyKind.ESC);
            case 0x00:
                return new Key.typed (' ', Mods.CTRL);
            case 0x1c:
                return new Key.typed ('\\', Mods.CTRL);
            case 0x1d:
                return new Key.typed (']', Mods.CTRL);
            case 0x1e:
                return new Key.typed ('^', Mods.CTRL);
            case 0x1f:
                return new Key.typed ('_', Mods.CTRL);
            default:
                return new Key.typed ('a' + b - 1, Mods.CTRL);
            }
        }

        int take_escape (uint8[] d, int n) {
            if (n < 2)
                return 0;
            var b1 = d[1];
            if (b1 == '[')
                return take_csi (d, n);
            if (b1 == 'O')
                return take_ss3 (d, n);
            if (b1 == 0x1b) {   // Esc, then whatever the second ESC starts
                made.add (new Key (KeyKind.ESC));
                return 1;
            }
            if (b1 < 0x20 || b1 == 0x7f) {   // Alt + a control key: ESC \r is Alt + Enter
                var k = control_key (b1);
                k.mods |= Mods.ALT;
                made.add (k);
                return 2;
            }
            unichar c;
            var len = utf8_char (d, n, 1, out c);
            if (len == 0)
                return 0;
            if (len < 0) {
                made.add (new Key (KeyKind.ESC));
                return 1;
            }
            made.add (new Key.typed (c, Mods.ALT));   // Alt + a character: ESC x
            return 1 + len;
        }

        int take_csi (uint8[] d, int n) {
            if (n < 3)
                return 0;
            if (d[2] == '[') {   // the Linux console's F1–F5: ESC [ [ A … E
                if (n < 4)
                    return 0;
                if (d[3] >= 'A' && d[3] <= 'E')
                    made.add (new Key ((KeyKind) ((int) KeyKind.F1 + d[3] - 'A')));
                return 4;
            }
            if (d[2] == 'M') {   // X10 mouse: ESC [ M and three bytes
                if (n < 6)
                    return 0;
                mouse (d[3] - 32, d[4] - 33, d[5] - 33, true, true);
                return 6;
            }
            var i = 2;
            while (i < n) {
                var c = d[i];
                if (c >= 0x40 && c <= 0x7e)
                    break;   // the final byte
                if (c < 0x20 || c > 0x3f)
                    return i;   // not a sequence after all: dropped up to here
                i++;
            }
            if (i >= n)
                return n > 64 ? n : 0;   // unfinished (a runaway one is dropped)
            csi (((string) d[2:i]).make_valid (i - 2), d[i]);
            return i + 1;
        }

        int take_ss3 (uint8[] d, int n) {
            if (n < 3)
                return 0;
            var at = 2;
            var mods = Mods.NONE;
            if (d[2] >= '1' && d[2] <= '9') {   // an old xterm's modifier: ESC O 5 D
                if (n < 4)
                    return 0;
                mods = mods_of (d[2] - '0');
                at = 3;
            }
            var f = d[at];
            if (f == 'M')   // the keypad's Enter
                made.add (new Key (KeyKind.ENTER, mods));
            else if (f >= 'j' && f <= 'y')   // the keypad in application mode: * + , - . / 0–9
                made.add (new Key.typed ("*+,-./0123456789"[f - 'j'], mods));
            else
                letter_key (f, mods);
            return at + 1;
        }

        /* The key a CSI or an SS3 sequence that ends in this letter stands for (another
         * letter, a focus report's say: none). */
        void letter_key (uint8 letter, Mods mods) {
            KeyKind kind;
            switch (letter) {
            case 'A': kind = KeyKind.UP; break;
            case 'B': kind = KeyKind.DOWN; break;
            case 'C': kind = KeyKind.RIGHT; break;
            case 'D': kind = KeyKind.LEFT; break;
            case 'H': kind = KeyKind.HOME; break;
            case 'F': kind = KeyKind.END; break;
            case 'P': kind = KeyKind.F1; break;
            case 'Q': kind = KeyKind.F2; break;
            case 'R': kind = KeyKind.F3; break;
            case 'S': kind = KeyKind.F4; break;
            default: return;
            }
            made.add (new Key (kind, mods));
        }

        /* xterm's modifier parameter: 1 + Shift 1, Alt 2, Ctrl 4, Super 8 (Hyper 16 and Meta
         * 32 count as Super and Alt; Caps Lock 64 and Num Lock 128 don't count). */
        static Mods mods_of (int m) {
            var bits = int.max (0, m - 1);
            var mods = Mods.NONE;
            if ((bits & 1) != 0)
                mods |= Mods.SHIFT;
            if ((bits & (2 | 32)) != 0)
                mods |= Mods.ALT;
            if ((bits & 4) != 0)
                mods |= Mods.CTRL;
            if ((bits & (8 | 16)) != 0)
                mods |= Mods.SUPER;
            return mods;
        }

        // field `f`'s sub-field `sub` (CSI 97:65;5:1u has fields "97:65" and "5:1")
        static int number (string[] fields, int f, int sub, int otherwise) {
            if (f >= fields.length)
                return otherwise;
            var subs = fields[f].split (":");
            if (sub >= subs.length || subs[sub] == "")
                return otherwise;
            return int.parse (subs[sub]);
        }

        void csi (string params, uint8 final) {
            if (params.has_prefix ("?")) {   // the terminal answering
                if (final == 'u')
                    kitty_flags = int.parse (params.substring (1));
                else if (final == 'c')
                    answered = true;
                return;
            }
            if (params.has_prefix ("<")) {   // SGR mouse
                var f = params.substring (1).split (";");
                if ((final == 'M' || final == 'm') && f.length == 3)
                    mouse (int.parse (f[0]), int.parse (f[1]) - 1, int.parse (f[2]) - 1, final == 'M', false);
                return;
            }
            if (params != "" && !(params[0].isdigit () || params[0] == ';' || params[0] == ':'))
                return;   // another private sequence
            var fields = params.split (";");
            var p0 = number (fields, 0, 0, 1);
            var mods = mods_of (number (fields, 1, 0, 1));
            if (number (fields, 1, 1, 1) == 3)
                return;   // a key let go (only with kitty's event flag, which isn't asked for)
            switch (final) {
            case '~': tilde (fields, p0, mods); break;
            case 'u':
                if (number (fields, 0, 0, 0) > 0)
                    code (p0, mods);
                break;
            case 'Z': made.add (new Key (KeyKind.TAB, mods | Mods.SHIFT)); break;
            default: letter_key (final, mods); break;
            }
        }

        void tilde (string[] fields, int p0, Mods mods) {
            KeyKind kind;
            switch (p0) {
            case 200:
                pasting = new ByteArray ();
                return;
            case 27:   // xterm's modifyOtherKeys: CSI 27 ; modifiers ; code ~
                code (number (fields, 2, 0, 0), mods);
                return;
            case 1: case 7: kind = KeyKind.HOME; break;
            case 2: kind = KeyKind.INSERT; break;
            case 3: kind = KeyKind.DELETE; break;
            case 4: case 8: kind = KeyKind.END; break;
            case 5: kind = KeyKind.PAGE_UP; break;
            case 6: kind = KeyKind.PAGE_DOWN; break;
            case 11: case 12: case 13: case 14: case 15:
                kind = (KeyKind) ((int) KeyKind.F1 + p0 - 11);
                break;
            case 17: case 18: case 19: case 20: case 21:
                kind = (KeyKind) ((int) KeyKind.F6 + p0 - 17);
                break;
            case 23: kind = KeyKind.F11; break;
            case 24: kind = KeyKind.F12; break;
            default: return;   // 201 (a paste's end with no start) and the rest: no key
            }
            made.add (new Key (kind, mods));
        }

        /* A key by its number: the kitty protocol's CSI u and xterm's modifyOtherKeys. */
        void code (int number, Mods mods) {
            switch (number) {
            case 27: made.add (new Key (KeyKind.ESC, mods)); return;
            case 13: made.add (new Key (KeyKind.ENTER, mods)); return;
            case 9: made.add (new Key (KeyKind.TAB, mods)); return;
            case 127: case 8: made.add (new Key (KeyKind.BACKSPACE, mods)); return;
            // the keypad, which the kitty protocol tells apart
            case 57409: made.add (new Key.typed ('.', mods)); return;
            case 57410: made.add (new Key.typed ('/', mods)); return;
            case 57411: made.add (new Key.typed ('*', mods)); return;
            case 57412: made.add (new Key.typed ('-', mods)); return;
            case 57413: made.add (new Key.typed ('+', mods)); return;
            case 57414: made.add (new Key (KeyKind.ENTER, mods)); return;
            case 57415: made.add (new Key.typed ('=', mods)); return;
            case 57416: made.add (new Key.typed (',', mods)); return;
            case 57417: made.add (new Key (KeyKind.LEFT, mods)); return;
            case 57418: made.add (new Key (KeyKind.RIGHT, mods)); return;
            case 57419: made.add (new Key (KeyKind.UP, mods)); return;
            case 57420: made.add (new Key (KeyKind.DOWN, mods)); return;
            case 57421: made.add (new Key (KeyKind.PAGE_UP, mods)); return;
            case 57422: made.add (new Key (KeyKind.PAGE_DOWN, mods)); return;
            case 57423: made.add (new Key (KeyKind.HOME, mods)); return;
            case 57424: made.add (new Key (KeyKind.END, mods)); return;
            case 57425: made.add (new Key (KeyKind.INSERT, mods)); return;
            case 57426: made.add (new Key (KeyKind.DELETE, mods)); return;
            default: break;
            }
            if (number >= 57399 && number <= 57408) {   // the keypad's digits
                made.add (new Key.typed ('0' + number - 57399, mods));
                return;
            }
            if (number >= 0xE000 && number <= 0xF8FF)
                return;   // kitty's other keys (F13 on, media, the modifiers themselves): none of ours
            if (number < 0x20) {
                var k = control_key ((uint8) number);
                k.mods |= mods;
                made.add (k);
                return;
            }
            var c = (unichar) number;
            if (c.validate ())
                made.add (new Key.typed (c, mods));
        }

        /* A mouse report: b is xterm's button byte (+4 Shift, +8 Alt, +16 Ctrl, +32 moving,
         * +64 the wheel, +128 the side buttons), x and y from 0. */
        void mouse (int b, int x, int y, bool press, bool x10) {
            var mods = Mods.NONE;
            if ((b & 4) != 0)
                mods |= Mods.SHIFT;
            if ((b & 8) != 0)
                mods |= Mods.ALT;
            if ((b & 16) != 0)
                mods |= Mods.CTRL;
            var low = b & 3;
            var button = ((b & 128) != 0 ? 8 : 1) + low;
            MouseAction action;
            if ((b & 64) != 0) {
                action = (MouseAction) ((int) MouseAction.WHEEL_UP + low);
                button = 0;
            } else if ((b & 32) != 0) {
                action = low == 3 ? MouseAction.MOVE : MouseAction.DRAG;
                if (low == 3)
                    button = 0;
            } else if (x10 && low == 3) {   // X10 doesn't say which button was let go
                action = MouseAction.RELEASE;
                button = 0;
            } else {
                action = press ? MouseAction.PRESS : MouseAction.RELEASE;
            }
            made.add (new Key.mouse (action, button, int.max (0, x), int.max (0, y), mods));
        }
    }


    // ── Styles by number ─────────────────────────────────────────────────

    HashTable<string, int>? style_numbers = null;
    GenericArray<Style?>? style_list = null;

    /* A number for a style, the same for equal styles everywhere in the program: a Screen
     * keeps these, so comparing two cells' looks compares two numbers. 0 is the plain
     * style, Style (). */
    public int style_id (Style s) {
        if (style_numbers == null) {
            style_numbers = new HashTable<string, int> (str_hash, str_equal);
            style_list = new GenericArray<Style?> ();
            style_numbers["\n\n---"] = 0;
            style_list.add (Style ());
        }
        var key = "%s\n%s\n%c%c%c".printf (s.fg ?? "", s.bg ?? "", s.bold ? 'b' : '-', s.underline ? 'u' : '-',
                                           s.strike ? 's' : '-');
        if (style_numbers.contains (key))
            return style_numbers[key];
        var id = (int) style_list.length;
        style_list.add (s);
        style_numbers[key] = id;
        return id;
    }

    /* The style with this number (style_id). */
    public Style style_of (int id) {
        style_id (Style ());
        if (id < 0 || id >= style_list.length)
            return Style ();
        return style_list[id];
    }


    // ── Screen: a grid of cells ──────────────────────────────────────────

    /* What the terminal should show: width × height cells, each a cluster (a character
     * and what joins it: accents, emoji selectors, a skin tone, joined emoji, a flag's
     * second letter) and a Style; a wide one (CJK, emoji) takes two cells, the second
     * one empty. Draw into it with clear, fill,
     * put and the pieces (box, row…), place the cursor, then Terminal.present (screen)
     * sends only what changed since the last one. */
    public class Screen : Object {
        public int width { get; private set; }
        public int height { get; private set; }
        /* The cursor's cell; -1, -1 while it's hidden. */
        public int cursor_x { get; private set; default = -1; }
        public int cursor_y { get; private set; default = -1; }

        internal unichar[] chars = {};       // 0: the second cell of a wide character
        internal string?[] marks = {};       // the rest of the cell's cluster, after its first character
        internal int[] styles = {};          // style_id ()

        public Screen (int width, int height) {
            resize (width, height);
        }

        /* A new size, every cell blank and the cursor hidden. */
        public void resize (int width, int height) {
            this.width = int.max (0, width);
            this.height = int.max (0, height);
            var n = this.width * this.height;
            chars = new unichar[n];
            marks = new string?[n];
            styles = new int[n];
            for (var i = 0; i < n; i++)
                chars[i] = ' ';
            hide_cursor ();
        }

        public bool cursor_visible {
            get {
                return cursor_x >= 0 && cursor_y >= 0;
            }
        }

        /* Every cell blank, in style (its bg shows; null: the plain style). */
        public void clear (Style? style = null) {
            var id = style == null ? 0 : style_id (style);
            for (var i = 0; i < chars.length; i++) {
                chars[i] = ' ';
                marks[i] = null;
                styles[i] = id;
            }
        }

        /* The rectangle x, y, w × h (clipped to the screen) filled with ch in style. */
        public void fill (int x, int y, int w, int h, Style? style = null, unichar ch = ' ') {
            var id = style == null ? 0 : style_id (style);
            if (cell_width (ch) != 1)
                ch = ' ';
            var x0 = int.max (0, x), x1 = int.min (width, x + w);
            var y0 = int.max (0, y), y1 = int.min (height, y + h);
            for (var r = y0; r < y1; r++) {
                for (var c = x0; c < x1; c++) {
                    unwide (r, c);
                    var i = r * width + c;
                    chars[i] = ch;
                    marks[i] = null;
                    styles[i] = id;
                }
            }
        }

        // cell x of row y is about to change: a wide character it's half of loses its other half
        void unwide (int y, int x) {
            var i = y * width + x;
            if (chars[i] == 0 && x > 0) {
                chars[i - 1] = ' ';
                marks[i - 1] = null;
            }
            if (x + 1 < width && chars[i + 1] == 0)
                chars[i + 1] = ' ';
        }

        /* text at x, y in style, in at most max_cells cells (-1: to the right edge), clipped
         * to the screen, cluster by cluster (cluster_width): a cluster's first character
         * takes the cell and the rest of it rides along, a wide one takes two cells and
         * becomes a space when only one is left, marks with nothing before them join the
         * cell drawn last, a tab is one space, other control characters aren't drawn, a
         * byte that isn't UTF-8 (a file's name may hold one) is U+FFFD. → the cells used. */
        public int put (int x, int y, string text, Style? style = null, int max_cells = -1) {
            if (y < 0 || y >= height)
                return 0;
            if (!text.validate ())
                return put (x, y, text.make_valid (), style, max_cells);
            var id = style == null ? 0 : style_id (style);
            var limit = max_cells < 0 ? width : int.min (width, x + max_cells);
            var row = y * width;
            var cx = x;
            var last = -1;   // the cell drawn last, for marks with nothing before them
            var i = 0;
            while (text[i] != '\0') {
                var j = cluster_end (text, i);
                var c = text.get_char (i);
                var w = 0;
                if (c == '\t') {
                    c = ' ';
                    w = 1;
                } else if (is_control (c)) {
                    i = j;
                    continue;
                } else {
                    w = cluster_width (text, i, j);
                }
                if (w == 0) {
                    if (last >= 0)
                        marks[last] = (marks[last] ?? "") + text.substring (i, j - i);
                    i = j;
                    continue;
                }
                var k = utf8_next (text, i);
                string? rest = k < j ? text.substring (k, j - k) : null;
                i = j;
                if (cx + w > limit) {
                    if (w == 2 && cx < limit && cx >= 0) {
                        unwide (y, cx);
                        chars[row + cx] = ' ';
                        marks[row + cx] = null;
                        styles[row + cx] = id;
                        cx++;
                    }
                    break;
                }
                if (cx < 0) {   // off the left edge; a wide one half on it leaves a space
                    if (cx + w > 0) {
                        unwide (y, 0);
                        chars[row] = ' ';
                        marks[row] = null;
                        styles[row] = id;
                    }
                    cx += w;
                    last = -1;
                    continue;
                }
                unwide (y, cx);
                if (w == 2)
                    unwide (y, cx + 1);
                chars[row + cx] = c;
                marks[row + cx] = rest;
                styles[row + cx] = id;
                if (w == 2) {
                    chars[row + cx + 1] = 0;
                    marks[row + cx + 1] = null;
                    styles[row + cx + 1] = id;
                }
                last = row + cx;
                cx += w;
            }
            return int.max (0, cx - int.max (x, 0));
        }

        /* The cursor at x, y (shown when the screen is presented). */
        public void set_cursor (int x, int y) {
            if (x < 0 || y < 0 || x >= width || y >= height) {
                hide_cursor ();
                return;
            }
            cursor_x = x;
            cursor_y = y;
        }

        public void hide_cursor () {
            cursor_x = -1;
            cursor_y = -1;
        }

        /* Row y's text, a wide character once (for checks). */
        public string row_text (int y) {
            var b = new StringBuilder ();
            if (y < 0 || y >= height)
                return "";
            for (var x = 0; x < width; x++) {
                var i = y * width + x;
                if (chars[i] == 0)
                    continue;
                b.append_unichar (chars[i]);
                if (marks[i] != null)
                    b.append (marks[i]);
            }
            return b.str;
        }

        /* Cell x, y's text: its character and marks; "" for a wide character's second cell. */
        public string cell_text (int x, int y) {
            if (x < 0 || y < 0 || x >= width || y >= height)
                return "";
            var i = y * width + x;
            if (chars[i] == 0)
                return "";
            return chars[i].to_string () + (marks[i] ?? "");
        }

        /* Cell x, y holds a wide character (which takes x + 1 too). */
        public bool is_wide (int x, int y) {
            if (x < 0 || y < 0 || x + 1 >= width || y >= height)
                return false;
            var i = y * width + x;
            return chars[i] != 0 && chars[i + 1] == 0;
        }

        /* How cell x, y looks. */
        public Style style_at (int x, int y) {
            if (x < 0 || y < 0 || x >= width || y >= height)
                return Style ();
            return style_of (styles[y * width + x]);
        }

        public Screen copy () {
            var s = new Screen (0, 0);
            s.width = width;
            s.height = height;
            s.chars = chars;
            s.marks = marks;
            s.styles = styles;
            s.cursor_x = cursor_x;
            s.cursor_y = cursor_y;
            return s;
        }
    }


    // ── Palette: the theme's colours ─────────────────────────────────────

    /* Colours a terminal can show: truecolor (kitty, tmux with RGB), or its 16 ANSI
     * colours (the Linux console, other terminals). */
    public enum ColourDepth {
        TRUECOLOR,
        ANSI16
    }

    /* The colour roles of the theme (Theme.COLORS, which Theme.load reads from
     * desktop/theme.ini) as escapes: truecolor where the terminal has it, else each role's
     * ANSI colour (ansi_colour). watch () follows theme.ini: when `rice apply` draws it
     * again (a theme change), the colours are read again and `changed` fires. */
    public class Palette : Object {
        public ColourDepth depth { get; private set; }
        HashTable<string, string> colours = new HashTable<string, string> (str_hash, str_equal);
        FileMonitor? monitor = null;
        uint pending = 0;

        /* The colours changed (watch: theme.ini was drawn again). */
        public signal void changed ();

        /* The theme's colours now, drawn at `depth` (detect_depth () for this terminal). */
        public Palette (ColourDepth depth) {
            this.depth = depth;
            read (true);
        }

        /* Truecolor in kitty, and where COLORTERM says truecolor or 24bit (tmux passes it
         * on, with RGB in its terminal-features); 16 colours on the Linux console and in
         * other terminals. */
        public static ColourDepth detect_depth () {
            if (linux_console ())
                return ColourDepth.ANSI16;
            var ct = Environment.get_variable ("COLORTERM");
            if (ct == "truecolor" || ct == "24bit" || Environment.get_variable ("TERM") == "xterm-kitty")
                return ColourDepth.TRUECOLOR;
            return ColourDepth.ANSI16;
        }

        /* A role's colour, #rrggbb (null: the theme hasn't got it). */
        public string? colour (string role) {
            return colours[role];
        }

        // theme.ini again; only a whole one is taken (half a file, mid-write, isn't)
        bool read (bool first) {
            if (!first) {
                var f = new KeyFile ();
                try {
                    f.load_from_file (Path.build_filename (Theme.desktop_dir (), "theme.ini"), KeyFileFlags.NONE);
                    if (f.get_keys ("colors").length == 0)
                        return false;
                } catch (Error e) {
                    return false;
                }
            }
            Theme.load (true);
            var fresh = new HashTable<string, string> (str_hash, str_equal);
            foreach (var role in Theme.COLOR_NAMES)
                fresh[role] = Theme.COLORS[role];
            var same = fresh.size () == colours.size ();
            if (same) {
                foreach (var role in fresh.get_keys ()) {
                    if (colours[role] != fresh[role]) {
                        same = false;
                        break;
                    }
                }
            }
            colours = fresh;
            return !same;
        }

        /* Read theme.ini again; true (and `changed`) when the colours changed. */
        public bool reload () {
            if (!read (false))
                return false;
            changed ();
            return true;
        }

        /* Follow theme.ini. `rice apply` replaces it whole (a new file renamed over it),
         * so its folder is watched, not the file. */
        public void watch () {
            if (monitor != null)
                return;
            try {
                monitor = File.new_for_path (Theme.desktop_dir ()).monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                monitor.changed.connect (on_folder_changed);
            } catch (Error e) {
                monitor = null;   // no live theme: the colours stay as they are
            }
        }

        public void unwatch () {
            if (monitor != null) {
                monitor.changed.disconnect (on_folder_changed);
                monitor.cancel ();
                monitor = null;
            }
            if (pending != 0) {
                Source.remove (pending);
                pending = 0;
            }
        }

        void on_folder_changed (File file, File? other, FileMonitorEvent event) {
            if (event == FileMonitorEvent.DELETED || event == FileMonitorEvent.MOVED_OUT)
                return;
            if (file.get_basename () != "theme.ini" && (other == null || other.get_basename () != "theme.ini"))
                return;
            if (pending != 0)
                Source.remove (pending);
            pending = Timeout.add (50, () => {   // a write comes as a few events: read once, after them
                pending = 0;
                reload ();
                return Source.REMOVE;
            });
        }

        /* A role's ANSI colour (0–7 the colours, 8–15 their bright ones), or -1 for the
         * terminal's own (its text, or its background). Each role takes the ANSI colour of
         * what it means, as tools/term.vala's plain colours do:
         *
         *   text:       fg → the terminal's own, subtle → 7, bright and white → 15,
         *               muted, comment, overlay, the greys → 8 (bright black, never dim)
         *   colours:    accent and blue → 4 (accent_hi, blue_hi → 12), teal and cyan → 6
         *               (cyan_hi 14), green → 2 (10), yellow → 3 (11), red, red_dark and the
         *               urgent backgrounds → 1 (red_hi 9), magenta → 5 (13)
         *   dark ones:  crust, shadow, base → 0
         *
         * As a background only the 8 plain colours (40–47) are used, because the Linux
         * console has no bright ones: the surfaces (base, field, header, sidebar, crust,
         * shadow) are the terminal's own; selection, accent_bg and accent_dim are 4, so a
         * chosen row stands out; the greys are 0; fg, subtle, bright and white are 7. */
        public static int ansi_colour (string role, bool background) {
            switch (role) {
            case "accent": case "blue": return 4;
            case "accent_hi": case "blue_hi": return background ? 4 : 12;
            case "teal": case "cyan": return 6;
            case "cyan_hi": return background ? 6 : 14;
            case "green": return 2;
            case "green_hi": return background ? 2 : 10;
            case "yellow": return 3;
            case "yellow_hi": return background ? 3 : 11;
            case "red": case "red_dark": case "critical_bg": case "urgent_bg": return 1;
            case "red_hi": return background ? 1 : 9;
            case "magenta": return 5;
            case "magenta_hi": return background ? 5 : 13;
            case "fg": return background ? 7 : -1;
            case "subtle": return 7;
            case "bright": case "white": return background ? 7 : 15;
            case "selection": case "accent_bg": case "accent_dim": return background ? 4 : 8;
            case "muted": case "comment": case "overlay": case "black_hi": case "border": case "border_hi":
            case "surface": case "hover":
                return background ? 0 : 8;
            case "base": case "field": case "header": case "sidebar": case "crust": case "shadow":
                return background ? -1 : 0;
            default:
                return -1;
            }
        }

        string param (string? role, bool background) {
            if (role == null)
                return "";
            if (depth == ColourDepth.TRUECOLOR) {
                var hex = colours[role];
                if (hex == null || hex.length != 7 || hex[0] != '#')
                    return "";
                int r = 0, g = 0, b = 0;
                if (!hex_byte (hex, 1, out r) || !hex_byte (hex, 3, out g) || !hex_byte (hex, 5, out b))
                    return "";
                return "%d8;2;%d;%d;%d".printf (background ? 4 : 3, r, g, b);
            }
            var n = ansi_colour (role, background);
            if (n < 0)
                return "";
            return (n < 8 ? (background ? 40 : 30) + n : (background ? 100 : 90) + n - 8).to_string ();
        }

        static bool hex_byte (string hex, int at, out int v) {
            var hi = hex[at].xdigit_value (), lo = hex[at + 1].xdigit_value ();
            v = hi * 16 + lo;
            return hi >= 0 && lo >= 0;
        }

        /* The escape that draws in style: all attributes reset, then bold, underline,
         * strike and the colours. Never italic (DESIGN.md › Type). */
        public string sgr (Style s) {
            var b = new StringBuilder ("\033[0");
            if (s.bold)
                b.append (";1");
            if (s.underline)
                b.append (";4");
            if (s.strike)
                b.append (";9");
            var f = param (s.fg, false);
            if (f != "")
                b.append (";" + f);
            var g = param (s.bg, true);
            if (g != "")
                b.append (";" + g);
            b.append_c ('m');
            return b.str;
        }
    }


    // ── Renderer: from the last screen to the next ───────────────────────

    /* The bytes that turn the screen the terminal shows into the next one: only the cells
     * that changed, each style written once per run, the cursor hidden while drawing and
     * the frame inside synchronized output (mode 2026), so the terminal shows it whole.
     * After invalidate () (a resize, a theme change, anything else on the terminal) and on
     * a new size, everything is drawn again. Pure: it writes nothing itself. */
    public class Renderer : Object {
        public Palette palette { get; private set; }
        /* Wrap frames in synchronized output (off on the Linux console). */
        public bool sync { get; set; default = true; }

        internal Screen? last = null;        // what the terminal shows (null: nothing yet)
        bool whole = true;                   // draw everything next time
        bool cursor_on = false;              // the terminal shows its cursor
        int cursor_at_x = -1;
        int cursor_at_y = -1;
        GenericArray<string?> escapes = new GenericArray<string?> ();   // style_id → its escape

        public Renderer (Palette palette) {
            this.palette = palette;
            palette.changed.connect (invalidate);
        }

        /* Draw everything next time. */
        public void invalidate () {
            whole = true;
            escapes = new GenericArray<string?> ();
        }

        string escape (int id) {
            while (escapes.length <= id)
                escapes.add (null);
            if (escapes[id] == null)
                escapes[id] = palette.sgr (style_of (id));
            return escapes[id];
        }

        /* The bytes for next ("" when nothing changed). */
        public string render (Screen next) {
            var full = whole || last == null || last.width != next.width || last.height != next.height;
            whole = false;
            var body = new StringBuilder ();
            var cx = -1;   // the terminal's cursor while drawing (-1: not known)
            var cy = -1;
            var now = -1;   // the style it draws in (-1: not known)
            if (full) {
                body.append ("\033[0m\033[2J");
                now = 0;
                cursor_on = true;   // not known: said again below
            }
            var w = next.width;
            for (var y = 0; y < next.height; y++) {
                var row = y * w;
                var drawn_to = 0;   // the cells left of this are drawn, in this row
                for (var x = 0; x < w; x++) {
                    if (x < drawn_to)
                        continue;
                    var i = row + x;
                    bool changed;
                    if (full)   // after 2J, a blank plain cell is right already
                        changed = next.chars[i] != ' ' || next.marks[i] != null || next.styles[i] != 0;
                    else
                        changed = next.chars[i] != last.chars[i] || next.styles[i] != last.styles[i]
                                  || next.marks[i] != last.marks[i];
                    if (!changed)
                        continue;
                    var at = x;
                    if (next.chars[i] == 0) {   // the second cell of a wide character: draw the character
                        if (x == 0)
                            continue;
                        at = x - 1;
                    }
                    var a = row + at;
                    if (cy != y || cx != at)
                        body.append_printf ("\033[%d;%dH", y + 1, at + 1);
                    if (next.styles[a] != now) {
                        now = next.styles[a];
                        body.append (escape (now));
                    }
                    body.append_unichar (next.chars[a]);
                    if (next.marks[a] != null)
                        body.append (next.marks[a]);
                    var cw = (at + 1 < w && next.chars[a + 1] == 0) ? 2 : 1;
                    drawn_to = at + cw;
                    cx = at + cw;
                    cy = y;
                    if (cx >= w)
                        cx = -1;   // at the right edge it stays (no autowrap): not known
                }
            }
            var want = next.cursor_visible;
            var moved = want != cursor_on || (want && (next.cursor_x != cursor_at_x || next.cursor_y != cursor_at_y));
            last = next.copy ();
            if (body.len == 0 && !moved)
                return "";
            var out_ = new StringBuilder ();
            if (body.len > 0) {
                if (sync)
                    out_.append ("\033[?2026h");
                out_.append ("\033[?25l");   // hidden while drawing
                out_.append (body.str);
            }
            if (want) {
                out_.append_printf ("\033[%d;%dH", next.cursor_y + 1, next.cursor_x + 1);
                if (!cursor_on || body.len > 0)
                    out_.append ("\033[?25h");
            } else if (cursor_on && body.len == 0) {
                out_.append ("\033[?25l");
            }
            if (body.len > 0 && sync)
                out_.append ("\033[?2026l");
            cursor_on = want;
            cursor_at_x = next.cursor_x;
            cursor_at_y = next.cursor_y;
            return out_.str;
        }
    }


    // ── Terminal ─────────────────────────────────────────────────────────

    [CCode (cname = "TIOCGWINSZ", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCGWINSZ;

    // What start () turns on: the alternate screen, the cursor hidden, no autowrap,
    // bracketed paste, the mouse with drags in SGR form. (Literals kept short: valac
    // splits long ones.)
    const string START = "\033[?1049h\033[?25l\033[?7l\033[?2004h"
                         + "\033[?1000h\033[?1002h\033[?1006h";
    const string QUERY = "\033[?u\033[c";            // the kitty keyboard flags, then the device: answered in order
    const string PUSH_KITTY = "\033[>1u";            // kitty: disambiguate escape codes
    const string POP_KITTY = "\033[<u";
    const string SET_MOK = "\033[>4;1m";             // xterm's modifyOtherKeys (tmux's extended keys)
    const string RESET_MOK = "\033[>4;0m";
    const string END_SYNC = "\033[?2026l";           // a frame cut off by a crash
    const string END = "\033[?1006l\033[?1002l\033[?1000l\033[?2004l"
                       + "\033[0m\033[?7h\033[?25h\033[?1049l";

    // The terminal in use, for the signal handlers, which may only write and set modes:
    // nothing here is allocated in them.
    int live_in = -1;              // its input while it's raw; -1: nothing to put back
    int live_out = -1;
    Posix.termios live_saved;      // its modes before start ()
    Posix.termios live_raw;
    int live_kitty = 0;            // what the restore must undo
    int live_mok = 0;
    int live_sync = 0;
    int wake_r = -1;               // a pipe that tells the main loop a signal came
    int wake_w = -1;
    bool exit_hook = false;

    void put_all (int fd, string bytes) {
        var n = bytes.length;
        var done = 0;
        while (done < n) {
            var w = Posix.write (fd, (uint8*) bytes + done, n - done);
            if (w < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (w <= 0)
                return;
            done += (int) w;
        }
    }

    /* The terminal's modes back as they were. Safe in a signal handler. */
    void restore_live () {
        var in_fd = live_in, out_fd = live_out;
        if (in_fd < 0)
            return;
        live_in = -1;
        if (live_sync != 0)
            put_all (out_fd, END_SYNC);
        if (live_kitty != 0)
            put_all (out_fd, POP_KITTY);
        if (live_mok != 0)
            put_all (out_fd, RESET_MOK);
        put_all (out_fd, END);
        Posix.tcsetattr (in_fd, Posix.TCSAFLUSH, live_saved);
    }

    /* SIGTERM, SIGHUP, SIGINT, SIGQUIT: the terminal back at once, then the main loop
     * hears of it (Terminal.ending, then the end). A second one ends the program at once,
     * and so does SIGALRM, 5 s on, should the main loop be stuck. Only SIGHUP comes twice
     * by itself when a window closes (the kernel's, and the terminal's own): the second
     * isn't heard, or it would end the program before what you typed is saved. */
    void on_end_signal (int sig) {
        restore_live ();
        if (wake_w >= 0) {
            uint8 b = (uint8) sig;
            Posix.write (wake_w, &b, 1);
        }
        Posix.signal (sig, sig == Posix.Signal.HUP ? Posix.SIG_IGN : Posix.SIG_DFL);
        Posix.alarm (5);
    }

    /* A crash: the terminal back, then the crash goes on (a core dump, the shell's word). */
    void on_crash_signal (int sig) {
        restore_live ();
        Posix.signal (sig, Posix.SIG_DFL);
        Posix.raise (sig);
    }

    /* SIGTSTP (kill -TSTP; Ctrl + Z is Undo, not a signal): the terminal back while the
     * program is stopped, and raw again when it goes on, drawn whole (as after a resize). */
    void on_stop_signal (int sig) {
        var in_fd = live_in, out_fd = live_out;
        restore_live ();
        Posix.raise (Posix.Signal.STOP);
        if (in_fd < 0)
            return;
        put_all (out_fd, START);
        if (live_kitty != 0)
            put_all (out_fd, PUSH_KITTY);
        if (live_mok != 0)
            put_all (out_fd, SET_MOK);
        Posix.tcsetattr (in_fd, Posix.TCSAFLUSH, live_raw);
        live_in = in_fd;
        Posix.kill (Posix.getpid (), Posix.Signal.WINCH);
    }

    void restore_at_exit () {
        restore_live ();
    }

    /* Which keyboard protocol the terminal speaks to this program. ASKING: start () asked
     * and the answer hasn't come; KITTY: the kitty protocol (disambiguate), so every key
     * with Ctrl or Alt, and Esc, comes unambiguous; XTERM: xterm's modifyOtherKeys (tmux
     * with extended-keys on); PLAIN: the bytes keys always sent (the Linux console). */
    public enum Keyboard {
        ASKING,
        KITTY,
        XTERM,
        PLAIN
    }

    /* The terminal, while a program draws on it. start () makes it the program's: raw mode
     * (no echo, no lines, no signals from keys, so Ctrl + C, Z, S, Q and V are keys), the
     * alternate screen, bracketed paste, the mouse (clicks, drags, the wheel), the cursor
     * hidden while drawing, and the best keyboard protocol it answers to (Keyboard). Keys
     * come on the GLib main loop as `key`, a new size as `resized`. stop () puts back
     * every mode, and so does the end of the program, however it comes: exit (), SIGTERM,
     * SIGHUP, SIGINT (then `ending` lets the program save), a crash. One terminal at a
     * time. */
    public class Terminal : Object {
        /* Its size in cells (TIOCGWINSZ), as of start () or the last `resized`. */
        public int width { get; private set; default = 80; }
        public int height { get; private set; default = 24; }
        public Keyboard keyboard { get; private set; default = Keyboard.PLAIN; }
        /* Between start () and stop (). */
        public bool running { get; private set; default = false; }
        public Palette palette { get; private set; }
        public Renderer renderer { get; private set; }
        public Decoder decoder { get; private set; }

        /* A key pressed, text pasted or the mouse used. */
        public signal void key (Key key);
        /* The terminal has a new size (or came back after a stop): draw again, whole
         * (Screen.resize, then present). */
        public signal void resized (int width, int height);
        /* The program is told to end (SIGTERM, SIGHUP, SIGINT, SIGQUIT, or the terminal
         * went away: SIGHUP). The terminal is back as it was; save what needs saving.
         * Then the program ends, with exit status 128 + signum. */
        public signal void ending (int signum);

        int in_fd;
        int out_fd;
        uint input_watch = 0;
        uint flush_timer = 0;
        uint winch_watch = 0;
        uint wake_watch = 0;
        uint ask_timer = 0;
        int[] caught = {};
        Posix.sighandler_t[] before = {};

        /* The terminal on these file descriptors (stdin and stdout by default). */
        public Terminal (int in_fd = 0, int out_fd = 1) {
            this.in_fd = in_fd;
            this.out_fd = out_fd;
            palette = new Palette (Palette.detect_depth ());
            renderer = new Renderer (palette);
            renderer.sync = !linux_console ();
            decoder = new Decoder ();
            palette.changed.connect (on_palette_changed);
        }

        /* Make the terminal the program's (see the class). Throws when in_fd isn't a
         * terminal, or another Terminal is running. */
        public void start () throws IOError {
            if (running)
                return;
            if (live_in >= 0)
                throw new IOError.BUSY ("another terminal is in use");
            if (!Posix.isatty (in_fd))
                throw new IOError.NOT_SUPPORTED ("this isn't a terminal");
            Posix.termios saved;
            if (Posix.tcgetattr (in_fd, out saved) != 0)
                throw new IOError.FAILED ("the terminal's modes can't be read: %s", Posix.strerror (Posix.errno));
            var raw = saved;
            Posix.cfmakeraw (ref raw);   // no echo, no lines, no ISIG, IXON, IEXTEN, ICRNL or OPOST
            live_saved = saved;
            live_raw = raw;
            live_out = out_fd;
            live_kitty = 0;
            live_mok = 0;
            live_sync = linux_console () ? 0 : 1;
            open_wake ();
            catch_signals ();
            if (!exit_hook) {
                Posix.atexit (restore_at_exit);
                exit_hook = true;
            }
            live_in = in_fd;
            palette.watch ();
            palette.reload ();   // changed, maybe, while something else had the terminal
            Posix.tcsetattr (in_fd, Posix.TCSAFLUSH, raw);
            running = true;
            decoder = new Decoder ();
            send (START);
            if (linux_console ()) {
                keyboard = Keyboard.PLAIN;
            } else {
                keyboard = Keyboard.ASKING;
                send (QUERY);
                ask_timer = Timeout.add (1000, () => {   // no answer at all: plain keys
                    ask_timer = 0;
                    if (keyboard == Keyboard.ASKING)
                        keyboard = Keyboard.PLAIN;
                    return Source.REMOVE;
                });
            }
            renderer.invalidate ();
            // add_watch_full: the source owns the callback (add_watch's would die with this call)
            input_watch = new IOChannel.unix_new (in_fd).add_watch_full (Priority.DEFAULT,
                                                                          IOCondition.IN | IOCondition.HUP | IOCondition.ERR,
                                                                          on_input);
            winch_watch = Unix.signal_add (Posix.Signal.WINCH, on_winch);
            measure ();   // once it hears of a new size: a window that's tiled as it opens changes at once
            wake_watch = new IOChannel.unix_new (wake_r).add_watch_full (Priority.HIGH, IOCondition.IN, on_wake);
        }

        /* Give the terminal back, every mode as it was before start (). */
        public void stop () {
            give_back (false);
        }

        /* stop (); at_end: the program is about to end, and no SIGHUP may hurry it. */
        void give_back (bool at_end) {
            if (!running)
                return;
            running = false;
            uint[] sources = {input_watch, flush_timer, winch_watch, wake_watch, ask_timer};
            foreach (var s in sources)
                if (s != 0)
                    Source.remove (s);
            input_watch = flush_timer = winch_watch = wake_watch = ask_timer = 0;
            palette.unwatch ();
            restore_live ();
            for (var i = 0; i < caught.length; i++)
                if (at_end && caught[i] == Posix.Signal.HUP)
                    Posix.signal (caught[i], Posix.SIG_IGN);
                else
                    Posix.signal (caught[i], before[i]);
            caught = {};
            before = {};
        }

        /* Show screen: the bytes for what changed since the last one (Renderer). */
        public void present (Screen screen) {
            if (!running || live_in < 0)
                return;
            send (renderer.render (screen));
        }

        /* Draw the last screen again, whole (after something else wrote on the terminal). */
        public void redraw () {
            renderer.invalidate ();
            if (renderer.last != null)
                present (renderer.last);
        }

        /* The terminal's size now, in cells. */
        public void size (out int columns, out int rows) {
            var ws = new ushort[4];   // struct winsize: rows, columns, then pixels
            columns = rows = 0;
            if (Posix.ioctl (out_fd, TIOCGWINSZ, ws) == 0 || Posix.ioctl (in_fd, TIOCGWINSZ, ws) == 0) {
                rows = ws[0];
                columns = ws[1];
            }
            if (columns <= 0 || rows <= 0) {
                columns = int.parse (Environment.get_variable ("COLUMNS") ?? "");
                rows = int.parse (Environment.get_variable ("LINES") ?? "");
            }
            if (columns <= 0 || rows <= 0) {
                columns = 80;
                rows = 24;
            }
        }

        void measure () {
            int w, h;
            size (out w, out h);
            width = w;
            height = h;
        }

        /* Put text on the system clipboard (OSC 52: kitty takes it, and tmux passes it on
         * with set-clipboard on). false where there's no clipboard: the Linux console. */
        public bool set_clipboard (string text) {
            if (!running || linux_console ())
                return false;
            send ("\033]52;c;" + Base64.encode (text.data) + "\007");
            return true;
        }

        /* Bytes to the terminal, as they are. */
        public void send (string bytes) {
            var n = bytes.length;
            var done = 0;
            while (done < n) {
                var w = Posix.write (out_fd, (uint8*) bytes + done, n - done);
                if (w < 0 && Posix.errno == Posix.EINTR)
                    continue;
                if (w < 0 && Posix.errno == Posix.EAGAIN) {
                    Posix.pollfd[] p = {Posix.pollfd () { fd = out_fd, events = Posix.POLLOUT }};
                    Posix.poll (p, 100);
                    continue;
                }
                if (w <= 0)
                    return;   // the terminal is gone
                done += (int) w;
            }
        }

        void open_wake () {
            if (wake_r >= 0)
                return;
            var fds = new int[2];
            if (Posix.pipe (fds) != 0)
                return;
            foreach (var fd in fds) {
                Posix.fcntl (fd, Posix.F_SETFD, Posix.FD_CLOEXEC);
                Posix.fcntl (fd, Posix.F_SETFL, Posix.fcntl (fd, Posix.F_GETFL) | Posix.O_NONBLOCK);
            }
            wake_r = fds[0];
            wake_w = fds[1];
        }

        void catch_signals () {
            int[] ends = {Posix.Signal.TERM, Posix.Signal.HUP, Posix.Signal.INT, Posix.Signal.QUIT};
            int[] crashes = {Posix.Signal.SEGV, Posix.Signal.ABRT, Posix.Signal.BUS, Posix.Signal.FPE, Posix.Signal.ILL};
            foreach (var s in ends) {
                before += Posix.signal (s, on_end_signal);
                caught += s;
            }
            foreach (var s in crashes) {
                before += Posix.signal (s, on_crash_signal);
                caught += s;
            }
            before += Posix.signal (Posix.Signal.TSTP, on_stop_signal);
            caught += Posix.Signal.TSTP;
        }

        bool on_input (IOChannel channel, IOCondition condition) {
            // a signal gives the terminal back and drops what was typed: a read after it would
            // wait for a whole line, and the program never hear of the signal. So none comes
            // between the look and the read
            var buf = new uint8[4096];
            Posix.sigset_t ends, was;
            Posix.sigemptyset (out ends);
            foreach (var s in new int[] {Posix.Signal.TERM, Posix.Signal.HUP, Posix.Signal.INT, Posix.Signal.QUIT, Posix.Signal.TSTP})
                Posix.sigaddset (ref ends, s);
            Posix.sigprocmask (Posix.SIG_BLOCK, ends, out was);
            var given_back = live_in < 0;
            var n = given_back ? 0 : Posix.read (channel.unix_get_fd (), buf, buf.length);
            var err = Posix.errno;
            Posix.sigprocmask (Posix.SIG_SETMASK, was, null);
            if (given_back)
                return Source.CONTINUE;
            Posix.errno = err;
            if (n < 0 && (Posix.errno == Posix.EINTR || Posix.errno == Posix.EAGAIN))
                return Source.CONTINUE;
            if (n <= 0) {   // the terminal went away
                input_watch = 0;
                end (Posix.Signal.HUP);
                return Source.REMOVE;
            }
            if (flush_timer != 0) {
                Source.remove (flush_timer);
                flush_timer = 0;
            }
            var keys = decoder.feed (buf[0:(int) n]);
            answers ();
            deliver (keys);
            if (running && decoder.pending)
                flush_timer = Timeout.add (decoder.wait (), on_flush);
            return Source.CONTINUE;
        }

        bool on_flush () {
            flush_timer = 0;
            deliver (decoder.flush ());
            return Source.REMOVE;
        }

        void deliver (GenericArray<Key> keys) {
            for (var i = 0; i < keys.length && running; i++)
                key (keys[i]);
        }

        // the answers to QUERY: the kitty protocol where it's spoken, else modifyOtherKeys
        void answers () {
            // PLAIN too: a slow terminal's answer, or one that came while the app was busy, still counts
            if (keyboard == Keyboard.KITTY || keyboard == Keyboard.XTERM || linux_console ())
                return;
            if (decoder.kitty_flags >= 0) {
                live_kitty = 1;
                send (PUSH_KITTY);
                decoder.csi_u = true;
                keyboard = Keyboard.KITTY;
            } else if (decoder.answered) {
                live_mok = 1;
                send (SET_MOK);
                keyboard = Keyboard.XTERM;
            }
        }

        bool on_winch () {
            if (running) {
                measure ();
                renderer.invalidate ();
                resized (width, height);
            }
            return Source.CONTINUE;
        }

        bool on_wake (IOChannel channel, IOCondition condition) {
            var buf = new uint8[16];
            var n = Posix.read (channel.unix_get_fd (), buf, buf.length);
            if (n > 0)
                end (buf[0]);
            return Source.CONTINUE;
        }

        void end (int signum) {
            Posix.alarm (0);
            give_back (true);
            ending (signum);
            Process.exit (128 + signum);
        }

        void on_palette_changed () {
            if (running)
                redraw ();
        }
    }


    // GLib's own warnings (a theme.ini half written…) would spoil the screen: kept, whichever
    // thread they come from (GStreamer has its own), and said after it
    Mutex warnings_lock;
    GenericArray<string>? warnings = null;

    /* From now on, warnings wait for say_warnings (). */
    public void keep_warnings () {
        warnings_lock.lock ();
        warnings = new GenericArray<string> ();
        warnings_lock.unlock ();
        Log.set_default_handler ((domain, level, message) => {
            if ((level & (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL | LogLevelFlags.LEVEL_WARNING
                          | LogLevelFlags.LEVEL_MESSAGE)) == 0)
                return;
            warnings_lock.lock ();
            warnings.add (message);
            warnings_lock.unlock ();
        });
    }

    /* The warnings kept, on stderr, in program's name: once the screen is given back. */
    public void say_warnings (string program) {
        warnings_lock.lock ();
        foreach (var w in warnings.data)
            printerr ("%s: %s\n", program, w);
        warnings.length = 0;
        warnings_lock.unlock ();
    }

    // ── The pieces ───────────────────────────────────────────────────────
    // DESIGN.md › The kit, drawn in terminal cells as Exceptions › Terminal and editor
    // colours says, and as hyppuccin's Neovim draws its own (statusline, dashboard,
    // cheatsheet, Telescope). Each draws into a Screen; bg is the surface it sits on
    // (null: the terminal's own background).

    /* A surface's edge: a rounded box border (the radius, in cells) round x, y, w × h in
     * the `edge` role ("border"; "border_hi" for a Menu), its inside cleared. A title sits
     * in the top edge, bright and bold, as Neovim's float titles do. Square corners on the
     * Linux console. */
    public void box (Screen s, int x, int y, int w, int h, string edge = "border", string? title = null,
                     string? bg = null) {
        if (w < 2 || h < 2)
            return;
        var line = Style (edge, bg);
        s.fill (x + 1, y + 1, w - 2, h - 2, Style (null, bg));
        var across = repeat (edge_mark (4), w - 2);
        s.put (x, y, edge_mark (0) + across + edge_mark (1), line);
        s.put (x, y + h - 1, edge_mark (2) + across + edge_mark (3), line);
        for (var r = y + 1; r < y + h - 1; r++) {
            s.put (x, r, edge_mark (5), line);
            s.put (x + w - 1, r, edge_mark (5), line);
        }
        if (title != null && title != "" && w > 6)
            s.put (x + 2, y, " " + fit (title, w - 6) + " ", Style ("bright", bg, true));
    }

    /* A hairline across a box from edge to edge (├───┤), or on its own (───) with
     * joined false. */
    public void hline (Screen s, int x, int y, int w, string edge = "border", bool joined = true, string? bg = null) {
        if (w <= 0)
            return;
        if (joined && w >= 2)
            s.put (x, y, edge_mark (6) + repeat (edge_mark (4), w - 2) + edge_mark (7), Style (edge, bg));
        else
            s.put (x, y, repeat (edge_mark (4), w), Style (edge, bg));
    }

    /* A caption naming a section: teal, bold, UPPERCASE (DESIGN.md › Type). → cells. */
    public int caption (Screen s, int x, int y, string text, int max_cells = -1, string? bg = null) {
        return s.put (x, y, Common.upper (text), Style ("teal", bg, true), max_cells);
    }

    /* One row of a list or a Menu, w cells wide: the keyboard-selection mark's cell, a
     * glyph in teal (optional), the title, and a muted note at the right (a time, a
     * folder). Chosen (DESIGN.md › States: keyboard selection): the selection background
     * across the row, the ▎ mark in accent at the left, the title bright and bold, as
     * hyppuccin's Neovim dashboard and pickers draw theirs. Marked (picked for what comes
     * next: the files a copy takes): the whole row on accent_bg; chosen and marked, it
     * stays on accent_bg, and the mark and the bold title show it's the chosen one. The
     * title gets at least two thirds of the room; what doesn't fit ends in …. */
    public void row (Screen s, int x, int y, int w, string title, string? note = null, string? glyph = null,
                     bool chosen = false, bool marked = false, string? bg = null) {
        if (w <= 0)
            return;
        var back = row_background (chosen, marked, bg);
        s.fill (x, y, w, 1, Style (null, back));
        if (chosen)
            s.put (x, y, (linux_console () ? MARK_PLAIN : MARK).to_string (), Style ("accent", back), 1);
        var tx = x + 2;
        if (glyph != null && glyph != "") {
            s.put (x + 1, y, glyph, Style ("teal", back));
            tx = x + 1 + text_width (glyph) + 2;
        }
        var right = x + w - 1;   // the last cell stays free, as the mark's does at the left
        var room = right - tx;
        if (room <= 0)
            return;
        if (note != null && note != "") {
            var nw = text_width (note);
            var note_room = room - int.min (text_width (title), room * 2 / 3) - 2;
            if (note_room >= int.min (nw, 4)) {
                var shown = fit (note, int.min (nw, note_room));
                var sw = text_width (shown);
                s.put (right - sw, y, shown, Style ("muted", back));
                room = right - sw - 2 - tx;
            }
        }
        s.put (tx, y, fit (title, room), chosen ? Style ("bright", back, true) : Style ("fg", back));
    }

    /* The background a row draws on (row ()): accent_bg when it's marked, selection when
     * it's chosen, else bg. For what an app draws over a row (a glyph in accent, a field). */
    public string? row_background (bool chosen, bool marked, string? bg = null) {
        return marked ? "accent_bg" : chosen ? "selection" : bg;
    }

    /* When something happened, in words, as a row's note says it (Notes' list, Files'
     * panes): the clock's time today (clock_format, Common.time_format (): "%H:%M" or
     * "%I:%M %p"), "Yesterday", "3 Dec" earlier this year, "3 Dec 2025" before that. t is
     * read in now's time zone (a file's time from GIO comes in UTC). */
    public string when (DateTime t, DateTime now, string clock_format) {
        DateTime? local = t.to_timezone (now.get_timezone ());   // null only past year 9999
        if (local == null)
            local = t;
        DateTime? next_day = local.add_days (1);   // null after the last day of year 9999
        if (local.get_year () == now.get_year () && local.get_day_of_year () == now.get_day_of_year ())
            return local.format (clock_format);
        if (next_day != null && next_day.get_year () == now.get_year () && next_day.get_day_of_year () == now.get_day_of_year ())
            return "Yesterday";
        if (local.get_year () == now.get_year ())
            return local.format ("%-d %b");
        return local.format ("%-d %b %Y");
    }

    /* A Menu's search field on one line, w cells wide: the search glyph in teal, the text
     * bright (the placeholder muted while it's empty), and the count of matches muted at
     * the right, where there's room beside it (DESIGN.md › The kit: Menu; Neovim's Telescope
     * prompt). cursor is a byte
     * index into text (-1: its end); a long text scrolls so the cursor shows. → the cell
     * for the cursor (Screen.set_cursor). */
    public int search_field (Screen s, int x, int y, int w, string text, int cursor = -1, string count = "",
                             string placeholder = "Search\u2026", string? bg = null) {
        s.fill (x, y, w, 1, Style (null, bg));
        var g = glyph (SEARCH, "/");
        s.put (x + 1, y, g, Style ("teal", bg));
        var tx = x + 1 + text_width (g) + 2;
        var right = x + w - 1;
        var cw = text_width (count);
        if (count != "" && right - cw - 2 > tx) {
            s.put (right - cw, y, count, Style ("muted", bg));
            right -= cw + 2;
        }
        var room = right - tx;
        if (room <= 0)
            return int.min (tx, x + w - 1);
        if (text == "") {
            s.put (tx, y, fit (placeholder, room), Style ("muted", bg));
            return tx;
        }
        if (cursor < 0 || cursor > text.length)
            cursor = text.length;
        var bw = text_width (text.substring (0, cursor));
        var shown = text;
        if (bw >= room) {   // scrolled: what's left of the cursor fits, with a cell for it
            var cut = bw - (room - 1);
            var dropped = 0;
            var i = 0;
            while (dropped < cut && i < text.length) {   // whole clusters
                var j = cluster_end (text, i);
                dropped += text[i] == '\t' ? 1 : cluster_width (text, i, j);
                i = j;
            }
            shown = text.substring (i);
            bw -= dropped;
        }
        s.put (tx, y, shown, Style ("bright", bg), room);
        return tx + bw;
    }

    /* What a status line says: how something went. */
    public enum Tone {
        MUTED,      // a plain fact: muted
        GOOD,       // done: green
        WARNING,    // attention: yellow
        ERROR       // it failed: red
    }

    public const string UNDO = "Undo";            // the Undo action's label: its cells are UNDO.length
    public const string UNDO_KEY = "Ctrl + Z";    // and the key that does the same

    /* A key's hint, as the Undo piece and the Key bar draw it: what it does (label,
     * subtle, a flat action's look), a space, and its key (muted), "Undo Ctrl + Z". key ""
     * draws the label alone. In max_cells (-1: to the screen's edge): the label whole and
     * the key cut with …, or the label cut when even it doesn't fit. → the cells used */
    public int hint (Screen s, int x, int y, string label, string key, string? bg = null, int max_cells = -1) {
        var room = max_cells < 0 ? s.width - x : max_cells;
        var lw = text_width (label);
        if (key == "" || lw >= room)
            return s.put (x, y, fit (label, room), Style ("subtle", bg), room);
        s.put (x, y, label, Style ("subtle", bg));
        if (room - lw - 1 <= 0)
            return lw;
        return lw + 1 + s.put (x + lw + 1, y, fit (key, room - lw - 1), Style ("muted", bg), room - lw - 1);
    }

    /* The cells a hint takes whole (hint ()). */
    public int hint_width (string label, string key) {
        return key == "" ? text_width (label) : text_width (label) + 1 + text_width (key);
    }

    /* The Status line (DESIGN.md › The kit), w cells wide: text in the tone's colour, and
     * with undo, the Undo piece after it: "Undo" as a flat action (subtle) and its key,
     * Ctrl + Z, muted, drawn as every hint is (hint ()). It says nothing while text is "".
     * → the cell where Undo starts, for a click on it (-1: no Undo). */
    public int status_line (Screen s, int x, int y, int w, string text, Tone tone = Tone.MUTED, bool undo = false,
                            string? bg = null) {
        s.fill (x, y, w, 1, Style (null, bg));
        if (text == "")
            return -1;
        string role;
        switch (tone) {
        case Tone.GOOD: role = "green"; break;
        case Tone.WARNING: role = "yellow"; break;
        case Tone.ERROR: role = "red"; break;
        default: role = "muted"; break;
        }
        var tx = x + 1;
        var right = x + w - 1;
        var key = UNDO_KEY;
        var tail = undo ? 2 + hint_width (UNDO, key) : 0;
        if (undo && right - tx - tail < 8) {   // tight: Undo without its key
            key = "";
            tail = 2 + hint_width (UNDO, key);
        }
        var used = s.put (tx, y, fit (text, right - tx - tail), Style (role, bg));
        if (!undo || right - tx - tail < 1)
            return -1;
        var ux = tx + used + 2;
        hint (s, ux, y, UNDO, key, bg);
        return ux;
    }

    // a meter's lines: ━ a whole cell, ╸ its left half, ╺ its right half
    const string METER_CELL = "\u2501";
    const string METER_LEFT = "\u2578";
    const string METER_RIGHT = "\u257a";

    /* The Meter (DESIGN.md › The kit: "a level you read"), w cells on row y: the track in
     * border, filled from the left to fraction (0 to 1) in teal (Tone.MUTED: information,
     * a long copy's progress) or a status colour (GOOD green, WARNING yellow, ERROR red),
     * the roles of the GTK kit's meter (kit.css.tmpl: progressbar's trough and progress).
     *
     * Drawn as a heavy line (━, which kitty draws itself, crisp and thin like the track),
     * so it reads as the GTK meter's bar and not as a block of cells. The fill is counted
     * in half cells: ╸ is a last half cell of fill, so a fraction shows to half a cell.
     * Fill and track can't share a cell (a cell has one colour), so the track begins after
     * a half cell's gap, either way: after ╸ the next cell, after a whole cell with ╺. A
     * fraction is never rounded up: the line is full only when the job is done. On the
     * Linux console, whose font hasn't the heavy lines: = for the fill and - for the
     * track, in whole cells. */
    public void meter (Screen s, int x, int y, int w, double fraction, Tone tone = Tone.MUTED, string? bg = null) {
        string role;
        switch (tone) {
        case Tone.GOOD: role = "green"; break;
        case Tone.WARNING: role = "yellow"; break;
        case Tone.ERROR: role = "red"; break;
        default: role = "teal"; break;
        }
        level_line (s, x, y, w, fraction, role, bg);
    }

    /* The Slider (DESIGN.md › The kit: "a level you set"), as the Meter draws its line,
     * filled in accent; dim, in black_hi, while what it sets is off, muted or paused, the
     * roles of the GTK kit's slider. Where a click lands on it says the level that's set:
     * fraction_at. */
    public void slider (Screen s, int x, int y, int w, double fraction, bool dim = false, string? bg = null) {
        level_line (s, x, y, w, fraction, dim ? "black_hi" : "accent", bg);
    }

    /* The level a click at column cx sets on a slider drawn at x, w cells wide (0 to 1). */
    public double fraction_at (int x, int w, int cx) {
        return w <= 1 ? 0.0 : ((double) (cx - x) / (w - 1)).clamp (0.0, 1.0);
    }

    // the line of a Meter or a Slider: fill in role, the track in border
    void level_line (Screen s, int x, int y, int w, double fraction, string role, string? bg) {
        if (w <= 0)
            return;
        var f = fraction.is_nan () ? 0.0 : fraction.clamp (0.0, 1.0);
        string fill, track;
        if (linux_console ()) {
            var cells = (int) (f * w);
            fill = repeat ("=", cells);
            track = repeat ("-", w - cells);
        } else {
            var halves = (int) (f * w * 2);
            var whole = halves / 2;
            var half = halves % 2;
            fill = repeat (METER_CELL, whole) + (half == 1 ? METER_LEFT : "");
            var rest = w - whole - half;
            if (rest > 0 && half == 0 && whole > 0)
                track = METER_RIGHT + repeat (METER_CELL, rest - 1);
            else
                track = repeat (METER_CELL, rest);
        }
        var used = s.put (x, y, fill, Style (role, bg), w);
        s.put (x + used, y, track, Style ("border", bg), w - used);
    }


    // ── Linked pills: one of a few views ─────────────────────────────────

    // a pill's round ends in cells, as tmux's islands draw theirs (a shape, not an icon)
    const unichar PILL_LEFT = 0xE0B6;
    const unichar PILL_RIGHT = 0xE0B4;

    /* Linked pills (DESIGN.md › The kit: "one of a few views or modes, side by side") on
     * row y from x: each name in a pill, the pills joined edge to edge, only the outer
     * ends round; the chosen one in the chosen state (an accent fill, crust bold text),
     * the others header with fg text, as the GTK kit's pills. On the Linux console, whose
     * font hasn't the round ends, they're square. at gets each pill's first cell, and
     * the cell after the last (pill_at reads a click with it). → the cells drawn */
    public int linked_pills (Screen s, int x, int y, string[] names, int chosen, out int[] at, string? bg = null) {
        int[] starts = {};
        at = starts;
        if (names.length == 0)
            return 0;
        var cx = x;
        var round = !linux_console ();
        if (round)
            cx += s.put (cx, y, PILL_LEFT.to_string (), Style (chosen == 0 ? "accent" : "header", bg));
        for (var i = 0; i < names.length; i++) {
            starts += cx;
            var style = i == chosen ? Style ("crust", "accent", true) : Style ("fg", "header");
            cx += s.put (cx, y, " " + names[i] + " ", style);
        }
        starts += cx;
        at = starts;
        if (round)
            cx += s.put (cx, y, PILL_RIGHT.to_string (), Style (chosen == names.length - 1 ? "accent" : "header", bg));
        return cx - x;
    }

    /* How wide linked_pills draws names: to know, before, whether they fit. */
    public int linked_pills_width (string[] names) {
        if (names.length == 0)
            return 0;
        var w = linux_console () ? 0 : 2;
        foreach (var n in names)
            w += text_width (n) + 2;
        return w;
    }

    /* The pill under column cx, from linked_pills' at (-1: none). */
    public int pill_at (int[] at, int cx) {
        for (var i = 0; i + 1 < at.length; i++)
            if (cx >= at[i] && cx < at[i + 1])
                return i;
        return -1;
    }

    // ── Confirm: the pill that asks twice ────────────────────────────────

    /* The time, in µs (monotonic); a check gives a Confirm its own. */
    public delegate int64 Clock ();

    /* The Confirm pill in cells (DESIGN.md › The kit: Confirm pill, for an action that
     * can't be undone, and Offer Undo instead of a question): the key that asks for it
     * arms it, the status line shows what it will do as a pill in the danger look
     * (Settings' button.pill.danger: crust bold text on red_dark), "Delete 3 files
     * forever? Press Delete again", and the same key again within 3 s does it, as a
     * second click does on Settings' confirm pill (a click on this pill does too).
     * Anything else disarms it, and so do the 3 s.
     *
     * A held key repeats, and a repeat must never say yes: the same key confirms only
     * once the key could have been let go (later than hold_ms after the arming press,
     * and REPEAT_GAP_MS after the last press of it). A press sooner than that doesn't
     * count, and leaves the pill armed.
     *
     *   var confirm = new Tui.Confirm ();
     *   confirm.expired.connect (draw);
     *   on a key:  if (confirm.confirms (k)) { …do it…; return; }   // first, for every key
     *              Delete in the Trash: confirm.arm ("Delete 3 files forever", k.name ());
     *   drawing:   if (confirm.armed) confirm.draw (screen, 0, h - 1, w); else status_line (…); */
    public class Confirm : Object {
        public const int WAIT_MS = 3000;          // how long the pill waits for the second press
        public const int REPEAT_GAP_MS = 250;     // presses closer than this are a held key (5 a second at the slowest)

        /* How long a held key takes to start repeating (rice.toml [input] repeat_delay,
         * Hyprland's) and a margin: the second press must come later than this. */
        public int hold_ms;
        /* The time, in µs; checks set their own. */
        public Clock clock = () => get_monotonic_time ();
        /* How long it stays armed, in ms: WAIT_MS (checks shorten it). */
        public int wait_ms = WAIT_MS;
        /* What the status line says while it's armed ("" when it isn't). */
        public string text { get; private set; default = ""; }

        /* The 3 s ran out by themselves: draw the status line again. */
        public signal void expired ();

        string key_name = "";
        bool on = false;
        int64 armed_at = 0;
        int64 last_press = 0;
        uint timer = 0;
        int pill_x = -1;      // where draw () put the pill, for a click on it
        int pill_y = -1;
        int pill_w = 0;

        public Confirm () {
            hold_ms = repeat_delay () + 150;
        }

        /* Waiting for the second press: armed, and its time hasn't run out. */
        public bool armed {
            get {
                return on && clock () - armed_at < (int64) wait_ms * 1000;
            }
        }

        /* Ask: action is what the second press does, in words ("Delete 3 files
         * forever"), key_name the key that asked (Key.name (): "Delete"). → what the status
         * line says: "Delete 3 files forever? Press Delete again" */
        public string arm (string action, string key_name) {
            disarm ();
            this.key_name = key_name;
            text = "%s? Press %s again".printf (action, key_name);
            on = true;
            pill_w = 0;   // a click counts once draw () has put the pill somewhere
            armed_at = last_press = clock ();
            timer = Timeout.add (wait_ms, () => {
                timer = 0;
                var was = on;
                disarm ();
                if (was)
                    expired ();
                return Source.REMOVE;
            });
            return text;
        }

        /* A key (or the mouse), while it may be armed: true when it says yes (the same
         * key within the 3 s, once it could have been let go, or a click on the pill):
         * do the action. A held key's repeat is false and leaves it armed; anything else
         * is false and disarms it. Not armed: false. */
        public bool confirms (Key k) {
            if (!on)
                return false;
            var now = clock ();
            var in_time = armed;
            if (k.kind == KeyKind.MOUSE) {
                var on_pill = k.action == MouseAction.PRESS && k.button == 1 && k.y == pill_y && k.x >= pill_x
                              && k.x < pill_x + pill_w;
                disarm ();
                return in_time && on_pill;
            }
            if (in_time && k.name () == key_name) {
                var held = now - armed_at <= (int64) hold_ms * 1000 || now - last_press < (int64) REPEAT_GAP_MS * 1000;
                last_press = now;
                if (held)
                    return false;
                disarm ();
                return true;
            }
            disarm ();
            return false;
        }

        /* Not armed any more, without a word. */
        public void disarm () {
            on = false;
            text = "";
            if (timer != 0) {
                Source.remove (timer);
                timer = 0;
            }
        }

        /* The status line while it's armed, w cells on row y: the pill at its left, its
         * text where the status line's text starts (x + 1), cut with … to fit. Not armed:
         * the line blank. → the pill's cells */
        public int draw (Screen s, int x, int y, int w, string? bg = null) {
            s.fill (x, y, w, 1, Style (null, bg));
            pill_w = 0;
            if (!armed || w < 3)
                return 0;
            pill_x = x;
            pill_y = y;
            pill_w = s.put (x, y, " " + fit (text, w - 2) + " ", Style ("crust", "red_dark", true), w);
            return pill_w;
        }
    }

    /* How long a held key waits before it repeats, in ms: rice.toml's [input]
     * repeat_delay (Hyprland's), or 600 (its default there) when it can't be read. */
    public int repeat_delay () {
        try {
            var doc = Toml.load (Common.RICE_TOML ());
            var input = doc.get_object ().get_member ("input");
            if (input != null && input.get_node_type () == Json.NodeType.OBJECT) {
                var d = input.get_object ().get_member ("repeat_delay");
                if (d != null && d.get_value_type () == typeof (int64))
                    return (int) d.get_int ().clamp (0, 10000);
            }
        } catch (Error e) {
        }
        return 600;
    }

    /* The Empty state (DESIGN.md › The kit): text muted, centred in x, y, w × h; a line
     * each for text's lines. */
    public void empty_state (Screen s, int x, int y, int w, int h, string text, string? bg = null, bool bad = false) {
        s.fill (x, y, w, h, Style (null, bg));
        var lines = text.split ("\n");
        var top = y + int.max (0, (h - lines.length) / 2);
        for (var i = 0; i < lines.length && i < h; i++) {
            var t = fit (lines[i], w);
            s.put (x + (w - text_width (t)) / 2, top + i, t, Style (bad ? "red" : "muted", bg));
        }
    }


    // ── Keys on screen: the Key bar and the cheatsheet ───────────────────
    //
    // A terminal app's last line is its Key bar: the keys for what can be done now, each
    // as its name and then its key, as the Undo piece says "Undo Ctrl + Z". F1 shows every
    // key, as cards in the look of hyppuccin's Neovim cheatsheet (nvim/lua/hyppuccin/
    // cheatsheet.lua). Both come from one table of the app's keys (Keys), so their words
    // never drift apart. F1 is help in any app, and not a letter key: DESIGN.md's "nothing
    // else gets a letter key" holds.

    public const int HINT_GAP = 3;   // cells between two hints: they stay apart where subtle and muted are one colour

    /* A hint the Key bar shows: what a key does, and the key ("Copy", "Ctrl + C"). */
    public struct Hint {
        public string label;
        public string key;

        public Hint (string label, string key) {
            this.label = label;
            this.key = key;
        }

        public int cells () {
            return hint_width (label, key);
        }
    }

    /* The Key bar, w cells on row y: hints (hint ()) 3 cells apart from x + 1, where the
     * status line's text starts, and last ("All keys F1") at the right end, a cell in from
     * the edge as the status line leaves one. Hints fill from the left in the order given;
     * one that doesn't fit is left out, and every one after it, so the first ones always
     * show. When last doesn't fit beside the first, the bar is laid out from the left with
     * last as one more hint, as far as they fit, and a first hint too wide for the room
     * alone is cut. Plain text: the Linux console draws it as it is.
     * → where each hint starts, in hints' order and then last's; -1 for one left out */
    public int[] key_bar (Screen s, int x, int y, int w, Hint[] hints, Hint? last = null, string? bg = null) {
        s.fill (x, y, w, 1, Style (null, bg));
        var n = hints.length + (last != null ? 1 : 0);
        var at = new int[n];
        for (var i = 0; i < n; i++)
            at[i] = -1;
        var tx = x + 1, right = x + w - 1;
        if (right - tx <= 0 || n == 0)
            return at;
        Hint[] order = hints;
        var limit = right;
        var at_right = last != null && tx + (hints.length > 0 ? hints[0].cells () + HINT_GAP : 0) + last.cells () <= right;
        if (at_right)
            limit = right - last.cells () - HINT_GAP;
        else if (last != null)
            order += last;
        var cx = tx;
        for (var i = 0; i < order.length; i++) {
            var start = i == 0 ? tx : cx + HINT_GAP;
            var hw = order[i].cells ();
            if (start + hw > limit) {
                if (i == 0 && !at_right) {   // too narrow even for the first: what fits of it
                    hint (s, start, y, order[i].label, order[i].key, bg, right - start);
                    at[0] = start;
                }
                break;
            }
            hint (s, start, y, order[i].label, order[i].key, bg);
            at[i] = start;
            cx = start + hw;
        }
        if (at_right) {
            var lx = right - last.cells ();
            hint (s, lx, y, last.label, last.key, bg);
            at[n - 1] = lx;
        }
        return at;
    }

    /* Whether a key's hint shows on the Key bar now: read from the app as it draws. */
    public delegate bool Now ();

    /* Words that change with what's on screen: the other pane's name in "Copy to %s". */
    public delegate string Words ();

    /* One row of an app's key table (Keys): what a key does, and the key. The Key bar and
     * the cheatsheet both say it from here. */
    public class KeyRow : Object {
        public string group;            // the cheatsheet's card it's on ("": the Key bar only)
        public string label;            // what it does, as the bar says it ("Copy to %s": named () fills it)
        public string key;              // the key, as DESIGN.md › Words writes keys ("Ctrl + C")
        public Key? press;              // a click on its hint does what this key does (null: nothing)
        public string sheet_label = ""; // what it does in the cheatsheet, where the bar's word says too little
        public string or_key = "";      // another key that does it too, in the cheatsheet ("Backspace")
        public Now? shows = null;       // whether the bar shows it now (null: whenever the bar's list has it)
        public Words? named = null;     // what fills label's %s on the bar

        public KeyRow (string group, string label, string key, Key? press) {
            this.group = group;
            this.label = label;
            this.key = key;
            this.press = press;
        }

        /* Shown on the bar only when shows () says so. → this row */
        public KeyRow when (owned Now shows) {
            this.shows = (owned) shows;
            return this;
        }

        /* The cheatsheet says it in these words. → this row */
        public KeyRow sheet (string words) {
            sheet_label = words;
            return this;
        }

        /* Another key does it too ("Ctrl + F or typing"), as the cheatsheet says. → this row */
        public KeyRow or (string other) {
            or_key = other;
            return this;
        }

        /* label's %s, on the bar, is what named () says now. → this row */
        public KeyRow name (owned Words named) {
            this.named = (owned) named;
            return this;
        }

        /* Whether the bar shows it now. */
        public bool showing () {
            return shows == null || shows ();
        }

        /* Its hint on the bar, now. */
        public Hint hint () {
            var l = named != null && "%s" in label ? label.replace ("%s", named ()) : label;
            return Hint (l, key);
        }
    }

    /* An app's keys: one table that feeds its Key bar and its cheatsheet (F1), so their
     * words never drift apart. Rows go in in the cheatsheet's order: its cards follow the
     * order the table first names each group, its rows the table's order. The bar shows
     * the rows an app lists for what's on screen, in that list's order, those that show
     * now (KeyRow.when).
     *
     *   var keys = new Tui.Keys ();
     *   var copy = keys.add ("Files", "Copy", "Ctrl + C", new Tui.Key.typed ('c', Tui.Mods.CTRL))
     *                  .when (() => pane.current != null);
     *   var all = keys.add ("View", "All keys", "F1", new Tui.Key (Tui.KeyKind.F1));
     *   drawing:      keys.draw_bar (screen, 0, h - 1, w, {open, copy, paste}, all);
     *   on a click:   var row = keys.hint_at (k.x, k.y); if (row != null && row.press != null) k = row.press;
     *   F1:           sheet = keys.sheet (); … sheet.draw (screen, 0, 0, w, h - 2); */
    public class Keys : Object {
        GenericArray<KeyRow> rows = new GenericArray<KeyRow> ();
        KeyRow[] drawn = {};    // the bar's rows as drawn last, where each starts and its cells
        int[] drawn_at = {};
        int[] drawn_w = {};
        int drawn_y = -1;

        /* A row: on the cheatsheet's card group ("": the bar only), what it does, its key,
         * and the key a click on its hint presses (null: none). → the row */
        public KeyRow add (string group, string label, string key, Key? press = null) {
            var r = new KeyRow (group, label, key, press);
            rows.add (r);
            return r;
        }

        /* The Key bar (key_bar ()) of these rows that show now, and last at its right end. */
        public void draw_bar (Screen s, int x, int y, int w, KeyRow[] order, KeyRow? last = null, string? bg = null) {
            KeyRow[] shown = {};
            Hint[] hs = {};
            int[] widths = {};
            foreach (var r in order) {
                if (r.showing ()) {
                    var h = r.hint ();
                    shown += r;
                    hs += h;
                    widths += h.cells ();
                }
            }
            if (last != null) {
                var lh = last.hint ();
                shown += last;
                widths += lh.cells ();
                drawn_at = key_bar (s, x, y, w, hs, lh, bg);
            } else {
                drawn_at = key_bar (s, x, y, w, hs, null, bg);
            }
            drawn = shown;
            drawn_w = widths;
            drawn_y = y;
        }

        /* The row whose hint the bar drew last at cell x of row y (a click on it), or null. */
        public KeyRow? hint_at (int x, int y) {
            if (y != drawn_y)
                return null;
            for (var i = 0; i < drawn.length && i < drawn_at.length; i++) {
                var start = drawn_at[i];
                if (start >= 0 && x >= start && x < start + drawn_w[i])
                    return drawn[i];
            }
            return null;
        }

        /* Every key, as the cheatsheet shows them: a card for each group. */
        public Cheatsheet sheet () {
            var c = new Cheatsheet ();
            foreach (var r in rows.data) {
                if (r.group == "")
                    continue;
                var what = r.sheet_label != "" ? r.sheet_label : r.label;
                c.add (r.group, what, r.or_key != "" ? "%s or %s".printf (r.key, r.or_key) : r.key);
            }
            return c;
        }
    }

    /* A card of the cheatsheet: its caption, and its rows (what, key). */
    class Card : Object {
        public string caption;
        public GenericArray<string> whats = new GenericArray<string> ();
        public GenericArray<string> keys = new GenericArray<string> ();

        public Card (string caption) {
            this.caption = caption;
        }

        public int height {   // its caption, a blank row, its rows and a blank row after them
            get {
                return 2 + whats.length + 1;
            }
        }
    }

    /* Every key of an app, drawn in cells as hyppuccin's Neovim draws its cheatsheet
     * (nvim/lua/hyppuccin/cheatsheet.lua): a title row, the keyboard glyph in teal and the
     * title bright and bold, centred; then cards CARD_W wide, GAP apart, in as many columns
     * as the width takes, each card going to the shortest column, the columns centred.
     * A card has its caption (teal, bold, UPPERCASE) and its rows, "what it does ····· key":
     * the words fg, the dots border, the key bright and bold. No hint line under the title:
     * the Key bar says how to close it. Taller than the window, it scrolls: Up, Down, Page
     * Up, Page Down, Home, End and the wheel (scroll ()). Narrower than a card, the cards
     * narrow to the window and their words are cut with …. */
    public class Cheatsheet : Object {
        public const int CARD_W = 40;
        public const int GAP = 3;
        public const unichar GLYPH = 0xF030C;   // keyboard (Material Design), as Neovim's
        const int WHEEL_ROWS = 3;
        const int HEAD = 3;                     // a blank row, the title, a blank row

        public string title;
        /* The first row shown (scrolled). */
        public int top { get; private set; default = 0; }
        GenericArray<Card> cards = new GenericArray<Card> ();
        int last_h = 0;          // the rows it was drawn in last, for a page and the end
        int last_total = 0;      // and the rows it had then

        public Cheatsheet (string title = "Keys") {
            this.title = title;
        }

        /* A row on the card group (made when it's new): what it does, and its key. */
        public void add (string group, string what, string key) {
            Card? card = null;
            foreach (var c in cards.data)
                if (c.caption == group)
                    card = c;
            if (card == null) {
                card = new Card (group);
                cards.add (card);
            }
            card.whats.add (what);
            card.keys.add (key);
        }

        /* How wide a card is in w cells: CARD_W, or the window's width less the margins. */
        public static int card_width (int w) {
            return int.max (int.min (CARD_W, w - 4), 1);
        }

        /* How many columns of cards w cells take (Neovim's sum). */
        public static int columns (int w) {
            return int.max (1, (w - 4 + GAP) / (card_width (w) + GAP));
        }

        /* Each card's column and first row (from the first card row), the shortest column
         * taking the next card. → the cards' rows in all */
        int lay_out (int ncol, out int[] col, out int[] row) {
            var heights = new int[ncol];
            col = new int[cards.length];
            row = new int[cards.length];
            for (var i = 0; i < cards.length; i++) {
                var best = 0;
                for (var c = 1; c < ncol; c++)
                    if (heights[c] < heights[best])
                        best = c;
                col[i] = best;
                row[i] = heights[best];
                heights[best] += cards[i].height;
            }
            var most = 0;
            foreach (var hgt in heights)
                most = int.max (most, hgt);
            return most;
        }

        /* All its rows, drawn w cells wide. */
        public int rows (int w) {
            int[] col, row;
            return HEAD + lay_out (columns (w), out col, out row);
        }

        /* Drawn in x, y, w × h on bg, from the row scrolled to (kept in range). */
        public void draw (Screen s, int x, int y, int w, int h, string? bg = null) {
            s.fill (x, y, w, h, Style (null, bg));
            if (w <= 0 || h <= 0)
                return;
            var ncol = columns (w);
            var cw = card_width (w);
            int[] col, row;
            var total = HEAD + lay_out (ncol, out col, out row);
            last_h = h;
            last_total = total;
            top = top.clamp (0, int.max (total - h, 0));
            // the title row: the keyboard glyph in teal, two cells, the title bright and bold
            var g = glyph (GLYPH, "");
            var head = g != "" ? g + "  " + title : title;
            var ty = y + 1 - top;
            if (ty >= y && ty < y + h) {
                var tx = x + int.max (0, (w - text_width (head)) / 2);
                if (g != "")
                    s.put (tx, ty, g, Style ("teal", bg));
                s.put (tx + text_width (head) - text_width (title), ty, fit (title, w), Style ("bright", bg, true));
            }
            var margin = int.max (2, (w - ncol * cw - (ncol - 1) * GAP) / 2);
            for (var i = 0; i < cards.length; i++) {
                var cx = x + margin + col[i] * (cw + GAP);
                var cy = y + HEAD + row[i] - top;
                var card = cards[i];
                if (cy >= y && cy < y + h)
                    caption (s, cx, cy, card.caption, cw, bg);
                for (var j = 0; j < card.whats.length; j++) {
                    var ry = cy + 2 + j;
                    if (ry >= y && ry < y + h)
                        card_row (s, cx, ry, cw, card.whats[j], card.keys[j], bg);
                }
            }
        }

        /* "what it does ····· key", cw cells: what cut with … when the key leaves too little. */
        static void card_row (Screen s, int x, int y, int cw, string what, string key, string? bg) {
            var k = text_width (key) + 5 > cw ? fit (key, int.max (cw - 5, 1)) : key;
            var kw = text_width (k);
            var d = fit (what, cw - kw - 3);
            var dw = text_width (d);
            var dots = int.max (cw - dw - kw - 2, 1);
            s.put (x, y, d, Style ("fg", bg));
            s.put (x + dw + 1, y, repeat ("\u00b7", dots), Style ("border", bg));
            s.put (x + dw + 1 + dots + 1, y, k, Style ("bright", bg, true));
        }

        /* A key that scrolls it (Up, Down, Page Up, Page Down, Home, End, the wheel):
         * scrolled, as far as it goes. → whether k was one */
        public bool scroll (Key k) {
            var page = int.max (last_h - 1, 1);
            var end = int.max (last_total - last_h, 0);
            switch (k.kind) {
            case KeyKind.UP: top = int.max (top - 1, 0); return true;
            case KeyKind.DOWN: top = int.min (top + 1, end); return true;
            case KeyKind.PAGE_UP: top = int.max (top - page, 0); return true;
            case KeyKind.PAGE_DOWN: top = int.min (top + page, end); return true;
            case KeyKind.HOME: top = 0; return true;
            case KeyKind.END: top = end; return true;
            case KeyKind.MOUSE:
                if (k.action == MouseAction.WHEEL_UP) {
                    top = int.max (top - WHEEL_ROWS, 0);
                    return true;
                }
                if (k.action == MouseAction.WHEEL_DOWN) {
                    top = int.min (top + WHEEL_ROWS, end);
                    return true;
                }
                return false;
            default:
                return false;
            }
        }
    }
}
