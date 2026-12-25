/* The bar's network item: bard follows it, and `wifi` prints it
 * once. (the nmcli readers are also the network drawer's) */
namespace Wifi {
    public const string DOC = """wifi prints the bar's network item.

  wifi           print it once, as the bar shows it: one JSON line
  wifi --help    this text

The bar follows it while the desktop runs, and the network drawer reads the same.""";

    /* The tests' seam: a folder that stands in for / when reading /sys (null: the real one). */
    public string? FS_ROOT;

    // wifi-strength-outline, -1, -2, -3, -4 (md)
    public const string[] ICONS = {"\xf3\xb0\xa4\xaf", "\xf3\xb0\xa4\x9f", "\xf3\xb0\xa4\xa2", "\xf3\xb0\xa4\xa5",
                                   "\xf3\xb0\xa4\xa8"};
    const string WIRED = "\xf3\xb0\x88\x80";     // U+F0200: ethernet
    const string OFFLINE = "\xf3\xb0\xa4\xae";   // U+F092E: wifi-strength-off-outline
    const string TUNNEL = "\xf3\xb0\x96\x82";    // U+F0582: vpn

    /* A connected device (links ()): nmcli's DEVICE, TYPE, STATE, CONNECTION. */
    public class Link : Object {
        public string device;
        public string type;
        public string state;
        public string connection;
    }

    /* A visible Wi-Fi network (networks ()): nmcli's ACTIVE, SSID, SIGNAL, FREQ, CHAN,
     * RATE, SECURITY. */
    public class Network : Object {
        public string active;     // "yes" for the one in use
        public string ssid;
        public string signal;     // 0–100
        public string freq;       // "5180 MHz"
        public string chan;
        public string rate;
        public string security;
    }

    /* An active VPN (vpns ()). Without details, only name, dev and kind. */
    public class Vpn : Object {
        public string name;
        public string dev;
        public string kind;       // WireGuard, VPN, or the plugin's name (Openvpn)
        public string? ip;
        public string? dns;
        public string? endpoint;
        public bool? full;        // all traffic through it; null: can't tell (a plugin's)
    }

    string sys (string path) {
        return (FS_ROOT ?? "") + path;
    }

    /* The fields of an `nmcli -t` line: ":" between them, and "\" before a ":" or a "\"
     * that's in one. */
    public string[] split (string line) {
        string[] fields = {};
        var field = new StringBuilder ();
        for (var i = 0; i < line.length; i++) {
            if (line[i] == '\\' && i + 1 < line.length) {
                field.append_c (line[++i]);
            } else if (line[i] == ':') {
                fields += field.str;
                field.truncate ();
            } else {
                field.append_c (line[i]);
            }
        }
        fields += field.str;
        return fields;
    }

    public string sig_icon (int s) {
        return ICONS[int.min (4, s / 20)];
    }

    /* nmcli's FREQ ("5955 MHz") as the band people know. 6 GHz starts at 5925 MHz, so
     * the first digit can't tell 5 from 6 GHz. */
    public string band (string freq) {
        var digits = 0;
        while (digits < freq.length && freq[digits].isdigit ())
            digits++;
        var mhz = digits > 0 ? int.parse (freq.substring (0, digits)) : 0;
        return mhz >= 5925 ? "6 GHz" : mhz >= 4900 ? "5 GHz" : "2.4 GHz";
    }

    public string human (double bps) {
        foreach (var unit in new string[] {"B/s", "kB/s", "MB/s", "GB/s"}) {
            if (bps < 1000)
                return unit == "B/s" ? @"$(Common.fixed (bps, 0)) $unit" : @"$(Common.fixed (bps, 1)) $unit";
            bps /= 1000;
        }
        return @"$(Common.fixed (bps, 1)) TB/s";
    }

    // device → {rx bytes, tx bytes, when (µs)} at the last rates () call
    HashTable<string, Counted>? counted;

    class Counted : Object {
        public int64 rx;
        public int64 tx;
        public int64 when;
    }

    /* Bytes per second down and up on `dev` since the previous call (the drawer's). */
    public void rates (string dev, out double down, out double up) {
        down = up = 0;
        var rx = Common.read_int (sys (@"/sys/class/net/$dev/statistics/rx_bytes"));
        var tx = Common.read_int (sys (@"/sys/class/net/$dev/statistics/tx_bytes"));
        if (rx == null || tx == null)
            return;
        if (counted == null)
            counted = new HashTable<string, Counted> (str_hash, str_equal);
        var now = get_monotonic_time ();
        var p = counted[dev];
        counted[dev] = new Counted () { rx = rx, tx = tx, when = now };
        // the first look, one after the drawer was closed for a while, or a count from 0 again
        if (p == null || now - p.when > 10 * TimeSpan.SECOND || rx < p.rx || tx < p.tx)
            return;
        var dt = double.max ((now - p.when) / 1e6, 0.1);
        down = (rx - p.rx) / dt;
        up = (tx - p.tx) / dt;
    }

    /* Active VPN connections (WireGuard and NetworkManager VPN plugins like OpenVPN).
     * details=false gives only name/dev/kind (no more nmcli calls), for the bar. */
    public GenericArray<Vpn> vpns (bool details = true) {
        var out_vpns = new GenericArray<Vpn> ();
        foreach (var line in Common.lines (Common.cmd_out ({"nmcli", "-t", "-f", "NAME,TYPE,DEVICE", "connection",
                                                                   "show", "--active"}))) {
            var f = split (line);
            var name = f.length > 0 ? f[0] : "";
            var ctype = f.length > 1 ? f[1] : "";
            var dev = f.length > 2 ? f[2] : "";
            if (ctype != "wireguard" && ctype != "vpn")
                continue;
            var v = new Vpn () { name = name, dev = dev, kind = ctype == "wireguard" ? "WireGuard" : "VPN" };
            if (!details) {
                out_vpns.add (v);
                continue;
            }
            if (ctype == "wireguard") {
                var info = Common.lines (Common.cmd_out ({"nmcli", "-t", "-g", "IP4.ADDRESS,IP4.DNS", "dev", "show", dev}));
                v.ip = info.length > 0 ? before (info[0], "/") : "";
                string[] dns = {};
                for (var i = 1; i < info.length; i++)
                    if (info[i] != "")
                        dns += info[i].replace (" | ", ", ");   // nmcli's way to give several
                v.dns = string.joinv (", ", dns);
                // Only the endpoint and allowed-ips are read; keys are never shown
                var peers = Common.cmd_out ({"nmcli", "-g", "wireguard.peers", "connection", "show", "id", name})
                    .replace ("\\:", ":");
                v.endpoint = "";
                try {
                    MatchInfo m;
                    if (new Regex ("endpoint=([^\\s,]+)").match (peers, 0, out m)) {
                        var ep = m.fetch (1);
                        var colon = ep.last_index_of (":");
                        v.endpoint = colon >= 0 ? ep.substring (0, colon) : ep;
                    }
                } catch (RegexError e) {
                    assert_not_reached ();
                }
                v.full = "0.0.0.0/0" in peers || "::/0" in peers;
            } else {
                var info = Common.lines (Common.cmd_out ({"nmcli", "-t", "-g", "IP4.ADDRESS,IP4.DNS,VPN.TYPE",
                                                          "connection", "show", "id", name}));
                v.ip = info.length > 0 ? before (info[0], "/") : "";
                v.dns = info.length > 1 ? info[1].replace (" | ", ", ") : "";   // nmcli's way to give several
                if (info.length > 2 && info[2] != "") {
                    var t = info[2];
                    var dot = t.last_index_of (".");
                    var last = dot >= 0 ? t.substring (dot + 1) : t;
                    v.kind = Common.capitalize (last);
                } else {
                    v.kind = "VPN";
                }
                v.endpoint = "";
                v.full = null;
            }
            out_vpns.add (v);
        }
        return out_vpns;
    }

    /* What comes before the first `sep` (all of s without one). */
    string before (string s, string sep) {
        var at = s.index_of (sep);
        return at >= 0 ? s.substring (0, at) : s;
    }

    /* The connected Wi-Fi and ethernet devices, each null when there's none. */
    public void links (out Link? wifi, out Link? eth) {
        wifi = eth = null;
        foreach (var line in Common.lines (Common.cmd_out ({"nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "dev"}))) {
            var d = split (line);
            if (d.length < 4)
                continue;
            var l = new Link () { device = d[0], type = d[1], state = d[2], connection = d[3] };
            if (wifi == null && d[1] == "wifi" && d[2] == "connected")
                wifi = l;
            if (eth == null && d[1] == "ethernet" && d[2] == "connected")
                eth = l;
        }
    }

    /* Visible Wi-Fi networks, one per SSID: the active access point first, then the
     * strongest. */
    public GenericArray<Network> networks () {
        var rows = new GenericArray<Network> ();
        // in English: nmcli translates ACTIVE's yes and no, even with -t
        foreach (var line in Common.lines (Common.cmd_out ({"env", "LC_ALL=C.UTF-8", "LANGUAGE=", "nmcli", "-t", "-f",
                                                                   "ACTIVE,SSID,SIGNAL,FREQ,CHAN,RATE,SECURITY",
                                                                   "dev", "wifi", "list", "--rescan", "no"}))) {
            var r = split (line);
            if (r.length >= 7 && r[1] != "" && Common.all_digits (r[2]))
                rows.add (new Network () { active = r[0], ssid = r[1], signal = r[2], freq = r[3], chan = r[4],
                                           rate = r[5], security = r[6] });
        }
        rows.sort ((a, b) => {   // stable
            var by_active = (a.active != "yes" ? 1 : 0) - (b.active != "yes" ? 1 : 0);
            return by_active != 0 ? by_active : int.parse (b.signal) - int.parse (a.signal);
        });
        var nets = new GenericArray<Network> ();
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (var r in rows.data) {
            if (!seen.contains (r.ssid)) {
                seen.add (r.ssid);
                nets.add (r);
            }
        }
        return nets;
    }

    /* Wi-Fi's switch, in nmcli's own English word: "enabled", or "disabled" (turned off). */
    public string radio () {
        return Common.cmd_out ({"env", "LC_ALL=C.UTF-8", "LANGUAGE=", "nmcli", "radio", "wifi"}).strip ();
    }

    /* {icon, text, class} for the bar (the class "wifi vpn" while a VPN is on). */
    public string[] view () {
        Link? wifi, eth;
        links (out wifi, out eth);
        string icon, text, cls;
        if (eth != null) {
            icon = WIRED;
            text = "Wired";
            cls = "ethernet";
        } else if (wifi != null) {
            Network? cur = null;
            var nets = networks ();   // kept: .data is only borrowed
            foreach (var n in nets.data)
                if (n.active == "yes") {
                    cur = n;
                    break;
                }
            icon = sig_icon (cur != null && cur.signal != "" ? int.parse (cur.signal) : 0);
            text = wifi.connection;
            cls = "wifi";
        } else {
            icon = OFFLINE;
            text = "Offline";
            cls = radio () == "disabled" ? "off" : "disconnected";   // you turned it off, or it's lost
        }
        var tunnels = vpns (false);
        if (tunnels.length > 0) {
            var name = tunnels[0].name;
            text = eth != null || wifi != null ? @"$text  $TUNNEL $name" : @"$TUNNEL $name";
            cls = cls + " vpn";
        }
        return {icon, Common.esc (text), cls};
    }

    /* bard: nmcli monitor says when it connects, disconnects or a VPN comes or goes; the
     * signal strength has no event, so it is also read again every 30 s. */
    public void run (Common.Show show) throws Error {
        Common.watch ({"nmcli", "monitor"}, () => show (view ()), null, 30);
    }

#if WIFI_MAIN
    int main (string[] args) {
        Common.command (args, DOC);
        var v = view ();
        if (!(" " in v[2])) {
            Common.print_view (v);
            return 0;
        }
        // two classes: a list ({"class": ["wifi", "vpn"]})
        var b = new Json.Builder ();
        b.begin_object ();
        b.set_member_name ("icon").add_string_value (v[0]);
        b.set_member_name ("text").add_string_value (v[1]);
        b.set_member_name ("class").begin_array ();
        foreach (var c in v[2].split (" "))
            b.add_string_value (c);
        b.end_array ();
        b.end_object ();
        print ("%s\n", Common.dumps (b.get_root ()));
        return 0;
    }
#endif
}
