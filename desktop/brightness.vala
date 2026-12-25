/* The bar's brightness item, for the screen in use, whichever
 * it is: an external monitor over DDC/CI (ddcutil; its I²C bus found with `ddcutil
 * detect`), or else the laptop panel's backlight (brightnessctl, through logind: no
 * root needed). The help below says how to run it.
 *
 * Changes show in the bar at once; the writes happen behind a lock so fast scrolling
 * only sends the latest value instead of queueing dozens of slow DDC writes. */
namespace Brightness {
    public const string DOC = """brightness prints the bar's brightness item for the screen in use, and changes it.

  brightness               print it once, as the bar shows it: one JSON line. It
                           reads a kept value, because DDC is slow
  brightness up|down       5% brighter or dimmer
  brightness preset        the next of 25, 50, 75 and 100%
  brightness sync          find the screen again, and read its real value
  brightness dim|restore   for hypridle: down to 10% while idle, then back
  brightness --help        this text

An external monitor is set over DDC/CI (ddcutil), and a laptop's own screen through
its backlight (brightnessctl, through logind: no root needed). A change shows in the
bar at once. The writes wait behind a lock, so fast scrolling sends only the last one.""";

    /* The tests' seam: a folder that stands in for / when reading /sys (null: the real one). */
    public string? FS_ROOT;

    public const int STEP = 5;
    public const int[] PRESETS = {25, 50, 75, 100};
    public const int DIM_LEVEL = 10;   // brightness while idle-dimmed (hypridle, after rice.toml [idle] dim minutes)
    public const int MAX_AGE = 300;    // re-read from the screen at most every 5 min (picks up OSD changes)

    public string CACHE () {          // {"screen": key (), "value": %} for the bar
        return Common.RUNTIME_DIR () + "/brightness.json";
    }

    public string TARGET () {         // the newest value waiting to be written
        return Common.RUNTIME_DIR () + "/brightness.target";
    }

    public string LOCK () {           // held while talking to the screen
        return Common.RUNTIME_DIR () + "/brightness.lock";
    }

    public string STATE_LOCK () {     // held briefly around cache/target updates
        return Common.RUNTIME_DIR () + "/brightness.state";
    }

    public string DIMMED () {         // {"screen", "name", "value"} to restore, while idle-dimmed
        return Common.RUNTIME_DIR () + "/brightness.dimmed";
    }

    /* The same, for the screen with this key () and name: it wasn't there to restore. By its
     * name too: another monitor can come on the same bus. */
    public string AWAY (string screen, string name) {
        return Common.RUNTIME_DIR () + "/brightness.away-" + (screen + "-" + name).replace ("/", "-");
    }

    public string DETECTED () {       // `ddcutil detect`, until what's plugged in changes
        return Common.RUNTIME_DIR () + "/ddc-displays.json";
    }

    // brightness-5, -6, -7 (md): low / mid / high
    public const string[] ICONS = {"\xf3\xb0\x83\x9e", "\xf3\xb0\x83\x9f", "\xf3\xb0\x83\xa0"};

    string sys (string path) {
        return (FS_ROOT ?? "") + path;
    }

    int? to_int (string? text) {
        var v = Common.to_int (text);
        return v != null && v >= int.MIN && v <= int.MAX ? (int?) v : null;
    }

    /* write_atomic, said on stderr when it fails. */
    bool write (string path, string text) {
        try {
            Common.write_atomic (path, text);
            return true;
        } catch (FileError e) {
            warning ("%s", e.message);
            return false;
        }
    }

    /* A value as JSON text ("…" for a string, null for none). */
    string json (string? s) {
        if (s == null)
            return "null";
        var node = new Json.Node (Json.NodeType.VALUE);
        node.set_string (s);
        return Json.to_string (node, false);
    }

    Json.Node? read_json (string path) {
        var text = Common.read (path);
        return text != null ? as_json (text) : null;
    }

    Json.Node? as_json (string text) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text);
        } catch (Error e) {
            return null;
        }
        return parser.get_root ();
    }

    /* A JSON object's member as text: the string, null when it's missing or null, and
     * a mark that matches no key when it's something else. */
    string? member_text (Json.Object o, string name) {
        var n = o.get_member (name);
        if (n == null || n.is_null ())
            return null;
        return n.get_value_type () == typeof (string) ? n.get_string () : "\x01not text";
    }

    // ── Which screen ───────────────────────────────────────

    /* The external screens plugged in, port → EDID hash: swapping one monitor for
     * another on the same port counts as a change too. */
    HashTable<string, string> plugged () {
        var out_ports = new HashTable<string, string> (str_hash, str_equal);
        var drm = sys ("/sys/class/drm");
        try {
            var dir = Dir.open (drm);
            string? name;
            while ((name = dir.read_name ()) != null) {
                var dash = name.index_of ("-");
                if (!name.has_prefix ("card") || dash < 4)   // card*-*
                    continue;
                var port = name.substring (dash + 1);         // card1-DP-2 → DP-2
                var d = @"$drm/$name";
                if (port.has_prefix ("eDP") || Common.read (@"$d/status") != "connected")
                    continue;
                try {
                    uint8[] edid;
                    FileUtils.get_data (@"$d/edid", out edid);
                    out_ports[port] = Checksum.compute_for_data (ChecksumType.SHA1, edid).substring (0, 12);
                } catch (FileError e) {
                    out_ports[port] = "";
                }
            }
        } catch (FileError e) {
        }
        return out_ports;
    }

    /* An external screen that answers over DDC/CI (ddc_displays ()). */
    public class Display : Object {
        public string bus;    // its I²C bus: /dev/i2c-<bus>
        public string name;   // "Make Model", else its port

        public Display (string bus, string name) {
            this.bus = bus;
            this.name = name;
        }
    }

    /* The detected displays from DETECTED, if it was written for what's plugged in now. */
    HashTable<string, Display>? known (HashTable<string, string> now) {
        var root = read_json (DETECTED ());
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var o = root.get_object ();
        var was = o.get_member ("plugged");
        var shown = o.get_member ("displays");
        if (was == null || shown == null || was.get_node_type () != Json.NodeType.OBJECT
            || shown.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var w = was.get_object ();
        if (w.get_size () != now.size ())
            return null;
        foreach (var port in w.get_members ())
            if (!now.contains (port) || member_text (w, port) != now[port])
                return null;
        var displays = new HashTable<string, Display> (str_hash, str_equal);
        var s = shown.get_object ();
        foreach (var port in s.get_members ()) {
            var pair = s.get_member (port);
            if (pair.get_node_type () != Json.NodeType.ARRAY || pair.get_array ().get_length () != 2)
                return null;
            var a = pair.get_array ();
            if (a.get_element (0).get_value_type () != typeof (string)
                || a.get_element (1).get_value_type () != typeof (string))
                return null;
            displays[port] = new Display (a.get_string_element (0), a.get_string_element (1));
        }
        Posix.Stat st;
        if (displays.size () < now.size ()
            && (Posix.stat (DETECTED (), out st) != 0 || !(0 <= time_t () - st.st_mtime < 600)))
            return null;
        return displays;
    }

    /* The external screens that answer over DDC/CI, port → its bus and name. `ddcutil
     * detect` takes ~0.5 s, so its answer is kept until what's plugged in changes. One with a
     * screen missing is kept for ten minutes: just plugged in, or just awake, some don't answer yet. */
    public HashTable<string, Display> ddc_displays () {
        var now = plugged ();
        var kept = known (now);
        if (kept != null)
            return kept;
        var displays = new HashTable<string, Display> (str_hash, str_equal);
        string[] order = {};
        Regex bus_re, port_re, model_re;
        try {
            bus_re = new Regex ("I2C bus:\\s*/dev/i2c-(\\d+)");
            port_re = new Regex ("DRM connector:\\s*card\\d+-(\\S+)");
            model_re = new Regex ("Monitor:\\s*([^:\\n]*):([^:\\n]*)");
        } catch (RegexError e) {
            assert_not_reached ();
        }
        foreach (var block in Common.cmd_out ({"ddcutil", "detect", "--brief"}, 20).split ("\n\n")) {
            MatchInfo bus, port, model;
            var has_bus = bus_re.match (block, 0, out bus);
            var has_port = port_re.match (block, 0, out port);
            if (has_bus && has_port && !block.chug ().has_prefix ("Invalid display")) {
                string[] words = {};
                if (model_re.match (block, 0, out model))
                    foreach (var x in new string[] {model.fetch (1), model.fetch (2)})
                        if (x.strip () != "")
                            words += x.strip ();
                var name = string.joinv (" ", words);
                var p = port.fetch (1);
                if (!displays.contains (p))
                    order += p;
                displays[p] = new Display (bus.fetch (1), name != "" ? name : p);
            }
        }
        // {"plugged": {port: hash}, "displays": {port: [bus, name]}}, as known () reads it
        string[] was = {}, shown = {};
        now.foreach ((p, h) => was += @"$(json (p)): $(json (h))");
        foreach (var p in order)
            shown += @"$(json (p)): [$(json (displays[p].bus)), $(json (displays[p].name))]";
        write (DETECTED (), @"{\"plugged\": {$(string.joinv (", ", was))}, "
                                          + @"\"displays\": {$(string.joinv (", ", shown))}}");
        return displays;
    }

    /* The laptop panel's backlight device (/sys/class/backlight), or null. */
    public string? backlight () {
        string[] devs = {};
        try {
            var dir = Dir.open (sys ("/sys/class/backlight"));
            string? name;
            while ((name = dir.read_name ()) != null)
                devs += name;
        } catch (FileError e) {
            return null;
        }
        qsort_with_data<string> (devs, sizeof (string), (a, b) => strcmp (a, b));
        return devs.length > 0 ? devs[0] : null;
    }

    /* The screen whose brightness this shows (screen ()). */
    public class Screen : Object {
        public string kind;     // "ddc" or "backlight"
        public string name;
        public string port;
        public string? bus;     // ddc
        public string? device;  // backlight
    }

    /* The screen whose brightness this shows, or null: an external one that's on and
     * answers over DDC/CI (the focused one first), else the laptop panel's backlight
     * while the panel is on. */
    public Screen? screen () {
        var mons = new GenericArray<Json.Object> ();
        var parser = new Json.Parser ();
        try {
            var text = Common.cmd_out ({"hyprctl", "monitors", "-j"});   // the ones that are on
            parser.load_from_data (text != "" ? text : "[]");
            var root = parser.get_root ();
            if (root != null && root.get_node_type () == Json.NodeType.ARRAY)
                foreach (var node in root.get_array ().get_elements ())
                    if (node.get_node_type () == Json.NodeType.OBJECT
                        && node.get_object ().get_member ("name") != null
                        && node.get_object ().get_member ("name").get_value_type () == typeof (string))
                        mons.add (node.get_object ());
        } catch (Error e) {
        }
        mons.sort ((a, b) => (focused (a) ? 0 : 1) - (focused (b) ? 0 : 1));   // stable
        var external = false;
        foreach (var m in mons.data)
            if (!m.get_string_member ("name").has_prefix ("eDP"))
                external = true;
        var ddc = external ? ddc_displays () : new HashTable<string, Display> (str_hash, str_equal);
        foreach (var m in mons.data) {
            var name = m.get_string_member ("name");
            if (ddc.contains (name))
                return new Screen () { kind = "ddc", name = ddc[name].name, port = name, bus = ddc[name].bus };
        }
        string? panel = null;
        foreach (var m in mons.data)
            if (m.get_string_member ("name").has_prefix ("eDP")) {
                panel = m.get_string_member ("name");
                break;
            }
        string? dev = null;
        if (panel != null && (dev = backlight ()) != null)
            return new Screen () { kind = "backlight", name = "Laptop screen", port = panel, device = dev };
        return null;
    }

    bool focused (Json.Object m) {
        var f = m.get_member ("focused");
        return f != null && f.get_value_type () == typeof (bool) && f.get_boolean ();
    }

    public string? key (Screen? s) {
        if (s == null)
            return null;
        return s.kind == "ddc" ? @"ddc:$(s.bus)" : @"backlight:$(s.device)";
    }

    // ── Reading and writing it ─────────────────────────────

    /* ddcutil's stdout for screen s, or "" if it failed (monitor off or not answering). */
    public string ddc (Screen s, string[] args) {
        string[] argv = {"ddcutil", "--bus", s.bus, "--noverify", "--sleep-multiplier", "0.5"};
        foreach (var a in args)
            argv += a;
        return Common.cmd_out (argv, 10);
    }

    /* Screen s's real brightness in %, or null. */
    public int? read_now (Screen s) {
        if (s.kind == "ddc") {
            string[] parts = {};   // VCP 10 C <cur> <max>
            foreach (var p in ddc (s, {"getvcp", "10", "--brief"}).split_set (" \t\n\r\x0b\x0c"))
                if (p != "")
                    parts += p;
            if (parts.length >= 5 && Common.all_digits (parts[3])) {
                var cur = Common.to_int (parts[3]);
                var top = Common.to_int (parts[4]);   // not a number: no value
                if (cur != null && top != null)
                    return (int) Math.rint (cur * 100.0 / int64.max (top, 1));
            }
            return null;
        }
        var cur = to_int (Common.read (sys (@"/sys/class/backlight/$(s.device)/brightness")));
        var top = to_int (Common.read (sys (@"/sys/class/backlight/$(s.device)/max_brightness")));
        return cur != null && top != null && top != 0 ? (int?) (int) Math.rint (cur * 100.0 / top) : null;
    }

    public void write_now (Screen s, int v) {
        if (s.kind == "ddc")
            ddc (s, {"setvcp", "10", v.to_string ()});
        else   // never 0: a backlight at 0 is a black screen
            Common.cmd_out ({"brightnessctl", "-q", "-d", s.device, "set", @"$(int.max (v, 1))%"}, 5);
    }

    /* The bar's value for screen s (default: the one in use), or null. */
    public int? cached (Screen? s = null) {
        var c = read_json (CACHE ());
        if (c == null || c.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var o = c.get_object ();
        if (member_text (o, "screen") != key (s ?? screen ()))
            return null;
        var v = o.get_member ("value");
        if (v == null || v.get_value_type () != typeof (int64))
            return null;
        var n = v.get_int ();
        return 0 <= n && n <= 100 ? (int?) (int) n : null;
    }

    void remember (Screen s, int v) {
        write (CACHE (), @"{\"screen\": $(json (key (s))), \"value\": $v}");
    }

    [CCode (cname = "flock", cheader_filename = "sys/file.h")]
    extern int c_flock (int fd, int operation);
    [CCode (cname = "LOCK_EX", cheader_filename = "sys/file.h")]
    extern const int LOCK_EX;
    [CCode (cname = "LOCK_NB", cheader_filename = "sys/file.h")]
    extern const int LOCK_NB;

    /* An open lock file holding an exclusive flock (lock ()), let go by close () or
     * when it's dropped. */
    public class Held : Object {
        int fd;

        public Held (int fd) {
            this.fd = fd;
        }

        public void close () {
            if (fd >= 0)
                Posix.close (fd);
            fd = -1;
        }

        ~Held () {
            close ();
        }
    }

    /* The open lock file, holding an exclusive flock (the caller closes it), or null
     * when it's taken and block=false (or the file can't be opened). */
    public Held? @lock (string path, bool block = false) {
        var fd = Posix.open (path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_TRUNC | Posix.O_CLOEXEC, 0666);
        if (fd < 0)
            return null;
        var r = 0;
        do {
            r = c_flock (fd, LOCK_EX | (block ? 0 : LOCK_NB));
        } while (r != 0 && Posix.errno == Posix.EINTR);
        if (r != 0) {
            Posix.close (fd);
            return null;
        }
        return new Held (fd);
    }

    /* Read screen s's real brightness into the cache (block: wait for a change that's
     * talking to the screen instead of giving up). A change that came meanwhile stays, and
     * is written here: it found the screen busy, and left its value in TARGET. */
    public void sync (Screen s, bool block = false) {
        var held = @lock (LOCK (), block);
        if (held == null)
            return;
        var v = read_now (s);
        var state = @lock (STATE_LOCK (), true);
        var waiting = to_int (Common.read (TARGET ()));
        if (waiting != null && waiting == cached (s)) {   // else a stopped program left it there
            if (state != null)
                state.close ();
            write_waiting (s, held);
            return;
        }
        var yours = dimmed_from (s);   // dimmed: what it shows now isn't what you set
        if (yours != null)
            remember (s, yours);
        else if (v != null)
            remember (s, v);
        held.close ();   // let go while still holding the state lock
        if (state != null)
            state.close ();
    }

    /* Look for the screen again (something was plugged in or out), read its real
     * brightness, update the bar. */
    public void resync () {
        Common.remove (CACHE ());
        Common.remove (DETECTED ());
        var s = screen ();
        if (s != null && !give_back (s))
            sync (s);
        Common.bar_signal ();
    }

    public string icon (int? v) {
        return v == null ? ICONS[2] : v < 34 ? ICONS[0] : v < 67 ? ICONS[1] : ICONS[2];
    }

    public delegate int Step (int current);

    /* Update screen s's value with fn (current) and show it at once, then write it.
     * Only one process talks to the screen; the others just leave the newest value in
     * TARGET for it to pick up. */
    public void change (Screen s, Step fn) {
        var state = @lock (STATE_LOCK (), true);
        if (state == null)
            return;
        var cur = cached (s);
        if (cur == null)
            return;
        var v = int.max (0, int.min (100, fn (cur)));
        Common.remove (AWAY (key (s), s.name));   // it's as you want it now
        if (dimmed_from (s) != null)              // …also when the key that set it is what woke the screen
            Common.remove (DIMMED ());
        remember (s, v);
        write (TARGET (), v.to_string ());
        var held = @lock (LOCK ());
        state.close ();
        Common.bar_signal ();
        if (held != null)
            write_waiting (s, held);
    }

    /* Write the value in TARGET to screen s, again while a newer one came meanwhile, then
     * let the screen's lock (held) go. */
    void write_waiting (Screen s, Held held) {
        while (true) {
            var t = to_int (Common.read (TARGET ()));
            if (t != null)
                write_now (s, t);
            var state = @lock (STATE_LOCK (), true);
            if (state == null)
                break;
            if (to_int (Common.read (TARGET ())) == t) {   // also when nothing waits: none came meanwhile
                if (t != null)
                    FileUtils.remove (TARGET ());
                held.close ();   // let go while still holding the state lock
                state.close ();
                return;
            }
            state.close ();
        }
        held.close ();
    }

    /* Idle (hypridle): keep the brightness to come back to, and turn it down. */
    public void dim () {
        if (FileUtils.test (DIMMED (), FileTest.EXISTS))
            return;
        var held = @lock (LOCK (), true);   // from here on: restore () waits for this one to end
        var s = screen ();
        if (s == null)
            return;
        if (FileUtils.test (DIMMED (), FileTest.EXISTS)) {   // another one did, while this one waited
            if (held != null)                                // …and what was set meanwhile found the lock taken
                let_go (s, held);
            return;
        }
        var cur = read_now (s);
        if (cur != null && !set_meanwhile (s)) {
            // only when it's written down: restore () has nothing else to go by
            if (write (DIMMED (), @"{\"screen\": $(json (key (s))), \"name\": $(json (s.name)), \"value\": $cur}")
                && cur > DIM_LEVEL)
                write_now (s, DIM_LEVEL);
        }
        if (held == null)
            return;
        if (cur == null) {
            not_yet (s, AWAY (key (s), s.name), held);
            return;
        }
        let_go (s, held, true);
    }

    /* The end of a dim (): the screen's lock goes, but first what was set for s while it was held.
     * The look and the letting go are under one state lock, so nothing is set in between. */
    void let_go (Screen s, Held held, bool here = false) {
        var state = @lock (STATE_LOCK (), true);
        var its = waits_for (s);
        if (!its)
            held.close ();
        else if (here)   // you're here: that's the brightness, and nothing to come back to
            Common.remove (DIMMED ());
        if (state != null)
            state.close ();
        if (its)
            write_waiting (s, held);
    }

    /* Whether a value set for screen s found it busy, and waits in TARGET (one that isn't
     * the bar's value any more was left there by a program that stopped). */
    bool set_meanwhile (Screen s) {
        var state = @lock (STATE_LOCK (), true);
        var its = waits_for (s);
        if (state != null)
            state.close ();
        return its;
    }

    bool waits_for (Screen s) {   // with the state lock held
        var waiting = to_int (Common.read (TARGET ()));
        return waiting != null && waiting == cached (s);
    }

    /* Back from idle: the brightness from before, on the screen it was dimmed on. When that
     * one isn't there (some let go of their cable while they sleep), it waits for it (AWAY). */
    public void restore () {
        // the lock first: a dim () that's still reading the screen has yet to write DIMMED
        var held = @lock (LOCK (), true);
        var state = @lock (STATE_LOCK (), true);   // what you set now comes before this, or after all of it
        var waits = put_away ();
        var left = FileUtils.test (TARGET (), FileTest.EXISTS);   // a change just now found the screen's lock taken
        if (held != null && !left)
            held.close ();
        if (state != null)
            state.close ();
        if (held != null && left)
            write_left (held);
        if (!waits)
            return;
        for (var i = 0; ; i++) {
            var s = screen ();
            if (s != null && give_back (s)) {
                Common.bar_signal ();
                return;
            }
            // a monitor that's waking up doesn't answer yet; one that isn't there gets it when it's back
            if (i == TRIES || s == null || !FileUtils.test (AWAY (key (s), s.name), FileTest.EXISTS))
                return;
            Thread.usleep (again_ms * 1000);
        }
    }

    /* The value a change left in TARGET while this one had the screen's lock (held), written
     * when it's for the screen in use. Then the lock goes. */
    void write_left (Held held) {
        var s = screen ();
        var state = @lock (STATE_LOCK (), true);
        var its = s != null && waits_for (s);
        if (!its)
            held.close ();   // let go while still holding the state lock
        if (state != null)
            state.close ();
        if (its)
            write_waiting (s, held);
    }

    /* DIMMED's value to its screen's place in AWAY, with the locks held. → whether one waits there.
     * It's in the new place before it goes from the old one. */
    bool put_away () {
        var text = Common.read (DIMMED ());
        var d = text != null ? as_json (text) : null;
        var its = d != null && d.get_node_type () == Json.NodeType.OBJECT ? member_text (d.get_object (), "screen") : null;
        if (its != null) {
            var away = AWAY (its, member_text (d.get_object (), "name") ?? "");
            // there already: it was dimmed twice, and the first is yours
            if (!FileUtils.test (away, FileTest.EXISTS) && !write (away, text))
                return false;
        }
        Common.remove (DIMMED ());
        return its != null;
    }

    /* What screen s had before it was dimmed, or null: it isn't dimmed. */
    int? dimmed_from (Screen s) {
        var d = read_json (DIMMED ());
        if (d == null || d.get_node_type () != Json.NodeType.OBJECT || member_text (d.get_object (), "screen") != key (s)
            || member_text (d.get_object (), "name") != s.name)
            return null;
        var v = d.get_object ().get_member ("value");
        return v != null && v.get_value_type () == typeof (int64) ? (int?) (int) v.get_int () : null;
    }

    const int TRIES = 5;
    public ulong again_ms = 1500;   // between the tries (the checks wait less)

    /* Give screen s the brightness that waits for it since it was dimmed. → whether it did.
     * All of it with the screen's lock held: a dim () or a change that comes meanwhile is
     * either seen here, or waits for this. */
    bool give_back (Screen s) {
        var away = AWAY (key (s), s.name);
        if (!FileUtils.test (away, FileTest.EXISTS))
            return false;
        var held = @lock (LOCK (), true);
        if (held == null)
            return false;
        var d = FileUtils.test (DIMMED (), FileTest.EXISTS) ? null : read_json (away);   // dimmed (again): not now
        var v = d != null && d.get_node_type () == Json.NodeType.OBJECT ? d.get_object ().get_member ("value") : null;
        if (v == null || v.get_value_type () != typeof (int64)) {
            if (d != null)
                Common.remove (away);
            not_yet (s, away, held);
            return false;
        }
        if (read_now (s) == null) {   // still waking up: it waits on
            not_yet (s, away, held);
            return false;
        }
        var value = (int) v.get_int ();
        if (FileUtils.test (away, FileTest.EXISTS))   // else you've set one meanwhile
            write_now (s, value);
        var state = @lock (STATE_LOCK (), true);
        var yours = !FileUtils.test (away, FileTest.EXISTS);
        Common.remove (away);
        if (!yours)
            remember (s, value);
        if (!yours)   // while still holding the state lock: what you set next finds the screen free
            held.close ();
        if (state != null)
            state.close ();
        if (yours)   // it found the screen busy, and left its value in TARGET
            write_waiting (s, held);
        return true;
    }

    /* Let screen s's lock go with nothing written. What you set meanwhile found the screen
     * busy, and left its value in TARGET: that one waits for the screen now (AWAY). */
    void not_yet (Screen s, string away, Held held) {
        var state = @lock (STATE_LOCK (), true);
        var yours = to_int (Common.read (TARGET ()));
        if (yours != null && yours == cached (s) && !FileUtils.test (away, FileTest.EXISTS)) {
            if (write (away, @"{\"screen\": $(json (key (s))), \"name\": $(json (s.name)), \"value\": $yours}"))
                Common.remove (TARGET ());
        }
        held.close ();
        if (state != null)
            state.close ();
    }

    /* {icon, text, class} for the bar. Reads the screen when the cached value is missing
     * or old (not while idle-dimmed); bard reads it, `brightness` prints it. */
    public string[] view () {
        var s = screen ();
        if (s == null)
            return {ICONS[2], "--", "offline"};   // no screen with adjustable brightness
        var v = cached (s);
        Posix.Stat st;
        var stale = Posix.stat (CACHE (), out st) != 0 || !(0 <= time_t () - st.st_mtime <= MAX_AGE);
        if (!FileUtils.test (DIMMED (), FileTest.EXISTS)) {
            if (give_back (s)) {
                v = cached (s);
            } else if (v == null || stale) {
                sync (s, true);
                v = cached (s);
            }
        }
        if (v == null)
            return {ICONS[2], "--", "offline"};   // monitor not answering over DDC/CI
        return {icon (v), @"$(v)%", v < 34 ? "low" : ""};
    }

#if BRIGHTNESS_MAIN
    int main (string[] args) {
        var cmd = Common.command (args, DOC, {"sync", "dim", "restore", "up", "down", "preset"});
        if (cmd == "sync") {
            resync ();
        } else if (cmd == "dim") {
            dim ();
        } else if (cmd == "restore") {
            restore ();
        } else if (cmd == "up" || cmd == "down" || cmd == "preset") {
            var s = screen ();
            if (s == null)
                return 0;
            if (cached (s) == null)
                sync (s);
            if (cmd == "up") {
                change (s, (c) => c + STEP);
            } else if (cmd == "down") {
                change (s, (c) => c - STEP);
            } else {
                change (s, (c) => {
                    foreach (var p in PRESETS)
                        if (p > c)
                            return p;
                    return PRESETS[0];
                });
            }
        } else {
            Common.print_view (view ());
        }
        return 0;
    }
#endif
}
