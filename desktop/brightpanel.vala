/* The brightness drawer, for the screen in use (an external
 * monitor over DDC/CI, or the laptop panel's backlight): slider, presets, look again.
 * Opened by clicking the bar's brightness item; again (or Esc) closes it. Settings →
 * Displays shows get () and build (). */
namespace Brightpanel {
    /* {"screen": Brightness.screen () as JSON or null, "v": its value or null, "dimmed",
     * "dim_after": the idle-dim delay in minutes (hypridle.conf), or null}. */
    public Json.Node? get () throws Error {
        Json.Node dim = Drawers.none ();
        foreach (var stage in Idle.stages ())
            if (stage.label == "Dim") {
                dim = new Json.Node (Json.NodeType.VALUE);
                dim.set_int (stage.minutes);
                break;
            }
        var s = Brightness.screen ();
        var o = new Json.Object ();
        o.set_member ("screen", s != null ? screen_dict (s) : Drawers.none ());
        var v = s != null ? Brightness.cached (s) : null;
        if (v != null)
            o.set_int_member ("v", v);
        else
            o.set_null_member ("v");
        o.set_boolean_member ("dimmed", FileUtils.test (Brightness.DIMMED (), FileTest.EXISTS));
        o.set_member ("dim_after", dim);
        return Drawers.node_of (o);
    }

    /* {"kind": "ddc"|"backlight", "name", "port", "bus"|"device"}, as brightness.vala has it. */
    Json.Node screen_dict (Brightness.Screen s) {
        var o = new Json.Object ();
        o.set_string_member ("kind", s.kind);
        o.set_string_member ("name", s.name);
        o.set_string_member ("port", s.port);
        if (s.kind == "ddc")
            o.set_string_member ("bus", s.bus ?? "");
        else
            o.set_string_member ("device", s.device ?? "");
        return Drawers.node_of (o);
    }

    /* The screen its JSON names. */
    Brightness.Screen screen_of (Json.Node s) {
        return new Brightness.Screen () {
            kind = Drawers.text (s, "kind"), name = Drawers.text (s, "name"), port = Drawers.text (s, "port"),
            bus = Drawers.at (s, "bus") != null ? Drawers.text (s, "bus") : null,
            device = Drawers.at (s, "device") != null ? Drawers.text (s, "device") : null
        };
    }

    /* Brightness.change () shows the value at once and coalesces slow DDC writes behind a
     * lock. s: the screen, as JSON. */
    public void set_to (Json.Node s, int v) {
        var screen = screen_of (s);
        Panel.background (() => Brightness.change (screen, (c) => v));
    }

    public void resync () {
        Panel.background (() => Brightness.resync ());
        Drawers.refresh (2500);
    }

    public Gtk.Widget look_again () {
        return Panel.footer ({Panel.button (Kit.glyph (0xF0450) + "  Look again", () => resync ())});
    }

    public Gtk.Widget build (Json.Node? d) {
        var s = Drawers.at (d, "screen");
        var have = Common.truthy (s);
        var vn = Drawers.at (d, "v");
        int? v = vn != null && !vn.is_null () ? (int?) (int) Drawers.num (vn) : null;
        var icon = Brightness.icon (v);
        var box = Panel.vbox ({Panel.header (icon, "Brightness", have ? Drawers.text (s, "name") : "")});
        if (v == null) {
            box.append (Panel.hero ("--", !have ? "No screen with adjustable brightness"
                                               : "Monitor not answering over DDC/CI", Theme.COLORS["muted"]));
            box.append (Drawers.wrapped (Panel.label ("Turn on DDC/CI in the screen's own menu, then Look again.",
                                                      {"hint"})));
            box.append (look_again ());
            return box;
        }

        var ddc = Drawers.text (s, "kind") == "ddc";
        var port = Drawers.text (s, "port");
        var how = ddc ? "DDC/CI" : "backlight";
        box.append (Panel.hero (@"$v%", Drawers.flag (d, "dimmed") ? "Idle-dimmed right now" : @"$port · $how"));
        box.append (Panel.section ("Level"));
        box.append (Panel.slider_row (icon, (int) v, (x) => set_to (s, x), 0, 100, 5, {}, null, null, null, null,
                                      Theme.COLORS["teal"]));
        Gtk.Button[] pills = {};
        foreach (var p in Brightness.PRESETS) {
            var at = p;
            pills += Panel.pill (@"$at%", () => {
                set_to (s, at);
                Drawers.refresh (300);
            }, at == v);
        }
        box.append (Drawers.below (Panel.pill_row (pills), Panel.S ()));

        box.append (Panel.section ("Screen"));
        box.append (Panel.kv ("Display", ddc ? "%s · DDC/CI bus %s".printf (port, Drawers.text (s, "bus"))
                                             : "%s · backlight %s".printf (port, Drawers.text (s, "device"))));
        if (Drawers.flag (d, "dim_after"))
            box.append (Panel.kv ("Idle dim", "%d%% after %s min".printf (Brightness.DIM_LEVEL,
                                                                          Drawers.text (d, "dim_after"))));
        if (ddc)
            box.append (Drawers.wrapped (Panel.label ("Changes take a moment: DDC/CI is slow.", {"hint"})));
        box.append (look_again ());
        return box;
    }

    /* How the desktop opens it (drawers.vala). Settings → Displays shows get () and build (). */
    public Drawers.Spec DRAWER () {
        return new Drawers.Spec () { get = get, build = build, interval = 2000 };
    }
}
