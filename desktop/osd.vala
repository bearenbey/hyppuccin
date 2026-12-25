/* The volume pop-up: a glyph, the level and its value, for a moment after a volume
 * key, near the bottom of the screen in use. It's the sound drawer's volume row with
 * nothing to drag, on a surface of its own (DESIGN.md → The kit: Surface, Slider row).
 *
 * The shell builds it once and shows it when asked (desktop show volume|mic). It
 * reads the level itself, after the key's change, so what it shows is always the
 * latest: when reads finish out of order, an older one is dropped. */
namespace Osd {
    public const uint SHOWN_MS = 1200;   // how long it stays after the last key
    public const double TOP = 0.88;      // its top edge, as a share of the screen's height: near the bottom

    public delegate bool LevelFunc (string kind, out int value, out bool muted);
    public delegate string? ScreenFunc ();

    /* (percent, muted) of the default output ("volume") or input ("mic"); false when
     * there's none. */
    public bool level (string kind, out int value, out bool muted) {
        var target = kind == "mic" ? "@DEFAULT_AUDIO_SOURCE@" : "@DEFAULT_AUDIO_SINK@";
        return parse_level (Common.cmd_out ({"wpctl", "get-volume", target}), out value, out muted);
    }

    /* wpctl's "Volume: 0.40 [MUTED]" → 40, muted. A half goes to the even number (0.125: 12). */
    public bool parse_level (string text, out int value, out bool muted) {
        value = 0;
        muted = false;
        MatchInfo m;
        try {
            if (!new Regex ("^Volume:\\s*([\\d.]+)(.*)").match (text, 0, out m))
                return false;
        } catch (RegexError e) {
            return false;
        }
        value = (int) Math.rint (double.parse (m.fetch (1)) * 100);
        muted = "[MUTED]" in m.fetch (2);
        return true;
    }

    /* The pop-up's content: glyph, level, value. Muted, the glyph goes muted and the
     * level dims, like the drawer's slider. */
    public Gtk.Widget row (string kind, int value, bool muted) {
        string glyph;
        if (kind == "mic")
            glyph = muted ? Audio.MIC_OFF () : Audio.MIC ();
        else
            glyph = muted ? Audio.MUTED () : Audio.out_icon (value);
        var bar = new Gtk.ProgressBar ();
        bar.fraction = value.clamp (0, 100) / 100.0;
        bar.valign = Gtk.Align.CENTER;
        bar.add_css_class ("level");
        if (muted)
            bar.add_css_class ("dim");
        bar.set_size_request (Kit.wide (), -1);   // 20 em, like every slider in Settings
        return Kit.control (glyph, muted ? "Muted" : "%d%%".printf (value), bar, null, null,
                            Theme.COLORS[muted ? "muted" : "teal"]);
    }

    /* The pop-up's window: an overlay layer that never takes the keyboard or a click.
     * Hidden, it's unmapped, so Hyprland's layer animation fades it in and out. */
    public class Popup : Gtk.Window {
        public Gtk.Box box;
        public LevelFunc read_level = level;           // stand-ins in the tests
        public ScreenFunc read_screen = Common.screen;
        uint64 asked = 0;   // the latest read asked for
        uint64 shown = 0;   // and the latest shown
        Gdk.Monitor? monitor = null;
        uint timer = 0;
        bool painting = false;

        public Popup (Gtk.Application app) {
            Object (application: app);
            if (!Kit.test_windows ()) {
                GtkLayerShell.init_for_window (this);
                GtkLayerShell.set_namespace (this, "volume-popup");
                GtkLayerShell.set_layer (this, GtkLayerShell.Layer.OVERLAY);
                GtkLayerShell.set_anchor (this, GtkLayerShell.Edge.TOP, true);   // centred across, TOP down
                GtkLayerShell.set_exclusive_zone (this, -1);   // measured from the screen's edge, not the bar's
                GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.NONE);
            }
            box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            box.add_css_class ("panel");
            set_child (box);
            // each time it's shown: hidden, the layer surface may be made anew
            map.connect (() => get_surface ().set_input_region (new Cairo.Region ()));
        }

        /* Read the level and the screen in use, off the main loop, then show them. */
        public void ask (string kind) {
            var n = ++asked;
            new Thread<void> ("osd-read", () => {
                int value;
                bool muted;
                var got = read_level (kind, out value, out muted);
                var name = read_screen ();
                Idle.add (() => {
                    show_level (n, kind, got, value, muted, name);
                    return Source.REMOVE;
                });
            });
        }

        public void show_level (uint64 n, string kind, bool got, int value, bool muted, string? name) {
            if (n < shown || !got)   // an older read than one already shown, or nothing to show
                return;
            shown = n;
            var old = box.get_first_child ();
            if (old != null)
                box.remove (old);
            box.append (row (kind, value, muted));
            var m = Kit.monitor_named (name);
            if (m != monitor) {   // a layer moves to another screen only while hidden
                set_visible (false);
                if (!Kit.test_windows ())
                    GtkLayerShell.set_monitor (this, m);
                monitor = m;
            }
            if (m != null && !Kit.test_windows ())
                GtkLayerShell.set_margin (this, GtkLayerShell.Edge.TOP,
                                          (int) Math.rint (TOP * m.get_geometry ().height));
            present ();
            Common.event ("SHOWN %s %d %s".printf (kind, value, muted ? "muted" : "on"));
            if (timer != 0)
                Source.remove (timer);
            timer = Timeout.add (SHOWN_MS, () => {
                timer = 0;
                set_visible (false);
                Common.event ("HIDDEN");
                return Source.REMOVE;
            });
            if (!painting) {   // the tests time it to its first frame
                painting = true;
                ulong id = 0;
                id = get_frame_clock ().after_paint.connect ((clock) => {
                    SignalHandler.disconnect (clock, id);
                    painting = false;
                    Common.event ("PAINTED");
                });
            }
        }
    }
}
