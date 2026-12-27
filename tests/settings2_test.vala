/* Settings, the second half's checks (its pages, Undo, saving, shortcuts, keys and
 * words): Theme maker, Launcher, Default apps, Input devices (and its mice), the four
 * Shortcuts pages, Displays, Night light, Security, Repositories, Wi-Fi & VPN, Bluetooth
 * and User build and their live views load; the User page's picture chooser; Undo in
 * each place these pages offer it, and Default apps' picks; saving; a new shortcut's keys
 * through the window's key hook; Ctrl + Z in the search field; the subtitles on one line
 * (also at a larger text size).
 * tests/settings_test.vala checks the other pages.
 *
 * argv: TREE, a scratch copy (tests/lib.vala scratch_tree). Everything happens there and in
 * TREE-world beside it (SettingsLib.setup: a home, stand-in commands; this adds stand-ins
 * for nmcli, bluetoothctl, ufw, ClamAV and the other commands these pages run). The
 * window is a rice-test window, shown only once Hyprland took the hide rule. Run it on a
 * bus of its own: dbus-run-session --config-file=tests/bus.conf -- build/tests/settings2-test TREE
 *
 * No real key presses go through Hyprland (hyprctl dispatch): the keys' steps go through
 * the window's key handlers, with the typing inserted at the cursor and the text field's
 * own undo run as its Ctrl + Z would run it. */
using SettingsLib;

// the second half's pages (window.vala ids)
const string[] PAGES2 = {"thememaker", "launcher", "defaults", "input", "shortcuts", "kitty", "tmux", "nvim", "displays", "security",
                         "repos", "nightlight", "wifi", "bluetooth", "user"};
const string TEST_THEME = "hyppuccin-test";            // made in Settings
const string TEST_APP_ID = "rice-custom-hyppuccin-test";   // TEST_APP: an entry made in Settings
const string TEST_APP = "Hyppuccin test app";
const string DISPLAY = "Test Display T1";              // TEST_DISPLAY: remembered, not connected
const string[] TEST_MICE = {"Hyppuccin Test Mouse", "Hyppuccin Test Mouse 2"};   // [input.mice], not connected
const string MOUSE = "Hyppuccin Test Mouse";
const string DESK_DEFAULT = "\"Super + Q\" \"Super + E\"";   // as desk () says it
const double WAIT_S = 20;     // for the slowest live view's first data

string FACE;       // face_png (): the picture the User page shows here
string APP;        // the launcher entry's file
string THEME_FILE;
string MONITORS;   // desktop/monitors.vala's remembered displays

bool check_ok (string name, bool ok, string? detail = "") {
    check (name, ok, detail);
    return ok;
}

string said (Json.Node? n) {
    return n == null ? "None" : Json.to_string (n, false);
}

Json.Object table_of (Json.Object t, string name) {
    return t.has_member (name) && t.get_member (name).get_node_type () == Json.NodeType.OBJECT
        ? t.get_object_member (name) : new Json.Object ();
}

/* rice.toml [section.sub…] as it is in the file now. */
Json.Object table_now (string path) {
    var t = lead_now ();
    foreach (var part in path.split ("."))
        t = table_of (t, part);
    return t;
}

string file_text (string path) {
    string text;
    try {
        FileUtils.get_contents (path, out text);
    } catch (FileError e) {
        return "";
    }
    return text;
}

// ── what the checks work on ──

/* The desktop shortcuts the checks change, in rice.toml. */
void custom_shortcuts () {
    var custom = new Json.Object ();
    custom.set_member ("terminal", Core.list_value ({"Super + T", "Super + Q"}));
    custom.set_member ("file_manager", Core.str_value ("Super + Shift + F"));
    try {
        Leadfile.set_keys (Path.build_filename (TREE, "rice.toml"), "shortcuts.desktop", custom);
    } catch (GLib.Error e) {
        check ("the scratch rice.toml takes the changed shortcuts", false, e.message);
    }
}

/* A 1 × 1 PNG, made here. */
uint8[] face_png () {
    var pix = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 1, 1);
    pix.fill ((uint32) 255 << 24 | (uint32) 128 << 16);
    uint8[] png = {};
    try {
        pix.save_to_bufferv (out png, "png", {}, {});
    } catch (GLib.Error e) {
        printerr ("face.png: %s\n", e.message);
    }
    return png;
}

void fixtures () {
    var lead = Path.build_filename (TREE, "rice.toml");
    custom_shortcuts ();
    try {
        Leadfile.set_key (lead, "input", "layouts", Core.list_value ({"us", "tr"}));
        var mice = new Json.Object ();
        foreach (var m in TEST_MICE) {
            var cfg = new Json.Object ();
            cfg.set_member ("sensitivity", Core.float_value (0.5));
            cfg.set_member ("accel", Core.str_value ("flat"));
            cfg.set_member ("names", Core.list_value ({m}));
            mice.set_object_member (m, cfg);
        }
        try {
            Leadfile.set_keys (lead, "input.mice", mice);
        } catch (Leadfile.KeyError e) {   // a rice.toml without the section yet
            Leadfile.set_section (lead, "input.mice", mice);
        }
    } catch (GLib.Error e) {
        check ("the scratch rice.toml takes the test's layouts and mice", false, e.message);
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
    // the picture standing in for ~/.face (PageUser.account below)
    FACE = Path.build_filename (WORLD, "home", ".face");   // the scratch home's: the page says "~/.face"
    try {
        FileUtils.set_data (FACE, face_png ());
    } catch (FileError e) {
        printerr ("%s: %s\n", FACE, e.message);
    }
    // a remembered display (forgotten, then back) and its neighbour
    MONITORS = Monitors.STATE ();
    write (MONITORS, "desc:%s\t1920x1080@60.00\t1\t0\ndesc:Test Display T2\t2560x1440@144.00\t1.25\t0\n".printf (DISPLAY));
    // a theme made in Settings: the theme in use, marked
    var current = Core.text (lead_now (), "theme");
    THEME_FILE = Path.build_filename (TREE, "themes", TEST_THEME + ".toml");
    write (THEME_FILE, Themekit.MADE_MARK + "\n" + file_text (Path.build_filename (TREE, "themes", current + ".toml")));
    // a launcher entry made in Settings
    APP = Path.build_filename (Applist.USER_APPS (), TEST_APP_ID + ".desktop");
    write (APP, "[Desktop Entry]\nType=Application\nName=%s\nExec=true\nIcon=application-x-executable\n".printf (TEST_APP)
                + "Terminal=false\nX-Rice-Custom=true\n");
    // Files and Notes as entries without a MimeType: Default apps offers them all the same
    write (Path.build_filename (Applist.USER_APPS (), "hyppuccin-files.desktop"),
           "[Desktop Entry]\nType=Application\nName=Files\nExec=true %f\nIcon=system-file-manager\nCategories=Utility;\n");
    // an app for text that's there on every computer
    write (Path.build_filename (Applist.USER_APPS (), "checks-text.desktop"),
           "[Desktop Entry]\nType=Application\nName=Checks text\nExec=true %f\nMimeType=text/plain;text/markdown;\n");
    write (Path.build_filename (Applist.USER_APPS (), "mimeinfo.cache"),
           "[MIME Cache]\ntext/plain=checks-text.desktop;\ntext/markdown=checks-text.desktop;\n");
    write (Path.build_filename (Applist.USER_APPS (), "hyppuccin-notes.desktop"),
           "[Desktop Entry]\nType=Application\nName=Notes\nExec=true %f\nIcon=accessories-notes\nCategories=Utility;\n");
}

/* Stand-ins for what these pages run, beside SettingsLib's: Wi-Fi with two networks and a
 * VPN, a Bluetooth adapter with a paired device, the firewall and ClamAV (their files,
 * read-only, stay the machine's), and every command that would act. */
void stand_ins () {
    var bin = Path.build_filename (WORLD, "bin");
    stand_in (bin, "nmcli", "case \"$*\" in\n"
              + "'radio wifi') echo enabled ;;\n"
              + "*DEVICE,TYPE,STATE,CONNECTION*) echo 'wlan0:wifi:connected:Home' ;;\n"
              + "*ACTIVE,SSID,SIGNAL*) printf 'yes:Home:80:5180 MHz:36:540 Mbit/s:WPA2\\nno:Cafe:40:2412 MHz:1:54 Mbit/s:\\n' ;;\n"
              + "*NAME,TYPE,DEVICE*) printf 'Home:802-11-wireless:wlan0\\nWork VPN:wireguard:\\n' ;;\n"
              + "*NAME,TYPE*) printf 'Home:802-11-wireless\\nWork VPN:wireguard\\n' ;;\n"
              + "*IP4.ADDRESS,IP4.GATEWAY,IP4.DNS*) printf '192.168.1.5/24\\n192.168.1.1\\n192.168.1.1\\n' ;;\n"
              + "esac");
    stand_in (bin, "bluetoothctl", "case \"$*\" in\n"
              + "show) printf 'Controller 00:11:22:33:44:55 (public)\\n\\tName: test\\n\\tAlias: test\\n\\tPowered: yes\\n' ;;\n"
              + "'devices Paired') echo 'Device AA:BB:CC:DD:EE:01 Test Headphones' ;;\n"
              + "'info AA:BB:CC:DD:EE:01') printf 'Device AA:BB:CC:DD:EE:01 (public)\\n\\tName: Test Headphones\\n"
              + "\\tIcon: audio-headphones\\n\\tPaired: yes\\n\\tTrusted: yes\\n\\tConnected: no\\n' ;;\n"
              + "esac");
    foreach (var name in new string[] {"ddcutil", "brightnessctl", "hyprsunset", "ufw", "clamscan", "clamdscan",
                                       "freshclam", "usermod", "passwd", "chfn", "sudoedit"})
        stand_in (bin, name);
}

// ── finding things ──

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

/* The first dropdown under root with more than n items. */
Gtk.DropDown? dropdown_over (Gtk.Widget root, uint n) {
    foreach (var w in walk (root))
        if (w is Gtk.DropDown && ((Gtk.DropDown) w).model.get_n_items () > n)
            return (Gtk.DropDown) w;
    return null;
}

/* Whether the status line is a row between the same neighbours as the row that went. */
bool in_place_of (Window.Window win, string was, out string detail) {
    var r = line_row (page_of (win));
    var now = r != null ? neighbours (r) : "None";
    detail = "between %s, the row was between %s".printf (now, was);
    return now == was && was != "None|None";   // a place to tell
}

void check_in_place (string name, Window.Window win, string was) {
    string detail;
    var ok = in_place_of (win, was, out detail);
    check (name, ok, detail);
}

bool in_place (Window.Window win, string was) {
    string detail;
    return in_place_of (win, was, out detail);
}

/* A screen's Colour profile row: picked, kept, added from a file and put back. A stand-in
 * for Hyprland has the screen, and says ok to a change. */
void colour_profiles (Window.Window win) {
    var hyprctl = Path.build_filename (WORLD, "bin/hyprctl");
    var hyprctl_before = file_text (hyprctl);
    write (WORLD + "/space", "srgb");
    var mons_before = file_text (MONITORS);
    stand_in (Path.build_filename (WORLD, "bin"), "hyprctl", """case "$*" in
'monitors all -j') echo '[{"name": "DP-9", "description": "Test Co. T9 77", "make": "Test Co.", "model": "T9", "width": 1920,
"height": 1080, "refreshRate": 60.0, "scale": 1, "vrr": false, "disabled": false, "colorManagementPreset": "'"$(cat '%s')"'",
"availableModes": ["1920x1080@60.00Hz"]}]' ;;
eval*) echo ok ;;
esac""".printf (WORLD + "/space"));
    var icc = Path.build_filename (WORLD, "Downloads/panel.icc");
    var yours = Path.build_filename (Profiles.FOLDER (), "panel.icc");
    write (icc, "");
    write (WORLD + "/Downloads/letter.icc", "Dear screen");
    try {
        FileUtils.set_data (icc, IccLib.make ("Test Panel D65"));
    } catch (FileError e) {
        check ("displays: the test's ICC file", false, e.message);
    }
    win.show_page ("displays");
    Core.live_refresh (true);
    wait_until (() => row_titled (page_of (win), "Test Co. T9") != null, 9);   // not the screen you're on
    check ("displays: adaptive sync and the colour profile wait behind Advanced",
           row_titled (page_of (win), "Colour profile") == null && row_titled (page_of (win), "Adaptive sync (VRR)") == null
           && row_titled (page_of (win), "Resolution") != null);
    open_all (win);
    var dd = (Gtk.DropDown?) control (page_of (win), "Colour profile", typeof (Gtk.DropDown));
    if (check_ok ("displays: a screen has a Colour profile", dd != null && row_titled (page_of (win), "Test Co. T9") != null)) {
        check ("displays: …sRGB until another one is picked", dropdown_picked (dd) == "sRGB"
               && joined (dropdown_items (dd)) == "[sRGB, Display P3, Adobe RGB, From the screen]", joined (dropdown_items (dd)));
        dd.selected = 1;
        check ("displays: picked, it goes to Hyprland at once",
               count_calls ("hyprctl eval hl.monitor({ output = \"DP-9\", mode = \"1920x1080@60.00\", position = \"auto\", "
                            + "scale = \"1\", vrr = 0, cm = \"dp3\" })") == 1, joined (calls ()));
        wait_until (() => button (page_of (win), "Keep") != null, 9);
        check ("displays: …and isn't saved before Keep", file_text (MONITORS) == mons_before
               && button (page_of (win), "Keep") != null && button (page_of (win), "Revert") != null);
        wait_until (() => {
            dd = (Gtk.DropDown?) control (page_of (win), "Colour profile", typeof (Gtk.DropDown));
            return dd != null && dropdown_picked (dd) == "Display P3";
        }, 3);
        check ("displays: …but shows", dd != null && dropdown_picked (dd) == "Display P3");
        var reloads = count_calls ("hyprctl reload");
        PageDisplays.keep ();
        check ("displays: Keep saves it with the screen, and Hyprland reads it again",
               file_text (MONITORS) == mons_before + "desc:Test Co. T9 77\t1920x1080@60.00\t1\t0\tdp3\n"
               && count_calls ("hyprctl reload") == reloads + 1, file_text (MONITORS));

        write (WORLD + "/space", "dp3");   // as Hyprland says after it
        var kept = file_text (MONITORS);
        Json.Node? mon = null;
        try {
            mon = Drawers.items (PageDisplays.displays_get (), "mons")[0];
        } catch (GLib.Error e) {
        }
        PageDisplays.add_profile (mon, icc);
        wait_until (() => {
            var now = (Gtk.DropDown?) control (page_of (win), "Colour profile", typeof (Gtk.DropDown));
            return now != null && dropdown_picked (now) == "Test Panel D65";
        }, 9);
        dd = (Gtk.DropDown?) control (page_of (win), "Colour profile", typeof (Gtk.DropDown));
        check ("displays: a file that's added is yours, picked and listed by its name", dropdown_picked (dd) == "Test Panel D65"
               && FileUtils.test (yours, FileTest.EXISTS) && count_calls (@"hyprctl eval hl.monitor({ output = \"DP-9\", "
               + "mode = \"1920x1080@60.00\", position = \"auto\", " + @"scale = \"1\", vrr = 0, icc = \"$yours\" })") == 1,
               dropdown_picked (dd) + " " + joined (calls ()));
        reloads = count_calls ("hyprctl reload");
        var page_live = Panel.live;
        Panel.live = counting_live ();
        var looked = refreshed ();
        PageDisplays.revert ();
        var last = calls ();
        check ("displays: Revert puts the colour space back, after Hyprland has let go of the file",
               count_calls ("hyprctl reload") == reloads + 1 && last[last.length - 1].has_suffix ("cm = \"dp3\" })")
               && file_text (MONITORS) == kept, last[last.length - 1]);
        check ("displays: …and the page looks again once the screen has it", wait_until (() => refreshed () > looked, 5));
        Panel.live = page_live;
        Core.live_refresh (true);

        var evals = count_calls ("hyprctl eval");
        PageDisplays.add_profile (mon, WORLD + "/Downloads/letter.icc");
        var said = false;
        wait_until (() => {
            foreach (var w in walk (page_of (win)))
                if (w is Gtk.Label && ((Gtk.Label) w).get_label ().has_prefix ("That isn't a colour profile."))
                    said = true;
            return said;
        }, 9);
        check ("displays: a file that isn't one changes nothing, and the page says so",
               said && count_calls ("hyprctl eval") == evals);
    }
    // a name as long as calibration tools write them
    string[] shorts = {"a", "b"}, longs = {"a", "ACM 27Q1X 2026-12-01 21-14 120cdm2 D6500 2.2 F-S XYZLUT+MTX"};
    int least, wide, wider;
    Ui.dropdown (shorts, "b", (o) => {}, null, false, 15).measure (Gtk.Orientation.HORIZONTAL, -1, out least, out wide, null, null);
    var long_one = Ui.dropdown (longs, longs[1], (o) => {}, null, false, 15);
    long_one.measure (Gtk.Orientation.HORIZONTAL, -1, out least, out wider, null, null);
    check ("a dropdown of a set width keeps it, however long the name", wide == wider, @"$wide px, then $wider");
    Gtk.ListView? open = null;
    foreach (var w in walk (long_one))
        if (w is Gtk.ListView)
            open = (Gtk.ListView) w;
    check ("…and its open list has the whole name", open != null && open.factory == long_one.list_factory
           && open.factory != long_one.factory);
    PageDisplays.confirm ().error = "";
    write (hyprctl, hyprctl_before, 0755);
    write (MONITORS, mons_before);
    FileUtils.remove (yours);
    Core.live_refresh (true);
}

/* A screen's refresh rate: picked, on the screen, waiting in the bar, kept. The stand-in
 * screen changes to the mode it's told. */
void refresh_rate (Window.Window win) {
    var hyprctl = Path.build_filename (WORLD, "bin/hyprctl");
    var hyprctl_before = file_text (hyprctl);
    var mons_before = file_text (MONITORS);
    write (WORLD + "/hz", "60.00");
    stand_in (Path.build_filename (WORLD, "bin"), "hyprctl", """case "$*" in
'monitors all -j') echo '[{"name": "eDP-1", "description": "Test 0x1", "make": "Test", "model": "Panel", "width": 1920,
"height": 1200, "refreshRate": '"$(cat '%s')"', "scale": 1.25, "vrr": false, "disabled": false, "colorManagementPreset": "srgb",
"availableModes": ["1920x1200@240.00Hz", "1920x1200@60.00Hz"]}]' ;;
eval*) echo "$*" | sed -n 's/.*mode = "1920x1200@\([0-9.]*\)".*/\1/p' > '%s'; echo ok ;;
esac""".printf (WORLD + "/hz", WORLD + "/hz"));
    win.show_page ("displays");
    Core.live_refresh (true);
    Gtk.DropDown? dd = null;
    wait_until (() => {
        dd = (Gtk.DropDown?) control (page_of (win), "Refresh rate", typeof (Gtk.DropDown));
        return dd != null && joined (dropdown_items (dd)) == "[240.00 Hz, 60.00 Hz]";
    }, 9);
    if (check_ok ("displays: a screen's refresh rates, fastest first, on the one it has", dd != null
                  && joined (dropdown_items (dd)) == "[240.00 Hz, 60.00 Hz]" && dropdown_picked (dd) == "60.00 Hz")) {
        dd.selected = 0;
        wait_until (() => button (page_of (win), "Keep") != null, 9);
        check ("displays: a faster rate goes to the screen at once, and waits for Keep",
               file_text (WORLD + "/hz").strip () == "240.00" && button (page_of (win), "Keep") != null
               && file_text (MONITORS) == mons_before, file_text (WORLD + "/hz"));
        PageDisplays.keep ();
        wait_until (() => button (page_of (win), "Keep") == null, 9);
        check ("displays: …kept, it's saved and the screen stays on it", "eDP-1\t1920x1200@240.00\t1.25\t0\n" in file_text (MONITORS)
               && file_text (WORLD + "/hz").strip () == "240.00" && button (page_of (win), "Keep") == null, file_text (MONITORS));
    }
    write (hyprctl, hyprctl_before, 0755);
    write (MONITORS, mons_before);
    Core.live_refresh (true);
}

/* Whether the first status line on the page offers Undo. */
bool first_offers_undo (Window.Window win) {
    bool[] undo;
    var shown = lines_shown (page_of (win), out undo);
    return shown.length > 0 && undo[0];
}

bool lines_none (Gtk.Widget root) {
    bool[] undo;
    return lines_shown (root, out undo).length == 0;
}

/* Ctrl + Z as the window takes it: its key hook and the focused text field first. */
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

// ── every page builds, and its live views load ──

void pages (Window.Window win) {
    var built = new GenericArray<Built> ();
    foreach (var entry in Window.PAGES ()) {
        if (!(entry.id in PAGES2))
            continue;
        Gtk.Widget? content = null;
        try {
            content = entry.build (win);
        } catch (GLib.Error e) {
            check (@"$(entry.title) builds", false, e.message);
            continue;
        }
        check (@"$(entry.title) builds", content != null);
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
            var name = "%s shows its live data%s".printf (b.page.title, b.lives.length > 1 ? " (%d)".printf (n + 1) : "");
            check (name, state == "loaded", state == "error" ? "reading its data failed (its error is on stderr)"
                                                             : "still loading after %g s".printf (WAIT_S));
        }
    }
}

/* Security → Antivirus reads each signature file's header ("ClamAV-VDB:time:version:
 * signatures:…"): one whose count isn't a number is passed over for the other file of
 * that name, never read as 0 signatures. In a folder of the checks' own. */
void clamav_headers () {
    var dir = Path.build_filename (WORLD, "clamav");
    DirUtils.create_with_parents (dir, 0755);
    string[,] files = {{"daily.cld", "ClamAV-VDB:14 Dec 2026 07-08 +0000:27485:x2076954:90:"},
                       {"daily.cvd", "ClamAV-VDB:13 Dec 2026 07-08 +0000:27484:2076000:90:"},
                       {"main.cvd", "ClamAV-VDB:16 Sep 2021 08-32 -0400:62:6647427:90:"},
                       {"bytecode.cld", "ClamAV-VDB:01 Dec 2026 10-00 +0000:339:: 90:"}};
    for (var i = 0; i < files.length[0]; i++)
        write (Path.build_filename (dir, files[i, 0]), files[i, 1] + string.nfill (300, ' '));
    PageSecurity.CLAMAV_DB_ = dir;
    string[] seen = {};
    foreach (var db in PageSecurity.clamav_databases ())
        seen += "%s %s %s".printf (db.name, db.version.to_string (), db.signatures.to_string ());
    PageSecurity.CLAMAV_DB_ = null;
    check ("Security: a signature file whose count isn't a number is passed over (daily from its .cvd, no bytecode)",
           string.joinv (", ", seen) == "daily 27484 2076000, main 62 6647427", string.joinv (", ", seen));
}

class Called : Object {
    public bool yes;
}

/* A watch on fd whose callback holds token, made here so nothing else holds it. */
uint watch_holding (int fd, Object token, Called called) {
    return PageMice.watch_fd (fd, () => {
        called.yes = token != null;
        return false;
    });
}

/* The mice page's watch on a pointer device: the source keeps its callback until it's
 * done. (GLib's add_watch left it to watch_fd, which freed it on return, and the next
 * read of the device crashed Settings.) */
void mice_watch_keeps () {
    int fds[2];
    if (!check_ok ("mice: a pipe for the watch", Posix.pipe (fds) == 0, Posix.strerror (Posix.errno)))
        return;
    var gone = false;
    var called = new Called ();
    var token = new Object ();
    token.weak_ref (() => gone = true);
    var id = watch_holding (fds[0], token, called);
    token = null;
    var kept = check_ok ("mice: a device's watch keeps its callback while it waits", !gone,
                         "freed when watch_fd returned");
    if (kept) {   // with it freed, this read would crash
        Posix.write (fds[1], "x", 1);
        wait_until (() => called.yes, 5);
        check ("…and calls it when the device sends something, then lets it go", called.yes && gone,
               "called %s, let go %s".printf (called.yes.to_string (), gone.to_string ()));
    } else {
        GLib.Source.remove (id);
    }
    Posix.close (fds[0]);
    Posix.close (fds[1]);
}

/* The User page's picture chooser lists the pictures save_face can read, and no other
 * files. (Its other check, no deprecated GTK call, is the build's: no warning.) */
void picture_chooser () {
    var images = PageUser.picture_filter ();
    string[,] kinds = {{"image/png", "a.png"}, {"image/jpeg", "a.jpg"}, {"image/webp", "a.webp"},
                       {"text/plain", "a.txt"}, {"application/pdf", "a.pdf"}};
    var ok = true;
    string[] what = {};
    for (var i = 0; i < kinds.length[0]; i++) {
        var info = new FileInfo ();
        info.set_content_type (kinds[i, 0]);
        info.set_display_name (kinds[i, 1]);
        var takes = images.match (info);
        ok = ok && takes == (i < 3);
        what += "%s: %s".printf (kinds[i, 0], takes ? "True" : "False");
    }
    check ("User: the picture chooser lists PNG, JPEG and WebP pictures, not text or PDF", ok, string.joinv (", ", what));
}

// ── Undo in each place these pages offer it ──

/* [shortcuts.desktop] terminal and file_manager, as JSON. */
string desk () {
    var d = table_now ("shortcuts.desktop");
    return "%s %s".printf (said (d.get_member ("terminal")), said (d.get_member ("file_manager")));
}

const string DESK_MINE = "[\"Super + T\",\"Super + Q\"] \"Super + Shift + F\"";

void undo_checks (Window.Window win) {
    bool[] undo;
    // ── Shortcuts: a shortcut back to its default; Reset all ──
    win.show_page ("shortcuts");
    filled (win);
    var b = button (page_of (win), null, "Back to Super + Q");
    if (check_ok ("shortcuts: a changed shortcut has its back-to-default button", b != null)) {
        b.clicked ();
        wait_until (() => desk () == "\"Super + Q\" \"Super + Shift + F\"" && first_offers_undo (win), 5);
        check ("shortcuts: back to default, in rice.toml", desk () == "\"Super + Q\" \"Super + Shift + F\"", desk ());
        var shown = lines_shown (page_of (win), out undo);
        check ("shortcuts: its line offers Undo", shown.length > 0 && undo[0], lines_said (page_of (win)));
        check ("shortcuts: Ctrl + Z is handled", ctrl_z (win));
        wait_until (() => desk () == DESK_MINE && !undo_offered (page_of (win)), 5);
        check ("shortcuts: Ctrl + Z put it back", desk () == DESK_MINE, desk ());
        check ("shortcuts: no Undo after undoing", !undo_offered (page_of (win)), lines_said (page_of (win)));
        check ("shortcuts: Ctrl + Z with nothing to undo does nothing", !ctrl_z (win));
    }
    button (page_of (win), "Reset all").clicked ();
    wait_until (() => desk () == DESK_DEFAULT && button (page_of (win), "Undo") != null, 5);
    check ("shortcuts: Reset all puts every shortcut at its default", desk () == DESK_DEFAULT, desk ());
    var u = button (page_of (win), "Undo");
    if (check_ok ("shortcuts: Undo is there", u != null)) {
        u.clicked ();
        wait_until (() => desk () == DESK_MINE, 5);
        check ("shortcuts: Undo put every shortcut back", desk () == DESK_MINE, desk ());
    }
    button (page_of (win), "Reset all").clicked ();
    wait_until (() => desk () == DESK_DEFAULT && undo_offered (page_of (win)), 5);
    button (page_of (win), "Reset all").clicked ();
    wait_until (() => !undo_offered (page_of (win)), 5);
    check ("shortcuts: Reset all with nothing to reset offers no Undo", !undo_offered (page_of (win)),
           lines_said (page_of (win)));

    // ── Theme maker: delete a theme made in Settings ──
    win.show_page ("thememaker");
    filled (win);
    var dd = dropdown_over (page_of (win), 3);
    var names = dd != null ? dropdown_items (dd) : new string[] {};
    if (check_ok ("theme maker: the theme made here is listed", index_of (names, TEST_THEME) >= 0, joined (names))) {
        dd.selected = index_of (names, TEST_THEME);
        wait_until (() => button (page_of (win), "Delete this theme") != null, 5);
        var before = sha (THEME_FILE);
        var d = button (page_of (win), "Delete this theme");
        if (check_ok ("theme maker: Delete is offered for a theme made here", d != null)) {
            d.clicked ();
            wait_until (() => {
                var left = dropdown_over (page_of (win), 3);
                return !FileUtils.test (THEME_FILE, FileTest.EXISTS) && left != null
                       && index_of (dropdown_items (left), TEST_THEME) < 0
                       && dropdown_picked (left) == Core.text (lead_now (), "theme") && undo_offered (page_of (win));
            }, 5);
            check ("theme maker: the file is gone", !FileUtils.test (THEME_FILE, FileTest.EXISTS));
            dd = dropdown_over (page_of (win), 3);
            var listed = dd != null ? dropdown_items (dd) : new string[] {};
            var theme = Core.text (lead_now (), "theme");
            check ("theme maker: it left the list, which starts from your theme",
                   dd != null && index_of (listed, TEST_THEME) < 0 && dropdown_picked (dd) == theme,
                   "%s, picked %s".printf (joined (listed), dd != null ? dropdown_picked (dd) : "None"));
            check ("theme maker: its line offers Undo", undo_offered (page_of (win)), lines_said (page_of (win)));
            check ("theme maker: Ctrl + Z is handled", ctrl_z (win));
            wait_until (() => {
                var back = dropdown_over (page_of (win), 3);
                return before != null && sha (THEME_FILE) == before && back != null && dropdown_picked (back) == TEST_THEME;
            }, 5);
            check ("theme maker: the file is back, the same bytes", before != null && sha (THEME_FILE) == before);
            dd = dropdown_over (page_of (win), 3);
            check ("theme maker: it's picked again", dd != null && dropdown_picked (dd) == TEST_THEME,
                   dd != null ? dropdown_picked (dd) : "None");
        }
    }

    // ── Input devices: remove a keyboard layout ──
    win.show_page ("input");
    filled (win);
    var removes = buttons (page_of (win), null, "Remove");
    if (check_ok ("layouts: the first layout has Remove", removes.length > 0)) {
        var first = row_of (removes[0]);
        var was = neighbours (first);
        removes[0].clicked ();
        wait_until (() => joined (Core.texts (table_now ("input"), "layouts")) == "[tr]" && in_place (win, was), 5);
        var layouts = joined (Core.texts (table_now ("input"), "layouts"));
        check ("layouts: removed from rice.toml", layouts == "[tr]", layouts);
        check_in_place ("layouts: the line takes its place", win, was);
        u = button (page_of (win), "Undo");
        if (u != null)
            u.clicked ();
        wait_until (() => joined (Core.texts (table_now ("input"), "layouts")) == "[us, tr]" && lines_none (page_of (win)),
                    5);
        layouts = joined (Core.texts (table_now ("input"), "layouts"));
        check ("layouts: Undo puts it back first", layouts == "[us, tr]", layouts);
        check ("layouts: the line goes", lines_none (page_of (win)), lines_said (page_of (win)));
    }

    // ── Launcher: delete an entry made in Settings ──
    win.show_page ("launcher");
    filled (win);
    var r = row_titled (page_of (win), TEST_APP);
    if (check_ok ("launcher: the entry is listed", r != null)) {
        var was = neighbours (r);
        var before = sha (APP);
        button (r, null, "Delete this entry").clicked ();
        wait_until (() => !FileUtils.test (APP, FileTest.EXISTS) && in_place (win, was), 5);
        check ("launcher: the file is gone", !FileUtils.test (APP, FileTest.EXISTS));
        check_in_place ("launcher: the line takes its place", win, was);
        check ("launcher: Ctrl + Z is handled", ctrl_z (win));
        wait_until (() => before != null && sha (APP) == before && row_titled (page_of (win), TEST_APP) != null
                    && lines_none (page_of (win)), 5);
        check ("launcher: the file is back, the same bytes", before != null && sha (APP) == before);
        check ("launcher: listed again, the line gone", row_titled (page_of (win), TEST_APP) != null
               && lines_none (page_of (win)), lines_said (page_of (win)));
    }

    // ── Launcher: take an app out of the launcher (your entry's NoDisplay) ──
    r = row_titled (page_of (win), TEST_APP);
    if (r != null) {
        var was = neighbours (r);
        var before = sha (APP);
        button (r, "Remove").clicked ();
        wait_until (() => "NoDisplay=true" in file_text (APP) && in_place (win, was) && undo_offered (page_of (win)), 5);
        check ("launcher: Remove hides the entry", "NoDisplay=true" in file_text (APP), file_text (APP));
        check_in_place ("launcher: Remove's line takes its place", win, was);
        check ("launcher: the line offers Undo", undo_offered (page_of (win)), lines_said (page_of (win)));
        u = button (page_of (win), "Undo");
        if (u != null)
            u.clicked ();
        wait_until (() => sha (APP) == before && row_titled (page_of (win), TEST_APP) != null && lines_none (page_of (win)),
                    5);
        check ("launcher: Undo writes the entry back, the same bytes", sha (APP) == before);
        check ("launcher: back in the launcher, the line gone", row_titled (page_of (win), TEST_APP) != null
               && lines_none (page_of (win)), lines_said (page_of (win)));
    }

    // ── Launcher, your order: type a place, Enter moves the app there ──
    var sort_now = Core.text (table_now ("launcher"), "sort");
    check ("launcher: places only in your order (shipped: most used first)",
           sort_now != "custom" && places (win).length == 0, sort_now);
    var sort = (Gtk.DropDown?) control (page_of (win), "Drawer order", typeof (Gtk.DropDown));
    if (sort != null) {
        sort.selected = 2;   // Your order
        wait_until (() => {
            var fields = places (win);
            var titled = false;
            for (var n = 0; n < fields.length; n++) {
                if (fields[n].get_text () != (n + 1).to_string ())
                    return false;
                titled = titled || title_of (row_of (fields[n])) == TEST_APP;
            }
            return fields.length > 1 && titled;
        }, 5);
        var before = places (win);
        string[] numbers = {}, wanted = {}, titles = {};
        for (var n = 0; n < before.length; n++) {
            numbers += before[n].get_text ();
            wanted += (n + 1).to_string ();
            titles += title_of (row_of (before[n])) ?? "None";
        }
        check ("launcher: your order gives each app its place, 1 up", before.length > 1
               && joined (numbers) == joined (wanted), joined (numbers));
        var n = index_of (titles, TEST_APP);
        if (check_ok ("launcher: the entry has a place", n >= 0, joined (titles))) {
            var to = n > 0 ? 1 : before.length;   // somewhere else
            var was = neighbours (row_of (before[n]));
            var field = before[n];
            field.set_text ("x");
            check ("launcher: a place takes digits only", field.get_text () == "", field.get_text ());
            field.set_text (to.to_string ());
            Signal.emit_by_name (field, "activate");
            wait_until (() => {
                string[] moved = {};
                foreach (var f in places (win))
                    moved += title_of (row_of (f)) ?? "None";
                return index_of (moved, TEST_APP) == to - 1
                       && index_of (Core.texts (table_now ("launcher"), "order"), TEST_APP_ID) == to - 1
                       && in_place (win, was) && undo_offered (page_of (win));
            }, 5);
            string[] now = {};
            foreach (var f in places (win))
                now += title_of (row_of (f)) ?? "None";
            check ("launcher: Enter moves the app to that place", index_of (now, TEST_APP) == to - 1, joined (now));
            var order = Core.texts (table_now ("launcher"), "order");
            check ("launcher: saved as your order", index_of (order, TEST_APP_ID) == to - 1, joined (order));
            check_in_place ("launcher: its old place says where it went", win, was);
            check ("launcher: the line offers Undo", undo_offered (page_of (win)), lines_said (page_of (win)));
            check ("launcher: Ctrl + Z is handled", ctrl_z (win));
            wait_until (() => {
                string[] back = {};
                foreach (var f in places (win))
                    back += title_of (row_of (f)) ?? "None";
                return joined (back) == joined (titles) && lines_none (page_of (win));
            }, 5);
            now = {};
            foreach (var f in places (win))
                now += title_of (row_of (f)) ?? "None";
            check ("launcher: Undo puts the order back, the line gone", joined (now) == joined (titles)
                   && lines_none (page_of (win)), joined (now));
        }
    }

    // ── Displays: forget a remembered display ──
    var mons_before = file_text (MONITORS);
    win.show_page ("displays");
    wait_until (() => row_titled (page_of (win), DISPLAY) != null, 9);   // the live view fetches in the background
    r = row_titled (page_of (win), DISPLAY);
    if (check_ok ("displays: the remembered display is listed", r != null)) {
        var was = neighbours (r);
        button (r, "Forget").clicked ();
        wait_until (() => !(DISPLAY in file_text (MONITORS)) && in_place (win, was), 5);
        check ("displays: forgotten", !(DISPLAY in file_text (MONITORS)), file_text (MONITORS));
        check_in_place ("displays: the line takes its place", win, was);
        win.show_page ("shortcuts");   // the pages cross-fade: Displays is still on screen
        check ("displays: Ctrl + Z right after going to another page does nothing",
               !ctrl_z (win) && !(DISPLAY in file_text (MONITORS)));
        shown (win);
        check ("displays: …nor once that page is shown", !ctrl_z (win) && !(DISPLAY in file_text (MONITORS)));
        win.show_page ("displays");
        shown (win);
        check ("displays: Ctrl + Z back on the page is handled", ctrl_z (win));
        wait_until (() => file_text (MONITORS) == mons_before, 5);
        check ("displays: remembered again, the same line", file_text (MONITORS) == mons_before, file_text (MONITORS));
    }

    // ── Displays: a screen's colour profile, kept or not ──
    colour_profiles (win);
    refresh_rate (win);

    // ── Input devices: forget a mouse that isn't connected ──
    win.show_page ("input");
    filled (win);
    var was_set = said (table_now ("input.mice").get_member (MOUSE));
    r = row_titled (page_of (win), MOUSE);
    if (check_ok ("mice: the mouse that isn't connected is listed, with its settings", r != null && was_set != "None",
                  was_set)) {
        var was = neighbours (r);
        button (r, "Forget").clicked ();
        wait_until (() => !table_now ("input.mice").has_member (MOUSE) && in_place (win, was), 5);
        check ("mice: its settings left rice.toml", !table_now ("input.mice").has_member (MOUSE),
               said (Drawers.node_of (table_now ("input.mice"))));
        check_in_place ("mice: the line takes its place", win, was);
        u = button (page_of (win), "Undo");
        if (u != null)
            u.clicked ();
        wait_until (() => said (table_now ("input.mice").get_member (MOUSE)) == was_set
                    && row_titled (page_of (win), MOUSE) != null && lines_none (page_of (win)), 5);
        var now = said (table_now ("input.mice").get_member (MOUSE));
        check ("mice: Undo brings its settings back", now == was_set, now);
        check ("mice: listed again, the line gone", row_titled (page_of (win), MOUSE) != null && lines_none (page_of (win)),
               lines_said (page_of (win)));
    }

    // ── User: remove your picture (the scratch one: see PageUser.account) ──
    win.show_page ("user");
    filled (win);
    var face_before = sha (FACE);
    var remove = button (page_of (win), "Remove");
    string[] shown_files = {};
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.Picture && ((Gtk.Picture) w).file != null)
            shown_files += ((Gtk.Picture) w).file.get_path ();
    if (check_ok ("user: the page shows the scratch picture (never your own), with Remove",
                  face_before != null && FACE in shown_files && remove != null, joined (shown_files))) {
        remove.clicked ();
        wait_until (() => !FileUtils.test (FACE, FileTest.EXISTS) && undo_offered (page_of (win)), 5);
        check ("user: the picture is gone", !FileUtils.test (FACE, FileTest.EXISTS));
        check ("user: its line offers Undo", undo_offered (page_of (win)), lines_said (page_of (win)));
        check ("user: Ctrl + Z is handled", ctrl_z (win));
        wait_until (() => sha (FACE) == face_before && button (page_of (win), "Remove") != null
                    && lines_none (page_of (win)), 5);
        check ("user: the picture is back, the same bytes", sha (FACE) == face_before);
        check ("user: Remove is offered again, the line gone", button (page_of (win), "Remove") != null
               && lines_none (page_of (win)), lines_said (page_of (win)));
    }
}

/* The launcher's place fields, top to bottom. */
Gtk.Entry[] places (Window.Window win) {
    Gtk.Entry[] out_ = {};
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.Entry && w.has_css_class ("mono") && w.get_mapped ())
            out_ += (Gtk.Entry) w;
    return out_;
}

// ── these pages' controls save ──

/* rice.toml's theme (its first line `theme = …`), as `rice theme` would set it. */
void use_theme (string name) {
    var path = Path.build_filename (TREE, "rice.toml");
    try {
        var re = new Regex ("^theme\\s*=\\s*\"[^\"]*\"", RegexCompileFlags.MULTILINE);
        write (path, re.replace (file_text (path), -1, 0, "theme = \"%s\"".printf (name), RegexMatchFlags.NOTEMPTY));
    } catch (RegexError e) {
    }
}

/* The app drawer's tiles, as it reads them when it opens. */
string[] drawer () {
    string[] out_ = {};
    foreach (var i in new Menus.Apps ().items ())
        out_ += i.title;
    return out_;
}

void saving_checks (Window.Window win) {
    // an xkb option of your own, that isn't in the list
    var caps_was = Core.text (table_now ("input"), "caps", "");
    Core.save ("input", "caps", Core.str_value ("caps:swapescape"));
    win.forget ("input");
    win.show_page ("input");
    filled (win);
    var caps = (Gtk.DropDown?) control (page_of (win), "Caps Lock key", typeof (Gtk.DropDown));
    check ("Input devices: a choice typed by hand is shown as it is", caps != null && dropdown_picked (caps) == "caps:swapescape",
           caps != null ? dropdown_picked (caps) : "no dropdown");
    Core.save ("input", "caps", Core.str_value (caps_was));
    win.forget ("input");
    var gone = PageLauncher.app_icon ("/nowhere/at/all.svg");
    var unknown = PageLauncher.app_icon ("no-such-icon-anywhere");
    check ("launcher: an app whose icon is gone has the plain one", gone.icon_name == "application-x-executable"
           && unknown.icon_name == "application-x-executable", "%s %s".printf (gone.icon_name ?? "None", unknown.icon_name ?? "None"));
    win.show_page ("input");
    filled (win);
    var spin = (Gtk.SpinButton?) control (page_of (win), "Repeat speed", typeof (Gtk.SpinButton));
    if (check_ok ("Input devices: the Repeat speed spin button is there", spin != null)) {
        spin.value = spin.value + 1;
        wait_until (() => {
            var saved = table_now ("input").get_member ("repeat_rate");
            return saved != null && Drawers.num (saved) == (int) spin.value;
        }, 5);
        var rate = table_now ("input").get_member ("repeat_rate");
        check ("a spin button saves", rate != null && Drawers.num (rate) == (int) spin.value, said (rate));
    }

    // ── Theme maker: Save once left the page's own list without the new theme, and
    // saving over the theme in use didn't redraw the desktop in it ──
    win.show_page ("thememaker");
    filled (win);
    var title = (Gtk.Entry?) control (page_of (win), "Name", typeof (Gtk.Entry));
    if (check_ok ("Theme maker: the Name field is there", title != null)) {
        title.set_text ("Saved here");
        idle_for (0.2);
        button (page_of (win), "Save").clicked ();
        idle_for (0.4);
        var dd = dropdown_over (page_of (win), 3);
        var listed = dd != null ? dropdown_items (dd) : new string[] {};
        check ("Theme maker: Save lists the new theme at once, picked",
               index_of (listed, "saved-here") >= 0 && dd != null && dropdown_picked (dd) == "saved-here",
               "%s, %d".printf (dd != null ? dropdown_picked (dd) : "None", listed.length));
        check ("…and leaves the desktop's theme as it is", count_calls ("rice theme") == 0, joined (calls ()));
        var in_use = Core.text (lead_now (), "theme");
        use_theme ("saved-here");
        button (page_of (win), "Save").clicked ();
        wait_until (() => count_calls ("rice theme") > 0, 5);
        idle_for (0.5);   // and the window restyled
        check ("Theme maker: saved over the theme in use, the desktop is redrawn in it",
               count_calls ("rice theme") == 1 && count_calls ("rice theme saved-here") == 1, joined (calls ()));
        use_theme (in_use);
    }

    // ── Launcher: a change on the page (an app removed) once left the drawer as it was ──
    win.show_page ("launcher");
    filled (win);
    var sort = (Gtk.DropDown?) control (page_of (win), "Drawer order", typeof (Gtk.DropDown));
    if (check_ok ("Launcher: the drawer order dropdown is there", sort != null)) {
        sort.selected = 1;   // LAUNCHER_SORTS: used, name, custom
        wait_until (() => {
            var listed = drawer ();
            string[] sorted = listed;
            qsort_with_data<string> (sorted, sizeof (string), (a, b) => strcmp (a.casefold (), b.casefold ()));
            return TEST_APP in listed && joined (listed) == joined (sorted);
        }, 5);
        var now = drawer ();
        string[] by_name = now;
        qsort_with_data<string> (by_name, sizeof (string), (a, b) => strcmp (a.casefold (), b.casefold ()));
        check ("Launcher: A to Z is the drawer's order too, with your own entry in it",
               TEST_APP in now && joined (now) == joined (by_name), joined (now));
        var r = row_titled (page_of (win), TEST_APP);
        var remove = r != null ? button (r, "Remove") : null;
        if (check_ok ("Launcher: the test app's row offers Remove", remove != null)) {
            remove.clicked ();
            wait_until (() => !(TEST_APP in drawer ()), 5);
            check ("Launcher: an app removed leaves the drawer at once", !(TEST_APP in drawer ()), joined (drawer ()));
        }
    }
}

// ── Default apps: a pick saves at once and says so, with Undo; Ctrl + Z and Undo put it back ──

/* mimeapps.list's default for a type in the scratch home, or "-". */
string mime_line (string type) {
    var kf = new KeyFile ();
    try {
        kf.load_from_file (Path.build_filename (Environment.get_user_config_dir (), "mimeapps.list"), KeyFileFlags.NONE);
        return kf.has_group ("Default Applications") && kf.has_key ("Default Applications", type)
            ? kf.get_value ("Default Applications", type) : "-";
    } catch (GLib.Error e) {
        return "-";
    }
}

void default_apps_checks (Window.Window win) {
    var config = Environment.get_user_config_dir ();
    if (!check_ok ("default apps: the config folder is the scratch home's (never yours)",
                   config.has_prefix (WORLD + "/"), config))
        return;
    var list = Path.build_filename (config, "mimeapps.list");
    win.show_page ("defaults");
    filled (win);

    // Folders → Files, then Ctrl + Z
    var dd = (Gtk.DropDown?) control (page_of (win), "Folders", typeof (Gtk.DropDown));
    var items = dd != null ? dropdown_items (dd) : new string[0];
    if (!check_ok ("default apps: Folders offers Files, also from an entry without a MimeType",
                   index_of (items, "Files") >= 0, dd != null ? joined (items) : "no dropdown"))
        return;
    var was = dropdown_picked (dd);
    var folders_before = mime_line ("inode/directory");
    dd.selected = index_of (items, "Files");
    wait_until (() => mime_line ("inode/directory") == "hyppuccin-files.desktop" && undo_offered (page_of (win)), 5);
    check ("default apps: picking Files saves it at once", mime_line ("inode/directory") == "hyppuccin-files.desktop",
           file_text (list));
    check ("default apps: the line says it, Super + E too (Files is a file manager), with Undo",
           "Folders and Super + E open Files." in lines_said (page_of (win)) && undo_offered (page_of (win)), lines_said (page_of (win)));
    Gtk.DropDown? again = null;
    try {
        again = (Gtk.DropDown?) any_control (PageDefaultApps.default_apps_page (win), "Folders", typeof (Gtk.DropDown));
    } catch (GLib.Error e) {
    }
    check ("default apps: the page opened again shows the app chosen, and no None", again != null
           && dropdown_picked (again) == "Files" && index_of (dropdown_items (again), "None") < 0,
           again != null ? dropdown_picked (again) + joined (dropdown_items (again)) : "no dropdown");
    check ("default apps: Ctrl + Z is handled", ctrl_z (win));
    wait_until (() => mime_line ("inode/directory") == folders_before && dropdown_picked (dd) == was, 5);
    check ("default apps: Ctrl + Z puts the folders' line back", mime_line ("inode/directory") == folders_before,
           file_text (list));
    check ("default apps: the dropdown shows the app from before", dropdown_picked (dd) == was, dropdown_picked (dd));
    check ("default apps: no Undo left after it", !undo_offered (page_of (win)), lines_said (page_of (win)));

    // Text → Notes, every type of the kind, then the Undo button
    var text = (Gtk.DropDown?) control (page_of (win), "Text", typeof (Gtk.DropDown));
    items = text != null ? dropdown_items (text) : new string[0];
    if (!check_ok ("default apps: Text offers Notes", index_of (items, "Notes") >= 0, joined (items)))
        return;
    var plain_before = mime_line ("text/plain");
    var markdown_before = mime_line ("text/markdown");
    text.selected = index_of (items, "Notes");
    wait_until (() => mime_line ("text/markdown") == "hyppuccin-notes.desktop" && undo_offered (page_of (win)), 5);
    check ("default apps: Notes opens plain text and Markdown",
           mime_line ("text/plain") == "hyppuccin-notes.desktop" && mime_line ("text/markdown") == "hyppuccin-notes.desktop",
           file_text (list));
    var u = button (page_of (win), "Undo");
    if (u != null)
        u.clicked ();
    wait_until (() => mime_line ("text/plain") == plain_before && mime_line ("text/markdown") == markdown_before, 5);
    check ("default apps: Undo puts both lines back", u != null && mime_line ("text/plain") == plain_before
           && mime_line ("text/markdown") == markdown_before, file_text (list));

    // one app, another, and Undo: what it says ends once
    var before_words = file_text (list);
    text.selected = index_of (items, "Notes");
    wait_until (() => mime_line ("text/markdown") == "hyppuccin-notes.desktop", 5);
    var other = 0;
    while (other < items.length && items[other] != "Checks text")
        other++;
    if (check_ok ("default apps: Text has another app too", other < items.length, joined (items))) {
        text.selected = other;
        wait_until (() => mime_line ("text/markdown") != "hyppuccin-notes.desktop" && undo_offered (page_of (win)), 5);
        ctrl_z (win);
        wait_until (() => "again" in lines_said (page_of (win)), 5);
        check ("default apps: its Undo says which one it is again, in one sentence", "with Notes again." in lines_said (page_of (win))
               || "in Notes again." in lines_said (page_of (win)), lines_said (page_of (win)));
    }
    write (list, before_words);   // as it was
    win.forget ("defaults");
    win.show_page ("defaults");
    filled (win);
}

/* Default apps' folders: Choose… (its dialog answered here), what the row and the line
 * say, what the desktop reads after, Undo, Ctrl + Z, and one that can't be it. */
string answer;       // what the "dialog" gives back
string asked;        // and what it was asked: its title and where it starts

void folders_checks (Window.Window win) {
    if (!Environment.get_user_config_dir ().has_prefix (WORLD + "/"))
        return;   // never your folders (said above)
    if (Environment.find_program_in_path ("xdg-user-dirs-update") == null) {   // nothing to choose
        print ("SUMMARY its pages, but not Default apps' folders: xdg-user-dirs isn't installed\n");
        return;
    }
    PageDefaultApps.ask = (w, title, start, got) => {
        asked = title + " | " + start;
        got (answer);
    };
    win.show_page ("defaults");
    filled (win);
    var home = Environment.get_variable ("HOME");
    var tunes = Path.build_filename (home, "Tunes"), films = Path.build_filename (WORLD, "disk", "Films");
    DirUtils.create_with_parents (tunes, 0755);
    DirUtils.create_with_parents (films, 0755);
    check ("folders: the rows say where they are", "~/Music" in texts (row_titled (page_of (win), "Music folder"))
           && "~/Videos" in texts (row_titled (page_of (win), "Videos folder")), texts (page_of (win)));

    answer = tunes;
    click_pill (win, "Music folder");
    check ("folders: Choose… asks for it, from where it is", asked == "Choose your music folder | " + home + "/Music", asked);
    check ("folders: the one chosen is the desktop's, so Music opens on it", UserDirs.music () == tunes
           && "XDG_MUSIC_DIR=\"$HOME/Tunes\"" in file_text (Path.build_filename (Environment.get_user_config_dir (), "user-dirs.dirs")),
           UserDirs.music ());
    check ("folders: the row and the line say it, with Undo", "~/Tunes" in texts (row_titled (page_of (win), "Music folder")).split ("\n")
           && "Music opens on ~/Tunes." in lines_said (page_of (win)) && undo_offered (page_of (win)), lines_said (page_of (win)));
    check ("folders: Ctrl + Z is handled", ctrl_z (win));
    check ("folders: …and it's the one before again, and says so", UserDirs.music () == home + "/Music"
           && "Music opens on ~/Music again." in lines_said (page_of (win)) && !undo_offered (page_of (win)),
           lines_said (page_of (win)));

    answer = films;
    click_pill (win, "Videos folder");
    check ("folders: a folder on another disk, for Videos", UserDirs.videos () == films
           && "Videos opens on %s.".printf (films) in lines_said (page_of (win)), lines_said (page_of (win)));
    answer = home;
    click_pill (win, "Videos folder");
    check ("folders: home itself can't be it, and the line says why", UserDirs.videos () == films
           && "Your home folder can't be the one. Choose a folder in it." in lines_said (page_of (win))
           && !undo_offered (page_of (win)), lines_said (page_of (win)));
    answer = null;
    click_pill (win, "Videos folder");
    check ("folders: one on a phone or a server is said to be out of reach", UserDirs.videos () == films
           && "That folder isn't on this computer." in lines_said (page_of (win)), lines_said (page_of (win)));
    answer = home + "/Videos";
    click_pill (win, "Videos folder");
    check ("folders: and back to ~/Videos, chosen like any other", UserDirs.videos () == home + "/Videos",
           UserDirs.videos ());

    answer = Path.build_filename (home, "Kept");
    click_pill (win, "Downloads folder");
    check ("folders: the downloads folder, from where it is", asked == "Choose your downloads folder | " + home + "/Downloads", asked);
    check ("folders: …and the line says where downloads go", UserDirs.downloads () == answer
           && "Downloads go to ~/Kept." in lines_said (page_of (win)) && undo_offered (page_of (win)), lines_said (page_of (win)));
    check ("folders: …and Ctrl + Z puts it back", ctrl_z (win) && UserDirs.downloads () == home + "/Downloads"
           && "Downloads go to ~/Downloads again." in lines_said (page_of (win)), lines_said (page_of (win)));
}

// ── new keys through the window's key hook ──

string keys_of (string app, string name) {
    var n = table_now ("shortcuts." + app).get_member (name);
    return n == null ? "None" : Drawers.str (n);
}

/* The last submap Settings asked Hyprland for (its stand-in noted it). */
string last_submap () {
    var all = calls ();
    for (var i = all.length - 1; i >= 0; i--)
        if (all[i].has_prefix ("hyprctl dispatch hl.dsp.submap('"))
            return all[i].substring ("hyprctl dispatch hl.dsp.submap('".length).replace ("')", "");
    return "None";
}

/* The (first) key pill of the row titled `title`. */
Gtk.Button? row_pill (Window.Window win, string title) {
    var r = row_titled (page_of (win), title);
    if (r == null)
        return null;
    foreach (var w in walk (r))
        if (w is Gtk.Button && w.has_css_class ("pill"))
            return (Gtk.Button) w;
    return null;
}

string pill_label (Window.Window win, string title) {
    var p = row_pill (win, title);
    return p != null ? p.get_label () ?? "None" : "None";
}

void click_pill (Window.Window win, string title) {
    var p = row_pill (win, title);
    if (p != null)
        p.clicked ();
    else
        check ("the row “%s” has a key pill".printf (title), false);
}

string said_here (Window.Window win) {
    string[] out_ = {};
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.Label && w.has_css_class ("found") && w.get_mapped ())
            out_ += ((Gtk.Label) w).get_label ();
    return string.joinv (" ", out_);
}

bool press (Window.Window win, uint keyval, Gdk.ModifierType state = 0) {
    return win.key_hook != null && win.key_hook (keyval, 0, state);
}

/* How many key captures Settings started (each asks Hyprland for its capture submap). */
int captures () {
    return count_calls ("hyprctl dispatch hl.dsp.submap('rice-capture')");
}

/* A click on the row's pill, until its capture started (at most `seconds`). */
void capture (Window.Window win, string title, double seconds = 0.1) {
    var n = captures ();
    click_pill (win, title);
    wait_until (() => captures () > n, seconds);
}

/* rice.toml changed by hand while a Shortcuts page is there, two keys for one, and kitty's keys in a row. */
void shortcuts_by_hand (Window.Window win) {
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    win.show_page ("kitty");
    filled (win);
    win.show_page ("about");
    filled (win);
    var by_hand = new Json.Object ();
    by_hand.set_string_member ("new_tab", "Ctrl + F9");
    Core.save_keys ("shortcuts.kitty", by_hand);
    win.show_page ("kitty");
    var seen = wait_until (() => pill_label (win, "New tab") == "Ctrl + F9", 3);
    check ("shortcuts: a key changed in rice.toml by hand is there when the page is shown again", seen, pill_label (win, "New tab"));
    capture (win, "New tab");
    press (win, Gdk.Key.P, Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK);
    press (win, Gdk.Key.Return);
    wait_until (() => win.key_hook == null || said_here (win) != "", 3);
    idle_for (0.1);
    check ("kitty: a key that begins another's keys in a row isn't taken, and the line says why", keys_of ("kitty", "new_tab") == "Ctrl + F9"
           && "so kitty would see only one" in said_here (win), keys_of ("kitty", "new_tab") + " " + said_here (win));
    // New tab's own keys now begin another's keys in a row: going back to them takes that one off
    var in_a_row = new Json.Object ();
    in_a_row.set_string_member ("new_split", "Ctrl + Shift + T > N");
    Core.save_keys ("shortcuts.kitty", in_a_row);
    win.forget ("kitty");
    win.show_page ("kitty");
    filled (win);
    var home_again = button (row_titled (page_of (win), "New tab"), null, "Back to Ctrl + Shift + T");
    if (check_ok ("kitty: New tab can go back to its own keys", home_again != null)) {
        home_again.clicked ();
        wait_until (() => said_here (win) != "", 3);
        check ("kitty: …and they're taken from the one they'd hide", "taken from “New split”" in said_here (win)
               && !(">" in keys_of ("kitty", "new_split")), keys_of ("kitty", "new_split") + " " + said_here (win));
    }
    custom_shortcuts ();
    win.forget ("shortcuts");
    win.show_page ("shortcuts");
    filled (win);
    capture (win, "Terminal");   // Super + T and Super + Q: the first one off
    press (win, Gdk.Key.BackSpace);
    wait_until (() => "Terminal: " in said_here (win), 3);
    check ("shortcuts: one of two keys taken off, the line says the other", "Terminal: Super + Q" in said_here (win), said_here (win));
    write (lead, good);
    foreach (var id in new string[] {"kitty", "shortcuts", "about"})
        win.forget (id);
}

void shortcut_checks (Window.Window win) {
    // ── tmux: one key after the prefix ──
    win.show_page ("tmux");
    filled (win);
    capture (win, "New window");
    check ("tmux: a click starts the capture (Hyprland's capture submap)", last_submap () == "rice-capture", last_submap ());
    check ("tmux: …and the pill says so", pill_label (win, "New window") == "Press keys…", pill_label (win, "New window"));
    check ("tmux: the key is taken", press (win, Gdk.Key.t));
    wait_until (() => keys_of ("tmux", "new_window") == "t" && last_submap () == "reset"
                && "New window: t" in said_here (win), 5);
    check ("tmux: saved under its name", keys_of ("tmux", "new_window") == "t", keys_of ("tmux", "new_window"));
    check ("tmux: the desktop gets its own keys back", last_submap () == "reset", last_submap ());
    check ("tmux: the line says what changed", "New window: t" in said_here (win), said_here (win));
    check ("tmux: no capture, no key taken", !press (win, Gdk.Key.q));

    capture (win, "New window");
    press (win, Gdk.Key.n);
    wait_until (() => keys_of ("tmux", "new_window") == "n" && keys_of ("tmux", "next_window") == ""
                && "taken from “Next window”" in said_here (win) && undo_offered (page_of (win)), 5);
    check ("tmux: a key another shortcut has is taken at once; that one is off now",
           keys_of ("tmux", "new_window") == "n" && keys_of ("tmux", "next_window") == "",
           "%s %s".printf (keys_of ("tmux", "new_window"), keys_of ("tmux", "next_window")));
    check ("tmux: …the line says where it came from", "taken from “Next window”" in said_here (win), said_here (win));
    check ("tmux: …and offers Undo", undo_offered (page_of (win)), said_here (win));
    var u = button (page_of (win), "Undo");
    if (u != null)
        u.clicked ();
    wait_until (() => keys_of ("tmux", "new_window") == "t" && keys_of ("tmux", "next_window") == "n"
                && !undo_offered (page_of (win)), 5);
    check ("tmux: Undo gives both their keys back",
           keys_of ("tmux", "new_window") == "t" && keys_of ("tmux", "next_window") == "n",
           "%s %s".printf (keys_of ("tmux", "new_window"), keys_of ("tmux", "next_window")));
    check ("tmux: …and the Undo is gone", !undo_offered (page_of (win)), said_here (win));
    capture (win, "Detach");
    press (win, Gdk.Key.Escape);
    wait_until (() => keys_of ("tmux", "detach") == "d" && last_submap () == "reset", 5);
    check ("tmux: Esc cancels", keys_of ("tmux", "detach") == "d" && last_submap () == "reset", keys_of ("tmux", "detach"));
    capture (win, "Detach");
    press (win, Gdk.Key.BackSpace);
    wait_until (() => keys_of ("tmux", "detach") == "", 5);
    check ("tmux: Backspace turns it off", keys_of ("tmux", "detach") == "", keys_of ("tmux", "detach"));
    capture (win, "Find a window");
    press (win, Gdk.Key.percent, Gdk.ModifierType.SHIFT_MASK);
    wait_until (() => keys_of ("tmux", "find_window") == "%" && keys_of ("tmux", "split_side") == ""
                && "taken from “Split side by side”" in said_here (win), 5);
    check ("tmux: a key is what it types (Shift + 5 is %)", keys_of ("tmux", "find_window") == "%"
           && keys_of ("tmux", "split_side") == "" && "taken from “Split side by side”" in said_here (win),
           "%s %s %s".printf (keys_of ("tmux", "find_window"), keys_of ("tmux", "split_side"), said_here (win)));
    capture (win, "Detach");
    press (win, Gdk.Key.F5);
    wait_until (() => keys_of ("tmux", "detach") == "F5", 5);
    string tmux_f5;
    try {
        tmux_f5 = Shortcuts.tmux (keys_of ("tmux", "detach"));
    } catch (Shortcuts.ValueError e) {
        tmux_f5 = e.message;
    }
    check ("tmux: a key that types nothing is saved by its name (F5), as tmux takes it",
           keys_of ("tmux", "detach") == "F5" && tmux_f5 == "F5", @"$(keys_of ("tmux", "detach")) → $tmux_f5");

    // ── kitty: keys in a row ──
    win.show_page ("kitty");
    filled (win);
    var ctrl_shift = Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK;
    capture (win, "Pick a path");
    press (win, Gdk.Key.P, ctrl_shift);
    press (win, Gdk.Key.q);
    press (win, Gdk.Key.g);
    wait_until (() => pill_label (win, "Pick a path") == "Ctrl + Shift + P, Q, G …", 5);
    check ("kitty: the keys so far show on the pill", pill_label (win, "Pick a path") == "Ctrl + Shift + P, Q, G …",
           pill_label (win, "Pick a path"));
    press (win, Gdk.Key.Return);
    wait_until (() => keys_of ("kitty", "pick_path") == "Ctrl + Shift + P Q G", 5);
    check ("kitty: Enter saves them", keys_of ("kitty", "pick_path") == "Ctrl + Shift + P Q G", keys_of ("kitty", "pick_path"));
    capture (win, "Pick a line");
    press (win, Gdk.Key.P, ctrl_shift);
    foreach (var kv in new uint[] {Gdk.Key.x, Gdk.Key.BackSpace, Gdk.Key.z})
        press (win, kv);
    wait_until (() => keys_of ("kitty", "pick_line") == "Ctrl + Shift + P Z", 5);   // saved a moment after the last key
    check ("kitty: Backspace takes back the last key; a pause saves", keys_of ("kitty", "pick_line") == "Ctrl + Shift + P Z",
           keys_of ("kitty", "pick_line"));
    capture (win, "New tab");
    press (win, Gdk.Key.t, Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK);
    wait_until (() => keys_of ("kitty", "new_tab") == "Ctrl + Alt + T", 5);
    check ("kitty: modifiers and a key, saved after a moment", keys_of ("kitty", "new_tab") == "Ctrl + Alt + T",
           keys_of ("kitty", "new_tab"));

    // ── Neovim: no key until you give one; a letter is what it types ──
    win.show_page ("nvim");
    filled (win);
    check ("Neovim: hyppuccin's commands are listed with no key", pill_label (win, "Cheatsheet") == "Off"
           && keys_of ("nvim", "cheatsheet") == "", pill_label (win, "Cheatsheet"));
    capture (win, "Cheatsheet");
    wait_until (() => "Neovim uses" in said_here (win), 5);
    check ("Neovim: the capture says a key Neovim uses does this instead", "Neovim uses" in said_here (win), said_here (win));
    press (win, Gdk.Key.backslash);
    press (win, Gdk.Key.n);
    wait_until (() => keys_of ("nvim", "cheatsheet") == "\\ n" && pill_label (win, "Cheatsheet") == "\\ n", 5);
    check ("Neovim: \\ then n, saved after a moment", keys_of ("nvim", "cheatsheet") == "\\ n", keys_of ("nvim", "cheatsheet"));
    check ("…shown the way it's typed", pill_label (win, "Cheatsheet") == "\\ n", pill_label (win, "Cheatsheet"));
    capture (win, "Find file");
    press (win, Gdk.Key.backslash);
    press (win, Gdk.Key.N, Gdk.ModifierType.SHIFT_MASK);
    wait_until (() => keys_of ("nvim", "find_file") == "\\ N", 5);
    check ("Neovim: Shift + n is N, another key than n", keys_of ("nvim", "find_file") == "\\ N"
           && keys_of ("nvim", "cheatsheet") == "\\ n", "%s %s".printf (keys_of ("nvim", "find_file"), keys_of ("nvim", "cheatsheet")));
    capture (win, "Neovim theme");
    press (win, Gdk.Key.Left);
    wait_until (() => keys_of ("nvim", "themes") == "Left", 5);
    string nvim_left;
    try {
        nvim_left = Shortcuts.nvim (keys_of ("nvim", "themes"));
    } catch (Shortcuts.ValueError e) {
        nvim_left = e.message;
    }
    check ("Neovim: a key that types nothing is saved by its name (←), as Neovim takes it",
           keys_of ("nvim", "themes") == "Left" && nvim_left == "<Left>", @"$(keys_of ("nvim", "themes")) → $nvim_left");

    // ── the desktop: modifiers and a key, a drag ──
    win.show_page ("shortcuts");
    filled (win);
    capture (win, "Close window");
    press (win, Gdk.Key.x, Gdk.ModifierType.SUPER_MASK);
    wait_until (() => keys_of ("desktop", "close_window") == "Super + X"
                && button (page_of (win), null, "Back to Super + C") != null, 5);
    check ("desktop: Super + X", keys_of ("desktop", "close_window") == "Super + X", keys_of ("desktop", "close_window"));
    check ("desktop: back-to-default is offered", button (page_of (win), null, "Back to Super + C") != null);
    uint[] alone = {Gdk.Key.k, Gdk.Key.@5, Gdk.Key.space, Gdk.Key.Left, Gdk.Key.Return, Gdk.Key.Insert};
    foreach (var kv in alone) {
        capture (win, "Close window");
        press (win, kv);
        wait_until (() => "Super, Ctrl or Alt" in said_here (win), 5);
        check ("desktop: %s alone isn't taken: it has a job in every app".printf (Gdk.keyval_name (kv)),
               keys_of ("desktop", "close_window") == "Super + X" && "Super, Ctrl or Alt" in said_here (win)
               && last_submap () == "reset", keys_of ("desktop", "close_window") + " " + said_here (win));
    }
    capture (win, "Close window");
    press (win, Gdk.Key.K, Gdk.ModifierType.SHIFT_MASK);
    check ("desktop: …nor with only Shift", keys_of ("desktop", "close_window") == "Super + X",
           keys_of ("desktop", "close_window"));
    capture (win, "Close window");
    press (win, Gdk.Key.F9);
    wait_until (() => keys_of ("desktop", "close_window") == "F9", 5);
    check ("desktop: an F key alone is fine", keys_of ("desktop", "close_window") == "F9", keys_of ("desktop", "close_window"));
    string[] stuck = {};
    foreach (var s in Shortcuts.CATALOGUE ("desktop"))
        foreach (var k in s.keys)
            try {
                if (PageShortcuts.typed_alone (Shortcuts.steps_of ("desktop", k)[0]))
                    stuck += k;
            } catch (Shortcuts.ValueError e) {
                stuck += e.message;
            }
    check ("desktop: every shortcut's own keys pass that rule", stuck.length == 0, string.joinv (", ", stuck));
    capture (win, "Drag to move");
    wait_until (() => "click" in said_here (win), 5);
    check ("desktop: a drag shortcut asks for a click", "click" in said_here (win), said_here (win));
    check ("desktop: …and keys don't change it", press (win, Gdk.Key.y, Gdk.ModifierType.SUPER_MASK)
           && keys_of ("desktop", "drag_move") == "Super + LeftButton", keys_of ("desktop", "drag_move"));
    press (win, Gdk.Key.Escape);
    wait_until (() => last_submap () == "reset", 5);
    check ("every capture ended with the desktop's keys back", last_submap () == "reset", last_submap ());
}

// ── Ctrl + Z in the search field, then the page's Undo ──

void keys_checks (Window.Window win) {
    custom_shortcuts ();   // again (the checks above reset them)
    win.forget ("shortcuts");
    win.show_page ("shortcuts");
    filled (win);
    var reset = button (page_of (win), "Reset all");
    Gtk.SearchEntry? search = null;
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.SearchEntry && search == null)
            search = (Gtk.SearchEntry) w;
    var before = desk ();
    if (!check_ok ("there are changed shortcuts to reset (else the rest proves nothing)",
                   reset != null && search != null && before != DESK_DEFAULT, before))
        return;
    reset.clicked ();
    wait_until (() => desk () == DESK_DEFAULT && undo_offered (page_of (win)), 5);
    search.grab_focus ();
    wait_until (() => win.get_focus () is Gtk.Text && win.get_focus ().is_ancestor (search), 5);
    var field = win.get_focus ();
    if (!check_ok ("the search field has the focus (else nothing more is typed)", field is Gtk.Text
                   && field.is_ancestor (search), field != null ? field.get_type ().name () : "None"))
        return;
    // typed, as a key press types: at the cursor, one action to undo
    // a search runs a moment after the typing (search-changed): each wait is for it
    var searched = 0;
    var id = search.search_changed.connect (() => searched++);
    ((Gtk.Text) field).set_position (-1);
    Signal.emit_by_name (field, "insert-at-cursor", "ab");
    wait_until (() => searched == 1 && search.text == "ab", 5);
    check ("typing reaches the search field", search.text == "ab", search.text);
    press_ctrl_z (win);
    wait_until (() => searched == 2 && search.text == "", 5);
    search.disconnect (id);
    check ("Ctrl + Z in the field undoes the typing", search.text == "", search.text);
    check ("…and leaves the reset alone", desk () == DESK_DEFAULT, desk ());
    press_ctrl_z (win);
    wait_until (() => desk () == before && !undo_offered (page_of (win)), 5);
    check ("the next Ctrl + Z, with nothing left to undo in the field, is the page's Undo", desk () == before, desk ());
    check ("…and the Undo offer is gone", !undo_offered (page_of (win)), lines_said (page_of (win)));
    reset.clicked ();
    wait_until (() => desk () == DESK_DEFAULT && undo_offered (page_of (win)), 5);
    reset.grab_focus ();
    press_ctrl_z (win);
    wait_until (() => desk () == before, 5);
    check ("off the field, Ctrl + Z is the page's Undo at once", desk () == before, desk ());
    var handled = win.on_key (Gdk.Key.z, 0, Gdk.ModifierType.CONTROL_MASK);
    idle_for (0.4);
    check ("Ctrl + Z with nothing to undo changes nothing", !handled && desk () == before && search.text == "");
}

// ── Displays: two screens, Keep or revert ──

/* What Hyprland was last told about a screen ("" when nothing was). */
string last_eval () {
    var all = calls ();
    for (var i = all.length - 1; i >= 0; i--)
        if (all[i].has_prefix ("hyprctl eval"))
            return all[i];
    return "";
}

Json.Node? screen_now (int n) {
    try {
        return Drawers.items (PageDisplays.displays_get (), "mons")[n];
    } catch (GLib.Error e) {
        return null;
    }
}

/* A change that can leave a screen black: only Keep keeps it, and it always goes back to
 * what was there before. DP-7's scale is what WORLD/scale says; DP-8 is on a mode it
 * doesn't offer; Hyprland refuses a change while WORLD/refuses is there. */
void keep_or_revert (Window.Window win) {
    var bin = Path.build_filename (WORLD, "bin");
    var hyprctl_before = file_text (bin + "/hyprctl");
    var mons_before = file_text (MONITORS);
    var state = Path.get_dirname (MONITORS);
    write (WORLD + "/scale", "1");
    stand_in (bin, "hyprctl", """case "$*" in
'monitors all -j') echo '[{"name": "DP-7", "description": "Test Co. T7 1", "make": "Test Co.", "model": "T7", "width": 1920,
"height": 1080, "refreshRate": 60.0, "scale": '"$(cat '%s/scale')"', "vrr": false, "disabled": false, "colorManagementPreset": "srgb",
"availableModes": ["1920x1080@60.00Hz"]}, {"name": "DP-8", "description": "Test Co. T8 1", "make": "Test Co.", "model": "T8",
"width": 1600, "height": 900, "refreshRate": 60.0, "scale": 1, "vrr": false, "disabled": false, "colorManagementPreset": "srgb",
"availableModes": ["1920x1080@60.00Hz"]}]' ;;
eval*) [ -e '%s/refuses' ] && echo no || echo ok ;;
esac""".printf (WORLD, WORLD));
    win.show_page ("displays");
    Core.live_refresh (true);
    wait_until (() => row_titled (page_of (win), "Test Co. T8") != null, 9);
    shown (win);

    string[] picked = {};
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.Label && ((Gtk.Label) w).get_label () == "Resolution")
            foreach (var x in walk (row_of (w)))
                if (x is Gtk.DropDown)
                    picked += dropdown_picked ((Gtk.DropDown) x);
    check ("displays: a mode the screen doesn't offer still shows as the one it's on",
           joined (picked) == "[1920×1080, 1600×900]", joined (picked));
    // the bar: under its screen's group, and in view
    PageDisplays.change_monitor (screen_now (0), null, 1.25);
    write (WORLD + "/scale", "1.25");
    wait_until (() => button (page_of (win), "Keep") != null, 3);
    painted (win);
    Gtk.Widget? bar = button (page_of (win), "Keep");
    while (bar != null && !bar.has_css_class ("confirm"))
        bar = bar.get_parent ();
    if (check_ok ("displays: a change asks to be kept", bar != null)) {
        var above = bar.get_prev_sibling ();
        check ("displays: …right under the changed screen's group", above != null && "T7 · DP-7" in texts (above),
               above != null ? texts (above) : "None");
        var port = bar.get_ancestor (typeof (Gtk.Viewport));
        Graphene.Rect r = {};
        var seen = wait_until (() => {   // the page glides there, and may be drawn again meanwhile
            bar = button (page_of (win), "Keep");
            while (bar != null && !bar.has_css_class ("confirm"))
                bar = bar.get_parent ();
            port = bar != null ? bar.get_ancestor (typeof (Gtk.Viewport)) : null;
            return port != null && bar.compute_bounds (port, out r) && r.origin.y >= 0
                               && r.origin.y + r.size.height <= port.get_height ();
        }, 5);
        check ("displays: …where it can be seen", seen,
               "%g + %g of %d".printf (r.origin.y, r.size.height, port != null ? port.get_height () : 0));
    }

    // a reading from before Revert (a file dialog was open meanwhile) has the mode that was tried
    var tried = screen_now (0);
    PageDisplays.revert ();
    write (WORLD + "/scale", "1");
    PageDisplays.change_monitor (tried, null, null, true);
    check ("displays: a change right after Revert starts from what the screen went back to",
           "scale = \"1\", vrr = 1" in last_eval (), last_eval ());
    PageDisplays.revert ();
    check ("displays: …and goes back to that too", "scale = \"1\", vrr = 0" in last_eval (), last_eval ());

    // nobody presses Keep: it goes back by itself, and only once its time is up
    idle_for (0.6);
    PageDisplays.change_monitor (screen_now (0), null, 1.25);
    var c = PageDisplays.confirm ();
    var left = c.until - get_monotonic_time () / 1e6;
    idle_for (0.4);   // the countdown looks four times a second
    check ("displays: a change waits its 15 seconds for Keep", PageDisplays.REVERT_S == 15 && c.name == "DP-7" && left > PageDisplays.REVERT_S - 2
           && left <= PageDisplays.REVERT_S && "scale = \"1.25\"" in last_eval (), @"$left s, $(last_eval ())");
    c.until = get_monotonic_time () / 1e6;   // its time is up
    wait_until (() => c.name == null, 3);
    check ("displays: …then goes back by itself, and nothing is saved", c.name == null && "scale = \"1\"" in last_eval ()
           && file_text (MONITORS) == mons_before, last_eval ());

    // the page's own two settings: Hyprland reads its settings again for them, and Keep would then keep nothing
    var toml_was = file_text (Path.build_filename (TREE, "rice.toml"));
    foreach (var key in new string[] {"Laptop screen", "Main display"}) {
        var its_own = (Gtk.Widget?) any_control (PageDisplays.displays_overview (data ("{\"mons\": [{\"kind\": \"%s\", \"name\": \"eDP-1\", \"key\": \"eDP-1\", \"desc\": \"P\", \"disabled\": true}], \"saved\": {\"desc:Away\": {\"mode\": \"1920x1080@60.00\", \"scale\": \"1\", \"vrr\": false, \"profile\": \"\"}}, \"displays\": {\"laptop_screen\": false}}".printf (PageDisplays.LAPTOP))),
                                                 key, key == "Main display" ? typeof (Gtk.DropDown) : typeof (Gtk.Switch));
        PageDisplays.change_monitor (screen_now (0), null, 1.25);
        var waiting = c.name == "DP-7";
        if (its_own is Gtk.DropDown)
            ((Gtk.DropDown) its_own).selected = 1;
        else if (its_own is Gtk.Switch)
            ((Gtk.Switch) its_own).active = true;
        check ("displays: a change that waits for Keep goes back before %s is saved".printf (key), waiting && its_own != null && c.name == null
               && "scale = \"1\"" in last_eval (), last_eval ());
        var saved_as = key == "Main display" ? "\\nmain *= *\"desc:Away\"" : "\\nlaptop_screen *= *true";
        check ("displays: …and it's saved", wait_until (() => Regex.match_simple (saved_as, file_text (Path.build_filename (TREE, "rice.toml"))), 3), saved_as);
        PageDisplays.revert ();
        idle_for (0.6);
    }
    write (Path.build_filename (TREE, "rice.toml"), toml_was);

    // a remembered display is forgotten meanwhile, and brought back: Hyprland reads its settings again for both
    Core.live_refresh (true);
    wait_until (() => row_titled (page_of (win), DISPLAY) != null, 5);
    var remembered = row_titled (page_of (win), DISPLAY);
    if (check_ok ("displays: the remembered display is there beside a change that waits", remembered != null)) {
        PageDisplays.change_monitor (screen_now (0), null, 1.25);
        var waited = c.name == "DP-7";
        button (remembered, "Forget").clicked ();
        check ("displays: Forget puts back a change that waits for Keep first", waited && c.name == null && "scale = \"1\"" in last_eval ()
               && !(DISPLAY in file_text (MONITORS)), last_eval ());
        shown (win);
        idle_for (0.6);
        PageDisplays.change_monitor (screen_now (0), null, 1.25);
        waited = c.name == "DP-7";
        ctrl_z (win);
        wait_until (() => DISPLAY in file_text (MONITORS), 3);
        check ("displays: …and so does its Undo", waited && c.name == null && "scale = \"1\"" in last_eval ()
               && file_text (MONITORS) == mons_before, last_eval () + file_text (MONITORS));
        PageDisplays.revert ();
        write (MONITORS, mons_before);
    }

    // Settings closes in the middle of it all
    idle_for (0.6);
    PageDisplays.change_monitor (screen_now (0), null, 1.25);
    var asked_for = last_eval ();
    var applies = count_calls ("rice apply");
    var resets = count_calls ("hyprctl dispatch hl.dsp.submap('reset')");
    Core.applier.soon ();
    var with_screens = file_text (bin + "/hyprctl");
    write (bin + "/hyprctl", with_screens.replace ("case \"$*\" in\n", "case \"$*\" in\nsubmap) echo rice-capture ;;\n"), 0755);
    Window.cleanup ();
    var waits = Core.applier.src != 0;   // else its rice apply has started
    write (bin + "/hyprctl", with_screens, 0755);
    wait_until (() => count_calls ("rice apply") > applies, 3);
    check ("closing Settings puts back a screen nobody kept", "scale = \"1.25\"" in asked_for && c.name == null
           && "scale = \"1\"" in last_eval (), last_eval ());
    check ("…gives the desktop its keys back, if a shortcut was being recorded",
           count_calls ("hyprctl dispatch hl.dsp.submap('reset')") == resets + 1);
    check ("…and applies the change that waits", !waits && count_calls ("rice apply") == applies + 1);

    // another screen changed while one waits
    idle_for (0.6);
    PageDisplays.change_monitor (screen_now (0), null, 1.25);
    PageDisplays.change_monitor (screen_now (1), null, 1.5);
    check ("displays: changing another screen doesn't keep a change nobody kept", file_text (MONITORS) == mons_before,
           file_text (MONITORS));
    PageDisplays.revert ();

    // Keep that can't be written, then Keep after something had Hyprland read its config again
    idle_for (0.6);
    PageDisplays.change_monitor (screen_now (0), null, 1.25);
    FileUtils.chmod (state, 0500);
    PageDisplays.keep ();
    FileUtils.chmod (state, 0700);
    check ("displays: Keep that couldn't be saved says so, and still waits",
           PageDisplays.confirm ().name == "DP-7" && PageDisplays.confirm ().error.has_prefix ("Not saved: "),
           "%s %s".printf (PageDisplays.confirm ().name ?? "None", PageDisplays.confirm ().error));
    if (PageDisplays.confirm ().name == null)
        PageDisplays.change_monitor (screen_now (0), null, 1.25);
    var reloads = count_calls ("hyprctl reload");
    PageDisplays.keep ();   // WORLD/scale is 1: the change was undone meanwhile
    check ("displays: Keep brings back a change that a reload undid", "desc:Test Co. T7 1\t1920x1080@60.00\t1.25\t0\n"
           in file_text (MONITORS) && count_calls ("hyprctl reload") == reloads + 1, file_text (MONITORS));
    write (MONITORS, mons_before);

    idle_for (0.6);
    write (WORLD + "/scale", "1.25");
    PageDisplays.change_monitor (screen_now (0), null, 1.5);
    write (WORLD + "/scale", "1.5");
    reloads = count_calls ("hyprctl reload");
    PageDisplays.keep ();
    check ("displays: Hyprland reads its settings again after every Keep, so a screen plugged in later doesn't bring the old ones back",
           count_calls ("hyprctl reload") == reloads + 1);
    write (WORLD + "/scale", "1");
    write (MONITORS, mons_before);

    idle_for (0.6);
    PageDisplays.change_monitor (screen_now (0), null, 1.25);
    write (WORLD + "/refuses", "");
    reloads = count_calls ("hyprctl reload");
    PageDisplays.revert ();
    FileUtils.remove (WORLD + "/refuses");
    check ("displays: Revert that Hyprland refuses goes back to the saved settings",
           count_calls ("hyprctl reload") == reloads + 1);

    PageDisplays.add_profile (screen_now (0), null);
    check ("displays: a profile that isn't on this computer is refused in words",
           "isn't on this computer" in PageDisplays.confirm ().error, PageDisplays.confirm ().error);
    PageDisplays.confirm ().error = "";

    // Forget that can't be written; Detect with and without an answer
    Core.live_refresh (true);
    wait_until (() => row_titled (page_of (win), DISPLAY) != null, 3);
    filled (win);
    FileUtils.chmod (state, 0500);
    button (row_titled (page_of (win), DISPLAY), "Forget").clicked ();
    FileUtils.chmod (state, 0700);
    wait_until (() => "orgot" in lines_said (page_of (win)), 3);   // the view is drawn again with the line
    check ("displays: Forget that couldn't be saved says so, and offers no Undo",
           "Not forgotten: " in lines_said (page_of (win)) && !undo_offered (page_of (win)), lines_said (page_of (win)));
    filled (win);
    reloads = count_calls ("hyprctl reload");
    button (row_titled (page_of (win), DISPLAY), "Forget").clicked ();
    wait_until (() => undo_offered (page_of (win)), 3);
    check ("displays: Hyprland reads its settings again after Forget, or they'd be back with the screen",
           count_calls ("hyprctl reload") == reloads + 1);
    FileUtils.chmod (state, 0500);
    ctrl_z (win);
    FileUtils.chmod (state, 0700);
    idle_for (0.1);
    check ("displays: an Undo of Forget that couldn't be written says so", "can't be written" in lines_said (page_of (win)),
           lines_said (page_of (win)));
    ctrl_z (win);
    wait_until (() => row_titled (page_of (win), DISPLAY) != null, 3);
    check ("displays: …and works once it can be", row_titled (page_of (win), DISPLAY) != null, lines_said (page_of (win)));
    filled (win);
    button (page_of (win), "Detect").clicked ();
    check ("displays: Detect says that it's looking", "Looking for displays…" in lines_said (page_of (win)), lines_said (page_of (win)));
    wait_until (() => "Found 2" in lines_said (page_of (win)), 4);
    check ("displays: what Detect found starts with a check", "[\xf3\xb0\x84\xac  Found 2: " in lines_said (page_of (win))
           || ", \xf3\xb0\x84\xac  Found 2: " in lines_said (page_of (win)), lines_said (page_of (win)));
    stand_in (bin, "hyprctl");
    filled (win);
    button (page_of (win), "Detect").clicked ();
    wait_until (() => "Hyprland didn't say" in lines_said (page_of (win)) || "Found 0" in lines_said (page_of (win)), 4);
    check ("displays: Detect without an answer says so", "Hyprland didn't say" in lines_said (page_of (win)),
           lines_said (page_of (win)));

    write (bin + "/hyprctl", hyprctl_before, 0755);
    write (MONITORS, mons_before);
    win.forget ("displays");
}

// ── Shortcuts: what a capture may do, and Undo ──

void capture_checks (Window.Window win) {
    var lead = Path.build_filename (TREE, "rice.toml");
    win.forget ("tmux");
    win.show_page ("tmux");
    shown (win);
    if (button (page_of (win), "Reset all") != null)
        button (page_of (win), "Reset all").clicked ();

    capture (win, "New window");
    press (win, Gdk.Key.t);
    check ("shortcuts: a new key offers Undo", keys_of ("tmux", "new_window") == "t" && undo_offered (page_of (win)),
           lines_said (page_of (win)));
    ctrl_z (win);
    capture (win, "New window");
    press (win, Gdk.Key.t);
    var whole = file_text (lead);
    write (lead, "broken = = 1\n");
    ctrl_z (win);
    var stays = undo_offered (page_of (win));
    write (lead, whole);
    check ("shortcuts: an Undo that couldn't be saved stays, to try again", stays, lines_said (page_of (win)));
    ctrl_z (win);
    check ("shortcuts: …which gives the old key back", keys_of ("tmux", "new_window") == "c", keys_of ("tmux", "new_window"));
    capture (win, "New window");
    press (win, Gdk.Key.BackSpace);
    ctrl_z (win);
    check ("shortcuts: a key turned off comes back with Undo", keys_of ("tmux", "new_window") == "c",
           keys_of ("tmux", "new_window"));

    capture (win, "New window");
    press (win, Gdk.Key.plus, Gdk.ModifierType.SHIFT_MASK);
    check ("tmux: + is a key too", keys_of ("tmux", "new_window") == "Plus", keys_of ("tmux", "new_window"));
    capture (win, "New window");
    press (win, Gdk.Key.t, Gdk.ModifierType.SUPER_MASK);
    check ("tmux: a key it can't see isn't saved, and the line says why", keys_of ("tmux", "new_window") == "Plus"
           && "tmux doesn't see this key" in said_here (win), keys_of ("tmux", "new_window") + " " + said_here (win));
    capture (win, "Prefix key");
    press (win, Gdk.Key.BackSpace);
    check ("tmux: …and the capture is over: the next key isn't taken", !press (win, Gdk.Key.F10) && last_submap () == "reset",
           last_submap ());
    check ("tmux: Backspace doesn't turn the prefix off (tmux always has one)", keys_of ("tmux", "prefix") == "Ctrl + B",
           keys_of ("tmux", "prefix"));

    // a default key that another shortcut has now
    capture (win, "New window");
    press (win, Gdk.Key.n);
    var back = button (row_titled (page_of (win), "Next window"), null, "Back to n");
    if (check_ok ("tmux: a shortcut whose key was taken can go back to it", back != null)) {
        back.clicked ();
        check ("tmux: …and takes it back: two shortcuts never share a key", keys_of ("tmux", "next_window") == "n"
               && keys_of ("tmux", "new_window") == "", "%s %s".printf (keys_of ("tmux", "next_window"), keys_of ("tmux", "new_window")));
        ctrl_z (win);
        check ("tmux: …Undo puts both as they were", keys_of ("tmux", "next_window") == "" && keys_of ("tmux", "new_window") == "n",
               "%s %s".printf (keys_of ("tmux", "next_window"), keys_of ("tmux", "new_window")));
    }

    // rice.toml broken by hand: nothing is saved, and the page doesn't say otherwise later
    var good = file_text (lead);
    write (lead, good + "\n[broken\n");
    capture (win, "Detach");
    press (win, Gdk.Key.F9);
    var why = said_here (win);
    write (lead, good);
    capture (win, "Zoom pane / back");
    press (win, Gdk.Key.Escape);
    check ("shortcuts: a key that couldn't be saved isn't shown as saved", "Not saved" in why
           && pill_label (win, "Detach") == Shortcuts.shown ("tmux", keys_of ("tmux", "detach")), why + " " + pill_label (win, "Detach"));

    // another page: the capture ends with the page that asked for it
    capture (win, "Detach");
    win.show_page ("kitty");
    shown (win);
    var before = file_text (lead);
    check ("shortcuts: another page ends the capture", last_submap () == "reset" && !press (win, Gdk.Key.F8)
           && file_text (lead) == before, last_submap ());
    press (win, Gdk.Key.Escape);

    var usual = PageShortcuts.CAPTURE_WAIT;
    PageShortcuts.CAPTURE_WAIT = 700;
    win.show_page ("tmux");
    capture (win, "Detach");
    PageShortcuts.CAPTURE_WAIT = usual;   // the next one's
    win.show_page ("kitty");
    capture (win, "Close tab");
    idle_for (0.9);   // tmux's own wait would be over
    check ("shortcuts: an old capture doesn't end a new one", last_submap () == "rice-capture", last_submap ());
    press (win, Gdk.Key.Escape);

    // the wait is over before the keys in a row are saved (SEQUENCE_WAIT)
    PageShortcuts.CAPTURE_WAIT = 700;
    capture (win, "Close tab");
    press (win, Gdk.Key.F9);
    wait_until (() => keys_of ("kitty", "close_tab") == "F9", 5);
    check ("kitty: keys pressed late in the wait are saved", keys_of ("kitty", "close_tab") == "F9", keys_of ("kitty", "close_tab"));
    PageShortcuts.CAPTURE_WAIT = usual;
    press (win, Gdk.Key.Escape);

    capture (win, "Close tab");
    press (win, Gdk.Key.F9);
    press (win, Gdk.Key.a);
    idle_for (0.8);
    press (win, Gdk.Key.BackSpace);
    idle_for (0.7);
    press (win, Gdk.Key.b);
    press (win, Gdk.Key.Return);
    check ("kitty: Backspace gives the time for another key", keys_of ("kitty", "close_tab") == "F9 B", keys_of ("kitty", "close_tab"));

    capture (win, "Close tab");
    press (win, Gdk.Key.x);
    press (win, Gdk.Key.BackSpace);
    idle_for (PageShortcuts.SEQUENCE_WAIT / 1000.0 + 0.3);
    check ("kitty: every key taken back, the old ones stay and the capture goes on", keys_of ("kitty", "close_tab") == "F9 B"
           && last_submap () == "rice-capture", keys_of ("kitty", "close_tab") + " " + last_submap ());
    press (win, Gdk.Key.Page_Down);
    press (win, Gdk.Key.Return);
    check ("kitty: a key goes by the name kitty has for it", keys_of ("kitty", "close_tab") == "PageDown", keys_of ("kitty", "close_tab"));
    button (page_of (win), "Reset all").clicked ();
}

// ── Input devices: a mouse's own settings (a mouse of the checks' own) ──

Gtk.Switch? own_switch (Gtk.Widget group) {
    foreach (var w in walk (group))
        if (w is Gtk.Switch && "Hyppuccin Fake" in texts (row_of (w)))
            return (Gtk.Switch) w;
    return null;
}

/* Its acceleration: the next switch after its own. */
Gtk.Switch? own_accel (Gtk.Widget group) {
    var own = own_switch (group);
    var past = false;
    foreach (var w in walk (group)) {
        if (past && w is Gtk.Switch)
            return (Gtk.Switch) w;
        past = past || w == own;
    }
    return null;
}

void own_mouse (Window.Window win) {
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    var found = new HashTable<string, PageMice.Device> (str_hash, str_equal);
    var fake = new PageMice.Device ();
    fake.names.add ("Hyppuccin Fake Mouse");
    found["Hyppuccin Fake"] = fake;
    Gtk.Widget group;
    try {
        group = PageMice.mice_group (Core.table (Core.lead (), "input"), found);
    } catch (GLib.Error e) {
        check ("mice: the group builds", false, e.message);
        return;
    }
    // since the page was drawn: All mice slower, and another mouse changed by hand
    Core.save ("input", "sensitivity", Core.float_value (-0.4));
    Core.save ("input", "accel", Core.str_value ("flat"));
    write (lead, file_text (lead).replace ("\"%s\" = { sensitivity = 0.5".printf (TEST_MICE[1]),
                                           "\"%s\" = { sensitivity = 0.9".printf (TEST_MICE[1])));
    var other = said (table_now ("input.mice").get_member (TEST_MICE[1]));
    if (!check_ok ("mice: the other mouse was changed by hand (else the rest proves nothing)", "0.9" in other, other))
        return;
    own_switch (group).active = true;
    var cfg = table_of (table_now ("input.mice"), "Hyppuccin Fake");
    check ("mice: its own speed and acceleration start from All mice's as they are now", Core.number (cfg, "sensitivity") == -0.4
           && Core.text (cfg, "accel") == "flat",
           said (Drawers.node_of (cfg)));
    check ("mice: a mouse changed in rice.toml meanwhile keeps that",
           said (table_now ("input.mice").get_member (TEST_MICE[1])) == other, said (table_now ("input.mice").get_member (TEST_MICE[1])));
    var was = said (Drawers.node_of (cfg));
    own_switch (group).active = false;
    Gtk.Button? undo = null;
    foreach (var w in walk (group))
        if (w is Gtk.Button && ((Gtk.Button) w).get_label () == "Undo" && w.visible && w.get_parent ().visible)
            undo = (Gtk.Button) w;
    if (check_ok ("mice: back on All mice offers Undo", undo != null && !table_now ("input.mice").has_member ("Hyppuccin Fake"))) {
        undo.clicked ();
        cfg = table_of (table_now ("input.mice"), "Hyppuccin Fake");
        check ("mice: …which brings its own settings back", said (Drawers.node_of (cfg)) == was && own_switch (group).active,
               said (Drawers.node_of (cfg)));
        // rice.toml can't be changed: its own settings stay on the page, and the Undo stays too
        write (lead, "broken = = 1\n");
        var flat = own_accel (group);
        var flat_was = flat != null && flat.active;
        if (flat != null)
            flat.active = !flat_was;
        flat = own_accel (group);
        check ("mice: an acceleration that couldn't be saved goes back on the page too", flat != null && flat.active == flat_was);
        own_switch (group).active = false;
        var stays = own_switch (group).active;
        check ("mice: one whose own settings couldn't be taken out keeps them, and no line says they're gone", stays
               && !("uses All mice now" in texts (group)), texts (group));
        write (lead, good);
    }
    write (lead, good);
    win.forget ("input");
}

/* One of the kernel's input events, as a device's file gives it (struct input_event). */
uint8[] event (int type, int code) {
    var e = new uint8[PageMice.INPUT_EVENT_SIZE];
    e[16] = (uint8) type;
    e[18] = (uint8) code;
    e[20] = 1;
    return e;
}

uint8[] bytes_of (uint8[] a, uint8[] b) {
    var both = new ByteArray ();
    both.append (a);
    both.append (b);
    return both.steal ();
}

void send (int fd, uint8[] bytes) {
    if (Posix.write (fd, bytes, bytes.length) != bytes.length)
        check ("mice: the test's device takes its events", false, Posix.strerror (Posix.errno));
}

/* How many of this process's open files are that one. */
int held (string path) {
    var n = 0;
    try {
        var dir = Dir.open ("/proc/self/fd");
        string? fd;
        while ((fd = dir.read_name ()) != null) {
            try {
                if (FileUtils.read_link ("/proc/self/fd/" + fd) == path)
                    n++;
            } catch (FileError e) {   // the folder's own, closed since
            }
        }
    } catch (FileError e) {
    }
    return n;
}

/* A device's file of the checks' own (a pipe), open to send its events: the fd. */
int device_file (string path) {
    FileUtils.unlink (path);
    Posix.mkfifo (path, 0600);
    return Posix.open (path, Posix.O_RDWR | Posix.O_NONBLOCK | Posix.O_CLOEXEC);
}

HashTable<string, PageMice.Device> devices (string folder, string[] each) {   // "MODEL|file|file"
    var out_ = new HashTable<string, PageMice.Device> (str_hash, str_equal);
    foreach (var line in each) {
        var f = line.split ("|");
        var d = new PageMice.Device ();
        d.names.add (f[0] + " Mouse");
        for (var i = 1; i < f.length; i++)
            d.nodes.add (Path.build_filename (folder, f[i]));
        out_[f[0]] = d;
    }
    return out_;
}

/* Which of the pointer devices are mice: the first to move the pointer. Its devices are
 * pipes and files of the checks' own, never /dev/input's. */
void motion_watch () {
    var seen = PageMice.MICE_SEEN ();
    if (!check_ok ("mice: the mice seen are kept in the scratch home (never yours)", seen.has_prefix (WORLD + "/"), seen))
        return;
    FileUtils.unlink (seen);
    PageMice.remember_mouse ("Seen Before");
    var dir = Path.build_filename (WORLD, "mice");
    DirUtils.create_with_parents (dir, 0755);
    int glide = device_file (dir + "/glide"), glide2 = device_file (dir + "/glide2"), pad = device_file (dir + "/pad"),
        old = device_file (dir + "/old");
    var moved = new GenericArray<string> ();
    var watch = new PageMice.MotionWatch (devices (dir, {"Glide|glide|glide2", "Pad|pad", "Seen Before|old", "Gone|no-such"}),
                                          (model) => moved.add (model));
    watch.start ();
    check ("mice: only the devices of mice not seen yet are read", held (dir + "/glide") == 2 && held (dir + "/glide2") == 2
           && held (dir + "/pad") == 2 && held (dir + "/old") == 1);

    // a wheel, a key whose number is an axis's, a sync; then half an event
    send (pad, bytes_of (event (PageMice.EV_REL, 8), bytes_of (event (1, PageMice.REL_X), event (0, PageMice.REL_Y))));
    idle_for (0.1);
    send (pad, event (PageMice.EV_REL, PageMice.REL_X)[0:10]);
    idle_for (0.1);
    check ("mice: a wheel, a key and half an event aren't movement, and the device is still read",
           moved.length == 0 && held (dir + "/pad") == 2, moved.length > 0 ? moved[0] : "");

    send (glide, bytes_of (event (0, 0), event (PageMice.EV_REL, PageMice.REL_Y)));
    wait_until (() => moved.length > 0, 3);
    idle_for (0.05);
    check ("mice: one that moves is told once, and none of its devices is read any more", moved.length == 1 && moved[0] == "Glide"
           && held (dir + "/glide") == 1 && held (dir + "/glide2") == 1 && held (dir + "/pad") == 2);
    watch.stop ();
    check ("mice: off the page, nothing is read", held (dir + "/pad") == 1);
    foreach (var fd in new int[] {glide, glide2, pad, old})
        Posix.close (fd);

    // unplugged, or a file that ends: empty, cut short, one movement and half of the next
    moved = new GenericArray<string> ();
    var move = event (PageMice.EV_REL, PageMice.REL_X);
    try {
        FileUtils.set_data (dir + "/empty", {});
        FileUtils.set_data (dir + "/short", move[0:23]);
        FileUtils.set_data (dir + "/half", bytes_of (move, move[0:20]));
        DirUtils.create (dir + "/unread", 0755);   // a folder: it opens, and every read of it fails
    } catch (FileError e) {
        check ("mice: the test's broken devices", false, e.message);
    }
    watch = new PageMice.MotionWatch (devices (dir, {"Empty|empty", "Short|short", "Half|half", "Unread|unread"}), (model) => moved.add (model));
    watch.start ();
    var left = wait_until (() => held (dir + "/empty") + held (dir + "/short") + held (dir + "/half") + held (dir + "/unread") == 0, 5);
    idle_for (0.05);
    watch.stop ();   // nothing left to close
    check ("mice: a device that ends or can't be read is let go, and what's cut short is no movement", left && moved.length == 1
           && moved[0] == "Half", "%u moved, %s".printf (moved.length, left ? "all let go" : "one still open"));
}

/* The mice that have moved the pointer, kept as names. */
void mice_kept () {
    var seen = PageMice.MICE_SEEN ();
    if (!seen.has_prefix (WORLD + "/"))
        return;   // said above
    write (seen, "[\"Zeta\", 7, null, \"Ba\\\"r\"]");
    PageMice.remember_mouse ("Ölçü");
    PageMice.remember_mouse ("Zeta");
    var now = PageMice.mice_seen ();
    check ("mice: one seen is added to the others, once each, and what isn't a name is passed over", now.length == 3
           && now.contains ("Zeta") && now.contains ("Ba\"r") && now.contains ("Ölçü"), file_text (seen));
    write (seen, "[\"Zet");
    PageMice.remember_mouse ("Glide");
    now = PageMice.mice_seen ();
    check ("mice: a list that's broken starts again", now.length == 1 && now.contains ("Glide"), file_text (seen));
    FileUtils.unlink (seen);

    string[,] names = {{"Acme Acme Glide 2 Mouse", "Acme Glide 2"}, {"ACME Acme  Glide\t2", "ACME Glide 2"},
                       {"Glide Mouse Pro", "Glide Mouse Pro"}, {"Mouse", "Mouse"}, {"", ""}};
    string[] wrong = {};
    for (var i = 0; i < names.length[0]; i++)
        if (PageMice.mouse_model (names[i, 0]) != names[i, 1])
            wrong += "%s → %s".printf (names[i, 0], PageMice.mouse_model (names[i, 0]));
    check ("mice: one name for a mouse, however its devices call it", wrong.length == 0, joined (wrong));
}

/* Your mice on a page that's shown: one that moves goes up from the closed list. */
void mice_listed (Window.Window win) {
    var seen = PageMice.MICE_SEEN ();
    if (!seen.has_prefix (WORLD + "/"))
        return;   // said above
    FileUtils.unlink (seen);
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    var dir = Path.build_filename (WORLD, "mice");
    var glide = device_file (dir + "/glide");
    // one with its own settings, plugged in another way too: a name its rule hasn't
    var i = new Json.Object ();
    var cfg = new Json.Object ();
    cfg.set_double_member ("sensitivity", 0.5);
    cfg.set_string_member ("accel", "adaptive");
    cfg.set_member ("names", Core.list_value ({"Own USB"}));
    var own = new Json.Object ();
    own.set_object_member ("Own", cfg);
    i.set_object_member ("mice", own);
    var page = Panel.vbox ({PageMice.mice_group (i, devices (dir, {"Glide|glide", "Own"}))});
    check ("mice: a mouse plugged in another way keeps its settings under both names",
           "names\": [\"Own Mouse\", \"Own USB\"]" in setting_now ("input.mice.Own"), setting_now ("input.mice.Own"));
    ((Gtk.Scale) any_control (page, "Pointer speed", typeof (Gtk.Scale))).set_value (-25);
    ((Gtk.Switch) any_control (page, "Pointer acceleration", typeof (Gtk.Switch))).active = false;
    check ("mice: its own speed and acceleration are saved as its own", saved_as ("input.mice.Own.sensitivity", "-0.25")
           && saved_as ("input.mice.Own.accel", "\"flat\"") && setting_now ("input.accel") != "\"flat\"",
           setting_now ("input.mice.Own"));

    win.stack.add_named (page, "test-mice");
    win.stack.set_visible_child_name ("test-mice");
    wait_until (() => page.get_mapped () && !win.stack.transition_running, 3);
    var closed = any_row (page, "Glide") != null && row_titled (page, "Glide") == null
                 && any_row (page, "Other pointer devices (1)") != null;
    send (glide, event (PageMice.EV_REL, PageMice.REL_X));
    var up = wait_until (() => row_titled (page, "Glide") != null, 3);
    check ("mice: a device waits in the closed list until it moves the pointer, then it's one of your mice", closed && up
           && any_row (page, "Other pointer devices (1)") == null && PageMice.mice_seen ().contains ("Glide"), texts (page));
    ((Gtk.Switch) any_control (page, "Own", typeof (Gtk.Switch))).active = false;
    check ("mice: one that goes to the closed list with its own settings leaves their Undo in view", undo_offered (page)
           && row_titled (page, "Own") == null, lines_said (page));
    win.show_page ("input");
    wait_until (() => !page.get_mapped (), 3);
    win.stack.remove (page);
    Posix.close (glide);
    FileUtils.unlink (seen);
    write (lead, good);
    win.forget ("input");
}

// ── Input devices: the cursor themes' files ──

void put_u32 (ByteArray to, uint32 v) {
    to.append ({(uint8) (v & 0xff), (uint8) ((v >> 8) & 0xff), (uint8) ((v >> 16) & 0xff), (uint8) (v >> 24)});
}

/* An Xcursor file: a picture of w × h for each size, each pixel the size's number. */
uint8[] xcursor (uint32[] sizes, uint32 w = 2, uint32 h = 1, uint32? offset = null, uint32? listed = null, uint32 header = 16) {
    var b = new ByteArray ();
    b.append ({'X', 'c', 'u', 'r'});
    put_u32 (b, header);
    put_u32 (b, 0x10000);
    put_u32 (b, listed ?? sizes.length + 1);
    put_u32 (b, 0xfffeU << 16 | 1);   // a comment first: not a picture
    put_u32 (b, 32);
    put_u32 (b, 0);
    for (var i = 0; i < sizes.length; i++) {
        put_u32 (b, PageInputDevices.XCURSOR_IMAGE);
        put_u32 (b, sizes[i]);
        put_u32 (b, offset ?? 28 + 12 * sizes.length + i * 44);
    }
    foreach (var size in sizes) {
        foreach (var v in new uint32[] {36, PageInputDevices.XCURSOR_IMAGE, size, 1, w, h, 0, 0, 0})
            put_u32 (b, v);
        for (var n = 0; n < 2; n++)
            b.append ({(uint8) size, (uint8) (size + 1), (uint8) (size + 2), 255});
    }
    return b.steal ();
}

/* What xcursor_image makes of those bytes: "2×1 B G R A", or "None". */
string cursor_drawn (uint8[] bytes) {
    var path = Path.build_filename (WORLD, "cursor");
    try {
        FileUtils.set_data (path, bytes);
    } catch (FileError e) {
        return e.message;
    }
    var t = PageInputDevices.xcursor_image (path);
    if (t == null)
        return "None";
    var px = new uint8[t.get_width () * t.get_height () * 4];
    t.download (px, t.get_width () * 4);
    return "%d×%d %u %u %u %u".printf (t.get_width (), t.get_height (), px[0], px[1], px[2], px[3]);
}

void cursor_files () {
    var near = cursor_drawn (xcursor ({64, 24, 48}));
    var tie = cursor_drawn (xcursor ({40, 24}));
    check ("cursors: the picture nearest 32 px, its colours as they are, of two as near the first",
           near == "2×1 24 25 26 255" && tie == "2×1 40 41 42 255", near + " / " + tie);
    var good = xcursor ({32});
    string[] names = {"empty", "three bytes", "only its name", "not a cursor", "no pictures", "its table cut short", "more listed than there are",
                      "a header past the end", "a picture past the end", "a picture at the last possible place",
                      "its last byte missing", "no width", "no height", "far too wide", "as big as can be written",
                      "a size whose bytes count round to none"};
    var bytes = new GenericArray<Bytes> ();
    bytes.add (new Bytes ({}));
    bytes.add (new Bytes (good[0:3]));
    bytes.add (new Bytes (good[0:4]));
    bytes.add (new Bytes ("RIFF0123456789012345678901234567890123456789".data));
    bytes.add (new Bytes (xcursor ({})));
    bytes.add (new Bytes (good[0:35]));
    bytes.add (new Bytes (xcursor ({32}, 2, 1, null, 0xffffffffU)));
    bytes.add (new Bytes (xcursor ({32}, 2, 1, null, null, uint32.MAX - 15)));
    bytes.add (new Bytes (xcursor ({32}, 2, 1, 4000)));
    bytes.add (new Bytes (xcursor ({32}, 2, 1, uint32.MAX - 15)));
    bytes.add (new Bytes (good[0:good.length - 1]));
    bytes.add (new Bytes (xcursor ({32}, 0, 1)));
    bytes.add (new Bytes (xcursor ({32}, 2, 0)));
    bytes.add (new Bytes (xcursor ({32}, 0x7fffffffU, 1)));
    bytes.add (new Bytes (xcursor ({32}, 0x7fffffffU, 0x7fffffffU)));
    bytes.add (new Bytes (xcursor ({32}, 0x80000000U, 0x80000000U)));
    string[] drawn = {};
    var kind = "";
    var handler = Log.set_handler ("Gdk", LogLevelFlags.LEVEL_CRITICAL, (domain, level, message) => {
        drawn += kind + ": " + message;   // a size GTK refuses was taken for a good one
    });
    for (var i = 0; i < names.length; i++) {
        kind = names[i];
        var got = cursor_drawn (bytes[i].get_data ());
        if (got != "None")
            drawn += kind + ": " + got;
    }
    Log.remove_handler ("Gdk", handler);
    check ("cursors: a file that's broken is no picture (%d kinds)".printf (names.length), cursor_drawn (good) != "None"
           && drawn.length == 0, joined (drawn));
}

void cursor_themes (Window.Window win) {
    var icons = PageInputDevices.ICON_DIRS ();
    if (!check_ok ("cursors: your own themes' folders are the scratch home's", icons[0].has_prefix (WORLD + "/")
                   && icons[1].has_prefix (WORLD + "/"), joined (icons)))
        return;
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    // two of one name, the second also in the other folder; one for Hyprland only; and what isn't a theme
    string[] index = {icons[0] + "/test-one", icons[0] + "/test-two", icons[1] + "/test-two", icons[0] + "/default"};
    foreach (var d in index) {
        write (d + "/index.theme", "[Icon Theme]\nName=%s\n".printf (d == index[2] ? "Hidden" : "Test Twin"));
        write (d + "/cursors/left_ptr", "broken");
    }
    try {
        FileUtils.set_data (index[0] + "/cursors/default", xcursor ({32}));   // left_ptr's other name
        FileUtils.set_data (index[0] + "/cursors/watch", xcursor ({32}));
    } catch (FileError e) {
        check ("cursors: the test's theme", false, e.message);
    }
    write (icons[0] + "/test-hypr/manifest.hl", "name = Test\n");
    write (icons[0] + "/test-icons/index.theme", "[Icon Theme]\nName=Only icons\n");
    var i = new Json.Object ();
    i.set_string_member ("cursor_theme", "test-gone");
    var group = PageInputDevices.cursor_group (i);
    var dd = (Gtk.DropDown) any_control (group, "Theme", typeof (Gtk.DropDown));
    string[] ours = {};
    foreach (var name in dropdown_items (dd))
        if (name.has_prefix ("test-") || name.has_prefix ("Test ") || name == "Hidden" || name == "Only icons")
            ours += name;
    string[] installed;
    PageInputDevices.cursor_themes (out installed);
    check ("cursors: every theme that's installed, and the one set", dropdown_items (dd).length == installed.length + 1,
           "%d of %d".printf (dropdown_items (dd).length, installed.length + 1));
    check ("cursors: each theme once, two of one name told apart, one that isn't installed listed first",
           joined (ours) == "[test-gone, Test Twin (test-one), Test Twin (test-two), test-hypr]"
           && dropdown_picked (dd) == "test-gone" && "Not installed" in texts (group), joined (ours));
    pick (group, "Theme", "Test Twin (test-one)");
    var pictures = 0;
    foreach (var w in walk (group))
        if (w is Gtk.Picture)
            pictures++;
    check ("cursors: one picked is saved by its folder, and shows the pictures that can be read",
           setting_now ("input.cursor_theme") == "\"test-one\"" && pictures == 2, "%s, %d".printf (setting_now ("input.cursor_theme"), pictures));
    pick (group, "Theme", "test-hypr");
    check ("cursors: one without such files says there's no preview", "No preview" in texts (group), texts (group));
    write (lead, good);
}

// ── Input devices: the keyboard layouts, and what each control saves ──

/* xkeyboard-config's list, as this computer has it (without it, one layout). */
void layouts_read () {
    var all = PageInputDevices.xkb_layouts ();
    if (!FileUtils.test (PageInputDevices.XKB_LIST, FileTest.EXISTS)) {
        check ("layouts: without xkeyboard-config's list, English (US)", all.length == 1 && all[0].code == "us");
        return;
    }
    var by_code = new HashTable<string, string> (str_hash, str_equal);
    string[] wrong = {};
    for (var i = 0; i < all.length; i++) {
        if (all[i].desc == "" || all[i].code == "" || by_code.contains (all[i].code)
            || (i > 0 && strcmp (all[i - 1].desc.down (), all[i].desc.down ()) > 0))
            wrong += all[i].code + " " + all[i].desc;
        by_code[all[i].code] = all[i].desc;
    }
    var some = "%s, %s, %s".printf (by_code["us"], by_code["de"], by_code["tr:f"]);
    check ("layouts: each layout and variant by its name, A to Z", some == "English (US), German, Turkish (F)" && wrong.length == 0,
           some + " " + joined (wrong));
    check ("layouts: …and no keyboard models or options among them", !by_code.contains ("pc105") && !by_code.contains ("grp"));
}

Gtk.Button? tooltip_button (Gtk.Widget? root, string tooltip) {
    foreach (var w in walk (root))
        if (w is Gtk.Button && w.tooltip_text == tooltip)
            return (Gtk.Button) w;
    return null;
}

void layouts_changed () {
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    var i = new Json.Object ();
    i.set_member ("layouts", Core.list_value ({"us", "tr", "zz:none"}));
    Core.save ("input", "layouts", Core.list_value ({"us", "tr", "zz:none"}));
    var group = PageInputDevices.layouts_group (i);
    check ("layouts: one the list hasn't shows by its code", any_row (group, "zz:none") != null, texts (group));
    tooltip_button (any_row (group, "Turkish"), "Make it the default").clicked ();
    check ("layouts: Make it the default puts it first, the others as they were",
           setting_now ("input.layouts") == "[\"tr\", \"us\", \"zz:none\"]", setting_now ("input.layouts"));
    pick (group, "Add a layout", "German  (de)");
    var added = setting_now ("input.layouts");
    pick (group, "Add a layout", "German  (de)");
    var dd = (Gtk.DropDown) any_control (group, "Add a layout", typeof (Gtk.DropDown));
    check ("layouts: one added goes last, and never twice", added == "[\"tr\", \"us\", \"zz:none\", \"de\"]"
           && setting_now ("input.layouts") == added, setting_now ("input.layouts"));
    dd.selected = 0;
    var switch_row = any_row (group, "Switch layouts with");
    var several = switch_row.visible;
    foreach (var name in new string[] {"Turkish", "zz:none", "German"})
        tooltip_button (any_row (group, name), "Remove").clicked ();
    check ("layouts: the last one stays, with nothing to switch to", setting_now ("input.layouts") == "[\"us\"]"
           && tooltip_button (group, "Remove") == null && several && !switch_row.visible, setting_now ("input.layouts"));

    // by hand meanwhile, and a rice.toml that can't be changed
    i.set_member ("layouts", new Json.Node (Json.NodeType.ARRAY));
    i.get_member ("layouts").set_array (new Json.Array ());
    check ("layouts: an empty list is the one rice takes for it", any_row (PageInputDevices.layouts_group (i), "us") != null
           || any_row (PageInputDevices.layouts_group (i), "English (US)") != null);
    Core.save ("input", "layouts", Core.list_value ({"us", "tr"}));
    i.set_member ("layouts", Core.list_value ({"us", "tr"}));
    group = PageInputDevices.layouts_group (i);
    Core.save ("input", "layouts", Core.list_value ({"us", "tr", "fr"}));   // not on the page yet
    pick (group, "Add a layout", "German  (de)");
    var with_yours = setting_now ("input.layouts");
    tooltip_button (any_row (group, "Turkish"), "Remove").clicked ();
    Core.save ("input", "layouts", Core.list_value ({"us", "fr", "de", "es"}));
    foreach (var w in walk (group))
        if (w is Ui.Line)
            ((Ui.Line) w).undo ();
    check ("layouts: one added to rice.toml by hand stays, through a change and its Undo", with_yours == "[\"us\", \"tr\", \"fr\", \"de\"]"
           && setting_now ("input.layouts") == "[\"us\", \"tr\", \"fr\", \"de\", \"es\"]", with_yours + " " + setting_now ("input.layouts"));
    write (lead, "broken = = 1\n");
    tooltip_button (any_row (group, "Turkish"), "Remove").clicked ();
    check ("layouts: one that couldn't be taken out is still listed, and no line says it's gone",
           any_row (group, "Turkish") != null && !("Removed" in texts (group)), texts (group));
    write (lead, good);
}

/* A page with a touchpad on this computer (hyprctl's stand-in says so), and without. */
void input_saves (Window.Window win) {
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    var bin = Path.build_filename (WORLD, "bin");
    var hyprctl = file_text (bin + "/hyprctl");
    Gtk.Widget? page = null, without = null;
    try {
        stand_in (bin, "hyprctl", "echo '{\"mice\": [{\"name\": \"test-mouse\"}]}'");
        without = PageInputDevices.input_page (win);
        stand_in (bin, "hyprctl", "echo '{\"mice\": [{\"name\": \"test-mouse\"}, {\"name\": \"test-touchpad\"}]}'");
        page = PageInputDevices.input_page (win);
    } catch (GLib.Error e) {
        check ("Input devices: builds", false, e.message);
        return;
    } finally {
        write (bin + "/hyprctl", hyprctl, 0755);
    }
    check ("Input devices: the touchpad's settings only where there's one", any_row (without, "Tap to click") == null
           && any_row (page, "Tap to click") != null);
    string[] wrong = {};
    string[,] picks = {{"Caps Lock key", "Escape", "input.caps", "\"caps:escape\""},
                       {"Switch layouts with", "Right Alt", "input.switch", "\"grp:toggle\""}};
    for (var i = 0; i < picks.length[0]; i++)
        if (!pick (page, picks[i, 0], picks[i, 1]) || !saved_as (picks[i, 2], picks[i, 3]))
            wrong += picks[i, 0] + ": " + setting_now (picks[i, 2]);
    string[,] switches = {{"Num Lock", "input.numlock", "true", "false"}, {"Left-handed", "input.left_handed", "true", "false"},
                          {"Natural scrolling", "input.natural_scroll", "true", "false"},
                          {"Pointer acceleration", "input.accel", "\"adaptive\"", "\"flat\""},
                          {"Tap to click", "input.touchpad.tap_to_click", "true", "false"},
                          {"Ignore while typing", "input.touchpad.disable_while_typing", "true", "false"}};
    for (var i = 0; i < switches.length[0]; i++) {
        var sw = (Gtk.Switch?) any_control (page, switches[i, 0], typeof (Gtk.Switch));
        if (sw != null)
            sw.active = !sw.active;
        if (sw == null || !saved_as (switches[i, 1], switches[i, sw.active ? 2 : 3]))
            wrong += switches[i, 0] + ": " + setting_now (switches[i, 1]);
    }
    string[,] sliders = {{"Pointer speed", "-40", "input.sensitivity", "-0.4"}, {"Scroll speed", "15", "input.touchpad.scroll_factor", "1.5"}};
    for (var i = 0; i < sliders.length[0]; i++) {
        var slider = (Gtk.Scale?) any_control (page, sliders[i, 0], typeof (Gtk.Scale));
        if (slider != null)
            slider.set_value (int.parse (sliders[i, 1]));
        if (!saved_as (sliders[i, 2], sliders[i, 3]))
            wrong += sliders[i, 0] + ": " + setting_now (sliders[i, 2]);
    }
    check ("Input devices: each control saves its own setting, in Hyprland's words", wrong.length == 0, joined (wrong));
    write (lead, good);
}

// ── Theme maker: nothing you made is lost without a way back ──

string hint_said (Window.Window win) {
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.Label && w.has_css_class ("hint") && w.get_mapped ())
            return ((Gtk.Label) w).get_label ();
    return "None";
}

void theme_undo (Window.Window win) {
    var themes = Path.build_filename (TREE, "themes");
    var mine = Path.build_filename (themes, "kept-here.toml");
    var in_use = Core.text (lead_now (), "theme");
    var old = file_text (THEME_FILE) + "# a line of its own\n";
    write (mine, old);
    write (Path.build_filename (themes, "lacks-teal.toml"), Themekit.MADE_MARK + "\n[colors]\nbase = \"#%s\"\n".printf ("101010"));
    win.forget ("thememaker");
    win.show_page ("thememaker");
    shown (win);
    var name = (Gtk.Entry) control (page_of (win), "Name", typeof (Gtk.Entry));
    check ("theme maker: opened, it says what's needed and whether the theme is dark", hint_said (win) == "Give it a name to save it."
           && ("Dark theme" in texts (page_of (win)) || "Light theme" in texts (page_of (win))), hint_said (win));
    name.set_text ("Море");
    check ("theme maker: a name no file can have says what it needs", "a letter from a to z" in hint_said (win), hint_said (win));

    var red = (Gtk.Entry) control (page_of (win), "Red", typeof (Gtk.Entry));
    var mixed = "#" + "123456";
    var dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "kept-here");
    check ("theme maker: another start with no mix of your own has nothing to undo", !undo_offered (page_of (win)), lines_said (page_of (win)));
    dd.selected = index_of (dropdown_items (dd), in_use);
    var drawn = 0;
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.DrawingArea)
            ((Gtk.DrawingArea) w).set_draw_func (() => drawn++);
    painted (win);
    drawn = 0;
    painted (win);
    var idle = drawn;
    red.set_text (mixed);
    painted (win);
    check ("theme maker: a colour that's changed draws the preview again", idle == 0 && drawn > 0, "%d, %d".printf (idle, drawn));
    dd.selected = index_of (dropdown_items (dd), "kept-here");
    check ("theme maker: another start over your own mix offers Undo", red.get_text () != mixed
           && undo_offered (page_of (win)), lines_said (page_of (win)));
    ctrl_z (win);
    check ("theme maker: …which brings the colours back, and the start they had", red.get_text () == mixed
           && dropdown_picked (dropdown_over (page_of (win), 3)) == in_use, red.get_text ());
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "kept-here");
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), in_use);
    ctrl_z (win);
    check ("theme maker: …also after a look at a second one", red.get_text () == mixed, red.get_text ());
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "lacks-teal");
    check ("theme maker: a theme without a colour it needs says so", "colour, so its colours aren't loaded" in lines_said (page_of (win)),
           lines_said (page_of (win)));
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "kept-here");
    red.set_text (mixed);
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), in_use);
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "lacks-teal");
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "kept-here");
    var offered_mix = undo_offered (page_of (win));
    ctrl_z (win);
    check ("theme maker: …and your own mix comes back after a look at one of those too", offered_mix && red.get_text () == mixed, red.get_text ());
    // a start that couldn't be loaded isn't where the mix began
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "kept-here");
    red.set_text (mixed);
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "lacks-teal");
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), in_use);
    ctrl_z (win);
    check ("theme maker: …and the start it began from, not the one that couldn't be loaded", red.get_text () == mixed
           && dropdown_picked (dropdown_over (page_of (win), 3)) == "kept-here", dropdown_picked (dropdown_over (page_of (win), 3)));
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "lacks-teal");

    name.set_text ("Kept here");
    button (page_of (win), "Save").clicked ();
    check ("theme maker: saving over your own theme offers Undo", file_text (mine) != old && undo_offered (page_of (win)),
           lines_said (page_of (win)));
    ctrl_z (win);
    check ("theme maker: …which puts the old one back, the same text", file_text (mine) == old);
    button (page_of (win), "Save").clicked ();
    var since = "#" + "654321";
    red.set_text (since);
    ctrl_z (win);
    check ("theme maker: …and leaves the colours you've changed since", file_text (mine) == old && red.get_text () == since,
           red.get_text ());

    // the same with Save and use: the page is drawn again in the new theme, the Undo with it
    var switched = count_calls ("rice theme");
    var page = page_of (win);
    name = (Gtk.Entry) control (page_of (win), "Name", typeof (Gtk.Entry));
    name.set_text ("Kept here");
    button (page_of (win), "Save and use").clicked ();
    wait_until (() => page_of (win) != page, 5);
    shown (win);
    check ("theme maker: Save and use over your own theme offers Undo once the page is drawn again",
           page_of (win) != page && file_text (mine) != old && undo_offered (page_of (win)), lines_said (page_of (win)));
    page = page_of (win);
    since = "#" + "246813";   // one the page before never had
    ((Gtk.Entry) control (page, "Red", typeof (Gtk.Entry))).set_text (since);
    ctrl_z (win);
    wait_until (() => page_of (win) != page && count_calls ("rice theme") == switched + 2, 5);
    var red_now = ((Gtk.Entry) control (page_of (win), "Red", typeof (Gtk.Entry))).get_text ();
    check ("theme maker: …and the page that's drawn again has the colours changed since", red_now == since, red_now);
    check ("theme maker: …which puts the old one back and the desktop on the theme before", file_text (mine) == old
           && count_calls ("rice theme") == switched + 2 && calls_last ("rice theme") == "rice theme " + in_use, joined (calls ()));

    // a folder that can't be written
    shown (win);
    name = (Gtk.Entry) control (page_of (win), "Name", typeof (Gtk.Entry));
    name.set_text ("Not here");
    FileUtils.chmod (themes, 0500);
    button (page_of (win), "Save").clicked ();
    var said = lines_said (page_of (win));
    dd = dropdown_over (page_of (win), 3);
    dd.selected = index_of (dropdown_items (dd), "kept-here");
    button (page_of (win), "Delete this theme").clicked ();
    FileUtils.chmod (themes, 0755);
    check ("theme maker: a theme that can't be saved says what to do", "Not saved: " in said && "then try again." in said, said);
    said = lines_said (page_of (win));
    check ("theme maker: …nor one that can't be deleted", "Not deleted: " in said && "then try again." in said, said);
    FileUtils.remove (mine);
    FileUtils.remove (Path.build_filename (themes, "lacks-teal.toml"));
    win.forget ("thememaker");
}

string calls_last (string prefix) {
    var last = "None";
    foreach (var c in calls ())
        if (c.has_prefix (prefix))
            last = c;
    return last;
}

// ── every subtitle on one line ──

/* The rows this computer never shows, where they'd be: every repository on, printing's last one. */
void words_unseen (Window.Window win, string larger) {
    win.show_page ("repos");
    filled (win);
    Gtk.Widget? group = null;
    foreach (var w in walk (page_of (win)))
        if (group == null && w.has_css_class ("group"))
            group = w;
    if (group == null) {
        check ("the Repositories page has a group for the rows only other computers show" + larger, false);
        return;
    }
    var names = new Json.Array ();
    for (var i = 0; i < 999; i++)
        names.add_string_element ("x");
    Gtk.Widget?[] rows = {Ui.row ("Everything else", PagePrinting.DRIVERS, {Ui.link_button ("localhost:631", "http://localhost:631")})};
    foreach (var name in new string[] {"core", "extra", "multilib", "core-testing", "extra-testing", "multilib-testing", "gnome-unstable",
                                       "kde-unstable"})
        foreach (var on in new bool[] {true, false}) {
            var counts = new Json.Array ();
            counts.add_int_element (15357);
            counts.add_array_element (names);
            var s = new Json.Object ();
            s.set_string_member ("name", name);
            s.set_boolean_member ("on", on);
            s.set_array_member ("counts", counts);
            rows += Ui.row (name, PageRepos.repo_about (Drawers.node_of (s), false), {Panel.@switch (on, () => {})}, "\xf3\xb0\x8f\x96");
        }
    var added = Ui.group (null, rows);
    ((Gtk.Box) group.get_parent ()).append (added);
    var drawn = wait_until (() => {   // what isn't drawn yet wraps nothing
        foreach (var w in walk (added))
            if (w is Gtk.Label && (!w.get_mapped () || w.get_width () == 0))
                return false;
        return true;
    }, 5);
    var wrapped = wrapped_here (win);
    check (@"rows only other computers show: every subtitle on one line$larger", drawn && wrapped.length == 0,
           drawn ? string.joinv (" | ", wrapped) : "they were never drawn");
    win.forget ("repos");
}

/* The fields whose own words don't fit in them. */
string[] cut_off (Window.Window win) {
    string[] found = {};
    foreach (var w in walk (page_of (win)))   // an empty field shows them in a label of its own, cut with …
        if (w is Gtk.Label && w.get_mapped () && w.get_parent () is Gtk.Text && ((Gtk.Label) w).get_layout ().is_ellipsized ())
            found += ((Gtk.Label) w).get_label ();
    return found;
}

/* The Launcher page, drawn again after the drawer's order changed: each order has its own words. */
bool order_drawn (Window.Window win, string order) {
    var how = order == "A to Z" ? "A to Z by name" : order + ": ";
    return wait_until (() => {
        foreach (var w in walk (page_of (win)))
            if (w is Gtk.Label && ((Gtk.Label) w).get_label ().has_prefix (how))
                return true;
        return false;
    }, 5);
}

void words (Window.Window win, string larger = "") {
    if (!still_drawn (win))
        return;
    foreach (var p in Window.PAGES ()) {
        if (!(p.id in PAGES2))
            continue;
        win.show_page (p.id);
        filled (win);
        open_all (win);
        var wrapped = wrapped_here (win);
        if (p.id == "wifi") {
            var said = 0;
            foreach (var w in walk (page_of (win)))
                if (w is Gtk.Label && w.get_mapped () && ((Gtk.Label) w).get_label ().contains ("Connected"))
                    said++;
            check (@"wifi: the network in use says Connected once$larger", said == 1, "%d times".printf (said));
        }
        check (@"$(p.id): every subtitle on one line$larger", wrapped.length == 0, string.joinv (" | ", wrapped));
        var cut = cut_off (win);
        check (@"$(p.id): a field's own words fit in it$larger", cut.length == 0, string.joinv (" | ", cut));
        if (larger == "") {   // a string freed too soon shows as bytes that aren't UTF-8
            string[] bad = {};
            foreach (var w in walk (page_of (win)))
                if (w is Gtk.Label && !((Gtk.Label) w).get_label ().validate ())
                    bad += ((Gtk.Label) w).get_label ().make_valid ();
            check (@"$(p.id): every label is whole text", bad.length == 0, string.joinv (" | ", bad));
        }
    }
    // Launcher: each drawer order has its own subtitle (and your order a place and arrows
    // on every row)
    win.show_page ("launcher");
    filled (win);
    for (uint n = 0; n < 3; n++) {
        var sort = (Gtk.DropDown?) control (page_of (win), "Drawer order", typeof (Gtk.DropDown));
        if (sort == null) {
            check ("launcher: the drawer order dropdown is there" + larger, false);
            return;
        }
        var name = dropdown_items (sort)[n];
        sort.selected = n;
        check (@"launcher, $name: the page is drawn again, in its own words$larger", order_drawn (win, name));
        filled (win);
        var wrapped = wrapped_here (win);
        check (@"launcher, $name: every subtitle on one line$larger", wrapped.length == 0, string.joinv (" | ", wrapped));
    }
    var back = (Gtk.DropDown?) control (page_of (win), "Drawer order", typeof (Gtk.DropDown));
    if (back != null)
        back.selected = 0;   // as shipped, for the checks after this one
    order_drawn (win, "Most used first");
    words_unseen (win, larger);
}

// ── Repositories, Security, User, Launcher: what's shown, what's run as root, odd files ──
// (none of it real: the files are in WORLD, and sudo here runs the stand-ins as you)

/* pop-ups that run what they're given (popup.out has what it printed), and a sudo that runs it
 * as you; off: the ones that only note it. */
void live_popups (bool on) {
    var bin = Path.build_filename (WORLD, "bin");
    stand_in (bin, "sudo", on ? "exec \"$@\"" : "");
    stand_in (Path.build_filename (TREE, "hypr/scripts"), "popup.sh",
              on ? "shift 2; \"$@\" </dev/null >'%s/popup.out' 2>&1; echo closed >>'%s/popup.out'".printf (WORLD, WORLD) : "");
}

const string PACMAN_TEXT = "[options]\nSigLevel = Required\n\n[core]\nInclude = /m\n\n[extra]\nInclude = /m\n\n#[multilib]\n"
                           + "#Include = /m\n\n[mine]\n#SigLevel = Never\n#Server = https://old.example.org/$arch\n"
                           + "Server = https://new.example.org/$arch\n# a note\n";

HashTable<string, bool> one_change (string name, bool on) {
    var c = new HashTable<string, bool> (str_hash, str_equal);
    c[name] = on;
    return c;
}

void repos_files () {
    // off and on again: what was commented out stays so
    var off = PageRepos.with_repos (PACMAN_TEXT, one_change ("mine", false));
    check ("repos: a repository turned off is commented out, all its settings", "#[mine]\n" in off
           && "\n#Server = https://new.example.org/$arch\n" in off, off);
    var again = PageRepos.with_repos (off, one_change ("mine", true));
    check ("repos: off and on again gives back the same file, an old Server and SigLevel still commented out",
           again == PACMAN_TEXT, again);
    check ("repos: one as Arch ships it, commented out, comes on whole",
           "\n[multilib]\nInclude = /m\n" in PageRepos.with_repos (PACMAN_TEXT, one_change ("multilib", true)));

    var bin = Path.build_filename (WORLD, "bin");
    var dir = Path.build_filename (WORLD, "pacman");
    var conf = Path.build_filename (dir, "pacman.conf");
    write (Path.build_filename (dir, "db/sync/core.db"), "");
    write (Path.build_filename (dir, "db/sync/mine.db"), "");
    DirUtils.create_with_parents (Path.build_filename (dir, "db/local"), 0755);
    stand_in (bin, "pacman-conf", "grep -a '^\\[' \"$2\" | tr -d '[]' | grep -vx options");
    stand_in (bin, "pacman", "w=kurulu; [ \"$LC_ALL\" = C.UTF-8 ] && w=installed\n"
              + "echo \"$2 one 1.0-1 [$w]\"; echo \"$2 two 1.0-1\"");
    PageRepos.PACMAN_CONF_ = conf;
    PageRepos.PACMAN_DB_ = Path.build_filename (dir, "db");
    live_popups (true);
    try {
        // a comment that isn't UTF-8 (0xe9, an é in Latin-1), kept byte for byte
        uint8[] bytes = ("# caf" + "\x01" + "\n" + PACMAN_TEXT).data;
        bytes[5] = 0xe9;
        FileUtils.set_data (conf + ".kept", bytes);   // and a link to where it's kept
        FileUtils.symlink (conf + ".kept", conf);
        var d = PageRepos.repos_get ();
        var core = Drawers.items (d, "repos")[0];
        check ("repos: installed packages are counted in any language", "1 of 2 installed" in PageRepos.repo_about (core),
               PageRepos.repo_about (core));
        var told = "";
        var closed = false;
        PageRepos.repo_change (d, "mine", false, () => closed = true, (text, at) => told = text);
        wait_until (() => closed, 5);
        uint8[] now;
        FileUtils.get_data (conf, out now);
        check ("repos: a pacman.conf with a comment that isn't UTF-8 can be changed, that comment as it was",
               now.length > 5 && now[5] == 0xe9 && "\n#[mine]\n" in (string) now,
               told + " " + file_text (WORLD + "/popup.out").make_valid ());
        check ("repos: …and a pacman.conf that's a link stays one", FileUtils.test (conf, FileTest.IS_SYMLINK));
        FileUtils.unlink (conf);
        check ("repos: the pop-up shows the change before it's made, and what it leaves without updates",
               "-[mine]" in file_text (WORLD + "/popup.out").make_valid ()
               && "1 installed package came from mine (one)" in file_text (WORLD + "/popup.out").make_valid (),
               file_text (WORLD + "/popup.out").make_valid ());

        // changed by something else once the page was read: nothing is lost
        FileUtils.set_contents (conf, PACMAN_TEXT);
        d = PageRepos.repos_get ();
        FileUtils.set_contents (conf, PACMAN_TEXT + "# yours\n");
        closed = false;
        PageRepos.repo_change (d, "mine", false, () => closed = true, (text, at) => told = text);
        wait_until (() => closed, 5);
        check ("repos: a pacman.conf changed meanwhile is left as it is", file_text (conf) == PACMAN_TEXT + "# yours\n",
               file_text (conf));

        // the window closed before the password: no folder left behind
        FileUtils.set_contents (conf, PACMAN_TEXT);
        d = PageRepos.repos_get ();
        live_popups (false);
        closed = false;
        PageRepos.repo_change (d, "mine", false, () => closed = true, (text, at) => told = text);
        wait_until (() => closed, 5);
        string[] left = {};
        var run = Dir.open (PageRepos.RUNTIME ());
        string? n;
        while ((n = run.read_name ()) != null)
            if (n.has_prefix ("rice-pacman-"))
                left += n;
        check ("repos: a pop-up closed without an answer leaves nothing behind", left.length == 0 && file_text (conf) == PACMAN_TEXT,
               joined (left));

        // an order pacman can't use, and one that isn't there: in words, naming the control
        PageRepos.repo_change (d, "core-testing", true, () => {}, (text, at) => told = text != "" ? text : told);
        check ("repos: a repository that isn't in pacman.conf: what to do, with the control's name",
               told == "pacman.conf has no core-testing and extra-testing to turn on. Add them with Edit on the pacman.conf row.", told);
        FileUtils.set_contents (conf, PACMAN_TEXT + "#[core-testing]\n#Include = /m\n#[extra-testing]\n#Include = /m\n");
        d = PageRepos.repos_get ();
        PageRepos.repo_change (d, "core-testing", true, () => {}, (text, at) => told = text != "" ? text : told);
        check ("repos: …and one in the wrong place", told == "core-testing has to come before core in pacman.conf, or pacman "
               + "never uses it. Move it with Edit on the pacman.conf row.", told);

        // Edit: sudoedit that didn't get to it isn't "fine"
        live_popups (true);
        stand_in (bin, "sudoedit", "echo 'sudo: 3 incorrect password attempts' >&2; exit 1");
        closed = false;
        PageRepos.edit_as_root (conf, () => closed = true);
        wait_until (() => closed, 5);
        var said = file_text (WORLD + "/popup.out");
        check ("repos: an edit that failed says so, not that pacman reads it fine", "3 incorrect" in said
               && "Nothing was saved" in said && !("reads it fine" in said), said);
        stand_in (bin, "sudoedit");
        closed = false;
        PageRepos.edit_as_root (conf, () => closed = true);
        wait_until (() => closed, 5);
        said = file_text (WORLD + "/popup.out");
        check ("repos: …and one that went well does", "pacman reads it fine." in said, said);
    } catch (GLib.Error e) {
        check ("repos: the test's pacman.conf", false, e.message);
    }
    live_popups (false);
    stand_in (bin, "sudoedit");
    PageRepos.PACMAN_CONF_ = null;
    PageRepos.PACMAN_DB_ = null;
    FileUtils.unlink (Path.build_filename (bin, "pacman-conf"));
    FileUtils.unlink (Path.build_filename (bin, "pacman"));
}

/* A network by cable, a paired device, and Rescan. */
void network_words () {
    if (!check_ok ("Wi-Fi: nmcli is a stand-in here (never your network)", only_stand_ins ({"nmcli"})))
        return;
    string[] titles = {};
    Gtk.Widget page = Panel.vbox ({});
    foreach (var name in new string[] {"Office", ""}) {
        page = PageNetwork.wifi_build (data ("{\"active\": [\"eth9\", \"ethernet\", \"connected\", \"%s\"], \"eth\": true, \"radio\": false}".printf (name)));
        foreach (var w in walk (page))
            if (w is Gtk.Label && w.has_css_class ("rtitle")) {
                titles += ((Gtk.Label) w).get_label ();
                break;
            }
    }
    check ("Wi-Fi: a network by cable is told by its name, or Wired", joined (titles) == "[Office, Wired]", joined (titles));
    check ("Wi-Fi: no Rescan while Wi-Fi is off: it couldn't look", any_button (page, "\xf3\xb0\x91\x90  Rescan") == null);
    page = PageNetwork.wifi_build (data ("{\"active\": [\"eth9\", \"ethernet\", \"connected\", \"\"], \"eth\": true, \"radio\": true, \"nets\": [], \"known\": [], \"saved\": {}}"));
    var page_live = Panel.live;
    Panel.live = counting_live ();
    var looked = refreshed ();
    any_button (page, "\xf3\xb0\x91\x90  Rescan").clicked ();
    check ("Wi-Fi: Rescan looks for networks, and the page again after it", wait_until (() =>
           count_calls ("nmcli dev wifi rescan") == 1 && refreshed () > looked, 10), joined (calls ()));
    Panel.live = page_live;

    // over Wi-Fi: the network in use, one saved under another name, an open one; then none, and an error
    page = PageNetwork.wifi_build (data ("{\"active\": [\"wlan9\", \"wifi\", \"connected\", \"Home\"], \"radio\": true, \"nets\": ["
        + "[\"no\", \"Cafe\", \"40\", \"2412 MHz\", \"1\", \"54 Mbit/s\", \"--\"], "
        + "[\"yes\", \"Home\", \"80\", \"5180 MHz\", \"36\", \"540 Mbit/s\", \"WPA2\"], "
        + "[\"no\", \"Park\", \"30\", \"2412 MHz\", \"1\", \"54 Mbit/s\", \"\"]], "
        + "\"known\": [\"Cafe\"], \"saved\": {\"Cafe\": \"Cafe 2\"}}"));
    var said = texts (page);
    check ("Wi-Fi: the network in use, with its band, signal and speed", "Home\nWi-Fi · 5 GHz · 80% · 540 Mbit/s" in said, said);
    check ("Wi-Fi: each network says whether it's saved, and secured or open", "Cafe\nSaved · open · 40%" in said
           && "Home\nConnected · secured · 80%" in said && "Park\nOpen · 30%" in said && !("No networks found" in said), said);
    any_button (any_row (page, "Cafe"), "Connect").clicked ();
    check ("Wi-Fi: Connect takes a saved network by the name it's saved under",
           wait_until (() => count_calls ("nmcli connection up id Cafe 2") == 1, 5), joined (calls ()));
    page = PageNetwork.wifi_build (data ("{\"radio\": true, \"error\": \"it broke\"}"));
    said = texts (page);
    check ("Wi-Fi: no networks, and what went wrong, in words", "No networks found" in said && "it broke" in said, said);
    var vpn = texts (PageNetwork.wifi_build (data ("{\"radio\": true, \"vpn_profiles\": [\"Work\"]}")));
    check ("Wi-Fi: the VPN group is there with a VPN to turn on, not without", "vpn" in vpn.down () && "Work" in vpn
           && !("vpn" in said.down ()), said + " / " + vpn);
    // a switch whose command is under way shows what was asked, whatever was read meanwhile
    var asked = PageNetwork.wifi_build (data ("{\"radio\": false, \"pending\": {\"\\nradio\": \"on\", \"Work\": \"Connecting…\"}, "
        + "\"vpn_profiles\": [\"Work\"]}"));   // Netpanel.RADIO, as JSON
    string places = "";
    foreach (var w in walk (asked))
        if (w is Gtk.Switch)
            places += ((Gtk.Switch) w).active ? "on " : "off ";
    foreach (var w in walk (PageNetwork.bt_build (data ("{\"adapter\": true, \"powered\": true, \"alias\": \"test\", \"devices\": [], "
                                                        + "\"pending\": {\"adapter\": \"off\"}}"))))
        if (w is Gtk.Switch)
            places += ((Gtk.Switch) w).active ? "on " : "off ";
    check ("Wi-Fi, a VPN and Bluetooth: a switch stays where it was put while that's under way", places == "on on off ", places);
    Gtk.Label? long_one = null;
    foreach (var w in walk (PageNetwork.wifi_build (data ("{\"radio\": true, \"error\": \"%s\"}".printf (string.nfill (90, 'x'))))))
        if (w is Gtk.Label && w.has_css_class ("bad"))
            long_one = (Gtk.Label) w;
    check ("…and what went wrong wraps, also in one long word", long_one != null && long_one.wrap && long_one.wrap_mode == Pango.WrapMode.WORD_CHAR);
    var paired = PageNetwork.bt_build (data ("{\"adapter\": true, \"powered\": true, \"alias\": \"test\", \"devices\": "
        + "[{\"mac\": \"AA:BB:CC:DD:EE:01\", \"name\": \"Test Headphones\", \"kind\": \"headphones\", \"icon\": \"x\", \"connected\": true}]}"));
    check ("Bluetooth: a paired device is listed", "Connected · headphones" in texts (any_row (paired, "Test Headphones"))
           && !("No paired devices" in texts (paired)), texts (paired));
    var alone = PageNetwork.bt_build (data ("{\"adapter\": true, \"powered\": true, \"alias\": \"test\", \"devices\": []}"));
    check ("Bluetooth: …and with none, the page says so", "No paired devices" in texts (alone), texts (alone));
}

/* Which pointers Hyprland has: one that's a touchpad, or none when it doesn't answer. */
void touchpad_found () {
    var ctl = Path.build_filename (WORLD, "bin/hyprctl");
    var before = file_text (ctl);
    string[] got = {};
    foreach (var answer in new string[] {"{\"mice\": [{\"name\": \"a-mouse\"}, {\"name\": \"some-touchpad\"}]}",
                                         "{\"mice\": [{\"name\": \"a-mouse\"}]}", "Couldn't connect", ""}) {
        stand_in (Path.get_dirname (ctl), "hyprctl", "echo \"%s\"".printf (answer.replace ("\"", "\\\"")));
        got += PageInputDevices.has_touchpad ().to_string ();
    }
    write (ctl, before, 0755);
    check ("input: a touchpad is there when Hyprland lists one", joined (got) == "[true, false, false, false]", joined (got));
}

/* The main display's choices and the screens remembered, each once. */
void displays_listed () {
    var set = "{\"mode\": \"1920x1080@60.00\", \"scale\": \"1\", \"vrr\": false, \"profile\": \"\"}";
    var d = data (("{\"mons\": [{\"kind\": \"External\", \"name\": \"DP-9\", \"key\": \"desc:Here\", \"desc\": \"Here\", \"disabled\": true}], "
                   + "\"saved\": {\"desc:Here\": %s, \"desc:Away\": %s, \"desc:Far\": %s}, \"displays\": {\"main\": \"desc:Away\"}}")
                  .printf (set, set, set));
    var dd = (Gtk.DropDown) any_control (PageDisplays.displays_overview (d), "Main display", typeof (Gtk.DropDown));
    check ("displays: the main one is any screen, or one of those known, each once",
           joined (dropdown_items (dd)) == "[Any screen, Here, Away, Far]" && dropdown_picked (dd) == "Away", joined (dropdown_items (dd)));
    string[] titles = {};
    foreach (var w in walk (PageDisplays.remembered_displays (d)))
        if (w is Gtk.Label && w.has_css_class ("rtitle"))
            titles += ((Gtk.Label) w).get_label ();
    check ("displays: one that isn't plugged in is remembered, no other", joined (titles) == "[Away, Far]", joined (titles));
    string[] mons = {};
    foreach (var name in new string[] {"Here", "New"})
        mons += ("{\"kind\": \"External\", \"name\": \"DP-9\", \"key\": \"desc:%s\", \"desc\": \"%s\", \"disabled\": false, "
                 + "\"res\": [\"1920\", \"1080\"], \"hz\": 60, \"scale\": 1}").printf (name, name);
    var both = PageDisplays.displays_overview (data ("{\"mons\": [%s], \"saved\": {\"desc:Here\": %s}, \"displays\": {}}".printf (
        string.joinv (", ", mons), set)));
    check ("displays: a new screen says it isn't set up yet, one that is doesn't",
           texts (any_row (both, "New")).has_suffix (" · not set up yet") && !("not set up yet" in texts (any_row (both, "Here"))),
           texts (both));
}

void repos_words () {
    var from = "";
    string[] listed = {};
    foreach (var s in Common.elements (PageRepos.pacman_sections ("#[custom]\n#SigLevel = Optional TrustAll\n#Server = file:///home/custompkgs\n\n"
                                                                   + "#[own]\n#Server = https://example.org/custompkgs/$arch\n")))
        listed += Drawers.text (s, "name");
    check ("repos: pacman.conf's example isn't a repository, and one of yours with that folder in its address is", joined (listed) == "[own]",
           joined (listed));
    foreach (var s in Common.elements (PageRepos.pacman_sections (PACMAN_TEXT)))
        if (Drawers.text (s, "name") == "mine")
            from = PageRepos.repo_source (s);
    check ("repos: where one comes from is read from pacman.conf", from == "Not from Arch · new.example.org", from);
    var mine = data ("{\"name\": \"mine\", \"on\": true, \"keys\": {\"Server\": [\"https://A.example.org/x\", \"https://a.example.org/y\", "
                     + "\"https://b.example.org/x\"], \"SigLevel\": [\"Optional TrustAll\"]}}");
    var said = PageRepos.repo_source (mine);
    check ("repos: where one that isn't Arch's comes from, each place once",
           said == "Not from Arch · a.example.org · b.example.org · unsigned packages accepted", said);
    string[] notes = {};
    foreach (var list in new string[] {"", "\"one\"", "\"one\", \"two\""}) {
        var secs = new HashTable<string, Json.Node> (str_hash, str_equal);
        secs["mine"] = data ("{\"name\": \"mine\", \"counts\": [9, [%s]]}".printf (list));
        notes += joined (PageRepos.change_notes (secs, {}, {"mine"}));
    }
    check ("repos: turned off, what came from it is told, and nothing when nothing did", !("installed" in notes[0])
           && "1 installed package came from mine (one). While it's off, it gets no updates." in notes[1]
           && "2 installed packages came from mine (one, two). While it's off, they get no updates." in notes[2], joined (notes));
    string[] looks = {};
    foreach (var s in new string[] {"core true", "core-testing true", "mine true", "core false"}) {
        string color;
        var glyph = PageRepos.repo_icon (data ("{\"name\": \"%s\", \"on\": %s}".printf (s.split (" ")[0], s.split (" ")[1])), out color);
        looks += (glyph == PageRepos.REPO_ICON ? "arch" : glyph == PageRepos.TESTING_ICON ? "testing" : "other")
                 + (color == Theme.COLORS["teal"] ? " teal" : color == Theme.COLORS["yellow"] ? " yellow"
                    : color == Theme.COLORS["muted"] ? " muted" : " " + color);
    }
    check ("repos: Arch's own look sound, its testing ones and others' worth a look",
           joined (looks) == "[arch teal, testing yellow, other yellow, arch muted]", joined (looks));
}

/* Which of ClamAV's two services runs, each on its own switch. */
void antivirus_services () {
    var bin = Path.build_filename (WORLD, "bin");
    var systemctl = file_text (bin + "/systemctl");
    if (!check_ok ("security: systemctl and clamscan are stand-ins here (never your services)", only_stand_ins ({"systemctl", "clamscan"})))
        return;
    PageSecurity.CLAMAV_DB_ = Path.build_filename (WORLD, "clamav");
    // the newest file's time is when the signatures were updated
    var newest = new DateTime.local (2040, 1, 2, 3, 4, 5).to_unix ();
    try {
        File.new_for_path (Path.build_filename (WORLD, "clamav/main.cvd"))
            .set_attribute_uint64 (FileAttribute.TIME_MODIFIED, newest, FileQueryInfoFlags.NONE);
    } catch (GLib.Error e) {
        check ("security: the test's own signatures", false, e.message);
    }
    double updated = 0;
    string[] got = {};
    foreach (var unit in new string[] {PageSecurity.CLAMD, PageSecurity.FRESHCLAM}) {
        stand_in (bin, "systemctl", "[ \"$1 $2\" = 'is-active %s' ] && echo active || echo inactive".printf (unit));
        try {
            var d = PageSecurity.antivirus_get ();
            got += "%s %s".printf (Drawers.flag (d, "clamd").to_string (), Drawers.flag (d, "freshclam").to_string ());
            updated = Drawers.num (Drawers.at (d, "updated"));
        } catch (GLib.Error e) {
            got += e.message;
        }
    }
    write (bin + "/systemctl", systemctl, 0755);
    PageSecurity.CLAMAV_DB_ = null;
    check ("security: the signatures are as old as their newest file", updated == newest, "%.0f, %.0f".printf (updated, (double) newest));
    check ("security: the scanner's service and the updates' are told apart", joined (got) == "[true false, false true]", joined (got));
}

/* The theme maker's picture shows every colour a theme's levels of text and surfaces have. */
void theme_preview () {
    HashTable<string, string> roles;
    try {
        roles = Themekit.derive (Themekit.seeds_of (PageThememaker.theme_colors (Core.text (lead_now (), "theme"))));
    } catch (Themekit.KeyError e) {
        check ("theme maker: the theme in use has every colour", false, e.message);
        return;
    }
    var before = preview_of (roles);
    string[] unseen = {};
    foreach (var name in new string[] {"bright", "fg", "subtle", "comment", "muted", "base", "header", "field", "hover", "selection",
                                       "border", "border_hi", "accent", "red", "green", "yellow", "magenta", "teal"}) {
        var was = roles[name];
        roles[name] = "#" + "fe01fd";
        if (preview_of (roles) == before)
            unseen += name;
        roles[name] = was;
    }
    check ("theme maker: the preview's button is accent, and its search field has a hint in the faint text's colour",
           shows (roles, "accent", 22, 194, 4, 4) && shows (roles, "muted", 118, 194, 80, 22));
    check ("theme maker: the preview's selected and hovered rows have their words", shows (roles, "fg", 26, 134, 90, 18)
           && shows (roles, "fg", 26, 164, 90, 18));
    check ("theme maker: the preview shows each colour", unseen.length == 0 && preview_of (roles) == before, joined (unseen));
}

/* Whether the picture changes there with that colour. */
bool shows (HashTable<string, string> roles, string name, int x, int y, int w, int h) {
    var was = roles[name];
    Bytes[] seen = {};
    for (var i = 0; i < 2; i++) {
        var picture = new Cairo.ImageSurface (Cairo.Format.ARGB32, 520, 250);
        PageThememaker.draw_preview (roles, new Cairo.Context (picture), 520, 250, "Sans");
        picture.flush ();
        var part = new ByteArray ();
        unowned uint8[] all = picture.get_data ();
        all.length = picture.get_stride () * 250;
        for (var row = y; row < y + h; row++)
            part.append (all[row * picture.get_stride () + x * 4 : row * picture.get_stride () + (x + w) * 4]);
        seen += new Bytes (part.steal ());
        roles[name] = "#" + "fe01fd";
    }
    roles[name] = was;
    return seen[0].compare (seen[1]) != 0;
}

string preview_of (HashTable<string, string> roles) {
    var picture = new Cairo.ImageSurface (Cairo.Format.ARGB32, 520, 250);
    PageThememaker.draw_preview (roles, new Cairo.Context (picture), 520, 250, "Sans");
    var path = Path.build_filename (WORLD, "preview.png");
    picture.write_to_png (path);
    return sha (path) ?? "None";
}

/* The firewall's part of the page: on or off, incoming refused or not (ufw's words), and
 * the rules in user.rules. */
int firewall_redrawn = 0;

Gtk.Widget firewall_view (bool on, Json.Node[] rules, PageSecurity.Gone gone) {
    var d = new Json.Object ();
    d.set_boolean_member ("installed", true);
    d.set_boolean_member ("on", on);
    d.set_boolean_member ("ipv6", false);
    d.set_string_member ("incoming", "deny");
    d.set_string_member ("outgoing", "allow");
    d.set_string_member ("logging", "low");
    var a = new Json.Array ();
    foreach (var r in rules)
        a.add_element (r);
    d.set_array_member ("rules", a);
    return PageSecurity.firewall_build (Drawers.node_of (d), () => firewall_redrawn++, gone);
}

/* The command Remove runs at one click for the only rule in user.rules, whose line this is;
 * its subtitle; and the command its Undo runs once the rule is gone. */
string removed_with (string tuple, out string sub, out string back) {
    var file = Path.build_filename (WORLD, "ufw/user.rules");
    write (file, "### tuple ### " + tuple + "\n");
    PageSecurity.UFW_DIR_ = Path.build_filename (WORLD, "ufw");
    var rules = PageSecurity.ufw_rules ();
    PageSecurity.ufw_rule_text (rules[0], out sub);
    var gone = new PageSecurity.Gone ();
    var view = firewall_view (true, rules, gone);
    var before = popups ();
    any_button (view, "Remove").clicked ();
    write (file, "");   // as ufw leaves it; read again once the pop-up has closed
    var ran = sudo_line (before);
    wait_until (() => gone.at >= 0, 5);
    before = popups ();
    back = gone.line.undo () ? sudo_line (before) : "no Undo";
    PageSecurity.UFW_DIR_ = null;
    return ran;
}

/* A rule for what comes from one port isn't one for everything. */
void firewall_from_port () {
    write (Path.build_filename (WORLD, "ufw/user.rules"), "### tuple ### allow udp any 0.0.0.0/0 5353 0.0.0.0/0 in\n");
    PageSecurity.UFW_DIR_ = Path.build_filename (WORLD, "ufw");
    var rules = PageSecurity.ufw_rules ();
    PageSecurity.UFW_DIR_ = null;
    string sub = "";
    var words = rules.length > 0 ? PageSecurity.ufw_rule_text (rules[0], out sub) : "none";
    check ("security: a rule for what comes from one port names it", "from port 5353" in words, words + " / " + sub);
}

/* What the firewall's switch and dropdowns run. */
void firewall_settings () {
    foreach (var on in new bool[] {false, true}) {
        var sw = (Gtk.Switch?) any_control (firewall_view (on, {}, new PageSecurity.Gone ()), "Firewall", typeof (Gtk.Switch));
        var before = popups ();
        if (sw != null)
            sw.active = !on;
        var ran = sudo_line (before);
        check ("security: the firewall's switch turns it " + (on ? "off" : "on"),
               ran == (on ? "sudo ufw disable" : "sudo ufw --force enable && sudo systemctl enable --now ufw.service"), ran);
    }
    string[,] picks = {{"Incoming connections", "Refused", "sudo ufw default reject incoming"},
                       {"Outgoing connections", "Blocked", "sudo ufw default deny outgoing"},
                       {"Logging", "High", "sudo ufw logging high"}};
    for (var i = 0; i < picks.length[0]; i++) {
        var view = firewall_view (true, {}, new PageSecurity.Gone ());
        var dd = (Gtk.DropDown?) any_control (view, picks[i, 0], typeof (Gtk.DropDown));
        var before = popups ();
        if (dd != null)
            dd.selected = index_of (dropdown_items (dd), picks[i, 1]);
        var ran = sudo_line (before);
        check ("security: %s, %s, in ufw's words".printf (picks[i, 0], picks[i, 1]), ran == picks[i, 2], ran);
    }
}

/* A port typed, and Enter. */
void firewall_port () {
    var group = PageSecurity.allow_port_group (() => {}, () => {});
    var port = field_with (group, "22 or 6000:6007");
    var before = popups ();
    port.set_text ("65536");
    Signal.emit_by_name (port, "activate");
    var said = texts (group);
    port.set_text ("22");
    Signal.emit_by_name (port, "activate");
    var ran = sudo_line (before);
    check ("security: a port that can't be says what one is, and only one that can is allowed",
           "A port is a number from 1 to 65535" in said && popups () == before + 1
           && ran == "sudo ufw allow from any to any port 22 proto tcp", said + " / " + ran);
}

/* On when ufw's settings and its service both say so, and the network it can be narrowed to. */
void firewall_state () {
    var bin = Path.build_filename (WORLD, "bin");
    var systemctl = file_text (bin + "/systemctl");
    if (!check_ok ("security: systemctl is a stand-in here (never your services)", only_stand_ins ({"systemctl"})))
        return;
    PageSecurity.UFW_DIR_ = Path.build_filename (WORLD, "ufw");
    string[] on = {};
    foreach (var s in new string[] {"yes active", "yes inactive", "no active"}) {
        write (Path.build_filename (WORLD, "ufw/ufw.conf"), "ENABLED=%s\nLOGLEVEL=low\n".printf (s.split (" ")[0]));
        stand_in (bin, "systemctl", "echo " + s.split (" ")[1]);
        try {
            on += Drawers.flag (PageSecurity.firewall_get (), "on").to_string ();
        } catch (GLib.Error e) {
            on += e.message;
        }
    }
    PageSecurity.UFW_DIR_ = null;
    write (bin + "/systemctl", systemctl, 0755);
    check ("security: the firewall is on when it's set to be and it runs", joined (on) == "[true, false, false]", joined (on));

    stand_in (bin, "ip", "echo '7: vpn9    inet 10.9.0.2/32 scope global vpn9'\n"
              + "echo '2: eth9    inet 192.168.37.5/20 brd 192.168.47.255 scope global eth9'");
    var net = PageSecurity.local_network () ?? "None";
    FileUtils.unlink (bin + "/ip");
    check ("security: your local network is the cable's or the Wi-Fi's, not a VPN's", net == "192.168.32.0/20", net);

    string[] words = {};
    foreach (var hex in new string[] {"6869", "68 69", "ff69", "680069", "686", "zz"})
        words += "“%s”".printf (PageSecurity.from_hex (hex));
    check ("security: a rule's comment is the text ufw wrote, or none when it isn't text",
           joined (words) == "[“hi”, “hi”, “”, “”, “”, “”]", joined (words).make_valid ());
}

/* What ufw's own parser takes (checked against ufw 0.36.2's parse_command, 2026-12-22): route
 * before delete, in on and out on, and no direction without an interface. */
void firewall_rules () {
    // the pop-ups only note what they're given; and should one run it, these are stand-ins too
    var bin = Path.build_filename (WORLD, "bin") + "/";
    live_popups (false);
    if (!check_ok ("security: sudo and ufw are stand-ins here (never your firewall)",
                   (Environment.find_program_in_path ("sudo") ?? "").has_prefix (bin)
                   && (Environment.find_program_in_path ("ufw") ?? "").has_prefix (bin)
                   && Core.POPUP ().has_prefix (TREE + "/")))
        return;
    firewall_settings ();
    firewall_from_port ();
    firewall_port ();
    firewall_state ();
    // the rule in user.rules, what Remove runs, its words, what Undo runs
    string[,] rules = {
        {"allow tcp 22 0.0.0.0/0 any 0.0.0.0/0 in", "sudo ufw delete allow in proto tcp from any to any port 22", "Incoming from anywhere",
         "sudo ufw allow in proto tcp from any to any port 22"},
        {"allow_log any any 0.0.0.0/0 any 10.0.0.0/8 in_eth0 comment=6869", "sudo ufw delete allow in on eth0 log from 10.0.0.0/8 to any",
         "Incoming from 10.0.0.0/8 on eth0 · hi", "sudo ufw allow in on eth0 log from 10.0.0.0/8 to any comment hi"},
        {"allow any 80 0.0.0.0/0 any 0.0.0.0/0 Nginx%20Full - in", "sudo ufw delete allow in from any to any app 'Nginx Full'",
         "Incoming from anywhere", "sudo ufw allow in from any to any app 'Nginx Full'"},
        {"route:allow tcp 80 0.0.0.0/0 any 0.0.0.0/0 in_eth0!out_eth1",
         "sudo ufw route delete allow in on eth0 out on eth1 proto tcp from any to any port 80",
         "Routed from anywhere in on eth0 out on eth1",
         "sudo ufw route allow in on eth0 out on eth1 proto tcp from any to any port 80"},
        {"route:deny any any 0.0.0.0/0 any 0.0.0.0/0 out_br_0", "sudo ufw route delete deny out on br_0 from any to any",
         "Routed from anywhere out on br_0", "sudo ufw route deny out on br_0 from any to any"},
        {"route:allow any 22 0.0.0.0/0 any 0.0.0.0/0 in", "sudo ufw route delete allow from any to any port 22", "Routed from anywhere",
         "sudo ufw route allow from any to any port 22"}
    };
    for (var i = 0; i < rules.length[0]; i++) {
        string sub, back;
        var ran = removed_with (rules[i, 0], out sub, out back);
        check ("security: Remove names the rule as ufw takes it: " + rules[i, 0], ran == rules[i, 1], ran);
        check ("security: …its words", sub == rules[i, 2], sub);
        check ("security: …and Undo puts it back as it was", back == rules[i, 3], back);
    }
    write (Path.build_filename (WORLD, "ufw/user.rules"), "### tuple ### route:allow any any 0.0.0.0/0 any 0.0.0.0/0 in_eth0\n"
           + "### tuple ### route:deny any any 0.0.0.0/0 any 0.0.0.0/0 out_eth1\n");
    PageSecurity.UFW_DIR_ = Path.build_filename (WORLD, "ufw");
    var two = PageSecurity.ufw_rules ();
    PageSecurity.UFW_DIR_ = null;
    check ("security: a routed rule another one follows can't: their order matters, in or out",
           !PageSecurity.can_put_back (two[0], two, false) && PageSecurity.can_put_back (two[1], two, false));
    var first = any_button (firewall_view (true, two, new PageSecurity.Gone ()), "Remove");
    var before = popups ();
    first.clicked ();
    var once = sudo_line (before, 0.5);
    first.clicked ();
    var twice = sudo_line (before);
    check ("security: …so its Remove asks for a second click", once == "none"
           && twice == "sudo ufw route delete allow in on eth0 from any to any", once + " / " + twice);
}

/* An Undo whose password pop-up was closed, the words for "Allowed", and a folder that isn't here. */
void security_words () {
    var gone = new PageSecurity.Gone ();
    write (Path.build_filename (WORLD, "ufw/user.rules"), "### tuple ### allow tcp 22 0.0.0.0/0 any 0.0.0.0/0 in\n");
    PageSecurity.UFW_DIR_ = Path.build_filename (WORLD, "ufw");
    var rules = PageSecurity.ufw_rules ();
    var view = firewall_view (true, rules, gone);
    write (Path.build_filename (WORLD, "ufw/user.rules"), "");
    any_button (view, "Remove").clicked ();
    wait_until (() => gone.at >= 0, 5);
    var first = gone.at == 0;
    gone.line.undo ();
    var taken = gone.at < 0;
    check ("security: an Undo that didn't put the rule back is offered again", first && taken
           && wait_until (() => gone.at == 0, 5), "%s %s %d".printf (first.to_string (), taken.to_string (), gone.at));
    idle_for (0.2);
    var drawn = firewall_redrawn;
    write (Path.build_filename (WORLD, "ufw/user.rules"), "### tuple ### allow tcp 22 0.0.0.0/0 any 0.0.0.0/0 in\n");   // as ufw leaves it
    var again = gone.line.undo ();
    check ("security: …and once it's back, the page is read again, and nothing is offered", again
           && wait_until (() => firewall_redrawn > drawn, 5) && gone.at < 0, "%d %d".printf (firewall_redrawn - drawn, gone.at));
    gone.line.say ("Removed", false, () => null);
    gone.at = 0;
    var sw = (Gtk.Switch?) any_control (firewall_view (false, {}, gone), "Firewall", typeof (Gtk.Switch));
    var asked = popups ();
    if (sw != null)
        sw.active = true;
    sudo_line (asked);
    check ("security: turning the firewall on takes a removed rule's Undo away", gone.at < 0 && !gone.line.undo ());
    PageSecurity.UFW_DIR_ = null;
    var d = new Json.Object ();
    d.set_boolean_member ("installed", true);
    d.set_boolean_member ("on", true);
    d.set_string_member ("incoming", "allow");
    d.set_array_member ("rules", new Json.Array ());
    var said = texts (any_row (PageSecurity.firewall_build (Drawers.node_of (d), () => {}, new PageSecurity.Gone ()), "Firewall"));
    check ("security: with everything let in, the rules that count are the ones that block",
           "On: incoming connections are let in unless a rule blocks them" in said, said);
    var line = Ui.message (0);
    var before = popups ();
    PageSecurity.scan_chosen (File.new_for_uri ("sftp://phone.example/DCIM"), false, line);
    check ("security: a folder that isn't on this computer isn't scanned, and the page says so", popups () == before
           && line.lab.get_label ().has_prefix ("That folder isn't on this computer."), line.lab.get_label ());
}

/* Update now, while the service has freshclam's log: a second freshclam fails on that. */
void signatures_update () {
    foreach (var service in new bool[] {false, true}) {
        var d = new Json.Object ();
        d.set_boolean_member ("installed", true);
        d.set_boolean_member ("freshclam", service);
        var before = popups ();
        any_button (PageSecurity.antivirus_build (Drawers.node_of (d), () => {}), "Update now").clicked ();
        wait_until (() => popups () > before, 5);
        var ran = service ? "\nsudo systemctl restart clamav-freshclam.service\n" : "\nsudo freshclam\n";
        check ("security: Update now " + (service ? "wakes the service that updates by itself" : "runs freshclam"),
               ran in last_popup (), last_popup ());
    }
}

/* The signatures' age goes by the calendar, as About's last update does. */
void signatures_age () {
    string[] said = {};
    DateTime now = new DateTime.now_local ();
    do {   // again when midnight came in between
        now = new DateTime.now_local ();
        var last_night = new DateTime.local (now.get_year (), now.get_month (), now.get_day_of_month (), 0, 0, 0)
                             .add_seconds (-60);
        var d = new Json.Object ();
        d.set_boolean_member ("installed", true);
        d.set_double_member ("updated", (double) last_night.to_unix ());
        said = {};
        foreach (var w in walk (PageSecurity.antivirus_build (Drawers.node_of (d), () => {})))
            if (w is Gtk.Label)
                said += ((Gtk.Label) w).get_label ();
    } while (new DateTime.now_local ().get_day_of_month () != now.get_day_of_month ());
    check ("security: signatures from last night are yesterday's", "yesterday" in string.joinv ("\n", said).down (),
           string.joinv (" / ", said));
}

void no_adapter () {
    var d = new Json.Object ();
    d.set_boolean_member ("adapter", false);
    var empty = "";
    foreach (var w in walk (PageNetwork.bt_build (Drawers.node_of (d))))
        if (w is Gtk.Label && w.has_css_class ("empty"))
            empty = ((Gtk.Label) w).get_label ();
    check ("Bluetooth: no adapter is an empty state", empty == "No Bluetooth adapter", empty);
}

/* A desktop file's keys, as GLib (and so the drawer) reads them. */
void entries () {
    var e = PageLauncher.entry ("[Desktop Entry]\nComment=\nNoDisplay=true\nIcon =\nExec = a b \n[Desktop Action x]\nExec=c\n");
    check ("launcher: an empty value doesn't take the next line's", e["Comment"] == "" && e["NoDisplay"] == "true"
           && e["Icon"] == "" && e["Exec"] == "a b", "%s %s".printf (e["Comment"], e["Exec"]));
    var path = Path.build_filename (WORLD, "own.desktop");
    foreach (var head in new string[] {"[Desktop Entry]\n", "[Desktop Entry] \r\n"}) {
        write (path, head + "Type=Application\nName=Own\nExec=true\nNoDisplay=false\n");
        try {
            PageLauncher.set_own_shown (path, false);
            var app = new DesktopAppInfo.from_filename (path);
            check ("launcher: an entry that says NoDisplay=false itself is hidden from the drawer too",
                   app != null && app.get_nodisplay (), file_text (path));
            PageLauncher.set_own_shown (path, true);
            app = new DesktopAppInfo.from_filename (path);
            check ("launcher: …and shown again", app != null && !app.get_nodisplay (), file_text (path));
        } catch (GLib.Error err) {
            check ("launcher: an entry of yours is hidden", false, err.message);
        }
    }
}

/* apps.txt with a comment that isn't UTF-8: read and changed (in a program of its own: it
 * once stopped the one that read it). */
void odd_apps_txt () {
    var list = Applist.LIST ();
    try {
        uint8[] was;
        FileUtils.get_data (list, out was);
        uint8[] odd = "# caf\x01\none\ntwo\n".data;
        odd[5] = 0xe9;
        FileUtils.set_data (list, odd);
        var pid = Posix.fork ();
        if (pid == 0) {
            Posix.close (2);
            var ok = "one" in Applist.listed ();
            try {
                PageLauncher.set_listed ("one", false);
            } catch (GLib.Error e) {
                ok = false;
            }
            ok = ok && !("one" in Applist.listed ()) && "two" in Applist.listed ();
            Posix._exit (ok ? 0 : 1);
        }
        int status;
        Posix.waitpid (pid, out status, 0);
        check ("launcher: an apps.txt that isn't all UTF-8 is read and changed", Process.if_exited (status)
               && Process.exit_status (status) == 0, "status %d".printf (status));
        FileUtils.set_data (list, was);
    } catch (GLib.Error e) {
        check ("launcher: the test's apps.txt", false, e.message);
    }
}

/* The apps listed, those Search left or all. */
int searched (Gtk.Widget root, bool all) {
    var n = 0;
    foreach (var w in walk (root))
        if (w.get_data<string> ("search-text") != null && (all || w.visible))
            n++;
    return n;
}

void launcher_search (Window.Window win) {
    // an entry of yours that isn't in the drawer: one to search for
    var path = Path.build_filename (Applist.USER_APPS (), "test-away.desktop");
    write (path, "[Desktop Entry]\nType=Application\nName=Test Away\nExec=true\n");
    try {
        PageLauncher.set_own_shown (path, false);
    } catch (GLib.Error e) {
        check ("launcher: the test's own entry", false, e.message);
    }
    // a link, and an app without a command: nothing to start
    string[] odd = {Path.build_filename (Applist.USER_APPS (), "test-link.desktop"),
                    Path.build_filename (Applist.USER_APPS (), "test-nothing.desktop")};
    write (odd[0], "[Desktop Entry]\nType=Link\nName=Test Link\nExec=true\nURL=https://example.org\n");
    write (odd[1], "[Desktop Entry]\nType=Application\nName=Test Nothing\n");
    win.forget ("launcher");
    win.show_page ("launcher");
    filled (win);
    foreach (var p in odd)
        FileUtils.unlink (p);
    Gtk.SearchEntry? search = null;
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.SearchEntry)
            search = (Gtk.SearchEntry) w;
    var all = searched (page_of (win), true);
    if (!check_ok ("launcher: the apps not in the drawer, and Search", search != null
                   && row_titled (page_of (win), "Test Away") != null && searched (page_of (win), false) == all, all.to_string ()))
        return;
    search.set_text ("no app has this name");
    wait_until (() => row_titled (page_of (win), "Test Away") == null, 5);
    foreach (var name in new string[] {"Test Link", "Test Nothing"})
        check ("launcher: an entry that starts no app isn't listed: " + name, row_titled (page_of (win), name) == null);
    var kept = searched (page_of (win), false);   // the drawer's own, which Search leaves alone
    search.set_text (" test AWAY ");
    check ("launcher: Search leaves the apps that match, whatever the case", kept < all
           && wait_until (() => searched (page_of (win), false) == kept + 1, 5) && row_titled (page_of (win), "Test Away") != null,
           "%d of %d, %d kept".printf (searched (page_of (win), false), all, kept));
    search.set_text ("");
    check ("launcher: …and with nothing typed, all of them", wait_until (() => searched (page_of (win), false) == all, 5),
           "%d of %d".printf (searched (page_of (win), false), all));
    FileUtils.unlink (path);
    win.forget ("launcher");

    // your own file for an app of the system's, which hides it: the drawer takes yours
    string? id = null;
    foreach (var d in Applist.SYSTEM_DIRS ()) {
        try {
            var dir = Dir.open (d);
            for (var n = dir.read_name (); id == null && n != null; n = dir.read_name ())
                if (n.has_suffix (".desktop") && PageLauncher.scan_apps ().contains (n.substring (0, n.length - 8)))
                    id = n.substring (0, n.length - 8);
        } catch (GLib.Error e) {   // a folder that isn't there
        }
    }
    var over = Path.build_filename (Applist.USER_APPS (), (id ?? "none") + ".desktop");
    if (check_ok ("launcher: an app of the system's to hide", id != null && !FileUtils.test (over, FileTest.EXISTS), id)) {
        write (over, "[Desktop Entry]\nType=Application\nName=Mine\nExec=true\nNoDisplay=true\n");
        check ("launcher: an app your own file hides isn't listed", !PageLauncher.scan_apps ().contains (id));
        var listed = PageLauncher.scan_apps ();
        var whole = true;
        foreach (var each in listed.ids)
            whole = whole && listed[each] != null;
        check ("launcher: …nor does its name stay in the list without it", whole);
        FileUtils.unlink (over);
    }
    // an entry that's a link to your dotfiles stays one
    var real = Path.build_filename (WORLD, "dotfiles-entry");
    write (real, "[Desktop Entry]\nType=Application\nName=Linked\nExec=true\n");
    FileUtils.symlink (real, path);
    try {
        PageLauncher.set_own_shown (path, false);
    } catch (GLib.Error e) {
        check ("launcher: the linked entry", false, e.message);
    }
    check ("launcher: Remove writes through a link", FileUtils.test (path, FileTest.IS_SYMLINK) && "NoDisplay=true" in file_text (real),
           file_text (real));
    FileUtils.unlink (path);

    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    Core.save ("launcher", "sort", Core.str_value ("custom"));
    win.show_page ("launcher");
    filled (win);
    var downs = buttons (page_of (win), null, "Down");
    if (check_ok ("launcher: your own order has its arrows", downs.length > 3, downs.length.to_string ())) {
        string? moved = title_of (row_of (downs[0]));
        downs[0].clicked ();
        downs[0].clicked ();
        idle_for (0.4);
        filled (win);
        downs = buttons (page_of (win), null, "Down");
        check ("launcher: Down twice, faster than the page is drawn, is two places", title_of (row_of (downs[2])) == moved,
               "%s, wanted %s".printf (title_of (row_of (downs[2])) ?? "None", moved ?? "None"));
        var field = places (win)[0];
        write (lead, "broken = = 1\n");
        field.set_text ("3");
        Signal.emit_by_name (field, "activate");
        idle_for (0.4);   // the line comes with the list, built again
        check ("launcher: nothing is said to be moved when it couldn't be saved", !("  Moved " in lines_said (page_of (win))),
               lines_said (page_of (win)));
        write (lead, good);
    }
    write (lead, good);
    win.forget ("launcher");

    var list = Applist.LIST ();
    var was = file_text (list);
    write (list, "# yours\none\n\n\n");
    try {
        PageLauncher.set_listed ("two", true);
    } catch (GLib.Error e) {
        check ("launcher: the test's apps.txt again", false, e.message);
    }
    check ("launcher: an app added to apps.txt goes last, the rest as it was", file_text (list) == "# yours\none\ntwo\n", file_text (list));
    write (list, was);
}

/* The app drawer's shortcut is named on the Launcher page: a new one shows there too. */
void launcher_key (Window.Window win) {
    var lead = Path.build_filename (TREE, "rice.toml");
    var good = file_text (lead);
    win.show_page ("launcher");
    filled (win);
    win.show_page ("shortcuts");
    filled (win);
    string title = "";
    foreach (var s in Shortcuts.DESKTOP ())
        if (s.name == "app_drawer")
            title = s.desc.substring (s.desc.index_of ("|") + 1);
    capture (win, title);
    press (win, Gdk.Key.F9, Gdk.ModifierType.SUPER_MASK);
    wait_until (() => keys_of ("desktop", "app_drawer") == "Super + F9", 5);
    win.show_page ("launcher");
    filled (win);
    check ("shortcuts: the page that names a shortcut has its new keys", "(Super + F9)" in texts (page_of (win)),
           keys_of ("desktop", "app_drawer"));
    write (lead, good);
    foreach (var id in new string[] {"launcher", "shortcuts"})
        win.forget (id);
}

Gtk.Entry? field_with (Gtk.Widget root, string placeholder) {
    foreach (var w in walk (root))
        if (w is Gtk.Entry && ((Gtk.Entry) w).placeholder_text == placeholder)
            return (Gtk.Entry) w;
    return null;
}

/* Add your own: name and command typed, Enter. → what the page says */
string add_own (Window.Window win, string name, string cmd) {
    field_with (page_of (win), "Name").set_text (name);
    var c = field_with (page_of (win), "Command, e.g. kitty -e htop");
    c.set_text (cmd);
    Signal.emit_by_name (c, "activate");
    return lines_said (page_of (win));
}

void own_entries (Window.Window win) {
    win.show_page ("launcher");
    filled (win);
    var said = add_own (win, "Back slash", "echo a\\ b 50%");
    var app = new DesktopAppInfo.from_filename (Path.build_filename (Applist.USER_APPS (), "rice-custom-back-slash.desktop"));
    string[] argv = {};
    try {
        if (app != null)
            argv = Launch.command (app);
    } catch (GLib.Error e) {
    }
    check ("launcher: a command with a backslash and a % runs as it was typed", joined (argv) == "[echo, a b, 50%]",
           joined (argv) + " " + said);
    foreach (var cmd in new string[] {"echo \"open", "no-such-program-here x"}) {
        said = add_own (win, "Wont start", cmd);
        check ("launcher: a command the drawer couldn't show isn't added, and the line says why: " + cmd,
               !("Added" in said) && "add it again" in said
               && !FileUtils.test (Path.build_filename (Applist.USER_APPS (), "rice-custom-wont-start.desktop"), FileTest.EXISTS), said);
    }
    var first = add_own (win, "音楽", "true"), second = add_own (win, "映画", "true"), third = add_own (win, "映画", "true");
    check ("launcher: two names with no Latin letter are two entries", "Added 音楽" in first && "Added 映画" in second, second);
    check ("launcher: …and the same name twice isn't", "already an entry called “映画”" in third, third);
    foreach (var id in new string[] {"back-slash", "wont-start", "app", "app-2"})
        FileUtils.unlink (Path.build_filename (Applist.USER_APPS (), "rice-custom-%s.desktop".printf (id)));

    // a new home, without the folder yet
    var data_home = Environment.get_variable ("XDG_DATA_HOME");
    Environment.set_variable ("XDG_DATA_HOME", WORLD + "/new-home/share", true);
    said = add_own (win, "First one", "true");
    var made = FileUtils.test (Path.build_filename (WORLD, "new-home/share/applications/rice-custom-first-one.desktop"), FileTest.EXISTS);
    Environment.set_variable ("XDG_DATA_HOME", data_home, true);
    check ("launcher: the first entry of yours makes the folder they're in", made && "Added First one" in said, said);

    // a folder that can't be written (a file in its place): what happened, then what to do
    var data = Environment.get_variable ("XDG_DATA_HOME");
    write (WORLD + "/not-a-folder", "");
    Environment.set_variable ("XDG_DATA_HOME", WORLD + "/not-a-folder", true);
    said = add_own (win, "Nowhere", "true");
    Environment.set_variable ("XDG_DATA_HOME", data, true);
    check ("launcher: an entry that couldn't be saved says what to do", "Not saved: " in said && "Fix that, then try again." in said, said);
    // an entry of yours that went away meanwhile: its Remove says so in the sidebar
    win.forget ("launcher");
    win.show_page ("launcher");
    filled (win);
    var notes = Path.build_filename (Applist.USER_APPS (), "hyppuccin-notes.desktop");
    var row = row_titled (page_of (win), "Notes");
    if (check_ok ("launcher: an entry of yours to remove", row != null)) {
        FileUtils.rename (notes, notes + ".away");
        button (row, "Remove").clicked ();
        check ("launcher: a change that couldn't be saved says what to do",
               Core.applier.status.get_label ().has_suffix (". Fix that, then try again."), Core.applier.status.get_label ());
        FileUtils.rename (notes + ".away", notes);
    }
    win.forget ("launcher");
}

void your_name (Window.Window win) {
    var asks = "[terminal]\nvt = 1\n[default_session]\ncommand = \"tuigreet\"\nuser = \"greeter\"\n";
    check ("user: another user signs in automatically only when greetd's settings say so", PageUser.signing_in ("", "ann") == null
           && PageUser.signing_in (asks, "ann") == null
           && PageUser.signing_in (asks + "[initial_session]\nuser = \"bob\"\n", "ann") == "Another user signs in automatically"
           && PageUser.signing_in (asks + "[initial_session]\nuser = \"ann\"\n", "ann").has_prefix ("Automatically"));
    var before_account = (owned) PageUser.account;
    PageUser.account = () => {
        var a = Core.account ();
        a.pw_name = "ann";
        a.pw_gecos = "Ann,Room 1,555-1,";
        a.full_name = "Ann";
        a.face = WORLD + "/no-such-folder/.face";
        return a;
    };
    win.forget ("user");
    win.show_page ("user");
    filled (win);
    var name = field_with (page_of (win), "ann");
    check ("user: the full name, with the login under it", "Ann\nann" in texts (any_row (page_of (win), "Ann")),
           texts (any_row (page_of (win), "Ann")));
    var n = popups ();
    name.set_text (string.nfill (65, 'n'));
    Signal.emit_by_name (name, "activate");
    var long_said = lines_said (page_of (win));
    check ("user: a name that's too long says how long one can be", long_said == "[A name can be at most 64 characters long.]"
           && popups () == n, long_said);
    name.set_text (string.nfill (64, 'n'));
    Signal.emit_by_name (name, "activate");
    check ("user: …and one just as long as that is taken", string.nfill (64, 'n') in sudo_line (n) && popups () == n + 1, last_popup ());
    n = popups ();
    name.set_text ("Ann: Lee");
    Signal.emit_by_name (name, "activate");
    var wrong = lines_said (page_of (win));
    name.set_text ("Ann O'Lee");
    Signal.emit_by_name (name, "activate");
    check ("user: a name /etc/passwd can't hold says why, until one it can", "A name can't have : , or \\ in it." in wrong
           && popups () <= n + 1 && !("A name can't" in lines_said (page_of (win))), wrong + lines_said (page_of (win)));
    wait_until (() => popups () > n, 5);
    check ("user: a new name keeps the room and phones that follow it, quoted for the shell",
           "\nsudo usermod -c 'Ann O'\"'\"'Lee,Room 1,555-1,' ann\n" in last_popup (), last_popup ());
    PageUser.account = () => {   // a room, and no name yet
        var a = Core.account ();
        a.pw_name = "ann";
        a.pw_gecos = ",Room 1";
        a.full_name = "";
        a.face = WORLD + "/no-such-folder/.face";
        return a;
    };
    win.forget ("user");
    win.show_page ("user");
    filled (win);
    n = popups ();
    name = field_with (page_of (win), "ann");
    name.set_text ("Ann");
    Signal.emit_by_name (name, "activate");
    check ("user: a first name keeps the room after it too", sudo_line (n) == "sudo usermod -c 'Ann,Room 1' ann", last_popup ());
    PageUser.account = (owned) before_account;
    win.forget ("user");

    // the picture's folder can't be written: what happened, then what to do
    var home = Path.get_dirname (FACE);
    win.show_page ("user");
    filled (win);
    FileUtils.chmod (home, 0500);
    button (page_of (win), "Remove").clicked ();
    var said = lines_said (page_of (win));
    FileUtils.chmod (home, 0700);
    check ("user: a picture that couldn't be removed says what to do", "Not removed: " in said
           && "Fix that, then try again." in said && FileUtils.test (FACE, FileTest.EXISTS), said);
}

/* The picture chosen (the dialog's answer is the check's): what's kept, and what goes. */
string? picture = null;

void your_picture (Window.Window win) {
    PageUser.ask = (w, got) => got (picture);
    // three squares side by side: red, green, red
    var wide = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 60, 20);
    wide.fill ((uint32) 255 << 24 | 255);
    new Gdk.Pixbuf.subpixbuf (wide, 20, 0, 20, 20).fill ((uint32) 255 << 16 | 255);
    picture = Path.build_filename (WORLD, "wide.png");
    try {
        wide.save (picture, "png");
    } catch (GLib.Error e) {
        check ("user: the test's picture", false, e.message);
    }
    win.forget ("user");
    win.show_page ("user");
    filled (win);
    button (page_of (win), "Remove").clicked ();
    wait_until (() => undo_offered (page_of (win)), 5);
    var offered = undo_offered (page_of (win));
    check ("user: a picture that's gone has no Remove any more", button (page_of (win), "Remove") == null, texts (page_of (win)));
    button (page_of (win), "Choose…").clicked ();
    filled (win);
    string[] got = {};
    try {
        var face = new Gdk.Pixbuf.from_file (FACE);
        got += "%d×%d".printf (face.width, face.height);
        foreach (var x in new int[] {4, 128, 251}) {
            var at = 128 * face.rowstride + x * face.n_channels;
            unowned uint8[] px = face.get_pixels ();
            got += px[at] < 32 && px[at + 1] > 223 ? "green" : "%u %u".printf (px[at], px[at + 1]);
        }
    } catch (GLib.Error e) {
        got += e.message;
    }
    check ("user: the picture is the middle square of the one chosen, 256 px", joined (got) == "[256×256, green, green, green]", joined (got));
    check ("user: …and the removed one's Undo is gone", offered && !undo_offered (page_of (win)), lines_said (page_of (win)));

    var was = sha (FACE);
    picture = null;   // a file on a phone or a server
    button (page_of (win), "Choose…").clicked ();
    check ("user: a picture that isn't on this computer changes nothing, and the page says so", sha (FACE) == was
           && "That file isn't on this computer." in lines_said (page_of (win)), lines_said (page_of (win)));
    // a small file that holds a huge picture, a removed picture's Undo, and a ~/.face that can't be written
    var huge = new ByteArray ();   // 14,200 × 14,200, one bit each
    huge.append ("P4\n14200 14200\n".data);
    huge.append (new uint8[14200 / 8 * 14200]);
    picture = Path.build_filename (WORLD, "huge.pbm");
    try {
        FileUtils.set_data (picture, huge.data);
    } catch (FileError e) {
    }
    win.forget ("user");
    win.show_page ("user");
    filled (win);
    button (page_of (win), "Remove").clicked ();
    wait_until (() => undo_offered (page_of (win)), 5);
    button (page_of (win), "Choose…").clicked ();
    check ("user: a picture that couldn't be saved leaves the removed one's Undo", "Not saved: " in lines_said (page_of (win))
           && "larger than 200 megapixels" in lines_said (page_of (win)) && undo_offered (page_of (win)), lines_said (page_of (win)));
    var kept_at = Path.build_filename (WORLD, "my-face.png"), linked = Path.build_filename (WORLD, "linked-face");
    write (kept_at, "old");
    FileUtils.symlink (kept_at, linked);
    try {
        PageUser.write_face (linked, face_png ());
    } catch (GLib.Error e) {
    }
    check ("user: a picture that's a link: the new one takes the link's place, and your own picture stays", file_text (kept_at) == "old"
           && !FileUtils.test (linked, FileTest.IS_SYMLINK) && FileUtils.test (linked, FileTest.IS_REGULAR));
    var folder = Path.build_filename (WORLD, "a face that is a folder");
    DirUtils.create_with_parents (folder + "/x", 0755);
    var failed_ = false;
    try {
        PageUser.write_face (folder, face_png ());
    } catch (GLib.Error e) {
        failed_ = true;
    }
    check ("user: a picture that can't take its place leaves nothing behind", failed_
           && !FileUtils.test (Path.build_filename (WORLD, ".face.tmp"), FileTest.EXISTS));
    // its name's pop-up closes while another page is shown
    win.forget ("user");
    win.show_page ("user");
    filled (win);
    foreach (var w in walk (page_of (win)))
        if (w is Gtk.Entry) {
            var asked = popups ();
            ((Gtk.Entry) w).set_text ("Another Name");
            Signal.emit_by_name (w, "activate");
            win.show_page ("about");
            wait_until (() => popups () > asked, 3);
            break;
        }
    idle_for (0.3);
    check ("user: a new name asked for doesn't pull you back to its page", win.stack.visible_child_name == "about",
           win.stack.visible_child_name);
    PageUser.ask = null;
    try {
        FileUtils.set_data (FACE, face_png ());
    } catch (FileError e) {
        check ("user: the test's picture again", false, e.message);
    }
    win.forget ("user");
}

void default_apps_words (Window.Window win) {
    // mimeapps.list can't be read: a folder in its place
    var list = Path.build_filename (Environment.get_user_config_dir (), "mimeapps.list");
    var had = FileUtils.test (list, FileTest.EXISTS);
    win.forget ("defaults");
    win.show_page ("defaults");
    filled (win);
    var dd = (Gtk.DropDown?) control (page_of (win), "Folders", typeof (Gtk.DropDown));
    if (had)
        FileUtils.rename (list, list + ".away");
    DirUtils.create (list, 0755);
    dd.selected = dd.selected == index_of (dropdown_items (dd), "Files") ? 0 : index_of (dropdown_items (dd), "Files");
    var said = lines_said (page_of (win));
    DirUtils.remove (list);
    if (had)
        FileUtils.rename (list + ".away", list);
    check ("default apps: a pick that couldn't be saved says what to do", "Not saved: " in said
           && "Fix that, then try again." in said, said);
    // without xdg-user-dirs: a label of one to three words
    var path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", WORLD + "/bin", true);
    Gtk.Widget? page = null;
    try {
        page = PageDefaultApps.default_apps_page (win);
    } catch (GLib.Error e) {
    }
    Environment.set_variable ("PATH", path, true);
    check ("default apps: without xdg-user-dirs, the row says which package", "Folders\nNeeds the xdg-user-dirs package."
           in texts (page), texts (page));
    win.forget ("defaults");
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: settings2-test TREE\n");
        return 2;
    }
    // a scratch copy only: never the project itself
    // $HOME, not get_home_dir (): GLib keeps its first answer, and setup () moves HOME
    var real_root = Posix.realpath (Path.build_filename (Environment.get_variable ("HOME") ?? "/", ".hyppuccin")) ?? "";
    var tree = Posix.realpath (args[1]) ?? "";
    if (tree == "" || tree == real_root || !FileUtils.test (Path.build_filename (tree, "rice.toml"), FileTest.EXISTS)) {
        printerr ("settings2-test: %s isn't a scratch copy (tests/lib.vala scratch_tree)\n", args[1]);
        return 2;
    }
    setup (tree);
    stand_ins ();
    fixtures ();
    watch_criticals ();
    PageUser.account = () => {   // this user, with the scratch picture as ~/.face: never yours
        var a = Core.account ();
        a.face = FACE;
        return a;
    };
    var app = new Gtk.Application (null, ApplicationFlags.NON_UNIQUE);
    app.activate.connect (() => {
        app.hold ();
        var win = new_window (app);
        pages (win);
        clamav_headers ();
        mice_watch_keeps ();
        motion_watch ();
        mice_kept ();
        cursor_files ();
        cursor_themes (win);
        layouts_read ();
        layouts_changed ();
        input_saves (win);
        picture_chooser ();
        repos_files ();
        firewall_rules ();
        security_words ();
        signatures_update ();
        signatures_age ();
        no_adapter ();
        network_words ();
        displays_listed ();
        touchpad_found ();
        repos_words ();
        antivirus_services ();
        theme_preview ();
        entries ();
        odd_apps_txt ();
        if (show (win)) {
            undo_checks (win);
            default_apps_checks (win);
            folders_checks (win);
            saving_checks (win);
            shortcuts_by_hand (win);
            shortcut_checks (win);
            keys_checks (win);
            own_entries (win);
            launcher_search (win);
            launcher_key (win);
            your_name (win);
            your_picture (win);
            default_apps_words (win);
            keep_or_revert (win);
            capture_checks (win);
            own_mouse (win);
            mice_listed (win);
            theme_undo (win);
            words (win);
            larger_text (win);
            string[] ids = {};
            foreach (var id in win.built.get_keys ())
                ids += id;
            foreach (var id in ids)
                win.forget (id);
            words (win, " at larger text");
        }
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
