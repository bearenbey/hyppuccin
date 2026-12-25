/* The night light drawer (hyprsunset): on/off, warmth slider,
 * presets. Opened by clicking the bar's night light; again (or Esc) closes it. Settings →
 * Night light shows get () and build (). */
namespace Nightpanel {
    public const int[] PRESETS = {3000, 3500, 4000, 4500, 5000};
    public const string WARMTH = "\xf3\xb0\x94\x8f";   // U+F050F md-thermometer: the sun is night light's "off" (Nightlight.OFF)

    /* The tests' seam: what turns hyprsunset on or off (null: Nightlight.toggle, which
     * stops every hyprsunset there is, so a test never reaches it). */
    public delegate void Turn (bool on);
    public Turn? turn = null;

    public Json.Node? get () throws Error {
        var o = new Json.Object ();
        o.set_boolean_member ("on", Nightlight.running ());
        o.set_int_member ("temp", Nightlight.temp ());
        return Drawers.node_of (o);
    }

    public void set_temp (int t, bool on) {
        Nightlight.save (t);
        if (on)
            Panel.sh ({"hyprctl", "hyprsunset", "temperature", t.to_string ()});
        Common.bar_signal ();
    }

    public void toggle (bool state) {
        if (turn != null)
            turn (state);
        else
            Nightlight.toggle (state);
        Timeout.add (300, () => {   // hyprsunset has gone by then, and the bar looks for it
            Common.bar_signal ();
            return Source.REMOVE;
        });
        Drawers.refresh (400);
    }

    public Gtk.Widget build (Json.Node? d) {
        var on = Drawers.flag (d, "on");
        var t = (int) Drawers.whole (d, "temp");
        var box = Panel.vbox ({Panel.header (on ? Nightlight.ON : Nightlight.OFF, "Night light", null, Panel.@switch (on, toggle))});
        box.append (Panel.hero (on ? @"$(t)K" : "Off",
                                on ? Nightlight.feel (t) : "Saved warmth %dK · %s".printf (t, Common.lower (Nightlight.feel (t))),
                                Theme.COLORS[on ? "yellow" : "muted"]));

        box.append (Panel.section ("Warmth"));
        var row = Panel.slider_row (WARMTH, t, (v) => set_temp (v, on), Nightlight.MIN, Nightlight.MAX, Nightlight.STEP,
                                    {on ? "warm" : "dim"}, (v) => @"$(v)K", null, null, null, Theme.COLORS["teal"]);
        ((Gtk.Range) row.scale).inverted = true;   // warmer to the right
        box.append (row);
        Gtk.Button[] pills = {};
        foreach (var p in PRESETS) {
            var k = p;
            pills += Panel.pill (@"$(k)K", () => {
                set_temp (k, on);
                Drawers.refresh (200);
            }, k == t);
        }
        box.append (Drawers.below (Panel.pill_row (pills[0:3]), Panel.S ()));   // two rows, as keep awake's: whole at a larger text size
        box.append (Drawers.below (Panel.pill_row (pills[3:pills.length]), Panel.S ()));
        return box;
    }

    /* How the desktop opens it (drawers.vala). Settings → Night light shows get () and build (). */
    public Drawers.Spec DRAWER () {
        return new Drawers.Spec () { get = get, build = build, interval = 2000 };
    }
}
