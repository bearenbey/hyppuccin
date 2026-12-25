/* The bar's health item: CPU load, memory, temperatures, disks,
 * failed services. bard runs it (every 3 s), and `health` prints it once. The readers
 * below are also the health drawer's.
 *
 * Everything comes from /proc and /sys (no command per update) except the failed
 * unit count, which is asked from systemd once a minute. The GPU is read only by the
 * drawer, and only while it is awake: nvidia-smi would wake a sleeping dGPU. */
namespace Health {
    public const string DOC = """health prints the bar's health item: CPU load, memory, temperatures, disks and failed services.

  health           print it once, as the bar shows it: one JSON line
  health --help    this text

The bar reads it every 3 s while the desktop runs. It all comes from /proc and /sys,
but the failed services, which systemd is asked for once a minute. Only the health
drawer reads the GPU, and only while it's awake: nvidia-smi would wake a sleeping one.""";

    public const string ICON = "\xf3\xb0\x97\xb6";        // heart pulse (U+F05F6)
    public const string ICON_WARN = "\xf3\xb0\x80\xa6";   // alert (U+F0026)

    // Thresholds (warning, critical). The CPU's come from its own sensor (cpu_limits ()).
    public const int CPU_LIMIT = 100;          // °C where a CPU throttles, when its sensor doesn't say
    public const int[] GPU_TEMP = {85, 92};
    public const int[] SSD_TEMP = {70, 80};
    public const int[] MEM_FREE = {15, 5};     // % of RAM still available
    public const int[] SWAP_USED = {50, 85};   // % of swap in use
    public const int[] DISK_USED = {90, 97};   // % used, only for SYSTEM_MOUNTS
    // Disks that matter for the system; data disks (/media is full on purpose) are shown
    // in the drawer but never raise an alarm.
    public const string[] SYSTEM_MOUNTS = {"/", "/boot", "/home", "/var"};
    // The system's errors since it started, in a pop-up (the drawer's footer, Settings →
    // Health check). journalctl's own pager (less -F) quits when the log fits on one screen,
    // and with no errors it doesn't page at all: either way the pop-up closed before it
    // showed. Piped, less stays open, at the end, until q.
    public const string ERRORS_THIS_BOOT = "SYSTEMD_COLORS=1 journalctl -b -p 3 --no-hostname --no-pager | less -RSXMK~ +G";

    /* The failed services, the system's and yours, in a pop-up (the drawer's footer,
     * Settings → Health check), with term.sh's closing line. */
    public string FAILED_SERVICES () {
        return ". " + Common.quote (Path.build_filename (Common.root (), "tools/term.sh")) + "; "
               + "systemctl --failed; systemctl --user --failed; any_key";
    }

    HashTable<string, int>? levels_table = null;
    HashTable<string, string>? role_table = null;
    Mutex tables_lock;

    /* LEVELS["ok"] = 0, "warning" 1, "critical" 2 (one table, made once) */
    public HashTable<string, int> LEVELS () {
        tables_lock.lock ();
        if (levels_table == null) {
            levels_table = new HashTable<string, int> (str_hash, str_equal);
            levels_table["ok"] = 0;
            levels_table["warning"] = 1;
            levels_table["critical"] = 2;
        }
        tables_lock.unlock ();
        return levels_table;
    }

    /* The colour role of each level: ok teal, warning yellow, critical red (one table,
     * made once). */
    public HashTable<string, string> ROLE () {
        tables_lock.lock ();
        if (role_table == null) {
            role_table = new HashTable<string, string> (str_hash, str_equal);
            role_table["ok"] = "teal";
            role_table["warning"] = "yellow";
            role_table["critical"] = "red";
        }
        tables_lock.unlock ();
        return role_table;
    }

    /* The tests' seams: a folder that stands in for / when reading /proc and /sys (null:
     * the real ones); the clock run () goes by, in µs (null: the monotonic one); and
     * what it asks systemd for (null: failed_units ()). */
    public string? FS_ROOT;
    public delegate int64 Clock ();
    public Clock? monotonic;
    public delegate int[] FailedUnits ();
    public FailedUnits? ask_failed;

    // ── Small helpers ──

    string sys (string path) {
        return (FS_ROOT ?? "") + path;
    }

    string? read_text (string path) {
        return Common.read (path);
    }

    /* A whole file, or null. */
    string? contents (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text;
        } catch (FileError e) {
            return null;
        }
    }

    string[] words (string s) {
        string[] out_w = {};
        foreach (var w in s.split_set (" \t\n\r\f\v"))
            if (w != "")
                out_w += w;
        return out_w;
    }

    /* To the nearest whole number, a half to the even one (12.5 → 12). */
    int64 py_round (double x) {
        return (int64) Math.rint (x);
    }

    /* The nearest number with that many decimals. */
    double round_to (double x, int decimals) {
        return double.parse (Common.fixed (x, decimals));
    }

    bool has (string[] list, string s) {
        foreach (var x in list)
            if (x == s)
                return true;
        return false;
    }

    /* 'ok' / 'warning' / 'critical' for a value against {warn, crit}. */
    public string level (double? value, int[] limits, bool below = false) {
        if (value == null)
            return "ok";
        var warn = limits[0], crit = limits[1];
        if (below)
            return value <= crit ? "critical" : value <= warn ? "warning" : "ok";
        return value >= crit ? "critical" : value >= warn ? "warning" : "ok";
    }

    // ── CPU ──

    /* Jiffies since boot: busy and all. */
    public class Jiffies : Object {
        public int64 busy;
        public int64 total;
    }

    /* {"cpu": jiffies, "cpu0": …} since boot. */
    public HashTable<string, Jiffies> cpu_times () {
        var out_t = new HashTable<string, Jiffies> (str_hash, str_equal);
        foreach (var line in (contents (sys ("/proc/stat")) ?? "").split ("\n")) {
            if (!line.has_prefix ("cpu"))
                break;
            var w = words (line);
            int64 sum = 0, idle = 0;
            for (var i = 1; i < w.length && i <= 8; i++) {
                var v = int64.parse (w[i], 10);
                sum += v;
                if (i == 4 || i == 5)                    // idle + iowait
                    idle += v;
            }
            var j = new Jiffies ();
            j.busy = sum - idle;
            j.total = sum;
            out_t[w[0]] = j;
        }
        return out_t;
    }

    /* {"cpu": %, "cpu0": %, …} between two cpu_times (). */
    public HashTable<string, int> usage (HashTable<string, Jiffies> prev, HashTable<string, Jiffies> cur) {
        var res = new HashTable<string, int> (str_hash, str_equal);
        cur.foreach ((k, c) => {
            var p = prev[k] ?? c;
            res[k] = c.total > p.total ? ((int) py_round (100.0 * (c.busy - p.busy) / (c.total - p.total))).clamp (0, 100) : 0;   // iowait can go back
        });
        return res;
    }

    public string cpu_model () {
        foreach (var line in (contents (sys ("/proc/cpuinfo")) ?? "").split ("\n")) {
            if (line.has_prefix ("model name")) {
                var parts = line.split (":", 2);
                var name = parts.length > 1 ? parts[1].strip () : "";
                return Common.cpu_name (name);
            }
        }
        return "";
    }

    /* Average current clock of all threads, in GHz, or null. */
    public double? freq_ghz () {
        int64 sum = 0;
        var n = 0;
        foreach (var p in Gpu.glob (sys ("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq"))) {
            var v = Common.read_int (p);
            if (v != null && v != 0) {
                sum += v;
                n++;
            }
        }
        return n > 0 ? (double?) round_to ((double) sum / n / 1e6, 1) : null;
    }

    public double[] loadavg () {
        var parts = words (read_text (sys ("/proc/loadavg")) ?? "0 0 0");
        double[] out_l = {};
        for (var i = 0; i < parts.length && i < 3; i++)
            out_l += double.parse (parts[i]);
        return out_l;
    }

    public string uptime () {
        var first = words (read_text (sys ("/proc/uptime")) ?? "0");
        var secs = (int64) (first.length > 0 ? double.parse (first[0]) : 0);
        var d = secs / 86400, h = secs / 3600 % 24, m = secs / 60 % 60;
        if (d > 0)
            return "Up %sd %sh".printf (d.to_string (), h.to_string ());
        if (h > 0)
            return "Up %sh %02dm".printf (h.to_string (), (int) m);
        return "Up %s min".printf (m.to_string ());
    }

    // ── Memory ──

    /* RAM and swap in GiB, plus % available / % swap used. */
    public class Memory : Object {
        public double total;
        public double used;
        public double avail;
        public double cache;
        public int avail_pct;
        public double swap_total;
        public double swap_used;
        public int swap_pct;
    }

    public Memory memory () {
        var info = new HashTable<string, double?> (str_hash, str_equal);
        foreach (var line in (contents (sys ("/proc/meminfo")) ?? "").split ("\n")) {
            var kv = line.split (":", 2);
            if (kv.length == 2 && words (kv[1]).length > 0)
                info[kv[0]] = int64.parse (words (kv[1])[0], 10) / 1048576.0;   // kB → GiB
        }
        var total = info["MemTotal"] ?? 0, avail = info["MemAvailable"] ?? 0;
        var st = info["SwapTotal"] ?? 0, sf = info["SwapFree"] ?? 0;
        var m = new Memory ();
        m.total = round_to (total, 1);
        m.used = round_to (total - avail, 1);
        m.avail = round_to (avail, 1);
        m.cache = round_to ((info["Cached"] ?? 0) + (info["Buffers"] ?? 0), 1);
        m.avail_pct = total != 0 ? (int) py_round (100 * avail / total) : 0;
        m.swap_total = round_to (st, 1);
        m.swap_used = round_to (st - sf, 1);
        m.swap_pct = st != 0 ? (int) py_round (100 * (st - sf) / st) : 0;
        return m;
    }

    /* PSI 'some' avg10 for cpu / memory / io: % of time something waited on it, or null. */
    public double? pressure (string kind) {
        var lines = (read_text (sys ("/proc/pressure/" + kind)) ?? "").split ("\n");
        var w = words (lines[0] ?? "");
        if (w.length < 2)
            return null;
        var kv = w[1].split ("=");
        return kv.length > 1 ? Gpu.num (kv[1]) : null;
    }

    // ── Temperatures ──

    /* A temperature: what, °C, {warn, crit}, and its kind (cpu, ssd, ram, wifi). */
    public class Temp : Object {
        public string label;
        public int value;
        public int[] limits;
        public string kind;

        public Temp (string label, int value, int[] limits, string kind) {
            this.label = label;
            this.value = value;
            this.limits = limits;
            this.kind = kind;
        }
    }

    /* {name: [hwmon dirs]} from /sys/class/hwmon (numbers change between boots). */
    public HashTable<string, GenericArray<string>> hwmons () {
        var out_t = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
        foreach (var d in Gpu.glob (sys ("/sys/class/hwmon/hwmon*"))) {
            var name = read_text (d + "/name") ?? "";
            if (out_t[name] == null)
                out_t[name] = new GenericArray<string> ();
            out_t[name].add (d);
        }
        return out_t;
    }

    string[] dirs (HashTable<string, GenericArray<string>> hw, string name) {
        string[] out_d = {};
        var found = hw[name];
        if (found != null)
            foreach (var d in found.data)
                out_d += d;
        return out_d;
    }

    /* A sensor reading in m°C (temp1_input …) as °C, or null. */
    double? celsius (string path) {
        var v = Common.read_int (path);
        return v == null ? null : (double?) (v / 1000.0);
    }

    class Mount : Object {
        public string dev;
        public string mnt;
        public string fstype;
    }

    /* Each line of /proc/mounts. */
    Mount[] mounts () {
        Mount[] out_m = {};
        foreach (var line in (contents (sys ("/proc/mounts")) ?? "").split ("\n")) {
            var w = words (line);
            if (w.length < 3)
                continue;
            var m = new Mount ();
            m.dev = w[0];
            m.mnt = w[1].compress ();   // the kernel writes a space as \040. Its bytes as they are: a name may not be UTF-8
            m.fstype = w[2];
            out_m += m;
        }
        return out_m;
    }

    /* Mount points of a block device and its partitions (nvme0n1 → {"/", "/boot"}). */
    string[] mounts_of (string disk) {
        string[] res = {};
        foreach (var m in mounts ())
            if (m.dev.has_prefix ("/dev/" + disk) && !has (res, m.mnt))
                res += m.mnt;
        return res;
    }

    /* {warning, critical} °C for a CPU sensor ("/sys/class/hwmon/hwmon4/temp1"): 10 and
     * 2 degrees under the limit where the chip throttles, as it reports it: its critical
     * temperature (tempN_crit), else its maximum (tempN_max), else CPU_LIMIT. Many CPUs
     * run close to that limit under full load by design, so only that close is a warning.
     * A limit under 85 °C isn't where a CPU throttles (k10temp always reports 70) and is
     * skipped. */
    public int[] cpu_limits (string sensor) {
        double limit = CPU_LIMIT;
        foreach (var v in new double?[] {celsius (sensor + "_crit"), celsius (sensor + "_max")}) {
            if (v != null && v != 0 && 85 <= v <= 130) {
                limit = v;
                break;
            }
        }
        var l = (int) py_round (limit);
        return {l - 10, l - 2};
    }

    /* Intel: the package and the hottest core; AMD: the one CPU sensor. */
    Temp[] cpu_temps (HashTable<string, GenericArray<string>> hw) {
        Temp[] out_t = {};
        foreach (var d in dirs (hw, "coretemp")) {
            double? pkg = null, best = null;
            string pkg_sensor = "", best_sensor = "";
            var cores = 0;
            foreach (var lab in Gpu.glob (d + "/temp*_label")) {
                var sensor = lab.substring (0, lab.length - "_label".length);
                var v = celsius (sensor + "_input");
                if (v == null)
                    continue;
                if ((read_text (lab) ?? "").has_prefix ("Package")) {
                    pkg = v;
                    pkg_sensor = sensor;
                } else {
                    cores++;   // the hottest, and of two as hot the later name (max of (°C, sensor))
                    if (best == null || v > best || (v == best && strcmp (sensor, best_sensor) > 0)) {
                        best = v;
                        best_sensor = sensor;
                    }
                }
            }
            if (pkg != null)
                out_t += new Temp ("CPU package", (int) py_round (pkg), cpu_limits (pkg_sensor), "cpu");
            if (cores > 0)
                out_t += new Temp ("Hottest core", (int) py_round (best), cpu_limits (best_sensor), "cpu");
        }
        if (dirs (hw, "coretemp").length == 0) {
            string[] amd = dirs (hw, "k10temp");
            foreach (var d in dirs (hw, "zenpower"))
                amd += d;
            foreach (var d in amd) {
                var v = celsius (d + "/temp1_input");
                if (v != null)
                    out_t += new Temp ("CPU", (int) py_round (v), cpu_limits (d + "/temp1"), "cpu");
            }
        }
        return out_t;
    }

    /* The sensors this machine has. */
    public Temp[] temps () {
        var hw = hwmons ();
        var out_t = cpu_temps (hw);
        foreach (var d in dirs (hw, "nvme")) {
            var v = celsius (d + "/temp1_input");
            if (v == null)
                continue;
            var ctrl = Path.get_basename (Gpu.realpath (d + "/device"));          // nvme0
            string[] shown = {};
            foreach (var m in mounts_of (ctrl + "n1"))
                if (m != "/boot")
                    shown += m;
            var where = shown.length > 0 ? string.joinv (", ", shown) : ctrl;
            out_t += new Temp ("SSD " + where, (int) py_round (v), SSD_TEMP, "ssd");
        }
        double? ram = null;
        string[] mods = dirs (hw, "spd5118");
        foreach (var d in dirs (hw, "jc42"))
            mods += d;
        foreach (var d in mods) {
            var v = celsius (d + "/temp1_input");
            if (v != null && (ram == null || v > ram))
                ram = v;
        }
        if (ram != null)
            out_t += new Temp ("RAM", (int) py_round (ram), {85, 95}, "ram");
        foreach (var z in Gpu.glob (sys ("/sys/class/thermal/thermal_zone*"))) {
            if ((read_text (z + "/type") ?? "").has_prefix ("iwlwifi")) {
                var v = celsius (z + "/temp");
                if (v != null && v > 0)
                    out_t += new Temp ("Wi-Fi", (int) py_round (v), {80, 95}, "wifi");
            }
        }
        return out_t;
    }

    // ── GPU (drawer only) ──

    /* The graphics card's readings, as the drawer shows them: asleep (powered down) with
     * its name alone, error when its driver gave no reading. */
    public class GpuState : Gpu.Stats {
        public bool asleep;
        public string name;
        public bool error;
    }

    /* The graphics card's readings (a dedicated NVIDIA/AMD one first; gpu.vala), or null
     * without one. */
    public GpuState? gpu () {
        var cards = Gpu.cards ();
        Gpu.Card? card = null;
        foreach (var c in cards)
            if (c.vendor == "NVIDIA" || c.vendor == "AMD") {
                card = c;
                break;
            }
        if (card == null && cards.length > 0)
            card = cards[0];
        if (card == null)
            return null;
        Gpu.details (card);   // the retail name, where the driver tells it
        var g = new GpuState ();
        g.name = card.name.has_prefix ("GeForce ") ? card.name.substring ("GeForce ".length) : card.name;
        if (card.asleep) {
            g.asleep = true;
            return g;
        }
        var st = Gpu.stats (card);
        if (st == null || !st.any ()) {
            g.error = true;
            return g;
        }
        g.util = st.util;
        g.mem_used = st.mem_used;
        g.mem_total = st.mem_total;
        g.temp = st.temp;
        g.power = st.power;
        g.clock = st.clock;
        return g;
    }

    // ── Disks ──

    /* A filesystem: where, GiB used, GiB in all, % used. */
    public class Disk : Object {
        public string mount;
        public double used;
        public double total;
        public int pct;

        public Disk (string mount, double used, double total, int pct) {
            this.mount = mount;
            this.used = used;
            this.total = total;
            this.pct = pct;
        }
    }

    [CCode (cheader_filename = "sys/statvfs.h", cname = "struct statvfs", has_type_id = false)]
    extern struct StatVfs {
        ulong f_frsize;
        uint64 f_blocks;
        uint64 f_bavail;
    }

    [CCode (cheader_filename = "sys/statvfs.h", cname = "statvfs")]
    extern int statvfs (string path, out StatVfs buf);

    /* Real block devices, one per filesystem: the system's first, each by name. */
    public Disk[] disks () {
        var seen = new GenericSet<string> (str_hash, str_equal);
        var found = new GenericArray<Disk> ();
        foreach (var m in mounts ()) {
            if (!m.dev.has_prefix ("/dev/") || m.dev in seen || m.fstype == "squashfs" || m.fstype == "iso9660")
                continue;
            StatVfs s;
            if (statvfs (m.mnt, out s) != 0)
                continue;
            seen.add (m.dev);
            var total = (double) s.f_blocks * s.f_frsize / 1073741824.0;
            var used = total - (double) s.f_bavail * s.f_frsize / 1073741824.0;
            if (total > 0)
                found.add (new Disk (m.mnt.make_valid (), round_to (used, 1), round_to (total, 1),
                                     (int) py_round (100 * used / total)));
        }
        var sorted = found.data;
        Common.stable_sort<Disk> (sorted, (a, b) => {
            var sa = !has (SYSTEM_MOUNTS, a.mount), sb = !has (SYSTEM_MOUNTS, b.mount);
            return sa != sb ? (sa ? 1 : -1) : strcmp (a.mount, b.mount);
        });
        return sorted;
    }

    // ── Services ──

    int count_failed (string[] scope) {
        string[] argv = {"systemctl"};
        foreach (var s in scope)
            argv += s;
        argv += "show";
        argv += "--property=NFailedUnits";
        argv += "--value";
        var v = Common.cmd_out (argv).strip ();
        return Common.all_digits (v) ? int.parse (v) : -1;
    }

    /* A count that was told; -1, no answer, isn't "none": the one from before stays. */
    public int told_or (int told, int before) {
        return told >= 0 ? told : before;
    }

    /* {system, user} counts of failed systemd units; -1 when systemd didn't answer. */
    public int[] failed_units () {
        return {count_failed ({}), count_failed ({"--user"})};
    }

    /* Names of failed units, system ones first (user ones end in " (user)"). */
    public string[] failed_names (out bool known = null) {
        string[] names = {};
        known = true;
        foreach (var user in new bool[] {false, true}) {
            string[] argv = {"systemctl"};
            if (user)
                argv += "--user";
            foreach (var a in new string[] {"--failed", "--plain", "--no-legend"})
                argv += a;
            string text = "", err;
            try {
                if (Common.capture (argv, out text, out err) != 0 && !user)
                    known = false;
            } catch (Error e) {
                known = known && user;   // without a session there's none of yours to ask
                text = "";
            }
            foreach (var line in text.split ("\n")) {
                var w = words (line);
                if (w.length > 0)
                    names += w[0] + (user ? " (user)" : "");
            }
        }
        return names;
    }

    // ── Processes (drawer) ──

    /* What a group of processes of one name took since the previous sample. */
    public class Group : Object {
        public double cpu;     // %
        public int64 rss;      // bytes
        public int count;
    }

    /* Top processes by CPU since the previous sample, grouped by name. */
    public class Procs : Object {
        class Seen : Object {
            public string name;
            public int64 time;
            public int64 rss;
        }

        HashTable<int, Seen> prev = new HashTable<int, Seen> (direct_hash, direct_equal);
        int64 prev_total = 0;
        long page = Posix.sysconf (Posix._SC_PAGESIZE);

        public HashTable<string, Group> sample (int64 total_jiffies) {
            var cur = new HashTable<int, Seen> (direct_hash, direct_equal);
            try {
                var dir = Dir.open (sys ("/proc"));
                string? pid;
                while ((pid = dir.read_name ()) != null) {
                    if (!Common.all_digits (pid))
                        continue;
                    var stat = contents (sys ("/proc/%s/stat".printf (pid)));
                    var statm = contents (sys ("/proc/%s/statm".printf (pid)));
                    if (stat == null || statm == null)
                        continue;
                    var sm = words (statm);
                    var r = stat.last_index_of (")");
                    if (sm.length < 2 || r < 0 || stat.index_of ("(") < 0)
                        continue;
                    var name = stat.substring (stat.index_of ("(") + 1, r - stat.index_of ("(") - 1);
                    var fields = words (stat.substring (int.min (r + 2, stat.length)));
                    if (fields.length < 13)
                        continue;
                    var s = new Seen ();
                    s.name = name.make_valid ();   // the kernel cuts it at 15 bytes, also in the middle of a letter
                    s.time = int64.parse (fields[11], 10) + int64.parse (fields[12], 10);   // utime + stime
                    s.rss = int64.parse (sm[1], 10) * page;
                    cur[int.parse (pid)] = s;
                }
            } catch (FileError e) {
            }
            var groups = new HashTable<string, Group> (str_hash, str_equal);
            var dt = prev_total != 0 ? total_jiffies - prev_total : 0;
            cur.foreach ((pid, s) => {
                var g = groups[s.name];
                if (g == null) {
                    g = new Group ();
                    groups[s.name] = g;
                }
                var p = prev[pid];
                if (dt > 0 && p != null && p.name == s.name)
                    g.cpu += 100.0 * (s.time - p.time) / dt;
                g.rss += s.rss;
                g.count++;
            });
            prev = cur;
            prev_total = total_jiffies;
            return groups;
        }
    }

    // ── Overall verdict ──

    /* A problem: its level, and what it is. */
    public class Issue : Object {
        public string level;
        public string text;

        public Issue (string level, string text) {
            this.level = level;
            this.text = text;
        }
    }

    /* The problems, worst first. Empty means healthy. failed: {system, user} counts. */
    public Issue[] issues (Memory? mem = null, Temp[]? temp_list = null, Disk[]? disk_list = null,
                           int[]? failed = null, GpuState? gpu_st = null) {
        var out_i = new GenericArray<Issue> ();
        var cpu_done = false;
        Temp[] by_heat = temp_list != null ? temp_list : new Temp[0];
        Common.stable_sort<Temp> (by_heat, (a, b) => b.value - a.value);
        foreach (var t in by_heat) {
            var lv = level (t.value, t.limits);
            if (lv != "ok" && !(t.kind == "cpu" && cpu_done)) {   // one line for the CPU
                out_i.add (new Issue (lv, "%s at %d °C".printf (t.label, t.value)));
                cpu_done = cpu_done || t.kind == "cpu";
            }
        }
        if (gpu_st != null && !gpu_st.asleep && gpu_st.temp != null) {
            var lv = level (gpu_st.temp, GPU_TEMP);
            if (lv != "ok")
                out_i.add (new Issue (lv, "GPU at %s °C".printf (Common.fixed (gpu_st.temp, 0))));
        }
        if (mem != null) {
            var lv = level (mem.avail_pct, MEM_FREE, true);
            if (lv != "ok")
                out_i.add (new Issue (lv, "Only %s GiB of RAM left".printf (Common.fixed (mem.avail, 1))));
            lv = level (mem.swap_pct, SWAP_USED);
            if (mem.swap_total != 0 && lv != "ok")
                out_i.add (new Issue (lv, "Swap %d%% used".printf (mem.swap_pct)));
        }
        foreach (var d in disk_list ?? new Disk[0]) {
            if (has (SYSTEM_MOUNTS, d.mount)) {
                var lv = level (d.pct, DISK_USED);
                if (lv != "ok")
                    out_i.add (new Issue (lv, "%s is %d%% full (%s GiB free)".printf (d.mount, d.pct,
                                                                                    Common.fixed (d.total - d.used, 0))));
            }
        }
        var sysf = failed != null && failed.length > 0 ? failed[0] : 0;
        var userf = failed != null && failed.length > 1 ? failed[1] : 0;
        if (sysf != 0 || userf != 0) {
            var n = sysf + userf;
            out_i.add (new Issue ("warning", "%d failed service%s".printf (n, n != 1 ? "s" : "")));
        }
        var levels = LEVELS ();
        var sorted = out_i.data;
        Common.stable_sort<Issue> (sorted, (a, b) => levels[b.level] - levels[a.level]);
        return sorted;
    }

    public string worst (Issue[] issue_list) {
        return issue_list.length > 0 ? issue_list[0].level : "ok";
    }

    // ── Bar ──

    double now_s () {
        return (monotonic != null ? monotonic () : get_monotonic_time ()) / 1e6;
    }

    /* bard: show ({icon, text, class}) every 3 s; the class: ok, warning or critical. */
    public void run (Common.Show show, bool once = false) {
        var prev = cpu_times ();
        Thread.usleep (500000);
        int[] failed = {0, 0};
        var failed_at = -double.INFINITY;   // not asked yet (monotonic time starts at boot)
        while (true) {
            var cur = cpu_times ();
            var cpu = usage (prev, cur)["cpu"];
            prev = cur;
            if (now_s () - failed_at > 60) {
                var told = ask_failed != null ? ask_failed () : failed_units ();
                failed = {told_or (told[0], failed[0]), told_or (told[1], failed[1])};
                failed_at = now_s ();
            }
            var mem = memory ();
            var tl = temps ();
            int? cpu_t = null;
            foreach (var t in tl)
                if (t.kind == "cpu" && (cpu_t == null || t.value > cpu_t))
                    cpu_t = t.value;
            var lv = worst (issues (mem, tl, disks (), failed));
            var temp = cpu_t != null ? " · %d°".printf (cpu_t) : "";
            show ({lv == "ok" ? ICON : ICON_WARN, "%d%% · %sG%s".printf (cpu, Common.fixed (mem.used, 1), temp), lv});
            if (once)
                return;
            Thread.usleep (3000000);
        }
    }

#if HEALTH_MAIN
    int main (string[] args) {
        Common.command (args, DOC);
        run ((view) => Common.print_view (view), true);
        return 0;
    }
#endif
}
