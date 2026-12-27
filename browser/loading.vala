/* The field on top, as a progress bar: while a page loads, a line grows along its bottom
 * edge, and it fades once the page is there. */
namespace Browser {
    public class LoadingField : Gtk.Box {
        public double shown = 0;      // how far the line is drawn, 0 to 1
        public double strength = 0;   // 0: there's no line
        double from = 0;
        double to = 0;
        bool going = false;           // away: the page is there
        int64 began = 0;
        uint tick = 0;

        public LoadingField () {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: Kit.S ());
            add_css_class ("field");
        }

        /* A page is this far; done is true when none is loading. */
        public void tell (double far, bool done) {
            if (done && (strength == 0 || going))
                return;
            if (!done && far == to && strength == 1 && !going)
                return;
            if (!done && (strength == 0 || going || far < to))
                shown = 0;   // another page
            going = done;
            from = shown;
            to = done ? 1 : far;
            strength = 1;
            began = get_monotonic_time ();
            if (tick == 0)
                tick = add_tick_callback (step);
            queue_draw ();
        }

        bool step () {
            var t = Theme.MOTION > 0 ? (get_monotonic_time () - began) / (Theme.MOTION * 1000000) : 2;   // 2: no motion, so it's done
            shown = from + (to - from) * eased (t);
            strength = going ? 1 - eased (t - 1) : 1;   // to its end first, then it fades
            queue_draw ();
            if (t < (going ? 2 : 1))
                return Source.CONTINUE;
            tick = 0;
            return Source.REMOVE;
        }

        double eased (double t) {
            var left = 1 - t.clamp (0, 1);
            return 1 - left * left * left;
        }

        public override void snapshot (Gtk.Snapshot s) {
            var all = Graphene.Rect ();
            if (strength > 0 && compute_bounds (this, out all)) {
                var edge = Gsk.RoundedRect ();
                edge.init_from_rect (all, Theme.RADIUS);
                var colour = Gdk.RGBA ();
                colour.parse (Theme.COLORS["teal"]);
                colour.alpha = (float) strength;
                var line = Graphene.Rect ();
                line.init (all.origin.x, all.origin.y + all.size.height - Kit.XXS (), (float) (all.size.width * shown), Kit.XXS ());
                s.push_rounded_clip (edge);
                s.append_color (colour, line);
                s.pop ();
            }
            base.snapshot (s);
        }
    }
}
