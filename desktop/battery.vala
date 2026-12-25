/* The bar's battery item, which follows udev: bard runs it, and
 * `battery` prints it once. (state () and look () are also the battery drawer's)
 *
 *   battery    its view, once */
namespace Battery {
    public const string DOC = """battery prints the bar's battery item, which follows udev.

  battery           print it once, as the bar shows it: one JSON line
  battery --help    this text

The bar follows it while the desktop runs, and the battery drawer reads the same.""";

    /* The tests' seam: a folder that stands in for / when reading /sys (null: the real one). */
    public string? FS_ROOT;

    // battery-outline, battery-10 … battery-90, battery (md)
    public const string[] ICONS = {"\xf3\xb0\x82\x8e", "\xf3\xb0\x81\xba", "\xf3\xb0\x81\xbb", "\xf3\xb0\x81\xbc",
                                   "\xf3\xb0\x81\xbd", "\xf3\xb0\x81\xbe", "\xf3\xb0\x81\xbf", "\xf3\xb0\x82\x80",
                                   "\xf3\xb0\x82\x81", "\xf3\xb0\x82\x82", "\xf3\xb0\x81\xb9"};
    public const string CHARGING = "\xf3\xb0\x82\x84";   // U+F0084
    public const string PLUGGED = "\xf3\xb0\x9a\xa5";    // U+F06A5
    public const string NONE = "\xf3\xb0\x82\x91";       // U+F0091
    public const int WARN = 25;
    public const int CRIT = 10;

    string sys (string path) {
        return (FS_ROOT ?? "") + path;
    }

    /* A file's whole number, or null. */
    int? read_int (string path) {
        var v = Common.read_int (path);
        return v != null && v >= int.MIN && v <= int.MAX ? (int?) v : null;
    }

    public string hm (double hours) {
        var m = (int) Math.rint (hours * 60);
        return m >= 60 ? "%dh %02dm".printf (Common.floordiv (m, 60), Common.floormod (m, 60)) : @"$m min";
    }

    /* Battery readings (state ()). */
    public class State : Object {
        public string path;
        public bool ac;
        public int cap;
        public string status;
        public double now;          // Wh
        public double full;
        public double design;
        public double watts;
        public int? health;         // % of the design capacity, null without one
        public int? cycles;
        public int? limit;          // charge_control_end_threshold
        public string model;
        public bool charging;
        public bool holding;        // on the charger, but not charging (full, held at a limit, or it doesn't say)
    }

    /* The names in a /sys folder that start with `prefix`, A to Z (glob's PREFIX*). */
    string[] named (string dir, string prefix) {
        string[] out_names = {};
        try {
            var d = Dir.open (dir);
            string? name;
            while ((name = d.read_name ()) != null)
                if (name.has_prefix (prefix))
                    out_names += name;
        } catch (FileError e) {
        }
        qsort_with_data<string> (out_names, sizeof (string), (a, b) => strcmp (a, b));
        return out_names;
    }

    /* Which of two batteries' words counts for both: the lowest. */
    int rank (string status) {
        switch (status) {
            case "Charging": return 0;
            case "Discharging": return 1;
            case "Not charging": return 2;
            case "Full": return 3;
            default: return 4;   // "Unknown": the other one knows more
        }
    }

    /* Battery readings, or null without a battery: two (some ThinkPads) are added up, and
     * the model, cycles and limit are the first one's. Also the battery drawer's. */
    public State? state () {
        var supplies = sys ("/sys/class/power_supply");
        var bats = named (supplies, "BAT");
        if (bats.length == 0)
            return null;
        var bat = "/sys/class/power_supply/" + bats[0];
        var at = sys (bat);
        var ac = false;
        foreach (var a in named (supplies, "A"))
            if (read_int (@"$supplies/$a/online") == 1)
                ac = true;
        var st = new State ();
        st.path = bat;
        st.ac = ac;
        st.status = "";
        foreach (var one in bats) {
            var here = @"$supplies/$one";
            var status = Common.read (@"$here/status");
            if (status == null || status == "")
                status = "Unknown";
            // two are one to you: it charges or drains when either does, and is full when both are
            if (st.status == "" || rank (status) < rank (st.status))
                st.status = status;
            // Energy (µWh/µW) or charge (µAh/µA × V): drivers give one or the other
            var volt = (read_int (@"$here/voltage_now") ?? 0) / 1e6;
            if (read_int (@"$here/energy_now") != null) {
                st.now += (read_int (@"$here/energy_now") ?? 0) / 1e6;                // Wh
                st.full += (read_int (@"$here/energy_full") ?? 0) / 1e6;
                st.design += (read_int (@"$here/energy_full_design") ?? 0) / 1e6;
                st.watts += (read_int (@"$here/power_now") ?? 0) / 1e6;
            } else {
                st.now += (read_int (@"$here/charge_now") ?? 0) / 1e6 * volt;
                st.full += (read_int (@"$here/charge_full") ?? 0) / 1e6 * volt;
                st.design += (read_int (@"$here/charge_full_design") ?? 0) / 1e6 * volt;
                st.watts += (read_int (@"$here/current_now") ?? 0) / 1e6 * volt;
            }
        }
        st.cap = bats.length > 1 && st.full > 0 ? int.min (100, (int) Math.rint (st.now / st.full * 100))
                                                : read_int (@"$at/capacity") ?? 0;
        st.health = st.design != 0 ? (int?) (int) Math.rint (st.full / st.design * 100) : null;
        st.cycles = read_int (@"$at/cycle_count");
        st.limit = read_int (@"$at/charge_control_end_threshold");
        string[] model = {};
        foreach (var part in new string?[] {Common.read (@"$at/manufacturer"), Common.read (@"$at/model_name")})
            if (part != null && part != "")
                model += part;
        st.model = string.joinv (" ", model);
        st.charging = st.status == "Charging";
        st.holding = ac && !st.charging && st.status != "Discharging";
        return st;
    }

    // power-profiles-daemon modes, in drawer order: {name, pill label}
    public const string[,] PROFILES = {{"power-saver", "Saver"}, {"balanced", "Balanced"},
                                       {"performance", "Performance"}};

    /* The active power profile, or null without power-profiles-daemon. */
    public string? profile () {
        var p = Common.cmd_out ({"powerprofilesctl", "get"}).strip ();
        return p != "" ? p : null;
    }

    /* {icon, colour role, css class, subtitle} for a state (). */
    public string[] look (State st) {
        var cap = st.cap;
        if (st.charging)
            return {CHARGING, "green", "charging", "Charging"};
        if (st.holding)
            return {PLUGGED, "green", "plugged",
                    st.status == "Full" ? "Plugged in · full"
                    : st.status == "Not charging" ? "Plugged in · not charging" : "Plugged in"};
        var color = cap <= CRIT ? "red" : cap <= WARN ? "yellow" : "teal";
        var cls = cap <= CRIT ? "critical" : cap <= WARN ? "warning" : "discharging";
        return {ICONS[int.min (10, Common.floordiv (cap, 10))], color, cls, "On battery"};
    }

    /* {icon, text, class} for the bar. */
    public string[] view () {
        var st = state ();
        if (st == null)
            return {NONE, "", "none"};
        var l = look (st);
        return {l[0], @"$(st.cap)%", l[2]};
    }

    /* bard: udev says at once when the charger is plugged in or out; the percentage is
     * also read again every minute, as not every battery driver sends events for it. */
    public void run (Common.Show show) throws Error {
        Common.watch ({"udevadm", "monitor", "--udev", "--subsystem-match=power_supply"},
                      () => show (view ()), null, 60);
    }

#if BATTERY_MAIN
    int main (string[] args) {
        Common.command (args, DOC);
        Common.print_view (view ());
        return 0;
    }
#endif
}
