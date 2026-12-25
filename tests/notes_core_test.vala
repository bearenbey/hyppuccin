/* Notes' editing core (notes/text.vala, layout.vala, markdown.vala, code.vala,
 * store.vala), for ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   notes-core-test [TREE]    TREE: the project (default: the one it's built in), for
 *                             nvim/lua/hyppuccin/highlights.lua
 *
 * Nothing here opens a window or a terminal. The store's checks work in a folder of
 * their own under TMPDIR, with their own HOME, XDG folders and rice.toml (the person's
 * notes and Trash are never read or touched). */
namespace NotesCoreTest {
    using Notes;

    int failed = 0;
    int64 now = 0;   // the texts' clock, µs

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.puts ("PASS " + name + "\n");
        } else {
            stdout.puts ("FAIL " + name + "\t" + (detail ?? "").make_valid ().replace ("\n", "\\n").replace ("\t", "\\t") + "\n");
            failed++;
        }
    }

    string show (string s) {
        return "\"" + s.replace ("\r", "\\r").replace ("\n", "\\n").replace ("\t", "\\t") + "\"";
    }

    /* A text read from a file's contents, on the checks' clock. */
    Text text (string contents) {
        var t = new Text ();
        t.load (contents);
        t.clock = () => now;
        return t;
    }

    /* A new note's text, on the checks' clock. */
    Text fresh () {
        var t = new Text ();
        t.clock = () => now;
        return t;
    }

    void remove_tree (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            try {
                var d = Dir.open (path);
                string? e;
                while ((e = d.read_name ()) != null)
                    remove_tree (Path.build_filename (path, e));
            } catch (FileError e) {
            }
            DirUtils.remove (path);
        } else {
            FileUtils.unlink (path);
        }
    }

    void type_each (Text t, string s) {
        var i = 0;
        unichar c;
        while (s.get_next_char (ref i, out c))
            t.type_text (c.to_string ());
    }

    string pos (Pos p) {
        return "%d:%d".printf (p.line, p.col);
    }

    // ── Text: what the person wrote stays theirs ──

    void round_trip () {
        string[] files = {"", "\n", "a", "a\n", "a\n\n", "\n\n", "x\t \ty  \n\tz\n", "a\r\nb\r\n", "a\r\nb", "a\r\nb\r",
                          "mixed\r\nends\n", "old\rmac", "  trailing  ", "\r\n", "é\u0301 👍🏽\n", "\uFEFF# with a BOM\n"};
        var bad = "";
        foreach (var f in files) {
            var t = text (f);
            if (t.contents () != f || t.changed)
                bad += show (f) + " → " + show (t.contents ()) + (t.changed ? " (changed)" : "") + "; ";
        }
        check ("text: a note reads back exactly as written (tabs, trailing spaces, no last line end, CR LF)", bad == "", bad);

        var t = text ("first line");
        t.doc_end ();
        type_each (t, "!");
        check ("text: a file without a line end at its end is saved without one", t.contents () == "first line!",
               show (t.contents ()));

        t = text ("a\r\nb\r\n");
        t.line_end ();
        type_each (t, "x");
        t.newline ();
        check ("text: a file with CR LF line ends keeps them when it's edited", t.contents () == "ax\r\n\r\nb\r\n",
               show (t.contents ()));

        t = fresh ();
        var empty = t.contents ();
        type_each (t, "hi");
        check ("text: a new note is saved with a line end after its last line (and empty while it's empty)",
               t.contents () == "hi\n" && empty == "", show (empty) + " " + show (t.contents ()));

        t = text ("");
        t.paste ("one\r\ntwo\rthree\n");
        check ("text: pasted CR LF and CR become plain line ends",
               t.line_count == 4 && t.line (0) == "one" && t.line (1) == "two" && t.line (2) == "three" && t.line (3) == "",
               show (t.contents ()));

        t = text ("tab\there   \n");
        t.doc_end ();
        t.type_text ("x");
        t.undo ();
        check ("text: tabs and trailing spaces stay as they are after an edit and its undo",
               t.contents () == "tab\there   \n" && !t.changed, show (t.contents ()));
    }

    // ── Text: undo and redo ──

    void undo_redo () {
        now = 0;
        var t = text ("");
        type_each (t, "hello");
        t.undo ();
        check ("undo: a word typed in one go goes back with one Ctrl + Z", t.contents () == "" && t.cursor.col == 0,
               show (t.contents ()));

        t = text ("");
        type_each (t, "ab");
        now += Text.PAUSE + 1;
        type_each (t, "cd");
        t.undo ();
        var after_one = t.contents ();
        t.undo ();
        check ("undo: a pause in typing starts a new step", after_one == "ab" && t.contents () == "",
               show (after_one) + " then " + show (t.contents ()));

        now = 0;
        t = text ("");
        type_each (t, "ab");
        t.left ();
        t.right ();
        type_each (t, "c");
        t.undo ();
        check ("undo: moving the cursor starts a new step", t.contents () == "ab", show (t.contents ()));

        t = text ("");
        type_each (t, "abc");
        t.backspace ();
        t.backspace ();
        t.undo ();
        var back = t.contents ();
        t.undo ();
        check ("undo: Backspaces in a row are one step, apart from the typing before them",
               back == "abc" && t.contents () == "", show (back) + " then " + show (t.contents ()));

        t = text ("हिन्दी");
        t.doc_end (false);
        t.backspace ();
        var signs = t.contents ();
        t.backspace ();
        t.backspace ();
        check ("Backspace takes a Hindi syllable sign by sign, as it was typed",
               signs == "हिन्द" && t.contents () == "हिन", show (signs) + " then " + show (t.contents ()));
        t = text ("e\xcc\x81👍🏽");
        t.doc_end (false);
        t.backspace ();
        var whole = t.contents ();
        t.backspace ();
        check ("…an emoji and an accented letter go whole", whole == "e\xcc\x81" && t.contents () == "", show (whole));

        t = text ("abc");
        t.delete_forward ();
        t.delete_forward ();
        t.undo ();
        check ("undo: Deletes in a row are one step", t.contents () == "abc" && pos (t.cursor) == "0:0",
               show (t.contents ()) + " " + pos (t.cursor));

        t = text ("");
        type_each (t, "one");
        t.newline ();
        type_each (t, "two");
        t.undo ();
        var a1 = t.contents ();
        t.undo ();
        var a2 = t.contents ();
        check ("undo: Enter is a step of its own: a line's typing goes back at a time",
               a1 == "one\n" && a2 == "one", show (a1) + " then " + show (a2));

        t = text ("");
        type_each (t, "hello");
        t.undo ();
        t.redo ();
        check ("undo: Ctrl + Y brings back what Ctrl + Z took, with the cursor after it",
               t.contents () == "hello" && pos (t.cursor) == "0:5", show (t.contents ()) + " " + pos (t.cursor));

        t.undo ();
        type_each (t, "x");
        check ("undo: something new after Ctrl + Z leaves nothing to redo", !t.redo () && t.contents () == "x",
               show (t.contents ()));

        t = text ("abcd");
        t.select (Pos (0, 1), Pos (0, 3));
        type_each (t, "XY");
        t.undo ();
        check ("undo: typing over a selection goes back in one step, with the selection as it was",
               t.contents () == "abcd" && t.has_selection && pos (t.anchor) == "0:1" && pos (t.cursor) == "0:3",
               show (t.contents ()) + " anchor " + pos (t.anchor) + " cursor " + pos (t.cursor));

        t = text ("keep");
        t.doc_end ();
        t.paste (" one");
        t.paste (" two");
        t.undo ();
        check ("undo: each paste is a step of its own", t.contents () == "keep one", show (t.contents ()));

        t = text ("saved");
        var c0 = t.changed;
        t.doc_end ();
        type_each (t, "!");
        var c1 = t.changed;
        t.undo ();
        var c2 = t.changed;
        type_each (t, "?");
        t.mark_saved ();
        var c3 = t.changed;
        t.undo ();
        var c4 = t.changed;
        check ("undo: a note knows it changed since it was saved; Undo back to the save is unchanged",
               !c0 && c1 && !c2 && !c3 && c4, "%s %s %s %s %s".printf (c0.to_string (), c1.to_string (), c2.to_string (),
                                                                     c3.to_string (), c4.to_string ()));

        t = text ("");
        type_each (t, "ab");
        t.mark_saved ();
        type_each (t, "cd");
        t.undo ();
        check ("undo: saving as you type doesn't split the typing into steps", t.contents () == "", show (t.contents ()));

        t = text ("");
        var undone = t.undo ();
        var redone = t.redo ();
        check ("undo: with nothing to undo or redo, Ctrl + Z and Ctrl + Y change nothing",
               !undone && !redone && t.contents () == "" && !t.can_undo && !t.can_redo);
    }

    // ── Text: Enter, Tab, deleting ──

    void lists () {
        string[] tasks = {"- [ ] a", "- [x]\tb", "- [ ]", "> 1. [X] c", "- a"};
        int[] starts = {6, 6, 5, 9, 2};
        var off = "";
        for (var i = 0; i < tasks.length; i++) {
            var it = Notes.list_item (tasks[i]);
            if (it == null || it.content != starts[i])
                off += "%s: %d; ".printf (show (tasks[i]), it != null ? it.content : -1);
        }
        check ("a list item's words start after its mark, its box and the space or tab after that", off == "", off);
        check ("a mark alone is an item, and one with a letter right after it is text", Notes.list_item ("-") != null
               && Notes.list_item ("2.") != null && Notes.list_item ("-x") == null && Notes.list_item ("2.x") == null);
        string[,] carried = {{"- milk", "- milk\n- "}, {"* a", "* a\n* "}, {"+ a", "+ a\n+ "}, {"1. one", "1. one\n2. "},
                             {"9) x", "9) x\n10) "}, {"- [x] done", "- [x] done\n- [ ] "}, {"- [ ] todo", "- [ ] todo\n- [ ] "},
                             {"> quote", "> quote\n> "}, {"  - nested", "  - nested\n  - "}, {"> - inside", "> - inside\n> - "},
                             {"01. a", "01. a\n02. "}, {"-   wide", "-   wide\n-   "}};
        var bad = "";
        for (var i = 0; i < carried.length[0]; i++) {
            var t = text (carried[i, 0]);
            t.doc_end ();
            t.newline ();
            if (t.contents () != carried[i, 1] || pos (t.cursor) != pos (t.end_pos ()))
                bad += show (carried[i, 0]) + " → " + show (t.contents ()) + "; ";
        }
        check ("Enter: a list goes on (- * + 1. 1) tasks, quotes, nested), the next item numbered and unchecked",
               bad == "", bad);

        string[,] ended = {{"- ", ""}, {"- [ ] ", ""}, {"> ", ""}, {"> - ", "> "}, {"  - ", ""}, {"> > ", "> "},
                           {"3. ", ""}};
        bad = "";
        for (var i = 0; i < ended.length[0]; i++) {
            var t = text ("a\n" + ended[i, 0]);
            t.doc_end ();
            t.newline ();
            if (t.contents () != "a\n" + ended[i, 1])
                bad += show (ended[i, 0]) + " → " + show (t.contents ()) + "; ";
        }
        check ("Enter: on an empty item the list ends: its marker goes", bad == "", bad);

        var t = text ("- foobar");
        t.move_to (Pos (0, 5));
        t.newline ();
        check ("Enter: in the middle of an item, the rest goes to a new item", t.contents () == "- foo\n- bar"
               && pos (t.cursor) == "1:2", show (t.contents ()) + " " + pos (t.cursor));

        var typed = "";
        foreach (var line in new string[] {"It was made in\n2026.", "a\n-", "3)", "+"}) {
            t = text (line);
            t.doc_end ();
            t.newline ();
            if (t.contents () != line + "\n")
                typed += show (t.contents ()) + " ";
        }
        check ("Enter: a line that only looks like a marker keeps its text", typed == "", typed);

        t = text ("- a");
        t.newline ();
        check ("Enter: before the marker, it's only a line end", t.contents () == "\n- a", show (t.contents ()));

        t = text ("- in code");
        t.doc_end ();
        t.newline (false);
        check ("Enter: in a code block, lists aren't carried on", t.contents () == "- in code\n", show (t.contents ()));

        t = text ("* * *");
        t.doc_end ();
        t.newline ();
        check ("Enter: a rule (* * *) isn't a list item", t.contents () == "* * *\n", show (t.contents ()));

        t = text ("- item");
        t.doc_end ();
        t.tab ();
        var tabbed = t.contents () + " " + pos (t.cursor);
        t.untab ();
        check ("Tab: a list item goes in by two spaces and Shift + Tab brings it back, the cursor with it",
               tabbed == "  - item 0:8" && t.contents () == "- item" && pos (t.cursor) == "0:6", tabbed + " / " + show (t.contents ()));
        t.move_to (Pos (0, 0));
        t.tab ();
        check ("Tab: …at the item's very start too", t.contents () == "  - item" && pos (t.cursor) == "0:2", pos (t.cursor));

        t = text ("plain");
        t.move_to (Pos (0, 2));
        t.tab ();
        check ("Tab: outside a list, Tab puts in two spaces", t.contents () == "pl  ain" && pos (t.cursor) == "0:4",
               show (t.contents ()));

        t = text ("a\nb\n\nc");
        t.select (Pos (0, 0), Pos (3, 1));
        t.tab ();
        var sel = t.has_selection;
        t.undo ();
        check ("Tab: lines selected go in together (empty ones stay empty), still selected; one undo step",
               sel && t.contents () == "a\nb\n\nc", show (t.contents ()));
        t.redo ();
        check ("Tab: the indented lines, as they look", t.contents () == "  a\n  b\n\n  c", show (t.contents ()));

        t = text ("> - quoted");
        t.doc_end ();
        t.tab ();
        check ("Tab: an item in a quote goes in after the quote's marker", t.contents () == ">   - quoted",
               show (t.contents ()));

        t = text ("hello brave world");
        t.doc_end ();
        t.delete_word_back ();
        var w1 = t.contents ();
        t.doc_start ();
        t.delete_word_forward ();
        check ("Ctrl + Backspace and Ctrl + Delete take a word", w1 == "hello brave " && t.contents () == " brave ",
               show (w1) + " " + show (t.contents ()));

        t = text ("ab\ncd");
        t.move_to (Pos (1, 0));
        t.backspace ();
        var j1 = t.contents ();
        t.line_end ();
        t.type_text ("\n");
        t.move_to (Pos (0, 4));
        t.delete_forward ();
        check ("Backspace at a line's start and Delete at its end join the lines", j1 == "abcd" && t.contents () == "abcd",
               show (j1) + " " + show (t.contents ()));
    }

    // ── Text: moving, clusters, selecting, finding ──

    void moving () {
        var t = text ("e\u0301x");
        t.right ();
        var c1 = t.cursor.col;
        t.backspace ();
        check ("cursor: an accent made of two characters is stepped over and deleted as one",
               c1 == 3 && t.contents () == "x", "%d %s".printf (c1, show (t.contents ())));

        string[] emoji = {"👨\u200D👩\u200D👧", "🇬🇧", "❤\uFE0F", "👍🏽", "中"};
        var bad = "";
        foreach (var e in emoji) {
            t = text ("a" + e + "b");
            t.right ();
            t.right ();
            if (t.cursor.col != 1 + e.length)
                bad += e + " stops at %d; ".printf (t.cursor.col);
            t.left ();
            if (t.cursor.col != 1)
                bad += e + " back to %d; ".printf (t.cursor.col);
        }
        t = text ("🇬🇧🇫🇷");
        t.right ();
        if (t.cursor.col != 8)
            bad += "two flags: %d; ".printf (t.cursor.col);
        check ("cursor: an emoji (joined, a flag, a skin tone, with its selector) is one step", bad == "", bad);

        // inside tmux, its count: the same emoji are one step, and a skin tone after a letter isn't joined to it
        Tui.set_cells_rule (Tui.Cells.TMUX);
        bad = "";
        foreach (var e in emoji) {
            t = text ("a" + e + "b");
            t.right ();
            t.right ();
            if (t.cursor.col != 1 + e.length)
                bad += e + " stops at %d; ".printf (t.cursor.col);
        }
        t = text ("a🏽");
        t.right ();
        var tone_alone = t.cursor.col;
        Tui.set_cells_rule (Tui.Cells.KITTY);
        t = text ("a🏽");
        t.right ();
        check ("cursor: in tmux the same emoji are one step; a skin tone after a letter is its own there, joined in kitty",
               bad == "" && tone_alone == 1 && t.cursor.col == 5, bad + " %d %d".printf (tone_alone, t.cursor.col));

        var wide = "";
        foreach (var e in emoji) {
            var lt = text ("a" + e + "b");
            var ll = new Layout (lt, 40);
            var cells = ll.x_of (Pos (0, 1 + e.length), 0) - 1;
            if (cells != 2)
                wide += "%s %d; ".printf (e, cells);
        }
        check ("wrap: an emoji cluster takes two cells, as the terminal draws it", wide == "", wide);

        t = text ("hello, brave world");
        t.word_right ();
        var w1 = t.cursor.col;
        t.word_right ();
        var w2 = t.cursor.col;
        t.doc_end ();
        t.word_left ();
        var w3 = t.cursor.col;
        check ("cursor: Ctrl + Right goes to a word's end, Ctrl + Left to its start", w1 == 5 && w2 == 12 && w3 == 13,
               "%d %d %d".printf (w1, w2, w3));

        t = text ("ab\ncd\nef");
        t.right (true);
        t.right (true);
        t.right (true);
        var selected = t.selected_text ();
        t.left ();
        var collapsed = pos (t.cursor) + (t.has_selection ? " selected" : "");
        check ("selection: Shift + an arrow selects, across lines; Left then goes to its start",
               selected == "ab\n" && collapsed == "0:0", show (selected) + " " + collapsed);

        t.select_all ();
        var all = t.selected_text ();
        var cut = t.cut ();
        check ("selection: Ctrl + A selects everything; Ctrl + X takes it out", all == "ab\ncd\nef" && cut == all
               && t.contents () == "", show (all) + " " + show (t.contents ()));

        t = text ("one two");
        t.select (Pos (0, 0), Pos (0, 3));
        t.paste ("1");
        check ("selection: Ctrl + V puts the pasted text in its place", t.contents () == "1 two", show (t.contents ()));

        t = text ("Apple apple\nAPPLE pie");
        var n = t.count_matches ("apple");
        string[] seen = {};
        for (var i = 0; i < 4; i++) {
            t.find ("apple");
            seen += pos (t.anchor) + "-" + pos (t.cursor);
        }
        var order = string.joinv (" ", seen);
        check ("find: Ctrl + F finds whatever the case, selects the match, and goes round past the end",
               n == 3 && order == "0:0-0:5 0:6-0:11 1:0-1:5 0:0-0:5", "%d: %s".printf (n, order));
        t.find ("apple", true);
        var back = pos (t.anchor) + "-" + pos (t.cursor);
        check ("find: backward goes round the other way", back == "1:0-1:5", back);
        t.find ("apple", true);
        check ("find: which match is selected, of how many", t.match_number ("apple") == 2,
               "%d".printf (t.match_number ("apple")));

        t = text ("one two");
        t.select_word_at (Pos (0, 5));
        var word = t.selected_text ();
        t.select_line_at (Pos (0, 2));
        check ("selection: a double click selects the word, a triple click the line", word == "two"
               && t.selected_text () == "one two", show (word));

        t = text ("ok");
        t.doc_end ();
        t.type_text ("a" + "\xff" + "b");
        t.paste ("\xfe");
        check ("text: broken UTF-8 typed or pasted shows as U+FFFD and never breaks the text",
               t.contents ().validate () && t.contents () == "oka\uFFFDb\uFFFD", show (t.contents ()));

        t = text ("Élan and e\u0301");
        check ("find: case left aside beyond ASCII, and no match inside a cluster",
               t.count_matches ("élan") == 1 && t.count_matches ("e") == 0 && !t.find ("zzz"),
               "%d %d".printf (t.count_matches ("élan"), t.count_matches ("e")));
    }

    // ── Layout ──

    string rows_of (Layout l) {
        string[] parts = {};
        for (var r = 0; r < l.row_count; r++) {
            var row = l.row (r);
            parts += show (l.text.line (row.line).substring (row.start, row.end - row.start));
        }
        return string.joinv (" ", parts);
    }

    void layout () {
        var t = text ("hello wonderful world");
        var l = new Layout (t, 12);
        check ("wrap: rows break after spaces, a word that doesn't fit going to the next row",
               rows_of (l) == "\"hello \" \"wonderful \" \"world\"", rows_of (l));

        t = text ("abcdefghijklmnop");
        l = new Layout (t, 6);
        check ("wrap: a word longer than the width breaks at it, leaving the last column for the cursor",
               rows_of (l) == "\"abcde\" \"fghij\" \"klmno\" \"p\"", rows_of (l));

        t = text ("abc中文");
        l = new Layout (t, 5);
        check ("wrap: a wide character is never split across rows", rows_of (l) == "\"abc\" \"中文\"", rows_of (l));

        t = text ("abcde\u0301f");
        l = new Layout (t, 6);
        check ("wrap: an accent stays with its letter at a row's end", rows_of (l) == "\"abcde\u0301\" \"f\"", rows_of (l));

        t = text ("a\tb\nabcd\te\n\tx");
        l = new Layout (t, 40);
        var xs = "%d %d %d".printf (l.x_of (Pos (0, 2), 0), l.x_of (Pos (1, 5), 1), l.x_of (Pos (2, 1), 2));
        var shown = "";
        l.clusters (0, (x, cells, a, b, s) => {
            shown += "%d:%d:%s|".printf (x, cells, s);
        });
        check ("wrap: a tab reaches the next multiple of 4 cells, drawn as spaces",
               xs == "4 8 4" && shown == "0:1:a|1:3:   |4:1:b|", xs + " " + shown);

        t = text ("\u0301a");
        l = new Layout (t, 40);
        shown = "";
        l.clusters (0, (x, cells, a, b, s) => {
            shown += "%d:%d:%s|".printf (x, cells, s);
        });
        check ("wrap: a mark with nothing before it is drawn on a space", shown == "0:1: \u0301|1:1:a|", show (shown));

        t = text ("a\u001bb");
        l = new Layout (t, 40);
        shown = "";
        l.clusters (0, (x, cells, a, b, s) => {
            shown += s;
        });
        check ("wrap: a control character shows as its picture, never sent raw", shown == "a\u241Bb", show (shown));

        // every row fits in width - 1 cells, but for spaces that hang at a break
        var sample = "Lorem ipsum 中文字 dolor\tsit amet, e\u0301mojis 👍🏽 and 🇬🇧 consectetur adipiscing elit sed do eiusmod";
        var over = "";
        for (var w = 2; w < 30; w++) {
            l = new Layout (text (sample), w);
            for (var r = 0; r < l.row_count; r++) {
                var row = l.row (r);
                var s = sample.substring (row.start, row.end - row.start);
                var trimmed = s;
                while (trimmed.has_suffix (" ") || trimmed.has_suffix ("\t"))
                    trimmed = trimmed.substring (0, trimmed.length - 1);
                var cells = l.x_of (Pos (0, row.start + trimmed.length), r);
                var one = trimmed.length > 0 && Tui.cluster_end (trimmed, 0) == trimmed.length;   // a cluster wider than the room
                if (cells > w - 1 && !one)
                    over += "w%d %s; ".printf (w, show (s));
            }
        }
        check ("wrap: no row's text reaches the last column, at any width", over == "", over);

        t = text ("a long line of text\nab\nanother long line");
        l = new Layout (t, 40);
        t.move_to (Pos (0, 10));
        l.down ();
        var d1 = pos (t.cursor);
        l.down ();
        var d2 = pos (t.cursor);
        l.up ();
        l.up ();
        check ("Up and Down keep the column they started at, past a short line",
               d1 == "1:2" && d2 == "2:10" && pos (t.cursor) == "0:10", d1 + " " + d2 + " " + pos (t.cursor));

        t = text ("abcdef\n中文字\nabcdef");
        l = new Layout (t, 40);
        t.move_to (Pos (0, 3));
        l.down ();
        var wd = pos (t.cursor);
        l.down ();
        check ("Up and Down: a wide character in the way, and the column is kept beyond it",
               wd == "1:3" && pos (t.cursor) == "2:3", wd + " " + pos (t.cursor));

        t = text ("one two three four five six seven");
        l = new Layout (t, 10);
        t.move_to (Pos (0, 1));
        l.down ();
        int r, x;
        l.cursor_cell (out r, out x);
        check ("Down moves by the row on the screen within a wrapped line", r == 1 && x == 1, "row %d x %d %s".printf (r, x, rows_of (l)));

        l.end ();
        l.cursor_cell (out r, out x);
        var row1 = l.row (1);
        check ("End goes to the end of the row on the screen, and the cursor shows there",
               t.cursor.col == row1.end && r == 1 && x == l.row_cells (1).clamp (0, 9),
               "col %d row %d x %d (%s)".printf (t.cursor.col, r, x, rows_of (l)));
        l.home ();
        l.cursor_cell (out r, out x);
        check ("Home goes to the start of the row on the screen", t.cursor.col == row1.start && r == 1 && x == 0,
               "col %d row %d x %d".printf (t.cursor.col, r, x));

        t.doc_start ();
        l.page_down (3);
        var pd = l.cursor_row ();
        l.page_up (2);
        check ("Page Down and Page Up move by a screen of rows", pd == 3 && l.cursor_row () == 1,
               "%d %d".printf (pd, l.cursor_row ()));

        t = text ("ab中d\tx\nshort");
        l = new Layout (t, 40);
        var p1 = pos (l.pos_at (0, 3));   // the right half of 中
        var p2 = pos (l.pos_at (0, 6));   // inside the tab
        var p3 = pos (l.pos_at (1, 30));  // past the row's end
        l.click (0, 4);
        check ("a click: on a wide character's right half, inside a tab, past a row's end",
               p1 == "0:2" && p2 == "0:6" && p3 == "1:5" && pos (t.cursor) == "0:5", p1 + " " + p2 + " " + p3 + " " + pos (t.cursor));

        t = text (string.nfill (50, '\n'));
        l = new Layout (t, 20);
        t.move_to (Pos (30, 0));
        var top = l.scroll (0, 10);
        t.move_to (Pos (5, 0));
        var top2 = l.scroll (top, 10);
        check ("scrolling keeps the cursor's row in view", top == 21 && top2 == 5, "%d %d".printf (top, top2));

        t = text ("one two three four");
        l = new Layout (t, 40);
        var wide_rows = l.row_count;
        l.width = 9;
        check ("a narrower window wraps the text again", wide_rows == 1 && rows_of (l) == "\"one two \" \"three \" \"four\"",
               rows_of (l));

        t = text ("first\nlast");
        l = new Layout (t, 20);
        t.move_to (Pos (0, 3));
        l.up ();
        var u = pos (t.cursor);
        t.move_to (Pos (1, 1));
        l.down ();
        check ("Up on the first row goes to the start, Down on the last row to the end", u == "0:0" && pos (t.cursor) == "1:4",
               u + " " + pos (t.cursor));

        t = text ("short");
        l = new Layout (t, 10);
        var before = l.row_count;
        t.doc_end ();
        type_each (t, " and now much longer");
        check ("the layout follows the text as it's edited", before == 1 && l.row_count == 3, "%d %d".printf (before, l.row_count));
        t = text ("one");
        l = new Layout (t, 10);
        before = l.row_count;
        t.doc_end ();
        type_each (t, "\ntwo\nthree");
        var on = l.row_of (Pos (2, 0));   // the first look after the edit
        t.type_text ("\nfour");
        l.click (3, 2);
        var clicked = pos (t.cursor);
        t.move_to (Pos (0, 3));
        t.type_text (" and much longer");
        var ends = l.ends_line (0);   // wrapped now
        check ("…at the first look after an edit, whichever that is: a place's row, a line's end, a click",
               before == 1 && on == 2 && clicked == "3:2" && !ends, "%d %d %s".printf (before, on, clicked));
    }

    // ── Markdown ──

    string desc (Tui.Style s) {
        var parts = s.fg ?? "plain";
        if (s.bold)
            parts += " bold";
        if (s.underline)
            parts += " underline";
        if (s.strike)
            parts += " strike";
        if (s.bg != null)
            parts += " on " + s.bg;
        return parts;
    }

    Markdown md_of (string contents, out Text t) {
        t = text (contents);
        var md = new Markdown ();
        md.parse (t);
        return md;
    }

    /* The style of the first `needle` in line l (its `nth` byte). */
    string style (Markdown md, Text t, int l, string needle, int nth = 0) {
        var at = t.line (l).index_of (needle);
        if (at < 0)
            return "(no " + needle + ")";
        return desc (md.style_at (l, at + nth));
    }

    void expect (string name, string contents, int l, string needle, string want, int nth = 0) {
        Text t;
        var md = md_of (contents, out t);
        var got = style (md, t, l, needle, nth);
        check (name, got == want, "%s in %s: %s, not %s".printf (needle, show (contents), got, want));
    }

    /* This thread's own time, in µs: another program's work isn't in it. */
    int64 cpu_time () {
        Posix.timespec t;
        Posix.clock_gettime (Posix.CLOCK_THREAD_CPUTIME_ID, out t);
        return (int64) t.tv_sec * 1000000 + t.tv_nsec / 1000;
    }

    void markdown () {
        string[] roles = {"accent", "magenta", "teal", "green", "yellow", "red"};
        var bad = "";
        for (var level = 1; level <= 6; level++) {
            var line = string.nfill (level, '#') + " Title";
            Text t;
            var md = md_of (line, out t);
            var m = desc (md.style_at (0, 0));
            var x = style (md, t, 0, "Title");
            if (m != roles[level - 1] + " bold" || x != m || md.heading (0) != level)
                bad += "%s: %s / %s; ".printf (line, m, x);
        }
        check ("Markdown: headings 1–6 are accent, magenta, teal, green, yellow, red, all bold", bad == "", bad);
        expect ("Markdown: #hashtag (no space) isn't a heading", "#hashtag", 0, "hash", "plain");
        expect ("Markdown: seven # aren't a heading", "####### seven", 0, "seven", "plain");

        var fenced = "```text\n# not a heading\n**not strong**\n```\n# after";
        Text t;
        var md = md_of (fenced, out t);
        var got = "%s|%s|%s|%s|%s".printf (style (md, t, 0, "```"), style (md, t, 0, "text"), style (md, t, 1, "not"),
                                           style (md, t, 2, "not"), style (md, t, 4, "after"));
        check ("Markdown: a code block runs over its lines: fg, its language teal, a # or ** in it is only text",
               got == "fg|teal|fg|fg|accent bold" && md.in_code (1) && !md.in_code (4), got);
        check ("Markdown: a line that isn't there is no heading", md.heading (4) == 1 && md.heading (-1) == 0 && md.heading (5) == 0);

        md = md_of ("~~~~\n```\n# still code\n~~~~\n# out", out t);
        got = style (md, t, 2, "still") + "|" + style (md, t, 4, "out");
        check ("Markdown: a fence closes only with its own kind and length (~~~~ isn't closed by ```)",
               got == "fg|accent bold", got);

        md = md_of ("text\n```\nnever closed\n# still code", out t);
        check ("Markdown: a code block that isn't closed runs to the end", style (md, t, 3, "still") == "fg",
               style (md, t, 3, "still"));

        md = md_of ("> quote\n> ```\n> # code\n> ```\n> # head", out t);
        got = style (md, t, 2, "code") + "|" + style (md, t, 2, ">") + "|" + style (md, t, 4, "head");
        check ("Markdown: a code block in a quote: its lines fg, the > still cyan", got == "fg|cyan|accent bold", got);

        md = md_of ("- item\n\n  ```\n  - in code\n  ```\n- next", out t);
        got = style (md, t, 3, "in code") + "|" + style (md, t, 3, "-") + "|" + style (md, t, 5, "-");
        check ("Markdown: a code block in a list item", got == "fg|fg|accent", got);

        expect ("Markdown: strong is bright and bold", "a **b** c", 0, "b", "bright bold");
        expect ("Markdown: strong with __", "a __b__ c", 0, "b", "bright bold");
        expect ("Markdown: emphasis has no style at all (no italic)", "a *b* c", 0, "b", "plain");
        expect ("Markdown: emphasis with _ has none either", "a _b_ c", 0, "b", "plain");
        expect ("Markdown: strikethrough is comment and struck through", "a ~~gone~~ b", 0, "gone", "comment strike");
        expect ("Markdown: inline code is green", "use `make` now", 0, "make", "green");
        expect ("Markdown: inline code with a backtick in it", "``a ` b`` c", 0, "b", "green");
        expect ("Markdown: no emphasis inside inline code", "`*a*` x", 0, "a", "green");
        expect ("Markdown: inline code in strong is green and bold", "**a `b` c**", 0, "b", "green bold");
        expect ("Markdown: strong in a heading keeps the heading's colour, bright over it", "## a **b**", 0, "b",
                "bright bold");
        expect ("Markdown: a snake__case__word isn't strong (_ inside a word is only a character)", "snake__case__word", 0,
                "case", "plain");
        expect ("Markdown: ** inside a word is strong", "a**b**c", 0, "b", "bright bold");
        expect ("Markdown: 2 * 3 * 4 isn't emphasis", "2 * 3 * 4", 0, "3", "plain");
        expect ("Markdown: ***x*** is strong (and emphasis)", "***x***", 0, "x", "bright bold");
        expect ("Markdown: strong runs over a line end in a paragraph", "**start\nend** here", 1, "end", "bright bold");
        expect ("Markdown: a backslash escape is cyan, and the * after it is only a character", "\\*not\\* x", 0, "\\",
                "cyan");
        expect ("Markdown: an escaped * starts no emphasis", "\\**not**", 0, "not", "plain");

        expect ("Markdown: a link's address may have any letter in it", "a [b](été.md) c", 0, "été", style (md_of ("a [b](x.md) c", out t), t, 0, "x"));
        expect ("Markdown: …and a bare one too", "see https://x.org/é now", 0, "é", style (md_of ("see https://x.org/e now", out t), t, 0, "e now"));
        var log_text = new StringBuilder ();
        for (var i = 0; i < 20000; i++)
            log_text.append ("12:00 GET https://x.org/%d **ok** `x`\n".printf (i));
        var began = cpu_time ();
        md_of (log_text.str, out t);
        var log_took = cpu_time () - began;
        check ("Markdown: 20,000 lines without a blank one are read in a moment", log_took < 400000, "%lld ms".printf (log_took / 1000));

        var link = "see [the label](https://x.org/a \"title\") ok";
        md = md_of (link, out t);
        got = "%s|%s|%s|%s|%s|%s|%s".printf (style (md, t, 0, "["), style (md, t, 0, "label"), style (md, t, 0, "]"),
                                             style (md, t, 0, "("), style (md, t, 0, "https"), style (md, t, 0, "title"),
                                             style (md, t, 0, " ok"));
        check ("Markdown: a link is teal, its URL overlay and underlined",
               got == "teal|teal|teal|teal|overlay underline|teal|plain", got);
        expect ("Markdown: a bare URL is overlay and underlined", "go to https://example.com/a now", 0, "example",
                "overlay underline");
        expect ("Markdown: a bare URL leaves a full stop after it", "at https://example.com.", 0, ".", "plain", 19);
        expect ("Markdown: an autolink is overlay and underlined", "<https://x.org>", 0, "x.org", "overlay underline");
        expect ("Markdown: …an e-mail address too, with dots and a plus in it", "to <a.b+c1@x.org> now", 0, "b+c1", "overlay underline");
        expect ("Markdown: an image is a link too", "![alt](pic.png)", 0, "alt", "teal");
        expect ("Markdown: [text] is a link (as treesitter reads it)", "a [ref] b", 0, "ref", "teal");

        md = md_of ("> quoted **b**\nlazy line\n\nafter", out t);
        got = "%s|%s|%s|%s|%s".printf (style (md, t, 0, ">"), style (md, t, 0, "quoted"), style (md, t, 0, "b"),
                                       style (md, t, 1, "lazy"), style (md, t, 3, "after"));
        check ("Markdown: a quote is subtle, its > cyan; it takes in its paragraph's next lines",
               got == "cyan|subtle|bright bold|subtle|plain", got);

        md = md_of ("- a\n* b\n+ c\n1. d\n2) e", out t);
        bad = "";
        for (var i = 0; i < 5; i++)
            if (desc (md.style_at (i, 0)) != "accent" || desc (md.style_at (i, t.line (i).length - 1)) != "plain")
                bad += show (t.line (i)) + "; ";
        check ("Markdown: list markers are accent, their text plain", bad == "", bad);

        md = md_of ("- [ ] todo\n- [x] done\n- [X] too", out t);
        got = "%s|%s|%s|%s".printf (style (md, t, 0, "[ ]"), style (md, t, 1, "[x]"), style (md, t, 2, "[X]"),
                                    style (md, t, 1, "done"));
        check ("Markdown: task boxes: unchecked overlay, checked green", got == "overlay|green|green|plain", got);

        md = md_of ("a\n\n---\n\n***\n\n_ _ _", out t);
        got = "%s|%s|%s".printf (style (md, t, 2, "-"), style (md, t, 4, "*"), style (md, t, 6, "_"));
        check ("Markdown: rules are cyan", got == "cyan|cyan|cyan", got);

        md = md_of ("Title\n=====\nSub\n---\n\n- item\n---", out t);
        got = "%s|%s|%s|%s|%s".printf (style (md, t, 0, "Title"), style (md, t, 1, "="), style (md, t, 2, "Sub"),
                                       style (md, t, 3, "-"), style (md, t, 6, "-"));
        check ("Markdown: setext headings (=== and --- under a line); --- after a list item is a rule",
               got == "accent bold|accent bold|magenta bold|magenta bold|cyan", got);

        md = md_of ("| a | b |\n|---|:-:|\n| 1 | `2` |\nafter | row", out t);
        got = "%s|%s|%s|%s|%s|%s".printf (style (md, t, 0, "a"), style (md, t, 0, "|"), style (md, t, 1, "-"),
                                          style (md, t, 2, "1"), style (md, t, 2, "2"), style (md, t, 3, "|"));
        check ("Markdown: a table: header accent and bold, pipes and the delimiter row cyan, cells read inline",
               got == "accent bold|cyan|cyan|plain|green|cyan", got);

        md = md_of ("para\n    not code\n\n    code **x**\n\n- item\n\n    item text", out t);
        got = "%s|%s|%s".printf (style (md, t, 1, "not"), style (md, t, 3, "x"), style (md, t, 7, "item"));
        check ("Markdown: indented code after a blank line is fg; a paragraph's indented line isn't, nor a list item's",
               got == "plain|fg|plain", got);
        md = md_of ("para\n    # not a heading\n    - not an item", out t);
        got = "%s|%s".printf (style (md, t, 1, "not"), style (md, t, 2, "not"));
        check ("Markdown: …nor one that would start a heading or a list further left", got == "plain|plain"
               && md.kind (1) == LineKind.TEXT && md.kind (2) == LineKind.TEXT, got);

        expect ("Markdown: inline code in a heading is green and bold", "# a `b`", 0, "b", "green bold");
        expect ("Markdown: emphasis in a heading changes nothing (no italic)", "### a *b*", 0, "b", "teal bold");

        md = new Markdown ();
        for (var k = 0; k < 20; k++) {   // a text freed, the next one may be where it was
            var t1 = text ("# heading");
            md.parse (t1);
        }
        var t2 = text ("plain");
        md.parse (t2);
        check ("Markdown: another note's text gets its own styles", desc (md.style_at (0, 0)) == "plain",
               desc (md.style_at (0, 0)));

        md = md_of ("---\ntitle: x\n---\n# H", out t);
        got = "%s|%s|%s".printf (style (md, t, 0, "-"), style (md, t, 1, "title"), style (md, t, 3, "H"));
        check ("Markdown: front matter is magenta", got == "magenta|magenta|accent bold" && md.kind (1) == LineKind.FRONT_MATTER,
               got);

        md = md_of ("plain words only", out t);
        check ("Markdown: plain text gets no spans", md.spans (0).length == 0, "%d".printf (md.spans (0).length));

        md = md_of ("# a", out t);
        t.doc_end ();
        t.newline ();
        type_each (t, "```");
        t.newline ();
        type_each (t, "# b");
        md.parse (t);
        check ("Markdown: styles follow the text as it's edited", style (md, t, 2, "#") == "fg" && md.in_code (2),
               style (md, t, 2, "#"));

        // fast enough to read again on each key
        var sb = new StringBuilder ();
        for (var i = 0; i < 230; i++)
            sb.append ("# Heading %d\n\nSome **bold** and `code` and a [link](https://x.org) here, ~~gone~~ and *more*.\n- [ ] a task\n- item with _emphasis_\n> a quote\n```\ncode **not**\n```\n".printf (i));
        var big = text (sb.str);
        var lines = big.line_count;
        int64 best = int64.MAX;
        for (var k = 0; k < 7; k++) {
            var m2 = new Markdown ();
            var t0 = cpu_time ();
            m2.parse (big);
            best = int64.min (best, cpu_time () - t0);
        }
        check ("Markdown: 2,000 lines are read in under 5 ms", lines >= 2000 && best < 5000, "%d lines, %lld µs".printf (lines, best));

        // one long line (a picture pasted as text): its time goes with its length, not its square
        int64[] took = {int64.MAX, int64.MAX};
        for (var k = 0; k < 2; k++) {
            var long_line = new StringBuilder ();
            while (long_line.len < (k == 0 ? 50000 : 200000))
                long_line.append ("what which https why ");
            var long_text = text (long_line.str);
            for (var j = 0; j < 3; j++) {
                var m2 = new Markdown ();
                var t0 = cpu_time ();
                m2.parse (long_text);
                long_text.count_matches ("zzz");
                took[k] = int64.min (took[k], cpu_time () - t0);
            }
        }
        check ("Markdown and find: a line four times as long takes about four times as long, not sixteen", took[1] < took[0] * 9,
               "%lld µs, then %lld µs".printf (took[0], took[1]));
    }

    // ── Code ──

    Markdown code_of (string file, string contents, out Text t) {
        t = text (contents);
        var md = new Markdown ();
        md.lang = Langs.of_file (file, t.line (0));
        md.parse (t);
        return md;
    }

    /* Each want is "needle=style", looked for in order from the text's start (a needle found
     * again further on is the next one). */
    void code (string name, string file, string contents, string[] wants) {
        Text t;
        var md = code_of (file, contents, out t);
        var bad = "";
        var l = 0;
        var from = 0;
        foreach (var w in wants) {
            var eq = w.last_index_of_char ('=');
            var needle = w.substring (0, eq);
            var at = -1;
            while (l < t.line_count && (at = t.line (l).index_of (needle, from)) < 0) {
                l++;
                from = 0;
            }
            if (at < 0) {
                bad += "(no %s) ".printf (needle);
                break;
            }
            for (var k = 0; k < needle.length; k++) {
                var got = desc (md.style_at (l, at + k));
                if (got != w.substring (eq + 1) && needle[k] != ' ') {
                    bad += "%s is %s, not %s; ".printf (needle, got, w.substring (eq + 1));
                    break;
                }
            }
            from = at + needle.length;
        }
        check ("code: " + name, bad == "", bad);
    }

    void code_reads () {
        code ("CSS: a:hover in a selector isn't a property", "a.css", "a:hover { color: red; }", {"a=plain", "hover=accent", "color=teal"});
        // one reader, then another text with as many lines and an edit of its own
        Text t;
        var md = code_of ("a.vala", "int a;\nint b;", out t);
        var other = text ("// a\n// b");
        other.doc_end ();
        other.type_text ("c");
        md.parse (other);
        check ("code: another text is read whole, not as an edit of the one before",
               style (md, other, 0, "// a") == "comment" && style (md, other, 1, "// bc") == "comment",
               style (md, other, 0, "// a") + " " + style (md, other, 1, "// bc"));
    }

    void code_colours () {
        code ("Python", "a.py", "@cached\ndef hello(name):  # it's here\n    \"\"\"Says\n    it's\"\"\"\n    if name is None:\n        return f\"hi\\n\" + str(4.5e-3)\n    self.x = Thing.LIMIT\n",
              {"@cached=yellow_hi", "def=magenta", "hello=accent", "(=subtle", "name=plain", "# it's here=comment", "\"\"\"Says=green",
               "it's\"\"\"=green", "if=magenta", "None=yellow_hi bold", "return=magenta", "f\"hi=green", "\\n=cyan", "\"=green", "+=cyan", "str=cyan",
               "4.5e-3=yellow_hi", "self=red_hi", ".=overlay", "x=teal", "Thing=yellow"});
        code ("Vala", "a.vala", "#if LINUX\n/* a\n   b */ public class Foo : Object {\n    char c = '\\'';  // don't\n    var x = a / b / c;\n    if (/it's [/\"]/.match (s))\n        puts (\"a\\tb\");\n",
              {"#if=magenta", "/* a=comment", "b */=comment", "public=magenta", "class=magenta", "Foo=yellow", "char=yellow", "'=teal", "\\'=cyan", "'=teal",
               ";=overlay", "// don't=comment", "var=yellow", "/=cyan", "b=plain", "/=cyan", "c=plain", "/it's [/\"]/=cyan", "match=accent", "puts=accent", "\"a=green", "\\t=cyan", "b\"=green"});
        code ("C", "a.c", "#include <stdio.h>\nstatic uint8_t MAX = 0xffU;\nint main (void) { return p->len; }",
              {"#include=magenta", "<stdio.h>=green", "static=magenta", "uint8_t=yellow", "MAX=yellow_hi", "0xffU=yellow_hi", "int=yellow", "main=accent", "return=magenta", "len=teal"});
        code ("Rust", "a.rs", "#[derive(Debug)]\nfn go<'a>(s: &'a str) -> Vec<char> {\n    /* a /* b */ c */ println!(\"{}\", 'x');\n    let r = r#\"say \"hi\"\"#; for i in 0..10 {}\n",
              {"#[derive(Debug)]=yellow_hi", "fn=magenta", "go=accent", "'a=teal", "'a=teal", "str=yellow", "Vec=yellow", "/* a /* b */ c */=comment", "println!=red_hi", "'x'=teal",
               "let=magenta", "r#\"say \"hi\"\"#=green", ";=overlay", "0=yellow_hi", "..=overlay", "10=yellow_hi"});
        code ("Go", "a.go", "func main() {\n\ts := `raw \\ \"\nmore`\n\tfmt.Println(len(s), nil)", {"func=magenta", "main=accent", "`raw \\ \"=green", "more`=green", "Println=accent", "len=cyan", "nil=yellow_hi bold"});
        code ("JavaScript", "a.js", "const re = /[/'\"]+/g, half = a / 2;\nconst s = `hi ${name}\n it's`; // done\nfoo?.bar(x => null)",
              {"const=magenta", "/[/'\"]+/g=cyan", "half=plain", "/=cyan", "2=yellow_hi", "`hi=green", "${name}=fg", "it's`=green", "// done=comment", "bar=accent", "=>=cyan", "null=yellow_hi bold"});
        code ("TypeScript", "a.ts", "interface A { x: string }", {"interface=magenta", "A=yellow", "string=yellow"});
        code ("a shell", "a.sh", "if [[ -n $HOME ]]; then # it's\n  NAME=\"a $x b\" make -j4 \\\n    install | grep 'x$y' && echo ${a#b} 2>&1\nfi\ncat <<'END'\nit's $x\nEND\nls\n",
              {"if=magenta", "$HOME=fg", "then=magenta", "# it's=comment", "NAME=plain", "\"a=green", "$x=fg", "b\"=green", "install=plain", "grep=accent", "'x$y'=green", "echo=cyan", "${a#b}=fg", "fi=magenta",
               "cat=accent", "END=teal", "it's $x=green", "END=teal", "ls=accent"});
        code ("a shell's sums aren't a here-document", "a.sh", "x=$((1 << n))\necho hi", {"echo=cyan"});
        code ("a shell's >&2 is no command, nor what a comment ends with", "a.sh", "echo 1 >&2 x # a \\\nls\nls 2>&1 y >| z", {"echo=cyan", "2=yellow_hi", "x=plain", "ls=accent", "ls=accent", "1=yellow_hi", "y=plain", "z=plain"});
        code ("fish's options after a function's name aren't commands", "a.fish", "function hello --on-event x", {"hello=accent", "--on-event=plain"});
        code ("C's #include, with a comment after it", "a.c", "#include <x.h> // it's\nint x;", {"<x.h>=green", "// it's=comment", "int=yellow"});
        code ("C++'s 1'000", "a.cpp", "x = 1'000'000; if", {"1'000'000=yellow_hi", "if=magenta"});
        code ("Ruby's =begin in a list's code", "a.md", "- a\n\n  ```ruby\n  =begin\n  it's\n  =end\n  nil\n  ```", {"=begin=comment", "it's=comment", "nil=yellow_hi bold"});
        code ("fish", "a.fish", "function hello --on-event x\n  set -gx EDITOR nvim\nend", {"function=magenta", "hello=accent", "set=cyan", "nvim=plain", "end=magenta"});
        code ("SQL, in any case", "a.sql", "select COUNT(*) FROM t WHERE a = 'it''s' -- all\n", {"select=magenta", "COUNT=accent", "FROM=magenta", "WHERE=magenta", "'it''s'=green", "-- all=comment"});
        code ("Lua", "a.lua", "--[[ a\nb ]] local s = [[x\ny]] -- c\nprint(#s)", {"--[[ a=comment", "b ]]=comment", "local=magenta", "[[x=green", "y]]=green", "-- c=comment", "print=cyan"});
        code ("Ruby", "a.rb", "def ok?(x) = x =~ /it's/\n=begin\nit's\n=end\nputs <<~EOS\n  it's\n  EOS\nnil", {"def=magenta", "ok?=accent", "/it's/=cyan", "=begin=comment", "it's=comment", "=end=comment", "puts=cyan", "EOS=teal", "it's=green", "EOS=teal", "nil=yellow_hi bold"});
        code ("JSON", "a.json", "{\"name\": \"x\", \"n\": -1.5, \"ok\": true}", {"\"name\"=teal", ":=overlay", "\"x\"=green", "\"n\"=teal", "1.5=yellow_hi", "true=yellow_hi bold"});
        code ("TOML", "a.toml", "[bar]\nsecond-clock = \"it's\" # why\n\"a b\" = 2026-12-22", {"[bar]=yellow", "second-clock=teal", "==cyan", "\"it's\"=green", "# why=comment", "\"a b\"=teal", "2026=yellow_hi"});
        code ("YAML", "a.yaml", "# c\non:\n  - name: it's a job # why\n    run: |\n      don't: read\n\n      this\n    port: 80\n    ok: true\n    list: [a, \"b\"]",
              {"# c=comment", "on=teal", ":=overlay", "-=cyan", "name=teal", "it's a job=green", "# why=comment", "run=teal", "|=cyan", "don't: read=green", "this=green", "port=teal", "80=yellow_hi", "true=yellow_hi bold", "\"b\"=green"});
        code ("settings", "a.conf", "[Unit]\nDescription=It's fine\nfont_size 11\n; note", {"[Unit]=yellow", "Description=teal", "==cyan", "It's fine=plain", "font_size=teal", "11=yellow_hi", "; note=comment"});
        code ("Make", "Makefile", "all: a.o\n\techo \"it\" # x\nX := $(Y)\n", {"all=accent", "echo=cyan", "\"it\"=green", "# x=comment"});
        code ("HTML, with its style and script", "a.html", "<!-- a\nb --><a href=\"x\n y\">it's &amp;</a>\n<style>\n.a { color: #fff; }\n</style><script>\nlet x = 1; // c\n</script><b>",
              {"<!-- a=comment", "b -->=comment", "<=overlay", "a=accent", "href=yellow", "==cyan", "\"x=green", "y\"=green", ">=overlay", "it's=plain", "&amp;=cyan", "</=overlay", "a=accent", "style=accent",
               ".a=yellow", "color=teal", "#fff=yellow_hi", "style=accent", "script=accent", "let=magenta", "1=yellow_hi", "// c=comment", "script=accent", "b=accent"});
        code ("CSS", "a.css", "@media print {\n  a:hover, .b { margin: 10px; width: min(1em, 2em); }", {"@media=magenta", "hover=accent", ".b=yellow", "margin=teal", "10px=yellow_hi", "min=accent"});
        code ("a diff", "a.patch", "diff --git a b\n@@ -1 +1 @@\n-old\n+new\n same", {"diff --git a b=magenta", "@@ -1 +1 @@=yellow_hi", "-old=red", "+new=green", "same=plain"});
        code ("Lisp", "a.el", "(defun hi (x) ; c\n  (message \"a\" nil))", {"defun=magenta", "; c=comment", "message=accent", "\"a\"=green", "nil=yellow_hi bold"});
        code ("letters beyond ASCII stay whole", "a.py", "naïve = \"日本\\é\" # ü", {"naïve=plain", "\"日本=green", "\\é=cyan", "# ü=comment"});

        // a shell's sums end at their ))
        code ("a shell's line after its sums", "a.sh", "if (( x > (1) )); then ls; fi\n(( DRY )) || return 1\ny=$((a + 1)); ls",
              {"if=magenta", "then=magenta", "ls=accent", "fi=magenta", "return=magenta", "y=plain", "ls=accent"});
        code ("a shell's here-document after its sums", "a.sh", "(( x << 1 )) && cat <<EOF\ndon't\nEOF\nls",
              {"cat=accent", "EOF=teal", "don't=green", "EOF=teal", "ls=accent"});
        code ("a shell's case: a command after the pattern's )", "a.sh", "case $x in\n  -a|--all) return 1 ;;\n  *) ls $(pwd) x ;;\nesac\ny=(\n) z",
              {"case=magenta", "return=magenta", "ls=accent", "pwd=cyan", "x=plain", "esac=magenta", "z=plain"});
        code ("a shell's here-document ends at its mark alone, not indented", "a.sh", "cat <<EOF\n  EOF\n\tEOF\nit's\nEOF\ncat <<-EOF\n  EOF\n\tEOF\nls",
              {"cat=accent", "EOF=teal", "EOF=green", "EOF=green", "it's=green", "EOF=teal", "cat=accent", "EOF=teal", "EOF=green", "EOF=teal", "ls=accent"});
        code ("a shell's here-document with a word of its own kind", "a.sh",
              "cat <<'END-OF-FILE'\nhello\nit's\nEND\nEND-OF-FILE\nls\ncat <<\\EOF\nit's\nEOF\nls\ncat <<A.B >x\nit's\nA.B\nls",
              {"cat=accent", "END-OF-FILE=teal", "hello=green", "it's=green", "END=green", "END-OF-FILE=teal", "ls=accent",
               "cat=accent", "EOF=teal", "it's=green", "EOF=teal", "ls=accent", "cat=accent", "A.B=teal", "it's=green", "A.B=teal", "ls=accent"});
        code ("Perl's documentation, whatever it begins with", "a.pl", "=head2 Don't\n\nit's\n\n=cut\nprint 1;\n=over\nit's\n=cut\nprint 2;",
              {"=head2 Don't=comment", "it's=comment", "=cut=comment", "print=cyan", "1=yellow_hi", "=over=comment", "it's=comment", "=cut=comment", "print=cyan", "2=yellow_hi"});
        code ("Nix's ''$ stays in its string", "a.nix", "x = ''\n  a ''${b} it\n'';\ny = 1;",
              {"''=green", "a=green", "''$=cyan", "{b} it=green", "''=green", "1=yellow_hi"});
        code ("PowerShell's escaped quote", "a.ps1", "\"a`\"b\"\nif", {"\"a=green", "`\"=cyan", "b\"=green", "if=magenta"});
        code ("Batch's REM, in any case", "a.bat", "REM if it's\nrem if\nRemove if", {"REM if it's=comment", "rem if=comment", "Remove=plain", "if=magenta"});
        code ("fish's >| is a pipe, so a command comes after it", "a.fish", "make 2>| less", {"make=accent", "less=accent"});
        code ("fish's '…' has no variables", "a.fish", "echo 'a $x' \"b $x\"", {"'a $x'=green", "\"b=green", "$x=fg"});
        code ("Julia's transpose isn't a character", "a.jl", "x = A' * f(B)' * 'c'; if", {"'=cyan", "*=cyan", "B=yellow", "'=cyan", "'c'=teal", "if=magenta"});
        code ("YAML's apostrophe in a list", "a.yaml", "a: [it's, 'b c', \"d\"]\ne: 1", {"a=teal", "it's=plain", "'b c'=green", "\"d\"=green", "e=teal", "1=yellow_hi"});
        code ("TOML's lists over lines", "a.toml", "a = [\n  [\"b\", 1],\n  [\"c\"] # ]\n]\n[d]", {"a=teal", "[=subtle", "[=subtle", "\"b\"=green", "1=yellow_hi", "\"c\"=green", "# ]=comment", "]=subtle", "[d]=yellow"});
        code ("Perl's s/…/…/", "a.pl", "$x =~ s/\"/\\\\\"/g; if ($y =~ s/[\\/]/[/) {}\nmy", {"/\"/\\\\\"/g=cyan", "if=magenta", "/[\\/]/[/=cyan", "my=magenta"});
        code ("ERB is a page", "a.erb", "<p>Don't</p>\n<% x %>\n<b>", {"p=accent", "Don't=plain", "p=accent", "b=accent"});
        code ("a page with PHP in it", "a.php", "<p>Don't</p>\n<a href=\"<?= $x ?>/y\" id=\"<?php if ($a): // it's ?>z\">\n<?php\necho '?>'; /* a\n?> */ if (1) ?><b>it's",
              {"p=accent", "Don't=plain", "<?==magenta", "$x=fg", "?>=magenta", "/y\"=green", "id=yellow", "<?php=magenta", "if=magenta", "// it's =comment", "?>=magenta",
               "z\"=green", "<?php=magenta", "echo=magenta", "'?>'=green", "/* a=comment", "?> */=comment", "if=magenta", "?>=magenta", "b=accent", "it's=plain"});

        // which file is which language
        string[,] files = {{"/x/a.PY", "", "Python"}, {"/x/kitty.conf.tmpl", "", "Settings"}, {"/x/Makefile", "", "Make"}, {"/x/run", "#!/usr/bin/env -S python3.12 -I", "Python"},
                           {"/x/run", "#!/bin/bash", "Shell"}, {"/x/run", "#!/usr/bin/php", "PHP page"}, {"/x/run", "words", "-"}, {"/x/a.md", "", "-"}, {"/x/a.txt", "", "-"}, {"/x/python", "", "-"}, {"/x/.bashrc", "", "Shell"}};
        var bad = "";
        for (var i = 0; i < files.length[0]; i++) {
            var l = Langs.of_file (files[i, 0], files[i, 1]);
            if ((l == null ? "-" : l.name) != files[i, 2])
                bad += "%s is %s; ".printf (files[i, 0], l == null ? "-" : l.name);
        }
        check ("code: a file's name, its ending or its #! line gives its language; Markdown and text have none", bad == "", bad);

        // in a note
        Text t;
        var md = md_of ("```python\ndef f(): # x\n    '''a\n```\n# Head\n```{.js}\nlet a\n```\n```nothing\nlet a\n```\n```\nlet a\n```", out t);
        var got = "%s|%s|%s|%s|%s|%s|%s".printf (style (md, t, 1, "def"), style (md, t, 1, "# x"), style (md, t, 3, "```"), style (md, t, 4, "Head"),
                                                 style (md, t, 6, "let"), style (md, t, 9, "let"), style (md, t, 12, "let"));
        check ("code: a code block has its language's colours, up to its fence; with no language Notes knows it's plain",
               got == "magenta|comment|fg|accent bold|magenta|fg|fg" && md.in_code (1), got);
        md = md_of ("- item\n\n  ```yaml\n  a: |\n    b\n  c: 1\n  ```\n\n> ```sh\n> ls # x\n> ```", out t);
        got = "%s|%s|%s|%s|%s|%s".printf (style (md, t, 3, "a"), style (md, t, 4, "b"), style (md, t, 5, "c"), style (md, t, 9, ">"), style (md, t, 9, "ls"), style (md, t, 9, "# x"));
        check ("code: a code block in a list item and in a quote too", got == "teal|green|teal|cyan|accent|comment", got);
        md = code_of ("a.py", "# not a heading\n- a", out t);
        check ("code: a file of code has no Markdown in it, and Enter carries no list on", style (md, t, 0, "#") == "comment" && md.heading (0) == 0 && md.in_code (1));

        // every language: any text at all, edited anywhere, reads as a whole new read does
        const string[] PIECES = {"\n", "\n\n", "\"", "'", "`", "\"\"\"", "'''", "/*", "*/", "//", "#", "--", "--[[", "]]", "[[", "<!--", "-->", "<script>", "</script>", "<style ", "<a b=\"", ">", "<<END\n", "END\n",
                                 "<<", "${", "}", "$(", ")", "$", "\\", "\\\n", "{", "(", "[", "|\n", "a: |\n", "  ", "\t", "key: ", "x = 1", "- ", "r#\"", "'a", "#[", "@x", "/", "é", "日", "\\é", "if ", "word ", "0x1.e+", "..", "{-", "-}",
                                 "=begin\n", "=end\n", "$ ls\n", "+a\n", "@@", "&amp;", "!", "=", ":", "function f", "%", ";", "<?php ", "<?= ", "?>", "((", "))", "]"};
        var rng = new Rand.with_seed (20261222);
        bad = "";
        var edits = 0;
        var every = Langs.all ();
        foreach (unowned Lang l in every.data) {
            var doc = new Text ();
            doc.load ("a\nb\nc\n");
            var kept = new Markdown ();
            kept.lang = l;
            kept.parse (doc);
            for (var k = 0; k < 250 && bad == ""; k++) {
                var at = rng.int_range (0, doc.line_count);
                var col = doc.line (at).length == 0 ? 0 : rng.int_range (0, doc.line (at).length + 1);
                while (col > 0 && col < doc.line (at).length && (doc.line (at)[col] & 0xC0) == 0x80)
                    col--;
                doc.move_to (Pos (at, col));
                if (rng.int_range (0, 10) < 7) {
                    doc.type_text (PIECES[rng.int_range (0, PIECES.length)]);
                } else if (rng.int_range (0, 3) > 0) {
                    for (var j = rng.int_range (1, 9); j > 0; j--)
                        doc.right (true);
                    doc.backspace ();
                } else {
                    doc.undo ();
                }
                kept.parse (doc);
                var whole = new Markdown ();
                whole.lang = l;
                whole.parse (doc);
                if (all_styles (kept, doc) != all_styles (whole, doc))
                    bad = "%s, after %d edits: %s".printf (l.name, k + 1, first_difference (all_styles (kept, doc), all_styles (whole, doc)));
                for (var i = 0; i < doc.line_count && bad == ""; i++)
                    foreach (var sp in kept.spans (i))
                        if (sp.start >= sp.end || sp.end > doc.line (i).length || (doc.line (i)[sp.start] & 0xC0) == 0x80
                            || (doc.line (i)[sp.end] & 0xC0) == 0x80)
                            bad = "%s: a style ends inside a letter or past the line %s".printf (l.name, show (doc.line (i)));
                edits++;
            }
        }
        check ("code: in every language, read again around an edit gives what a whole new read gives (%d languages)".printf (every.length),
               bad == "" && every.length > 40 && edits == every.length * 250, bad);

        // its time goes with the length, whatever the line is made of
        var slow = "";
        foreach (unowned Lang l in every.data)
            foreach (var piece in new string[] {"word a(1) ", "\"a\" '", "${", "/[ =", "<<A ", "<a b=", "r#\"", "a:b ", "{- ", "$(", "'", "<?= $x ?>", "</", "a)"}) {
                int64[] took = {int64.MAX, int64.MAX};
                for (var k = 0; k < 2; k++) {
                    var b = new StringBuilder ();
                    while (b.len < (k == 0 ? 5000 : 20000))
                        b.append (piece);
                    var one = text (b.str);
                    for (var j = 0; j < 2; j++) {
                        var m2 = new Markdown ();
                        m2.lang = l;
                        var t0 = cpu_time ();
                        m2.parse (one);
                        took[k] = int64.min (took[k], cpu_time () - t0);
                    }
                }
                if (took[1] > 3000 && took[1] > took[0] * 10)
                    slow += "%s %s: %lld µs, then %lld µs; ".printf (l.name, show (piece), took[0], took[1]);
            }
        check ("code: a line four times as long takes about four times as long, in every language", slow == "", slow);

        // the whole of a program on one line, as a minified script is
        slow = "";
        foreach (var file in new string[] {"a.js", "a.sh", "a.html", "a.php"}) {
            int64[] took = {int64.MAX, int64.MAX};
            for (var k = 0; k < 2; k++) {
                var b = new StringBuilder (file == "a.html" ? "<script>" : file == "a.php" ? "<?php " : "");
                while (b.len < (k == 0 ? 200000 : 800000))
                    b.append ("word </a(1) ");
                for (var j = 0; j < 2; j++) {
                    var t0 = cpu_time ();
                    code_of (file, b.str, out t);
                    took[k] = int64.min (took[k], cpu_time () - t0);
                }
            }
            if (took[1] > took[0] * 9)
                slow += "%s: %lld µs, then %lld µs; ".printf (file, took[0], took[1]);
        }
        check ("code: so does a line of 800 000 bytes", slow == "", slow);
    }

    /* highlights.lua's style for group: its roles and attributes, links followed. */
    string? lua_style (string lua, string group, int depth = 0) {
        var key = group.has_prefix ("@") ? "[\"" + group + "\"] = {" : "    " + group + " = {";
        var at = lua.index_of ("\n" + (group.has_prefix ("@") ? "    " : "") + key);
        if (at < 0 || depth > 5)
            return null;
        var start = lua.index_of ("{", at);
        var end = lua.index_of ("}", start);
        var body = lua.substring (start + 1, end - start - 1).strip ();
        MatchInfo m;
        if (/link = "([^"]+)"/.match (body, 0, out m))
            return lua_style (lua, m.fetch (1), depth + 1);
        var parts = "plain";
        if (/fg = c\.(\w+)/.match (body, 0, out m))
            parts = m.fetch (1);
        if ("bold = true" in body)
            parts += " bold";
        if ("underline = true" in body)
            parts += " underline";
        if ("strikethrough = true" in body)
            parts += " strike";
        if (/bg = c\.(\w+)/.match (body, 0, out m))
            parts += " on " + m.fetch (1);
        return parts;
    }

    /* Every line's styles and kind, as one string: two reads compared whole. */
    string all_styles (Markdown md, Text t) {
        var b = new StringBuilder ();
        for (var l = 0; l < t.line_count; l++) {
            b.append_printf ("%d:%d:%d:%s|", l, (int) md.kind (l), md.heading (l), md.in_code (l).to_string ());
            foreach (var sp in md.spans (l))
                b.append_printf ("%d-%d %s,", sp.start, sp.end, desc (sp.style));
            b.append_c ('\n');
        }
        return b.str;
    }

    string all_rows (Layout lay) {
        var b = new StringBuilder ();
        for (var r = 0; r < lay.row_count; r++) {
            var row = lay.row (r);
            b.append_printf ("%d:%d-%d ", row.line, row.start, row.end);
        }
        return b.str;
    }

    /* After an edit, Markdown reads again only around it and Layout wraps only the lines
     * it changed, by Text.changes_since: edit by edit, at random places in text that has
     * every kind of block, what they give must be a whole new read's and wrap's, and the
     * lines changes_since says are as they were must be. */
    void markdown_edits () {
        const string[] PIECES = {"\n", "\n\n", "# ", "## Heading\n", "```\n", "```sh\n", "~~~\n", "    ", "- ", "1. ",
                                 "> ", ">> ", "**", "*", "`", "~~", "[a](http://x.org)", "| a | b |\n", "|---|---|\n",
                                 "===\n", "---\n", "- [x] ", "text ", "word\n", "  - ", "\\*", "<", "_", "***\n"};
        var base_text = "# Title\n\nA paragraph with **strong\nover lines** and `code`.\n\n- one\n- two\n  - deeper\n\n"
                        + "> quote\nlazy line\n\n```sh\n# not a heading\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n"
                        + "Setext\n===\n\n1. first\n2. second\n\n~~gone~~ [link](https://x.org)\n";
        var rng = new Rand.with_seed (20261219);
        var t = new Text ();
        t.load (base_text + base_text);
        var md = new Markdown ();
        md.parse (t);
        var lay = new Layout (t, 24);
        lay.row_count.to_string ();
        var bad = "";
        var bad_rows = "";
        var bad_told = "";
        var told = 0;
        var edits = 0;
        for (var k = 0; k < 3000 && bad == "" && bad_rows == "" && bad_told == ""; k++) {
            var serial = t.content_serial;
            var was = new string[t.line_count];
            for (var i = 0; i < was.length; i++)
                was[i] = t.line (i);
            var l = rng.int_range (0, t.line_count);
            var col = t.line (l).length == 0 ? 0 : rng.int_range (0, t.line (l).length + 1);
            while (col > 0 && col < t.line (l).length && (t.line (l)[col] & 0xC0) == 0x80)
                col--;
            t.move_to (Pos (l, col));
            var what = rng.int_range (0, 10);
            string done;
            if (what < 6) {
                var piece = PIECES[rng.int_range (0, PIECES.length)];
                t.type_text (piece);
                done = "typed %s at %d:%d".printf (show (piece), l, col);
            } else if (what < 9) {
                var n = rng.int_range (1, 12);
                for (var j = 0; j < n; j++)
                    t.right (true);
                t.backspace ();
                done = "removed %d at %d:%d".printf (n, l, col);
            } else {
                t.undo ();
                done = "undid";
            }
            var loaded = t.line_count > 400;
            if (loaded)   // kept small enough to read again 3,000 times
                t.load (base_text);
            int first, same_end;
            var can = t.changes_since (serial, out first, out same_end);
            if (can == loaded) {
                bad_told = "after %s, changes_since said %s".printf (done, can.to_string ());
            } else if (can) {
                told++;
                for (var i = 0; i < first && bad_told == ""; i++)
                    if (i >= was.length || t.line (i) != was[i])
                        bad_told = "after %s, line %d changed, before the first it told (%d)".printf (done, i, first);
                for (var i = 1; i <= same_end && bad_told == ""; i++)
                    if (t.line (t.line_count - i) != was[was.length - i])
                        bad_told = "after %s, line %d from the end changed, told as it was".printf (done, i);
            }
            md.parse (t);
            var fresh_lay = new Layout (t, 24);
            if (all_rows (lay) != all_rows (fresh_lay))
                bad_rows = "after %d edits, %s: %s".printf (k + 1, done, first_difference (all_rows (lay).replace (" ", "\n"),
                                                                                           all_rows (fresh_lay).replace (" ", "\n")));
            var fresh = new Markdown ();
            fresh.parse (t);
            var got = all_styles (md, t);
            var want = all_styles (fresh, t);
            if (got != want)
                bad = "after %d edits, %s: %s".printf (k + 1, done, first_difference (got, want));
            edits++;
        }
        check ("Markdown: read again around an edit, it gives what a whole new read gives (3,000 random edits)",
               bad == "" && edits == 3000, bad);
        check ("wrap: after an edit only its lines wrap again, and the rows are a whole new wrap's", bad_rows == "" && edits == 3000,
               bad_rows);
        check ("text: changes_since tells which lines an edit can have changed (and can't tell across a load)",
               bad_told == "" && told > 2500, "%s (%d told)".printf (bad_told, told));
        several_edits (base_text, PIECES);
        // front matter: what's read hangs on a line far below, so all is read again
        t.load ("---\ntitle: x\n# not a heading\n");
        md.parse (t);
        t.doc_end ();
        t.type_text ("\n---\n# heading");
        md.parse (t);
        var fresh = new Markdown ();
        fresh.parse (t);
        check ("Markdown: front matter closed far below is read again whole", all_styles (md, t) == all_styles (fresh, t)
               && md.kind (2) == LineKind.FRONT_MATTER && md.heading (4) == 1, all_styles (md, t));
    }

    /* The same, with several edits between two looks, and now and then more than Text
     * keeps count of: it can't tell then, and all is read again. */
    void several_edits (string base_text, string[] pieces) {
        var rng = new Rand.with_seed (20261222);
        var t = new Text ();
        t.load (base_text + base_text);
        var md = new Markdown ();
        md.parse (t);
        var lay = new Layout (t, 24);
        lay.row_count.to_string ();
        var bad = "";
        var told = 0;
        var untold = 0;
        for (var k = 0; k < 400 && bad == ""; k++) {
            if (t.line_count > 400) {
                t.load (base_text);
                md.parse (t);
                lay.row_count.to_string ();
            }
            var serial = t.content_serial;
            var was = new string[t.line_count];
            for (var i = 0; i < was.length; i++)
                was[i] = t.line (i);
            var many = k % 100 == 99;
            for (var n = many ? 1100 : rng.int_range (2, 7); n > 0; n--) {
                var l = rng.int_range (0, t.line_count);
                t.move_to (Pos (l, rng.int_range (0, t.line (l).length + 1)));
                if (many) {
                    t.type_text ("x");
                } else if (rng.int_range (0, 10) < 6) {
                    t.type_text (pieces[rng.int_range (0, pieces.length)]);
                } else {
                    for (var j = rng.int_range (1, 12); j > 0; j--)
                        t.right (true);
                    t.backspace ();
                }
            }
            int first, same_end;
            var can = t.changes_since (serial, out first, out same_end);
            if (can == many)
                bad = "round %d: changes_since said %s".printf (k, can.to_string ());
            if (can)
                told++;
            else
                untold++;
            for (var i = 0; can && i < first && bad == ""; i++)
                if (i >= was.length || t.line (i) != was[i])
                    bad = "round %d: line %d changed, before the first it told (%d)".printf (k, i, first);
            for (var i = 1; can && i <= same_end && bad == ""; i++)
                if (i > was.length || t.line (t.line_count - i) != was[was.length - i])
                    bad = "round %d: line %d from the end changed, told as it was".printf (k, i);
            md.parse (t);
            var fresh = new Markdown ();
            fresh.parse (t);
            if (bad == "" && all_styles (md, t) != all_styles (fresh, t))
                bad = "round %d: %s".printf (k, first_difference (all_styles (md, t), all_styles (fresh, t)));
            if (bad == "" && all_rows (lay) != all_rows (new Layout (t, 24)))
                bad = "round %d: the rows aren't a whole new wrap's".printf (k);
        }
        check ("text: after several edits, or more than it keeps count of, colours and rows are a whole new read's",
               bad == "" && told == 396 && untold == 4, "%s (%d told, %d not)".printf (bad, told, untold));
    }

    string first_difference (string a, string b) {
        var la = a.split ("\n");
        var lb = b.split ("\n");
        for (var i = 0; i < int.max (la.length, lb.length); i++) {
            var x = i < la.length ? la[i] : "(none)";
            var y = i < lb.length ? lb[i] : "(none)";
            if (x != y)
                return "%s, not %s".printf (x, y);
        }
        return "";
    }

    void neovim (string tree) {
        string lua;
        var path = Path.build_filename (tree, "nvim", "lua", "hyppuccin", "highlights.lua");
        try {
            FileUtils.get_contents (path, out lua);
        } catch (FileError e) {
            check ("Markdown: its colours are hyppuccin's Neovim's (highlights.lua)", false, e.message);
            return;
        }
        var bad = "";
        foreach (var g in GROUPS) {
            var want = lua_style (lua, g);
            var got = desc (Markdown.group (g));
            if (want != got)
                bad += "%s: %s, Neovim %s; ".printf (g, got, want ?? "(not found)");
        }
        check ("Markdown: every colour is hyppuccin's Neovim's, group by group (highlights.lua)", bad == "", bad);
    }

    // ── Store ──

    string tmp;

    void write (string path, string contents) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, contents);
        } catch (FileError e) {
            check ("store: a file for a check is written", false, e.message);
        }
    }

    string slurp (string path) {
        string s;
        try {
            FileUtils.get_contents (path, out s);
        } catch (FileError e) {
            return "(" + e.message + ")";
        }
        return s;
    }

    void set_time (string path, int64 seconds, long nsec = 0) {
        Posix.timespec[] times = {Posix.timespec () {tv_sec = (time_t) seconds, tv_nsec = nsec},
                                  Posix.timespec () {tv_sec = (time_t) seconds, tv_nsec = nsec}};
        Posix.utimensat (Posix.AT_FDCWD, path, times);
    }

    /* contents written into the file itself (its inode stays), as some programs save. */
    void write_in_place (string path, string contents) {
        var fd = Posix.open (path, Posix.O_WRONLY | Posix.O_TRUNC);
        Posix.write (fd, contents, contents.length);
        Posix.close (fd);
    }

    /* How many files this program has open. */
    int open_files () {
        var n = 0;
        try {
            var d = Dir.open ("/proc/self/fd");
            while (d.read_name () != null)
                n++;
        } catch (FileError e) {
        }
        return n;
    }

    string names (GenericArray<Note> notes) {
        string[] n = {};
        foreach (var note in notes.data)
            n += note.name;
        return string.joinv (",", n);
    }

    void store () throws Error {
        var root = Path.build_filename (tmp, "root");
        write (Path.build_filename (root, "rice.toml"), "[notes]\nfolder = \"$NOTES_CHECK/my notes\"\n");
        Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
        Environment.set_variable ("NOTES_CHECK", tmp, true);
        var s = Store.from_settings ();
        check ("store: the notes folder is the one rice.toml names ([notes] folder), $VARIABLES filled in",
               s.folder == Path.build_filename (tmp, "my notes"), s.folder);
        write (Path.build_filename (root, "rice.toml"), "[notes]\nfolder = \"\"\n");
        var d = Store.from_settings ();
        check ("store: unset, it's ~/Notes", d.folder == Path.build_filename (tmp, "home", "Notes"), d.folder);
        write (Path.build_filename (root, "rice.toml"), "[notes]\nfolder = nope\n");
        var threw = false;
        try {
            Store.from_settings ();
        } catch (Error e) {
            threw = true;
        }
        check ("store: a rice.toml that doesn't read is an error, not a guess", threw);

        var dir = s.folder;
        write (dir + "/Groceries.md", "# Groceries\n\n- milk\n- Bread\n");
        write (dir + "/work/Plan.md", "Call Bob about the bread\nthen lunch\n");
        write (dir + "/Straße.md", "intro line\n## Weg\n");
        write (dir + "/.hidden.md", "# hidden\n");
        write (dir + "/.git/inside.md", "# hidden too\n");
        write (dir + "/work/.trash/x.md", "# hidden\n");
        write (dir + "/not a note.txt", "text\n");
        write (dir + "/code.md", "```\n# not a title\n```\nreal first\n");
        set_time (dir + "/Groceries.md", 1700000000);
        set_time (dir + "/work/Plan.md", 1700000300);
        set_time (dir + "/Straße.md", 1700000100);
        set_time (dir + "/code.md", 1700000200);
        var notes = s.list ();
        check ("store: the notes, newest first, subfolders in, hidden files and folders and other files out",
               names (notes) == "work/Plan,code,Straße,Groceries", names (notes));
        check ("store: a note's time is when it last changed", notes[3].mtime == (int64) 1700000000 * 1000000000
               && notes[3].modified ().to_unix () == 1700000000, "%lld".printf (notes[3].mtime));

        var found = s.search ("BREAD");
        var f1 = "";
        foreach (var f in found.data)
            f1 += "%s:%d:%s|".printf (f.note.name, f.line, f.text);
        check ("store: a search finds the words whatever the case, with the first line that has them",
               f1 == "work/Plan:0:Call Bob about the bread|Groceries:3:- Bread|", f1);
        found = s.search (" ");
        check ("store: a search for nothing finds every note, at no line of it",
               found.length == notes.length && found[0].line == -1 && found[0].text == "",
               "%d, %d %s".printf (found.length, found[0].line, found[0].text));
        var folder_said = "";
        try {
            Stamp st;
            s.read (dir + "/work", out st);
        } catch (StoreError e) {
            folder_said = e.message;
        }
        check ("store: a folder can't be read as a note, and it says so", folder_said.has_prefix ("Couldn't read "), folder_said);
        var open_before = open_files ();
        for (var i = 0; i < 20; i++) {
            Stamp st;
            s.read (dir + "/Groceries.md", out st);
        }
        check ("store: a note read is closed again", open_files () == open_before, "%d, then %d".printf (open_before, open_files ()));
        found = s.search ("bread milk");
        check ("store: every word of a search must be there", found.length == 1 && found[0].note.name == "Groceries"
               && found[0].line == 2, "%d".printf (found.length));
        found = s.search ("STRASSE");
        check ("store: a search finds a note by its name (case folded: ß is ss)", found.length == 1 && found[0].line == -1,
               "%d".printf (found.length));
        found = s.search ("plan lunch");
        check ("store: the name and the text together hold the words", found.length == 1 && found[0].text == "then lunch",
               "%d".printf (found.length));

        var made = s.create ("Shopping list");
        check ("store: a note made from a name is a .md file with the person's words", made.path == dir + "/Shopping list.md"
               && FileUtils.test (made.path, FileTest.IS_REGULAR) && slurp (made.path) == "", made.path);
        write (made.path, "keep me\n");
        var again = s.create ("Shopping list.md");
        check ("store: a name that's there opens that note (a .md on the end is fine)",
               again.path == made.path && slurp (made.path) == "keep me\n", again.path);
        var same = s.create ("groceries");
        check ("store: whatever the case of the name, an existing note opens", same.path == dir + "/Groceries.md", same.path);
        var sub = s.create ("work/Plan");
        check ("store: a note in a subfolder opens by its name", sub.path == dir + "/work/Plan.md", sub.path);
        string[] wrong = {"a/b", ".secret", "  ", ""};
        var refused = "";
        foreach (var w in wrong) {
            try {
                s.create (w);
                refused += show (w) + " made; ";
            } catch (StoreError e) {
                if (!(e is StoreError.NAME) || !e.message.has_suffix ("."))
                    refused += show (w) + ": " + e.message + "; ";
            }
        }
        check ("store: a name with a /, a starting dot or none is refused, saying why", refused == "", refused);

        // reading and saving
        var path = dir + "/Groceries.md";
        Stamp st;
        var body = s.read (path, out st);
        Posix.chmod (path, 0640);
        st = Store.stamp (path);
        var st2 = s.save (path, body + "- eggs\n", st);
        Posix.Stat ps;
        Posix.stat (path, out ps);
        var leftovers = "";
        try {
            var dh = Dir.open (dir);
            string? e;
            while ((e = dh.read_name ()) != null)
                if (e.has_prefix (".Groceries"))
                    leftovers += e + " ";
        } catch (FileError e) {
        }
        check ("store: a save replaces the note in one step (a new file renamed over it), keeps its permissions, leaves no temp file",
               slurp (path) == body + "- eggs\n" && st2.inode != st.inode && (ps.st_mode & 0777) == 0640 && leftovers == ""
               && !s.changed_on_disk (path, st2), "%o %s inode %llu → %llu".printf ((uint) (ps.st_mode & 0777), leftovers,
                                                                                  st.inode, st2.inode));

        write (dir + "/real.md", "real\n");
        FileUtils.symlink ("real.md", dir + "/link.md");
        s.save (dir + "/link.md", "through the link\n");
        check ("store: saving a note that's a link saves its file, and it stays a link",
               FileUtils.test (dir + "/link.md", FileTest.IS_SYMLINK) && slurp (dir + "/real.md") == "through the link\n");

        Thread.usleep (30000);   // file times move on a clock tick (a few ms)
        write_in_place (path, slurp (path).replace ("milk", "MILK"));   // same size, same file
        var noticed = s.changed_on_disk (path, st2);
        var refused_save = false;
        try {
            s.save (path, "mine\n", st2);
        } catch (StoreError e) {
            refused_save = e is StoreError.CHANGED;
        }
        check ("store: a change on disk by someone else is noticed (same size), and a save over it refused",
               noticed && refused_save && "MILK" in slurp (path), "%s %s".printf (noticed.to_string (), refused_save.to_string ()));

        var st3 = Store.stamp (path);
        write (dir + "/.swap", slurp (path).replace ("MILK", "milk"));
        FileUtils.rename (dir + "/.swap", path);
        set_time (path, st3.mtime / 1000000000, (long) (st3.mtime % 1000000000));
        check ("store: a note replaced by another program's save is noticed (same size and time)", s.changed_on_disk (path, st3));

        write (dir + "/latin1.md", "caf\xe9\n");
        write (dir + "/nul.md", "a");
        var fd = Posix.open (dir + "/nul.md", Posix.O_WRONLY | Posix.O_APPEND);
        Posix.write (fd, "\0b", 2);
        Posix.close (fd);
        var kinds = "";
        foreach (var name in new string[] {"latin1.md", "nul.md"}) {
            try {
                s.read (dir + "/" + name, out st);
                kinds += name + " read; ";
            } catch (StoreError e) {
                if (!(e is StoreError.NOT_TEXT))
                    kinds += name + ": " + e.message + "; ";
            }
        }
        check ("store: a file that isn't UTF-8 text is refused, so it's never changed", kinds == "", kinds);
        Posix.mkfifo (dir + "/pipe", 0600);
        var pipe = "";
        foreach (var name in new string[] {dir + "/pipe", "/dev/zero"})
            try {
                s.read (name, out st);
                pipe += name + " read; ";
            } catch (StoreError e) {
                if (!(e is StoreError.NOT_TEXT))
                    pipe += e.message;
            }
        FileUtils.unlink (dir + "/pipe");
        check ("store: a pipe or a device is refused at once", pipe == "", pipe);

        if (Posix.getuid () != 0) {
            var ro = Path.build_filename (tmp, "read-only");
            DirUtils.create_with_parents (ro, 0755);
            write (ro + "/n.md", "x\n");
            Posix.chmod (ro, 0555);
            var said = "";
            try {
                new Store (ro).save (ro + "/n.md", "y\n");
            } catch (StoreError e) {
                said = e.message;
            }
            Posix.chmod (ro, 0755);
            check ("store: a save that fails says what happened and why", said == "Couldn't save n.md (permission denied).", said);
        } else {
            stdout.puts ("# as root, permissions stop nothing: the check of a save that fails is skipped\n");
        }

        // a link whose file isn't there: it stays a link, and its file is made
        FileUtils.symlink ("gone/target.md", dir + "/dangling.md");
        s.save (dir + "/dangling.md", "through\n", Store.stamp (dir + "/dangling.md"));
        check ("store: saving through a link whose file is gone makes the file, and it stays a link",
               FileUtils.test (dir + "/dangling.md", FileTest.IS_SYMLINK) && slurp (dir + "/gone/target.md") == "through\n");
        FileUtils.symlink ("linked.md", dir + "/Dangling too.md");
        var linked = "";
        try {
            linked = s.create ("Dangling too").path;
        } catch (StoreError e) {
            linked = e.message;
        }
        check ("store: a note's name that is such a link opens, its file made", linked == dir + "/Dangling too.md"
               && FileUtils.test (dir + "/linked.md", FileTest.IS_REGULAR), linked);

        // permissions: a new file's by the umask, a removed one's as they were
        var mask = Posix.umask (0027);
        s.save (dir + "/fresh.md", "new\n", Store.stamp (dir + "/fresh.md"));
        Posix.umask (mask);
        Posix.stat (dir + "/fresh.md", out ps);
        var fresh_mode = ps.st_mode & 0777;
        Posix.chmod (dir + "/fresh.md", 0604);
        var known = Store.stamp (dir + "/fresh.md");
        FileUtils.unlink (dir + "/fresh.md");
        known.exists = false;
        s.save (dir + "/fresh.md", "back\n", known);
        Posix.stat (dir + "/fresh.md", out ps);
        check ("store: a new file gets the permissions any new file does, one brought back those it had",
               fresh_mode == 0640 && (ps.st_mode & 0777) == 0604, "%o %o".printf ((uint) fresh_mode, (uint) (ps.st_mode & 0777)));

        // names: three alike, a long one, one that isn't UTF-8
        foreach (var n in new string[] {"trio", "Trio", "TRIO"})
            write (dir + "/" + n + ".md", n + "\n");
        var trio = s.create ("tRIO").path;
        check ("store: with several notes alike but for their case, none of them is opened for another", trio == dir + "/tRIO.md", trio);
        var longest = string.nfill (232, 'n');
        var longs = "";
        try {
            var n = s.create (longest);
            s.save (n.path, "text\n", Store.stamp (n.path));
            s.copy (n.path, dir + "/" + longest + " (changed elsewhere).md");
            s.restore (s.remove (n.path));
        } catch (StoreError e) {
            longs = e.message;
        }
        var too_long = "";
        try {
            s.create (longest + "n");
        } catch (StoreError e) {
            too_long = e.message;
        }
        check ("store: a new note's name is only as long as saving it, removing it and keeping both allow",
               longs == "" && too_long == "That name is too long for a file. Make it shorter.", longs + " / " + too_long);
        if (Posix.getuid () != 0) {
            var shut = Path.build_filename (tmp, "shut");
            DirUtils.create_with_parents (shut, 0555);
            var why = "";
            try {
                new Store (shut).create ("New");
            } catch (StoreError e) {
                why = e.message;
            }
            FileUtils.chmod (shut, 0755);
            check ("store: a note that can't be made says why", why.has_suffix ("New.md (permission denied)."), why);
        }
        var field = new Field ();
        field.set_value ("caf\xe9\n.txt");
        check ("field: a name that isn't UTF-8 shows U+FFFD, on one line", field.value == "caf\uFFFD .txt", show (field.value));

        write (dir + "/caf\xe9.md", "odd one\n");
        var odd = s.search ("odd one");
        check ("store: a note whose name isn't UTF-8 is listed with U+FFFD, and opens by its own path",
               odd.length == 1 && odd[0].note.name == "caf\uFFFD" && slurp (odd[0].note.path) == "odd one\n",
               odd.length > 0 ? show (odd[0].note.name.make_valid ()) : "none");
        FileUtils.unlink (dir + "/caf\xe9.md");

        write (dir + "/Recettes.md", "p\xe2te\n");   // Latin-1
        odd = s.search ("recettes");
        check ("store: a note that isn't UTF-8 text is still found by its name", odd.length == 1 && odd[0].note.name == "Recettes"
               && s.search ("te").length >= 1, "%d".printf (odd.length));
        FileUtils.unlink (dir + "/Recettes.md");

        // removing and putting back
        var plan = dir + "/work/Plan.md";
        var plan_time = Store.stamp (plan).mtime;
        var removed = s.remove (plan);
        var trash = Path.build_filename (tmp, "data", "Trash");
        var info = slurp (removed.item.info);
        check ("store: a removed note leaves the list for the Trash (with its .trashinfo)",
               !FileUtils.test (plan, FileTest.EXISTS) && !("work/Plan" in names (s.list ()))
               && removed.item.trashed == trash + "/files/Plan.md" && ("Path=" + Uri.escape_string (plan, "/", false)) in info,
               removed.item.trashed + " " + show (info));
        var back = s.restore (removed);
        check ("store: Undo puts a removed note back, with its text and its time",
               back.path == plan && slurp (plan) == "Call Bob about the bread\nthen lunch\n" && Store.stamp (plan).mtime == plan_time
               && !FileUtils.test (removed.item.info, FileTest.EXISTS) && ("work/Plan" in names (s.list ())),
               "%lld %lld".printf (Store.stamp (plan).mtime, plan_time));

        write (dir + "/Plan.md", "another Plan\n");
        var r1 = s.remove (plan);
        var r2 = s.remove (dir + "/Plan.md");
        check ("store: two removed notes with one name each keep their own place in the Trash",
               r1.item.trashed != r2.item.trashed && r1.in_trash && r2.in_trash,
               r1.item.trashed + " " + r2.item.trashed);
        write (plan, "new note, same name\n");
        var taken = false;
        try {
            s.restore (r1);
        } catch (StoreError e) {
            taken = e is StoreError.TAKEN;
        }
        check ("store: Undo with another note in its place now leaves both: the new one, and the old one in the Trash",
               taken && slurp (plan) == "new note, same name\n" && r1.in_trash);
        s.restore (r2);

        // watching
        s.watch ();
        var heard = 0;
        s.changed.connect (() => {
            heard++;
        });
        write (dir + "/work/Outside.md", "from another program\n");
        var end = get_monotonic_time () + 3 * TimeSpan.SECOND;
        while (heard == 0 && get_monotonic_time () < end)
            if (!MainContext.default ().iteration (false))
                Thread.usleep (5000);
        s.unwatch ();
        check ("store: a note made or changed by another program is heard", heard > 0);

        // a folder that's moved in, with one in it, then renamed: what's written there later is heard
        DirUtils.create_with_parents (tmp + "/moved in/deep", 0755);
        s.watch ();
        string[] deaf = {};
        FileUtils.rename (tmp + "/moved in", dir + "/came");
        foreach (var where in new string[] {"/came/deep/A.md", "/other name/B.md", "/p/q/C.md"}) {
            if (where.has_prefix ("/other"))
                FileUtils.rename (dir + "/came", dir + "/other name");
            if (where.has_prefix ("/p"))
                DirUtils.create_with_parents (dir + "/p/q", 0755);
            end = get_monotonic_time () + 300 * TimeSpan.MILLISECOND;   // the move itself is heard and told
            while (get_monotonic_time () < end)
                if (!MainContext.default ().iteration (false))
                    Thread.usleep (1000);
            heard = 0;
            write (dir + where, "later\n");
            end = get_monotonic_time () + 3 * TimeSpan.SECOND;
            while (heard == 0 && get_monotonic_time () < end)
                if (!MainContext.default ().iteration (false))
                    Thread.usleep (1000);
            if (heard == 0)
                deaf += where;
        }
        s.unwatch ();
        check ("store: a note in a folder that was moved in, renamed or made with one in it is heard too", deaf.length == 0,
               string.joinv (" ", deaf));
        remove_all (dir + "/other name");
        remove_all (dir + "/p");

        // a change the store has just had, and not told yet
        s.watch ();
        var seen = false;
        FileMonitor also = File.new_for_path (dir).monitor_directory (FileMonitorFlags.NONE);   // hears what the store hears
        also.changed.connect (() => seen = true);
        write (dir + "/Late.md", "late\n");
        end = get_monotonic_time () + 3 * TimeSpan.SECOND;
        while (!seen && get_monotonic_time () < end)
            if (!MainContext.default ().iteration (false))
                Thread.usleep (1000);
        end = get_monotonic_time () + 20 * TimeSpan.MILLISECOND;   // it may hear a moment later; it tells after 50 ms
        while (get_monotonic_time () < end)
            if (!MainContext.default ().iteration (false))
                Thread.usleep (1000);
        s.unwatch ();
        heard = 0;
        end = get_monotonic_time () + 150 * TimeSpan.MILLISECOND;
        while (get_monotonic_time () < end)
            if (!MainContext.default ().iteration (false))
                Thread.usleep (5000);
        check ("store: once it isn't watched, a change just made isn't told either", seen && heard == 0,
               "%s, %d told".printf (seen ? "a change" : "no change", heard));
    }

    void fields () {
        var f = new Field ();
        f.set_value ("one two");
        string taken;
        bool wants;
        f.text.word_left (true);
        var all = f.text_key (new Tui.Key.typed ('c', Tui.Mods.CTRL), out taken, out wants);
        var copied = taken;
        all = f.text_key (new Tui.Key.typed ('x', Tui.Mods.CTRL), out taken, out wants) && all;
        var cut = taken + "|" + f.value;
        all = f.text_key (new Tui.Key.typed ('z', Tui.Mods.CTRL), out taken, out wants) && all;
        var undone = f.value;
        all = f.text_key (new Tui.Key.typed ('y', Tui.Mods.CTRL), out taken, out wants) && all;
        var redone = f.value;
        all = f.text_key (new Tui.Key.typed ('v', Tui.Mods.CTRL), out taken, out wants) && all;
        var asks = wants;
        var others = f.text_key (new Tui.Key.typed ('q', Tui.Mods.CTRL), out taken, out wants)
                     || f.text_key (new Tui.Key.typed ('c'), out taken, out wants);
        check ("field: Ctrl + C, X, Z, Y and V are its own, and no other key",
               all && !others && copied == "two" && cut == "two|one " && undone == "one two" && redone == "one " && asks,
               "%s %s %s %s".printf (copied, cut, undone, redone));

        f.set_value ("one two");
        f.text.word_left (true);
        var screen = new Tui.Screen (20, 1);
        screen.put (0, 0, ">> ", Tui.Style ("fg"));
        screen.put (3, 0, "one two", Tui.Style ("bright"));
        f.mark_selection (screen, 0, 7);   // the cursor's cell: before the t
        var marked = "";
        for (var x = 0; x < 20; x++)
            marked += screen.style_at (x, 0).bg == "accent_bg" ? "x" : ".";
        check ("field: only what's selected is on the selection background", marked == ".......xxx..........", marked);

        f.set_value (string.nfill (40, 'a'));   // longer than its field, and scrolled
        f.text.select_all ();
        marked = "";
        screen = new Tui.Screen (24, 1);
        f.mark_selection (screen, 0, Tui.search_field (screen, 1, 0, 22, f.value, f.text.cursor.col, "3 found"));
        for (var x = 0; x < 24; x++)
            marked += screen.style_at (x, 0).bg == "accent_bg" ? "x" : ".";
        var inside = marked;
        f.text.doc_start (false);
        f.text.doc_end (true);
        f.text.line_start (true);   // from the end back to the start
        marked = "";
        screen = new Tui.Screen (24, 1);
        f.mark_selection (screen, 0, Tui.search_field (screen, 1, 0, 22, f.value, f.text.cursor.col, "3 found"));
        for (var x = 0; x < 24; x++)
            marked += screen.style_at (x, 0).bg == "accent_bg" ? "x" : ".";
        check ("field: …and in one that's scrolled, nothing beside the field", inside.has_prefix ("....") && "xxxxx" in inside
               && inside.has_suffix (".........") && marked.has_prefix ("....") && marked.has_suffix ("........."), inside + " " + marked);
        f.set_value (string.nfill (40, 'a'));   // two panes: the right one's field marks nothing in the left one's
        f.text.select_all ();
        screen = new Tui.Screen (48, 1);
        Tui.search_field (screen, 1, 0, 22, "a find of the left", 0, "");
        f.mark_selection (screen, 0, Tui.search_field (screen, 25, 0, 22, f.value, f.text.cursor.col, ""));
        marked = "";
        for (var x = 0; x < 48; x++)
            marked += screen.style_at (x, 0).bg == "accent_bg" ? "x" : ".";
        check ("field: …nor in another field on the same row", marked.has_prefix (string.nfill (25, '.')) && "xxxxx" in marked, marked);
        f.set_value ("one two three");
        bool changed_;
        f.key (new Tui.Key (Tui.KeyKind.BACKSPACE, Tui.Mods.CTRL), false, out changed_);
        var by_ctrl = f.value;
        f.key (new Tui.Key (Tui.KeyKind.BACKSPACE, Tui.Mods.ALT), false, out changed_);
        check ("field: Ctrl or Alt + Backspace takes a word", by_ctrl == "one two " && f.value == "one ", by_ctrl + "|" + f.value);
    }

    /* rm -r, of what these checks made. */
    void remove_all (string path) {
        try {
            Process.spawn_sync (null, {"rm", "-r", path}, null, SpawnFlags.SEARCH_PATH, null);
        } catch (SpawnError e) {
            check ("rm runs", false, e.message);
        }
    }

    int main (string[] args) {
        var tree = args.length > 1 ? args[1] : "";
        if (tree == "") {
            try {
                var exe = FileUtils.read_link ("/proc/self/exe");
                tree = Path.get_dirname (Path.get_dirname (Path.get_dirname (exe)));
            } catch (FileError e) {
                tree = ".";
            }
        }
        // the store's checks get a home of their own: the person's notes and Trash stay untouched
        try {
            tmp = DirUtils.make_tmp ("notes-core-XXXXXX");
        } catch (FileError e) {
            check ("a scratch folder for the store's checks", false, e.message);
            return 1;
        }
        Environment.set_variable ("HOME", Path.build_filename (tmp, "home"), true);
        Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (tmp, "data"), true);
        Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (tmp, "config"), true);
        Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (tmp, "cache"), true);
        Environment.set_variable ("LC_ALL", "C.UTF-8", true);
        Intl.setlocale (LocaleCategory.ALL, "");
        Tui.set_cells_rule (Tui.Cells.KITTY);   // clusters as kitty counts them (tmux's: where a check says)
        DirUtils.create_with_parents (Path.build_filename (tmp, "home"), 0700);

        round_trip ();
        undo_redo ();
        lists ();
        moving ();
        layout ();
        markdown ();
        markdown_edits ();
        code_reads ();
        code_colours ();
        neovim (tree);
        fields ();
        try {
            store ();
        } catch (Error e) {
            check ("store: the checks ran to the end", false, e.message);
        }
        remove_tree (tmp);
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
