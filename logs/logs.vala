/* logs.vala — Logs (bin/logs), hyppuccin's own logs in the terminal: DESIGN.md › Make it
 * simple, one job: it finds a log and shows it. It reads, and changes no file.
 *
 *   logs          every log hyppuccin keeps, the newest first
 *   logs NAME     the newest of one kind (kind_of ()), opened
 *
 * Two places, each a box with a search field: the list, then a log. In a log the find
 * leaves the lines that have the words, Enter goes to the chosen one among all the others,
 * and Ctrl + C copies what's shown, for a bug report. A log opens at its end, where the
 * news is, and follows the file while something writes to it. Long lines wrap: nothing of
 * a log is cut off. What went wrong is red, a warning yellow, a step teal (tone_of ()).
 *
 * In a pipe the list is one path a line, and `logs NAME` the log itself. The last line is
 * the Key bar, and F1 shows every key; both come from one table (Tui.Keys).
 * tests/logs_test.vala checks it, in pseudo-terminals. */
namespace Logs {

    const string HELP = """logs shows the logs hyppuccin keeps, in the terminal.

  logs          every log, the newest first: type to find one, Enter opens it
  logs NAME     open the newest of one kind: desktop, notifications, settings, aur,
                install, update, test, arch-install, or another log's name
  logs --help   this text

In a log, type to see only the lines with those words, and Ctrl + C copies them. In a
pipe, the list is one path a line, and logs NAME prints the log. The logs are in
~/.local/state/rice, and arch-install.sh's is in /var/log. F1 shows every key.""";

    const int64 MULTI_CLICK = 400000;          // µs: a double click
    const int WHEEL_ROWS = 3;
    public const int64 MOST = 8 * 1024 * 1024;        // bytes: of a longer log, its end is read
    const string FROM_ARCH_INSTALL = "/var/log/hyppuccin-install.log";

    /* The kinds hyppuccin has, by the word `logs NAME` takes, and what the list calls each.
     * Any other .log in the folder is a kind too, and goes by its file's name. */
    const string[,] KINDS = {
        {"desktop", "Desktop"}, {"notifications", "Notifications"}, {"settings", "Settings"}, {"aur", "aur"},
        {"install", "install.sh"}, {"update", "hyppuccin update"}, {"test", "./test"}, {"arch-install", "arch-install.sh"}
    };

    public class Entry : Object {
        public string kind;
        public string title;
        public string path;
        public DateTime when;
        public int64 size;
    }

    string FOLDER () {
        return Path.build_filename (Common.STATE_DIR (), "rice");
    }

    /* The kind of a file in the logs' folder: its name without .log and the date
     * (aur-20261223-013000.log is aur). null: it isn't a log. */
    public string? kind_of (string name) {
        var n = name.has_suffix (".old") ? name.substring (0, name.length - 4) : name;
        if (!n.has_suffix (".log"))
            return null;
        n = n.substring (0, n.length - 4).make_valid ();
        if (Regex.match_simple (".-[0-9]{8}-[0-9]{6}$", n))
            n = n.substring (0, n.length - 16);
        return n != "" ? n : null;
    }

    Entry? entry (string kind, string path) {
        Posix.Stat st;
        if (Posix.stat (path, out st) != 0 || !Posix.S_ISREG (st.st_mode))
            return null;
        var e = new Entry () { kind = kind, title = kind, path = path, size = (int64) st.st_size,
                               when = new DateTime.from_unix_local ((int64) st.st_mtime)
                                      ?? new DateTime.from_unix_local (0) };   // null past the year 9999
        for (var i = 0; i < KINDS.length[0]; i++)
            if (KINDS[i, 0] == kind)
                e.title = KINDS[i, 1];
        if (path.has_suffix (".old"))
            e.title += ", older";
        if (kind == "aur") {   // "AUR  (yay)": what it was asked for
            var f = FileStream.open (path, "r");
            var first = f != null ? (f.read_line () ?? "").make_valid () : "";
            if (first.has_prefix ("AUR  (") && first.has_suffix (")"))
                e.title += " " + first.substring (6, first.length - 7);
        }
        return e;
    }

    /* Every log there is, the newest first. */
    public GenericArray<Entry> find_all () {
        var all = new GenericArray<Entry> ();
        try {
            var dir = Dir.open (FOLDER ());
            string? name;
            while ((name = dir.read_name ()) != null) {
                var kind = name.has_prefix ("update-") && !(".log" in name) ? "update" : kind_of (name);
                if (kind == null)
                    continue;
                var path = Path.build_filename (FOLDER (), name);
                var e = entry (kind, ".log" in name ? path : path + "/output.log");
                if (e != null)
                    all.add (e);
            }
        } catch (FileError e) {   // no folder yet: nothing has been logged
        }
        var one = entry ("arch-install", FROM_ARCH_INSTALL);
        if (one != null)
            all.add (one);
        all.sort ((a, b) => {
            var c = b.when.compare (a.when);
            return c != 0 ? c : strcmp (b.path, a.path);
        });
        return all;
    }

    /* A log's lines, as plain text. why: set when it can't be read. Of one longer than
     * most, the end, from a whole line on, after a line that says so. */
    public string[] read_log (string path, out string why, int64 most = MOST) {
        why = "";
        uint8[] data;
        try {
            File.new_for_path (path).load_contents (null, out data, null);
        } catch (IOError.PERMISSION_DENIED e) {
            why = "It can't be read (permission denied).";
            return {};
        } catch (IOError.NOT_FOUND e) {
            why = "It isn't there any more.";
            return {};
        } catch (Error e) {
            why = "It can't be read: %s.".printf (e.message);
            return {};
        }
        string? cut = null;
        if (data.length > most) {
            var from = data.length - (int) most;
            while (from < data.length && data[from - 1] != '\n')
                from++;
            if (from == data.length)   // one line longer than that: the end of it
                from = data.length - (int) most;
            cut = "The first %s aren't shown.".printf (format_size (from));
            data = data[from:data.length];
        }
        var text = Term.strip_esc (Term.decode (data)).replace ("\r\n", "\n").replace ("\r", "\n").replace ("\t", "    ");
        if (text.has_suffix ("\n"))
            text = text.substring (0, text.length - 1);
        if (cut != null)
            text = cut + "\n" + text;
        return text != "" ? text.split ("\n") : new string[] {};
    }

    /* How a line shows, as a colour role: what went wrong, what needs attention, a step, a
     * start or an exit; null for the rest. The marks are what term.vala and term.sh log, and
     * GLib's and the tests' own. */
    public string? tone_of (string line) {
        var t = line.strip ();
        if (t.has_prefix ("error:") || t.has_prefix ("FAIL") || t.has_prefix ("==> ERROR") || "-CRITICAL **" in t
            || "-ERROR **" in t || "** CRITICAL **" in t || "** ERROR **" in t)
            return "red";
        if (t.has_prefix ("!  ") || t.has_prefix ("warning:") || t.has_prefix ("==> WARNING") || "-WARNING **" in t
            || "** WARNING **" in t)
            return "yellow";
        if (t.has_prefix ("==> "))
            return "teal";
        return t.has_prefix ("── ") || t.has_prefix ("$ ") ? "muted" : null;
    }

    /* Whether text has every word looked for, in any order, whatever the case. */
    public bool has_words (string text, string wanted) {
        return Common.every_word (text.casefold (), wanted);
    }

    /* A line in pieces that each fit in `cells`. */
    public string[] wrapped (string line, int cells) {
        if (line.length <= cells)   // a byte takes a cell at most
            return {line};
        string[] pieces = {};
        var from = 0, i = 0, used = 0;
        while (i < line.length) {
            var j = Tui.cluster_end (line, i);
            var cw = Tui.cluster_width (line, i, j);
            if (used + cw > cells && i > from) {
                pieces += line.substring (from, i - from);
                from = i;
                used = 0;
            }
            used += cw;
            i = j;
        }
        pieces += line.substring (from);
        return pieces;
    }

#if LOGS_MAIN
    class App : Object {
        MainLoop loop = new MainLoop ();
        Tui.Terminal? term = null;
        Tui.Screen screen;
        Tui.Keys keys = new Tui.Keys ();
        Tui.KeyRow[] list_bar = {};
        Tui.KeyRow[] log_bar = {};
        Tui.KeyRow[] sheet_bar = {};
        Tui.KeyRow all_keys;
        Tui.Cheatsheet? sheet = null;
        Notes.Field find = new Notes.Field ();
        string status_text = "";
        Tui.Tone status_tone = Tui.Tone.MUTED;
        string clock = Common.time_format ();

        // what's shown: logs in the list, lines in a log
        Entry[] logs = {};
        Entry[] rows = {};
        Entry? open = null;          // the log shown; null: the list
        string[] lines = {};
        int[] found = {};            // the lines shown, by their number
        string why = "";             // why the log can't be read
        int chosen = 0;              // in rows, or in found
        int top = 0;                 // the first one on screen, and
        int top_piece = 0;           // in a log, the piece of it that's first
        int into = 0;                // of a chosen line taller than the window, the pieces above it
        int64 click_time = 0;
        int click_y = -1;

        FileMonitor? folder_watch = null;
        FileMonitor? log_watch = null;
        uint waiting = 0;            // a change on disk, read a moment later

        public App (Entry? first) {
            make_keys ();
            look ("");
            if (first != null)
                show (first);
        }

        public int run () {
            term = new Tui.Terminal ();
            try {
                term.start ();
            } catch (IOError e) {
                printerr ("logs: needs a terminal. Open it in kitty, or run it from one.\n");
                return 1;
            }
            screen = new Tui.Screen (term.width, term.height);
            term.key.connect (on_key);
            term.resized.connect ((w, h) => {
                var end = open != null && at_end ();
                screen.resize (w, h);
                if (end)   // its last line may take more rows now
                    into = hidden ();
                top_piece = 0;
                draw ();
            });
            folder_watch = watch (FOLDER ());
            draw ();
            loop.run ();
            term.stop ();
            return 0;
        }

        FileMonitor? watch (string path) {
            try {
                var m = File.new_for_path (path).monitor (FileMonitorFlags.NONE);
                m.changed.connect (() => {
                    if (waiting == 0)   // a log can be written many times a second
                        waiting = Timeout.add (200, () => {
                            waiting = 0;
                            on_disk ();
                            return Source.REMOVE;
                        });
                });
                return m;
            } catch (Error e) {
                return null;
            }
        }

        /* In a log: the end of its last line is what's chosen. It follows the log then. */
        bool at_end () {
            return chosen >= found.length - 1 && into >= hidden ();
        }

        /* Something changed on disk: read again what's shown. */
        void on_disk () {
            if (open == null) {
                var e = chosen < rows.length ? rows[chosen] : null;
                look (e != null ? e.path : "");
            } else {
                var end = at_end ();
                var line = chosen < found.length ? found[chosen] : 0;
                var was = into;
                lines = read_log (open.path, out why);
                open = entry (open.kind, open.path) ?? open;   // the time in its title
                sift (end ? int.MAX : line);
                if (!end)
                    into = was;
            }
            draw ();
        }

        void say (string text, Tui.Tone tone = Tui.Tone.MUTED) {
            status_text = text;
            status_tone = tone;
        }

        // ── The list, and a log ──

        /* The logs the find finds, the one at path `keep` chosen. */
        void look (string keep) {
            var all = find_all ();
            logs = all.data;
            refill (keep);
        }

        void refill (string keep) {
            Entry[] these = {};
            chosen = 0;
            foreach (var e in logs) {
                if (!has_words (e.title, find.value))
                    continue;
                if (e.path == keep)
                    chosen = these.length;
                these += e;
            }
            rows = these;
        }

        void show (Entry e) {
            open = e;
            log_watch = watch (e.path);   // first: what's written while it's read counts too
            lines = read_log (e.path, out why);
            find.set_value ("");
            top = top_piece = 0;
            sift (int.MAX);
        }

        void back () {
            var was = open.path;
            open = null;
            log_watch = null;
            lines = {};
            find.set_value ("");
            top = top_piece = 0;
            look (was);
        }

        /* The lines the find finds; chosen: `line`, or the last one before it. int.MAX: the end. */
        void sift (int line) {
            int[] these = {};
            chosen = 0;
            into = line == int.MAX ? int.MAX : 0;   // draw_log () makes it what there is
            for (var i = 0; i < lines.length; i++) {
                if (!has_words (lines[i], find.value))
                    continue;
                if (i <= line)
                    chosen = these.length;
                these += i;
            }
            found = these;
        }

        void copy () {
            var b = new StringBuilder ();
            foreach (var i in found)
                b.append (lines[i] + "\n");
            if (found.length == 0)
                return;
            if (term.set_clipboard (b.str))
                say (found.length == 1 ? "Copied 1 line." : "Copied %d lines.".printf (found.length), Tui.Tone.GOOD);
            else
                say ("There's no clipboard here. Open Logs in kitty to copy.", Tui.Tone.ERROR);
        }

        void enter () {
            if (open == null) {
                if (chosen < rows.length)
                    show (rows[chosen]);
            } else if (find.value != "" && chosen < found.length) {   // the line, among the others
                var line = found[chosen];
                find.set_value ("");
                sift (line);
                top = int.max (chosen - list_rows () / 2, 0);
                top_piece = 0;
            }
        }

        // ── Keys and the mouse ──

        void make_keys () {
            var enter = new Tui.Key (Tui.KeyKind.ENTER);
            var esc = new Tui.Key (Tui.KeyKind.ESC);
            var list = "The list", log = "A log", mouse_ = "The mouse";
            var open_row = keys.add (list, "Open", "Enter", enter).sheet ("Open the chosen log").when (() => rows.length > 0);
            keys.add (list, "Find a log", "Typing");
            var clear = keys.add (list, "Clear", "Esc", esc).sheet ("Clear the find").when (() => find.value != "");
            var close = keys.add (list, "Close", "Esc", esc).sheet ("Close Logs").when (() => find.value == "");
            var copy_row = keys.add (log, "Copy", "Ctrl + C", new Tui.Key.typed ('c', Tui.Mods.CTRL))
                               .sheet ("Copy the lines shown").when (() => found.length > 0);
            keys.add (log, "Find in the log", "Typing").or ("Ctrl + F");
            var place = keys.add (log, "Show in the log", "Enter", enter).sheet ("Show the line among the others")
                            .when (() => find.value != "" && found.length > 0);
            var back_row = keys.add (log, "Back", "Esc", esc).sheet ("Go back to the list").or ("Alt + Up")
                               .when (() => find.value == "");
            keys.add (log, "Up and down", "Up, Down");
            keys.add (log, "A page at a time", "Page Up, Page Down");
            keys.add (log, "First, last", "Home, End");
            all_keys = keys.add (list, "All keys", "F1", new Tui.Key (Tui.KeyKind.F1));
            keys.add (mouse_, "Choose a row", "Click");
            keys.add (mouse_, "Open it", "Double click");
            keys.add (mouse_, "Scroll", "Wheel");
            keys.add (mouse_, "Press a key on the bar", "Click");
            var close_sheet = keys.add ("", "Close", "Esc", esc);
            list_bar = {open_row, clear, close};
            log_bar = {place, copy_row, clear, back_row};
            sheet_bar = {close_sheet};
        }

        void on_key (Tui.Key key) {
            var k = key;
            // a click on a hint of the Key bar does what its key does
            if (k.kind == Tui.KeyKind.MOUSE && k.action == Tui.MouseAction.PRESS && k.button == 1
                && k.y == screen.height - 1) {
                var row = keys.hint_at (k.x, k.y);
                if (row == null || row.press == null)
                    return;
                k = row.press;
            }
            if (k.kind != Tui.KeyKind.MOUSE)
                say ("");
            if (k.matches (Tui.KeyKind.F1))   // every key; F1 or Esc again, and all is as it was
                sheet = sheet == null ? keys.sheet () : null;
            else if (sheet != null && k.matches (Tui.KeyKind.ESC))
                sheet = null;
            else if (sheet != null)
                sheet.scroll (k);
            else if (k.kind == Tui.KeyKind.MOUSE)
                mouse (k);
            else
                typed (k);
            draw ();
        }

        /* How many rows of the chosen line don't fit in the window. */
        int hidden () {
            if (open == null || chosen >= found.length)
                return 0;
            return int.max (wrapped (lines[found[chosen]], room ()).length - int.max (list_rows (), 1), 0);
        }

        /* Up (by < 0) or down: a line each, or a row of a line taller than the window. */
        void step (int by) {
            for (var i = 0; i < by.abs (); i++) {
                into = int.min (into, hidden ());
                if (by < 0 && into > 0) {
                    into--;
                } else if (by < 0 && chosen > 0) {
                    chosen--;
                    into = hidden ();
                } else if (by > 0 && into < hidden ()) {
                    into++;
                } else if (by > 0 && chosen < count () - 1) {
                    chosen++;
                    into = 0;
                }
            }
        }

        int count () {
            return open != null ? found.length : rows.length;
        }

        void typed (Tui.Key k) {
            var page = int.max (list_rows () - 1, 1);
            var last = int.max (count () - 1, 0);
            if (k.matches (Tui.KeyKind.ESC)) {
                if (find.value != "" && open != null) {
                    var line = chosen < found.length ? found[chosen] : int.MAX;
                    find.set_value ("");
                    sift (line);
                } else if (find.value != "") {
                    var was = chosen < rows.length ? rows[chosen].path : "";
                    find.set_value ("");
                    refill (was);
                } else if (open != null) {
                    back ();
                } else {
                    loop.quit ();
                }
            } else if (k.matches (Tui.KeyKind.ENTER)) {
                enter ();
            } else if (k.matches (Tui.KeyKind.UP, Tui.Mods.ALT)) {
                if (open != null)
                    back ();
            } else if (k.matches (Tui.KeyKind.UP)) {
                step (-1);
            } else if (k.matches (Tui.KeyKind.DOWN)) {
                step (1);
            } else if (k.matches (Tui.KeyKind.PAGE_UP)) {
                step (-page);
            } else if (k.matches (Tui.KeyKind.PAGE_DOWN)) {
                step (page);
            } else if (k.matches (Tui.KeyKind.HOME)) {
                chosen = into = 0;
            } else if (k.matches (Tui.KeyKind.END)) {
                chosen = last;
                into = hidden ();
            } else if (k.matches_char ('f', Tui.Mods.CTRL)) {
                find.text.select_all ();
            } else if (open != null && k.matches_char ('c', Tui.Mods.CTRL)) {
                copy ();
            } else {
                bool edited;
                if (find.key (k, false, out edited) && edited) {
                    top = top_piece = 0;
                    if (open != null)
                        sift (int.MAX);
                    else
                        refill ("");
                }
            }
        }

        void mouse (Tui.Key k) {
            switch (k.action) {
            case Tui.MouseAction.WHEEL_UP:
                step (-WHEEL_ROWS);
                return;
            case Tui.MouseAction.WHEEL_DOWN:
                step (WHEEL_ROWS);
                return;
            case Tui.MouseAction.PRESS:
                if (k.button != 1)
                    return;
                var now = get_monotonic_time ();
                var again = now - click_time < MULTI_CLICK && k.y == click_y;
                click_time = again ? 0 : now;   // a third click starts over
                click_y = k.y;
                if (k.y < 3 || k.y - 3 >= at_row.length)
                    return;
                var r = at_row[k.y - 3];
                if (again && r == chosen) {
                    enter ();
                } else if (r != chosen) {
                    chosen = r;
                    into = 0;
                }
                return;
            default:
                return;
            }
        }

        // ── Drawing ──
        //
        // A rounded box, its title the log open: the search field, a line and the rows.
        // Under the box the status line, and the Key bar last.

        int[] at_row = {};   // which one each row on screen shows: a long line takes several

        int list_rows () {
            return screen != null ? int.max (screen.height - 2 - 4, 0) : 0;
        }

        /* A log's columns: without the mark's cell, a gap, and a free one last. */
        int room () {
            return screen != null ? int.max (screen.width - 2 - 3, 1) : 1;
        }

        void draw () {
            if (term == null || !term.running)
                return;
            screen.clear ();
            screen.hide_cursor ();
            var w = screen.width, h = screen.height;
            if (sheet != null) {
                if (h >= 3)
                    sheet.draw (screen, 0, 0, w, h - 2);
            } else if (w >= 8 && h >= 7) {
                draw_box ();
            }
            if (h >= 2)
                Tui.status_line (screen, 0, h - 2, w, status_text, status_tone);
            if (h >= 1)
                keys.draw_bar (screen, 0, h - 1, w, sheet != null ? sheet_bar : open != null ? log_bar : list_bar,
                               sheet != null ? null : all_keys);
            term.present (screen);
        }

        void draw_box () {
            var w = screen.width;
            var now = new DateTime.now_local ();
            Tui.box (screen, 0, 0, w, screen.height - 2, "border_hi",
                     open != null ? "%s \u00b7 %s".printf (open.title, Tui.when (open.when, now, clock)) : null);
            var cx = Tui.search_field (screen, 1, 1, w - 2, find.value, find.text.cursor.col, counted ());
            find.mark_selection (screen, 1, cx);
            Tui.hline (screen, 0, 2, w, "border_hi");
            screen.set_cursor (cx, 1);
            at_row = {};
            if (count () == 0)
                Tui.empty_state (screen, 1, 3, w - 2, list_rows (), nothing (), null, open != null && why != "" && FileUtils.test (open.path, FileTest.EXISTS));   // gone isn't an error
            else if (open != null)
                draw_log ();
            else
                draw_list (now);
        }

        void draw_list (DateTime now) {
            var shown = list_rows ();
            top = top.clamp (int.max (chosen - shown + 1, 0), chosen);
            top = int.min (top, int.max (rows.length - shown, 0));
            int[] at = {};
            for (var i = 0; i < shown && top + i < rows.length; i++) {
                var e = rows[top + i];
                Tui.row (screen, 1, 3 + i, screen.width - 2, e.title,
                         "%s \u00b7 %s".printf (format_size (e.size), Tui.when (e.when, now, clock)),
                         Tui.glyph (0xF0219, "-"), top + i == chosen);   // file-document
                at += top + i;
            }
            at_row = at;
        }

        /* The lines from top on, each wrapped, scrolled so all of the chosen one shows, or as
         * much of it as the window holds. */
        void draw_log () {
            var shown = list_rows ();
            var room = room ();
            into = int.min (into, hidden ());
            if (chosen < top || (chosen == top && top_piece > 0) || hidden () > 0) {
                top = chosen;
                top_piece = into;
            }
            var need = 0;   // the rows from the chosen line's end up to the top
            for (var i = chosen; i >= top; i--) {
                var all = wrapped (lines[found[i]], room).length;
                var n = i == top ? all - top_piece : all;
                if (need + n > shown) {   // the first on screen is the end of this one; of the chosen one, its start
                    top_piece = i == chosen ? into : all - (shown - need);
                    top = i;
                    break;
                }
                need += n;
            }
            int[] at = {};
            for (var i = top; i < found.length && at.length < shown; i++) {
                var line = lines[found[i]];
                var pieces = wrapped (line, room);
                var is_chosen = i == chosen;
                var back = Tui.row_background (is_chosen, false);
                var tone = tone_of (line);
                for (var p = i == top ? top_piece : 0; p < pieces.length && at.length < shown; p++) {
                    var y = 3 + at.length;
                    screen.fill (1, y, screen.width - 2, 1, Tui.Style (null, back));
                    if (is_chosen)
                        screen.put (1, y, (Tui.linux_console () ? Tui.MARK_PLAIN : Tui.MARK).to_string (),
                                    Tui.Style ("accent", back), 1);
                    screen.put (3, y, pieces[p], Tui.Style (tone ?? (is_chosen ? "bright" : "fg"), back), room);
                    at += i;
                }
            }
            at_row = at;
        }

        /* The search field's count. */
        string counted () {
            var n = count ();
            if (find.value.strip () != "")
                return n == 0 ? "none found" : "%d found".printf (n);
            if (n == 0)
                return "";
            return open != null ? (n == 1 ? "1 line" : "%d lines".printf (n)) : (n == 1 ? "1 log" : "%d logs".printf (n));
        }

        string nothing () {
            if (open != null && why != "")
                return why;
            if (find.value.strip () != "")
                return "No matches";
            return open != null ? "Nothing in it." : "No logs yet.\nWhat hyppuccin writes down shows here.";
        }
    }

    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        if (args.length > 1 && (args[1] == "-h" || args[1] == "--help")) {
            stdout.puts (HELP + "\n");
            return 0;
        }
        if (args.length > 2)
            Common.refuse ("it opens one log at a time.");
        Entry? first = null;
        var all = find_all ();
        if (args.length == 2) {
            string[] names = {};
            for (var i = 0; i < KINDS.length[0]; i++)
                names += KINDS[i, 0];
            foreach (var e in all.data)
                names += e.kind;
            if (!(args[1] in names))
                Common.refuse ("%s isn't %s it knows.".printf (args[1], args[1].has_prefix ("-") ? "an option" : "a log"));
            foreach (var e in all.data)
                if (first == null && e.kind == args[1])
                    first = e;
            if (first == null) {
                printerr ("logs: there's no %s log yet.\n", args[1]);
                return 1;
            }
        }
        if (!Posix.isatty (1)) {   // for another program
            if (first == null) {
                foreach (var e in all.data)
                    print ("%s\n", e.path);
                return 0;
            }
            string why;
            var lines = read_log (first.path, out why, int64.MAX);   // all of it
            if (why != "") {
                printerr ("logs: %s: %s\n", Common.home_path (first.path), why);
                return 1;
            }
            foreach (var l in lines)
                stdout.puts (l + "\n");
            return 0;
        }
        if (!Posix.isatty (0)) {
            printerr ("logs: needs a terminal. Open it in kitty, or run it from one.\n");
            return 1;
        }
        Tui.keep_warnings ();
        var status = new App (first).run ();
        Tui.say_warnings ("logs");
        return status;
    }
#endif
}
