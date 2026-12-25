/* What the Settings checks share: the scratch copy's own world, stand-in commands, the window, and finding
 * things on a page. tests/settings_test.vala uses it; any other Settings test can too
 * (build it in with tests/settings_lib.vala and the Settings sources).
 *
 * setup (TREE) gives this process a world of its own before GTK starts: HOME and the XDG
 * folders in a folder beside TREE (TREE-world), its own XDG_RUNTIME_DIR (the display's
 * socket is named by its full path), stand-ins first on PATH for every command that
 * acts (each notes its arguments in calls.log), stand-ins for TREE's bin/rice and
 * hypr/scripts/popup.sh, and a plain English locale. Hyprland is only asked read-only questions, and for the hide
 * rule (hide_test_windows), as tests/lib.vala does. */
namespace SettingsLib {
    public string TREE;
    public string WORLD;          // TREE-world: home, XDG folders, stand-ins, calls.log
    public string CALLS;
    public string REAL_RUNTIME;   // the session's XDG_RUNTIME_DIR, for the real hyprctl
    public string? REAL_HYPRCTL;
    public int failed = 0;

    public void check (string name, bool ok, string? detail = "") {
        if (ok) {
            print ("PASS %s\n", name);
        } else {
            string[] words = {};
            foreach (var w in (detail ?? "").split_set (" \t\n\r"))
                if (w != "")
                    words += w;
            print ("FAIL %s\t%s\n", name, string.joinv (" ", words));
            failed++;
        }
    }

    GenericArray<string>? criticals = null;
    Mutex criticals_lock;

    /* Notes GLib's and GTK's critical messages from now on, wherever they come from: each says
     * that this program asked for something that can't be. They're printed as before. */
    public void watch_criticals () {
        criticals = new GenericArray<string> ();
        Log.set_writer_func ((level, fields) => {
            if ((level & (LogLevelFlags.LEVEL_CRITICAL | LogLevelFlags.LEVEL_ERROR)) != 0)
                foreach (unowned var f in fields)
                    if (f.key == "MESSAGE") {
                        criticals_lock.lock ();
                        criticals.add ((string) f.value);
                        criticals_lock.unlock ();
                    }
            return Log.writer_default (level, fields);
        });
    }

    public void check_criticals () {
        criticals_lock.lock ();
        string[] said = {};
        foreach (var c in criticals)
            if (!(c in said))
                said += c;
        criticals_lock.unlock ();
        check ("GLib and GTK have no critical message", said.length == 0, string.joinv (" | ", said));
    }

    /* The view's data the checks give a page, from JSON. */
    public Json.Node? data (string json) {
        try {
            return Json.from_string (json);
        } catch (GLib.Error e) {
            check ("the test's data is JSON", false, e.message);
            return null;
        }
    }

    int refreshes = 0;

    /* A live view of the checks' own in place of the page's, so what asks for a refresh can be
     * told: refreshed () counts them. Its own timer never runs. */
    public Panel.Live counting_live () {
        return new Panel.Live (() => {
            AtomicInt.inc (ref refreshes);
            return null;
        }, (d) => new Gtk.Label (""), 1000000);
    }

    public int refreshed () {
        return AtomicInt.get (ref refreshes);
    }

    /* Run the main loop until done () says so, or `seconds` pass. → done () */
    public bool wait_until (owned SourceFunc done, double seconds) {
        var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
        while (!done () && get_monotonic_time () < end) {
            if (!MainContext.default ().iteration (false))
                Thread.usleep (5000);
        }
        return done ();
    }

    public void idle_for (double seconds) {
        wait_until (() => false, seconds);
    }

    /* Whether a live view under root is still reading, or has nothing to show yet. */
    public bool reading (Gtk.Widget root) {
        foreach (var w in walk (root)) {
            if (!(w is Panel.Live))
                continue;
            var lv = (Panel.Live) w;
            var c = lv.get_first_child ();
            if (lv.busy || c == null || (c is Gtk.Label && ((Gtk.Label) c).get_label () == "Loading…"))
                return true;
        }
        return false;
    }

    /* Until what's waiting to run has run (an idle callback's change) and the window has
     * painted a frame after it (at most a second): all of it laid out (a label's lines)
     * and drawn. → whether it painted one */
    public bool painted (Gtk.Widget win) {
        var ctx = MainContext.default ();
        for (var i = 0; i < 100 && ctx.pending (); i++)
            ctx.iteration (false);
        var clock = win.get_frame_clock ();
        if (clock == null) {
            idle_for (0.05);
            return false;
        }
        var n = 0;
        var id = clock.after_paint.connect (() => n++);
        win.queue_draw ();   // a frame, even when nothing changed
        wait_until (() => n >= 1, 1);
        clock.disconnect (id);
        return n >= 1;
    }

    /* Whether the window is still being drawn, said when it isn't: nothing in it is laid out
     * then, and every check that measures would be red for no reason of its own (36 were, the
     * day a setting was changed while they ran: Hyprland read its config again, 2026-12-22). */
    public bool still_drawn (Gtk.Widget win) {
        if (painted (win) || (hide_test_windows () && painted (win)))
            return true;
        check ("Hyprland still draws the hidden test window (was a setting changed meanwhile? Then run this again)", false);
        return false;
    }

    /* The page in view as it shows once it's filled in: none of its live views reading
     * (at most `seconds`), then drawn. What the checks once waited a fixed half second
     * for, as the events themselves. → whether it filled in */
    public bool filled (Window.Window win, double seconds = 20) {
        var ok = wait_until (() => !reading (page_of (win)), seconds);
        painted (win);
        return ok;
    }

    /* filled (), and the cross-fade to the page over: the page is all that's shown. */
    public bool shown (Window.Window win, double seconds = 20) {
        wait_until (() => !win.stack.transition_running, seconds);
        return filled (win, seconds);
    }

    // ── the world ──

    // tests/lib.vala HIDE_RULE, word for word
    public const string HIDE_RULE = "hl.window_rule({ name = \"rice-tests\", match = { class = \"^rice-test$\" }, "
        + "float = true, size = \"900 560\", workspace = \"special:rice-tests silent\", no_initial_focus = true, "
        + "render_unfocused = true, no_anim = true })";

    public void write (string path, string text, int mode = 0644) {
        try {
            DirUtils.create_with_parents (Path.get_dirname (path), 0755);
            FileUtils.set_contents (path, text);
            FileUtils.chmod (path, mode);
        } catch (FileError e) {
            printerr ("%s: %s\n", path, e.message);
        }
    }

    /* A stand-in: notes "NAME ARGS" in calls.log, then runs body (sh). */
    public void stand_in (string dir, string name, string body = "") {
        write (Path.build_filename (dir, name),
               "#!/bin/sh\necho \"%s $*\" >> '%s'\n%s\nexit 0\n".printf (name, CALLS, body), 0755);
    }

    public const string SINKS = """[{"index": 1, "name": "test.sink", "description": "Test Speakers", "mute": false,
"volume": {"front-left": {"value_percent": "40%"}, "front-right": {"value_percent": "40%"}}}]""";
    public const string SOURCES = """[{"index": 2, "name": "test.source", "description": "Test Microphone", "mute": false,
"volume": {"mono": {"value_percent": "100%"}}}, {"index": 3, "name": "test.sink.monitor", "description": "Monitor",
"mute": false, "volume": {"mono": {"value_percent": "100%"}}}]""";
    public const string INPUTS = """[{"index": 7, "mute": false, "volume": {"front-left": {"value_percent": "70%"}},
"properties": {"application.name": "Test Player", "media.name": "A song"}}]""";
    public const string WTTR = """{"current_condition": [{"temp_C": "18", "temp_F": "64", "weatherDesc": [{"value": "Sunny "}]}],
"nearest_area": [{"areaName": [{"value": "Lisbon"}], "region": [{"value": "Lisboa"}], "country": [{"value": "Portugal"}]}]}""";

    /* This process's own world (see the top); call first thing, before GTK. */
    public void setup (string tree) {
        TREE = tree.has_suffix ("/") ? tree.substring (0, tree.length - 1) : tree;
        WORLD = TREE + "-world";
        CALLS = Path.build_filename (WORLD, "calls.log");
        REAL_RUNTIME = Environment.get_variable ("XDG_RUNTIME_DIR") ?? "/run/user/%d".printf ((int) Posix.getuid ());
        REAL_HYPRCTL = Environment.find_program_in_path ("hyprctl");
        var home = Path.build_filename (WORLD, "home");
        var bin = Path.build_filename (WORLD, "bin");
        var run = Path.build_filename (WORLD, "run");
        foreach (var d in new string[] {home, bin, run, home + "/.config", home + "/.cache", home + "/.local/share",
                                        home + "/.local/state"})
            DirUtils.create_with_parents (d, 0700);
        write (CALLS, "");
        // the display, by its full path: XDG_RUNTIME_DIR is our own now
        var display = Environment.get_variable ("WAYLAND_DISPLAY") ?? "wayland-0";
        if (!display.has_prefix ("/"))
            Environment.set_variable ("WAYLAND_DISPLAY", Path.build_filename (REAL_RUNTIME, display), true);
        Environment.set_variable ("XDG_RUNTIME_DIR", run, true);
        Environment.set_variable ("HOME", home, true);
        Environment.set_variable ("XDG_CONFIG_HOME", home + "/.config", true);
        Environment.set_variable ("XDG_CACHE_HOME", home + "/.cache", true);
        Environment.set_variable ("XDG_DATA_HOME", home + "/.local/share", true);
        Environment.set_variable ("XDG_STATE_HOME", home + "/.local/state", true);
        // the system's own words (a file's error) in English, whatever language you use
        foreach (var name in Environment.list_variables ())
            if (name.has_prefix ("LC_") || name == "LANGUAGE")
                Environment.unset_variable (name);
        Environment.set_variable ("LANG", "C.UTF-8", true);
        Environment.set_variable ("HYPPUCCIN_ROOT", TREE, true);
        Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
        Environment.set_variable ("GDK_DEBUG", "no-portals", true);
        Environment.set_variable ("GIO_USE_VFS", "local", true);
        Environment.set_variable ("GTK_A11Y", "none", true);
        Environment.set_variable ("PATH", bin + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin"), true);

        // Hyprland: read-only questions go to the real one; anything else is only noted
        stand_in (bin, "hyprctl", ("case \" $* \" in *' -j '*|' version ') XDG_RUNTIME_DIR='%s' exec '%s' \"$@\" ;; "
                                   + "' submap ') echo default ;; esac").printf (REAL_RUNTIME, REAL_HYPRCTL ?? "/usr/bin/hyprctl"));
        stand_in (bin, "pactl", "case \"$*\" in\n"
                  + "'-f json list sinks') cat <<'EOF'\n%s\nEOF\n;;\n".printf (SINKS)
                  + "'-f json list sources') cat <<'EOF'\n%s\nEOF\n;;\n".printf (SOURCES)
                  + "'-f json list sink-inputs') cat <<'EOF'\n%s\nEOF\n;;\n".printf (INPUTS)
                  + "get-default-sink) echo test.sink ;;\nget-default-source) echo test.source ;;\nesac");
        stand_in (bin, "wpctl", "[ \"$1\" = get-volume ] && echo 'Volume: 0.40'");
        stand_in (bin, "powerprofilesctl", "[ \"$1\" = get ] && echo balanced");
        stand_in (bin, "systemctl", "[ \"$1\" = is-active ] && { echo inactive; exit 3; }");
        stand_in (bin, "lpstat", "echo 'lpstat: Scheduler is not running.' >&2; exit 1");
        stand_in (bin, "curl", "case \"$*\" in\n*wttr.in/Lisbon*) cat <<'EOF'\n%s\nEOF\nprintf 200 ;;\n".printf (WTTR)
                  + "*) printf '\\n404' ;;\nesac");
        foreach (var name in new string[] {"sudo", "pkexec", "gsettings", "notify-send", "kitty", "xdg-open", "pkill",
                                           "systemd-inhibit", "loginctl", "lpinfo", "lpadmin", "lpoptions", "lp",
                                           "cancel", "cupsctl", "nvtop", "hyprshutdown", "rofi"})
            stand_in (bin, name);
        // the tree's own programs that act: rice (Settings' rice apply / rice theme), the pop-up
        // and the scripts a page runs. rice fails, saying why, while WORLD/rice-fails is there
        stand_in (Path.build_filename (TREE, "bin"), "rice",
                  "[ -e '%s/rice-fails' ] && { echo 'it broke' >&2; exit 1; }".printf (WORLD));
        foreach (var name in new string[] {"weather", "weatherpanel"})
            stand_in (Path.build_filename (TREE, "bin"), name);
        foreach (var name in new string[] {"popup.sh", "a11y.sh", "lock.sh"})
            stand_in (Path.build_filename (TREE, "hypr/scripts"), name);
        Environment.set_prgname ("rice-test");
    }

    /* What the stand-ins were asked, one "NAME ARGS" a line. */
    public string[] calls () {
        string text;
        try {
            FileUtils.get_contents (CALLS, out text);
        } catch (FileError e) {
            return {};
        }
        string[] out_ = {};
        foreach (var ln in text.split ("\n"))
            if (ln != "")
                out_ += ln;
        return out_;
    }

    public int count_calls (string prefix) {
        var n = 0;
        foreach (var c in calls ())
            if (c.has_prefix (prefix))
                n++;
        return n;
    }

    /* Whether Hyprland took HIDE_RULE (asked again before each window that's shown). */
    public bool hide_test_windows () {
        if (REAL_HYPRCTL == null)
            return false;
        var env = Environ.set_variable (Environ.get (), "XDG_RUNTIME_DIR", REAL_RUNTIME, true);
        try {
            string out_text;
            int status;
            Process.spawn_sync (null, {REAL_HYPRCTL, "eval", HIDE_RULE}, env,
                                SpawnFlags.LEAVE_DESCRIPTORS_OPEN | SpawnFlags.STDERR_TO_DEV_NULL, null,
                                out out_text, null, out status);
            return Process.if_exited (status) && Process.exit_status (status) == 0 && out_text.strip () == "ok";
        } catch (SpawnError e) {
            return false;
        }
    }

    /* rice.toml as it is in the file now (no defaults). */
    public Json.Object lead_now () {
        try {
            return Toml.load (Path.build_filename (TREE, "rice.toml")).get_object ();
        } catch (GLib.Error e) {
            return new Json.Object ();
        }
    }

    public string joined (string[] a) {
        return "[" + string.joinv (", ", a) + "]";
    }

    // ── the window ──

    /* A Settings window as rice-settings makes it (its stylesheet on the display). */
    public Window.Window new_window (Gtk.Application app) {
        Theme.load ();
        var style = new Gtk.CssProvider ();
        style.load_from_string (Panel.BASE_CSS () + Ui.css ());
        Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
        return new Window.Window (app, style);
    }

    /* Map the window where Hyprland keeps class rice-test (hidden, floating, no focus),
     * nearly see-through as well; false (and nothing shown) if the rule didn't take. */
    public bool show (Window.Window win) {
        if (!hide_test_windows ()) {
            check ("Hyprland keeps the test windows out of sight", false,
                   "hyprctl eval didn't take the rule; no window opens on your screen");
            return false;
        }
        win.opacity = 0.01;
        win.present ();
        var there = wait_until (() => win.get_mapped (), 10);
        if (wait_until (() => page_of (win) != null, 5))   // some checks open the first page themselves
            filled (win);
        if (!there)
            check ("the test window shows", false, "it didn't within 10 seconds");
        return there;
    }

    public const double LARGER = 1.25;   // a larger text size: Settings → Accessibility → Text size at 125%

    /* The text sizes from a larger font.size, as `rice` works them out (type_steps), and
     * what Settings sizes from them when it starts: the sidebar (16 em), the sliders (20
     * em). Pages built from now on use them; the caller forgets the built ones. */
    public void larger_text (Window.Window win) {
        Theme.load ();
        var size = (int) Math.rint (Theme.TYPE["body"] * LARGER);
        Theme.TYPE["small"] = size - 1;
        Theme.TYPE["body"] = size;
        Theme.TYPE["large"] = size + 2;
        Theme.TYPE["title"] = (int) Math.rint (size * 1.5);
        Theme.TYPE["display"] = size * 2;
        var gtk = Gtk.Settings.get_default ();   // the fields' own text is GTK's
        var font = Pango.FontDescription.from_string (gtk.gtk_font_name);
        if (font.get_size_is_absolute ())
            font.set_absolute_size (font.get_size () * LARGER);
        else
            font.set_size ((int) (font.get_size () * LARGER));
        gtk.gtk_font_name = font.to_string ();
        foreach (var w in walk (win))
            if (w.has_css_class ("sidebar")) {
                w.set_size_request (16 * size, -1);
                break;
            }
        win.style.load_from_string (Panel.BASE_CSS () + Ui.css ());
    }

    // ── finding things ──

    void walk_into (Gtk.Widget w, GenericArray<Gtk.Widget> all) {
        all.add (w);
        for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
            walk_into (c, all);
    }

    public Gtk.Widget[] walk (Gtk.Widget? w) {
        var all = new GenericArray<Gtk.Widget> ();
        if (w != null)
            walk_into (w, all);
        return all.steal ();
    }

    public Gtk.Widget page_of (Window.Window win) {
        return win.stack.get_visible_child ();
    }

    /* The buttons on screen under root with that label, or whose tooltip starts so. */
    public Gtk.Button[] buttons (Gtk.Widget root, string? text = null, string? tooltip = null) {
        Gtk.Button[] out_ = {};
        foreach (var w in walk (root)) {
            if (!(w is Gtk.Button) || !w.get_mapped ())
                continue;
            var b = (Gtk.Button) w;
            if ((text != null && b.get_label () == text)
                || (tooltip != null && (b.tooltip_text ?? "").has_prefix (tooltip)))
                out_ += b;
        }
        return out_;
    }

    public Gtk.Button? button (Gtk.Widget root, string? text = null, string? tooltip = null) {
        var found = buttons (root, text, tooltip);
        return found.length > 0 ? found[0] : null;
    }

    /* The status lines on screen (Ui.message): their texts, and whether each offers Undo. */
    public string[] lines_shown (Gtk.Widget root, out bool[] undo) {
        string[] texts = {};
        bool[] offers = {};
        foreach (var w in walk (root)) {
            if (w is Gtk.Label && w.has_css_class ("found") && w.get_mapped () && ((Gtk.Label) w).get_label () != "") {
                texts += ((Gtk.Label) w).get_label ();
                var next = w.get_next_sibling ();
                offers += next != null && next.get_mapped ();
            }
        }
        undo = offers;
        return texts;
    }

    public string lines_said (Gtk.Widget root) {
        bool[] undo;
        var texts = lines_shown (root, out undo);
        string[] said = {};
        for (var i = 0; i < texts.length; i++)
            said += "%s%s".printf (texts[i], undo[i] ? " [Undo]" : "");
        return joined (said);
    }

    /* Whether a status line under root offers Undo. */
    public bool undo_offered (Gtk.Widget root) {
        bool[] undo;
        lines_shown (root, out undo);
        foreach (var u in undo)
            if (u)
                return true;
        return false;
    }

    /* The row (class row) a widget is in. */
    public Gtk.Widget? row_of (Gtk.Widget? w) {
        while (w != null && !w.has_css_class ("row"))
            w = w.get_parent ();
        return w;
    }

    /* The row on screen under root whose title is `title`. */
    public Gtk.Widget? row_titled (Gtk.Widget root, string title) {
        foreach (var w in walk (root))
            if (w is Gtk.Label && w.has_css_class ("rtitle") && ((Gtk.Label) w).get_label () == title && w.get_mapped ())
                return row_of (w);
        return null;
    }

    public string? title_of (Gtk.Widget? r) {
        foreach (var w in walk (r))
            if (w is Gtk.Label && w.has_css_class ("rtitle"))
                return ((Gtk.Label) w).get_label ();
        return null;
    }

    /* The titles of the rows just above and below r (None at an end), "above|below":
     * pages that redraw a list build new boxes, so a place is told by its neighbours. */
    public string neighbours (Gtk.Widget r) {
        Gtk.Widget? up = r.get_prev_sibling ();
        while (up != null && !up.has_css_class ("row"))
            up = up.get_prev_sibling ();
        Gtk.Widget? down = r.get_next_sibling ();
        while (down != null && !down.has_css_class ("row"))
            down = down.get_next_sibling ();
        return "%s|%s".printf (up != null ? title_of (up) ?? "None" : "None", down != null ? title_of (down) ?? "None" : "None");
    }

    /* Open every disclosure on the page in view, and draw it: a closed one has no rows to see. */
    public void open_all (Window.Window win) {
        var opened = false;
        foreach (var w in walk (page_of (win)))
            if (w is Gtk.Expander && w.has_css_class ("more") && !((Gtk.Expander) w).expanded)
                opened = ((Gtk.Expander) w).expanded = true;
        if (opened)
            filled (win);
    }

    /* The control of that type in the row titled `title` under root. */
    public Gtk.Widget? control (Gtk.Widget root, string title, Type kind) {
        var r = row_titled (root, title);
        if (r == null)
            return null;
        foreach (var w in walk (r))
            if (w.get_type ().is_a (kind))
                return w;
        return null;
    }

    /* The status line's label on the page, the first one saying something. */
    public Gtk.Label? line_label (Gtk.Widget root) {
        foreach (var w in walk (root))
            if (w is Gtk.Label && w.has_css_class ("found") && w.get_mapped () && ((Gtk.Label) w).get_label () != "")
                return (Gtk.Label) w;
        return null;
    }

    /* The row a status line is (Ui.in_place): label → line → its row. */
    public Gtk.Widget? line_row (Gtk.Widget root) {
        var lab = line_label (root);
        var r = lab != null ? lab.get_parent ().get_parent () : null;
        return r != null && r.has_css_class ("row") ? r : null;
    }

    /* Ctrl + Z, through the window's key handler. */
    public bool ctrl_z (Window.Window win) {
        return win.on_key (Gdk.Key.z, 0, Gdk.ModifierType.CONTROL_MASK);
    }

    public string? sha (string path) {
        uint8[] data;
        try {
            FileUtils.get_data (path, out data);
        } catch (FileError e) {
            return null;
        }
        return Checksum.compute_for_data (ChecksumType.SHA256, data);
    }

    public string[] dropdown_items (Gtk.DropDown dd) {
        string[] out_ = {};
        var model = (Gtk.StringList) dd.model;
        for (uint i = 0; i < model.get_n_items (); i++)
            out_ += model.get_string (i);
        return out_;
    }

    public string dropdown_picked (Gtk.DropDown dd) {
        var item = dd.selected_item as Gtk.StringObject;
        return item != null ? item.string : "";
    }

    public int index_of (string[] list, string item) {
        for (var i = 0; i < list.length; i++)
            if (list[i] == item)
                return i;
        return -1;
    }

    /* Every label's text in w, one a line. */
    public string texts (Gtk.Widget? w) {
        string[] out_ = {};
        if (w != null)
            foreach (var x in walk (w))
                if (x is Gtk.Label)
                    out_ += ((Gtk.Label) x).get_label ();
        return string.joinv ("\n", out_);
    }

    /* The first button under root with that label, on screen or not. */
    public Gtk.Button? any_button (Gtk.Widget root, string text) {
        foreach (var w in walk (root))
            if (w is Gtk.Button && ((Gtk.Button) w).get_label () == text)
                return (Gtk.Button) w;
        return null;
    }

    /* The script or command of the last pop-up asked for (popup.sh's stand-in notes it all). */
    public string last_popup () {
        var text = Common.read (CALLS) ?? "";
        var at = text.last_index_of ("popup.sh rice-popup");
        return at >= 0 ? text.substring (at) : "";
    }

    public int popups () {
        return count_calls ("popup.sh rice-popup");
    }

    /* The sudo line of the pop-up asked for after the first `before` of them; "none" when none came. */
    public string sudo_line (int before, double seconds = 5) {
        if (wait_until (() => popups () > before, seconds))
            foreach (var line in last_popup ().split ("\n"))
                if (line.has_prefix ("sudo "))
                    return line;
        return "none";
    }

    /* The row with that title, on screen or not, behind a closed disclosure too. */
    public Gtk.Widget? any_row (Gtk.Widget root, string title) {
        foreach (var w in walk (root)) {
            if (w is Gtk.Expander && !((Gtk.Expander) w).expanded && ((Gtk.Expander) w).child != null) {
                var inside = any_row (((Gtk.Expander) w).child, title);
                if (inside != null)
                    return inside;
            }
            if (w is Gtk.Label && w.has_css_class ("rtitle") && ((Gtk.Label) w).get_label () == title)
                return row_of (w);
        }
        return null;
    }

    /* The control of that type in that row. */
    public Gtk.Widget? any_control (Gtk.Widget root, string title, Type kind) {
        foreach (var x in walk (any_row (root, title)))
            if (x.get_type ().is_a (kind))
                return x;
        return null;
    }

    /* Pick `name` in the dropdown of that row; false when it isn't there. */
    public bool pick (Gtk.Widget root, string title, string name) {
        var dd = (Gtk.DropDown?) any_control (root, title, typeof (Gtk.DropDown));
        var at = dd != null ? index_of (dropdown_items (dd), name) : -1;
        if (at >= 0)
            dd.selected = at;
        return at >= 0;
    }

    /* Whether these commands are stand-ins here (WORLD/bin), and the pop-up TREE's: asked
     * before a check has a page run one. */
    public bool only_stand_ins (string[] names) {
        foreach (var name in names)
            if (!(Environment.find_program_in_path (name) ?? "").has_prefix (Path.build_filename (WORLD, "bin") + "/"))
                return false;
        return Core.POPUP ().has_prefix (TREE + "/");
    }

    /* rice.toml's value as JSON, by "section.key"; "None" when it isn't there. */
    public string setting_now (string path) {
        var parts = path.split (".");
        var t = lead_now ();
        for (var i = 0; i < parts.length - 1; i++)
            t = Core.table (t, parts[i]);
        var n = Core.get (t, parts[parts.length - 1]);
        return n == null ? "None" : Common.dumps (n);
    }

    /* Whether that setting is `want` within 5 s (a slider saves a moment after it moves). */
    public bool saved_as (string path, string want) {
        return wait_until (() => setting_now (path) == want, 5);
    }
}
