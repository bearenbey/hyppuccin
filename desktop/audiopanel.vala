/* The audio drawer: output and microphone volume, device picker,
 * per-app volume. Opened by clicking the bar's audio item; again (or Esc) closes it.
 * Settings → Sound reads get (). */
namespace Audiopanel {
    /* A level's glyph (Audio.out_icon, or the microphone's). */
    public delegate string IconFunc (int v);

    /* Audio.state (apps = true) is shared with the bar's item: the sinks, the sources, the
     * default of each (sink, src) and the apps playing (inputs). */
    public Json.Node? get () throws Error {
        return Audio.state (true);
    }

    string[] plus (string[] cmd, string word) {
        string[] argv = cmd;
        argv += word;
        return argv;
    }

    public Gtk.Widget volume_row (IconFunc icon_fn, Json.Object obj, string[] set_cmd, string[] mute_cmd,
                                  string muted_icon) {
        var v = Audio.vol (obj);
        var muted = Common.truthy (obj.get_member ("mute"));
        string[] set = set_cmd;
        string[] mute = mute_cmd;
        return Panel.slider_row (muted ? muted_icon : icon_fn (v), v, (val) => Panel.sh (plus (set, @"$val%")),
                                 0, 100, 1, muted ? new string[] {"dim"} : new string[] {}, null,
                                 muted ? "Muted" : null,
                                 () => {
                                     Panel.sh (mute);
                                     Drawers.refresh (150);
                                 },
                                 muted ? "Unmute" : "Mute", Theme.COLORS[muted ? "muted" : "teal"]);
    }

    public Gtk.Widget devices (Json.Array devs, string? default_name, string set_default, string icon) {
        Gtk.Widget[] rows = {};
        foreach (var node in devs.get_elements ()) {
            var d = node.get_object ();
            var dev_name = d.get_string_member_with_default ("name", "");
            var on = dev_name == default_name;
            Kit.Callback? click = null;
            if (!on)
                click = () => {
                    Panel.sh ({"pactl", set_default, dev_name});
                    Drawers.refresh (200);
                };
            rows += Panel.item (icon, Audio.short (d.get_string_member_with_default ("description", "")), "",
                                on ? "Default" : "", on, (owned) click);
        }
        return Panel.item_list (rows);
    }

    /* Output (kind "sink") or microphone ("source"): the default device's volume, and a
     * picker when there's more than one. */
    public void device_section (Gtk.Box box, string title, string kind, Json.Object? dev, Json.Array devs,
                                IconFunc icon_fn, string muted_icon, string icon, string none) {
        box.append (Panel.section (title));
        if (dev == null || dev.get_size () == 0) {
            box.append (Panel.label (none, {"empty"}, 0.5f));   // the Empty state piece
            return;
        }
        var dflt = "@DEFAULT_%s@".printf (Common.upper (kind));
        box.append (Drawers.ell (Panel.label (Audio.short (dev.get_string_member_with_default ("description", "")),
                                              {"subtle"})));
        box.append (volume_row (icon_fn, dev, {"pactl", @"set-$kind-volume", dflt},
                                {"pactl", @"set-$kind-mute", dflt, "toggle"}, muted_icon));
        if (devs.get_length () > 1)
            box.append (devices (devs, dev.get_string_member_with_default ("name", ""), @"set-default-$kind", icon));
    }

    Json.Object? object_at (Json.Node? d, string key) {
        var n = Drawers.at (d, key);
        return n != null && n.get_node_type () == Json.NodeType.OBJECT ? n.get_object () : null;
    }

    Json.Array array_at (Json.Node? d, string key) {
        var n = Drawers.at (d, key);
        return n != null && n.get_node_type () == Json.NodeType.ARRAY ? n.get_array () : new Json.Array ();
    }

    /* A stream's property as text ("" when it hasn't it). */
    string prop (Json.Object p, string key) {
        var n = p.get_member (key);
        return n == null || n.is_null () ? "" : Drawers.str (n);
    }

    public Gtk.Widget build (Json.Node? d) {
        var speaker = Kit.glyph (0xF04C3);
        var box = Panel.vbox ({Panel.header (speaker, "Audio")});
        device_section (box, "Output", "sink", object_at (d, "sink"), array_at (d, "sinks"), Audio.out_icon,
                        Audio.MUTED (), speaker, "No output device");
        device_section (box, "Microphone", "source", object_at (d, "src"), array_at (d, "sources"),
                        (v) => Audio.MIC (), Audio.MIC_OFF (), Audio.MIC (), "No microphone");

        var inputs = array_at (d, "inputs");
        if (inputs.get_length () > 0) {
            var first = true;
            foreach (var node in inputs.get_elements ()) {
                var i = node.get_object ();
                if (!i.has_member ("index") || i.get_null_member ("index"))   // nothing to change it by
                    continue;
                if (first)
                    box.append (Panel.section ("Apps"));
                first = false;
                var pn = i.get_member ("properties");
                var p = pn != null && pn.get_node_type () == Json.NodeType.OBJECT ? pn.get_object () : new Json.Object ();
                var name = prop (p, "application.name");
                if (name == "")
                    name = prop (p, "media.name");
                if (name == "")
                    name = "Unknown";
                var media = prop (p, "media.name");
                var who = Drawers.ell (Panel.label (name + (media != "" && media != name ? @"  ·  $media" : ""),
                                                    {"subtle"}));
                box.append (Drawers.below (who, Panel.XS ()));
                var index = Drawers.str (i.get_member ("index"));
                box.append (volume_row ((v) => Kit.glyph (0xF0388), i, {"pactl", "set-sink-input-volume", index},
                                        {"pactl", "set-sink-input-mute", index, "toggle"}, Kit.glyph (0xF038A)));
            }
        }
        return box;
    }

    /* How the desktop opens it (drawers.vala). Settings → Sound reads get (). */
    public Drawers.Spec DRAWER () {
        return new Drawers.Spec () { get = get, build = build, interval = 1500 };
    }
}
