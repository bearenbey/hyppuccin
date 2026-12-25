/* The keep-awake drawer: hold off the idle timers (dim, lock,
 * screen off) for a while or until turned off. Opened by clicking the bar's keep-awake
 * item; again (or Esc) closes it. */
namespace Idlepanel {
    string? TIME_ = null;

    /* A time of day as the bar's clock shows it (rice.toml [bar], read as the drawer opens). */
    public string TIME () {
        if (TIME_ == null)
            TIME_ = Common.time_format ();
        return TIME_;
    }

    // {name, seconds}; 0: until turned off
    public const string[] DURATION_NAMES = {"30 min", "1 hour", "2 hours", "4 hours", "Until off"};
    public const int[] DURATIONS = {1800, 3600, 7200, 14400, 0};

    /* The tests' seams: what keeps the machine awake (seconds; 0 until turned off) and what
     * stops it; null: Idle's own (systemd-inhibit). Their stop ends every keep-awake
     * inhibitor there is, so a test never reaches it. */
    public delegate void Keep (int seconds);
    public Keep? keep = null;
    public Kit.Callback? let_go = null;

    double now () {
        return get_real_time () / 1e6;
    }

    /* {"active", "end": when it stops (epoch s) or null, "duration": what it was started
     * with or null, "stages": [[name, minutes]], "others": [who]}. */
    public Json.Node? get () throws Error {
        int64? end;
        var active = Idle.status (out end);
        var o = new Json.Object ();
        o.set_boolean_member ("active", active);
        if (end != null)
            o.set_int_member ("end", end);
        else
            o.set_null_member ("end");
        var duration = end != null && end != 0 ? Idle.duration () : null;
        if (duration != null)
            o.set_int_member ("duration", duration);
        else
            o.set_null_member ("duration");
        var stages = new Json.Array ();
        foreach (var s in Idle.stages ()) {
            var e = new Json.Array ();
            e.add_string_element (s.label);
            e.add_int_element (s.minutes);
            stages.add_array_element (e);
        }
        o.set_array_member ("stages", stages);
        o.set_member ("others", Drawers.strings (Idle.others ()));
        return Drawers.node_of (o);
    }

    public void changed () {
        Common.bar_signal ();
        Drawers.refresh (300);
    }

    public void start (int seconds) {
        if (keep != null)
            keep (seconds);
        else
            Idle.start (seconds);
        changed ();
    }

    public void toggle (bool state) {
        if (state) {
            if (keep != null)
                keep (0);
            else
                Idle.start ();
        } else {
            if (let_go != null)
                let_go ();
            else
                Idle.stop ();
        }
        changed ();
    }

    public Gtk.Widget build (Json.Node? d) {
        var active = Drawers.flag (d, "active");
        var endn = Drawers.at (d, "end");
        var end = Common.truthy (endn) ? Drawers.whole (d, "end") : 0;
        var box = Panel.vbox ({Panel.header (active ? Idle.ON : Idle.OFF, "Keep awake", null,
                                             Panel.@switch (active, toggle))});
        if (active) {
            var hero = Panel.hero ("Awake", "Until turned off", Theme.COLORS["yellow"]);
            if (end != 0) {
                var until = new DateTime.from_unix_local (end).format (TIME ());
                Drawers.keep_saying ((Gtk.Label) hero.get_last_child (),
                                     () => "Until %s · %s min left".printf (until, Common.fixed (double.max ((end - now ()) / 60, 0), 0)));
            }
            box.append (hero);
        } else {
            box.append (Panel.hero ("Off", "Normal idle timers", Theme.COLORS["muted"]));
        }

        box.append (Panel.section ("Stay awake for"));
        var duration = Drawers.at (d, "duration");
        Gtk.Button[] pills = {};
        for (var i = 0; i < DURATIONS.length; i++) {
            var secs = DURATIONS[i];
            var on = active && (secs != 0 ? duration != null && !duration.is_null () && Drawers.num (duration) == secs
                                          : end == 0);
            pills += Panel.pill (DURATION_NAMES[i], () => start (secs), on);
        }
        box.append (Panel.pill_row (pills[0:3]));
        box.append (Drawers.below (Panel.pill_row (pills[3:pills.length]), Panel.S ()));

        var stages = Drawers.items (d, "stages");
        if (stages.length > 0) {
            box.append (Panel.section ("Idle timers"));
            foreach (var s in stages)
                box.append (Panel.kv (Drawers.nth (s, 0), active ? "Paused" : "After %s min".printf (Drawers.nth (s, 1)),
                                      active ? Theme.COLORS["muted"] : null));
        }
        var others = Drawers.items (d, "others");
        if (others.length > 0) {
            box.append (Panel.section ("Also held by"));
            string[] who = {};
            foreach (var o in others)
                who += Drawers.str (o);
            box.append (Drawers.wrapped (Panel.label (string.joinv (", ", who), {"subtle"}, 0)));
        }
        return box;
    }

    /* How the desktop opens it (drawers.vala), afresh: the bar's clock read again. */
    public Drawers.Spec DRAWER () {
        TIME_ = Common.time_format ();
        return new Drawers.Spec () { get = get, build = build, interval = 5000 };
    }
}
