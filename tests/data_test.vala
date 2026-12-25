/* The desktop's data modules, first half (battery, bluetooth, brightness, idle, media,
 * nightlight, notif, updates, wifi, applist, monitors, profiles: tests/data_test.vala), for ./test.
 * Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   data-test TREE    TREE: the copy whose bin/ has the programs (make test), with its
 *                     drawn theme.ini; on a session bus of its own (dbus-run-session)
 *
 * Every command the modules read or run is a stand-in first on PATH, which notes each
 * call and answers what a check gave it, so nothing real is read for a view or ever
 * changed: no brightness, Bluetooth, network, player, night light or keep-awake. /sys is
 * a folder of this run's own (FS_ROOT), and so are XDG_RUNTIME_DIR (the bar is never
 * poked), the cache, state and data folders, and HOME. Nothing opens a window. */

string tree;
string base_dir;      // this run's own folder
string stand_ins;     // the stand-in commands, first on PATH
string fs;            // stands in for / when reading /sys
int failed = 0;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, (detail ?? "").make_valid ().replace ("\n", "⏎").replace ("\t", " "));
        failed++;
    }
}

/* Run the main loop until done () says so, or `seconds` pass. → done () */
bool wait_until (owned SourceFunc done, double seconds) {
    var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
    while (!done () && get_monotonic_time () < end) {
        if (!MainContext.default ().iteration (false))
            Thread.usleep (5000);
    }
    return done ();
}

void idle_for (double seconds) {
    wait_until (() => false, seconds);
}

void put (string path, string text) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

string got (string path) {
    string text;
    try {
        FileUtils.get_contents (path, out text);
    } catch (FileError e) {
        return "(none)";
    }
    return text;
}

string joined (string[] words, string sep = " | ") {
    return string.joinv (sep, words);
}

string view_text (string[] v) {
    return "{" + string.joinv (", ", v) + "}";
}

bool same (string[] a, string[] b) {
    if (a.length != b.length)
        return false;
    for (var i = 0; i < a.length; i++)
        if (a[i] != b[i])
            return false;
    return true;
}

// ── Stand-ins ──

const string[] STAND_INS = {"brightnessctl", "ddcutil", "nmcli", "bluetoothctl", "playerctl", "hyprctl", "hyprsunset",
                            "checkupdates", "pacman", "pacman-conf", "curl", "powerprofilesctl", "udevadm", "gdbus", "systemd-inhibit"};

/* A stand-in notes "NAME ARGS" in calls, runs answers/KEY.sh if a check left one,
 * prints answers/KEY and exits with answers/KEY.status (KEY: the line's md5). */
const string STAND_IN = """#!/bin/sh
PATH="$PATH:/usr/bin:/bin"
d='%s'
line="$(basename "$0") $*"
printf '%%s\n' "$line" >> "$d/calls"
key=$(printf '%%s' "$line" | md5sum | cut -d' ' -f1)
[ -f "$d/answers/$key.sh" ] && . "$d/answers/$key.sh"
[ -f "$d/answers/$key" ] && cat "$d/answers/$key"
exit "$(cat "$d/answers/$key.status" 2>/dev/null || echo 0)"
""";

void make_stand_ins () {
    stand_ins = base_dir + "/bin";
    DirUtils.create_with_parents (stand_ins + "/answers", 0755);
    foreach (var name in STAND_INS) {
        var path = @"$stand_ins/$name";
        put (path, STAND_IN.printf (stand_ins));
        FileUtils.chmod (path, 0755);
    }
}

string key_of (string line) {
    return Checksum.compute_for_string (ChecksumType.MD5, line);
}

/* What the stand-in answers to this command line ("NAME ARGS"): its output, and exit status. */
void answer (string line, string text, int status = 0) {
    var k = key_of (line);
    put (@"$stand_ins/answers/$k", text);
    put (@"$stand_ins/answers/$k.status", status.to_string ());
}

/* A shell snippet the stand-in runs for this command line, before it answers. */
void script (string line, string sh) {
    put (@"$stand_ins/answers/$(key_of (line)).sh", sh);
}

string[] calls () {
    var text = got (stand_ins + "/calls");
    if (text == "(none)" || text == "")
        return {};
    var lines = text.split ("\n");
    return lines[0:lines.length - 1];
}

void forget_calls () {
    FileUtils.remove (stand_ins + "/calls");
}

bool called (string line) {
    return line in calls ();
}

/* The last value a screen was set to, as it was asked. */
string last_set () {
    var last = "";
    foreach (var c in calls ())
        if (" setvcp " in c)
            last = c;
    return last;
}

int count_calls (string prefix) {
    var n = 0;
    foreach (var c in calls ())
        if (c.has_prefix (prefix))
            n++;
    return n;
}

// ── Running the programs ──

/* Run TREE/bin/NAME ARGS (this run's environment), the main loop turning meanwhile.
 * → its exit status, -1 if it was still running after `seconds`. */
int run (string[] argv, out string out_text, out string err_text, double seconds = 10) {
    out_text = err_text = "";
    string[] full = {Path.build_filename (tree, "bin", argv[0])};
    foreach (var a in argv[1:argv.length])
        full += a;
    Subprocess proc;
    try {
        proc = new Subprocess.newv (full, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
    } catch (Error e) {
        err_text = e.message;
        return -2;
    }
    var done = false;
    string? o = null, e = null;
    proc.communicate_utf8_async.begin (null, null, (obj, res) => {
        try {
            proc.communicate_utf8_async.end (res, out o, out e);
        } catch (Error err) {
        }
        done = true;
    });
    if (!wait_until (() => done, seconds)) {
        proc.force_exit ();
        return -1;
    }
    out_text = o ?? "";
    err_text = e ?? "";
    return proc.get_if_exited () ? proc.get_exit_status () : 128 + proc.get_term_sig ();
}

/* Run a shell script that sees only its own programs: it's the first of a /proc of its
 * own, so what it turns on or off is never the desktop's. $bin is TREE/bin.
 * → what it printed, null where that isn't allowed. */
string? alone (string sh) {
    string o, e;
    try {
        var status = Common.capture ({"unshare", "--user", "--map-root-user", "--pid", "--fork", "--mount-proc", "--kill-child",
                                      "sh", "-c", "[ $$ = 1 ] || exit 9\necho alone\nbin=\"$1/bin\"\n" + sh, "sh", tree},
                                     out o, out e, 30);
        if (o.has_prefix ("alone\n"))
            return status == 0 ? o.substring (6) : o.substring (6) + @"exit $status $e";
    } catch (Error err) {
    }
    return null;
}

// ── Programs: --help and an unknown option (DESIGN.md → Programs) ──

void programs () {
    forget_calls ();
    string[] names = {"battery", "bluetooth", "brightness", "idle", "media", "nightlight", "notif", "updates", "wifi"};
    string[] docs = {Battery.DOC, Bluetooth.DOC, Brightness.DOC, Idle.DOC, Media.DOC, Nightlight.DOC, Notif.DOC,
                     Updates.DOC, Wifi.DOC};
    string[] off = {};
    string[] wrong_help = {};
    for (var i = 0; i < names.length; i++) {
        string o, e, uo, ue;
        var h = run ({names[i], "--help"}, out o, out e);
        var u = run ({names[i], "--no-such-option"}, out uo, out ue);
        if (!(h == 0 && o.strip () != "" && u == 2 && ue.strip () != "" && uo.strip () == ""))
            off += @"$(names[i]) $h $u";
        if (o != docs[i].strip () + "\n")
            wrong_help += names[i];
        if (i == 0)
            check ("an unknown option is refused in Common.refuse's words, with the program's name",
                   ue == "battery: --no-such-option isn't an option it takes. See battery --help.\n", ue);
    }
    check ("--help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)",
           off.length == 0, joined (off));
    check ("--help prints its own help, word for word", wrong_help.length == 0, joined (wrong_help));
    string o, e;
    var status = run ({"media", "ctl"}, out o, out e);
    check ("media ctl without its action: says so, exit 2",
           status == 2 && e == "media: ctl takes one word after it. See media --help.\n" && o == "", @"$status $e");
    status = run ({"idle", "toggle", "now"}, out o, out e);
    check ("a command with a word too many is refused before it runs (idle toggle now)",
           status == 2 && "toggle takes nothing after it." in e && calls ().length == 0, @"$status $e");
}

// ── Battery ──

void battery () {
    var ps = fs + "/sys/class/power_supply";
    var bat = ps + "/BAT0";
    put (@"$bat/capacity", "57\n");
    put (@"$bat/status", "Discharging\n");
    put (@"$bat/energy_now", "30000000\n");
    put (@"$bat/energy_full", "33000000\n");
    put (@"$bat/energy_full_design", "40000000\n");
    put (@"$bat/power_now", "12500000\n");
    put (@"$bat/cycle_count", "120\n");
    put (@"$bat/manufacturer", "SMP\n");
    put (@"$bat/model_name", "5B10W13930\n");
    put (@"$ps/AC/online", "0\n");
    Battery.FS_ROOT = fs;
    var st = Battery.state ();
    check ("battery: its readings, in Wh and W, from energy_*",
           st != null && st.path == "/sys/class/power_supply/BAT0" && st.cap == 57 && st.now == 30 && st.full == 33
           && st.design == 40 && st.watts == 12.5 && st.cycles == 120 && st.limit == null
           && st.model == "SMP 5B10W13930" && !st.ac && !st.charging && !st.holding,
           st == null ? "none" : @"$(st.path) $(st.cap) $(st.now) $(st.full) $(st.design) $(st.watts) $(st.model)");
    check ("battery: its health is rounded, a half to the even one (82.5 → 82)",
           st != null && st.health == 82, st == null ? "none" : @"$(st.health)");
    var v = Battery.view ();
    check ("battery: on battery, the bar shows its level's glyph and 57%",
           same (v, {Battery.ICONS[5], "57%", "discharging"}), view_text (v));
    var l = Battery.look (st);
    check ("battery: on battery it's teal, and says so", same (l, {Battery.ICONS[5], "teal", "discharging", "On battery"}),
           view_text (l));
    put (@"$ps/BAT1/energy_now", "0\n");   // a second battery, and it's the one that's used
    put (@"$ps/BAT1/energy_full", "27000000\n");
    put (@"$ps/BAT1/energy_full_design", "40000000\n");
    put (@"$ps/BAT1/power_now", "1500000\n");
    put (@"$ps/BAT1/status", "Discharging\n");
    put (@"$bat/status", "Full\n");
    st = Battery.state ();
    check ("battery: two are added up: what's left, what they draw, and on battery when one is", st.now == 30 && st.full == 60
           && st.watts == 14 && st.cap == 50 && st.health == 75 && st.status == "Discharging",
           @"$(st.now) $(st.full) $(st.watts) $(st.cap) $(st.status)");
    put (@"$ps/BAT1/status", "Charging\n");
    check ("battery: …and charging when one is", Battery.state ().charging);
    put (@"$ps/BAT1/status", "Unknown\n");
    var knows = Battery.state ().status;
    put (@"$ps/BAT1/status", "Full\n");
    put (@"$bat/status", "Unknown\n");
    check ("battery: …and one that doesn't know leaves it to the other", knows == "Full" && Battery.state ().status == "Full", knows);
    put (@"$bat/status", "Discharging\n");
    foreach (var f in new string[] {"energy_now", "energy_full", "energy_full_design", "power_now", "status"})
        FileUtils.remove (@"$ps/BAT1/$f");
    DirUtils.remove (ps + "/BAT1");
    put (@"$bat/capacity", "25\n");
    check ("battery: 25% is a warning, in yellow", Battery.look (Battery.state ())[1] == "yellow"
           && Battery.view ()[2] == "warning");
    put (@"$bat/capacity", "10\n");
    check ("battery: 10% is critical, in red", Battery.look (Battery.state ())[1] == "red"
           && Battery.view ()[2] == "critical" && Battery.view ()[0] == Battery.ICONS[1]);
    put (@"$bat/capacity", "100\n");
    check ("battery: full, the full glyph", Battery.view ()[0] == Battery.ICONS[10]);
    put (@"$bat/status", "Charging\n");
    v = Battery.view ();
    check ("battery: charging, its own glyph, in green", same (v, {Battery.CHARGING, "100%", "charging"})
           && Battery.look (Battery.state ())[1] == "green", view_text (v));
    put (@"$bat/status", "Not charging\n");
    put (@"$ps/AC/online", "1\n");
    l = Battery.look (Battery.state ());
    check ("battery: on the charger and held, plugged in · not charging",
           same (l, {Battery.PLUGGED, "green", "plugged", "Plugged in · not charging"}), view_text (l));
    put (@"$bat/status", "Full\n");
    check ("battery: …and full", Battery.look (Battery.state ())[3] == "Plugged in · full");
    put (@"$bat/status", "");
    check ("battery: a status it can't read is Unknown", Battery.state ().status == "Unknown");
    l = Battery.look (Battery.state ());
    check ("battery: …and on the charger that's plugged in, not on battery", Battery.state ().holding
           && same (l, {Battery.PLUGGED, "green", "plugged", "Plugged in"}), view_text (l));
    // a driver with charge (µAh) and voltage instead of energy
    foreach (var f in new string[] {"energy_now", "energy_full", "energy_full_design", "power_now"})
        FileUtils.remove (@"$bat/$f");
    put (@"$bat/voltage_now", "15000000\n");
    put (@"$bat/charge_now", "2000000\n");
    put (@"$bat/charge_full", "3000000\n");
    put (@"$bat/charge_full_design", "4000000\n");
    put (@"$bat/current_now", "1000000\n");
    put (@"$bat/charge_control_end_threshold", "80\n");
    st = Battery.state ();
    check ("battery: from charge_* × voltage too (2 Ah at 15 V is 30 Wh), and the charge limit",
           st.now == 30 && st.full == 45 && st.design == 60 && st.watts == 15 && st.health == 75 && st.limit == 80,
           @"$(st.now) $(st.full) $(st.design) $(st.watts) $(st.health) $(st.limit)");
    check ("battery: hours as 1h 30m, under an hour in minutes", Battery.hm (1.5) == "1h 30m"
           && Battery.hm (0.5) == "30 min" && Battery.hm (2.0) == "2h 00m", Battery.hm (1.5));
    Battery.FS_ROOT = base_dir + "/no-battery";
    check ("battery: none at all, nothing to read and the bar's none", Battery.state () == null
           && same (Battery.view (), {Battery.NONE, "", "none"}));
    Battery.FS_ROOT = fs;
    answer ("powerprofilesctl get", "balanced\n");
    check ("battery: the power profile, from powerprofilesctl", Battery.profile () == "balanced"
           && Battery.PROFILES[1, 0] == "balanced" && Battery.PROFILES[2, 1] == "Performance");
    answer ("powerprofilesctl get", "");
    check ("battery: …none without power-profiles-daemon", Battery.profile () == null);

    // bard's watcher: udev says the charger changed, and it shows again
    script ("udevadm monitor --udev --subsystem-match=power_supply", "echo 'UDEV change /devices/AC'; for i in $(seq 100); do [ ! -e '%s' ] || exit 0; sleep 0.1; done\n".printf (base_dir + "/seen-twice"));
    string[] views = {};
    try {
        Battery.run ((view) => {
            views += view[1];
            if (views.length == 2)
                put (base_dir + "/seen-twice", "");
        });
    } catch (Error e) {
        views += e.message;
    }
    check ("battery: bard's watcher shows it at once, and again when udev says something changed",
           views.length == 2 && views[1] == "100%", joined (views));
}

// ── Bluetooth ──

const string SHOW = "Controller 00:1A:7D:DA:71:13 (public)\n\tName: arch\n\tAlias: arch-bt\n\tPowered: yes\n";

void bluetooth () {
    answer ("bluetoothctl show", SHOW);
    answer ("bluetoothctl devices Connected",
            "Device AA:BB:CC:DD:EE:01 R&B Speaker Pro Max\nDevice AA:BB:CC:DD:EE:02 MX Master 3\n");
    answer ("bluetoothctl devices Paired", "Device AA:BB:CC:DD:EE:03 Old Pad\nDevice AA:BB:CC:DD:EE:01 R&B Speaker Pro Max\n"
            + "Device AA:BB:CC:DD:EE:02 MX Master 3\n");
    answer ("bluetoothctl info AA:BB:CC:DD:EE:01", "Device AA:BB:CC:DD:EE:01 (public)\n\tName: R&B Speaker Pro Max\n"
            + "\tIcon: audio-card\n\tConnected: yes\n\tTrusted: yes\n\tBattery Percentage: 0x46 (70)\n");
    answer ("bluetoothctl info AA:BB:CC:DD:EE:02", "Device AA:BB:CC:DD:EE:02 (public)\n\tName: MX Master 3\n"
            + "\tIcon: input-mouse\n\tConnected: yes\n\tTrusted: no\n");
    answer ("bluetoothctl info AA:BB:CC:DD:EE:03", "Device AA:BB:CC:DD:EE:03 (public)\n\tName: Old Pad\n"
            + "\tIcon: something-else\n\tConnected: no\n\tTrusted: no\n");
    var a = Bluetooth.adapter ();
    check ("bluetooth: the controller, on, by its alias", a != null && a.powered && a.alias == "arch-bt");
    var v = Bluetooth.view ();
    check ("bluetooth: connected, the first device's name cut to 16, its battery, and how many more",
           same (v, {"\xf3\xb0\x82\xb1", "R&amp;B Speaker Pro… 70% +1", "connected"}), view_text (v));
    var devs = Bluetooth.devices ();
    string[] order = {};
    foreach (var d in devs.data)
        order += @"$(d.name)/$(d.kind)/$(d.connected)/$(d.trusted)/$(d.battery == null ? "-" : d.battery.to_string ())";
    check ("bluetooth: paired devices, connected first, each with its kind and battery",
           joined (order) == "R&B Speaker Pro Max/speaker/true/true/70 | MX Master 3/mouse/true/false/- "
           + "| Old Pad/device/false/false/-", joined (order));
    check ("bluetooth: …and its glyph (a speaker; one it doesn't know is Bluetooth's own)",
           devs[0].icon == "\xf3\xb0\x93\x83" && devs[2].icon == "\xf3\xb0\x82\xaf");
    forget_calls ();
    Bluetooth.trust_paired ();
    string[] trusted = {};
    foreach (var c in calls ())
        if (c.has_prefix ("bluetoothctl trust"))
            trusted += c;
    check ("bluetooth trust: trusts each paired device that isn't yet, and only those",
           joined (trusted) == "bluetoothctl trust AA:BB:CC:DD:EE:02 | bluetoothctl trust AA:BB:CC:DD:EE:03",
           joined (trusted));
    answer ("bluetoothctl devices Connected", "");
    check ("bluetooth: on, nothing connected", same (Bluetooth.view (), {"\xf3\xb0\x82\xaf", "On", "on"}));
    answer ("bluetoothctl show", SHOW.replace ("Powered: yes", "Powered: no").replace ("\tAlias: arch-bt\n", ""));
    a = Bluetooth.adapter ();
    check ("bluetooth: off, and without an alias, by its name", same (Bluetooth.view (), {"\xf3\xb0\x82\xb2", "Off", "off"})
           && a.alias == "arch");
    answer ("bluetoothctl show", "No default controller available\n");
    check ("bluetooth: no controller", Bluetooth.adapter () == null
           && same (Bluetooth.view (), {"\xf3\xb0\x82\xb2", "No adapter", "disabled"}));

    // bard's watcher: BlueZ's noise (a scan) is passed over, a change it shows is followed
    answer ("bluetoothctl show", SHOW);
    script ("gdbus monitor --system --dest org.bluez",
            "echo \"/org/bluez/hci0: PropertiesChanged ('RSSI': <int16 -60>)\"; sleep 0.8; echo \"('Connected': <true>)\"; sleep 0.8\n");
    var shown = 0;
    try {
        Bluetooth.run ((view) => shown++);
    } catch (Error e) {
    }
    check ("bluetooth: bard's watcher shows it at once and on a change it shows, not on a scan's noise",
           shown == 2, shown.to_string ());
    script ("gdbus monitor --system --dest org.bluez", "echo \"/org/bluez: ('Connected': <true>)\"\n"
            + "for i in 1 2 3 4 5 6 7 8 9 10; do sleep 0.1; echo \"/org/bluez/hci0: PropertiesChanged ('RSSI': <int16 -60>)\"; done\n");
    shown = 0;
    try {
        Bluetooth.run ((view) => shown++);
    } catch (Error e) {
    }
    check ("bluetooth: …a device that connects during a scan shows while the scan goes on", shown == 2,
           shown.to_string ());

    script ("gdbus monitor --system --dest org.bluez", "sleep 0.5; echo 'The name org.bluez does not have an owner'; sleep 0.5\n");
    shown = 0;
    try {
        Bluetooth.run ((view) => shown++);
    } catch (Error e) {
    }
    check ("bluetooth: …and when its service goes away", shown == 2, shown.to_string ());

    // the program
    answer ("bluetoothctl devices Connected", "Device AA:BB:CC:DD:EE:02 MX Master 3\n");
    string o, e;
    var status = run ({"bluetooth"}, out o, out e);
    check ("bluetooth on its own prints its view once, as one JSON line",
           status == 0 && o == "{\"icon\": \"\xf3\xb0\x82\xb1\", \"text\": \"MX Master 3\", \"class\": \"connected\"}\n",
           @"$status $o $e");
    forget_calls ();
    status = run ({"bluetooth", "trust"}, out o, out e);
    check ("bluetooth trust, the program", status == 0 && o == "" && called ("bluetoothctl trust AA:BB:CC:DD:EE:02")
           && !called ("bluetoothctl trust AA:BB:CC:DD:EE:01"), joined (calls ()));
}

// ── Brightness ──

const string DETECT = """Display 1
   I2C bus:  /dev/i2c-7
   DRM connector:           card1-DP-9
   Monitor:                 DEL:DELL U2720Q:4G2X

Invalid display
   I2C bus:  /dev/i2c-3
   DRM connector:           card1-DP-8
   Monitor:                 ACI:ASUS:
""";

const string DELL = "DEL DELL U2720Q";
const string DDC = "ddcutil --bus 7 --noverify --sleep-multiplier 0.5";

void brightness () {
    var drm = fs + "/sys/class/drm";
    put (@"$drm/card1-DP-9/status", "connected\n");
    put (@"$drm/card1-DP-9/edid", "an edid");
    put (@"$drm/card1-DP-8/status", "connected\n");
    put (@"$drm/card1-eDP-1/status", "connected\n");
    put (@"$drm/card1-HDMI-A-1/status", "disconnected\n");
    put (@"$drm/version", "");
    Brightness.FS_ROOT = fs;
    answer ("hyprctl monitors -j", "[{\"name\": \"eDP-1\", \"focused\": false}, {\"name\": \"DP-9\", \"focused\": true}]");
    answer ("ddcutil detect --brief", DETECT);
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 40 100\n");
    Brightness.again_ms = 20;
    forget_calls ();
    var s = Brightness.screen ();
    check ("brightness: the focused external screen that answers over DDC/CI, by its I²C bus",
           s != null && s.kind == "ddc" && s.bus == "7" && s.port == "DP-9" && s.name == "DEL DELL U2720Q",
           s == null ? "none" : @"$(s.kind) $(s.bus) $(s.port) $(s.name)");
    check ("brightness: its key", Brightness.key (s) == "ddc:7" && Brightness.key (null) == null);
    var detected = got (Brightness.DETECTED ());
    check ("brightness: what ddcutil detect found is kept, with what was plugged in (an invalid display left out)",
           "\"DP-9\": [\"7\", \"DEL DELL U2720Q\"]" in detected && !("DP-8\": [" in detected)
           && "\"plugged\": {" in detected, detected);
    Brightness.screen ();
    check ("brightness: …so ddcutil detect isn't asked again", count_calls ("ddcutil detect") == 1,
           joined (calls ()));
    put (@"$drm/card1-DP-9/edid", "another monitor on the same port");
    Brightness.screen ();
    check ("brightness: …until another screen is plugged in, even on the same port", count_calls ("ddcutil detect") == 2,
           joined (calls ()));
    FileUtils.utime (Brightness.DETECTED (), UTimBuf () { actime = (time_t) 0, modtime = (time_t) 0 });
    Brightness.screen ();
    check ("brightness: …and an answer without one of the screens isn't kept for good (it may just have woken)",
           count_calls ("ddcutil detect") == 3, joined (calls ()));
    var v = Brightness.view ();
    check ("brightness: the bar reads the screen's real value once, as a %", same (v, {Brightness.ICONS[1], "40%", ""})
           && Brightness.cached (s) == 40, view_text (v));
    forget_calls ();
    Brightness.view ();
    check ("brightness: …then it shows what's kept, without asking the screen", count_calls (DDC) == 0, joined (calls ()));
    forget_calls ();
    Brightness.change (s, (c) => c + Brightness.STEP);
    check ("brightness up: the new value shows, and is written to the screen",
           Brightness.cached (s) == 45 && called (@"$DDC setvcp 10 45")
           && !FileUtils.test (Brightness.TARGET (), FileTest.EXISTS), joined (calls ()));
    Brightness.change (s, (c) => c + 100);
    check ("brightness: never past 100", Brightness.cached (s) == 100 && called (@"$DDC setvcp 10 100"));
    Brightness.change (s, (c) => c - 500);
    check ("brightness: never under 0 on a DDC screen", Brightness.cached (s) == 0 && called (@"$DDC setvcp 10 0"));
    Brightness.change (s, (c) => 20);
    v = Brightness.view ();
    check ("brightness: under a third it's low", same (v, {Brightness.ICONS[0], "20%", "low"}), view_text (v));
    // the change while another one talks to the screen: it leaves its value for that one
    var held = Brightness.@lock (Brightness.LOCK ());
    forget_calls ();
    Brightness.change (s, (c) => 70);
    check ("brightness: a change while the screen is busy shows at once, and leaves the newest value to write",
           Brightness.cached (s) == 70 && got (Brightness.TARGET ()) == "70" && count_calls (DDC) == 0,
           joined (calls ()));
    check ("brightness: the screen's lock is one at a time", held != null && Brightness.@lock (Brightness.LOCK ()) == null);
    if (held != null)
        held.close ();
    FileUtils.remove (Brightness.TARGET ());
    // …and while its value is only being read (every 5 min): the reader writes it
    var get = @"$DDC getvcp 10 --brief";
    var reading = base_dir + "/reading";
    script (get, @"touch '$reading'; sleep 0.5\n");
    var screen = s;
    var reader = new Thread<bool> ("reader", () => {
        Brightness.sync (screen, true);
        return true;
    });
    wait_until (() => FileUtils.test (reading, FileTest.EXISTS), 5);
    Brightness.change (s, (c) => 75);
    reader.join ();
    FileUtils.remove (@"$stand_ins/answers/$(key_of (get)).sh");
    check ("brightness: a change while the screen is being read stays, and is written once it's read",
           Brightness.cached (s) == 75 && called (@"$DDC setvcp 10 75")
           && !FileUtils.test (Brightness.TARGET (), FileTest.EXISTS), @"$(Brightness.cached (s)) " + joined (calls ()));
    put (Brightness.TARGET (), "33");   // one that a stopped program left behind
    Brightness.sync (s, true);
    check ("brightness: …but a value left there long ago isn't", Brightness.cached (s) == 40
           && !called (@"$DDC setvcp 10 33"), joined (calls ()));
    FileUtils.remove (Brightness.TARGET ());

    // idle: dim, then back
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 60 100\n");
    forget_calls ();
    Brightness.dim ();
    check ("brightness dim: the value to come back to is kept, and the screen goes down to 10%",
           "\"value\": 60" in got (Brightness.DIMMED ()) && "\"screen\": \"ddc:7\"" in got (Brightness.DIMMED ())
           && called (@"$DDC setvcp 10 10"), got (Brightness.DIMMED ()) + joined (calls ()));
    forget_calls ();
    Brightness.dim ();
    check ("brightness dim: dimmed already, it does nothing", calls ().length == 0, joined (calls ()));
    // two at once: the second waits for the first, and a key is pressed meanwhile
    var first = Brightness.@lock (Brightness.LOCK ());
    FileUtils.rename (Brightness.DIMMED (), base_dir + "/dimmed-aside");
    var second = new Thread<bool> ("second", () => {
        Brightness.dim ();
        return true;
    });
    var at_lock = "-> FLOCK  ADVISORY  WRITE %d ".printf ((int) Posix.getpid ());
    wait_until (() => at_lock in got ("/proc/locks"), 5);
    FileUtils.rename (base_dir + "/dimmed-aside", Brightness.DIMMED ());
    Brightness.change (s, (c) => 65);
    var left_it = got (Brightness.TARGET ()) == "65";
    if (first != null)
        first.close ();
    second.join ();
    check ("brightness dim: what you set while a second dim waited is written", left_it && called (@"$DDC setvcp 10 65")
           && !FileUtils.test (Brightness.TARGET (), FileTest.EXISTS), joined (calls ()));
    forget_calls ();
    Brightness.restore ();
    check ("brightness: what you set while it was dimmed is the last word: nothing comes back over it", calls ().length == 0
           && Brightness.cached (s) == 65, joined (calls ()));
    // the key that wakes the screen, and restore () at the same moment: the key finds the screen's lock taken
    Brightness.dim ();
    var busy = Brightness.@lock (Brightness.STATE_LOCK ());
    var woken = new Thread<bool> ("woken", () => {
        Brightness.restore ();
        return true;
    });
    wait_until (() => at_lock in got ("/proc/locks"), 5);
    var taken = Brightness.@lock (Brightness.LOCK ()) == null;
    FileUtils.remove (Brightness.DIMMED ());   // what change () does until it finds it
    put (Brightness.CACHE (), "{\"screen\": \"ddc:7\", \"value\": 72}");
    put (Brightness.TARGET (), "72");
    if (busy != null)
        busy.close ();
    woken.join ();
    check ("brightness restore: a key pressed in the same moment is written", taken && called (@"$DDC setvcp 10 72")
           && !FileUtils.test (Brightness.TARGET (), FileTest.EXISTS), joined (calls ()));
    // a monitor that comes back while it's dimmed: the 10% it says isn't yours
    Brightness.dim ();
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 10 100\n");
    Brightness.resync ();
    var kept = Brightness.cached (s);
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 60 100\n");
    check ("brightness: looked for again while dimmed, it's still what you set, not 10%", kept == 60,
           kept != null ? "%d".printf (kept) : "null");
    FileUtils.utime (Brightness.CACHE (), UTimBuf () { actime = (time_t) 0, modtime = (time_t) 0 });   // old
    forget_calls ();
    Brightness.view ();
    check ("brightness: while dimmed, an old value isn't read again", count_calls (@"$DDC getvcp") == 0, joined (calls ()));
    Brightness.restore ();
    check ("brightness restore: the value from before, and the bar shows it",
           called (@"$DDC setvcp 10 60") && Brightness.cached (s) == 60
           && !FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS), joined (calls ()));
    if (Posix.geteuid () != 0) {
        forget_calls ();
        Posix.chmod (Common.RUNTIME_DIR (), 0500);
        Brightness.dim ();
        Posix.chmod (Common.RUNTIME_DIR (), 0700);
        check ("brightness dim: with nowhere to write the value to come back to, the screen stays bright",
               count_calls (@"$DDC setvcp") == 0 && !FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS), joined (calls ()));
    }
    FileUtils.utime (Brightness.CACHE (), UTimBuf () { actime = (time_t) 0, modtime = (time_t) 0 });
    forget_calls ();
    Brightness.view ();
    check ("brightness: a value older than 5 min is read from the screen again", count_calls (@"$DDC getvcp") == 1,
           joined (calls ()));
    answer (@"$DDC getvcp 10 --brief", "");
    Brightness.resync ();
    check ("brightness: a screen that doesn't answer over DDC/CI shows --",
           same (Brightness.view (), {Brightness.ICONS[2], "--", "offline"}));
    forget_calls ();
    Brightness.dim ();
    held = Brightness.@lock (Brightness.LOCK ());
    check ("brightness dim: …nor is it dimmed, with no value to come back to", held != null && count_calls (@"$DDC setvcp") == 0
           && !FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS), joined (calls ()));
    if (held != null)
        held.close ();
    // …and a key pressed while dim () asks a monitor that says nothing: that value waits for it
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 50 100\n");
    Brightness.sync (Brightness.screen (), true);
    answer (@"$DDC getvcp 10 --brief", "");
    var mute = base_dir + "/mute";
    script (@"$DDC getvcp 10 --brief", @"touch '$mute'; sleep 0.4\n");
    var asks = new Thread<bool> ("asks", () => {
        Brightness.dim ();
        return true;
    });
    wait_until (() => FileUtils.test (mute, FileTest.EXISTS), 5);
    var its_screen = Brightness.screen ();
    Brightness.change (its_screen, (c) => 65);
    asks.join ();
    FileUtils.remove (@"$stand_ins/answers/$(key_of (@"$DDC getvcp 10 --brief")).sh");
    check ("brightness dim: what you set while the monitor doesn't answer waits for it", "\"value\": 65" in got (Brightness.AWAY ("ddc:7", DELL))
           && !FileUtils.test (Brightness.TARGET (), FileTest.EXISTS), got (Brightness.AWAY ("ddc:7", DELL)) + " " + got (Brightness.TARGET ()));
    FileUtils.remove (Brightness.AWAY ("ddc:7", DELL));
    FileUtils.remove (Brightness.TARGET ());

    // the laptop panel
    answer ("hyprctl monitors -j", "[{\"name\": \"eDP-1\", \"focused\": true}]");
    var bl = fs + "/sys/class/backlight";
    put (@"$bl/intel_backlight/brightness", "1\n");
    put (@"$bl/intel_backlight/max_brightness", "8\n");
    put (@"$bl/zz_backlight/brightness", "1\n");
    s = Brightness.screen ();
    check ("brightness: the laptop panel's backlight, the first A to Z", s != null && s.kind == "backlight"
           && s.device == "intel_backlight" && s.name == "Laptop screen" && s.port == "eDP-1"
           && Brightness.key (s) == "backlight:intel_backlight");
    check ("brightness: 1 of 8 is 12% (12.5 rounded, a half to the even one)", Brightness.read_now (s) == 12,
           @"$(Brightness.read_now (s))");
    forget_calls ();
    Brightness.write_now (s, 0);
    check ("brightness: a backlight is never set to 0 (a black screen)",
           called ("brightnessctl -q -d intel_backlight set 1%"), joined (calls ()));
    put (Brightness.DIMMED (), "{\"screen\": \"ddc:7\", \"name\": \"DEL DELL U2720Q\", \"value\": 60}");   // unplugged while it was dimmed
    forget_calls ();
    Brightness.restore ();
    check ("brightness restore: another screen's value isn't given to this one, and waits for its own",
           count_calls ("brightnessctl") == 0 && count_calls ("ddcutil") == 0
           && !FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS), joined (calls ()));
    put (Brightness.DIMMED (), "{\"screen\": \"backlight:intel_backlight\", \"value\": 77}");   // the laptop idles meanwhile
    Brightness.restore ();
    answer ("hyprctl monitors -j", "[{\"name\": \"DP-9\", \"focused\": true}]");   // it's back
    answer (@"$DDC getvcp 10 --brief", "");
    forget_calls ();
    Brightness.resync ();
    check ("brightness: …while it's still waking up, it waits on", !called (@"$DDC setvcp 10 60")
           && FileUtils.test (Brightness.AWAY ("ddc:7", DELL), FileTest.EXISTS), joined (calls ()));
    put (Brightness.DIMMED (), "{\"screen\": \"ddc:7\", \"name\": \"DEL DELL U2720Q\", \"value\": 10}");   // idle again, before it got it
    Brightness.restore ();
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 10 100\n");
    var late = Brightness.view ();
    check ("brightness: …and the bar's next look gives it back", called (@"$DDC setvcp 10 60") && late[1] == "60%", joined (calls ()));
    put (Brightness.AWAY ("ddc:7", DELL), "{\"screen\": \"ddc:7\", \"name\": \"DEL DELL U2720Q\", \"value\": 60}");
    Brightness.change (Brightness.screen (), (c) => 80);
    check ("brightness: a value you set yourself is the last word", !FileUtils.test (Brightness.AWAY ("ddc:7", DELL), FileTest.EXISTS)
           && Brightness.view ()[1] == "80%", Brightness.view ()[1]);
    // another monitor on the same bus while the first one's still waits
    put (Brightness.AWAY ("ddc:7", "OLD ONE"), "{\"screen\": \"ddc:7\", \"name\": \"OLD ONE\", \"value\": 33}");
    put (Brightness.DIMMED (), "{\"screen\": \"ddc:7\", \"name\": \"DEL DELL U2720Q\", \"value\": 70}");
    forget_calls ();
    Brightness.restore ();
    check ("brightness: two monitors that share a bus each get their own back", called (@"$DDC setvcp 10 70")
           && !called (@"$DDC setvcp 10 33") && FileUtils.test (Brightness.AWAY ("ddc:7", "OLD ONE"), FileTest.EXISTS), joined (calls ()));
    FileUtils.remove (Brightness.AWAY ("ddc:7", "OLD ONE"));
    // a key pressed while the old value is given back
    put (Brightness.DIMMED (), "{\"screen\": \"ddc:7\", \"name\": \"DEL DELL U2720Q\", \"value\": 60}");
    var giving = base_dir + "/giving";
    script (@"$DDC getvcp 10 --brief", @"touch '$giving'; sleep 0.4; echo 'VCP 10 C 10 100'\n");
    var back = new Thread<bool> ("back", () => {
        Brightness.restore ();
        return true;
    });
    wait_until (() => FileUtils.test (giving, FileTest.EXISTS), 5);
    Brightness.change (Brightness.screen (), (c) => 90);
    back.join ();
    FileUtils.remove (@"$stand_ins/answers/$(key_of (@"$DDC getvcp 10 --brief")).sh");
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 10 100\n");
    check ("brightness: …and what you set meanwhile stays", Brightness.cached (Brightness.screen ()) == 90
           && last_set () == @"$DDC setvcp 10 90", last_set () + @" $(Brightness.cached (Brightness.screen ()))");
    // a stop, or a full disk, between the two places: the value is in one of them
    var too_long = string.nfill (300, 'x');   // its place can't be made: the file's name is too long
    put (Brightness.DIMMED (), "{\"screen\": \"ddc:7\", \"name\": \"" + too_long + "\", \"value\": 60}");
    Brightness.restore ();
    check ("brightness restore: a value that can't be written down for its screen isn't thrown away",
           FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS));
    FileUtils.remove (Brightness.DIMMED ());
    // …and while the monitor doesn't answer yet: its first look says nothing, the next ones do
    put (Brightness.DIMMED (), "{\"screen\": \"ddc:7\", \"name\": \"DEL DELL U2720Q\", \"value\": 60}");
    FileUtils.remove (giving);
    answer (@"$DDC getvcp 10 --brief", "");
    script (@"$DDC getvcp 10 --brief", @"[ -e '$giving' ] && { echo 'VCP 10 C 10 100'; exit; }; touch '$giving'; sleep 0.4\n");
    var was_ms = Brightness.again_ms;
    Brightness.again_ms = 100;
    forget_calls ();
    var waking = new Thread<bool> ("waking", () => {
        Brightness.restore ();
        return true;
    });
    wait_until (() => FileUtils.test (giving, FileTest.EXISTS), 5);
    Brightness.change (Brightness.screen (), (c) => 85);
    waking.join ();
    Brightness.again_ms = was_ms;
    FileUtils.remove (@"$stand_ins/answers/$(key_of (@"$DDC getvcp 10 --brief")).sh");
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 10 100\n");
    check ("brightness: what you set while the monitor still wakes up is written once it answers", last_set () == @"$DDC setvcp 10 85"
           && Brightness.cached (Brightness.screen ()) == 85 && !FileUtils.test (Brightness.TARGET (), FileTest.EXISTS)
           && !FileUtils.test (Brightness.AWAY ("ddc:7", DELL), FileTest.EXISTS), joined (calls ()));
    put (Brightness.AWAY ("ddc:7", DELL), "{\"screen\": \"ddc:7\", \"name\": \"DEL DELL U2720Q\", \"value\": 60}");
    put (Brightness.DETECTED (), "an old answer");
    forget_calls ();
    Brightness.resync ();
    check ("brightness: …which gets it when it's plugged in again, once", called (@"$DDC setvcp 10 60")
           && called ("ddcutil detect --brief") && !FileUtils.test (Brightness.AWAY ("ddc:7", DELL), FileTest.EXISTS), joined (calls ()));
    answer (@"$DDC getvcp 10 --brief", "");
    // …and while it still looks which screen it is
    var looking = base_dir + "/looking";
    script ("hyprctl monitors -j", @"touch '$looking'; sleep 0.4\n");
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 55 100\n");
    forget_calls ();
    var early = new Thread<bool> ("early", () => {
        Brightness.dim ();
        return true;
    });
    wait_until (() => FileUtils.test (looking, FileTest.EXISTS), 5);
    Brightness.restore ();
    early.join ();
    FileUtils.remove (@"$stand_ins/answers/$(key_of ("hyprctl monitors -j")).sh");
    check ("brightness restore: before dim knows its screen, it still ends bright", !FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS)
           && called (@"$DDC setvcp 10 55"), joined (calls ()));
    answer (@"$DDC getvcp 10 --brief", "");
    // back from idle while dim () still reads the screen: it waits for it, or it would stay dark
    var slow_get = @"$DDC getvcp 10 --brief";
    var dimming = base_dir + "/dimming";
    script (slow_get, @"touch '$dimming'; sleep 0.4; echo 'VCP 10 C 55 100'\n");
    forget_calls ();
    var dimmer = new Thread<bool> ("dimmer", () => {
        Brightness.dim ();
        return true;
    });
    wait_until (() => FileUtils.test (dimming, FileTest.EXISTS), 5);
    Brightness.restore ();
    dimmer.join ();
    FileUtils.remove (@"$stand_ins/answers/$(key_of (slow_get)).sh");
    var last = joined (calls ());
    check ("brightness restore: right after dim, it still ends bright", called (@"$DDC setvcp 10 55")
           && last.last_index_of ("setvcp 10 55") > last.last_index_of ("setvcp 10 10")
           && !FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS), last);
    // the brightness key, just as it goes dim
    FileUtils.remove (dimming);
    var go_on = base_dir + "/go on";
    var wait_for_it = @"for i in $$(seq 500); do [ -e '$go_on' ] && break; sleep 0.01; done";
    script (slow_get, @"touch '$dimming'; $wait_for_it; echo 'VCP 10 C 55 100'\n");
    forget_calls ();
    var late_dim = new Thread<bool> ("late", () => {
        Brightness.dim ();
        return true;
    });
    wait_until (() => FileUtils.test (dimming, FileTest.EXISTS), 5);
    Brightness.change (Brightness.screen (), (c) => 77);
    put (go_on, "");
    late_dim.join ();
    FileUtils.remove (go_on);
    FileUtils.remove (@"$stand_ins/answers/$(key_of (slow_get)).sh");
    check ("brightness: what you set just as it goes dim is what it has, and it isn't dimmed", last_set () == @"$DDC setvcp 10 77"
           && !FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS) && !FileUtils.test (Brightness.TARGET (), FileTest.EXISTS),
           joined (calls ()));
    answer ("hyprctl monitors -j", "[]");
    check ("brightness: no screen it can set", Brightness.screen () == null
           && same (Brightness.view (), {Brightness.ICONS[2], "--", "offline"}));
    answer ("hyprctl monitors -j", "not json");
    check ("brightness: Hyprland not answering is no screen too", Brightness.screen () == null);

    // the program, as the keys and hypridle run it (its /sys is the real one: read only)
    answer ("hyprctl monitors -j", "[{\"name\": \"DP-9\", \"focused\": true}]");
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 40 100\n");
    Brightness.FS_ROOT = null;
    Brightness.resync ();
    forget_calls ();
    string o, e;
    var status = run ({"brightness", "preset"}, out o, out e);
    check ("brightness preset: the next of 25, 50, 75, 100", status == 0 && called (@"$DDC setvcp 10 50"),
           @"$status $e " + joined (calls ()));
    run ({"brightness", "up"}, out o, out e);
    run ({"brightness", "down"}, out o, out e);
    run ({"brightness", "down"}, out o, out e);
    check ("brightness up and down: 5 at a time", called (@"$DDC setvcp 10 55") && called (@"$DDC setvcp 10 45"),
           joined (calls ()));
    status = run ({"brightness"}, out o, out e);
    check ("brightness on its own prints its view once",
           status == 0 && o == "{\"icon\": \"%s\", \"text\": \"45%%\", \"class\": \"\"}\n".printf (Brightness.ICONS[1]),
           @"$status $o $e");
    forget_calls ();
    status = run ({"brightness", "dim"}, out o, out e);
    var dimmed = called (@"$DDC setvcp 10 10");
    status += run ({"brightness", "restore"}, out o, out e);
    check ("brightness dim and restore, as hypridle runs them", status == 0 && dimmed && called (@"$DDC setvcp 10 40"),
           joined (calls ()));
    Brightness.FS_ROOT = fs;
}

// ── Keep-awake ──

void idle () {
    var text = """
listener {
    timeout = 300
    on-timeout = ~/.config/hypr/../bin/brightness dim
    on-resume = ~/.config/hypr/../bin/brightness restore
}
listener {
    timeout = 600
    on-timeout = ~/.config/hypr/scripts/lock.sh
}
listener {
    timeout = 900
    on-timeout = hyprctl dispatch 'hl.dsp.dpms({ action = "off" })'
}
listener {
    timeout = 1800
    on-timeout = systemctl suspend
}
listener {
    timeout = 2000
    on-timeout = notify-send hi
}
""";
    string[] got_stages = {};
    foreach (var st in Idle.stages (text))
        got_stages += @"$(st.label) $(st.minutes)";
    check ("keep-awake: hypridle's stages, each with its minutes",
           joined (got_stages) == "Dim 5 | Lock 10 | Screen off 15 | Suspend 30 | Run 33", joined (got_stages));
    put (Idle.HYPRIDLE (), text);
    check ("keep-awake: …read from ~/.config/hypr/hypridle.conf", Idle.stages ().length == 5);

    put (Idle.UNTIL (), "1766000000 3600\n");
    check ("keep-awake: the timer's end and the duration it was started with",
           Idle.until () == 1766000000 && Idle.duration () == 3600);
    put (Idle.UNTIL (), "1766000000");
    check ("keep-awake: an end without a duration", Idle.until () == 1766000000 && Idle.duration () == null);
    put (Idle.UNTIL (), "1766000000 soon");
    check ("keep-awake: a timer file it can't read is no timer", Idle.until () == null && Idle.duration () == null);
    FileUtils.remove (Idle.UNTIL ());
    check ("keep-awake: no timer file, no timer", Idle.until () == null);

    answer ("systemd-inhibit --list --json=short --no-pager",
            "[{\"who\": \"hyppuccin keep-awake\", \"what\": \"idle\"}, {\"who\": \"Realtime Kit\", \"what\": \"idle:sleep\"},"
            + " {\"who\": \"NetworkManager\", \"what\": \"sleep\"}, {\"who\": \"Waybar keep-awake\", \"what\": \"idle\"}]");
    var others = Idle.others ();
    check ("keep-awake: other apps holding off idle (not ours, not a sleep-only one)",
           joined (others) == "Realtime Kit", joined (others));
    answer ("systemd-inhibit --list --json=short --no-pager", "[{\"what\": \"idle\"}]");
    check ("keep-awake: a list it can't read is none", Idle.others ().length == 0);
    answer ("systemd-inhibit --list --json=short --no-pager", "");
    check ("keep-awake: no list, none", Idle.others ().length == 0);

    var ran = false;
    Idle.add (() => {
        ran = true;
        return false;
    });
    check ("keep-awake: Idle.add, in a file built beside it, is still GLib's", wait_until (() => ran, 2));

    // the view: no timer file of this run's, so nothing is ever turned off here
    FileUtils.remove (Idle.UNTIL ());
    var on = Idle.pids ().length > 0;
    var v = Idle.view ();
    check ("keep-awake: the bar's view follows the inhibitor that's held",
           on ? same (v, {Idle.ON, "On", "activated"}) : same (v, {Idle.OFF, "Off", "deactivated"}), view_text (v));
    string o, e;
    var status = run ({"idle"}, out o, out e);
    check ("idle on its own prints its view once", status == 0 && o.has_prefix ("{\"icon\": ")
           && (on ? "\"class\": \"activated\"" in o : "\"text\": \"Off\", \"class\": \"deactivated\"}" in o), @"$status $o");

    // on and off, by an inhibitor that's a stand-in
    foreach (var how_long in new string[] {"infinity", "3600"})
        script (@"systemd-inhibit --what=idle --who=$(Idle.WHO) --why=Turned on from the bar sleep $how_long", "sleep 30\n");
    var said = alone ("""
until='%s'
shown () { "$bin/idle" | cut -d'"' -f8,12; }
on () { n=0; until "$bin/idle" | grep -q '"activated"' || [ $n = 40 ]; do sleep 0.05; n=$((n + 1)); done; }
shown
"$bin/idle" toggle; on; shown
"$bin/idle" toggle; shown
"$bin/idle" hour; on; shown
cut -d' ' -f2 "$until"
echo '1000000000 3600' > "$until"
shown; shown
[ -e "$until" ] || echo no timer
""".printf (Idle.UNTIL ()));
    if (said == null) {
        stdout.printf ("# no process list of its own here (unshare): turning keep-awake and night light on and off isn't checked\n");
        return;
    }
    var steps = said.split ("\n");
    check ("idle toggle: keep-awake on, until it's turned off", steps.length > 3 && steps[0] == "Off\"deactivated"
           && steps[1] == "On\"activated" && steps[2] == "Off\"deactivated", said);
    check ("idle hour: on for 60 minutes, and the drawer knows which timer it was", steps.length > 5
           && steps[3] == "60m\"activated" && steps[4] == "3600", said);
    check ("keep-awake: a timer that ran out is off, its inhibitor and its file gone", steps.length > 7
           && steps[5] == "Off\"deactivated" && steps[6] == "Off\"deactivated" && steps[7] == "no timer", said);
}

// ── Media ──

const string MEDIA_FORMAT = "{{status}}\x1f{{playerName}}\x1f{{title}}\x1f{{artist}}\x1f{{album}}\x1f{{position}}\x1f"
                            + "{{mpris:length}}\x1f{{volume}}";

/* playerctl's metadata line: the fields, split by SEP. */
string meta (string[] fields) {
    return string.joinv (Media.SEP, fields) + "\n";
}

void media () {
    answer ("playerctl -l", "spotify\nfirefox.instance_1\nmpv\n");
    answer ("playerctl -p spotify status", "Paused\n");
    answer ("playerctl -p firefox.instance_1 status", "Playing\n");
    answer ("playerctl -p mpv status", "Playing\n");
    check ("media: the first player that's playing is chosen", Media.player () == "firefox.instance_1");
    answer ("playerctl -p firefox.instance_1 status", "Stopped\n");
    answer ("playerctl -p mpv status", "Paused\n");
    check ("media: …else the first one paused", Media.player () == "spotify");
    answer ("playerctl -p spotify status", "Stopped\n");
    answer ("playerctl -p mpv status", "Stopped\n");
    check ("media: …else none", Media.player () == null && Media.state () == null
           && same (Media.main_view (null), {"", "stopped"}));
    answer ("playerctl -p firefox.instance_1 status", "Playing\n");
    answer (@"playerctl -p firefox.instance_1 metadata --format $MEDIA_FORMAT",
            meta ({"Playing", "Firefox", "Rock & Roll Ain't Noise Pollution (Live)", "AC/DC", "Live", "1", "2", "1.0"}));
    var s = Media.state ();
    check ("media: the chosen player's metadata, field by field", s != null && s["title"] == "Rock & Roll Ain't Noise Pollution (Live)"
           && s["artist"] == "AC/DC" && s["player"] == "firefox.instance_1" && s["mpris:length"] == "2" && s["volume"] == "1.0");
    var v = Media.main_view (s);
    var line = Common.esc (Common.trunc ("Rock & Roll Ain't Noise Pollution (Live) - AC/DC", 35));
    check ("media: playing, the note in teal, then title - artist, cut to 35 and escaped",
           same (v, {"<span color='%s'>\xf3\xb0\x8e\x88</span>  %s".printf (Theme.COLORS["teal"], line), "playing"})
           && line == "Rock &amp; Roll Ain't Noise Pollution …", view_text (v));
    s["status"] = "Paused";
    s["title"] = "Song (feat. AC/DC)";
    v = Media.main_view (s);
    check ("media: paused, the note muted; an artist already in the title isn't said twice",
           same (v, {"<span color='%s'>\xf3\xb0\x8e\x88</span>  Song (feat. AC/DC)".printf (Theme.COLORS["muted"]), "paused"}),
           view_text (v));
    s["title"] = "";
    s["artist"] = "";
    check ("media: no title, Unknown title", "  Unknown title" in Media.main_view (s)[0]);
    answer (@"playerctl -p firefox.instance_1 metadata --format $MEDIA_FORMAT", meta ({"Playing", "Firefox"}));
    check ("media: metadata that doesn't add up is nothing playing", Media.state () == null);
    forget_calls ();
    Media.ctl ("next");
    check ("media ctl: the action goes to the chosen player", called ("playerctl -p firefox.instance_1 next"),
           joined (calls ()));
    check ("media: the same note for every player", Media.icon_of ("Spotify") == Media.ICONS[0, 1]);

    answer (@"playerctl -p firefox.instance_1 metadata --format $MEDIA_FORMAT",
            meta ({"Playing", "Firefox", "A & B", "C", "", "", "", ""}));
    script ("playerctl -a --follow metadata --format {{playerName}} {{status}} {{title}} {{artist}}",
            "echo 'firefox Playing A & B C'; sleep 1\n");
    string[] views = {};
    try {
        Media.run ((view) => views += view_text (view));
    } catch (Error e) {
        views += e.message;
    }
    check ("media: bard's watcher hands the bar the text twice (its text and its slide-out), then the class",
           views.length == 2 && views[1] == view_text ({Media.main_view (Media.state ())[0], Media.main_view (Media.state ())[0], "playing"}),
           joined (views));

    string o, e;
    var status = run ({"media"}, out o, out e);
    check ("media on its own prints the text and the class",
           status == 0 && o == "{\"text\": \"<span color='%s'>\xf3\xb0\x8e\x88</span>  A &amp; B - C\", \"class\": \"playing\"}\n"
               .printf (Theme.COLORS["teal"]), @"$status $o $e");
    forget_calls ();
    forget_calls ();
    status = run ({"media", "ctl", "nxet"}, out o, out e);
    check ("media ctl: a word it doesn't know is refused, and no player hears of it", status == 2 && calls ().length == 0
           && e == "media: nxet isn't previous, play-pause or next. See media --help.\n", e + joined (calls ()));
    status = run ({"media", "ctl", "play-pause"}, out o, out e);
    check ("media ctl play-pause, the program", status == 0 && called ("playerctl -p firefox.instance_1 play-pause"),
           joined (calls ()));
}

// ── Night light ──

void nightlight () {
    FileUtils.remove (Nightlight.STATE ());
    check ("night light: 4000 K until one is chosen", Nightlight.temp () == 4000);
    Nightlight.save (3250);
    check ("night light: the chosen temperature is kept", got (Nightlight.STATE ()) == "3250" && Nightlight.temp () == 3250);
    put (Nightlight.STATE (), "9000\n");
    var hot = Nightlight.temp ();
    put (Nightlight.STATE (), "100");
    check ("night light: kept between 2500 and 6000 K", hot == 6000 && Nightlight.temp () == 2500);
    put (Nightlight.STATE (), "warm");
    check ("night light: a file it can't read is 4000 K", Nightlight.temp () == 4000);
    FileUtils.remove (Nightlight.STATE ());
    put (Nightlight.OLD_STATE (), "3000\n");
    var t = Nightlight.temp ();
    check ("night light: where 2.2 kept it is moved, on first read", t == 3000
           && FileUtils.test (Nightlight.STATE (), FileTest.EXISTS)
           && !FileUtils.test (Nightlight.OLD_STATE (), FileTest.EXISTS));
    string[] feels = {};
    foreach (var k in new int[] {2500, 3000, 3001, 4000, 4001, 5000, 5001, 6000})
        feels += Nightlight.feel (k);
    check ("night light: how each temperature feels", joined (feels, ",")
           == "Candlelight,Candlelight,Warm,Warm,Soft,Soft,Barely tinted,Barely tinted", joined (feels, ","));
    var on = Nightlight.running ();
    var v = Nightlight.view ();
    check ("night light: the bar's view follows hyprsunset",
           on ? same (v, {Nightlight.ON, "3000K", "on"}) : same (v, {Nightlight.OFF, "Off", "off"}), view_text (v));
    string o, e;
    var status = run ({"nightlight"}, out o, out e);
    check ("nightlight on its own prints its view once", status == 0
           && o == "{\"icon\": \"%s\", \"text\": \"%s\", \"class\": \"%s\"}\n".printf (v[0], v[1], v[2]), @"$status $o $e");
    script ("hyprsunset -t 3000", "sleep 30\n");
    var said = alone ("""
shown () { "$bin/nightlight" | cut -d'"' -f8,12; }
shown
"$bin/nightlight" toggle
n=0; until "$bin/nightlight" | grep -q '"on"' || [ $n = 40 ]; do sleep 0.05; n=$((n + 1)); done
shown
"$bin/nightlight" toggle; shown
""");
    if (said != null)   // idle () says it when it can't
        check ("nightlight toggle: on at the kept temperature, then off", said == "Off\"off\n3000K\"on\nOff\"off\n", said);
}

// ── Notifications ──

[DBus (name = "org.hyppuccin.Notifications")]
public class Bell : Object {
    public uint count = 0;
    public bool dnd = false;

    [DBus (name = "State")]
    public void state (out uint count, out bool dnd) throws Error {
        count = this.count;
        dnd = this.dnd;
    }

    [DBus (name = "Changed")]
    public signal void changed (uint count, bool dnd);

    [DBus (visible = false)]
    public void change (uint count, bool dnd) {
        this.count = count;
        this.dnd = dnd;
        changed (count, dnd);
    }
}

/* Notif.asked (), from a thread of its own: the stand-in answers on this one. */
string asked (DBusConnection conn) {
    string? said = null;
    var t = new Thread<bool> ("asked", () => {
        var v = Notif.asked (conn);
        said = v == null ? "null" : view_text (v);
        return true;
    });
    wait_until (() => said != null, 5);
    t.join ();
    return said ?? "(no answer)";
}

void notif () {
    check ("notifications: the bar's bell, its glyph and words for each state",
           same (Notif.view (0, false), {Notif.BELL, "None", "none"})
           && same (Notif.view (2, false), {Notif.NEW, "2 new", "notification"})
           && same (Notif.view (1, true), {Notif.DND, "1 new", "dnd-notification"})
           && same (Notif.view (0, true), {Notif.DND, "Silenced", "dnd-none"}));
    // on this run's own bus only: never the session's real org.freedesktop.Notifications
    var address = Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS") ?? "";
    var runtime = Environment.get_variable ("HOST_RUNTIME_DIR") ?? "/run/user";
    if (address == "" || address.has_prefix (@"unix:path=$runtime/")) {
        check ("notifications: on a session bus of its own (dbus-run-session)", false, address);
        return;
    }
    DBusConnection conn;
    try {
        conn = Bus.get_sync (BusType.SESSION);
    } catch (Error e) {
        check ("notifications: the bus", false, e.message);
        return;
    }
    string o, e;
    var status = run ({"notif"}, out o, out e);
    check ("notif with notifications not running: says so, exit 1", status == 1 && o == ""
           && e == "notif: notifications isn't running. Start it (systemctl --user start hyppuccin-notifications), then try again.\n",
           @"$status $e");
    var bell = new Bell ();
    var owned = false;
    try {
        conn.register_object (Notif.PATH, bell);
    } catch (IOError err) {
        check ("notifications: the stand-in", false, err.message);
        return;
    }
    var id = Bus.own_name_on_connection (conn, Notif.BUS, BusNameOwnerFlags.DO_NOT_QUEUE, () => owned = true, null);
    if (!wait_until (() => owned, 5)) {
        check ("notifications: the stand-in takes its name on this bus", false);
        return;
    }
    var views = new AsyncQueue<string> ();
    new Thread<bool> ("bell", () => {
        try {
            Notif.run ((view) => views.push (view_text (view)));
        } catch (Error err) {
            views.push (err.message);
        }
        return true;
    });
    string[] seen = {};
    SourceFunc took = () => {
        string? v;
        while ((v = views.try_pop ()) != null)
            seen += v;
        return false;
    };
    wait_until (() => { took (); return seen.length > 0; }, 3);
    idle_for (0.4);
    took ();
    check ("the bar's bell shows how it is when the bar starts",
           joined (seen) == view_text ({Notif.BELL, "None", "none"}), joined (seen));
    bell.change (1, false);
    wait_until (() => { took (); return seen.length > 1; }, 3);
    check ("…and each change at once", seen[seen.length - 1] == view_text ({Notif.NEW, "1 new", "notification"}),
           seen[seen.length - 1]);
    bell.change (1, true);
    wait_until (() => { took (); return seen.length > 2; }, 3);
    check ("…do not disturb with its own glyph", seen[seen.length - 1] == view_text ({Notif.DND, "1 new", "dnd-notification"}),
           seen[seen.length - 1]);
    bell.change (0, true);
    wait_until (() => { took (); return seen.length > 3; }, 3);
    check ("…and that it's silent with none", seen[seen.length - 1] == view_text ({Notif.DND, "Silenced", "dnd-none"}),
           seen[seen.length - 1]);
    bell.change (0, false);
    status = run ({"notif"}, out o, out e);
    check ("notif on its own prints it once",
           status == 0 && o == "{\"icon\": \"%s\", \"text\": \"None\", \"class\": \"none\"}\n".printf (Notif.BELL),
           @"$status $o $e");
    var now = asked (conn);
    check ("notifications: the bell asks notifications itself (asked)", now == view_text ({Notif.BELL, "None", "none"}),
           now);
    Bus.unown_name (id);
    idle_for (0.3);
    now = asked (conn);
    check ("notifications: …and nothing while it isn't there", now == "null", now);
}

// ── Updates ──

string updates_dir;   // PATH with no checkupdates

void updates () {
    var pkgs = Updates.parse ("linux 6.1.1-1 -> 6.2.1-1\nnot an update\nfirefox 120.0-1 -> 121.0-1\n\n", "repo");
    check ("updates: checkupdates' lines, the others passed over", pkgs.length == 2 && pkgs[0].name == "linux"
           && pkgs[0].old == "6.1.1-1" && pkgs[0].@new == "6.2.1-1" && pkgs[1].name == "firefox" && pkgs[1].src == "repo");
    answer ("checkupdates --nocolor", "linux 6.1.1-1 -> 6.2.1-1\nfirefox 120.0-1 -> 121.0-1\n");
    const string ASKED = "curl -sSf -m 30 --data-urlencode arg[]=yay-bin https://aur.archlinux.org/rpc/v5/info";
    answer ("pacman -Qm", "yay-bin 12.0-1\nheld-bin 1.0-1\n");
    answer ("pacman-conf IgnorePkg", "held-bin\n");
    answer (ASKED, "{\"results\": [{\"Name\": \"yay-bin\", \"PackageBase\": \"yay-bin\", \"Version\": \"12.1-1\"}]}");
    var problems = Updates.check ();
    var data = Updates.load ();
    check ("updates check: repo updates and the AUR's, kept in the cache",
           problems.length == 0 && data != null && data.repo.length == 2 && data.aur.length == 1
           && data.aur[0].src == "aur" && data.aur[0].name == "yay-bin" && data.aur[0].@new == "12.1-1" && data.errors.length == 0 && (get_real_time () / 1e6 - data.time).abs () < 60);
    var cache = got (Updates.CACHE ());
    check ("updates: the cache as sysupdate.sh reads it", "\"repo\": [{\"name\": \"linux\", \"old\": \"6.1.1-1\", \"new\": \"6.2.1-1\", \"src\": \"repo\"}"
           in cache && "\"errors\": []" in cache, cache);
    var v = Updates.view ();
    check ("updates: the bar shows how many", same (v, {Updates.ICON, "3", "some"}), view_text (v));
    // pacman.conf can't be read: what's held isn't known, and held-bin would be offered
    answer ("pacman-conf IgnorePkg", "", 1);
    answer (ASKED.replace ("arg[]=yay-bin", "arg[]=yay-bin --data-urlencode arg[]=held-bin"),
            "{\"results\": [{\"Name\": \"held-bin\", \"PackageBase\": \"held-bin\", \"Version\": \"2.0-1\"}]}");
    problems = Updates.check ();
    check ("updates: when pacman.conf doesn't say what's held, nothing from the AUR is offered", Updates.load ().aur.length == 0
           && joined (problems) == "Couldn't check the AUR. Try again in a minute.", joined (problems));
    answer ("pacman-conf IgnorePkg", "held-bin\n");
    FileUtils.remove (Updates.LOCK ());
    DirUtils.create (Updates.LOCK (), 0700);
    problems = Updates.check ();
    check ("updates: a check that can't begin says so", problems.length == 1 && problems[0].has_prefix ("Couldn't check for updates: "), joined (problems));
    DirUtils.remove (Updates.LOCK ());
    answer ("checkupdates --nocolor", "", 2);
    answer (ASKED, "", 6);
    problems = Updates.check ();
    check ("updates: an AUR that doesn't answer is said", joined (problems) == "Couldn't check the AUR. Try again in a minute.",
           joined (problems));
    answer ("pacman -Qm", "");
    Updates.check ();
    v = Updates.view ();
    check ("updates: up to date (checkupdates' exit 2), the item hides", same (v, {"", "", "none"}), view_text (v));
    answer ("checkupdates --nocolor", "", 1);
    problems = Updates.check ();
    v = Updates.view ();
    check ("updates: a check that failed says so, and the bar shows ?",
           joined (problems) == "Couldn't check the official repos. Try again in a minute."
           && same (v, {Updates.ICON, "?", "error"}), joined (problems) + view_text (v));
    var many = new StringBuilder ();
    for (var i = 0; i < 25; i++)
        many.append (@"pkg$i 1-1 -> 2-1\n");
    answer ("checkupdates --nocolor", many.str);
    Updates.check ();
    check ("updates: 25 or more is many", same (Updates.view (), {Updates.ICON, "25", "many"}));
    var path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", updates_dir, true);
    problems = Updates.check ();
    Environment.set_variable ("PATH", path, true);
    check ("updates: without checkupdates, it says which package it needs",
           joined (problems) == "Checking the official repos needs the pacman-contrib package.", joined (problems));
    var now = get_real_time () / 1e6;
    check ("updates: how long ago", Updates.ago (now - 30) == "just now" && Updates.ago (now - 300) == "5 min ago"
           && Updates.ago (now - 7300) == "2 h ago", Updates.ago (now - 300));
    put (Updates.CACHE (), "{\"time\": 1, \"repo\": []}");
    check ("updates: a cache without all it needs is none", Updates.load () == null);
    put (Updates.CACHE (), "{\"time\": 0, \"repo\": [], \"aur\": [], \"errors\": []}");
    answer ("checkupdates --nocolor", "linux 6.1.1-1 -> 6.2.1-1\n");
    v = Updates.view ();
    check ("updates: a cache older than 30 min shows what it knows (nothing here)…", same (v, {"", "", "none"}));
    var fresh = wait_until (() => { var d = Updates.load (); return d != null && d.time > 1000; }, 15);
    check ("updates: …and starts a check in the background (bin/updates check)", fresh
           && Updates.load ().repo.length == 1, got (Updates.CACHE ()));
    put (Updates.CACHE (), "{\"time\": 99999999999, \"repo\": [], \"aur\": [], \"errors\": []}");
    Updates.view ();
    check ("updates: …and for one from the future, after a clock that was ahead",
           wait_until (() => { var d = Updates.load (); return d != null && d.time < 99999999999; }, 15), got (Updates.CACHE ()));

    string o, e;
    answer ("checkupdates --nocolor", "", 1);
    var status = run ({"updates", "check"}, out o, out e);
    check ("updates check, a failed check: said on stderr, exit 1", status == 1 && o == ""
           && e == "updates: couldn't check the official repos. Try again in a minute.\n", @"$status $e");
    answer ("checkupdates --nocolor", "linux 6.1.1-1 -> 6.2.1-1\n");
    status = run ({"updates", "check"}, out o, out e);
    check ("updates check, it went well: exit 0, quietly", status == 0 && o == "" && e == "", @"$status $e");
    status = run ({"updates"}, out o, out e);
    check ("updates on its own prints its view once",
           status == 0 && o == "{\"icon\": \"%s\", \"text\": \"1\", \"class\": \"some\"}\n".printf (Updates.ICON), @"$status $o");
}

// ── Network ──

const string NMCLI_DEV = "nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev";
const string NMCLI_LIST = "nmcli -t -f ACTIVE,SSID,SIGNAL,FREQ,CHAN,RATE,SECURITY dev wifi list --rescan no";
const string NMCLI_ACTIVE = "nmcli -t -f NAME,TYPE,DEVICE connection show --active";

void wifi () {
    // ./test quick's Bar facts
    var bands = @"$(Wifi.band ("5955 MHz")) $(Wifi.band ("5925 MHz")) $(Wifi.band ("5180 MHz")) $(Wifi.band ("2437 MHz"))";
    check ("Wi-Fi: 6 GHz from 5925 MHz, not 5 GHz by its first digit", bands == "6 GHz 6 GHz 5 GHz 2.4 GHz", bands);
    var f = Wifi.split ("yes:Home\\: 5G:62");
    check ("network: nmcli's fields, with \\: inside one", joined (f) == "yes | Home: 5G | 62"
           && Wifi.split ("a:").length == 2 && Wifi.split ("").length == 1, joined (f));
    f = Wifi.split ("no:Up\\\\Down\\\\:70:a\\\\\\:b");
    check ("network: …and a \\ in a name, which nmcli writes twice, also at its end",
           joined (f) == "no | Up\\Down\\ | 70 | a\\:b", joined (f));
    string[] speeds = {Wifi.human (999), Wifi.human (1500), Wifi.human (2.5e6), Wifi.human (0.5), Wifi.human (1e12)};
    check ("network: speeds as people read them", joined (speeds) == "999 B/s | 1.5 kB/s | 2.5 MB/s | 0 B/s | 1.0 TB/s",
           joined (speeds));
    check ("network: the signal's glyph by fifths", Wifi.sig_icon (0) == Wifi.ICONS[0] && Wifi.sig_icon (19) == Wifi.ICONS[0]
           && Wifi.sig_icon (20) == Wifi.ICONS[1] && Wifi.sig_icon (100) == Wifi.ICONS[4]);

    answer (NMCLI_DEV, "wlan0:wifi:connected:Home\\: 5G & more\nenp3s0:ethernet:unavailable:\nlo:loopback:connected (externally):lo\n");
    answer (NMCLI_LIST, "no:Cafe:90:2437 MHz:6:54 Mbit/s:WPA2\nyes:Home\\: 5G & more:62:5180 MHz:36:270 Mbit/s:WPA2\n"
            + "no:Home\\: 5G & more:70:2412 MHz:1:130 Mbit/s:WPA2\nno::50:2412 MHz:1:54 Mbit/s:\nno:Odd:--:2412 MHz:1:54 Mbit/s:\n");
    answer (NMCLI_ACTIVE, "Home\\: 5G & more:802-11-wireless:wlan0\n");
    Wifi.Link? w, eth;
    Wifi.links (out w, out eth);
    check ("network: the connected Wi-Fi device, no ethernet", w != null && w.device == "wlan0"
           && w.connection == "Home: 5G & more" && eth == null);
    string[] nets = {};
    var found = Wifi.networks ();
    foreach (var n in found.data)
        nets += @"$(n.ssid) $(n.signal) $(n.freq)";
    check ("network: one row per network, the one in use first, then the strongest",
           joined (nets) == "Home: 5G & more 62 5180 MHz | Cafe 90 2437 MHz", joined (nets));
    var v = Wifi.view ();
    check ("network: on Wi-Fi, its signal's glyph and its name, escaped",
           same (v, {Wifi.ICONS[3], "Home: 5G &amp; more", "wifi"}), view_text (v));
    // nmcli says yes and no in your language, -t or not
    script (NMCLI_LIST, "case \"$LC_ALL $LANGUAGE\" in *de*) "
            + "printf 'nein:Cafe:90:2437 MHz:6:54 Mbit/s:WPA2\\nja:Home:62:5180 MHz:36:270 Mbit/s:WPA2\\n'; exit 0;; esac\n");
    string? all = Environment.get_variable ("LC_ALL"), language = Environment.get_variable ("LANGUAGE");
    Environment.set_variable ("LC_ALL", "de_DE.UTF-8", true);
    Environment.set_variable ("LANGUAGE", "de", true);
    v = Wifi.view ();
    found = Wifi.networks ();
    if (all != null)
        Environment.set_variable ("LC_ALL", all, true);
    else
        Environment.unset_variable ("LC_ALL");
    if (language != null)
        Environment.set_variable ("LANGUAGE", language, true);
    else
        Environment.unset_variable ("LANGUAGE");
    check ("network: …and in another language, the one in use still first, with its own signal",
           v[0] == Wifi.ICONS[3] && found[0].active == "yes", view_text (v));
    answer (NMCLI_ACTIVE, "Home\\: 5G & more:802-11-wireless:wlan0\nvpn-is:wireguard:vpn-is\nwork:vpn:tun0\n");
    v = Wifi.view ();
    check ("network: a VPN on, its name after the network's, and a class of its own",
           same (v, {Wifi.ICONS[3], "Home: 5G &amp; more  \xf3\xb0\x96\x82 vpn-is", "wifi vpn"}), view_text (v));
    answer ("nmcli -t -g IP4.ADDRESS,IP4.DNS dev show vpn-is", "10.2.0.2/32\n10.2.0.1 | 10.2.0.9\n\n");
    answer ("nmcli -g wireguard.peers connection show id vpn-is",
            "public-key = KEY, endpoint = x, endpoint=185.1.2.3\\:51820, allowed-ips=0.0.0.0/0\n");
    answer ("nmcli -t -g IP4.ADDRESS,IP4.DNS,VPN.TYPE connection show id work",
            "10.8.0.6/24\n10.8.0.1 | 10.8.0.2\norg.freedesktop.NetworkManager.openvpn\n");
    var vpns = Wifi.vpns ();
    check ("network: a WireGuard tunnel, its address, DNS, endpoint (no keys), all traffic through it",
           vpns.length == 2 && vpns[0].name == "vpn-is" && vpns[0].kind == "WireGuard" && vpns[0].ip == "10.2.0.2"
           && vpns[0].dns == "10.2.0.1, 10.2.0.9" && vpns[0].endpoint == "185.1.2.3" && vpns[0].full == true,
           vpns.length == 0 ? "none" : @"$(vpns[0].ip) $(vpns[0].dns) $(vpns[0].endpoint)");
    check ("network: a VPN plugin's, by its kind (Openvpn), whether all goes through it unknown",
           vpns.length == 2 && vpns[1].kind == "Openvpn" && vpns[1].ip == "10.8.0.6" && vpns[1].dns == "10.8.0.1, 10.8.0.2"
           && vpns[1].endpoint == "" && vpns[1].full == null);
    var bare = Wifi.vpns (false);
    check ("network: for the bar, only names (no more nmcli calls)", bare.length == 2 && bare[0].ip == null);
    string o, e;
    var status = run ({"wifi"}, out o, out e);
    check ("wifi on its own prints its view once, two classes as a list",
           status == 0 && o == "{\"icon\": \"%s\", \"text\": \"Home: 5G &amp; more  \xf3\xb0\x96\x82 vpn-is\", \"class\": [\"wifi\", \"vpn\"]}\n"
               .printf (Wifi.ICONS[3]), @"$status $o $e");
    answer (NMCLI_DEV, "wlan0:wifi:disconnected:\n");
    v = Wifi.view ();
    check ("network: offline with a VPN, the VPN alone", same (v, {"\xf3\xb0\xa4\xae", "\xf3\xb0\x96\x82 vpn-is",
           "disconnected vpn"}), view_text (v));
    answer (NMCLI_ACTIVE, "");
    check ("network: offline", same (Wifi.view (), {"\xf3\xb0\xa4\xae", "Offline", "disconnected"}));
    answer ("nmcli radio wifi", "disabled\n");
    check ("network: Wi-Fi turned off is off, not lost", same (Wifi.view (), {"\xf3\xb0\xa4\xae", "Offline", "off"}),
           view_text (Wifi.view ()));
    answer (NMCLI_DEV, "enp3s0:ethernet:connected:Wired connection 1\nwlan0:wifi:connected:Home\n");
    check ("network: wired comes before Wi-Fi", same (Wifi.view (), {"\xf3\xb0\x88\x80", "Wired", "ethernet"}));
    status = run ({"wifi"}, out o, out e);
    check ("wifi on its own: one class as text", o == "{\"icon\": \"\xf3\xb0\x88\x80\", \"text\": \"Wired\", \"class\": \"ethernet\"}\n", o);

    Wifi.FS_ROOT = fs;
    var stats = fs + "/sys/class/net/wlan0/statistics";
    put (@"$stats/rx_bytes", "1000\n");
    put (@"$stats/tx_bytes", "500\n");
    double down, up;
    Wifi.rates ("wlan0", out down, out up);
    var first = down == 0 && up == 0;
    Wifi.counted["wlan0"].when -= 5 * TimeSpan.SECOND;
    put (@"$stats/rx_bytes", "21000\n");
    put (@"$stats/tx_bytes", "500\n");
    Wifi.rates ("wlan0", out down, out up);
    check ("network: speeds from the device's byte counts, since the last look", first && down > 3000 && down <= 4000
           && up == 0, @"$down $up");
    put (@"$stats/rx_bytes", "700\n");   // the driver started again: it counts from 0
    Wifi.rates ("wlan0", out down, out up);
    check ("network: …none where the counting started again", down == 0 && up == 0, @"$down $up");
    Wifi.counted["wlan0"].when -= 3600 * TimeSpan.SECOND;   // the drawer, open an hour ago
    put (@"$stats/rx_bytes", "360000700\n");
    Wifi.rates ("wlan0", out down, out up);
    check ("network: …nor over the hour since it was last open", down == 0 && up == 0, @"$down $up");
    Wifi.rates ("nothing0", out down, out up);
    check ("network: a device it can't read, 0", down == 0 && up == 0);

    script ("nmcli monitor", "echo 'wlan0: disconnected'; sleep 1\n");
    var shown = 0;
    try {
        Wifi.run ((view) => shown++);
    } catch (Error err) {
    }
    check ("network: bard's watcher shows it at once, and when nmcli monitor says something", shown == 2,
           shown.to_string ());
}

// ── The app list (./test quick's App drawer list checks, and more) ──

/* The app drawer's list as menus.vala makes it: GIO's apps, those applist shows, in its order. */
string[] drawer (string? text, string launcher_json) {
    FileUtils.remove (Applist.LIST ());
    if (text != null)
        put (Applist.LIST (), text);
    var keep = Applist.listed ();
    var names = new HashTable<string, string> (str_hash, str_equal);
    foreach (var a in AppInfo.get_all ())
        if (a.should_show () && Applist.shown (((DesktopAppInfo) a).get_filename (), keep))
            names[Applist.app_id (a.get_id ())] = a.get_name ();
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (launcher_json);
    } catch (Error e) {
        return {e.message};
    }
    return Applist.ordered (names, parser.get_root ().get_object ());
}

void app_list () {
    var apps = base_dir + "/apps";
    var root = apps + "/tree";
    var system = apps + "/system/applications";
    var yours = apps + "/data/applications";
    string[,] entries = {{"system", "Vlc", ""}, {"system", "Okular", ""}, {"system", "Kitty", ""},
                         {"system", "Handler", "NoDisplay=true\n"}, {"yours", "Mine", ""}, {"yours", "Okular", ""}};
    for (var i = 0; i < entries.length[0]; i++)
        put (@"$(entries[i, 0] == "system" ? system : yours)/$(entries[i, 1].down ()).desktop",
             @"[Desktop Entry]\nType=Application\nName=$(entries[i, 1])\nExec=true\n$(entries[i, 2])");
    put (Applist.HISTORY (), "2 mine.desktop\n9 vlc\nlots kitty\n");
    var was = Environment.get_variable ("HYPPUCCIN_ROOT");
    Environment.set_variable ("HYPPUCCIN_ROOT", root, true);   // apps.txt is this run's own
    var some = "# a comment\n\nkitty.desktop\nhandler\ngone\n";
    string[] whats = {"an app that isn't in apps.txt stays out, your own entries always show",
                      "without apps.txt it shows every app", "most used first, then A to Z", "your order, then A to Z"};
    string?[] texts = {some, null, null, null};
    string[] launchers = {"{\"sort\": \"name\"}", "{\"sort\": \"name\"}", "{}",
                          "{\"sort\": \"custom\", \"order\": [\"okular\", \"gone\", \"vlc.desktop\", \"okular\"]}"};
    string[] wants = {"kitty mine okular", "kitty mine okular vlc", "vlc mine kitty okular", "okular vlc kitty mine"};
    for (var i = 0; i < whats.length; i++) {
        var order = joined (drawer (texts[i], launchers[i]), " ");
        check (@"the app drawer: $(whats[i])", order == wants[i], order);
    }
    check ("app list: an app's ID, without .desktop", Applist.app_id (" org.gnome.Nautilus.desktop\n") == "org.gnome.Nautilus"
           && Applist.app_id ("vlc") == "vlc");
    FileUtils.remove (Applist.LIST ());
    check ("app list: without apps.txt, no list", Applist.listed () == null);
    put (Applist.LIST (), "# only comments\n");
    var listed = Applist.listed ();
    check ("app list: an apps.txt with none listed shows none of the installed ones",
           listed != null && listed.length == 0 && !Applist.shown (system + "/vlc.desktop", listed)
           && Applist.shown (yours + "//okular.desktop", listed), listed == null ? "null" : listed.length.to_string ());
    var before_that = got (Applist.HISTORY ());
    try {
        FileUtils.set_data (Applist.HISTORY (), "3 kitty.desktop\n2 caf\xe9.desktop\n".data);
    } catch (FileError e) {
    }
    var odd = Applist.used ();
    check ("app drawer: a start of an app whose file's name isn't UTF-8 is counted too", odd.size () == 2
           && odd[Applist.app_id ("caf\xe9.desktop")] == 2, odd.size ().to_string ());
    put (Applist.HISTORY (), before_that);
    var used = Applist.used ();
    check ("app list: how often each was started (a line it can't read is passed over)",
           used.size () == 2 && used["mine"] == 2 && used["vlc"] == 9);
    var dirs = Applist.SYSTEM_DIRS ();
    check ("app list: the system's app folders, never your own", dirs[0] == system && !(yours in dirs)
           && "/var/lib/flatpak/exports/share/applications" in dirs, joined (dirs));
    Environment.set_variable ("HYPPUCCIN_ROOT", was, true);
}

// ── Screens ──

const string MONITORS = """[{"name": "DP-2", "description": "Dell Inc. DELL U2720Q 4G2X", "make": "Dell Inc.",
  "model": "DELL U2720Q", "width": 2560, "height": 1440, "refreshRate": 143.99600, "focused": true, "disabled": false,
  "scale": 1.2500001, "vrr": true, "availableModes": ["2560x1440@59.95Hz", "2560x1440@144.00Hz", "1920x1080@60.00Hz",
  "2560x1440@144.00Hz", "3840x2160@30.00Hz", "2560x1440@120.00Hz"]},
 {"name": "eDP-1", "description": "BOE 0x0BCA", "make": "", "model": "", "width": 1920, "height": 1200,
  "refreshRate": 60.0, "focused": false, "disabled": true, "scale": 1, "vrr": false, "availableModes": ["1920x1200@60.00Hz"]}]""";

void monitors () {
    var m = Monitors.parse_mode ("1920x1080@119.88Hz");
    check ("screens: a mode's size and rate", m.w == 1920 && m.h == 1080 && m.hz == 119.88);
    check ("screens: kept by the monitor itself, the laptop panel by its port",
           Monitors.key ("eDP-1", "BOE 0x0BCA") == "eDP-1" && Monitors.key ("DP-2", "Dell Inc. X 1") == "desc:Dell Inc. X 1"
           && Monitors.key ("DP-2", "") == "DP-2");
    check ("screens: how each is connected, in words", Monitors.kind ("eDP-1") == "Laptop screen" && Monitors.kind ("HDMI-A-1") == "HDMI"
           && Monitors.kind ("DP-3") == "DisplayPort / USB-C" && Monitors.kind ("Virtual-1") == "Virtual");
    check ("screens: a scale as few digits as it needs", Monitors.fmt_scale (1.25) == "1.25" && Monitors.fmt_scale (2) == "2"
           && Monitors.fmt_scale (1.5) == "1.5" && Monitors.SCALES.length == 4);
    answer ("hyprctl monitors all -j", MONITORS);
    var outs = Monitors.outputs ();
    var d = outs.length > 0 ? outs[0] : new Monitors.Output ();
    check ("screens: its modes, biggest then fastest first, each once",
           joined (d.modes ?? new string[0]) == "3840x2160@30.00 | 2560x1440@144.00 | 2560x1440@120.00 | 2560x1440@59.95 | 1920x1080@60.00",
           joined (d.modes ?? new string[0]));
    check ("screens: the current mode is the offered one nearest to the rate reported (143.996 → 144.00)",
           d.mode == "2560x1440@144.00" && d.res[0] == 2560 && d.res[1] == 1440 && d.hz == 144.0, d.mode);
    check ("screens: its name, kind, key and settings", d.name == "DP-2" && d.desc == "Dell Inc. DELL U2720Q"
           && d.key == "desc:Dell Inc. DELL U2720Q 4G2X" && d.kind == "DisplayPort / USB-C" && d.scale == 1.25 && d.vrr
           && d.focused && !d.disabled, @"$(d.desc) $(d.key) $(d.scale)");
    check ("screens: the laptop panel, off, by its description", outs.length == 2 && outs[1].disabled
           && outs[1].desc == "BOE 0x0BCA" && outs[1].key == "eDP-1");
    answer ("hyprctl monitors all -j", "");
    check ("screens: Hyprland not answering, none", Monitors.outputs ().length == 0);
    answer ("hyprctl monitors all -j", MONITORS);

    var lua = "hyprctl eval hl.monitor({ output = \"DP-2\", mode = \"2560x1440@120.00\", position = \"auto\", scale = \"1.5\", vrr = 0, cm = \"srgb\" })";
    answer (lua, "ok\n");
    forget_calls ();
    var err = Monitors.apply ("DP-2", "2560x1440@120.00", 1.5, false, "", "");
    check ("screens: a change goes to Hyprland at once (hyprctl eval)", err == null && called (lua), joined (calls ()));
    answer (lua, "error: invalid mode\n");
    err = Monitors.apply ("DP-2", "2560x1440@120.00", 1.5, false, "", "");
    check ("screens: …and what Hyprland says when it can't", err == "error: invalid mode", err ?? "null");
    answer (lua, "");
    err = Monitors.apply ("DP-2", "2560x1440@120.00", 1.5, false, "", "");
    check ("screens: …or that it failed", err == "Hyprland didn't take the change, and doesn't say why. Try again.", err ?? "null");

    put (Monitors.STATE (), "DP-1 1920x1080@60.00 1 0\ndesc:Dell Inc. X 1\t2560x1440@59.95\t1.25\t1\nbad line\n");
    var saved = Monitors.saved ();
    check ("screens: saved settings, an older line and a newer one",
           saved.length == 2 && saved[0].screen == "DP-1" && saved[0].scale == "1" && !saved[0].vrr
           && saved[1].screen == "desc:Dell Inc. X 1" && saved[1].mode == "2560x1440@59.95" && saved[1].vrr);
    Monitors.save ("eDP-1", "1920x1200@60.00", 1.5, false, "", 0);
    Monitors.save ("DP-1", "1920x1080@144.00", 2, true, "");
    check ("screens: saved in place, a new one where it's asked to go",
           got (Monitors.STATE ()) == "eDP-1\t1920x1200@60.00\t1.5\t0\nDP-1\t1920x1080@144.00\t2\t1\n"
           + "desc:Dell Inc. X 1\t2560x1440@59.95\t1.25\t1\n", got (Monitors.STATE ()));
    Monitors.forget ("DP-1");
    Monitors.save ("HDMI-A-1", "1920x1080@60.00", 1, false, "");
    check ("screens: forgotten, and a new one last",
           got (Monitors.STATE ()) == "eDP-1\t1920x1200@60.00\t1.5\t0\ndesc:Dell Inc. X 1\t2560x1440@59.95\t1.25\t1\n"
           + "HDMI-A-1\t1920x1080@60.00\t1\t0\n", got (Monitors.STATE ()));
    string o, e;
    var status = run ({"monitors"}, out o, out e);
    check ("monitors on its own prints each output and its settings", status == 0
           && o == "DP-2     2560x1440@144.00     scale 1.25  vrr on  sRGB  Dell Inc. DELL U2720Q\n"
           + "eDP-1    off                  scale 1  vrr off  sRGB  BOE 0x0BCA\n", o);
}

// ── Colour profiles ──

void put_bytes (string path, uint8[] d) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_data (path, d);
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

/* Calibration curves: a table of `size`-byte steps up to `top`; size 0: a formula. */
ByteArray curves (int size, uint top) {
    var b = new ByteArray ();
    b.append ("vcgt\0\0\0\0".data[0:8]);
    IccLib.put32 (b, size == 0 ? 1 : 0);
    if (size == 0) {
        b.append (new uint8[36]);
        return b;
    }
    IccLib.put16 (b, 3);
    IccLib.put16 (b, 256);
    IccLib.put16 (b, size);
    for (var channel = 0; channel < 3; channel++)
        for (var i = 0; i < 256; i++)
            if (size == 2)
                IccLib.put16 (b, top * i / 255);
            else
                b.append ({(uint8) i});
    return b;
}

string refused (uint8[] d) {
    return Profiles.problem (d) ?? "fits";
}

/* What hyprland.lua gives hl.monitor for the saved screens, one "output mode cm icc scale"
 * a line; null without a Lua to run it (Neovim brings one). sizes: what the kernel lists
 * for the laptop panel, never this machine's own. */
string? hyprland_rules (string sizes = "", string panel = "eDP-1", string plugged = "") {
    var lua = Environment.find_program_in_path ("luajit") ?? Environment.find_program_in_path ("lua");
    if (lua == null)
        return null;
    put (base_dir + "/rules.lua", """
local any
local handlers = {}
any = setmetatable({}, { __index = function() return any end, __call = function() return any end })
hl = setmetatable({ monitor = function(m)
    print(table.concat({ m.output, tostring(m.mode), tostring(m.cm), tostring(m.icc), tostring(m.scale),
                         m.supports_wide_color and "wide=" .. m.supports_wide_color }, " "))
end, config = function(c)
    if c.general and c.general.gaps_in then print("gaps " .. c.general.gaps_in .. " " .. c.general.gaps_out
                                                  .. " rounding " .. c.decoration.rounding) end
end, on = function(event, f) handlers[event] = f end, exec_cmd = function(c)
    if c:find("display-notify", 1, true) then print("notify " .. c:match("[^/]*$")) end
end }, { __index = function() return any end })
local popen = io.popen
local plugged = arg[4]   -- the external screens' status, until the one there is pulled out
io.popen = function(cmd)
    if cmd:find("eDP-*/status", 1, true) then
        return { read = function() return arg[3] ~= "" and "/sys/class/drm/card1-" .. arg[3] .. "/status\n" or "" end, close = function() end }
    end
    if cmd:find("HDMI-*/status", 1, true) then
        return { read = function() return plugged end, close = function() end }
    end
    if not cmd:find("eDP%-%d/modes") then return popen(cmd) end
    return { read = function() return arg[2] end, close = function() end }
end
dofile(arg[1])
plugged = ""
handlers["monitor.removed"]("HDMI-A-1")
""");
    var hypr = Path.build_filename (Environment.get_home_dir (), ".config/hypr");
    DirUtils.create_with_parents (hypr, 0755);
    FileUtils.symlink (tree + "/hypr/theme.lua", hypr + "/theme.lua");
    string o, e;
    try {
        Common.capture ({lua, base_dir + "/rules.lua", tree + "/hypr/hyprland.lua", sizes, panel, plugged}, out o, out e, 10);
    } catch (Error err) {
        return err.message;
    }
    return o + e;
}

void profiles () {
    var good = IccLib.make ("Test Panel D65");
    check ("profiles: a screen's own, in ICC 4 and ICC 2, fits", refused (good) == "fits"
           && refused (IccLib.make ("Old", false)) == "fits", refused (good));
    check ("profiles: …with calibration curves in 16 bits too",
           refused (IccLib.make ("Curves", true, "mntr", "RGB ", "", curves (2, 65535))) == "fits");
    // what Hyprland 0.57 refuses, with its error over the whole screen (src/helpers/cm/ICC.cpp)
    foreach (var c in new ByteArray[] {curves (1, 255), curves (0, 0), curves (2, 20000)})
        check ("profiles: curves Hyprland can't read are refused",
               "calibration curves" in refused (IccLib.make ("Curves", true, "mntr", "RGB ", "", c)));
    check ("profiles: a printer's is refused, and one that isn't in RGB",
           "isn't for a screen" in refused (IccLib.make ("Printer", true, "prtr"))
           && "isn't for a screen" in refused (IccLib.make ("Ink", true, "mntr", "CMYK")));
    check ("profiles: one without its colours is refused",
           "doesn't say how" in refused (IccLib.make ("No green", true, "mntr", "RGB ", "gXYZ")));
    check ("profiles: half a file is refused", "missing" in refused (good[0 : good.length / 2]),
           refused (good[0 : good.length / 2]));
    check ("profiles: any other file is refused", "isn't a colour profile" in refused ("hello".data)
           && "isn't a colour profile" in refused (string.nfill (400, 'x').data));
    var taken = 0;   // every length
    for (var n = 0; n < good.length; n++) {
        var cut = new uint8[n];   // no longer than it says
        Memory.copy (cut, good, n);
        if (Profiles.problem (cut) == null)
            taken++;
    }
    check ("profiles: a file cut short anywhere is refused", taken == 0, @"$taken lengths taken");
    string[] odd_names = {};   // every byte of the head, the tags' list and the name's own (its two languages) set to 255
    for (var i = 0; i < 128 + 4 + 12 * 7 + 40; i++) {
        var d = good[0 : good.length];
        d[i] = 255;
        put_bytes (base_dir + "/odd.icc", d);
        var name = Profiles.name_of (base_dir + "/odd.icc");
        if (!(name in new string[] {"Test Panel D65", "Bildschirm", "odd.icc"}))
            odd_names += @"$i: $name";
    }
    check ("profiles: a damaged file has one of its own names or its file's, never one read past its end", odd_names.length == 0,
           joined (odd_names));

    string[] names = {}, ids = {};
    var none = Profiles.list ();
    foreach (var p in none.data) {
        names += p.name;
        ids += p.id;
    }
    check ("profiles: without files, Hyprland's own colour spaces, sRGB first",
           joined (names) == "sRGB | Display P3 | Adobe RGB | From the screen" && joined (ids) == " | dp3 | adobe | edid",
           joined (names));
    var yours = base_dir + "/apps/data/icc", system = base_dir + "/apps/system/color/icc";
    put_bytes (yours + "/panel.icc", good);
    put_bytes (yours + "/old.ICM", IccLib.make ("An older one", false));
    put_bytes (yours + "/printer.icc", IccLib.make ("Printer", true, "prtr"));
    put_bytes (yours + "/notes.txt", good);
    put_bytes (yours + "/cut.icc\xe9", good);   // a name that stops in the middle of a letter
    put_bytes (system + "/pack/deep/panel two.icc", good);
    put_bytes (system + "/srgb.icc", IccLib.make ("sRGB"));
    put_bytes (system + "/nameless.icc", IccLib.make ("x", true, "mntr", "RGB ", "desc"));
    names = {};
    var found = Profiles.list ();
    foreach (var p in found.data[4 : found.length])
        names += p.name;
    check ("profiles: the files that fit, by the name they give themselves in English; the same name says its file",
           joined (names) == "An older one | nameless | sRGB (srgb.icc) | Test Panel D65 (panel.icc) | Test Panel D65 (panel two.icc)",
           joined (names));

    var picked = base_dir + "/Downloads/new\tone.icm";
    put_bytes (picked, IccLib.make ("New"));
    try {
        var to = Profiles.add (picked);
        check ("profiles: one you add is copied to your folder, under a name that fits a line",
               to == yours + "/new one.icm" && FileUtils.test (to, FileTest.EXISTS), to);
        check ("profiles: …once, however often it's added", Profiles.add (picked) == to);
        put_bytes (picked, IccLib.make ("Newer"));
        check ("profiles: …and another of the same name doesn't take its place",
               Profiles.add (picked) == yours + "/new one 2.icm" && Profiles.name_of (to) == "New");
        check ("profiles: one that's in a profile folder stays where it is",
               Profiles.add (system + "/srgb.icc") == system + "/srgb.icc");
    } catch (Error e) {
        check ("profiles: one you add is copied to your folder", false, e.message);
    }
    var capitals = base_dir + "/Downloads/PANEL.ICM";
    put_bytes (capitals, IccLib.make ("In capitals"));
    try {
        var to = Profiles.add (capitals);
        check ("profiles: …and one whose name ends in capitals keeps its kind", to == yours + "/PANEL.icm", to);
    } catch (Error e) {
        check ("profiles: …and one whose name ends in capitals keeps its kind", false, e.message);
    }
    put_bytes (picked, "hello".data);
    var why = "";
    try {
        Profiles.add (picked);
    } catch (Error e) {
        why = e.message;
    }
    check ("profiles: one that doesn't fit isn't copied, and says why", "isn't a colour profile" in why
           && !FileUtils.test (yours + "/new one 3.icm", FileTest.EXISTS), why);

    // a screen with one: live, saved, and read back
    var file = yours + "/panel.icc";
    answer ("hyprctl eval hl.monitor({ output = \"desc:BOE \\\"x\\\"\", mode = \"1920x1200@60.00\", position = \"auto\", "
            + @"scale = \"1\", vrr = 0, icc = \"$file\" })", "ok\n");
    forget_calls ();
    var err = Monitors.apply (Monitors.rule ("eDP-1", "BOE \"x\""), "1920x1200@60.00", 1, false, file, "dp3");
    check ("screens: an ICC file goes to Hyprland as icc, the laptop panel under its description",
           err == null && calls ().length == 1, joined (calls ()));
    forget_calls ();
    Monitors.apply ("DP-2", "1920x1200@60.00", 1, false, "dp3", file);
    check ("screens: from an ICC file to a colour space, Hyprland's rules start over first (it keeps icc otherwise)",
           calls ().length == 2 && calls ()[0] == "hyprctl reload" && calls ()[1].has_suffix ("cm = \"dp3\" })"), joined (calls ()));

    forget_calls ();
    Monitors.apply ("DP-2", "1920x1200@60.00", 1, false, "edid", "");
    check ("screens: the screen's own colours aren't called BT.2020 (Hyprland warns about 10-bit mode otherwise)",
           calls ().length == 1 && calls ()[0].has_suffix ("cm = \"edid\", supports_wide_color = -1 })"), joined (calls ()));

    string[,] others = {{"dp3", "cm = \"dp3\""}, {"", "cm = \"srgb\""}, {file, @"icc = \"$file\""}};
    for (var i = 0; i < others.length[0]; i++) {
        forget_calls ();
        Monitors.apply ("DP-2", "1920x1200@60.00", 1, false, others[i, 0], "edid");
        check (@"screens: from the screen's own colours to $(i == 0 ? "a colour space" : i == 1 ? "sRGB" : "an ICC file"), "
               + "wide colour is Hyprland's to choose again (it keeps it off otherwise)",
               calls ().length == 1 && calls ()[0].has_suffix (others[i, 1] + ", supports_wide_color = 0 })"), joined (calls ()));
    }

    // Hyprland 0.57 leaves calibration curves as they were when only the profile changes
    var curved = yours + "/curved.icc", again = "; hl.dispatch(hl.dsp.force_renderer_reload())";
    put_bytes (curved, IccLib.make ("Curved", true, "mntr", "RGB ", "", curves (2, 65535)));
    string[,] afresh = {{curved, file, "to a file with curves"}, {file, curved, "from one to a file without"},
                        {"", curved, "from one to sRGB"}};
    for (var i = 0; i < afresh.length[0]; i++) {
        forget_calls ();
        Monitors.apply ("DP-2", "1920x1200@60.00", 1, false, afresh[i, 0], afresh[i, 1]);
        var last = calls ()[calls ().length - 1];
        check (@"screens: $(afresh[i, 2]), the screen is set up afresh, after its new profile",
               last.has_prefix ("hyprctl eval hl.monitor({ ") && last.has_suffix (" })" + again), last);
    }
    string[,] quiet = {{file, "dp3", "between profiles without curves"}, {curved, curved, "that keeps the profile"}};
    for (var i = 0; i < quiet.length[0]; i++) {
        forget_calls ();
        Monitors.apply ("DP-2", "1920x1200@60.00", 1, true, quiet[i, 0], quiet[i, 1]);
        var last = calls ()[calls ().length - 1];
        check (@"screens: …and a change $(quiet[i, 2]) doesn't blink", last.has_suffix (" })"), last);
    }

    put (Monitors.STATE (), "");
    Monitors.save ("eDP-1", "1920x1200@60.00", 1, false, file);
    Monitors.save ("desc:Dell Inc. DELL U2720Q 4G2X", "2560x1440@144.00", 1.25, true, "dp3");
    Monitors.save ("desc:Plain One", "1920x1080@60.00", 1, false, "");
    check ("screens: a colour profile is saved after the rest, sRGB without one", got (Monitors.STATE ())
           == @"eDP-1\t1920x1200@60.00\t1\t0\t$file\ndesc:Dell Inc. DELL U2720Q 4G2X\t2560x1440@144.00\t1.25\t1\tdp3\n"
           + "desc:Plain One\t1920x1080@60.00\t1\t0\n", got (Monitors.STATE ()));
    var saved = Monitors.saved ();
    check ("screens: …and read back", saved.length == 3 && saved[0].profile == file && saved[1].profile == "dp3"
           && saved[2].profile == "");
    answer ("hyprctl monitors all -j", MONITORS.replace ("\"vrr\": true,", "\"vrr\": true, \"colorManagementPreset\": \"dp3\","));
    var outs = Monitors.outputs ();
    check ("screens: the colour space Hyprland says, the ICC file that's saved", outs.length == 2
           && outs[0].profile == "dp3" && outs[1].profile == file);
    var rules = hyprland_rules ();
    if (rules == null)
        stdout.printf ("# no luajit or lua here: what hyprland.lua gives each screen isn't checked\n");
    if (rules != null)
        check ("hyprland.lua gives each screen the profile that's saved", (@"eDP-1 1920x1200@60.00 nil $file 1\n") in rules
               && "desc:Dell Inc. DELL U2720Q 4G2X 2560x1440@144.00 dp3 nil 1.25\n" in rules
               && "desc:Plain One 1920x1080@60.00 nil nil 1\n" in rules, rules);
    rules = hyprland_rules ("1920x1200\n1920x1200\n");
    if (rules != null)
        check ("hyprland.lua keeps the laptop panel's saved mode while the panel has it",
               (@"eDP-1 1920x1200@60.00 nil $file 1\n") in rules, rules);
    rules = hyprland_rules ("3840x2400\n3840x2400\n");
    if (rules != null)
        check ("hyprland.lua: …and takes its preferred one once it's gone, with the profile kept",
               (@"eDP-1 preferred nil $file auto\n") in rules
               && "desc:Plain One 1920x1080@60.00 nil nil 1\n" in rules, rules);
    var before = got (Monitors.STATE ());
    Monitors.save ("eDP-2", "2560x1600@165.00", 1.5, false, "");
    var second = hyprland_rules ("2560x1600\n", "eDP-2") ?? "", without = hyprland_rules ("", "") ?? "";
    put (Monitors.STATE (), before);
    if (rules != null) {
        check ("hyprland.lua finds the laptop panel by its own port: eDP-2 has its saved mode too", "eDP-2 2560x1600@165.00 nil nil 1.5\n" in second
               && !("eDP-1 " in second), second);
        check ("hyprland.lua: a computer with no laptop panel isn't told about one", "display-notify.sh removed HDMI-A-1 none\n" in without
               && !("HDMI-A-1 none" in second), without);
    }
    if (rules != null) {
        var back = hyprland_rules ("", "eDP-1", "connected\n") ?? "", never = hyprland_rules () ?? "";
        check ("hyprland.lua: the laptop's screen is said to be back only when it was off", "removed HDMI-A-1 on\n" in back
               && "removed HDMI-A-1 still\n" in never, back + never);
    }
    var usual = Environment.get_home_dir () + "/.local/state/rice/monitors";
    DirUtils.create_with_parents (Path.get_dirname (usual), 0755);
    put (usual, "DP-8 1280x720@60.00 1 0\n");
    string empty_one = "", beside = "";
    with_variable ("XDG_STATE_HOME", "", () => empty_one = hyprland_rules () ?? "");
    with_variable ("XDG_STATE_HOME", "state", () => beside = hyprland_rules () ?? "");
    FileUtils.remove (usual);
    if (rules != null)
        check ("hyprland.lua: an empty XDG_STATE_HOME, or one that isn't a whole path, is one that isn't set",
               "DP-8 1280x720@60.00" in empty_one && "DP-8 1280x720@60.00" in beside, empty_one + beside);
    Monitors.save ("eDP-1", "1920x1200@60.00", 1, false, "edid");
    Monitors.save ("desc:Plain One", "1920x1080@60.00", 1, false, "edid");
    rules = hyprland_rules ();
    if (rules != null)
        check ("hyprland.lua: the screen's own colours aren't called BT.2020, on the laptop panel and the others",
               "eDP-1 1920x1200@60.00 edid nil 1 wide=-1\n" in rules
               && "desc:Plain One 1920x1080@60.00 edid nil 1 wide=-1\n" in rules
               && "4G2X 2560x1440@144.00 dp3 nil 1.25\n" in rules, rules);
    put (Monitors.STATE (), before);
    if (rules != null) {
        var instance = Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE");
        Environment.set_variable ("HYPRLAND_INSTANCE_SIGNATURE", "a-test", true);
        var on = Common.RUNTIME_DIR () + "/hypr/a-test/focus-mode";
        put (on, "");
        var focused = hyprland_rules ();
        FileUtils.remove (on);
        check ("hyprland.lua: read again in focus mode, the gaps and the rounding stay away",
               "gaps 0 0 rounding 0\n" in focused && "gaps " in rules && !("gaps 0 0" in hyprland_rules ()), focused);
        if (instance != null)
            Environment.set_variable ("HYPRLAND_INSTANCE_SIGNATURE", instance, true);
        else
            Environment.unset_variable ("HYPRLAND_INSTANCE_SIGNATURE");
    }
    FileUtils.remove (file);
    outs = Monitors.outputs ();
    check ("screens: an ICC file that's gone, sRGB again", outs.length == 2 && outs[1].profile == "");
    rules = hyprland_rules ();
    if (rules != null)
        check ("hyprland.lua leaves out an ICC file that's gone, so Hyprland shows no error",
               "eDP-1 1920x1200@60.00 nil nil 1\n" in rules, rules);
}

// ── What the modules make of odd answers, and their programs run for real ──

delegate void Doing ();

string heard_text;

void note_log (string? domain, LogLevelFlags level, string message) {
    heard_text += message + "\n";
}

/* What GLib, Json-GLib and the modules log while `what` runs ("" when it's quiet). */
string heard (Doing what) {
    heard_text = "";
    Log.set_default_handler (note_log);
    what ();
    Log.set_default_handler (Log.default_handler);
    return heard_text;
}

/* `what` with an environment variable as `value` (null: not set at all). */
void with_variable (string name, string? value, Doing what) {
    var was = Environment.get_variable (name);
    if (value != null)
        Environment.set_variable (name, value, true);
    else
        Environment.unset_variable (name);
    what ();
    if (was != null)
        Environment.set_variable (name, was, true);
    else
        Environment.unset_variable (name);
}

void app_list_folders () {
    var home = Environment.get_home_dir ();
    var yours = base_dir + "/apps/data/applications";
    string apps = "", history = "", bare_apps = "", bare_history = "";
    apps = Applist.USER_APPS ();
    history = Applist.HISTORY ();
    foreach (var unset in new string?[] {null, ""}) {
        with_variable ("XDG_DATA_HOME", unset, () => bare_apps += Applist.USER_APPS () + "\n");
        with_variable ("XDG_CACHE_HOME", unset, () => bare_history += Applist.HISTORY () + "\n");
    }
    check ("app list: your entries and the history are where the XDG folders say, else in your home",
           apps == yours && history == base_dir + "/cache/rice/apps-used"
           && bare_apps == @"$home/.local/share/applications\n$home/.local/share/applications\n"
           && bare_history == @"$home/.cache/rice/apps-used\n$home/.cache/rice/apps-used\n",
           joined ({apps, history, bare_apps, bare_history}));
    string[] system = {};
    foreach (var unset in new string?[] {null, ""})
        with_variable ("XDG_DATA_DIRS", unset, () => system += joined (Applist.SYSTEM_DIRS ()[0:2]));
    check ("app list: …and the system's, without XDG_DATA_DIRS, the usual two",
           joined (system) == "/usr/local/share/applications | /usr/share/applications | /usr/local/share/applications | /usr/share/applications",
           joined (system));
    string[] dirs = {};
    with_variable ("XDG_DATA_DIRS", base_dir + "/apps/data/:share", () => dirs = Applist.SYSTEM_DIRS ());
    check ("app list: your own folder isn't the system's, even listed in XDG_DATA_DIRS",
           !(yours in dirs) && dirs[0] == "share/applications", joined (dirs));

    var names = new HashTable<string, string> (str_hash, str_equal);
    names["z"] = "Alpha";
    names["a"] = "Beta";
    names["b"] = "alpha";
    var parser = new Json.Parser ();
    string[] orders = {};
    var said = heard (() => {
        foreach (var launcher in new string[] {"{\"sort\": \"name\"}", "{\"sort\": \"custom\"}", "{\"sort\": \"custom\", \"order\": \"a\"}",
                                               "{\"sort\": \"custom\", \"order\": [3, \"a\"]}"}) {
            try {
                parser.load_from_data (launcher);
            } catch (Error e) {
                error ("%s", e.message);
            }
            orders += joined (Applist.ordered (names, parser.get_root ().get_object ()), " ");
        }
    });
    check ("app list: A to Z goes by the names, not the IDs; two of the same name by their IDs",
           orders[0] == "b z a", orders[0]);
    check ("app list: an order of yours that isn't there, or isn't a list, is A to Z",
           orders[1] == "b z a" && orders[2] == "b z a" && orders[3] == "a b z" && said == "", joined (orders) + said);
}

void odd_answers () {
    check ("battery: 60 minutes is an hour", Battery.hm (1.0) == "1h 00m", Battery.hm (1.0));

    string said;
    int? kept = 0;
    foreach (var text in new string?[] {null, "[]", "not json"}) {
        if (text == null)
            FileUtils.remove (Brightness.CACHE ());
        else
            put (Brightness.CACHE (), text);
        said = heard (() => kept = Brightness.cached (new Brightness.Screen () { kind = "ddc", bus = "7" }));
        check (@"brightness: a cache that's $(text == null ? "missing" : text == "[]" ? "no object" : "no JSON") has no value",
               kept == null && said == "", said);
    }
    answer ("hyprctl monitors -j", "[{\"name\": \"DP-9\", \"focused\": true}]");
    answer (@"$DDC getvcp 10 --brief", "VCP 10 C 62 100\n");
    Brightness.resync ();
    kept = Brightness.cached (Brightness.screen ());
    check ("brightness: a screen just plugged in has its value read at once", kept == 62, kept == null ? "none" : @"$kept");

    put (fs + "/sys/class/drm/card1-DP-7/status", "connected\n");
    put (fs + "/sys/class/drm/card1-DP-7/edid", "a second one");
    answer ("ddcutil detect --brief", DETECT + "\nDisplay 2\n   I2C bus:  /dev/i2c-9\n   DRM connector:           card1-DP-7\n"
            + "   Monitor:                 ACM:Q27:1\n");
    string[] ports = {};
    foreach (var one in new string[] {"true, false", "false, true"}) {
        var on = one.split (", ");
        answer ("hyprctl monitors -j", @"[{\"name\": \"DP-9\", \"focused\": $(on[0])}, {\"name\": \"DP-7\", \"focused\": $(on[1])}]");
        var s = Brightness.screen ();
        ports += s != null ? s.port : "none";
    }
    check ("brightness: of two external screens, the one in use", joined (ports) == "DP-9 | DP-7", joined (ports));

    var stages = Idle.stages ("listener {\n timeout = 60\n on-timeout = brightnessctl set 9%\n}\n"
                              + "listener {\n timeout = 120\n on-timeout = ~/bin/dim-it\n}\n");
    check ("keep-awake: a stage that dims, by either word", stages.length == 2 && stages[0].label == "Dim"
           && stages[1].label == "Dim");
    string[] who = {"-"};
    foreach (var list in new string[] {"[{\"who\": \"VLC\"}]", "[{\"who\": \"VLC\", \"what\": 5}]"}) {
        answer ("systemd-inhibit --list --json=short --no-pager", list);
        said = heard (() => who = Idle.others ());
        check (@"keep-awake: a list whose \"what\" is $("5" in list ? "a number" : "missing") is none", who.length == 0 && said == "", said);
    }
    put (Idle.UNTIL (), " \n");
    int64? end = 0;
    said = heard (() => end = Idle.until ());
    FileUtils.remove (Idle.UNTIL ());
    check ("keep-awake: an empty timer file is no timer", end == null && said == "", said);

    answer ("hyprctl monitors all -j", "[{\"name\": \"DP-4\", \"vrr\": null, \"focused\": \"\"}, {\"name\": \"DP-5\", \"vrr\": 1, \"focused\": \"yes\"},"
            + " {\"name\": \"DP-6\"}]");
    var outs = Monitors.outputs ();
    string[] states = {};
    foreach (var m in outs.data)
        states += @"$(m.name) $(m.vrr) $(m.focused)";
    check ("screens: what Hyprland leaves out, or leaves empty, is off",
           joined (states) == "DP-4 false false | DP-5 true true | DP-6 false false", joined (states));
    check ("screens: one without a name has no kind", Monitors.kind ("") == "");

    foreach (var text in new string[] {"[]", "5", "\"text\""}) {
        put (Updates.CACHE (), text);
        Updates.Data? data = new Updates.Data ();
        said = heard (() => data = Updates.load ());
        check (@"updates: a cache that's only $text is none", data == null && said == "", said);
    }
    put (Updates.CACHE (), "{\"time\": 9, \"repo\": [], \"aur\": [], \"errors\": \"no\"}");
    Updates.Data? data = null;
    said = heard (() => data = Updates.load ());
    check ("updates: …and errors that aren't a list are none", data != null && data.errors.length == 0 && said == "", said);
    FileUtils.remove (Updates.CACHE ());
    answer ("checkupdates --nocolor", "linux 6.1.1-1 -> 6.2.1-1\n");
    var v = Updates.view ();
    var checked = wait_until (() => Updates.load () != null, 15);
    check ("updates: nothing known yet, the item hides and a check starts in the background",
           same (v, {"", "", "none"}) && checked, view_text (v));
    idle_for (0.3);   // that check's last call
    forget_calls ();
    v = Updates.view ();
    idle_for (0.5);
    check ("updates: …and a fresh result is shown without another check", v[1] == "1" && calls ().length == 0,
           view_text (v) + joined (calls ()));
    // no network at the last check: the next one doesn't wait half an hour
    string[] asked = {};
    foreach (var age in new int[] {120, 400}) {
        put (Updates.CACHE (), "{\"time\": %lld, \"repo\": [], \"aur\": [], \"errors\": [\"no network\"]}".printf (get_real_time () / 1000000 - age));
        var was = got (Updates.CACHE ());
        v = Updates.view ();
        asked += wait_until (() => got (Updates.CACHE ()) != was, age < 300 ? 1 : 15) ? "again" : "not yet";
    }
    check ("updates: a check that got no answer is made again after five minutes, not thirty", v[1] == "?" && joined (asked) == "not yet | again",
           view_text (v) + joined (asked));
    idle_for (0.3);
    FileUtils.remove (Updates.CACHE ());
    var now = get_real_time () / 1e6;
    check ("updates: a minute ago is 1 min ago", Updates.ago (now - 90) == "1 min ago", Updates.ago (now - 90));
    var held = Brightness.@lock (Updates.LOCK ());
    var before = open_files ();
    forget_calls ();
    for (var i = 0; i < 5; i++)
        Updates.check ();
    check ("updates check: while another one runs it does nothing, and leaves nothing open", held != null
           && calls ().length == 0 && open_files () == before, @"$before $(open_files ())");
    if (held != null)
        held.close ();

    double down = 1, up = 1;
    put (fs + "/sys/class/net/half0/statistics/rx_bytes", "1000\n");
    said = heard (() => Wifi.rates ("half0", out down, out up));
    check ("network: a device that only counts one way, 0", down == 0 && up == 0 && said == "", said);
    answer (NMCLI_ACTIVE, "new:wireguard:wg9\n");
    var vpns = Wifi.vpns ();
    check ("network: a tunnel without an address yet has none", vpns.length == 1 && vpns[0].ip == "" && vpns[0].dns == "");

    put (Nightlight.STATE (), "3100");
    put (Nightlight.OLD_STATE (), "5000");
    check ("night light: where 2.2 kept it doesn't replace the one that's kept now", Nightlight.temp () == 3100
           && got (Nightlight.STATE ()) == "3100", got (Nightlight.STATE ()));
    FileUtils.remove (Nightlight.STATE ());
    var folder = Path.get_dirname (Nightlight.STATE ());
    FileUtils.rename (folder, folder + "-away");
    var t = Nightlight.temp ();
    check ("night light: …and is moved where there's no folder yet", t == 5000 && got (Nightlight.STATE ()) == "5000", @"$t");
    remove_tree (folder);
    FileUtils.rename (folder + "-away", folder);
    with_variable ("XDG_STATE_HOME", base_dir + "/fs/no-folder", () => {
        put (base_dir + "/fs/no-folder", "");
        said = heard (() => Nightlight.save (3000));
    });
    check ("night light: a temperature it can't keep is said in the log", "no-folder" in said, said);

    // theme.ini: what's missing is said, with what to run
    var part = base_dir + "/part";
    put (part + "/desktop/theme.ini", "[font]\nui=Inter\n");
    string none = "";
    with_variable ("HYPPUCCIN_ROOT", base_dir + "/no-theme", () => none = heard (() => Theme.load (true)));
    with_variable ("HYPPUCCIN_ROOT", part, () => said = heard (() => Theme.load (true)));
    Theme.load (true);
    check ("a theme.ini that isn't there is said in the log, with what to run", "theme.ini: " in none
           && "(run rice apply)" in none, none);
    check ("…and so are a value, a list of sizes and the colours it hasn't got",
           "theme.ini has no font.mono (run rice apply)\n" in said && "theme.ini has no [type] (run rice apply)\n" in said
           && "theme.ini has no [colors] (run rice apply)\n" in said && !("font.ui" in said), said);
}

/* How many files this process has open. */
int open_files () {
    var n = 0;
    try {
        var dir = Dir.open ("/proc/self/fd");
        while (dir.read_name () != null)
            n++;
    } catch (FileError e) {
    }
    return n;
}

void odd_profiles () {
    var home = Environment.get_home_dir ();
    string[] bare = {};
    foreach (var unset in new string?[] {null, ""})
        with_variable ("XDG_DATA_HOME", unset, () => bare += Profiles.FOLDER ());
    check ("profiles: your folder is in XDG_DATA_HOME, else in your home", Profiles.FOLDER () == base_dir + "/apps/data/icc"
           && joined (bare) == @"$home/.local/share/icc | $home/.local/share/icc", joined (bare));

    var good = IccLib.make ("Whole");
    var one_less = good[0 : good.length];
    one_less[128 + 3]--;   // the last tag in the list isn't one of the profile's
    check ("profiles: only the tags it says it has count", "doesn't say how" in refused (one_less), refused (one_less));
    var one_way = IccLib.make ("One way", true, "mntr", "RGB ", "gXYZ");
    Memory.copy ((uint8*) one_way + 128 + 4 + 12, "A2B0".data, 4);   // its rXYZ
    check ("profiles: a table one way only doesn't say how to show a colour", "doesn't say how" in refused (one_way),
           refused (one_way));
    var both = IccLib.make ("Both ways", true, "mntr", "RGB ", "gXYZ");
    Memory.copy ((uint8*) both + 128 + 4 + 12, "A2B0".data, 4);
    Memory.copy ((uint8*) both + 128 + 4 + 24, "B2A0".data, 4);
    check ("profiles: …and tables both ways do", refused (both) == "fits", refused (both));

    var astray = IccLib.make ("Astray");   // its only names are said to be past the end of the tag
    var desc = 128 + 4 + 12 * 7;
    foreach (var record in new int[] {16, 28})
        astray[desc + record + 8 + 2] = 1;
    var odd = base_dir + "/astray.icc";
    put_bytes (odd, astray);
    check ("profiles: a name that isn't inside its tag is none: the file's", Profiles.name_of (odd) == "astray.icc",
           Profiles.name_of (odd));

    var system = base_dir + "/apps/system/color/icc";
    put_bytes (system + "/a/b/c/d/deep.icc", IccLib.make ("Too deep"));
    put_bytes (system + "/a/b/c/fourth.icc", IccLib.make ("Fourth folder down"));
    put_bytes (system + "/a/b/third.icc", IccLib.make ("Third folder down"));
    put_bytes (system + "/unread.icc", IccLib.make ("Unread", true, "mntr", "RGB ", "", curves (1, 255)));
    string[] names = {}, twice = {};
    var deep = Profiles.list ();   // kept: .data is only borrowed
    foreach (var p in deep.data)
        names += p.name;
    check ("profiles: folders in folders are looked in, three deep", "Third folder down" in names && !("Too deep" in names),
           joined (names));
    check ("profiles: a screen's that Hyprland can't read isn't offered", !("Unread" in names), joined (names));
    with_variable ("XDG_DATA_DIRS", base_dir + "/apps/system::" + base_dir + "/apps/system", () => {
        var listed = Profiles.list ();
        foreach (var p in listed.data)
            twice += p.name;
    });
    check ("profiles: a folder XDG_DATA_DIRS has twice is looked in once", joined (twice) == joined (names), joined (twice));

    var plain = base_dir + "/Downloads/plain.icc", inside = Profiles.FOLDER () + "/two\nlines.icc";
    put_bytes (plain, IccLib.make ("Plain"));
    put_bytes (inside, IccLib.make ("Two lines"));
    try {
        var to = Profiles.add (plain);
        var clean = Profiles.add (inside);
        check ("profiles: one from another folder is copied, whatever its name", to == Profiles.FOLDER () + "/plain.icc", to);
        check ("profiles: …and one in your folder whose name doesn't fit a line, under one that does",
               clean == Profiles.FOLDER () + "/two lines.icc", clean);
    } catch (Error e) {
        check ("profiles: one from another folder is copied", false, e.message);
    }
}

/* Run a shell script as the first program of a process list of its own: what it turns on
 * or off is never the desktop's. $bin has the programs, $poked a line for each time the
 * bar (a stand-in) was told to look again. → what it printed, null where that isn't allowed. */
string? in_its_own_list (string sh) {
    var poked = base_dir + "/poked";
    var bar = Common.BAR_PID ();
    DirUtils.create_with_parents (Path.get_dirname (bar), 0700);
    FileUtils.remove (poked);
    string o, e;
    int status;
    try {
        status = Common.capture ({"unshare", "--user", "--map-root-user", "--pid", "--fork", "--mount-proc", "--kill-child",
                                  "sh", "-c", """[ $$ = 1 ] || exit 9
echo its own
bin="$1/bin" poked="$2"
: > "$poked"
sh -c 'trap "echo >> \"$1\"" USR1; echo ready >> "$1"; while :; do sleep 0.02; done' desktop-shell "$poked" &
echo $! > "$3"
until [ -s "$poked" ]; do sleep 0.02; done
pokes () { sleep 0.2; echo "poked $(($(wc -l < "$poked") - 1))"; }
until_on () { n=0; until "$bin/$1" | grep -q "\"$2\"" || [ $n = 100 ]; do sleep 0.05; n=$((n + 1)); done; }
shown () { "$bin/$1" | cut -d'"' -f8,12; }
""" + sh, "sh", tree, poked, bar}, out o, out e, 60);
    } catch (Error err) {
        FileUtils.remove (bar);
        return null;
    }
    FileUtils.remove (bar);
    if (!o.has_prefix ("its own\n"))
        return null;
    return o.substring (8) + (status == 0 ? "" : @"exit $status $e");
}

void on_and_off () {
    FileUtils.remove (Idle.UNTIL ());
    foreach (var how_long in new string[] {"infinity", "3600"})
        script (@"systemd-inhibit --what=idle --who=$(Idle.WHO) --why=Turned on from the bar sleep $how_long", "sleep 60\n");
    put (base_dir + "/a-file", "");
    var said = in_its_own_list (@"until='$(Idle.UNTIL ())' file='$base_dir/a-file'\n" + """
"$bin/idle" toggle; pokes; until_on idle activated; shown idle
"$bin/idle" toggle; pokes; shown idle
"$bin/idle" hour; pokes; until_on idle activated; shown idle; cut -d' ' -f2 "$until"
"$bin/idle" toggle; shown idle; [ -e "$until" ] || echo no timer
XDG_RUNTIME_DIR="$file" "$bin/idle" hour 2>&1 | grep -c WARNING
""");
    if (said == null) {
        print ("# no process list of its own here (unshare): turning keep-awake and night light on and off isn't checked\n");
        return;
    }
    check ("idle toggle and idle hour: on, off, on for an hour, off, and the bar told each time",
           said == "poked 1\nOn\"activated\npoked 2\nOff\"deactivated\npoked 3\n60m\"activated\n3600\nOff\"deactivated\nno timer\n1\n",
           said);

    script ("hyprsunset -t 2600", "sleep 60\n");
    put (Nightlight.STATE (), "2600");
    forget_calls ();
    said = in_its_own_list (@"kept='$(Nightlight.STATE ())'\n" + """
"$bin/nightlight" warmer; pokes; cat "$kept"; echo
"$bin/nightlight" toggle; pokes; until_on nightlight on; shown nightlight
"$bin/nightlight" warmer; pokes; shown nightlight
"$bin/nightlight" cooler; pokes; shown nightlight
echo 5900 > "$kept"; "$bin/nightlight" cooler; pokes; shown nightlight
"$bin/nightlight" toggle; pokes; shown nightlight
""") ?? "";
    string[] told = {};
    foreach (var c in calls ())
        if (c.has_prefix ("hypr"))
            told += c;
    check ("nightlight: warmer does nothing while it's off; on, 250K at a time, kept within its range, then off; "
           + "the bar told each time", said == "poked 0\n2600\npoked 1\n2600K\"on\npoked 2\n2500K\"on\npoked 3\n2750K\"on\n"
           + "poked 4\n6000K\"on\npoked 5\nOff\"off\n", said);
    check ("nightlight: …and hyprsunset told each new temperature, started once", joined (told) == "hyprsunset -t 2600 "
           + "| hyprctl hyprsunset temperature 2500 | hyprctl hyprsunset temperature 2750 | hyprctl hyprsunset temperature 6000",
           joined (told));
}

void more_programs () {
    string o, e;
    Battery.FS_ROOT = null;   // as the program: this computer's, read only
    var before = Battery.view ();
    var status = run ({"battery"}, out o, out e);
    var after = Battery.view ();
    Battery.FS_ROOT = fs;
    check ("battery on its own prints its view once", status == 0 && (o == Common.view_line (before, {"icon", "text", "class"}) + "\n"
           || o == Common.view_line (after, {"icon", "text", "class"}) + "\n"), o + e);

    // started without a stdin, a pipe or a lock may be descriptor 0
    answer ("bluetoothctl show", SHOW);
    answer ("bluetoothctl devices Connected", "Device AA:BB:CC:DD:EE:02 MX Master 3\n");
    answer ("checkupdates --nocolor", "linux 6.1.1-1 -> 6.2.1-1\n");
    FileUtils.remove (Updates.CACHE ());
    try {
        Common.capture ({"sh", "-c", "\"$1/bin/bluetooth\" <&-; \"$1/bin/updates\" check <&-", "sh", tree}, out o, out e, 20);
    } catch (Error err) {
        e = err.message;
    }
    var data = Updates.load ();
    check ("a program started without a stdin does its work all the same", "\"MX Master 3\"" in o && data != null
           && data.repo.length == 1, o + e);
}

/* Delete a folder of this run's and all in it (a link is deleted, never followed). */
void remove_tree (string path) {
    if (!FileUtils.test (path, FileTest.IS_SYMLINK) && FileUtils.test (path, FileTest.IS_DIR)) {
        try {
            var dir = Dir.open (path);
            string? name;
            while ((name = dir.read_name ()) != null)
                remove_tree (Path.build_filename (path, name));
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    } else {
        FileUtils.unlink (path);
    }
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: data-test TREE\n");
        return 2;
    }
    tree = args[1];
    try {
        base_dir = DirUtils.make_tmp ("data-test-XXXXXX");
    } catch (FileError e) {
        printerr ("data-test: %s\n", e.message);
        return 1;
    }
    fs = base_dir + "/fs";
    // this run's own folders, before anything reads them (GLib keeps the first it sees)
    Environment.set_variable ("HOST_RUNTIME_DIR", Environment.get_variable ("XDG_RUNTIME_DIR") ?? "/run/user", true);
    foreach (var pair in new string[] {"HOME=home", "XDG_RUNTIME_DIR=run", "XDG_CACHE_HOME=cache",
                                       "XDG_STATE_HOME=state", "XDG_DATA_HOME=apps/data", "XDG_CONFIG_HOME=home/.config",
                                       "XDG_DATA_DIRS=apps/system"}) {
        var kv = pair.split ("=");
        DirUtils.create_with_parents (@"$base_dir/$(kv[1])", 0700);
        Environment.set_variable (kv[0], @"$base_dir/$(kv[1])", true);
    }
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    make_stand_ins ();
    updates_dir = base_dir + "/no-checkupdates";
    DirUtils.create_with_parents (updates_dir, 0755);
    FileUtils.symlink (stand_ins + "/pacman", updates_dir + "/pacman");
    FileUtils.symlink (stand_ins + "/pacman-conf", updates_dir + "/pacman-conf");
    FileUtils.symlink ("/usr/bin/env", updates_dir + "/env");
    Environment.set_variable ("PATH", stand_ins + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin"), true);
    Theme.load ();

    programs ();
    battery ();
    bluetooth ();
    brightness ();
    idle ();
    media ();
    nightlight ();
    notif ();
    updates ();
    wifi ();
    app_list ();
    monitors ();
    profiles ();
    app_list_folders ();
    odd_answers ();
    odd_profiles ();
    on_and_off ();
    more_programs ();
    idle_for (0.5);   // a background check's last write
    remove_tree (base_dir);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
