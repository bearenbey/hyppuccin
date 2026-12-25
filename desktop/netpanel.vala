/* The network drawer (NetworkManager): connection details, live
 * speed, VPN toggles, Wi-Fi on/off and nearby networks (click to connect). Opened by
 * clicking the bar's network item; again (or Esc) closes it. Settings → Wi-Fi & VPN
 * uses get (), set_radio (), nm (), connect (), DOWN and UP. */
namespace Netpanel {
    public const string DOWN = "\xf3\xb0\x81\x85";   // U+F0045 md-arrow_down: the speed each way
    public const string UP = "\xf3\xb0\x81\x9d";     // U+F005D md-arrow_up

    Panel.Jobs? jobs_ = null;   // name → "Connecting…" / "Disconnecting…" while nmcli works
    HashTable<string, string>? ssid_of = null;   // saved Wi-Fi profile name → its SSID (a profile can be named anything)
    Mutex guard;

    public Panel.Jobs jobs () {
        guard.lock ();   // the drawer may open again (DRAWER ()) while a reading asks
        if (jobs_ == null)
            jobs_ = new Panel.Jobs ();
        var held = jobs_;
        guard.unlock ();
        return held;
    }

    /* The SSID a saved Wi-Fi profile connects to (asked once per profile). */
    public string profile_ssid (string name) {
        guard.lock ();
        if (ssid_of == null)
            ssid_of = new HashTable<string, string> (str_hash, str_equal);
        var known = ssid_of[name];
        guard.unlock ();
        if (known != null)
            return known;
        var ssid = Common.cmd_out ({"nmcli", "-g", "802-11-wireless.ssid", "connection", "show", "id", name});
        ssid = ssid.has_suffix ("\n") ? ssid.substring (0, ssid.length - 1) : ssid;   // a space at its end is its own
        if (ssid == "")   // no answer: asked again the next time
            return name;
        var fields = Wifi.split (ssid);   // one, its : and \ escaped
        ssid = fields[0];
        guard.lock ();
        if (ssid_of != null)   // not emptied meanwhile (DRAWER ())
            ssid_of[name] = ssid;
        guard.unlock ();
        return ssid;
    }

    Json.Node row (string[] fields) {
        return Drawers.strings (fields);
    }

    /* {"active": [DEVICE, TYPE, STATE, CONNECTION] or null, "eth", "radio", "nets": [[ACTIVE,
     * SSID, SIGNAL, FREQ, CHAN, RATE, SECURITY]], "known": the saved SSIDs, "saved": SSID →
     * profile, "vpn_profiles", "vpns": [{"name", "dev", "kind", "ip", "dns", "endpoint",
     * "full"}], "info": {"ip", "gw", "dns", "down", "up"} or {}, "pending", "error"}. */
    public Json.Node? get () throws Error {
        // before the switch is read: a job that ends meanwhile still counts, one that's gone was done by then
        var held = jobs ().state ();   // held: its object is the node's
        var state = held.get_object ();
        Wifi.Link? wifi, eth;
        Wifi.links (out wifi, out eth);
        var active = eth ?? wifi;
        var radio = Wifi.radio () != "disabled";   // no answer isn't "off": you didn't turn it off
        var nets = Wifi.networks ();

        var saved = new Json.Object ();
        var saved_names = new GenericArray<string> ();
        string[] vpn_profiles = {};
        foreach (var line in Common.lines (Common.cmd_out ({"nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"}))) {
            var p = Wifi.split (line);
            if (p.length > 1 && p[1] == "802-11-wireless") {
                // SSID → saved profile; matched by SSID, not by the profile's name ("Home 1" for "MyWifi")
                var ssid = profile_ssid (p[0]);
                if (!saved.has_member (ssid))
                    saved_names.add (ssid);
                saved.set_string_member (ssid, p[0]);
            }
            if (p.length > 1 && (p[1] == "wireguard" || p[1] == "vpn"))
                vpn_profiles += p[0];
        }
        string[] known = {};
        foreach (var s in saved_names.data)
            known += s;
        qsort_with_data<string> (known, sizeof (string), (a, b) => strcmp (a, b));

        var info = new Json.Object ();
        if (active != null) {
            var shown = Common.cmd_out ({"nmcli", "-t", "-g", "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS", "dev", "show",
                                         active.device});
            var out_f = Wifi.split (shown.replace ("\n", ":"));
            var first = out_f.length > 0 ? out_f[0] : "";
            var slash = first.index_of ("/");
            info.set_string_member ("ip", slash >= 0 ? first.substring (0, slash) : first);
            info.set_string_member ("gw", out_f.length > 1 ? out_f[1] : "");
            string[] dns = {};
            for (var i = 2; i < out_f.length; i++)
                if (out_f[i] != "")
                    dns += out_f[i].replace (" | ", ", ");   // nmcli's way to give several
            info.set_string_member ("dns", string.joinv (", ", dns));
            double down, up;
            Wifi.rates (active.device, out down, out up);
            info.set_string_member ("down", Wifi.human (down));
            info.set_string_member ("up", Wifi.human (up));
        }

        var o = new Json.Object ();
        o.set_member ("active", active != null ? row ({active.device, active.type, active.state, active.connection})
                                               : Drawers.none ());
        o.set_boolean_member ("eth", eth != null);
        o.set_boolean_member ("radio", radio);
        var nl = new Json.Array ();
        foreach (var n in nets.data)
            nl.add_element (row ({n.active, n.ssid, n.signal, n.freq, n.chan, n.rate, n.security}));
        o.set_array_member ("nets", nl);
        o.set_member ("known", Drawers.strings (known));
        o.set_object_member ("saved", saved);
        o.set_member ("vpn_profiles", Drawers.strings (vpn_profiles));
        var vl = new Json.Array ();
        var vpns = Wifi.vpns ();   // held: the loop's items are its
        foreach (var v in vpns.data) {
            var vo = new Json.Object ();
            vo.set_string_member ("name", v.name);
            vo.set_string_member ("dev", v.dev);
            vo.set_string_member ("kind", v.kind);
            maybe (vo, "ip", v.ip);
            maybe (vo, "dns", v.dns);
            maybe (vo, "endpoint", v.endpoint);
            if (v.full != null)
                vo.set_boolean_member ("full", v.full);
            else
                vo.set_null_member ("full");
            vl.add_object_element (vo);
        }
        o.set_array_member ("vpns", vl);
        o.set_object_member ("info", info);
        o.set_member ("pending", state.get_member ("pending").copy ());
        o.set_string_member ("error", state.get_string_member ("error"));
        return Drawers.node_of (o);
    }

    void maybe (Json.Object o, string key, string? v) {
        if (v != null)
            o.set_string_member (key, v);
        else
            o.set_null_member (key);
    }

    /* Run nmcli in the background, marking `name` as pending until it finishes. */
    public void nm (string name, string[] args, string done_msg = "Working…") {
        string[] cmd = {"nmcli"};
        foreach (var a in args)
            cmd += a;
        jobs ().run (name, cmd, done_msg);
    }

    public void connect (string ssid, bool secured, bool known, string? profile = null) {
        if (known)
            nm (ssid, {"connection", "up", "id", profile != null && profile != "" ? profile : ssid}, "Connecting…");
        else if (!secured)
            nm (ssid, {"device", "wifi", "connect", ssid}, "Connecting…");
        else   // needs a password: nmtui asks for it
            Panel.in_terminal ({"nmtui-connect", ssid});
    }

    public const string RADIO = "\nradio";   // among the names of networks and VPNs, which have no line end

    public void set_radio (bool state) {
        nm (RADIO, {"radio", "wifi", state ? "on" : "off"}, state ? "on" : "off");   // a refusal is said, as Bluetooth's is
        Drawers.refresh (800);
    }

    /* The hero for the connection in use. */
    public Gtk.Widget current (Json.Node d) {
        var active = Drawers.at (d, "active");
        if (!Common.truthy (active))
            return Drawers.flag (d, "radio") ? Panel.hero ("Offline", "Not connected", Theme.COLORS["red"])
                                             : Panel.hero ("Offline", "Wi-Fi off", Theme.COLORS["muted"]);
        var name = Drawers.nth (active, 3);
        if (Drawers.flag (d, "eth"))
            return Panel.hero (name != "" ? name : "Wired", "Ethernet · " + Drawers.nth (active, 0));
        var sub = "Wi-Fi";
        foreach (var n in Drawers.items (d, "nets"))
            if (Drawers.nth (n, 0) == "yes") {
                sub = "Wi-Fi · %s · %s%% · %s".printf (Wifi.band (Drawers.nth (n, 3)), Drawers.nth (n, 2), Drawers.nth (n, 5));
                break;
            }
        return Panel.hero (name, sub);
    }

    public Gtk.Widget[] vpn_rows (Json.Node d) {
        var up = new HashTable<string, Json.Node> (str_hash, str_equal);
        foreach (var v in Drawers.items (d, "vpns"))
            up[Drawers.text (v, "name")] = v;
        var pending = Drawers.at (d, "pending");
        Gtk.Widget[] rows = {};
        foreach (var n in Drawers.items (d, "vpn_profiles")) {
            var name = Drawers.str (n);
            var v = up[name];
            var p = Drawers.text (pending, name);
            // connected: said in the subtitle, as the Wi-Fi network in use says it (one state, one look)
            string sub;
            if (p != "") {
                sub = p;
            } else if (v != null) {
                string[] said = {};
                foreach (var x in new string[] {"Connected", Drawers.text (v, "kind"), Drawers.text (v, "ip")})
                    if (x != "")
                        said += x;
                sub = string.joinv (" · ", said);
            } else {
                sub = "Off";
            }
            var on = v != null;
            Kit.Callback? click = null;
            if (p == "")
                click = () => nm (name, {"connection", on ? "down" : "up", "id", name},
                                  on ? "Disconnecting…" : "Connecting…");
            rows += Panel.item (Kit.glyph (0xF0582), name, sub, "", on, (owned) click);
        }
        return rows;
    }

    public Gtk.Widget[] wifi_rows (Json.Node d) {
        var pending = Drawers.at (d, "pending");
        var known_ssids = Drawers.items (d, "known");
        var saved = Drawers.at (d, "saved");
        Gtk.Widget[] rows = {};
        var nets = Drawers.items (d, "nets");
        for (var i = 0; i < nets.length && i < 20; i++) {
            var n = nets[i];
            var on = Drawers.nth (n, 0) == "yes";
            var sec_field = Drawers.nth (n, 6);
            var secured = sec_field != "" && sec_field != "--";
            var ssid = Drawers.nth (n, 1);
            var known = false;
            foreach (var k in known_ssids)
                if (Drawers.str (k) == ssid)
                    known = true;
            var sig_text = Drawers.nth (n, 2);
            var sig = (int) (Common.to_int (sig_text) ?? 0);   // not a number: 0
            var p = Drawers.text (pending, ssid);
            var sub = p != "" ? p : on ? "Connected" : known ? "Saved" : secured ? "Secured" : "Open";
            var right = (secured ? Kit.glyph (0xF033E) + "  " : "") + @"$sig%";
            Kit.Callback? click = null;
            if (!on && p == "") {
                var profile = Drawers.at (saved, ssid) != null ? Drawers.text (saved, ssid) : null;
                click = () => connect (ssid, secured, known, profile);
            }
            rows += Panel.item (Wifi.sig_icon (sig), ssid, sub, right, on, (owned) click);
        }
        return rows;
    }

    public Gtk.Widget build (Json.Node? d) {
        var info = Drawers.at (d, "info");
        var radio = Drawers.flag (d, "radio");
        var box = Panel.vbox ({Panel.header (Kit.glyph (0xF05A9), "Network", null, 
                                             Panel.@switch (Drawers.asked (d, RADIO, radio), set_radio)),
                               current (d)});
        if (Common.truthy (info)) {
            var dns = Drawers.text (info, "dns");
            box.append (Drawers.below (Panel.vbox ({
                Panel.kv ("IP address", Drawers.text (info, "ip")), Panel.kv ("Gateway", Drawers.text (info, "gw")),
                dns != "" ? Panel.kv ("DNS", dns) : null,
                Panel.kv ("Speed", "%s %s   %s %s".printf (DOWN, Drawers.text (info, "down"), UP, Drawers.text (info, "up")),
                          null, true)
            }), Panel.S ()));
        }
        if (Drawers.items (d, "vpn_profiles").length > 0) {
            box.append (Panel.section ("VPN"));
            box.append (Panel.item_list (vpn_rows (d)));
        }
        if (radio) {
            box.append (Panel.section ("Wi-Fi networks"));
            Theme.load ();
            box.append (Panel.scrolled (Panel.item_list (wifi_rows (d), "No networks found"), Theme.SIZE["row"] * 7));
        }
        var error = Drawers.text (d, "error");
        if (error != "")
            box.append (Drawers.wrapped (Panel.label (error, {"note", "bad"})));

        Gtk.Widget?[] rescan = {};
        if (radio)   // looking for networks needs Wi-Fi on (Offer only what works)
            rescan += Panel.button (Kit.glyph (0xF0450) + "  Rescan", () => {
                Panel.sh ({"nmcli", "dev", "wifi", "rescan"});
                Drawers.refresh (3000);
            });
        box.append (Panel.footer (rescan, {Panel.button (Kit.glyph (0xF0493) + "  nmtui", () => Panel.in_terminal ({"nmtui"}))}));
        return box;
    }

    /* How the desktop opens it (drawers.vala), afresh: no commands under way, the saved
     * profiles' SSIDs asked again. */
    public Drawers.Spec DRAWER () {
        guard.lock ();
        jobs_ = null;
        ssid_of = null;
        guard.unlock ();
        return new Drawers.Spec () { get = get, build = build, interval = 2000 };
    }
}
