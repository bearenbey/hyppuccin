/* The checks of the terminal apps' kit (tools/tui.vala), for ./test: keys from kitty, tmux
 * and the Linux console, the screen's cells and widths, drawing by difference, the
 * theme's colours and their live change, the pieces, and the terminal's modes, which
 * always come back. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   tui-test [TREE]    TREE, the scratch copy, isn't needed: the theme is a theme.ini in
 *                      a folder of its own, the terminals are pseudo-terminals it opens
 *                      itself, and tmux (where it's installed) a server of its own
 *
 * Nothing reaches the terminal it runs in or the desktop: no window opens. */

namespace TuiTest {
    int failed = 0;
    string tmp;          // the checks' own folder, removed at the end
    string self_exe;
    string root;         // HYPPUCCIN_ROOT: its desktop/theme.ini is the theme
    GenericArray<string> outputs;   // every byte string drawn, for the no-italic check

    [CCode (cname = "TIOCSWINSZ", cheader_filename = "sys/ioctl.h")]
    extern const int TIOCSWINSZ;
    [CCode (cname = "prctl", cheader_filename = "sys/prctl.h")]
    extern int prctl (int option, ulong arg2, ulong arg3 = 0, ulong arg4 = 0, ulong arg5 = 0);
    const int PR_SET_DUMPABLE = 4;

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.printf ("PASS %s\n", name);
        } else {
            stdout.printf ("FAIL %s\t%s\n", name.replace ("\n", " "), (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
            failed++;
        }
        stdout.flush ();
    }

    /* Bytes as they read in a check's detail: \e for ESC, \xNN for other controls. */
    string show (string bytes) {
        var b = new StringBuilder ();
        for (var i = 0; i < bytes.length; i++) {
            var c = (uint8) bytes[i];
            if (c == 0x1b)
                b.append ("\\e");
            else if (c < 0x20 || c == 0x7f)
                b.append ("\\x%02x".printf (c));
            else
                b.append_c ((char) c);
        }
        return b.str;
    }

    void write_file (string path, string text) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            printerr ("tui-test: %s\n", e.message);
        }
    }

    string read_file (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return "";
        }
        return text;
    }

    /* Run the main loop until done () says so, or `seconds` pass. → done () */
    bool wait_until (owned SourceFunc done, double seconds) {
        var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
        while (!done () && get_monotonic_time () < end) {
            if (!MainContext.default ().iteration (false))
                Thread.usleep (2000);
        }
        return done ();
    }

    void idle_for (double seconds) {
        wait_until (() => false, seconds);
    }


    // ── The theme: a theme.ini of the checks' own ──

    const string[] ROLES = {"shadow", "crust", "field", "sidebar", "base", "header", "hover", "border", "surface",
                            "selection", "border_hi", "black_hi", "overlay", "muted", "comment", "subtle", "fg",
                            "bright", "white", "accent", "accent_hi", "accent_bg", "accent_dim", "critical_bg",
                            "urgent_bg", "teal", "yellow", "yellow_hi", "green", "green_hi", "blue", "blue_hi",
                            "magenta", "magenta_hi", "cyan", "cyan_hi", "red", "red_hi", "red_dark"};

    /* Role i's colour in theme number `theme`, made up, so no colour is typed here. */
    int[] rgb (int theme, int i) {
        return {(i * 6 + theme * 50) % 256, (200 - i * 4 + theme * 7) % 256, (30 + i * 5 + theme * 90) % 256};
    }

    string hex (int theme, string role) {
        var i = 0;
        while (i < ROLES.length && ROLES[i] != role)
            i++;
        var c = rgb (theme, i);
        return "#%02x%02x%02x".printf (c[0], c[1], c[2]);
    }

    string theme_ini (int theme) {
        var b = new StringBuilder ();
        b.append ("[font]\nui=Sans\nmono=Mono\nweight=500\n\n[shape]\nradius=8\noutline=0.75\n\n");
        b.append ("[glass]\nopacity=0.8\nblur=12\nbar=0.8\nnotifications=0.8\n\n[layout]\ngaps_out=10\nbar_height=30\n\n");
        b.append ("[tiling]\ndefault=dwindle\ndwindle=accent\n\n[weather]\ncity=Reykjavik\nunits=metric\n\n");
        b.append ("[type]\nbody=13\n\n[space]\ns=8\n\n[size]\nrow=32\n\n[motion]\nduration=0.25\n\n[colors]\n");
        foreach (var role in ROLES)
            b.append ("%s=%s\n".printf (role, hex (theme, role)));
        return b.str;
    }

    string theme_path () {
        return Path.build_filename (root, "desktop", "theme.ini");
    }

    /* A new theme.ini as `rice apply` writes one: a whole new file renamed over the old. */
    void replace_theme (int theme) {
        var part = theme_path () + ".new";
        write_file (part, theme_ini (theme));
        FileUtils.rename (part, theme_path ());
    }

    string truecolour (int theme, string role, bool bg = false) {
        var h = hex (theme, role);
        int r = h[1].xdigit_value () * 16 + h[2].xdigit_value ();
        int g = h[3].xdigit_value () * 16 + h[4].xdigit_value ();
        int b = h[5].xdigit_value () * 16 + h[6].xdigit_value ();
        return "%d8;2;%d;%d;%d".printf (bg ? 4 : 3, r, g, b);
    }


    // ── Keys ──

    string names_of (GenericArray<Tui.Key> keys) {
        string[] n = {};
        foreach (var k in keys.data)
            n += k.kind == Tui.KeyKind.PASTE ? "Paste \"%s\"".printf (show (k.text)) : k.name ();
        return string.joinv (" | ", n);
    }

    void add_all (GenericArray<Tui.Key> to, GenericArray<Tui.Key> keys) {
        foreach (var k in keys.data)
            to.add (k);
    }

    /* The keys in bytes, read at once, then what's held flushed (as after the wait). */
    string decode (string bytes) {
        var d = new Tui.Decoder ();
        var all = new GenericArray<Tui.Key> ();
        add_all (all, d.feed (bytes.data));
        add_all (all, d.flush ());
        return names_of (all);
    }

    /* The same, a byte at a time. */
    string decode_bytewise (string bytes) {
        var d = new Tui.Decoder ();
        var all = new GenericArray<Tui.Key> ();
        for (var i = 0; i < bytes.length; i++)
            add_all (all, d.feed (new uint8[] {(uint8) bytes[i]}));
        add_all (all, d.flush ());
        return names_of (all);
    }

    void decoding () {
        // { bytes, the keys, where they come from }
        string[,] cases = {
            {"abc", "a | b | c", "typed text"},
            {"é中😀", "é | 中 | 😀", "UTF-8 text of 2, 3 and 4 bytes"},
            {"A", "A", "a capital letter, as typed"},
            {" ", "Space", "the space bar"},
            {"\003", "Ctrl + C", "Ctrl + C, the byte any terminal sends"},
            {"\032", "Ctrl + Z", "Ctrl + Z (Undo)"},
            {"\031", "Ctrl + Y", "Ctrl + Y (Redo)"},
            {"\001", "Ctrl + A", "Ctrl + A (Select all)"},
            {"\006", "Ctrl + F", "Ctrl + F (Find)"},
            {"\030", "Ctrl + X", "Ctrl + X (Cut)"},
            {"\026", "Ctrl + V", "Ctrl + V (Paste)"},
            {"\023", "Ctrl + S", "Ctrl + S (no flow control)"},
            {"\021", "Ctrl + Q", "Ctrl + Q (no flow control)"},
            {"\r", "Enter", "Enter"},
            {"\t", "Tab", "Tab"},
            {"\x7f", "Backspace", "Backspace"},
            {"\010", "Ctrl + Backspace", "Ctrl + Backspace as kitty and tmux send it plain (^H)"},
            // kitty, with its keyboard protocol on (disambiguate)
            {"\033[99;5u", "Ctrl + C", "kitty: CSI 99;5u"},
            {"\033[122;6u", "Ctrl + Shift + Z", "kitty: CSI 122;6u"},
            {"\033[121;5u", "Ctrl + Y", "kitty: CSI 121;5u"},
            {"\033[27u", "Esc", "kitty: Esc as CSI 27u"},
            {"\033[127;5u", "Ctrl + Backspace", "kitty: CSI 127;5u"},
            {"\033[13;2u", "Shift + Enter", "kitty: CSI 13;2u"},
            {"\033[97;3u", "Alt + A", "kitty: Alt + A as CSI 97;3u"},
            {"\033[57414u", "Enter", "kitty: the keypad's Enter (CSI 57414u)"},
            {"\033[57417;2u", "Shift + Left", "kitty: the keypad's Left with Shift"},
            {"\033[57400u", "1", "kitty: the keypad's 1"},
            {"\033[97;5:3u", "", "kitty: a key let go is no key"},
            {"\033[57441u", "", "kitty: Shift on its own is no key"},
            {"\033[1;5D", "Ctrl + Left", "kitty: CSI 1;5D"},
            {"\033[1;2A", "Shift + Up", "kitty: CSI 1;2A"},
            {"\033[1;6C", "Ctrl + Shift + Right", "kitty: CSI 1;6C"},
            {"\033[1;9A", "Super + Up", "kitty: CSI 1;9A"},
            {"\033[H", "Home", "kitty: CSI H"},
            {"\033[F", "End", "kitty: CSI F"},
            {"\033[1;2H", "Shift + Home", "kitty: CSI 1;2H"},
            {"\033[1;5F", "Ctrl + End", "kitty: CSI 1;5F"},
            {"\033[3~", "Delete", "kitty: CSI 3~"},
            {"\033[3;5~", "Ctrl + Delete", "kitty: CSI 3;5~"},
            {"\033[5~", "Page Up", "kitty: CSI 5~"},
            {"\033[6;2~", "Shift + Page Down", "kitty: CSI 6;2~"},
            {"\033[2~", "Insert", "kitty: CSI 2~"},
            {"\033[P", "F1", "kitty: F1 as CSI P"},
            {"\033[1;5P", "Ctrl + F1", "kitty: CSI 1;5P"},
            {"\033[13~", "F3", "kitty: F3 as CSI 13~"},
            {"\033[15~", "F5", "kitty: CSI 15~"},
            {"\033[24~", "F12", "kitty: CSI 24~"},
            {"\033[Z", "Shift + Tab", "kitty: CSI Z"},
            // tmux 3.8a with extended-keys on (recorded from tmux send-keys)
            {"\033[1~", "Home", "tmux: Home as CSI 1~"},
            {"\033[4~", "End", "tmux: End as CSI 4~"},
            {"\033[27;5;127~", "Ctrl + Backspace", "tmux: CSI 27;5;127~ (modifyOtherKeys)"},
            {"\033[27;5;13~", "Ctrl + Enter", "tmux: CSI 27;5;13~"},
            {"\033[27;2;13~", "Shift + Enter", "tmux: CSI 27;2;13~"},
            {"\033[27;5;49~", "Ctrl + 1", "tmux: CSI 27;5;49~"},
            {"\033x", "Alt + X", "tmux: Alt + X as ESC x"},
            {"\033A", "Alt + Shift + A", "tmux: ESC A"},
            {"\033\r", "Alt + Enter", "tmux: ESC CR"},
            {"\033\001", "Ctrl + Alt + A", "tmux: ESC ^A"},
            {"\033\x7f", "Alt + Backspace", "tmux: ESC DEL"},
            {"\033\033OP", "Esc | F1", "tmux: Esc and F1 in one read"},
            {"\033OP", "F1", "tmux: F1 as SS3 P"},
            {"\033[1;3D", "Alt + Left", "tmux: CSI 1;3D"},
            {"\033[1;5H", "Ctrl + Home", "tmux: CSI 1;5H"},
            {"\033[15;2~", "Shift + F5", "tmux: CSI 15;2~"},
            {"\033[1;6A", "Ctrl + Shift + Up", "tmux: CSI 1;6A"},
            // the Linux console
            {"\033[[A", "F1", "the console: F1 as ESC [ [ A"},
            {"\033[[E", "F5", "the console: F5 as ESC [ [ E"},
            {"\033[17~", "F6", "the console: CSI 17~"},
            {"\033[A", "Up", "the console: CSI A"},
            {"\033[D", "Left", "the console: CSI D"},
            {"\033[M !!", "Press left at 0, 0", "the console: an X10 click"},
            {"\033[M#++", "Release at 10, 10", "the console: an X10 release"},
            // application modes
            {"\033OA", "Up", "SS3 A"},
            {"\033OH", "Home", "SS3 H"},
            {"\033OB\033OC\033OD\033OF", "Down | Right | Left | End", "SS3 B, C, D and F"},
            {"\033OQ\033OR\033OS", "F2 | F3 | F4", "SS3 Q, R and S"},
            {"\033[B\033[1;5Q\033[R\033[S", "Down | Ctrl + F2 | F3 | F4", "CSI B, Q, R and S"},
            {"\033OM", "Enter", "SS3 M, the keypad's Enter"},
            {"\033Oq", "1", "SS3 q, the keypad's 1"},
            {"\033O5D", "Ctrl + Left", "an old xterm's SS3 5 D"},
            {"\033O1P", "F1", "an old xterm's SS3 1 P: no modifier"},
            // the mouse (SGR)
            {"\033[<0;10;5M", "Press left at 9, 4", "SGR mouse: a click"},
            {"\033[<0;10;5m", "Release left at 9, 4", "SGR mouse: letting go"},
            {"\033[<32;11;5M", "Drag left at 10, 4", "SGR mouse: a drag"},
            {"\033[<2;1;1M", "Press right at 0, 0", "SGR mouse: the right button"},
            {"\033[<64;3;3M", "Wheel up at 2, 2", "SGR mouse: the wheel up"},
            {"\033[<65;3;3M", "Wheel down at 2, 2", "SGR mouse: the wheel down"},
            {"\033[<16;3;3M", "Ctrl + Press left at 2, 2", "SGR mouse: Ctrl + click"},
            {"\033[<35;4;4M", "Move at 3, 3", "SGR mouse: a move with no button"},
            // bracketed paste: the text whole, never keys
            {"\033[200~hello\033[A world\r\n\033[201~x", "Paste \"hello\\e[A world\\x0d\\x0a\" | x",
             "a paste with an escape and a line end inside, then a key"},
            {"\033[200~a\033[20b\033[201~", "Paste \"a\\e[20b\"", "a paste with half an end marker inside"},
            {"\033[200~\003\032\033[201~", "Paste \"\\x03\\x1a\"", "Ctrl + C and Ctrl + Z inside a paste are text"},
            {"\033[200~héllo 😀\033[201~", "Paste \"héllo 😀\"", "a paste of UTF-8"},
            {"\033[200~\033[201~x", "Paste \"\" | x", "an empty paste, then a key"},
            {"\033[201~", "", "a paste's end with no start is nothing"},
            // what isn't a key
            {"\033[?1u", "", "the kitty protocol's answer"},
            {"\033[?62;22c", "", "the device attributes answer"},
            {"\033[I\033[O", "", "focus reports"},
            {"\033[u", "", "CSI u with no number"},
            {"\xff" + "a", "a", "a byte that isn't UTF-8 is dropped"},
            {"\033", "Esc", "a lone Esc, after the wait"},
            {"\033[", "Alt + [", "ESC [ alone, after the wait"},
            {"\033[1;5", "", "half a sequence, after the wait"}
        };
        string[] off_bytewise = {};
        for (var i = 0; i < cases.length[0]; i++) {
            var got = decode (cases[i, 0]);
            check ("keys, %s: %s".printf (cases[i, 2], cases[i, 1] == "" ? "no key" : cases[i, 1]),
                   got == cases[i, 1], "got \"%s\" from %s".printf (got, show (cases[i, 0])));
            var bytewise = decode_bytewise (cases[i, 0]);
            if (bytewise != got)
                off_bytewise += "%s: \"%s\"".printf (show (cases[i, 0]), bytewise);
        }
        check ("keys: every one of them comes out the same when it comes a byte at a time", off_bytewise.length == 0,
               string.joinv ("; ", off_bytewise));

        var d = new Tui.Decoder ();
        var keys = d.feed (new uint8[] {0});
        add_all (keys, d.flush ());
        check ("keys: NUL is Ctrl + Space", names_of (keys) == "Ctrl + Space", names_of (keys));

        // a lone Esc waits a little, a sequence's start longer
        d = new Tui.Decoder ();
        var first = d.feed ("\033".data);
        check ("keys: a lone ESC byte waits (it may start a sequence)", first.length == 0 && d.pending,
               names_of (first));
        check ("keys: the wait for a lone Esc is short (about 25 ms)", d.wait () >= 10 && d.wait () <= 50,
               d.wait ().to_string ());
        var after = d.flush ();
        check ("keys: after the wait, the lone ESC is Esc", names_of (after) == "Esc" && !d.pending, names_of (after));
        d = new Tui.Decoder ();
        d.feed ("\033".data);
        var up = d.feed ("[A".data);
        check ("keys: ESC then [A in the next read is Up, not Esc", names_of (up) == "Up", names_of (up));
        d = new Tui.Decoder ();
        d.csi_u = true;
        d.feed ("\033".data);
        check ("keys: with the kitty protocol on, a lone ESC byte waits longer (Esc comes as CSI 27u)",
               d.wait () > Tui.Decoder.ESC_WAIT, d.wait ().to_string ());
        d = new Tui.Decoder ();
        var p1 = d.feed ("\033[200~ab\033[2".data);
        check ("keys: a paste whose end hasn't come is held", p1.length == 0 && d.pending
               && d.wait () == Tui.Decoder.PASTE_WAIT, names_of (p1));
        var p2 = d.feed ("01~c".data);
        check ("keys: a paste's end split over two reads ends it", names_of (p2) == "Paste \"ab\" | c", names_of (p2));
        d = new Tui.Decoder ();
        d.feed ("\033[200~unfinished".data);
        var p3 = d.flush ();
        check ("keys: a paste whose end never comes is pasted after the wait", names_of (p3) == "Paste \"unfinished\"",
               names_of (p3));
        d = new Tui.Decoder ();
        d.feed ("\033[200~".data);
        var p4 = d.flush ();
        check ("keys: a paste that only began is an empty one after the wait", names_of (p4) == "Paste \"\"", names_of (p4));
        d = new Tui.Decoder ();
        d.feed ("\033[?7u\033[?62;22c".data);
        check ("keys: the terminal's answers are read (kitty flags 7, device attributes)",
               d.kitty_flags == 7 && d.answered, "%d %s".printf (d.kitty_flags, d.answered.to_string ()));
        d = new Tui.Decoder ();
        var big = new StringBuilder ("\033[200~");
        for (var i = 0; i < 20000; i++)
            big.append ("line %d\r\n".printf (i));
        var big_text = big.str.substring (6);
        big.append ("\033[201~");
        var got_big = new GenericArray<Tui.Key> ();
        for (var at = 0; at < big.len; at += 4096)
            add_all (got_big, d.feed (big.str.data[at:int.min (at + 4096, (int) big.len)]));
        check ("keys: a long paste (200 KB, in 4 KB reads) comes whole, as one paste",
               got_big.length == 1 && got_big[0].text == big_text, "%u keys".printf (got_big.length));

        // the Key itself
        var z = decode_keys ("\032")[0];
        check ("keys: Ctrl + Z matches 'z' with Ctrl, as an app asks", z.matches_char ('z', Tui.Mods.CTRL)
               && !z.matches_char ('z') && !z.is_text ());
        var su = decode_keys ("\033[1;2A")[0];
        check ("keys: Shift + Up matches Up with Shift", su.matches (Tui.KeyKind.UP, Tui.Mods.SHIFT)
               && !su.matches (Tui.KeyKind.UP));
        check ("keys: a typed letter is text", decode_keys ("q")[0].is_text () && decode_keys ("Q")[0].is_text ());
        var click = decode_keys ("\033[<0;10;5M")[0];
        check ("keys: a click says its button and cell, from 0", click.kind == Tui.KeyKind.MOUSE
               && click.action == Tui.MouseAction.PRESS && click.button == 1 && click.x == 9 && click.y == 4);
    }

    Tui.Key[] decode_keys (string bytes) {
        var d = new Tui.Decoder ();
        var all = new GenericArray<Tui.Key> ();
        add_all (all, d.feed (bytes.data));
        add_all (all, d.flush ());
        Tui.Key[] keys = {};
        foreach (var k in all.data)
            keys += k;
        if (keys.length == 0)
            keys += new Tui.Key (Tui.KeyKind.F12, Tui.Mods.SUPER | Tui.Mods.ALT);   // none: the checks on it fail
        return keys;
    }


    // ── The screen ──

    /* Where a cluster may start: never inside a letter's bytes, nor inside a cluster. */
    void boundaries () {
        const string S = "aé👍🏽b";   // bytes: a 0, é 1-2, the thumb 3-6, its skin tone 7-10, b 11
        string[] at = {};
        for (var i = 0; i <= S.length; i++)
            if (Tui.is_boundary (S, i))
                at += i.to_string ();
        check ("clusters: a boundary is where one starts, and the end", string.joinv (" ", at) == "0 1 3 11 12",
               string.joinv (" ", at));
    }

    /* The clusters a terminal draws as one, counted as kitty does and as tmux does. */
    void clusters (Tui.Screen s) {
        Tui.set_cells_rule (Tui.Cells.KITTY);
        string[] joined = {"👍🏽", "👨\u200D👩\u200D👧", "🇬🇧",
                           "👩🏽\u200D💻", "\u2764\uFE0F", "1\uFE0F\u20E3"};
        foreach (var rule in new Tui.Cells[] {Tui.Cells.KITTY, Tui.Cells.TMUX}) {
            Tui.set_cells_rule (rule);
            var bad = "";
            foreach (var e in joined) {
                s.clear ();
                var used = s.put (0, 0, e + "x");
                if (used != 3 || Tui.text_width (e + "x") != 3 || s.cell_text (0, 0) != e || !s.is_wide (0, 0)
                    || s.cell_text (2, 0) != "x" || Tui.cluster_end (e + "x", 0) != e.length)
                    bad += "%s: %d cells, text_width %d, cell \"%s\"; ".printf (e, used, Tui.text_width (e + "x"),
                                                                             s.cell_text (0, 0));
            }
            check ("clusters (%s's count): a skin tone, joined emoji, a flag, ❤️ and a keycap take two cells, whole in one"
                   .printf (rule == Tui.Cells.KITTY ? "kitty" : "tmux"), bad == "", bad);
        }
        Tui.set_cells_rule (Tui.Cells.KITTY);
        var hands = "";
        foreach (var c in new unichar[] {0x261D, 0x270C, 0x26F9, 0x1F590})
            if (Tui.cell_width (c) != 2)
                hands += "U+%04X ".printf (c);
        check ("clusters: the hands and people a skin tone can follow (☝ ✌ ⛹ 🖐) are wide, as kitty and tmux draw them",
               hands == "", hands);
        s.clear ();
        var family = "👨\u200D👩\u200D👧";
        var at_edge = s.put (9, 0, family);
        check ("clusters: one that doesn't fit at the right edge becomes a space, never half of it",
               at_edge == 1 && s.cell_text (9, 0) == " ", "%d \"%s\"".printf (at_edge, s.cell_text (9, 0)));
        var fitted = Tui.fit ("a👍🏽bcd", 4) + " " + Tui.fit ("ab👍🏽cd", 4);
        check ("clusters: fit () never cuts inside one", fitted == "a👍🏽\u2026 ab\u2026", fitted);

        // where they differ: text, kitty's cells, tmux's (measured: kitty 0.51, tmux 3.8a)
        string[] differ = {"🇫", "2", "1",                        // a lone flag letter
                           "🇫🇷🇩", "4", "3",      // a flag and a lone letter
                           "a🏽", "1", "3",                         // a skin tone after a letter
                           "a\uFE0F", "1", "2",                             // the emoji selector after a letter
                           "😀\uFE0E", "1", "2",                    // the text selector after an emoji
                           "a\u200D😀", "3", "1",                   // an emoji joined to a letter
                           "😀\u200D\u4E2D", "4", "2",              // a CJK character joined to an emoji
                           "😀\u200Da", "3", "3",                   // a letter after an emoji's joiner
                           "x\u200D\u200Dy", "2", "2",
                           "हिन्दी", "2", "5",                         // vowel signs, and letters a virama joins
                           "क्\u200Dष", "1", "1",
                           "क्\u200Cष", "2", "2",                      // kept apart by a non-joiner
                           "বাংলা", "2", "5",
                           "co\u00ADop", "4", "5",                     // a soft hyphen
                           "ｶﾞ", "1", "2"};                           // halfwidth kana with its voice mark
        var wrong = "";
        for (var k = 0; k < differ.length; k += 3) {
            Tui.set_cells_rule (Tui.Cells.KITTY);
            var kw = Tui.text_width (differ[k]);
            Tui.set_cells_rule (Tui.Cells.TMUX);
            var tw = Tui.text_width (differ[k]);
            if (kw != int.parse (differ[k + 1]) || tw != int.parse (differ[k + 2]))
                wrong += "%s: kitty %d (not %s), tmux %d (not %s); ".printf (show (differ[k]), kw, differ[k + 1], tw,
                                                                            differ[k + 2]);
        }
        Tui.set_cells_rule (Tui.Cells.KITTY);
        check ("clusters: where kitty and tmux count differently, each one's count is kept", wrong == "", wrong);
        s.clear ();
        s.put (0, 0, "हिन्दी|");
        check ("clusters: in kitty's count a Hindi word is drawn a cell a syllable, and what follows it stays in line",
               s.cell_text (0, 0) == "हि" && s.cell_text (1, 0) == "न्दी" && s.cell_text (2, 0) == "|"
               && Tui.cluster_start ("हिन्दी", "हिन्दी".length) == "हि".length, s.row_text (0));

        var saved_tmux = Environment.get_variable ("TMUX");
        var saved_term = Environment.get_variable ("TERM");
        Environment.set_variable ("TMUX", "/tmp/tmux-1000/default,1,0", true);
        Environment.set_variable ("TERM", "tmux-256color", true);
        var inside = Tui.detect_cells ();
        Environment.unset_variable ("TMUX");
        Environment.set_variable ("TERM", "screen-256color", true);
        var screen_term = Tui.detect_cells ();
        Environment.set_variable ("TERM", "xterm-kitty", true);
        var outside = Tui.detect_cells ();
        if (saved_tmux != null)
            Environment.set_variable ("TMUX", saved_tmux, true);
        if (saved_term != null)
            Environment.set_variable ("TERM", saved_term, true);
        else
            Environment.unset_variable ("TERM");
        check ("clusters: the count is tmux's inside tmux and kitty's in kitty",
               inside == Tui.Cells.TMUX && screen_term == Tui.Cells.TMUX && outside == Tui.Cells.KITTY,
               "%d %d %d".printf (inside, screen_term, outside));
    }

    void screen () {
        var s = new Tui.Screen (10, 3);
        check ("screen: a new one is blank, its cursor hidden", s.row_text (0) == "          " && !s.cursor_visible);
        var used = s.put (0, 0, "abc");
        check ("screen: text takes a cell a character", used == 3 && s.row_text (0) == "abc       ",
               "%d \"%s\"".printf (used, s.row_text (0)));
        used = s.put (0, 1, "中文");
        check ("screen: a wide character takes two cells, the second empty", used == 4 && s.cell_text (0, 1) == "中"
               && s.cell_text (1, 1) == "" && s.is_wide (0, 1) && s.row_text (1) == "中文      ",
               "%d \"%s\"".printf (used, s.row_text (1)));
        used = s.put (0, 2, "e\u0301x");
        check ("screen: a combining accent joins the character before", used == 2 && s.cell_text (0, 2) == "e\u0301"
               && s.cell_text (1, 2) == "x", "%d \"%s\"".printf (used, s.cell_text (0, 2)));
        s.clear ();
        used = s.put (0, 0, "\u2764\uFE0Fa");
        check ("screen: an emoji selector (VS16) makes the character before wide, as text_width says",
               used == 3 && used == Tui.text_width ("\u2764\uFE0Fa") && s.is_wide (0, 0) && s.cell_text (2, 0) == "a",
               "%d cells, text_width %d".printf (used, Tui.text_width ("\u2764\uFE0Fa")));
        s.clear ();
        used = s.put (9, 0, "中");
        check ("screen: a wide character that doesn't fit at the edge becomes a space", used == 1
               && s.cell_text (9, 0) == " ", "%d \"%s\"".printf (used, s.cell_text (9, 0)));
        used = s.put (7, 1, "abcdef");
        check ("screen: text is clipped at the right edge", used == 3 && s.row_text (1) == "       abc",
               "%d \"%s\"".printf (used, s.row_text (1)));
        clusters (s);
        boundaries ();
        s.clear ();
        used = s.put (0, 0, "abcdef", null, 3);
        check ("screen: text is clipped to max_cells", used == 3 && s.row_text (0) == "abc       ",
               "%d \"%s\"".printf (used, s.row_text (0)));
        used = s.put (0, 1, "ab中", null, 3);
        check ("screen: a wide character past max_cells becomes a space", used == 3 && s.row_text (1) == "ab        "
               && s.cell_text (2, 1) == " ", "%d \"%s\"".printf (used, s.row_text (1)));
        s.clear ();
        s.put (0, 1, "中文");
        s.put (1, 1, "x");
        check ("screen: drawing over a wide character's second half leaves a space in its first",
               s.cell_text (0, 1) == " " && s.cell_text (1, 1) == "x" && s.is_wide (2, 1), s.row_text (1));
        s.put (2, 1, "y");
        check ("screen: drawing over a wide character's first half leaves a space in its second",
               s.cell_text (2, 1) == "y" && s.cell_text (3, 1) == " ", s.row_text (1));
        s.clear ();
        used = s.put (-1, 2, "中ab");
        check ("screen: a wide character half off the left edge leaves a space", used == 3
               && s.row_text (2) == " ab       ", "%d \"%s\"".printf (used, s.row_text (2)));
        s.clear ();
        used = s.put (0, 0, "a\033b\tc");
        check ("screen: control characters aren't drawn, a tab is a space", used == 4 && s.row_text (0) == "ab c      ",
               "%d \"%s\"".printf (used, s.row_text (0)));
        var st = Tui.Style ("accent", "selection", true);
        st.underline = true;
        s.put (0, 1, "s", st);
        var got = s.style_at (0, 1);
        check ("screen: a cell keeps its style", Tui.style_id (got) == Tui.style_id (st) && Tui.style_id (s.style_at (1, 1)) == 0,
               "%s %s".printf (got.fg ?? "-", got.bg ?? "-"));
        s.fill (2, 0, 3, 2, Tui.Style (null, "hover"), '.');
        check ("screen: fill paints a rectangle", s.cell_text (4, 1) == "." && s.style_at (3, 0).bg == "hover"
               && s.cell_text (5, 1) == " " && s.style_at (5, 1).bg == null, s.row_text (0) + "|" + s.row_text (1));
        s.set_cursor (3, 1);
        var placed = s.cursor_x == 3 && s.cursor_y == 1 && s.cursor_visible;
        s.set_cursor (10, 1);
        check ("screen: the cursor goes where it's put, and off the screen it's hidden", placed && !s.cursor_visible);
        check ("screen: text out of the rows draws nothing", s.put (0, 3, "x") == 0 && s.put (0, -1, "x") == 0);
        // "\xe2" starts a character of three bytes that never comes
        s.clear ();
        var bad = "a\xe2" + "bcd\xf0\x9f";
        used = s.put (0, 0, bad);
        check ("screen: bytes that aren't UTF-8 (a file's name can hold them) are U+FFFD, and no letter after them is lost",
               s.row_text (0).validate () && s.row_text (0).has_prefix ("a\uFFFDbcd\uFFFD") && used == Tui.text_width (bad),
               "%d %s".printf (used, s.row_text (0).make_valid ()));
        check ("fit, fit_start: the same bytes, the same way", Tui.fit (bad, 4) == "a\uFFFDb\u2026"
               && Tui.fit_start ("abc\xe2" + "d", 3) == "\u2026\uFFFDd" && Tui.fit (bad, 20).validate (),
               Tui.fit (bad, 4).make_valid ());
        var line = string.nfill (200000, 'a');
        var began = get_monotonic_time ();
        var cells = Tui.text_width (line) + Tui.text_width (Tui.fit (line, 80));
        var took = (get_monotonic_time () - began) / 1000;
        check ("text_width, fit: a line of 200 KB is measured at once (not again at every character)",
               cells == 200080 && took < 200, "%d cells in %lld ms".printf (cells, took));
        var c = s.copy ();
        s.put (0, 0, "Z");
        check ("screen: a copy is its own", c.cell_text (0, 0) != "Z" && s.cell_text (0, 0) == "Z");
        check ("fit: a text that's too long ends in …", Tui.fit ("hello world", 6) == "hello\u2026"
               && Tui.fit ("中文字", 4) == "中\u2026" && Tui.fit ("short", 9) == "short"
               && Tui.fit ("x", 0) == "",
               "%s %s".printf (Tui.fit ("hello world", 6), Tui.fit ("中文字", 4)));
        check ("fit_start: a folder that's too long keeps its end, … at its start",
               Tui.fit_start ("~/a/long/way/notes", 9) == "\u2026ay/notes" && Tui.fit_start ("中文字", 4) == "\u2026字"
               && Tui.fit_start ("short", 9) == "short" && Tui.fit_start ("x", 0) == "",
               "%s %s".printf (Tui.fit_start ("~/a/long/way/notes", 9), Tui.fit_start ("中文字", 4)));
    }


    // ── Drawing by difference ──

    /* A terminal emulator small enough for checks: cursor moves, 2J, SGR, cursor
     * visibility, text with wide characters and marks, no autowrap. */
    class Vt : Object {
        public int w;
        public int h;
        public string[] cells;
        public string[] looks;   // the SGR escape each cell was drawn with
        public int cx = 0;
        public int cy = 0;
        public string sgr = "\033[0m";
        public bool cursor_on = true;

        public Vt (int w, int h) {
            this.w = w;
            this.h = h;
            cells = new string[w * h];
            looks = new string[w * h];
            blank ();
        }

        void blank () {
            for (var i = 0; i < w * h; i++) {
                cells[i] = " ";
                looks[i] = "\033[0m";
            }
        }

        void put_cell (int x, string text, string look) {
            var i = cy * w + x;
            if (cells[i] == "" && x > 0)
                cells[i - 1] = " ";
            if (x + 1 < w && cells[i + 1] == "")
                cells[i + 1] = " ";
            cells[i] = text;
            looks[i] = look;
        }

        public void feed (string bytes) {
            var i = 0;
            var last = -1;
            var last_w = 0;
            while (i < bytes.length) {
                if (bytes[i] == 0x1b && i + 1 < bytes.length && bytes[i + 1] == '[') {
                    var j = i + 2;
                    while (j < bytes.length && !(bytes[j] >= 0x40 && bytes[j] <= 0x7e))
                        j++;
                    var p = bytes.substring (i + 2, j - i - 2);
                    var f = bytes[j];
                    if (f == 'H') {
                        var parts = p.split (";");
                        cy = int.parse (parts[0]) - 1;
                        cx = int.parse (parts[1]) - 1;
                    } else if (f == 'J' && p == "2") {
                        blank ();
                    } else if (f == 'm') {
                        sgr = bytes.substring (i, j - i + 1);
                    } else if (p == "?25" && f == 'h') {
                        cursor_on = true;
                    } else if (p == "?25" && f == 'l') {
                        cursor_on = false;
                    }
                    i = j + 1;
                    last = -1;
                    continue;
                }
                unichar c = 0;
                bytes.get_next_char (ref i, out c);
                var cw = Tui.cell_width (c);
                var flag_letter = c >= 0x1F1E6 && c <= 0x1F1FF;
                if (flag_letter)   // kitty draws a flag's letter 2 cells wide
                    cw = 2;
                // kitty's clusters, said its own way: a skin tone joins what's before it, an
                // emoji joins a joiner, a flag's second letter its first
                var joins = last >= 0 && ((c >= 0x1F3FB && c <= 0x1F3FF) || (cells[last].has_suffix ("\u200D") && cw == 2)
                                          || (flag_letter && cells[last].char_count () % 2 == 1
                                              && cells[last].get_char (0) >= 0x1F1E6 && cells[last].get_char (0) <= 0x1F1FF));
                if (joins) {
                    cells[last] += c.to_string ();
                    continue;
                }
                if (cw == 0) {
                    if (last >= 0) {
                        cells[last] += c.to_string ();
                        if (c == 0xFE0F && last_w == 1 && cx < w) {   // as kitty: it widens
                            if (cx + 1 < w && cells[cy * w + cx + 1] == "")
                                cells[cy * w + cx + 1] = " ";
                            cells[cy * w + cx] = "";
                            looks[cy * w + cx] = sgr;
                            cx++;
                            last_w = 2;
                        }
                    }
                    continue;
                }
                if (cx < 0 || cy < 0 || cx + cw > w || cy >= h)
                    continue;
                put_cell (cx, c.to_string (), sgr);
                if (cw == 2) {
                    if (cx + 2 < w && cells[cy * w + cx + 2] == "")
                        cells[cy * w + cx + 2] = " ";
                    cells[cy * w + cx + 1] = "";
                    looks[cy * w + cx + 1] = sgr;
                }
                last = cy * w + cx;
                last_w = cw;
                cx = int.min (cx + cw, w - 1);
            }
        }

        /* Where it differs from screen s drawn in palette p, or null. */
        public string? differs (Tui.Screen s, Tui.Palette p) {
            for (var y = 0; y < h; y++) {
                for (var x = 0; x < w; x++) {
                    var i = y * w + x;
                    if (cells[i] != s.cell_text (x, y))
                        return "cell %d,%d: \"%s\", not \"%s\"".printf (x, y, cells[i], s.cell_text (x, y));
                    if (cells[i] != "" && looks[i] != p.sgr (s.style_at (x, y)))
                        return "cell %d,%d drawn %s, not %s".printf (x, y, show (looks[i]), show (p.sgr (s.style_at (x, y))));
                }
            }
            if (s.cursor_visible != cursor_on)
                return "the cursor is %s".printf (cursor_on ? "shown" : "hidden");
            if (s.cursor_visible && (cx != s.cursor_x || cy != s.cursor_y))
                return "the cursor is at %d,%d, not %d,%d".printf (cx, cy, s.cursor_x, s.cursor_y);
            return null;
        }
    }

    /* The text in an escape stream: what a person sees drawn. */
    string visible (string bytes) {
        try {
            return new Regex ("\033\\[[0-9;?<>]*[ -/]*[@-~]|\033\\][^\007]*\007").replace (bytes, -1, 0, "");
        } catch (RegexError e) {
            return bytes;
        }
    }

    /* An SGR escape in bytes that turns on italic (3), colours' numbers aside. */
    string? italic_in (string bytes) {
        MatchInfo m;
        try {
            var re = new Regex ("\033\\[([0-9;:]*)m");
            for (re.match (bytes, 0, out m); m.matches (); m.next ()) {
                var ps = m.fetch (1).split (";");
                for (var k = 0; k < ps.length; k++) {
                    if (ps[k] == "38" || ps[k] == "48" || ps[k] == "58") {
                        k += (k + 1 < ps.length && ps[k + 1] == "2") ? 4 : 2;
                        continue;
                    }
                    if (ps[k] == "3" || ps[k].has_prefix ("3:"))
                        return show (m.fetch (0));
                }
            }
        } catch (RegexError e) {
            return "the check's own pattern";
        }
        return null;
    }

    string render (Tui.Renderer r, Tui.Screen s) {
        var out_ = r.render (s);
        outputs.add (out_);
        return out_;
    }

    int count_of (string text, string piece) {
        var n = 0;
        var at = 0;
        while ((at = text.index_of (piece, at)) >= 0) {
            n++;
            at += piece.length;
        }
        return n;
    }

    void drawing () {
        var pal = new Tui.Palette (Tui.ColourDepth.TRUECOLOR);
        var r = new Tui.Renderer (pal);
        var s = new Tui.Screen (20, 3);
        s.put (0, 0, "Hello", Tui.Style ("fg"));
        var first = render (r, s);
        check ("drawing: the first frame is drawn whole, from a cleared screen", first.contains ("\033[2J")
               && visible (first) == "Hello", show (first));
        check ("drawing: a frame with no change sends nothing", render (r, s) == "");
        s.put (5, 0, ",", Tui.Style ("fg"));
        var typed = render (r, s);
        check ("drawing: typing a character sends that character only, where it goes",
               visible (typed) == "," && typed.contains ("\033[1;6H") && !typed.contains ("\033[2J"), show (typed));
        check ("drawing: a frame's few bytes stay few (one character typed: under 60 bytes)", typed.length < 60,
               "%d bytes".printf (typed.length));
        s.put (0, 0, "H", Tui.Style ("accent"));
        var restyled = render (r, s);
        check ("drawing: a cell that only changes colour is drawn again, alone", visible (restyled) == "H"
               && restyled.contains (truecolour (1, "accent")), show (restyled));
        s.put (6, 1, "abc", Tui.Style ("fg"));
        var run = render (r, s);
        check ("drawing: a run of changed cells is one cursor move and one colour", visible (run) == "abc"
               && count_of (run, "H") - count_of (visible (run), "H") == 1 && count_of (run, "38;2;") == 1, show (run));
        s.set_cursor (2, 2);
        var cursor = render (r, s);
        check ("drawing: moving the cursor alone sends the move and shows it", cursor == "\033[3;3H\033[?25h",
               show (cursor));
        s.put (6, 1, "z", Tui.Style ("fg"));
        var shown = render (r, s);
        check ("drawing: while a frame draws the cursor is hidden, and it's shown where it belongs after",
               shown.contains ("\033[?25l") && shown.index_of ("\033[?25l") < shown.index_of ("z")
               && shown.has_suffix ("\033[3;3H\033[?25h\033[?2026l"),
               show (shown));
        check ("drawing: a frame is drawn inside synchronized output (mode 2026)", shown.has_prefix ("\033[?2026h"),
               show (shown));
        s.put (0, 2, "中", Tui.Style ("fg"));
        var wide = render (r, s);
        check ("drawing: a wide character is sent once", visible (wide) == "中", show (wide));
        var s2 = new Tui.Screen (21, 3);
        s2.put (0, 0, "Hello", Tui.Style ("fg"));
        var resized = render (r, s2);
        check ("drawing: a new size draws everything again", resized.contains ("\033[2J") && visible (resized) == "Hello",
               show (resized));
        r.invalidate ();
        var again = render (r, s2);
        check ("drawing: after invalidate (), everything again", again.contains ("\033[2J"), show (again));
        var plain = new Tui.Renderer (new Tui.Palette (Tui.ColourDepth.ANSI16));
        plain.sync = false;
        var p = render (plain, s2);
        check ("drawing: without sync (the Linux console), no mode 2026", !p.contains ("2026"), show (p));

        // many random frames: what the terminal ends up showing is the screen
        var rng = new Rand.with_seed (19);
        string[] texts = {"a", "bc", "中", "文字", "e\u0301", "\u2764\uFE0F", " ", "xyz", "😀", "Notes", "—",
                          "👍🏽", "👨\u200D👩\u200D👧", "🇬🇧", "की"};
        string?[] roles = {null, "accent", "muted", "teal", "selection", "bright"};
        var vs = new Tui.Screen (30, 8);
        var vt = new Vt (30, 8);
        var vr = new Tui.Renderer (pal);
        string? wrong = null;
        var frames = 0;
        for (var f = 0; f < 400 && wrong == null; f++) {
            if (f == 200) {
                vs.resize (24, 6);
                vt = new Vt (24, 6);
            }
            var edits = rng.int_range (1, 6);
            for (var e = 0; e < edits; e++) {
                var st = Tui.Style (roles[rng.int_range (0, roles.length)], roles[rng.int_range (0, roles.length)],
                                    rng.boolean ());
                var what = rng.int_range (0, 20);
                if (what == 0)
                    vs.clear ();
                else if (what == 1)
                    vs.fill (rng.int_range (-2, vs.width), rng.int_range (-1, vs.height), rng.int_range (1, 8),
                             rng.int_range (1, 3), st);
                else
                    vs.put (rng.int_range (-1, vs.width), rng.int_range (0, vs.height), texts[rng.int_range (0, texts.length)],
                            st, rng.boolean () ? -1 : rng.int_range (1, 5));
            }
            if (rng.int_range (0, 4) == 0)
                vs.set_cursor (rng.int_range (0, vs.width), rng.int_range (0, vs.height));
            else if (rng.int_range (0, 6) == 0)
                vs.hide_cursor ();
            vt.feed (render (vr, vs));
            wrong = vt.differs (vs, pal);
            frames++;
        }
        check ("drawing: after 400 random frames of edits, wide characters, marks and emoji clusters, the terminal shows each screen",
               wrong == null, "frame %d: %s".printf (frames, wrong ?? ""));
    }


    // ── The palette ──

    void palette () {
        var pal = new Tui.Palette (Tui.ColourDepth.TRUECOLOR);
        check ("palette: the roles come from theme.ini", pal.colour ("accent") == hex (1, "accent")
               && pal.colour ("selection") == hex (1, "selection"), pal.colour ("accent") ?? "none");
        var sgr = pal.sgr (Tui.Style ("accent"));
        check ("palette: truecolor draws a role in its own colour", sgr == "\033[0;%sm".printf (truecolour (1, "accent")),
               show (sgr));
        var chosen = pal.sgr (Tui.Style ("crust", "accent", true));
        check ("palette: truecolor backgrounds too, bold as 1",
               chosen == "\033[0;1;%s;%sm".printf (truecolour (1, "crust"), truecolour (1, "accent", true)), show (chosen));
        var lines = Tui.Style ("comment");
        lines.strike = true;
        var url = Tui.Style ("overlay");
        url.underline = true;
        check ("palette: strike is 9, underline 4", pal.sgr (lines).has_prefix ("\033[0;9;")
               && pal.sgr (url).has_prefix ("\033[0;4;"), show (pal.sgr (lines)) + " " + show (pal.sgr (url)));
        check ("palette: the terminal's own colours for no role, and for a role the theme hasn't got",
               pal.sgr (Tui.Style ()) == "\033[0m" && pal.sgr (Tui.Style ("no-such-role")) == "\033[0m");

        var ansi = new Tui.Palette (Tui.ColourDepth.ANSI16);
        string[,] mapped = {
            {"accent", "", "\033[0;34m"}, {"teal", "", "\033[0;36m"}, {"green", "", "\033[0;32m"},
            {"yellow", "", "\033[0;33m"}, {"red", "", "\033[0;31m"}, {"magenta", "", "\033[0;35m"},
            {"muted", "", "\033[0;90m"}, {"bright", "", "\033[0;97m"}, {"fg", "", "\033[0m"},
            {"subtle", "", "\033[0;37m"}, {"crust", "accent", "\033[0;30;44m"}, {"bright", "selection", "\033[0;97;44m"},
            {"fg", "base", "\033[0m"}, {"red_hi", "", "\033[0;91m"}
        };
        string[] off = {};
        for (var i = 0; i < mapped.length[0]; i++) {
            var st = Tui.Style (mapped[i, 0], mapped[i, 1] == "" ? null : mapped[i, 1]);
            var got = ansi.sgr (st);
            if (got != mapped[i, 2])
                off += "%s on %s: %s".printf (mapped[i, 0], mapped[i, 1], show (got));
        }
        check ("palette: 16 colours: each role takes its meaning's ANSI colour (muted is bright black)",
               off.length == 0, string.joinv ("; ", off));
        string[] unmapped = {};
        string[] wide = {};
        foreach (var role in ROLES) {
            if (role != "fg" && Tui.Palette.ansi_colour (role, false) < 0)
                unmapped += role;
            var bg = Tui.Palette.ansi_colour (role, true);
            if (bg > 7)
                wide += role;
            if (ansi.sgr (Tui.Style (role, role)).contains ("38;2"))
                unmapped += role + " (truecolor)";
        }
        check ("palette: 16 colours: every role of the theme has one", unmapped.length == 0, string.joinv (", ", unmapped));
        check ("palette: 16 colours: backgrounds use the 8 the Linux console has", wide.length == 0,
               string.joinv (", ", wide));

        // no italic, in any role, any depth, any attribute
        string? italic = null;
        foreach (var depth in new Tui.ColourDepth[] {Tui.ColourDepth.TRUECOLOR, Tui.ColourDepth.ANSI16}) {
            var p = new Tui.Palette (depth);
            foreach (var role in ROLES) {
                for (var bits = 0; bits < 8 && italic == null; bits++) {
                    var st = Tui.Style (role, role, (bits & 1) != 0);
                    st.underline = (bits & 2) != 0;
                    st.strike = (bits & 4) != 0;
                    italic = italic_in (p.sgr (st));
                }
            }
        }
        check ("palette: no role, depth or attribute is ever italic (SGR 3)", italic == null, italic ?? "");

        // the live theme
        var r = new Tui.Renderer (pal);
        var s = new Tui.Screen (12, 2);
        s.put (0, 0, "accent", Tui.Style ("accent"));
        render (r, s);
        pal.watch ();
        var changes = 0;
        pal.changed.connect (() => changes++);
        replace_theme (2);
        wait_until (() => changes > 0, 5);
        check ("palette: a new theme.ini, renamed over the old as rice apply writes it, is read at once",
               changes == 1 && pal.colour ("accent") == hex (2, "accent"),
               "%d changes, accent %s".printf (changes, pal.colour ("accent") ?? "none"));
        var redrawn = render (r, s);
        check ("palette: a theme change draws everything again, in the new colours", redrawn.contains ("\033[2J")
               && redrawn.contains (truecolour (2, "accent")) && !redrawn.contains (truecolour (1, "accent")),
               show (redrawn));
        var in_place = FileStream.open (theme_path (), "w");   // set_contents would rename a new file over it
        in_place.puts (theme_ini (3));
        in_place = null;
        wait_until (() => changes > 1, 5);
        check ("palette: theme.ini written in place is read too", changes == 2 && pal.colour ("accent") == hex (3, "accent"),
               "%d changes".printf (changes));
        write_file (theme_path (), theme_ini (3));
        idle_for (0.4);
        check ("palette: the same colours written again change nothing", changes == 2, "%d changes".printf (changes));
        write_file (theme_path (), "[font]\nui=Sans\n");
        idle_for (0.4);
        check ("palette: half a theme.ini (no colours yet) keeps the colours", changes == 2
               && pal.colour ("accent") == hex (3, "accent"), pal.colour ("accent") ?? "none");
        pal.unwatch ();
        replace_theme (1);
        idle_for (0.3);
        check ("palette: unwatched, theme.ini is left alone", changes == 2, "%d changes".printf (changes));
    }


    // ── The pieces ──

    bool looks (Tui.Screen s, int x, int y, string text, string? fg, string? bg = null, bool bold = false) {
        var st = s.style_at (x, y);
        return s.cell_text (x, y) == text && st.fg == fg && st.bg == bg && st.bold == bold;
    }

    string cell (Tui.Screen s, int x, int y) {
        var st = s.style_at (x, y);
        return "\"%s\" %s on %s%s".printf (s.cell_text (x, y), st.fg ?? "-", st.bg ?? "-", st.bold ? " bold" : "");
    }

    void pieces () {
        Tui.set_linux_console (false);
        var s = new Tui.Screen (40, 12);
        s.fill (0, 0, 40, 12, null, 'x');
        Tui.box (s, 0, 0, 12, 5);
        check ("box: a rounded border in border, the radius in cells", looks (s, 0, 0, "\u256d", "border")
               && looks (s, 11, 0, "\u256e", "border") && looks (s, 0, 4, "\u2570", "border")
               && looks (s, 11, 4, "\u256f", "border") && looks (s, 5, 0, "\u2500", "border")
               && looks (s, 0, 2, "\u2502", "border") && looks (s, 11, 2, "\u2502", "border"),
               s.row_text (0) + "|" + s.row_text (4));
        check ("box: its inside is cleared, outside left alone", s.cell_text (5, 2) == " " && s.cell_text (12, 2) == "x",
               s.row_text (2));
        Tui.box (s, 14, 0, 14, 4, "border_hi", "Notes", "base");
        check ("box: a Menu's edge is border_hi, a title sits in it bright and bold",
               looks (s, 14, 0, "\u256d", "border_hi", "base") && s.row_text (0).contains ("\u256d\u2500 Notes \u2500")
               && looks (s, 17, 0, "N", "bright", "base", true) && s.style_at (20, 2).bg == "base",
               s.row_text (0) + " " + cell (s, 17, 0));
        Tui.hline (s, 0, 2, 12);
        check ("hline: a hairline joins the box's edges", s.cell_text (0, 2) == "\u251c" && s.cell_text (11, 2) == "\u2524"
               && looks (s, 5, 2, "\u2500", "border"), s.row_text (2));
        var w = Tui.caption (s, 1, 6, "open todos");
        check ("caption: teal, bold, UPPERCASE", w == 10 && s.row_text (6).contains ("OPEN TODOS")
               && looks (s, 1, 6, "O", "teal", null, true), cell (s, 1, 6));

        var note = Tui.glyph (0xF021A, "-");
        Tui.row (s, 0, 7, 30, "Ideas", "2 min", note);
        check ("row: no mark when it isn't chosen, the glyph teal, the title in fg",
               looks (s, 0, 7, " ", null) && looks (s, 1, 7, note, "teal") && looks (s, 4, 7, "I", "fg")
               && s.style_at (29, 7).bg == null, cell (s, 0, 7) + " " + cell (s, 4, 7));
        check ("row: its note is muted, at the right with a cell to spare",
               looks (s, 24, 7, "2", "muted") && looks (s, 28, 7, "n", "muted") && s.cell_text (29, 7) == " ",
               s.row_text (7));
        Tui.row (s, 0, 8, 30, "Ideas", "2 min", note, true);
        check ("row: chosen, the ▎ mark in accent on selection (the 2px mark)",
               looks (s, 0, 8, ((unichar) 0x258E).to_string (), "accent", "selection"), cell (s, 0, 8));
        check ("row: chosen, the title bright and bold, the whole row on selection",
               looks (s, 4, 8, "I", "bright", "selection", true) && s.style_at (15, 8).bg == "selection"
               && s.style_at (29, 8).bg == "selection" && looks (s, 1, 8, note, "teal", "selection")
               && looks (s, 24, 8, "2", "muted", "selection"), cell (s, 4, 8) + " " + cell (s, 29, 8));
        Tui.row (s, 0, 9, 20, "A very long note title indeed", "yesterday");
        var long_row = s.row_text (9);
        check ("row: a long title and note are cut with …, the title keeping most of the room",
               long_row.contains ("A very lon\u2026") && long_row.contains ("yes\u2026"), long_row);
        Tui.row (s, 0, 10, 30, "Plain", null, null, false);
        check ("row: without a glyph, the title follows the mark's cell and a space", looks (s, 2, 10, "P", "fg"),
               s.row_text (10));

        var f = new Tui.Screen (30, 3);
        var at = Tui.search_field (f, 0, 0, 30, "");
        check ("search field: empty, the search glyph teal and the placeholder muted",
               looks (f, 1, 0, Tui.glyph (Tui.SEARCH, "/"), "teal") && f.row_text (0).contains ("Search\u2026")
               && looks (f, 4, 0, "S", "muted") && at == 4, f.row_text (0) + " " + at.to_string ());
        at = Tui.search_field (f, 0, 1, 30, "ideas", -1, "3");
        check ("search field: its text bright, the count of matches muted at the right, the cursor after the text",
               looks (f, 4, 1, "i", "bright") && looks (f, 28, 1, "3", "muted") && f.cell_text (29, 1) == " " && at == 9,
               f.row_text (1) + " " + at.to_string ());
        at = Tui.search_field (f, 0, 2, 20, "a very long search for something", -1, "12");
        var field = f.row_text (2);
        check ("search field: a long text scrolls, so its end and the cursor show",
               field.contains ("something") && at < 20 - 4 && at > 4 && !field.contains ("a very"),
               field + " " + at.to_string ());

        var tight = new Tui.Screen (20, 1);
        tight.fill (0, 0, 20, 1, null, 'x');
        at = Tui.search_field (tight, 6, 0, 8, "ab", -1, "12 of 345");
        check ("search field: too narrow for the count, it keeps the text and draws nothing outside its cells",
               tight.row_text (0) == "xxxxxx " + Tui.glyph (Tui.SEARCH, "/") + "  ab  xxxxxx" && at == 12,
               tight.row_text (0) + " " + at.to_string ());

        var sl = new Tui.Screen (40, 6);
        Tui.status_line (sl, 0, 0, 40, "Saved", Tui.Tone.GOOD);
        Tui.status_line (sl, 0, 1, 40, "Couldn't save", Tui.Tone.ERROR);
        Tui.status_line (sl, 0, 2, 40, "Changed on disk", Tui.Tone.WARNING);
        Tui.status_line (sl, 0, 3, 40, "12 notes");
        check ("status line: green, red, yellow or muted, as it went", looks (sl, 1, 0, "S", "green")
               && looks (sl, 1, 1, "C", "red") && looks (sl, 1, 2, "C", "yellow") && looks (sl, 1, 3, "1", "muted"),
               cell (sl, 1, 0) + " " + cell (sl, 1, 1));
        var ux = Tui.status_line (sl, 0, 4, 40, "Deleted Ideas.md", Tui.Tone.MUTED, true);
        var undo_row = sl.row_text (4);
        check ("status line: with Undo after it, a flat Undo and its key, Ctrl + Z",
               ux == 19 && undo_row.has_prefix (" Deleted Ideas.md  Undo Ctrl + Z") && looks (sl, 19, 4, "U", "subtle")
               && looks (sl, 24, 4, "C", "muted"), undo_row + " " + ux.to_string ());
        var none = Tui.status_line (sl, 0, 5, 40, "", Tui.Tone.MUTED, true);
        check ("status line: saying nothing, it's blank", none == -1 && sl.row_text (5).strip () == "");

        var e = new Tui.Screen (40, 12);
        Tui.empty_state (e, 0, 0, 40, 12, "No notes yet");
        check ("empty state: muted and centred", e.row_text (5) == "              No notes yet              "
               && looks (e, 14, 5, "N", "muted"), "\"%s\"".printf (e.row_text (5)));

        Tui.set_linux_console (true);
        var cs = new Tui.Screen (20, 4);
        Tui.box (cs, 0, 0, 10, 3);
        Tui.row (cs, 11, 1, 8, "x", null, null, true);
        check ("the Linux console: square corners, a half block for the mark, plain marks for glyphs",
               cs.cell_text (0, 0) == "\u250c" && cs.cell_text (9, 2) == "\u2518"
               && cs.cell_text (11, 1) == ((unichar) 0x258C).to_string () && Tui.glyph (Tui.SEARCH, "/") == "/",
               cs.row_text (0) + " " + cs.row_text (1));
        Tui.set_linux_console (false);
        check ("glyphs: a Material Design glyph elsewhere", Tui.glyph (Tui.SEARCH, "/") == ((unichar) 0xF0349).to_string ());
    }

    /* The marked state of a row (the files a copy takes): accent_bg across it. */
    void marked_rows () {
        Tui.set_linux_console (false);
        var s = new Tui.Screen (30, 6);
        var g = Tui.glyph (0xF0214, "-");
        var mark = ((unichar) 0x258E).to_string ();
        Tui.row (s, 0, 0, 30, "photo.jpg", "2 MB", g, false, true);
        check ("row: marked, the whole row on accent_bg, with no mark and the title in fg (not bold)",
               looks (s, 0, 0, " ", null, "accent_bg") && looks (s, 1, 0, g, "teal", "accent_bg")
               && looks (s, 4, 0, "p", "fg", "accent_bg") && s.style_at (15, 0).bg == "accent_bg"
               && s.style_at (29, 0).bg == "accent_bg" && looks (s, 25, 0, "2", "muted", "accent_bg"),
               cell (s, 0, 0) + " " + cell (s, 4, 0) + " " + cell (s, 15, 0) + " " + cell (s, 25, 0));
        Tui.row (s, 0, 1, 30, "photo.jpg", "2 MB", g, true, true);
        check ("row: chosen and marked, on accent_bg, the ▎ mark in accent and the title bright and bold",
               looks (s, 0, 1, mark, "accent", "accent_bg") && looks (s, 4, 1, "p", "bright", "accent_bg", true)
               && s.style_at (15, 1).bg == "accent_bg" && s.style_at (29, 1).bg == "accent_bg"
               && looks (s, 1, 1, g, "teal", "accent_bg") && looks (s, 25, 1, "2", "muted", "accent_bg"),
               cell (s, 0, 1) + " " + cell (s, 4, 1) + " " + cell (s, 29, 1));
        Tui.row (s, 0, 2, 30, "photo.jpg", "2 MB", g, true, false);
        check ("row: chosen and not marked, still on selection", looks (s, 0, 2, mark, "accent", "selection")
               && s.style_at (29, 2).bg == "selection", cell (s, 0, 2) + " " + cell (s, 29, 2));
        Tui.row (s, 0, 3, 30, "notes", null, null, false, true, "base");
        Tui.row (s, 0, 4, 30, "notes", null, null, false, false, "base");
        check ("row: marked on a surface of its own, accent_bg still; unmarked, the surface",
               s.style_at (10, 3).bg == "accent_bg" && s.style_at (10, 4).bg == "base",
               cell (s, 10, 3) + " " + cell (s, 10, 4));
        check ("row: row_background says what a row is drawn on",
               Tui.row_background (false, false) == null && Tui.row_background (true, false) == "selection"
               && Tui.row_background (false, true) == "accent_bg" && Tui.row_background (true, true) == "accent_bg"
               && Tui.row_background (false, false, "base") == "base");
    }

    /* A screen row's cells as runs of one look: "teal:━━ border:╺━" (a bg after a /). */
    string runs (Tui.Screen s, int y, int x, int w) {
        var b = new StringBuilder ();
        var role = "";
        for (var i = x; i < x + w; i++) {
            var st = s.style_at (i, y);
            var r = (st.fg ?? "-") + (st.bg != null ? "/" + st.bg : "") + (st.bold ? "+bold" : "");
            if (r != role) {
                if (b.len > 0)
                    b.append_c (' ');
                b.append (r + ":");
                role = r;
            }
            b.append (s.cell_text (i, y));
        }
        return b.str;
    }

    /* The Meter in cells: a heavy line, filled to half a cell. */
    void meters () {
        Tui.set_linux_console (false);
        var m = new Tui.Screen (12, 16);
        m.fill (0, 0, 12, 16, null, 'x');
        Tui.meter (m, 0, 0, 10, 0.5);
        var half = runs (m, 0, 0, 10);
        check ("meter: filled in teal, the rest of the track in border, a half cell between them",
               half == "teal:━━━━━ border:╺━━━━", half);
        check ("meter: it takes its w cells and no more", m.cell_text (10, 0) == "x" && m.cell_text (11, 0) == "x",
               m.row_text (0));
        Tui.meter (m, 0, 1, 10, 0.25);
        Tui.meter (m, 0, 2, 10, 0.05);
        var quarter = runs (m, 1, 0, 10), little = runs (m, 2, 0, 10);
        check ("meter: a fraction shows to half a cell (╸)", quarter == "teal:━━╸ border:━━━━━━━"
               && little == "teal:╸ border:━━━━━━━━━", quarter + " | " + little);
        Tui.meter (m, 0, 3, 10, 0.0);
        Tui.meter (m, 0, 4, 10, 1.0);
        Tui.meter (m, 0, 5, 10, 0.999);
        var empty = runs (m, 3, 0, 10), full = runs (m, 4, 0, 10), almost = runs (m, 5, 0, 10);
        check ("meter: empty is the track alone, done is all fill, and nearly done isn't full",
               empty == "border:━━━━━━━━━━" && full == "teal:━━━━━━━━━━" && almost == "teal:━━━━━━━━━╸",
               empty + " | " + full + " | " + almost);
        Tui.meter (m, 0, 6, 10, 1.7);
        Tui.meter (m, 0, 7, 10, -0.3);
        Tui.meter (m, 0, 8, 10, double.NAN);
        check ("meter: past the ends it stops at them; not a number, it's empty",
               runs (m, 6, 0, 10) == "teal:━━━━━━━━━━" && runs (m, 7, 0, 10) == "border:━━━━━━━━━━"
               && runs (m, 8, 0, 10) == "border:━━━━━━━━━━" && m.cell_text (10, 6) == "x" && m.cell_text (10, 7) == "x",
               runs (m, 6, 0, 12) + " | " + runs (m, 7, 0, 12) + " | " + runs (m, 8, 0, 10));
        Tui.meter (m, 0, 9, 4, 0.5, Tui.Tone.GOOD);
        Tui.meter (m, 4, 9, 4, 0.5, Tui.Tone.WARNING);
        Tui.meter (m, 8, 9, 4, 0.5, Tui.Tone.ERROR);
        var tones = runs (m, 9, 0, 12);
        check ("meter: or a status colour, green, yellow or red, on the same track",
               tones == "green:━━ border:╺━ yellow:━━ border:╺━ red:━━ border:╺━", tones);
        Tui.meter (m, 0, 10, 4, 0.5, Tui.Tone.MUTED, "base");
        check ("meter: on a surface, its cells take the surface's background",
               runs (m, 10, 0, 4) == "teal/base:━━ border/base:╺━", runs (m, 10, 0, 4));
        Tui.set_linux_console (true);
        Tui.meter (m, 0, 11, 10, 0.55);
        var plain = runs (m, 11, 0, 10);
        Tui.set_linux_console (false);
        check ("meter: on the Linux console, = for the fill and - for the track, in whole cells",
               plain == "teal:===== border:-----", plain);

        // the Slider: the Meter's line, in accent, or black_hi while what it sets is paused
        Tui.slider (m, 0, 12, 10, 0.5);
        Tui.slider (m, 0, 13, 10, 0.25, true);
        var set = runs (m, 12, 0, 10), dim = runs (m, 13, 0, 10);
        check ("slider: the Meter's line, filled in accent; paused, in black_hi",
               set == "accent:━━━━━ border:╺━━━━" && dim == "black_hi:━━╸ border:━━━━━━━", set + " | " + dim);
        check ("slider: a click says the level it sets, from its first cell (0) to its last (1)",
               Tui.fraction_at (4, 11, 4) == 0.0 && Tui.fraction_at (4, 11, 14) == 1.0 && Tui.fraction_at (4, 11, 9) == 0.5
               && Tui.fraction_at (4, 11, 2) == 0.0 && Tui.fraction_at (4, 11, 30) == 1.0 && Tui.fraction_at (4, 1, 4) == 0.0,
               "%g %g %g".printf (Tui.fraction_at (4, 11, 4), Tui.fraction_at (4, 11, 14), Tui.fraction_at (4, 11, 9)));
    }

    /* Linked pills: a few views side by side, the chosen one in the chosen state. */
    void linked_pills () {
        Tui.set_linux_console (false);
        var m = new Tui.Screen (30, 3);
        m.fill (0, 0, 30, 3, null, 'x');
        int[] at;
        var used = Tui.linked_pills (m, 1, 0, {"All", "Artists", "Albums"}, 1, out at);
        var drawn = runs (m, 0, 1, used);
        check ("linked pills: joined edge to edge, round only at the outer ends; the chosen one accent with crust bold",
               drawn == "header:\ue0b6 fg/header: All  crust/accent+bold: Artists  fg/header: Albums  header:\ue0b4"
               && used == 24 && m.cell_text (0, 0) == "x" && m.cell_text (25, 0) == "x", drawn);
        check ("linked pills: a round end takes the colour of the pill it ends",
               runs (m, 0, 1, 1) == "header:\ue0b6", runs (m, 0, 1, 1));
        Tui.linked_pills (m, 1, 1, {"All", "Artists"}, 0, out at);
        check ("linked pills: the first chosen, its round end is accent too", runs (m, 1, 1, 1) == "accent:\ue0b6",
               runs (m, 1, 1, 1));
        check ("linked pills: a click says which pill: none before, none after",
               Tui.pill_at (at, 1) == -1 && Tui.pill_at (at, 2) == 0 && Tui.pill_at (at, 6) == 0 && Tui.pill_at (at, 7) == 1
               && Tui.pill_at (at, 15) == 1 && Tui.pill_at (at, 16) == -1,
               ints (at));
        Tui.set_linux_console (true);
        var plain = Tui.linked_pills (m, 0, 2, {"All", "Artists"}, 1, out at);
        Tui.set_linux_console (false);
        check ("linked pills: on the Linux console, square ends", plain == 14 && runs (m, 2, 0, 14) == "fg/header: All  crust/accent+bold: Artists ",
               runs (m, 2, 0, 14));
        Tui.set_linux_console (true);
        var plain_w = Tui.linked_pills_width ({"All", "Artists"});
        Tui.set_linux_console (false);
        check ("linked pills: their width known before they're drawn, round ends or not",
               Tui.linked_pills_width ({"All", "Artists", "Albums"}) == used && plain_w == plain
               && Tui.linked_pills_width ({}) == 0, "%d %d".printf (Tui.linked_pills_width ({"All", "Artists", "Albums"}), plain_w));
    }

    /* The Confirm pill: a second press of the same key within 3 s. */
    void confirm_pill () {
        int64 now = 0;
        var del = new Tui.Key (Tui.KeyKind.DELETE);
        var c = new Tui.Confirm ();
        c.clock = () => now;
        c.hold_ms = 750;
        check ("confirm: not armed, a key doesn't confirm", !c.armed && !c.confirms (del) && c.text == "");
        var said = c.arm ("Delete 3 files forever", del.name ());
        check ("confirm: armed, the status line asks for the key again",
               said == "Delete 3 files forever? Press Delete again" && c.armed && c.text == said, said);
        now = 2900000;
        var yes = c.confirms (del);
        check ("confirm: the same key within 3 s says yes, once", yes && !c.armed && c.text == "" && !c.confirms (del),
               "yes %s, armed %s".printf (yes.to_string (), c.armed.to_string ()));

        now = 0;
        c.arm ("Delete 3 files forever", del.name ());
        now = 3100000;
        check ("confirm: after 3 s the same key doesn't, and it's disarmed", !c.armed && !c.confirms (del) && c.text == "");

        now = 0;
        c.arm ("Delete 3 files forever", del.name ());
        now = 1000000;
        var other = c.confirms (new Tui.Key.typed ('a'));
        var after = c.confirms (del);
        check ("confirm: any other key disarms it, and the key no longer confirms", !other && !after && !c.armed,
               "%s %s".printf (other.to_string (), after.to_string ()));
        now = 0;
        c.arm ("Delete 3 files forever", del.name ());
        now = 1000000;
        check ("confirm: the same key with Shift isn't the same key",
               !c.confirms (new Tui.Key (Tui.KeyKind.DELETE, Tui.Mods.SHIFT)) && !c.armed);

        // a held key: the press, the first repeat after the delay, then one each 40 ms
        now = 0;
        c.arm ("Delete 3 files forever", del.name ());
        var any = false;
        for (now = 600000; now <= 2000000; now += 40000)
            any = c.confirms (del) || any;
        var still = c.armed;
        now = 2400000;
        var then = c.confirms (del);
        check ("confirm: a held key's repeats never say yes, and leave it armed; pressed again, it does",
               !any && still && then, "a repeat said yes %s, armed %s, then %s".printf (any.to_string (), still.to_string (),
                                                                                    then.to_string ()));
        now = 0;
        c.arm ("Delete 3 files forever", del.name ());
        now = 300000;
        var early = c.confirms (del);
        var early_armed = c.armed;
        now = 900000;
        var later = c.confirms (del);
        check ("confirm: a press sooner than a repeat could come doesn't count; the next one does",
               !early && early_armed && later, "%s %s %s".printf (early.to_string (), early_armed.to_string (), later.to_string ()));

        // drawn: a pill in the danger look, where the status line's text starts
        var s = new Tui.Screen (60, 4);
        s.fill (0, 0, 60, 4, null, 'x');
        now = 0;
        c.arm ("Delete 3 files forever", del.name ());
        var pw = c.draw (s, 0, 2, 60);
        var look = runs (s, 2, 0, pw);
        check ("confirm: drawn as a pill, crust bold text on red_dark (Settings' danger pill)",
               pw == said.length + 2 && look == "crust/red_dark+bold: " + said + " " && s.cell_text (1, 2) == "D",
               look + " " + pw.to_string ());
        check ("confirm: the rest of the status line is blank", s.cell_text (pw, 2) == " " && s.style_at (pw, 2).bg == null
               && s.cell_text (59, 2) == " " && s.row_text (1) == string.nfill (60, 'x'), s.row_text (2));
        now = 500000;
        var click = c.confirms (new Tui.Key.mouse (Tui.MouseAction.PRESS, 1, 5, 2));
        c.arm ("Delete 3 files forever", del.name ());
        c.draw (s, 0, 2, 60);
        var miss = c.confirms (new Tui.Key.mouse (Tui.MouseAction.PRESS, 1, pw + 3, 2));
        check ("confirm: a click on the pill says yes, a click elsewhere disarms it", click && !miss && !c.armed,
               "%s %s".printf (click.to_string (), miss.to_string ()));
        var narrow = new Tui.Screen (20, 1);
        c.arm ("Delete 3 files forever", del.name ());
        var nw = c.draw (narrow, 0, 0, 20);
        check ("confirm: in a narrow line its words end in …", nw == 20 && narrow.row_text (0).has_suffix ("\u2026 "),
               narrow.row_text (0));
        c.disarm ();
        var blank = c.draw (s, 0, 3, 60);
        check ("confirm: disarmed, it draws a blank line", blank == 0 && s.row_text (3).strip () == "", s.row_text (3));

        // the 3 s, on the main loop
        var timed = new Tui.Confirm ();
        timed.wait_ms = 60;
        var fired = 0;
        timed.expired.connect (() => fired++);
        timed.arm ("Delete 3 files forever", "Delete");
        wait_until (() => fired > 0, 2.0);
        check ("confirm: when its time runs out by itself it says so (expired), disarmed",
               fired == 1 && !timed.armed && timed.text == "", "expired %d times".printf (fired));
        int64 t2 = 0;
        timed.clock = () => t2;
        timed.hold_ms = 0;
        timed.wait_ms = 400;
        timed.arm ("Delete 3 files forever", "Delete");
        t2 = 300000;
        var said_yes = timed.confirms (del);
        fired = 0;
        idle_for (0.6);
        check ("confirm: once it said yes, no expired follows", said_yes && fired == 0, "expired %d times".printf (fired));

        // how long a held key waits to repeat: rice.toml's [input] repeat_delay, else 600 ms
        var rice = Path.build_filename (root, "rice.toml");
        var default_hold = new Tui.Confirm ().hold_ms;
        write_file (rice, "[input]\nrepeat_delay = 900\nrepeat_rate = 25\n");
        var own_hold = new Tui.Confirm ().hold_ms;
        FileUtils.unlink (rice);
        check ("confirm: it waits out the key repeat rice.toml sets (600 ms when it can't say), and a margin",
               Tui.repeat_delay () == 600 && default_hold == 750 && own_hold == 1050,
               "%d %d".printf (default_hold, own_hold));
    }

    /* When, in words: a time as a row's note says it. */
    void when_words () {
        string? saved = Intl.setlocale (LocaleCategory.TIME, null);
        Intl.setlocale (LocaleCategory.TIME, "C");   // month names as written here
        var tz = new TimeZone.offset (2 * 3600);
        var now = new DateTime (tz, 2026, 12, 19, 15, 30, 0);
        var today = Tui.when (new DateTime (tz, 2026, 12, 19, 9, 5, 0), now, "%H:%M");
        var today12 = Tui.when (new DateTime (tz, 2026, 12, 19, 0, 10, 0), now, "%I:%M %p");
        check ("when: today, the clock's time, as the bar's clock shows it", today == "09:05" && today12 == "12:10 AM",
               today + " " + today12);
        var late = Tui.when (new DateTime (tz, 2026, 12, 18, 23, 59, 0), now, "%H:%M");
        var early = Tui.when (new DateTime (tz, 2026, 12, 18, 0, 1, 0), now, "%H:%M");
        var new_year = Tui.when (new DateTime (tz, 2025, 12, 31, 22, 0, 0), new DateTime (tz, 2026, 1, 1, 10, 0, 0), "%H:%M");
        check ("when: yesterday, Yesterday (over a new year too)", late == "Yesterday" && early == "Yesterday"
               && new_year == "Yesterday", late + " " + early + " " + new_year);
        var month = Tui.when (new DateTime (tz, 2026, 12, 3, 12, 0, 0), now, "%H:%M");
        var two_days = Tui.when (new DateTime (tz, 2026, 12, 17, 23, 0, 0), now, "%H:%M");
        var january = Tui.when (new DateTime (tz, 2026, 1, 1, 0, 0, 0), now, "%H:%M");
        check ("when: earlier this year, the day and the month", month == "3 Dec" && two_days == "17 Dec"
               && january == "1 Jan", month + " " + two_days + " " + january);
        var last_year = Tui.when (new DateTime (tz, 2025, 12, 3, 12, 0, 0), now, "%H:%M");
        var day_before_new_year = Tui.when (new DateTime (tz, 2025, 12, 30, 12, 0, 0), new DateTime (tz, 2026, 1, 1, 10, 0, 0),
                                            "%H:%M");
        check ("when: before this year, the day, the month and the year", last_year == "3 Dec 2025"
               && day_before_new_year == "30 Dec 2025", last_year + " " + day_before_new_year);
        var last = Tui.when (new DateTime.utc (9999, 12, 31, 12, 0, 0), now, "%H:%M");
        check ("when: the last day there is has no day after it", last == "31 Dec 9999", last);
        var utc = Tui.when (new DateTime.utc (2026, 12, 18, 23, 30, 0), now, "%H:%M");
        check ("when: a time in another zone (GIO's file times are UTC) is read in now's", utc == "01:30", utc);
        Intl.setlocale (LocaleCategory.TIME, saved ?? "");
    }


    // ── Keys on screen: the Key bar and the cheatsheet ──

    /* The text of row y from x, w cells. */
    string part (Tui.Screen s, int y, int x, int w) {
        var b = new StringBuilder ();
        for (var i = x; i < x + w && i < s.width; i++)
            b.append (s.cell_text (i, y));
        return b.str;
    }

    /* The body of the kit's function named, as tools/tui.vala says it ("" when it isn't there). */
    string kit_function (string tree, string head) {
        var text = read_file (Path.build_filename (tree, "tools", "tui.vala"));
        var at = text.index_of (head);
        if (at < 0)
            return "";
        var end = text.index_of ("\n    }\n", at);
        return end < 0 ? "" : text.substring (at, end - at);
    }

    void key_bar (string tree) {
        Tui.set_linux_console (false);
        var s = new Tui.Screen (60, 4);
        var hw = Tui.hint (s, 2, 0, "Copy", "Ctrl + C");
        var look = runs (s, 0, 2, 13);
        check ("hint: its label subtle, a space, its key muted: the Undo piece's look (\"Undo Ctrl + Z\")",
               hw == 13 && hw == Tui.hint_width ("Copy", "Ctrl + C") && look == "subtle:Copy -:  muted:Ctrl + C", look);

        // the Undo piece is a hint: drawn by the same function
        var sl = new Tui.Screen (40, 2);
        var ux = Tui.status_line (sl, 0, 0, 40, "Deleted Ideas.md", Tui.Tone.MUTED, true);
        var alone = new Tui.Screen (40, 2);
        Tui.hint (alone, ux, 0, Tui.UNDO, Tui.UNDO_KEY);
        var tight = Tui.status_line (sl, 0, 1, 16, "Deleted Ideas.md", Tui.Tone.MUTED, true);
        Tui.hint (alone, tight, 1, Tui.UNDO, "");
        check ("status line: its Undo looks as a hint does, and without its key where it's tight",
               ux > 0 && runs (sl, 0, ux, 13) == runs (alone, 0, ux, 13) && tight > 0
               && runs (sl, 1, tight, 4) == runs (alone, 1, tight, 4) && part (sl, 1, 0, 16) == " Deleted\u2026  Undo ",
               runs (sl, 0, ux, 13) + " | " + runs (sl, 1, 0, 16));
        var body = kit_function (tree, "public int status_line (");
        check ("status line: its Undo is drawn by hint (), one piece once (DESIGN.md › The kit)",
               "hint (s, ux, y, UNDO, key, bg)" in body && !("\"subtle\"" in body) && !("UNDO_KEY, Style" in body),
               body == "" ? "tools/tui.vala has no status_line in " + tree : "it draws the Undo piece itself");

        // the bar: hints 3 cells apart from x + 1, All keys F1 at the right end
        Tui.Hint[] three = {Tui.Hint ("Open", "Enter"), Tui.Hint ("Copy", "Ctrl + C"), Tui.Hint ("Rename", "F2")};
        var f1 = Tui.Hint ("All keys", "F1");
        var b = new Tui.Screen (60, 8);
        var at = Tui.key_bar (b, 0, 0, 60, three, f1);
        var row = b.row_text (0);
        check ("key bar: each hint is its label and its key, 3 cells apart, from where the status line's text starts",
               row == " Open Enter   Copy Ctrl + C   Rename F2         All keys F1 " && at.length == 4 && at[0] == 1
               && at[1] == 14 && at[2] == 30, "\"%s\" %s".printf (row, ints (at)));
        check ("key bar: All keys F1 at the right end, a cell in from the edge",
               at[3] == 48 && looks (b, 48, 0, "A", "subtle") && looks (b, 57, 0, "F", "muted") && b.cell_text (59, 0) == " ",
               ints (at) + " " + cell (b, 57, 0));
        check ("key bar: the labels subtle, the keys muted, the gaps plain",
               runs (b, 0, 1, 26) == "subtle:Open -:  muted:Enter -:    subtle:Copy -:  muted:Ctrl + C", runs (b, 0, 0, 30));

        // too many: one that doesn't fit is left out, and every one after it
        var w40 = Tui.key_bar (b, 0, 1, 40, {Tui.Hint ("Open", "Enter"), Tui.Hint ("Up a folder", "Alt + Up"),
                                             Tui.Hint ("Rename", "F2")}, f1);
        check ("key bar: a hint that doesn't fit is left out with every one after it (a shorter one too): the first ones show",
               part (b, 1, 0, 40) == " Open Enter" + string.nfill (17, ' ') + "All keys F1 " && w40[0] == 1 && w40[1] == -1 && w40[2] == -1
               && w40[3] == 28, "\"%s\" %s".printf (part (b, 1, 0, 40), ints (w40)));
        var w22 = Tui.key_bar (b, 0, 2, 22, three, f1);
        check ("key bar: F1 left out when it doesn't fit beside the first; the first ones from the left",
               part (b, 2, 0, 22) == " Open Enter           " && w22[0] == 1 && w22[3] == -1,
               "\"%s\" %s".printf (part (b, 2, 0, 22), ints (w22)));
        var w9 = Tui.key_bar (b, 0, 3, 9, three, f1);
        check ("key bar: narrower than the first hint, what fits of it, " + "cut with \u2026",
               part (b, 3, 0, 9) == " Open E\u2026 " && w9[0] == 1 && w9[1] == -1, "\"%s\"".printf (part (b, 3, 0, 9)));
        var w_none = Tui.key_bar (b, 0, 4, 60, {}, f1);
        check ("key bar: with nothing else to show, All keys F1 alone at the right",
               part (b, 4, 0, 60).strip () == "All keys F1" && w_none[0] == 48, part (b, 4, 0, 60));
        var w_close = Tui.key_bar (b, 0, 5, 60, {Tui.Hint ("Close", "Esc")});
        check ("key bar: without a last hint, all from the left", part (b, 5, 0, 12) == " Close Esc  " && w_close[0] == 1,
               part (b, 5, 0, 12));
        Tui.key_bar (b, 0, 6, 60, three, f1, "base");
        check ("key bar: on a surface, every cell on its background",
               b.style_at (0, 6).bg == "base" && b.style_at (11, 6).bg == "base" && b.style_at (59, 6).bg == "base"
               && looks (b, 1, 6, "O", "subtle", "base"), cell (b, 11, 6));
        Tui.set_linux_console (true);
        var plain = new Tui.Screen (60, 1);
        Tui.key_bar (plain, 0, 0, 60, three, f1);
        Tui.set_linux_console (false);
        var ascii = true;
        foreach (var c in plain.row_text (0).to_utf8 ())
            ascii = ascii && (uint8) c < 0x80;
        check ("key bar: the Linux console draws the same plain text, no glyphs; the gaps keep hints apart",
               plain.row_text (0) == row && ascii, plain.row_text (0));

        // the table: rows that show now, in the list's order; a click finds its row
        var marked = 0;
        var keys = new Tui.Keys ();
        var open = keys.add ("Moving around", "Open", "Enter", new Tui.Key (Tui.KeyKind.ENTER))
                       .when (() => marked == 0);
        var copy = keys.add ("Files", "Copy", "Ctrl + C", new Tui.Key.typed ('c', Tui.Mods.CTRL));
        var to = keys.add ("Files", "Copy to %s", "F5", new Tui.Key (Tui.KeyKind.F5)).sheet ("Copy to the other pane")
                     .name (() => "Photos");
        var unmark = keys.add ("Marking", "Unmark", "Esc", new Tui.Key (Tui.KeyKind.ESC)).when (() => marked > 0);
        var select = keys.add ("Typing", "Select", "Shift + an arrow");
        var all = keys.add ("View", "All keys", "F1", new Tui.Key (Tui.KeyKind.F1));
        Tui.KeyRow[] order = {open, unmark, copy, to, select};
        var wide_bar = new Tui.Screen (90, 1);
        keys.draw_bar (wide_bar, 0, 0, 90, order);
        check ("key table: the bar's hints are the rows that show now, in the order given; %s filled with the name",
               wide_bar.row_text (0).chomp () == " Open Enter   Copy Ctrl + C   Copy to Photos F5   Select Shift + an arrow",
               wide_bar.row_text (0));
        marked = 2;
        keys.draw_bar (wide_bar, 0, 0, 90, order);
        check ("key table: …and with things marked, Unmark in place of Open",
               wide_bar.row_text (0).chomp () == " Unmark Esc   Copy Ctrl + C   Copy to Photos F5   Select Shift + an arrow",
               wide_bar.row_text (0));
        var kb = new Tui.Screen (80, 2);
        keys.draw_bar (kb, 0, 1, 80, order, all);
        var r0 = keys.hint_at (1, 1), r1 = keys.hint_at (10, 1), gap = keys.hint_at (12, 1), r2 = keys.hint_at (15, 1);
        var rf = keys.hint_at (78, 1), other_row = keys.hint_at (1, 0);
        check ("key table: a click finds the hint it's on (its label or its key), none in a gap or on another row",
               kb.row_text (1).has_prefix (" Unmark Esc   Copy Ctrl + C   Copy to Photos F5") && r0 == unmark && r1 == unmark
               && gap == null && r2 == copy && rf == all && other_row == null && r2.press.matches_char ('c', Tui.Mods.CTRL),
               kb.row_text (1));

        // the cheatsheet comes from the same table
        var sheet = keys.sheet ();
        var cs = new Tui.Screen (100, 20);
        sheet.draw (cs, 0, 0, 100, 20);
        check ("cheatsheet: from the same table: a card for each group in the table's order, the sheet's words",
               part (cs, 3, 8, 40).strip () == "MOVING AROUND" && part (cs, 3, 51, 40).strip () == "FILES"
               && part (cs, 6, 51, 40).has_prefix ("Copy to the other pane ") && part (cs, 6, 51, 40).has_suffix (" F5")
               && !cs.row_text (5).contains ("Unmark") && part (cs, 7, 8, 40).strip () == "MARKING",
               all_rows (cs));
    }

    string ints (int[] a) {
        string[] s = {};
        foreach (var i in a)
            s += i.to_string ();
        return "{" + string.joinv (", ", s) + "}";
    }

    string all_rows (Tui.Screen s) {
        var b = new StringBuilder ();
        for (var y = 0; y < s.height; y++)
            b.append (s.row_text (y).chomp () + "|");
        return b.str;
    }

    void cheatsheet () {
        Tui.set_linux_console (false);
        var c = new Tui.Cheatsheet ();
        c.add ("Moving around", "Open", "Enter");
        c.add ("Moving around", "Up a folder", "Alt + Up or Backspace");
        c.add ("Files", "A very long description of what this key does", "Ctrl + Shift + V");
        c.add ("View", "All keys", "F1");
        var s = new Tui.Screen (100, 24);
        s.fill (0, 0, 100, 24, null, 'x');
        c.draw (s, 0, 0, 100, 24);
        var g = ((unichar) 0xF030C).to_string ();
        check ("cheatsheet: a title row, the keyboard glyph teal and the title bright and bold, centred, as Neovim's",
               s.row_text (0).strip () == "" && looks (s, 46, 1, g, "teal") && looks (s, 49, 1, "K", "bright", null, true)
               && part (s, 1, 49, 4) == "Keys" && s.row_text (1).strip () == g + "  Keys", s.row_text (1));
        check ("cheatsheet: no hint line under the title (the Key bar has it), a blank row before the cards",
               s.row_text (2).strip () == "" && s.style_at (10, 2).fg == null, s.row_text (2));
        check ("cheatsheet: a card's caption teal, bold, UPPERCASE, then a blank row",
               part (s, 3, 8, 13) == "MOVING AROUND" && looks (s, 8, 3, "M", "teal", null, true) && part (s, 4, 8, 40).strip () == "",
               cell (s, 8, 3));
        var r = part (s, 5, 8, 40);
        check ("cheatsheet: a row is what it does in fg, dots in border, the key bright and bold, 40 cells (CARD_W)",
               r.has_prefix ("Open \u00b7\u00b7") && r.has_suffix ("\u00b7 Enter") && looks (s, 8, 5, "O", "fg")
               && looks (s, 13, 5, "\u00b7", "border") && looks (s, 43, 5, "E", "bright", null, true)
               && looks (s, 47, 5, "r", "bright", null, true) && s.cell_text (48, 5) == " ", "\"%s\" %s".printf (r, cell (s, 43, 5)));
        check ("cheatsheet: a key that has another way says both", part (s, 6, 8, 40).has_suffix (" Alt + Up or Backspace"),
               part (s, 6, 8, 40));
        var long_row = part (s, 5, 51, 40);
        check ("cheatsheet: words too long for the card are cut with " + "\u2026, the key whole",
               long_row.has_prefix ("A very long descript\u2026 \u00b7 ") && long_row.has_suffix (" Ctrl + Shift + V")
               && Tui.text_width (long_row) == 40, long_row);
        check ("cheatsheet: two columns at 100 cells, centred (8 cells each side), each card to the shortest column",
               part (s, 3, 51, 5) == "FILES" && part (s, 7, 51, 4) == "VIEW" && s.cell_text (7, 5) == " "
               && s.cell_text (91, 5) == " ", all_rows (s));
        check ("cheatsheet: columns as the width takes them (Neovim's sum), a card narrowing in a narrow window",
               Tui.Cheatsheet.columns (80) == 1 && Tui.Cheatsheet.columns (86) == 1 && Tui.Cheatsheet.columns (87) == 2
               && Tui.Cheatsheet.columns (133) == 3 && Tui.Cheatsheet.columns (30) == 1 && Tui.Cheatsheet.card_width (30) == 26
               && Tui.Cheatsheet.card_width (200) == 40,
               "%d %d %d %d".printf (Tui.Cheatsheet.columns (86), Tui.Cheatsheet.columns (87), Tui.Cheatsheet.columns (133),
                                     Tui.Cheatsheet.card_width (30)));
        var n = new Tui.Screen (30, 24);
        c.draw (n, 0, 0, 30, 24);
        check ("cheatsheet: in 30 cells, one column of cards 26 wide, 2 cells in, rows cut to fit",
               part (n, 3, 2, 13) == "MOVING AROUND" && part (n, 5, 2, 26).has_suffix ("\u00b7 Enter") && n.cell_text (28, 5) == " "
               && part (n, 6, 2, 26).has_suffix (" Alt + Up or Backspace") && part (n, 8, 2, 5) == "FILES",
               all_rows (n));

        // too tall: it scrolls
        var tall = new Tui.Cheatsheet ();
        for (var i = 0; i < 40; i++)
            tall.add ("Many", "Row %02d".printf (i), "F%d".printf (i % 12 + 1));
        var t = new Tui.Screen (60, 10);
        tall.draw (t, 0, 0, 60, 10);
        var total = tall.rows (60);
        var at_first = t.row_text (5).contains ("Row 00");
        var down = tall.scroll (new Tui.Key (Tui.KeyKind.DOWN));
        tall.draw (t, 0, 0, 60, 10);
        var one_down = tall.top == 1 && t.row_text (4).contains ("Row 00") && t.row_text (1).strip () == "";
        tall.scroll (new Tui.Key (Tui.KeyKind.PAGE_DOWN));
        tall.draw (t, 0, 0, 60, 10);
        var paged = tall.top == 10 && t.row_text (0).contains ("Row 05");
        var end_taken = tall.scroll (new Tui.Key (Tui.KeyKind.END));
        tall.draw (t, 0, 0, 60, 10);
        var ended = end_taken && tall.top == total - 10 && t.row_text (8).contains ("Row 39") && t.row_text (9).strip () == "";
        tall.scroll (new Tui.Key (Tui.KeyKind.DOWN));
        var stays = tall.top == total - 10;
        tall.scroll (new Tui.Key.mouse (Tui.MouseAction.WHEEL_UP, 0, 5, 5));
        var wheel = tall.top == total - 13;
        tall.scroll (new Tui.Key (Tui.KeyKind.PAGE_UP));
        var page_up = tall.top == total - 22;
        tall.scroll (new Tui.Key (Tui.KeyKind.HOME));
        var home = tall.top == 0;
        tall.scroll (new Tui.Key (Tui.KeyKind.UP));
        var not_key = !tall.scroll (new Tui.Key.typed ('x')) && !tall.scroll (new Tui.Key (Tui.KeyKind.ENTER));
        check ("cheatsheet: too tall, it scrolls: Down, Page Down, End (no further), the wheel, Page Up, Home",
               total == 46 && at_first && down && one_down && paged && ended && stays && wheel && page_up && home
               && tall.top == 0 && not_key,
               "%d rows; %s %s %s %s %s %s %s %s top %d".printf (total, at_first.to_string (), one_down.to_string (),
                                                                paged.to_string (), ended.to_string (), stays.to_string (),
                                                                wheel.to_string (), page_up.to_string (), home.to_string (),
                                                                tall.top));
        var small = new Tui.Screen (60, 10);
        tall.scroll (new Tui.Key (Tui.KeyKind.END));
        tall.draw (small, 0, 0, 60, 30);
        check ("cheatsheet: drawn taller, it keeps its scroll in range", tall.top == 16, tall.top.to_string ());

        Tui.set_linux_console (true);
        var con = new Tui.Screen (100, 10);
        c.draw (con, 0, 0, 100, 10);
        Tui.set_linux_console (false);
        check ("cheatsheet: the Linux console: the title without a glyph, centred", con.row_text (1).strip () == "Keys"
               && looks (con, 48, 1, "K", "bright", null, true), con.row_text (1));
    }


    // ── The terminal, in pseudo-terminals ──

    /* A pseudo-terminal of 80 x 24, or false, and a check that says so. */
    bool open_pty (out int master, out int slave, out string path) {
        slave = -1;
        path = "";
        master = Posix.posix_openpt (Posix.O_RDWR | Posix.O_NOCTTY);
        if (master < 0 || Posix.grantpt (master) != 0 || Posix.unlockpt (master) != 0) {
            check ("terminal: a pseudo-terminal opens for the checks", false, Posix.strerror (Posix.errno));
            return false;
        }
        path = Posix.ptsname (master);
        slave = Posix.open (path, Posix.O_RDWR | Posix.O_NOCTTY);
        Posix.fcntl (master, Posix.F_SETFL, Posix.fcntl (master, Posix.F_GETFL) | Posix.O_NONBLOCK);
        set_size (master, 80, 24);
        if (slave < 0)
            check ("terminal: a pseudo-terminal opens for the checks", false, path);
        return slave >= 0;
    }

    void set_size (int fd, int columns, int rows) {
        var ws = new ushort[4];
        ws[0] = (ushort) rows;
        ws[1] = (ushort) columns;
        Posix.ioctl (fd, TIOCSWINSZ, ws);
    }

    /* What came out of the terminal: read the master side until it's quiet, running the
     * main loop meanwhile. */
    string drain (int master, int quiet_ms = 80, int most_ms = 2000) {
        var b = new StringBuilder ();
        var buf = new uint8[8192];
        var end = get_monotonic_time () + most_ms * 1000;
        var last = get_monotonic_time ();
        while (get_monotonic_time () < end) {
            var n = Posix.read (master, buf, buf.length);
            if (n > 0) {
                b.append_len ((string) buf, n);
                last = get_monotonic_time ();
                continue;
            }
            while (MainContext.default ().iteration (false)) {}
            if (get_monotonic_time () - last > quiet_ms * 1000)
                break;
            Thread.usleep (2000);
        }
        return b.str;
    }

    // what a terminal answers to the kit's questions: kitty, and tmux (the device only)
    const string KITTY_ANSWER = "\033[?0u\033[?62;22c";
    const string TMUX_ANSWER = "\033[?1;2;4c";

    // what start () turns on, and what turns it off again, but for the keyboard protocol
    const string[] TURNED_ON = {"\033[?1049h", "\033[?2004h", "\033[?1000h", "\033[?1002h", "\033[?1006h", "\033[?25l",
                                "\033[?7l"};
    const string[] TURNED_OFF = {"\033[?1006l", "\033[?1002l", "\033[?1000l", "\033[?2004l", "\033[?25h", "\033[?7h",
                                 "\033[?1049l"};

    /* The pieces that text hasn't got, as a check's detail says them ("" when it has them all). */
    string missing_in (string text, string[] pieces) {
        string[] missing = {};
        foreach (var piece in pieces)
            if (!text.contains (piece))
                missing += show (piece);
        return string.joinv (" ", missing);
    }

    void type_in (int master, string bytes) {
        Posix.write (master, bytes, bytes.length);
    }

    bool same_modes (Posix.termios a, Posix.termios b) {
        return Memory.cmp (&a, &b, sizeof (Posix.termios)) == 0;
    }

    bool raw_modes (Posix.termios t) {
        return (t.c_lflag & (Posix.ECHO | Posix.ICANON | Posix.ISIG | Posix.IEXTEN)) == 0
               && (t.c_iflag & (Posix.IXON | Posix.ICRNL)) == 0 && t.c_cc[Posix.VMIN] == 1;
    }

    void terminal () {
        Tui.set_linux_console (false);
        int master, slave;
        string path;
        if (!open_pty (out master, out slave, out path))
            return;
        Posix.termios before;
        Posix.tcgetattr (slave, out before);
        var t = new Tui.Terminal (slave, slave);
        var got = new GenericArray<Tui.Key> ();
        var sizes = new GenericArray<string> ();
        t.key.connect ((k) => got.add (k));
        t.resized.connect ((w, h) => sizes.add ("%dx%d".printf (w, h)));
        try {
            t.start ();
        } catch (IOError e) {
            check ("terminal: it starts in a pseudo-terminal", false, e.message);
            return;
        }
        var start = drain (master);
        Posix.termios during;
        Posix.tcgetattr (slave, out during);
        check ("terminal: raw mode: no echo, no lines, no ISIG, IXON or IEXTEN (Ctrl + C, Z, S, Q, V are keys)",
               raw_modes (during), "lflag %x iflag %x".printf ((uint) during.c_lflag, (uint) during.c_iflag));
        var missing = missing_in (start, TURNED_ON);
        check ("terminal: the alternate screen, bracketed paste, the mouse with drags (SGR), no autowrap",
               missing == "", "missing " + missing);
        check ("terminal: it asks for the kitty keyboard protocol, then the device", start.contains ("\033[?u\033[c")
               && t.keyboard == Tui.Keyboard.ASKING, show (start));
        check ("terminal: its size from the terminal (TIOCGWINSZ)", t.width == 80 && t.height == 24,
               "%dx%d".printf (t.width, t.height));

        type_in (master, KITTY_ANSWER);
        wait_until (() => t.keyboard != Tui.Keyboard.ASKING, 2);
        var push = drain (master);
        check ("terminal: kitty answers, so its protocol's disambiguate flag is pushed", t.keyboard == Tui.Keyboard.KITTY
               && push.contains ("\033[>1u") && t.decoder.csi_u, show (push));
        check ("terminal: the answers aren't keys", got.length == 0, names_of (got));
        type_in (master, "\033[99;5u");
        wait_until (() => got.length > 0, 2);
        check ("terminal: a key comes on the main loop", names_of (got) == "Ctrl + C", names_of (got));
        got.remove_range (0, got.length);
        var esc_at = get_monotonic_time ();
        type_in (master, "\033");
        wait_until (() => got.length > 0, 2);
        var waited = (get_monotonic_time () - esc_at) / 1000;
        check ("terminal: a lone Esc comes after the wait", names_of (got) == "Esc" && waited >= 20,
               "%s after %lld ms".printf (names_of (got), waited));
        got.remove_range (0, got.length);
        type_in (master, "\033[200~pasted \003 text\033[201~");
        wait_until (() => got.length > 0, 2);
        check ("terminal: a paste comes whole", names_of (got) == "Paste \"pasted \\x03 text\"", names_of (got));
        got.remove_range (0, got.length);

        var s = new Tui.Screen (80, 24);
        s.put (0, 0, "hello", Tui.Style ("accent"));
        t.present (s);
        var drawn = drain (master);
        check ("terminal: present draws the screen", visible (drawn).contains ("hello"), show (drawn));
        s.put (5, 0, "!", Tui.Style ("accent"));
        t.present (s);
        var diff = drain (master);
        check ("terminal: present again sends only what changed", visible (diff) == "!", show (diff));

        set_size (master, 100, 30);
        Posix.raise (Posix.Signal.WINCH);
        wait_until (() => sizes.length > 0, 2);
        check ("terminal: a resize (SIGWINCH) says the new size", sizes.length == 1 && sizes[0] == "100x30"
               && t.width == 100 && t.height == 30, string.joinv (" ", sizes.data));
        var s2 = new Tui.Screen (100, 30);
        s2.put (0, 0, "hello!", Tui.Style ("accent"));
        t.present (s2);
        var whole = drain (master);
        check ("terminal: after a resize, everything is drawn again", whole.contains ("\033[2J"), show (whole));

        check ("terminal: copying sets the clipboard by OSC 52", t.set_clipboard ("héllo")
               && drain (master).contains ("\033]52;c;aMOpbGxv\007"));
        var other = new Tui.Terminal (slave, slave);
        var busy = false;
        try {
            other.start ();
        } catch (IOError e) {
            busy = e is IOError.BUSY;
        }
        check ("terminal: one at a time: a second won't start", busy && !other.running);

        replace_theme (2);
        wait_until (() => t.palette.colour ("accent") == hex (2, "accent"), 5);
        var themed = drain (master, 150);
        check ("terminal: a theme change redraws by itself, in the new colours", themed.contains ("\033[2J")
               && themed.contains (truecolour (2, "accent")) && visible (themed).contains ("hello!"), show (themed));
        replace_theme (1);
        wait_until (() => t.palette.colour ("accent") == hex (1, "accent"), 5);
        drain (master, 150);

        t.stop ();
        var end = drain (master);
        Posix.termios after;
        Posix.tcgetattr (slave, out after);
        check ("terminal: stop puts back every mode exactly as it was", same_modes (before, after),
               "lflag %x, was %x".printf ((uint) after.c_lflag, (uint) before.c_lflag));
        missing = missing_in (end, TURNED_OFF);
        check ("terminal: stop pops the keyboard protocol and turns off what start turned on", missing == ""
               && end.contains ("\033[<u"), "missing " + missing + " from " + show (end));
        check ("terminal: stopped, it sends nothing more", !t.running && t.set_clipboard ("x") == false
               && drain (master) == "");
        t.present (s);
        check ("terminal: present after stop draws nothing", drain (master) == "");
        Posix.close (slave);
        Posix.close (master);

        // tmux: no kitty protocol, modifyOtherKeys instead
        if (!open_pty (out master, out slave, out path))
            return;
        Posix.tcgetattr (slave, out before);
        var x = new Tui.Terminal (slave, slave);
        try {
            x.start ();
        } catch (IOError e) {
            check ("terminal: it starts again", false, e.message);
            return;
        }
        drain (master);
        type_in (master, TMUX_ANSWER);
        wait_until (() => x.keyboard != Tui.Keyboard.ASKING, 2);
        var mok = drain (master);
        check ("terminal: answered by the device only (tmux), it turns on modifyOtherKeys", x.keyboard == Tui.Keyboard.XTERM
               && mok.contains ("\033[>4;1m") && !mok.contains ("\033[>1u") && !x.decoder.csi_u, show (mok));
        x.stop ();
        end = drain (master);
        // an answer that comes when nobody waits for it any more
        try {
            x.start ();
        } catch (IOError e) {
        }
        drain (master);
        wait_until (() => x.keyboard == Tui.Keyboard.PLAIN, 3);
        var given_up = x.keyboard == Tui.Keyboard.PLAIN;
        type_in (master, KITTY_ANSWER);
        wait_until (() => x.keyboard != Tui.Keyboard.PLAIN, 2);
        check ("terminal: an answer that comes late still counts", given_up && x.keyboard == Tui.Keyboard.KITTY
               && drain (master).contains ("\033[>1u"));
        x.stop ();
        drain (master);
        Posix.tcgetattr (slave, out after);
        check ("terminal: and turns it off again at the end", end.contains ("\033[>4;0m") && !end.contains ("\033[<u")
               && same_modes (before, after), show (end));
        Posix.close (slave);
        Posix.close (master);

        // the Linux console: no questions, plain keys
        if (!open_pty (out master, out slave, out path))
            return;
        Tui.set_linux_console (true);
        var lc = new Tui.Terminal (slave, slave);
        try {
            lc.start ();
        } catch (IOError e) {
            check ("terminal: it starts on the console", false, e.message);
        }
        var lstart = drain (master);
        check ("terminal: on the Linux console it asks nothing, and draws with 16 colours, no sync",
               !lstart.contains ("\033[?u") && !lstart.contains ("\033[c") && lc.keyboard == Tui.Keyboard.PLAIN
               && lc.palette.depth == Tui.ColourDepth.ANSI16 && !lc.renderer.sync && !lc.set_clipboard ("x"),
               show (lstart));
        lc.stop ();
        drain (master);
        Tui.set_linux_console (false);
        Posix.close (slave);
        Posix.close (master);

        var ends = new int[2];
        Posix.pipe (ends);
        var np = new Tui.Terminal (ends[0], ends[1]);
        var refused = false;
        try {
            np.start ();
        } catch (IOError e) {
            refused = e is IOError.NOT_SUPPORTED;
        }
        check ("terminal: a pipe isn't a terminal: start says so", refused && !np.running);
        Posix.close (ends[0]);
        Posix.close (ends[1]);
    }


    // ── The end of the program, however it comes ──

    class Child : Object {
        public Pid pid = 0;
        public int out_fd = -1;
        public StringBuilder said = new StringBuilder ();   // its stdout
        public StringBuilder shown = new StringBuilder ();  // what it wrote on the terminal
        public bool ended = false;
        public bool stopped = false;
        public int status = 0;
        public int master;

        public Child (int master) {
            this.master = master;
        }

        public void pump () {
            if (!ended && pid != 0) {   // before the reads: what it wrote last is read too
                int st;
                if (Posix.waitpid ((Posix.pid_t) pid, out st, Posix.WNOHANG | Posix.WUNTRACED) == (Posix.pid_t) pid) {
                    status = st;
                    if (Process.if_stopped (st))
                        stopped = true;
                    else
                        ended = true;
                }
            }
            var buf = new uint8[4096];
            ssize_t n;
            while ((n = Posix.read (master, buf, buf.length)) > 0)
                shown.append_len ((string) buf, n);
            if (out_fd >= 0)
                while ((n = Posix.read (out_fd, buf, buf.length)) > 0)
                    said.append_len ((string) buf, n);
        }

        public bool wait_for (string what, double seconds) {
            var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
            while (get_monotonic_time () < end) {
                pump ();
                if (said.str.contains (what))
                    return true;
                Thread.usleep (2000);
            }
            return false;
        }

        public bool wait_end (double seconds) {
            var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
            while (get_monotonic_time () < end && !ended) {
                pump ();
                Thread.usleep (2000);
            }
            return ended;
        }

        public void kill () {
            if (!ended && pid != 0) {
                Posix.kill ((Posix.pid_t) pid, Posix.Signal.KILL);
                wait_end (5);
            }
        }
    }

    Child? hold (int master, string path, string how) {
        var c = new Child (master);
        try {
            Process.spawn_async_with_pipes (null, {self_exe, "--hold", path, how}, null, SpawnFlags.DO_NOT_REAP_CHILD, null,
                                            out c.pid, null, out c.out_fd, null);
        } catch (SpawnError e) {
            check ("signals: the child starts", false, e.message);
            return null;
        }
        Posix.fcntl (c.out_fd, Posix.F_SETFL, Posix.fcntl (c.out_fd, Posix.F_GETFL) | Posix.O_NONBLOCK);
        return c;
    }

    /* The child's side: a Terminal on the pseudo-terminal at path, which draws "drawn", says
     * which keyboard protocol it settles on, then ends as `how` says ("exit" and "abort":
     * when any key comes). */
    int hold_main (string path, string how) {
        Tui.set_linux_console (false);
        var fd = Posix.open (path, Posix.O_RDWR | Posix.O_NOCTTY);
        var t = new Tui.Terminal (fd, fd);
        if (how == "key")   // a key comes, and SIGTERM just before the kit reads it: this watch is told first
            new IOChannel.unix_new (fd).add_watch_full (Priority.DEFAULT, IOCondition.IN, () => {
                Posix.kill (Posix.getpid (), Posix.Signal.TERM);
                return Source.REMOVE;
            });
        try {
            t.start ();
        } catch (IOError e) {
            printerr ("tui-test --hold: %s\n", e.message);
            return 1;
        }
        t.ending.connect ((sig) => {
            stdout.printf ("ending %d%s\n", sig, t.running ? "" : ", stopped");
            stdout.flush ();
        });
        var s = new Tui.Screen (80, 24);
        s.put (0, 0, "drawn");
        t.present (s);
        t.resized.connect ((w, h) => {
            t.present (s);
            stdout.printf ("resized %dx%d\n", w, h);
            stdout.flush ();
        });
        t.notify["keyboard"].connect (() => {
            stdout.printf ("keyboard %s\n", t.keyboard.to_string ());
            stdout.flush ();
        });
        t.key.connect ((k) => {
            if (how == "exit")
                Process.exit (3);
            if (how == "abort") {
                prctl (PR_SET_DUMPABLE, 0);   // no core dump: a crash on purpose isn't one for the health check
                Posix.abort ();
            }
        });
        stdout.puts ("ready\n");
        stdout.flush ();
        if (how == "busy")
            Thread.usleep (8 * 1000000UL);   // the main loop never runs
        else
            new MainLoop ().run ();
        return 0;
    }

    /* A key and a signal at once: the signal drops the key, and nothing waits for another. */
    void key_and_signal () {
        int master, slave;
        string path;
        if (!open_pty (out master, out slave, out path))
            return;
        var c = hold (master, path, "key");
        if (c == null)
            return;
        var ready = c.wait_for ("ready", 5);
        Posix.write (master, "a", 1);
        var ended = c.wait_end (3);
        check ("the end, by SIGTERM just as a key came: the program still hears of it, at once",
               ready && ended && "ending 15" in c.said.str && Process.if_exited (c.status)
               && Process.exit_status (c.status) == 143, "ended %s, %s".printf (ended.to_string (), c.said.str.strip ()));
        c.kill ();
        Posix.close (slave);
        Posix.close (master);
    }

    /* The terminal goes away with no signal sent (the program isn't its session's): the program
     * hears of it as of SIGHUP, its Terminal stopped by then, and ends. */
    void terminal_gone () {
        int master, slave;
        string path;
        if (!open_pty (out master, out slave, out path))
            return;
        var c = hold (master, path, "loop");
        if (c == null)
            return;
        var ready = c.wait_for ("ready", 5);
        Posix.close (slave);
        Posix.close (master);
        c.master = -1;
        var ended = c.wait_end (3);
        check ("the end, as the terminal goes away: the program hears of it, its terminal stopped, and ends",
               ready && ended && "ending 1, stopped" in c.said.str && Process.if_exited (c.status)
               && Process.exit_status (c.status) == 129, "ended %s, %s".printf (ended.to_string (), c.said.str.strip ()));
        c.kill ();
    }

    void signals () {
        // { how it ends, the signal sent (0: none), the exit status, what it's called, its terminal }
        string[,] ways = {
            {"loop", "15", "143", "SIGTERM", "kitty"},
            {"loop", "1", "129", "SIGHUP (the terminal closed)", "tmux"},
            {"loop", "2", "130", "SIGINT", "kitty"},
            {"loop", "3", "131", "SIGQUIT", "tmux"},
            {"exit", "0", "3", "exit () without stop ()", "kitty"},
            {"abort", "0", "-6", "a crash (SIGABRT)", "kitty"}
        };
        for (var i = 0; i < ways.length[0]; i++) {
            int master, slave;
            string path;
            if (!open_pty (out master, out slave, out path))
                return;
            Posix.termios before, after;
            Posix.tcgetattr (slave, out before);
            var c = hold (master, path, ways[i, 0]);
            if (c == null)
                return;
            var in_kitty = ways[i, 4] == "kitty";
            var ready = c.wait_for ("ready", 5);
            type_in (master, in_kitty ? KITTY_ANSWER : TMUX_ANSWER);
            ready = ready && c.wait_for (in_kitty ? "keyboard TUI_KEYBOARD_KITTY" : "keyboard TUI_KEYBOARD_XTERM", 5);
            var sig = int.parse (ways[i, 1]);
            Posix.termios during;
            Posix.tcgetattr (slave, out during);
            if (ready && sig > 0)
                Posix.kill ((Posix.pid_t) c.pid, sig);
            else if (ready)
                type_in (master, "x");   // seen raw: now it may end
            var ended = c.wait_end (5);
            Posix.tcgetattr (slave, out after);
            var want = int.parse (ways[i, 2]);
            var how = want < 0 ? Process.if_signaled (c.status) && (int) Process.term_sig (c.status) == -want
                               : Process.if_exited (c.status) && Process.exit_status (c.status) == want;
            check ("the end, by %s: the terminal's modes come back exactly".printf (ways[i, 3]),
                   ready && raw_modes (during) && ended && same_modes (before, after),
                   "ready %s, raw %s, ended %s, lflag %x (was %x)".printf (ready.to_string (), raw_modes (during).to_string (),
                                                                         ended.to_string (), (uint) after.c_lflag,
                                                                         (uint) before.c_lflag));
            check ("the end, by %s: the screen and the modes too (the alternate screen left)".printf (ways[i, 3]),
                   missing_in (c.shown.str, TURNED_OFF) == "", "missing " + missing_in (c.shown.str, TURNED_OFF));
            check ("the end, by %s: the keyboard protocol is given back (%s's)".printf (ways[i, 3], ways[i, 4]),
                   ready && c.shown.str.contains (in_kitty ? "\033[<u" : "\033[>4;0m"), show (c.shown.str));
            if (sig > 0)
                check ("the end, by %s: the program hears of it (ending), then ends".printf (ways[i, 3]),
                       c.said.str.contains ("ending %d".printf (sig)) && how, c.said.str.strip () + ", status %d".printf (c.status));
            else
                check ("the end, by %s: the program ends as it would have".printf (ways[i, 3]), how,
                       "status %d".printf (c.status));
            c.kill ();
            Posix.close (slave);
            Posix.close (master);
        }

        key_and_signal ();
        terminal_gone ();

        // busy: the main loop stuck, SIGTERM still gives the terminal back at once
        int master, slave;
        string path;
        if (!open_pty (out master, out slave, out path))
            return;
        Posix.termios before, after;
        Posix.tcgetattr (slave, out before);
        var c = hold (master, path, "busy");
        if (c == null)
            return;
        var ready = c.wait_for ("ready", 5);
        if (ready)
            Posix.kill ((Posix.pid_t) c.pid, Posix.Signal.TERM);
        var end = get_monotonic_time () + TimeSpan.SECOND;
        var back = false;
        while (get_monotonic_time () < end && !back) {
            c.pump ();
            Posix.tcgetattr (slave, out after);
            back = same_modes (before, after);
            Thread.usleep (5000);
        }
        check ("the end, by SIGTERM while the program is busy: the terminal comes back at once", ready && back && !c.ended,
               "ready %s, back %s, ended %s".printf (ready.to_string (), back.to_string (), c.ended.to_string ()));
        c.kill ();
        Posix.close (slave);
        Posix.close (master);

        // SIGTSTP: given back while stopped, raw again after, drawn whole
        if (!open_pty (out master, out slave, out path))
            return;
        Posix.tcgetattr (slave, out before);
        c = hold (master, path, "loop");
        if (c == null)
            return;
        ready = c.wait_for ("ready", 5);
        type_in (master, KITTY_ANSWER);
        ready = ready && c.wait_for ("keyboard TUI_KEYBOARD_KITTY", 5);
        Posix.kill ((Posix.pid_t) c.pid, Posix.Signal.TSTP);
        end = get_monotonic_time () + 3 * TimeSpan.SECOND;
        while (get_monotonic_time () < end && !c.stopped) {
            c.pump ();
            Thread.usleep (2000);
        }
        var stopped = c.stopped;
        Posix.tcgetattr (slave, out after);
        check ("a stop (SIGTSTP): the terminal is given back while the program is stopped",
               ready && stopped && same_modes (before, after) && missing_in (c.shown.str, TURNED_OFF) == ""
               && c.shown.str.contains ("\033[<u"), "stopped %s, %s".printf (stopped.to_string (), show (c.shown.str)));
        c.shown.truncate (0);
        Posix.kill ((Posix.pid_t) c.pid, Posix.Signal.CONT);
        var resumed = c.wait_for ("resized", 3);
        Posix.termios during;
        Posix.tcgetattr (slave, out during);
        c.pump ();   // it draws, then says so
        check ("a stop (SIGTSTP): going on, the terminal is raw again and the program draws it whole",
               resumed && raw_modes (during) && c.shown.str.contains ("\033[2J") && visible (c.shown.str).contains ("drawn"),
               c.said.str.strip () + " " + show (c.shown.str));
        check ("a stop (SIGTSTP): …with the screen, the mouse and the keyboard protocol its own again",
               missing_in (c.shown.str, TURNED_ON) == "" && c.shown.str.contains ("\033[>1u"), show (c.shown.str));
        Posix.kill ((Posix.pid_t) c.pid, Posix.Signal.TERM);
        c.wait_end (5);
        Posix.tcgetattr (slave, out after);
        check ("a stop (SIGTSTP): and at the end, the modes as they were", same_modes (before, after));
        c.kill ();
        Posix.close (slave);
        Posix.close (master);
    }


    // ── tmux 3.8a, with extended-keys on (a server of the checks' own) ──

    /* The child's side in a tmux pane: every key's name to path, ready to path.ready
     * when the keyboard protocol is settled; F12 ends it. */
    int echo_main (string path) {
        var t = new Tui.Terminal ();
        var loop = new MainLoop ();
        var log = new StringBuilder ();
        try {
            t.start ();
        } catch (IOError e) {
            write_file (path, "error " + e.message + "\n");
            return 1;
        }
        SourceFunc settled = () => {
            if (t.keyboard == Tui.Keyboard.ASKING)
                return Source.CONTINUE;
            write_file (path + ".ready", t.keyboard.to_string () + "\n");
            return Source.REMOVE;
        };
        Timeout.add (20, (owned) settled);
        t.key.connect ((k) => {
            log.append (k.name () + "\n");
            write_file (path, log.str);
            if (k.kind == Tui.KeyKind.F12)
                loop.quit ();
        });
        Timeout.add_seconds (15, () => {
            loop.quit ();
            return Source.REMOVE;
        });
        loop.run ();
        t.stop ();
        return 0;
    }

    string run_tmux (string[] env, string[] args) {
        string out_text, err_text;
        int status;
        string[] argv = {"tmux"};
        foreach (var a in args)
            argv += a;
        try {
            Process.spawn_sync (null, argv, env, SpawnFlags.SEARCH_PATH_FROM_ENVP, null, out out_text, out err_text,
                                out status);
        } catch (SpawnError e) {
            return e.message;
        }
        return err_text;
    }

    void tmux () {
        if (Environment.find_program_in_path ("tmux") == null) {
            stdout.puts ("SKIP tmux isn't installed\n");
            return;
        }
        var conf = Path.build_filename (tmp, "tmux.conf");
        write_file (conf, "set -g default-shell /bin/sh\nset -g default-terminal tmux-256color\n"
                          + "set -g extended-keys on\nset -g escape-time 10\n"
                          + "set -s exit-empty off\n");   // the server outlives the first session, which F12 ends
        var keys = Path.build_filename (tmp, "tmux-keys");
        var sock = "tui-test-%d".printf ((int) Posix.getpid ());
        string[] env = {};
        foreach (var e in Environ.get ())
            if (!e.has_prefix ("TMUX=") && !e.has_prefix ("TMUX_PANE=") && !e.has_prefix ("TMUX_TMPDIR="))
                env += e;
        var tmux_dir = Path.build_filename (tmp, "tmux");
        DirUtils.create_with_parents (tmux_dir, 0700);
        env += "TMUX_TMPDIR=" + tmux_dir;   // its socket in the checks' own folder
        var err = run_tmux (env, {"-L", sock, "-f", conf, "new-session", "-d", "-x", "80", "-y", "24",
                                  "-e", "HYPPUCCIN_ROOT=" + root, "%s --echo-keys %s".printf (self_exe, keys)});
        var ready = wait_until (() => FileUtils.test (keys + ".ready", FileTest.EXISTS), 5);
        var mode = read_file (keys + ".ready").strip ();
        check ("tmux: the kit settles on a keyboard protocol tmux speaks (it answers the device, not kitty's question)",
               ready && (mode == "TUI_KEYBOARD_XTERM" || mode == "TUI_KEYBOARD_KITTY"), err.strip () + " " + mode);
        if (ready) {
            run_tmux (env, {"-L", sock, "send-keys", "C-c", "C-z", "C-y", "C-a", "C-x", "C-v", "C-f", "C-s", "C-q",
                            "C-Left", "S-Up", "C-S-Right", "Home", "End", "PPage", "NPage", "DC", "BSpace",
                            "C-BSpace", "Enter", "C-Enter", "S-Enter", "Tab", "BTab", "Escape", "F5", "M-x", "é",
                            "C-1", "F12"});
            wait_until (() => read_file (keys).contains ("F12"), 5);
        }
        var got = read_file (keys).strip ().replace ("\n", " | ");
        var want = "Ctrl + C | Ctrl + Z | Ctrl + Y | Ctrl + A | Ctrl + X | Ctrl + V | Ctrl + F | Ctrl + S | Ctrl + Q | "
                   + "Ctrl + Left | Shift + Up | Ctrl + Shift + Right | Home | End | Page Up | Page Down | Delete | "
                   + "Backspace | Ctrl + Backspace | Enter | Ctrl + Enter | Shift + Enter | Tab | Shift + Tab | Esc | "
                   + "F5 | Alt + X | é | Ctrl + 1 | F12";
        check ("tmux: every key Notes uses comes through tmux as itself (Ctrl + Enter and Ctrl + 1 only with extended keys)",
               got == want, got);

        // how tmux counts a cluster's cells: each one printed in a session of its own, then its cursor
        var samples = cluster_samples ();
        for (var k = 0; k < samples.length; k++) {
            var file = Path.build_filename (tmp, "cluster-%d.txt".printf (k));
            write_file (file, samples[k]);
            run_tmux (env, {"-L", sock, "new-session", "-d", "-s", "c%d".printf (k), "-x", "40", "-y", "3",
                            "cat %s; exec sleep 30".printf (Shell.quote (file))});
        }
        Tui.set_cells_rule (Tui.Cells.TMUX);
        var counted = "";
        for (var k = 0; k < samples.length; k++) {
            var x = 0;
            wait_until (() => {
                x = int.parse (tmux_out (env, {"-L", sock, "display", "-p", "-t", "c%d".printf (k), "#{cursor_x}"}).strip ());
                return x > 0;
            }, 3);
            if (x != Tui.text_width (samples[k]))
                counted += "%s: tmux %d, the kit %d; ".printf (samples[k], x, Tui.text_width (samples[k]));
        }
        Tui.set_cells_rule (Tui.Cells.KITTY);
        check ("tmux: tmux counts each cluster's cells as the kit does inside tmux", counted == "", counted);
        run_tmux (env, {"-L", sock, "kill-server"});
    }

    /* Clusters whose cells kitty and tmux count, the same or not. */
    string[] cluster_samples () {
        return {"e\u0301", "中", "👍🏽", "👨\u200D👩\u200D👧", "🇬🇧", "👩🏽\u200D💻", "\u2764\uFE0F", "1\uFE0F\u20E3",
                "\u261D", "\u270C", "🇫", "🇫🇷🇩", "a🏽", "a\uFE0F", "😀\uFE0E", "a\u200D😀", "😀\u200D中",
                "😀\u200Da", "x\u200D\u200Dy", "हिन्दी", "क्ष", "क्\u200Dष", "é\u200Dб", "বাংলা", "తెలుగు", "မြန်မာ", "ខ្មែរ",
                "co\u00ADop", "ｶﾞ", "한글", "\u1112\u1161\u11ab"};
    }

    string tmux_out (string[] env, string[] args) {
        string out_text;
        string[] argv = {"tmux"};
        foreach (var a in args)
            argv += a;
        try {
            Process.spawn_sync (null, argv, env, SpawnFlags.SEARCH_PATH_FROM_ENVP | SpawnFlags.STDERR_TO_DEV_NULL, null,
                                out out_text, null, null);
        } catch (SpawnError e) {
            return "";
        }
        return out_text;
    }

    /* How kitty counts a cluster's cells: its own width function, run without a window
     * (kitty +runpy). */
    void kitty () {
        if (Environment.find_program_in_path ("kitty") == null) {
            stdout.puts ("SKIP kitty isn't installed\n");
            return;
        }
        var samples = cluster_samples ();
        var list = Path.build_filename (tmp, "clusters.txt");
        write_file (list, string.joinv ("\n", samples) + "\n");
        var script = "from kitty.fast_data_types import wcswidth\n"
                     + "for line in open(%s, encoding='utf-8').read().splitlines(): print(wcswidth(line))\n"
                       .printf ("'" + list + "'");
        string out_text = "", err_text = "";
        try {
            Process.spawn_sync (tmp, {"kitty", "+runpy", script}, null, SpawnFlags.SEARCH_PATH, null, out out_text,
                                out err_text, null);
        } catch (SpawnError e) {
            err_text = e.message;
        }
        var widths = out_text.strip ().split ("\n");
        var counted = widths.length == samples.length ? "" : "kitty said: %s %s".printf (out_text, err_text);
        for (var k = 0; k < samples.length && widths.length == samples.length; k++)
            if (int.parse (widths[k]) != Tui.text_width (samples[k]))
                counted += "%s: kitty %s, the kit %d; ".printf (samples[k], widths[k], Tui.text_width (samples[k]));
        check ("kitty: kitty counts each cluster's cells as the kit does outside tmux", counted == "", counted);
    }


    const int WARNERS = 8;
    const int WARNINGS = 5000;   // from each

    /* tui-test --warn: warnings from many threads at once, kept, then said. */
    int warn_main () {
        Tui.keep_warnings ();
        Thread<int>[] threads = {};
        for (var i = 0; i < WARNERS; i++)
            threads += new Thread<int> ("warner", () => {
                for (var n = 0; n < WARNINGS; n++)
                    warning ("from a thread");
                return 0;
            });
        foreach (var t in threads)
            t.join ();
        debug ("not a warning");
        stdout.puts ("the screen is back\n");
        Tui.say_warnings ("app");
        Tui.say_warnings ("app");
        return 0;
    }

    void kept_warnings () {
        string said = "", err = "";
        var status = -1;
        try {
            Process.spawn_sync (null, {self_exe, "--warn"}, null, 0, null, out said, out err, out status);
        } catch (SpawnError e) {
            err = e.message;
        }
        var lines = err.split ("\n");
        var right = 0;
        foreach (var l in lines)
            if (l.has_prefix ("app: ") && l.has_suffix ("from a thread"))
                right++;
        check ("warnings from any thread wait for the screen's end, and each is said once",
               status == 0 && said == "the screen is back\n" && right == WARNERS * WARNINGS && lines.length == right + 1,
               "status %d, %d of %d".printf (status, right, WARNERS * WARNINGS));
    }

    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        if (args.length == 4 && args[1] == "--hold")
            return hold_main (args[2], args[3]);
        if (args.length == 2 && args[1] == "--warn")
            return warn_main ();
        if (args.length == 3 && args[1] == "--echo-keys")
            return echo_main (args[2]);
        if (args.length > 2 || (args.length == 2 && args[1].has_prefix ("-"))) {
            printerr ("usage: tui-test [TREE]\n");
            return 2;
        }
        string tree;
        try {
            self_exe = FileUtils.read_link ("/proc/self/exe");
            tree = args.length == 2 ? args[1] : Path.get_dirname (Path.get_dirname (Path.get_dirname (self_exe)));
            tmp = DirUtils.make_tmp ("tui-test-XXXXXX");
        } catch (Error e) {
            printerr ("tui-test: %s\n", e.message);
            return 1;
        }
        root = Path.build_filename (tmp, "root");
        write_file (theme_path (), theme_ini (1));
        Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
        Environment.unset_variable ("TMUX");
        Tui.set_cells_rule (Tui.Cells.KITTY);   // the terminals here count as kitty does (tmux's checks: its own)
        Environment.set_variable ("COLORTERM", "truecolor", true);   // the terminals here draw in truecolor
        outputs = new GenericArray<string> ();
        Tui.set_linux_console (false);

        decoding ();
        screen ();
        drawing ();
        palette ();
        pieces ();
        marked_rows ();
        meters ();
        linked_pills ();
        confirm_pill ();
        when_words ();
        key_bar (tree);
        cheatsheet ();
        terminal ();
        signals ();
        kept_warnings ();
        tmux ();
        kitty ();

        string? italic = null;
        foreach (var o in outputs.data)
            italic = italic ?? italic_in (o);
        check ("no frame drawn in these checks ever turns on italic (DESIGN.md › Type)", italic == null && outputs.length > 20,
               italic ?? "%u frames".printf (outputs.length));

        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
        } catch (SpawnError e) {
            printerr ("tui-test: %s is left: %s\n", tmp, e.message);
        }
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
