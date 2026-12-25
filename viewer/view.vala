/* Where the viewer's picture or pages sit in its window: the zoom, fitted or not, and
 * the part in view. Numbers only, so the checks can try each case without a window. */
namespace View {
    public enum Fit {
        WHOLE,   // a picture: all of it in view, never past its own size
        WIDTH    // a PDF: the pages as wide as the window
    }

    public const double STEP = 1.25;   // one Ctrl + plus

    public class Frame : Object {
        public double cw = 1;   // the content at 100%, px
        public double ch = 1;
        public double w = 1;    // the room it has: the window's canvas
        public double h = 1;
        public double margin = 0;   // round the content
        public Fit fit = Fit.WHOLE;
        public double most = 16;    // the largest zoom
        public double zoom = 1;
        public bool fitted = true;
        // how far it's scrolled: the view's top-left, from the content's outer edge
        // (its margin included), px
        public double x = 0;
        public double y = 0;

        /* The zoom that fits it: the whole picture, at most its own size; the pages'
         * width. Never past most. */
        public double fit_zoom () {
            var aw = double.max (1, w - 2 * margin);
            var ah = double.max (1, h - 2 * margin);
            var z = fit == Fit.WHOLE ? double.min (1, double.min (aw / cw, ah / ch)) : aw / cw;
            return double.min (z, most);
        }

        public double total_w () {
            return cw * zoom + 2 * margin;
        }

        public double total_h () {
            return ch * zoom + 2 * margin;
        }

        /* How far it scrolls each way: 0 when it all fits. */
        public double room_x () {
            return double.max (0, total_w () - w);
        }

        public double room_y () {
            return double.max (0, total_h () - h);
        }

        /* Where the content's top-left corner is drawn: centred when it fits. */
        public double left () {
            return total_w () <= w ? (w - cw * zoom) / 2 : margin - x;
        }

        public double top () {
            return total_h () <= h ? (h - ch * zoom) / 2 : margin - y;
        }

        public bool can_pan () {
            return room_x () > 0 || room_y () > 0;
        }

        void clamp () {
            x = x.clamp (0, room_x ());
            y = y.clamp (0, room_y ());
        }

        /* New content (another picture, a PDF): fitted, at its start. */
        public void reset (double cw, double ch, Fit fit, double most) {
            this.cw = double.max (1, cw);
            this.ch = double.max (1, ch);
            this.fit = fit;
            this.most = most;
            zoom = fit_zoom ();
            fitted = true;
            x = 0;
            y = 0;
        }

        /* The same content again, changed on disk: at the same zoom and place. Content of
         * another kind (nothing was shown yet, or a picture was) starts afresh. */
        public void renew (double cw, double ch, Fit fit, double most) {
            if (fit != this.fit) {
                reset (cw, ch, fit, most);
                return;
            }
            this.cw = double.max (1, cw);
            this.ch = double.max (1, ch);
            resize (w, h);
        }

        /* The window's room changed: fitted, it fits again, keeping what's at the top
         * of the view (a PDF's page); zoomed, it keeps its zoom, unless fitted is larger now. */
        public void resize (double w, double h) {
            this.w = double.max (1, w);
            this.h = double.max (1, h);
            if (fitted || zoom <= fit_zoom ()) {
                fitted = true;
                var was = zoom;
                zoom = fit_zoom ();
                y = y * zoom / was;   // what's just under the margin stays there
            }
            clamp ();
        }

        /* Zoom to z (between fitted and most), with what's under (px, py) staying put. */
        public void zoom_to (double z, double px, double py) {
            var least = fit_zoom ();
            z = z.clamp (least, double.max (least, most));
            var cx = (px - left ()) / zoom;
            var cy = (py - top ()) / zoom;
            zoom = z;
            fitted = z <= least * (1 + 1e-9);
            x = margin - (px - cx * z);   // left () is margin - x once it scrolls
            y = margin - (py - cy * z);
            clamp ();
        }

        /* steps Ctrl + plus (or minus, below 0), at (px, py). */
        public void zoom_by (double steps, double px, double py) {
            zoom_to (zoom * Math.pow (STEP, steps), px, py);
        }

        /* Back to fitted: a picture whole and centred, the pages as wide as the window
         * with the page at the top staying there. */
        public void to_fit () {
            if (fit == Fit.WIDTH) {
                zoom_to (fit_zoom (), w / 2, margin);
            } else {
                zoom = fit_zoom ();
                x = 0;
                y = 0;
            }
            fitted = true;
        }

        /* Scrolls by (dx, dy) px; whether it moved. */
        public bool pan (double dx, double dy) {
            var ox = x;
            var oy = y;
            x += dx;
            y += dy;
            clamp ();
            return x != ox || y != oy;
        }

        /* Scrolls so content y cy (at 100%) is at the top, with the margin above it. */
        public void show_y (double cy) {
            y = cy * zoom;
            clamp ();
        }

        /* The content y (at 100%) at view y vy. */
        public double content_y (double vy) {
            return (vy - top ()) / zoom;
        }
    }

    /* A PDF's pages, `gap` apart at 100%: where each one's top is. */
    public double[] tops (double[] heights, double gap) {
        var out_ = new double[heights.length];
        var at = 0.0;
        for (var i = 0; i < heights.length; i++) {
            out_[i] = at;
            at += heights[i] + gap;
        }
        return out_;
    }

    /* The page the view is on: the first at the very top, the last whose top shows at
     * the very end, else the one in the middle of the view. */
    public int page_at (Frame f, double[] tops, double gap) {
        var n = tops.length;
        if (n == 0 || f.y <= 0)
            return 0;
        if (f.y >= f.room_y () - 0.5) {
            for (var i = n - 1; i > 0; i--)
                if (f.top () + tops[i] * f.zoom < f.h)
                    return i;
            return 0;
        }
        var mid = f.content_y (f.h / 2);
        for (var i = n - 1; i > 0; i--)
            if (tops[i] - gap / 2 <= mid)
                return i;
        return 0;
    }

    /* The page Left (by -1) or Right (by 1) goes to. With several pages in view the one
     * before can be on screen already: Left goes on to the first that scrolls up. */
    public int page_beside (Frame f, double[] tops, double gap, int by) {
        var to = page_at (f, tops, gap) + by;
        if (by < 0)
            while (to > 0 && tops[to] * f.zoom >= f.y - 0.5)
                to--;
        return to.clamp (0, int.max (tops.length - 1, 0));
    }
}
