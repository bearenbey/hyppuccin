/* The viewer (viewer/), for ./test. Each check is a line, "PASS name" or
 * "FAIL name<TAB>detail".
 *
 *   viewer-test TREE core      the folder's order, the fit and the zoom, reading each
 *                              kind and the words when one can't be read, the arguments
 *   viewer-test TREE window    the window itself: keys, the status line, what's drawn,
 *                              changes on disk; out of sight (class rice-test, which
 *                              Hyprland keeps on a hidden workspace)
 *
 * The pictures and PDFs are made here, in a folder under TMPDIR. */
namespace ViewerTest {
    int failed = 0;
    string tree;
    string tmp;
    string pics;   // A1.png b2.png b10.png photo.jpg, notes.txt, .hidden.png, a folder
    string bad;    // broken.png fake.png bad.pdf locked.png
    string doc;    // doc.pdf: an A4 page with a red square at its top left, then a landscape one

    // an 8 × 4 red JPEG whose camera was held turned (EXIF orientation 6): 4 × 8 shown
    const string TURNED = "/9j/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/4AAQSkZJRgABAgAAAQABAAD//"
        + "gAQTGF2YzYzLjI0LjEwMAD/2wBDAAgUFBcUFxsbGxsbGyAeICEhISAgICAhISEkJCQqKiokJCQhISQkKCgqKi4vLisrKis"
        + "vLzIyMjw8OTlGRkhWVmf/xABMAAEBAAAAAAAAAAAAAAAAAAAABgEBAQAAAAAAAAAAAAAAAAAABgcQAQAAAAAAAAAAAAAAAAA"
        + "AAAARAQAAAAAAAAAAAAAAAAAAAAD/wAARCAAEAAgDASIAAhEAAxEA/9oADAMBAAIRAxEAPwCLAE1/f//Z";

    const string LOCKED = "%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n"
        + "2 0 obj<</Type/Pages/Count 1/Kids[3 0 R]>>endobj\n"
        + "3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 100]>>endobj\n"
        + "4 0 obj<</Filter/Standard/V 1/R 2/P -4"
        + "/O<00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff>"
        + "/U<00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff>>>endobj\n"
        + "trailer<</Size 5/Root 1 0 R/Encrypt 4 0 R/ID[<00112233445566778899aabbccddeeff>"
        + "<00112233445566778899aabbccddeeff>]>>\n%%EOF\n";   // no password opens it

    const string HOLE = "%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n"
        + "2 0 obj<</Type/Pages/Count 3/Kids[3 0 R 9 0 R 4 0 R]>>endobj\n"
        + "3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 100]>>endobj\n"
        + "4 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 100]>>endobj\n"
        + "trailer<</Size 5/Root 1 0 R>>\n%%EOF\n";   // no xref: poppler makes its own

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.puts ("PASS " + name + "\n");
        } else {
            stdout.puts ("FAIL " + name + "\t" + (detail ?? "").make_valid ().replace ("\n", "\\n").replace ("\t", "\\t") + "\n");
            failed++;
        }
        stdout.flush ();
    }

    void write (string path, uint8[] data) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_data (path, data);
        } catch (FileError e) {
            printerr ("%s: %s\n", path, e.message);
        }
    }

    /* A w × h picture of one colour, as a PNG. */
    void png (string path, int w, int h, double r, double g, double b) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        var s = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
        var cr = new Cairo.Context (s);
        cr.set_source_rgb (r, g, b);
        cr.paint ();
        s.write_to_png (path);
    }

    void fixtures () {
        pics = Path.build_filename (tmp, "pics");
        bad = Path.build_filename (tmp, "bad");
        png (Path.build_filename (pics, "A1.png"), 300, 200, 0, 0, 1);
        png (Path.build_filename (pics, "b2.png"), 40, 30, 1, 0, 0);
        png (Path.build_filename (pics, "b10.png"), 30, 40, 0, 1, 0);
        png (Path.build_filename (pics, ".hidden.png"), 10, 10, 1, 1, 1);
        write (Path.build_filename (pics, "photo.jpg"), Base64.decode (TURNED));
        write (Path.build_filename (pics, "notes.txt"), "not a picture\n".data);
        DirUtils.create_with_parents (Path.build_filename (pics, "folder.png"), 0755);
        png (Path.build_filename (bad, "noname"), 20, 10, 0, 0, 0);   // a PNG whose name doesn't say so
        uint8[] whole;
        try {
            FileUtils.get_data (Path.build_filename (pics, "A1.png"), out whole);
        } catch (FileError e) {
            whole = {};
        }
        write (Path.build_filename (bad, "broken.png"), whole[0:int.min (60, whole.length)]);
        write (Path.build_filename (bad, "fake.png"), "hello, I'm text\n".data);
        write (Path.build_filename (bad, "bad.pdf"), "%PDF-1.4\nthis isn't a PDF at all\n".data);
        png (Path.build_filename (bad, "locked.png"), 10, 10, 0, 0, 0);
        FileUtils.chmod (Path.build_filename (bad, "locked.png"), 0);

        doc = Path.build_filename (tmp, "doc.pdf");
        var pdf = new Cairo.PdfSurface (doc, 595, 842);
        var cr = new Cairo.Context (pdf);
        cr.set_source_rgb (1, 0, 0);
        cr.rectangle (0, 0, 100, 100);
        cr.fill ();
        cr.show_page ();
        pdf.set_size (842, 595);
        cr.set_source_rgb (0, 0, 1);
        cr.rectangle (0, 0, 842, 595);
        cr.fill ();
        cr.show_page ();
        pdf.finish ();
    }

    string names (string[] paths) {
        string[] n = {};
        foreach (var p in paths)
            n += Path.get_basename (p);
        return string.joinv (" ", n);
    }

    /* Runs the main loop until done () or the time is up; whether done. */
    delegate bool Done ();

    bool wait_until (Done done, double seconds) {
        var end = get_monotonic_time () + (int64) (seconds * 1e6);
        var ctx = MainContext.default ();
        while (!done ()) {
            if (get_monotonic_time () > end)
                return false;
            ctx.iteration (false);
            Thread.usleep (1000);
        }
        return true;
    }

    /* The colour at (x, y): r, g, b, a in 0..255. */
    uint8[] pixel (Gdk.Texture tex, int x, int y) {
        var d = new Gdk.TextureDownloader (tex);
        d.set_format (Gdk.MemoryFormat.R8G8B8A8);
        size_t stride;
        var bytes = d.download_bytes (out stride);
        unowned uint8[] data = bytes.get_data ();
        var at = y * (int) stride + x * 4;
        return {data[at], data[at + 1], data[at + 2], data[at + 3]};
    }

    string rgba (uint8[] p) {
        return "%d,%d,%d,%d".printf (p[0], p[1], p[2], p[3]);
    }

    /* A picture read as the viewer reads it; null and the error when it can't be. */
    Gdk.Texture? read_picture (string path, out GLib.Error? error) {
        Gdk.Texture? tex = null;
        GLib.Error? got = null;
        var finished = false;
        Load.picture.begin (path, new Cancellable (), (o, res) => {
            try {
                tex = Load.picture.end (res);
            } catch (GLib.Error e) {
                got = e;
            }
            finished = true;
        });
        wait_until (() => finished, 20);
        error = got;
        return tex;
    }

    /* How many threads this program has by that name. */
    int threads (string name) {
        var n = 0;
        try {
            var d = Dir.open ("/proc/self/task");
            unowned string? id;
            while ((id = d.read_name ()) != null) {
                string said;
                try {
                    if (FileUtils.get_contents ("/proc/self/task/%s/comm".printf (id), out said) && said.strip () == name)
                        n++;
                } catch (FileError e) {   // one that ended while it was looked at
                }
            }
        } catch (FileError e) {
        }
        return n;
    }

    // ── core ──

    void folder_checks () {
        var b2 = Path.build_filename (pics, "b2.png");
        var list = Pictures.beside (b2);
        check ("the pictures beside one: Files' order, no text files, folders or hidden ones",
               names (list) == "A1.png b2.png b10.png photo.jpg", names (list));
        check ("where the opened one is among them", Pictures.index_of (list, b2) == 1,
               Pictures.index_of (list, b2).to_string ());
        var hidden = Pictures.beside (Path.build_filename (pics, ".hidden.png"));
        check ("a hidden picture opened has the hidden ones beside it",
               names (hidden) == ".hidden.png A1.png b2.png b10.png photo.jpg", names (hidden));
        var noname = Path.build_filename (bad, "noname");
        var own = Pictures.beside (noname);
        check ("a picture whose name doesn't say so is among them", Pictures.index_of (own, noname) >= 0,
               names (own));
        var known = "";
        foreach (unowned string t in Pictures.TYPES ().get_keys ())
            known += t + " ";
        check ("PNG, JPEG, WebP, AVIF, HEIF, SVG, GIF and TIFF are pictures it reads",
               Pictures.is_picture ("image/png") && Pictures.is_picture ("image/jpeg")
               && Pictures.is_picture ("image/webp") && Pictures.is_picture ("image/avif")
               && Pictures.is_picture ("image/heif") && Pictures.is_picture ("image/svg+xml")
               && Pictures.is_picture ("image/gif") && Pictures.is_picture ("image/tiff"),
               known);
        check ("…by another name for one too (image/pjpeg is image/jpeg)",
               Pictures.is_picture ("image/pjpeg") && !Pictures.TYPES ().contains ("image/pjpeg"),
               "%s, %s".printf (Pictures.is_picture ("image/pjpeg") ? "a picture" : "none",
                                Pictures.TYPES ().contains ("image/pjpeg") ? "listed" : "not listed"));
        check ("text isn't a picture, a PDF is a PDF",
               !Pictures.is_picture ("text/plain") && Pictures.is_pdf ("application/pdf")
               && !Pictures.is_pdf ("image/png"));
    }

    void view_checks () {
        var f = new View.Frame ();
        f.margin = 12;
        f.resize (1000, 700);
        f.reset (2000, 1000, View.Fit.WHOLE, 16);
        check ("a big picture fits whole, centred", (f.zoom - 0.488).abs () < 1e-9 && (f.left () - 12).abs () < 1e-9
               && (f.top () - 106).abs () < 1e-9 && f.fitted,
               "zoom %g at %g, %g".printf (f.zoom, f.left (), f.top ()));
        f.reset (40, 30, View.Fit.WHOLE, 16);
        check ("a small picture stays at its own size, centred", f.zoom == 1 && f.left () == 480 && f.top () == 335,
               "zoom %g at %g, %g".printf (f.zoom, f.left (), f.top ()));

        f.reset (2000, 1000, View.Fit.WHOLE, 16);
        var cx = (300 - f.left ()) / f.zoom;
        var cy = (200 - f.top ()) / f.zoom;
        f.zoom_to (2, 300, 200);
        var nx = (300 - f.left ()) / f.zoom;
        var ny = (200 - f.top ()) / f.zoom;
        check ("zooming keeps what's under the pointer where it is",
               (cx - nx).abs () < 1e-6 && (cy - ny).abs () < 1e-6 && !f.fitted && f.zoom == 2,
               "%g,%g → %g,%g at %g".printf (cx, cy, nx, ny, f.zoom));
        f.zoom_by (-20, 500, 350);
        check ("zooming out stops at fitted", (f.zoom - f.fit_zoom ()).abs () < 1e-9 && f.fitted, "%g".printf (f.zoom));
        f.zoom_to (100, 500, 350);
        check ("zooming in stops at 1600%", f.zoom == 16, "%g".printf (f.zoom));
        f.zoom_to (f.fit_zoom (), 500, 350);
        f.zoom_to (2, 0, 0);
        check ("zooming at the window's corner stays inside the picture", f.x == 0 && f.y == 0, "%g, %g".printf (f.x, f.y));
        f.zoom_to (100, 500, 350);
        f.pan (1e9, 1e9);
        check ("dragging stops at the far edge, the margin still there",
               (f.left () + f.cw * f.zoom - (f.w - f.margin)).abs () < 1e-6
               && (f.top () + f.ch * f.zoom - (f.h - f.margin)).abs () < 1e-6,
               "%g, %g".printf (f.left (), f.top ()));
        check ("a pan says that it moved, straight up too", f.pan (0, -10) && f.pan (-10, 0) && f.pan (1e9, 1e9));
        var moved = f.pan (1e9, 0);
        check ("past the edge, nothing moves", !moved);
        f.to_fit ();
        check ("Ctrl + 0 fits it again", f.fitted && (f.zoom - 0.488).abs () < 1e-9 && f.left () == 12,
               "%g at %g".printf (f.zoom, f.left ()));
        f.resize (500, 700);
        check ("a smaller window, fitted: fits again", (f.zoom - 0.238).abs () < 1e-9, "%g".printf (f.zoom));
        f.zoom_to (1, 250, 350);
        f.resize (800, 700);
        check ("a resized window, zoomed: the zoom stays", f.zoom == 1 && !f.fitted, "%g".printf (f.zoom));

        f.resize (500, 700);
        f.zoom_to (f.fit_zoom () * 1.1, 0, 0);
        f.resize (1000, 700);
        check ("…unless it's smaller than fitted now: then it's fitted", f.fitted && f.zoom == f.fit_zoom (), "%g".printf (f.zoom));

        // a PDF: two A4 pages and a landscape one, at 100% (96/72 px a point), 12 apart
        double[] heights = {842 * Load.PX_PER_POINT, 842 * Load.PX_PER_POINT, 595 * Load.PX_PER_POINT};
        var tops = View.tops (heights, 12);
        check ("the pages stack, the gap between them", tops[0] == 0 && (tops[1] - (heights[0] + 12)).abs () < 1e-9
               && (tops[2] - (heights[0] + heights[1] + 24)).abs () < 1e-9,
               "%g %g %g".printf (tops[0], tops[1], tops[2]));
        var p = new View.Frame ();
        p.margin = 12;
        p.resize (1000, 700);
        p.reset (842 * Load.PX_PER_POINT, tops[2] + heights[2], View.Fit.WIDTH, 4);
        check ("a PDF's pages fit the window's width", (p.cw * p.zoom - 976).abs () < 1e-6 && p.left () == 12,
               "%g wide at %g".printf (p.cw * p.zoom, p.left ()));
        check ("at the top, it's on page 1", View.page_at (p, tops, 12) == 0);
        p.show_y (tops[1]);
        check ("scrolled to page 2's top, it's on page 2",
               View.page_at (p, tops, 12) == 1 && (p.top () + tops[1] * p.zoom - 12).abs () < 1e-6,
               "page %d, its top at %g".printf (View.page_at (p, tops, 12) + 1, p.top () + tops[1] * p.zoom));
        p.pan (0, 1e9);
        check ("at the very end, it's on the last page", View.page_at (p, tops, 12) == 2,
               "page %d".printf (View.page_at (p, tops, 12) + 1));
        var before = View.page_beside (p, tops, 12, -1);
        var past = View.page_beside (p, tops, 12, 1);
        p.show_y (0);
        var second = View.page_beside (p, tops, 12, 1);
        check ("Left there goes to the page before, Right stays; Right at the top goes to page 2",
               before == 1 && past == 2 && second == 1, "%d %d %d".printf (before + 1, past + 1, second + 1));
        p.show_y (tops[1]);
        p.resize (1400, 700);
        check ("a wider window, fitted: still at page 2's top",
               View.page_at (p, tops, 12) == 1 && (p.top () + tops[1] * p.zoom - 12).abs () < 1,
               "page %d, its top at %g".printf (View.page_at (p, tops, 12) + 1, p.top () + tops[1] * p.zoom));

        // slides, two of them in view at once
        double[] slides = {540, 540, 540, 540, 540};
        tops = View.tops (slides, 12);
        p.resize (984, 1150);
        p.reset (960, tops[4] + 540, View.Fit.WIDTH, 4);
        string[] on = {};
        for (var i = 0; i < 9 && p.y < p.room_y (); i++) {
            p.show_y (tops[View.page_beside (p, tops, 12, 1)]);
            on += "%g".printf (p.y);
        }
        check ("two pages in view: Right gets to the end", p.y == p.room_y (), string.joinv (" ", on));
        on = {};
        for (var i = 0; i < 9 && p.y > 0; i++) {
            p.show_y (tops[View.page_beside (p, tops, 12, -1)]);
            on += "%g".printf (p.y);
        }
        check ("…and Left goes back, a page at a time, to the first", string.joinv (" ", on) == "1104 552 0",
               string.joinv (" ", on));

        // the same file again, changed on disk
        p.zoom_to (2, 0, 0);
        p.show_y (tops[2]);
        p.renew (960, tops[3] + 540, View.Fit.WIDTH, 4);
        check ("a PDF changed on disk keeps its zoom and its place", p.zoom == 2 && p.y == tops[2] * 2,
               "%g at %g".printf (p.zoom, p.y));
        var n = new View.Frame ();
        n.resize (960, 700);
        n.renew (960, tops[4] + 540, View.Fit.WIDTH, 4);
        check ("one that couldn't be read at first opens as wide as the window", n.zoom == 1 && n.fit == View.Fit.WIDTH
               && n.most == 4, "%g".printf (n.zoom));
    }

    void load_checks () {
        GLib.Error? e;
        var tex = read_picture (Path.build_filename (pics, "b2.png"), out e);
        check ("a PNG is read at its size", tex != null && tex.width == 40 && tex.height == 30,
               tex != null ? "%d × %d".printf (tex.width, tex.height) : e.message);
        if (tex != null)
            check ("in its colours", rgba (pixel (tex, 20, 15)) == "255,0,0,255", rgba (pixel (tex, 20, 15)));
        tex = read_picture (Path.build_filename (pics, "photo.jpg"), out e);
        check ("a photo is turned the way the camera was held", tex != null && tex.width == 4 && tex.height == 8,
               tex != null ? "%d × %d".printf (tex.width, tex.height) : e.message);
        tex = read_picture (Path.build_filename (bad, "broken.png"), out e);
        check ("a damaged picture: Couldn't read it. The file may be damaged.",
               tex == null && e != null && Load.words (e, "broken.png") == "Couldn't read broken.png. The file may be damaged.",
               e != null ? Load.words (e, "broken.png") : "it was read");
        tex = read_picture (Path.build_filename (pics, "notes.txt"), out e);
        check ("a text file: it isn't a picture or a PDF",
               tex == null && e != null && Load.words (e, "notes.txt") == "notes.txt isn't a picture or a PDF.",
               e != null ? Load.words (e, "notes.txt") + " (" + e.message + ")" : "it was read");
        tex = read_picture (Path.build_filename (bad, "fake.png"), out e);
        check ("text named .png: it may be damaged",
               tex == null && e != null && Load.words (e, "fake.png") == "Couldn't read fake.png. The file may be damaged.",
               e != null ? Load.words (e, "fake.png") : "it was read");
        uint8[] head = {0x89, 'P', 'N', 'G', 13, 10, 26, 10, 0, 0, 0, 13, 'I', 'H', 'D', 'R', 0, 0, 0x75, 0x30, 0, 0, 0x75, 0x30,
                        8, 6, 0, 0, 0, 0x4e, 0x3e, 0x3d, 0x5a};   // 30000 × 30000, in 33 bytes
        uint8[] jpeg = {0xff, 0xd8, 0xff, 0xe1, 0, 11, 0xff, 0xc0, 0, 17, 8, 1, 0, 1, 0, 0xff, 0xc2, 0, 17, 8, 0xea, 0x60, 0xea, 0x60};
        write (Path.build_filename (bad, "huge.png"), head);      // the JPEG's own small picture is before it, in its notes
        write (Path.build_filename (bad, "huge.jpg"), jpeg);
        head[18] = head[22] = 0;
        jpeg[20] = jpeg[22] = 1;
        write (Path.build_filename (bad, "small.png"), head);
        write (Path.build_filename (bad, "small.jpg"), jpeg);
        check ("a small file that holds a huge picture isn't opened outside the sandbox",
               !Kit.fits (Path.build_filename (bad, "huge.png")) && !Kit.fits (Path.build_filename (bad, "huge.jpg")));
        check ("…and one that isn't huge is, whoever can't run", Kit.fits (Path.build_filename (bad, "small.png"))
               && Kit.fits (Path.build_filename (bad, "small.jpg")) && Kit.fits (Path.build_filename (pics, "photo.jpg")));
        foreach (var n in new string[] {"huge.png", "huge.jpg", "small.png", "small.jpg"})
            FileUtils.remove (Path.build_filename (bad, n));
        try {
            Load.type_of (Path.build_filename (tmp, "nothing.png"));
            check ("a file that isn't there: it isn't there", false, "it was found");
        } catch (Load.Why w) {
            check ("a file that isn't there: it isn't there", Load.words (w, "nothing.png") == "nothing.png isn't there.",
                   Load.words (w, "nothing.png"));
        }
        var pipe = Path.build_filename (bad, "pipe.png");
        Posix.mkfifo (pipe, 0600);
        try {
            check ("a pipe isn't read: it could wait for ever", false, Load.type_of (pipe));
        } catch (Load.Why w) {
            check ("a pipe isn't read: it could wait for ever", w is Load.Why.NOT_PICTURE, w.message);
        }
        FileUtils.unlink (pipe);
        if (Posix.getuid () != 0) {
            try {
                Load.type_of (Path.build_filename (bad, "locked.png"));
                check ("a file you can't read: no permission", false, "it was read");
            } catch (Load.Why w) {
                check ("a file you can't read: no permission",
                       Load.words (w, "locked.png") == "You don't have permission to open locked.png.", Load.words (w, "locked.png"));
            }
        }
        try {
            var bare = Path.build_filename (bad, "no ending");   // its name says nothing
            uint8[] all_of;
            try {
                FileUtils.get_data (doc, out all_of);
                FileUtils.set_data (bare, all_of);
            } catch (FileError e) {
            }
            var t = Load.type_of (bare);
            check ("a PDF is told from its first bytes", Pictures.is_pdf (t), t);
        } catch (Load.Why w) {
            check ("a PDF is told from its first bytes", false, w.message);
        }

        try {
            new Load.Pdf (Path.build_filename (bad, "bad.pdf"));
            check ("a damaged PDF: Couldn't read it", false, "it was read");
        } catch (Load.Why w) {
            check ("a damaged PDF: Couldn't read it", Load.words (w, "bad.pdf") == "Couldn't read bad.pdf. The file may be damaged.",
                   Load.words (w, "bad.pdf"));
        }
        var locked = Path.build_filename (tmp, "locked.pdf");
        write (locked, LOCKED.data);
        var gone = Path.build_filename (tmp, "gone.pdf");
        try {
            new Load.Pdf (gone);
            check ("a PDF that isn't there: it isn't there", false, "it was read");
        } catch (Load.Why w) {
            check ("a PDF that isn't there: it isn't there", w is Load.Why.NOT_THERE, w.message);
        }
        if (Posix.getuid () != 0) {
            write (gone, LOCKED.data);
            FileUtils.chmod (gone, 0);
            try {
                new Load.Pdf (gone);
                check ("a PDF you can't read: no permission", false, "it was read");
            } catch (Load.Why w) {
                check ("a PDF you can't read: no permission", w is Load.Why.NOT_ALLOWED, w.message);
            }
            FileUtils.unlink (gone);
        }
        try {
            new Load.Pdf (locked);
            check ("a PDF with a password: it's locked", false, "it was read");
        } catch (Load.Why w) {
            check ("a PDF with a password: it's locked", Load.words (w, "locked.pdf") == "locked.pdf is locked with a password.",
                   Load.words (w, "locked.pdf"));
        }
        Load.Pdf pdf;
        try {
            pdf = new Load.Pdf (doc);
        } catch (Load.Why w) {
            check ("a PDF's pages and their sizes", false, w.message);
            return;
        }
        check ("a PDF's pages and their sizes", pdf.pages == 2 && pdf.widths[0] == 595 && pdf.heights[0] == 842
               && pdf.widths[1] == 842 && pdf.heights[1] == 595,
               "%d: %g × %g, %g × %g".printf (pdf.pages, pdf.widths[0], pdf.heights[0], pdf.widths[1], pdf.heights[1]));
        var came = -1;
        pdf.ready.connect ((p) => came = p);
        pdf.want ({1}, 1);
        wait_until (() => came >= 0, 20);
        var t1 = pdf.drawn[1];
        check ("a page asked for comes from the drawing thread", came == 1 && t1 != null && t1.width == 842
               && t1.height == 595 && rgba (pixel (t1, 400, 300)) == "0,0,255,255",
               came < 0 ? "nothing came" : t1 == null ? "page %d came, not drawn".printf (came)
               : "%d × %d %s".printf (t1.width, t1.height, rgba (pixel (t1, 400, 300))));
        came = -1;
        pdf.want ({1}, 1);
        wait_until (() => came >= 0, 0.5);
        check ("one already drawn isn't drawn again", came < 0);
        pdf.keep_only (0, 1);
        check ("the last page in view keeps its pixels", pdf.drawn[1] != null);
        pdf.keep_only (0, 0);
        check ("pages out of view let go of their pixels", pdf.drawn[1] == null);
        came = -1;
        pdf.want ({0}, 2);
        wait_until (() => came >= 0, 20);
        var drawn = pdf.drawn[0];
        check ("a page is drawn at the pixels asked for", drawn != null && drawn.width == 1190 && drawn.height == 1684,
               drawn == null ? "nothing came" : "%d × %d".printf (drawn.width, drawn.height));
        if (drawn != null)
            check ("on white paper, with what's on it",
                   rgba (pixel (drawn, 100, 100)) == "255,0,0,255" && rgba (pixel (drawn, 800, 1200)) == "255,255,255,255",
                   rgba (pixel (drawn, 100, 100)) + " / " + rgba (pixel (drawn, 800, 1200)));
        pdf.stop ();
        check ("a PDF let go of ends its drawing thread", wait_until (() => threads ("viewer-pdf") == 0, 5),
               "%d still there".printf (threads ("viewer-pdf")));
        odd_pdf_checks ();
    }

    /* The page of a PDF once it's drawn, or null after a while. */
    Gdk.Texture? drawn_page (Load.Pdf pdf, int page, double scale) {
        pdf.want ({page}, scale);
        wait_until (() => pdf.drawn[page] != null, 5);
        return pdf.drawn[page];
    }

    void odd_pdf_checks () {
        var tall = Path.build_filename (tmp, "tall.pdf");
        var s = new Cairo.PdfSurface (tall, 100, 10000);
        var cr = new Cairo.Context (s);
        cr.set_source_rgb (1, 0, 0);
        cr.paint ();
        cr.show_page ();
        s.finish ();
        // it says three pages, and has two: poppler gives nothing for the third
        var hole = Path.build_filename (tmp, "hole.pdf");
        write (hole, HOLE.data);
        try {
            var pdf = new Load.Pdf (tall);
            var tex = drawn_page (pdf, 0, 4);
            check ("a very long page is drawn, smaller than asked: 40,000 pixels are too many",
                   tex != null && tex.height <= 32767 && tex.height > 30000 && rgba (pixel (tex, 10, tex.height - 10)) == "255,0,0,255",
                   tex == null ? "nothing came" : "%d × %d".printf (tex.width, tex.height));
            pdf.stop ();
            pdf = new Load.Pdf (hole);
            check ("a page the file doesn't have is as big as the one before", pdf.pages == 3 && pdf.widths[2] == 200
                   && pdf.heights[2] == 100, "%d pages, %g × %g".printf (pdf.pages, pdf.widths[2], pdf.heights[2]));
            pdf.want ({2, 1}, 1);
            wait_until (() => pdf.drawn[1] != null, 5);
            check ("…and stays blank, the others drawn", pdf.drawn[2] == null && pdf.drawn[1] != null,
                   "%s, %s".printf (pdf.drawn[2] != null ? "drawn" : "blank", pdf.drawn[1] != null ? "drawn" : "blank"));
            pdf.stop ();
        } catch (Load.Why w) {
            check ("a long page, and one that's missing", false, w.message);
        }
    }

    Lib.Ran viewer (string[] args, string[]? env = null) {
        string[] argv = {Path.build_filename (tree, "bin/viewer")};
        foreach (var a in args)
            argv += a;
        return Lib.run (argv, env, null, 30);
    }

    /* The path an argument is, given in folder. */
    string? in_folder (string folder, string arg) {
        var was = Environment.get_current_dir ();
        Environment.set_current_dir (folder);
        var path = Common.file_given (arg).get_path ();
        Environment.set_current_dir (was);
        return path;
    }

    void argument_checks () {
        var r = viewer ({"--help"});
        check ("--help: how to use it, status 0",
               r.status == 0 && r.out_text.has_prefix ("usage: viewer FILE") && r.err_text == "", r.out_text + r.err_text);
        r = viewer ({});
        check ("no file: which file?, the usage, status 2",
               r.status == 2 && r.err_text.has_prefix ("viewer: which file?\n\nusage:"), "%d %s".printf (r.status, r.err_text));
        r = viewer ({"a.png", "b.png"});
        check ("two files: one at a time, status 2",
               r.status == 2 && r.err_text.has_prefix ("viewer: one file at a time"), "%d %s".printf (r.status, r.err_text));
        r = viewer ({"--zoom", "a.png"});
        check ("an option it doesn't have: status 2",
               r.status == 2 && r.err_text.has_prefix ("viewer: there's no option called --zoom"),
               "%d %s".printf (r.status, r.err_text));
        write (Path.build_filename (tmp, "Trip: 1.txt"), "x".data);
        check ("a name with a colon in it is a file, not an address",
               Common.file_given (Path.build_filename (tmp, "Trip: 1.txt")).get_path () == Path.build_filename (tmp, "Trip: 1.txt")
               && in_folder (tmp, "Trip: 1.txt") == Path.build_filename (tmp, "Trip: 1.txt")
               && Common.file_given ("file:///srv/a%20b").get_path () == "/srv/a b", in_folder (tmp, "Trip: 1.txt") ?? "no path");
        // no display at all: had it opened a window, GTK would have said it can't
        var none = Environ.unset_variable (Environ.get (), "WAYLAND_DISPLAY");
        none = Environ.unset_variable (none, "DISPLAY");
        r = viewer ({Path.build_filename (tmp, "gone.png")}, none);
        check ("a file that isn't there: said on stderr, status 1, no window",
               r.status == 1 && r.err_text == "viewer: %s isn't there.\n".printf (Path.build_filename (tmp, "gone.png")),
               "%d %s".printf (r.status, r.err_text));
    }

    // ── window ──

    Viewer.Window? win = null;
    int reads = 0;
    string? opens_at = null;   // its size before it shows

    bool open_window (Gtk.Application app, string path) {
        var style = new Gtk.CssProvider ();
        style.load_from_string (Kit.base_css ());
        Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
        win = new Viewer.Window (app, path, style);
        win.read.connect (() => reads++);
        opens_at = "%d × %d%s".printf (win.default_width, win.default_height, win.application == app ? "" : ", no app's");
        win.opacity = 0.01;
        win.present ();
        var ok = wait_until (() => win.get_mapped () && reads > 0 && win.canvas.get_width () > 1, 10);
        settle ();
        return ok;
    }

    /* After a key: the next file read (or 0.3 s for one that reads nothing). → whether it took the key */
    bool key (uint kv, Gdk.ModifierType state = 0, bool reads_one = false) {
        var before = reads;
        var took = win.on_key (kv, 0, state);
        if (reads_one)
            wait_until (() => reads > before, 10);
        // the status line is told when idle (Canvas.changed): an idle call added now runs
        // after that one, however busy the computer is
        var idle = false;
        Idle.add (() => {
            idle = true;
            return Source.REMOVE;
        });
        wait_until (() => idle, 10);
        wait_until (() => false, 0.1);
        return took;
    }

    /* The canvas's own controller of a type: its signals are what a pointer would send. */
    Gtk.EventController? hand (Type type) {
        var all = win.canvas.observe_controllers ();
        for (var i = 0; i < all.get_n_items (); i++)
            if (all.get_item (i).get_type () == type)
                return (Gtk.EventController) all.get_item (i);
        return null;
    }

    /* Two frames drawn: the window laid out as it is now (Hyprland sizes a test window
     * just after it shows, and a widget waiting to be laid out draws nothing). */
    void settle () {
        var ticks = 0;
        win.add_tick_callback (() => {
            ticks++;
            return ticks < 2;
        });
        wait_until (() => ticks >= 2, 3);
    }

    /* What the canvas shows, as the screen would. */
    Gdk.Texture? drawn () {
        settle ();
        var w = win.canvas.get_width ();
        var h = win.canvas.get_height ();
        var paint = new Gtk.WidgetPaintable (win.canvas);
        var snap = new Gtk.Snapshot ();
        paint.snapshot (snap, w, h);
        var node = snap.to_node ();
        if (node == null)
            return null;
        return win.get_renderer ().render_texture (node, Graphene.Rect ().init (0, 0, w, h));
    }

    /* A new theme, as `rice apply` writes one: the colours first, the style after them. Only in
     * a copy, as ./test runs it: never where this program was built, which may be your desktop. */
    void new_theme () {
        string me = "";
        try {
            me = FileUtils.read_link ("/proc/self/exe");
        } catch (FileError e) {
        }
        if (me == "" || me.has_prefix (Common.resolve (Common.root ()) + "/")) {
            stdout.printf ("# not in a copy of the project: a new theme while it's open isn't checked\n");
            return;
        }
        var ini = Path.build_filename (Theme.desktop_dir (), "theme.ini");
        try {
            string colours, css;
            FileUtils.get_contents (ini, out colours);
            FileUtils.get_contents (Kit.CSS (), out css);
            var had = Theme.COLORS["border"];
            var now = Theme.COLORS["accent"];   // never the border's own
            write (ini, colours.replace ("\nborder=" + had + "\n", "\nborder=" + now + "\n").data);
            write (Kit.CSS (), css.data);
            check ("a new theme is taken while it's open", wait_until (() => Theme.COLORS["border"] == now, 5),
                   "%s, not %s".printf (Theme.COLORS["border"], now));
            write (ini, colours.data);
            write (Kit.CSS (), css.data);
            wait_until (() => Theme.COLORS["border"] == had, 5);
        } catch (FileError e) {
            check ("a new theme is taken while it's open", false, e.message);
        }
    }

    /* The keys the window takes, and the ones it leaves; then the pointer, the wheel and
     * two fingers, on the picture that's open (300 × 200, fitted). */
    void pointer_checks () {
        var c = win.canvas;
        var ctrl = Gdk.ModifierType.CONTROL_MASK;
        var left = "";
        foreach (var kv in new uint[] {Gdk.Key.Left, Gdk.Key.Right, Gdk.Key.Home, Gdk.Key.End, Gdk.Key.Up, Gdk.Key.Down})
            if (!key (kv))
                left += Gdk.keyval_name (kv) + " ";
        foreach (var kv in new uint[] {Gdk.Key.plus, Gdk.Key.minus, Gdk.Key.@0})
            if (!key (kv, ctrl))
                left += "Ctrl + " + Gdk.keyval_name (kv) + " ";
        check ("the keys it uses are its own", left == "", left);
        check ("…and the others go on to GTK", !key (Gdk.Key.x) && !key (Gdk.Key.x, ctrl)
               && !key (Gdk.Key.Left, Gdk.ModifierType.ALT_MASK));
        var before = reads;
        win.open (Path.build_filename (pics, "A1.png"));
        wait_until (() => reads > before, 10);

        // twenty steps in: 300 × 200 is far past the window
        c.zoom_by (20);
        var tex = drawn ();
        check ("zoomed in, it's drawn that way: the picture to the window's edge",
               tex != null && rgba (pixel (tex, 2, 2)).has_prefix ("0,0,255"),
               tex == null ? "nothing drawn" : rgba (pixel (tex, 2, 2)));
        var drag = hand (typeof (Gtk.GestureDrag));
        var x = c.frame.x, y = c.frame.y;
        if (drag != null) {
            Signal.emit_by_name (drag, "drag-begin", 100.0, 100.0);
            Signal.emit_by_name (drag, "drag-update", 30.0, 20.0);
        }
        var held = c.get_cursor () != null ? c.get_cursor ().get_name () : "none";
        check ("a drag moves it, with the hand closed", c.frame.x == x - 30 && c.frame.y == y - 20 && held == "grabbing",
               "%g, %g, %s".printf (c.frame.x - x, c.frame.y - y, held));
        if (drag != null)
            Signal.emit_by_name (drag, "drag-end", 30.0, 20.0);
        check ("…and open again once it's let go", c.get_cursor () == null);

        var wheel = hand (typeof (Gtk.EventControllerScroll));
        var took = false;
        y = c.frame.y;
        if (wheel != null)
            Signal.emit_by_name (wheel, "scroll", 0.0, 1.0, out took);
        check ("the wheel scrolls it, and nothing under it", took && (c.frame.y - y - c.step ()).abs () < 1e-6,
               "%s, %g".printf (took ? "taken" : "left", c.frame.y - y));

        var pinch = hand (typeof (Gtk.GestureZoom));
        c.fit ();
        c.zoom_by (2);
        var z = c.frame.zoom;
        if (pinch != null) {
            Signal.emit_by_name (pinch, "begin", null);
            Signal.emit_by_name (pinch, "scale-changed", 2.0);
        }
        check ("two fingers zoom it", (c.frame.zoom - 2 * z).abs () < 1e-9, "%g, from %g".printf (c.frame.zoom, z));

        // the pointer in the window's corner: what's there stays there
        c.fit ();
        var motion = hand (typeof (Gtk.EventControllerMotion));
        if (motion != null)
            Signal.emit_by_name (motion, "motion", 0.0, 0.0);
        c.zoom_by (20);
        check ("Ctrl + the wheel zooms where the pointer is, in the very corner too", c.frame.x == 0 && c.frame.y == 0,
               "%g, %g".printf (c.frame.x, c.frame.y));
        if (motion != null)
            Signal.emit_by_name (motion, "leave");
        c.fit ();
    }

    void window_checks (Gtk.Application app) {
        var b2 = Path.build_filename (pics, "b2.png");
        if (!open_window (app, b2)) {
            check ("a picture opens in a window", false, "nothing was read in 10 s");
            return;
        }
        check ("a picture opens, named in its status line and title",
               win.problem == null && win.name_label.label == "b2.png" && win.title == "b2.png",
               "%s / %s / %s".printf (win.problem ?? "", win.name_label.label, win.title));
        check ("where it is in its folder: 2 of 4", win.where_label.visible && win.where_label.label == "2 of 4",
               win.where_label.label);
        check ("fitted, the zoom isn't said", !win.zoom_label.visible && win.canvas.frame.fitted);
        check ("the picture has a name for a screen reader",
               Gtk.test_accessible_has_property (win.canvas, Gtk.AccessibleProperty.LABEL));
        check ("a window that floats opens 1000 × 700, and is the app's", opens_at == "1000 × 700", opens_at ?? "");
        var tex = drawn ();
        var cw = win.canvas.get_width ();   // as drawn
        var ch = win.canvas.get_height ();
        check ("it's drawn in the middle, at its own size",
               tex != null && rgba (pixel (tex, cw / 2, ch / 2)).has_prefix ("255,0,0")
               && !rgba (pixel (tex, cw / 2 + 25, ch / 2)).has_prefix ("255,0,0"),
               tex == null ? "nothing drawn" : "%s, then %s".printf (rgba (pixel (tex, cw / 2, ch / 2)),
                                                                    rgba (pixel (tex, cw / 2 + 25, ch / 2))));

        key (Gdk.Key.Right, 0, true);
        check ("Right: the next picture, in the folder's order", win.path.has_suffix ("/b10.png")
               && win.where_label.label == "3 of 4" && win.name_label.label == "b10.png",
               "%s %s".printf (win.path, win.where_label.label));
        key (Gdk.Key.End, 0, true);
        check ("End: the last", win.path.has_suffix ("/photo.jpg") && win.where_label.label == "4 of 4",
               "%s %s".printf (win.path, win.where_label.label));
        key (Gdk.Key.Right);
        check ("Right at the last: it stays", win.path.has_suffix ("/photo.jpg"), win.path);
        key (Gdk.Key.Home, 0, true);
        check ("Home: the first", win.path.has_suffix ("/A1.png") && win.where_label.label == "1 of 4",
               "%s %s".printf (win.path, win.where_label.label));
        key (Gdk.Key.Left);
        check ("Left at the first: it stays", win.path.has_suffix ("/A1.png"), win.path);

        var ctrl = Gdk.ModifierType.CONTROL_MASK;
        var fit = win.canvas.frame.zoom;
        key (Gdk.Key.plus, ctrl);
        check ("Ctrl + plus zooms in, and the status line says how far",
               (win.canvas.frame.zoom - fit * View.STEP).abs () < 1e-9 && win.zoom_label.visible
               && win.zoom_label.label == "%d%%".printf ((int) Math.round (fit * View.STEP * 100)),
               "%g → %g, %s".printf (fit, win.canvas.frame.zoom, win.zoom_label.label));
        key (Gdk.Key.minus, ctrl);
        check ("Ctrl + minus zooms out, back to fitted", win.canvas.frame.fitted && !win.zoom_label.visible,
               "%g".printf (win.canvas.frame.zoom));
        key (Gdk.Key.plus, ctrl);
        key (Gdk.Key.plus, ctrl);
        key (Gdk.Key.@0, ctrl);
        check ("Ctrl + 0 fits it again", win.canvas.frame.fitted && win.canvas.frame.zoom == fit,
               "%g".printf (win.canvas.frame.zoom));
        pointer_checks ();

        // a change on disk: shown again; then gone
        var before = reads;
        png (Path.build_filename (pics, "A1.png"), 50, 50, 1, 1, 0);
        wait_until (() => reads > before, 10);
        check ("a picture changed on disk is shown again",
               win.canvas.picture != null && win.canvas.picture.width == 50, win.canvas.picture != null
               ? "%d wide".printf (win.canvas.picture.width) : "nothing shown");
        before = reads;
        FileUtils.unlink (Path.build_filename (pics, "A1.png"));
        wait_until (() => reads > before, 10);
        check ("one deleted says so, in its place",
               win.canvas.empty () && win.empty.get_mapped () && win.empty.label == "A1.png isn't there any more."
               && !win.empty.has_css_class ("bad"),
               win.empty.label);

        // the folder's others come and go
        before = reads;
        win.open (b2);
        wait_until (() => reads > before, 10);
        var was_at = win.where_label.label;
        png (Path.build_filename (pics, "a0.png"), 10, 10, 1, 1, 0);
        check ("a picture that arrives beside it is counted", was_at == "1 of 3"
               && wait_until (() => win.where_label.label == "2 of 4", 5), was_at + ", then " + win.where_label.label);

        win.open (Path.build_filename (bad, "broken.png"));
        before = reads;
        wait_until (() => reads > before, 10);
        check ("a damaged one says why, in its place",
               win.canvas.empty () && win.empty.visible && win.empty.label == "Couldn't read broken.png. The file may be damaged."
               && win.empty.has_css_class ("bad"),
               win.empty.label);

        // ones that can't be read are stepped over
        var gaps = Path.build_filename (tmp, "gaps");
        foreach (var n in new string[] {"a.png", "b.png", "c.png", "d.png", "e.png"})
            png (Path.build_filename (gaps, n), 20, 20, 1, 0, 0);
        if (Posix.getuid () != 0) {   // root reads them all the same
            FileUtils.chmod (Path.build_filename (gaps, "b.png"), 0);
            FileUtils.chmod (Path.build_filename (gaps, "c.png"), 0);
            before = reads;
            win.open (Path.build_filename (gaps, "a.png"));
            wait_until (() => reads > before, 10);
            key (Gdk.Key.Right, 0, true);
            check ("Right to one you may not read: it says so", win.empty.visible && win.name_label.label == "b.png"
                   && win.where_label.label == "2 of 5", win.empty.label + ", " + win.where_label.label);
            key (Gdk.Key.Right, 0, true);
            key (Gdk.Key.Right, 0, true);
            check ("…and Right goes on past it", win.path.has_suffix ("/d.png") && !win.empty.visible
                   && win.where_label.label == "4 of 5", "%s, %s".printf (win.path, win.where_label.label));
        }

        // deleted while it's read: nothing has run since open, so it isn't read yet
        before = reads;
        win.open (Path.build_filename (gaps, "e.png"));
        FileUtils.unlink (Path.build_filename (gaps, "e.png"));
        wait_until (() => reads > before && win.empty.label == "e.png isn't there any more.", 5);
        wait_until (() => false, 0.5);
        check ("one deleted while it's read says that", win.canvas.empty () && win.empty.visible
               && win.empty.label == "e.png isn't there any more.", win.empty.label);

        // damaged at first (still being written), then whole
        var late = Path.build_filename (tmp, "late", "late.pdf");
        write (late, "%PDF-1.4\nnot yet\n".data);
        win.open (late);
        check ("a PDF that isn't whole yet says so", win.empty.visible
               && win.empty.label == "Couldn't read late.pdf. The file may be damaged.", win.empty.label);
        var beside_it = Path.build_filename (tmp, "late", "a.png");
        png (beside_it, 10, 10, 1, 0, 0);
        png (Path.build_filename (tmp, "late", "b.png"), 10, 10, 1, 0, 0);
        wait_until (() => false, 0.6);   // past the moment a change in the folder waits
        key (Gdk.Key.Right);
        check ("…and Right doesn't leave it for a picture beside it", win.path == late && win.where_label.label == "",
               win.path + " " + win.where_label.label);
        before = reads;
        uint8[] all = {};
        try {
            FileUtils.get_data (doc, out all);
        } catch (FileError e) {
            check ("reads its own PDF", false, e.message);
        }
        write (late, all);
        wait_until (() => reads > before && !win.empty.visible, 10);
        settle ();
        check ("…and once it is, opens as wide as the window", !win.empty.visible && win.canvas.frame.fit == View.Fit.WIDTH
               && win.canvas.frame.fitted && (win.canvas.frame.cw * win.canvas.frame.zoom
                                              - (win.canvas.frame.w - 2 * win.canvas.frame.margin)).abs () < 1,
               "%g".printf (win.canvas.frame.zoom));

        win.open (doc);
        check ("a PDF opens on page 1, as wide as the window",
               win.where_label.label == "Page 1 of 2" && win.canvas.frame.fit == View.Fit.WIDTH && win.canvas.frame.fitted
               && !win.empty.visible, "%s, %s".printf (win.where_label.label, win.empty.label));
        wait_until (() => win.canvas.pdf.drawn[0] != null, 10);
        tex = drawn ();
        cw = win.canvas.get_width ();
        var f = win.canvas.frame;   // page 1 is narrower than page 2: centred over it
        var left = (int) (f.left () + (f.cw - 595 * Load.PX_PER_POINT) * f.zoom / 2);
        var top = (int) f.top ();
        check ("its first page drawn: the red square at the top left, white paper",
               tex != null && rgba (pixel (tex, left + 10, top + 10)).has_prefix ("255,0,0")
               && rgba (pixel (tex, cw / 2, top + 300)).has_prefix ("255,255,255"),
               tex == null ? "nothing drawn" : "%s / %s".printf (rgba (pixel (tex, left + 10, top + 10)),
                                                                 rgba (pixel (tex, cw / 2, top + 300))));
        key (Gdk.Key.Page_Down);
        check ("Page Down: page 2", win.where_label.label == "Page 2 of 2", win.where_label.label);
        key (Gdk.Key.Home);
        check ("Home: page 1", win.where_label.label == "Page 1 of 2", win.where_label.label);
        key (Gdk.Key.Down);
        check ("Down scrolls", win.canvas.frame.y > 0, "%g".printf (win.canvas.frame.y));
        key (Gdk.Key.End);
        check ("End: the last page", win.where_label.label == "Page 2 of 2", win.where_label.label);

        var closed = false;
        win.close_request.connect (() => {
            closed = true;
            return false;
        });
        new_theme ();

        check ("a PDF draws in a thread of its own", wait_until (() => threads ("viewer-pdf") == 1, 5), "%d".printf (threads ("viewer-pdf")));
        before = reads;
        win.open (b2);
        wait_until (() => reads > before, 10);
        check ("…which ends when a picture takes its place", wait_until (() => threads ("viewer-pdf") == 0, 5),
               "%d".printf (threads ("viewer-pdf")));

        var took = key (Gdk.Key.Escape);
        check ("Esc closes it", closed && !win.visible && took);
    }

    int main (string[] args) {
        if (args.length != 3 || (args[2] != "core" && args[2] != "window")) {
            printerr ("usage: viewer-test TREE core|window\n");
            return 2;
        }
        tree = args[1];
        Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
        try {
            tmp = DirUtils.make_tmp ("viewer-test-XXXXXX");
        } catch (FileError e) {
            printerr ("viewer-test: %s\n", e.message);
            return 2;
        }
        fixtures ();
        Theme.load ();
        if (args[2] == "core") {
            folder_checks ();
            view_checks ();
            load_checks ();
            argument_checks ();
        } else {
            Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
            Environment.set_variable ("GTK_A11Y", "test", true);   // what a screen reader would get, kept here
            Environment.set_prgname ("rice-test");
            if (Lib.in_hyprland () && !Lib.hide_test_windows ()) {
                check ("Hyprland keeps the test windows out of sight", false,
                       "hyprctl eval didn't take the rule; no window opens on your screen");
            } else {
                var app = new Gtk.Application (null, ApplicationFlags.NON_UNIQUE);
                app.activate.connect (() => {
                    app.hold ();
                    window_checks (app);
                    if (win != null)
                        win.destroy ();
                    wait_until (() => false, 0.2);
                    app.release ();
                });
                app.run (null);
            }
        }
        FileUtils.chmod (Path.build_filename (bad, "locked.png"), 0644);
        Lib.run ({"rm", "-rf", tmp});
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
