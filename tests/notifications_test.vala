/* The notifications' checks (bin/notifications and notice, store, popups, centre, and
 * ./test quick's notification groups), for ./test. Each check is a line, "PASS name" or
 * "FAIL name<TAB>detail".
 *
 *   notifications-test TREE          TREE: the scratch copy, built there (make test), with
 *                                    its drawn kit.css and theme.ini; on a session bus of
 *                                    its own (dbus-run-session), where nothing can start
 *   notifications-test TREE waits FILE
 *                                    an app that waits for its answer (the restart check):
 *                                    its id goes into FILE, the answer to stdout
 *
 * The service runs in this process, so its insides can be looked at; bin/notifications is what the commands run, a second
 * one, and the one that restarts. The real org.freedesktop.Notifications is never
 * reached, and nothing here reaches your centre. Every window is the tests' kind
 * (RICE_TEST_WINDOWS: class rice-test, which Hyprland keeps on a hidden workspace). This
 * process and the programs it starts have folders of their own (state, runtime), so
 * your do not disturb and the notifications kept over a restart are never touched;
 * links, the clipboard and hyprctl are stand-ins on PATH. */

namespace NotificationsTest {
    string tree;
    int failed = 0;
    string own;            // this run's own folder: runtime, state, stand-ins
    string stand;          // the stand-ins (first on PATH)
    string real_runtime;   // the session's XDG_RUNTIME_DIR, for read-only hyprctl
    string? hyprctl;       // the real one, for read-only questions
    DBusConnection apps;   // the apps' own connection to the bus
    Notifications.Service it;

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            print ("PASS %s\n", name);
        } else {
            print ("FAIL %s\t%s\n", name, (detail ?? "").make_valid ().replace ("\n", " "));
            failed++;
        }
        stdout.flush ();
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

    void settle (double seconds = 0.15) {
        wait_until (() => false, seconds);
    }

    string joined (string[] words, string between = " | ") {
        return string.joinv (between, (string?[]) words);
    }

    bool has (string[] words, string word) {
        foreach (var w in words)
            if (w == word)
                return true;
        return false;
    }

    // ── On the bus, as an app ──

    class Heard : Object {
        public string signal;
        public Variant values;
    }

    GenericArray<Heard> heard;

    /* Every signal they send, as any app on the bus hears it. */
    void listen () {
        heard = new GenericArray<Heard> ();
        foreach (var iface in new string[] {Notifications.BUS, Notifications.OWN}) {
            apps.signal_subscribe (null, iface, null, null, null, DBusSignalFlags.NONE, (c, sender, path, i, name, v) => {
                var h = new Heard ();
                h.signal = name;
                h.values = v;
                heard.add (h);
            });
        }
    }

    /* Whether that signal was heard with those values. */
    bool heard_it (string signal, Variant values) {
        foreach (var h in heard)
            if (h.signal == signal && h.values.equal (values))
                return true;
        return false;
    }

    string last_heard (int n = 3) {
        string[] said = {};
        for (var i = int.max (0, (int) heard.length - n); i < heard.length; i++)
            said += heard[i].signal + " " + heard[i].values.print (false);
        return joined (said);
    }

    /* A call on the bus, as an app makes it. → its answer, or null (error: why). */
    Variant? call (string method, Variant? params = null, bool ours = false, out string? error = null) {
        Variant? answer = null;
        string? why = null;
        var done = false;
        apps.call.begin (Notifications.BUS, ours ? Notifications.OWN_PATH : Notifications.PATH,
                         ours ? Notifications.OWN : Notifications.BUS, method, params, null, DBusCallFlags.NONE, 5000,
                         null, (o, res) => {
            try {
                answer = apps.call.end (res);
            } catch (Error e) {
                why = e.message;
            }
            done = true;
        });
        wait_until (() => done, 6);
        error = why;
        return answer;
    }

    Variant hints (string[] keys = {}, Variant[] values = {}) {
        var b = new VariantBuilder (new VariantType ("a{sv}"));
        for (var i = 0; i < keys.length; i++)
            b.add ("{sv}", keys[i], values[i]);
        return b.end ();
    }

    Variant notify_params (string app, uint replaces, string icon, string summary, string body, string[] actions,
                           Variant hints, int timeout) {
        return new Variant.tuple ({new Variant.string (app), new Variant.uint32 (replaces), new Variant.string (icon),
                                   new Variant.string (summary), new Variant.string (body), new Variant.strv (actions),
                                   hints, new Variant.int32 (timeout)});
    }

    /* Notify, as an app does. → the id */
    uint send (string summary = "Title", string body = "", string app = "Test", uint replaces = 0, string icon = "",
               string[] actions = {}, int timeout = -1, Variant? given = null) {
        var r = call ("Notify", notify_params (app, replaces, icon, summary, body, actions, given ?? hints (), timeout));
        return r == null ? 0 : r.get_child_value (0).get_uint32 ();
    }

    void close_it (uint id) {
        call ("CloseNotification", new Variant ("(u)", id));
    }

    /* (count, dnd) the bell asks for */
    string state () {
        var r = call ("State", null, true);
        return r == null ? "none" : r.print (false);
    }

    // ── Looking at it ──

    Store.Store store () {
        return it.store;
    }

    Popups.Popups popups () {
        return (Popups.Popups) it.store.popups;
    }

    Centre.Centre centre () {
        return (Centre.Centre) it.store.centre;
    }

    /* The titles on screen, the newest on top. */
    string shown () {
        string[] out_titles = {};
        for (var fade = popups ().column.get_first_child (); fade != null; fade = fade.get_next_sibling ())
            if (((Gtk.Revealer) fade).reveal_child)
                out_titles += ((Popups.NoticeBox) ((Gtk.Revealer) fade).get_child ()).notice.summary;
        return joined (out_titles);
    }

    string[] waiting_list () {
        string[] titles = {};
        foreach (var n in store ().waiting ())
            titles += n.summary;
        return titles;
    }

    string waiting () {
        return joined (waiting_list ());
    }

    Popups.NoticeBox box_of (uint id) {
        return (Popups.NoticeBox) popups ().boxes[id].get_child ();
    }

    void walk_into (Gtk.Widget w, GenericArray<Gtk.Widget> found) {
        found.add (w);
        for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
            walk_into (c, found);
    }

    GenericArray<Gtk.Widget> walk (Gtk.Widget w) {
        var found = new GenericArray<Gtk.Widget> ();
        walk_into (w, found);
        return found;
    }

    string[] texts (Gtk.Widget root) {
        string[] found = {};
        foreach (var w in walk (root))
            if (w is Gtk.Label && w.visible && ((Gtk.Label) w).get_text () != "")
                found += ((Gtk.Label) w).get_text ();
        return found;
    }

    int index_of (string[] words, string word) {
        for (var i = 0; i < words.length; i++)
            if (words[i] == word)
                return i;
        return -1;
    }

    /* The button with that label or tooltip under root, or null. */
    Gtk.Button? button_named (Gtk.Widget root, string name) {
        foreach (var w in walk (root))
            if (w is Gtk.Button && (((Gtk.Button) w).label == name || w.tooltip_text == name))
                return (Gtk.Button) w;
        return null;
    }

    /* Press the button with that label or tooltip under root. */
    void press (Gtk.Widget root, string name) {
        var b = button_named (root, name);
        if (b != null)
            b.clicked ();
    }

    /* w's event controller of that kind (and phase), to give it an event as GTK would. */
    Gtk.EventController? controller (Gtk.Widget w, Type kind, Gtk.PropagationPhase? phase = null) {
        var found = w.observe_controllers ();
        for (uint i = 0; i < found.get_n_items (); i++) {
            var c = (Gtk.EventController) found.get_item (i);
            if (c.get_type ().is_a (kind) && (phase == null || c.propagation_phase == phase))
                return c;
        }
        return null;
    }

    // ── The programs ──

    class Ran : Object {
        public int status = -1;
        public string out_text = "";
        public string err_text = "";
    }

    /* A command run while the main loop goes on (the service answers it), given `seconds`. */
    Ran run (string[] argv, double seconds = 10, string[]? env = null) {
        var r = new Ran ();
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE
                                                   | SubprocessFlags.STDIN_INHERIT);
            if (env != null)
                launcher.set_environ (env);
            var p = launcher.spawnv (argv);
            var done = false;
            p.communicate_utf8_async.begin (null, null, (o, res) => {
                try {
                    string? o_text, e_text;
                    p.communicate_utf8_async.end (res, out o_text, out e_text);
                    r.out_text = o_text ?? "";
                    r.err_text = e_text ?? "";
                } catch (Error e) {
                    r.err_text = e.message;
                }
                done = true;
            });
            if (!wait_until (() => done, seconds)) {
                p.force_exit ();
                r.err_text = "timed out";
                return r;
            }
            r.status = p.get_if_exited () ? p.get_exit_status () : 128 + p.get_term_sig ();
        } catch (Error e) {
            r.err_text = e.message;
        }
        return r;
    }

    string program () {
        return Path.build_filename (tree, "bin/notifications");
    }

    Ran notifications (string[] args) {
        string[] argv = {program ()};
        foreach (var a in args)
            argv += a;
        return run (argv);
    }

    void put (string path, string text) {
        try {
            DirUtils.create_with_parents (Path.get_dirname (path), 0755);
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            printerr ("%s\n", e.message);
        }
    }

    void stand_in (string name, string body) {
        var path = Path.build_filename (stand, name);
        put (path, "#!/bin/sh\n" + body);
        FileUtils.chmod (path, 0755);
    }

    string noted (string name) {
        return Common.read (Path.build_filename (own, name + ".noted")) ?? "";
    }

    /* A read-only question to the real Hyprland: its JSON, or null. */
    Json.Node? ask_hyprland (string what) {
        if (hyprctl == null || Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") == null)
            return null;
        var env = Environ.set_variable (Environ.get (), "XDG_RUNTIME_DIR", real_runtime);
        for (var i = 0; i < 3; i++) {   // a busy computer can be too late once
            var r = run ({hyprctl, "-j", what}, 5, env);
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (r.out_text);
                if (parser.get_root () != null)
                    return parser.get_root ();
            } catch (Error e) {
            }
        }
        return null;
    }

    string[] on_screen; // what of this program was seen outside the tests' workspace, and when
    int looks_taken = 0;
    int seen_hidden = 0;   // the looks that saw a window in it: one with nothing there yet proves nothing

    /* Whether a window of this program is on the tests' workspace. */
    bool hidden_there () {
        var clients = ask_hyprland ("clients");
        if (clients == null)
            return false;
        foreach (var c in clients.get_array ().get_elements ()) {
            var o = c.get_object ();
            if (o.get_int_member ("pid") == (int) Posix.getpid ()
                && o.get_object_member ("workspace").get_string_member ("name").has_prefix ("special:rice-tests"))
                return true;
        }
        return false;
    }

    /* Asks Hyprland for this program's layers and windows, now. */
    void nowhere_seen (string when, bool window = true) {
        for (var i = 0; i < (window && hyprctl != null ? 20 : 1); i++) {   // a busy computer takes a while to show it
            settle ();
            if (hidden_there ()) {
                seen_hidden++;
                break;
            }
        }
        var pid = ((int) Posix.getpid ()).to_string ();
        var layers = ask_hyprland ("layers");
        var clients = ask_hyprland ("clients");
        if (layers == null || clients == null)
            return;
        looks_taken++;
        layers.get_object ().foreach_member ((o, name, mon) => {
            mon.get_object ().get_object_member ("levels").foreach_member ((o2, level, list) => {
                foreach (var ly in list.get_array ().get_elements ())
                    if (ly.get_object ().get_int_member ("pid").to_string () == pid)
                        on_screen += ly.get_object ().get_string_member ("namespace") + " " + when;
            });
        });
        foreach (var c in clients.get_array ().get_elements ()) {
            var o = c.get_object ();
            if (o.get_int_member ("pid").to_string () != pid)
                continue;
            if (!o.get_object_member ("workspace").get_string_member ("name").has_prefix ("special:rice-tests"))
                on_screen += o.get_string_member ("class") + " on " + o.get_object_member ("workspace").get_string_member ("name") + " " + when;
        }
    }

    // ── What an app sends (notice), without the bus ──

    void words () {
        string[,] cases = {
            {"plain", "plain", "plain text stays"},
            {"<b>bold</b> and <u>under</u>", "<b>bold</b> and <u>under</u>", "bold and underline stay"},
            {"<i>slanted</i>", "slanted", "italic goes, its words stay (Type)"},
            {"5 < 6 & 7 > 2", "5 &lt; 6 &amp; 7 &gt; 2", "what isn't markup shows as it was written"},
            {"AT&amp;T &lt;3", "AT&amp;T &lt;3", "what's escaped already isn't escaped twice"},
            {"<b>never closed", "<b>never closed</b>", "a tag left open is closed"},
            {"<b><u>crossed</b></u>", "<b><u>crossed</u></b>", "crossed tags come out right"},
            {"closed</b> only", "closed only", "a closing tag on its own goes"},
            {"<a href='https://a.b/?x=1&amp;y=2'>go</a>", "<a href=\"https://a.b/?x=1&amp;y=2\">go</a>", "a link to the web stays"},
            {"<a href='file:///etc/passwd'>go</a>", "go", "a link to a file doesn't"},
            {"<a href='javascript:x'>go</a>", "go", "nor one to a program"},
            {"one<br/>two", "one\ntwo", "a line break is one"},
            {"a\x01" + "b\x1f" + "c", "abc", "control characters go"},   // (a NUL can't be in a bus's string)
            {"10\u00a0km", "10\u00a0km", "a no-break space stays"},
            {"<script>x</script>", "&lt;script&gt;x&lt;/script&gt;", "an unknown tag shows as it was written"}
        };
        for (var i = 0; i < cases.length[0]; i++) {
            string plain;
            string? image;
            var got = Notice.markup (cases[i, 0], out plain, out image);
            check ("words: " + cases[i, 2], got == cases[i, 1], got);
            var lab = new Gtk.Label (null);
            lab.set_markup (got);   // what GTK can't read, it leaves empty
            check ("words: …and GTK can draw it (%s)".printf (cases[i, 2]), lab.get_text () == plain && plain != "",
                   lab.get_text ());
        }
        string[,] codes = {
            {"Your code is 482 913. It works for 10 minutes.", "", "482913"},
            {"G-123456 is your Google verification code", "", "123456"},
            {"Code for the card ending in 4821: 551903", "", "551903"},
            {"1234", "Your PIN", "1234"},
            {"The meeting is on 12-17-2026 at 1500", "", ""},
            {"12345 people like this", "", ""},
            {"Your verification is on 2026-12-17", "", ""},
            {"The code costs 1500,50", "", ""}
        };
        for (var i = 0; i < codes.length[0]; i++) {
            var n = new Notice.Notice ();
            n.summary = codes[i, 1];
            n.plain = codes[i, 0];
            var got = n.code;
            var said = (codes[i, 1] + " " + codes[i, 0]).strip ();
            var name = said.char_count () > 44 ? said.substring (0, said.index_of_nth_char (44)) : said;
            check ("a code to copy: " + name, (got ?? "") == codes[i, 2], got ?? "None");
        }
    }

    Variant pixels (int width, int height, int stride, bool alpha, int bits, int channels, uint8[] data) {
        return new Variant.tuple ({new Variant.int32 (width), new Variant.int32 (height), new Variant.int32 (stride),
                                   new Variant.boolean (alpha), new Variant.int32 (bits), new Variant.int32 (channels),
                                   new Variant.from_bytes (VariantType.BYTESTRING, new Bytes (data), true)});
    }

    void pictures () {
        var raw = new uint8[3 * 100 * 60];
        for (var i = 0; i < raw.length; i += 3) {
            raw[i] = 200;
            raw[i + 1] = 100;
            raw[i + 2] = 50;
        }
        var p = Notice.picture_data (pixels (100, 60, 300, false, 8, 3, raw), {48, 48});
        var first = p == null ? "None" : "%u %u %u %u".printf (p.data.get (0), p.data.get (1), p.data.get (2), p.data.get (3));
        check ("a picture as pixels comes in, with its colours", first == "200 100 50 255", first);
        var big = Notice.picture_data (pixels (400, 200, 1600, true, 8, 4, new uint8[400 * 200 * 4]), {48, 48});
        var size = big == null ? "None" : "%d×%d".printf (big.width, big.height);
        check ("a big one is kept at twice the size it's shown at", size == "192×96", size);
        check ("a picture that can't be right is left out: fewer bytes than it says",
               Notice.picture_data (pixels (100, 60, 300, false, 8, 3, raw[0:500]), {48, 48}) == null);
        check ("a picture that can't be right is left out: rows shorter than its width",
               Notice.picture_data (pixels (100, 60, 100, false, 8, 3, raw), {48, 48}) == null);
        check ("a picture that can't be right is left out: no width",
               Notice.picture_data (pixels (0, 60, 300, false, 8, 3, raw), {48, 48}) == null);
        check ("a picture that can't be right is left out: a negative height",
               Notice.picture_data (pixels (100, -1, 300, false, 8, 3, raw), {48, 48}) == null);
        check ("a picture that can't be right is left out: 16 bits a colour",
               Notice.picture_data (pixels (100, 60, 300, false, 16, 3, raw), {48, 48}) == null);
        check ("a picture that can't be right is left out: channels that don't fit",
               Notice.picture_data (pixels (100, 60, 300, true, 8, 3, raw), {48, 48}) == null);
        var pipe = Path.build_filename (own, "pipe");
        Posix.mkfifo (pipe, 0600);
        var started = get_monotonic_time ();
        check ("a pipe given as a picture isn't waited for", Notice.picture_file (pipe, {48, 48}) == null
               && get_monotonic_time () - started < TimeSpan.SECOND);
        var vast = Path.build_filename (own, "vast.png");
        plain_png (vast, 9000, 9000);
        check ("a small file with far too many pixels in it isn't opened", Notice.picture_file (vast, {48, 48}) == null);
        plain_png (vast, 900, 900);
        check ("…and one with fewer is", Notice.picture_file (vast, {48, 48}) != null);
        check ("nor is a picture that's gone missed", Notice.picture_file ("/nowhere/at/all.png", {48, 48}) == null);
    }

    /* A black PNG, one bit a pixel. */
    void plain_png (string path, uint32 width, uint32 height) {
        var all = new ByteArray ();
        all.append ({0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'});
        var size = new ByteArray ();
        foreach (var n in new uint32[] {width, height})
            for (var by = 24; by >= 0; by -= 8)
                size.append ({(uint8) (n >> by)});
        size.append ({1, 0, 0, 0, 0});
        var rows = new uint8[height * (1 + (width + 7) / 8)];
        try {
            var packed = new MemoryOutputStream.resizable ();
            var zipped = new ConverterOutputStream (packed, new ZlibCompressor (ZlibCompressorFormat.ZLIB));
            zipped.write_all (rows, null);
            zipped.close ();
            png_part (all, "IHDR", size.data);
            png_part (all, "IDAT", packed.steal_as_bytes ().get_data ());
            png_part (all, "IEND", {});
            FileUtils.set_data (path, all.data);
        } catch (Error e) {
            check ("a picture for the checks", false, e.message);
        }
    }

    void png_part (ByteArray all, string kind, uint8[] data) {
        var part = new ByteArray ();
        part.append (kind.data);
        if (data.length > 0)
            part.append (data);
        uint32 crc = uint32.MAX;
        foreach (var b in part.data) {
            crc ^= b;
            for (var i = 0; i < 8; i++)
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 3988292384u : crc >> 1;
        }
        crc = ~crc;
        for (var by = 24; by >= 0; by -= 8)
            all.append ({(uint8) ((uint32) data.length >> by)});
        all.append (part.data);
        for (var by = 24; by >= 0; by -= 8)
            all.append ({(uint8) (crc >> by)});
    }

    /* What an app sends may be far bigger than what shows: it never holds the service up. */
    void too_much () {
        var padded = Notice.picture_data (pixels (48, 48, 60000, true, 8, 4, new uint8[3000000]), {48, 48});
        check ("a small picture sent with far more than its pixels keeps only those",
               padded != null && padded.data.length == 48 * 48 * 4, padded == null ? "None" : @"$(padded.data.length) bytes");
        var wide = new Notice.Notice ();
        wide.summary = "a banner";
        wide.picture = Notice.picture_data (pixels (800, 96, 3200, true, 8, 4, new uint8[800 * 96 * 4]), {48, 48});
        var s = alone ();
        s.notify (wide);
        var started = get_monotonic_time ();
        s.save ();
        var took = (get_monotonic_time () - started) / 1000;
        check ("a wide picture is kept for a restart in no time", wide.picture != null && took < 1000, @"$took ms");
        Common.remove (Store.saved_file ());
        var address = "file:///" + string.nfill (400000, 'x');
        started = get_monotonic_time ();
        var path = Notice.local_path (address);
        took = (get_monotonic_time () - started) / 1000;
        check ("an endless address of a picture is read in no time", path != null && path.length == 400001 && took < 1000,
               @"$took ms");
        var asks = new Notice.Notice ();
        uint replaces;
        string[] many = {};
        for (var k = 0; k < 200; k++) {
            many += "key %d".printf (k);
            many += "Label %d".printf (k);
        }
        asks = Notice.read (notify_params ("Test", 0, "", "Asks a lot", "", many, hints (), 0), out replaces);
        var box = new Popups.NoticeBox (asks, (key) => {}, () => {}, "Put away", true);
        int min, high, mb, nb;
        box.measure (Gtk.Orientation.VERTICAL, Popups.WIDTH (), out min, out high, out mb, out nb);
        check ("one with two hundred actions still fits on the screen", asks.actions.length > 0
               && high <= Popups.Popups.room (), @"$high > $(Popups.Popups.room ()), $(asks.actions.length) actions");
        check ("an icon's file that's gone is no icon, never a broken picture",
               Popups.app_icon ("/nowhere/at/all.svg", 48) == null);
    }

    /* A store of its own, which shows nothing. */
    Store.Store alone () {
        var s = new Store.Store ((sig, values) => {});
        var nothing = new Nothing ();
        s.popups = nothing;
        s.centre = nothing;
        return s;
    }

    /* The store on its own: what's kept, what goes, and what a restart brings back. */
    void keeping () {
        var s = alone ();
        for (var k = 0; k < Store.KEPT; k++) {
            var crit = new Notice.Notice ();
            crit.urgency = Notice.CRITICAL;
            crit.at = k;
            s.notify (crit);
        }
        var n = new Notice.Notice ();
        n.at = 1000;
        var id = s.notify (n);
        check ("the newest is kept, even among a hundred critical ones", s.find (id) == n && s.all.length == Store.KEPT,
               @"$(s.all.length)");
        s = alone ();
        s.dnd = true;
        var moment = new Notice.Notice ();
        moment.transient = true;
        id = s.notify (moment);
        var stays = new Notice.Notice ();
        s.notify (stays, id);   // before the first one has gone
        settle (0.05);
        check ("do not disturb: what takes the place of one only for the moment stays", s.find (id) == stays);

        s = alone ();
        var odd = new Notice.Notice ();
        odd.summary = "“Größe” ☕ 🔥 \"quoted\" back\\slash";
        odd.body = "one\ntwo\tthree\r   \x7f 日本";
        odd.icon = "é/ü.svg";
        odd.actions.add (new Notice.Action ("clé", "Öffnen"));
        id = s.notify (odd);
        s.save ();
        var again = alone ();
        again.load ();
        var back = again.find (id);
        check ("after a restart, every letter is as it was", back != null && back.summary == odd.summary && back.body == odd.body
               && back.icon == odd.icon && back.actions[0].key == "clé" && back.actions[0].label == "Öffnen",
               back == null ? "it's gone" : back.summary + " " + back.body);

        // a picture's rows, each a little longer than its pixels
        var bytes = new uint8[2 * 16];
        for (var k = 0; k < bytes.length; k++)
            bytes[k] = (uint8) (k * 7 + 1);
        var pictured = new Notice.Notice ();
        pictured.picture = new Notice.Picture (3, 2, 16, new Bytes (bytes));
        Notice.Picture? p = null;
        try {
            p = Notice.Notice.from_saved (pictured.saved ()).picture;
        } catch (Error e) {
            printerr ("%s\n", e.message);
        }
        check ("…and so is its picture", p != null && p.width == 3 && p.height == 2 && p.stride == 16
               && p.data.compare (pictured.picture.data) == 0,
               p == null ? "None" : @"$(p.width)×$(p.height), $(p.stride) a row, $(p.data.length) bytes");

        // a restart, with one of two on the screen
        s = alone ();
        uint[] ids = {};
        foreach (var name in new string[] {"in the centre", "on screen"}) {
            var one = new Notice.Notice ();
            one.summary = name;
            ids += s.notify (one);
        }
        ((Nothing) s.popups).on_screen = {ids[1]};
        s.save (true);
        again = alone ();
        again.load ();
        check ("after a restart, only what was on the screen shows there again", again.all.length == 2
               && joined (((Nothing) again.popups).came) == "on screen", joined (((Nothing) again.popups).came));
        ((Nothing) again.popups).on_screen = {ids[1]};
        again.save ();   // as after any change
        s = alone ();
        s.load ();
        check ("…and started again any other way, none does", s.all.length == 2 && ((Nothing) s.popups).came.length == 0,
               joined (((Nothing) s.popups).came));
        Common.remove (Store.saved_file ());

        s.set_dnd (true);
        var on = alone ().dnd;
        s.set_dnd (false);
        check ("do not disturb is as you left it at the next start", on && !alone ().dnd);
    }

    /* An app's address of a picture, and its text's numbered characters, odd ones too. */
    void odd_letters () {
        string[,] addresses = {{"file:///a%20b%C3%A9", "/a bé"}, {"file:///%zz%z4%4z%41", "/%zz%z4%4zA"},
                               {"file:///a%4", "/a%4"}, {"file:///a%", "/a%"}};
        for (var i = 0; i < addresses.length[0]; i++) {
            var got = Notice.local_path (addresses[i, 0]) ?? "None";
            check ("an address's %XX is a letter only with two hex digits: " + addresses[i, 0], got == addresses[i, 1], got);
        }
        var got = Notice.unescape ("a&#1;b&#8;c&#11;d&#14;e&#31;f&#127;g&#65;");
        check ("a control character written as a number goes too", got == "abcdefgA", got.escape ());
    }

    /* The file the store keeps for a restart: when it's written, and what's in it. */
    void kept_file () {
        settle (0.4);   // what the stores before this one still had to write
        Common.remove (Store.saved_file ());
        var s = alone ();
        var n = new Notice.Notice ();
        n.summary = "kept by itself";
        var id = s.notify (n);
        check ("a change is kept by itself, a moment later",
               wait_until (() => "kept by itself" in (Common.read (Store.saved_file ()) ?? ""), 3));
        ((Nothing) s.popups).on_screen = {id};
        s.changed ();   // it will be written again in a moment
        s.save (true);
        var at_once = Common.read (Store.saved_file ()) ?? "";
        settle (0.4);
        var later = Common.read (Store.saved_file ()) ?? "";
        check ("a restart just after a change still knows what was on the screen", at_once != "" && later == at_once, later);
        Common.remove (Store.saved_file ());
    }

    Notice.Notice of_app (string app, double at, int urgency = Notice.NORMAL) {
        var n = new Notice.Notice ();
        n.app = app;
        n.key = app;
        n.at = at;
        n.urgency = urgency;
        return n;
    }

    /* The centre's order, when an app's first one isn't its newest. */
    void order_of_apps () {
        var all = new GenericArray<Notice.Notice> ();
        all.add (of_app ("Beta", 20));
        all.add (of_app ("Alpha", 10, Notice.CRITICAL));
        all.add (of_app ("Alpha", 30));
        string[] names = {};
        foreach (var g in Centre.groups (all, new GenericArray<Notice.Notice> ()))
            names += g.app;
        check ("the app with the newest one is first, also when an old critical one leads it", joined (names) == "Alpha | Beta",
               joined (names));
    }

    /* Where the store would show them, and its centre: it notes what it was given to show,
     * and whether what was kept was still there when one of them was shown. */
    class Nothing : Object, Store.OnScreen, Store.InCentre {
        public uint[] on_screen = {};   // what it says is shown
        public string[] came = {};
        public bool shown_one = false;
        public bool kept_then = false;

        public bool open {
            get {
                return false;
            }
        }

        public new void show (Notice.Notice n) {   // where one that stops the program would stop it
            shown_one = true;
            string[] more = came;
            more += n.summary;
            came = more;
            kept_then = FileUtils.test (Store.saved_file (), FileTest.EXISTS);
        }

        public void take (uint i, bool fade = true) {
        }

        public void clear () {
        }

        public uint[] shown () {
            return on_screen;
        }

        public void toggle () {
        }

        public void draw () {
        }

        public void close () {
        }
    }

    /* What was kept is read once: a file that can't be read, or a notification that stops
     * the program as it shows, doesn't meet the next start. */
    void broken_file () {
        var one = new Notice.Notice ();
        one.id = 1;
        one.summary = "x";
        string[] names = {"not from this version", "one that can't be drawn"};
        string[] kept = {"{\"last\": 1, \"quiet\": false, \"notices\": [{\"colour\": 1}], \"on_screen\": []}",
                         "{\"last\": 1, \"quiet\": false, \"on_screen\": [1], \"notices\": [%s]}".printf (
                             Common.dumps (one.saved ()))};
        for (var i = 0; i < names.length; i++) {
            var s = new Store.Store ((sig, values) => {});
            var nothing = new Nothing ();
            s.popups = nothing;
            s.centre = nothing;
            try {
                Common.write_atomic (Store.saved_file (), kept[i]);
            } catch (FileError e) {
            }
            var err = Posix.dup (2);   // it says so there: noted in a file of the checks' own
            var said_file = Path.build_filename (own, "said-on-stderr");
            var noted = Posix.open (said_file, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC, 0644);
            Posix.dup2 (noted, 2);
            s.load ();
            Posix.dup2 (err, 2);
            Posix.close (noted);
            Posix.close (err);
            foreach (var l in (Common.read (said_file) ?? "").split ("\n"))   // ./test looks for GLib's words
                if ("CRITICAL **" in l)
                    stderr.puts (l + "\n");
            var gone = !FileUtils.test (Store.saved_file (), FileTest.EXISTS);
            if (i == 1)   // shown, and gone already then
                gone = gone && nothing.shown_one && !nothing.kept_then;
            check ("a kept file that stops it is gone for the next start: " + names[i], gone);
            if (i == 0) {
                var said = Common.read (said_file) ?? "";   // stripped
                check ("…and it says why, in its own name: " + names[i],
                       said == "notifications: couldn't read the ones from before: a notification has colour, which it never keeps",
                       said);
            }
        }
    }

    // ── On the bus ──

    void spec () {
        var info = call ("GetServerInformation");
        var version = Common.read (Path.build_filename (tree, "VERSION"));
        check ("apps are told who shows them, and by which specification", info != null
               && info.get_child_value (0).get_string () == "hyppuccin" && info.get_child_value (3).get_string () == "1.3"
               && info.get_child_value (2).get_string () == version, info == null ? "none" : info.print (false));
        var can = call ("GetCapabilities");
        var caps = can == null ? new string[] {} : can.get_child_value (0).dup_strv ();
        check ("…and only what it can do (no replies typed in a notification)", has (caps, "actions")
               && has (caps, "body-markup") && !has (caps, "inline-reply"), joined (caps, " "));

        var a = send ("one");
        var b = send ("two");
        settle ();
        check ("each gets an id of its own, never 0", 0 < a && a < b, @"$a $b");
        check ("the newest is on top", shown () == "two | one", shown ());
        var same = send ("one, changed", "", "Test", a);
        check ("a notification with the id of another takes its place", same == a && shown () == "two | one, changed"
               && waiting () == "two | one, changed", shown () + " / " + waiting ());
        var level = hints ({"x-canonical-private-synchronous"}, {new Variant.string ("level")});
        var first = send ("40%", "", "Level", 0, "", {}, -1, level);
        var again = send ("45%", "", "Level", 0, "", {}, -1, level);
        var other = send ("a level of its own", "", "Other", 0, "", {}, -1, level);
        check ("the same tag from the same app does too", first == again && other != first, @"$first $again $other");
        close_it (b);
        settle ();
        check ("an app can close its own: off the screen, out of the centre", !("two" in shown ())
               && !has (waiting_list (), "two") && heard_it ("NotificationClosed", new Variant ("(uu)", b, 3)),
               last_heard ());
        var n = heard.length;
        string? why;
        call ("CloseNotification", new Variant ("(u)", 99999), false, out why);
        settle ();
        check ("…and closing one that's gone is no mistake, and says nothing", why == null && heard.length == n,
               why ?? last_heard ());
        foreach (var id in new uint[] {a, first, other})
            close_it (id);
        var odd = send ("odd hints", "", "Test", 0, "", {}, -1,
                        hints ({"urgency", "value", "transient", "image-data", "desktop-entry"},
                               {new Variant.string ("high"), new Variant.int32 (400), new Variant.int32 (0),
                                new Variant.string ("no"), new Variant.string ("../../etc/passwd")}));
        var o = store ().find (odd);
        var seen = o == null ? "none" : "%d %s %s %s".printf (o.urgency, o.value == null ? "None" : ((int) o.value).to_string (),
                                                              o.transient.to_string (), o.picture == null ? "None" : "a picture");
        check ("hints of the wrong kind are passed over, a level stays within 0 to 100", seen == "1 100 false None", seen);
        close_it (odd);
        var long = string.nfill (20000, 'x');
        var big = send ("huge", "", "Test", 0, long, {long, "Too much", "ok", "Fine"}, -1,
                        hints ({"desktop-entry", "x-canonical-private-synchronous"}, {new Variant.string (long), new Variant.string (long)}));
        var h = store ().find (big);
        check ("a name, a tag, an icon or an action's key as long as a book isn't kept", h != null && h.key == "test"
               && h.tag == "" && h.icon == "" && h.actions.length == 1 && h.actions[0].label == "Fine",
               h == null ? "none" : "%d %d %d %d".printf (h.key.length, h.tag.length, h.icon.length, (int) h.actions.length));
        close_it (big);
    }

    void times () {
        var i = send ("short", "", "Test", 0, "", {}, 150);
        var moment = send ("a moment", "", "Test", 0, "", {}, 150, hints ({"transient"}, {new Variant.boolean (true)}));
        var forever = send ("stays", "", "Test", 0, "", {}, 0);
        var crit = send ("critical", "", "Test", 0, "", {}, -1, hints ({"urgency"}, {new Variant.byte (2)}));
        var normal = send ("n");
        var low = send ("l", "", "Test", 0, "", {}, -1, hints ({"urgency"}, {new Variant.byte (0)}));
        var timeouts = "%d %d %d".printf (store ().find (crit).timeout, store ().find (normal).timeout,
                                          store ().find (low).timeout);
        check ("a critical one has no time of its own, others 8 s, quiet ones 4", timeouts == "0 8000 4000", timeouts);
        settle (0.5);
        check ("its time over, it leaves the screen, and the centre keeps it", !has (shown ().split (" | "), "short")
               && has (waiting_list (), "short"), shown () + " / " + waiting ());
        var told = false;
        foreach (var h in heard)
            if (h.signal == "NotificationClosed" && h.values.get_child_value (0).get_uint32 () == i)
                told = true;
        check ("…and its app isn't told it's closed, because it isn't", !told, last_heard (4));
        check ("one only for the moment goes for good, and its app is told it ran out", !has (waiting_list (), "a moment")
               && heard_it ("NotificationClosed", new Variant ("(uu)", moment, 1)));
        check ("one without a time stays", has (shown ().split (" | "), "stays") && has (shown ().split (" | "), "critical"));

        var held = send ("held");
        var hover = (Gtk.EventControllerMotion?) controller (box_of (held), typeof (Gtk.EventControllerMotion));
        var counted = popups ().timers.contains (held);
        hover.enter (5.0, 5.0);
        check ("it waits while the pointer is on it", counted && !popups ().timers.contains (held)
               && has (shown ().split (" | "), "held"), shown ());
        store ().find (held).timeout = 200;   // its 8 s, shorter
        hover.leave ();
        check ("…and goes after it has left", wait_until (() => !has (shown ().split (" | "), "held"), 3), shown ());
        press (box_of (forever), "Put away");
        settle ();
        check ("its × puts it away: off the screen, still in the centre", !has (shown ().split (" | "), "stays")
               && has (waiting_list (), "stays"));

        var before = call ("State", null, true);
        var count = before == null ? 0 : before.get_child_value (0).get_uint32 ();
        for (var k = 0; k < 40; k++)
            send ("many %d".printf (k), "line\nline\nline\nline", "Test", 0, "", {}, 0);
        settle ();
        var on_screen = shown ().split (" | ");
        check ("when they'd run off the screen, the oldest wait in the centre", 1 < on_screen.length && on_screen.length < 40
               && on_screen[0] == "many 39" && state () == "(%u, false)".printf (count + 40),
               "%d on screen, %u → %s".printf (on_screen.length, count, state ()));
        int min, high, mb, nb;
        popups ().column.measure (Gtk.Orientation.VERTICAL, Popups.WIDTH (), out min, out high, out mb, out nb);
        check ("…so they fit on it, at once", high <= Popups.Popups.room (), @"$high > $(Popups.Popups.room ())");
        for (var k = 0; k < 80; k++)
            send ("more %d".printf (k), "", "Test", 0, "", {}, 0);
        check ("it keeps a hundred, the latest", waiting_list ().length == Store.KEPT && has (waiting_list (), "more 79")
               && !has (waiting_list (), "short"), waiting_list ().length.to_string ());
        store ().dismiss_all ();
        store ().settle ();
    }

    void actions () {
        var i = send ("Asks", "", "Test", 0, "", {"default", "Open", "yes", "Yes", "no", "No"});
        var box = box_of (i);
        string[] labels = {};
        foreach (var b in box.buttons)
            labels += b.label;
        check ("its actions are pills, the default one is a click on it", joined (labels, " ") == "Yes No"
               && box.has_css_class ("acts"), joined (labels, " "));
        var from = heard.length;
        press (box, "Yes");
        settle ();
        string[] mine = {};
        for (var k = from; k < heard.length; k++)
            if (heard[k].signal != "Changed" && heard[k].values.get_child_value (0).get_uint32 () == i)
                mine += heard[k].signal + " " + heard[k].values.print (false);
        check ("an action reaches its app: first leave to come forward, then the action, then it's closed",
               joined (mine) == "ActivationToken (%u, 'token-1') | ActionInvoked (%u, 'yes') | NotificationClosed (%u, 2)".printf (i, i, i),
               joined (mine));
        var stays = send ("Plays", "", "Test", 0, "", {"next", "Next"}, -1, hints ({"resident"}, {new Variant.boolean (true)}));
        press (box_of (stays), "Next");
        settle ();
        check ("one that asks to stay stays", has (waiting_list (), "Plays")
               && heard_it ("ActionInvoked", new Variant ("(us)", stays, "next")));
        var plain = send ("No action");
        check ("one its app can't open does nothing on a click (Offer only what works)", !box_of (plain).has_css_class ("acts"));
        var code = send ("Your code", "It's 482 913");
        box = box_of (code);
        press (box, "Copy 482913");
        var copied = noted ("wl-copy");
        var how = noted ("wl-copy-asked");
        var said = box.buttons[box.buttons.length - 1].label;
        check ("a code can be copied, and the button says it was", copied == "482913" && said == "Copied", @"$copied $said");
        check ("…marked as a secret, so the clipboard history leaves it out", how == "--sensitive", how);
        stand_in ("wl-copy", "exit 1\n");
        press (box, "Copied");
        said = box.buttons[box.buttons.length - 1].label;
        check ("…and one that couldn't be copied isn't said to be", said == "Not copied", said);
        var link = send ("A link", "<a href='https://a.b/?x=1&amp;y=2'>go</a>");
        foreach (var w in walk (box_of (link)))
            if (w is Gtk.Label && w.has_css_class ("body"))
                ((Gtk.Label) w).activate_link ("https://a.b/?x=1&y=2");
        wait_until (() => noted ("xdg-open") != "", 3);
        check ("a link in the text opens in the browser", noted ("xdg-open") == "https://a.b/?x=1&y=2", noted ("xdg-open"));
        var opens = send ("Opens", "", "Test", 0, "", {"default", "Open"});
        var click = (Gtk.GestureClick?) controller (box_of (opens), typeof (Gtk.GestureClick));
        if (click != null)
            click.released (1, 5.0, 5.0);
        settle ();
        check ("a click on one its app can open opens it", heard_it ("ActionInvoked", new Variant ("(us)", opens, "default"))
               && !has (waiting_list (), "Opens"), last_heard ());
        store ().dismiss_all ();
        store ().settle ();
    }

    void silence () {
        var stays = send ("one that stays");
        var passing = send ("passing by", "", "Test", 0, "", {}, -1, hints ({"transient"}, {new Variant.boolean (true)}));
        settle ();
        uint counted = 0;
        bool dnd_now;
        store ().state ().get ("(ub)", out counted, out dnd_now);
        var up = shown ();
        store ().save (true);
        var both = Common.read (Store.saved_file ()) ?? "";
        store ().save ();
        var kept_ones = Common.read (Store.saved_file ()) ?? "";
        check ("one only for the moment shows, but isn't counted, nor kept past its time", "passing by" in up && counted == 1
               && "passing by" in both && !("passing by" in kept_ones) && "one that stays" in kept_ones, @"$up $counted $kept_ones");
        close_it (stays);
        close_it (passing);
        var r = notifications ({"dnd", "on"});
        settle ();
        var kept = Common.read (Store.DND ());
        var i = send ("quietly");
        var crit = send ("loudly", "", "Test", 0, "", {}, -1, hints ({"urgency"}, {new Variant.byte (2)}));
        var t = send ("for a moment", "", "Test", 0, "", {}, -1, hints ({"transient"}, {new Variant.boolean (true)}));
        settle ();
        check ("do not disturb: it goes straight to the centre", r.status == 0 && shown () == "loudly"
               && has (waiting_list (), "quietly"), r.err_text + " " + shown ());
        check ("…but for a critical one", has (shown ().split (" | "), "loudly"));
        check ("…and one only for the moment doesn't wait there", heard_it ("NotificationClosed", new Variant ("(uu)", t, 1)));
        check ("it's remembered, as a word in a file", kept == "on", kept ?? "None");
        check ("the bar hears it, and how many wait", heard_it ("Changed", new Variant ("(ub)", 2, true)), last_heard ());
        notifications ({"dnd", "toggle"});
        check ("dnd toggle turns it off again", state () == "(2, false)", state ());
        notifications ({"quiet", "on"});
        send ("in focus mode");
        settle ();
        check ("focus mode keeps them off the screen, and leaves do not disturb alone",
               !has (shown ().split (" | "), "in focus mode") && state () == "(3, false)"
               && Common.read (Store.DND ()) == "off", shown () + " " + state ());
        notifications ({"quiet", "off"});
        var back = send ("back");
        settle ();
        check ("…and then they show again", has (shown ().split (" | "), "back"), shown ());
        string[,] bad = {{"dnd", ""}, {"dnd", "maybe"}, {"open", ""}, {"show", "me"}, {"--verbose", ""}};
        for (var k = 0; k < bad.length[0]; k++) {
            string[] args = {bad[k, 0]};
            if (bad[k, 1] != "")
                args += bad[k, 1];
            var refused = notifications (args);
            check ("notifications %s: refused, on stderr, with 2".printf (joined (args, " ")), refused.status == 2
                   && "--help" in refused.err_text && refused.out_text == "", "%d %s".printf (refused.status, refused.err_text));
        }
        foreach (var n in new uint[] {i, crit, back})
            close_it (n);
        store ().dismiss_all ();
        store ().settle ();
    }

    /* desktop-shell, as the centre sees it: it notes the drawer it's asked to close. */
    [DBus (name = "org.hyppuccin.Desktop")]
    public class DesktopStandIn : Object {
        public string[] calls = {};

        public void hide (string what) throws Error {
            string[] more = calls;
            more += "Hide " + what;
            calls = more;
        }
    }

    void in_centre () {
        var a1 = send ("a old", "", "Alpha");
        var b1 = send ("b", "", "Beta", 0, "", {"default", "Open"});
        var a2 = send ("a critical", "", "Alpha", 0, "", {}, -1, hints ({"urgency"}, {new Variant.byte (2)}));
        var a3 = send ("a new", "", "Alpha");
        var desktop = new DesktopStandIn ();
        var named = false;
        try {
            apps.register_object ("/org/hyppuccin/Desktop", desktop);
        } catch (IOError e) {
            check ("the desktop's stand-in", false, e.message);
        }
        Bus.own_name_on_connection (apps, "org.hyppuccin.Desktop", BusNameOwnerFlags.NONE, () => named = true, null);
        wait_until (() => named, 3);
        settle ();
        var r = notifications ({"show"});
        settle (0.3);
        var c = centre ();
        check ("notifications show opens the centre, on a drawer's layer", r.status == 0 && c.open
               && c.win.title == "notification-centre", r.err_text);
        check ("…and takes them off the screen: they're all in it", shown () == "", shown ());
        check ("…and the bar's drawer closes: one at a time", joined (desktop.calls) == "Hide drawer", joined (desktop.calls));
        check ("…in the corner of whatever screen it's on: as far right as it goes", c.win.cx != null && (double) c.win.cx > 1e6);
        var view = c.view;
        var t = texts (view.list);
        string[] apps_shown = {};
        foreach (var x in t)
            if (x == "ALPHA" || x == "BETA")
                apps_shown += x;
        check ("by app, the one with the newest first", joined (apps_shown) == "ALPHA | BETA", joined (t));
        check ("an app's critical one shows, and the others on request", has (t, "a critical") && has (t, "2 more")
               && !has (t, "a new") && !has (t, "a old"), joined (t));
        foreach (var w in walk (view.list)) {
            if (w is Gtk.Button && has (texts (w), "2 more")) {
                ((Gtk.Button) w).clicked ();
                break;
            }
        }
        string[] a_rows = {};
        foreach (var x in texts (view.list))
            if (x.has_prefix ("a "))
                a_rows += x;
        check ("…then the newest first", joined (a_rows) == "a critical | a new | a old", joined (a_rows));
        send ("while it's open", "", "Gamma");
        settle ();
        check ("one that comes while it's open goes into it, not on the screen", shown () == ""
               && has (texts (view.list), "while it's open"));

        heard = new GenericArray<Heard> ();
        dismiss (view, "a new");
        settle ();
        t = texts (view.list);
        check ("a dismissed one turns into a line with Undo, in its place (The kit: Undo)", !has (t, "a new")
               && index_of (t, "a critical") < index_of (t, "Dismissed") && index_of (t, "Dismissed") < index_of (t, "a old")
               && index_of (t, "a critical") >= 0 && !has (waiting_list (), "a new"), joined (t));
        check ("…the bar counts it out at once", heard_it ("Changed", new Variant ("(ub)", 4, false)), last_heard ());
        var told = false;
        foreach (var h in heard)
            told = told || h.signal == "NotificationClosed";
        check ("…its app isn't told while it can come back", !told, last_heard ());
        var did = view.key (Gdk.Key.z, Gdk.ModifierType.CONTROL_MASK);
        string[] back = {};
        foreach (var x in texts (view.list))
            if (x.has_prefix ("a ") || x == "Dismissed")
                back += x;
        check ("Ctrl + Z brings it back where it was", did && joined (back) == "a critical | a new | a old", joined (back));
        check ("…and with nothing to undo, the key does nothing here", !view.key (Gdk.Key.z, Gdk.ModifierType.CONTROL_MASK));
        dismiss (view, "a new");
        dismiss (view, "b");
        settle ();
        var b_told = false;
        foreach (var h in heard)
            if (h.signal == "NotificationClosed" && h.values.get_child_value (0).get_uint32 () == b1)
                b_told = true;
        var dismissed_lines = 0;
        foreach (var x in texts (view.list))
            if (x == "Dismissed")
                dismissed_lines++;
        check ("the next change takes the Undo of the one before, and tells its app",
               heard_it ("NotificationClosed", new Variant ("(uu)", a3, 2)) && !b_told && dismissed_lines == 1, last_heard ());
        view.clear.clicked ();
        settle ();
        t = texts (view);
        var undos = 0;
        foreach (var x in t)
            if (x == "Undo")
                undos++;
        check ("Clear all asks nothing, and one line undoes it all", has (t, "Dismissed 3 notifications") && undos == 1
               && waiting () == "", joined (t));
        check ("…with nothing left to clear, it isn't offered", !view.clear.visible);
        var undo = button_named (view.list, "Undo");
        if (undo != null)
            undo.clicked ();
        check ("…and Undo brings all of it back", waiting_list ().length == 3, waiting ());

        call ("Show", null, true);
        settle ();
        check ("asked again, it closes", !c.open);
        c.toggle ();
        var esc_key = (Gtk.EventControllerKey?) controller (c.win, typeof (Gtk.EventControllerKey), Gtk.PropagationPhase.BUBBLE);
        esc_key.key_pressed (Gdk.Key.Escape, 0, 0);
        var esc = !c.open;
        c.toggle ();
        var click = (Gtk.GestureClick?) controller (c.win.outside, typeof (Gtk.GestureClick));
        click.pressed (1, 5.0, 5.0);
        check ("Esc closes it, and so does a click outside", esc && !c.open, @"$esc $(c.open)");

        // keys (DESIGN.md → Reduce effort): who'd have them is looked at, on its hidden window
        call ("Show", null, true);
        settle ();
        view = c.view;
        var at = view.where ();
        check ("it opens with the keys on the first notification", at != null && at[0] == 1, where_said (view));
        var start = at;
        key (view, Gdk.Key.Down);
        at = view.where ();
        check ("the arrows move: down to the next line", start != null && at != null && at[0] == start[0] + 1, where_said (view));
        key (view, Gdk.Key.Home);
        at = view.where ();
        check ("Home goes back to the first", at != null && at[0] == 1 && at[1] == 0, where_said (view));
        for (var k = 0; k < 40; k++)
            key (view, Gdk.Key.Down);
        var last = view.where ();
        key (view, Gdk.Key.Down);
        at = view.where ();
        check ("…and they stop at the end", last != null && at != null && at[0] == last[0] && at[1] == last[1]
               && last[0] == view.rows.length - 1, where_said (view) + " of %u".printf (view.rows.length));
        var line = -1;
        for (var k = 0; k < view.rows.length && line < 0; k++)
            if (view.rows[k][0] is Popups.NoticeBox)
                line = k;
        view.focus (line, 0);
        key (view, Gdk.Key.Right);
        var right = view.where ();
        var left_ok = key (view, Gdk.Key.Left);
        at = view.where ();
        check ("Right goes to its buttons, Left back", right != null && right[0] == line && right[1] == 1 && left_ok
               && at != null && at[0] == line && at[1] == 0, where_said (view));
        var own_key = "";
        foreach (var letter in new uint[] {Gdk.Key.d, Gdk.Key.C, Gdk.Key.@1, Gdk.Key.Delete})
            if (key (view, letter) && own_key == "")
                own_key = Gdk.keyval_name (letter);
        check ("no key of its own (Inside its own windows)", own_key == "" && waiting_list ().length == 3, own_key + " " + waiting ());
        call ("Show", null, true);
        var opens = send ("opens", "", "Delta", 0, "", {"default", "Open"});
        call ("Show", null, true);
        settle ();
        view = c.view;
        for (var k = 0; k < view.rows.length; k++) {
            if (view.rows[k][0] is Popups.NoticeBox && ((Popups.NoticeBox) view.rows[k][0]).notice.id == opens) {
                view.focus (k, 0);
                break;
            }
        }
        key (view, Gdk.Key.Return);
        settle ();
        check ("Enter picks: its app opens it, and the centre closes",
               heard_it ("ActionInvoked", new Variant ("(us)", opens, "default")) && !c.open, last_heard ());

        call ("Show", null, true);
        settle ();
        view = c.view;
        view.dnd.active = true;
        settle ();
        check ("its switch turns do not disturb on", store ().dnd && Common.read (Store.DND ()) == "on");
        call ("Dnd", new Variant ("(s)", "off"), true);
        settle ();
        check ("…and follows it when the bar turns it off", !view.dnd.active);
        view.store.dismiss_all ();
        c.close ();
        settle ();
        check ("closed, what was dismissed is gone for good, and its apps are told", store ().gone.length == 0
               && heard_it ("NotificationClosed", new Variant ("(uu)", a1, 2))
               && heard_it ("NotificationClosed", new Variant ("(uu)", a2, 2)), last_heard (4));
        c.toggle ();
        t = texts (c.view);
        check ("with none, it says so", has (t, "No notifications"), joined (t));
        c.close ();
    }

    void dismiss (Centre.View view, string title) {
        foreach (var b in view.boxes) {
            if (b.notice.summary == title) {
                press (b, "Dismiss");
                return;
            }
        }
    }

    bool key (Centre.View view, uint keyval) {
        return view.key (keyval, 0);
    }

    string where_said (Centre.View view) {
        var at = view.where ();
        return at == null ? "None" : "(%d, %d)".printf (at[0], at[1]);
    }

    /* A picture's corners are round, as every surface's are. */
    void round_picture () {
        var raw = new uint8[3 * 60 * 60];
        for (var k = 0; k < raw.length; k++)
            raw[k] = 200;
        var i = send ("pictured", "", "Test", 0, "", {}, 0, hints ({"image-data"}, {pixels (60, 60, 180, false, 8, 3, raw)}));
        Gtk.Picture? p = null;
        foreach (var w in walk (box_of (i)))
            if (w is Gtk.Picture)
                p = (Gtk.Picture) w;
        var there = p != null && wait_until (() => p.get_width () > 0 && p.get_mapped (), 3);
        check ("a notification's picture shows", there);
        if (there) {
            var shot = new Gtk.Snapshot ();
            var paint = new Gtk.WidgetPaintable (p);
            paint.snapshot (shot, p.get_width (), p.get_height ());
            var seen = p.get_native ().get_renderer ().render_texture (shot.free_to_node (), null);
            var down = new Gdk.TextureDownloader (seen);
            down.set_format (Gdk.MemoryFormat.R8G8B8A8);
            size_t stride;
            var px = down.download_bytes (out stride);
            var middle = (int) (seen.get_height () / 2 * stride) + seen.get_width () / 2 * 4;
            check ("…its corners as round as the theme's", px[middle] == 200 && px[middle + 3] == 255
                   && (px[3] < 128) == (Theme.RADIUS > 1), "%d at the corner, %d in the middle".printf (px[3], px[middle + 3]));
        }
        close_it (i);
    }

    /* One that's sent again before its time is up counts from then. */
    void time_again () {
        var i = send ("soon gone", "", "Test", 0, "", {}, 300);
        send ("stays now", "", "Test", i, "", {}, 0);
        var j = send ("soon gone too", "", "Test", 0, "", {}, 300);
        send ("stays longer", "", "Test", j, "", {}, 60000);
        settle (0.7);
        check ("one sent again keeps its new time, not the old one", shown () == "stays longer | stays now", shown ());
        close_it (i);
        close_it (j);
    }

    /* A card in the centre says how long ago it came, as time goes by. */
    void time_goes_by () {
        var n = of_app ("Test", Updates.now ());
        var card = new Popups.NoticeBox (n, (key) => {}, () => {}, "Dismiss");
        var first = card.time.get_label ();
        n.at -= 3 * 3600 + 60;
        card.tick ();
        check ("a card's time goes on as time goes by", first == "just now" && card.time.get_label () == "3 h ago",
               first + ", then " + card.time.get_label ());
    }

    /* Do not disturb, turned on with some on the screen. */
    void hushed () {
        var i = send ("on screen", "", "Test", 0, "", {}, 0);
        var crit = send ("critical", "", "Test", 0, "", {}, 0, hints ({"urgency"}, {new Variant.byte (2)}));
        call ("Dnd", new Variant ("(s)", "on"), true);
        settle ();
        check ("do not disturb takes what's on the screen off it, but a critical one", shown () == "critical"
               && has (waiting_list (), "on screen"), shown () + " / " + waiting ());
        call ("Dnd", new Variant ("(s)", "off"), true);
        close_it (i);
        close_it (crit);
    }

    /* The centre's window gives its keys to the list; a reload closes it first. */
    void centre_window () {
        var i = send ("one", "", "Alpha");
        var j = send ("two", "", "Beta");
        var c = centre ();
        c.toggle ();
        settle ();
        nowhere_seen ("with the centre open");
        var before = where_said (c.view);
        var keys = (Gtk.EventControllerKey?) controller (c.win, typeof (Gtk.EventControllerKey), Gtk.PropagationPhase.CAPTURE);
        var took = keys != null && keys.key_pressed (Gdk.Key.Down, 0, 0);
        check ("a key pressed in the centre's window moves in its list", took && where_said (c.view) != before,
               before + " " + where_said (c.view));
        store ().dismiss ({i});
        call ("Reload", null, true);
        var told = wait_until (() => heard_it ("NotificationClosed", new Variant ("(uu)", i, 2)), 3);
        check ("reload closes the centre first, so the app of one you dismissed is told", told && !c.open, last_heard ());
        c.close ();
        close_it (j);
        execs = {};
    }

    /* The bar's bell (Notif) follows them, in a thread as bard runs it. */
    void bell () {
        var views = new AsyncQueue<string> ();
        new Thread<bool> ("bell", () => {
            try {
                Notif.run ((view) => views.push (joined (view, " ")));
            } catch (Error e) {
                views.push (e.message);
            }
            return true;
        });
        string[] got = {};
        SourceFunc took = () => {
            string? v;
            while ((v = views.try_pop ()) != null)
                got += v;
            return false;
        };
        wait_until (() => {
            took ();
            return got.length > 0;
        }, 3);
        settle (0.4);
        took ();
        check ("the bar's bell shows how it is when the bar starts", joined (got) == Notif.BELL + " None none", joined (got));
        var i = send ("for the bell");
        settle ();
        took ();
        check ("…and each change at once", got.length > 0 && got[got.length - 1] == Notif.NEW + " 1 new notification",
               got.length > 0 ? got[got.length - 1] : "");
        call ("Dnd", new Variant ("(s)", "on"), true);
        settle ();
        took ();
        check ("…do not disturb with its own glyph", got[got.length - 1] == Notif.DND + " 1 new dnd-notification",
               got[got.length - 1]);
        close_it (i);
        settle ();
        took ();
        check ("…and that it's silent with none", got[got.length - 1] == Notif.DND + " Silenced dnd-none", got[got.length - 1]);
        call ("Dnd", new Variant ("(s)", "off"), true);
        var r = run ({Path.build_filename (tree, "bin/notif")});
        var text = "";
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (r.out_text);
            text = parser.get_root ().get_object ().get_string_member ("text");
        } catch (Error e) {
        }
        check ("notif on its own prints it once", r.status == 0 && text == "None", "%d %s %s".printf (r.status, r.out_text, r.err_text));
    }

    /* What DESIGN.md says of them, on the widgets. */
    void looks (Gtk.Application app) {
        var long_line = new StringBuilder ();
        for (var k = 0; k < 30; k++)
            long_line.append ("a very long line ");
        var i = send ("wide", long_line.str, "Test", 0, "", {"a", "A"}, 0);
        var box = box_of (i);
        int w, nat, mb, nb;
        popups ().get_child ().measure (Gtk.Orientation.HORIZONTAL, -1, out w, out nat, out mb, out nb);
        var drawer = Theme.SIZE["drawer"] + 2 * Kit.L () + 2;
        nowhere_seen ("with a pop-up up");
        check ("as wide on screen as a drawer (Space and size), however long its text", w == drawer, @"$w $drawer");
        check ("a surface, with its urgency on its edge", box.has_css_class ("panel") && box.has_css_class ("normal"));
        string? tip = null;
        foreach (var b in walk (box))
            if (b is Gtk.Button && b.has_css_class ("close"))
                tip = b.tooltip_text;
        check ("its × has a tooltip: it shows only a glyph (Words)", tip != null && tip != "", tip ?? "None");
        // its layer, as it would be on screen: made with RICE_TEST_WINDOWS off, and never shown
        Environment.unset_variable ("RICE_TEST_WINDOWS");
        var layer = new Popups.Popups (app, store ());
        Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
        check ("a window gap below the bar and from the edge, over everything, without the keyboard",
               GtkLayerShell.is_layer_window (layer)
               && GtkLayerShell.get_margin (layer, GtkLayerShell.Edge.TOP) == Theme.GAPS_OUT
               && GtkLayerShell.get_margin (layer, GtkLayerShell.Edge.RIGHT) == Theme.GAPS_OUT
               && GtkLayerShell.get_anchor (layer, GtkLayerShell.Edge.TOP) && GtkLayerShell.get_anchor (layer, GtkLayerShell.Edge.RIGHT)
               && GtkLayerShell.get_layer (layer) == GtkLayerShell.Layer.OVERLAY
               && GtkLayerShell.get_keyboard_mode (layer) == GtkLayerShell.KeyboardMode.NONE
               && GtkLayerShell.get_namespace (layer) == "notifications");
        layer.destroy ();
        check ("on screen here, it's the tests' window, never a layer", !GtkLayerShell.is_layer_window (popups ())
               && !popups ().layered);
        close_it (i);
    }

    /* What's gone from the screen, or from a centre that closed, is gone from memory too:
     * this program runs as long as you're logged in. */
    void let_go () {
        var left = 0;
        var i = send ("lets go", "It's 482 913, your code", "Test", 0, "", {"default", "Open", "yes", "Yes"}, 0);
        var j = send ("lets go too", "", "Test", 0, "", {"yes", "Yes"}, 0);
        foreach (var id in new uint[] {i, j}) {
            left++;
            box_of (id).weak_ref (() => left--);
        }
        store ().put_away (i);
        store ().put_away (j);
        check ("one that left the screen leaves nothing behind", wait_until (() => left == 0, 2), @"$left of 2 still there");
        var c = centre ();
        c.toggle ();
        settle ();
        left = 1 + (int) c.view.boxes.length;
        c.view.weak_ref (() => left--);
        foreach (var box in c.view.boxes)
            box.weak_ref (() => left--);
        store ().dismiss ({j});   // drawn again, now with a line with Undo
        c.close ();
        check ("nor does the centre, once it's closed", wait_until (() => left == 0, 2), @"$left still there");
        store ().dismiss_all ();
        store ().settle ();
    }

    /* The interfaces on the bus are the ones it offers, word for word (SPEC and OURS). */
    void interfaces () {
        string[] paths = {Notifications.PATH, Notifications.OWN_PATH};
        string[] specs = {Notifications.SPEC, Notifications.OURS};
        for (var k = 0; k < 2; k++) {
            string detail = "";
            var same = false;
            try {
                var want = new DBusNodeInfo.for_xml (specs[k]).interfaces[0];
                var answer = apps.call_sync (Notifications.BUS, paths[k], "org.freedesktop.DBus.Introspectable", "Introspect",
                                             null, new VariantType ("(s)"), DBusCallFlags.NONE, 5000);
                var node = new DBusNodeInfo.for_xml (answer.get_child_value (0).get_string ());
                DBusInterfaceInfo? got = node.lookup_interface (want.name);
                if (got != null) {
                    var a = new StringBuilder ();
                    var b = new StringBuilder ();
                    want.generate_xml (0, a);
                    got.generate_xml (0, b);
                    same = a.str == b.str;
                    detail = b.str;
                }
            } catch (Error e) {
                detail = e.message;
            }
            check ("%s is offered as SPEC and OURS have it".printf (k == 0 ? Notifications.BUS : Notifications.OWN), same,
                   detail);
        }
        string? why;
        call ("Dnd", new Variant ("(s)", "maybe"), true, out why);
        check ("Dnd maybe: the bus's error says what's wrong", why != null && "org.hyppuccin.Notifications.Error.Unknown" in why
               && "maybe isn't on or off." in why, why ?? "no error");
    }

    /* bin/notifications by itself, started again by reload, on a bus of its own: what's
     * there stays there, and an app that waits for an answer still gets it. */
    void restart () {
        var folder = Path.build_filename (own, "restart");
        DirUtils.create_with_parents (Path.build_filename (folder, "run"), 0700);
        var me = "";
        try {
            me = FileUtils.read_link ("/proc/self/exe");
        } catch (FileError e) {
        }
        var p = program ();
        var script = """
set -u
P='%s'
F='%s'
"$P" 2>"$F/err" &
for i in $(seq 50); do gdbus call --session --dest %s --object-path %s --method %s.State >/dev/null 2>&1 && break; sleep 0.1; done
'%s' '%s' waits "$F/id" > "$F/answer" &
waiter=$!
for i in $(seq 100); do [ -s "$F/id" ] && break; sleep 0.1; done
gdbus call --session --dest %s --object-path %s --method %s.Notify Other 0 '' 'only for the moment, off the screen' '' '[]' "{'transient': <true>}" -1 >/dev/null
"$P" quiet on
"$P" reload
sleep 0.2
for i in $(seq 50); do "$P" hide 2>/dev/null && break; sleep 0.1; done
gdbus call --session --dest %s --object-path %s --method %s.State
sleep 0.4
cat "$F"/run/hypr/*/notifications.json "$F"/run/hypr/notifications.json 2>/dev/null
echo
gdbus call --session --dest %s --object-path %s --method %s.CloseNotification "$(cat "$F/id")" >/dev/null
for i in $(seq 40); do kill -0 $waiter 2>/dev/null || break; sleep 0.1; done
echo "answer: $(cat "$F/answer")"
kill %%1
wait %%1
echo "ended: $?"
kill $waiter 2>/dev/null
""".printf (p, folder, Notifications.BUS, Notifications.OWN_PATH, Notifications.OWN, me, tree,
                Notifications.BUS, Notifications.PATH, Notifications.BUS,
                Notifications.BUS, Notifications.OWN_PATH, Notifications.OWN,
                Notifications.BUS, Notifications.PATH, Notifications.BUS);
        var env = Environ.set_variable (Environ.get (), "XDG_RUNTIME_DIR", Path.build_filename (folder, "run"));
        var r = run ({"dbus-run-session", "--config-file=" + Path.build_filename (tree, "tests/bus.conf"), "--", "bash", "-c",
                      script}, 60, env);
        var err = Common.read (Path.build_filename (folder, "err")) ?? "";
        string[] its_own = {};   // what it said itself: Mesa's word on the graphics driver isn't
        foreach (var l in err.split ("\n"))
            if (!l.has_prefix ("MESA: "))
                its_own += l;
        var state_line = "";
        Json.Object? kept = null;
        foreach (var l in r.out_text.split ("\n")) {
            if (l.has_prefix ("(") && state_line == "")
                state_line = l;
            if (l.has_prefix ("{") && kept == null) {
                var parser = new Json.Parser ();
                try {
                    parser.load_from_data (l);
                    kept = parser.get_root ().get_object ();
                } catch (Error e) {
                }
            }
        }
        var tail = r.out_text.length > 400 ? r.out_text.substring (r.out_text.length - 400) : r.out_text;
        check ("reload: the notifications are there again", state_line == "(uint32 1, false)", tail + " " + r.err_text + " " + err);
        string[] words = {};
        if (kept != null && kept.has_member ("notices"))
            foreach (var n in kept.get_array_member ("notices").get_elements ())
                words += n.get_object ().get_string_member ("summary") + " / " + n.get_object ().get_string_member ("body");
        check ("…with their words, and focus mode's quiet", kept != null && kept.has_member ("quiet")
               && kept.get_boolean_member ("quiet") && joined (words) == "Waits for you / <b>still</b> here", joined (words));
        check ("an app that waited through it gets its answer", "answer: closed 3" in r.out_text, tail);
        check ("SIGTERM ends it cleanly (logging out)", "ended: 0" in r.out_text && joined (its_own, "\n").strip () == "", tail + " " + err);
    }

    /* notifications-test TREE waits FILE: an app that waits for the answer to its
     * notification, as notify-send -A does: its id into FILE, the action (or "closed
     * REASON") to stdout. */
    int waits (string id_file) {
        try {
            var conn = Bus.get_sync (BusType.SESSION);
            uint id = 0;
            string? answer = null;
            var loop = new MainLoop ();
            conn.signal_subscribe (null, Notifications.BUS, null, Notifications.PATH, null, DBusSignalFlags.NONE,
                                   (c, sender, path, iface, name, v) => {
                if (id == 0 || v.get_child_value (0).get_uint32 () != id)
                    return;
                if (name == "ActionInvoked")
                    answer = v.get_child_value (1).get_string ();
                else if (name == "NotificationClosed")
                    answer = "closed %u".printf (v.get_child_value (1).get_uint32 ());
                if (answer != null)
                    loop.quit ();
            });
            var r = conn.call_sync (Notifications.BUS, Notifications.PATH, Notifications.BUS, "Notify",
                                    notify_params ("Waits", 0, "", "Waits for you", "<b>still</b> here", {"yes", "Yes"},
                                                   hints (), -1), new VariantType ("(u)"), DBusCallFlags.NONE, 5000);
            id = r.get_child_value (0).get_uint32 ();
            FileUtils.set_contents (id_file, id.to_string ());
            Timeout.add_seconds (30, () => {
                loop.quit ();
                return Source.REMOVE;
            });
            loop.run ();
            if (answer != null)
                print ("%s\n", answer);
            return 0;
        } catch (Error e) {
            printerr ("%s\n", e.message);
            return 1;
        }
    }

    // ── ./test quick's: what starts it, the keys, the programs ──

    /* What starts the notifications: the login (hyprland.lua) and an app that has one (the
     * bus's file) ask for the same unit, and the unit runs a program that's there. */
    void service () {
        var bus_file = Common.read (Path.build_filename (tree, "dbus/org.freedesktop.Notifications.service")) ?? "";
        string? unit = null, starts = null;
        MatchInfo m;
        if (/^SystemdService=(.+)$/m.match (bus_file, 0, out m))
            unit = m.fetch (1);
        var text = unit == null ? "" : Common.read (Path.build_filename (tree, "systemd", unit)) ?? "";
        if (/^ExecStart=%h\/\.config\/hypr\/\.\.\/(\S+)$/m.match (text, 0, out m))
            starts = m.fetch (1);
        var lua = Common.read (Path.build_filename (tree, "hypr/hyprland.lua")) ?? "";
        check ("the bus and the login start the same unit, and it runs the notifications program", unit != null
               && starts != null && FileUtils.test (Path.build_filename (tree, starts), FileTest.IS_EXECUTABLE)
               && starts == "bin/notifications"
               && ("systemctl --user start " + unit.replace (".service", "")) in lua, "%s %s".printf (unit ?? "", starts ?? ""));
        check ("a restart of it leaves alone what a notification opened (the browser)", /^KillMode=process$/m.match (text));

        // focus mode: stand-ins note what it calls, in a scratch copy with a runtime folder of its own
        var base_dir = Path.build_filename (own, "focus");
        var copy = Path.build_filename (base_dir, "tree");
        var bins = Path.build_filename (base_dir, "bin");
        var calls = Path.build_filename (base_dir, "calls");
        foreach (var d in new string[] {"hypr/scripts", "desktop", "bin"})
            DirUtils.create_with_parents (Path.build_filename (copy, d), 0755);
        DirUtils.create_with_parents (bins, 0755);
        DirUtils.create_with_parents (Path.build_filename (base_dir, "run/hypr/rice-test"), 0700);
        put (Path.build_filename (copy, "hypr/scripts/focus.sh"),
               Common.read (Path.build_filename (tree, "hypr/scripts/focus.sh")) ?? "");
        foreach (var path in new string[] {Path.build_filename (bins, "hyprctl"),
                                           Path.build_filename (copy, "bin/desktop"), Path.build_filename (copy, "bin/notifications")}) {
            put (path, "#!/bin/bash\necho \"$(basename \"$0\") $1 $2\" >> '%s'\n".printf (calls));
            FileUtils.chmod (path, 0755);
        }
        string[] env = {"PATH=%s:/usr/bin".printf (bins), "HOME=" + base_dir,
                        "XDG_RUNTIME_DIR=" + Path.build_filename (base_dir, "run"), "HYPRLAND_INSTANCE_SIGNATURE=rice-test"};
        string[] ran = {};
        for (var k = 0; k < 3; k++) {
            FileUtils.unlink (calls);
            run ({"bash", Path.build_filename (copy, "hypr/scripts/focus.sh")}, 20, env);
            string[] lines = {};
            foreach (var l in (Common.read (calls) ?? "").split ("\n"))
                if (l != "" && !l.has_prefix ("hyprctl"))
                    lines += l;
            ran += joined (lines, ", ");
        }
        check ("focus mode hides the bar and silences the notifications, the second time brings both back, the third hides again",
               joined (ran) == "notifications quiet on, desktop hide bar | desktop show bar, notifications quiet off"
               + " | notifications quiet on, desktop hide bar",
               joined (ran));
        if (Posix.geteuid () != 0) {   // nowhere to write that it's on: the next press couldn't turn it off
            var state = Path.build_filename (base_dir, "run/hypr/rice-test");
            FileUtils.unlink (state + "/focus-mode");
            FileUtils.unlink (calls);
            FileUtils.chmod (state, 0500);
            run ({"bash", Path.build_filename (copy, "hypr/scripts/focus.sh")}, 20, env);
            FileUtils.chmod (state, 0700);
            check ("focus mode that couldn't be turned off again isn't turned on", Common.read (calls) == null, Common.read (calls) ?? "");
        }
    }

    void design_rules () {
        var text = Common.read (Path.build_filename (tree, "desktop/centre.vala")) ?? "";
        string[] letters = {};
        MatchInfo m;
        var keys = /Gdk\.Key\.([A-Za-z0-9])\b/;
        keys.match (text, 0, out m);
        while (m.matches ()) {
            var l = m.fetch (1);
            if (!has (letters, l))
                letters += l;
            try {
                m.next ();
            } catch (RegexError e) {
                break;
            }
        }
        check ("the notification centre has none either, but Ctrl + Z (Stock keys only)",
               letters.length == 2 && has (letters, "z") && has (letters, "Z"), joined (letters, " "));
        var h = run ({program (), "--help"});
        var u = run ({program (), "--no-such-option"});
        check ("--help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)",
               h.status == 0 && h.out_text.strip () != "" && u.status == 2 && u.err_text.strip () != ""
               && u.out_text.strip () == "", "%d %d %s".printf (h.status, u.status, u.err_text));
        check ("--help prints its own help, word for word", h.out_text == Notifications.DOC + "\n",
               h.out_text);
        var n = run ({program (), "show"}, 10, Environ.set_variable (Environ.get (), "DBUS_SESSION_BUS_ADDRESS",
                                                                     "unix:path=" + Path.build_filename (own, "no-bus")));
        check ("notifications show with nothing running: says it isn't, exit 1", n.status == 1 && n.err_text
               == "notifications: it isn't running. Start it (systemctl --user start hyppuccin-notifications), then try again.\n",
               "%d %s".printf (n.status, n.err_text));
    }

    // ── The whole run ──

    string[] execs;

    void checks (Gtk.Application app) {
        settle (0.3);
        listen ();
        interfaces ();
        spec ();
        times ();
        actions ();
        silence ();
        in_centre ();
        round_picture ();
        time_again ();
        time_goes_by ();
        hushed ();
        centre_window ();
        bell ();
        looks (app);
        let_go ();
        restart ();
        var r = notifications ({});
        check ("a second one stops at once, and says so (one at a time)", r.status == 1 && "already" in r.err_text,
               "%d %s".printf (r.status, r.err_text));
        store ().save ();
        var where = Path.build_filename (own, "run/hypr", Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") ?? "",
                                         "notifications.json");
        check ("it's kept in this login's own folder, not on the disk", Store.saved_file () == where
               && FileUtils.test (where, FileTest.EXISTS), Store.saved_file ());
        call ("Reload", null, true);
        settle ();
        string me = "";
        try {
            me = FileUtils.read_link ("/proc/self/exe");
        } catch (FileError e) {
        }
        check ("reload starts it again from what's on disk", execs.length == 2 && execs[0] == me
               && execs[1] == joined (Common.argv (), " "), joined (execs));
        nowhere_seen ("at the end", false);
        if (looks_taken == 0)
            print ("# no Hyprland to ask here: where the pop-ups and the centre show isn't checked\n");
        else
            check ("nothing of this test ever reached the screen, with a pop-up up, the centre open, or at the end",
                   on_screen.length == 0 && looks_taken == 3 && seen_hidden >= 2, joined (on_screen) + " %d looks, %d hidden".printf (looks_taken, seen_hidden));
        service ();
        design_rules ();
    }

    int main (string[] argv) {
        if (argv.length < 2) {
            printerr ("usage: notifications-test TREE [waits FILE]\n");
            return 2;
        }
        tree = argv[1];
        Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
        Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
        Environment.set_prgname ("rice-test");
        if (argv.length == 4 && argv[2] == "waits")
            return waits (argv[3]);

        var address = Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS");
        if (address == null) {
            check ("runs on a session bus of its own (dbus-run-session)", false, "no DBUS_SESSION_BUS_ADDRESS");
            return 1;
        }
        try {
            apps = new DBusConnection.for_address_sync (address, DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                        | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
            var names = apps.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                        "ListActivatableNames", null, new VariantType ("(as)"), DBusCallFlags.NONE, 5000);
            string[] others = {};
            foreach (var n in names.get_child_value (0).get_strv ())
                if (n != "org.freedesktop.DBus")
                    others += n;
            if (!check_ok ("nothing can be started on this bus, so no other program shows these on your screen",
                           others.length == 0, joined (others, " ")))
                return 1;
        } catch (Error e) {
            check ("runs on a session bus of its own (dbus-run-session)", false, e.message);
            return 1;
        }

        // folders of its own: your do not disturb and the ones kept over a restart stay yours
        try {
            own = DirUtils.make_tmp ("notifications-test-XXXXXX");
        } catch (FileError e) {
            check ("a folder of its own", false, e.message);
            return 1;
        }
        real_runtime = Environment.get_variable ("XDG_RUNTIME_DIR") ?? "/tmp";
        var wayland = Environment.get_variable ("WAYLAND_DISPLAY") ?? "wayland-0";
        if (!wayland.has_prefix ("/"))   // the display stays where it is, the runtime folder moves
            Environment.set_variable ("WAYLAND_DISPLAY", Path.build_filename (real_runtime, wayland), true);
        hyprctl = Environment.find_program_in_path ("hyprctl");
        DirUtils.create_with_parents (Path.build_filename (own, "run"), 0700);
        Environment.set_variable ("XDG_RUNTIME_DIR", Path.build_filename (own, "run"), true);
        foreach (var name in new string[] {"XDG_STATE_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"}) {
            var dir = Path.build_filename (own, name.down ());
            DirUtils.create_with_parents (dir, 0700);
            Environment.set_variable (name, dir, true);
        }
        stand = Path.build_filename (own, "stand-ins");
        stand_in ("xdg-open", "echo \"$*\" >> '%s/xdg-open.noted'\n".printf (own));
        stand_in ("wl-copy", "echo \"$*\" > '%s/wl-copy-asked.noted'\ncat > '%s/wl-copy.noted'\n".printf (own, own));
        stand_in ("hyprctl", "exit 0\n");   // the screen in use: none said, so the first one
        Environment.set_variable ("PATH", stand + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin"), true);

        Gtk.init ();
        Theme.load ();
        words ();
        pictures ();
        broken_file ();
        too_much ();
        keeping ();
        odd_letters ();
        kept_file ();
        order_of_apps ();
        execs = {};
        Notifications.start_again = (path, args) => {   // Reload: noted only
            execs = {path, joined (args, " ")};
        };
        Notifications.loaded = (service) => {
            it = service;
            it.store.read_token = () => "token-1";   // a real one needs a window on screen
            checks (service.app);
            try {   // its own folder goes with it
                Process.spawn_sync (null, {"rm", "-rf", "--", own}, null, SpawnFlags.SEARCH_PATH, null);
            } catch (SpawnError e) {
            }
            stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
            Process.exit (failed > 0 ? 1 : 0);
        };
        Notifications.serve ();
        check ("it ran until the checks were done", false, "it stopped by itself");
        return 1;
    }

    bool check_ok (string name, bool ok, string? detail = "") {
        check (name, ok, detail);
        return ok;
    }
}
