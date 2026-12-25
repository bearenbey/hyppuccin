/* Monitor settings for the settings app (Settings → Displays):
 * read the outputs, apply a mode / scale / VRR / colour profile change live, and
 * remember it.
 *
 *   monitors            print the outputs and their current settings
 *
 * Picks are saved as "<screen>\t<mode>\t<scale>\t<vrr>" lines in
 * ~/.local/state/rice/monitors, with "\t<profile>" after them for any colour profile but
 * sRGB (profiles.vala says how one is kept); hyprland.lua reads them, so they survive
 * reloads and logins. <screen> is the monitor itself ("desc:<make model serial>"), so its
 * settings follow it to any port and another monitor in that port starts fresh; the
 * laptop's own panel is kept by its port (eDP-1). Older files have "<port> <mode> <scale>
 * <vrr>" lines, which still load. Positions stay "auto". */
namespace Monitors {
    public const string DOC = """
monitors prints the screens and their settings, as Settings → Displays shows them.

  monitors           print each screen: its mode, scale, VRR, colour profile and name
  monitors --help    this text

Settings → Displays changes them, and keeps your picks in ~/.local/state/rice/monitors.
""";

    public string STATE () {
        return Path.build_filename (Common.STATE_DIR (), "rice", "monitors");
    }

    public const double[] SCALES = {1, 1.25, 1.5, 2};

    /* A number in a printf format ("%.2f", "%g"), with a point whatever the locale. */
    string number (double x, string format) {
        var buf = new char[double.DTOSTR_BUF_SIZE];
        return x.format (buf, format);
    }

    string mode (int w, int h, double hz) {
        return @"$(w)x$(h)@$(number (hz, "%.2f"))";
    }

    /* A mode: its size and refresh rate (parse_mode ()). */
    public struct Mode {
        public int w;
        public int h;
        public double hz;
    }

    /* "1920x1080@119.88Hz" → {1920, 1080, 119.88}; one that doesn't parse → {0, 0, 0}. */
    public Mode parse_mode (string s) {
        var text = s.has_suffix ("Hz") ? s.substring (0, s.length - 2) : s;
        var at = text.split ("@");
        if (at.length != 2)
            return Mode ();
        var res = at[0].split ("x");
        int64 w = 0, h = 0;
        double hz = 0;
        if (res.length != 2 || !int64.try_parse (res[0].strip (), out w) || !int64.try_parse (res[1].strip (), out h)
            || !double.try_parse (at[1].strip (), out hz))
            return Mode ();
        return Mode () { w = (int) w, h = (int) h, hz = hz };
    }

    /* What a screen's settings are kept under: the monitor ("desc:…"), the laptop
     * panel by its port. */
    public string key (string name, string description) {
        return name.has_prefix ("eDP") || description == "" ? name : @"desc:$description";
    }

    /* What a live change to a screen is made under: never the name hyprland.lua keeps the
     * screen under. Hyprland adds a change to the rule it has for that name, and an ICC
     * file in it would stay. The latest rule for a screen wins. */
    public string rule (string name, string description) {
        return name.has_prefix ("eDP") && description != "" ? @"desc:$description" : name;
    }

    /* How a screen is connected, in words. */
    public string kind (string name) {
        if (name.has_prefix ("eDP"))
            return "Laptop screen";
        if (name.has_prefix ("HDMI"))
            return "HDMI";
        if (name.has_prefix ("DP"))
            return "DisplayPort / USB-C";
        var parts = name.split ("-");
        return parts.length > 0 ? parts[0] : "";
    }

    /* Whether mode a comes before b: bigger, or as big and faster. */
    bool before (Mode a, Mode b) {
        var area = (int64) a.w * a.h - (int64) b.w * b.h;
        return area != 0 ? area > 0 : a.hz > b.hz;
    }

    /* An output Hyprland knows (outputs ()). */
    public class Output : Object {
        public string name;
        public string desc;
        public string key;
        public string kind;
        public bool disabled;
        public string mode;
        public int[] res;          // {width, height}
        public double hz;
        public string[] modes;     // best first
        public double scale;
        public bool vrr;
        public string profile;     // its colour profile: see profiles.vala
        public string rule;        // see rule ()
        public bool focused;
    }

    double number_of (Json.Object m, string name, double otherwise) {
        var n = m.get_member (name);
        if (n == null)
            return otherwise;
        var t = n.get_value_type ();
        return t == typeof (double) || t == typeof (int64) ? n.get_double () : otherwise;
    }

    bool truth_of (Json.Object m, string name) {
        var n = m.get_member (name);
        if (n == null || n.get_node_type () != Json.NodeType.VALUE)
            return false;
        var t = n.get_value_type ();
        return t == typeof (bool) ? n.get_boolean () : t == typeof (int64) ? n.get_int () != 0
            : t == typeof (double) ? n.get_double () != 0 : t == typeof (string) && n.get_string () != "";
    }

    /* Every output Hyprland knows (also disabled ones), with its current mode, the modes
     * it offers (best first) and its scale / VRR. */
    public GenericArray<Output> outputs () {
        var out_mons = new GenericArray<Output> ();
        var parser = new Json.Parser ();
        try {
            var text = Common.cmd_out ({"hyprctl", "monitors", "all", "-j"});
            parser.load_from_data (text != "" ? text : "[]");
        } catch (Error e) {
            return out_mons;
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.ARRAY)
            return out_mons;
        var kept = saved ();
        foreach (var node in root.get_array ().get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var m = node.get_object ();
            Mode[] modes = {};
            var offered = m.get_member ("availableModes");
            if (offered != null && offered.get_node_type () == Json.NodeType.ARRAY)
                foreach (var e in offered.get_array ().get_elements ()) {
                    if (e.get_value_type () != typeof (string))
                        continue;
                    var x = parse_mode (e.get_string ());
                    var seen = false;
                    foreach (var y in modes)
                        if (y.w == x.w && y.h == x.h && y.hz == x.hz)
                            seen = true;
                    if (!seen)
                        modes += x;
                }
            for (var i = 1; i < modes.length; i++)   // biggest, then fastest, first (stable)
                for (var j = i; j > 0 && before (modes[j], modes[j - 1]); j--) {
                    var x = modes[j];
                    modes[j] = modes[j - 1];
                    modes[j - 1] = x;
                }
            var cur = Mode () { w = (int) number_of (m, "width", 0), h = (int) number_of (m, "height", 0),
                                hz = number_of (m, "refreshRate", 0) };
            // the reported rate (144.00301) is the nearest offered one (144.00)
            Mode? best = null;
            foreach (var x in modes)
                if (x.w == cur.w && x.h == cur.h && (best == null || (x.hz - cur.hz).abs () < (best.hz - cur.hz).abs ()))
                    best = x;
            if (best != null)
                cur = best;
            var o = new Output ();
            o.name = Common.text_of (m, "name");
            var desc = (Common.text_of (m, "make") + " " + Common.text_of (m, "model")).strip ();
            o.desc = desc != "" ? desc : Common.text_of (m, "description");
            o.key = key (o.name, Common.text_of (m, "description"));
            o.kind = kind (o.name);
            o.disabled = truth_of (m, "disabled");
            o.mode = mode (cur.w, cur.h, cur.hz);
            o.res = {cur.w, cur.h};
            o.hz = cur.hz;
            string[] names = {};
            foreach (var x in modes)
                names += mode (x.w, x.h, x.hz);
            o.modes = names;
            o.scale = Math.rint (number_of (m, "scale", 1) * 100) / 100;
            o.vrr = truth_of (m, "vrr");
            // Hyprland says which colour space a screen has, but not its ICC file
            var space = Common.text_of (m, "colorManagementPreset");
            var pick = lookup (kept, o.key);
            o.profile = pick != null && Profiles.is_file (pick.profile) && FileUtils.test (pick.profile, FileTest.EXISTS)
                ? pick.profile : space != "srgb" ? space : "";
            o.rule = rule (o.name, Common.text_of (m, "description"));
            o.focused = truth_of (m, "focused");
            out_mons.add (o);
        }
        return out_mons;
    }

    public string fmt_scale (double s) {
        return number (s, "%g");
    }

    /* Text as Lua writes it, in quotes. */
    string lua_text (string s) {
        return "\"" + s.replace ("\\", "\\\\").replace ("\"", "\\\"").replace ("\n", "\\n") + "\"";
    }

    /* Change an output now (hyprland.lua isn't touched; save () makes it stick): null,
     * or what went wrong. rule: the output's own (rule ()); was: the colour profile it
     * has now. */
    public string? apply (string rule, string mode, double scale, bool vrr, string profile, string was) {
        // Hyprland takes no empty icc: a file only goes when its rules start over
        if (Profiles.is_file (was) && !Profiles.is_file (profile))
            reload ();
        var colours = Profiles.is_file (profile) ? "icc = " + lua_text (profile)
                                                 : "cm = " + lua_text (profile != "" ? profile : "srgb");
        // Hyprland 0.57 takes "edid" for BT.2020, tells the screen so, and warns that it isn't
        // in 10-bit mode; the colours sent are the screen's own (hyprland.lua does the same)
        if (profile == "edid")
            colours += ", supports_wide_color = -1";
        else if (was == "edid")   // the rule keeps it off otherwise; 0: Hyprland chooses
            colours += ", supports_wide_color = 0";
        var lua = @"hl.monitor({ output = $(lua_text (rule)), mode = \"$mode\", position = \"auto\", "
                  + @"scale = \"$(fmt_scale (scale))\", vrr = $(vrr ? 1 : 0), $colours })";
        // Hyprland 0.57 leaves the graphics card's calibration curves as they were when only
        // the profile changes: the screen is set up afresh, which can blink
        if (profile != was && (Profiles.has_curves (was) || Profiles.has_curves (profile)))
            lua += "; hl.dispatch(hl.dsp.force_renderer_reload())";
        string said, err;
        try {
            Common.capture ({"hyprctl", "eval", lua}, out said, out err, 10);
        } catch (Error e) {
            return Common.first_chars (e.message, 120);
        }
        if (said.strip () == "ok")
            return null;
        var what = Common.first_chars ((said != "" ? said : err).strip (), 120);
        return what != "" ? what : "Hyprland didn't take the change, and doesn't say why. Try again.";
    }

    /* Hyprland reads its config again, and with it the saved settings. */
    public void reload () {
        Common.cmd_out ({"hyprctl", "reload"}, 10);
    }

    /* A screen's saved settings (saved ()). */
    public class Setting : Object {
        public string screen;   // see key ()
        public string mode;
        public string scale;
        public bool vrr;
        public string profile;
    }

    /* Each screen's settings as save () saved them, in the file's order. */
    public GenericArray<Setting> saved () {
        var out_saved = new GenericArray<Setting> ();
        foreach (var line in (Common.read (STATE ()) ?? "").replace ("\r\n", "\n").split ("\n")) {
            string[] p = {};
            if ("\t" in line) {           // tabs: a description has spaces
                p = line.split ("\t");
            } else {
                foreach (var w in line.split_set (" \t\r\x0b\x0c"))
                    if (w != "")
                        p += w;
            }
            if (p.length != 4 && !(p.length == 5 && "\t" in line))
                continue;
            var s = lookup (out_saved, p[0]);
            if (s == null) {
                s = new Setting () { screen = p[0] };
                out_saved.add (s);
            }
            s.mode = p[1];
            s.scale = p[2];
            s.vrr = p[3] == "1";
            s.profile = p.length == 5 ? p[4] : "";
        }
        return out_saved;
    }

    /* A screen's saved settings in saved ()'s list, or null. */
    public Setting? lookup (GenericArray<Setting> list, string screen) {
        foreach (var s in list.data)
            if (s.screen == screen)
                return s;
        return null;
    }

    void write (GenericArray<Setting> list) {
        var text = new StringBuilder ();
        foreach (var s in list.data)
            text.append (@"$(s.screen)\t$(s.mode)\t$(s.scale)\t$(s.vrr ? 1 : 0)$(s.profile != "" ? "\t" : "")$(s.profile)\n");
        try {
            Common.write_atomic (STATE (), text.str);
        } catch (FileError e) {
            warning ("%s", e.message);
        }
    }

    /* at: where a screen that isn't saved goes in the file (Settings' Undo of forget ()
     * puts it back in its place; -1: last). */
    public void save (string screen, string mode, double scale, bool vrr, string profile, int at = -1) {
        var list = saved ();
        var s = lookup (list, screen);
        if (s == null) {
            s = new Setting () { screen = screen };
            if (at >= 0)
                list.insert (int.min (at, list.length), s);
            else
                list.add (s);
        }
        s.mode = mode;
        s.scale = fmt_scale (scale);
        s.vrr = vrr;
        s.profile = profile;
        write (list);
    }

    public void forget (string screen) {
        var list = saved ();
        var s = lookup (list, screen);
        if (s != null) {
            list.remove (s);
            write (list);
        }
    }

#if MONITORS_MAIN
    /* Pad s with spaces to n characters. */
    string pad (string s, int n) {
        var count = s.char_count ();
        return count >= n ? s : s + string.nfill (n - count, ' ');
    }

    /* bin/monitors: every output and its settings (it takes only --help). */
    int main (string[] args) {
        Common.command (args, DOC);
        var outs = outputs ();   // kept: .data is only borrowed
        foreach (var o in outs.data)
            print ("%s %s scale %s  vrr %s  %s  %s\n", pad (o.name, 8), pad (o.disabled ? "off" : o.mode, 20),
                   fmt_scale (o.scale), o.vrr ? "on" : "off", Profiles.name_of (o.profile), o.desc);
        return 0;
    }
#endif
}
