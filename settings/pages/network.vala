/* Wi-Fi & VPN and Bluetooth: the live system through the bar
 * drawers' state readers and actions (Netpanel, Btpanel). */
namespace PageNetwork {
    const string CONNECTING = "Connecting…";

    /* s with a capital first letter, the rest as it is. */
    string first_up (string s) {
        if (s == "")
            return s;
        return s.get_char (0).toupper ().to_string () + s.substring (s.index_of_nth_char (1));
    }

    public Gtk.Widget wifi_build (Json.Node? d) {
        Theme.load ();
        var C = Theme.COLORS;
        var info = Drawers.at (d, "info");
        var p = Drawers.at (d, "pending");
        var box = Panel.vbox ({});
        var active = Drawers.at (d, "active");
        Json.Node? cur = null;
        foreach (var n in Drawers.items (d, "nets"))
            if (Drawers.nth (n, 0) == "yes") {
                cur = n;
                break;
            }
        var radio = Drawers.flag (d, "radio");
        string state_title, state_sub;
        if (!Common.truthy (active)) {
            state_title = "Offline";
            state_sub = !radio ? "Wi-Fi is off" : "Not connected";
        } else if (Drawers.flag (d, "eth")) {
            var c = Drawers.nth (active, 3);
            state_title = c != "" ? c : "Wired";
            state_sub = "Ethernet · " + Drawers.nth (active, 0);
        } else {
            state_title = Drawers.nth (active, 3);
            state_sub = cur != null ? "Wi-Fi · %s · %s%% · %s".printf (Wifi.band (Drawers.nth (cur, 3)), Drawers.nth (cur, 2),
                                                                     Drawers.nth (cur, 5))
                                    : "Wi-Fi";
        }
        var on_line = Common.truthy (active);
        Gtk.Widget?[] rows = {
            Ui.row (state_title, state_sub, {Panel.@switch (Drawers.asked (d, Netpanel.RADIO, radio), Netpanel.set_radio)},
                    on_line ? "\xf3\xb0\x96\xa9" : "\xf3\xb0\x96\xaa",   // U+F05A9, U+F05AA
                    on_line ? C["teal"] : radio ? C["red"] : C["muted"], false, true)
        };
        if (Common.truthy (info)) {
            rows += Ui.row ("IP address", null, {Ui.value (Drawers.text (info, "ip"))});
            rows += Ui.row ("Gateway", null, {Ui.value (Drawers.text (info, "gw"))});
            if (Drawers.text (info, "dns") != "")
                rows += Ui.row ("DNS", null, {Ui.value (Drawers.text (info, "dns"))});
            rows += Ui.row ("Speed", null, {Ui.value ("%s %s   %s %s".printf (Netpanel.DOWN, Drawers.text (info, "down"),
                                                                              Netpanel.UP, Drawers.text (info, "up")),
                                                      null, true)});
        }
        box.append (Ui.group ("Connection", rows));

        var profiles = Drawers.items (d, "vpn_profiles");
        if (profiles.length > 0) {
            var up = new HashTable<string, Json.Node> (str_hash, str_equal);
            foreach (var v in Drawers.items (d, "vpns"))
                up[Drawers.text (v, "name")] = v;
            Gtk.Widget?[] vrows = {};
            foreach (var pn in profiles) {
                var name = Drawers.str (pn);
                var v = up[name];
                var pend = Drawers.text (p, name);
                string sub;
                if (pend != "")
                    sub = pend;
                else if (v != null && Drawers.text (v, "ip") != "")
                    sub = "%s · %s".printf (Drawers.text (v, "kind"), Drawers.text (v, "ip"));
                else
                    sub = v != null ? Drawers.text (v, "kind") : "Off";
                var sw = Panel.@switch (pend != "" ? pend == CONNECTING : v != null, (on) => Netpanel.nm (name, {"connection", on ? "up" : "down", "id", name},
                                                                       on ? CONNECTING : "Disconnecting…"));
                sw.sensitive = pend == "";
                vrows += Ui.row (name, sub, {sw}, "\xf3\xb0\x96\x82",   // U+F0582
                                 v != null ? C["teal"] : null, v != null);
            }
            box.append (Ui.group ("VPN", vrows));
        }

        if (radio) {
            var known = Drawers.items (d, "known");
            var saved = Drawers.at (d, "saved");
            Gtk.Widget?[] nrows = {};
            var nets = Drawers.items (d, "nets");
            for (var i = 0; i < nets.length && i < 25; i++) {
                var n = nets[i];
                var on = Drawers.nth (n, 0) == "yes";
                var ssid = Drawers.nth (n, 1);
                var sig_text = Drawers.nth (n, 2);
                var sig = sig_text != "" ? int.parse (sig_text) : 0;
                var sec = Drawers.nth (n, 6);
                var secured = sec != "" && sec != "--";
                var is_known = false;
                foreach (var k in known)
                    if (Drawers.str (k) == ssid)
                        is_known = true;
                var pend = Drawers.text (p, ssid);
                string sub;
                if (pend != "") {
                    sub = pend;
                } else {
                    string[] said = {};
                    foreach (var x in new string[] {on ? "Connected" : is_known ? "Saved" : "",
                                                    secured ? "secured" : "open", @"$sig%"})
                        if (x != "")
                            said += x;
                    sub = string.joinv (" · ", said);
                }
                sub = first_up (sub);   // sentence case: "Secured · 80%" when it's first
                Gtk.Widget? action = null;   // connected: its subtitle says so
                if (!on) {
                    string? profile = Drawers.at (saved, ssid) != null ? Drawers.text (saved, ssid) : null;
                    var k = is_known;
                    action = Panel.pill ("Connect", () => Netpanel.connect (ssid, secured, k, profile), false, null,
                                         pend == "");
                }
                nrows += Ui.row (ssid, sub, {action}, Wifi.sig_icon (sig), on ? C["teal"] : null, on);
            }
            if (nrows.length == 0)
                nrows += Ui.empty ("No networks found");
            box.append (Ui.group ("Networks", nrows));
        }
        var gap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        gap.hexpand = true;
        var foot = Panel.hbox ({!radio ? null : Panel.pill ("\xf3\xb0\x91\x90  Rescan", () => {   // U+F0450
                                    Panel.sh ({"nmcli", "dev", "wifi", "rescan"});
                                    Core.live_refresh (false, 3000);
                                }),
                                gap, Panel.pill ("Advanced (nmtui)", () => Panel.in_terminal ({"nmtui"}))}, Kit.S ());
        foot.margin_top = Kit.S ();
        box.append (foot);
        var e = d != null && d.get_node_type () == Json.NodeType.OBJECT ? Ui.errors (d.get_object ()) : null;
        if (e != null)
            box.append (e);
        return box;
    }

    public Gtk.Widget bt_build (Json.Node? d) {
        Theme.load ();
        var C = Theme.COLORS;
        var box = Panel.vbox ({});
        if (!Drawers.flag (d, "adapter")) {
            box.append (Ui.group (null, {Ui.empty ("No Bluetooth adapter")}));
            return box;
        }
        var on = Drawers.flag (d, "powered");
        var devs = Drawers.items (d, "devices");
        var conn = 0;
        foreach (var x in devs)
            if (Drawers.flag (x, "connected"))
                conn++;
        var head = Ui.row (Drawers.text (d, "alias"), on ? (conn > 0 ? @"$conn connected" : "Nothing connected") : "Off",
                           {Panel.@switch (Drawers.asked (d, "adapter", on), Btpanel.power)}, on ? "\xf3\xb0\x82\xaf" : "\xf3\xb0\x82\xb2",   // U+F00AF, U+F00B2
                           on ? C["teal"] : C["muted"], false, true);
        box.append (Ui.group ("Adapter", {head}));
        var pending = Drawers.at (d, "pending");
        Gtk.Widget?[] rows = {};
        foreach (var x in devs) {
            var mac = Drawers.text (x, "mac");
            var pend = Drawers.text (pending, mac);
            var connected = Drawers.flag (x, "connected");
            string sub;
            if (pend != "") {
                sub = pend;
            } else {
                var battery = Drawers.at (x, "battery");
                string[] said = {};
                foreach (var s in new string[] {connected ? "Connected" : "", Drawers.text (x, "kind"),
                                                battery != null && !battery.is_null ()
                                                    ? "battery %s%%".printf (Drawers.str (battery)) : ""})
                    if (s != "")
                        said += s;
                sub = string.joinv (" · ", said);
            }
            sub = first_up (sub);   // sentence case: "Keyboard · battery 80%" when it's first
            var act = Panel.pill (connected ? "Disconnect" : "Connect",
                                  () => Btpanel.bt (mac, {connected ? "disconnect" : "connect", mac},
                                                    connected ? "Disconnecting…" : "Connecting…"),
                                  false, null, on && pend == "");
            rows += Ui.row (Drawers.text (x, "name"), sub, {act}, Drawers.text (x, "icon"),
                            connected ? C["teal"] : null, connected);
        }
        if (rows.length == 0)
            rows += Ui.empty ("No paired devices");
        box.append (Ui.group ("Paired devices", rows));
        if (on) {   // pairing needs Bluetooth on (Offer only what works), as in the drawer
            var gap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            gap.hexpand = true;
            var foot = Panel.hbox ({gap, Panel.pill ("\xf3\xb0\x90\x95  Pair a device…", () => Btpanel.pair ())});   // U+F0415
            foot.margin_top = Kit.S ();
            box.append (foot);
        }
        var e = d != null && d.get_node_type () == Json.NodeType.OBJECT ? Ui.errors (d.get_object ()) : null;
        if (e != null)
            box.append (e);
        return box;
    }

    public Gtk.Widget wifi_page (Window.Window win) throws GLib.Error {
        var make = Ui.live_page ("Wi-Fi & VPN", "NetworkManager connections.", Netpanel.get, wifi_build);
        return make (win);
    }

    public Gtk.Widget bluetooth_page (Window.Window win) throws GLib.Error {
        var make = Ui.live_page ("Bluetooth", "Paired devices. Connect, disconnect or pair a new one.", Btpanel.get,
                                 bt_build, 3000);
        return make (win);
    }
}
