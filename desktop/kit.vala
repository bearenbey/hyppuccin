/* The kit: the stylesheet from kit.css, drawn by `rice apply` and read
 * as the program starts, so a new theme never needs a build (the theme's values are
 * theme.vala's); the bar's and the notifications' stylesheets, made from the theme here;
 * the design values (DESIGN.md). Then the pieces every window is made of (DESIGN.md →
 * The kit), which panel.vala's drawers share: label, colored, hbox, control. */
namespace Kit {
    public delegate void Callback ();

    // The spacing steps by name (rice.toml [space], DESIGN.md): every padding, margin
    // and gap in a drawer or in Settings is one of these.
    public int XXS () {
        return space ("xxs");
    }

    public int XS () {
        return space ("xs");
    }

    public int S () {
        return space ("s");
    }

    public int M () {
        return space ("m");
    }

    public int L () {
        return space ("l");
    }

    public int XL () {
        return space ("xl");
    }

    int space (string step) {
        Theme.load ();
        return Theme.SPACE[step];
    }

    /* kit.css: drawn from kit.css.tmpl. */
    public string CSS () {
        return Path.build_filename (Theme.desktop_dir (), "kit.css");
    }

    /* 20 em, px: every slider in Settings and the volume pop-up, so they line up. */
    public int wide () {
        Theme.load ();
        return 20 * Theme.TYPE["body"];
    }

    /* A number as CSS reads it, whatever the locale: 0.8, 0.25, and 1 when it's whole
     * (rice.toml's `opacity = 1`, `duration = 0`). */
    string num (double v) {
        return v == Math.floor (v) && v.abs () < 1e15 ? ((int64) v).to_string () : Common.float_repr (v);
    }

    /* A theme colour as see-through rgba() (rice.toml [glass]); Hyprland blurs behind it.
     * alpha < 0: Theme.GLASS. */
    public string glass (string role, double alpha = -1) {
        Theme.load ();
        var h = Theme.COLORS[role].offset (1);
        return "rgba(%d, %d, %d, %s)".printf (hex (h, 0), hex (h, 2), hex (h, 4), num (alpha < 0 ? Theme.GLASS : alpha));
    }

    int hex (string h, int at) {
        return (int) uint64.parse (h.substring (at, 2), 16);
    }

    /* The stylesheet every drawer, menu, the notifications, the volume pop-up, Settings and
     * the viewer share: kit.css, drawn by `rice apply` from kit.css.tmpl with the theme now.
     * Read each time, so Settings gets the new one after a theme switch. "" (and a warning)
     * if it can't be read. */
    public string base_css () {
        try {
            string text;
            FileUtils.get_contents (CSS (), out text);
            return text;
        } catch (FileError e) {
            warning ("kit.css: %s (run rice apply)", e.message);
            return "";
        }
    }

    // The status items' colours (DESIGN.md → Colour): name, the glyph's colour, then
    // state=colour for each state. A state colours the glyph and the value alike; the
    // value is fg otherwise.
    public const string[] STATUS = {
        "health teal warning=yellow critical=red",
        "upd teal many=yellow error=muted",
        "idle muted activated=yellow",
        "night muted on=yellow",
        "bright teal offline=muted",
        "audio teal muted=muted",
        "net teal disconnected=red off=muted vpn=green",
        "bt teal off=muted disabled=muted",
        "bat teal charging=green plugged=green warning=yellow",
        "notif subtle notification=teal dnd-none=muted dnd-notification=muted"
    };

    /* The bar's stylesheet (bar.vala): a frosted bar across the top, with the launcher and
     * the power button as square islands at its ends. Things in it stand `xxs` in from
     * its edges, inside its 1px outline, so they're `bar.height - 2 - 2 × xxs` high
     * (DESIGN.md → Space and size); a workspace button is that wide, the active one half
     * as wide again. Buttons side by side are `xxs` apart. */
    public string bar_css () {
        Theme.load ();
        var C = Theme.COLORS;
        var ty = Theme.TYPE;
        int inset = XXS (), xxs = XXS (), xs = XS (), s = S (), m = M ();
        var r = Theme.RADIUS;
        var item = Theme.BAR_HEIGHT - 2 - 2 * inset;
        var motion = num (Theme.MOTION);
        var fade = "transition: all %ss ease;".printf (motion);
        var states = new StringBuilder ();
        for (var i = 0; i < STATUS.length; i++) {
            var words = STATUS[i].split (" ");
            if (i > 0)
                states.append ("\n");
            states.append (".bar .status-item.%s .glyph { color: %s; }\n".printf (words[0], C[words[1]]));
            for (var w = 2; w < words.length; w++) {
                var pair = words[w].split ("=");
                states.append (".bar .status-item.%s .%s { color: %s; }\n".printf (words[0], pair[0], C[pair[1]]));
            }
        }
        var layouts = new StringBuilder ();
        foreach (var name in Theme.TILINGS) {
            var role = Theme.TILING_COLORS[name];
            layouts.append (".bar .ws.active.%s { background: %s; }\n".printf (name, C[role]));
            layouts.append (".bar .ws.active.%s:hover { background: %s; }\n".printf (name, C[role + "_hi"] ?? C[role]));
            if (name != Theme.TILING_DEFAULT)
                layouts.append (".bar .ws.%s:not(.active) { color: %s; }\n".printf (name, C[role]));
        }
        var blink = Theme.MOTION != 0
            ? ".bar .status-item.bat .critical { color: %s; animation: blink 1s ease-in-out infinite alternate; }\n".printf (C["red"])
              + "@keyframes blink { to { color: %s; background: %s; } }".printf (C["crust"], C["red"])
            :   // reduce motion: it doesn't move, it stays filled red
              ".bar .status-item.bat .critical { color: %s; background: %s; }".printf (C["crust"], C["red"]);
        var font = "\"%s\", \"Symbols Nerd Font\", sans-serif".printf (Theme.FONT_UI);
        var css = new StringBuilder ("\n");
        css.append (".bar-window { background: transparent; }\n");
        css.append ("/* the bar and its end islands: glass.bar, blurred behind (GTK4 asks Hyprland itself) */\n");
        css.append (".bar, .island {\n");
        css.append ("  background: %s;\n".printf (glass ("base", Theme.GLASS_BAR)));
        css.append ("  backdrop-filter: blur(%dpx);\n".printf (Theme.GLASS_BLUR));
        css.append ("  border: 1px solid %s;\n".printf (glass ("border", Theme.OUTLINE)));
        css.append ("  border-radius: %dpx;\n".printf (r));
        css.append ("  font-family: %s;\n".printf (font));
        css.append ("  font-size: %dpx;\n".printf (ty["body"]));
        css.append ("  font-weight: %d;\n".printf (Theme.WEIGHT));
        css.append ("  color: %s;\n".printf (C["fg"]));
        css.append ("}\n");
        css.append (".bar { margin: 0 %dpx; }   /* xs from each island */\n".printf (xs));
        css.append (".island { transition: background-color %ss ease, color %ss ease; }\n".printf (motion, motion));
        css.append (".island:hover { background: %s; }\n".printf (C["hover"]));
        css.append (".island.power { font-size: %dpx; color: %s; }\n".printf (ty["large"], C["subtle"]));
        css.append (".island.power:hover { color: %s; }\n".printf (C["bright"]));
        css.append (".bar .part { border-radius: %dpx; margin: 0 %dpx; }\n".printf (r, xs));
        css.append (".bar .part.left { padding: 0 %dpx 0 %dpx; }\n".printf (xs, xxs));
        css.append (".bar .part.time, .bar .part.media { padding: 0 %dpx; }\n".printf (xs));
        css.append ("/* the right-hand parts are split by hairlines */\n");
        css.append (".bar .part.status, .bar .part.tray { border-left: 1px solid %s; margin: %dpx 0; }\n".printf (C["border"], inset));
        css.append (".bar .part.status { padding: 0 %dpx 0 %dpx; }\n".printf (xs, xxs));
        css.append (".bar .part.tray { padding: 0 %dpx; }\n".printf (xs));
        css.append ("\n");
        css.append ("/* the workspace buttons: coloured by their layout (rice.toml [tiling.colors]) */\n");
        css.append (".bar .ws {\n");
        css.append ("  color: %s; min-width: %dpx; padding: 0 %dpx;\n".printf (C["muted"], item - 2 * xs, xs));
        css.append ("  margin: %dpx 0 %dpx %dpx; border-radius: %dpx; %s\n".printf (inset, inset, xxs, r, fade));
        css.append ("}\n");
        css.append (".bar .ws.occupied { color: %s; }\n".printf (C["subtle"]));
        css.append (".bar .ws.active { color: %s; background: %s; font-weight: 700; min-width: %dpx; }\n".printf (
            C["crust"], C["accent"], Common.floordiv (item * 3, 2) - 2 * xs));
        css.append (".bar .ws.special { color: %s; }\n".printf (C["teal"]));
        css.append (".bar .ws:hover { background: %s; color: %s; }\n".printf (C["hover"], C["bright"]));
        css.append (".bar .ws.active:hover { color: %s; }\n".printf (C["crust"]));
        css.append (layouts.str + "\n");
        css.append ("/* the clock (the date slides out on hover) and the weather beside it */\n");
        css.append (".bar .clock {\n");
        css.append ("  color: %s; font-weight: 700; padding: 0 %dpx; margin: %dpx 0;\n".printf (C["bright"], s, inset));
        css.append ("  border-radius: %dpx; %s\n".printf (r, fade));
        css.append ("}\n");
        css.append (".bar .clock.date { color: %s; font-weight: %d; padding-left: 0; }\n".printf (C["subtle"], Theme.WEIGHT));
        css.append (".bar .clock-group:hover { background: %s; }\n".printf (C["hover"]));
        css.append (".bar .clock-group:hover .clock.date { color: %s; }\n".printf (C["bright"]));
        css.append (".bar .weather {\n");
        css.append ("  color: %s; padding: 0 %dpx 0 %dpx; margin: %dpx 0 %dpx %dpx;\n".printf (C["fg"], s, m, inset, inset, xxs));
        css.append ("  border-left: 1px solid %s; border-radius: 0 %dpx %dpx 0; %s\n".printf (C["border"], r, r, fade));
        css.append ("}\n");
        css.append (".bar .weather.offline { color: %s; }\n".printf (C["muted"]));
        css.append (".bar .weather:hover { background: %s; color: %s; }\n".printf (C["hover"], C["bright"]));
        css.append ("\n");
        css.append ("/* what's playing, and its controls (they slide out on hover) */\n");
        css.append (".bar .now { color: %s; padding: 0 %dpx; margin: %dpx 0; border-radius: %dpx; %s }\n".printf (
            C["subtle"], s, inset, r, fade));
        css.append (".bar .now.paused { color: %s; }\n".printf (C["muted"]));
        css.append (".bar .now:hover { background: %s; color: %s; }\n".printf (C["hover"], C["bright"]));
        css.append (".bar .player {\n");
        css.append ("  color: %s; font-size: %dpx; padding: 0 %dpx;\n".printf (C["subtle"], ty["large"], s));
        css.append ("  margin: %dpx 0 %dpx %dpx; border-radius: %dpx; %s\n".printf (inset, inset, xxs, r, fade));
        css.append ("}\n");
        css.append (".bar .player:hover { background: %s; color: %s; }\n".printf (C["hover"], C["bright"]));
        css.append ("/* play is the main action, as in the media drawer */\n");
        css.append (".bar .player.play { background: %s; color: %s; }\n".printf (C["accent"], C["crust"]));
        css.append (".bar .player.play:hover { background: %s; color: %s; }\n".printf (C["accent_hi"], C["crust"]));
        css.append ("\n");
        css.append ("/* the status items: a glyph, and its value sliding out on hover */\n");
        css.append (".bar .status-item, .bar .more-group { margin: 0 0 0 %dpx; border-radius: %dpx; %s }\n".printf (xxs, r, fade));
        css.append (".bar .status-item:hover { background: %s; }\n".printf (C["hover"]));
        css.append (".bar .status-item .glyph { padding: 0 %dpx; font-size: %dpx; }\n".printf (s, ty["large"]));
        css.append (".bar .status-item .value { padding: 0 %dpx 0 0; font-size: %dpx; color: %s; transition: color %ss ease; }\n".printf (
            s, ty["body"], C["fg"], motion));
        css.append (states.str + "\n");
        css.append (".bar .status-item.idle .value.deactivated, .bar .status-item.night .value.off,\n");
        css.append (".bar .status-item.notif .value.none { color: %s; }\n".printf (C["muted"]));
        css.append (blink + "\n");
        css.append ("/* hovered, the value turns bright (DESIGN.md → States); the glyph keeps its status colour */\n");
        css.append (".bar .status-item:hover .value { color: %s; }\n".printf (C["bright"]));
        css.append ("/* ‹ in front of the items kept behind it, and Settings */\n");
        css.append (".bar .more, .bar .control {\n");
        css.append ("  padding: 0 %dpx; font-size: %dpx; color: %s; border-radius: %dpx; %s\n".printf (s, ty["large"], C["subtle"], r, fade));
        css.append ("}\n");
        css.append (".bar .control { margin: %dpx %dpx; }\n".printf (inset, xs));
        css.append (".bar .more:hover, .bar .control:hover { background: %s; color: %s; }\n".printf (C["hover"], C["bright"]));
        css.append ("\n");
        css.append ("/* the tray: apps' own icons; one that needs you is brighter */\n");
        css.append (".bar .tray-item { padding: 0 %dpx; border-radius: %dpx; %s }\n".printf (xs, r, fade));
        css.append (".bar .tray-item:hover { background: %s; }\n".printf (C["hover"]));
        css.append (".bar .tray-item.needs-attention { -gtk-icon-filter: brightness(1.3); }\n");
        css.append ("/* an app's menu is a surface, like a tooltip: its rows have the Inset */\n");
        css.append ("popover.tray-menu > contents {\n");
        css.append ("  background: %s; backdrop-filter: blur(%dpx);\n".printf (glass ("base"), Theme.GLASS_BLUR));
        css.append ("  border: 1px solid %s; border-radius: %dpx; box-shadow: none; padding: %dpx;\n".printf (C["border_hi"], r, xs));
        css.append ("  font-family: \"%s\"; font-size: %dpx; font-weight: %d;\n".printf (Theme.FONT_UI, ty["body"], Theme.WEIGHT));
        css.append ("}\n");
        css.append ("popover.tray-menu modelbutton { color: %s; padding: %dpx %dpx; border-radius: %dpx; %s }\n".printf (
            C["fg"], s, m, r, fade));
        css.append ("popover.tray-menu modelbutton:hover { background: %s; color: %s; }\n".printf (C["hover"], C["bright"]));
        css.append ("popover.tray-menu modelbutton:disabled { color: %s; }\n".printf (C["black_hi"]));
        css.append ("popover.tray-menu separator { background: %s; margin: %dpx 0; }\n".printf (C["border"], xs));
        return css.str;
    }

    /* The notifications' stylesheet (popups, centre). On screen a notification is a
     * surface of its own, with glass.notifications; in the centre it's a card. Either way
     * its urgency is a 2px mark on the left (DESIGN.md → Shape, lines and glass). The
     * inset is its content's margin (popups' NoticeBox), so the close button can sit in
     * the corner. */
    public string notice_css () {
        Theme.load ();
        var C = Theme.COLORS;
        var ty = Theme.TYPE;
        var z = Theme.SIZE;
        var motion = num (Theme.MOTION);
        var css = new StringBuilder ("\n");
        css.append (".notice { padding: 0; border-left: 2px solid %s;\n".printf (C["teal"]));
        css.append ("          transition: background-color %ss ease, border-color %ss ease; }\n".printf (motion, motion));
        css.append (".notice.low { border-left-color: %s; }\n".printf (C["border_hi"]));
        css.append (".notice.critical { border-left-color: %s; }\n".printf (C["red"]));
        css.append (".panel.notice { background: %s; }\n".printf (glass ("base", Theme.GLASS_NOTICE)));
        css.append (".notice.critical, .panel.notice.critical { background: %s; }\n".printf (C["critical_bg"]));
        css.append ("/* one a click does something with (its app opens) */\n");
        css.append (".notice.acts:hover, .panel.notice.acts:hover { background: %s; }\n".printf (C["hover"]));
        css.append ("/* keyboard selection (DESIGN.md → States) */\n");
        css.append (".notice:focus-visible { background: %s; border-left-color: %s; outline: none; }\n".printf (C["selection"], C["accent"]));
        css.append (".notice .summary { color: %s; font-size: %dpx; font-weight: 700; }\n".printf (C["bright"], ty["large"]));
        css.append (".notice.critical .summary { color: %s; }\n".printf (C["red_hi"]));
        // its size and weight too: GTK's own theme has a .body, larger and lighter
        css.append (".notice .body { color: %s; font-size: %dpx; font-weight: %d; }\n".printf (C["fg"], ty["body"], Theme.WEIGHT));
        css.append (".notice .body link { color: %s; }\n".printf (C["teal"]));
        css.append (".notice .time { color: %s; font-size: %dpx; }\n".printf (C["muted"], ty["small"]));
        css.append ("/* the close button takes the time's place in the corner while the pointer is on it */\n");
        css.append (".notice .close, .notice .time { transition: opacity %ss ease; }\n".printf (motion));
        css.append (".notice .close { opacity: 0; }\n");
        css.append (".notice:hover .close, .notice:focus-visible .close, .notice .close:focus-visible { opacity: 1; }\n");
        css.append (".notice:hover .time, .notice:focus-visible .time { opacity: 0; }\n");
        css.append ("/* the centre: an app's name over its own, and the line a dismissed one turns into */\n");
        css.append (".centre .head { min-height: %dpx; }   /* as high without Clear all as with it */\n".printf (z["control"]));
        css.append (".centre .group { margin-top: %dpx; }\n".printf (L ()));
        css.append (".centre .group .all { margin: -%dpx %dpx -%dpx 0; }   /* in line with a card's, and no taller than the name */\n".printf (
            XS () + XXS (), XS (), XS () + XXS ()));
        css.append (".centre .undo { padding: %dpx %dpx %dpx %dpx; }\n".printf (XS (), S (), XS (), M ()));
        css.append (".centre .undo .done { color: %s; font-size: %dpx; }\n".printf (C["green"], ty["small"]));
        return css.str;
    }

    /* The stylesheet on this display: kit.css. */
    public void load_style () {
        Theme.load ();
        var style = new Gtk.CssProvider ();
        style.load_from_path (CSS ());
        add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
    }

    // GTK's own way to style a whole display: current in C, though the binding marks
    // all of GtkStyleContext as old since 4.10
    [CCode (cname = "gtk_style_context_add_provider_for_display")]
    public extern void add_provider_for_display (Gdk.Display display, Gtk.StyleProvider provider, uint priority);

    [CCode (cname = "gtk_style_context_remove_provider_for_display")]
    public extern void remove_provider_for_display (Gdk.Display display, Gtk.StyleProvider provider);

    /* The tests' windows (RICE_TEST_WINDOWS=1): ordinary windows of class rice-test,
     * which Hyprland keeps on a hidden workspace, never a layer on the screen. */
    public bool test_windows () {
        return Environment.get_variable ("RICE_TEST_WINDOWS") == "1";
    }

    /* An icon, written as its code (DESIGN.md → Icons): glyph (0xF075F). Vala strings
     * can't spell a character past U+FFFF. */
    public string glyph (unichar code) {
        return code.to_string ();
    }

    // ── The pieces every window shares (panel.vala's label, colored, hbox, control) ──

    public Gtk.Label label (string text = "", string[] classes = {}, float xalign = 0) {
        var l = new Gtk.Label (text);
        l.xalign = xalign;
        foreach (var c in classes)
            l.add_css_class (c);
        return l;
    }

    /* A label in a theme colour (Pango markup, for per-value colours); without a
     * colour, a plain label (). */
    public Gtk.Label colored (string text, string? color, string[] classes = {}, float xalign = 0) {
        if (color == null || color == "")
            return label (text, classes, xalign);
        var l = label ("", classes, xalign);
        l.set_markup ("<span color='%s'>%s</span>".printf (color, Markup.escape_text (text)));
        return l;
    }

    /* Children side by side, `s` apart (spacing < 0); a null child is left out. */
    public Gtk.Box hbox (Gtk.Widget?[] children, int spacing = -1) {
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, spacing < 0 ? S () : spacing);
        foreach (var child in children)
            if (child != null)
                box.append (child);
        return box;
    }

    /* control ()'s row, which keeps its value label and its scale at hand. */
    public class Control : Gtk.Box {
        public Gtk.Label value_label;
        public Gtk.Widget scale;

        public Control () {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: S ());
        }
    }

    /* [icon button] [==== slider ====] [value]: the icon is a button with icon_cb, else
     * a glyph. */
    public Control control (string icon, string value_text, Gtk.Widget scale, owned Callback? icon_cb = null,
                            string? icon_tooltip = null, string? icon_color = null) {
        Gtk.Widget ib;
        if (icon_cb != null) {
            var b = new Gtk.Button ();
            b.tooltip_text = icon_tooltip;
            b.set_child (icon_color != null && icon_color != "" ? colored (icon, icon_color, {"icon"}, 0.5f)
                                                                : label (icon, {"icon"}, 0.5f));
            b.add_css_class ("flat");
            b.add_css_class ("cicon");
            b.clicked.connect (() => icon_cb ());
            ib = b;
        } else {
            ib = colored (icon, icon_color, {"icon", "cicon"}, 0.5f);
        }
        var val = label (value_text, {"cval", "mono"}, 1);
        var row = new Control ();
        row.append (ib);
        row.append (scale);
        row.append (val);
        row.add_css_class ("ctl");
        row.value_label = val;
        row.scale = scale;
        return row;
    }

    public const int64 BIGGEST_PICTURE = 50000000;   // bytes of a picture's file read
    public const int64 MOST_PIXELS = 64000000;       // in it: a small file can hold far more

    /* Whether a picture another app names may be opened: a file, not a pipe or a device
     * (that would wait), and neither it nor what's in it is huge. */
    public bool may_open (string path) {
        Posix.Stat st;
        if (Posix.stat (path, out st) != 0 || !Posix.S_ISREG (st.st_mode) || st.st_size > BIGGEST_PICTURE)
            return false;
        int width, height;
        if (Gdk.Pixbuf.get_file_info (path, out width, out height) == null)   // glycin can't run here, or it's no picture
            return fits (path);
        return (int64) width * height <= MOST_PIXELS;
    }

    /* Whether GTK's own reader may open the picture at path: it has no sandbox and no limit of
     * memory, and a small file can hold a huge picture. It reads PNG and JPEG, whose size
     * stands in the header, and TIFF, which isn't opened; it hands the rest to glycin. */
    public bool fits (string path) {
        var d = new uint8[HEADER];
        size_t n = 0;
        try {
            File.new_for_path (path).read ().read_all (d, out n);
        } catch (GLib.Error e) {
            return false;
        }
        if (n >= 24 && d[0] == 0x89 && d[1] == 'P' && d[2] == 'N' && d[3] == 'G')
            return few_enough ((int64) two_bytes (d, 16) << 16 | two_bytes (d, 18), (int64) two_bytes (d, 20) << 16 | two_bytes (d, 22));
        if (n >= 4 && d[0] == 0xff && d[1] == 0xd8) {
            for (size_t i = 2; i + 9 <= n && d[i] == 0xff; ) {
                var mark = d[i + 1];
                if (mark == 0xff) {   // filling
                    i++;
                    continue;
                }
                if (mark >= 0xc0 && mark <= 0xcf && mark != 0xc4 && mark != 0xc8 && mark != 0xcc)
                    return few_enough (two_bytes (d, i + 7), two_bytes (d, i + 5));
                i += 2 + two_bytes (d, i + 2);
            }
            return false;
        }
        return !(n >= 4 && ((d[0] == 'I' && d[1] == 'I') || (d[0] == 'M' && d[1] == 'M')));
    }

    int two_bytes (uint8[] d, size_t at) {
        return (int) d[at] << 8 | d[at + 1];
    }

    bool few_enough (int64 w, int64 h) {
        return w > 0 && h > 0 && w <= MOST_UNGUARDED / h;
    }

    const int HEADER = 1 << 20;   // a photo's own notes and colour profile come before its size
    const int64 MOST_UNGUARDED = 100000000;   // 100 MP, 400 MB

    /* The Gdk.Monitor called `name`, else the first one there is (or null). */
    public Gdk.Monitor? monitor_named (string? name) {
        var monitors = Gdk.Display.get_default ().get_monitors ();
        Gdk.Monitor? first = null;
        for (uint i = 0; i < monitors.get_n_items (); i++) {
            var m = (Gdk.Monitor) monitors.get_item (i);
            if (i == 0)
                first = m;
            if (name != null && m.get_connector () == name)
                return m;
        }
        return first;
    }
}
