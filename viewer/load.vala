/* Reading what the viewer shows. A picture comes through glycin, which reads 27 kinds
 * in a sandbox and turns a photo the way the camera was held; its first frame only, so
 * nothing moves (DESIGN.md → Motion). A PDF comes through poppler: its pages' sizes at
 * once, each page drawn on white paper in a thread of its own, at the size it's shown. */
namespace Load {
    /* What went wrong, in words, for the one shown as `name`. */
    public errordomain Why {
        NOT_THERE,
        NOT_ALLOWED,
        NOT_PICTURE,
        LOCKED,
        DAMAGED
    }

    public string words (Error e, string name) {
        if (e is Why.NOT_THERE)
            return "%s isn't there.".printf (name);
        if (e is Why.NOT_ALLOWED)
            return "You don't have permission to open %s.".printf (name);
        if (e is Why.NOT_PICTURE)
            return "%s isn't a picture or a PDF.".printf (name);
        if (e is Why.LOCKED)
            return "%s is locked with a password.".printf (name);
        return "Couldn't read %s. The file may be damaged.".printf (name);
    }

    /* The file's type, from its first bytes when its name doesn't say. Throws
     * NOT_THERE or NOT_ALLOWED. */
    public string type_of (string path) throws Why {
        try {
            var info = File.new_for_path (path).query_info (
                "standard::content-type,standard::type,access::can-read", FileQueryInfoFlags.NONE);
            var kind = info.get_file_type ();
            if (kind == FileType.DIRECTORY || kind == FileType.SPECIAL)   // a pipe or a device: reading it may never end
                throw new Why.NOT_PICTURE ("not a file");
            if (info.has_attribute (FileAttribute.ACCESS_CAN_READ)
                && !info.get_attribute_boolean (FileAttribute.ACCESS_CAN_READ))
                throw new Why.NOT_ALLOWED ("can't read");
            return info.get_content_type () ?? "application/octet-stream";
        } catch (Why e) {
            throw e;
        } catch (GLib.Error e) {
            if (e is IOError.PERMISSION_DENIED)
                throw new Why.NOT_ALLOWED (e.message);
            throw new Why.NOT_THERE (e.message);
        }
    }

    /* glycin's frame as a texture: it was asked for one of these three, so nothing else
     * comes. */
    Gdk.Texture texture_of (Gly.Frame frame) throws Why {
        Gdk.MemoryFormat fmt;
        switch (frame.get_memory_format ()) {
        case Gly.MemoryFormat.R8G8B8A8_PREMULTIPLIED:
            fmt = Gdk.MemoryFormat.R8G8B8A8_PREMULTIPLIED;
            break;
        case Gly.MemoryFormat.R8G8B8A8:
            fmt = Gdk.MemoryFormat.R8G8B8A8;
            break;
        case Gly.MemoryFormat.R8G8B8:
            fmt = Gdk.MemoryFormat.R8G8B8;
            break;
        default:
            throw new Why.DAMAGED ("glycin gave memory format %d".printf ((int) frame.get_memory_format ()));
        }
        return new Gdk.MemoryTexture ((int) frame.get_width (), (int) frame.get_height (), fmt,
                                      frame.get_buf_bytes (), frame.get_stride ());
    }

    /* A picture's first frame. GTK's own reader steps in when glycin can't run (no
     * bwrap for its sandbox), unturned then. Throws Why; IOError.CANCELLED when cancelled. */
    public async Gdk.Texture picture (string path, Cancellable? cancel = null) throws GLib.Error {
        GLib.Error first;
        try {
            var loader = new Gly.Loader (File.new_for_path (path));
            loader.accepted_memory_formats = Gly.MemoryFormatSelection.R8G8B8A8_PREMULTIPLIED
                                             | Gly.MemoryFormatSelection.R8G8B8A8
                                             | Gly.MemoryFormatSelection.R8G8B8;
            var image = yield loader.load_async (cancel);
            var frame = yield image.next_frame_async (cancel);
            return texture_of (frame);
        } catch (GLib.Error e) {
            if (e is IOError.CANCELLED || (cancel != null && cancel.is_cancelled ()))
                throw new IOError.CANCELLED ("cancelled");
            if (e is Gly.LoaderError.UNKNOWN_IMAGE_FORMAT)
                throw new Why.NOT_PICTURE (e.message);
            first = e;
        }
        if (!Kit.fits (path))
            throw new Why.DAMAGED (first.message);
        try {
            return Gdk.Texture.from_filename (path);
        } catch (GLib.Error e) {
            var said = first.message;
            var cut = said.index_of ("\n");   // glycin adds its whole configuration
            throw new Why.DAMAGED (cut > 0 ? said[0:cut] : said);
        }
    }

    // ── PDFs ──

    /* At 100%, a point is 96/72 px: a page as big as on paper, on a 96 dpi screen. */
    public const double PX_PER_POINT = 96.0 / 72.0;

    /* The most pixels one page is drawn at (about 40 MP, 160 MB): past it, a big page
     * at a big zoom is drawn smaller and stretched. */
    public const double MOST_PIXELS = 40e6;

    /* …and the longest side: cairo draws none past 32767 (a receipt, a web page as one
     * long page). */
    public const double MOST_SIDE = 32000;

    Poppler.Document open_pdf (string path) throws Why {
        try {
            return new Poppler.Document.from_gfile (File.new_for_path (path), null);
        } catch (GLib.Error e) {
            if (e is Poppler.Error.ENCRYPTED)
                throw new Why.LOCKED (e.message);
            if (e is FileError.ACCES || e is IOError.PERMISSION_DENIED)
                throw new Why.NOT_ALLOWED (e.message);
            if (e is FileError.NOENT || e is IOError.NOT_FOUND)
                throw new Why.NOT_THERE (e.message);
            throw new Why.DAMAGED (e.message);
        }
    }

    /* One page drawn, for the main thread. */
    class Drawn : Object {
        public int page;
        public double scale;
        public int width;
        public int height;
        public int stride;
        public Bytes? pixels;
    }

    /* A page to draw, or the end (page -1). */
    class Job : Object {
        public int page;
        public double scale;   // pixels per point
        public int serial;
    }

    /* A page as pixels: white paper, then the page on it. */
    Drawn draw (Poppler.Page page, int index, double scale) {
        double w, h;
        page.get_size (out w, out h);
        var most = double.min (Math.sqrt (MOST_PIXELS / double.max (1, w * h)),
                               MOST_SIDE / double.max (1, double.max (w, h)));
        scale = double.min (scale, most);
        var pw = int.max (1, (int) Math.ceil (w * scale));
        var ph = int.max (1, (int) Math.ceil (h * scale));
        var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, pw, ph);
        var cr = new Cairo.Context (surface);
        cr.set_source_rgb (1, 1, 1);   // the paper
        cr.paint ();
        cr.scale (pw / w, ph / h);
        page.render (cr);
        surface.flush ();
        var d = new Drawn ();
        d.page = index;
        d.scale = scale;
        d.width = pw;
        d.height = ph;
        d.stride = surface.get_stride ();
        unowned uint8[] data = (uint8[]) surface.get_data ();
        data.length = d.stride * ph;
        d.pixels = new Bytes (data);
        return d;
    }

    Gdk.Texture texture (Drawn d) {
        // cairo's ARGB32 is a 32-bit word: B, G, R, A in memory on a little-endian CPU
        var fmt = ByteOrder.HOST == ByteOrder.LITTLE_ENDIAN ? Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED
                                                             : Gdk.MemoryFormat.A8R8G8B8_PREMULTIPLIED;
        return new Gdk.MemoryTexture (d.width, d.height, fmt, d.pixels, d.stride);
    }

    /* A PDF: its pages' sizes, and each page drawn when it's wanted, in a thread of its
     * own with a document of its own (poppler's isn't shared between threads). */
    public class Pdf : Object {
        public int pages;
        public double[] widths;    // points
        public double[] heights;
        // what's drawn: page → texture, and the pixels per point it was drawn at
        public HashTable<int, Gdk.Texture> drawn = new HashTable<int, Gdk.Texture> (direct_hash, direct_equal);
        public HashTable<int, double?> drawn_at = new HashTable<int, double?> (direct_hash, direct_equal);
        HashTable<int, double?> asked = new HashTable<int, double?> (direct_hash, direct_equal);
        AsyncQueue<Job> jobs = new AsyncQueue<Job> ();
        int serial = 0;   // a job from an older ask is skipped: the view moved on
        string last_ask = "";
        Thread<bool>? worker = null;
        string path;

        /* A page was drawn and can be shown. */
        public signal void ready (int page);

        public Pdf (string path) throws Why {
            this.path = path;
            var doc = open_pdf (path);
            pages = doc.get_n_pages ();
            if (pages < 1)
                throw new Why.DAMAGED ("no pages");
            widths = new double[pages];
            heights = new double[pages];
            double w = 595, h = 842;   // A4
            for (var i = 0; i < pages; i++) {
                var page = doc.get_page (i);
                if (page != null)   // a damaged file can miss one: blank, as big as the one before
                    page.get_size (out w, out h);
                widths[i] = double.max (1, w);
                heights[i] = double.max (1, h);
            }
        }

        /* Draw these pages at `scale` pixels per point; any asked before and not started
         * are dropped. The pages come one by one through ready. */
        public void want (int[] list, double scale) {
            var key = new StringBuilder ("%g".printf (scale));
            foreach (var p in list)
                key.append_printf (" %d", p);
            if (key.str == last_ask)
                return;   // the same pages at the same size: scrolling within them asks nothing new
            last_ask = key.str;
            AtomicInt.inc (ref serial);
            var now = AtomicInt.get (ref serial);
            asked.remove_all ();
            foreach (var p in list) {
                if (p < 0 || p >= pages)
                    continue;
                var at = drawn_at[p];
                if (at != null && (at - scale).abs () < 1e-6 * scale + 1e-9)
                    continue;
                var j = new Job ();
                j.page = p;
                j.scale = scale;
                j.serial = now;
                asked[p] = scale;
                jobs.push (j);
            }
            if (worker == null && jobs.length () > 0)
                worker = new Thread<bool> ("viewer-pdf", work);
        }

        /* Lets go of the pixels of every page but these. */
        public void keep_only (int first, int last) {
            int[] gone = {};
            foreach (var p in drawn.get_keys ())
                if (p < first || p > last)
                    gone += p;
            if (gone.length > 0)
                last_ask = "";   // one let go of is asked for again once it's back in view
            foreach (var p in gone) {
                drawn.remove (p);
                drawn_at.remove (p);
            }
        }

        /* Ends the drawing thread (a reload makes a new Pdf). */
        public void stop () {
            AtomicInt.inc (ref serial);   // what's still asked for isn't drawn any more
            var end = new Job ();
            end.page = -1;
            jobs.push (end);
        }

        bool work () {
            Poppler.Document doc;
            try {
                doc = open_pdf (path);
            } catch (Why e) {
                return false;
            }
            while (true) {
                var j = jobs.pop ();
                if (j.page < 0)
                    return true;
                if (j.serial != AtomicInt.get (ref serial))
                    continue;
                var page = doc.get_page (j.page);
                if (page == null)
                    continue;   // missing: its white paper is all there is
                var d = draw (page, j.page, j.scale);
                d.scale = j.scale;   // as asked, even when drawn smaller: it's not asked again
                GLib.Idle.add (() => {
                    deliver (d);
                    return Source.REMOVE;
                });
            }
        }

        void deliver (Drawn d) {
            var at = asked[d.page];
            if (at == null || at != d.scale)
                return;   // the view moved on before it was done
            asked.remove (d.page);
            drawn[d.page] = texture (d);
            drawn_at[d.page] = d.scale;
            ready (d.page);
        }
    }
}
