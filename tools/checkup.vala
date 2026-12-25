/* tools/checkup.vala — bin/checkup checks how this computer and its system are
 * doing. Settings → System → Health check calls everything (), needs_look (), summary ()
 * and scrub_unit (). It reads, and changes nothing. */
namespace Checkup {
    const string HELP = """checkup says how this computer and its system are doing.

  checkup           check it all, and say what needs a look
  checkup --help    this text

It reads the drives' own health reports, through udisks2. It sees how full each
filesystem is, and when btrfs last verified it with a scrub. It lists the services
that failed, and from the system log, the crashes of the last 7 days, and the
hardware errors and errors logged this boot. It counts the updates the bar found,
the packages nothing needs, the config files pacman left to merge and the firmware
updates (fwupd). And it reads the battery's health. It needs no password, and
changes nothing.

In a pipe, each check is one line: ok, info, warning, critical or needs, then what
it checked and the result. The exit status is 1 when something needs a look (a
warning or a critical one). Settings → System → Health check shows the same.""";

    public const string[] GROUPS = {"Drives", "Filesystems", "System", "Software", "Battery"};
    // One meaning, one glyph (DESIGN.md → Icons): a drive as About's Storage, a program in
    // the background as Neovim's server, a package as the updates drawer's, a file as Home
    // cleanup's, updates (firmware's too) as the bar's; the hardware is a circuit board
    public const string DRIVE = "\xf3\xb0\x8b\x8a";        // U+F02CA
    public const string FILESYSTEM = "\xf3\xb0\x86\xbc";   // U+F01BC
    public const string SERVICES = "\xf3\xb0\xa3\x96";     // U+F08D6
    public const string CRASH = "\xf3\xb0\x83\xa4";        // U+F00E4
    public const string BOARD = "\xf3\xb0\x9a\x97";        // U+F0697
    public const string LOG_ICON = "\xf3\xb0\x89\xb9";     // U+F0279
    public const string UPDATES = "\xf3\xb0\x9a\xb0";      // U+F06B0: Updates.ICON
    public const string PACKAGE = "\xf3\xb0\x8f\x93";      // U+F03D3
    public const string FILE = "\xf3\xb0\x88\x94";         // U+F0214
    public const string BATTERY = "\xf3\xb1\x88\x8f";      // U+F120F
    // What to do (DESIGN.md → Words: what happened, and what to do)
    public const string BACK_UP = "Back up what's on it";
    public const string REPLACE = "Back up what's on it, then replace it";
    public const string AGAIN = "check again in a minute";
    // The levels: a fact without a verdict is info; warning and critical are the health
    // drawer's (Health.LEVELS), and need a look
    public const string[] LOOK = {"warning", "critical"};

    public const string UDISKS = "org.freedesktop.UDisks2";
    public const string UDISKS_SERVICE = "/usr/share/dbus-1/system-services/org.freedesktop.UDisks2.service";
    public const string DRIVE_IF = UDISKS + ".Drive";
    public const string NVME_IF = UDISKS + ".NVMe.Controller";
    public const string ATA_IF = UDISKS + ".Drive.Ata";
    public const string BLOCK_IF = UDISKS + ".Block";
    public const string FS_IF = UDISKS + ".Filesystem";
    // An NVMe drive's critical warnings (udisks2's names), in words
    const string[] NVME_WARNINGS = {"spare", "No spare space", "temperature", "Too hot", "degraded", "Unreliable",
                                    "readonly", "Read-only", "volatile_mem", "Backup memory failed",
                                    "pmr_readonly", "Read-only"};
    public const int WORN = 90;             // % of an SSD's rated life used, from where it's a warning
    public const string SCRUB_UNIT = "/usr/lib/systemd/system/btrfs-scrub@.service";   // btrfs-progs' own
    public unowned string PACMAN_LOG = "/var/log/pacman.log";   // the tests point it at a stand-in
    public const string[] JOURNALS_DEFAULT = {"/var/log/journal", "/run/log/journal"};
    public string[]? JOURNALS = null;   // null: JOURNALS_DEFAULT
    public const string PACMAN_CACHE = "/var/cache/pacman/pkg";
    public const string COREDUMP = "fc2e22bc6ee647b6b90729ab34a250b1";   // systemd-coredump's message: a program crashed
    public const string INTERPRETER = "(python|perl|ruby|lua|node|bash|sh|zsh|fish)[\\d.]*$";
    public const string PACNEW = "warning: (\\S+) installed as (\\S+\\.pacnew)$";
    // Lines in the kernel log that mean the hardware or a filesystem had trouble
    public const string HARDWARE = "mce: \\[Hardware Error\\]|EDAC \\S+: \\d+ [CU]E |I/O error, dev |Buffer I/O error"
                                   + "|nvme\\S*: .*(timeout|resetting controller|controller is down)"
                                   + "|BTRFS (error|critical) |EXT4-fs error|XFS \\(\\S+\\): .*(corruption|error)"
                                   + "|ata\\d+(\\.\\d+)?: (failed command|exception Emask)";
    // Those lines in a pop-up (Settings' Show), in less at the end, as the errors this boot
    public string HARDWARE_LOG () {
        return "SYSTEMD_COLORS=1 journalctl -k -b --no-hostname --no-pager --case-sensitive=false "
               + @"-g $(GLib.Shell.quote (HARDWARE)) | less -RSXMK~ +G";
    }
    const string[] MONTHS = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};

    public class Check : Object {
        public string group;
        public string title;
        public string value;
        public string sub;
        public string level;    // ok | info | warning | critical | needs (pkg isn't installed)
        public string icon;
        public string pkg;
        public bool cut;        // sub holds names (packages, paths): Settings cuts it to one line
        public bool theirs;     // sub starts with someone else's words (a name, a kernel line): no sentence case for it
        public string scrub;    // a btrfs mount point: Settings can verify it now
        public string show;     // Settings' Show button: "errors" (this boot), "failed" (services), "hardware"
        public string todo;     // a warning's or a critical one's what to do: a line under it here; in Settings
                                // its subtitle, or the Show button where there is one

        public Check (string group, string title, string value = "", string sub = "", string level = "ok",
                      string icon = "", string pkg = "", bool cut = false, bool theirs = false, string scrub = "",
                      string show = "", string todo = "") {
            this.group = group;
            this.title = title;
            this.value = value;
            this.sub = sub;
            this.level = level;
            this.icon = icon;
            this.pkg = pkg;
            this.cut = cut;
            this.theirs = theirs;
            this.scrub = scrub;
            this.show = show;
            this.todo = todo;
        }
    }

    // ── running a command ────────────────────────────────────

    /* A command's exit status and what it printed. */
    public class Result : Object {
        public int returncode;
        public string stdout;
    }

    /* A command's or a file's text: what isn't UTF-8 replaced, every line end a \n. */
    string text_of (string raw) {
        return raw.make_valid ().replace ("\r\n", "\n").replace ("\r", "\n");
    }

    /* A command's result, or null when it couldn't run (missing, or too slow). */
    public Result? run (string[] cmd, int timeout = 20) {
        var r = new Result ();
        string said, problems;
        try {
            r.returncode = Common.capture (cmd, out said, out problems, timeout);
        } catch (GLib.Error e) {
            return null;
        }
        r.stdout = text_of (said);
        return r;
    }

    // ── numbers and names in words ──

    /* A number with a comma between its thousands: 12,345. */
    string commas (int64 n) {
        var digits = (n < 0 ? -n : n).to_string ();
        var b = new StringBuilder ();
        for (var i = 0; i < digits.length; i++) {
            if (i > 0 && (digits.length - i) % 3 == 0)
                b.append_c (',');
            b.append_c (digits[i]);
        }
        return (n < 0 ? "-" : "") + b.str;
    }

    public string plural (int64 n, string word, string? many = null) {
        return @"$(commas (n)) $(n == 1 ? word : many != null && many != "" ? many : word + "s")";
    }

    /* "a, b and c", or "a, b, c, d and 3 more". */
    public string names (string[] items, int most = 4) {
        if (items.length > most)
            return string.joinv (", ", items[0:most]) + @" and $(items.length - most) more";
        return Term.listed (items);
    }

    /* The last part of a path, "" when it has none. */
    string base_name (string path) {
        string[] parts = {};
        foreach (var p in path.split ("/"))
            if (p != "" && p != ".")
                parts += p;
        return parts.length > 0 ? parts[parts.length - 1] : "";
    }

    Regex re (string pattern, RegexCompileFlags flags = 0) {
        try {
            return new Regex (pattern, flags | RegexCompileFlags.NEWLINE_LF);
        } catch (RegexError e) {
            assert_not_reached ();
        }
    }

    /* A JSON value as text. The system log and udisks2 write text that may not be UTF-8 as
     * a list of its bytes: that's the text they spell. */
    string said (Json.Node? node) {
        if (node == null || node.get_node_type () != Json.NodeType.ARRAY)
            return node != null && node.get_value_type () == typeof (string) ? node.get_string () : Common.dumps (node);
        var b = new StringBuilder ();
        foreach (var e in node.get_array ().get_elements ()) {
            var n = (int) num (e);
            if (n > 0 && n < 256)   // a mount point ends with a 0
                b.append_c ((char) n);
        }
        return text_of (b.str);
    }

    /* A JSON value's number, 0 when it isn't one. */
    double num (Json.Node? node) {
        var n = Common.number (node);
        return n != null ? (!) n : 0;
    }

    Json.Node? member (Json.Object? obj, string name) {
        return obj != null && obj.has_member (name) ? obj.get_member (name) : null;
    }

    // ── drives ───────────────────────────────────────────────

    /* A udisks2 call's data (busctl's JSON), or null. */
    Json.Array? bus (string path, string iface, string method, string[] args = {}) {
        string[] cmd = {"busctl", "--system", "--json=short", "call", UDISKS, path, iface, method};
        foreach (var a in args)
            cmd += a;
        var r = run (cmd);
        if (r == null || r.returncode != 0)
            return null;
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (r.stdout);
        } catch (GLib.Error e) {
            return null;
        }
        var root = parser.get_root ();
        var data = root != null && root.get_node_type () == Json.NodeType.OBJECT
                   ? member (root.get_object (), "data") : null;
        return data != null && data.get_node_type () == Json.NodeType.ARRAY ? data.get_array () : null;
    }

    /* busctl's {"type", "data"} values as plain ones. */
    Json.Object plain (Json.Object props) {
        var out_obj = new Json.Object ();
        foreach (var k in props.get_members ()) {
            var v = props.get_member (k);
            if (v.get_node_type () == Json.NodeType.OBJECT) {
                var d = member (v.get_object (), "data");
                out_obj.set_member (k, d ?? new Json.Node (Json.NodeType.NULL));
            } else {
                out_obj.set_member (k, v);
            }
        }
        return out_obj;
    }

    public Check[] drives () {
        if (!FileUtils.test (UDISKS_SERVICE, FileTest.EXISTS))
            return {new Check ("Drives", "Drive health", "", "", "needs", DRIVE, "udisks2")};
        var data = bus ("/org/freedesktop/UDisks2", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects");
        if (data == null || data.get_length () == 0
            || data.get_element (0).get_node_type () != Json.NodeType.OBJECT)
            return {new Check ("Drives", "Drive health", "Unknown", @"udisks2 didn't answer: $AGAIN", "info", DRIVE)};
        var objs = new HashTable<string, HashTable<string, Json.Object>> (str_hash, str_equal);
        var all = data.get_element (0).get_object ();
        foreach (var path in all.get_members ()) {
            var ifs = new HashTable<string, Json.Object> (str_hash, str_equal);
            var given = all.get_member (path);
            if (given.get_node_type () == Json.NodeType.OBJECT)
                foreach (var i in given.get_object ().get_members ()) {
                    var p = given.get_object ().get_member (i);
                    if (p.get_node_type () == Json.NodeType.OBJECT)
                        ifs[i] = plain (p.get_object ());
                }
            objs[path] = ifs;
        }
        var mounts = new HashTable<string, GenericArray<string>> (str_hash, str_equal);   // drive → where its filesystems are mounted
        foreach (var ifs in objs.get_values ()) {
            if (!ifs.contains (BLOCK_IF) || !ifs.contains (FS_IF))
                continue;
            var points = member (ifs[FS_IF], "MountPoints");
            if (!Common.truthy (points) || points.get_node_type () != Json.NodeType.ARRAY)
                continue;
            foreach (var mp in points.get_array ().get_elements ()) {
                var mount = said (mp);
                var drive = said (member (ifs[BLOCK_IF], "Drive"));
                if (!mounts.contains (drive))
                    mounts[drive] = new GenericArray<string> ();
                mounts[drive].add (mount);
            }
        }
        var paths = new GenericArray<string> ();
        foreach (var p in objs.get_keys ())
            paths.add (p);
        paths.sort (strcmp);
        Check[] out_checks = {};
        foreach (var path in paths) {
            var ifs = objs[path];
            if (!ifs.contains (DRIVE_IF))
                continue;
            var model = member (ifs[DRIVE_IF], "Model");
            var name = Common.truthy (model) ? said (model) : "Drive";
            string[] points = {};
            if (mounts.contains (path))
                foreach (var m in mounts[path])
                    points += m;
            var where = mounted (points);
            if (ifs.contains (NVME_IF)) {
                var attrs = bus (path, NVME_IF, "SmartGetAttributes", {"a{sv}", "0"});
                var got = attrs != null && attrs.get_length () > 0
                          && attrs.get_element (0).get_node_type () == Json.NodeType.OBJECT
                          ? plain (attrs.get_element (0).get_object ()) : new Json.Object ();
                out_checks += nvme (name, where, ifs[NVME_IF], got);
            } else if (ifs.contains (ATA_IF) && Common.truthy (member (ifs[ATA_IF], "SmartSupported"))
                       && Common.truthy (member (ifs[ATA_IF], "SmartEnabled"))) {
                out_checks += ata (name, where, ifs[ATA_IF]);
            }
        }
        if (out_checks.length == 0)
            return {new Check ("Drives", "Drive health", "Nothing to read", "No drive here reports it", "info", DRIVE)};
        return out_checks;
    }

    /* Where a drive is mounted, / first, in a few words: "/ and /boot", "/, /boot and 3
     * more" (an install from the ISO mounts four btrfs subvolumes from one partition). */
    public string mounted (string[] points) {
        var sorted = new GenericArray<string> ();
        foreach (var p in points)
            sorted.add (p);
        sorted.sort ((a, b) => {
            var la = a.char_count (), lb = b.char_count ();
            return la != lb ? (la < lb ? -1 : 1) : strcmp (a, b);
        });
        return names (sorted.data, 2);
    }

    /* An NVMe drive from its controller's properties and its SMART attributes. */
    public Check nvme (string name, string where, Json.Object ctrl, Json.Object attrs) {
        var warnings = member (ctrl, "SmartCriticalWarning");
        var read = attrs.has_member ("percent_used");   // a drive in trouble may give its warning, and not this
        if (!Common.truthy (member (ctrl, "SmartUpdated")) || (!read && !Common.truthy (warnings)))
            return new Check ("Drives", name, "Not read yet", where, "info", DRIVE);
        string[] warned = {};
        if (Common.truthy (warnings) && warnings.get_node_type () == Json.NodeType.ARRAY)
            foreach (var w in warnings.get_array ().get_elements ())
                warned += said (w);
        var used = member (attrs, "percent_used");
        var errors = attrs.has_member ("media_errors") ? attrs.get_member ("media_errors") : null;
        var spare = member (attrs, "avail_spare");
        var threshold = member (attrs, "spare_thresh");
        var hours = member (ctrl, "SmartPowerOnHours");
        string[] facts = {};
        if (where != "")
            facts += where;
        if (read)
            facts += @"$(said (used))% worn";
        if (read || Common.truthy (errors))
            facts += !Common.truthy (errors) ? "no errors" : plural ((int64) num (errors), "media error");
        if (Common.truthy (hours))
            facts += @"$(plural ((int64) num (hours), "hour")) on";
        string level, value, todo;
        var known = spare != null && spare.get_node_type () != Json.NodeType.NULL
                    && threshold != null && threshold.get_node_type () != Json.NodeType.NULL;
        if (warned.length > 0) {
            var worst = warned[0];
            foreach (var w in warned)   // a drive that's failing as well as hot is more than hot
                if (worst == "temperature")
                    worst = w;
            level = "critical";
            value = worst;
            for (var i = 0; i < NVME_WARNINGS.length; i += 2)
                if (NVME_WARNINGS[i] == worst)
                    value = NVME_WARNINGS[i + 1];
            todo = worst == "temperature" ? "Let it cool down" : REPLACE;
        } else if (known && num (spare) < num (threshold)) {
            level = "critical";
            value = "No spare space";
            todo = REPLACE;
        } else if (Common.truthy (errors)) {
            level = "warning";
            value = plural ((int64) num (errors), "error");
            todo = BACK_UP;
        } else if (num (used) >= WORN) {
            level = "warning";
            value = "Nearly worn out";
            todo = BACK_UP;
        } else {
            level = "ok";
            value = "Healthy";
            todo = "";
        }
        return new Check ("Drives", name, value, string.joinv (" · ", facts), level, DRIVE, "", false, false, "", "",
                          which (todo, where));
    }

    /* A drive's what to do, with where it's mounted: two of one model look the same. */
    public string which (string todo, string where) {
        return todo != "" && where != "" ? @"$todo · $where" : todo;
    }

    /* A SATA drive from udisks2's reading of its SMART data. */
    public Check ata (string name, string where, Json.Object a) {
        if (!Common.truthy (member (a, "SmartUpdated")))   // never read: its values mean nothing yet
            return new Check ("Drives", name, "Not read yet", where, "info", DRIVE);
        var bad = Common.truthy (member (a, "SmartNumBadSectors")) ? (int64) num (member (a, "SmartNumBadSectors")) : 0;
        var seconds = Common.truthy (member (a, "SmartPowerOnSeconds")) ? (int64) num (member (a, "SmartPowerOnSeconds")) : 0;
        string[] facts = {};
        if (where != "")
            facts += where;
        if (bad >= 0)   // -1: udisks2 doesn't know
            facts += bad == 0 ? "no bad sectors" : plural (bad, "bad sector");
        if (seconds != 0)
            facts += @"$(plural (seconds / 3600 - (seconds % 3600 < 0 ? 1 : 0), "hour")) on";
        string level, value, todo;
        if (Common.truthy (member (a, "SmartFailing"))) {
            level = "critical";
            value = "Failing";
            todo = REPLACE;
        } else if (bad > 0) {
            level = "warning";
            value = plural (bad, "bad sector");
            todo = BACK_UP;
        } else {
            level = "ok";
            value = "Healthy";
            todo = "";
        }
        return new Check ("Drives", name, value, string.joinv (" · ", facts), level, DRIVE, "", false, false, "", "",
                          which (todo, where));
    }

    // ── filesystems ──────────────────────────────────────────

    /* A mount point's device and filesystem type. */
    public class Mount : Object {
        public string device;
        public string fstype;

        public Mount (string device, string fstype) {
            this.device = device;
            this.fstype = fstype;
        }
    }

    /* {mount point: (device, filesystem type)}. */
    public HashTable<string, Mount> mount_table () {
        var out_table = new HashTable<string, Mount> (str_hash, str_equal);
        string text;
        try {
            FileUtils.get_contents ("/proc/self/mounts", out text);
        } catch (FileError e) {
            return out_table;
        }
        foreach (var line in Common.lines (text_of (text))) {
            var parts = Health.words (line);
            if (parts.length > 2) {
                var mount = parts[1].compress ();   // the kernel writes a space as \040
                if (parts[2] != "autofs" || !out_table.contains (mount))   // of two on one place, the later one is on top
                    out_table[mount] = new Mount (parts[0], parts[2]);
            }
        }
        return out_table;
    }

    /* The device a path is stored on: its longest mount point's (btrfs subvolumes
     * share their filesystem's). */
    public string? device_of (string path, HashTable<string, Mount> table) {
        string? best = null;
        foreach (var m in table.get_keys ()) {
            var root = m;
            while (root.has_suffix ("/"))
                root = root.substring (0, root.length - 1);
            if ((path == m || path.has_prefix (root + "/")) && (best == null || m.char_count () > best.char_count ()))
                best = m;
        }
        return best != null ? table[best].device : null;
    }

    /* Your home folder, without a / at its end. */
    string home () {
        var h = Environment.get_variable ("HOME");
        if (h == null) {
            unowned Posix.Passwd? pw = Posix.getpwuid (Posix.getuid ());
            h = pw != null ? pw.pw_dir : "/";
        }
        while (h.length > 1 && h.has_suffix ("/"))
            h = h.substring (0, h.length - 1);
        return h == "" ? "/" : h;
    }

    /* How to make room on a system disk, by what's stored there: your home (the Trash,
     * Home cleanup) and pacman's package cache (paccache, from pacman-contrib); /boot holds
     * the kernels. */
    public string make_room (string mount, HashTable<string, Mount> table) {
        if (mount == "/boot")
            return "Remove kernels you don't use";
        var dev = table.contains (mount) ? table[mount].device : null;
        var in_home = device_of (home (), table) == dev;
        var cache = device_of (PACMAN_CACHE, table) == dev;
        if (in_home && cache)
            return "Empty the Trash, or run sudo paccache -r";
        if (in_home)
            return "Empty the Trash, or see Home cleanup";
        if (cache)
            return "sudo paccache -r clears old packages";
        return "Delete what you don't need on it";
    }

    /* btrfs-progs' scrub service for a mount point (btrfs-scrub@-.service for /). */
    public string? scrub_unit (string mount) {
        var r = run ({"systemd-escape", "--path", mount});
        return r != null && r.returncode == 0 ? @"btrfs-scrub@$(r.stdout.strip ()).service" : null;
    }

    /* The last scrub its service logged: when, its status and its errors. unknown: the
     * system log can't be read. */
    public class Scrub : Object {
        public string when = "";
        public string status = "";
        public string summary = "";
        public bool unknown = false;
    }

    /* The last scrub its service logged, null if none (unknown when the log can't be read). */
    public Scrub? last_scrub (string mount) {
        var unit = scrub_unit (mount);
        var lines = unit != null ? journal ({"-u", unit, "-n", "60"}) : null;
        if (lines == null)
            return new Scrub () { unknown = true };
        Scrub? found = null;
        foreach (var line in lines) {
            var colon = line.index_of (":");
            var key = colon < 0 ? line : line.substring (0, colon);
            var rest = colon < 0 ? "" : line.substring (colon + 1);
            if (key == "Scrub started") {
                found = new Scrub ();
                found.when = string.joinv (" ", Health.words (rest));
            } else if (found != null && key == "Status") {
                found.status = rest.strip ();
            } else if (found != null && key == "Error summary") {
                found.summary = rest.strip ();
            }
        }
        return found;
    }

    /* The errors in scrub's summary ("csum=2 verify=1": 3), 0 for "no errors found". */
    public int64 error_count (string summary) {
        var counts = re ("=(\\d+)");
        MatchInfo m;
        int64 total = 0;
        var any = false;
        try {
            for (counts.match (summary, 0, out m); m.matches (); m.next ()) {
                total += number_in (m.fetch (1));
                any = true;
            }
        } catch (RegexError e) {
        }
        return any ? total : (summary == "" || summary == "no errors found" ? 0 : 1);
    }

    /* The day in scrub's time ("Sat Dec 5 15:35:34 2026"), or in systemd's without its
     * zone ("Sat 2026-12-05 15:35:34"); null when it's written another way. */
    DateTime? day_in (string text, bool systemd) {
        const string A = "(mon|tue|wed|thu|fri|sat|sun)";
        const string D = "(3[0-1]|[1-2]\\d|0[1-9]|[1-9]| [1-9])";
        const string HMS = "(2[0-3]|[0-1]\\d|\\d| \\d):([0-5]\\d|\\d):(6[0-1]|[0-5]\\d|\\d)";
        const string S = "[\\s\\x{1c}-\\x{1f}]+";
        var pattern = systemd ? @"^$A$S(\\d\\d\\d\\d)-(1[0-2]|0[1-9]|[1-9])-$D$S$HMS$$"
                              : @"^$A$S(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)$S$D$S$HMS$S(\\d\\d\\d\\d)$$";
        MatchInfo m;
        if (!re (pattern, RegexCompileFlags.CASELESS | RegexCompileFlags.DOLLAR_ENDONLY).match (text, 0, out m))
            return null;
        // the names as found, in lower case, must be English ones (the pattern matched ſat too)
        if (!(Common.lower (m.fetch (1)) in new string[] {"mon", "tue", "wed", "thu", "fri", "sat", "sun"}))
            return null;
        int year, month, day_n;
        if (systemd) {
            year = (int) number_in (m.fetch (2));
            month = (int) number_in (m.fetch (3));
            day_n = (int) number_in (m.fetch (4));
        } else {
            year = (int) number_in (m.fetch (7));
            month = 0;
            for (var i = 0; i < 12; i++)
                if (Common.lower (MONTHS[i]) == Common.lower (m.fetch (2)))
                    month = i + 1;
            if (month == 0)
                return null;
            day_n = (int) number_in (m.fetch (3));
        }
        if (year < 1 || day_n > Date.get_days_in_month ((DateMonth) month, (DateYear) year))
            return null;
        return new DateTime.local (year, month, day_n, 0, 0, 0);
    }

    /* The number a pattern found, a space before it or not. */
    int64 number_in (string digits) {
        int64 n = 0;
        int i = 0;
        unichar c;
        while (digits.get_next_char (ref i, out c))
            if (c.digit_value () >= 0)
                n = n * 10 + c.digit_value ();
        return n;
    }

    /* "5 Dec" (with the year when it isn't this one) from scrub's "Sat Dec 5 15:35:34 2026"
     * or systemd's "Sat 2026-12-05 15:35:34 CET". */
    public string day (string stamp) {
        var t = day_in (stamp, false);
        if (t == null) {
            var cut = stamp.last_index_of (" ");
            t = day_in (cut < 0 ? stamp : stamp.substring (0, cut), true);
        }
        return t != null ? date (t) : stamp;
    }

    /* "5 Dec", or "5 Dec 2025" when it isn't this year. */
    public string date (DateTime t) {
        var d = "%d %s".printf (t.get_day_of_month (), MONTHS[t.get_month () - 1]);
        return t.get_year () == new DateTime.now_local ().get_year () ? d : @"$d $(t.get_year ())";
    }

    /* When the scrub's timer last ran it (systemd's time), "" when it never did, null when
     * systemd doesn't answer: the log may have let the result go since. */
    public string? last_timer_run (string mount) {
        var unit = scrub_unit (mount);
        var r = unit != null ? run ({"systemctl", "show", unit.substring (0, unit.length - ".service".length) + ".timer", "-p",
                                     "LastTriggerUSec", "--value"}) : null;
        if (r == null || r.returncode != 0)
            return null;
        var ran = r.stdout.strip ();
        return ran == "n/a" ? "" : ran;
    }

    /* What a scrub found, for its disk's line. Errors are critical however the scrub ended:
     * one that was stopped halfway found them too. */
    public string scrubbed (Scrub last, ref string level, ref string todo) {
        var found = error_count (last.summary);
        var done = last.status == "" || last.status == "finished";
        var said = done ? @"verified $(day (last.when))" : @"verify $(last.status), $(day (last.when))";
        if (found == 0)
            return done ? said + ": no errors" : said;
        level = "critical";
        todo = @"$(plural (found, "error")) found $(day (last.when)): back up what's on it";
        return @"$said: $(plural (found, "error"))";
    }

    public Check[] filesystems () {
        // the health drawer's disks, and when a system disk is too full
        var table = mount_table ();
        Check[] out_checks = {};
        foreach (var disk in Health.disks ()) {
            var mount = disk.mount;
            var level = mount in Health.SYSTEM_MOUNTS ? Health.level ((double) disk.pct, Health.DISK_USED) : "info";   // a data disk may be full on purpose
            string[] facts = {@"$(Sysinfo.human_bytes ((disk.total - disk.used) * 1073741824.0)) free"};
            var todo = level in LOOK ? make_room (mount, table) : "";   // how full it is, the value says
            var btrfs = table.contains (mount) && table[mount].fstype == "btrfs";
            if (btrfs) {
                var last = last_scrub (mount);
                if (last == null) {
                    var ran = last_timer_run (mount);
                    if (ran != null)
                        facts += ran != "" ? @"verified $(day (ran)), result not in the log" : "never verified";
                } else if (!last.unknown) {
                    facts += scrubbed (last, ref level, ref todo);
                }
            }
            out_checks += new Check ("Filesystems", mount, @"$(disk.pct)% full", string.joinv (" · ", facts), level,
                                     FILESYSTEM, "", false, false,
                                     btrfs && FileUtils.test (SCRUB_UNIT, FileTest.EXISTS) ? mount : "", "", todo);
        }
        return out_checks;
    }

    // ── the system ───────────────────────────────────────────

    /* Whether this account can read the system's log (members of wheel, adm or
     * systemd-journal can). */
    public bool log_readable () {
        foreach (var base_dir in JOURNALS ?? JOURNALS_DEFAULT) {
            Dir dir;
            try {
                dir = Dir.open (base_dir);
            } catch (FileError e) {
                continue;
            }
            string? sub;
            while ((sub = dir.read_name ()) != null) {
                Dir inner;
                try {
                    inner = Dir.open (@"$base_dir/$sub");
                } catch (FileError e) {
                    continue;
                }
                string? f;
                while ((f = inner.read_name ()) != null)
                    if (f.has_prefix ("system") && f.has_suffix (".journal") && f.length >= 14)
                        return Posix.access (@"$base_dir/$sub/$f", Posix.R_OK) == 0;
            }
        }
        return false;
    }

    public delegate string[]? JournalFunc (string[] args);
    public JournalFunc? journal_stand_in = null;   // the tests' stand-in for the system log

    /* The system log's lines (journalctl -o cat …), or null when it can't be read. */
    public string[]? journal (string[] args) {
        if (journal_stand_in != null)
            return journal_stand_in (args);
        if (!log_readable ())
            return null;
        string[] cmd = {"journalctl", "--no-pager", "-q", "-o", "cat"};
        foreach (var a in args)
            cmd += a;
        var r = run (cmd, 30);
        return r != null && (r.returncode == 0 || r.returncode == 1) ? Common.lines (r.stdout) : null;
    }

    /* The system log's entries (journalctl -o json …), or null when it can't be read. */
    public Json.Object[]? journal_json (string[] args) {
        Json.Object[] out_entries = {};
        if (!log_readable ())
            return null;
        string[] cmd = {"journalctl", "--no-pager", "-q", "-o", "json"};
        foreach (var a in args)
            cmd += a;
        var r = run (cmd, 30);
        if (r == null || (r.returncode != 0 && r.returncode != 1))
            return null;
        foreach (var text in Common.lines (r.stdout)) {
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (text);
            } catch (GLib.Error e) {
                continue;
            }
            var root = parser.get_root ();
            if (root != null && root.get_node_type () == Json.NodeType.OBJECT)
                out_entries += root.get_object ();
        }
        return out_entries;
    }

    /* The program a crash report is about: the script, when an interpreter ran one
     * (python3 /usr/bin/powerprofilesctl get: powerprofilesctl). */
    public string crashed (Json.Object entry) {
        var line = member (entry, "COREDUMP_CMDLINE");
        var args = Health.words (Common.truthy (line) ? said (line) : "");
        var given = member (entry, "COREDUMP_EXE");
        var exe = base_name (Common.truthy (given) ? said (given) : (args.length > 0 ? args[0] : "?"));
        if (args.length > 0 && re (INTERPRETER, RegexCompileFlags.ANCHORED).match (base_name (args[0]))) {
            foreach (var a in args[1:args.length])
                if (!a.has_prefix ("-"))
                    return a != "" ? base_name (a) : exe;
        }
        return exe;
    }

    public Check[] system () {
        Check[] out_checks = {};
        bool known;
        var failed = Health.failed_names (out known);   // a user one ends in " (user)"
        var user = false;
        foreach (var n in failed)
            if (n.has_suffix (" (user)"))
                user = true;
        var why = "systemctl status NAME says why" + (user ? " (with --user for a user one)" : "");
        var any = failed.length > 0;
        out_checks += new Check ("System", "Services", any ? plural (failed.length, "failed", "failed") : known ? "None failed" : "Unknown",
                                 any ? names (failed) : known ? "Programs that run in the background" : @"systemd didn't answer: $AGAIN",
                                 any ? "warning" : known ? "ok" : "info", SERVICES, "", any, any, "", any ? "failed" : "",
                                 any ? why : "");
        var kernel = journal ({"-k", "-b"});
        if (kernel == null) {
            var may = journal_stand_in == null && log_readable ();
            out_checks += new Check ("System", "System log", may ? "Unknown" : "Can't read it",
                                     may ? @"journalctl didn't answer: $AGAIN" : "Join the systemd-journal group, then log in again",
                                     "info", LOG_ICON);
            return out_checks;
        }
        var hardware = re (HARDWARE, RegexCompileFlags.CASELESS);
        string[] trouble = {};
        foreach (var line in kernel)
            if (hardware.match (line))
                trouble += line;
        var bad = trouble.length > 0;
        out_checks += new Check ("System", "Hardware errors", bad ? plural (trouble.length, "line") : "None",
                                 bad ? trouble[trouble.length - 1].strip () : "In the kernel's log this boot",
                                 bad ? "warning" : "ok", BOARD, "", bad, bad, "", bad ? "hardware" : "",
                                 bad ? "journalctl -k -b shows them in full" : "");
        string[] crashes = {};
        var entries = journal_json ({@"MESSAGE_ID=$COREDUMP", "--since=-7d",
                                     "--output-fields=COREDUMP_EXE,COREDUMP_CMDLINE"});
        foreach (var e in entries ?? new Json.Object[] {})
            crashes += crashed (e);
        string[] each = {};
        foreach (var c in crashes)
            if (!(c in each))
                each += c;
        var crashed_any = crashes.length > 0;
        out_checks += new Check ("System", "Crashes", crashed_any ? plural (crashes.length, "crash", "crashes")
                                                              : entries != null ? "None" : "Unknown",
                                 crashed_any ? "Last 7 days: " + names (each)
                                 : entries != null ? "In the last 7 days" : @"The system log didn't answer: $AGAIN",
                                 crashed_any || entries == null ? "info" : "ok", CRASH, "", crashed_any);
        var errors = journal ({"-b", "-p", "3"});
        if (errors != null)
            out_checks += new Check ("System", "Errors this boot",
                                     errors.length > 0 ? plural (errors.length, "line") : "None",
                                     "What programs logged as errors", errors.length > 0 ? "info" : "ok",
                                     LOG_ICON, "", false, false, "", errors.length > 0 ? "errors" : "");
        return out_checks;
    }

    // ── software ─────────────────────────────────────────────

    /* The .pacnew files pacman's log mentions that are still there. */
    public string[] pacnews () {
        string text;
        try {
            size_t size;
            FileUtils.get_contents (PACMAN_LOG, out text, out size);
            text = text.make_valid ((ssize_t) size);   // a NUL (a power cut leaves some) isn't its end
        } catch (FileError e) {
            return {};
        }
        var pacnew = re (PACNEW);
        string[] found = {};
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (var line in text_of (text).split ("\n")) {
            var subject = line.chomp ();   // MatchInfo reads the text it was given: kept alive here
            MatchInfo m;
            if (pacnew.match (subject, 0, out m)) {
                var p = m.fetch (2);
                if (!seen.contains (p)) {
                    seen.add (p);
                    found += p;
                }
            }
        }
        string[] there = {};
        foreach (var p in found)   // in a folder only root opens (sudoers.d): pacman's word for it
            if (Posix.access (p, Posix.F_OK) == 0 || Posix.errno == Posix.EACCES)
                there += p;
        return there;
    }

    public Check[] software () {
        Check[] out_checks = {};
        var icon = Updates.ICON;   // the bar's last update check (every half hour), and its glyph
        var cache = Updates.load ();
        if (cache != null) {
            var n = cache.repo.length + cache.aur.length;
            var some = cache.errors.length > 0;   // that check didn't get every answer
            out_checks += new Check ("Software", "Updates", n != 0 ? @"$(commas (n)) waiting" : some ? "Unknown" : "Up to date",
                                     @"The bar checked $(Updates.ago (cache.time))" + (some ? ". " + cache.errors[0] : ""), n != 0 || some ? "info" : "ok", icon);
        } else {
            out_checks += new Check ("Software", "Updates", "Not checked yet", "The bar looks every half hour",
                                     "info", icon);
        }
        var r = run ({"pacman", "-Qdtq"});
        if (r != null && (r.returncode == 0 || r.returncode == 1)) {
            var unneeded = Health.words (r.stdout);
            var any = unneeded.length > 0;
            out_checks += new Check ("Software", "Packages nothing needs", any ? commas (unneeded.length) : "None",
                                     any ? names (unneeded) : "Left when what needed them was removed",
                                     any ? "info" : "ok", PACKAGE, "", any, any);
        }
        var found = pacnews ();
        var any = found.length > 0;
        var seen = false;   // one in a folder only root opens may be merged and gone by now: no warning for that alone
        foreach (var p in found)
            seen = seen || Posix.access (p, Posix.F_OK) == 0;
        out_checks += new Check ("Software", "Configs to merge", any ? commas (found.length) : "None",
                                 any ? names (found) : "Updates leave them for you to merge", seen ? "warning" : any ? "info" : "ok",
                                 FILE, "", any, any, "", "", any ? @"sudo pacdiff merges them: $(names (found))" : "");
        out_checks += firmware (icon);
        return out_checks;
    }

    Json.Node? json_of (string text) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text);
        } catch (GLib.Error e) {
            return null;
        }
        return parser.get_root ();
    }

    /* When fwupd last downloaded its list of firmware (seconds since the epoch): 0 if
     * it never has (a new install, until fwupdmgr refresh), null if it didn't answer, -1 with
     * no place to download it from. */
    public double? firmware_list () {
        var r = run ({"fwupdmgr", "get-remotes", "--json"}, 30);
        if (r == null || r.returncode != 0)
            return null;
        var root = json_of (r.stdout);
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var remotes = member (root.get_object (), "Remotes");
        double most = 0;
        var any = false;
        if (remotes != null && remotes.get_node_type () == Json.NodeType.ARRAY)
            foreach (var x in remotes.get_array ().get_elements ()) {
                if (x.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = x.get_object ();
                if (Common.truthy (member (o, "Enabled")) && said (member (o, "Kind")) == "download") {
                    var t = Common.truthy (member (o, "Mtime")) ? num (member (o, "Mtime")) : 0;
                    if (!any || t > most)
                        most = t;
                    any = true;
                }
            }
        return any ? most : -1;
    }

    public Check firmware (string icon = UPDATES) {
        if (Environment.find_program_in_path ("fwupdmgr") == null)
            return new Check ("Software", "Firmware updates", "", "", "needs", icon, "fwupd");
        var listed = firmware_list ();
        if (listed != null && listed < 0)
            return new Check ("Software", "Firmware updates", "Off", "fwupd has no source switched on: fwupdmgr get-remotes lists them",
                              "info", icon);
        if (listed != null && listed == 0)   // without its list, fwupd knows of no update at all
            return new Check ("Software", "Firmware updates", "No list yet", "fwupdmgr refresh downloads the list",
                              "info", icon);
        var r = run ({"fwupdmgr", "get-updates", "--json", "--no-unreported-check"}, 60);
        Json.Object[]? devices = null;
        if (r != null) {
            var root = json_of (r.stdout);
            if (root == null) {
                devices = r.returncode == 2 ? new Json.Object[] {} : null;   // 2: nothing to update
            } else {
                devices = {};
                var list = root.get_node_type () == Json.NodeType.OBJECT ? member (root.get_object (), "Devices") : null;
                if (list == null && r.returncode != 0 && r.returncode != 2)
                    devices = null;   // {"Error": …}: it couldn't look
                else if (list != null && list.get_node_type () == Json.NodeType.ARRAY)
                    foreach (var d in list.get_array ().get_elements ())
                        if (d.get_node_type () == Json.NodeType.OBJECT && Common.truthy (member (d.get_object (), "Releases")))
                            devices += d.get_object ();
            }
        }
        if (devices == null)
            return new Check ("Software", "Firmware updates", "Unknown", @"fwupd didn't answer: $AGAIN", "info", icon);
        if (devices.length == 0) {
            var sub = listed != null && listed != 0
                      ? @"By fwupd's list from $(date (new DateTime.from_unix_local ((int64) Math.floor (listed))))"
                      : "For the parts fwupd knows";
            return new Check ("Software", "Firmware updates", "Up to date", sub, "ok", icon);
        }
        Json.Object? stuck = null;
        foreach (var d in devices)
            if (stuck == null && Common.truthy (member (d, "UpdateError")))
                stuck = d;
        string sub;
        if (stuck != null) {
            sub = @"$(said (member (stuck, "Name"))): $(said (member (stuck, "UpdateError")))";
        } else {
            string[] named = {};
            foreach (var d in devices)
                named += d.has_member ("Name") ? said (d.get_member ("Name")) : "?";
            sub = names (named);
        }
        return new Check ("Software", "Firmware updates", @"$(commas (devices.length)) waiting", sub, "info", icon,
                          "", true, true);
    }

    // ── battery ──────────────────────────────────────────────

    /* Its health, in Settings → Power's words, read and coloured as the battery drawer
     * does it (batterypanel). */
    public Check[] battery () {
        var st = Battery.state ();
        if (st == null || st.health == null || st.health == 0)
            return {};
        var h = (int) st.health;
        var cycles = st.cycles;
        var count = cycles != null && cycles != 0 ? @" · $(plural (cycles, "charge cycle"))" : "";
        var level = h >= Common.BATTERY_WORN ? "ok" : h >= Common.BATTERY_WORN_OUT ? "warning" : "critical";
        var todo = level == "warning" ? "Replace it when it runs out too soon" : level == "critical" ? "Time to replace it" : "";
        return {new Check ("Battery", "Health", @"$h%", "Capacity now compared to when it was new" + count, level,
                           BATTERY, "", false, false, "", "", todo != "" ? todo + count : "")};
    }

    // ── all of it ────────────────────────────────────────────

    public delegate Check[] EverythingFunc ();
    public EverythingFunc? everything_stand_in = null;   // the tests' stand-in for every check

    class Part : Object {
        public Check[] checks = {};
    }

    bool types_ready = false;

    /* Every check, in GROUPS' order; the slow ones (fwupd, the log) at the same time. */
    public Check[] everything () {
        if (everything_stand_in != null)
            return everything_stand_in ();
        // GLib registers a plain class's type when it's first used, and two threads doing it
        // at once can be given the same number (and abort): the parts' types, here first
        if (!types_ready) {
            Type[] types = {typeof (Updates.Data), typeof (Updates.Pkg), typeof (Battery.State), typeof (Health.Disk)};
            Health.disks ();   // and Health's own Mount, which only its disks () makes
            types_ready = types.length > 0;
        }
        var parts = new Part[5];
        var threads = new GenericArray<Thread<bool>> ();
        for (var i = 0; i < 5; i++) {
            var part = parts[i] = new Part ();
            var n = i;
            threads.add (new Thread<bool> ("checkup", () => {
                switch (n) {
                    case 0: part.checks = drives (); break;
                    case 1: part.checks = filesystems (); break;
                    case 2: part.checks = system (); break;
                    case 3: part.checks = software (); break;
                    default: part.checks = battery (); break;
                }
                return true;
            }));
        }
        foreach (var t in threads)
            t.join ();
        Check[] all = {};
        foreach (var p in parts)
            foreach (var c in p.checks)
                all += c;
        return all;
    }

    public Check[] needs_look (Check[] checks) {
        Check[] out_checks = {};
        foreach (var c in checks)
            if (c.level in LOOK)
                out_checks += c;
        return out_checks;
    }

    public string summary (Check[] checks) {
        var n = needs_look (checks).length;
        return n == 0 ? "Nothing needs a look" : @"$n $(n == 1 ? "thing needs" : "things need") a look";
    }

    /* Our words going on after a colon or a ·, in sentence case: "Up to date" → "up to
     * date", "UEFI" stays. Someone else's (ours=false: a firmware's name, a kernel line)
     * stay as they are. */
    public string mid (string text, bool ours = true) {
        if (!ours || text == "")
            return text;
        var first = text.get_char (0);
        var rest_at = text.index_of_nth_char (1);
        if (rest_at >= text.length || !first.isupper () || !text.get_char (rest_at).islower ())
            return text;
        return first.tolower ().to_string () + text.substring (rest_at);
    }

    /* One check as one plain line, for another program. */
    public string line (Check c) {
        if (c.level == "needs")
            return @"needs $(c.title): the $(c.pkg) package isn't installed";
        return @"$(c.level) $(c.title): $(mid (c.value))" + (c.sub != "" ? @" · $(mid (c.sub, !c.theirs))" : "")
               + (c.todo != "" ? @" · $(mid (c.todo))" : "");
    }

    int show () {
        var started = get_real_time () / 1e6;
        if (!Term.TTY) {
            var checks = everything ();
            foreach (var c in checks)
                stdout.puts (line (c) + "\n");
            return needs_look (checks).length > 0 ? 1 : 0;
        }
        var now = new DateTime.now_local ();
        Term.title ("Health check", "%d %s, ".printf (now.get_day_of_month (), MONTHS[now.get_month () - 1])
                                    + now.format (Common.time_format ()));
        Term.status ("Checking…");
        var checks = everything ();
        Term.status ();
        foreach (var name in GROUPS) {
            Check[] here = {};
            foreach (var c in checks)
                if (c.group == name)
                    here += c;
            if (here.length > 0) {
                stdout.puts ("\n");
                Term.caption (name);
            }
            foreach (var c in here) {
                var sub = mid (c.sub, !c.theirs);
                var text = @"$(c.title): $(mid (c.value))" + (sub != "" ? @"  $(Term.MUTED)$sub$(Term.R)" : "");
                if (c.level == "needs")   // a fact: it asks nothing of you (not in LOOK), as Settings' row says it
                    Term.fact (@"$(c.title) needs the $(c.pkg) package");
                else if (c.level == "ok")
                    Term.ok (@"$(c.title): $(mid (c.value))" + (sub != "" ? @"  $sub" : ""));   // already so
                else if (c.level == "warning")
                    Term.warn (text);
                else if (c.level == "critical")
                    Term.error (text);
                else
                    Term.fact (text);   // found, and asks nothing of you
                if (c.todo != "" && c.level in LOOK)
                    Term.note (c.todo, true);   // under its line, on stderr as well
            }
        }
        var worth = needs_look (checks);
        if (worth.length == 0) {
            Term.last (summary (checks), Term.took (started));
            return 0;
        }
        stdout.puts ("\n");
        var said = @"$(summary (checks)). Each one is listed above, with what to do.";
        foreach (var c in worth)
            if (c.level == "critical")
                Term.die (said, 1);   // red, as doctor ends
        Term.warn (said, true);
        return 1;
    }

    /* The command: its arguments, without the program's name. */
    public int main_args (string[] args) {
        Term.init ();
        if (args.length > 0 && (args[0] == "-h" || args[0] == "--help")) {
            stdout.puts (HELP + "\n");
            return 0;
        }
        if (args.length > 0)
            Term.die (@"Unknown option $(args[0]). See checkup --help.", 2);
        return show ();
    }

#if CHECKUP_MAIN
    int main (string[] argv) {
        return main_args (argv[1:argv.length]);
    }
#endif
}
