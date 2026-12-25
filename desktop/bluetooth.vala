/* The bar's Bluetooth item: bard follows it, and `bluetooth`
 * prints it once. (adapter () and devices () are also the Bluetooth drawer's.)
 * `bluetooth trust` trusts every paired device. */
namespace Bluetooth {
    public const string DOC = """bluetooth prints the bar's Bluetooth item.

  bluetooth           print it once, as the bar shows it: one JSON line
  bluetooth trust     trust every paired device, so it reconnects by itself
  bluetooth --help    this text

The bar follows it while the desktop runs, and the Bluetooth drawer reads the same.""";

    // icon name → {glyph, kind}
    const string[,] DEV_ICONS = {
        {"input-keyboard", "\xf3\xb0\x8c\x8c", "keyboard"}, {"input-mouse", "\xf3\xb0\x8d\xbd", "mouse"},
        {"input-gaming", "\xf3\xb0\x8a\xb4", "controller"}, {"audio-headset", "\xf3\xb0\x8b\x8e", "headset"},
        {"audio-headphones", "\xf3\xb0\x8b\x8b", "headphones"}, {"audio-card", "\xf3\xb0\x93\x83", "speaker"},
        {"phone", "\xf3\xb0\x8f\xb2", "phone"}, {"computer", "\xf3\xb0\x8c\xa2", "computer"}
    };
    const string ICON_ON = "\xf3\xb0\x82\xaf";      // U+F00AF: bluetooth (a device of no kind it knows; on)
    const string ICON_OFF = "\xf3\xb0\x82\xb2";         // U+F00B2: bluetooth-off
    const string ICON_CONNECTED = "\xf3\xb0\x82\xb1";   // U+F00B1: bluetooth-connect

    /* The Bluetooth controller (adapter ()). */
    public class Adapter : Object {
        public bool powered;
        public string alias;
    }

    /* A paired device (devices ()). */
    public class Device : Object {
        public string mac;
        public string name;
        public string kind;
        public string icon;
        public bool connected;
        public bool trusted;
        public int? battery;
    }

    /* The first group of `pattern` where it's first in `text`, or null. */
    string? search (string pattern, string text) {
        try {
            MatchInfo m;
            return new Regex (pattern).match (text, 0, out m) ? m.fetch (1) : null;
        } catch (RegexError e) {
            return null;
        }
    }

    /* The controller, or null without one. */
    public Adapter? adapter () {
        var show = Common.cmd_out ({"bluetoothctl", "show"});
        if (!show.chug ().has_prefix ("Controller"))   // "No default controller available", or nothing
            return null;
        var a = new Adapter ();
        a.powered = "Powered: yes" in show;
        a.alias = search ("Alias: (.+)", show) ?? search ("Name: (.+)", show) ?? "Bluetooth";
        return a;
    }

    /* Paired (or "Connected") devices in bluetoothctl's order, connected ones first. */
    public GenericArray<Device> devices (string which = "Paired") {
        var out_devs = new GenericArray<Device> ();
        Regex line_re;
        try {
            line_re = new Regex ("Device (\\S+) (.+)", RegexCompileFlags.ANCHORED);
        } catch (RegexError e) {
            assert_not_reached ();
        }
        foreach (var line in Common.lines (Common.cmd_out ({"bluetoothctl", "devices", which}))) {
            MatchInfo m;
            if (!line_re.match (line, 0, out m))
                continue;
            var info = Common.cmd_out ({"bluetoothctl", "info", m.fetch (1)});
            var b = search ("Battery Percentage: \\S+ \\((\\d+)\\)", info);
            var ic = search ("Icon: (\\S+)", info) ?? "";
            var d = new Device ();
            d.mac = m.fetch (1);
            d.name = m.fetch (2);
            d.icon = ICON_ON;
            d.kind = "device";
            for (var i = 0; i < DEV_ICONS.length[0]; i++)
                if (DEV_ICONS[i, 0] == ic) {
                    d.icon = DEV_ICONS[i, 1];
                    d.kind = DEV_ICONS[i, 2];
                }
            d.connected = "\tConnected: yes" in info;
            d.trusted = "\tTrusted: yes" in info;
            d.battery = b != null ? (int?) int.parse (b) : null;
            out_devs.add (d);
        }
        out_devs.sort ((a, b) => (a.connected ? 0 : 1) - (b.connected ? 0 : 1));   // stable
        return out_devs;
    }

    /* Trust paired devices that aren't yet. Without trust, bluetoothd refuses a device
     * that reconnects on its own (earbuds out of the case: "a2dp auth_cb() Access
     * denied") unless an agent happens to be running. */
    public void trust_paired (GenericArray<Device>? devs = null) {
        var all = devs ?? devices ();   // kept: .data is only borrowed
        foreach (var d in all.data)
            if (!d.trusted)
                Common.cmd_out ({"bluetoothctl", "trust", d.mac});
    }

    /* {icon, text, class} for the bar. */
    public string[] view () {
        var a = adapter ();
        if (a == null)
            return {ICON_OFF, "No adapter", "disabled"};
        if (!a.powered)
            return {ICON_OFF, "Off", "off"};
        var conn = devices ("Connected");
        if (conn.length == 0)
            return {ICON_ON, "On", "on"};
        var d = conn[0];
        var text = Common.trunc (d.name, 16) + (d.battery != null ? @" $(d.battery)%" : "");
        if (conn.length > 1)
            text += @" +$(conn.length - 1)";
        return {ICON_CONNECTED, Common.esc (text), "connected"};
    }

    // D-Bus properties that change what the bar shows (scans add lots of other noise)
    public const string[] EVENTS = {"'Powered'", "'Connected'", "'Percentage'", "'Alias'", "InterfacesRemoved"};

    /* bard: read again on the BlueZ D-Bus events above (and every 2 min). */
    public void run (Common.Show show) throws Error {
        Common.watch ({"gdbus", "monitor", "--system", "--dest", "org.bluez"}, () => show (view ()),
                      (text) => {
                          foreach (var k in EVENTS)
                              if (k in text)
                                  return true;
                          // "The name org.bluez is owned by …", or no longer, in any language:
                          // a signal's line starts with its object's path
                          foreach (var line in Common.lines (text))
                              if (line != "" && !line.has_prefix ("/"))
                                  return true;
                          return false;
                      }, 120);
    }

#if BLUETOOTH_MAIN
    int main (string[] args) {
        if (Common.command (args, DOC, {"trust"}) == "trust")
            trust_paired ();
        else
            Common.print_view (view ());
        return 0;
    }
#endif
}
