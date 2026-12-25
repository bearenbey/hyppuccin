/* Sound: output, microphone and per-app volume, from the volume drawer's state reader
 * (Audiopanel.get). */
namespace PageSound {
    Gtk.Widget[] devices (Json.Node? devs, string? default_name, string cmd, string icon) {
        Gtk.Widget[] rows = {};
        if (devs == null || devs.get_node_type () != Json.NodeType.ARRAY)
            return rows;
        foreach (var dn in devs.get_array ().get_elements ()) {
            var dev = dn.get_object ();
            var name = Core.text (dev, "name");
            var on = default_name != null && name == default_name;
            rows += Ui.row (Audio.short (Core.text (dev, "description")), null, {
                on ? (Gtk.Widget) Panel.label ("In use", {"teal"})
                   : Panel.pill ("Use", () => {
                       Panel.sh ({"pactl", cmd, name});
                       Core.live_refresh (false, 200);
                   })
            }, icon, on ? Theme.COLORS["teal"] : null, on);
        }
        return rows;
    }

    Gtk.Widget vol_row (string title, Json.Object obj, string kind, string icon, string muted_icon) {
        string target, what;
        if (kind == "sink") {
            target = "@DEFAULT_SINK@";
            what = "sink";
        } else if (kind == "source") {
            target = "@DEFAULT_SOURCE@";
            what = "source";
        } else {
            var index = Core.get (obj, "index");
            target = index == null || index.is_null () ? "None"
                   : index.get_value_type () == typeof (int64) ? index.get_int ().to_string () : Core.text (obj, "index");
            what = "sink-input";
        }
        return Ui.row (title, null, {Ui.volume_slider (
            Audio.vol (obj), Core.flag (obj, "mute"), (v) => Panel.sh ({"pactl", "set-%s-volume".printf (what), target, "%d%%".printf (v)}),
            () => {
                Panel.sh ({"pactl", "set-%s-mute".printf (what), target, "toggle"});
                Core.live_refresh (false, 150);
            }, icon, muted_icon)});
    }

    Json.Object? object_of (Json.Object d, string key) {
        var n = Core.get (d, key);
        return n != null && n.get_node_type () == Json.NodeType.OBJECT ? n.get_object () : null;
    }

    public Gtk.Widget sound_build (Json.Node? data) {
        Theme.load ();
        Json.Object d = data != null && data.get_node_type () == Json.NodeType.OBJECT ? data.get_object () : new Json.Object ();
        var box = Panel.vbox ({});
        var sink = object_of (d, "sink");
        var src = object_of (d, "src");
        Gtk.Widget?[] output = {sink != null ? vol_row ("Volume", sink, "sink", Audio.out_icon (Audio.vol (sink)),
                                                        "\xf3\xb0\x9d\x9f")   // U+F075F
                                             : Ui.empty ("No output device")};
        foreach (var r in devices (Core.get (d, "sinks"), sink != null ? Core.text (sink, "name") : null,
                                   "set-default-sink", "\xf3\xb0\x93\x83"))   // U+F04C3
            output += r;
        box.append (Ui.group ("Output", output));
        Gtk.Widget?[] mic = {src != null ? vol_row ("Volume", src, "source", "\xf3\xb0\x8d\xac", "\xf3\xb0\x8d\xad")   // U+F036C, U+F036D
                                         : Ui.empty ("No microphone")};
        foreach (var r in devices (Core.get (d, "sources"), src != null ? Core.text (src, "name") : null,
                                   "set-default-source", "\xf3\xb0\x8d\xac"))
            mic += r;
        box.append (Ui.group ("Microphone", mic));
        Gtk.Widget?[] apps = {};
        var inputs = Core.get (d, "inputs");
        if (inputs != null && inputs.get_node_type () == Json.NodeType.ARRAY)
            foreach (var n in inputs.get_array ().get_elements ()) {
                var i = n.get_object ();
                var index = Core.get (i, "index");
                if (index == null || index.is_null ())   // nothing to change it by
                    continue;
                var props = Core.table (i, "properties");
                var name = Core.text (props, "application.name");
                if (name == "")
                    name = Core.text (props, "media.name");
                if (name == "")
                    name = "Unknown";
                var media = Core.text (props, "media.name");
                apps += vol_row (name + (media != "" && media != name ? " · %s".printf (media) : ""), i, "app",
                                 "\xf3\xb0\x8e\x88", "\xf3\xb0\x8e\x8a");   // U+F0388, U+F038A
            }
        if (apps.length == 0)
            apps += Ui.empty ("Nothing playing");
        box.append (Ui.group ("Apps playing", apps));
        return box;
    }

    public Gtk.Widget sound_page (Window.Window win) throws GLib.Error {
        var make = Ui.live_page ("Sound", "Output, microphone and per-app volume.", Audiopanel.get, sound_build, 1500);
        return make (win);
    }
}
