/* Security: the firewall (ufw) and the antivirus (ClamAV).
 *
 * Both are read from files anyone may read (ufw status itself needs root); every change
 * runs with sudo in a floating kitty, so the password is asked there.
 *
 * A rule (ufw_rules) is JSON: {route, action, proto, dport, dst, sport, src, dapp, sapp,
 * direction, iface, comment, both}. */
namespace PageSecurity {
    public const string UFW_DEFAULTS = "/etc/default/ufw";
    public string? UFW_DIR_;     // the tests' folders of their own; none: /etc/ufw
    public string? CLAMAV_DB_;   // and /var/lib/clamav

    string UFW_CONF () {
        return (UFW_DIR_ ?? "/etc/ufw") + "/ufw.conf";
    }

    /* Where ufw keeps your rules: IPv4's, then IPv6's. */
    string[] UFW_RULES () {
        var dir = UFW_DIR_ ?? "/etc/ufw";
        return {dir + "/user.rules", dir + "/user6.rules"};
    }

    public string CLAMAV_DB () {
        return CLAMAV_DB_ ?? "/var/lib/clamav";
    }
    public const string[] ANYWHERE = {"any", "0.0.0.0/0", "::/0"};
    public const string SHIELD = "\xf3\xb0\x92\x98";       // U+F0498
    public const string ALLOW_ICON = "\xf3\xb0\xb3\xa0";   // U+F0CE0 arrow-right-circle-outline: let through
    public const string DENY_ICON = "\xf3\xb0\x82\xad";    // U+F00AD block-helper
    public const string CLAMD = "clamav-daemon.service";
    public const string FRESHCLAM = "clamav-freshclam.service";
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C

    /* /etc/default/ufw → ufw's words */
    public string? POLICY (string value) {
        switch (value) {
        case "DROP":
            return "deny";
        case "REJECT":
            return "reject";
        case "ACCEPT":
            return "allow";
        default:
            return null;
        }
    }

    /* cmd (argv) as the shell takes it, each word quoted. */
    string join (string[] cmd) {
        string[] quoted = {};
        foreach (var a in cmd)
            quoted += Common.quote (a);
        return string.joinv (" ", quoted);
    }

    /* cmd (argv) with sudo in a floating kitty; refresh () once it's closed. */
    public void as_root (string title, string[] cmd, owned Kit.Callback refresh, string done = "Done.") {
        Core.in_popup ("rice-popup", title, "sudo " + join (cmd), (owned) refresh, done);
    }

    // ── the firewall ──

    /* The words of s. */
    string[] words_of (string s) {
        string[] w = {};
        foreach (var x in s.split_set (" \t\n\r\x0b\x0c"))
            if (x != "")
                w += x;
        return w;
    }

    /* The text written as hex ("6869" → hi), or "" when it isn't that. */
    string from_hex (string hex) {
        var digits = hex.replace (" ", "");
        if (digits.length % 2 != 0)
            return "";
        var bytes = new uint8[digits.length / 2 + 1];
        for (var i = 0; i < digits.length; i += 2) {
            var hi = digits[i].xdigit_value ();
            var lo = digits[i + 1].xdigit_value ();
            if (hi < 0 || lo < 0)
                return "";
            bytes[i / 2] = (uint8) (hi * 16 + lo);
        }
        bytes[digits.length / 2] = 0;
        var text = (string) bytes;
        return text.length == digits.length / 2 && text.validate () ? text : "";
    }

    /* "a_b" → a, b, at the first sep; without one it's all head. */
    void partition (string s, string sep, out string head, out string tail) {
        var at = s.index_of (sep);
        head = at >= 0 ? s.substring (0, at) : s;
        tail = at >= 0 ? s.substring (at + sep.length) : "";
    }

    /* Your rules, from the files ufw keeps them in ("### tuple ###" lines: action proto
     * dport dst sport src [dapp sapp] direction[_iface] [comment=hex]). A routed rule may
     * have two interfaces: in_eth0!out_eth1, and iface is then eth0!out_eth1. A rule for any
     * address is in both files (IPv4, IPv6): it's listed once, and "both" says so. */
    public Json.Node[] ufw_rules () {
        var rules = new GenericArray<Json.Node> ();
        var keys = new GenericArray<string> ();
        var files = new HashTable<string, GenericSet<string>> (str_hash, str_equal);
        foreach (var path in UFW_RULES ()) {
            foreach (var line in Core.read_text (path).split ("\n")) {
                line = line.replace ("\r", "");
                if (!line.has_prefix ("### tuple ###"))
                    continue;
                string body, comment;
                partition (line.substring ("### tuple ###".length), " comment=", out body, out comment);
                var f = words_of (body);
                if (f.length != 7 && f.length != 9)
                    continue;
                string[] apps = {"", ""};
                if (f.length == 9)
                    for (var i = 0; i < 2; i++)
                        apps[i] = f[6 + i] != "-" ? f[6 + i].replace ("%20", " ") : "";
                string direction, iface;
                partition (f[f.length - 1], "_", out direction, out iface);
                var note = comment.strip () != "" ? from_hex (comment.strip ()) : "";
                var action = f[0];
                var r = new Json.Object ();
                r.set_boolean_member ("route", action.has_prefix ("route:"));
                r.set_string_member ("action", action.has_prefix ("route:") ? action.substring (6) : action);
                r.set_string_member ("proto", f[1]);
                r.set_string_member ("dport", f[2]);
                r.set_string_member ("dst", f[3] in ANYWHERE ? "any" : f[3]);
                r.set_string_member ("sport", f[4]);
                r.set_string_member ("src", f[5] in ANYWHERE ? "any" : f[5]);
                r.set_string_member ("dapp", apps[0]);
                r.set_string_member ("sapp", apps[1]);
                r.set_string_member ("direction", direction);
                r.set_string_member ("iface", iface);
                r.set_string_member ("comment", note);
                var key = Common.dumps (Drawers.node_of (r));
                if (!files.contains (key)) {
                    files[key] = new GenericSet<string> (str_hash, str_equal);
                    keys.add (key);
                    rules.add (Drawers.node_of (r));
                }
                files[key].add (path);
            }
        }
        for (var i = 0; i < rules.length; i++)
            rules[i].get_object ().set_boolean_member ("both", files[keys[i]].length == 2);
        return rules.steal ();
    }

    /* A routed rule's interfaces as ufw takes them: {"in", "eth0", "out", "eth1"}, one of
     * the two, or none. */
    string[] routed_ifaces (Json.Node r) {
        string first, second;
        partition (Drawers.text (r, "iface"), "!out_", out first, out second);
        string[] out_ifaces = {};
        if (first != "") {
            out_ifaces += Drawers.text (r, "direction");
            out_ifaces += first;
        }
        if (second != "") {
            out_ifaces += "out";
            out_ifaces += second;
        }
        return out_ifaces;
    }

    /* A rule in ufw's own words, to add it or (remove) to delete it: [delete] allow in
     * [on IFACE] [log] [proto P] from SRC [port P | app A] to DST [port P | app A]. A routed
     * one: route [delete] allow [in on IFACE] [out on IFACE] [log] …, as ufw takes no
     * direction there without an interface. */
    public string[] ufw_rule_args (Json.Node r, bool remove = false) {
        string action, log;
        partition (Drawers.text (r, "action"), "_", out action, out log);   // "allow_log" → allow … log
        var route = Drawers.flag (r, "route");
        string[] args = {};
        if (route)
            args += "route";
        if (remove)
            args += "delete";
        args += action;
        if (route) {
            var ifaces = routed_ifaces (r);
            for (var i = 0; i < ifaces.length; i += 2) {
                args += ifaces[i];
                args += "on";
                args += ifaces[i + 1];
            }
        } else {
            args += Drawers.text (r, "direction");
            if (Drawers.text (r, "iface") != "") {
                args += "on";
                args += Drawers.text (r, "iface");
            }
        }
        if (log != "")
            args += log;
        var dapp = Drawers.text (r, "dapp"), sapp = Drawers.text (r, "sapp");
        if (Drawers.text (r, "proto") != "any" && dapp == "" && sapp == "") {
            args += "proto";
            args += Drawers.text (r, "proto");
        }
        args += "from";
        args += Drawers.text (r, "src");
        if (sapp != "") {
            args += "app";
            args += sapp;
        } else if (Drawers.text (r, "sport") != "any") {
            args += "port";
            args += Drawers.text (r, "sport");
        }
        args += "to";
        args += Drawers.text (r, "dst");
        if (dapp != "") {
            args += "app";
            args += dapp;
        } else if (Drawers.text (r, "dport") != "any") {
            args += "port";
            args += Drawers.text (r, "dport");
        }
        return args;
    }

    /* Whether adding r again (ufw adds it after the others) gives back the same firewall:
     * it comes back for as many address families as it had, and no later rule of its chain
     * (incoming, outgoing or routed) does something else, so where it stands doesn't matter. */
    public bool can_put_back (Json.Node r, Json.Node[] rules, bool ipv6) {
        if (Drawers.text (r, "src") == "any" && Drawers.text (r, "dst") == "any" && Drawers.flag (r, "both") != ipv6)
            return false;
        var at = -1;
        for (var i = 0; i < rules.length; i++)
            if (rules[i].equal (r)) {
                at = i;
                break;
            }
        for (var i = at + 1; i < rules.length; i++) {
            var o = rules[i];
            if (Drawers.flag (o, "route") == Drawers.flag (r, "route")
                && (Drawers.flag (r, "route") || Drawers.text (o, "direction") == Drawers.text (r, "direction"))
                && Drawers.text (o, "action") != Drawers.text (r, "action"))
                return false;
        }
        return true;
    }

    /* (title, subtitle) of a rule in words. */
    public string ufw_rule_text (Json.Node r, out string sub) {
        var dapp = Drawers.text (r, "dapp");
        var dport = Drawers.text (r, "dport");
        var what = dapp != "" ? dapp : dport != "any" ? "port " + dport : "everything";
        if (Drawers.text (r, "proto") != "any" && dapp == "")
            what += " (%s)".printf (Common.upper (Drawers.text (r, "proto")));
        var sapp = Drawers.text (r, "sapp");
        var sport = Drawers.text (r, "sport");
        if (sapp != "" || (sport != "" && sport != "any"))   // a rule for what comes from one port isn't for everything
            what += " from " + (sapp != "" ? sapp : "port " + sport);
        var action = Drawers.text (r, "action");
        string verb;
        var parts = action.split ("_");
        switch (parts.length > 0 ? parts[0] : "") {
        case "allow":
            verb = "Allow";
            break;
        case "deny":
            verb = "Deny";
            break;
        case "reject":
            verb = "Reject";
            break;
        case "limit":
            verb = "Limit";
            break;
        default:
            verb = action;
            break;
        }
        string[] words = {};
        words += Drawers.flag (r, "route") ? "Routed" : Drawers.text (r, "direction") == "in" ? "Incoming" : "Outgoing";
        words += Drawers.text (r, "src") == "any" ? "from anywhere" : "from " + Drawers.text (r, "src");
        if (Drawers.text (r, "dst") != "any")
            words += "to " + Drawers.text (r, "dst");
        if (Drawers.flag (r, "route")) {
            var ifaces = routed_ifaces (r);
            for (var i = 0; i < ifaces.length; i += 2)
                words += "%s on %s".printf (ifaces[i], ifaces[i + 1]);
        } else if (Drawers.text (r, "iface") != "") {
            words += "on " + Drawers.text (r, "iface");
        }
        var comment = Drawers.text (r, "comment");
        sub = string.joinv (" ", words) + (comment != "" ? " · " + comment : "");
        return "%s %s".printf (verb, what);
    }

    /* The network this computer is on ("10.0.0.0/24"), for "only from your local
     * network"; a VPN's point-to-point address (a /32) doesn't count. */
    public string? local_network () {
        Regex inet;
        try {
            inet = new Regex ("\\binet (\\S+)");
        } catch (RegexError e) {
            return null;
        }
        foreach (var line in Core.run ({"ip", "-o", "-4", "addr", "show", "scope", "global"}).stdout.split ("\n")) {
            MatchInfo? m = null;
            if (!inet.match (line, 0, out m) || m.fetch (1).has_suffix ("/32"))
                continue;
            var cidr = m.fetch (1);
            var slash = cidr.index_of ("/");
            var addr = slash >= 0 ? cidr.substring (0, slash) : cidr;
            var bits = slash >= 0 ? (int) int64.parse (cidr.substring (slash + 1), 10) : 32;
            var parts = addr.split (".");
            if (parts.length != 4 || bits < 0 || bits > 32)
                continue;
            uint32 ip = 0;
            foreach (var p in parts)
                ip = (ip << 8) | (uint32) (int64.parse (p, 10) & 0xff);
            var mask = bits == 0 ? 0U : (uint32) (0xffffffffU << (32 - bits));
            var net = ip & mask;
            return "%u.%u.%u.%u/%d".printf (net >> 24, (net >> 16) & 0xff, (net >> 8) & 0xff, net & 0xff, bits);
        }
        return null;
    }

    /* KEY="value" in a ufw settings file */
    string setting (string text, string key) {
        try {
            var re = new Regex ("^" + key + "=\"?([^\"\\n]*)\"?", RegexCompileFlags.MULTILINE);
            MatchInfo m;
            return re.match (text, 0, out m) ? m.fetch (1) : "";
        } catch (RegexError e) {
            return "";
        }
    }

    public Json.Node? firewall_get () throws GLib.Error {
        var d = new Json.Object ();
        if (Environment.find_program_in_path ("ufw") == null) {
            d.set_boolean_member ("installed", false);
            return Drawers.node_of (d);
        }
        var conf = Core.read_text (UFW_CONF ()), defaults = Core.read_text (UFW_DEFAULTS);
        d.set_boolean_member ("installed", true);
        d.set_boolean_member ("on", setting (conf, "ENABLED") == "yes" && Core.unit_active ("ufw"));
        d.set_boolean_member ("ipv6", setting (defaults, "IPV6") == "yes");
        d.set_string_member ("incoming", POLICY (setting (defaults, "DEFAULT_INPUT_POLICY")) ?? "deny");
        d.set_string_member ("outgoing", POLICY (setting (defaults, "DEFAULT_OUTPUT_POLICY")) ?? "allow");
        var level = setting (conf, "LOGLEVEL");
        d.set_string_member ("logging", level != "" ? level : "low");
        var rules = new Json.Array ();
        foreach (var r in ufw_rules ())
            rules.add_element (r);
        d.set_array_member ("rules", rules);
        return Drawers.node_of (d);
    }

    /* A removed rule's Undo line, in its place in Rules (at), made with the page so it
     * outlives the redraws; no_undo () takes it away when something else changes. */
    public class Gone : Object {
        public Ui.Line line;
        public Gtk.Box row;
        public int at = -1;   // -1: none

        public Gone () {
            line = Ui.message (0);
            row = Ui.in_place (line);
        }

        public void no_undo () {
            line.say ("");
            at = -1;
        }
    }

    /* A rule with "both" as r has it: to tell r among rules read again. */
    bool same_rule (Json.Node o, Json.Node r) {
        var c = o.copy ();
        c.get_object ().set_boolean_member ("both", Drawers.flag (r, "both"));
        return c.equal (r);
    }

    public Gtk.Widget firewall_build (Json.Node d, owned Kit.Callback refresh, Gone gone) {
        if (!Drawers.flag (d, "installed"))
            return Ui.group ("Firewall", {Ui.needs ("Firewall", "ufw")});
        var fw = new FirewallView (d, (owned) refresh, gone);
        return fw.build ();
    }

    /* firewall_build's closures: ufw, remove, put_back, changed. */
    class FirewallView : Object {
        Json.Node d;
        Kit.Callback refresh;
        Gone gone;

        public FirewallView (Json.Node d, owned Kit.Callback refresh, Gone gone) {
            this.d = d;
            this.refresh = (owned) refresh;
            this.gone = gone;
        }

        void ufw (string title, string[] args) {
            gone.no_undo ();
            string[] cmd = {"ufw"};
            foreach (var a in args)
                cmd += a;
            as_root (title, cmd, () => refresh ());
        }

        /* On now, and at every start: ufw's own enable loads the rules, and its service
         * loads them when the computer starts. */
        void turn_on () {
            gone.no_undo ();
            Core.in_popup ("rice-popup", "Firewall", "sudo ufw --force enable && sudo systemctl enable --now ufw.service",
                           () => refresh ());
        }

        /* Remove a rule at once; once it's gone, its row turns into the line offering Undo. */
        void remove (Json.Node r, int n) {
            gone.no_undo ();
            string[] cmd = {"ufw"};
            foreach (var a in ufw_rule_args (r, true))
                cmd += a;
            as_root ("Remove a rule", cmd, () => {
                if (!there (r))   // gone (not when the pop-up was closed first)
                    offer (r, n);
                refresh ();
            });
        }

        bool there (Json.Node r) {
            foreach (var o in ufw_rules ())
                if (same_rule (o, r))
                    return true;
            return false;
        }

        // the line in the removed rule's place, with its Undo
        void offer (Json.Node r, int n) {
            string sub;
            gone.at = n;
            gone.line.say (DONE + "  Removed “%s”.".printf (ufw_rule_text (r, out sub)), false, () => {
                put_back (r);
                return null;
            });
        }

        void put_back (Json.Node r) {
            var at = gone.at;
            gone.at = -1;
            string[] cmd = {"ufw"};
            foreach (var a in ufw_rule_args (r))
                cmd += a;
            if (Drawers.text (r, "comment") != "") {
                cmd += "comment";
                cmd += Drawers.text (r, "comment");
            }
            as_root ("Put a rule back", cmd, () => {
                if (!there (r))   // the pop-up was closed, or the password was wrong
                    offer (r, at);
                refresh ();       // else its row comes back by itself
            });
        }

        /* A dropdown's pick: `ufw ARGS… VALUE…` when it differs from what's set (null in
         * args: where the value goes). */
        Ui.Pick changed (string current, string title, string?[] words) {
            string?[] args = words;   // a copy: the closure outlives the argument
            return (v) => {
                if (v != current) {
                    string[] with_value = {};
                    foreach (var a in args)
                        with_value += a ?? v;
                    ufw (title, with_value);
                }
            };
        }

        public Gtk.Widget build () {
            var on = Drawers.flag (d, "on");
            var incoming = Drawers.text (d, "incoming");
            var how = incoming == "deny" ? "blocked" : incoming == "reject" ? "refused" : "let in";
            var but = incoming == "deny" || incoming == "reject" ? "allows" : "blocks";
            var head = Ui.row ("Firewall", on ? "On: incoming connections are %s unless a rule %s them".printf (how, but)
                                              : "Off: nothing is filtered",
                               {Panel.@switch (on, (to) => {
                                   if (to)
                                       turn_on ();
                                   else
                                       ufw ("Firewall", {"disable"});
                               })}, SHIELD, on ? Theme.COLORS["teal"] : Theme.COLORS["muted"], on, true);
            string[] picks = {"deny", "reject", "allow"};   // refused: the other side is told
            string[] pick_names = {"Blocked", "Refused", "Allowed"};
            var outgoing = Drawers.text (d, "outgoing");
            var logging = Drawers.text (d, "logging");
            Gtk.Widget?[] rows = {
                head,
                Ui.row ("Incoming connections", "To this computer · Refused tells them",
                        {Ui.dropdown (picks, incoming, changed (incoming, "Incoming connections", {"default", null, "incoming"}),
                                      pick_names, false, 18)}),
                Ui.row ("Outgoing connections", "From your apps · Refused tells them",
                        {Ui.dropdown (picks, outgoing, changed (outgoing, "Outgoing connections", {"default", null, "outgoing"}),
                                      pick_names, false, 18)}),
                Ui.disclosure ("Advanced", "Logging", {
                    Ui.row ("Logging", "Blocked connections in journalctl -k",
                            {Ui.dropdown ({"off", "low", "medium", "high", "full"}, logging,
                                          changed (logging, "Firewall logging", {"logging", null}),
                                          {"Off", "Low", "Medium", "High", "Full"}, false, 18)})
                }, "firewall")
            };
            var all = Drawers.items (d, "rules");
            Gtk.Widget?[] rules = {};
            for (var n = 0; n < all.length; n++) {
                var r = all[n];
                var at = n;
                string sub;
                var title = ufw_rule_text (r, out sub);
                // one that can't be put back as it was asks for a second click instead (DESIGN.md → Be considerate)
                Gtk.Widget rm;
                if (can_put_back (r, all, Drawers.flag (d, "ipv6"))) {
                    rm = Panel.pill ("Remove", () => remove (r, at));
                } else {
                    rm = Ui.confirm_button ("Remove", null, () => ufw ("Remove a rule", ufw_rule_args (r, true)));
                }
                rules += Ui.row (title, sub, {rm}, Drawers.text (r, "action").has_prefix ("allow") ? ALLOW_ICON : DENY_ICON);
            }
            var count = rules.length;
            if (gone.at >= 0) {
                var place = int.min (gone.at, rules.length);
                Gtk.Widget?[] with_line = {};
                for (var i = 0; i <= rules.length; i++) {
                    if (i == place)
                        with_line += Ui.reuse (gone.row);
                    if (i < rules.length)
                        with_line += rules[i];
                }
                rules = with_line;
            }
            if (rules.length == 0)
                rules += Ui.empty ("No rules: only the defaults above apply.");
            return Panel.vbox ({Ui.group ("Firewall", rows), Ui.group ("Rules (%d)".printf (count), rules)});
        }
    }

    /* Let others reach a port on this computer: from anywhere, or only from the local network. */
    public Gtk.Widget allow_port_group (owned Kit.Callback refresh, owned Kit.Callback no_undo) {
        var port = new Gtk.Entry ();
        port.placeholder_text = "22 or 6000:6007";   // its row is Port, so the example alone: it fits
        port.width_chars = 20;
        var msg = Ui.message (0);
        var proto = "tcp";
        var from = "any";
        var net = local_network ();
        string[] froms = {"any"}, from_names = {"Anywhere"};
        if (net != null) {
            froms += net;
            from_names += "Your local network (%s)".printf (net);
        }

        Kit.Callback allow = () => {
            var p = port.get_text ().strip ();
            var ok = Regex.match_simple ("^\\d{1,5}(:\\d{1,5})?$", p) && !p.has_suffix ("\n");
            if (ok)
                foreach (var x in p.split (":")) {
                    var v = int64.parse (x, 10);
                    if (!(0 < v && v < 65536))
                        ok = false;
                }
            if (!ok) {
                msg.say ("A port is a number from 1 to 65535 (or a range like 6000:6007).", true);
                return;
            }
            if (":" in p && proto == "both") {
                msg.say ("A port range can't take both TCP and UDP. Pick one.", true);
                return;
            }
            msg.say ("");
            no_undo ();
            string[] cmd = {"ufw", "allow", "from", from, "to", "any", "port", p};
            if (proto != "both") {
                cmd += "proto";
                cmd += proto;
            }
            as_root ("Allow a port", cmd, () => refresh ());
            port.set_text ("");
        };
        port.activate.connect (() => allow ());   // Enter allows it
        return Panel.vbox ({
            Ui.group ("Allow a port", {
                Ui.row ("Port", "For games, shares or SSH",
                        {port, Ui.dropdown ({"tcp", "udp", "both"}, "tcp", (v) => proto = v,
                                            {"TCP", "UDP", "TCP and UDP"}, false, 10)}),
                Ui.row ("From", "Local only is safer",
                        {Ui.dropdown (froms, "any", (v) => from = v, from_names, false, 22),
                         Ui.main_action ("Allow", () => allow ())})
            }),
            msg
        });
    }

    // ── the antivirus ──

    /* A signature file's header: its name, version and how many signatures. */
    public class Database : Object {
        public string name;
        public int64 version;
        public int64 signatures;

        public Database (string name, int64 version, int64 signatures) {
            this.name = name;
            this.version = version;
            this.signatures = signatures;
        }
    }

    /* [(name, version, signatures)] from the signature files' own headers. */
    public Database[] clamav_databases () {
        Database[] out_dbs = {};
        foreach (var name in new string[] {"daily", "main", "bytecode"}) {
            foreach (var ext in new string[] {"cld", "cvd"}) {   // .cld: updated in place, .cvd: as downloaded
                var head = new StringBuilder ();
                try {
                    var stream = File.new_for_path (Path.build_filename (CLAMAV_DB (), "%s.%s".printf (name, ext))).read ();
                    var buf = new uint8[512];
                    size_t got;
                    stream.read_all (buf, out got);
                    for (var i = 0; i < got; i++)
                        head.append_unichar (buf[i] < 128 ? (unichar) buf[i] : (unichar) 0xfffd);
                } catch (GLib.Error e) {
                    continue;
                }
                var parts = head.str.split (":");
                // a header whose version or count isn't a number: the other file of the name, if any
                if (parts.length > 3 && parts[0] == "ClamAV-VDB" && Common.all_digits (parts[2])
                    && Common.all_digits (parts[3].strip ())) {
                    out_dbs += new Database (name, int64.parse (parts[2], 10), int64.parse (parts[3].strip (), 10));
                    break;
                }
            }
        }
        return out_dbs;
    }

    public Json.Node? antivirus_get () throws GLib.Error {
        var d = new Json.Object ();
        if (Environment.find_program_in_path ("clamscan") == null) {
            d.set_boolean_member ("installed", false);
            return Drawers.node_of (d);
        }
        var dbs = new Json.Array ();
        foreach (var db in clamav_databases ()) {
            var e = new Json.Array ();
            e.add_string_element (db.name);
            e.add_int_element (db.version);
            e.add_int_element (db.signatures);
            dbs.add_array_element (e);
        }
        double updated = -1;
        try {
            var dir = Dir.open (CLAMAV_DB ());
            string? n;
            while ((n = dir.read_name ()) != null) {
                if (!(n.has_suffix (".cld") || n.has_suffix (".cvd")))
                    continue;
                var info = File.new_for_path (Path.build_filename (CLAMAV_DB (), n))
                               .query_info ("time::modified,time::modified-usec", FileQueryInfoFlags.NONE);
                var t = info.get_modification_date_time ();
                var secs = t.to_unix () + t.get_microsecond () / 1e6;
                if (secs > updated)
                    updated = secs;
            }
        } catch (GLib.Error e) {
            updated = -1;
        }
        d.set_boolean_member ("installed", true);
        d.set_array_member ("dbs", dbs);
        if (updated >= 0)
            d.set_double_member ("updated", updated);
        else
            d.set_null_member ("updated");
        d.set_boolean_member ("freshclam", Core.unit_active (FRESHCLAM));
        d.set_boolean_member ("clamd", Core.unit_active (CLAMD));
        return Drawers.node_of (d);
    }

    /* Update now: freshclam, once. While it runs as a service it holds its log, and a second
     * one fails on that: the service starts again instead, and looks for new ones first. */
    public void update_signatures (bool service, owned Kit.Callback refresh) {
        if (service)
            as_root ("Update virus signatures", {"systemctl", "restart", FRESHCLAM}, (owned) refresh,
                     "It's looking for new signatures now.");
        else
            as_root ("Update virus signatures", {"freshclam"}, (owned) refresh);
    }

    public Gtk.Widget antivirus_build (Json.Node d, owned Kit.Callback refresh) {
        if (!Drawers.flag (d, "installed"))
            return Ui.group ("Antivirus", {Ui.needs ("Antivirus", "clamav")});
        string age;
        bool stale;
        if (Drawers.flag (d, "updated")) {
            var updated = Drawers.number (d, "updated");
            age = Common.lower (PageAbout.ago (new DateTime.from_unix_local ((int64) updated), new DateTime.now_local ()));
            stale = get_real_time () / 1e6 - updated > 3 * 86400;
        } else {
            age = "never";
            stale = true;
        }
        int64 sigs = 0;
        string[] parts = {};
        foreach (var db in Drawers.items (d, "dbs")) {
            var e = Common.elements (db);
            sigs += (int64) Drawers.num (e[2]);
            if (Drawers.str (e[0]) == "daily")   // the one that changes every day
                parts += "daily " + Drawers.str (e[1]);
        }
        parts += "%s signatures".printf (Core.thousands (sigs));
        parts += "updated " + age;
        var sub = string.joinv (" · ", parts);
        Kit.Callback again = () => refresh ();
        var head = Ui.row ("Virus signatures", Common.upper (sub.substring (0, 1)) + sub.substring (1),   // sentence case: "Daily 27…", "0 signatures · …"
                           {Panel.pill ("Update now", () => update_signatures (Drawers.flag (d, "freshclam"), () => again ()))},
                           SHIELD, stale ? Theme.COLORS["yellow"] : Theme.COLORS["teal"], !stale, true);
        return Ui.group ("Antivirus", {
            head,
            Ui.row ("Automatic updates", "freshclam checks for new signatures through the day",
                    {Panel.@switch (Drawers.flag (d, "freshclam"), (on) => toggle (FRESHCLAM, on, () => again ()))}),
            Ui.row ("Scanner daemon", "Keeps the signatures in memory (about 1 GB), so scans start at once",
                    {Panel.@switch (Drawers.flag (d, "clamd"), (on) => toggle (CLAMD, on, () => again ()))})
        });
    }

    void toggle (string unit, bool on, owned Kit.Callback refresh) {
        as_root ("Antivirus", {"systemctl", on ? "enable" : "disable", "--now", unit}, () => refresh ());
    }

    public delegate bool Running ();

    /* Scan a folder with ClamAV; the results stay in the terminal it opens. The file being
     * scanned shows on a live line (term.sh's status), so it's never a silent wait; what
     * it finds, and anything else ClamAV says, stays listed. */
    public void scan (string folder, bool clamd_running) {
        string[] cmd = clamd_running ? new string[] {"clamdscan", "--multiscan", "--fdpass", "--", folder}
                                     : new string[] {"clamscan", "-r", "--", folder};
        var found = "Infected files found: they're listed above. Nothing was deleted or moved.";
        var clean = "*': OK'|*': Empty file'|*': Symbolic link'|*': Excluded'";   // a file it passed: the live line
        Core.in_popup ("rice-popup", "Virus scan", join (cmd) + " 2>&1 | while IFS= read -r l; do "
                       + "case $l in " + clean + ") status \"${l%: *}\" ;; *) status; printf '%s\\n' \"$l\" ;; esac; done; "
                       + "rc=${PIPESTATUS[0]}; status; case $rc in "   // ClamAV: 0 clean, 1 found, 2 trouble
                       + "0) last 'No infected files' %s ;; ".printf (Common.quote (Term.home (folder)))
                       + "1) echo; warn %s ;; ".printf (Common.quote (found))
                       + "*) echo; error 'The scan stopped before the end: the lines above say why. Try again.' ;; esac",
                       null, null);
    }

    /* folder scanned, when it's on this computer: one on a phone or a server has no path. */
    public void scan_chosen (File folder, bool clamd_running, Ui.Line line) {
        var path = folder.get_path ();
        line.say (path != null ? "" : "That folder isn't on this computer. Copy it here, then scan it.", true);
        if (path != null)
            scan (path, clamd_running);
    }

    public Gtk.Widget scan_group (Gtk.Window win, owned Running clamd_running) {
        var line = Ui.message (0);
        Kit.Callback choose = () => {
            var dialog = new Gtk.FileDialog ();
            dialog.title = "Choose a folder to scan";
            dialog.select_folder.begin (win, null, (o, res) => {
                try {
                    var f = dialog.select_folder.end (res);
                    if (f != null)
                        scan_chosen (f, clamd_running (), line);
                } catch (GLib.Error e) {   // cancelled
                }
            });
        };
        var downloads = Environment.get_user_special_dir (UserDirectory.DOWNLOAD)
                        ?? Path.build_filename (Core.HOME (), "Downloads");
        return Ui.group ("Scan", {
            Ui.row ("Scan a folder", "Lists infected files and changes nothing",
                    {Panel.pill ("Downloads", () => scan (downloads, clamd_running ())), Panel.pill ("Choose…", () => choose ())}),
            Ui.in_place (line)
        });
    }

    public Gtk.Widget security_page (Window.Window win) throws GLib.Error {
        var gone = new Gone ();
        Panel.Live? fw = null, av = null;
        fw = Ui.embedded (firewall_get, (d) => firewall_build ((!) d, () => fw.refresh (true), gone), 5000);
        av = Ui.embedded (antivirus_get, (d) => antivirus_build ((!) d, () => av.refresh (true)), 5000);
        Gtk.Widget?[] parts = {fw};
        if (Environment.find_program_in_path ("ufw") != null)
            parts += allow_port_group (() => fw.refresh (true), () => gone.no_undo ());
        parts += av;
        if (Environment.find_program_in_path ("clamscan") != null)
            parts += scan_group (win, () => Core.unit_active (CLAMD));
        return Ui.page ("Security", "The firewall (ufw) and the antivirus (ClamAV). Changes ask for your password.", parts);
    }
}
