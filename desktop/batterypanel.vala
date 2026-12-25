/* The battery drawer: charge, time left, power draw, health.
 * Opened by clicking the bar's battery; again (or Esc) closes it. */
namespace Batterypanel {
    /* Battery.state () as JSON (null without a battery), the noisy readings rounded
     * so the drawer only redraws on real changes, and the power profile. */
    public Json.Node? get () throws Error {
        var st = Battery.state ();
        if (st == null)
            return Drawers.none ();
        var o = new Json.Object ();
        o.set_string_member ("path", st.path);
        o.set_boolean_member ("ac", st.ac);
        o.set_int_member ("cap", st.cap);
        o.set_string_member ("status", st.status);
        o.set_double_member ("now", Drawers.round1 (st.now));
        o.set_double_member ("full", Drawers.round1 (st.full));
        o.set_double_member ("design", Drawers.round1 (st.design));
        o.set_double_member ("watts", Drawers.round1 (st.watts));
        set_maybe (o, "health", st.health);
        set_maybe (o, "cycles", st.cycles);
        set_maybe (o, "limit", st.limit);
        o.set_string_member ("model", st.model);
        o.set_boolean_member ("charging", st.charging);
        o.set_boolean_member ("holding", st.holding);
        var profile = Battery.profile ();
        if (profile != null)
            o.set_string_member ("profile", profile);
        else
            o.set_null_member ("profile");
        return Drawers.node_of (o);
    }

    void set_maybe (Json.Object o, string key, int? v) {
        if (v != null)
            o.set_int_member (key, v);
        else
            o.set_null_member (key);
    }

    public void set_profile (string name) {
        Panel.sh ({"powerprofilesctl", "set", name});
        Drawers.refresh (200);
    }

    /* The readings Battery.look () goes by, from get ()'s data. */
    Battery.State state_of (Json.Node st) {
        var s = new Battery.State ();
        s.cap = (int) Drawers.whole (st, "cap");
        s.status = Drawers.text (st, "status");
        s.charging = Drawers.flag (st, "charging");
        s.holding = Drawers.flag (st, "holding");
        s.ac = Drawers.flag (st, "ac");
        return s;
    }

    public Gtk.Widget build (Json.Node? st) {
        if (!Common.truthy (st))
            return Panel.vbox ({Panel.header (Battery.NONE, "Battery"),
                                Panel.hero ("None", "No battery found", Theme.COLORS["muted"])});
        var look = Battery.look (state_of (st));
        var icon = look[0], role = look[1], sub = look[3];
        var color = role != "teal" ? Theme.COLORS[role] : null;   // a colour only for a status (charging, low)
        var cap = Drawers.whole (st, "cap");
        var watts = Drawers.number (st, "watts");
        var now = Drawers.number (st, "now"), full = Drawers.number (st, "full"), design = Drawers.number (st, "design");
        var limit = Drawers.whole (st, "limit");

        var box = Panel.vbox ({Panel.header (icon, "Battery", Drawers.text (st, "model"))});
        box.append (Panel.hero (@"$cap%", sub, color));
        box.append (Panel.meter (cap / 100.0, role));

        box.append (Panel.section ("Now"));
        if (Drawers.flag (st, "charging") && watts > 0.1 && full > now)
            box.append (Panel.kv ("Full in", Battery.hm ((full - now) / watts), null, true));
        else if (!Drawers.flag (st, "ac") && watts > 0.1)
            box.append (Panel.kv ("Time left", Battery.hm (now / watts), color, true));
        else if (Drawers.flag (st, "holding") && Drawers.text (st, "status") == "Not charging")
            box.append (Panel.kv ("Charging", "Paused at %s%%".printf ((limit != 0 ? limit : cap).to_string ()),
                                  Theme.COLORS["muted"]));
        box.append (Panel.kv ("Power draw", watts > 0.1 ? Common.fixed (watts, 1) + " W" : "—", null, true));
        box.append (Panel.kv ("Stored", "%s / %s Wh".printf (Common.fixed (now, 0), Common.fixed (full, 0)), null, true));
        if (limit != 0)
            box.append (Panel.kv ("Charge limit", @"$limit%"));

        var profile = Drawers.text (st, "profile");
        if (profile != "") {
            box.append (Panel.section ("Power mode"));
            Gtk.Button[] pills = {};
            for (var i = 0; i < Battery.PROFILES.length[0]; i++) {
                var name = Battery.PROFILES[i, 0];
                pills += Panel.pill (Battery.PROFILES[i, 1], () => set_profile (name), name == profile);
            }
            box.append (Panel.pill_row (pills, false));   // "Performance" whole at a larger text size
        }

        box.append (Panel.section ("Health"));
        var h = Drawers.whole (st, "health");
        if (h != 0) {
            var health_role = h >= Common.BATTERY_WORN ? "green" : h >= Common.BATTERY_WORN_OUT ? "yellow" : "red";
            box.append (Panel.kv ("Capacity", "%s%% of %s Wh design".printf (h.to_string (), Common.fixed (design, 0)),
                                  Theme.COLORS[health_role]));
            box.append (Panel.meter (h / 100.0, health_role));
        }
        var cycles = Drawers.whole (st, "cycles");
        if (cycles != 0)
            box.append (Panel.kv ("Cycles", cycles.to_string ()));
        return box;
    }

    /* How the desktop opens it (drawers.vala). */
    public Drawers.Spec DRAWER () {
        return new Drawers.Spec () { get = get, build = build, interval = 5000 };
    }
}
