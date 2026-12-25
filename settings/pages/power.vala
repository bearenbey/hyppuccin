/* Power: power mode, battery, keep awake, idle timers (rice.toml [idle]), suspend
 * (rice.toml [power]) and the session. The live view's data is
 * power_get ()'s, as JSON. */
namespace PagePower {
    void set_int (Json.Object o, string key, int? v) {
        if (v != null)
            o.set_int_member (key, (!) v);
        else
            o.set_null_member (key);
    }

    void set_int64 (Json.Object o, string key, int64? v) {
        if (v != null)
            o.set_int_member (key, (!) v);
        else
            o.set_null_member (key);
    }

    public Json.Node? power_get () throws GLib.Error {
        var st = Battery.state ();
        int64? end;
        var active = Idle.status (out end);
        var d = new Json.Object ();
        if (st != null) {
            var b = new Json.Object ();
            b.set_string_member ("path", st.path);
            b.set_boolean_member ("ac", st.ac);
            b.set_int_member ("cap", st.cap);
            b.set_string_member ("status", st.status);
            b.set_double_member ("now", Drawers.round1 (st.now));
            b.set_double_member ("full", Drawers.round1 (st.full));
            b.set_double_member ("design", Drawers.round1 (st.design));
            b.set_double_member ("watts", Drawers.round1 (st.watts));
            set_int (b, "health", st.health);
            set_int (b, "cycles", st.cycles);
            set_int (b, "limit", st.limit);
            b.set_string_member ("model", st.model);
            b.set_boolean_member ("charging", st.charging);
            b.set_boolean_member ("holding", st.holding);
            d.set_object_member ("bat", b);
        } else {
            d.set_null_member ("bat");
        }
        var profile = Battery.profile ();
        if (profile != null)
            d.set_string_member ("profile", profile);
        else
            d.set_null_member ("profile");
        d.set_boolean_member ("ppd", Environment.find_program_in_path ("powerprofilesctl") != null);
        d.set_boolean_member ("awake", active);
        set_int64 (d, "until", end);
        set_int64 (d, "dur", Idle.duration ());
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (d);
        return node;
    }

    /* seconds: 0 until turned off. */
    public void keep_awake (int seconds = 0, bool on = true) {
        if (on)
            Idle.start (seconds);
        else
            Idle.stop ();
        Common.bar_signal ();   // the bar shows the keep-awake item's new state now
        Core.live_refresh (false, 300);
    }

    /* The battery's state () back from the live view's data, for Battery.look (). */
    Battery.State state_of (Json.Object b) {
        var st = new Battery.State ();
        st.path = Core.text (b, "path");
        st.ac = Core.flag (b, "ac");
        st.cap = (int) Core.whole (b, "cap");
        st.status = Core.text (b, "status");
        st.now = Core.number (b, "now");
        st.full = Core.number (b, "full");
        st.design = Core.number (b, "design");
        st.watts = Core.number (b, "watts");
        st.model = Core.text (b, "model");
        st.charging = Core.flag (b, "charging");
        st.holding = Core.flag (b, "holding");
        return st;
    }

    public Gtk.Widget battery_group (Json.Object b) {
        Theme.load ();
        var w = Core.number (b, "watts");
        var now = Core.number (b, "now");
        string sub;
        if (Core.flag (b, "charging"))
            sub = "Charging" + (w != 0 ? " · %s to full".printf (Battery.hm ((Core.number (b, "full") - now) / w)) : "");
        else if (Core.flag (b, "holding"))
            sub = Core.text (b, "status") == "Unknown" ? "Plugged in" : "Plugged in, not charging";
        else if (w != 0)
            sub = "On battery · %s left".printf (Battery.hm (now / w));
        else
            sub = Core.text (b, "status");
        var looks = Battery.look (state_of (b));   // the bar's and the drawer's glyph and colour
        Gtk.Widget?[] rows = {Ui.row ("%s%%".printf (Core.whole (b, "cap").to_string ()), sub, {}, looks[0],
                                      Theme.COLORS[looks[1]], false, true)};
        if (Core.flag (b, "health"))
            rows += Ui.row ("Health", "Capacity now compared to when it was new",
                            {Ui.value ("%s%%".printf (Core.whole (b, "health").to_string ()))});
        if (Core.flag (b, "cycles"))
            rows += Ui.row ("Charge cycles", null, {Ui.value (Core.whole (b, "cycles").to_string ())});
        if (w != 0)
            rows += Ui.row ("Power draw", null, {Ui.value ("%.1f W".printf (w), null, true)});
        if (Core.flag (b, "limit"))
            rows += Ui.row ("Charge limit", "Set by the firmware", {Ui.value ("%s%%".printf (Core.whole (b, "limit").to_string ()))});
        if (Core.text (b, "model") != "")
            rows += Ui.row ("Battery", null, {Ui.value (Core.text (b, "model"))});
        return Ui.group ("Battery", rows);
    }

    public Gtk.Widget power_build (Json.Node? data) {
        Theme.load ();
        Json.Object d = data != null && data.get_node_type () == Json.NodeType.OBJECT ? data.get_object () : new Json.Object ();
        var box = Panel.vbox ({});
        var prof = Core.text (d, "profile");
        if (prof != "") {
            string what;
            switch (prof) {
            case "power-saver": what = "Quieter, longer on battery"; break;
            case "balanced": what = "The default"; break;
            case "performance": what = "Fastest, for games and builds"; break;
            default: what = prof; break;
            }
            Gtk.Widget?[] pills = {};
            for (var i = 0; i < Battery.PROFILES.length[0]; i++) {
                var name = Battery.PROFILES[i, 0];
                pills += Panel.pill (Battery.PROFILES[i, 1], () => {
                    Panel.sh ({"powerprofilesctl", "set", name});
                    Core.live_refresh (false, 400);
                }, name == prof);
            }
            box.append (Ui.group ("Power mode", {Ui.row ("Power mode", what, {Panel.hbox (pills, Kit.S ())},
                                                         "\xf3\xb0\x89\x81")}));   // U+F0241
        } else if (!Core.flag (d, "ppd")) {
            box.append (Ui.group ("Power mode", {Ui.needs ("Power mode", "power-profiles-daemon")}));
        } else {
            box.append (Ui.group ("Power mode", {Ui.row (
                "Power mode", "Not running",
                {Panel.pill ("Start it", () => Core.in_popup ("rice-popup", "Power mode",
                                                              "sudo systemctl enable --now power-profiles-daemon.service",
                                                              () => Core.live_refresh (true)))},
                Ui.WARN, Theme.COLORS["yellow"])}));
        }
        var bat = Core.get (d, "bat");
        if (bat != null && bat.get_node_type () == Json.NodeType.OBJECT)
            box.append (battery_group (bat.get_object ()));

        var awake = Core.flag (d, "awake");
        var until = Core.get (d, "until");
        var dur = Core.get (d, "dur");
        string sub;
        if (awake)
            sub = Common.truthy (until) ? "On until %s".printf (Core.time_of_day ((double) until.get_int ()))
                                      : "On until you turn it off";
        else
            sub = "Off: the idle timers below apply";
        int[] secs = {30 * 60, 3600, 7200, 0};   // 0: until off
        string[] names = {"30 min", "1 hour", "2 hours", "Until off"};
        Gtk.Widget?[] pills = {};
        for (var i = 0; i < secs.length; i++) {
            var sec = secs[i];
            var same = sec == 0 ? (dur == null || dur.is_null ())
                                : (dur != null && !dur.is_null () && Common.number (dur) == sec);
            pills += Panel.pill (names[i], () => keep_awake (sec), awake && same);
        }
        box.append (Ui.group ("Keep awake", {
            Ui.row ("Keep awake", sub, {Panel.@switch (awake, (on) => keep_awake (0, on))},
                    "\xf3\xb0\x92\xb3", awake ? Theme.COLORS["yellow"] : null),   // U+F04B3
            Ui.row ("For", "The idle timers pause", {Panel.hbox (pills, Kit.S ())})
        }));
        return box;
    }

    public Gtk.Widget power_page (Window.Window win) throws GLib.Error {
        var L = Core.lead ();
        var idle = Core.table (L, "idle");
        var suspend = Core.table (L, "power");
        var on = Core.flag (suspend, "suspend");   // as the templates read it

        Gtk.Widget?[] timers = {
            Ui.row ("Dim screen after", "Minutes without input, 0 for never", {Ui.spin ("idle", "dim", Core.get (idle, "dim"), 0, 240)}),
            Ui.row ("Lock after", "Minutes, 0 for never", {Ui.spin ("idle", "lock", Core.get (idle, "lock"), 0, 240)}),
            Ui.row ("Screens off after", "Minutes, 0 for never",
                    {Ui.spin ("idle", "screen_off", Core.get (idle, "screen_off"), 0, 240)})
        };
        if (on)
            timers += Ui.row ("Suspend after", "Minutes, 0 for never",
                              {Ui.spin ("power", "suspend_after", Core.get (suspend, "suspend_after"), 0, 240)});
        Gtk.Widget?[] session = {Panel.pill ("Lock", () => Panel.sh ({Path.build_filename (Core.ROOT (), "hypr/scripts/lock.sh")}))};
        if (on)
            session += Panel.pill ("Suspend", () => Panel.sh ({"systemctl", "suspend"}));   // hypridle locks first
        session += Ui.confirm_button ("Log out", {"sh", "-c", "hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'"});
        session += Ui.confirm_button ("Reboot", {"systemctl", "reboot"});
        session += Ui.confirm_button ("Shut down", {"systemctl", "poweroff"});
        return Ui.page ("Power", "Power mode, battery, staying awake, idle timers, suspend and the session.", {
            Ui.embedded (power_get, power_build, 3000),
            Ui.group ("When idle", timers),
            Ui.group ("Suspend", {
                Ui.row ("Suspend", "Some computers wake to a black screen (often with NVIDIA or a dock)",
                        {Panel.@switch (on, (state) => {
                            Core.save ("power", "suspend", Core.bool_value (state));
                            Core.later (() => {   // the rows below follow the switch
                                if (win.stack.get_visible_child_name () == "power")
                                    win.reload ("power");
                                else   // you've gone to another page: it stays, and this one is new when you're back
                                    win.forget ("power");
                            }, 150);
                        })}, "\xf3\xb0\xa4\x84"),   // U+F0904
                Ui.row ("Closing the lid", on ? "Only locks while another screen is connected" : null,
                        {Ui.value (on ? "Suspends" : "Locks the screen")})
            }),
            Ui.group ("Session", {
                Ui.row ("Lock or leave", "Two clicks for the last three", {Panel.hbox (session, Kit.S ())})
            })
        });
    }
}
