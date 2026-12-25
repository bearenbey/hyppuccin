/* The Bluetooth drawer: adapter on/off, paired devices (click to
 * connect or disconnect) with battery levels. Opened by clicking the bar's Bluetooth
 * item; again (or Esc) closes it. Settings → Bluetooth uses get (), power (), bt () and
 * pair (). */
namespace Btpanel {
    Panel.Jobs? jobs_ = null;
    Mutex guard;

    /* The commands under way ("Connecting…"), and the last failure. */
    public Panel.Jobs jobs () {
        guard.lock ();   // the drawer may open again (DRAWER ()) while a reading asks
        if (jobs_ == null)
            jobs_ = new Panel.Jobs ();
        var held = jobs_;
        guard.unlock ();
        return held;
    }

    /* {"adapter": false}, or {"adapter": true, "powered", "alias", "devices": [{"mac",
     * "name", "kind", "icon", "connected", "trusted", "battery"}], "pending", "error"}. */
    public Json.Node? get () throws Error {
        // before the switch is read: a job that ends meanwhile still counts, one that's gone was done by then
        var held = jobs ().state ();   // held: its object is the node's
        var state = held.get_object ();
        var o = new Json.Object ();
        var a = Bluetooth.adapter ();
        if (a == null) {
            o.set_boolean_member ("adapter", false);
            return Drawers.node_of (o);
        }
        var found = Bluetooth.devices ();
        var devs = found.data;   // connected ones first, then by name
        Common.stable_sort<Bluetooth.Device> (devs, (a, b) => a.connected != b.connected
                                              ? (a.connected ? -1 : 1) : strcmp (Common.lower (a.name), Common.lower (b.name)));
        var sorted = new GenericArray<Bluetooth.Device> ();
        foreach (var dev in devs)
            sorted.add (dev);
        Bluetooth.trust_paired (sorted);   // any that aren't yet, e.g. paired outside the drawer
        o.set_boolean_member ("adapter", true);
        o.set_boolean_member ("powered", a.powered);
        o.set_string_member ("alias", a.alias);
        var list = new Json.Array ();
        foreach (var dev in devs) {
            var x = new Json.Object ();
            x.set_string_member ("mac", dev.mac);
            x.set_string_member ("name", dev.name);
            x.set_string_member ("kind", dev.kind);
            x.set_string_member ("icon", dev.icon);
            x.set_boolean_member ("connected", dev.connected);
            x.set_boolean_member ("trusted", dev.trusted);
            if (dev.battery != null)
                x.set_int_member ("battery", dev.battery);
            else
                x.set_null_member ("battery");
            list.add_object_element (x);
        }
        o.set_array_member ("devices", list);
        o.set_member ("pending", state.get_member ("pending").copy ());
        o.set_string_member ("error", state.get_string_member ("error"));
        return Drawers.node_of (o);
    }

    /* bluetoothctl often exits 0 and prints "Failed to …" instead. */
    public string? bt_failed (int returncode, string stdout_text, string stderr_text) {
        if (returncode != 0 || "Failed" in stdout_text) {
            foreach (var line in Common.lines (stdout_text))
                if ("Failed" in line || "Error" in line)
                    return line;
            return "That didn't work, and Bluetooth doesn't say why. Try again.";
        }
        return null;
    }

    public void bt (string mac, string[] args, string msg) {
        string[] cmd = {"bluetoothctl"};
        foreach (var a in args)
            cmd += a;
        jobs ().run (mac, cmd, msg, 30, bt_failed);
    }

    public void power (bool state) {
        bt ("adapter", {"power", state ? "on" : "off"}, state ? "on" : "off");
    }

    public void pair () {
        // trust whatever got paired once the bluetoothctl shell is closed
        var trust = Common.quote (Common.root () + "/bin/bluetooth") + " trust";
        Panel.in_terminal ({"sh", "-c", "bluetoothctl; " + trust});
    }

    public Gtk.Widget build (Json.Node? d) {
        if (!Drawers.flag (d, "adapter"))
            return Panel.vbox ({Panel.header (Kit.glyph (0xF00B2), "Bluetooth"),
                                Panel.hero ("No adapter", "No Bluetooth controller found", Theme.COLORS["muted"])});
        var on = Drawers.flag (d, "powered");
        var box = Panel.vbox ({Panel.header (Kit.glyph (on ? 0xF00AF : 0xF00B2), "Bluetooth", null,
                                             Panel.@switch (Drawers.asked (d, "adapter", on), power))});
        var devs = Drawers.items (d, "devices");
        var conn = 0;
        foreach (var x in devs)
            if (Drawers.flag (x, "connected"))
                conn++;
        box.append (Panel.hero (Drawers.text (d, "alias"),
                                on ? (conn > 0 ? @"$conn connected" : "Nothing connected") : "Off",
                                on ? null : Theme.COLORS["muted"]));

        box.append (Panel.section ("Paired devices"));
        var pending = Drawers.at (d, "pending");
        Gtk.Widget[] rows = {};
        foreach (var x in devs) {
            var mac = Drawers.text (x, "mac");
            var p = Drawers.text (pending, mac);
            var connected = Drawers.flag (x, "connected");
            var kind = Drawers.text (x, "kind");
            var sub = p != "" ? p : connected ? @"Connected · $kind" : Common.capitalize (kind);   // one plain word
            var battery = Drawers.at (x, "battery");
            var right = battery != null && !battery.is_null () ? Drawers.str (battery) + "%" : "";
            Kit.Callback? click = null;
            if (on && p == "")
                click = () => bt (mac, {connected ? "disconnect" : "connect", mac},
                                  connected ? "Disconnecting…" : "Connecting…");
            rows += Panel.item (Drawers.text (x, "icon"), Drawers.text (x, "name"), sub, right, connected,
                                (owned) click, connected ? null : Theme.COLORS["muted"]);
        }
        box.append (Panel.item_list (rows, "No paired devices"));
        if (!on && devs.length > 0)
            box.append (Drawers.wrapped (Panel.label ("Turn Bluetooth on to connect.", {"hint"})));
        var error = Drawers.text (d, "error");
        if (error != "")
            box.append (Drawers.wrapped (Panel.label (error, {"note", "bad"})));
        if (on)   // pairing needs Bluetooth on (Offer only what works)
            box.append (Panel.footer ({}, {Panel.button (Kit.glyph (0xF0415) + "  Pair a device…", () => pair ())}));
        return box;
    }

    /* How the desktop opens it (drawers.vala), afresh: no commands under way. Settings →
     * Bluetooth uses get (), power (), bt () and pair (). */
    public Drawers.Spec DRAWER () {
        guard.lock ();
        jobs_ = null;
        guard.unlock ();
        return new Drawers.Spec () { get = get, build = build, interval = 3000 };
    }
}
