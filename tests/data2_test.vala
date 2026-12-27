/* The checks of the bar's data, second half (gpu, health, weather, workspaces, bard), for
 * ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   data2-test TREE    TREE: the scratch copy, built there (make test), with its drawn
 *                      theme.ini
 *
 * Nothing real is asked, switched or fetched: /sys and /proc are a folder of the test's
 * own (FS_ROOT), the commands are stand-ins first on PATH (hyprctl, curl, systemctl,
 * nvidia-smi, pacman), Hyprland's event socket is the test's, and the XDG folders are
 * the test's. The only real reads are bin/health's and bin/gpu's own runs, which only
 * read. No window opens. */

string tree;
string tmp;          // the test's own folder
string fs;           // its /sys and /proc
string stand_ins;
int failed = 0;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name, string.joinv (" / ", (detail ?? "").make_valid ().split ("\n")));
        failed++;
    }
    stdout.flush ();
}

// ── Files and stand-ins ──

void put (string path, string text) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        printerr ("data2-test: %s\n", e.message);
    }
}

/* A file in the test's /sys and /proc. */
void sys (string path, string text) {
    put (fs + path, text);
}

void make_link (string target, string path) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    FileUtils.symlink (target, path);
}

string slurp (string path) {
    try {
        string text;
        FileUtils.get_contents (path, out text);
        return text;
    } catch (FileError e) {
        return "";
    }
}

void stand_in (string name, string script) {
    var path = Path.build_filename (stand_ins, name);
    put (path, "#!/bin/sh\n" + script);
    FileUtils.chmod (path, 0755);
}

/* Stand-ins that answer from files in tmp and note each call in tmp/NAME.log. */
void make_stand_ins () {
    stand_ins = Path.build_filename (tmp, "bin");
    stand_in ("hyprctl", @"echo \"$$*\" >> '$tmp/hyprctl.log'\n"
              + "case \"$1\" in\n"
              + @"  --batch) cat '$tmp/hypr-batch.out' 2>/dev/null ;;\n"
              + @"  monitors) cat '$tmp/hypr-monitors.json' 2>/dev/null ;;\n"
              + @"  workspaces) cat '$tmp/hypr-workspaces.json' 2>/dev/null ;;\n"
              + @"  activeworkspace) cat '$tmp/hypr-activeworkspace.json' 2>/dev/null ;;\n"
              + "  dispatch|eval) echo ok ;;\nesac\n");
    stand_in ("curl", @"echo \"$$*\" >> '$tmp/curl.log'\n"
              + @"[ -f '$tmp/curl.json' ] && exec cat '$tmp/curl.json'\nexit 22\n");
    stand_in ("systemctl", @"echo \"$$*\" >> '$tmp/systemctl.log'\n"
              + "case \"$*\" in\n"
              + @"  'show --property=NFailedUnits --value') cat '$tmp/failed-system' ;;\n"
              + @"  '--user show --property=NFailedUnits --value') cat '$tmp/failed-user' ;;\n"
              + @"  '--failed --plain --no-legend') cat '$tmp/failed-system-names' ;;\n"
              + @"  '--user --failed --plain --no-legend') cat '$tmp/failed-user-names' ;;\nesac\n");
    stand_in ("nvidia-smi", @"echo \"$$*\" >> '$tmp/nvidia-smi.log'\n"
              + "case \"$1\" in\n"
              + "  --query-gpu=name,memory.total,vbios_version) echo 'NVIDIA GeForce RTX 3070 Laptop GPU, 8188, 94.04.11.22.33' ;;\n"
              + "  --query-gpu=utilization.gpu,*) echo '12, 1024, 8188, 45, [N/A], 1500' ;;\nesac\n");
    stand_in ("pacman", "[ \"$*\" = '-Q mesa' ] && echo 'mesa 1:25.3.1-1'\n");
    stand_in ("checkupdates", "exit 2\n");   // nothing to update
}

string[] lines_of (string path) {
    string[] out_lines = {};
    foreach (var l in slurp (path).split ("\n"))
        if (l != "")
            out_lines += l;
    return out_lines;
}

// ── Running the programs ──

class Ran {
    public int status = -1;
    public string out_text = "";
    public string err_text = "";
}

string[] env_for_programs () {
    var env = Environ.get ();
    env = Environ.set_variable (env, "PATH", stand_ins + ":" + (Environment.get_variable ("PATH") ?? ""), true);
    env = Environ.set_variable (env, "HYPPUCCIN_ROOT", tree, true);
    return env;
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

/* A program of the tree's bin/, to its end (stopped after `seconds`). */
Ran run (string[] args, string[]? env = null, double seconds = 10) {
    var r = new Ran ();
    string[] argv = {Path.build_filename (tree, "bin", args[0])};
    foreach (var a in args[1:args.length])
        argv += a;
    try {
        var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE
                                               | SubprocessFlags.STDIN_INHERIT);
        launcher.set_environ (env ?? env_for_programs ());
        var proc = launcher.spawnv (argv);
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
            wait_until (() => done, 2);
            r.err_text = "still running after %g s".printf (seconds);
            return r;
        }
        r.out_text = o ?? "";
        r.err_text = e ?? "";
        r.status = proc.get_if_exited () ? proc.get_exit_status () : 128 + proc.get_term_sig ();
    } catch (Error err) {
        r.err_text = err.message;
    }
    return r;
}

/* A program that keeps running: its lines as they come. */
class Program {
    public Subprocess proc;
    public string[] lines = {};
    public string err = "";

    public Program (string[] args, string[] env) throws Error {
        string[] argv = {Path.build_filename (tree, "bin", args[0])};
        foreach (var a in args[1:args.length])
            argv += a;
        var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
        launcher.set_environ (env);
        proc = launcher.spawnv (argv);
        read_lines.begin (new DataInputStream (proc.get_stdout_pipe ()), true);
        read_lines.begin (new DataInputStream (proc.get_stderr_pipe ()), false);
    }

    async void read_lines (DataInputStream s, bool is_out) {
        try {
            string? line;
            while ((line = yield s.read_line_async ()) != null) {
                if (is_out)
                    lines += line;
                else
                    err += line + "\n";
            }
        } catch (Error e) {
        }
    }

    /* → its exit status, or -1 if it's still running after `seconds` (then it's killed) */
    public int finish (double seconds = 5) {
        var done = false;
        proc.wait_async.begin (null, () => done = true);
        if (!wait_until (() => done, seconds)) {
            proc.force_exit ();
            wait_until (() => done, 2);
            return -1;
        }
        wait_until (() => false, 0.05);   // its last lines
        return proc.get_if_exited () ? proc.get_exit_status () : 128 + proc.get_term_sig ();
    }
}

Json.Node? parse (string text) {
    try {
        var p = new Json.Parser ();
        p.load_from_data (text);
        return p.get_root () == null ? null : p.get_root ().copy ();
    } catch (Error e) {
        return null;
    }
}

string json_text (string s) {
    return Common.dumps (new Json.Node (Json.NodeType.VALUE).init_string (s));
}

// ── The graphics cards ──

void gpu_tree () {
    sys ("/usr/share/hwdata/pci.ids",
         "# a comment\n10de  NVIDIA Corporation\n\t24dd  GA104M [GeForce RTX 3070 Max-Q / Mobile]\n"
         + "1002  Advanced Micro Devices, Inc. [AMD/ATI]\n\t73bf  Navi 21 [Radeon RX 6800/6800 XT / 6900 XT]\n"
         + "\t747e  Navi 32 [Radeon RX 7700 XT / 7800 XT]\n\t\t1002 0e3b  A subsystem\n"
         + "8086  Intel Corporation\n\ta788  Raptor Lake-S UHD Graphics\nabcd  Another Vendor\n\t747e  Not this one\n");
    var pci = "/sys/bus/pci/devices/";
    // NVIDIA, asleep; AMD, awake, driving the screen; Intel, awake; a sound card
    string[] devs = {"0000:01:00.0", "0000:03:00.0", "0000:00:02.0", "0000:00:1f.3"};
    string[] ids = {"0x10de 0x24dd nvidia suspended 0x030000", "0x1002 0x747e amdgpu active 0x030000",
                    "0x8086 0xa788 xe active 0x038000", "0x8086 0x51ca snd_hda_intel active 0x040300"};
    for (var i = 0; i < devs.length; i++) {
        var f = ids[i].split (" ");
        var dev = pci + devs[i];
        sys (dev + "/vendor", f[0] + "\n");
        sys (dev + "/device", f[1] + "\n");
        sys (dev + "/class", f[4] + "\n");
        sys (dev + "/power/runtime_status", f[3] + "\n");
        DirUtils.create_with_parents (fs + "/sys/bus/pci/drivers/" + f[2], 0755);
        make_link (fs + "/sys/bus/pci/drivers/" + f[2], fs + dev + "/driver");
    }
    var amd = pci + "0000:03:00.0";
    sys (amd + "/mem_info_vram_total", "17163091968\n");
    sys (amd + "/mem_info_vram_used", "1073741824\n");
    sys (amd + "/vbios_version", "113-D7070100-100\n");
    sys (amd + "/max_link_speed", "16.0 GT/s PCIe\n");
    sys (amd + "/max_link_width", "16\n");
    sys (amd + "/gpu_busy_percent", "7\n");
    sys (amd + "/hwmon/hwmon9/temp1_input", "45000\n");
    sys (amd + "/hwmon/hwmon9/power1_average", "0\n");
    sys (amd + "/hwmon/hwmon9/power1_input", "25000000\n");
    sys (amd + "/pp_dpm_sclk", "0: 500Mhz\n1: 2100Mhz *\n2: 2500Mhz\n");
    sys (pci + "0000:00:02.0/drm/card1/gt_cur_freq_mhz", "1300\n");
    // the screens: DP-1 on the AMD card is on, eDP-1 on Intel's isn't
    DirUtils.create_with_parents (fs + "/sys/class/drm/card0-DP-1/device", 0755);
    make_link (fs + amd, fs + "/sys/class/drm/card0-DP-1/device/device");
    DirUtils.create_with_parents (fs + "/sys/class/drm/card1-eDP-1/device", 0755);
    make_link (fs + pci + "0000:00:02.0", fs + "/sys/class/drm/card1-eDP-1/device/device");
    sys ("/sys/module/nvidia/version", "620.85.02\n");
    sys ("/sys/module/nvidia_drm/parameters/modeset", "Y\n");
    put (tmp + "/hypr-monitors.json", "[{\"name\": \"DP-1\", \"focused\": true}]");
}

string details_text (Gpu.Detail[] info) {
    string[] parts = {};
    foreach (var d in info)
        parts += d.label + ": " + d.value;
    return string.joinv ("; ", parts);
}

void gpu_checks () {
    gpu_tree ();
    Gpu.FS_ROOT = fs;
    var amd = Gpu.pci_name ("1002", "747e");
    check ("a card's name comes from pci.ids: the vendor short, the product in its brackets",
           amd[0] == "AMD" && amd[1] == "Radeon RX 7700 XT / 7800 XT", string.joinv ("|", amd));
    var nv = Gpu.pci_name ("10de", "24dd");
    check ("…NVIDIA Corporation is NVIDIA", nv[0] == "NVIDIA" && nv[1] == "GeForce RTX 3070 Max-Q / Mobile",
           string.joinv ("|", nv));
    var unknown = Gpu.pci_name ("1002", "ffff");
    var other = Gpu.pci_name ("dead", "beef");
    string[] nameless = {};
    var warned = heard (() => nameless = Gpu.pci_name ("", ""));
    check ("a card whose files can't be read has no maker, and nothing breaks", warned == "" && nameless.length == 2 && nameless[0] == "",
           warned + string.joinv ("|", nameless));
    check ("…a device it doesn't list keeps its id, and the search stops at the next vendor",
           unknown[0] == "AMD" && unknown[1] == "ffff" && other[0] == "dead" && other[1] == "beef",
           string.joinv ("|", unknown) + " " + string.joinv ("|", other));

    var cards = Gpu.cards ();
    string[] seen = {};
    foreach (var c in cards)
        seen += "%s %s %s%s%s".printf (c.vendor, c.pci, c.driver, c.desktop ? " desktop" : "", c.asleep ? " asleep" : "");
    var said = string.joinv (", ", seen);
    check ("the cards: display controllers only, the one driving a screen that's on first",
           cards.length == 3 && cards[0].vendor == "AMD" && cards[0].desktop && cards[1].vendor == "Intel"
           && cards[2].vendor == "NVIDIA" && cards[2].asleep && !cards[1].desktop, said);

    var nlog = tmp + "/nvidia-smi.log";
    var info = Gpu.details (cards[2]);
    check ("an NVIDIA card asleep: its driver and modesetting, and nvidia-smi isn't asked (it would wake it)",
           details_text (info) == "Driver: NVIDIA 620.85.02; Kernel modesetting: On; PCI address: 01:00.0"
           && !FileUtils.test (nlog, FileTest.EXISTS) && Gpu.stats (cards[2]) == null, details_text (info));
    info = Gpu.details (cards[0]);
    check ("an AMD card: its driver with kernel and Mesa, video memory, VBIOS and the slot's PCIe",
           details_text (info) == "Driver: amdgpu (kernel %s), Mesa 25.3.1; Video memory: 16 GiB; VBIOS: 113-D7070100-100; PCIe: 4.0 ×16; PCI address: 03:00.0".printf (
               Posix.utsname ().release.split ("-")[0]), details_text (info));
    var st = Gpu.stats (cards[0]);
    check ("…its readings: busy %, VRAM in MiB, °C, W (power1_input when the average is 0), the clock marked *",
           st != null && st.util == 7 && st.mem_used == 1024 && st.mem_total == 16368 && st.temp == 45
           && st.power == 25 && st.clock == 2100,
           st == null ? "none" : "%s %s %s %s %s %s".printf (Common.float_repr (st.util ?? -1), Common.float_repr (st.mem_used ?? -1),
                                                            Common.float_repr (st.mem_total ?? -1), Common.float_repr (st.temp ?? -1),
                                                            Common.float_repr (st.power ?? -1), Common.float_repr (st.clock ?? -1)));
    st = Gpu.stats (cards[1]);
    check ("an Intel card: its clock from the drm card, the rest unknown (null)",
           st != null && st.clock == 1300 && st.util == null && st.mem_total == null && st.temp == null
           && st.power == null && st.any ());
    // the same NVIDIA card, awake
    var awake = cards[2].copy ();
    awake.asleep = false;
    info = Gpu.details (awake);
    check ("an NVIDIA card awake: nvidia-smi's retail name, its video memory and VBIOS",
           awake.name == "GeForce RTX 3070 Laptop GPU"
           && details_text (info) == "Driver: NVIDIA 620.85.02; Video memory: 8 GiB; VBIOS: 94.04.11.22.33; Kernel modesetting: On; PCI address: 01:00.0",
           awake.name + " " + details_text (info));
    st = Gpu.stats (awake);
    check ("…its readings from nvidia-smi, [N/A] as none",
           st != null && st.util == 12 && st.mem_used == 1024 && st.mem_total == 8188 && st.temp == 45
           && st.power == null && st.clock == 1500);
    var waking = awake.copy ();   // another card, still waking up: no answer from nvidia-smi yet
    waking.pci = "0000:0e:00.0";
    var nvidia_smi = slurp (stand_ins + "/nvidia-smi");
    stand_in ("nvidia-smi", "exit 1\n");
    Gpu.details (waking);
    put (stand_ins + "/nvidia-smi", nvidia_smi);
    check ("…asked again when it didn't answer the first time", "Video memory: 8 GiB" in details_text (Gpu.details (waking)));
    var before = lines_of (nlog).length;
    Gpu.details (awake);
    check ("what a card is, is asked once (details are kept)", lines_of (nlog).length == before,
           @"$before → $(lines_of (nlog).length)");
    check ("a number is written with the digits it needs, and .0 when it's whole (the GPU's readings)",
           Common.float_repr (45.0) == "45.0" && Common.float_repr (1234.56640625) == "1234.56640625"
           && Common.float_repr (41.53) == "41.53");
}

// ── Health ──

void health_tree () {
    sys ("/proc/stat", "cpu  100 0 100 700 100 0 0 0 0 0\ncpu0 50 0 50 350 50 0 0 0 0 0\n"
         + "cpu1 50 0 50 350 50 0 0 0 0 0\nintr 12345 1 2\ncpu9 1 1 1 1 1 1 1 1\n");
    sys ("/proc/meminfo", "MemTotal:       16000000 kB\nMemFree:         1000000 kB\n"
         + "MemAvailable:    2000000 kB\nBuffers:          100000 kB\nCached:          3000000 kB\n"
         + "SwapTotal:       8000000 kB\nSwapFree:        2000000 kB\nHugePages_Total:       0\n");
    sys ("/proc/pressure/cpu", "some avg10=1.50 avg60=0.80 avg300=0.20 total=12345\n"
         + "full avg10=0.00 avg60=0.00 avg300=0.00 total=0\n");
    sys ("/proc/loadavg", "0.52 0.48 0.40 1/123 4567\n");
    sys ("/proc/uptime", "185000.53 12345.00\n");
    sys ("/proc/cpuinfo", "processor\t: 0\nmodel name\t: 13th Gen Intel(R) Core(TM) i9-13980HX  CPU\nflags\t: x\n");
    sys ("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq", "2000000\n");
    sys ("/sys/devices/system/cpu/cpu1/cpufreq/scaling_cur_freq", "3000000\n");
    sys ("/sys/devices/system/cpu/cpu2/cpufreq/scaling_cur_freq", "0\n");
    var hw = "/sys/class/hwmon/";
    sys (hw + "hwmon0/name", "coretemp\n");
    sys (hw + "hwmon0/temp1_label", "Package id 0\n");
    sys (hw + "hwmon0/temp1_input", "72000\n");
    sys (hw + "hwmon0/temp1_crit", "100000\n");
    sys (hw + "hwmon0/temp2_label", "Core 0\n");
    sys (hw + "hwmon0/temp2_input", "65000\n");
    sys (hw + "hwmon0/temp2_crit", "100000\n");
    sys (hw + "hwmon0/temp3_label", "Core 4\n");
    sys (hw + "hwmon0/temp3_input", "81000\n");
    sys (hw + "hwmon0/temp3_crit", "100000\n");
    sys (hw + "hwmon0/temp4_label", "Core 8\n");   // no reading
    sys (hw + "hwmon1/name", "nvme\n");
    sys (hw + "hwmon1/temp1_input", "45500\n");
    DirUtils.create_with_parents (fs + "/sys/class/nvme/nvme0", 0755);
    make_link (fs + "/sys/class/nvme/nvme0", fs + hw + "hwmon1/device");
    sys (hw + "hwmon2/name", "jc42\n");
    sys (hw + "hwmon2/temp1_input", "40250\n");
    sys (hw + "hwmon3/name", "spd5118\n");
    sys (hw + "hwmon3/temp1_input", "41750\n");
    sys (hw + "hwmon4/name", "k10temp\n");     // not read: coretemp is there
    sys (hw + "hwmon4/temp1_input", "60000\n");
    sys ("/sys/class/thermal/thermal_zone0/type", "iwlwifi_1\n");
    sys ("/sys/class/thermal/thermal_zone0/temp", "48000\n");
    sys ("/sys/class/thermal/thermal_zone1/type", "acpitz\n");
    sys ("/sys/class/thermal/thermal_zone1/temp", "50000\n");
    sys ("/sys/class/thermal/thermal_zone2/type", "iwlwifi_2\n");
    sys ("/sys/class/thermal/thermal_zone2/temp", "-274000\n");
    mounts_for_temps ();
}

void mounts_for_temps () {
    sys ("/proc/mounts", "/dev/nvme0n1p2 / btrfs rw 0 0\n/dev/nvme0n1p1 /boot vfat rw 0 0\n"
         + "/dev/nvme0n1p3 /home btrfs rw 0 0\n/dev/nvme0n1p2 /home btrfs rw 0 0\n");
}

string temps_text (Health.Temp[] list) {
    string[] parts = {};
    foreach (var t in list)
        parts += "%s %d (%d, %d) %s".printf (t.label, t.value, t.limits[0], t.limits[1], t.kind);
    return string.joinv ("; ", parts);
}

string issues_text (Health.Issue[] list) {
    string[] parts = {};
    foreach (var i in list)
        parts += i.level + " " + i.text;
    return string.joinv ("; ", parts);
}

void health_checks () {
    health_tree ();
    Health.FS_ROOT = fs;
    var times = Health.cpu_times ();
    var all = times["cpu"];
    check ("the CPU's jiffies: busy and all, idle and iowait not busy, up to the first line that isn't a CPU's",
           all != null && all.busy == 200 && all.total == 1000 && times["cpu0"].total == 500 && times.size () == 3,
           all == null ? "none" : @"$(all.busy) $(all.total) $(times.size ())");
    var prev = new HashTable<string, Health.Jiffies> (str_hash, str_equal);
    var cur = new HashTable<string, Health.Jiffies> (str_hash, str_equal);
    string[] names = {"cpu", "cpu0", "cpu1", "cpu2"};
    int64[] busy = {0, 0, 0, 0}, total = {0, 0, 0, 0}, busy2 = {1, 7, 10, 5}, total2 = {40, 200, 10, 0};
    for (var i = 0; i < names.length; i++) {
        prev[names[i]] = new Health.Jiffies () { busy = busy[i], total = total[i] };
        cur[names[i]] = new Health.Jiffies () { busy = busy2[i], total = total2[i] };
    }
    cur["cpu3"] = new Health.Jiffies () { busy = 5, total = 10 };   // new: compared with itself
    var use = Health.usage (prev, cur);
    check ("a CPU's use rounds a half to the even one: 2.5 % is 2, 3.5 % is 4; no time gone is 0",
           use["cpu"] == 2 && use["cpu0"] == 4 && use["cpu1"] == 100 && use["cpu2"] == 0 && use["cpu3"] == 0,
           @"$(use["cpu"]) $(use["cpu0"]) $(use["cpu1"]) $(use["cpu2"]) $(use["cpu3"])");
    var mem = Health.memory ();
    check ("memory in GiB to a tenth, the % available rounding a half to even (12.5 → 12), swap's %",
           mem.total == 15.3 && mem.used == 13.4 && mem.avail == 1.9 && mem.cache == 3.0 && mem.avail_pct == 12
           && mem.swap_total == 7.6 && mem.swap_used == 5.7 && mem.swap_pct == 75,
           @"$(mem.total) $(mem.used) $(mem.avail) $(mem.cache) $(mem.avail_pct) $(mem.swap_total) $(mem.swap_used) $(mem.swap_pct)");
    check ("pressure: the 'some' avg10, or nothing without the file",
           Health.pressure ("cpu") == 1.5 && Health.pressure ("io") == null);
    var load = Health.loadavg ();
    check ("the load average: three numbers", load.length == 3 && load[0] == 0.52 && load[2] == 0.40);
    var model = Health.cpu_model ();
    check ("the CPU's name without (R), (TM), CPU and its generation", model == "Intel Core i9-13980HX", model);
    sys ("/proc/cpuinfo", "model name\t: 11th Gen Intel(R) Core(TM) i7-1165G7 @ 2.80GHz\n");
    var eleventh = Health.cpu_model ();
    sys ("/proc/cpuinfo", "model name\t: Intel(R) Core(TM)2 Duo CPU     E8400  @ 3.00GHz\n");
    var duo = Health.cpu_model ();
    check ("…whatever the generation, and without the clock, which it shows beside it", eleventh == "Intel Core i7-1165G7"
           && duo == "Intel Core2 Duo E8400", eleventh + " | " + duo);
    check ("the clock: the threads' average in GHz, a stopped one left out", Health.freq_ghz () == 2.5);
    var up = Health.uptime ();
    sys ("/proc/uptime", "3900.2 0\n");
    var up2 = Health.uptime ();
    sys ("/proc/uptime", "420 0\n");
    var up3 = Health.uptime ();
    check ("uptime: days and hours, hours and minutes, or minutes",
           up == "Up 2d 3h" && up2 == "Up 1h 05m" && up3 == "Up 7 min", @"$up | $up2 | $up3");

    var temps = Health.temps ();
    var said = temps_text (temps);
    check ("temperatures: the CPU package and its hottest core 10 and 2 °C under its critical one, each SSD "
           + "by its mounts (not /boot), the RAM's hottest, Wi-Fi above 0 °C (k10temp skipped with coretemp)",
           said == "CPU package 72 (90, 98) cpu; Hottest core 81 (90, 98) cpu; SSD /, /home 46 (70, 80) ssd; "
           + "RAM 42 (85, 95) ram; Wi-Fi 48 (80, 95) wifi", said);
    sys ("/sys/class/hwmon/hwmon5/temp1_crit", "70000\n");
    sys ("/sys/class/hwmon/hwmon5/temp1_max", "95000\n");
    sys ("/sys/class/hwmon/hwmon6/temp1_crit", "105000\n");
    var l1 = Health.cpu_limits (fs + "/sys/class/hwmon/hwmon5/temp1");
    var l2 = Health.cpu_limits (fs + "/sys/class/hwmon/hwmon6/temp1");
    var l3 = Health.cpu_limits (fs + "/sys/class/hwmon/hwmon7/temp1");
    check ("a CPU's limits: its crit, else its max (a limit under 85 °C skipped), else 100 °C",
           l1[0] == 85 && l1[1] == 93 && l2[0] == 95 && l2[1] == 103 && l3[0] == 90 && l3[1] == 98,
           @"$(l1[0]),$(l1[1]) $(l2[0]),$(l2[1]) $(l3[0]),$(l3[1])");

    check ("levels: at warn a warning, at crit critical; below for what runs out",
           Health.level (89, {90, 98}) == "ok" && Health.level (90, {90, 98}) == "warning"
           && Health.level (98, {90, 98}) == "critical" && Health.level (null, {90, 98}) == "ok"
           && Health.level (16, Health.MEM_FREE, true) == "ok" && Health.level (15, Health.MEM_FREE, true) == "warning"
           && Health.level (5, Health.MEM_FREE, true) == "critical" && Health.LEVELS ()["critical"] == 2
           && Health.ROLE ()["ok"] == "teal" && Health.ROLE ()["warning"] == "yellow" && Health.ROLE ()["critical"] == "red");

    Health.Temp[] tl = {new Health.Temp ("CPU package", 95, {90, 98}, "cpu"), new Health.Temp ("Hottest core", 99, {90, 98}, "cpu"),
                        new Health.Temp ("SSD /", 75, Health.SSD_TEMP, "ssd"), new Health.Temp ("RAM", 50, {85, 95}, "ram")};
    Health.Disk[] dl = {new Health.Disk ("/", 450.3, 476.9, 94), new Health.Disk ("/media", 900, 931, 97)};
    var g = new Health.GpuState ();
    g.name = "RTX 3070";
    g.temp = 93.4;
    var list = Health.issues (mem, tl, dl, {1, 1}, g);
    said = issues_text (list);
    check ("issues: one line for the CPU (its hottest), worst first, a data disk never raises one",
           said == "critical Hottest core at 99 °C; critical GPU at 93 °C; warning SSD / at 75 °C; "
           + "warning Only 1.9 GiB of RAM left; warning Swap 75% used; warning / is 94% full (27 GiB free); "
           + "warning 2 failed services", said);
    said = issues_text (Health.issues (null, null, null, {1, 0}));
    check ("…one failed service", said == "warning 1 failed service", said);
    g.asleep = true;
    check ("…a sleeping GPU isn't judged, and nothing wrong is healthy",
           Health.issues (null, null, null, null, g).length == 0 && Health.worst (Health.issues ()) == "ok"
           && Health.worst (list) == "critical");
    var nomem = new Health.Memory ();
    nomem.avail_pct = 50;
    nomem.swap_pct = 90;   // no swap at all: never "swap used"
    check ("…swap only counts when there is some", Health.issues (nomem).length == 0);

    // disks: real mount points (statvfs only reads), listed in the test's /proc/mounts
    var data = tmp + "/data disk";
    DirUtils.create_with_parents (data, 0755);
    sys ("/proc/mounts", "/dev/nvme0n1p2 / btrfs rw 0 0\n/dev/sda1 %s ext4 rw 0 0\n".printf (data.replace (" ", "\\040"))
         + "/dev/nvme0n1p3 /home btrfs rw 0 0\n/dev/nvme0n1p2 /var btrfs rw 0 0\n/dev/loop0 / squashfs ro 0 0\n"
         + "tmpfs /tmp tmpfs rw 0 0\n/dev/sdb1 /no/such/place ext4 rw 0 0\n");
    var disks = Health.disks ();
    string[] where = {};
    var sane = true;
    foreach (var d in disks) {
        where += d.mount;
        sane = sane && d.total > 0 && d.used <= d.total && (d.pct - 100 * d.used / d.total).abs () <= 1;
    }
    said = string.joinv (", ", where);
    check ("disks: one per device, the system's first, a space in a mount point (\\040) read, no squashfs, tmpfs "
           + "or mount that isn't there", said == "/, /home, " + data && sane, said);
    var odd_place = tmp + "/caf\xe9";   // a stick named on an old Windows: Latin-1
    DirUtils.create_with_parents (odd_place, 0755);
    sys ("/proc/mounts", "/dev/sdc1 " + odd_place + " vfat rw 0 0\n");
    disks = Health.disks ();
    check ("…a mount point whose name isn't UTF-8 is measured, and named as well as it can be", disks.length == 1
           && disks[0].mount == tmp + "/caf\uFFFD" && disks[0].total > 0, @"$(disks.length)");
    sys ("/proc/mounts", "/dev/nvme0n1p4 /mnt/My\\040Games ext4 rw 0 0\n");
    said = temps_text (Health.temps ());
    check ("…and in an SSD's name, by its mounts", "SSD /mnt/My Games 46" in said, said);
    mounts_for_temps ();

    // processes: two samples; a name with ) in it; a pid that's another program now
    var page = Posix.sysconf (Posix._SC_PAGESIZE);
    sys ("/proc/100/stat", "100 (web content) S 1 2 3 4 5 6 7 8 9 10 100 50 0 0\n");
    sys ("/proc/100/statm", "1000 250 100\n");
    sys ("/proc/101/stat", "101 (web content) S 1 2 3 4 5 6 7 8 9 10 20 10 0 0\n");
    sys ("/proc/101/statm", "1000 50 100\n");
    sys ("/proc/102/stat", "102 (a) b) S 1 2 3 4 5 6 7 8 9 10 5 5 0 0\n");
    sys ("/proc/102/statm", "10 1 1\n");
    var procs = new Health.Procs ();
    var first = procs.sample (1000);
    sys ("/proc/100/stat", "100 (web content) S 1 2 3 4 5 6 7 8 9 10 130 70 0 0\n");
    sys ("/proc/101/stat", "101 (other) S 1 2 3 4 5 6 7 8 9 10 90 10 0 0\n");
    var second = procs.sample (1100);
    sys ("/proc/103/stat", "103 (abcdefghijklmn\xc3) S 1 2 3 4 5 6 7 8 9 10 5 5 0 0\n");   // é, cut in half by the kernel
    sys ("/proc/103/statm", "10 1 1\n");
    var all_valid = true, cut_there = false;
    procs.sample (1200).foreach ((n, g) => {
        all_valid = all_valid && n.validate ();
        cut_there = cut_there || n.has_prefix ("abcdefghijklmn");
    });
    check ("processes: a name the kernel cut in the middle of a letter can still be shown", all_valid && cut_there);
    FileUtils.unlink (fs + "/proc/103/stat");
    FileUtils.unlink (fs + "/proc/103/statm");
    var web = second["web content"], oth = second["other"], odd = first["a) b"];
    check ("processes: grouped by name, CPU % since the last sample, memory in bytes, a reused pid not counted",
           first["web content"] != null && first["web content"].count == 2 && first["web content"].cpu == 0
           && first["web content"].rss == 300 * page && web != null && web.cpu == 50 && web.count == 1
           && oth != null && oth.cpu == 0 && odd != null && odd.count == 1,
           web == null ? "none" : @"$(web.cpu) $(web.count)");

    // failed services, from a stand-in systemctl
    put (tmp + "/failed-system", "2\n");
    put (tmp + "/failed-user", "x\n");
    put (tmp + "/failed-system-names", "a.service loaded failed failed A\nb.service loaded failed failed B\n");
    put (tmp + "/failed-user-names", "\nc.service loaded failed failed C\n");
    var nf = Health.failed_units ();
    bool names_known, names_lost;
    var fnames = string.joinv (", ", Health.failed_names (out names_known));
    var kept_ctl = slurp (tmp + "/bin/systemctl");
    stand_in ("systemctl", "exit 1\n");
    Health.failed_names (out names_lost);
    put (tmp + "/bin/systemctl", kept_ctl);   // in the same file: it can still run
    check ("…and whether systemd answered at all", names_known && !names_lost);
    check ("failed services: counted by systemd's NFailedUnits (not a number: -1, not known), named system first",
           nf[0] == 2 && nf[1] == -1 && fnames == "a.service, b.service, c.service (user)", @"$(nf[0]) $(nf[1]) $fnames");
    check ("…and with no answer, the count from before stays", Health.told_or (-1, 3) == 3 && Health.told_or (0, 3) == 0);
    var fs_cmd = Health.FAILED_SERVICES ();
    check ("the failed services' pop-up sources term.sh from hyppuccin, then waits for a key",
           fs_cmd.has_prefix (". " + tree + "/tools/term.sh; systemctl --failed; systemctl --user --failed;")
           && fs_cmd.has_suffix ("; any_key"), fs_cmd);

    // the drawer's GPU: the dedicated card, by its name without GeForce
    var gs = Health.gpu ();
    check ("the drawer's GPU: the dedicated card (AMD here) and its readings",
           gs != null && !gs.asleep && !gs.error && gs.name == "Radeon RX 7700 XT / 7800 XT" && gs.temp == 45,
           gs == null ? "none" : gs.name);
    var fs2 = tmp + "/fs-nvidia";
    var nvdev = fs2 + "/sys/bus/pci/devices/0000:02:00.0";
    put (nvdev + "/vendor", "0x10de\n");
    put (nvdev + "/device", "0x24dd\n");
    put (nvdev + "/class", "0x030000\n");
    put (nvdev + "/power/runtime_status", "suspended\n");
    make_link (fs + "/sys/bus/pci/drivers/nvidia", nvdev + "/driver");
    put (fs2 + "/usr/share/hwdata/pci.ids", slurp (fs + "/usr/share/hwdata/pci.ids"));
    var fs3 = tmp + "/fs-intel";
    var idev = fs3 + "/sys/bus/pci/devices/0000:00:04.0";
    put (idev + "/vendor", "0x8086\n");
    put (idev + "/device", "0xa788\n");
    put (idev + "/class", "0x030000\n");
    Gpu.FS_ROOT = fs2;
    gs = Health.gpu ();
    check ("…asleep: only its name, without GeForce", gs != null && gs.asleep && gs.name == "RTX 3070 Max-Q / Mobile",
           gs == null ? "none" : gs.name);
    Gpu.FS_ROOT = fs3;
    gs = Health.gpu ();
    check ("…awake with nothing read: an error", gs != null && !gs.asleep && gs.error, gs == null ? "none" : gs.name);
    Gpu.FS_ROOT = tmp + "/fs-none";
    check ("…none at all: nothing", Health.gpu () == null);
    Gpu.FS_ROOT = fs;

    // the bar's item, once (a data disk only: the machine's own disks never count here)
    sys ("/proc/mounts", "/dev/sda1 %s ext4 rw 0 0\n".printf (tmp));
    int asked = 0;
    Health.ask_failed = () => {
        asked++;
        return {1, 0};
    };
    Health.monotonic = () => 30 * TimeSpan.SECOND;   // half a minute after boot
    string[] shown = {};
    Health.run ((view) => shown = view, true);
    check ("the bar's health check asks about failed services at once, even just after boot", asked == 1,
           asked.to_string ());
    check ("the bar's item: CPU %, memory used, the CPU's hottest °C; a warning's glyph and class",
           shown.length == 3 && shown[0] == Health.ICON_WARN && shown[1] == "0% · 13.4G · 81°" && shown[2] == "warning",
           string.joinv (" | ", shown));
    var idle = new Health.Jiffies (), later = new Health.Jiffies ();
    idle.busy = 100;
    idle.total = 1000;
    later.busy = 95;   // iowait went back, as the kernel says it may
    later.total = 1010;
    var was_busy = new HashTable<string, Health.Jiffies> (str_hash, str_equal);
    var now_busy = new HashTable<string, Health.Jiffies> (str_hash, str_equal);
    was_busy["cpu"] = idle;
    now_busy["cpu"] = later;
    check ("a processor's use is never under 0%", Health.usage (was_busy, now_busy)["cpu"] == 0);
    Health.ask_failed = null;
    Health.monotonic = null;
}

// ── The weather ──

/* The local time is about noon here and in the programs started, whatever the hour: the day
 * the checks begin on is the one they end on, and the sun is up. */
void make_it_noon () {
    var now = new DateTime.now_utc ();
    var ahead = 12 * 60 - (now.get_hour () * 60 + now.get_minute ());   // of UTC, in minutes; TZ counts the other way
    Environment.set_variable ("TZ", "NOON%s%02d:%02d".printf (ahead > 0 ? "-" : "+", ahead.abs () / 60, ahead.abs () % 60), true);
}

string today_iso (int days = 0) {
    return new DateTime.now_local ().add_days (days).format ("%Y-%m-%d");
}

string weather_json (string code = "113", string rise = "12:00 AM", string sset = "11:59 PM") {
    return "{\"current_condition\": [{\"temp_C\": \"-0\", \"temp_F\": \"32\", \"FeelsLikeC\": \"-3\", "
           + "\"FeelsLikeF\": \"27\", \"weatherCode\": \"%s\", \"windspeedKmph\": \"11\", ".printf (code)
           + "\"windspeedMiles\": 7, \"weatherDesc\": [{\"value\": \"Sunny \"}]}], \"weather\": ["
           + "{\"date\": \"2000-01-01\", \"astronomy\": [{\"sunrise\": \"No sunrise\", \"sunset\": \"No sunset\"}]}, "
           + "{\"date\": \"%s\", \"astronomy\": [{\"sunrise\": \"%s\", \"sunset\": \"%s\"}]}, ".printf (today_iso (), rise, sset)
           + "{\"date\": \"%s\", \"astronomy\": [{\"sunrise\": \"07:00 AM\", \"sunset\": \"05:00 PM\"}]}]}".printf (today_iso (1));
}

void age (string path, int64 seconds_old) {
    try {
        File.new_for_path (path).set_attribute_uint64 (FileAttribute.TIME_MODIFIED,
                                                       (uint64) (get_real_time () / 1000000 - seconds_old),
                                                       FileQueryInfoFlags.NONE);
    } catch (Error e) {
        printerr ("data2-test: %s\n", e.message);
    }
}

void weather_checks () {
    check ("the checks run at noon: no day ends under them", new DateTime.now_local ().get_hour () == 12,
           new DateTime.now_local ().to_string ());
    Weather.load ("Test City", true);
    var cache = Weather.CACHE;
    check ("the cache: one file per city, its name made safe",
           cache == tmp + "/cache/rice/weather-test-city.json"
           && Path.get_basename (Weather.cache_path ("Frankfurt/Main")) == "weather-frankfurt-main.json"
           && Path.get_basename (Weather.cache_path ("--")) == "weather-here.json"
           && Path.get_basename (Weather.cache_path ("São Paulo")) .has_prefix ("weather-s-o-paulo-")
           && Weather.cache_path ("48.1,11.5") != Weather.cache_path ("48.1,-11.5")
           && Weather.cache_path ("東京") != Weather.cache_path ("Москва"), cache);
    check ("condition codes: their kind, cloudy for one it doesn't know",
           Weather.kind (113) == "clear" && Weather.kind (389) == "storm" && Weather.kind (248) == "fog"
           && Weather.kind (999) == "cloudy");
    check ("night glyphs where there's one, else the day's",
           Weather.icon_for (113, true) == Weather.ICON ("clear-night") && Weather.icon_for (116, true) == Weather.ICON ("partly-night")
           && Weather.icon_for (119, true) == Weather.ICON ("cloudy") && Weather.icon_for (113) == "\xf3\xb0\x96\x99");
    var t1 = Weather.clock ("07:41 AM"), t2 = Weather.clock ("12:05 AM"), t3 = Weather.clock ("7:05 pm");
    check ("wttr.in's times read: 07:41 AM, 12:05 AM is 00:05, 7:05 pm; none in polar summer",
           t1 != null && t1.format ("%H:%M") == "07:41" && t2 != null && t2.format ("%H:%M") == "00:05"
           && t3 != null && t3.format ("%H:%M") == "19:05" && Weather.clock ("No sunrise") == null
           && Weather.clock ("13:00 PM") == null);
    var data = parse (weather_json ());
    try {
        var days = Weather.days (data);
        check ("the days from today on (just after midnight wttr.in still lists yesterday)",
               days.length == 2 && days[0].get_object ().get_string_member ("date") == today_iso ());
        var cur = Weather.item (Weather.member (data, "current_condition"), 0);
        Weather.IMPERIAL = false;
        var metric = Weather.temp (cur, "temp_") + " " + Weather.wind (cur);
        Weather.IMPERIAL = true;
        var imperial = Weather.temp (cur, "temp_") + " " + Weather.wind (cur);
        Weather.IMPERIAL = false;
        check ("…and the city check's line takes the new units at once (never -0°)", metric == "0° 11 km/h"
               && imperial == "32° 7 mph", @"$metric | $imperial");
    } catch (Weather.DataError e) {
        check ("the forecast reads", false, e.message);
    }

    var curl_log = tmp + "/curl.log";
    FileUtils.remove (curl_log);
    put (cache, weather_json ());
    var teal = Theme.COLORS["teal"], yellow = Theme.COLORS["yellow"];
    var v = Weather.view ();
    var day = Weather.ICON ("clear");
    check ("the bar's weather: the condition's glyph in teal by day, the temperature; nothing fetched while the cache is fresh",
           v.length == 2 && v[0] == "<span color='%s'>%s</span>  0°".printf (teal, day) && v[1] == "clear"
           && !FileUtils.test (curl_log, FileTest.EXISTS), string.joinv (" | ", v));
    put (cache, weather_json ("113", "12:00 AM", "12:00 AM"));
    v = Weather.view ();
    check ("…its night glyph after sunset", v[0].contains (Weather.ICON ("clear-night")), v[0]);
    put (cache, weather_json ());
    age (cache, 700);
    v = Weather.view ();
    var asked = slurp (curl_log).strip ();
    check ("an old cache: wttr.in asked (as curl/8, the city quoted); out of reach, the old data in yellow, marked stale",
           v[0] == "<span color='%s'>%s</span>  0°".printf (yellow, day) && v[1] == "clear stale"
           && asked == "-sfL -m 10 -A curl/8 https://wttr.in/Test%20City?format=j1", asked + " " + string.joinv (" | ", v));
    put (tmp + "/curl.json", weather_json ("389"));
    v = Weather.view ();
    check ("…in reach: the new data, kept in the cache", v[1] == "storm" && slurp (cache) == weather_json ("389"),
           string.joinv (" | ", v));
    age (cache, 700);
    put (tmp + "/curl.json", "{\"data\": {\"error\": \"Unable to find any matching weather location\"}}");
    v = Weather.view ();
    check ("…an answer with no weather in it isn't kept: the old data, stale", v[1] == "storm stale"
           && slurp (cache) == weather_json ("389"), string.joinv (" | ", v));
    put (cache, weather_json ());
    age (cache, -7200);
    put (tmp + "/curl.json", weather_json ("320"));
    v = Weather.view ();
    check ("…one from after now (the clock was ahead) is asked for again; 320 is sleet", v[1] == "sleet", v[1]);
    var folder = Path.get_dirname (cache);
    FileUtils.remove (cache);
    FileUtils.chmod (folder, 0500);
    put (tmp + "/curl.json", weather_json ("389"));
    v = Weather.view ();
    FileUtils.chmod (folder, 0755);
    check ("…new data that can't be kept (a full disk) is shown all the same", v[1] == "storm", v[1]);
    FileUtils.remove (tmp + "/curl.json");
    FileUtils.remove (cache);
    v = Weather.view ();
    var muted = Theme.COLORS["muted"];
    check ("no data at all: the cloud-off glyph, muted, and --",
           v[0] == "<span color='%s'>%s</span>  --".printf (muted, Weather.OFFLINE) && v[1] == "offline", v[0]);
    put (cache, weather_json ("sunny"));
    v = Weather.view ();
    check ("…nor when it isn't what wttr.in sends (a code that isn't a number)", v[1] == "offline", v[1]);
    put (cache, weather_json ());
    age (cache, 590);
    FileUtils.remove (curl_log);
    Weather.view ();
    check ("the cache is fresh for 10 minutes: nothing fetched at 9 min 50 s", !FileUtils.test (curl_log, FileTest.EXISTS));

    // bin/weather
    var env = env_for_programs ();
    put (cache, weather_json ());
    var r = run ({"weather", "Test City"}, env);
    var want = "{\"text\": %s, \"class\": \"clear\"}\n".printf (json_text ("<span color='%s'>%s</span>  0°".printf (teal, day)));
    check ("weather CITY: that city's view, once", r.status == 0 && r.out_text == want,
           @"$(r.status) $(r.out_text) $(r.err_text)");
    age (cache, 700);
    r = run ({"weather", "Test City"}, env);
    check ("…old data: the class is a list, with stale", r.status == 0 && r.out_text.has_suffix ("\"class\": [\"clear\", \"stale\"]}\n"),
           r.out_text);
    Theme.load ();
    var home = Weather.cache_path (Theme.WEATHER_CITY);
    put (home, "{}");
    var before = pokes ();
    r = run ({"weather", "--refresh"}, env);
    check ("weather --refresh drops rice.toml's city's cache, and has the bar look again",
           r.status == 0 && !FileUtils.test (home, FileTest.EXISTS) && r.out_text == "" && poked (before),
           @"$(r.status) $(r.err_text) $before");
    r = run ({"weather", "a", "b"}, env);
    check ("weather with two words: one city at a time, exit 2",
           r.status == 2 && r.err_text == "weather: one city at a time. A name with a space goes in quotes (\"a b\"). See weather --help.\n"
           && r.out_text == "", r.err_text);
}

// ── The workspace buttons ──

void workspace_checks () {
    Theme.load ();
    var state = Workspaces.STATE ();
    check ("the picks are kept in $XDG_STATE_HOME/rice/workspace-layouts", state == tmp + "/state/rice/workspace-layouts",
           state);
    put (state, "3 master\n4 nonsense\nbad line here\n2 scrolling\n");
    var picks = Workspaces.saved ();
    check ("…a line with a layout it doesn't know is skipped", picks.size () == 2 && picks["3"] == "master"
           && picks["2"] == "scrolling");
    try {
        Workspaces.save (10, "master");
        Workspaces.save (2, Theme.TILING_DEFAULT);
    } catch (Error e) {
        check ("a pick is saved", false, e.message);
    }
    var text = slurp (state);
    check ("…saved in number order; the default one drops its line", text == "3 master\n10 master\n", text);

    // Hyprland, as the stand-in tells it
    var ws = "[{\"id\": 1, \"windows\": 2, \"tiledLayout\": \"master\"}, {\"id\": 7, \"windows\": 1, \"tiledLayout\": \"\"}, "
             + "{\"id\": -98, \"name\": \"special:magic\", \"windows\": 1}]";
    var act = "{\"id\": 7, \"name\": \"7\"}";
    var mons = "[{\"name\": \"DP-1\", \"focused\": false, \"specialWorkspace\": {\"name\": \"\"}}, "
               + "{\"name\": \"eDP-1\", \"focused\": true, \"specialWorkspace\": {\"id\": -98, \"name\": \"special:magic\"}}]";
    put (tmp + "/hypr-batch.out", ws.replace (", {", ",\n  {") + "\n\n\n" + act + "\n\n\n" + mons + "\n");
    put (tmp + "/hypr-workspaces.json", ws);
    put (tmp + "/hypr-activeworkspace.json", act);
    var got = Workspaces.hypr_batch ({"workspaces", "activeworkspace", "monitors"});
    check ("several hyprctl queries in one: each answer read in turn",
           got.length == 3 && got[0] != null && got[0].get_array ().get_length () == 3 && got[1] != null
           && got[1].get_object ().get_int_member ("id") == 7 && got[2] != null);
    var b = Workspaces.buttons ();
    var json = Workspaces.buttons_json (b);
    var want = "{\"1\": {\"text\": \"1\", \"class\": [\"master\", \"occupied\"]}, "
               + "\"2\": {\"text\": \"2\", \"class\": [\"%s\", \"empty\"]}, ".printf (Theme.TILING_DEFAULT)
               + "\"3\": {\"text\": \"3\", \"class\": [\"master\", \"empty\"]}, "
               + "\"4\": {\"text\": \"4\", \"class\": [\"%s\", \"empty\"]}, ".printf (Theme.TILING_DEFAULT)
               + "\"5\": {\"text\": \"5\", \"class\": [\"%s\", \"empty\"]}, ".printf (Theme.TILING_DEFAULT)
               + "\"6\": {\"text\": \"\"}, "
               + "\"7\": {\"text\": \"7\", \"class\": [\"%s\", \"active\"]}, ".printf (Theme.TILING_DEFAULT)
               + "\"8\": {\"text\": \"\"}, \"9\": {\"text\": \"\"}, \"10\": {\"text\": \"\"}, "
               + "\"special\": {\"text\": \"%s\", \"tooltip\": \"Scratchpad\", \"class\": [\"special\"]}}".printf (Workspaces.SPECIAL_ICON);
    check ("the buttons: 1 to 5 always, the others while they're there; each its layout (Hyprland's, else the "
           + "pick, else the default) and its state; the scratchpad's while it shows", json == want, json);
    put (tmp + "/hypr-batch.out", "nonsense");
    FileUtils.remove (tmp + "/hyprctl.log");
    json = Workspaces.buttons_json (Workspaces.buttons ());
    var calls = lines_of (tmp + "/hyprctl.log");
    check ("…an answer it can't read: each asked on its own", calls.length == 4 && calls[1] == "workspaces -j"
           && json.has_prefix ("{\"1\": {\"text\": \"1\", \"class\": [\"master\", \"occupied\"]}"),
           string.joinv (" / ", calls));

    // switching: another workspace, or the active one's next layout
    FileUtils.remove (tmp + "/hyprctl.log");
    var pokes_before = pokes ();
    try {
        Workspaces.click (3);
        Workspaces.click (7);
    } catch (Error e) {
        check ("a click", false, e.message);
    }
    calls = lines_of (tmp + "/hyprctl.log");
    var next = Theme.TILINGS[1 % Theme.TILINGS.length];
    for (var i = 0; i < Theme.TILINGS.length; i++)
        if (Theme.TILINGS[i] == Theme.TILING_DEFAULT)
            next = Theme.TILINGS[(i + 1) % Theme.TILINGS.length];
    var kept = next == Theme.TILING_DEFAULT ? !slurp (state).contains ("7 ") : slurp (state).contains ("7 " + next + "\n");
    check ("a click on another workspace goes there; on the active one, its next layout, saved and set",
           calls.length == 5 && calls[1] == "dispatch hl.dsp.focus({ workspace = 3 })"
           && calls[4] == "eval hl.workspace_rule({ workspace = \"7\", layout = \"%s\" })".printf (next) && kept,
           string.joinv (" / ", calls));
    check ("…and the bar redraws its buttons (no Hyprland event for a layout change)", poked (pokes_before),
           pokes_before.to_string ());

    // bin/workspaces
    var env = env_for_programs ();
    put (tmp + "/hypr-batch.out", ws + "\n\n\n" + act + "\n\n\n" + mons + "\n");
    var r = run ({"workspaces"}, env);
    check ("workspaces: the buttons, once",
           r.status == 0 && r.out_text.has_prefix ("{\"buttons\": {\"1\": {\"text\": \"1\", \"class\": [\"master\", \"occupied\"]}")
           && r.out_text.has_suffix ("\"class\": [\"special\"]}}}\n"), r.out_text + r.err_text);
    FileUtils.remove (tmp + "/hyprctl.log");
    run ({"workspaces", "special"}, env);
    put (tmp + "/hypr-activeworkspace.json", "{\"id\": -98, \"name\": \"special:magic\"}");
    run ({"workspaces", "next"}, env);
    calls = lines_of (tmp + "/hyprctl.log");
    check ("workspaces special toggles the scratchpad; next does nothing on it",
           calls.length == 2 && calls[0] == "dispatch hl.dsp.workspace.toggle_special(\"magic\")"
           && calls[1] == "activeworkspace -j", string.joinv (" / ", calls));
    DirUtils.create_with_parents (tmp + "/no-programs", 0755);
    r = run ({"workspaces", "special"}, Environ.set_variable (env, "PATH", tmp + "/no-programs", true));
    check ("workspaces without hyprctl: says which package it comes with, on stderr, exit 1",
           r.status == 1 && r.out_text == "" && r.err_text == "workspaces: hyprctl isn't installed. "
           + "Install the hyprland package, then try again.\n", @"$(r.status) $(r.err_text)");
    r = run ({"workspaces", "click", "x"}, env);
    var r2 = run ({"workspaces", "click"}, env);
    check ("workspaces click with no number, or nothing after it: says so on stderr, exit 2",
           r.status == 2 && r.err_text == "workspaces: click takes a workspace's number, and x isn't one. "
           + "See workspaces --help.\n" && r.out_text == "" && r2.status == 2
           && r2.err_text == "workspaces: click takes one word after it. See workspaces --help.\n",
           @"$(r.status) $(r.err_text) $(r2.status) $(r2.err_text)");

    // following Hyprland's event socket (the test's own)
    socket_checks ();
}

void socket_checks () {
    var dir = tmp + "/run/hypr/d2";
    DirUtils.create_with_parents (dir, 0700);
    Environment.set_variable ("HYPRLAND_INSTANCE_SIGNATURE", "d2", true);
    Socket listener;
    try {
        listener = new Socket (SocketFamily.UNIX, SocketType.STREAM, SocketProtocol.DEFAULT);
        listener.bind (new UnixSocketAddress (dir + "/.socket2.sock"), true);
        listener.listen ();
    } catch (Error e) {
        check ("the event socket", false, e.message);
        return;
    }
    int shown = 0, ended = 0, screens = 0;
    string[] fronts = {};
    var turn = Mutex ();
    Workspaces.in_front = (cls) => {
        turn.lock ();
        fronts += cls;
        turn.unlock ();
    };
    new Thread<void> ("workspaces", () => {
        try {
            Workspaces.other_screen = () => AtomicInt.inc (ref screens);
            Workspaces.run ((buttons) => AtomicInt.inc (ref shown));
        } catch (Error e) {
        }
        AtomicInt.set (ref ended, 1);
    });
    Socket conn;
    try {
        listener.set_timeout (5);
        conn = listener.accept ();
    } catch (Error e) {
        check ("workspaces follows Hyprland's event socket", false, e.message);
        return;
    }
    wait_until (() => AtomicInt.get (ref shown) >= 1, 3);
    var at_start = AtomicInt.get (ref shown);
    try {
        conn.send ("activewindowv2>>55c1601b7760\n\nactivewindow>>kitty,~\n".data);
        Thread.usleep (300000);
        var after_noise = AtomicInt.get (ref shown);
        var before_burst = after_noise;
        for (var tries = 0; tries < 10; tries++) {   // again when this busy computer held its second part up: that's two bursts
            before_burst = AtomicInt.get (ref shown);
            var sent = get_monotonic_time ();
            conn.send ("workspacev2>>2,2\nfocusedmon>>DP-1,2\n".data);
            conn.send ("openwindow>>55c1,2,kitty,".data);   // a line in two parts
            Thread.usleep (20000);
            conn.send ("~\nmovewindow>>55c1,3\n".data);
            var took = get_monotonic_time () - sent;
            wait_until (() => AtomicInt.get (ref shown) >= before_burst + 1, 2);
            Thread.usleep (300000);
            if (took < 40000)
                break;
        }
        var after_burst = AtomicInt.get (ref shown);
        check ("workspaces: the buttons at once, again after a change, a burst merged into one, other events ignored",
               at_start == 1 && after_noise == 1 && after_burst == before_burst + 1,
               @"$at_start $after_noise $before_burst $after_burst");
        conn.send ("activewindow>>rice.settings,Bar, then more\nworkspacev2>>4,4\n".data);
        Thread.usleep (10000);
        conn.send ("activewindow>>,\n".data);
        Thread.usleep (400000);
        turn.lock ();
        var heard = string.joinv ("|", fronts);
        turn.unlock ();
        check ("workspaces: the class of the window in use is told, in a burst too, and none as nothing",
               heard.has_suffix ("kitty|rice.settings|"), heard);
        after_burst = AtomicInt.get (ref shown);
        check ("workspaces: another screen in use is told (the bar shows its brightness)", AtomicInt.get (ref screens) >= 1);
        conn.send ("workspacev2>>3,3\n".data);
        for (var i = 0; i < 50 && AtomicInt.get (ref shown) == after_burst; i++) {   // 1 s of a title counting on
            conn.send (@"windowtitle>>55c1\nwindowtitlev2>>55c1,$i\n".data);
            Thread.usleep (20000);
        }
        check ("…a window whose title changes all the time doesn't hold a change up",
               AtomicInt.get (ref shown) > after_burst, @"$after_burst $(AtomicInt.get (ref shown))");
        conn.close ();
    } catch (Error e) {
        check ("the event socket's lines", false, e.message);
    }
    check ("…and it ends when Hyprland goes away (the socket closes)", wait_until (() => AtomicInt.get (ref ended) == 1, 3));
    try {
        listener.close ();
    } catch (Error e) {
    }
}

// ── bard ──

void bard_checks () {
    var shown = new string[0];
    var found = Bard.watchers ((name) => (view) => {});
    foreach (var e in found.data)
        shown += e.name;
    var names = string.joinv (" ", shown);
    var scripts = string.joinv (" ", Bard.SCRIPTS);
    check ("bard's watchers, in the bar's order; the module programs behind them, as the doctor runs them",
           names == "workspaces health audio net bt bat notif media idle night bright vault upd"
           && scripts == "audio battery bluetooth brightness health idle media nightlight notif updates vault wifi",
           names + " | " + scripts);

    check ("a view that's offline or stale is asked again in a minute, any other when it's time",
           Bard.again_after ({"i", "t", "offline"}, 900) == 60 && Bard.again_after ({"i", "clear stale"}, 900) == 60
           && Bard.again_after ({"i", "?", "error"}, 900) == 60
           && Bard.again_after ({"i", "clear"}, 900) == 900 && Bard.again_after ({"offline"}, 20) == 20
           && Bard.again_after ({}, 900) == 900);

    // a polled watcher: at once, then when woken
    int runs = 0, given = 0;
    var w = Bard.polled ("test", () => {
        AtomicInt.inc (ref runs);
        return new string[] {"i", "t", "c"};
    }, 600, (view) => {
        if (string.joinv (" ", view) == "i t c")
            AtomicInt.inc (ref given);
    });
    new Thread<void> ("polled", () => {
        try {
            w ();
        } catch (Error e) {
        }
    });
    wait_until (() => AtomicInt.get (ref given) >= 1, 2);
    Thread.usleep (100000);
    var before = AtomicInt.get (ref runs);
    Bard.wake ();
    wait_until (() => AtomicInt.get (ref given) >= 2, 2);
    check ("a polled watcher shows at once, and again as soon as it's woken (a poke)",
           before == 1 && AtomicInt.get (ref runs) == 2 && AtomicInt.get (ref given) == 2 && Bard.WAKE ()["test"] != null,
           @"$before $(AtomicInt.get (ref runs)) $(AtomicInt.get (ref given))");

    var ev = new Bard.Event ();
    var start = get_monotonic_time ();
    var set = ev.wait (0.2);
    var waited = (get_monotonic_time () - start) / 1000;
    ev.set ();
    check ("an Event: a wait ends after its time, at once once it's set", !set && waited >= 190 && ev.wait (5)
           && ev.is_set (), @"$waited ms");

    // the printed lines (bard NAME …)
    int fd[2];
    Posix.pipe (fd);
    var saved = Posix.dup (1);
    stdout.flush ();
    Posix.dup2 (fd[1], 1);
    Bard.printed ("audio") ({"\xf3\xb0\x95\xbe", "40% \"loud\"", ""});
    Bard.printed ("workspaces") ({"{\"1\": {\"text\": \"1\"}}"});
    stdout.flush ();
    Posix.dup2 (saved, 1);
    Posix.close (fd[1]);
    var buf = new uint8[4096];
    var n = Posix.read (fd[0], buf, buf.length - 1);
    Posix.close (fd[0]);
    var text = n > 0 ? ((string) buf).make_valid ((ssize_t) n) : "";
    check ("each view a JSON line: {\"watcher\", \"view\"}, the buttons an object",
           text == "{\"watcher\": \"audio\", \"view\": [\"\xf3\xb0\x95\xbe\", \"40% \\\"loud\\\"\", \"\"]}\n"
           + "{\"watcher\": \"workspaces\", \"view\": [{\"1\": {\"text\": \"1\"}}]}\n", text);
}

/* When a watcher that always ends at once was started (keep_running), in µs. */
AsyncQueue<int64?> starts;

void end_at_once () {
    starts = new AsyncQueue<int64?> ();
    new Thread<void> ("ending", () => Bard.keep_running ("ending", () => starts.push (get_monotonic_time ())));
}

/* …read last: its third start comes 9 s after the first. */
void pauses () {
    int64[] at = {};
    while (at.length < 3) {
        var t = starts.timeout_pop (20 * TimeSpan.SECOND);
        if (t == null)
            break;
        at += t;
    }
    var first = at.length > 1 ? (at[1] - at[0]) / 1e6 : 0, second = at.length > 2 ? (at[2] - at[1]) / 1e6 : 0;
    check ("a watcher that ends is started again, after a pause twice as long each time", first >= 2.9 && second >= 5.9,
           "%.1f s, %.1f s".printf (first, second));
}

/* The updates' background check pokes the bar, which reads the cache again and starts a
 * check when it's old: one that couldn't be kept (a full disk) must not poke it. */
void updates_checks () {
    var before = pokes ();
    Updates.check ();
    check ("updates check: kept, and the bar shows it", poked (before) && Updates.load () != null);
    var cache = Environment.get_variable ("XDG_CACHE_HOME");
    put (tmp + "/no-folder", "");
    Environment.set_variable ("XDG_CACHE_HOME", tmp + "/no-folder", true);
    before = pokes ();
    Updates.check ();
    var again = poked (before);
    Environment.set_variable ("XDG_CACHE_HOME", cache, true);
    check ("…one that can't be kept leaves the bar alone, or it would start the next at once, for ever", !again);
}

// ── What the modules make of odd answers ──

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

/* A PCI card in a tree of its own: "VENDOR DEVICE DRIVER STATUS". */
void put_card (string root, string pci, string what) {
    var f = what.split (" ");
    var dev = @"$root/sys/bus/pci/devices/$pci";
    put (dev + "/vendor", f[0] + "\n");
    put (dev + "/device", f[1] + "\n");
    put (dev + "/class", "0x030000\n");
    put (dev + "/power/runtime_status", f[3] + "\n");
    make_link (@"$fs/sys/bus/pci/drivers/$(f[2])", dev + "/driver");
}

void odd_cards () {
    var odd = tmp + "/fs-odd";
    put (odd + "/usr/share/hwdata/pci.ids", slurp (fs + "/usr/share/hwdata/pci.ids"));
    DirUtils.create_with_parents (fs + "/sys/bus/pci/drivers/nouveau", 0755);
    put_card (odd, "0000:00:02.0", "0x8086 0xa788 xe active");
    put_card (odd, "0000:07:00.0", "0x10de 0x24dd nouveau active");
    put_card (odd, "0000:08:00.0", "0x10de 0x24dd nvidia active");
    Gpu.FS_ROOT = odd;
    var monitors = slurp (tmp + "/hypr-monitors.json");
    var said = "";
    foreach (var text in new string[] {"{\"name\": \"DP-1\"}", "5", "[1, {}, \"DP-1\"]"}) {
        put (tmp + "/hypr-monitors.json", text);
        said += heard (() => Gpu.cards ());
    }
    put (tmp + "/hypr-monitors.json", monitors);
    check ("the cards: an answer of Hyprland's that isn't its screens is passed over", said == "", said);
    var cards = Gpu.cards ();
    var info = details_text (Gpu.details (cards[1]));
    check ("an NVIDIA card on nouveau: its driver with kernel and Mesa, nvidia-smi isn't its",
           cards[1].driver == "nouveau" && info == "Driver: nouveau (kernel %s), Mesa 25.3.1; PCI address: 07:00.0".printf (
               Posix.utsname ().release.split ("-")[0]), info);
    var smi = slurp (stand_ins + "/nvidia-smi");
    foreach (var memory in new string[] {"[N/A]", "0"}) {
        stand_in ("nvidia-smi", @"echo 'NVIDIA GeForce RTX 3070, $memory, [N/A]'\n");
        cards[2].pci = @"0000:$(memory == "0" ? "09" : "0a"):00.0";   // what a card is, is asked once: another one
        info = details_text (Gpu.details (cards[2]));
        check (@"an NVIDIA card whose memory is $memory: neither it nor a VBIOS it doesn't tell is listed",
               !("Video memory" in info) && !("VBIOS" in info) && info.has_prefix ("Driver: NVIDIA"), info);
    }
    put (stand_ins + "/nvidia-smi", smi);
    var g = Health.gpu ();
    check ("the drawer's GPU: a dedicated card, even after Intel's own", g != null && g.name == "RTX 3070 Max-Q / Mobile",
           g == null ? "none" : g.name);
    Gpu.FS_ROOT = fs;
}

void odd_health () {
    var hw = "/sys/class/hwmon/";
    sys (hw + "hwmon8/temp1_crit", "85000\n");
    var l = Health.cpu_limits (fs + hw + "hwmon8/temp1");
    check ("a CPU that throttles at 85 °C has its own limits", l[0] == 75 && l[1] == 83, @"$(l[0]), $(l[1])");
    sys ("/proc/mounts", "/dev/sda1 / ext4 rw 0 0\n/dev/nvme0n1p1 /boot vfat rw 0 0\n");
    var said = temps_text (Health.temps ());
    mounts_for_temps ();
    check ("temperatures: an SSD that isn't mounted goes by its device", "SSD nvme0 46" in said, said);

    // processes that end while they're read, or make no sense
    sys ("/proc/201/stat", "201 (half gone) S 1 2 3 4 5 6 7 8 9 10 5 5 0 0\n");
    sys ("/proc/202/statm", "10 5 1\n");
    sys ("/proc/203/stat", "203 (short) S 1 2 3 4 5 6 7 8 9 10 5 5 0 0\n");
    sys ("/proc/203/statm", "10\n");
    sys ("/proc/204/stat", "204 no name S 1 2 3 4 5 6 7 8 9 10 5 5 0 0\n");
    sys ("/proc/204/statm", "10 5 1\n");
    HashTable<string, Health.Group>? groups = null;
    said = heard (() => groups = new Health.Procs ().sample (1000));
    check ("processes: one that's gone before it's read whole isn't counted", said == "" && groups["web content"] != null
           && groups["half gone"] == null && groups["short"] == null && groups.size () == 3,
           said + string.joinv (", ", groups.get_keys_as_array ()));
}

void odd_weather () {
    var cache = Weather.CACHE;
    string[] off = {};
    var said = heard (() => {
        foreach (var text in new string[] {"null", "5", "[]", "{\"current_condition\": 5, \"weather\": []}",
                                           "{\"current_condition\": [], \"weather\": []}",
                                           weather_json ().replace ("\"113\"", "true"),
                                           weather_json ().replace ("\"113\"", "{}")}) {
            put (cache, text);
            if (Weather.view ()[1] != "offline")
                off += text;
        }
    });
    check ("the weather: whatever wttr.in sends instead is no weather, and nothing breaks on it", off.length == 0 && said == "",
           string.joinv (" ", off) + said);
    put (cache, weather_json ().replace ("\"113\"", "113.0").replace ("\"temp_C\": \"-0\"", "\"temp_C\": 7.9"));
    var v = Weather.view ();
    check ("…a number with a fraction is cut to a whole one", v[1] == "clear" && v[0].has_suffix ("  7°"), string.joinv (" | ", v));
    put (cache, weather_json ().replace (today_iso (), "2000-01-02").replace (today_iso (1), "2000-01-03"));
    v = Weather.view ();
    check ("…days that are all over still show the weather", v[1] == "clear", string.joinv (" | ", v));

    var wind = "";
    try {
        wind = Weather.wind (parse ("{\"windspeedKmph\": 7.5, \"windspeedMiles\": 7.5}"));
    } catch (Weather.DataError e) {
        wind = e.message;
    }
    check ("…and the wind's keeps it", wind.has_prefix ("7.5 "), wind);

    // each of these sets the city and the units itself, whoever asks first
    put (cache, weather_json ());
    var item = parse ("{\"temp_C\": \"1\", \"temp_F\": \"34\", \"windspeedKmph\": \"11\", \"windspeedMiles\": \"7\"}");
    var real = Theme.WEATHER_UNITS == "imperial";
    string[] units = {};
    double mtime = 0;
    for (var i = 0; i < 3; i++) {
        Weather.loaded = false;
        Weather.IMPERIAL = !real;
        Weather.CACHE = tmp + "/no-cache";
        try {
            if (i == 0)
                units += Weather.temp (item, "temp_");
            else if (i == 1)
                units += Weather.wind (item);
            else
                Weather.load_cache (out mtime);
        } catch (Weather.DataError e) {
            units += e.message;
        }
    }
    var home = Weather.CACHE;
    Weather.load ("Test City", true);
    said = string.joinv (" ", units);
    check ("the weather's units and city are rice.toml's, whichever part of it is asked first",
           said == (real ? "34° 7 mph" : "1° 11 km/h") && home == Weather.cache_path (Theme.WEATHER_CITY), @"$said $home");
    Theme.loaded = false;
    Theme.COLORS = null;
    Weather.load ("Test City", true);
    check ("…and the theme is read by then", Theme.COLORS != null);
    Theme.load (true);
}

void odd_workspaces () {
    var ws = slurp (tmp + "/hypr-workspaces.json");
    string layout = "", first = "";
    Json.Node? nothing = parse ("1");
    var said = heard (() => {
        put (tmp + "/hypr-workspaces.json", "");
        nothing = Workspaces.hypr ({"workspaces"});
        put (tmp + "/hypr-workspaces.json", "[5, {}, {\"id\": [1]}, {\"id\": \"7\"}, {\"id\": 7, \"tiledLayout\": 5}, {\"id\": 8}]");
        layout = Workspaces.layout_of (7) + " " + Workspaces.layout_of (8);
    });
    put (tmp + "/hypr-workspaces.json", ws);
    check ("workspaces: no answer from Hyprland is none", nothing == null);
    var usual = Theme.TILING_DEFAULT;
    check ("workspaces: a layout that isn't told, or isn't text, is the default one", layout == @"$usual $usual" && said == "",
           layout + said);
    Theme.loaded = false;
    Theme.TILING_DEFAULT = "none";
    put (tmp + "/hypr-workspaces.json", "[{\"id\": 8}]");
    first = Workspaces.layout_of (8);
    put (tmp + "/hypr-workspaces.json", ws);
    Theme.load (true);
    check ("…which is read from the theme when it's the first thing asked", first == usual, first);
}

void odd_bar () {
    string[] asked = {}, asked_all = {};
    Bard.watchers ((name) => {
        asked += name;
        return (view) => {};
    }, (buttons) => {});
    Bard.watchers ((name) => {
        asked_all += name;
        return (view) => {};
    });
    check ("bard: the workspace buttons go to the bar's own place for them, else with the views",
           !("workspaces" in asked) && asked_all[0] == "workspaces" && asked.length == asked_all.length - 1,
           string.joinv (" ", asked));

    try {
        var bard = new Program ({"bard", "night"}, env_for_programs ());   // every 5 minutes, or when it's told
        wait_until (() => bard.lines.length >= 1, 10);
        var at_once = bard.lines.length;
        bard.proc.send_signal (Posix.Signal.USR1);
        var again = wait_until (() => bard.lines.length >= 2, 10);
        bard.proc.send_signal (Posix.Signal.INT);
        check ("bard: a poke (SIGUSR1) has it look again", bard.finish (5) == 0 && at_once == 1 && again, @"$at_once $(bard.lines.length)");
    } catch (Error e) {
        check ("bard: a poke (SIGUSR1) has it look again", false, e.message);
    }

    // no session bus: the bell's watcher fails, and leaves its thread as it was
    var ran = "";
    with_variable ("DBUS_SESSION_BUS_ADDRESS", "unix:path=" + tmp + "/no-bus", () => {
        var t = new Thread<bool> ("bell", () => {
            var before = MainContext.get_thread_default () == null;
            try {
                Notif.run ((view) => {});
                ran = "it went on";
            } catch (Error e) {
                ran = "failed";
            }
            return before && MainContext.get_thread_default () == null;
        });
        check ("the bell's watcher without a session bus fails, to be tried again, and tidies up", t.join () && ran == "failed", ran);
    });

    put (tmp + "/no-folder", "");
    string said = "";
    with_variable ("XDG_CACHE_HOME", tmp + "/no-folder", () => said = heard (() => Updates.check ()));
    check ("updates check: a result that can't be kept is said in the log", said != "", said);
}

// ── A bar of the test's own ──

Subprocess? bar = null;

/* A stand-in bar: a process of the test's whose command line says desktop-shell, its
 * pid in the test's BAR_PID; each poke (SIGUSR1) is a line in tmp/poked. */
void start_bar () {
    try {
        bar = new Subprocess.newv ({"sh", "-c", @"trap 'echo poked >> \"$tmp/poked\"' USR1; while :; do sleep 0.05; done",
                                    "desktop-shell"}, SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
        put (Common.BAR_PID (), bar.get_identifier () + "\n");
        Thread.usleep (100000);   // its trap set
    } catch (Error e) {
        printerr ("data2-test: %s\n", e.message);
    }
}

void stop_bar () {
    if (bar != null)
        bar.force_exit ();
    FileUtils.remove (Common.BAR_PID ());
}

int pokes () {
    return lines_of (tmp + "/poked").length;
}

/* Whether the bar was poked since it had been `before` times (it notes it within 1 s). */
bool poked (int before) {
    var end = get_monotonic_time () + TimeSpan.SECOND;
    while (pokes () <= before && get_monotonic_time () < end)
        Thread.usleep (20000);
    return pokes () > before;
}

// ── The programs, each in a process of its own ──

void programs () {
    var env = env_for_programs ();
    // a watcher that fails: tried again by itself, logged once per streak
    Program? failing = null;
    try {
        failing = new Program ({"bard", "workspaces"}, Environ.set_variable (env, "HYPRLAND_INSTANCE_SIGNATURE", "none", true));
    } catch (Error e) {
        check ("bard runs", false, e.message);
    }

    string[] off = {};
    foreach (var name in new string[] {"bard", "health", "weather", "workspaces"}) {
        var h = run ({name, "--help"}, env);
        var u = run ({name, "--no-such-option"}, env);
        if (!(h.status == 0 && h.out_text.strip () != "" && u.status == 2 && u.err_text.strip () != ""
              && u.out_text.strip () == ""))
            off += @"$name $(h.status) $(u.status)";
    }
    check ("--help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)", off.length == 0,
           string.joinv (", ", off));
    var r = run ({"bard", "nope", "health"}, env);
    check ("bard NAME it doesn't have: says so, and lists the watchers, exit 2",
           r.status == 2 && r.err_text == "bard: No watcher is called nope. The watchers: workspaces, health, audio, net, bt, "
           + "bat, notif, media, idle, night, bright, vault, upd. See bard --help.\n", r.err_text);

    // the doctor's run of each bar script: its first line, a JSON view with a text
    put (tmp + "/failed-system", "0\n");
    put (tmp + "/failed-user", "0\n");
    r = run ({"health"}, env);
    var line = r.out_text.split ("\n")[0];
    var view = parse (line);
    check ("health prints its view once, as the doctor runs it (a JSON line with a text)",
           r.status == 0 && view != null && view.get_node_type () == Json.NodeType.OBJECT
           && view.get_object ().has_member ("text") && view.get_object ().get_string_member ("class") in
           new string[] {"ok", "warning", "critical"}, line + r.err_text);

    try {
        var bard = new Program ({"bard", "health"}, env);
        wait_until (() => bard.lines.length >= 1, 8);
        var first = bard.lines.length > 0 ? bard.lines[0] : "";
        var v = parse (first);
        var ok = v != null && v.get_node_type () == Json.NodeType.OBJECT
                 && v.get_object ().get_string_member ("watcher") == "health"
                 && v.get_object ().get_array_member ("view").get_length () == 3;
        bard.proc.send_signal (Posix.Signal.INT);
        var status = bard.finish (5);
        check ("bard health: the health watcher's view as a JSON line; Ctrl + C ends it", ok && status == 0,
               @"$first $status $(bard.err)");
    } catch (Error e) {
        check ("bard health", false, e.message);
    }

    r = run ({"gpu"}, env);
    var shape = true;
    var printed = 0;
    foreach (var l in r.out_text.split ("\n"))
        if (Regex.match_simple ("^(NVIDIA|AMD|Intel|Other) .+  \\(.+\\)$", l))
            printed++;
        else if (l != "" && !l.has_prefix ("  "))
            shape = false;
    Gpu.FS_ROOT = null;
    var here = Gpu.cards ().length;
    Gpu.FS_ROOT = fs;
    if (here == 0)
        print ("# no graphics card here: gpu has none to print\n");
    check ("gpu prints each card, its details and readings (read only)", r.status == 0 && shape && printed == here,
           @"$here here\n" + r.out_text + r.err_text);

    if (failing != null) {
        // Hyprland's socket is there after the second try, 3 s on: the third shows the buttons
        wait_until (() => failing.err != "", 5);
        wait_until (() => false, 5);
        SocketListener? hyprland = null;
        try {
            var folder = Common.RUNTIME_DIR () + "/hypr/none";
            DirUtils.create_with_parents (folder, 0700);
            hyprland = new SocketListener ();
            hyprland.add_address (new UnixSocketAddress (folder + "/.socket2.sock"), SocketType.STREAM,
                                  SocketProtocol.DEFAULT, null, null);
        } catch (Error e) {
            check ("a Hyprland socket of the checks' own", false, e.message);
        }
        var again = wait_until (() => failing.lines.length >= 1, 20);
        var logged = failing.err.split ("the workspaces watcher failed").length - 1;
        failing.proc.send_signal (Posix.Signal.INT);   // still running: it ends as Ctrl + C ends it
        var status = failing.finish (5);
        check ("a watcher that fails is tried again by itself, logged once per streak, and bard goes on",
               again && failing.lines[0].has_prefix ("{\"watcher\": \"workspaces\", \"view\": [{") && logged == 1
               && failing.err.has_prefix ("bard: the workspaces watcher failed. It tries again by itself, "
               + "waiting longer each time, up to a minute.\n") && status == 0, @"$again $logged $status $(failing.err)");
        if (hyprland != null)
            hyprland.close ();
    }
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: data2-test TREE\n");
        return 2;
    }
    tree = args[1];
    make_it_noon ();
    try {
        tmp = DirUtils.make_tmp ("data2-test-XXXXXX");
    } catch (FileError e) {
        printerr ("data2-test: %s\n", e.message);
        return 2;
    }
    fs = tmp + "/fs";
    // everything this run writes is in tmp; nothing reaches a desktop's bar or socket
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    Environment.set_variable ("XDG_CACHE_HOME", tmp + "/cache", true);
    Environment.set_variable ("XDG_STATE_HOME", tmp + "/state", true);
    Environment.set_variable ("XDG_RUNTIME_DIR", tmp + "/run", true);
    Environment.set_variable ("HYPRLAND_INSTANCE_SIGNATURE", "data2-test", true);
    DirUtils.create_with_parents (tmp + "/run", 0700);
    make_stand_ins ();
    Environment.set_variable ("PATH", stand_ins + ":" + (Environment.get_variable ("PATH") ?? ""), true);
    Theme.load ();
    start_bar ();

    end_at_once ();
    gpu_checks ();
    health_checks ();
    weather_checks ();
    workspace_checks ();
    bard_checks ();
    updates_checks ();
    odd_cards ();
    odd_health ();
    odd_weather ();
    odd_workspaces ();
    odd_bar ();
    programs ();
    pauses ();
    stop_bar ();
    Common.cmd_out ({"rm", "-rf", tmp});
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
