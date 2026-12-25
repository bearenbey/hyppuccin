/* The viewer's canvas: the picture, or the PDF's pages on white paper with a 1px
 * `border` edge, where View.Frame puts them. A drag, the wheel and a pinch move and
 * zoom it; Ctrl + the wheel zooms where the pointer is. */
namespace Canvas {
    public class Canvas : Gtk.Widget {
        public View.Frame frame = new View.Frame ();
        public Gdk.Texture? picture = null;
        public Load.Pdf? pdf = null;
        public double[] tops = {};   // the pages' tops at 100% (View.tops)
        double gap;
        double px = -1;   // the pointer, -1 while it's elsewhere
        double py = -1;
        double drag_x;    // where a drag started, scrolled
        double drag_y;
        double pinch_zoom;
        bool telling = false;
        Gtk.EventControllerScroll wheel;
        Gtk.GestureZoom pinch;

        /* The zoom, the page or the picture changed: the status line follows. */
        public signal void moved ();

        public Canvas () {
            Object (accessible_role: Gtk.AccessibleRole.IMG);
            focusable = true;
            hexpand = true;
            vexpand = true;
            overflow = Gtk.Overflow.HIDDEN;
            gap = Kit.M ();
            frame.margin = Kit.M ();

            var motion = new Gtk.EventControllerMotion ();
            motion.motion.connect ((x, y) => {
                px = x;
                py = y;
            });
            motion.leave.connect (() => {
                px = -1;
                py = -1;
            });
            add_controller (motion);

            wheel = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.BOTH_AXES);
            wheel.scroll.connect (on_wheel);
            add_controller (wheel);

            var drag = new Gtk.GestureDrag ();
            drag.drag_begin.connect (() => {
                drag_x = frame.x;
                drag_y = frame.y;
            });
            drag.drag_update.connect ((dx, dy) => {
                if (!frame.can_pan ())
                    return;
                set_cursor_from_name ("grabbing");
                if (frame.pan (drag_x - dx - frame.x, drag_y - dy - frame.y))
                    changed ();
            });
            drag.drag_end.connect (() => set_cursor_from_name (null));
            add_controller (drag);

            pinch = new Gtk.GestureZoom ();
            pinch.begin.connect (() => pinch_zoom = frame.zoom);
            pinch.scale_changed.connect (on_pinch);
            add_controller (pinch);

            notify["scale-factor"].connect (() => {
                if (picture != null)
                    show_picture (picture, true);
            });
        }

        /* The screen's pixels per px (1.5 at 150%). */
        public double device_scale () {
            var native = get_native ();
            var surface = native != null ? native.get_surface () : null;
            return surface != null ? surface.get_scale () : get_scale_factor ();
        }

        /* Names it for the screen reader. */
        public void name_it (string name) {
            var v = Value (typeof (string));
            v.set_string (name);
            update_property_value ({Gtk.AccessibleProperty.LABEL}, {v});
        }

        /* A picture, at 100% one of its pixels to one of the screen's; keep: as it was
         * zoomed and scrolled (the same picture again, changed on disk). */
        public void show_picture (Gdk.Texture tex, bool keep = false) {
            if (pdf != null)
                pdf.stop ();
            pdf = null;
            tops = {};
            var s = device_scale ();
            var same = keep && picture != null && picture.width == tex.width && picture.height == tex.height;
            picture = tex;
            if (same) {
                frame.cw = tex.width / s;
                frame.ch = tex.height / s;
                frame.resize (frame.w, frame.h);
            } else {
                frame.reset (tex.width / s, tex.height / s, View.Fit.WHOLE, 16);
            }
            changed ();
        }

        /* A PDF's pages, a column of them as wide as the window; keep: at the same
         * zoom and place (the same PDF again, changed on disk). */
        public void show_pdf (Load.Pdf doc, bool keep = false) {
            if (pdf != null)
                pdf.stop ();
            picture = null;
            pdf = doc;
            var heights = new double[doc.pages];
            var widest = 0.0;
            for (var i = 0; i < doc.pages; i++) {
                heights[i] = doc.heights[i] * Load.PX_PER_POINT;
                widest = double.max (widest, doc.widths[i] * Load.PX_PER_POINT);
            }
            tops = View.tops (heights, gap);
            var tall = tops[doc.pages - 1] + heights[doc.pages - 1];
            var most = 4;   // 400%: past it, a page's pixels get too many
            if (keep)
                frame.renew (widest, tall, View.Fit.WIDTH, most);
            else
                frame.reset (widest, tall, View.Fit.WIDTH, most);
            doc.ready.connect (() => queue_draw ());
            changed ();
        }

        /* Nothing (the file couldn't be read). */
        public void clear () {
            if (pdf != null)
                pdf.stop ();
            pdf = null;
            picture = null;
            tops = {};
            changed ();
        }

        public bool empty () {
            return picture == null && pdf == null;
        }

        public int page () {
            return pdf == null ? 0 : View.page_at (frame, tops, gap);
        }

        /* The page before (by -1) or after (by 1). */
        public int page_beside (int by) {
            return pdf == null ? 0 : View.page_beside (frame, tops, gap, by);
        }

        /* Scrolls to a page's top. */
        public void go_to_page (int i) {
            if (pdf == null)
                return;
            frame.show_y (tops[i.clamp (0, pdf.pages - 1)]);
            changed ();
        }

        public void zoom_by (double steps) {
            var at_x = px >= 0 ? px : frame.w / 2;
            var at_y = py >= 0 ? py : frame.h / 2;
            frame.zoom_by (steps, at_x, at_y);
            changed ();
        }

        public void fit () {
            frame.to_fit ();
            changed ();
        }

        public void pan (double dx, double dy) {
            if (frame.pan (dx, dy))
                changed ();
        }

        /* One arrow key's or wheel notch's scroll: GTK's own, the view's height to the 2/3. */
        public double step () {
            return Math.pow (double.max (1, frame.h), 2.0 / 3.0);
        }

        bool on_wheel (double dx, double dy) {
            var state = wheel.get_current_event_state ();
            var fine = wheel.get_unit () == Gdk.ScrollUnit.SURFACE;   // a touchpad's px
            if (Gdk.ModifierType.CONTROL_MASK in state) {
                zoom_by (fine ? -dy / 40 : -dy);
                return true;
            }
            if (Gdk.ModifierType.SHIFT_MASK in state && dx == 0) {
                dx = dy;
                dy = 0;
            }
            var by = fine ? 1.0 : step ();
            pan (dx * by, dy * by);
            return true;
        }

        void on_pinch (double scale) {
            double cx, cy;
            pinch.get_bounding_box_center (out cx, out cy);
            frame.zoom_to (pinch_zoom * scale, cx, cy);
            changed ();
        }

        /* After every move: drawn again, the PDF's pages in view asked for, and the
         * status line told once things settle (not while GTK lays it out). */
        void changed () {
            queue_draw ();
            ask_pages ();
            if (telling)
                return;
            telling = true;
            GLib.Idle.add (() => {
                telling = false;
                moved ();
                return Source.REMOVE;
            });
        }

        /* The pages in view, and one either side: drawn at the screen's pixels. */
        void ask_pages () {
            if (pdf == null)
                return;
            int first = -1, last = -1;
            for (var i = 0; i < pdf.pages; i++) {
                var y = frame.top () + tops[i] * frame.zoom;
                var bottom = y + pdf.heights[i] * Load.PX_PER_POINT * frame.zoom;
                if (bottom < 0)
                    continue;
                if (y > frame.h)
                    break;
                if (first < 0)
                    first = i;
                last = i;
            }
            if (first < 0)
                return;
            int[] want = {};
            for (var i = int.max (0, first - 1); i <= int.min (pdf.pages - 1, last + 1); i++)
                want += i;
            pdf.want (want, Load.PX_PER_POINT * frame.zoom * device_scale ());
            pdf.keep_only (first - 2, last + 2);
        }

        public override void size_allocate (int width, int height, int baseline) {
            frame.resize (width, height);
            changed ();
        }

        public override void measure (Gtk.Orientation o, int for_size, out int min, out int nat,
                                      out int min_base, out int nat_base) {
            min = 1;
            nat = 1;
            min_base = -1;
            nat_base = -1;
        }

        /* On the screen's pixel grid, so the drawn pixels meet the screen's. */
        double snap (double v) {
            var s = device_scale ();
            return Math.round (v * s) / s;
        }

        public override void snapshot (Gtk.Snapshot s) {
            if (picture != null) {
                var z = frame.zoom;
                var r = Graphene.Rect ().init ((float) snap (frame.left ()), (float) snap (frame.top ()),
                                               (float) (frame.cw * z), (float) (frame.ch * z));
                // smaller: mipmaps, no shimmer; past 200%: its pixels, square
                var filter = z < 1 - 1e-6 ? Gsk.ScalingFilter.TRILINEAR
                             : z >= 2 ? Gsk.ScalingFilter.NEAREST : Gsk.ScalingFilter.LINEAR;
                s.append_scaled_texture (picture, filter, r);
                return;
            }
            if (pdf == null)
                return;
            var edge_colour = Gdk.RGBA ();
            edge_colour.parse (Theme.COLORS["border"] ?? "");
            var paper = Gdk.RGBA () { red = 1, green = 1, blue = 1, alpha = 1 };
            float[] widths = {1, 1, 1, 1};
            Gdk.RGBA[] colours = {edge_colour, edge_colour, edge_colour, edge_colour};
            var z = frame.zoom;
            for (var i = 0; i < pdf.pages; i++) {
                var pw = pdf.widths[i] * Load.PX_PER_POINT * z;
                var ph = pdf.heights[i] * Load.PX_PER_POINT * z;
                var x = snap (frame.left () + (frame.cw * z - pw) / 2);
                var y = snap (frame.top () + tops[i] * z);
                if (y + ph < 0)
                    continue;
                if (y > frame.h)
                    break;
                var r = Graphene.Rect ().init ((float) x, (float) y, (float) snap (pw), (float) snap (ph));
                var outline = Gsk.RoundedRect ();
                outline.init_from_rect (r.inset_r (-1, -1), 0);
                s.append_border (outline, widths, colours);
                s.append_color (paper, r);
                var tex = pdf.drawn[i];
                if (tex != null)
                    s.append_scaled_texture (tex, Gsk.ScalingFilter.LINEAR, r);
            }
        }
    }
}
