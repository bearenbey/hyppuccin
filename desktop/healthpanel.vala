/* The health drawer: CPU, memory, GPU, temperatures, disks, top
 * processes, failed services. Opened by clicking the bar's health item; again (or Esc)
 * closes it. */
namespace Healthpanel {
    /* What the readings before this one were: the CPU's time, each process's, and the
     * failed services (asked for every 15 s). Each opening has its own (DRAWER ()): the
     * last one's reading may still be running, off GTK's thread. */
    class Before : Object {
        public HashTable<string, Health.Jiffies> cpu = Health.cpu_times ();
        public Health.Procs procs = new Health.Procs ();
        public double failed_at = -1e9;
        public string[] failed = {};
        public bool known = false;   // whether systemd has said which
        double began = monotonic ();

        public Before () {
            procs.sample (total_of (cpu));
        }

        /* The first reading compares with the one from the opening, a moment ago: too short to
         * count in, one tick of the clock is a thread's 100 %. It waits until 0.15 s is over. */
        public void settle () {
            var left = began + 0.15 - monotonic ();
            if (left > 0)
                Thread.usleep ((ulong) (left * 1e6));
        }
    }

    int64 total_of (HashTable<string, Health.Jiffies> times) {
        var all = times["cpu"];
        return all != null ? all.total : 0;
    }

    double monotonic () {
        return get_monotonic_time () / 1e6;
    }

    Json.Node maybe (double? v) {
        if (v == null)
            return Drawers.none ();
        var n = new Json.Node (Json.NodeType.VALUE);
        n.set_double (v);
        return n;
    }

    Json.Node ints (int[] list) {
        var a = new Json.Array ();
        foreach (var v in list)
            a.add_int_element (v);
        return Drawers.array_node (a);
    }

    Json.Node read (Before before) {
        before.settle ();
        var cur = Health.cpu_times ();
        var use = Health.usage (before.cpu, cur);
        before.cpu = cur;
        var groups = before.procs.sample (total_of (cur));
        if (monotonic () - before.failed_at > 15) {
            before.failed_at = monotonic ();
            bool known;
            var told = Health.failed_names (out known);
            if (known) {   // else what it said before stays
                before.failed = told;
                before.known = true;
            }
        }
        var names = before.failed;
        var mem = Health.memory ();
        var temps = Health.temps ();
        var gpu = Health.gpu ();
        var disks = Health.disks ();
        int nsys = 0, nuser = 0;
        foreach (var n in names)
            if (n.has_suffix ("(user)"))
                nuser++;
            else
                nsys++;

        var o = new Json.Object ();
        o.set_int_member ("cpu", use["cpu"]);
        string[] threads = {};
        foreach (var k in use.get_keys ())
            if (k != "cpu")
                threads += k;
        qsort_with_data<string> (threads, sizeof (string), (a, b) => int.parse (a.substring (3)) - int.parse (b.substring (3)));
        int[] thread_use = {};
        foreach (var k in threads)
            thread_use += use[k];
        o.set_member ("threads", ints (thread_use));
        var load = new Json.Array ();
        foreach (var l in Health.loadavg ())
            load.add_double_element (l);
        o.set_array_member ("load", load);
        o.set_member ("freq", maybe (Health.freq_ghz ()));
        o.set_string_member ("model", Health.cpu_model ());
        o.set_string_member ("up", Health.uptime ());
        var psi = new Json.Object ();
        foreach (var k in new string[] {"cpu", "memory", "io"})
            psi.set_member (k, maybe (Health.pressure (k)));
        o.set_object_member ("psi", psi);

        var m = new Json.Object ();
        m.set_double_member ("total", mem.total);
        m.set_double_member ("used", mem.used);
        m.set_double_member ("avail", mem.avail);
        m.set_double_member ("cache", mem.cache);
        m.set_int_member ("avail_pct", mem.avail_pct);
        m.set_double_member ("swap_total", mem.swap_total);
        m.set_double_member ("swap_used", mem.swap_used);
        m.set_int_member ("swap_pct", mem.swap_pct);
        o.set_object_member ("mem", m);

        var tl = new Json.Array ();
        foreach (var t in temps) {
            var e = new Json.Array ();
            e.add_string_element (t.label);
            e.add_int_element (t.value);
            e.add_element (ints (t.limits));
            tl.add_array_element (e);
        }
        o.set_array_member ("temps", tl);
        o.set_member ("gpu", gpu_dict (gpu));
        var dl = new Json.Array ();
        foreach (var d in disks) {
            var e = new Json.Array ();
            e.add_string_element (d.mount);
            e.add_double_element (d.used);
            e.add_double_element (d.total);
            e.add_int_element (d.pct);
            dl.add_array_element (e);
        }
        o.set_array_member ("disks", dl);
        o.set_member ("failed", Drawers.strings (names));
        o.set_boolean_member ("asked", before.known);

        // the busiest six, by CPU then memory
        string[] busy = {};
        foreach (var k in groups.get_keys ())
            busy += k;
        Common.stable_sort<string> (busy, (a, b) => {
            var ga = groups[a], gb = groups[b];
            if (ga.cpu != gb.cpu)
                return ga.cpu > gb.cpu ? -1 : 1;
            return ga.rss > gb.rss ? -1 : ga.rss < gb.rss ? 1 : 0;
        });
        var top = new Json.Array ();
        for (var i = 0; i < busy.length && i < 6; i++) {
            var g = groups[busy[i]];
            var e = new Json.Array ();
            e.add_string_element (busy[i]);
            e.add_double_element (Drawers.round1 (g.cpu));
            e.add_double_element (Drawers.round1 (g.rss / 1073741824.0));
            e.add_int_element (g.count);
            top.add_array_element (e);
        }
        o.set_array_member ("top", top);
        var il = new Json.Array ();
        foreach (var issue in Health.issues (mem, temps, disks, {nsys, nuser}, gpu)) {
            var e = new Json.Array ();
            e.add_string_element (issue.level);
            e.add_string_element (issue.text);
            il.add_array_element (e);
        }
        o.set_array_member ("issues", il);
        return Drawers.node_of (o);
    }

    /* Health.gpu () as JSON: {"asleep": true, "name"}, {"asleep": false, "name", "error":
     * true}, or {"asleep": false, "name", util, mem_used, mem_total, temp, power, clock};
     * null without a card. */
    Json.Node gpu_dict (Health.GpuState? g) {
        if (g == null)
            return Drawers.none ();
        var o = new Json.Object ();
        o.set_boolean_member ("asleep", g.asleep);
        o.set_string_member ("name", g.name);
        if (g.asleep)
            return Drawers.node_of (o);
        if (g.error) {
            o.set_boolean_member ("error", true);
            return Drawers.node_of (o);
        }
        foreach (var k in g.names ())
            o.set_member (k, maybe (g.get (k)));
        return Drawers.node_of (o);
    }

    public string pct_role (double p, double warn = 70, double crit = 90) {
        return p >= crit ? "red" : p >= warn ? "yellow" : "teal";
    }

    /* A value's colour: yellow or red for a status; a value that's fine stays plain
     * (bright), as teal is for icons and captions (DESIGN.md → Colour). */
    public string? status (string role) {
        return role != "teal" ? Theme.COLORS[role] : null;
    }

    public string? tcolor (double? val, int[] limits) {
        return val != null ? status (Health.ROLE ()[Health.level (val, limits)]) : Theme.COLORS["muted"];
    }

    public string CSS () {
        return "\n.cores { margin: %dpx 0; }\n".printf (Panel.XS ());
    }

    /* "#rrggbb" → its red, green and blue (0..1). */
    public double[] rgb (string hexcol) {
        var h = hexcol.has_prefix ("#") ? hexcol.substring (1) : hexcol;
        double[] out_c = {};
        for (var i = 0; i < 6; i += 2)
            out_c += ((int) uint64.parse (h.substring (i, 2), 16)) / 255.0;
        return out_c;
    }

    /* A rectangle with corners of radius r (cairo has no such shape). */
    public void rounded (Cairo.Context cr, double x, double y, double w, double h, double r) {
        cr.new_sub_path ();
        cr.arc (x + w - r, y + r, r, -Math.PI / 2, 0);
        cr.arc (x + w - r, y + h - r, r, 0, Math.PI / 2);
        cr.arc (x + r, y + h - r, r, Math.PI / 2, Math.PI);
        cr.arc (x + r, y + r, r, Math.PI, 3 * Math.PI / 2);
        cr.close_path ();
    }

    /* One thin vertical bar per CPU thread (drawn, so 32 of them fit in a column). */
    public Gtk.DrawingArea cores (int[] threads) {
        var area = new Gtk.DrawingArea ();
        area.content_height = Theme.SIZE["control"];
        area.hexpand = true;
        area.add_css_class ("cores");
        int[] use = threads;
        area.set_draw_func ((a, cr, w, h) => draw_cores (cr, w, h, use));
        return area;
    }

    /* Each thread's bar, w wide and h high in all: its use from the bottom, the trough above. */
    public void draw_cores (Cairo.Context cr, int w, int h, int[] use) {
        var trough = rgb (Theme.COLORS["border"]);
        var n = use.length > 0 ? use.length : 1;
        var gap = Panel.XXS ();   // between the bars, like rows of a list
        var bw = double.max (1.0, (w - gap * (n - 1)) / (double) n);
        var r = double.min (Theme.RADIUS, bw / 2);   // the one radius, as far as a thin bar allows
        for (var i = 0; i < use.length; i++) {
            var u = use[i];
            var x = i * (bw + gap);
            cr.set_source_rgb (trough[0], trough[1], trough[2]);
            rounded (cr, x, 0, bw, h, r);
            cr.fill ();
            var fill = u > 0 ? double.max (1.0, h * u / 100.0) : 0;
            if (fill != 0) {
                var c = rgb (Theme.COLORS[pct_role (u, 60, 90)]);
                cr.set_source_rgb (c[0], c[1], c[2]);
                rounded (cr, x, h - fill, bw, fill, double.min (r, fill / 2));
                cr.fill ();
            }
        }
    }

    int[] ints_of (Json.Node? n) {
        int[] out_i = {};
        foreach (var e in Common.elements (n))
            out_i += (int) Drawers.num (e);
        return out_i;
    }

    double? maybe_num (Json.Node? n) {
        return n == null || n.is_null () ? null : (double?) Drawers.num (n);
    }

    /* list[i] as a number; 0 past its end (a /proc/loadavg cut short). */
    double nth_num (Json.Node[] list, int i) {
        return i < list.length ? Drawers.num (list[i]) : 0;
    }

    public Gtk.Widget?[] processor (Json.Node d) {
        var cpu = Drawers.whole (d, "cpu");
        var psi = maybe_num (Drawers.at (Drawers.at (d, "psi"), "cpu"));
        var load = Drawers.items (d, "load");
        var threads = ints_of (Drawers.at (d, "threads"));
        var freq = Drawers.number (d, "freq");
        return {Panel.section ("Processor"),
                Panel.kv ("Usage", "%s%%  of %d thread%s".printf (cpu.to_string (), threads.length, threads.length != 1 ? "s" : ""),
                          status (pct_role (cpu)),
                          true),
                cores (threads),
                Panel.kv ("Load 1 / 5 / 15 min", "%s  %s  %s".printf (Common.fixed (nth_num (load, 0), 1),
                                                                      Common.fixed (nth_num (load, 1), 1),
                                                                      Common.fixed (nth_num (load, 2), 1)),
                          null, true),
                freq != 0 ? Panel.kv ("Clock (average)", Common.fixed (freq, 1) + " GHz", null, true) : null,
                psi != null ? Panel.kv ("Waiting for CPU", Common.fixed (psi, 0) + "% of the time",
                                        psi >= 1 ? status (pct_role (psi, 20, 50)) : null, true) : null};
    }

    public Gtk.Widget?[] memory (Json.Node d) {
        var m = Drawers.at (d, "mem");
        var psi = maybe_num (Drawers.at (Drawers.at (d, "psi"), "memory"));
        var used_pct = 100 - Drawers.number (m, "avail_pct");
        var swap_used = Drawers.number (m, "swap_used");
        return {Panel.section ("Memory"),
                Panel.kv ("In use", "%s / %s GiB".printf (Common.fixed (Drawers.number (m, "used"), 1),
                                                          Common.fixed (Drawers.number (m, "total"), 0)),
                          status (pct_role (used_pct, 85, 95)), true),
                Panel.meter (used_pct / 100, pct_role (used_pct, 85, 95)),
                Panel.kv ("Available", "%s GiB  (%s GiB cache)".printf (Common.fixed (Drawers.number (m, "avail"), 1),
                                                                         Common.fixed (Drawers.number (m, "cache"), 1)),
                          null, true),
                Drawers.flag (m, "swap_total")
                    ? Panel.kv ("Swap", "%s / %s GiB".printf (Common.fixed (swap_used, 1),
                                                              Common.fixed (Drawers.number (m, "swap_total"), 0)),
                                swap_used >= 0.1 ? status (pct_role (Drawers.number (m, "swap_pct"), Health.SWAP_USED[0],
                                                                     Health.SWAP_USED[1])) : null, true)
                    : null,
                psi != null && psi >= 1 ? Panel.kv ("Stalled on memory", Common.fixed (psi, 0) + "% of the time",
                                                    Theme.COLORS["yellow"], true) : null};
    }

    public Gtk.Widget?[] graphics (Json.Node? g) {
        if (!Common.truthy (g))
            return {};
        var name = Drawers.text (g, "name");
        if (Drawers.flag (g, "asleep"))
            return {Panel.section ("Graphics"), Panel.kv (name, "Asleep (powered down)", Theme.COLORS["muted"])};
        if (Drawers.flag (g, "error"))
            return {Panel.section ("Graphics"), Panel.kv (name, "No reading", Theme.COLORS["muted"])};
        var util = maybe_num (Drawers.at (g, "util"));
        Gtk.Widget?[] out_w = {Panel.section ("Graphics"),
                               Panel.kv (name, util != null ? Common.fixed (util, 0) + "% busy" : "—",
                                         status (pct_role (util ?? 0)), true)};
        var mem_total = Drawers.number (g, "mem_total");
        if (mem_total != 0) {
            var mem_used = Drawers.number (g, "mem_used");
            out_w += Panel.kv ("Video memory", "%s / %s GiB".printf (Common.fixed (mem_used / 1024, 1),
                                                                     Common.fixed (mem_total / 1024, 0)), null, true);
            out_w += Panel.meter (mem_used / mem_total, pct_role (100 * mem_used / mem_total));
        }
        var temp = maybe_num (Drawers.at (g, "temp"));
        if (temp != null)
            out_w += Panel.kv ("Temperature", Common.fixed (temp, 0) + " °C", tcolor (temp, Health.GPU_TEMP), true);
        var power = maybe_num (Drawers.at (g, "power"));
        if (power != null)
            out_w += Panel.kv ("Power draw", Common.fixed (power, 0) + " W", null, true);
        return out_w;
    }

    public Gtk.Widget?[] temperatures (Json.Node d) {
        var temps = Drawers.items (d, "temps");
        if (temps.length == 0)
            return {};
        Gtk.Widget?[] out_w = {Panel.section ("Temperatures")};
        foreach (var t in temps) {
            var e = Common.elements (t);
            var val = Drawers.num (e[1]);
            out_w += Panel.kv (Drawers.str (e[0]), Drawers.str (e[1]) + " °C", tcolor (val, ints_of (e[2])), true);
        }
        return out_w;
    }

    public Gtk.Widget?[] disks (Json.Node d) {
        Gtk.Widget?[] out_w = {Panel.section ("Disks")};
        foreach (var disk in Drawers.items (d, "disks")) {
            var e = Common.elements (disk);
            var mnt = Drawers.str (e[0]);
            var used = Drawers.num (e[1]), total = Drawers.num (e[2]), pct = Drawers.num (e[3]);
            var sysdisk = mnt in Health.SYSTEM_MOUNTS;
            var role = sysdisk ? Health.ROLE ()[Health.level (pct, Health.DISK_USED)] : "teal";
            var size = total >= 1024 ? Common.fixed (total / 1024, 1) + " TiB" : Common.fixed (total, 0) + " GiB";
            out_w += Panel.kv (mnt, "%s%%  of %s  ·  %s GiB free".printf (Drawers.str (e[3]), size,
                                                                           Common.fixed (total - used, 0)),
                               sysdisk && role != "teal" ? Theme.COLORS[role] : null, true);
            out_w += Panel.meter (pct / 100, role);
        }
        return out_w;
    }

    public Gtk.Widget?[] busiest (Json.Node d) {
        Gtk.Widget?[] out_w = {Panel.section ("Busiest programs")};
        foreach (var p in Drawers.items (d, "top")) {
            var e = Common.elements (p);
            var name = Drawers.str (e[0]);
            var cpu_p = Drawers.num (e[1]), mem_g = Drawers.num (e[2]);
            var n = (int) Drawers.num (e[3]);
            out_w += Panel.kv (n > 1 ? @"$name  ×$n" : name,
                               "%s%% CPU  ·  %s GiB".printf (Common.fixed (cpu_p, 0), Common.fixed (mem_g, 1)),
                               cpu_p >= 25 ? status (pct_role (cpu_p, 25, 60)) : null, true);
        }
        return out_w;
    }

    Gtk.Box column (Gtk.Widget?[] a, Gtk.Widget?[] b, Gtk.Widget?[] c) {
        Gtk.Widget?[] all = {};
        foreach (var w in a)
            all += w;
        foreach (var w in b)
            all += w;
        foreach (var w in c)
            all += w;
        return Panel.vbox (all);
    }

    public Gtk.Widget build (Json.Node? d) {
        var issue_nodes = Drawers.items (d, "issues");
        Health.Issue[] issues = {};
        foreach (var i in issue_nodes)
            issues += new Health.Issue (Drawers.nth (i, 0), Drawers.nth (i, 1));
        var lv = Health.worst (issues);
        string big, sub;
        if (issues.length > 0) {
            var n = issues.length;
            big = lv == "warning" ? "Attention" : "Trouble";
            sub = "%d thing%s to look at".printf (n, n > 1 ? "s" : "");
        } else {
            big = "All good";
            sub = Drawers.text (d, "model");
        }
        var box = Panel.vbox ({Panel.header (Health.ICON, "Health", Drawers.text (d, "up"))});
        box.append (Panel.hero (big, sub, status (Health.ROLE ()[lv])));
        if (issues.length > 0) {
            Gtk.Widget[] rows = {};
            foreach (var i in issues)
                rows += Panel.item (Health.ICON_WARN, i.text, "", "", false, null, Theme.COLORS[Health.ROLE ()[i.level]]);
            box.append (Drawers.below (Panel.item_list (rows), Panel.S ()));
        }

        var left = column (processor (d), memory (d), graphics (Drawers.at (d, "gpu")));
        var right = column (temperatures (d), disks (d), busiest (d));
        var both = Panel.hbox ({left, right}, Panel.XL ());
        both.homogeneous = true;
        box.append (both);

        box.append (Panel.section ("Services"));
        var failed = Drawers.items (d, "failed");
        if (failed.length > 0) {
            Gtk.Widget[] rows = {};
            foreach (var n in failed)
                rows += Panel.item (Health.ICON_WARN, Drawers.str (n), "Failed", "", false, null, Theme.COLORS["yellow"]);
            box.append (Panel.item_list (rows));
        } else if (Drawers.at (d, "asked") != null && !Drawers.flag (d, "asked")) {
            box.append (Panel.kv ("systemd", "It doesn't answer", Theme.COLORS["yellow"]));
        } else {
            box.append (Panel.kv ("systemd", "No failed services", Theme.COLORS["green"]));
        }

        Gtk.Widget?[] failed_button = {};
        if (failed.length > 0)
            failed_button += Panel.button ("Failed services", () => Panel.popup ("healthlog", "Failed services",
                                                                                 {"bash", "-c", Health.FAILED_SERVICES ()}));
        box.append (Panel.footer ({   // the footer's flat buttons: the drawer's rare actions
            Panel.button ("btop", () => Panel.popup ("sysmon", "System monitor", {"btop"})),
            Panel.button ("Errors this boot", () => Panel.popup ("healthlog", "Errors this boot",
                                                                 {"bash", "-c", Health.ERRORS_THIS_BOOT}))
        }, failed_button));
        return box;
    }

    /* How the desktop opens it (drawers.vala), a wide drawer: two drawers wide. Afresh: its
     * first CPU reading taken now. */
    public Drawers.Spec DRAWER () {
        var before = new Before ();
        Theme.load ();
        return new Drawers.Spec () { get = () => read (before), build = build, interval = 2000,
                                     width = 2 * Theme.SIZE["drawer"], css = CSS () };
    }
}
