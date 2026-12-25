/* tools/sysinfo.vala: this computer and the desktop on it, read
 * from /proc, /sys and /etc: what Settings → About and `hyppuccin fetch` show. Nothing
 * here needs GTK, and nothing waits long: a program it asks (hyprctl, pacman, the
 * shell) gets 3 s. A fact that can't be read comes back empty, and is left out.
 *
 * The bar's scripts it reads through (gpu's PCI names, battery's readings) are built
 * in: desktop/gpu.vala and desktop/battery.vala. */
namespace Sysinfo {
    public string ROOT () {
        return Common.root ();
    }

    /* The tests' seam: a folder that stands in for / when reading /proc, /sys and pacman's
     * database (null: the real ones). */
    public string? FS_ROOT;

    string sys (string path) {
        return (FS_ROOT ?? "") + path;
    }

    [CCode (cname = "_SC_NPROCESSORS_ONLN", cheader_filename = "unistd.h")]
    extern const int SC_NPROCESSORS_ONLN;

    /* The logical processors the system has. */
    public int cpu_count () {
        return (int) Posix.sysconf (SC_NPROCESSORS_ONLN);
    }

    /* "16 threads". */
    public string threads (int n = cpu_count ()) {
        return n == 1 ? "1 thread" : @"$n threads";
    }

    /* A small system file's text, "" if it can't be read. */
    public string read_text (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return "";
        }
        return text.validate () ? text : text.make_valid ();
    }

    /* The first line a program prints, "" if it isn't there, fails or takes too long
     * (hyprctl outside Hyprland says why on stdout, and exits 1). */
    string first_line (string[] cmd) {
        string text, err;
        try {
            if (Common.capture (cmd, out text, out err, 3) != 0)
                return "";
        } catch (Error e) {
            return "";
        }
        var lines = text.strip ().split ("\n");
        return lines.length > 0 ? lines[0] : "";
    }

    Regex re (string pattern, RegexCompileFlags flags = 0) {
        try {
            return new Regex (pattern, flags);
        } catch (RegexError e) {
            assert_not_reached ();
        }
    }

    // ── the desktop ──────────────────────────────────────────

    /* hyppuccin's version (VERSION: 2.3, 2.292 …). */
    public string version () {
        return read_text (ROOT () + "/VERSION").strip ();
    }

    public string os_name () {
        MatchInfo m;
        var text = read_text ("/etc/os-release");   // kept: the match points into it
        if (re ("^PRETTY_NAME=\"?([^\"\n]+)", RegexCompileFlags.MULTILINE).match (text, 0, out m))
            return m.fetch (1);
        return "Linux";
    }

    public string kernel () {
        var u = Posix.utsname ();
        return u.release;
    }

    /* "Hyprland 0.57.2" while it runs, else "". */
    public string hyprland () {
        var line = first_line ({"hyprctl", "version"});
        if (line.has_suffix ("."))
            line = line.substring (0, line.length - 1);
        var at = line.index_of (" built");
        return at >= 0 ? line.substring (0, at) : line;
    }

    /* This user: their passwd entry, full name ("" without one) and ~/.face. A user with
     * no entry (a container's) has their number for a name, and the rest empty. */
    public class Account : Object {
        public string pw_name;
        public uint pw_uid;
        public uint pw_gid;
        public string pw_gecos;
        public string pw_dir;
        public string pw_shell;
        public string full_name;
        public string face;
    }

    public Account account () {
        unowned Posix.Passwd? pw = Posix.getpwuid (Posix.getuid ());
        var a = new Account ();
        if (pw == null) {
            a.pw_uid = (uint) Posix.getuid ();
            a.pw_gid = (uint) Posix.getgid ();
            a.pw_name = a.pw_uid.to_string ();
            a.pw_gecos = a.pw_dir = a.pw_shell = a.full_name = a.face = "";
            return a;
        }
        a.pw_name = pw.pw_name;
        a.pw_uid = (uint) pw.pw_uid;
        a.pw_gid = (uint) pw.pw_gid;
        a.pw_gecos = pw.pw_gecos ?? "";
        a.pw_dir = pw.pw_dir;
        a.pw_shell = pw.pw_shell;
        a.full_name = full_name (a.pw_gecos);
        a.face = Path.build_filename (a.pw_dir, ".face");
        return a;
    }

    /* The login shell and its version: "fish 4.9.3". */
    public string shell () {
        var path = account ().pw_shell;
        var name = path == "" || path.has_suffix ("/") ? "" : Path.get_basename (path);
        if (!(name == "fish" || name == "bash" || name == "zsh"))
            return name;
        MatchInfo m;
        var said = first_line ({path, "--version"});
        if (re ("(\\d+\\.\\d+(?:\\.\\d+)?)").match (said, 0, out m))
            return @"$name $(m.fetch (1))";
        return name;
    }

    /* How long since boot: "12 min", "3 h 12 min", "2 days 3 h". */
    public string uptime () {
        var words = read_text (sys ("/proc/uptime")).split_set (" \t\n");
        double f = 0;
        if (words.length == 0 || !double.try_parse (words[0], out f))
            return "";
        var s = (int64) f;
        var d = s / 86400, h = s % 86400 / 3600, m = s % 3600 / 60;
        if (d != 0)
            return "%lld day%s %lld h".printf (d, d != 1 ? "s" : "", h);
        return h != 0 ? "%lld h %lld min".printf (h, m) : "%lld min".printf (m);
    }

    /* {installed packages, those from the AUR}, or null without pacman. */
    public int[]? packages () {
        int n = 0;
        try {
            var dir = Dir.open (sys ("/var/lib/pacman/local"));
            string? name;
            while ((name = dir.read_name ()) != null)
                if (FileUtils.test (Path.build_filename (sys ("/var/lib/pacman/local"), name), FileTest.IS_DIR))
                    n++;
        } catch (FileError e) {
            return null;
        }
        var aur = 0;
        foreach (var w in Common.cmd_out ({"pacman", "-Qmq"}, 3).split_set (" \t\n\r\f\v"))
            if (w != "")
                aur++;
        return {n, aur};
    }

    // ── the hardware ─────────────────────────────────────────

    /* The name in a passwd line's comment field: what comes before its first comma. */
    public string full_name (string gecos) {
        var comma = gecos.index_of_char (',');
        return (comma < 0 ? gecos : gecos.substring (0, comma)).strip ();
    }

    /* The maker and model, "" when the firmware doesn't say. */
    public string device () {
        string[] said = {};
        foreach (var k in new string[] {"sys_vendor", "product_name"}) {
            string text;
            try {
                FileUtils.get_contents (sys (@"/sys/class/dmi/id/$k"), out text);
            } catch (FileError e) {
                continue;
            }
            var x = text.strip ();
            if (x != "" && !x.contains ("O.E.M") && !x.contains ("System Product"))
                said += x;
        }
        return string.joinv (" ", said);
    }

    /* The processor's name without the trademarks and the clock: "Intel Core i7-1165G7". */
    public string processor () {
        MatchInfo m;
        var text = read_text (sys ("/proc/cpuinfo"));
        if (!re ("^model name\\s*:\\s*(.+)$", RegexCompileFlags.MULTILINE).match (text, 0, out m))
            return "";
        return Common.cpu_name (m.fetch (1));
    }

    public class GpuInfo : Object {
        public string name;
        public string driver;
    }

    /* Every display controller: its name and driver. */
    public GpuInfo[] gpus () {
        GpuInfo[] out_gpus = {};
        string[] devs = {};
        try {
            var dir = Dir.open (sys ("/sys/bus/pci/devices"));
            string? name;
            while ((name = dir.read_name ()) != null)
                devs += name;
        } catch (FileError e) {
            return out_gpus;
        }
        devs = Common.sorted (devs);
        foreach (var name in devs) {
            var dev = sys ("/sys/bus/pci/devices/") + name;
            string cls, vendor, ident;
            try {
                FileUtils.get_contents (dev + "/class", out cls);
                if (!cls.has_prefix ("0x03"))
                    continue;
                FileUtils.get_contents (dev + "/vendor", out vendor);
                FileUtils.get_contents (dev + "/device", out ident);
            } catch (FileError e) {
                continue;
            }
            vendor = tail (vendor.strip (), 2);
            ident = tail (ident.strip (), 2);
            var driver = "no driver";
            if (FileUtils.test (dev + "/driver", FileTest.EXISTS)) {
                try {
                    driver = Path.get_basename (FileUtils.read_link (dev + "/driver"));
                } catch (FileError e) {
                    continue;
                }
            }
            MatchInfo m;
            if (driver == "nvidia") {
                var text = read_text (sys ("/proc/driver/nvidia/version"));
                if (re ("\\s(\\d+\\.\\d+(?:\\.\\d+)?)\\s").match (text, 0, out m))
                    driver += " " + m.fetch (1);
            }
            var g = new GpuInfo ();
            g.name = string.joinv (" ", Gpu.pci_name (vendor, ident));
            g.driver = driver;
            out_gpus += g;
        }
        return out_gpus;
    }

    string tail (string s, int from) {
        return s.length > from ? s.substring (from) : "";
    }

    /* n with so many decimals and a point, whatever the locale (Settings sets one). */
    string fixed (double n, int digits) {
        var buf = new char[double.DTOSTR_BUF_SIZE];
        return n.format (buf, "%." + digits.to_string () + "f");
    }

    public string gib (double n) {
        return fixed (n / Math.pow (1024, 3), 1) + " GiB";
    }

    public string human_bytes (double n) {
        foreach (var unit in new string[] {"B", "kB", "MB", "GB", "TB"}) {
            if (n < 1000)
                return (n >= 100 || unit == "B" ? fixed (n, 0) : fixed (n, 1)) + " " + unit;
            n /= 1000;
        }
        return fixed (n, 1) + " PB";
    }

    /* {total, in use, swap} in bytes, or null. */
    public int64[]? memory () {
        var info = new HashTable<string, int64?> (str_hash, str_equal);
        string text;
        try {
            FileUtils.get_contents (sys ("/proc/meminfo"), out text);
        } catch (FileError e) {
            return null;
        }
        foreach (var line in text.split ("\n")) {
            if (line == "")
                continue;
            var at = line.index_of (":");
            if (at < 0)
                return null;
            var words = line.substring (at + 1).split_set (" \t");
            string? first = null;
            foreach (var w in words)
                if (w != "") {
                    first = w;
                    break;
                }
            int64 v = 0;
            if (first == null || !int64.try_parse (first, out v))
                return null;
            info[line.substring (0, at)] = v * 1024;
        }
        var total = info["MemTotal"] ?? 0;
        return {total, total - (info["MemAvailable"] ?? 0), info["SwapTotal"] ?? 0};
    }

    /* The whole disks a block device is on: "/dev/nvme0n1p2" → {"nvme0n1"}, and through
     * device mapper (LUKS, LVM): "/dev/mapper/root" → the disks under it. */
    public string[] disks_of (string dev) {
        var real = Posix.realpath (dev) ?? dev;
        var name = Path.get_basename (real);   // /dev/mapper/root → dm-0
        var node = sys ("/sys/class/block/") + name;
        string[] under = {};
        try {   // a partition has no slaves/
            var dir = Dir.open (node + "/slaves");
            string? u;
            while ((u = dir.read_name ()) != null)
                under += u;
        } catch (FileError e) {
        }
        if (under.length > 0) {
            string[] all = {};
            foreach (var u in under)
                foreach (var d in disks_of ("/dev/" + u))
                    if (!(d in all))
                        all += d;
            return all;
        }
        if (FileUtils.test (node + "/partition", FileTest.EXISTS)) {
            var resolved = Posix.realpath (node) ?? node;
            return {Path.get_basename (Path.get_dirname (resolved))};   // …/nvme0n1/nvme0n1p2 → nvme0n1
        }
        return FileUtils.test (node, FileTest.EXISTS) ? new string[] {name} : new string[] {};
    }

    public class DiskInfo : Object {
        public string model;
        public string size;
        public string use;
    }

    /* The built-in drives (no card readers or USB sticks): one for each mount, so each
     * fits on one line (DESIGN.md → Words): model, size, one mount's use. */
    public DiskInfo[] disks () {
        string mounts;   // its bytes as they are: a folder's name may not be UTF-8
        try {
            FileUtils.get_contents (sys ("/proc/self/mounts"), out mounts);
        } catch (FileError e) {
            mounts = "";
        }
        string[] srcs = {}, mnts = {};   // first mount point of each partition (btrfs subvolumes share one)
        foreach (var line in mounts.split ("\n")) {
            string[] f = {};
            foreach (var w in line.split_set (" \t"))
                if (w != "")
                    f += w;
            if (f.length < 2)
                continue;
            var src = f[0];
            var mnt = f[1].compress ();   // the kernel writes a space as \040
            if (src.has_prefix ("/dev/") && !(mnt in mnts) && !(src in srcs)) {
                srcs += src;
                mnts += mnt;
            }
        }
        var on = new HashTable<string, string> (str_hash, str_equal);   // src → its disks, \n-joined
        foreach (var src in srcs)
            on[src] = "\n" + string.joinv ("\n", disks_of (src)) + "\n";
        DiskInfo[] out_disks = {};
        string[] blocks = {};
        try {
            var dir = Dir.open (sys ("/sys/block"));
            string? name;
            while ((name = dir.read_name ()) != null)
                blocks += name;
        } catch (FileError e) {
            return out_disks;
        }
        blocks = Common.sorted (blocks);
        foreach (var name in blocks) {
            var blk = sys ("/sys/block/") + name;
            string model, kind;
            int64 size;
            try {
                string text;
                if (!FileUtils.test (blk + "/device", FileTest.EXISTS))
                    continue;
                FileUtils.get_contents (blk + "/removable", out text);
                if (text.strip () == "1")
                    continue;
                FileUtils.get_contents (blk + "/size", out text);
                if (!int64.try_parse (text.strip (), out size))
                    continue;
                size *= 512;
                if (size == 0)
                    continue;
                model = name;
                if (FileUtils.test (blk + "/device/model", FileTest.EXISTS)) {
                    FileUtils.get_contents (blk + "/device/model", out text);
                    model = text.strip ();
                }
                FileUtils.get_contents (blk + "/queue/rotational", out text);
                kind = text.strip () == "0" ? "SSD" : "HDD";
            } catch (FileError e) {
                continue;
            }
            string[] used = {};
            for (var i = 0; i < srcs.length; i++) {
                if (!on[srcs[i]].contains ("\n" + name + "\n"))
                    continue;
                Posix.statvfs st;
                if (Posix.statvfs_exec (mnts[i], out st) != 0)
                    continue;
                var total = (uint64) st.f_blocks * st.f_frsize;
                var free = (uint64) st.f_bavail * st.f_frsize;
                used += "%s: %s of %s used".printf (mnts[i].make_valid (), human_bytes (total - free), human_bytes (total));
            }
            if (used.length == 0)
                used = {"Not mounted"};
            foreach (var u in used) {
                var d = new DiskInfo ();
                d.model = model;
                d.size = "%s %s".printf (human_bytes (size), kind);
                d.use = u;
                out_disks += d;
            }
        }
        return out_disks;
    }

    /* "83% · on battery", "100% · plugged in · full", as the battery drawer says it;
     * "" without a battery. */
    public string battery () {
        var st = Battery.state ();
        if (st == null)
            return "";
        var sub = Battery.look (st)[3];
        return "%d%% · %s%s".printf (st.cap, Common.lower (sub.substring (0, 1)), sub.substring (1));
    }
}
