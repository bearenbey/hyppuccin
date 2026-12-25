/* Settings, the first half's checks (its pages, Undo, saving, keys and words): the
 * window lists window.vala's pages; Appearance, Bar, Accessibility, Weather, Graphics,
 * Power, Home cleanup, Health check, Printing, Sound and About build and their live views
 * load (again from an empty rice.toml); Undo, saving, Ctrl + Z in a text field, the
 * subtitles on one line (also at a larger text size); core's commands, quoting and
 * rice apply after a save; rice-settings' --help. tests/settings2_test.vala checks the
 * other pages.
 *
 * argv: TREE, a scratch copy (tests/lib.vala scratch_tree). Everything happens there and in
 * TREE-world beside it (SettingsLib.setup: a home, stand-in commands). The window is a
 * rice-test window, shown only once Hyprland took the hide rule. Run it on a bus of its
 * own: dbus-run-session --config-file=tests/bus.conf -- build/tests/settings-test TREE */
using SettingsLib;

// the first half's pages (window.vala ids)
const string[] MINE = {"appearance", "bar", "a11y", "weather", "graphics", "power", "cleanup", "health", "printing",
                       "sound", "about"};
// window.vala's PAGES, in its order
const string[] PAGE_IDS = {"appearance", "thememaker", "bar", "launcher", "defaults", "input", "shortcuts", "kitty",
                           "tmux", "nvim", "a11y", "weather", "displays", "graphics", "power", "security", "repos",
                           "cleanup", "health", "printing", "nightlight", "sound", "wifi", "bluetooth", "user",
                           "about"};
const string[] COLLAPSED = {"night", "bright"};   // [bar] icons behind ‹
const double WAIT_S = 20;     // for the slowest live view's first data

string clean_log;   // Cleanup.LOG and LOCAL_DB are unowned: their strings live here
string clean_db;
string[] CLEANED;
int looks = 0;      // how often Health check looked (the stand-in for every check)

bool mine (string id) {
    return id in MINE;
}

Json.Object table_now (string name) {
    var t = lead_now ();
    return t.has_member (name) && t.get_member (name).get_node_type () == Json.NodeType.OBJECT
        ? t.get_object_member (name) : new Json.Object ();
}

string[] texts_now (string section, string key) {
    return Core.texts (table_now (section), key);
}

string said (Json.Node? n) {
    return n == null ? "None" : Json.to_string (n, false);
}

// ── what the checks work on, and what they put back ──

void fixtures () {
    var lead = Path.build_filename (TREE, "rice.toml");
    try {
        Leadfile.set_key (lead, "bar", "collapsed", Core.list_value (COLLAPSED));
    } catch (GLib.Error e) {
        check ("the scratch rice.toml takes two icons behind ‹", false, e.message);
    }
    // GTK's settings as install.sh writes them, with the shipped font: never yours
    var font = table_now ("font");
    write (Path.build_filename (WORLD, "home/.config/gtk-4.0/settings.ini"),
           "[Settings]\ngtk-font-name=%s %d\ngtk-xft-antialias=1\ngtk-xft-hinting=1\ngtk-xft-hintstyle=hintslight\n"
           .printf (Core.text (font, "ui", "Sans"), (int) Core.number (font, "gtk_size", 12))
           + "gtk-xft-rgba=none\ngtk-font-rendering=manual\ngtk-hint-font-metrics=false\n"
           + "gtk-application-prefer-dark-theme=1\n");
    try {
        var css = File.new_for_path (Path.build_filename (WORLD, "home/.config/gtk-4.0/gtk.css"));
        if (!css.query_exists ())
            css.make_symbolic_link (Path.build_filename (TREE, "gtk-4.0/gtk.css"));
    } catch (GLib.Error e) {
    }
    // Home cleanup: two removed apps, each with what it left in this home (never yours)
    var home = Path.build_filename (WORLD, "home");
    CLEANED = {home + "/.config/hyppuccin-test-app/settings.ini", home + "/.cache/hyppuccin-test-app/cache",
               home + "/.local/state/hyppuccin-test-apprc"};
    foreach (var f in CLEANED)
        write (f, Path.get_basename (f) + "\n");
    write (home + "/.config/hyppuccin-test-old/x", "x\n");
    clean_db = Path.build_filename (WORLD, "cleanup/local");
    DirUtils.create_with_parents (clean_db, 0755);
    clean_log = Path.build_filename (WORLD, "cleanup/pacman.log");
    var removed = new DateTime.local (2026, 12, 1, 10, 0, 0).format ("%Y-%m-%dT%H:%M:%S%z");   // the same day anywhere
    write (clean_log, @"[$removed] [ALPM] removed hyppuccin-test-app (1.0-1)\n[$removed] [ALPM] removed hyppuccin-test-old (1.0-1)\n");
    Cleanup.LOG = clean_log;
    Cleanup.LOCAL_DB = clean_db;
    // the driver apps decode video with, and the fonts: none of this computer's
    stand_in (Path.build_filename (WORLD, "bin"), "vainfo", "echo 'vainfo: Driver version: Test VA-API 1.2'");
    // Health check: a fixed set of checks (a drive, a filesystem to verify, the log, a
    // package that isn't installed), counted each time the page looks
    Checkup.everything_stand_in = () => {
        AtomicInt.inc (ref looks);
        return new Checkup.Check[] {
            new Checkup.Check ("Drives", "Test SSD", "Healthy", "", "ok", Checkup.DRIVE),
            new Checkup.Check ("Filesystems", "/", "No errors", "Verified on 1 Dec", "ok", Checkup.FILESYSTEM, "",
                               false, false, "/"),
            new Checkup.Check ("System", "Errors this boot", "2", "Two programs said something went wrong",
                               "warning", Checkup.LOG_ICON, "", false, false, "", "errors", "See what they say"),
            new Checkup.Check ("Software", "Firmware updates", "", "", "needs", Checkup.UPDATES, "fwupd")
        };
    };
}

// ── every page builds, and its live views load ──

/* "loading", "error" (Live's note that it couldn't read) or "loaded". */
string live_state (Panel.Live lv) {
    var c = lv.get_first_child ();
    if (c == null)
        return "loading";
    if (c is Gtk.Label) {
        var t = ((Gtk.Label) c).get_label ();
        if (t == "Loading…")
            return "loading";
        if (t.has_prefix ("Couldn't read the state"))
            return "error";
    }
    return "loaded";
}

Panel.Live[] lives_in (Gtk.Widget w) {
    Panel.Live[] out_ = {};
    foreach (var x in walk (w))
        if (x is Panel.Live)
            out_ += (Panel.Live) x;
    return out_;
}

class Built : Object {
    public Window.Page page;
    public Panel.Live[] lives;
    public Gtk.Widget content;   // kept, so its views live on while they load
}

void pages (Window.Window win, string suffix = "") {
    var built = new GenericArray<Built> ();
    foreach (var entry in Window.PAGES ()) {
        if (!mine (entry.id))
            continue;
        Gtk.Widget? content = null;
        try {
            content = entry.build (win);
        } catch (GLib.Error e) {
            check (@"$(entry.title) builds$suffix", false, e.message);
            continue;
        }
        check (@"$(entry.title) builds$suffix", content != null);
        var b = new Built ();
        b.page = entry;
        b.content = content;
        b.lives = lives_in (content);
        built.add (b);
        idle_for (0.01);
    }
    wait_until (() => {
        foreach (var b in built)
            foreach (var lv in b.lives)
                if (live_state (lv) == "loading")
                    return false;
        return true;
    }, WAIT_S);
    foreach (var b in built) {
        for (var n = 0; n < b.lives.length; n++) {
            var state = live_state (b.lives[n]);
            var name = "%s shows its live data%s%s".printf (b.page.title,
                                                          b.lives.length > 1 ? " (%d)".printf (n + 1) : "", suffix);
            check (name, state == "loaded", state == "error" ? "reading its data failed (its error is on stderr)"
                                                             : "still loading after %g s".printf (WAIT_S));
        }
    }
}

/* Printing → Start it (CUPS off): once the service is started, the page looks again. It
 * once stayed on "Printing is off" until Settings was opened again. lpstat and the pop-up
 * are stand-ins (the scheduler "isn't running"), so this runs without CUPS. */
void printing_start (Window.Window win) {
    Gtk.Widget content;
    try {
        content = PagePrinting.printing_page (win);
    } catch (GLib.Error e) {
        check ("Printing: with CUPS off, the page offers Start it", false, e.message);
        return;
    }
    Gtk.Button? start = null;
    wait_until (() => {
        foreach (var w in walk (content))
            if (w is Gtk.Button && ((Gtk.Button) w).get_label () == "Start it")
                start = (Gtk.Button) w;
        return start != null;
    }, 3);
    check ("Printing: with CUPS off, the page offers Start it", start != null, joined (calls ()));
    if (start == null)
        return;
    var asked = count_calls ("lpstat -v");
    start.clicked ();
    wait_until (() => count_calls ("lpstat -v") > asked, 3);
    check ("Printing: Start it starts CUPS in a pop-up", count_calls ("popup.sh rice-popup Start printing") == 1,
           joined (calls ()));
    check ("Printing: once the service is started, the page looks again", count_calls ("lpstat -v") > asked,
           "asked %d times".printf (count_calls ("lpstat -v")));
}

// ── the window (window.vala) ──

void window_checks (Window.Window win) {
    string[] ids = {}, want = {};
    foreach (var p in Window.PAGES ())
        ids += p.id;
    foreach (var id in PAGE_IDS)
        want += id;
    check ("the window lists window.vala's pages, in its order", joined (ids) == joined (want), joined (ids));
    string[] not_once = {};
    foreach (var id in ids) {
        var times = 0;
        foreach (var t in Window.TABS ())
            foreach (var p in t.pages)
                if (p == id)
                    times++;
        if (times != 1)
            not_once += "%s: %d".printf (id, times);
    }
    check ("every page is in a tab, once", not_once.length == 0, joined (not_once));
    win.show_page ("nope");
    check ("an unknown page opens the first", win.stack.get_visible_child_name () == ids[0],
           win.stack.get_visible_child_name ());
    string[] opened = {}, first = {};   // the tabs whose id is no page's
    foreach (var t in Window.TABS ())
        if (!(t.id in ids)) {
            win.last.remove (t.id);
            win.show_page (t.id);
            opened += win.stack.get_visible_child_name ();
            first += t.pages[0];
        }
    check ("a tab's id opens its first page", first.length > 1 && joined (opened) == joined (first), joined (opened) + " " + joined (first));
}

// ── core (core.vala) ──

void core_checks (Window.Window win) {
    var r = Core.run ({"hyppuccin-no-such-program"});
    check ("run: a program that isn't there fails, saying it isn't installed",
           r.returncode == 1 && r.stderr == "hyppuccin-no-such-program isn't installed. Install it, then try again.",
           "%d %s".printf (r.returncode, r.stderr));
    var t = get_monotonic_time ();
    r = Core.run ({"sleep", "30"}, 1);
    check ("run: a program past its time is stopped, and fails, saying it didn't answer", r.returncode == 1
           && r.stderr == "sleep didn't answer in 1 second. Try again." && get_monotonic_time () - t < 10 * TimeSpan.SECOND,
           "%d %s".printf (r.returncode, r.stderr));
    t = get_monotonic_time ();
    r = Core.run ({"sh", "-c", "exec sleep 30 >&- 2>&-"}, 1);
    check ("…also one that closes its output and goes on", r.returncode == 1
           && r.stderr == "sh didn't answer in 1 second. Try again." && get_monotonic_time () - t < 10 * TimeSpan.SECOND,
           "%d %s".printf (r.returncode, r.stderr));
    int[] ends = new int[2];   // a stdin of our own: ./test's may be /dev/null already
    var stdin_was = Posix.dup (0);
    Posix.pipe (ends);
    Posix.dup2 (ends[0], 0);
    r = Core.run ({"sh", "-c", "readlink /proc/self/fd/0"});
    Posix.dup2 (stdin_was, 0);
    foreach (var fd in new int[] {ends[0], ends[1], stdin_was})
        Posix.close (fd);
    check ("run: a program reads nothing from the terminal", r.stdout == "/dev/null\n", r.stdout + r.stderr);
    var g = Core.gist (new Core.Result ({"/x/bin/rice", "apply"}, 1, "", "Drew 3 files\nrice: rice.toml, line 3: a value TOML "
                                        + "can't read (text needs quotes). Fix it, then run rice apply again.\n"));
    check ("gist: a program's last line, without its name or what to do, to go in a sentence of Settings' own",
           g == "rice.toml, line 3: a value TOML can't read (text needs quotes)", g);
    string ns = "it read", held = "it read";
    try {
        Toml.parse ("a = 1\nb = what\n");
    } catch (Toml.Error e) {
        held = Core.not_saved (e);   // rice.toml reads: the new value is at fault
        var kept = Common.read (Core.LEAD ()) ?? "";
        write (Core.LEAD (), "a = 1\nb = what\n");
        ns = Core.not_saved (e);
        write (Core.LEAD (), kept);
    }
    check ("not_saved: a value TOML can't hold isn't blamed on rice.toml",
           held == "Not saved: rice.toml can't hold that value. Change it, then try again.", held);
    var nf = Core.not_saved (new FileError.FAILED ("couldn't write ~/x (permission denied)"));
    var nn = Core.not_saved (new FileError.NOENT ("Failed to open file “/x/rice.toml”: No such file or directory"));
    check ("not_saved: says where rice.toml doesn't read, why it couldn't be written or read, and what to do",
           ns == "Not saved: rice.toml, line 2: a value TOML can't read (text needs quotes). Fix it, then try again."
           && nf == "Not saved: couldn't write ~/x (permission denied). Fix that, then try again."
           && nn == "Not saved: couldn't read rice.toml (no such file or directory). Put it back, then try again.",
           ns + " / " + nf + " / " + nn);
    r = Core.run ({"sh", "-c", "echo out; echo err >&2; exit 3"});
    check ("run: what it printed, and its exit status", r.returncode == 3 && r.stdout == "out\n" && r.stderr == "err\n",
           "%d %s %s".printf (r.returncode, r.stdout, r.stderr));
    check ("last_line: the gist of a failure", Core.last_line (new Core.Result ({}, 1, "", "a\nb\n")) == "b"
           && Core.last_line (new Core.Result ({}, 1, "", "")) == "?");
    check ("quote: one word for a shell", Common.quote ("abc") == "abc" && Common.quote ("") == "''"
           && Common.quote ("a b'c") == "'a b'\"'\"'c'", Common.quote ("a b'c"));
    check ("plural and thousands", Core.plural (1, "file") == "1 file" && Core.plural (2, "file") == "2 files"
           && Core.thousands (1234567) == "1 234 567", Core.thousands (1234567));
    var script = Core.popup_script ("Test", "echo hi");
    check ("popup_script: the command, then Done.", "echo hi" in script && "Done." in script, script);

    // a save writes rice.toml, then (APPLY_MS later) runs rice apply and says so
    var status = Core.applier.status;
    var applied = count_calls ("rice apply");
    Core.save ("accessibility", "reduce_motion", Core.bool_value (true));
    check ("save: written to rice.toml", Core.flag (table_now ("accessibility"), "reduce_motion"),
           said (table_now ("accessibility").get_member ("reduce_motion")));
    if (!check_ok ("save: says it's applying", status != null && status.get_label () == "Saved · applying…",
                   status != null ? status.get_label () : "no status line"))
        return;
    wait_until (() => status.get_label ().has_prefix ("Applied"), 5);
    check ("save: then runs rice apply, and says when it's applied",
           count_calls ("rice apply") == applied + 1 && status.get_label ().has_prefix ("Applied "),
           "%s; %d rice apply".printf (status.get_label (), count_calls ("rice apply") - applied));
    write (Path.build_filename (WORLD, "rice-fails"), "");
    Core.save ("accessibility", "reduce_motion", Core.bool_value (false));
    wait_until (() => status.get_label ().has_prefix ("Saved, but"), 5);
    check ("save: a rice apply that fails says why, in its own words",
           status.get_label () == "Saved, but rice apply failed: it broke. Run rice apply in a terminal to see why."
           && status.has_css_class ("bad"), status.get_label ());
    FileUtils.unlink (Path.build_filename (WORLD, "rice-fails"));
    Core.save ("hyppuccin_test", "x", Core.bool_value (true));
    check ("save: a section rice.toml doesn't have yet is added", Core.flag (table_now ("hyppuccin_test"), "x"),
           Json.to_string (new Json.Node.alloc ().init_object (lead_now ()), false));
    wait_until (() => Core.applier.src == 0 && !Core.applier.running && status.get_label ().has_prefix ("Applied"),
                1.5);   // its rice apply
}

/* rice apply while another one runs, and on the way out: no change is left without its own.
 * rice's stand-in goes on for as long as WORLD/rice-holds is there (10 s at most). */
void apply_checks () {
    var a = Core.applier;
    var holds = Path.build_filename (WORLD, "rice-holds");
    var rice = Path.build_filename (TREE, "bin/rice");
    var before = Common.read (rice) ?? "";
    stand_in (Path.build_filename (TREE, "bin"), "rice",
              "n=0; while [ -e '%s' ] && [ $n -lt 200 ]; do sleep 0.05; n=$((n+1)); done".printf (holds));
    SourceFunc at_rest = () => a.src == 0 && !a.running && !a.again;
    if (!check_ok ("apply: nothing waits before these checks", wait_until (() => at_rest (), 5)))
        return;

    write (holds, "");
    var n = count_calls ("rice apply");
    a.soon ();
    wait_until (() => count_calls ("rice apply") == n + 1, 5);
    a.soon ();
    wait_until (() => a.again, 5);
    var one = count_calls ("rice apply") == n + 1;
    FileUtils.unlink (holds);
    wait_until (() => count_calls ("rice apply") == n + 2 && at_rest (), 5);
    check ("apply: a change saved while rice apply runs gets its own, once the first is done",
           one && count_calls ("rice apply") == n + 2, "%d more, %d while it ran".printf (count_calls ("rice apply") - n, one ? 1 : 0));

    n = count_calls ("rice apply");
    a.soon ();
    a.flush ();
    a.flush ();   // nothing waits any more
    wait_until (() => count_calls ("rice apply") > n, 5);
    idle_for (Core.Applier.APPLY_MS / 1000.0 + 0.2);   // when the change's own would have come
    check ("apply: closing Settings applies a change that waits, once", a.src == 0 && count_calls ("rice apply") == n + 1,
           "%d more".printf (count_calls ("rice apply") - n));

    write (holds, "");
    n = count_calls ("rice apply");
    a.soon ();
    wait_until (() => count_calls ("rice apply") == n + 1, 5);
    a.soon ();
    wait_until (() => a.again, 5);
    a.flush ();
    check ("apply: …and one saved while rice apply runs", wait_until (() => count_calls ("rice apply") == n + 2, 5) && !a.again,
           "%d more".printf (count_calls ("rice apply") - n));
    FileUtils.unlink (holds);
    wait_until (() => at_rest (), 5);
    write (rice, before, 0755);
}

// ── Undo on these pages ──

void undo_checks (Window.Window win) {
    // Bar: Show all
    win.show_page ("bar");
    filled (win);
    var before = texts_now ("bar", "collapsed");
    var show_all = button (page_of (win), "Show all");
    if (check_ok ("bar: Show all is there, with icons behind ‹ (else it proves nothing)",
                  show_all != null && before.length > 0, joined (before))) {
        show_all.clicked ();
        wait_until (() => texts_now ("bar", "collapsed").length == 0 && undo_offered (page_of (win)), 5);
        check ("bar: Show all brings every icon into view", texts_now ("bar", "collapsed").length == 0,
               joined (texts_now ("bar", "collapsed")));
        check ("bar: its line offers Undo", undo_offered (page_of (win)), lines_said (page_of (win)));
        check ("bar: Ctrl + Z is handled", ctrl_z (win));
        wait_until (() => joined (texts_now ("bar", "collapsed")) == joined (before) && show_all.get_sensitive ()
                    && !undo_offered (page_of (win)), 0.3);
        check ("bar: the same icons are behind ‹ again", joined (texts_now ("bar", "collapsed")) == joined (before),
               joined (texts_now ("bar", "collapsed")));
        check ("bar: Show all works again, the Undo gone", show_all.get_sensitive () && !undo_offered (page_of (win)),
               lines_said (page_of (win)));
    }

    // Home cleanup: what a removed app left goes to the Trash, and comes back
    win.show_page ("cleanup");
    Gtk.Widget? r = null;
    wait_until (() => (r = row_titled (page_of (win), "hyppuccin-test-app")) != null, 5);
    var dated = false;
    foreach (var w in walk (r))
        if (w is Gtk.Label && ((Gtk.Label) w).get_label () == "Removed on 1 Dec 2026")
            dated = true;
    check ("cleanup: the removed app is listed, with the day it went", r != null && dated,
           r != null ? "no date" : "not listed");
    string?[] shas = {};
    foreach (var f in CLEANED)
        shas += sha (f);
    var trash = Path.build_filename (Environment.get_user_data_dir (), "Trash/files");
    var move = r != null ? button (r, null, "Move to Trash") : null;
    if (check_ok ("cleanup: the app's row has Move to Trash", move != null)) {
        move.clicked ();
        wait_until (() => line_row (page_of (win)) != null, 5);
        wait_until (() => {
            var gone = true;
            foreach (var f in CLEANED)
                gone = gone && !FileUtils.test (f, FileTest.EXISTS);
            var line = line_row (page_of (win));
            return gone && listdir (trash).length == 3 && line != null && neighbours (line) == "None|hyppuccin-test-old"
                   && row_titled (page_of (win), "hyppuccin-test-app") == null && undo_offered (page_of (win));
        }, 0.3);
        var trashed = listdir (trash);
        var left = false;
        foreach (var f in CLEANED)
            left = left || FileUtils.test (f, FileTest.EXISTS);
        check ("cleanup: what it left is in the Trash, nothing of it where it was", !left && trashed.length == 3,
               joined (trashed));
        var lr = line_row (page_of (win));
        check ("cleanup: the line takes the app's place, above the other app",
               lr != null && neighbours (lr) == "None|hyppuccin-test-old"
               && row_titled (page_of (win), "hyppuccin-test-app") == null, lr != null ? neighbours (lr) : "no line");
        check ("cleanup: the line offers Undo", undo_offered (page_of (win)), lines_said (page_of (win)));
        check ("cleanup: Ctrl + Z is handled", ctrl_z (win));
        wait_until (() => row_titled (page_of (win), "hyppuccin-test-app") != null, 5);
        wait_until (() => {
            var back = true;
            for (var i = 0; i < CLEANED.length; i++)
                back = back && sha (CLEANED[i]) == shas[i];
            return back && listdir (trash).length == 0 && line_label (page_of (win)) == null;
        }, 0.3);
        var same = true;
        for (var i = 0; i < CLEANED.length; i++)
            same = same && sha (CLEANED[i]) == shas[i];
        check ("cleanup: everything is back, the same bytes, the Trash empty again",
               same && listdir (trash).length == 0, joined (listdir (trash)));
        check ("cleanup: listed again, the line gone", row_titled (page_of (win), "hyppuccin-test-app") != null
               && line_label (page_of (win)) == null, lines_said (page_of (win)));
    }
}

bool check_ok (string name, bool ok, string? detail = "") {
    check (name, ok, detail);
    return ok;
}

string[] listdir (string path) {
    string[] out_ = {};
    try {
        var d = Dir.open (path);
        string? n;
        while ((n = d.read_name ()) != null)
            out_ += n;
    } catch (FileError e) {
    }
    return out_;
}

// ── controls save when touched ──

void saving_checks (Window.Window win) {
    win.show_page ("a11y");
    filled (win);
    var sw = (Gtk.Switch?) control (page_of (win), "Reduce motion", typeof (Gtk.Switch));
    if (check_ok ("Accessibility: the Reduce motion switch is there", sw != null)) {
        var was = Core.flag (table_now ("accessibility"), "reduce_motion");
        sw.active = !was;
        wait_until (() => {
            var saved = table_now ("accessibility").get_member ("reduce_motion");
            return saved != null && saved.get_value_type () == typeof (bool) && saved.get_boolean () == !was;
        }, 0.3);
        var now = table_now ("accessibility").get_member ("reduce_motion");
        check ("a switch saves", now != null && now.get_value_type () == typeof (bool) && now.get_boolean () == !was,
               said (now));
        sw.active = was;
        wait_until (() => {
            var saved = table_now ("accessibility").get_member ("reduce_motion");
            return saved != null && saved.get_value_type () == typeof (bool) && saved.get_boolean () == was;
        }, 0.3);
        now = table_now ("accessibility").get_member ("reduce_motion");
        check ("…and saves again when switched back", now != null && now.get_value_type () == typeof (bool)
               && now.get_boolean () == was, said (now));
    }

    win.show_page ("weather");
    filled (win);
    var dd = (Gtk.DropDown?) control (page_of (win), "Units", typeof (Gtk.DropDown));
    if (check_ok ("Weather: the Units dropdown is there", dd != null)) {
        var units = Core.text (table_now ("weather"), "units");
        var other = units == "metric" ? "imperial" : "metric";
        dd.selected = other == "metric" ? 0 : 1;
        wait_until (() => Core.text (table_now ("weather"), "units") == other && Weather.IMPERIAL == (other == "imperial"),
                    0.3);
        check ("a dropdown saves", Core.text (table_now ("weather"), "units") == other,
               Core.text (table_now ("weather"), "units"));
        // the city check's line (°C or °F) once kept the units it started with
        check ("…and the city check's line takes the new units at once", Weather.IMPERIAL == (other == "imperial"),
               Weather.IMPERIAL.to_string ());
    }

    win.show_page ("bar");
    filled (win);
    dd = (Gtk.DropDown?) control (page_of (win), "Second clock", typeof (Gtk.DropDown));
    var name = (Gtk.Entry?) control (page_of (win), "Its name", typeof (Gtk.Entry));
    if (check_ok ("Bar: the second clock's time zone and name are there", dd != null && name != null)) {
        var model = (Gtk.StringList) dd.model;
        string[] zones = {};
        for (uint i = 0; i < model.get_n_items (); i++)
            zones += model.get_string (i);
        var odd = false;
        foreach (var z in zones)
            odd = odd || z.has_prefix ("Etc") || z.has_prefix ("GMT") || z.has_prefix ("Japan");
        check ("…the time zones, by city, after None", zones.length > 0 && zones[0] == "None"
               && "Tokyo (Asia)" in zones && "London (Europe)" in zones
               && "Buenos Aires (America/Argentina)" in zones && !odd,
               joined (zones.length > 3 ? zones[0:3] : zones));
        var tokyo = 0;
        for (var i = 0; i < zones.length; i++)
            if (zones[i] == "Tokyo (Asia)")
                tokyo = i;
        dd.selected = tokyo;
        wait_until (() => Core.text (table_now ("bar"), "second_clock") == "Asia/Tokyo" && name.sensitive
                    && name.placeholder_text == "Tokyo", 0.3);
        check ("a time zone saves", Core.text (table_now ("bar"), "second_clock") == "Asia/Tokyo",
               Core.text (table_now ("bar"), "second_clock"));
        check ("…and the name field offers its city", name.sensitive && name.placeholder_text == "Tokyo",
               name.placeholder_text ?? "None");
        name.text = "Kyoto";
        name.activate ();
        wait_until (() => Core.text (table_now ("bar"), "second_clock_name") == "Kyoto", 5);
        check ("a text field saves on Enter", Core.text (table_now ("bar"), "second_clock_name") == "Kyoto",
               Core.text (table_now ("bar"), "second_clock_name"));
        dd.selected = 0;
        wait_until (() => {
            var bar = table_now ("bar");
            return bar.has_member ("second_clock") && Core.text (bar, "second_clock", "x") == "" && !name.sensitive;
        }, 0.3);
        var b = table_now ("bar");
        check ("None: no second clock, and no name to give", b.has_member ("second_clock")
               && Core.text (b, "second_clock", "x") == "" && !name.sensitive, Core.text (b, "second_clock", "None"));
    }

    Core.save ("bar", "second_clock", Core.str_value ("Etc/GMT-9"));   // typed by hand: not in the list
    win.forget ("bar");
    win.show_page ("bar");
    filled (win);
    dd = (Gtk.DropDown?) control (page_of (win), "Second clock", typeof (Gtk.DropDown));
    var shows = dd != null && dd.selected_item != null ? ((Gtk.StringObject) dd.selected_item).string : "";
    check ("Bar: a time zone typed by hand is shown, and can be turned off:", shows == "Etc/GMT-9", shows);
    if (dd != null)
        dd.selected = 0;
    check ("…it can", wait_until (() => Core.text (table_now ("bar"), "second_clock", "x") == "", 3),
           Core.text (table_now ("bar"), "second_clock", "x"));

    var icons = (Gtk.SpinButton?) control (page_of (win), "Visible icons", typeof (Gtk.SpinButton));
    if (check_ok ("Bar: the Visible icons spin button is there", icons != null)) {
        var hidden = texts_now ("bar", "hidden");
        string[] in_view = {};
        foreach (var n in PageBar.STATUS ())
            if (!(n in hidden))
                in_view += n;
        var n = icons.get_value () != 2 ? 2 : 3;
        icons.set_value (n);
        wait_until (() => joined (texts_now ("bar", "collapsed")) == joined (in_view[n:in_view.length])
                    && (int) icons.get_value () == n, 0.3);
        var collapsed = texts_now ("bar", "collapsed");
        check (@"Visible icons applies at once: the first $n in view, the rest behind ‹",
               joined (collapsed) == joined (in_view[n:in_view.length]) && (int) icons.get_value () == n,
               "%s %g".printf (joined (collapsed), icons.get_value ()));
    }
}

// ── Ctrl + Z in a text field (Bar's Its name), then the page's Undo ──
// Hyprland sends no keys here (hyprctl dispatch would act on the session): the window's
// own handlers get the key as GTK hands it to them, and the field's Ctrl + Z is its
// text.undo, the action GTK's own binding runs.

/* Ctrl + Z as GTK passes it along: the window's capture phase, then the focused text
 * field's own binding (its undo), else the window's last handler. */
void press_ctrl_z (Window.Window win) {
    var ctrl = Gdk.ModifierType.CONTROL_MASK;
    if (win.first_key (Gdk.Key.z, 0, ctrl))
        return;
    var focus = win.get_focus ();
    if (focus is Gtk.Text)
        focus.activate_action ("text.undo", null);   // a text field takes every Ctrl + Z
    else
        win.on_key (Gdk.Key.z, 0, ctrl);
}

void keys_checks (Window.Window win) {
    win.show_page ("bar");
    filled (win);
    var dd = (Gtk.DropDown?) control (page_of (win), "Second clock", typeof (Gtk.DropDown));
    var name = (Gtk.Entry?) control (page_of (win), "Its name", typeof (Gtk.Entry));
    var show_all = button (page_of (win), "Show all");
    var before = texts_now ("bar", "collapsed");
    if (!check_ok ("there are icons behind ‹ to show (else the rest proves nothing)",
                   dd != null && name != null && show_all != null && before.length > 0, joined (before)))
        return;
    var model = (Gtk.StringList) dd.model;
    for (uint i = 0; i < model.get_n_items (); i++)
        if (model.get_string (i) == "Tokyo (Asia)")
            dd.selected = i;
    wait_until (() => Core.text (table_now ("bar"), "second_clock") == "Asia/Tokyo" && name.sensitive, 5);
    show_all.clicked ();
    wait_until (() => texts_now ("bar", "collapsed").length == 0 && undo_offered (page_of (win)), 5);
    name.grab_focus ();
    wait_until (() => win.get_focus () is Gtk.Text && win.get_focus ().is_ancestor (name), 5);
    var field = win.get_focus ();
    if (!check_ok ("the name field has the focus (else nothing more is typed)", field is Gtk.Text
                   && field.is_ancestor (name), field != null ? field.get_type ().name () : "None"))
        return;
    var was = name.text;
    // typed, as a key press types: at the cursor (the end), one action to undo
    ((Gtk.Text) field).set_position (-1);
    Signal.emit_by_name (field, "insert-at-cursor", "ab");
    wait_until (() => name.text == was + "ab", 5);
    check ("typing reaches the name field", name.text == was + "ab", name.text);
    press_ctrl_z (win);
    wait_until (() => name.text == was && texts_now ("bar", "collapsed").length == 0, 5);
    check ("Ctrl + Z in the field undoes the typing", name.text == was, name.text);
    check ("…and leaves Show all alone", texts_now ("bar", "collapsed").length == 0,
           joined (texts_now ("bar", "collapsed")));
    press_ctrl_z (win);
    wait_until (() => joined (texts_now ("bar", "collapsed")) == joined (before) && !undo_offered (page_of (win)), 5);
    check ("the next Ctrl + Z, with nothing left to undo in the field, is the page's Undo",
           joined (texts_now ("bar", "collapsed")) == joined (before), joined (texts_now ("bar", "collapsed")));
    check ("…and the Undo offer is gone", !undo_offered (page_of (win)), lines_said (page_of (win)));
    show_all.clicked ();
    wait_until (() => texts_now ("bar", "collapsed").length == 0 && undo_offered (page_of (win)), 5);
    show_all.grab_focus ();
    press_ctrl_z (win);
    wait_until (() => joined (texts_now ("bar", "collapsed")) == joined (before), 5);
    check ("off the field, Ctrl + Z is the page's Undo at once",
           joined (texts_now ("bar", "collapsed")) == joined (before), joined (texts_now ("bar", "collapsed")));
    var handled = win.on_key (Gdk.Key.z, 0, Gdk.ModifierType.CONTROL_MASK);
    idle_for (0.4);
    check ("Ctrl + Z with nothing to undo changes nothing", !handled
           && joined (texts_now ("bar", "collapsed")) == joined (before) && name.text == was);
}

// ── these pages' own buttons: Health check's Verify, Weather's city check ──

void page_checks (Window.Window win) {
    win.show_page ("health");
    Gtk.Button? verify = null;
    wait_until (() => (verify = button (page_of (win), "Verify")) != null, 5);
    check ("Health check: every check is listed, a filesystem with Verify, the log with Show",
           verify != null && button (page_of (win), "Show") != null && row_titled (page_of (win), "Test SSD") != null,
           lines_said (page_of (win)));
    if (verify != null) {
        var looked = AtomicInt.get (ref looks);
        verify.clicked ();
        wait_until (() => AtomicInt.get (ref looks) > looked, 5);
        check ("Health check: Verify checks / in a pop-up", count_calls ("popup.sh rice-popup Verify / bash -c") == 1,
               joined (calls ()));
        check ("…and looks again once it's done", AtomicInt.get (ref looks) > looked);
    }

    win.show_page ("weather");
    filled (win);
    var entry = (Gtk.Entry?) control (page_of (win), "City", typeof (Gtk.Entry));
    if (!check_ok ("Weather: the City field is there", entry != null))
        return;
    entry.text = "Lisbon";
    entry.activate ();
    wait_until (() => Core.text (table_now ("weather"), "city") == "Lisbon", 5);
    var lab = line_label (page_of (win));
    check ("Weather: a city wttr.in knows is saved, with its weather on the line",
           Core.text (table_now ("weather"), "city") == "Lisbon" && lab != null
           && "Lisbon, Lisboa, Portugal ·" in lab.get_label () && "Sunny" in lab.get_label () && !lab.has_css_class ("bad"),
           lab != null ? lab.get_label () : "no line");
    check ("…and the bar's cache has it", FileUtils.test (Weather.cache_path ("Lisbon"), FileTest.EXISTS),
           Weather.cache_path ("Lisbon"));
    entry.text = "Atlantis";
    entry.activate ();
    wait_until (() => (lab = line_label (page_of (win))) != null && lab.has_css_class ("bad"), 5);
    check ("Weather: a city it doesn't know says so, and the bar keeps the old one",
           lab != null && lab.get_label () == "wttr.in doesn't know Atlantis. Check the spelling, or try a town nearby. "
           + "The bar keeps Lisbon." && Core.text (table_now ("weather"), "city") == "Lisbon",
           lab != null ? lab.get_label () : "no line");
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = Common.read (lead) ?? "";
    write (lead, "broken = = 1\n");
    entry.text = "Lisbon";
    entry.activate ();
    wait_until (() => (lab = line_label (page_of (win))) != null && !("Atlantis" in lab.get_label ()) && !("ooking" in lab.get_label ()), 5);
    write (lead, good);
    check ("Weather: a city that couldn't be saved says so, and not its weather", lab != null && lab.has_css_class ("bad")
           && !("Sunny" in lab.get_label ()), lab != null ? lab.get_label () : "no line");
}

// ── things that change while a page is open ──

/* The stand-in rice, failing as WORLD/rice-fails has it, and for `rice theme` first
 * writing the theme, as the real one does before its apply. */
void rice_theme_writes (bool on) {
    stand_in (Path.build_filename (TREE, "bin"), "rice",
              (on ? "[ \"$1\" = theme ] && sed -i \"s/^theme *=.*/theme = \\\"$2\\\"/\" '%s/rice.toml'\n".printf (TREE) : "")
              + "[ -e '%s/rice-fails' ] && { echo 'it broke' >&2; exit 1; }".printf (WORLD));
}

void theme_checks (Window.Window win) {
    var status = Core.applier.status;
    var theme = Core.text (lead_now (), "theme");
    var names = Core.theme_names ();
    var other = names[0] != theme ? names[0] : names[1];
    win.show_page ("appearance");
    filled (win);
    Core.switch_theme (win, other, "appearance");
    win.show_page ("bar");
    wait_until (() => status.get_label () == "Theme: " + other, 5);
    check ("a theme switch leaves you on the page you went to meanwhile", win.stack.get_visible_child_name () == "bar",
           win.stack.get_visible_child_name ());

    // a switch that fails: the old theme can be picked again
    win.show_page ("appearance");
    filled (win);
    var fails = Path.build_filename (WORLD, "rice-fails");
    write (fails, "");
    var dd = (Gtk.DropDown?) control (page_of (win), "Colour theme", typeof (Gtk.DropDown));
    if (!check_ok ("Appearance: the Colour theme dropdown is there", dd != null))
        return;
    var at = dd.selected;
    dd.selected = at == 0 ? 1 : 0;
    // its own words: an apply of the checks before, still to run, fails here too
    wait_until (() => status.get_label ().has_prefix ("Theme not switched"), 5);
    check ("a theme that isn't switched says why", status.get_label () == "Theme not switched: it broke. Fix that, then try again.", status.get_label ());
    var asked = count_calls ("rice theme " + theme);
    dd.selected = at;
    wait_until (() => count_calls ("rice theme " + theme) > asked, 5);
    check ("…and the theme you had can be picked again", count_calls ("rice theme " + theme) == asked + 1,
           joined (calls ()));
    wait_until (() => status.has_css_class ("bad"), 5);

    // rice writes the theme, then its apply fails: it's switched, and the line doesn't deny it
    rice_theme_writes (true);
    Core.switch_theme (win, other, "appearance");
    wait_until (() => status.has_css_class ("bad"), 5);
    check ("a theme that's saved, but whose apply failed, says so",
           Core.text (lead_now (), "theme") == other
           && status.get_label () == "Saved, but rice apply failed: it broke. Run rice apply in a terminal to see why.",
           status.get_label ());
    FileUtils.unlink (fails);
    Core.switch_theme (win, theme, "appearance");
    wait_until (() => status.get_label () == "Theme: " + theme, 5);
    rice_theme_writes (false);
}

/* rice.toml's [bar] edited by hand while the Bar page is open. */
void bar_meanwhile_checks (Window.Window win) {
    win.show_page ("bar");
    filled (win);
    var lead = Path.build_filename (TREE, "rice.toml");
    var hidden = texts_now ("bar", "hidden"), behind = texts_now ("bar", "collapsed");
    var sw = (Gtk.Switch?) control (page_of (win), "Weather", typeof (Gtk.Switch));
    if (!check_ok ("Bar: the Weather switch is there", sw != null))
        return;
    try {
        Leadfile.set_key (lead, "bar", "hidden", Core.list_value ({"bat", "bat"}));
        sw.active = false;
        wait_until (() => "weather" in texts_now ("bar", "hidden"), 5);
        check ("Bar: an icon hidden by hand in rice.toml meanwhile stays hidden",
               joined (texts_now ("bar", "hidden")) == "[bat, weather]", joined (texts_now ("bar", "hidden")));
        Leadfile.set_key (lead, "bar", "hidden", Core.list_value ({"bat", "bat"}));
        var row = row_titled (page_of (win), "Battery");
        button (row, "Show").clicked ();
        check ("Bar: an icon listed twice by hand shows again at one click", texts_now ("bar", "hidden").length == 0,
               joined (texts_now ("bar", "hidden")));
        Leadfile.set_key (lead, "bar", "hidden", Core.list_value ({"bat"}));
        var spin = (Gtk.SpinButton) control (page_of (win), "Visible icons", typeof (Gtk.SpinButton));
        spin.set_value (spin.get_value () + 1);
        check ("Bar: …and stays hidden when Visible icons changes", undo_offered (page_of (win))
               && joined (texts_now ("bar", "hidden")) == "[bat]", joined (texts_now ("bar", "hidden")));
        Leadfile.set_key (lead, "bar", "hidden", Core.list_value ({"bat", "weather"}));
        button (row, "Show").clicked ();
        check ("Bar: one icon shown leaves the others as rice.toml has them, and the Undo from before goes",
               joined (texts_now ("bar", "hidden")) == "[weather]" && !undo_offered (page_of (win)),
               joined (texts_now ("bar", "hidden")) + " " + lines_said (page_of (win)));
        Leadfile.set_key (lead, "bar", "hidden", Core.list_value (hidden));
        Leadfile.set_key (lead, "bar", "collapsed", Core.list_value (behind));
    } catch (GLib.Error e) {
        check ("the scratch rice.toml takes hidden icons", false, e.message);
    }
    win.forget ("bar");
}

/* Two cities asked for, the first one's answer coming last. */
void weather_race_checks (Window.Window win) {
    var bin = Path.build_filename (WORLD, "bin");
    stand_in (bin, "curl", "case \"$*\" in *wttr.in/Slowtown*) sleep 1 ;; esac\ncat <<'EOF'\n%s\nEOF\nprintf 200".printf (WTTR));
    win.show_page ("weather");
    filled (win);
    var entry = (Gtk.Entry?) control (page_of (win), "City", typeof (Gtk.Entry));
    if (!check_ok ("Weather: the City field is there again", entry != null))
        return;
    var saved = Core.text (table_now ("weather"), "city");   // neither of the two
    entry.text = "Slowtown";
    entry.activate ();
    entry.text = "Porto";
    entry.activate ();
    // both answers in: each is in the bar's cache just before the page hears of it
    var both = wait_until (() => FileUtils.test (Weather.cache_path ("Slowtown"), FileTest.EXISTS)
                                 && Core.text (table_now ("weather"), "city") != saved, 5);
    idle_for (0.2);
    check ("Weather: the city asked for last is saved, though another's answer came later",
           both && Core.text (table_now ("weather"), "city") == "Porto", Core.text (table_now ("weather"), "city"));
    Core.save ("weather", "city", Core.str_value (saved));
}

void cleanup_meanwhile_checks (Window.Window win) {
    var old_file = Path.build_filename (WORLD, "home/.config/hyppuccin-test-old/x");
    var trash = Path.build_filename (Environment.get_user_data_dir (), "Trash/files");
    win.forget ("cleanup");
    win.show_page ("cleanup");
    wait_until (() => row_titled (page_of (win), "hyppuccin-test-old") != null, 5);
    var row = row_titled (page_of (win), "hyppuccin-test-app");
    if (!check_ok ("cleanup: both apps are listed again", row != null
                   && row_titled (page_of (win), "hyppuccin-test-old") != null))
        return;

    // an Undo that can't put everything back looks again; another app moved while it looks
    button (row, null, "Move to Trash").clicked ();
    FileUtils.unlink (Path.build_filename (trash, "hyppuccin-test-apprc"));
    ctrl_z (win);
    var lab = line_label (page_of (win));
    check ("cleanup: an Undo that can't put it all back says so, the rest back",
           lab != null && FileUtils.test (CLEANED[0], FileTest.EXISTS) && lines_said (page_of (win)).contains ("Couldn't undo"),
           lines_said (page_of (win)));
    Thread.usleep (400000);   // it has looked; what it found waits for the main loop
    button (row_titled (page_of (win), "hyppuccin-test-old"), null, "Move to Trash").clicked ();
    idle_for (0.6);
    check ("cleanup: an app moved while the page looks isn't listed again",
           !FileUtils.test (old_file, FileTest.EXISTS) && row_titled (page_of (win), "hyppuccin-test-old") == null
           && row_titled (page_of (win), "hyppuccin-test-app") != null, lines_said (page_of (win)));
    ctrl_z (win);
    wait_until (() => row_titled (page_of (win), "hyppuccin-test-old") != null, 5);
    check ("cleanup: …and its Undo still puts it back", FileUtils.test (old_file, FileTest.EXISTS)
           && row_titled (page_of (win), "hyppuccin-test-old") != null, lines_said (page_of (win)));

    write (CLEANED[2], Path.get_basename (CLEANED[2]) + "\n");
    win.forget ("cleanup");
    win.show_page ("cleanup");
    wait_until (() => row_titled (page_of (win), "hyppuccin-test-app") != null, 5);
    // one file lost, another whose place is taken: once that's free, Undo brings back the rest
    button (row_titled (page_of (win), "hyppuccin-test-app"), null, "Move to Trash").clicked ();
    FileUtils.unlink (Path.build_filename (trash, "hyppuccin-test-apprc"));
    var taken = Path.get_dirname (CLEANED[0]);
    write (taken, "in the way\n");
    ctrl_z (win);
    var once = lines_said (page_of (win));
    FileUtils.unlink (taken);
    ctrl_z (win);
    check ("cleanup: an Undo tried again puts back what it can, not held up by what's lost", "Couldn't undo" in once
           && FileUtils.test (CLEANED[0], FileTest.EXISTS) && !("Couldn't undo" in lines_said (page_of (win))),
           once + " " + lines_said (page_of (win)));
    idle_for (0.6);
    win.forget ("cleanup");
    win.show_page ("cleanup");
    wait_until (() => row_titled (page_of (win), "hyppuccin-test-old") != null, 5);

    // installed again since the page looked: what's there is in use
    var package = Path.build_filename (clean_db, "hyppuccin-test-old-1.0-1");
    DirUtils.create_with_parents (package, 0755);
    button (row_titled (page_of (win), "hyppuccin-test-old"), null, "Move to Trash").clicked ();
    idle_for (0.1);
    check ("cleanup: an app installed again meanwhile keeps its files, and the page says why",
           FileUtils.test (old_file, FileTest.EXISTS) && row_titled (page_of (win), "hyppuccin-test-old") == null
           && lines_said (page_of (win)) == "[hyppuccin-test-old is installed again, so its files stay.]",
           lines_said (page_of (win)));
    DirUtils.remove (package);
    // …and a Flatpak
    var home = Path.build_filename (WORLD, "home");
    var kept = home + "/.var/app/org.hyppuccin.Test/data/x";
    write (kept, "x\n");
    win.forget ("cleanup");
    win.show_page ("cleanup");
    wait_until (() => row_titled (page_of (win), "org.hyppuccin.Test") != null, 5);
    var flat = row_titled (page_of (win), "org.hyppuccin.Test");
    if (check_ok ("cleanup: a Flatpak that's gone is listed", flat != null, texts (page_of (win)))) {
        DirUtils.create_with_parents (home + "/.local/share/flatpak/app/org.hyppuccin.Test", 0755);
        button (flat, null, "Move to Trash").clicked ();
        idle_for (0.1);
        check ("cleanup: a Flatpak installed again meanwhile keeps its files", FileUtils.test (kept, FileTest.EXISTS)
               && "is installed again" in lines_said (page_of (win)), lines_said (page_of (win)));
        DirUtils.remove (home + "/.local/share/flatpak/app/org.hyppuccin.Test");
    }
    FileUtils.unlink (kept);
    DirUtils.remove (home + "/.var/app/org.hyppuccin.Test/data");
    DirUtils.remove (home + "/.var/app/org.hyppuccin.Test");
    write (CLEANED[2], Path.get_basename (CLEANED[2]) + "\n");
    write (old_file, "x\n");
    win.forget ("cleanup");
}

/* A mount point's name is the drive's label: anything, "$(…)" too. */
void verify_name_check () {
    var bin = Path.build_filename (WORLD, "bin");
    var ran = Path.build_filename (WORLD, "ran");
    stand_in (bin, "journalctl", "echo 'Error summary: csum=2'");
    var mount = "/run/media/a \"b\" $(touch %s)".printf (ran);
    var r = Core.run ({"bash", "-c", Core.popup_script ("Verify", PageHealthCheck.verify_script (mount, "x.service"), null)}, 10);
    check ("Health check: Verify names a drive as it is, and runs nothing in its name",
           !FileUtils.test (ran, FileTest.EXISTS) && "2 errors found on %s. Back up what's on it.".printf (mount) in r.stderr,
           r.stdout + r.stderr);
    FileUtils.unlink (ran);
    FileUtils.unlink (Path.build_filename (bin, "journalctl"));
}

/* CUPS says it in your language; the page reads the plain one. */
void printing_language_check () {
    var bin = Path.build_filename (WORLD, "bin");
    stand_in (bin, "lpstat", "case \"$LANGUAGE\" in de) device='Gerät für' ;; *) device='device for' ;; esac\n"
              + "case $1 in\n-v) echo \"$device Office: ipp://office.local/ipp/print\" ;;\n"
              + "-p) echo 'printer Office is idle.  enabled since today' ;;\n"
              + "-d) echo 'system default destination: Office' ;;\nesac");
    string? language = Environment.get_variable ("LANGUAGE");
    Environment.set_variable ("LANGUAGE", "de", true);
    var d = PagePrinting.printers ();
    if (language != null)
        Environment.set_variable ("LANGUAGE", language, true);
    else
        Environment.unset_variable ("LANGUAGE");
    check ("Printing: printers are listed in any language", Core.flag (d, "ok")
           && d.get_array_member ("printers").get_length () == 1 && Core.text (d, "default") == "Office",
           Json.to_string (new Json.Node.alloc ().init_object (d), false));
    stand_in (bin, "lpstat", "echo 'lpstat: something to know' >&2\n[ $1 != -v ] || echo 'device for Office: ipp://office.local/ipp/print'");
    d = PagePrinting.printers ();
    check ("Printing: a warning beside the printers doesn't hide them", Core.flag (d, "ok") && d.get_array_member ("printers").get_length () == 1,
           Json.to_string (new Json.Node.alloc ().init_object (d), false));
    stand_in (bin, "lpstat", "exec sleep 5");
    PagePrinting.LPSTAT_WAIT = 1;
    d = PagePrinting.printers ();
    PagePrinting.LPSTAT_WAIT = 10;
    check ("Printing: a service that doesn't answer isn't off", !Core.flag (d, "ok") && Core.flag (d, "late")
           && Core.text (d, "error") == "lpstat didn't answer in 1 second. Try again.", Core.text (d, "error"));
    stand_in (bin, "lpstat", "case $1 in -v) echo 'device for Office: ipp://office.local/ipp/print' ;; -o) exec sleep 5 ;; esac");
    PagePrinting.LPSTAT_WAIT = 1;
    d = PagePrinting.printers ();
    PagePrinting.LPSTAT_WAIT = 10;
    check ("Printing: …nor has it nothing waiting when it stops answering halfway", Core.flag (d, "late"));
    stand_in (bin, "lpstat", "echo 'lpstat: Scheduler is not running.' >&2; exit 1");
    d = PagePrinting.printers ();
    check ("Printing: …and one that's off is", !Core.flag (d, "ok") && !Core.flag (d, "late"));
}

/* Search clicked twice: its two answers are one list. */
void printing_search_check (Window.Window win) {
    var bin = Path.build_filename (WORLD, "bin");
    stand_in (bin, "lpinfo", "echo 'network ipp'; echo 'network dnssd://Office._ipp._tcp.local/'");
    try {
        var content = PagePrinting.printing_page (win);
        Gtk.Button? search = null;
        foreach (var w in walk (content))
            if (w is Gtk.Button && ((Gtk.Button) w).get_label () == "Search")
                search = (Gtk.Button) w;
        if (search == null) {
            check ("Printing: Search twice lists each printer once", false, "no Search button");
            return;
        }
        search.clicked ();
        search.clicked ();
        wait_until (() => count_calls ("lpinfo ") >= 2, 3);
        idle_for (0.3);
        var listed = 0;
        var labels = "";
        foreach (var w in walk (content))
            if (w is Gtk.Label) {
                labels += ((Gtk.Label) w).get_label () + "\n";
                if (((Gtk.Label) w).get_label () == "Office")
                    listed++;
            }
        check ("Printing: Search twice lists each printer once", listed == 1, "listed %d times".printf (listed));
        check ("Printing: what a search found has its check mark", "\xf3\xb0\x84\xac" + "  Found 1 printer." in labels, labels);
        search.clicked ();
        check ("Printing: a new search starts with an empty list", !("Office" in texts (content)), texts (content));
        wait_until (() => count_calls ("lpinfo ") >= 3, 3);
        idle_for (0.3);
    } catch (GLib.Error e) {
        check ("Printing: Search twice lists each printer once", false, e.message);
    }
    stand_in (bin, "lpinfo");
}

/* A search that finds none, then a printer added by its address and Enter: taken, and refused. */
void printing_added (Window.Window win) {
    var bin = Path.build_filename (WORLD, "bin");
    var added = count_calls ("lpadmin -p ");   // the check of two with one name added some
    if (!check_ok ("Printing: lpadmin and lpinfo are stand-ins here (never your printers)", only_stand_ins ({"lpadmin", "lpinfo"})))
        return;
    Gtk.Widget page;
    try {
        page = PagePrinting.printing_page (win);
    } catch (GLib.Error e) {
        check ("Printing: builds to add a printer", false, e.message);
        return;
    }
    any_button (page, "Search").clicked ();
    wait_until (() => "No printers found." in texts (page), 5);
    var headed = false;
    foreach (var t in texts (page).split ("\n"))
        headed = headed || t.up () == "FOUND";
    check ("Printing: a search without an answer says so, and lists nothing", "No printers found." in texts (page) && !headed,
           texts (page));
    Gtk.Entry? address = null;
    foreach (var w in walk (page))
        if (w is Gtk.Entry)
            address = (Gtk.Entry) w;
    address.text = "ipp://attic.local/ipp/print";
    Signal.emit_by_name (address, "activate");
    check ("Printing: Enter adds the printer typed, and the page says so", wait_until (() => "  Added " in texts (page), 5)
           && count_calls ("lpadmin -p ") == added + 1, texts (page));
    stand_in (bin, "lpadmin", "echo 'lpadmin: Unable to connect...' >&2; exit 1");
    Signal.emit_by_name (address, "activate");
    check ("Printing: one CUPS refuses says why, in one sentence", wait_until (() =>
           "CUPS couldn't do it: lpadmin: Unable to connect. Check that" in texts (page), 5), texts (page));
    stand_in (bin, "lpadmin");
}

void about_day_check () {
    var now = new DateTime.local (2026, 12, 22, 8, 0, 0);
    string[] said = {};
    foreach (var t in new DateTime[] {new DateTime.local (2026, 12, 22, 7, 0, 0), new DateTime.local (2026, 12, 21, 23, 0, 0),
                                      new DateTime.local (2026, 12, 21, 1, 0, 0), new DateTime.local (2026, 12, 20, 9, 0, 0),
                                      new DateTime.local (2026, 12, 22, 9, 0, 0)})
        said += PageAbout.ago (t, now);
    check ("About: last update's day is the calendar's (last night is Yesterday)",
           joined (said) == "[Today, Yesterday, Yesterday, 2 days ago, Today]", joined (said));
}

// ── the open window follows rice apply ──

/* rice apply's part here (rice is a stand-in): theme.ini with these lines changed. */
void redraw (string[,] changes) {
    var path = Path.build_filename (TREE, "desktop/theme.ini");
    var text = Common.read (path) ?? "";
    try {
        for (var i = 0; i < changes.length[0]; i++)
            text = new Regex ("^" + changes[i, 0] + "=.*$", RegexCompileFlags.MULTILINE)
                .replace_literal (text, -1, 0, changes[i, 0] + "=" + changes[i, 1]);
    } catch (RegexError e) {
    }
    write (path, text);
}

void follow_checks (Window.Window win) {
    var ini = Path.build_filename (TREE, "desktop/theme.ini");
    var was = Common.read (ini) ?? "";
    win.show_page ("appearance");
    shown (win);
    var page = page_of (win);
    open_all (win);
    var spin = (Gtk.SpinButton?) control (page, "Corner radius", typeof (Gtk.SpinButton));
    var scale = control (page, "Outline opacity", typeof (Gtk.Scale));
    var fonts = control (page, "Interface", typeof (Gtk.DropDown));
    Gtk.Widget? side = null;
    foreach (var w in walk (win))
        if (w.has_css_class ("sidebar"))
            side = w;
    if (!check_ok ("Appearance: the radius, a slider and a font are there", spin != null && scale != null && fonts != null
                   && side != null))
        return;
    spin.grab_focus ();
    var adj = win.built["appearance"].vadjustment;
    adj.value = 60;
    painted (win);
    var at = adj.value;
    var body = Theme.TYPE["body"];
    var fixed = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    fixed.width_request = 100;
    ((Gtk.Box) row_of (spin)).append (fixed);
    redraw ({{"radius", "17"}, {"body", (body + 4).to_string ()}, {"duration", "0"}});
    spin.set_value (spin.get_value () == 17 ? 16 : 17);
    wait_until (() => Core.applier.src == 0 && !Core.applier.running && Core.applier.status.get_label ().has_prefix ("Applied"), 5);
    painted (win);
    check ("a change of radius or text size reaches the open window", "radius: 17px" in win.style.to_string ()
           && side.width_request == 16 * (body + 4) && scale.width_request == 20 * (body + 4)
           && fonts.width_request == 18 * (body + 4),
           "sidebar %d, slider %d, font %d, body %d".printf (side.width_request, scale.width_request, fonts.width_request, body));
    check ("…with the page, the focus and the scroll as they were", page_of (win) == page && adj.value == at && at > 0
           && win.get_focus () != null && win.get_focus ().is_ancestor (spin), "%g, %g".printf (at, adj.value));
    check ("…a width in px as it was", fixed.width_request == 100, "%d".printf (fixed.width_request));
    ((Gtk.Box) row_of (spin)).remove (fixed);
    check ("Reduce motion reaches the pages' fade", win.stack.transition_duration == 0,
           "%u ms".printf (win.stack.transition_duration));
    write (ini, was);
    spin.set_value (4);
    wait_until (() => Core.applier.src == 0 && !Core.applier.running && Core.applier.status.get_label ().has_prefix ("Applied"), 5);
    check ("…and back", side.width_request == 16 * body && win.stack.transition_duration > 0,
           "%d, %u ms".printf (side.width_request, win.stack.transition_duration));
}

// ── hover, as DESIGN.md → States has it ──

string colour_of (Gtk.Widget w) {
    var c = w.get_color ();
    return "#%02x%02x%02x".printf ((uint) Math.rint (c.red * 255), (uint) Math.rint (c.green * 255), (uint) Math.rint (c.blue * 255));
}

Gtk.Label? label_in (Gtk.Widget root, string cls = "") {
    foreach (var w in walk (root))
        if (w is Gtk.Label && (cls == "" || w.has_css_class (cls)))
            return (Gtk.Label) w;
    return null;
}

/* text's colour once the pointer is on w (the colour's fade over). */
string hovered (Window.Window win, Gtk.Widget w, Gtk.Widget text) {
    w.set_state_flags (Gtk.StateFlags.PRELIGHT, false);
    painted (win);
    idle_for (Theme.MOTION + 0.1);
    painted (win);
    var c = colour_of (text);
    w.unset_state_flags (Gtk.StateFlags.PRELIGHT);
    return c;
}

void hover_checks (Window.Window win) {
    win.show_page ("weather");
    shown (win);
    var bright = Theme.COLORS["bright"].down ();
    var nav = win.navs["power"];
    var got = hovered (win, nav, nav.get_child ().get_last_child ());
    check ("hover: a sidebar tab's text is bright", got == bright, got);
    var dd = control (page_of (win), "Units", typeof (Gtk.DropDown));
    got = hovered (win, dd.get_first_child (), label_in (dd.get_first_child ()));
    check ("hover: a dropdown's text is bright", got == bright, got);
    var more = Ui.disclosure ("More", null, {Ui.row ("Inside")});
    var box = (Gtk.Box) row_titled (page_of (win), "City").get_parent ();
    box.append (more);
    painted (win);
    var title = more.label_widget;
    title = title.get_parent ();   // the row is in the expander's title
    got = hovered (win, title, label_in (more.label_widget, "rtitle"));
    check ("hover: a disclosure's title is bright", got == bright, got);
    box.remove (more);
    // a list's rows and a fill can't be asked for their look: the stylesheet can
    check ("hover: the chosen tab turns accent_hi", rule (Ui.css (), "button.nav.active:hover").contains (Theme.COLORS["accent_hi"]),
           rule (Ui.css (), "button.nav.active:hover"));
    check ("focus: on the chosen tab, an accent fill, the ring is crust",
           rule (Ui.css (), "button.nav.active:focus-visible").contains (Theme.COLORS["crust"]));
    check ("a dropdown's list is glass: see-through and blurred", rule (Ui.css (), "popover contents").contains ("backdrop-filter: blur("),
           rule (Ui.css (), "popover contents"));
    check ("hover: a dropdown's fill is hover", rule (Ui.css (), "dropdown > button:hover").contains ("background: " + Theme.COLORS["hover"]),
           rule (Ui.css (), "dropdown > button:hover"));
    check ("hover: a dropdown's row is bright", rule (Ui.css (), "popover listview row:hover").contains ("color: " + Theme.COLORS["bright"]),
           rule (Ui.css (), "popover listview row:hover"));
    var fade = "transition-duration: " + Kit.num (Theme.MOTION) + "s";
    check ("hover: a dropdown's rows and a disclosure's title fade over the one duration",
           rule (Ui.css (), "popover listview row, expander-widget.more > box > title, expander-widget.more .rtitle").contains (fade), fade);
}

/* What css sets for that selector, "" for none. */
string rule (string css, string selector) {
    var at = css.index_of ("\n" + selector + " {");
    return at < 0 ? "" : css.substring (at, css.index_of ("}", at) - at);
}

// ── words: what an error ends with, what an empty list says ──

/* A key as GTK hands it to the window: its controllers' own signals, the capture phase first. */
void pressed (Window.Window win, uint key, Gdk.ModifierType state) {
    var all = win.observe_controllers ();
    foreach (var phase in new Gtk.PropagationPhase[] {Gtk.PropagationPhase.CAPTURE, Gtk.PropagationPhase.BUBBLE})
        for (uint i = 0; i < all.get_n_items (); i++) {
            var c = all.get_item (i) as Gtk.EventControllerKey;
            if (c != null && c.propagation_phase == phase && c.key_pressed (key, 0, state))
                return;
        }
}

void bar_undo_checks (Window.Window win) {
    win.forget ("bar");
    win.show_page ("bar");
    filled (win);
    var before = joined (texts_now ("bar", "collapsed"));
    var spin = (Gtk.SpinButton?) control (page_of (win), "Visible icons", typeof (Gtk.SpinButton));
    if (!check_ok ("Bar: the Visible icons spin button is there again", spin != null))
        return;
    var n = spin.get_value ();
    spin.set_value (n + 1);
    spin.set_value (n + 2);
    check ("Visible icons says what it did, and offers Undo", undo_offered (page_of (win))
           && lines_said (page_of (win)).contains ("%g icons in view, the rest behind ‹.".printf (n + 2)), lines_said (page_of (win)));
    pressed (win, Gdk.Key.z, Gdk.ModifierType.CONTROL_MASK);
    check ("…which brings back the icons as they were before the first step", joined (texts_now ("bar", "collapsed")) == before
           && spin.get_value () == n, joined (texts_now ("bar", "collapsed")) + " " + before);
    // from every icon in view: nothing is behind ‹ then, and Undo goes back to that
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = Common.read (lead) ?? "";
    Core.save ("bar", "collapsed", Core.list_value ({}));
    Core.save ("bar", "height", Core.int_value (60));
    win.forget ("bar");
    win.show_page ("bar");
    filled (win);
    spin = (Gtk.SpinButton) control (page_of (win), "Visible icons", typeof (Gtk.SpinButton));
    n = spin.get_value ();
    spin.set_value (n - 1);
    spin.set_value (n - 2);
    var some = texts_now ("bar", "collapsed").length == 2;
    ctrl_z (win);
    check ("Visible icons: Undo from every icon in view goes all the way back", some && texts_now ("bar", "collapsed").length == 0,
           joined (texts_now ("bar", "collapsed")));
    var height = (Gtk.SpinButton) control (page_of (win), "Height", typeof (Gtk.SpinButton));
    check ("a number typed by hand past the ends of its row is shown as it is", height.get_value () == 60, "%g".printf (height.get_value ()));
    write (lead, "theme = \"x\"\n[bar]\nheight = 30\n");
    var bar = Common.bar_settings ();
    var defaults = Core.table (Leadfile.DEFAULTS (), "bar");
    string[] differ = {};
    foreach (var k in defaults.get_members ())
        if (Common.truthy (defaults.get_member (k)) && k != "height" && k != "clock_24h" && said (Core.get (bar, k)) != said (defaults.get_member (k)))
            differ += k;
    check ("the bar takes a line that's gone from rice.toml at its default, as Settings shows it", differ.length == 0
           && Common.time_format () == "%H:%M", joined (differ));
    write (lead, "theme = \"x\"\n");
    bar = Common.bar_settings ();
    differ = {};
    foreach (var k in defaults.get_members ())
        if (Common.truthy (defaults.get_member (k)) && k != "height" && k != "clock_24h" && said (Core.get (bar, k)) != said (defaults.get_member (k)))
            differ += k;
    check ("…and with no [bar] in it at all, every line", differ.length == 0, joined (differ));
    // rice.toml can't be changed: nothing is said to be done
    write (lead, good);
    win.forget ("bar");
    win.show_page ("bar");
    filled (win);
    spin = (Gtk.SpinButton) control (page_of (win), "Visible icons", typeof (Gtk.SpinButton));
    spin.set_value (spin.get_value () > 3 ? 3 : 4);   // one that's saved
    var in_view = spin.get_value ();
    write (lead, "broken = = 1\n");
    spin.set_value (2);
    check ("Visible icons: …and the page shows what rice.toml last had", spin.get_value () == in_view, "%g, not %g".printf (spin.get_value (), in_view));
    check ("Visible icons: nothing is said to be done when it couldn't be saved", !("icons in view, the rest" in lines_said (page_of (win))),
           lines_said (page_of (win)));
    write (lead, good);
    win.forget ("bar");
}

void error_words_checks (Window.Window win) {
    var tries = 0;
    var line = Ui.message ();
    line.say ("Deleted it.", false, () => {
        if (++tries == 1)
            throw new IOError.EXISTS ("~/x is there again");
        return "It's back.";
    });
    line.undo ();
    var first = line.lab.get_label ();
    line.undo ();
    check ("an Undo that fails says what to do, and can be tried again",
           first == "Couldn't undo: ~/x is there again. Fix that, then try again." && line.lab.get_label () == "It's back.",
           first + " / " + line.lab.get_label ());
    line.say ("Deleted it.", false, () => { throw new IOError.FAILED ("Not saved: ~/x is full"); });
    line.undo ();
    check ("…and says it once", line.lab.get_label () == "Couldn't undo: ~/x is full. Fix that, then try again.", line.lab.get_label ());

    // Home cleanup: something has a file's place now; once it's gone, Undo works
    win.forget ("cleanup");
    win.show_page ("cleanup");
    wait_until (() => row_titled (page_of (win), "hyppuccin-test-app") != null, 5);
    button (row_titled (page_of (win), "hyppuccin-test-app"), null, "Move to Trash").clicked ();
    write (CLEANED[2], "new\n");
    ctrl_z (win);
    wait_until (() => row_titled (page_of (win), "hyppuccin-test-app") != null, 3);
    var said = lines_said (page_of (win));
    FileUtils.unlink (CLEANED[2]);
    ctrl_z (win);
    check ("cleanup: an Undo with a file in its way says so, and works once it's gone",
           said == "[Couldn't undo: ~/.local/state/hyppuccin-test-apprc is there again. Fix that, then try again. [Undo]]"
           && (Common.read (CLEANED[2]) ?? "").strip () == "hyppuccin-test-apprc" && line_label (page_of (win)) == null,
           said + lines_said (page_of (win)));

    // what can't be moved: its folder is read-only
    var state = Path.get_dirname (CLEANED[2]);
    FileUtils.chmod (state, 0500);
    button (row_titled (page_of (win), "hyppuccin-test-app"), null, "Move to Trash").clicked ();
    said = lines_said (page_of (win));
    FileUtils.chmod (state, 0700);
    ctrl_z (win);
    check ("cleanup: what can't be moved says what to do",
           said == "[Couldn't move ~/.local/state/hyppuccin-test-apprc: permission denied. Fix that, then try again. [Undo]]", said);
    win.forget ("cleanup");

    // a page that can't be built
    var lead = Path.build_filename (TREE, "rice.toml");
    var toml = Common.read (lead) ?? "";
    win.show_page ("appearance");
    win.forget ("weather");
    write (lead, "theme = what\n");
    win.show_page ("weather");
    shown (win);
    var sub = label_in (page_of (win), "psub");
    var why = label_in (page_of (win), "note");
    check ("a page that can't be built says why, its subtitle on one line", sub != null && why != null
           && sub.get_label ().has_prefix ("Couldn't build this page") && sub.get_layout ().get_line_count () == 1
           && "settings.log" in why.get_label (), sub != null ? sub.get_label () : "no subtitle");
    write (lead, toml);
    win.show_page ("appearance");
    win.forget ("weather");
}

/* Whether root has that text as an empty state. */
bool empty_says (Gtk.Widget root, string text) {
    foreach (var w in walk (root))
        if (w is Gtk.Label && w.has_css_class ("empty") && ((Gtk.Label) w).get_label () == text)
            return true;
    return false;
}

void empty_checks (Window.Window win) {
    var none = PageSound.sound_build (null);
    check ("Sound: without a device or a microphone, empty states say so", empty_says (none, "No output device")
           && empty_says (none, "No microphone"));
    var bin = Path.build_filename (WORLD, "bin");
    stand_in (bin, "lpstat");   // CUPS on, no printers
    try {
        var content = PagePrinting.printing_page (win);
        wait_until (() => empty_says (content, "Nothing waiting"), 3);
        check ("Printing: without printers or jobs, empty states say so", empty_says (content, "Nothing waiting")
               && empty_says (content, "No printers yet. Search the network below, or add one by its address."));
    } catch (GLib.Error e) {
        check ("Printing: without printers or jobs, empty states say so", false, e.message);
    }
    stand_in (bin, "lpstat", "echo 'lpstat: Scheduler is not running.' >&2; exit 1");

    var path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", Path.build_filename (WORLD, "nothing"), true);
    var options = PageGraphics.graphics_options (new Json.Object ());
    Environment.set_variable ("PATH", path, true);
    var says = false;
    foreach (var w in walk (options))
        if (w is Gtk.Label && ((Gtk.Label) w).get_label () == "Needs the nvtop package.")
            says = true;
    check ("Graphics: without nvtop, Watch it live says which package it needs", says);
}

/* The rows few people change wait behind a disclosure; text size is with the other fonts;
 * Printing says what it needs. */
void advanced_checks (Window.Window win) {
    win.show_page ("appearance");
    shown (win);
    var page = page_of (win);
    check ("Appearance: hyppuccin's text size is there, and not on Bar",
           control (page, "hyppuccin", typeof (Gtk.SpinButton)) != null, "no row");
    Gtk.Expander[] more = {};
    foreach (var w in walk (page))
        if (w is Gtk.Expander)
            more += (Gtk.Expander) w;
    foreach (var m in more)
        m.expanded = false;
    idle_for (0.05);
    check ("Appearance: outline opacity and blur wait behind Advanced", more.length == 2
           && row_titled (page, "Outline opacity") == null && row_titled (page, "Blur radius") == null
           && row_titled (page, "Blur passes") == null && row_titled (page, "Corner radius") != null);
    open_all (win);
    check ("Appearance: …which shows them", row_titled (page, "Outline opacity") != null
           && row_titled (page, "Blur radius") != null && row_titled (page, "Blur passes") != null);
    win.show_page ("bar");
    shown (win);
    check ("Bar: only the bar's own height under Size", row_titled (page_of (win), "Height") != null
           && row_titled (page_of (win), "Text size") == null);

    var one = Ui.disclosure ("A", null, {Ui.row ("Inside")}, "test");
    one.expanded = true;
    var again = Ui.disclosure ("A", null, {Ui.row ("Inside")}, "test");
    var other = Ui.disclosure ("A", null, {Ui.row ("Inside")}, "another");
    check ("a disclosure that's open stays open when its page is drawn again, and only that one",
           again.expanded && !other.expanded);
    again.expanded = false;
    check ("…and a closed one stays closed", !Ui.disclosure ("A", null, {Ui.row ("Inside")}, "test").expanded);

    var options = PageGraphics.graphics_options (new Json.Object ());
    var hidden = true;
    foreach (var w in walk (options))
        if (w is Gtk.Label && ((Gtk.Label) w).get_label () == "Set for apps")
            hidden = false;
    check ("Graphics: Set for apps waits behind Advanced", hidden);

    var needs = false;
    foreach (var w in walk (PagePrinting.needs_page ()))
        if (w is Gtk.Label && ((Gtk.Label) w).get_label () == "Needs the cups package.")
            needs = true;
    check ("Printing: without CUPS, the page says which package it needs", needs);

    var css = Common.read (Path.build_filename (TREE, "gtk-4.0/gtk.css")) ?? "", css3 = Common.read (Path.build_filename (TREE, "gtk-3.0/gtk.css")) ?? "";
    var fills = true;
    foreach (var text in new string[] {css, css3})
        fills = fills && Regex.match_simple ("accent_bg_color +" + Theme.COLORS["accent"] + ";", text, RegexCompileFlags.CASELESS)
                && Regex.match_simple ("accent_fg_color +" + Theme.COLORS["crust"] + ";", text, RegexCompileFlags.CASELESS);
    check ("GTK apps fill with accent, with crust text on it", fills, css);
}

// ── every subtitle on one line ──

/* The subtitles on more than one line, once the page is laid out: on a busy computer the
 * first frame can be late, and until it every label is a word wide. */
string[] wrapped_here (Window.Window win) {
    string[] found = {};
    wait_until (() => {
        found = wrapped_now (win);
        return found.length == 0;
    }, 3);
    return found;
}

string[] wrapped_now (Window.Window win) {
    string[] out_ = {};
    foreach (var w in walk (page_of (win))) {
        if (!(w is Gtk.Label) || !w.get_mapped ())
            continue;
        var l = (Gtk.Label) w;
        if (l.get_label () != "" && (l.has_css_class ("psub") || l.has_css_class ("rsub"))
            && l.get_layout ().get_line_count () > 1)
            out_ += l.get_label ();
    }
    return out_;
}

void words (Window.Window win, string larger = "") {
    if (!still_drawn (win))
        return;
    foreach (var p in Window.PAGES ()) {
        if (!mine (p.id))
            continue;
        win.show_page (p.id);
        filled (win);
        open_all (win);
        var wrapped = wrapped_here (win);
        check (@"$(p.id): every subtitle on one line$larger", wrapped.length == 0, string.joinv (" | ", wrapped));
        if (larger == "") {   // a string freed too soon shows as bytes that aren't UTF-8
            string[] bad = {};
            foreach (var w in walk (page_of (win)))
                if (w is Gtk.Label && !((Gtk.Label) w).get_label ().validate ())
                    bad += ((Gtk.Label) w).get_label ().make_valid ();
            check (@"$(p.id): every label is whole text", bad.length == 0, string.joinv (" | ", bad));
        }
    }
}

// ── rice-settings, the program ──

void program_checks (string me) {
    var prog = Path.build_filename (Path.get_dirname (Path.get_dirname (Path.get_dirname (me))), "bin/rice-settings");
    if (!check_ok ("rice-settings is built beside this test", FileUtils.test (prog, FileTest.IS_EXECUTABLE), prog))
        return;
    var r = Core.run ({prog, "--help"});
    var all = true;
    foreach (var p in Window.PAGES ())
        all = all && (" %s".printf (p.id) in r.stdout || "\n%s".printf (p.id) in r.stdout);
    check ("rice-settings --help: what it does and every page", r.returncode == 0 && r.stdout.has_prefix ("usage: ")
           && all, "%d %s".printf (r.returncode, r.stdout));
    r = Core.run ({prog, "nope"});
    check ("rice-settings with a page it hasn't: says so, exit 2", r.returncode == 2
           && r.stderr.has_prefix ("rice-settings: no page called 'nope'\n"), "%d %s".printf (r.returncode, r.stderr));
    r = Core.run ({prog, "nope\xf0"});
    check ("…also when it isn't UTF-8 text", r.returncode == 2
           && r.stderr.has_prefix ("rice-settings: no page called 'nope\xef\xbf\xbd'\n"), "%d %s".printf (r.returncode, r.stderr));

    r = Core.run ({prog, "no\x1bpe"});
    check ("…and one that would move the cursor is shown, not done", r.returncode == 2
           && r.stderr.has_prefix ("rice-settings: no page called 'no\\x1bpe'\n"), "%d %s".printf (r.returncode, r.stderr.escape ()));

    // a drawer open (a stand-in, named in this test's own runtime folder): --help and a
    // page it hasn't only print, and leave the drawer open
    var stand = Path.build_filename (WORLD, "drawer-stand-in", "testpanel");
    DirUtils.create_with_parents (Path.get_dirname (stand), 0755);
    FileUtils.symlink ("/usr/bin/sleep", stand);
    try {
        var drawer = new Subprocess.newv ({stand, "30"}, SubprocessFlags.NONE);
        var pid = int.parse (drawer.get_identifier ());
        write (Panel.PIDFILE (), "%d testpanel\n".printf (pid));
        Core.run ({prog, "--help"});
        idle_for (0.2);   // a SIGTERM's end, had it been sent
        var after_help = running (pid);
        Core.run ({prog, "--no-such-option"});
        idle_for (0.2);
        check ("rice-settings --help, or a page it hasn't, leaves an open drawer open (it only prints)",
               after_help && running (pid), after_help ? "closed by a page it hasn't" : "closed by --help");
        // opening it closes the drawer and starts the log. Without a display and a bus of its
        // own it ends right there: no window, and nothing told to a Settings that's open
        var log = Core.LOG ();
        if (check_ok ("rice-settings: the log is the scratch home's (never yours)", log.has_prefix (WORLD + "/"), log)) {
            var full = string.nfill (256001, 'x');
            write (log, full);
            Core.run ({"env", "-u", "DISPLAY", "-u", "WAYLAND_DISPLAY", "GDK_BACKEND=wayland",
                       "DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent", prog, "about"}, 20);
            var text = Common.read (log) ?? "";
            check ("rice-settings: opening it closes an open drawer", wait_until (() => !running (pid), 3));
            check ("rice-settings: without a terminal, what it says is in its log, from the start on",
                   Regex.match_simple ("^── [-0-9]{10} [:0-9]{8} start \\(pid [0-9]+\\) about\n(?s:.*)display", text), text);
            check ("rice-settings: a log that has grown long starts again, the old one beside it",
                   Common.read (log + ".old") == full, "%d".printf ((Common.read (log + ".old") ?? "").length));
        }
        drawer.force_exit ();
        FileUtils.remove (Panel.PIDFILE ());
    } catch (Error e) {
        check ("rice-settings --help, or a page it hasn't, leaves an open drawer open (it only prints)", false, e.message);
    }
}

// ── Accessibility, Appearance, Graphics, Health check: what each control does ──

/* The page of that id, built and never shown. */
Gtk.Widget? built_page (Window.Window win, string id) {
    try {
        return Window.PAGE ()[id].build (win);
    } catch (GLib.Error e) {
        check ("%s builds".printf (id), false, e.message);
        return null;
    }
}

void set_now (string section, string key, Json.Node value) {
    try {
        Leadfile.set_key (Path.build_filename (TREE, "rice.toml"), section, key, value);
    } catch (GLib.Error e) {
        check ("the scratch rice.toml takes %s.%s".printf (section, key), false, e.message);
    }
}

void a11y_checks (Window.Window win) {
    var lead = Path.build_filename (TREE, "rice.toml");
    var toml = Common.read (lead) ?? "";
    set_now ("accessibility", "text_scale", Core.float_value (1.2));
    set_now ("accessibility", "cursor_size", Core.int_value (60));
    var page = built_page (win, "a11y");
    var text = (Gtk.DropDown?) any_control (page, "Text size", typeof (Gtk.DropDown));
    var cursor = (Gtk.DropDown?) any_control (page, "Cursor size", typeof (Gtk.DropDown));
    if (check_ok ("Accessibility: the two sizes are there", text != null && cursor != null)) {
        var steps = joined (dropdown_items (cursor));
        check ("Accessibility: a size's steps, no other", steps == "[18 px, 24 px, 32 px, 48 px, 64 px]", steps);
        var shown = dropdown_picked (text) + ", " + dropdown_picked (cursor);
        check ("Accessibility: a size set by hand shows as the nearest step", shown == "125%, 64 px", shown);
        pick (page, "Text size", "150%");
        pick (page, "Cursor size", "48 px");
        shown = setting_now ("accessibility.text_scale") + ", " + setting_now ("accessibility.cursor_size");
        check ("Accessibility: the sizes are saved, the cursor's in whole px", shown == "1.5, 48", shown);
    }
    check ("Accessibility: a program that isn't there doesn't run", !PageA11y.running ("no-such-reader"));
    reader_checks (win);
    write (lead, toml);
}

/* The screen reader and the on-screen keyboard: turned on and off now, not only at login. */
void reader_checks (Window.Window win) {
    var bin = Path.build_filename (WORLD, "bin");
    foreach (var name in new string[] {"orca", "squeekboard"})
        stand_in (bin, name);
    if (!check_ok ("Accessibility: the keyboard and pkill are stand-ins here (never yours)",
                   only_stand_ins ({"orca", "squeekboard", "pkill"})))
        return;
    var keys = Core.list_value ({"Super + Alt + S"});
    string[] about = {};
    foreach (var v in new Json.Node[] {keys, Core.str_value ("")}) {
        set_now ("shortcuts.desktop", "screen_reader", v);
        about += texts (any_row (built_page (win, "a11y"), "Screen reader"));
    }
    set_now ("shortcuts.desktop", "screen_reader", keys);
    check ("Accessibility: the reader's row names its shortcut, when it has one",
           "aloud. Super + Alt + S turns it on or off." in about[0] && about[1].has_suffix ("aloud."), joined (about));
    if (PageA11y.running ("orca") || PageA11y.running ("squeekboard")) {   // yours: the switches would follow it
        print ("SUMMARY its pages, but not the screen reader's and keyboard's switches: one of them is running\n");
        return;
    }
    set_now ("accessibility", "screen_reader", Core.bool_value (false));
    set_now ("accessibility", "keyboard", Core.bool_value (false));
    var page = built_page (win, "a11y");
    ((Gtk.Switch) any_control (page, "Screen reader", typeof (Gtk.Switch))).active = true;
    check ("Accessibility: the screen reader starts at once, and is saved for the next login",
           wait_until (() => count_calls ("a11y.sh reader") == 1, 3) && setting_now ("accessibility.screen_reader") == "true",
           joined (calls ()));
    ((Gtk.Switch) any_control (page, "On-screen keyboard", typeof (Gtk.Switch))).active = true;
    check ("Accessibility: …and so does the keyboard", wait_until (() => count_calls ("squeekboard") == 1, 3)
           && setting_now ("accessibility.keyboard") == "true", joined (calls ()));

    // one that runs already (a sleep by its name), though rice.toml has it off
    set_now ("accessibility", "keyboard", Core.bool_value (false));
    var stand = Path.build_filename (WORLD, "runs/squeekboard");
    DirUtils.create_with_parents (Path.get_dirname (stand), 0755);
    FileUtils.symlink ("/usr/bin/sleep", stand);
    try {
        var runs = new Subprocess.newv ({stand, "30"}, SubprocessFlags.NONE);
        wait_until (() => PageA11y.running ("squeekboard"), 3);
        page = built_page (win, "a11y");
        var sw = (Gtk.Switch) any_control (page, "On-screen keyboard", typeof (Gtk.Switch));
        var on = sw.active;
        sw.active = false;
        check ("Accessibility: a keyboard that runs shows as on, and turned off it stops",
               on && wait_until (() => count_calls ("pkill -x squeekboard") == 1, 3), on ? "on" : "off");
        sw.active = true;   // it still runs: the stand-in stops nothing
        idle_for (0.2);
        check ("Accessibility: …and one that runs isn't started twice", count_calls ("squeekboard") == 1, joined (calls ()));
        runs.force_exit ();
        runs.wait ();
    } catch (GLib.Error e) {
        check ("Accessibility: a keyboard that runs", false, e.message);
    }

    var path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", Path.build_filename (WORLD, "nothing"), true);
    page = built_page (win, "a11y");
    Environment.set_variable ("PATH", path, true);
    var row = any_row (page, "Screen reader");
    check ("Accessibility: without Orca, no switch, and the package it needs", "Needs the orca package." in texts (row)
           && any_control (page, "Screen reader", typeof (Gtk.Switch)) == null, texts (row));
}

void appearance_checks (Window.Window win) {
    var bin = Path.build_filename (WORLD, "bin");
    var lead = Path.build_filename (TREE, "rice.toml");
    var toml = Common.read (lead) ?? "";
    stand_in (bin, "fc-list", "case $1 in :spacing=100) echo 'Test Mono' ;; *) printf 'beta,beta Light\\nFoo\\\\-Bar\\nGamma\\n\\nAlpha\\nbeta\\n' ;; esac");
    var all = joined (PageAppearance.fonts ());
    check ("Appearance: each font family once, by its first name, A to Z", all == "[Alpha, beta, Foo-Bar, Gamma]", all);

    set_now ("font", "ui", Core.str_value ("Gone Sans"));
    set_now ("wallpaper", "path", Core.str_value ("~/Pictures/hills.png"));
    var page = built_page (win, "appearance");
    FileUtils.unlink (Path.build_filename (bin, "fc-list"));
    var ui = (Gtk.DropDown?) any_control (page, "Interface", typeof (Gtk.DropDown));
    if (check_ok ("Appearance: the Interface font is there", ui != null)) {
        check ("Appearance: a font's sample is drawn in it from the start", "font_family='Gone Sans'" in texts (any_row (page, "Interface")),
               texts (any_row (page, "Interface")));
        check ("Appearance: a font that isn't installed is still listed, as the one in use",
               joined (dropdown_items (ui)) == "[Gone Sans, Alpha, beta, Foo-Bar, Gamma]" && dropdown_picked (ui) == "Gone Sans",
               joined (dropdown_items (ui)));
        pick (page, "Interface", "beta");
        pick (page, "Monospace", "Test Mono");
        check ("Appearance: a font picked is saved, and its sample is drawn in it",
               setting_now ("font.ui") == "\"beta\"" && setting_now ("font.mono") == "\"Test Mono\""
               && "font_family='beta'" in texts (any_row (page, "Interface")), setting_now ("font.ui") + setting_now ("font.mono"));
    }

    // the row, the setting, what it's set to
    string[,] spins = {{"hyppuccin", "font.size", "15"}, {"GTK apps", "font.gtk_size", "17"}, {"Qt apps", "font.qt_size", "18"},
                       {"Terminal", "font.term_size", "19"}, {"Corner radius", "shape.radius", "9"},
                       {"Gaps between windows", "layout.gaps_in", "11"}, {"Edge gaps", "layout.gaps_out", "21"},
                       {"Window border", "layout.border_size", "4"}, {"Blur radius", "glass.blur_size", "22"},
                       {"Blur passes", "glass.blur_passes", "5"}};
    string[] wrong = {};
    for (var i = 0; i < spins.length[0]; i++) {
        var spin = (Gtk.SpinButton?) any_control (page, spins[i, 0], typeof (Gtk.SpinButton));
        if (spin != null)
            spin.value = int.parse (spins[i, 2]);
        if (!saved_as (spins[i, 1], spins[i, 2]))
            wrong += "%s: %s".printf (spins[i, 0], setting_now (spins[i, 1]));
    }
    string[,] sliders = {{"Outline opacity", "shape.border_opacity", "0.45"}, {"Opacity", "glass.opacity", "0.55"},
                         {"Bar opacity", "glass.bar", "0.6"}, {"Notification opacity", "glass.notifications", "0.65"}};
    for (var i = 0; i < sliders.length[0]; i++) {
        var slider = (Gtk.Scale?) any_control (page, sliders[i, 0], typeof (Gtk.Scale));
        if (slider != null)
            slider.set_value (Math.rint (double.parse (sliders[i, 2]) * 100));
        if (!saved_as (sliders[i, 1], sliders[i, 2]))
            wrong += "%s: %s".printf (sliders[i, 0], setting_now (sliders[i, 1]));
    }
    check ("Appearance: each size and slider saves its own setting", wrong.length == 0, joined (wrong));

    var row = any_row (page, "Wallpaper");
    any_button (row, "Choose…").clicked ();
    check ("Appearance: the wallpaper by its file's name, and Choose… opens its menu", "hills.png" in texts (row).split ("\n")
           && wait_until (() => count_calls ("rice wallpaper") == 1, 3), texts (row));
    write (lead, toml);
}

/* What hyprland.lua sets for apps where NVIDIA runs the desktop: "NAME=value · …". */
string nvidia_env (bool decoding) {
    var lua = Common.read (Path.build_filename (TREE, "hypr/hyprland.lua")) ?? "";
    var from = lua.index_of ("if desktop_gpu_driver() == \"nvidia\" then");
    if (from < 0)
        return "nothing";
    string[] env = {};
    var branch = 0;   // 0: always, 1: decoding, 2: without it
    foreach (var line in lua.substring (from).split ("\n")) {
        if (line == "end")
            break;
        if ("video_decoding ~= false" in line)
            branch = 1;
        else if (line.strip ().has_prefix ("else"))
            branch = 2;
        MatchInfo m;
        if (/^\s*hl\.env\("(\w+)", "(\w*)"\)/.match (line, 0, out m) && (branch == 0 || (branch == 1) == decoding))
            env += m.fetch (1) + "=" + m.fetch (2);
    }
    return string.joinv (" · ", env);
}

/* graphics_get ()'s data for a computer whose desktop runs on an NVIDIA card. */
Json.Object nvidia_data (bool decoding, bool powerd) {
    var card = new Json.Object ();
    card.set_boolean_member ("desktop", true);
    card.set_string_member ("driver", "nvidia");
    var cards = new Json.Array ();
    cards.add_object_element (card);
    var d = new Json.Object ();
    d.set_array_member ("cards", cards);
    d.set_boolean_member ("nvidia_desktop", true);
    d.set_boolean_member ("nvidia_vaapi", true);
    d.set_boolean_member ("video_decoding", decoding);
    d.set_boolean_member ("powerd", powerd);
    return d;
}

Json.Object data_of (string json) {
    return data (json).get_object ();
}

void graphics_checks () {
    var lead = Path.build_filename (TREE, "rice.toml");
    var toml = Common.read (lead) ?? "";
    if (check_ok ("Graphics: sudo and systemctl are stand-ins here (never your services)",
                  only_stand_ins ({"sudo", "systemctl"}))) {
        foreach (var on in new bool[] {false, true}) {
            var sw = (Gtk.Switch?) any_control (PageGraphics.graphics_options (nvidia_data (true, on)), "Dynamic Boost",
                                                typeof (Gtk.Switch));
            var before = popups ();
            if (sw != null)
                sw.active = !on;
            var ran = sudo_line (before);
            check ("Graphics: Dynamic Boost turned %s, for now and the next start".printf (on ? "off" : "on"),
                   ran == "sudo systemctl %s --now nvidia-powerd".printf (on ? "disable" : "enable"), ran);
        }
    }
    check ("Graphics: no Dynamic Boost without its service",
           any_row (PageGraphics.graphics_options (new Json.Object ()), "Dynamic Boost") == null);
    foreach (var on in new bool[] {true, false}) {
        var options = PageGraphics.graphics_options (nvidia_data (on, false));
        var said = texts (any_row (options, "Set for apps"));
        check ("Graphics: what's set for apps is what hyprland.lua sets, video decoding " + (on ? "on" : "off"),
               nvidia_env (on) in said.split ("\n"), said + " / " + nvidia_env (on));
        ((Gtk.Switch) any_control (options, "Hardware video decoding", typeof (Gtk.Switch))).active = !on;
        check ("Graphics: …and its switch saves", setting_now ("graphics.video_decoding") == (!on).to_string (),
               setting_now ("graphics.video_decoding"));
    }
    write (lead, toml);

    // a card's readings
    var now = new Json.Object ();
    now.set_double_member ("mem_used", 2560);
    now.set_double_member ("mem_total", 16368);
    var info = new Json.Array ();
    foreach (var pair in new string[] {"Video memory|16 GiB", "Driver|testgpu"}) {
        var kv = new Json.Array ();
        kv.add_string_element (pair.split ("|")[0]);
        kv.add_string_element (pair.split ("|")[1]);
        info.add_array_element (kv);
    }
    var card = new Json.Object ();
    card.set_object_member ("now", now);
    card.set_array_member ("info", info);
    string[] coloured = {};
    foreach (var temp in new int[] {84, 85}) {
        now.set_double_member ("temp", temp);
        if (Theme.COLORS["yellow"] in texts (any_row (PageGraphics.card_group (card), "Temperature")))
            coloured += temp.to_string ();
    }
    check ("Graphics: a card is yellow from 85 °C", joined (coloured) == "[85]", joined (coloured));
    var said = texts (PageGraphics.card_group (card)).split ("\n");
    var memory = 0;
    foreach (var t in said)
        if (t == "Video memory")
            memory++;
    check ("Graphics: a card that's awake says its memory once, what's in use", memory == 1 && "2.5 of 16 GiB in use" in said
           && !("16 GiB" in said) && "testgpu" in said, joined (said));

    // a computer of the checks' own: one AMD card, asleep, no screen on it
    var fs = Path.build_filename (WORLD, "gpu");
    var dev = fs + "/sys/bus/pci/devices/0000:7f:00.0";
    write (fs + "/usr/share/hwdata/pci.ids", "1002  Advanced Micro Devices, Inc. [AMD/ATI]\n\t747e  Navi 32 [Radeon Test]\n");
    string[,] files = {{"class", "0x030000"}, {"vendor", "0x1002"}, {"device", "0x747e"}, {"power/runtime_status", "suspended"}};
    for (var i = 0; i < files.length[0]; i++)
        write (dev + "/" + files[i, 0], files[i, 1] + "\n");
    Gpu.FS_ROOT = fs;
    write (fs + PageGraphics.POWERD, "");   // the service is there, NVIDIA's card isn't
    Json.Node? data = null;
    try {
        data = PageGraphics.graphics_get ();
        PageGraphics.graphics_get ();
    } catch (GLib.Error e) {
        check ("Graphics: a computer with one card", false, e.message);
    }
    string[] cards = {}, drawn = {};
    foreach (var c in Gpu.cards ())
        cards += c.pci + " " + c.desktop.to_string ();
    foreach (var c in Drawers.items (data, "cards"))
        drawn += Drawers.text (c, "pci") + " " + Drawers.flag (c, "desktop").to_string ();
    check ("Graphics: which card runs the desktop", cards.length == 1 && joined (drawn) == joined (cards), joined (drawn) + " " + joined (cards));
    // NVIDIA's card, the boot screen on it or not: hyprland.lua goes by that
    var other = fs + "/sys/bus/pci/devices/0000:01:00.0";
    write (other + "/class", "0x030000\n");
    write (other + "/vendor", "0x10de\n");
    write (fs + "/sys/bus/pci/drivers/nvidia/x", "");
    FileUtils.symlink ("../../drivers/nvidia", other + "/driver");
    string[] boots = {};
    foreach (var boot in new string[] {"1", "0"}) {
        write (other + "/boot_vga", boot + "\n");
        try {
            boots += Core.flag (PageGraphics.graphics_get ().get_object (), "nvidia_desktop").to_string ();
        } catch (GLib.Error e) {
            boots += e.message;
        }
    }
    check ("Graphics: what's set for apps follows the card the boot screen came up on", joined (boots) == "[true, false]", joined (boots));
    foreach (var f in new string[] {"class", "vendor", "driver", "boot_vga"})
        FileUtils.unlink (other + "/" + f);
    DirUtils.remove (other);
    string[] decoding = {};
    foreach (var on in new bool[] {true, false}) {
        set_now ("graphics", "video_decoding", Core.bool_value (on));
        try {
            decoding += Core.flag (PageGraphics.graphics_get ().get_object (), "video_decoding").to_string ();
        } catch (GLib.Error e) {
            decoding += e.message;
        }
    }
    write (lead, toml);
    check ("Graphics: video decoding is as rice.toml has it", joined (decoding) == "[true, false]", joined (decoding));
    Gpu.FS_ROOT = null;
    var page = PageGraphics.graphics_build (data);
    check ("Graphics: what a card is, each under its name", "PCI address\n7f:00.0" in texts (page) || "PCI address\n0000:7f:00.0" in texts (page),
           texts (page));
    check ("Graphics: no Dynamic Boost without an NVIDIA card, its service there or not", any_row (page, "Dynamic Boost") == null);
    check ("Graphics: a card that tells nothing more has its own row, no other",
           texts (PageGraphics.card_group (data_of ("{\"name\": \"Bare\", \"vendor\": \"AMD\"}"))).has_suffix ("Bare\nAMD · not driving a screen"),
           texts (PageGraphics.card_group (data_of ("{\"name\": \"Bare\", \"vendor\": \"AMD\"}"))));
    check ("Graphics: a card that's asleep is listed by its name, and says so",
           "AMD · asleep: powered down while nothing uses it" in texts (any_row (page, "Radeon Test")), texts (page));
    check ("Graphics: the video driver apps get, asked for once", count_calls ("vainfo") == 1
           && "Test VA-API 1.2" in texts (any_row (page, "Hardware video decoding")).split ("\n"),
           "asked %d times; %s".printf (count_calls ("vainfo"), texts (any_row (page, "Hardware video decoding"))));
    // a card that was waking up: the video driver is asked for again, and once it's known not any more
    var bin = Path.build_filename (WORLD, "bin");
    var vainfo = Common.read (bin + "/vainfo") ?? "";
    PageGraphics.vaapi_known = null;
    PageGraphics.vaapi_asked = 0;
    stand_in (bin, "vainfo", "exit 3");
    var asleep = PageGraphics.vaapi_driver ();
    write (bin + "/vainfo", vainfo, 0755);
    check ("Graphics: a video driver that gave no answer is asked for again", asleep == null
           && (PageGraphics.vaapi_driver () ?? "").contains ("Test VA-API 1.2"), PageGraphics.vaapi_known ?? "None");
    string[] drivers = {};
    foreach (var its in new string[] {"Intel iHD driver for Intel(R) Gen Graphics - 26.3.5 ()", "Mesa Gallium driver 26.3.3 for AMD Radeon 780M (radeonsi)",
                                       "VA-API NVDEC driver [direct backend]", "Test VA-API 1.2"})
        drivers += PageGraphics.short_driver (its);
    check ("Graphics: a video driver is its name and version", joined (drivers) == "[Intel iHD driver 26.3.5, Mesa Gallium driver 26.3.3, "
           + "VA-API NVDEC driver [direct backend], Test VA-API 1.2]", joined (drivers));
    check ("Graphics: without a card, an empty state says so",
           empty_says (PageGraphics.graphics_build (null), "No graphics card found on the PCI bus."));
}

string worst;   // the level of health_checks' first check
int looked;     // and how often the page looked

void health_checks (Window.Window win) {
    var before = (owned) Checkup.everything_stand_in;
    Checkup.everything_stand_in = () => {
        AtomicInt.inc (ref looked);
        return new Checkup.Check[] {
            new Checkup.Check ("System", "First", "", "What it found", worst, "", "", false, false, "", "", "What to do"),
            new Checkup.Check ("System", "Errors this boot", "2", "", "info", "", "", false, false, "", "errors"),
            new Checkup.Check ("System", "Services", "1", "", "info", "", "", false, false, "", "failed"),
            new Checkup.Check ("System", "Hardware", "1", "", "info", "", "", false, false, "", "hardware"),
            new Checkup.Check ("Software", "Firmware updates", "", "", "needs", "", "fwupd"),
            new Checkup.Check ("Filesystems", "/data", "", "", "ok", "", "", false, false, "/data")
        };
    };
    // the verdict: its colour and words
    string[,] levels = {{"ok", "green", "Nothing needs a look"}, {"info", "green", "Nothing needs a look"},
                        {"warning", "yellow", "1 thing needs a look"}, {"critical", "red", "1 thing needs a look"}};
    string[] wrong = {};
    Gtk.Widget? page = null;
    for (var i = 0; i < levels.length[0]; i++) {
        worst = levels[i, 0];
        page = built_page (win, "health");
        if (i == 0)
            check ("Health check: it says that it's checking", "Checking…" in texts (page), texts (page));
        wait_until (() => any_button (page, "Check again") != null, 5);
        var head = texts (row_of (any_button (page, "Check again")));
        if (!(Theme.COLORS[levels[i, 1]] in head && levels[i, 2] in head))
            wrong += worst + ": " + head;
    }
    check ("Health check: the verdict is as bad as the worst it found", wrong.length == 0, joined (wrong));
    check ("Health check: one with trouble says what to do, one without its package which it needs",
           "What to do" in texts (any_row (page, "First")).split ("\n")
           && "Needs the fwupd package." in texts (any_row (page, "Firmware updates")), texts (page));

    check ("an account's full name: up to the comma, and empty, not (null), when it has none", Sysinfo.full_name ("Ann Lee,2,,") == "Ann Lee"
           && Sysinfo.full_name ("Ann") == "Ann" && (Sysinfo.full_name ("") ?? "null") == "" && (Sysinfo.full_name (",,") ?? "null") == "");
    var device = Sysinfo.device ();
    var head = title_of (row_of (any_button (page, "Check again")));
    check ("Health check: this computer by its name, or as this one", head == (device != "" ? device : "This computer"), head);
    stand_in (Path.build_filename (WORLD, "bin"), "systemd-escape", "exit 1");
    var asked = popups ();
    any_button (any_row (page, "/data"), "Verify").clicked ();
    idle_for (0.1);
    check ("Health check: Verify without a service to run opens nothing", popups () == asked, last_popup ());
    FileUtils.unlink (Path.build_filename (WORLD, "bin/systemd-escape"));

    // Show: the pop-up only notes what it's given
    string[,] shows = {{"Errors this boot", "journalctl -b -p 3 "}, {"Services", "systemctl --failed;"},
                       {"Hardware", "journalctl -k -b "}};
    wrong = {};
    for (var i = 0; i < shows.length[0]; i++) {
        var n = count_calls ("popup.sh healthlog ");
        any_button (any_row (page, shows[i, 0]), "Show").clicked ();
        wait_until (() => count_calls ("popup.sh healthlog ") > n, 3);
        var last = "";
        foreach (var c in calls ())
            if (c.has_prefix ("popup.sh healthlog "))
                last = c;
        if (count_calls ("popup.sh healthlog ") != n + 1 || !(shows[i, 1] in last))
            wrong += last;
    }
    check ("Health check: Show opens the log or the services its check is about", wrong.length == 0, joined (wrong));

    var times = AtomicInt.get (ref looked);
    worst = "ok";
    any_button (page, "Check again").clicked ();
    check ("Health check: Check again looks again, and draws what it finds", wait_until (() =>
           AtomicInt.get (ref looked) == times + 1 && any_button (page, "Check again") != null
           && Theme.COLORS["green"] in texts (row_of (any_button (page, "Check again"))), 5), texts (page));
    Checkup.everything_stand_in = (owned) before;
}

/* How Verify's pop-up ends, by what the scrub's log says. */
void verify_ends () {
    if (!check_ok ("Health check: sudo and systemctl are stand-ins here (never your drives)",
                   only_stand_ins ({"sudo", "systemctl"})))
        return;
    var bin = Path.build_filename (WORLD, "bin");
    string[,] ends = {{"no errors found", "No errors on /data"}, {"csum=1", "1 error found on /data."},
                      {"read=2 csum=10 corrected=0", "12 errors found on /data."},
                      {"", "The check stopped before the end: journalctl -u x.service says why."}};
    string[] wrong = {};
    for (var i = 0; i < ends.length[0]; i++) {
        stand_in (bin, "journalctl", ends[i, 0] != "" ? "echo 'Error summary: %s'".printf (ends[i, 0]) : "");
        var r = Core.run ({"bash", "-c", Core.popup_script ("Verify", PageHealthCheck.verify_script ("/data", "x.service"), null)}, 10);
        if (!(ends[i, 1] in r.stdout + r.stderr))
            wrong += "%s: %s%s".printf (ends[i, 0], r.stdout, r.stderr);
    }
    FileUtils.unlink (Path.build_filename (bin, "journalctl"));
    check ("Health check: Verify says how many errors there were, none, or that it stopped", wrong.length == 0, joined (wrong));
}

/* Another theme, set by hand: the window takes its colours, and its pages are built again. */
void other_theme_checks (Window.Window win) {
    var ini = Path.build_filename (TREE, "desktop/theme.ini");
    var was = Common.read (ini) ?? "";
    win.show_page ("appearance");
    shown (win);
    var page = page_of (win);
    redraw ({{"accent", "#" + "010203"}});
    var spin = (Gtk.SpinButton) control (page, "Corner radius", typeof (Gtk.SpinButton));
    spin.set_value (spin.get_value () == 17 ? 16 : 17);
    wait_until (() => page_of (win) != page, 5);
    check ("another theme, set by hand in rice.toml, reaches the open window and its pages", page_of (win) != page
           && win.stack.get_visible_child_name () == "appearance" && "rgb(" + "1,2,3)" in win.style.to_string ());
    write (ini, was);
    win.restyle ("appearance");
    shown (win);
    check ("…and back", !("rgb(" + "1,2,3)" in win.style.to_string ()));

    var heard = 0;
    win.key_hook = (kv, code, state) => {
        heard++;
        return true;
    };
    pressed (win, Gdk.Key.a, 0);
    check ("a key reaches the page that waits for it before anything else", heard == 1, "%d".printf (heard));
    foreach (var tab in Window.TABS ()) {
        win.navs[tab.id].clicked ();
        string[] pills = {};
        foreach (var w in walk (win.subnav))
            if (w is Gtk.Button)
                pills += ((Gtk.Button) w).get_label () ?? "";
        check ("a click on %s in the sidebar shows it, with a pill for each of its pages".printf (tab.title),
               win.stack.get_visible_child_name () in tab.pages && win.subnav.visible == (tab.pages.length > 1)
               && pills.length == (tab.pages.length > 1 ? tab.pages.length : 0),
               "%s %s".printf (win.stack.get_visible_child_name (), joined (pills)));
    }
    win.show_page ("appearance");
    win.key_hook = (kv, code, state) => kv == Gdk.Key.a;
    check ("a key a page waits for goes no further, any other does", win.first_key (Gdk.Key.a, 0, 0)
           && !win.first_key (Gdk.Key.b, 0, 0));
    win.key_hook = null;
}

/* Ctrl + Z runs the latest Undo on screen: not one of a line that says something else now, of
 * a page that isn't shown, or of the page going away. */
void lines_checks (Window.Window win) {
    string[] undone = {};
    Ui.Line first = Ui.message (), second = Ui.message (), away = Ui.message ();
    Ui.Line[] lines = {first, second, away};
    string[] names = {"first", "second", "away"};
    var other = Panel.vbox ({});
    var page = Panel.vbox ({first, second, other});
    win.stack.add_named (page, "test-lines");
    win.stack.set_visible_child_name ("test-lines");
    wait_until (() => page.get_mapped () && !win.stack.transition_running, 5);
    for (var i = 0; i < lines.length; i++) {
        var name = names[i];
        lines[i].say (name, false, () => {
            undone += name;
            return null;
        });
    }
    var newest = Ui.undo ();
    check ("Undo: of two lines on screen, the latest one's", newest && joined (undone) == "[second]", joined (undone));
    undone = {};
    second.say ("Something else");
    check ("Undo: a line that offers none has none to run", !second.undo () && second.lab.get_label () == "Something else");
    var elsewhere = Ui.undo (other);
    check ("Undo: only the page being shown's", !elsewhere && undone.length == 0, joined (undone));
    var ran = Ui.undo ();
    check ("Undo: the latest line on screen that still offers one", ran && joined (undone) == "[first]", joined (undone));
    check ("Undo: then there's none", !Ui.undo () && joined (undone) == "[first]", joined (undone));
    away.say ("");
    win.show_page ("weather");
    wait_until (() => !page.get_mapped (), 5);
    win.stack.remove (page);

    // core's readings of what others wrote
    var o = data ("{\"layouts\": \"us\", \"some\": [\"a\", 1, \"b\"]}").get_object ();
    check ("a list of texts: its texts, and none where there's no list", Core.texts (o, "layouts").length == 0
           && joined (Core.texts (o, "some")) == "[a, b]" && Core.texts (o, "none").length == 0, joined (Core.texts (o, "some")));
    check ("a yes or no: an empty list or table is a no", !Common.truthy (data ("{}")) && !Common.truthy (data ("[]"))
           && Common.truthy (data ("{\"a\": 0}")) && Common.truthy (data ("[0]")));
    var errors = 0;
    var style = new Gtk.CssProvider ();
    style.parsing_error.connect (() => errors++);
    style.load_from_string (Panel.BASE_CSS () + Ui.css ());
    check ("GTK reads the window's whole stylesheet", errors == 0, "%d errors".printf (errors));
    if (check_ok ("a link: xdg-open is a stand-in here (never your browser)", only_stand_ins ({"xdg-open"})))
        check ("a link opens once, with xdg-open", Ui.link_button ("A link", "https://example.org/x").activate_link ()
               && wait_until (() => count_calls ("xdg-open https://example.org/x") == 1, 5), joined (calls ()));
    Gtk.Widget? side = null;
    foreach (var w in walk (win))
        if (w.has_css_class ("sidebar"))
            side = w;
    painted (win);
    Graphene.Rect foot, last = {};
    side.get_last_child ().compute_bounds (side, out foot);
    foreach (var w in walk (side))
        if (w.has_css_class ("nav"))
            w.compute_bounds (side, out last);
    var free = foot.origin.y - last.origin.y - last.size.height;
    check ("the status line is at the foot of the sidebar, away from the tabs", free > Kit.M (), "%g px".printf (free));
    var slider = new Gtk.Scale.with_range (Gtk.Orientation.HORIZONTAL, 0, 1, 1);
    Ui.framed (Panel.vbox ({Panel.vbox ({slider})}));
    check ("a drawer's sliders are as wide as Settings' own, at the right", slider.halign == Gtk.Align.END
           && slider.width_request == Ui.WIDE (), "%d".printf (slider.width_request));
    var themes = Path.build_filename (TREE, "themes");
    write (themes + "/a-note.text", "");
    write (themes + "/.toml", "");
    var listed = Core.theme_names ();
    FileUtils.unlink (themes + "/a-note.text");
    FileUtils.unlink (themes + "/.toml");
    check ("the themes are the .toml files, by name", !("" in listed) && listed.length > 0 && !(joined (listed).contains ("a-n"))
           && Core.text (lead_now (), "theme") in listed, joined (listed));
    var gist = Core.gist (new Core.Result ({}, 1, "", "first\nit broke. Again.\n"));
    check ("why a command failed, when its name isn't known", gist == "it broke", gist);
}

string glyph_of (Gtk.Widget? row) {
    var l = row != null ? label_in (row, "ricon") : null;
    return l != null ? l.get_label () : "None";
}

/* What a removed app left: a folder, a file, a link to a folder. */
void cleanup_icons (Window.Window win) {
    var home = Path.build_filename (WORLD, "home");
    var link = home + "/.local/share/hyppuccin-test-app";
    FileUtils.symlink (WORLD, link);
    var fresh = texts (built_page (win, "cleanup"));
    check ("cleanup: it says that it's looking", "Looking through your home folder…" in fresh, fresh);
    win.forget ("cleanup");
    win.show_page ("cleanup");
    wait_until (() => row_titled (page_of (win), "hyppuccin-test-app") != null, 5);
    string[] got = {};
    foreach (var path in new string[] {"~/.config/hyppuccin-test-app", "~/.local/state/hyppuccin-test-apprc",
                                       "~/.local/share/hyppuccin-test-app"}) {
        var g = glyph_of (any_row (page_of (win), path));
        got += g == PageHomeCleanup.FOLDER_ICON ? "folder" : g == PageHomeCleanup.FILE_ICON ? "file" : g;
    }
    check ("cleanup: a folder looks like one, a file and a link don't", joined (got) == "[folder, file, file]", joined (got));
    FileUtils.unlink (link);
    win.forget ("cleanup");
}

/* An answer that refuses the question (400): not a city it doesn't know, nor its weather. */
void weather_refused (Window.Window win) {
    stand_in (Path.build_filename (WORLD, "bin"), "curl", "printf 'Bad request\\n400'");
    win.show_page ("weather");
    filled (win);
    var entry = (Gtk.Entry) control (page_of (win), "City", typeof (Gtk.Entry));
    var saved = Core.text (table_now ("weather"), "city");
    entry.text = "Faro";
    entry.activate ();
    wait_until (() => "The bar keeps" in lines_said (page_of (win)), 5);
    check ("Weather: a question wttr.in refuses says to try again", lines_said (page_of (win))
           == "[Couldn't reach wttr.in. Try again in a minute. The bar keeps %s.]".printf (saved), lines_said (page_of (win)));
    var bin = Path.build_filename (WORLD, "bin");
    stand_in (bin, "curl", "exit 6");
    entry.text = "Tavira";
    entry.activate ();
    var first = lines_said (page_of (win));
    check ("Weather: …and so does no network", "Looking up Tavira" in first && wait_until (() =>
           lines_said (page_of (win)).has_prefix ("[Couldn't reach wttr.in."), 5), first + " " + lines_said (page_of (win)));
    // it timed out after a good start: not an answer
    stand_in (bin, "curl", "cat <<'EOF'\n%s\nEOF\nprintf 200; exit 28".printf (WTTR));
    entry.text = "Lagos";
    entry.activate ();
    first = lines_said (page_of (win));
    check ("Weather: …nor is an answer cut off by the time limit one", "Looking up Lagos" in first && wait_until (() =>
           lines_said (page_of (win)).has_prefix ("[Couldn't reach wttr.in."), 5), first + " " + lines_said (page_of (win)));
    entry.text = "Tavira";
    stand_in (bin, "curl", "cat <<'EOF'\n%s\nEOF\nprintf 200".printf (WTTR.replace ("\"Lisboa\"", "\"\"")));
    entry.activate ();
    wait_until (() => "Sunny" in lines_said (page_of (win)), 5);
    check ("Weather: a place without a region is told without a gap", "Lisbon, Portugal · " in lines_said (page_of (win)),
           lines_said (page_of (win)));
    Core.save ("weather", "city", Core.str_value (saved));
    win.forget ("weather");
}

/* The page after something was done on it: what's there now, once. */
void printing_drawn (Window.Window win) {
    var name = PagePrinting.printer_name ("socket://Office!/");
    check ("Printing: a printer's name ends in a letter or a number", name == "Office" && PagePrinting.printer_name ("usb://-!-/!") == "Printer"
           && PagePrinting.printer_name ("usb://HP/LaserJet%20M110?serial=1") == "HP-LaserJet-M110",
           name);
    var bin = Path.build_filename (WORLD, "bin");
    if (!check_ok ("Printing: lp and lpstat are stand-ins here (never your printers)", only_stand_ins ({"lp", "lpstat"})))
        return;
    stand_in (bin, "lpstat", "case $1 in\n-v) echo 'device for Office: ipp://office.local/ipp/print' ;;\n"
              + "-p) echo 'printer Office is idle.  enabled since today' ;;\n-d) echo 'system default destination: Office' ;;\nesac");
    Gtk.Widget page;
    try {
        page = PagePrinting.printing_page (win);
    } catch (GLib.Error e) {
        check ("Printing: builds with a printer", false, e.message);
        return;
    }
    wait_until (() => any_row (page, "Office") != null, 5);
    var asked = count_calls ("lpstat -o");
    any_button (page, "Test page").clicked ();
    wait_until (() => count_calls ("lpstat -o") > asked, 5);
    idle_for (0.1);
    var rows = 0;
    foreach (var w in walk (page))
        if (w is Gtk.Label && w.has_css_class ("rtitle") && ((Gtk.Label) w).get_label () == "Office")
            rows++;
    check ("Printing: after a test page the printers are listed once", rows == 1 && count_calls ("lp -d Office ") == 1
           && "Idle · ipp://office.local/ipp/print" in texts (any_row (page, "Office")), "%d times".printf (rows));
    // another one by the same name: "lpadmin -p Office" would change the first
    stand_in (bin, "lpadmin");
    if (check_ok ("Printing: lpadmin is a stand-in here (never your printers)", only_stand_ins ({"lpadmin"})))
        foreach (var w in walk (page))
            if (w is Gtk.Entry && ((Gtk.Entry) w).placeholder_text == "ipp://printer.local/ipp/print") {
                ((Gtk.Entry) w).text = "socket://Office!/";
                ((Gtk.Entry) w).activate ();
                wait_until (() => count_calls ("lpadmin -p") > 0, 5);
                check ("Printing: another printer with a name that's taken gets a number, so the first one stays",
                       count_calls ("lpadmin -p Office-2 -E -v socket://Office!/") == 1 && count_calls ("lpadmin -p Office ") == 0,
                       joined (calls ()));
                ((Gtk.Entry) w).text = "socket://OFFICE!/";   // CUPS takes the two for one
                ((Gtk.Entry) w).activate ();
                wait_until (() => count_calls ("lpadmin -p") > 1, 5);
                check ("Printing: …also when only its capitals differ", count_calls ("lpadmin -p OFFICE-") == 1
                       && count_calls ("lpadmin -p OFFICE ") == 0, joined (calls ()));
                // CUPS's list, asked for before the last one was in it
                wait_until (() => "  Added OFFICE-" in texts (page), 5);
                ((Gtk.Entry) w).text = "socket://oFFICE!/";
                ((Gtk.Entry) w).activate ();
                wait_until (() => count_calls ("lpadmin -p") > 2, 5);
                check ("Printing: …and when the list doesn't have the one before yet", count_calls ("lpadmin -p oFFICE-2 ") == 0
                       && count_calls ("lpadmin -p oFFICE-3 ") == 0 && count_calls ("lpadmin -p oFFICE-") == 1, joined (calls ()));
                break;
            }
    stand_in (bin, "lpstat", "echo 'lpstat: Scheduler is not running.' >&2; exit 1");
}

string upgrades_log;   // Cleanup.LOG is unowned

void about_checks (Window.Window win) {
    upgrades_log = Path.build_filename (WORLD, "upgrades.log");
    Cleanup.LOG = upgrades_log;
    var one = "[ALPM] upgraded a (1-1 -> 1-2)\n";
    write (upgrades_log, "[2026-01-04T09:00:00+0000] " + one + "[2026-01-05T10:00:01+0000] " + one + "[2026-01-05T10:00:02+0000] " + one);
    string? sub;
    var when = PageAbout.last_upgrade (out sub);
    var t = new DateTime.local (2026, 1, 5, 10, 0, 2);
    check ("About: the last upgrade's day and time, and how many packages it changed",
           when == "5 Jan 2026, " + Core.time_of_day ((double) t.to_unix ()) && sub != null && "· 2 packages" in sub, when + " " + (sub ?? "None"));
    var begun = "[ALPM] transaction started\n";
    write (upgrades_log, "[2026-01-05T10:00:01+0000] " + begun + "[2026-01-05T10:00:01+0000] " + one + "[2026-01-05T10:00:09+0000] " + begun
           + "[2026-01-05T10:00:58+0000] " + one + "[2026-01-05T10:01:02+0000] " + one + "[2026-01-05T10:02:02+0000] " + one);
    PageAbout.last_upgrade (out sub);
    check ("About: …all of them, in an upgrade that took minutes", sub != null && "· 3 packages" in sub, sub ?? "None");
    write (upgrades_log, "[2026-13-05T10:00:01+0000] " + one);
    when = PageAbout.last_upgrade (out sub);
    check ("About: …a day that can't be is shown as the log has it", when == "2026-13-05T10:00:01+0000" && sub == null, when);
    write (upgrades_log, "[2026-01-05T10:xx:01+0000] " + one);
    when = PageAbout.last_upgrade (out sub);
    check ("About: …nor a time that isn't one", when == "2026-01-05T10:xx:01+0000" && sub == null, when);
    try {
        var cut = "[2026-01-04T09:00:00+0000] " + one + "@@@\n[2026-01-06T10:xx:01+0000] " + one;
        var bytes = cut.data;
        for (var i = 0; i < bytes.length; i++)
            if (bytes[i] == '@')
                bytes[i] = 0;
        FileUtils.set_data (upgrades_log, bytes);
        var after = PageAbout.last_upgrade (out sub);
        check ("About: a log with NULs in it (a power cut) is read to its end", after == "2026-01-06T10:xx:01+0000", after);
    } catch (FileError e) {
        check ("About: a log with NULs in it", false, e.message);
    }
    // with the bar's last look for updates
    var cache = Updates.CACHE ();
    if (check_ok ("About: the last look for updates is the scratch home's (never yours)", cache.has_prefix (WORLD + "/"), cache)) {
        var kept = Common.read (cache);
        write (upgrades_log, "[2026-01-05T10:00:01+0000] " + one);
        string[] said = {};
        foreach (var pkgs in new string[] {"", "{\"name\": \"a\", \"old\": \"1\", \"new\": \"2\", \"src\": \"extra\"}"}) {
            write (cache, "{\"time\": 1, \"repo\": [%s], \"aur\": []}".printf (pkgs));
            PageAbout.last_upgrade (out sub);
            var at = (sub ?? "").last_index_of (" · ");
            said += at >= 0 ? sub.substring (at + " · ".length) : "None";
        }
        write (cache, "{\"time\": 1, \"repo\": [], \"aur\": [], \"errors\": [\"Couldn't check the AUR.\"]}");
        PageAbout.last_upgrade (out sub);
        check ("About: a look for updates that failed isn't up to date", (sub ?? "").has_suffix (" · couldn't check for updates"), sub ?? "None");
        check ("About: how many updates wait, or that there's none", joined (said) == "[up to date, 1 pending]", joined (said));
        if (kept != null)
            write (cache, kept);
        else
            FileUtils.unlink (cache);
    }
    write (upgrades_log, "[2026-01-05T10:00:01+0000] [ALPM] installed a (1-1)\n");
    when = PageAbout.last_upgrade (out sub);
    check ("About: …and with none, Never", when == "Never" && sub == null, when);
    Cleanup.LOG = clean_log;

    var page = built_page (win, "about");
    var who = Core.account ();
    var user = texts (any_row (page, "User"));
    check ("About: the user by full name and login, or the login alone", user.has_suffix (
               who.full_name != "" ? "\n%s (%s)".printf (who.full_name, who.pw_name) : "\n" + who.pw_name));
    var source = any_row (page, "Source code");
    Gtk.LinkButton? to = null;
    foreach (var w in walk (source))
        if (w is Gtk.LinkButton)
            to = (Gtk.LinkButton) w;
    check ("About: the source code is a link to where it's kept", to != null && to.uri.has_prefix ("https://"), texts (source));
    Gtk.Widget? mark = null;
    foreach (var w in walk (page))
        if (w is Gtk.Image && ((Gtk.Image) w).pixel_size == 96)
            mark = w.get_parent ();
    int tall, inside = 0, none;
    mark.measure (Gtk.Orientation.VERTICAL, -1, out tall, out none, null, null);
    for (var c = mark.get_first_child (); c != null; c = c.get_next_sibling ()) {
        int h;
        c.measure (Gtk.Orientation.VERTICAL, -1, out h, out none, null, null);
        inside += h + (c.get_next_sibling () != null ? Kit.S () : 0);
    }
    check ("About: the mark and the name have air around them", tall > inside, "%d, %d inside".printf (tall, inside));
    var memory = Sysinfo.memory ();
    check ("About: the processor and the memory are told", texts (any_row (page, "Processor")).has_suffix (
               "\n" + (Sysinfo.processor () != "" ? Sysinfo.processor () : "?")) && memory != null
           && Sysinfo.gib (memory[0]) in texts (any_row (page, "Memory")).split ("\n"),
           texts (any_row (page, "Processor")) + " " + texts (any_row (page, "Memory")));
}

/* The pills that are on in that row. */
string pills_on (Gtk.Widget? row) {
    string[] on = {};
    foreach (var w in walk (row))
        if (w is Gtk.Button && w.has_css_class ("pill") && w.has_css_class ("on"))
            on += ((Gtk.Button) w).get_label ();
    return joined (on);
}

void power_checks (Window.Window win) {
    if (!check_ok ("Power: the keep-awake timer is the scratch run folder's (never yours)", global::Idle.UNTIL ().has_prefix (WORLD + "/"),
                   global::Idle.UNTIL ()))
        return;
    // a battery of the checks' own, and a timer that ends later (one that's over stops what runs)
    var fs = Path.build_filename (WORLD, "battery");
    string[,] files = {{"AC/online", "1"}, {"BAT0/capacity", "60"}, {"BAT0/status", "Charging"}, {"BAT0/energy_now", "30000000"},
                       {"BAT0/energy_full", "50000000"}, {"BAT0/energy_full_design", "50000000"}, {"BAT0/power_now", "20000000"},
                       {"BAT0/voltage_now", "12000000"}, {"BAT0/manufacturer", "Test Co."}, {"BAT0/model_name", "T9"}};
    for (var i = 0; i < files.length[0]; i++)
        write (fs + "/sys/class/power_supply/" + files[i, 0], files[i, 1] + "\n");
    var awake_until = get_real_time () / 1000000 + 86400;
    write (global::Idle.UNTIL (), "%s 3600".printf (awake_until.to_string ()));
    Battery.FS_ROOT = fs;
    Json.Object? d = null;
    try {
        d = PagePower.power_get ().get_object ();
    } catch (GLib.Error e) {
        check ("Power: its readings", false, e.message);
        return;
    } finally {
        Battery.FS_ROOT = null;
        FileUtils.unlink (global::Idle.UNTIL ());
    }
    var said = texts (PagePower.power_build (Drawers.node_of (d)));
    check ("Power: the battery's own name, and what it draws", "\nTest Co. T9" in said && "\nPower draw\n20.0 W" in said, said);
    check ("Power: a battery that charges says when it's full", "\n60%\nCharging · 1h 00m to full\n" in said, said);
    d.get_object_member ("bat").set_double_member ("watts", 0);
    said = texts (PagePower.power_build (Drawers.node_of (d)));
    check ("Power: …and no time when the battery doesn't say how fast", "\n60%\nCharging\n" in said
           && !("Power draw" in said), said);

    d.get_object_member ("bat").set_double_member ("watts", 10);
    d.get_object_member ("bat").set_boolean_member ("charging", false);
    said = texts (PagePower.power_build (Drawers.node_of (d)));
    check ("Power: on battery, how long it lasts", "\n60%\nOn battery · 3h 00m left\n" in said, said);

    if (check_ok ("Power: powerprofilesctl is a stand-in here (never your power mode)", only_stand_ins ({"powerprofilesctl"}))) {
        var page_live = Panel.live;
        Panel.live = counting_live ();
        var looked = refreshed ();
        any_button (PagePower.power_build (Drawers.node_of (d)), "Performance").clicked ();
        check ("Power: a mode picked is set, and the page looks again", wait_until (() =>
               count_calls ("powerprofilesctl set performance") == 1 && refreshed () > looked, 5), joined (calls ()));
        Panel.live = page_live;
        d.set_null_member ("profile");
        said = texts (any_row (PagePower.power_build (Drawers.node_of (d)), "Power mode"));
        check ("Power: installed but not running is told apart from not installed", "Not running" in said, said);
    }

    d.set_boolean_member ("awake", true);
    d.set_int_member ("until", awake_until);
    said = texts (any_row (PagePower.power_build (Drawers.node_of (d)), "Keep awake"));
    check ("Power: kept awake until when", "On until " + Core.time_of_day ((double) awake_until) in said, said);
    var lengths = 0;
    foreach (var w in walk (any_row (PagePower.power_build (Drawers.node_of (d)), "For")))
        if (w is Gtk.Button)
            lengths++;
    check ("Power: four lengths to keep it awake", lengths == 4, "%d".printf (lengths));
    var on = pills_on (any_row (PagePower.power_build (Drawers.node_of (d)), "For"));
    d.set_null_member ("dur");
    on += pills_on (any_row (PagePower.power_build (Drawers.node_of (d)), "For"));
    d.set_boolean_member ("awake", false);
    on += pills_on (any_row (PagePower.power_build (Drawers.node_of (d)), "For"));
    check ("Power: how long it's kept awake is the pill that's on", on == "[1 hour][Until off][]", on);

    var lead = Path.build_filename (TREE, "rice.toml");
    var toml = Common.read (lead) ?? "";
    set_now ("power", "suspend", Core.bool_value (false));
    win.forget ("power");
    win.show_page ("power");
    filled (win);
    ((Gtk.Switch) control (page_of (win), "Suspend", typeof (Gtk.Switch))).active = true;
    check ("Power: Suspend is saved, and its timer shows", saved_as ("power.suspend", "true")
           && wait_until (() => row_titled (page_of (win), "Suspend after") != null, 5), setting_now ("power.suspend"));
    ((Gtk.Switch) control (page_of (win), "Suspend", typeof (Gtk.Switch))).active = false;
    win.show_page ("weather");   // before the page is made again
    idle_for (0.5);
    check ("Power: …and going to another page right after it, you stay there", win.stack.get_visible_child_name () == "weather",
           win.stack.get_visible_child_name ());
    write (lead, toml);
    win.forget ("power");
}

/* Two outputs, a microphone and two apps: pactl only notes what it's asked. */
void sound_checks () {
    if (!check_ok ("Sound: pactl is a stand-in here (never your sound)", only_stand_ins ({"pactl"})))
        return;
    var vol = "\"mute\": false, \"volume\": {\"mono\": {\"value_percent\": \"40%\"}}";
    string[] devs = {};
    foreach (var name in new string[] {"one", "two", "mic"})
        devs += "{\"name\": \"%s\", \"description\": \"Test %s\", %s}".printf (name, name, vol);
    var page = PageSound.sound_build (data ("{\"sink\": %s, \"src\": %s, \"sinks\": [%s, %s], \"sources\": [%s], \"inputs\": [%s, %s]}".printf (
        devs[1], devs[2], devs[0], devs[1], devs[2],
        "{\"index\": 7, \"properties\": {\"application.name\": \"Player\"}, %s}".printf (vol),
        "{\"properties\": {\"application.name\": \"Lost\"}, %s}".printf (vol))));
    check ("Sound: the output in use says so, another can be used", "In use" in texts (any_row (page, "Test two"))
           && any_button (any_row (page, "Test two"), "Use") == null && !("In use" in texts (any_row (page, "Test one"))),
           texts (page));
    var use = any_button (any_row (page, "Test one"), "Use");
    var page_live = Panel.live;
    Panel.live = counting_live ();
    var looked = refreshed ();
    if (use != null)
        use.clicked ();
    check ("Sound: …with Use, and the page looks again", wait_until (() => count_calls ("pactl set-default-sink one") == 1
           && refreshed () > looked, 5), joined (calls ()));
    idle_for (0.3);
    looked = refreshed ();

    // each slider's own mute button, down the page
    string[] want = {"pactl set-sink-mute @DEFAULT_SINK@ toggle", "pactl set-source-mute @DEFAULT_SOURCE@ toggle",
                     "pactl set-sink-input-mute 7 toggle"};
    var n = 0;
    foreach (var w in walk (page)) {
        if (!(w is Gtk.Scale))
            continue;
        foreach (var b in walk (row_of (w)))
            if (b is Gtk.Button) {
                ((Gtk.Button) b).clicked ();
                break;
            }
        n++;
    }
    string[] wrong = {};
    foreach (var cmd in want)
        if (!wait_until (() => count_calls (cmd) == 1, 5))
            wrong += cmd;
    check ("Sound: …and it looks again after a mute", wait_until (() => refreshed () > looked, 5));
    Panel.live = page_live;
    check ("Sound: an app nothing can be asked of (no index) isn't there", any_row (page, "Lost") == null && any_row (page, "Player") != null, texts (page));
    check ("Sound: each slider mutes its own", n == 3 && wrong.length == 0, "%d sliders, not asked: %s".printf (n, joined (wrong)));
    var empty = texts (PageSound.sound_build (null));
    check ("Sound: with nothing there, each group says so", "No output device" in empty && "No microphone" in empty
           && "Nothing playing" in empty, empty);
}

/* Whether the process pid runs: there, and not ended waiting to be reaped (Z). */
bool running (int pid) {
    var stat = Common.read ("/proc/%d/stat".printf (pid));
    if (stat == null)
        return false;
    var end = stat.last_index_of (")");
    return end > 0 && stat.length > end + 2 && stat[end + 2] != 'Z';
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: settings-test TREE\n");
        return 2;
    }
    // a scratch copy only: never the project itself ($HOME, not get_home_dir (): GLib keeps
    // its first answer, and setup () moves HOME to the scratch home for the pages)
    var real_root = Posix.realpath (Path.build_filename (Environment.get_variable ("HOME") ?? "", ".hyppuccin")) ?? "";
    var tree = Posix.realpath (args[1]) ?? "";
    if (tree == "" || tree == real_root || !FileUtils.test (Path.build_filename (tree, "rice.toml"), FileTest.EXISTS)) {
        printerr ("settings-test: %s isn't a scratch copy (tests/lib.vala scratch_tree)\n", args[1]);
        return 2;
    }
    var me = Posix.realpath (args[0]) ?? args[0];
    setup (tree);
    fixtures ();
    watch_criticals ();
    var app = new Gtk.Application (null, ApplicationFlags.NON_UNIQUE);
    app.activate.connect (() => {
        app.hold ();
        var win = new_window (app);
        pages (win);
        printing_start (win);
        window_checks (win);
        if (show (win)) {
            core_checks (win);
            apply_checks ();
            undo_checks (win);
            saving_checks (win);
            keys_checks (win);
            page_checks (win);
            theme_checks (win);
            bar_meanwhile_checks (win);
            weather_race_checks (win);
            cleanup_meanwhile_checks (win);
            verify_name_check ();
            printing_language_check ();
            printing_search_check (win);
            about_day_check ();
            follow_checks (win);
            other_theme_checks (win);
            lines_checks (win);
            hover_checks (win);
            bar_undo_checks (win);
            error_words_checks (win);
            empty_checks (win);
            advanced_checks (win);
            a11y_checks (win);
            appearance_checks (win);
            graphics_checks ();
            health_checks (win);
            verify_ends ();
            cleanup_icons (win);
            weather_refused (win);
            printing_drawn (win);
            printing_added (win);
            about_checks (win);
            power_checks (win);
            sound_checks ();
            words (win);
            larger_text (win);
            string[] ids = {};
            foreach (var id in win.built.get_keys ())
                ids += id;
            foreach (var id in ids)
                win.forget (id);
            words (win, " at larger text");
        }
        // again from an empty rice.toml
        write (Path.build_filename (TREE, "rice.toml"), "");
        pages (win, " from an empty rice.toml");
        program_checks (me);
        win.destroy ();
        Window.cleanup ();
        idle_for (0.2);
        check_criticals ();
        app.release ();
    });
    app.run (null);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
