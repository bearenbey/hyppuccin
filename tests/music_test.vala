/* The checks of Music (bin/music), end to end, for ./test: the program runs in a
 * pseudo-terminal of the checks' own (tests/pty.vala), keys go in as kitty sends them,
 * and what it draws is read back into cells whose text and colours are checked, with
 * what it tells the desktop on the bus (MPRIS) and what it remembers. Each check is a
 * line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   music-test     the project's bin/music, in a world of its own: its own HOME, XDG
 *                  folders and theme (a theme.ini of made-up colours), songs it writes
 *                  (silent WAV files, tagged with TagLib), sound into a silent sink
 *                  (MUSIC_TEST_SINK: fakesink), so nothing is ever heard. The bus is the
 *                  one ./test gives it (tests/bus.conf); without one the MPRIS checks
 *                  are left out.
 *
 * Nothing reaches the terminal it runs in, your music or the desktop: no window opens. */
namespace MusicTest {
    int failed = 0;
    string tmp;
    string tree;
    string root;
    string home;
    string music;
    string bus;   // the checks' own session bus ("": none)
    Tui.Palette pal;

    const int W = 100;
    const int H = 24;
    const int TITLE_Y = H - 2 - 3;   // what plays: its title line, then the time on a Slider
    const int METER_Y = H - 2 - 2;
    const string PLAY = "\xf3\xb0\x90\x8a";    // U+F040A, as Music draws it
    const string PAUSE = "\xf3\xb0\x8f\xa4";   // U+F03E4

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.printf ("PASS %s\n", name);
        } else {
            stdout.printf ("FAIL %s\t%s\n", name.make_valid ().replace ("\n", " "), (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
            failed++;
        }
        stdout.flush ();
    }

    void write_file (string path, string text) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            check ("writes " + path, false, e.message);
        }
    }

    string read_file (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text;
        } catch (FileError e) {
            return "";
        }
    }

    void le (uint8[] b, int at, uint v, int bytes) {
        for (var i = 0; i < bytes; i++)
            b[at + i] = (uint8) ((v >> (8 * i)) & 0xff);
    }

    /* A song of silence, seconds long, tagged: pairs of a tag's name and its value. */
    string song (string path, double seconds, string[] tags) {
        var n = (int) (seconds * 8000);
        var b = new uint8[44 + n * 2];
        Memory.copy (b, "RIFF", 4);
        le (b, 4, 36 + n * 2, 4);
        Memory.copy ((uint8*) b + 8, "WAVEfmt ", 8);
        le (b, 16, 16, 4);
        le (b, 20, 1, 2);
        le (b, 22, 1, 2);
        le (b, 24, 8000, 4);
        le (b, 28, 16000, 4);
        le (b, 32, 2, 2);
        le (b, 34, 16, 2);
        Memory.copy ((uint8*) b + 36, "data", 4);
        le (b, 40, n * 2, 4);
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_data (path, b);
        } catch (FileError e) {
            check ("writes " + path, false, e.message);
        }
        if (tags.length > 0) {
            var f = TagLib.file_new (path);
            for (var i = 0; i + 1 < tags.length; i += 2)
                TagLib.property_set (f, tags[i], tags[i + 1]);
            TagLib.file_save (f);
            TagLib.file_free (f);
        }
        return path;
    }

    // ── The theme: made-up colours, so a colour is checked by its role ──

    const string[] ROLES = {"shadow", "crust", "field", "sidebar", "base", "header", "hover", "border", "surface",
                            "selection", "border_hi", "black_hi", "overlay", "muted", "comment", "subtle", "fg",
                            "bright", "white", "accent", "accent_hi", "accent_bg", "accent_dim", "critical_bg",
                            "urgent_bg", "teal", "yellow", "yellow_hi", "green", "green_hi", "blue", "blue_hi",
                            "magenta", "magenta_hi", "cyan", "cyan_hi", "red", "red_hi", "red_dark"};

    string theme_ini () {
        var b = new StringBuilder ("[font]\nui=Sans\nmono=Mono\nweight=500\n\n[colors]\n");
        for (var i = 0; i < ROLES.length; i++)
            b.append ("%s=#%02x%02x%02x\n".printf (ROLES[i], (i * 6 + 50) % 256, (200 - i * 4) % 256, (30 + i * 5) % 256));
        return b.str;
    }

    string look (string? fg, string? bg = null, bool bold = false) {
        return pal.sgr (Tui.Style (fg, bg, bold));
    }

    // ── Music's world ──

    string? slow_clipboard = null;   // a folder with a wl-paste that takes its time, for the runs that need one

    string[] env (string term = "xterm-kitty") {
        var e = Environ.get ();
        foreach (var k in new string[] {"TMUX", "TMUX_PANE", "WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE",
                                         "COLUMNS", "LINES", "KITTY_PID", "KITTY_WINDOW_ID"})
            e = Environ.unset_variable (e, k);
        var nowhere = "unix:path=" + tmp + "/run/no-bus";
        string[,] set = {{"HYPPUCCIN_ROOT", root}, {"HOME", home}, {"XDG_DATA_HOME", tmp + "/data"},
                         {"XDG_STATE_HOME", tmp + "/state"}, {"XDG_CONFIG_HOME", tmp + "/config"},
                         {"XDG_CACHE_HOME", tmp + "/cache"}, {"XDG_RUNTIME_DIR", tmp + "/run"}, {"TERM", term},
                         {"COLORTERM", term == "linux" ? "" : "truecolor"}, {"LC_ALL", "C.UTF-8"},
                         {"GST_REGISTRY", tmp + "/gst-registry.bin"}, {"MUSIC_TEST_SINK", "fakesink sync=true"},
                         {"DBUS_SYSTEM_BUS_ADDRESS", nowhere},
                         {"DBUS_SESSION_BUS_ADDRESS", bus != "" ? bus : nowhere}};
        for (var i = 0; i < set.length[0]; i++)
            e = Environ.set_variable (e, set[i, 0], set[i, 1]);
        if (slow_clipboard != null) {
            e = Environ.set_variable (e, "WAYLAND_DISPLAY", "wayland-checks");
            e = Environ.set_variable (e, "PATH", slow_clipboard + ":" + (Environ.get_variable (e, "PATH") ?? "/usr/bin"));
        }
        return e;
    }

    Pty.Run start (string[] args = {}, string term = "xterm-kitty", string keyboard = "kitty", int cols = W, int rows = H) {
        string[] argv = {Path.build_filename (tree, "bin", "music")};
        foreach (var a in args)
            argv += a;
        return new Pty.Run (argv, env (term), home, cols, rows, keyboard, Path.build_filename (tmp, "stderr.txt"));
    }

    /* bin/music run without a terminal of its own: → its exit status, stdout, stderr. */
    int plain (string[] args, out string out_text, out string err_text) {
        string[] argv = {Path.build_filename (tree, "bin", "music")};
        foreach (var a in args)
            argv += a;
        int status = -1;
        out_text = err_text = "";
        try {
            Process.spawn_sync (home, argv, env (), 0, null, out out_text, out err_text,
                                out status);
        } catch (SpawnError e) {
            err_text = e.message;
        }
        return Process.if_exited (status) ? Process.exit_status (status) : -1;
    }

    // ── What the desktop sees (MPRIS) ──

    DBusConnection? client = null;

    Variant? mpris (string what) {
        if (client == null)
            return null;
        try {
            var r = client.call_sync ("org.mpris.MediaPlayer2.music", "/org/mpris/MediaPlayer2",
                                      "org.freedesktop.DBus.Properties", "Get",
                                      new Variant ("(ss)", "org.mpris.MediaPlayer2.Player", what), null,
                                      DBusCallFlags.NONE, 2000);
            return r.get_child_value (0).get_variant ();
        } catch (Error e) {
            return null;
        }
    }

    string status () {
        var v = mpris ("PlaybackStatus");
        return v == null ? "" : v.get_string ();
    }

    string title () {
        var v = mpris ("Metadata");
        if (v == null)
            return "";
        var t = new VariantDict (v).lookup_value ("xesam:title", VariantType.STRING);
        return t == null ? "" : t.get_string ();
    }

    void ask (string method) {
        if (client == null)
            return;
        try {
            client.call_sync ("org.mpris.MediaPlayer2.music", "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player",
                              method, null, null, DBusCallFlags.NONE, 2000);
        } catch (Error e) {
            check ("the bus asks " + method, false, e.message);
        }
    }

    bool on_bus () {
        if (client == null)
            return false;
        try {
            var r = client.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                      "NameHasOwner", new Variant ("(s)", "org.mpris.MediaPlayer2.music"), null,
                                      DBusCallFlags.NONE, 2000);
            return r.get_child_value (0).get_boolean ();
        } catch (Error e) {
            return false;
        }
    }

    /* Whether the bus still answers and Music's name is gone from it, within 3 s. */
    bool off_bus () {
        var end = get_monotonic_time () + 3 * TimeSpan.SECOND;
        while (on_bus () && get_monotonic_time () < end)
            Thread.usleep (20000);
        return !client.closed && !on_bus ();
    }

    /* The songs the bar is told of from now on, each with its place in the list: "Two 0". */
    string[] told;
    uint telling = 0;

    void listen () {
        told = {};
        telling = client.signal_subscribe (null, "org.freedesktop.DBus.Properties", "PropertiesChanged", "/org/mpris/MediaPlayer2",
                                           null, DBusSignalFlags.NONE, (c, sender, path, iface, name, args) => {
            var song = args.get_child_value (1).lookup_value ("Metadata", VariantType.VARDICT);
            if (song == null)
                return;
            var title = song.lookup_value ("xesam:title", VariantType.STRING);
            var id = song.lookup_value ("mpris:trackid", VariantType.OBJECT_PATH);
            if (title == null || id == null)
                return;
            var one = title.get_string () + " " + Path.get_basename (id.get_string ());
            if (told.length == 0 || told[told.length - 1] != one)   // again when its length is known
                told += one;
        });
    }

    // ── The screen ──

    /* The row of the list that shows name (-1: none). */
    int row_of (Pty.Run r, string name) {
        for (var y = 3; y < TITLE_Y - 1; y++)
            if (r.vt.part (y, 1, W - 1).contains ("  " + name + " "))
                return y;
        return -1;
    }

    bool chosen (Pty.Run r, string name) {
        return r.wait (() => {
            var y = row_of (r, name);
            return y > 0 && r.vt.cells[y * W + 1] == "\u258e";
        }, 2);
    }

    /* The glyph drawn on name's row (its third cell). */
    string glyph_on (Pty.Run r, string name) {
        var y = row_of (r, name);
        return y < 0 ? "" : r.vt.cells[y * W + 2];
    }

    bool plays (Pty.Run r, string name, double seconds = 4) {
        return r.wait (() => r.vt.row (TITLE_Y).contains (PLAY + "  " + name), seconds);
    }

    bool paused_on (Pty.Run r, string name, double seconds = 4) {
        return r.wait (() => r.vt.row (TITLE_Y).contains (PAUSE + "  " + name), seconds);
    }

    /* The time drawn left of the Slider, in seconds (-1: none). */
    int shown_time (Pty.Run r) {
        var t = r.vt.part (METER_Y, 2, 9).strip ().split (" ")[0];
        var parts = t.split (":");
        if (parts.length != 2)
            return -1;
        return int.parse (parts[0]) * 60 + int.parse (parts[1]);
    }

    // ── The checks ──

    void commands () {
        string o, e;
        var st = plain ({"--help"}, out o, out e);
        check ("music --help says what it does, first", st == 0 && o.has_prefix ("music plays your music, in the terminal.\n"),
               o);
        st = plain ({"--loud"}, out o, out e);
        check ("an option it doesn't take is refused (2)", st == 2 && "--loud isn't an option it takes." in e, e);
        st = plain ({"a", "b"}, out o, out e);
        check ("two things to play are refused (2)", st == 2 && "one file or folder at a time" in e, e);
        st = plain ({Path.build_filename (home, "gone.flac")}, out o, out e);
        check ("a file that isn't there is said, in your home's words (1)", st == 1 && e == "music: ~/gone.flac isn't there. Check the name, then try again.\n",
               e);
        st = plain ({}, out o, out e);
        check ("without a terminal it says where to open it (1)",
               st == 1 && e == "music: needs a terminal. Open it in kitty, or run it from one.\n", e);
    }

    void empty () {
        var r = start ();
        check ("no songs yet: it says where to put them",
               r.shows ("No songs in ~/Music yet.", 30)   // the first start looks at every GStreamer plugin
               && r.shows ("Put some there, then open Music again."), r.vt.all ());
        check ("…and the Key bar offers only Close", r.wait (() => r.key_bar ().strip ().has_prefix ("Close Esc")),
               r.key_bar ());
        check ("Esc closes it", r.close () && r.exit_status () == 0);
        DirUtils.create_with_parents (Path.build_filename (home, "Empty"), 0755);
        r = start ({Path.build_filename (home, "Empty")});
        check ("a folder given with no songs says so", r.shows ("No songs in ~/Empty."), r.vt.all ());
        r.close ();
    }

    void list_and_playing () {
        var gold = Path.build_filename (music, "Abba", "Gold");
        song (Path.build_filename (gold, "three.wav"), 1, {"TITLE", "Three", "ARTIST", "Abba", "ALBUM", "Gold", "TRACKNUMBER", "3"});
        song (Path.build_filename (gold, "one.wav"), 40, {"TITLE", "One", "ARTIST", "Abba", "ALBUM", "Gold", "TRACKNUMBER", "1"});
        song (Path.build_filename (gold, "two.wav"), 1, {"TITLE", "Two", "ARTIST", "Abba", "ALBUM", "Gold", "TRACKNUMBER", "2"});
        write_file (Path.build_filename (music, "Zed", "Hits", "broken.wav"), "RIFF and nothing a song has");

        var r = start ();
        check ("it lists the songs, as their albums play them, and counts them", r.shows ("4 songs")
               && row_of (r, "One") == 3 && row_of (r, "Two") == 4 && row_of (r, "Three") == 5 && row_of (r, "broken") == 6,
               r.vt.all ());
        check ("a row names the artist and the length", r.vt.row (3).contains ("Abba \u00b7 0:40"), r.vt.row (3));
        check ("the first song is chosen", chosen (r, "One"));
        check ("the Key bar: Play the chosen song, Close, and All keys at the right",
               r.bar_says ("Play Enter   Close Esc") && r.key_bar ().chomp ().has_suffix ("All keys F1"), r.key_bar ());
        check ("nothing plays yet, and the bar's player says so",
               bus == "" || r.wait (() => status () == "Stopped", 3), status ());

        r.type ({Pty.ENTER});
        check ("Enter plays the chosen song: under the list, its title, artist and album",
               plays (r, "One") && r.vt.row (TITLE_Y).contains ("Abba \u00b7 Gold"), r.vt.row (TITLE_Y));
        check ("…its row shows it plays, in accent", r.wait (() => glyph_on (r, "One") == PLAY)
               && r.vt.look_at (2, row_of (r, "One")) == look ("accent", "selection"), r.vt.row (3));
        check ("…and the time moves on a Slider, its length at the right",
               r.wait (() => shown_time (r) >= 1, 3) && r.vt.row (METER_Y).contains ("\u2501")
               && r.vt.row (METER_Y).chomp ().has_suffix ("0:40 \u2502"), r.vt.row (METER_Y));
        var sx = 0, sy = 0;
        r.vt.find ("\u2501", out sx, out sy);
        check ("…filled in accent while it plays (a level you set, as the media drawer's)",
               r.vt.look_at (sx, METER_Y) == look ("accent"), r.vt.look_at (sx, METER_Y));
        check ("the Key bar now: Pause, Next, Previous",
               r.bar_says ("Pause Space   Next Alt + Right   Previous Alt + Left   Close Esc"), r.key_bar ());
        check ("the bar's player plays it", bus == "" || r.wait (() => status () == "Playing" && title () == "One", 3),
               status () + " " + title ());

        r.type ({" "});
        check ("Space pauses: the glyph is pause, muted", paused_on (r, "One") && glyph_on (r, "One") == PAUSE
               && r.vt.look_at (2, TITLE_Y) == look ("muted"), r.vt.row (TITLE_Y));
        check ("…the Key bar offers Play", r.bar_says ("Play Space"), r.key_bar ());
        check ("…and the Slider's fill is black_hi, as a paused slider's is",
               r.wait (() => r.vt.look_at (sx, METER_Y) == look ("black_hi"), 2), r.vt.look_at (sx, METER_Y));
        check ("…and the bar's player is paused", bus == "" || r.wait (() => status () == "Paused", 3), status ());
        var state = read_file (Path.build_filename (tmp, "state", "rice", "music"));
        check ("paused, it remembers the song and where",
               state.has_prefix ("song=" + Path.build_filename (gold, "one.wav") + "\nat=") && !state.contains ("at=0\n"),
               state);
        var at = shown_time (r);
        r.type ({Pty.RIGHT});
        check ("Right goes on 10 seconds", r.wait (() => shown_time (r) == at + 10, 2), "%d → %d".printf (at, shown_time (r)));
        r.type ({Pty.LEFT, Pty.LEFT});
        check ("Left goes back 10, and not before the start", r.wait (() => shown_time (r) == 0, 2),
               "%d".printf (shown_time (r)));
        r.type ({" "});
        check ("Space plays on", plays (r, "One"));
        var mx = 0, my = 0;
        r.vt.find ("\u2501", out mx, out my);
        var x_three_quarters = mx + (W - 2 - 6 - mx) * 3 / 4;
        r.type (Pty.click (x_three_quarters, METER_Y));
        check ("a click on the Slider goes to that place in the song",
               r.wait (() => shown_time (r) >= 27 && shown_time (r) <= 33, 2), "%d".printf (shown_time (r)));

        r.type ({Pty.with (Pty.RIGHT, 3)});
        check ("Alt + Right: the next song", plays (r, "Two") && glyph_on (r, "Two") == PLAY && glyph_on (r, "One") != PLAY,
               r.vt.row (TITLE_Y));
        check ("…and on into the next by itself", plays (r, "Three", 4), r.vt.row (TITLE_Y));
        check ("a song that can't be played is said in red, and the list stops at its end",
               r.wait (() => r.status_line () == "Couldn't play broken: the file may be damaged.", 5)
               && r.vt.look_at (1, H - 2) == look ("red"), r.status_line ());
        check ("…and the bar's player has stopped", bus == "" || r.wait (() => status () == "Stopped", 3), status ());
        r.type ({Pty.with (Pty.LEFT, 3)});
        check ("Alt + Left: the song before plays", plays (r, "Three"), r.vt.row (TITLE_Y));
        check ("…and the status line is quiet again", r.status_line () == "", r.status_line ());
        r.type ({Pty.HOME, Pty.ENTER});
        check ("Home chooses the first song, and Enter plays it", chosen (r, "One") && plays (r, "One"), r.vt.row (TITLE_Y));

        // the bus works it, as the media keys and the drawer's buttons do
        if (bus != "") {
            ask ("PlayPause");
            check ("the media keys pause it (PlayPause on the bus)", paused_on (r, "One"), r.vt.row (TITLE_Y));
            ask ("Next");
            check ("…go to the next song, paused as it was (Next)", paused_on (r, "Two"), r.vt.row (TITLE_Y));
            ask ("Previous");
            check ("…and back (Previous)", paused_on (r, "One"), r.vt.row (TITLE_Y));
            ask ("Play");
            check ("…and play (Play)", plays (r, "One"), r.vt.row (TITLE_Y));
        }

        // finding
        r.type ({"t", "w"});
        check ("typing finds, and counts what it found",
               r.wait (() => r.vt.row (1).contains ("tw") && r.vt.row (1).contains ("1 found"), 2) && row_of (r, "Two") == 3
               && row_of (r, "One") < 0, r.vt.all ());
        check ("…the Key bar offers Clear, not Space", r.wait (() => r.key_bar ().contains ("Clear Esc")
                                                                       && !r.key_bar ().contains ("Space")), r.key_bar ());
        r.type ({" ", "z"});
        check ("…Space is a space there", r.wait (() => r.vt.row (1).contains ("tw z") && r.vt.row (1).contains ("none found"), 2),
               r.vt.row (1));
        int nx, ny;
        check ("…nothing found: No matches, in the middle, muted", r.vt.find ("No matches", out nx, out ny) && ny > 4 && nx > 10
               && r.vt.look_at (nx, ny) == look ("muted"), r.vt.all ());
        r.type ({Pty.BACKSPACE, Pty.BACKSPACE});
        r.type ({Pty.ESC});
        check ("Esc clears the find, the chosen song kept", r.wait (() => r.vt.row (1).contains ("4 songs"), 2)
               && chosen (r, "Two"), r.vt.all ());

        // the mouse
        r.type ({" "});
        paused_on (r, "One");
        r.type (Pty.click (10, row_of (r, "One")));
        check ("a click chooses a song", chosen (r, "One"));
        r.type (Pty.click (10, row_of (r, "One")));
        check ("…and a second plays it", plays (r, "One"), r.vt.row (TITLE_Y));
        r.type (Pty.click (r.bar_x ("Pause"), H - 1));
        check ("a click on a hint of the Key bar does what its key does", paused_on (r, "One"), r.vt.row (TITLE_Y));

        // every key
        r.type ({Pty.F1});
        check ("F1 shows every key, on cards", r.shows ("PLAYING") && r.vt.row (1).contains ("Keys") && r.shows ("THE LIST")
               && r.shows ("PLAYLISTS") && r.shows ("Play or pause") && !r.vt.all ().contains ("\u2026 \u00b7"), r.vt.all ());
        r.type ({Pty.END});
        check ("…End shows the last card, the mouse's", r.wait (() => r.shows ("THE MOUSE")), r.vt.all ());
        check ("…and the Key bar says how it goes", r.bar_says ("Close Esc") && !r.key_bar ().contains ("All keys"),
               r.key_bar ());
        r.type ({Pty.ESC});
        check ("Esc puts it away", r.shows ("4 songs") && !("THE LIST" in r.vt.all ()));

        // a small window, then a big one
        r.resize (30, 8);
        r.settle ();
        r.resize (W, H);
        check ("a window too small draws what fits, and all of it comes back", r.shows ("4 songs") && paused_on (r, "One"),
               r.vt.all ());

        r.type ({Pty.RIGHT});
        r.wait (() => shown_time (r) >= 10, 2);
        var where = shown_time (r);
        check ("Esc closes Music", r.close () && r.exit_status () == 0, "%d".printf (r.exit_status ()));
        check ("…and it leaves the bus: the music stops with it", bus == "" || off_bus ());

        // next time
        r = start ();
        check ("next time it opens on the song it was on, paused where it was",
               paused_on (r, "One") && chosen (r, "One") && r.wait (() => shown_time (r) == where, 2),
               "%d, %s".printf (where, r.vt.row (METER_Y)));
        check ("…and the bar's player is paused there", bus == "" || r.wait (() => status () == "Paused" && title () == "One", 3),
               status ());
        r.type ({" "});
        check ("Space plays on from there", plays (r, "One") && r.wait (() => shown_time (r) > where, 3));
        r.wait (() => shown_time (r) >= where + 1, 3);
        Posix.kill ((Posix.pid_t) r.pid, Posix.Signal.HUP);
        check ("the window closing ends it", r.wait_end (4));
        state = read_file (Path.build_filename (tmp, "state", "rice", "music"));
        int64 saved_at = 0;
        foreach (var line in state.split ("\n"))
            if (line.has_prefix ("at="))
                saved_at = int64.parse (line.substring (3));
        check ("…and the place is kept", saved_at > (where + 1) * TimeSpan.SECOND - 600000,
               "after %d s: %s".printf (where, state));
        r.finish ();
    }

    void given () {
        var other = Path.build_filename (tmp, "other");
        song (Path.build_filename (other, "near.wav"), 30, {"TITLE", "Near", "TRACKNUMBER", "2"});
        song (Path.build_filename (other, "far.wav"), 30, {"TITLE", "Far", "TRACKNUMBER", "1"});
        song (Path.build_filename (other, "deeper", "deep.wav"), 30, {"TITLE", "Deep", "TRACKNUMBER", "3"});
        write_file (Path.build_filename (other, "notes.txt"), "words");
        var r = start ({Path.build_filename (other, "near.wav")});
        check ("music FILE plays it at once, among the songs of its folder",
               plays (r, "Near") && r.shows ("2 songs") && row_of (r, "Far") == 3 && row_of (r, "Deep") < 0 && chosen (r, "Near"), r.vt.all ());
        r.close ();
        r = start ({other});
        check ("music FOLDER plays it from its first song, its folders' songs too",
               plays (r, "Far") && r.shows ("3 songs"), r.vt.all ());
        r.close ();
        var leaving = Path.build_filename (tmp, "leaving");
        foreach (var n in new string[] {"1", "2", "3"})
            song (Path.build_filename (leaving, n + ".wav"), 30, {"TITLE", "Leaving " + n, "TRACKNUMBER", n});
        r = start ({leaving});
        plays (r, "Leaving 1");
        FileUtils.unlink (Path.build_filename (leaving, "2.wav"));
        r.type ({Pty.with (Pty.RIGHT, 3)});
        check ("a song that was deleted meanwhile is said, and the one after it plays",
               r.wait (() => r.status_line () == "Couldn't play Leaving 2: it isn't there any more.", 4) && plays (r, "Leaving 3"),
               r.status_line () + " " + r.vt.row (TITLE_Y));
        r.close ();
        r = start ({Path.build_filename (other, "notes.txt")});
        check ("a file that isn't a song is said in red",
               r.wait (() => r.status_line () == "Couldn't play notes.txt: it isn't a song.", 4)
               && r.vt.look_at (1, H - 2) == look ("red"), r.status_line ());
        r.close ();
        write_file (Path.build_filename (other, "caf\xe9 notes.txt"), "words");
        r = start ({Path.build_filename (other, "caf\xe9 notes.txt")});
        check ("…and one whose name isn't UTF-8, every letter that can be",
               r.wait (() => r.status_line () == "Couldn't play caf\xef\xbf\xbd notes.txt: it isn't a song.", 4), r.status_line ());
        r.close ();
    }

    void console () {
        var r = start ({}, "linux", "plain");
        r.shows ("4 songs");
        r.type ({"\r"});
        check ("on the Linux console, plain marks: > plays, and = fills the Slider",
               r.wait (() => r.vt.row (TITLE_Y).contains (">  One") && r.vt.row (METER_Y).contains ("="), 4),
               r.vt.row (TITLE_Y) + " / " + r.vt.row (METER_Y));
        r.close ();
    }

    /* The look of the cell where text first shows on row y ("": it isn't there). */
    string look_of (Pty.Run r, int y, string text) {
        var x = r.vt.part (y, 0, W).index_of (text);
        if (x < 0)
            return "";
        return r.vt.look_at (r.vt.part (y, 0, W).substring (0, x).char_count (), y);
    }

    void views () {
        song (Path.build_filename (music, "Abba", "Arrival", "money.wav"), 30,
              {"TITLE", "Money", "ARTIST", "Abba", "ALBUM", "Arrival"});
        song (Path.build_filename (music, "Zed", "Hits", "bee.wav"), 30, {"TITLE", "Bee", "ARTIST", "Zed", "ALBUM", "Hits"});
        var r = start ();
        check ("three views side by side as Linked pills, All chosen: accent, crust bold",
               r.shows ("6 songs") && r.vt.row (1).contains (" All  Artists  Albums ")
               && look_of (r, 1, " All ") == look ("crust", "accent", true) && look_of (r, 1, " Artists ") == look ("fg", "header"),
               r.vt.row (1) + " " + look_of (r, 1, " All "));
        r.type ({Pty.TAB});
        check ("Tab: the artists, A to Z, the one with no tag last; what plays is chosen",
               r.shows ("3 artists") && row_of (r, "Abba") == 3 && row_of (r, "Zed") == 4 && row_of (r, "Unknown artist") == 5
               && chosen (r, "Abba") && look_of (r, 1, " Artists ") == look ("crust", "accent", true), r.vt.all ());
        check ("…a row says how many albums, and the artist of what plays has its glyph",
               r.vt.row (3).contains ("2 albums") && glyph_on (r, "Abba") == PAUSE, r.vt.row (3));
        check ("…and the Key bar offers Open", r.bar_says ("Open Enter"), r.key_bar ());
        r.type ({Pty.ENTER});
        check ("Enter opens the artist: its albums, A to Z, its name the box's title",
               r.shows ("2 albums") && row_of (r, "Arrival") == 3 && row_of (r, "Gold") == 4 && chosen (r, "Gold")
               && r.vt.row (0).contains (" Abba ") && r.wait (() => "   Back Esc   " in r.key_bar (), 2),
               "%d %d %s [%s] [%s]".printf (row_of (r, "Arrival"), row_of (r, "Gold"), chosen (r, "Gold").to_string (),
                                           r.vt.row (0), r.key_bar ()));
        r.type ({Pty.ENTER});
        check ("…and Enter on an album: its songs in its order, the title Abba · Gold",
               r.shows ("3 songs") && row_of (r, "One") == 3 && row_of (r, "Two") == 4 && row_of (r, "Three") == 5
               && r.vt.row (0).contains (" Abba \u00b7 Gold ") && r.wait (() => "   Back Esc   " in r.key_bar (), 2), r.vt.all ());
        check ("…a song's row there needs no artist: the album's", !r.vt.row (3).contains ("Abba") && r.vt.row (3).contains ("0:40"),
               r.vt.row (3));
        r.type ({Pty.DOWN, Pty.ENTER});
        check ("a song played in an album plays the album on: Two, Three", plays (r, "Two") && plays (r, "Three", 4),
               r.vt.row (TITLE_Y));
        check ("…and stops at its end, not on into another album",
               r.wait (() => r.vt.row (TITLE_Y).contains (PAUSE + "  Three"), 4) && (bus == "" || r.wait (() => status () == "Stopped", 3)),
               r.vt.row (TITLE_Y) + " " + status ());
        r.type ({Pty.ESC});
        check ("Esc goes back: the artist's albums, the album it came from chosen",
               r.shows ("2 albums") && chosen (r, "Gold") && r.vt.row (0).contains (" Abba "), r.vt.all ());
        r.type ({Pty.with (Pty.UP, 3)});
        check ("Alt + Up goes back too: the artists, the artist it came from chosen, no title",
               r.shows ("3 artists") && chosen (r, "Abba") && !r.vt.row (0).contains ("Abba"), r.vt.all ());
        r.type ({"ze"});
        check ("typing finds an artist", r.shows ("1 found") && row_of (r, "Zed") == 3 && row_of (r, "Abba") < 0, r.vt.all ());
        r.type ({Pty.ESC});
        check ("…Esc clears the find, the artist found still chosen", r.shows ("3 artists") && chosen (r, "Zed"), r.vt.all ());
        r.type ({Pty.SHIFT_TAB});
        check ("Shift + Tab: the view before, All", r.shows ("6 songs") && look_of (r, 1, " All ") == look ("crust", "accent", true),
               r.vt.row (1));
        r.type ({Pty.TAB, Pty.TAB});
        check ("the albums: A to Z, each with its artist and its songs",
               r.shows ("4 albums") && row_of (r, "Arrival") == 3 && row_of (r, "Gold") == 4 && row_of (r, "Hits") == 5
               && r.vt.row (3).contains ("Abba \u00b7 1 song") && r.vt.row (4).contains ("Abba \u00b7 3 songs"), r.vt.all ());
        var px = 0, py = 0;
        r.vt.find ("Artists", out px, out py);
        r.type (Pty.click (px, 1));
        check ("a click on a view's name shows it, as it was left", r.shows ("3 artists") && chosen (r, "Zed"), r.vt.all ());
        r.type ({"ze"});
        r.wait (() => row_of (r, "Zed") == 3, 2);
        for (var i = 0; i < 3; i++)
            r.type (Pty.click (6, 3));
        r.settle ();
        check ("a third click doesn't open an album in the artist it opened", r.vt.row (0).contains (" Zed ") && row_of (r, "Hits") == 3,
               r.vt.all ());
        r.type ({Pty.ESC});
        r.shows ("3 artists");
        r.wait (() => false, 0.5);   // no double click with the ones above
        var zed = row_of (r, "Zed");
        r.type (Pty.click (6, zed));
        r.type (Pty.click (6, zed));
        check ("a double click opens an artist", r.shows ("1 album") && r.vt.row (0).contains (" Zed ") && row_of (r, "Hits") == 3,
               r.vt.all ());
        r.type ({Pty.F1});
        check ("F1 names the views' keys", r.shows ("Next view") && r.shows ("Shift + Tab") && r.shows ("Go back") && r.shows ("Esc or Alt + Up"),
               r.vt.all ());
        r.type ({Pty.ESC, Pty.ESC});
        check ("Esc goes back, then, at the top, closes Music", r.shows ("3 artists") && r.close () && r.exit_status () == 0,
               r.vt.all ());
        var state = read_file (Path.build_filename (tmp, "state", "rice", "music"));
        check ("…and it remembers the view", state.contains ("\nview=artists\n"), state);

        r = start ();
        check ("next time it opens in that view, the artist of the song it was on chosen",
               r.shows ("3 artists") && chosen (r, "Abba") && paused_on (r, "Three"), r.vt.all ());
        r.resize (40, H);
        check ("in a narrow window the pills give way to the search field, Tab still goes on",
               r.wait (() => !r.vt.row (1).contains ("Albums") && r.vt.row (1).contains ("3 artists"), 2), r.vt.row (1));
        r.type ({Pty.TAB});
        check ("…to the albums", r.shows ("4 albums"), r.vt.row (1));
        r.close ();
    }

    // ── Playlists ──

    string playlist_path (string name) {
        return Path.build_filename (music, "Playlists", name + ".m3u8");
    }

    // a playlist's songs as its file lists them, by their file names: one.wav|two.wav
    string listed (string name) {
        string[] names = {};
        foreach (var line in read_file (playlist_path (name)).split ("\n"))
            if (line != "" && !line.has_prefix ("#"))
                names += Path.get_basename (line);
        return string.joinv ("|", names);
    }

    // the rows' titles, top to bottom: One|Two
    string rows_of (Pty.Run r) {
        string[] titles = {};
        for (var y = 3; y < TITLE_Y - 1; y++) {
            var row = r.vt.row (y);
            if (row.length < 8 || !row.has_prefix ("\u2502"))
                continue;
            var t = row.substring ("\u2502".length).strip ();
            foreach (var g in new string[] {PLAY, PAUSE, "\u258e"})
                t = t.replace (g, "");
            t = t.strip ();
            var gap = t.index_of ("   ");
            if (gap > 0)
                t = t.substring (0, gap);
            if (t != "" && t != "\u2502")
                titles += t;
        }
        return string.joinv ("|", titles);
    }

    bool status_says (Pty.Run r, string text) {
        return r.wait (() => r.status_line ().strip ().has_prefix (text), 2);
    }

    /* A view you went to while a big library is still being read stays. */
    void picked_early () {
        var r = start ();
        r.shows ("songs");
        for (var i = 0; i < 4 && !r.wait (() => r.key_bar ().contains ("New playlist F7"), 0.4); i++)
            r.type ({Pty.TAB});   // the view it's left in: Playlists
        r.type ({Pty.ESC});
        r.close ();
        var many = Path.build_filename (music, "many");
        DirUtils.create_with_parents (many, 0755);
        var one = "";
        foreach (var s in new string[] {"Abba/Gold/one.wav", "Mid/Steps/1.wav"})
            if (one == "" && FileUtils.test (Path.build_filename (music, s), FileTest.EXISTS))
                one = Path.build_filename (music, s);
        var early = false;
        var links = 0;
        foreach (var n in new int[] {20000, 60000}) {   // a faster computer gets more to read
            for (; links < n; links++)
                Posix.link (one, many + "/%d.wav".printf (links));
            r = start ();
            early = r.wait (() => r.vt.all ().contains ("Reading your music"), 5);
            r.type ({Pty.TAB});
            r.wait (() => false, 0.1);   // what it draws after that
            early = early && r.vt.all ().contains ("Reading your music");
            if (early || n == 60000)
                break;
            r.close ();
            var state = Path.build_filename (tmp, "state", "rice", "music");   // it closed in another view
            try {
                FileUtils.set_contents (state, new Regex ("\nview=\\w+").replace_literal (read_file (state), -1, 0, "\nview=playlists"));
            } catch (Error e) {
                stderr.printf ("music-test: %s\n", e.message);
            }
        }
        r.wait (() => !r.vt.all ().contains ("Reading your music"), 30);
        r.wait (() => false, 0.2);
        check ("a view you go to while your music is read stays when it's read", early && !r.key_bar ().contains ("New playlist F7"),
               (early ? "" : "read too soon ") + r.vt.all ());
        r.close ();
        for (var i = 0; i < links; i++)
            FileUtils.unlink (many + "/%d.wav".printf (i));
        DirUtils.remove (many);
    }

    /* The clipboard answers late: only the name that asked gets it, and Enter waits for it. */
    void late_names () {
        slow_clipboard = Path.build_filename (tmp, "slow-clipboard");
        DirUtils.create_with_parents (slow_clipboard, 0755);
        try {
            FileUtils.set_contents (slow_clipboard + "/wl-paste", "#!/bin/sh\nsleep 0.25\nprintf 'pasted late'\n");
        } catch (FileError e) {
            stderr.printf ("music-test: %s\n", e.message);
        }
        FileUtils.chmod (slow_clipboard + "/wl-paste", 0755);
        var r = start ();
        r.wait (() => r.vt.all ().contains (" Playlists "), 5);
        for (var i = 0; i < 4 && !r.wait (() => r.key_bar ().contains ("New playlist F7"), 0.4); i++)
            r.type ({Pty.TAB});   // it opens in the view it was left in
        r.type ({Pty.F7, Pty.ctrl ('v')});
        r.type ({Pty.ESC});
        r.wait (() => !r.vt.all ().contains ("Done Enter"), 0.15);
        r.type ({Pty.F7, "x"});
        r.wait (() => false, 0.6);
        check ("a paste that comes late goes into the name it was asked in, or nowhere", r.vt.row (3).contains ("x")
               && !r.vt.all ().contains ("pasted late"), r.vt.all ());
        r.type ({Pty.ESC});
        r.wait (() => !r.vt.all ().contains ("Done Enter"), 2);
        r.type ({Pty.F7, Pty.ctrl ('v'), Pty.ENTER});
        check ("…and Enter waits for it", status_says (r, "Made the playlist pasted late."), r.status_line ());
        r.close ();
        FileUtils.unlink (playlist_path ("pasted late"));
        slow_clipboard = null;
    }

    void playlists () {
        var r = start ();
        r.shows ("4 albums");
        r.type ({Pty.TAB});
        check ("a fourth view, Playlists: none yet, and how to make one",
               r.shows ("No playlists yet.") && r.vt.row (1).contains (" All  Artists  Albums  Playlists ")
               && look_of (r, 1, " Playlists ") == look ("crust", "accent", true) && r.shows ("F7 makes one.")
               && r.wait (() => r.key_bar ().contains ("New playlist F7")), r.vt.all ());
        r.type ({Pty.F7});
        check ("F7: a new row at the top, a name field in it, the name it gets when left empty",
               r.wait (() => r.vt.row (3).contains ("New playlist")) && look_of (r, 3, "New playlist") == look ("muted", "field")
               && r.bar_says ("Done Enter   Cancel Esc"), r.vt.row (3) + " " + r.key_bar ());
        r.type ({"Road trip", Pty.ENTER});
        check ("…Enter makes it: an empty .m3u8 in Music/Playlists, chosen, and Undo offered",
               status_says (r, "Made the playlist Road trip.") && r.status_line ().contains ("Undo Ctrl + Z")
               && read_file (playlist_path ("Road trip")) == "#EXTM3U\n" && chosen (r, "Road trip")
               && r.vt.row (3).contains ("0 songs"), r.vt.all ());
        r.type ({Pty.UP});
        check ("…and Undo stays there until the next change",
               !r.wait (() => !r.status_line ().contains ("Undo Ctrl + Z"), 0.5), r.status_line ());
        r.type ({Pty.F7, Pty.ENTER});
        check ("…left empty, it's New playlist", status_says (r, "Made the playlist New playlist.")
               && FileUtils.test (playlist_path ("New playlist"), FileTest.EXISTS) && rows_of (r) == "New playlist|Road trip",
               rows_of (r));
        r.type ({Pty.F7, "x", Pty.ESC});
        check ("…Esc leaves the name: nothing made", r.wait (() => !r.vt.all ().contains ("Done Enter")) && rows_of (r) == "New playlist|Road trip",
               rows_of (r));
        r.type ({Pty.DELETE});
        var trash = Path.build_filename (tmp, "data", "Trash", "files", "New playlist.m3u8");
        check ("Delete moves a playlist to the Trash", status_says (r, "Moved New playlist to the Trash.")
               && !FileUtils.test (playlist_path ("New playlist"), FileTest.EXISTS) && FileUtils.test (trash, FileTest.EXISTS)
               && rows_of (r) == "Road trip", rows_of (r));
        r.type (Pty.click (r.vt.row (H - 2).index_of ("Undo"), H - 2));
        check ("…a click on Undo puts it back, and Undo isn't offered twice", status_says (r, "Put New playlist back from the Trash.")
               && !r.status_line ().contains ("Undo")
               && FileUtils.test (playlist_path ("New playlist"), FileTest.EXISTS) && rows_of (r) == "New playlist|Road trip",
               rows_of (r));
        r.type ({Pty.ctrl ('y')});
        check ("…Ctrl + Y moves it there again", status_says (r, "Moved New playlist to the Trash.")
               && !FileUtils.test (playlist_path ("New playlist"), FileTest.EXISTS), r.status_line ());

        // songs in
        r.type ({Pty.SHIFT_TAB});
        r.wait (() => r.vt.row (1).contains ("albums"));
        r.type ({"gold"});
        r.wait (() => r.vt.row (1).contains ("1 found"));
        r.type ({Pty.ctrl ('c')});
        check ("Ctrl + C copies an album's songs, from any view", status_says (r, "Copied 3 songs. Ctrl + V in a playlist pastes them."),
               r.status_line ());
        r.type ({Pty.ESC, Pty.TAB, Pty.ENTER});
        check ("Enter opens a playlist: its name the title, none in it yet, Paste offered",
               r.shows ("No songs in it yet.") && r.vt.row (0).contains (" Road trip ") && r.wait (() => r.key_bar ().contains ("Paste Ctrl + V")),
               r.vt.all ());
        r.type ({Pty.ctrl ('v')});
        check ("Ctrl + V pastes them, in the album's order: the file lists them from the Playlists folder",
               status_says (r, "Added 3 songs to Road trip.") && r.shows ("3 songs") && rows_of (r) == "One|Two|Three"
               && listed ("Road trip") == "one.wav|two.wav|three.wav" && read_file (playlist_path ("Road trip")).contains ("\n../Abba/Gold/one.wav\n")
               && read_file (playlist_path ("Road trip")).contains ("#EXTINF:40,Abba - One\n"), read_file (playlist_path ("Road trip")));
        r.type ({Pty.ESC, Pty.TAB, "bee"});
        r.wait (() => r.vt.row (1).contains ("1 found"));
        r.type ({Pty.ctrl ('c')});
        check ("…a song from All: Copied Bee", status_says (r, "Copied Bee. Ctrl + V in a playlist pastes it."), r.status_line ());
        r.type ({Pty.ESC, Pty.SHIFT_TAB});
        check ("Shift + Tab from All: Playlists, as it was left", r.wait (() => chosen (r, "Road trip")) && r.vt.row (3).contains ("3 songs"),
               r.vt.all ());
        r.type ({Pty.ENTER});
        check ("…opened again on the row it was left on", r.wait (() => chosen (r, "One")), r.vt.all ());
        r.type ({Pty.DOWN, Pty.ctrl ('v')});
        check ("Ctrl + V pastes after the chosen song, and chooses it",
               status_says (r, "Added Bee to Road trip.") && rows_of (r) == "One|Two|Bee|Three" && chosen (r, "Bee")
               && listed ("Road trip") == "one.wav|two.wav|bee.wav|three.wav", rows_of (r));
        r.type ({Pty.ctrl ('x')});
        check ("Ctrl + X cuts it out", status_says (r, "Cut Bee from Road trip. Ctrl + V pastes it.")
               && rows_of (r) == "One|Two|Three" && listed ("Road trip") == "one.wav|two.wav|three.wav", rows_of (r));
        r.type ({Pty.END, Pty.ctrl ('v')});
        check ("…and Ctrl + V puts it where it's chosen: it moved", status_says (r, "Moved Bee to Road trip.")
               && rows_of (r) == "One|Two|Three|Bee" && listed ("Road trip") == "one.wav|two.wav|three.wav|bee.wav"
               && r.wait (() => !r.key_bar ().contains ("Paste")), rows_of (r) + " " + r.key_bar ());

        // marks
        r.type ({Pty.HOME, Pty.INSERT});
        check ("Insert marks the song and goes on to the next", r.wait (() => chosen (r, "Two"))
               && look_of (r, 3, "One") == look ("fg", "accent_bg"), look_of (r, 3, "One"));
        r.type ({Pty.with (Pty.DOWN, 2)});
        check ("…Shift + Down marks as it moves, and the Key bar is the marks'",
               r.wait (() => chosen (r, "Three")) && look_of (r, 4, "Two") == look ("fg", "accent_bg")
               && r.bar_says ("Copy Ctrl + C   Cut Ctrl + X   Remove Delete   Unmark Esc"), r.key_bar ());
        r.type ({Pty.DELETE});
        check ("Delete removes the marked songs from the playlist, not from the disk",
               status_says (r, "Removed 2 songs from Road trip.") && rows_of (r) == "Three|Bee"
               && listed ("Road trip") == "three.wav|bee.wav" && FileUtils.test (Path.build_filename (music, "Abba", "Gold", "one.wav"), FileTest.EXISTS),
               rows_of (r));
        r.type ({Pty.ctrl ('z')});
        check ("…Ctrl + Z puts them back, in their places", status_says (r, "Put 2 songs back in Road trip.")
               && rows_of (r) == "One|Two|Three|Bee" && listed ("Road trip") == "one.wav|two.wav|three.wav|bee.wav", rows_of (r));
        r.type ({Pty.ctrl ('z')});
        check ("…and again: the move undone too", status_says (r, "Took Bee back out of Road trip.")
               && rows_of (r) == "One|Two|Three", rows_of (r));
        r.type ({Pty.ctrl ('y'), Pty.ctrl ('y'), Pty.ctrl ('y')});
        check ("Ctrl + Y does them again, then has nothing more", status_says (r, "Nothing to redo.")
               && listed ("Road trip") == "three.wav|bee.wav", listed ("Road trip"));

        // a cut waits for its paste: undoing it ends that, undoing the paste brings it back
        r.type ({Pty.ctrl ('z'), Pty.END, Pty.ctrl ('x')});
        status_says (r, "Cut Bee from Road trip. Ctrl + V pastes it.");
        r.type ({Pty.ctrl ('z')});
        check ("Ctrl + Z of a cut ends it: nothing waits to be pasted", status_says (r, "Put Bee back in Road trip.")
               && r.wait (() => !r.key_bar ().contains ("Paste")), r.key_bar ());
        r.type ({Pty.ctrl ('v')});
        check ("…so Ctrl + V doesn't put it in twice", status_says (r, "Nothing to paste yet. Ctrl + C copies the chosen song, or an album.")
               && listed ("Road trip") == "one.wav|two.wav|three.wav|bee.wav", listed ("Road trip"));
        r.type ({Pty.ctrl ('y')});
        status_says (r, "Cut Bee from Road trip. Ctrl + V pastes it.");
        r.type ({Pty.HOME, Pty.ctrl ('v')});
        var once = status_says (r, "Moved Bee to Road trip.") && listed ("Road trip") == "one.wav|bee.wav|two.wav|three.wav";
        r.type ({Pty.ctrl ('z')});
        once = once && status_says (r, "Took Bee back out of Road trip.");
        r.type ({Pty.END, Pty.ctrl ('v')});
        check ("…Ctrl + Y cuts it again, and undoing its paste lets it be pasted elsewhere",
               once && status_says (r, "Moved Bee to Road trip.") && listed ("Road trip") == "one.wav|two.wav|three.wav|bee.wav"
               && r.wait (() => !r.key_bar ().contains ("Paste")), listed ("Road trip"));

        r.type ({Pty.HOME, Pty.ctrl ('a')});
        check ("Ctrl + A marks every song",
               r.wait (() => look_of (r, 4, "Two") == look ("fg", "accent_bg") && look_of (r, 6, "Bee") == look ("fg", "accent_bg")
                            && look_of (r, 3, "One") == look ("bright", "accent_bg", true)),
               r.vt.all ());
        r.type ({Pty.ESC});
        check ("…Esc unmarks them", r.wait (() => look_of (r, 4, "Two") == look ("fg") && look_of (r, 6, "Bee") == look ("fg"))
               && r.vt.row (0).contains (" Road trip "),
               r.vt.all ());

        // playing a playlist
        r.type ({Pty.HOME, Pty.ENTER});
        check ("Enter plays the playlist on from the chosen song", plays (r, "One") && r.wait (() => chosen (r, "One")),
               r.vt.row (TITLE_Y));
        r.type ({Pty.END, Pty.ENTER});
        check ("…Bee, after Three in it", plays (r, "Bee"), r.vt.row (TITLE_Y));
        r.type ({Pty.ESC});
        check ("Esc goes back to the playlists: what plays in one gives it the glyph, the count is its songs",
               r.wait (() => chosen (r, "Road trip")) && glyph_on (r, "Road trip") == PLAY && r.vt.row (3).contains ("4 songs"),
               r.vt.all ());

        // names
        r.type ({Pty.F2});
        check ("F2: the name in the field, chosen whole", r.bar_says ("Done Enter   Cancel Esc") && r.vt.row (3).contains ("Road trip")
               && look_of (r, 3, "Road trip") == look ("bright", "accent_bg"), look_of (r, 3, "Road trip"));
        r.type ({Pty.ctrl ('c')});
        check ("…Ctrl + C puts it on the clipboard", r.wait (() => r.vt.copied == "Road trip"), r.vt.copied);
        r.type ({Pty.ctrl ('x')});
        var emptied = r.wait (() => !r.vt.row (3).contains ("Road trip"));
        r.type ({Pty.ctrl ('v'), Pty.ctrl ('v')});
        check ("…Ctrl + X cuts it, Ctrl + V pastes it, as often as it's pressed",
               emptied && r.wait (() => r.vt.row (3).contains ("Road tripRoad trip")), r.vt.row (3));
        r.type ({Pty.ctrl ('a')});
        r.type ({"Summer", Pty.ENTER});
        check ("…typing replaces it: renamed, the file too", status_says (r, "Renamed Road trip to Summer.")
               && FileUtils.test (playlist_path ("Summer"), FileTest.EXISTS) && !FileUtils.test (playlist_path ("Road trip"), FileTest.EXISTS)
               && chosen (r, "Summer"), r.vt.all ());
        r.type ({Pty.F7, "summer", Pty.ENTER});
        check ("a name that's taken, case aside, says so", status_says (r, "Couldn't make the playlist: there's a playlist called summer already. Pick another name.")
               && rows_of (r) == "Summer", r.status_line ());
        r.type ({Pty.F2, "a/b", Pty.ENTER});
        check ("…and a / says why", status_says (r, "Couldn't rename it: a name can't have a / in it."), r.status_line ());
        r.type ({Pty.ctrl ('z')});
        check ("Ctrl + Z: the name it had", status_says (r, "Renamed Summer back to Road trip.")
               && FileUtils.test (playlist_path ("Road trip"), FileTest.EXISTS), r.status_line ());

        // another player's
        write_file (Path.build_filename (music, "Playlists", "theirs.m3u"),
                    "#EXTM3U\r\n../Zed/Hits/bee.wav\r\n../Gone/gone.mp3\r\nhttp://radio.example/\r\n");
        r.type ({Pty.TAB, Pty.SHIFT_TAB});
        check ("another player's playlist shows when the view does, its songs that aren't here left out",
               r.wait (() => rows_of (r) == "Road trip|theirs") && r.vt.row (4).contains ("1 song"), rows_of (r));
        r.type ({Pty.DOWN, Pty.ctrl ('c'), Pty.UP, Pty.ENTER, Pty.END, Pty.ctrl ('v'), Pty.ESC, Pty.DOWN, Pty.DELETE});
        check ("…a playlist copies its songs; one in the Trash leaves nothing behind",
               status_says (r, "Moved theirs to the Trash.") && listed ("Road trip") == "one.wav|two.wav|three.wav|bee.wav|bee.wav"
               && rows_of (r) == "Road trip", listed ("Road trip") + " " + rows_of (r));
        r.type ({Pty.ESC});
        check ("Esc at the top closes Music, and it remembers Playlists", r.close () && r.exit_status () == 0
               && read_file (Path.build_filename (tmp, "state", "rice", "music")).contains ("\nview=playlists\n"),
               read_file (Path.build_filename (tmp, "state", "rice", "music")));

        r = start ({Path.build_filename (music, "Abba")});
        check ("a folder given: three views, no Playlists", r.shows ("4 songs") && r.vt.row (1).contains (" All  Artists  Albums ")
               && !r.vt.row (1).contains ("Playlists"), r.vt.row (1));
        var round = true;
        foreach (var view in new string[] {" Artists ", " Albums ", " All "}) {
            r.type ({Pty.TAB});
            round = round && r.wait (() => look_of (r, 1, view) == look ("crust", "accent", true));
        }
        check ("…Tab goes round the three", round, r.vt.row (1));
        r.close ();
    }

    /* What goes wrong now and then: a song twice in a playlist, one that can't be played,
     * a playlist another program writes meanwhile, names in an old encoding. */
    void rough () {
        var steps = Path.build_filename (music, "Mid", "Steps");
        foreach (var n in new string[] {"1", "2", "3"})
            song (Path.build_filename (steps, n + ".wav"), 3, {"TITLE", "Step " + n, "ARTIST", "Mid", "ALBUM", "Steps", "TRACKNUMBER", n});
        song (Path.build_filename (music, "Old", "caf\xe9.wav"), 30, {});
        FileUtils.remove (playlist_path ("Road trip"));
        string two = "../Abba/Gold/two.wav\n", bee = "../Zed/Hits/bee.wav\n", bad = "../Zed/Hits/broken.wav\n";
        write_file (playlist_path ("Aa"), "#EXTM3U\n../Mid/Steps/2.wav\n../Mid/Steps/1.wav\n");
        write_file (playlist_path ("Bb"), "#EXTM3U\n../Mid/Steps/1.wav\n../Mid/Steps/2.wav\n");
        write_file (playlist_path ("Cc"), "#EXTM3U\n../Mid/Steps/1.wav\n");
        write_file (playlist_path ("Shared"), "#EXTM3U\n" + bee + two);
        write_file (playlist_path ("Twice"), "#EXTM3U\n" + two + two + bee);
        write_file (playlist_path ("Wrong"), "#EXTM3U\n" + bad + bee + bad);

        var r = start ();
        r.shows ("6 playlists");
        r.type ({"twice", Pty.ENTER});
        r.shows ("3 songs");
        if (client != null)
            listen ();
        r.type ({Pty.ENTER});
        check ("a song twice in a row, then the next: it gets there", plays (r, "Bee", 8), r.vt.row (TITLE_Y));
        if (client != null) {
            r.wait (() => {
                while (MainContext.default ().iteration (false));
                return told.length > 0 && told[told.length - 1].has_prefix ("Bee ");
            }, 3);
            client.signal_unsubscribe (telling);
            check ("…having played twice", string.joinv (", ", told) == "Two 0, Two 1, Bee 2", string.joinv (", ", told));
        }
        r.type ({Pty.ESC, "wrong", Pty.ENTER});
        r.shows ("3 songs");
        r.type ({Pty.HOME, Pty.ENTER});
        check ("a song that can't be played, in a playlist twice: on to the one after it, not to its last place",
               status_says (r, "Couldn't play broken") && plays (r, "Bee"), r.status_line () + " " + r.vt.row (TITLE_Y));

        r.type ({Pty.END, Pty.ENTER});
        check ("…and at its last place, that's the end of it", r.wait (() => !plays (r, "Bee", 0), 4) && !r.wait (() => plays (r, "Bee", 0), 1), r.status_line () + " " + r.vt.row (TITLE_Y));

        // a playlist whose songs are on a drive that's away
        write_file (playlist_path ("Away"), "#EXTM3U\n../Gone/one.mp3\n");
        r.type ({Pty.ESC, Pty.TAB, Pty.SHIFT_TAB});
        r.wait (() => "Away" in rows_of (r));
        r.type ({"away", Pty.ENTER});
        check ("a playlist whose songs aren't here now says that, not that it's empty",
               r.wait (() => "Its song isn't in " in r.vt.all ()) && !("No songs in it yet" in r.vt.all ()), r.vt.all ());

        // the chosen row while one song goes into the next
        r.type ({Pty.ESC, "bb", Pty.ENTER});
        FileUtils.remove (playlist_path ("Away"));
        r.shows ("2 songs");
        r.type ({Pty.ENTER, Pty.ESC});
        check ("the playlist that plays stays chosen into its next song, though another has that song too",
               plays (r, "Step 1") && chosen (r, "Bb") && plays (r, "Step 2", 5) && chosen (r, "Bb") && !chosen (r, "Aa"), r.vt.all ());
        r.type ({Pty.TAB, "step", Pty.ENTER, Pty.ESC, Pty.SHIFT_TAB, Pty.HOME, Pty.DOWN, Pty.DOWN, Pty.F2});
        var naming = r.bar_says ("Done Enter   Cancel Esc") && plays (r, "Step 1") && plays (r, "Step 2", 5);
        r.type ({"Mine", Pty.ENTER});
        check ("a playlist being renamed is the one renamed, whatever plays meanwhile",
               naming && status_says (r, "Renamed Cc to Mine."), r.status_line () + " " + rows_of (r));

        r.type ({"shared", Pty.ENTER});
        r.wait (() => rows_of (r) == "Bee|Two", 2);

        // a folder that can't be written (root can write in any, so not as root)
        var lists = Path.build_filename (music, "Playlists");
        FileUtils.chmod (lists, Posix.getuid () != 0 ? 0555 : 0755);
        if (Posix.getuid () != 0) {
            r.type ({Pty.DELETE});
            check ("a playlist that can't be saved says so, and its file and its songs stay as they were",
                   status_says (r, "Couldn't save Shared: ") && listed ("Shared") == "bee.wav|two.wav" && rows_of (r) == "Bee|Two",
               r.status_line () + " " + listed ("Shared") + " " + rows_of (r));
        }
        FileUtils.chmod (lists, 0755);
        r.type ({Pty.DELETE});
        check ("…and once it can, the change is made", status_says (r, "Removed Bee from Shared.") && listed ("Shared") == "two.wav",
               r.status_line () + " " + listed ("Shared"));
        r.type ({Pty.ctrl ('z'), Pty.HOME});
        r.wait (() => rows_of (r) == "Bee|Two", 2);

        // another program writes the playlist that's open
        write_file (playlist_path ("Shared"), "#EXTM3U\n" + bee + two + "../Abba/Gold/one.wav\n");
        r.type ({Pty.DELETE});
        check ("a playlist changed on disk while it's open: read again, and nothing of it lost",
               status_says (r, "Shared changed on disk, so it was read again. Try once more.")
               && listed ("Shared") == "bee.wav|two.wav|one.wav" && rows_of (r) == "Bee|Two|One", r.status_line () + " " + listed ("Shared"));
        r.type ({Pty.HOME, Pty.DELETE});
        check ("…then it changes", status_says (r, "Removed Bee from Shared.") && listed ("Shared") == "two.wav|one.wav", listed ("Shared"));
        write_file (playlist_path ("Shared"), "#EXTM3U\n" + two + "../Abba/Gold/one.wav\n../Abba/Gold/three.wav\n");
        r.type ({Pty.ctrl ('z')});
        check ("Ctrl + Z after such a change leaves the other program's songs in it, and says why",
               status_says (r, "Couldn't undo it: Shared changed on disk since.") && listed ("Shared") == "two.wav|one.wav|three.wav"
               && rows_of (r) == "Two|One|Three", r.status_line () + " " + listed ("Shared"));
        FileUtils.remove (playlist_path ("Shared"));
        r.type ({Pty.DELETE});
        check ("a playlist that's gone from the disk isn't made again", status_says (r, "Shared isn't there any more.")
               && !FileUtils.test (playlist_path ("Shared"), FileTest.EXISTS) && r.shows ("5 playlists"), r.status_line ());

        // two in the Trash, one's name taken since
        r.type ({Pty.HOME, Pty.INSERT, Pty.INSERT, Pty.DELETE});
        check ("two marked playlists go to the Trash", status_says (r, "Moved 2 playlists to the Trash.")
               && !FileUtils.test (playlist_path ("Bb"), FileTest.EXISTS), r.status_line ());
        write_file (playlist_path ("Aa"), "#EXTM3U\n" + bee);
        r.type ({Pty.ctrl ('z')});
        check ("Ctrl + Z when one's name is taken since: that one is said, and the other is back",
               status_says (r, "Couldn't undo it: ~/Music/Playlists/Aa.m3u8 is there again.") && listed ("Aa") == "bee.wav"
               && listed ("Bb") == "1.wav|2.wav" && rows_of (r) == "Aa|Bb|Mine|Twice|Wrong", r.status_line () + " " + rows_of (r));

        // a name in an old encoding
        r.type ({Pty.TAB, "caf", Pty.ENTER});
        check ("a song whose name isn't UTF-8 plays, and is remembered", plays (r, "caf\xef\xbf\xbd") && !r.ended, r.vt.all ());
        r.type ({Pty.ESC, Pty.ESC});
        check ("…and Music closes as ever, with nothing to complain of", r.close () && r.exit_status () == 0
               && !read_file (r.err_path).contains ("CRITICAL") && !read_file (r.err_path).contains ("assertion"), read_file (r.err_path));
        check ("…its name in the state as the disk has it",
               read_file (Path.build_filename (tmp, "state", "rice", "music")).has_prefix ("song=" + music + "/Old/caf\xe9.wav\n"),
               read_file (Path.build_filename (tmp, "state", "rice", "music")));
    }

    /* What's in a playlist's file is yours: its lines, its name, its place among the marks. */
    void kept () {
        foreach (var n in new string[] {"Aa", "Bb", "Mine", "Twice", "Wrong"})
            FileUtils.remove (playlist_path (n));
        var lists = Path.build_filename (music, "Playlists");
        var mine = "#EXTM3U\r\n#PLAYLIST:Drive\r\n# side one\r\n#EXTVLCOPT:start-time=30\r\n../Mid/Steps/1.wav\r\n../Mid/Steps/2.wav\r\n";
        write_file (playlist_path ("Lines"), mine);
        write_file (playlist_path ("B"), "#EXTM3U\n");
        write_file (playlist_path ("C"), "#EXTM3U\n");
        var r = start ();
        r.shows ("songs");
        r.type ({Pty.SHIFT_TAB});
        r.shows ("3 playlists");
        r.type ({Pty.HOME, Pty.INSERT, Pty.F2, "0first", Pty.ENTER});   // B marked, C renamed: it's the first row now
        check ("a rename takes the marks away: the rows have another order", status_says (r, "Renamed C to 0first.")
               && rows_of (r) == "0first|B|Lines" && !r.wait (() => r.key_bar ().contains ("Unmark"), 0.2)
               && r.wait (() => chosen (r, "0first")), r.vt.all ());
        r.type ({Pty.END, Pty.DELETE});
        check ("…so Delete takes the chosen one", status_says (r, "Moved Lines to the Trash.") && rows_of (r) == "0first|B", r.status_line ());
        r.type ({Pty.ctrl ('z')});
        status_says (r, "Put Lines back from the Trash.");
        r.type ({Pty.HOME, Pty.DOWN, Pty.DOWN, Pty.ENTER});
        r.shows ("2 songs");
        r.type ({Pty.DELETE});
        var without = status_says (r, "Removed Step 1 from Lines.")
                      && read_file (playlist_path ("Lines")) == mine.replace ("#EXTVLCOPT:start-time=30\r\n../Mid/Steps/1.wav\r\n", "")
                                                                    .replace ("../Mid/Steps/2", "#EXTINF:3,Mid - Step 2\r\n../Mid/Steps/2");
        r.type ({Pty.ctrl ('z')});
        check ("Undo in a playlist gives its file back letter for letter: comments, the list's name, line ends",
               without && status_says (r, "Put Step 1 back in Lines.") && read_file (playlist_path ("Lines")) == mine,
               read_file (playlist_path ("Lines")));
        if (Posix.getuid () != 0) {
            r.type ({Pty.HOME, Pty.DELETE});
            status_says (r, "Removed Step 1 from Lines.");
            FileUtils.chmod (lists, 0555);
            r.type ({Pty.ctrl ('z')});
            var couldnt = status_says (r, "Couldn't undo it: ");
            FileUtils.chmod (lists, 0755);
            r.type ({Pty.ctrl ('z')});
            check ("an Undo that couldn't be is still the next one", couldnt && status_says (r, "Put Step 1 back in Lines.")
                   && read_file (playlist_path ("Lines")) == mine, r.status_line () + " " + rows_of (r));
        }
        r.type ({Pty.ESC, Pty.HOME, Pty.F2, "moved", Pty.ENTER});   // 0first renamed, and another one takes its name
        status_says (r, "Renamed 0first to moved.");
        write_file (playlist_path ("0first"), "#EXTM3U\n");
        r.type ({Pty.ctrl ('z')});
        check ("an Undo whose name is taken says what to do",
               status_says (r, "Couldn't undo it: 0first is taken now. Rename that one, then this one by hand."), r.status_line ());
        r.type ({Pty.HOME, Pty.F2, "0other", Pty.ENTER});   // what it said, in Music itself
        status_says (r, "Renamed 0first to 0other.");
        r.type ({Pty.END, Pty.F2, "0first", Pty.ENTER});
        check ("…and doing that works", status_says (r, "Renamed moved to 0first.") && read_file (playlist_path ("0other")) == "#EXTM3U\n",
               r.status_line () + " " + rows_of (r));
        r.type ({Pty.ctrl ('z')});
        status_says (r, "Renamed 0first back to moved.");
        r.type ({Pty.ctrl ('z')});
        status_says (r, "Renamed 0other back to 0first.");
        FileUtils.remove (playlist_path ("0first"));
        r.type ({Pty.ctrl ('z')});
        check ("…and the Undo still works once the name is free", status_says (r, "Renamed moved back to 0first."), r.status_line ());
        r.type ({Pty.ESC, Pty.ESC});
        r.close ();

        // a name in an old encoding, and back
        foreach (var n in new string[] {"0first", "B", "Lines"})
            FileUtils.remove (playlist_path (n));
        var latin = Path.build_filename (lists, "caf\xe9.m3u8");
        write_file (latin, "#EXTM3U\n");
        r = start ();
        r.shows ("1 playlist");   // it opens on the view it was left on
        r.type ({Pty.F2, "zed", Pty.ENTER});
        var renamed = status_says (r, "Renamed caf\xef\xbf\xbd to zed.") && FileUtils.test (playlist_path ("zed"), FileTest.EXISTS);
        r.type ({Pty.ctrl ('z')});
        check ("Undo of a rename gives the very name back, in its old encoding", renamed && status_says (r, "Renamed zed back to ")
               && FileUtils.test (latin, FileTest.EXISTS), r.status_line ());
        r.type ({Pty.ESC, Pty.ESC});
        r.close ();
        FileUtils.remove (latin);

        // the song it was on can't be played any more: the next one waits, as that one would have
        var state = Path.build_filename (tmp, "state", "rice", "music");
        write_file (state, "song=" + music + "/Zed/Hits/broken.wav\nat=0\nvolume=100\nview=all\n");
        song (Path.build_filename (music, "Zed", "Hits", "zz.wav"), 30, {});   // one after it
        r = start ();
        r.shows ("zz");
        check ("opened on a song that can't be played, it doesn't start the next one by itself",
               status_says (r, "Couldn't play broken") && !r.wait (() => r.key_bar ().contains ("Pause Space"), 0.6), r.key_bar ());
        r.type ({Pty.ESC});
        r.close ();

        // no songs (their drive is away), and a playlist
        var away = Path.build_filename (home, "Away");
        FileUtils.rename (music, away);
        DirUtils.create_with_parents (lists, 0755);
        write_file (playlist_path ("Kept"), "#EXTM3U\n../Zed/Hits/bee.wav\n");
        r = start ();
        r.shows ("No songs in ~/Music yet.");
        r.type ({Pty.SHIFT_TAB});
        check ("with no songs there, the playlists still show: no key takes one that can't be seen",
               r.wait (() => rows_of (r) == "Kept"), r.vt.all ());
        r.type ({Pty.ESC});
        r.close ();
        FileUtils.remove (playlist_path ("Kept"));
        DirUtils.remove (lists);
        DirUtils.remove (music);
        FileUtils.rename (away, music);
    }

    int main (string[] args) {
        try {
            tree = Path.get_dirname (Path.get_dirname (Path.get_dirname (FileUtils.read_link ("/proc/self/exe"))));
            tmp = DirUtils.make_tmp ("music-test-XXXXXX");
        } catch (Error e) {
            check ("a folder of the checks' own", false, e.message);
            return 1;
        }
        if (!FileUtils.test (Path.build_filename (tree, "bin", "music"), FileTest.IS_EXECUTABLE)) {
            check ("bin/music is built", false, "make it first: make bin/music");
            return 1;
        }
        root = Path.build_filename (tmp, "root");
        home = Path.build_filename (tmp, "home");
        music = Path.build_filename (home, "Music");
        write_file (Path.build_filename (root, "rice.toml"), "[input]\nrepeat_delay = 100\n");
        write_file (Path.build_filename (root, "desktop", "theme.ini"), theme_ini ());
        foreach (var d in new string[] {"data", "state", "cache", "run", "config"})
            DirUtils.create_with_parents (Path.build_filename (tmp, d), 0700);
        DirUtils.create_with_parents (music, 0755);
        Environment.set_variable ("HYPPUCCIN_ROOT", root, true);
        Tui.set_linux_console (false);
        Tui.set_cells_rule (Tui.Cells.KITTY);
        pal = new Tui.Palette (Tui.ColourDepth.TRUECOLOR);
        bus = "";
        var address = Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS") ?? "";
        if (address != "") {
            try {
                client = new DBusConnection.for_address_sync (address, DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                                       | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
                bus = address;
            } catch (Error e) {
                client = null;
            }
        }
        if (bus == "")
            stdout.printf ("# no session bus of the checks' own: what the bar sees isn't checked\n");

        commands ();
        empty ();
        list_and_playing ();
        given ();
        console ();
        views ();
        playlists ();
        late_names ();
        rough ();
        kept ();
        picked_early ();

        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
        } catch (SpawnError e) {
        }
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
