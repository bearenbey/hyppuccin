/* Graphics: every graphics card (desktop/gpu.vala) and what can be set for them.
 * The live view's data is graphics_get ()'s, as JSON. */
namespace PageGraphics {
    public const string GPU_ICON = "\xf3\xb0\xa2\xae";   // U+F08AE
    public const string NVIDIA_VAAPI = "/usr/lib/dri/nvidia_drv_video.so";   // libva-nvidia-driver
    public const string POWERD = "/usr/lib/systemd/system/nvidia-powerd.service";

    string? vaapi_known = null;   // the VA-API driver doesn't change while the app runs
    int vaapi_asked = 0;          // how often it gave no answer: a card that wakes up is asked again

    /* Its name and version: "Intel iHD driver for Intel(R) Gen Graphics - 26.3.5 ()" is "Intel iHD
     * driver 26.3.5", "Mesa Gallium driver 26.3.3 for AMD Radeon …" is "Mesa Gallium driver 26.3.3". */
    public string short_driver (string said) {
        try {
            MatchInfo m;
            if (new Regex ("^(.*?driver)(?: (\\S+))? for (?:.* - ([0-9][^ ]*))?").match (said, 0, out m)) {
                var version = (m.fetch (2) ?? "") + (m.fetch (3) ?? "");
                return m.fetch (1) + (version != "" ? " " + version : "");
            }
        } catch (RegexError e) {
        }
        return said;
    }

    /* The video decoding driver apps get (vainfo), or null. */
    public string? vaapi_driver () {
        if (vaapi_known != null || vaapi_asked >= 3 || Environment.find_program_in_path ("vainfo") == null)
            return vaapi_known;
        try {
            MatchInfo m;
            var said = Core.run ({"vainfo"}, 10).stdout;   // kept: the match points into it
            if (new Regex ("Driver version:\\s*(.+)").match (said, 0, out m))
                vaapi_known = short_driver (m.fetch (1).strip ());
        } catch (RegexError e) {
        }
        vaapi_asked++;
        return vaapi_known;
    }

    public Json.Node? graphics_get () throws GLib.Error {
        var cards = new Json.Array ();
        var nvidia = false;
        var nvidia_desktop = false;
        foreach (var c in Gpu.cards ()) {
            var info = new Json.Array ();
            foreach (var d in Gpu.details (c)) {   // first: it gives the card its retail name
                var pair = new Json.Array ();
                pair.add_string_element (d.label);
                pair.add_string_element (d.value);
                info.add_array_element (pair);
            }
            var now = new Json.Object ();
            var s = Gpu.stats (c);
            if (s != null)
                foreach (var name in s.names ()) {
                    var v = s.get (name);
                    if (v != null)
                        now.set_double_member (name, (!) v);
                    else
                        now.set_null_member (name);
                }
            var o = new Json.Object ();
            o.set_string_member ("pci", c.pci);
            o.set_string_member ("vendor", c.vendor);
            o.set_string_member ("name", c.name);
            o.set_string_member ("driver", c.driver);
            o.set_boolean_member ("desktop", c.desktop);
            o.set_boolean_member ("asleep", c.asleep);
            o.set_array_member ("info", info);
            o.set_object_member ("now", now);
            cards.add_object_element (o);
            nvidia = nvidia || c.driver == "nvidia";
            nvidia_desktop = nvidia_desktop || (c.driver == "nvidia" && Core.read_text (c.path + "/boot_vga").strip () == "1");
        }
        // decoding is a switch when the boot screen came up on NVIDIA (hyprland.lua sets its
        // variables only then, whatever another screen hangs on) and libva-nvidia-driver is installed; vainfo isn't needed for it
        var nvidia_vaapi = nvidia_desktop && FileUtils.test (NVIDIA_VAAPI, FileTest.EXISTS);
        var d = new Json.Object ();
        d.set_array_member ("cards", cards);
        d.set_boolean_member ("nvidia_desktop", nvidia_desktop);
        d.set_boolean_member ("nvidia_vaapi", nvidia_vaapi);
        var driver = nvidia_vaapi ? null : vaapi_driver ();   // here, off the main thread
        if (driver != null)
            d.set_string_member ("vaapi_driver", driver);
        else
            d.set_null_member ("vaapi_driver");
        d.set_boolean_member ("video_decoding", Core.flag (Core.table (Core.lead (), "graphics"), "video_decoding", true));
        if (nvidia && FileUtils.test ((Gpu.FS_ROOT ?? "") + POWERD, FileTest.EXISTS))
            d.set_boolean_member ("powerd", Core.unit_active ("nvidia-powerd"));
        else
            d.set_null_member ("powerd");
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (d);
        return node;
    }

    double? reading (Json.Object n, string key) {
        return Common.number (Core.get (n, key));
    }

    /* One card: what it is and, while it's awake, how it's doing. */
    public Gtk.Widget card_group (Json.Object c) {
        Theme.load ();
        var desktop = Core.flag (c, "desktop");
        var state = desktop ? "runs the desktop"
                  : Core.flag (c, "asleep") ? "asleep: powered down while nothing uses it" : "not driving a screen";
        var n = Core.table (c, "now");
        var vendor = Core.text (c, "vendor");
        Gtk.Widget?[] rows = {Ui.row (Core.text (c, "name"), "%s · %s".printf (vendor, state), {}, GPU_ICON,
                                      desktop ? Theme.COLORS["teal"] : null, desktop, true)};
        var util = reading (n, "util");
        if (util != null)
            rows += Ui.row ("Load", null, {Ui.value ("%.0f%%".printf ((!) util), null, true)});
        var mem_total = reading (n, "mem_total");
        if (mem_total != null && mem_total != 0) {
            var used = (reading (n, "mem_used") ?? 0) / 1024;
            rows += Ui.row ("Video memory", null, {Ui.value ("%.1f of %.0f GiB in use".printf (used, (!) mem_total / 1024),
                                                             null, true)});
        }
        var temp = reading (n, "temp");
        if (temp != null)
            rows += Ui.row ("Temperature", null, {Ui.value ("%.0f °C".printf ((!) temp),
                                                            (!) temp >= 85 ? Theme.COLORS["yellow"] : null, true)});
        var power = reading (n, "power");
        if (power != null)
            rows += Ui.row ("Power", null, {Ui.value ("%.0f W".printf ((!) power), null, true)});
        var clock = reading (n, "clock");
        if (clock != null)
            rows += Ui.row ("Clock", null, {Ui.value ("%.0f MHz".printf ((!) clock), null, true)});
        // the total is in the live line above while the card is awake
        var info = Core.get (c, "info");
        if (info != null && info.get_node_type () == Json.NodeType.ARRAY)
            foreach (var kv in info.get_array ().get_elements ()) {
                var k = kv.get_array ().get_string_element (0);
                var v = kv.get_array ().get_string_element (1);
                if (!(k == "Video memory" && mem_total != null && mem_total != 0))
                    rows += Ui.row (k, null, {Ui.value (v)});
            }
        return Ui.group (vendor, rows);
    }

    /* What can be set for these cards: video decoding, Dynamic Boost, watching it live
     * (nvtop). */
    public Gtk.Widget graphics_options (Json.Object d) {
        Gtk.Widget?[] rows = {};
        var decoding = Core.flag (d, "video_decoding");
        if (Core.flag (d, "nvidia_vaapi")) {
            rows += Ui.row ("Hardware video decoding",
                            "Apps decode video on the GPU. If it stutters, turn it off and restart the app",
                            {Panel.@switch (decoding, (on) => Core.save ("graphics", "video_decoding", Core.bool_value (on)))});
        } else if (Environment.find_program_in_path ("vainfo") == null) {   // what tells which driver apps get
            rows += Ui.needs ("Hardware video decoding", "libva-utils", "Shows the driver apps get. ");
        } else {
            var drv = Core.text (d, "vaapi_driver");
            rows += Ui.row ("Hardware video decoding", "The driver apps get",
                            {Ui.value (drv != "" ? drv : "No VA-API driver found")});
        }
        var powerd = Core.get (d, "powerd");
        if (powerd != null && !powerd.is_null ()) {
            rows += Ui.row ("Dynamic Boost", "Spare CPU power for the GPU (nvidia-powerd). Asks for your password",
                            {Panel.@switch (powerd.get_boolean (), (on) => {
                                var verb = on ? "enable" : "disable";
                                Core.in_popup ("rice-popup", "Dynamic Boost", "sudo systemctl %s --now nvidia-powerd".printf (verb),
                                               () => Core.live_refresh (true));
                            })});
        }
        if (Environment.find_program_in_path ("nvtop") != null)
            rows += Ui.row ("Watch it live", "Load, memory, temperature and the apps using it (nvtop)",
                            {Panel.pill ("Open", () => Panel.in_terminal ({"nvtop"}))});
        else
            rows += Ui.needs ("Watch it live", "nvtop");
        string[] env = {};
        if (Core.flag (d, "nvidia_desktop")) {
            env += "__GLX_VENDOR_LIBRARY_NAME=nvidia";
            if (decoding) {
                env += "LIBVA_DRIVER_NAME=nvidia";
                env += "NVD_BACKEND=direct";
            } else {
                env += "LIBVA_DRIVER_NAME=";
            }
        }
        rows += Ui.disclosure ("Advanced", "What's set for apps", {
            Ui.row ("Set for apps", env.length > 0 ? string.joinv (" · ", env) : "Nothing: Mesa finds its own way",
                    {}, null, null, false, false, true)
        }, "graphics");   // by hyprland.lua; the variables as they are, cut with … when they don't fit
        return Ui.group ("Options", rows);
    }

    public Gtk.Widget graphics_build (Json.Node? data) {
        Json.Object d = data != null && data.get_node_type () == Json.NodeType.OBJECT ? data.get_object () : new Json.Object ();
        var cards = Core.get (d, "cards");
        if (cards == null || cards.get_node_type () != Json.NodeType.ARRAY || cards.get_array ().get_length () == 0)
            return Panel.vbox ({Ui.empty ("No graphics card found on the PCI bus.")});
        Gtk.Widget?[] groups = {};
        foreach (var c in cards.get_array ().get_elements ())
            groups += card_group (c.get_object ());
        groups += graphics_options (d);
        return Panel.vbox (groups);
    }

    public Gtk.Widget graphics_page (Window.Window win) throws GLib.Error {
        var make = Ui.live_page ("Graphics", "Your graphics card: what it is, how it's doing, and its settings.",
                                 graphics_get, graphics_build, 2000);
        return make (win);
    }
}
