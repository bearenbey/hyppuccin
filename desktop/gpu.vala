/* Graphics cards: which there are (NVIDIA, AMD, Intel), what they are,
 * and how they're doing, for Settings → Graphics and the health drawer.
 *
 *   gpu      print every card, its details and its readings
 *
 * Everything comes from sysfs, except NVIDIA's readings (nvidia-smi). A card that's
 * powered down (a laptop's dedicated GPU while unused) is never woken to be read:
 * nvidia-smi would wake it. */
namespace Gpu {
    public const string DOC = """
gpu prints the graphics cards, as Settings → Graphics and the health drawer show them.

  gpu           print every card, its details and its readings
  gpu --help    this text

A card that's asleep (a laptop's second one, while unused) is never woken to be read.
""";

    /* The tests' seam: a folder that stands in for / when reading /sys, /proc and
     * hwdata's pci.ids (null: the real ones). */
    public string? FS_ROOT;

    HashTable<string, string>? vendors_table = null;
    Mutex vendors_lock;

    /* VENDORS["0x10de"] = "NVIDIA", "0x1002" AMD, "0x8086" Intel (one table, made once) */
    public HashTable<string, string> VENDORS () {
        vendors_lock.lock ();
        if (vendors_table == null) {
            vendors_table = new HashTable<string, string> (str_hash, str_equal);
            vendors_table["0x10de"] = "NVIDIA";
            vendors_table["0x1002"] = "AMD";
            vendors_table["0x8086"] = "Intel";
        }
        vendors_lock.unlock ();
        return vendors_table;
    }

    /* One graphics card (cards ()). */
    public class Card : Object {
        public string pci;          // 0000:03:00.0
        public string vendor;       // NVIDIA, AMD, Intel or Other
        public string name;
        public string driver;       // "" without one
        public bool desktop;        // drives a screen that's on
        public bool asleep;         // powered down
        public string path;         // its folder in /sys

        public Card copy () {
            var c = new Card ();
            c.pci = pci;
            c.vendor = vendor;
            c.name = name;
            c.driver = driver;
            c.desktop = desktop;
            c.asleep = asleep;
            c.path = path;
            return c;
        }
    }

    /* A line of details (): what, and its value. */
    public class Detail : Object {
        public string label;
        public string value;

        public Detail (string label, string value) {
            this.label = label;
            this.value = value;
        }
    }

    /* How a card is doing now (stats ()): each null when this card doesn't tell. */
    public class Stats : Object {
        public double? util;        // %
        public double? mem_used;    // MiB
        public double? mem_total;   // MiB
        public double? temp;        // °C
        public double? power;       // W
        public double? clock;       // MHz

        /* The readings' names, in the order they're shown. */
        public string[] names () {
            return {"util", "mem_used", "mem_total", "temp", "power", "clock"};
        }

        public new double? get (string name) {
            switch (name) {
            case "util": return util;
            case "mem_used": return mem_used;
            case "mem_total": return mem_total;
            case "temp": return temp;
            case "power": return power;
            case "clock": return clock;
            default: return null;
            }
        }

        /* Whether any reading came (not all null). */
        public bool any () {
            foreach (var n in names ())
                if (get (n) != null)
                    return true;
            return false;
        }
    }

    // ── Small helpers for files and numbers (health.vala's too) ──

    string sys (string path) {
        return (FS_ROOT ?? "") + path;
    }

    /* A small file's stripped contents, or null. */
    string? read_text (string path) {
        return Common.read (path);
    }

    /* The text's number, or null when not all of it is one. */
    internal double? num (string? s) {
        if (s == null)
            return null;
        var t = s.strip ();
        if (t == "")
            return null;
        double v;
        if (!double.try_parse (t, out v))
            return null;
        return v;
    }

    /* The paths that match a pattern (* and [0-9]), A to Z. */
    internal string[] glob (string pattern) {
        var g = Posix.Glob ();
        if (g.glob (pattern) != 0)
            return {};
        string[] out_paths = {};
        foreach (var p in g.pathv)
            out_paths += p;
        return out_paths;
    }

    /* The path with every link followed. */
    internal string realpath (string path) {
        return Posix.realpath (path) ?? path;
    }

    string remove_prefix (string s, string prefix) {
        return s.has_prefix (prefix) ? s.substring (prefix.length) : s;
    }

    // ── What the cards are ──

    HashTable<string, string>? names_known = null;   // names don't change while the system runs
    Mutex names_lock;

    /* {short vendor, product} for PCI ids like "1002", "747e": {"AMD", "Radeon RX 7700 XT
     * / 7800 XT"}, from hwdata's pci.ids. Reading it (and /sys) never wakes a sleeping GPU,
     * unlike nvidia-smi or lspci. */
    public string[] pci_name (string vendor, string device) {
        var key = vendor + " " + device;
        names_lock.lock ();
        if (names_known == null)
            names_known = new HashTable<string, string> (str_hash, str_equal);
        string? known = names_known[key];   // a copy, read under the lock
        names_lock.unlock ();
        if (known != null)
            return known.split ("\n", 2);
        string? vname = null, dname = null;
        var f = FileStream.open (sys ("/usr/share/hwdata/pci.ids"), "r");
        if (f != null) {
            string? line;
            while ((line = f.read_line ()) != null) {
                line = line.make_valid ();
                if (line.has_prefix (vendor + "  ")) {
                    vname = line.substring (vendor.length + 2).strip ();
                } else if (vname != null && line.has_prefix ("\t" + device + "  ")) {
                    dname = line.strip ().substring (device.length + 2);
                    break;
                } else if (vname != null && !line.has_prefix ("\t") && !line.has_prefix ("#")) {
                    break;       // past this vendor's devices
                }
            }
        }
        var maker = vname != null && vname != "" ? vname : vendor;   // "" when its file couldn't be read
        var corp = maker.index_of (" Corporation");
        var vshort = (corp < 0 ? maker : maker.substring (0, corp)).replace ("Advanced Micro Devices, Inc.", "AMD");
        try {
            vshort = new Regex ("\\s*\\[.*\\]$").replace (vshort, -1, 0, "");   // "AMD [AMD/ATI]" → "AMD"
            MatchInfo m;   // "Navi 32 [Radeon RX 7800 XT]" → the product
            if (dname != null && dname != "") {
                if (new Regex ("\\[(.+)\\]").match (dname, 0, out m))
                    dname = m.fetch (1);
            }
        } catch (RegexError e) {
        }
        var product = dname != null && dname != "" ? dname : device;
        names_lock.lock ();
        names_known[key] = vshort + "\n" + product;
        names_lock.unlock ();
        return {vshort, product};
    }

    /* The PCI devices driving a screen that's on (Hyprland's monitors). */
    GenericSet<string> desktop_cards () {
        var on = new GenericSet<string> (str_hash, str_equal);
        var parser = new Json.Parser ();
        try {
            var text = Common.cmd_out ({"hyprctl", "monitors", "-j"});
            parser.load_from_data (text != "" ? text : "[]");
            var root = parser.get_root ();
            if (root != null && root.get_node_type () == Json.NodeType.ARRAY)
                foreach (var m in root.get_array ().get_elements ())
                    if (m.get_node_type () == Json.NodeType.OBJECT && m.get_object ().has_member ("name"))
                        on.add (m.get_object ().get_string_member ("name") ?? "");
        } catch (Error e) {
        }
        var out_set = new GenericSet<string> (str_hash, str_equal);
        foreach (var conn in glob (sys ("/sys/class/drm/card[0-9]*-*"))) {
            var parts = Path.get_basename (conn).split ("-", 2);
            if (parts.length == 2 && on.contains (parts[1]))   // connector → card → PCI
                out_set.add (Path.get_basename (realpath (conn + "/device/device")));
        }
        return out_set;
    }

    /* Every graphics card, the desktop's first. */
    public Card[] cards () {
        var desktop = desktop_cards ();
        var vendors = VENDORS ();
        Card[] found = {};
        foreach (var dev in glob (sys ("/sys/bus/pci/devices/*"))) {
            if (!(read_text (dev + "/class") ?? "").has_prefix ("0x03"))   // 0x03xxxx: display controllers
                continue;
            var c = new Card ();
            c.pci = Path.get_basename (dev);
            var vendor = read_text (dev + "/vendor") ?? "";
            c.driver = FileUtils.test (dev + "/driver", FileTest.EXISTS)
                       ? Path.get_basename (realpath (dev + "/driver")) : "";
            c.name = pci_name (remove_prefix (vendor, "0x"), remove_prefix (read_text (dev + "/device") ?? "", "0x"))[1];
            c.vendor = vendors[vendor] ?? "Other";
            c.desktop = c.pci in desktop;
            c.asleep = read_text (dev + "/power/runtime_status") == "suspended";
            c.path = dev;
            found += c;
        }
        Card[] sorted = {};   // the desktop's first, each part in its order
        foreach (var c in found)
            if (c.desktop)
                sorted += c;
        foreach (var c in found)
            if (!c.desktop)
                sorted += c;
        return sorted;
    }

    /* nvidia-smi --query-gpu for the first NVIDIA card: field → value; a field it
     * doesn't tell isn't there. */
    HashTable<string, string> nvidia (string[] fields) {
        var out_t = new HashTable<string, string> (str_hash, str_equal);
        var line = Common.cmd_out ({"nvidia-smi", "--query-gpu=" + string.joinv (",", fields),
                                    "--format=csv,noheader,nounits"}).strip ();
        if (line == "")
            return out_t;
        var values = line.split ("\n")[0].split (",");
        if (values.length != fields.length)
            return out_t;
        for (var i = 0; i < fields.length; i++) {
            var v = values[i].strip ();
            if (v != "[N/A]" && v != "N/A" && v != "[Not Supported]")
                out_t[fields[i]] = v;
        }
        return out_t;
    }

    /* A hwmon reading of the card (temp1_input, power1_average …), or null. */
    int64? hwmon (Card card, string name) {
        foreach (var path in glob (card.path + "/hwmon/hwmon*/" + name))
            return Common.read_int (path);
        return null;
    }

    string? mesa () {
        var v = Common.cmd_out ({"pacman", "-Q", "mesa"}).split_set (" \t\n");
        string[] words = {};
        foreach (var w in v)
            if (w != "")
                words += w;
        if (words.length != 2)
            return null;
        var parts = words[1].split (":");
        return parts[parts.length - 1].split ("-")[0];
    }

    class Known : Object {
        public string name;
        public Detail[] info;
    }

    HashTable<string, Known>? known = null;   // (pci, asleep) → (name, details): what a card is doesn't change meanwhile
    Mutex known_lock;

    /* What the card is, for the parts this vendor's driver tells. Sets card.name to the
     * retail name where the driver knows it. */
    public Detail[] details (Card card) {
        var key = card.pci + (card.asleep ? " asleep" : "");
        known_lock.lock ();
        if (known == null)
            known = new HashTable<string, Known> (str_hash, str_equal);
        Known? k = known[key];
        known_lock.unlock ();
        if (k == null) {
            k = new Known ();
            var copy = card.copy ();
            bool whole;
            k.info = details_of (copy, out whole);
            k.name = copy.name;
            if (whole) {   // else asked again next time
                known_lock.lock ();
                known[key] = k;
                known_lock.unlock ();
            }
        }
        card.name = k.name;
        return k.info;
    }

    Detail[] details_of (Card card, out bool whole) {
        whole = true;
        Detail[] out_d = {};
        if (card.vendor == "NVIDIA" && card.driver == "nvidia") {
            out_d += new Detail ("Driver", ("NVIDIA " + (read_text (sys ("/sys/module/nvidia/version")) ?? "")).strip ());
            if (!card.asleep) {
                var n = nvidia ({"name", "memory.total", "vbios_version"});
                whole = n["name"] != null && n["name"] != "";   // a card that's waking may not answer in time
                if (n["name"] != null && n["name"] != "")
                    card.name = remove_prefix (n["name"], "NVIDIA ");
                var mem = num (n["memory.total"]);
                if (mem != null && mem != 0)
                    out_d += new Detail ("Video memory", Common.fixed (mem / 1024, 0) + " GiB");
                if (n["vbios_version"] != null && n["vbios_version"] != "")
                    out_d += new Detail ("VBIOS", n["vbios_version"]);
            }
            var modeset = read_text (sys ("/sys/module/nvidia_drm/parameters/modeset"));
            out_d += new Detail ("Kernel modesetting", modeset == "Y" ? "On" : "Off: Hyprland needs nvidia_drm.modeset=1");
        } else if (card.driver in (new string[] {"amdgpu", "i915", "xe", "radeon", "nouveau"})) {
            var m = mesa ();
            var uts = Posix.utsname ();
            out_d += new Detail ("Driver", "%s (kernel %s)".printf (card.driver, uts.release.split ("-")[0])
                                 + (m != null && m != "" ? ", Mesa " + m : ""));
            var vram = Common.read_int (card.path + "/mem_info_vram_total");
            if (vram != null && vram != 0)
                out_d += new Detail ("Video memory", Common.fixed (vram / 1073741824.0, 0) + " GiB");
            var vbios = read_text (card.path + "/vbios_version");
            if (vbios != null && vbios != "")
                out_d += new Detail ("VBIOS", vbios);
        } else {
            out_d += new Detail ("Driver", card.driver != "" ? card.driver : "None loaded");
        }
        // what the slot supports (the current speed drops while idle, to save power)
        var speed = read_text (card.path + "/max_link_speed");
        var width = read_text (card.path + "/max_link_width");
        string? gen = null;
        if (speed != null && speed != "") {
            var words = speed.split_set (" \t\n");
            switch (words[0]) {
            case "2.5": gen = "1.0"; break;
            case "5.0": gen = "2.0"; break;
            case "8.0": gen = "3.0"; break;
            case "16.0": gen = "4.0"; break;
            case "32.0": gen = "5.0"; break;
            case "64.0": gen = "6.0"; break;
            }
        }
        if (speed != null && speed != "" && width != null && width != "" && gen != null)
            out_d += new Detail ("PCIe", "%s ×%s".printf (gen, width));
        out_d += new Detail ("PCI address", remove_prefix (card.pci, "0000:"));
        return out_d;
    }

    /* How it's doing now; null while it's asleep. */
    public Stats? stats (Card card) {
        if (card.asleep)
            return null;
        var s = new Stats ();
        if (card.driver == "nvidia") {
            var n = nvidia ({"utilization.gpu", "memory.used", "memory.total", "temperature.gpu", "power.draw",
                             "clocks.gr"});
            s.util = num (n["utilization.gpu"]);
            s.mem_used = num (n["memory.used"]);
            s.mem_total = num (n["memory.total"]);
            s.temp = num (n["temperature.gpu"]);
            s.power = num (n["power.draw"]);
            s.clock = num (n["clocks.gr"]);
            return s;
        }
        var p = card.path;
        var used = Common.read_int (p + "/mem_info_vram_used");
        var total = Common.read_int (p + "/mem_info_vram_total");
        var temp = hwmon (card, "temp1_input");
        var power = hwmon (card, "power1_average");
        if (power == null || power == 0)
            power = hwmon (card, "power1_input");
        double? clock = null;
        foreach (var line in (read_text (p + "/pp_dpm_sclk") ?? "").split ("\n")) {   // AMD: "1: 2100Mhz *" is the current one
            if (line.chomp ().has_suffix ("*")) {
                var parts = line.split (":", 2);
                if (parts.length < 2)
                    continue;
                var digits = new StringBuilder ();
                for (var i = 0; i < parts[1].length; i++)
                    if (parts[1][i].isdigit ())
                        digits.append_c (parts[1][i]);
                clock = num (digits.str);
            }
        }
        var drm = glob (p + "/drm/card[0-9]*");
        if (clock == null && drm.length > 0)                          // Intel i915
            clock = num (read_text (drm[0] + "/gt_cur_freq_mhz"));
        s.util = num (read_text (p + "/gpu_busy_percent"));
        s.mem_used = used != null ? (double?) (used / 1048576.0) : null;
        s.mem_total = total != null && total != 0 ? (double?) (total / 1048576.0) : null;
        s.temp = temp != null ? (double?) (temp / 1000.0) : null;
        s.power = power != null ? (double?) (power / 1e6) : null;
        s.clock = clock;
        return s;
    }

#if GPU_MAIN
    /* bin/gpu: every card, its details and its readings (it takes only --help). */
    int main (string[] args) {
        Common.command (args, DOC);
        foreach (var c in cards ()) {
            var info = details (c);   // may refine the name (nvidia-smi's is the retail one)
            print ("%s %s  (%s%s%s)\n", c.vendor, c.name, c.driver != "" ? c.driver : "no driver",
                   c.desktop ? ", runs the desktop" : "", c.asleep ? ", asleep" : "");
            foreach (var d in info)
                print ("  %-20s %s\n", d.label, d.value);
            var s = stats (c);
            if (s != null)
                foreach (var n in s.names ()) {
                    var v = s.get (n);
                    print ("  %-20s %s\n", n, v != null ? Common.float_repr (v) : "—");
                }
        }
        return 0;
    }
#endif
}
