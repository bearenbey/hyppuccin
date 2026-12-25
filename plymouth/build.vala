/* Draw the hyppuccin images from the active rice theme (bin/plymouth-build): the boot
 * splash (plymouth/rice/*.png) and the lock screen's mug
 * (hypr/lock-mug.png, the bar's mug).
 *
 * `rice apply` renders rice.script and rice.plymouth from their templates and runs
 * this when they change; `rice plymouth` runs it and prints the install commands.
 * Images are SVG drawn here and rasterised with rsvg-convert, at 1:1 pixel size. */
namespace PlymouthBuild {
    public const string HELP = """plymouth-build draws the boot splash and the lock screen's mug in the theme's colours.

  plymouth-build           draw them: plymouth/rice/*.png and hypr/lock-mug.png
  plymouth-build --help    this text

rice apply runs it when the boot splash's templates change, and rice plymouth runs it
and prints the commands that install the splash.""";

    public string HERE () {
        return Common.root () + "/plymouth";
    }

    public string OUT () {
        return HERE () + "/rice";
    }

    public const int LOGO_W = 240;   // px, the hyppuccin mark: mug + wordmark
    public const int LOGO_H = 196;
    public const int DOTS = 7;          // spinner: a wave of palette-coloured dots
    public const int DOT = 10;          // px, dot diameter
    public const int GAP = 8;           // px, and spacing
    public const int WAVE = 12;         // px, how high a dot rises at the crest
    public const int SPIN_FRAMES = 72;  // one frame per refresh (50 Hz) → one wave every ~1.4 s
    public const int ENTRY_W = 300;
    public const int ENTRY_H = 44;

    public string LOCK_MUG () {   // the lock screen's mug
        return Common.root () + "/hypr/lock-mug.png";
    }

    public const int LOCK_MUG_H = 96;                        // px, its height on the lock screen
    public const double LOCK_MUG_W = LOCK_MUG_H * 12 / 13.0;  // px, its width: hyprlock.conf.tmpl sizes it by this side

    public string BAR_MUG () {   // the bar's mug, drawn by `rice apply` from mug.svg.tmpl
        return Common.root () + "/desktop/mug.svg";
    }

    // its drawing on its 18-unit grid: x0, y0, x1, y1 (the handle's line included)
    public const double[] BAR_MUG_EXTENT = {2, 1.4, 17.75, 16.5};

    /* What went wrong drawing: rsvg-convert missing or failed, or a mug without its
     * drawing. Its message is a sentence that ends with what to do. */
    public errordomain DrawError {
        FAILED
    }

    /* A file it couldn't read, make or remove: "couldn't make ~/x (permission denied).
     * Fix that, then try again." */
    FileError file_error (string doing, string path, int number) {
        return new FileError.FAILED ("%s. Fix that, then try again.", Common.couldnt (doing, path, number));
    }

    /* A file that can't be read stops it, saying why. */
    void readable (string path) throws FileError {
        var fd = Posix.open (path, Posix.O_RDONLY);
        if (fd < 0)
            throw file_error ("read", path, Posix.errno);
        Posix.close (fd);
    }

    // The colours the pictures are drawn with: a theme without one can't be drawn
    const string[] ROLES = {"accent", "accent_hi", "border_hi", "crust", "field", "green", "magenta", "red", "teal",
                            "yellow", "yellow_hi"};

    /* The theme's colours by role ("#rrggbb", lower case), as rice's context () gives them. */
    public class Colours : Object {
        HashTable<string, string> by_role = new HashTable<string, string> (str_hash, str_equal);

        public new string get (string role) {
            return by_role[role] ?? "";
        }

        public new void set (string role, string value) {
            by_role[role] = value;
        }
    }

    // ── Numbers and names in words ──

    /* v with that many decimals and a point, whatever the locale. */
    string fixed (double v, int digits) {
        var buf = new char[double.DTOSTR_BUF_SIZE];
        return v.format (buf, "%." + digits.to_string () + "f");
    }

    /* v in as few digits as say it exactly, a whole number with .0: 120.0, 0.35. */
    string py_float (double v) {
        if (v.is_nan ())
            return "nan";
        if (v.is_infinity () != 0)
            return v > 0 ? "inf" : "-inf";
        if (v == Math.floor (v) && v.abs () < 1e16)
            return fixed (v, 1);
        var buf = new char[double.DTOSTR_BUF_SIZE];
        for (var p = 1; p <= 17; p++) {
            var s = v.format (buf, "%." + p.to_string () + "g");
            if (double.parse (s) == v)
                return s;
        }
        return v.format (buf, "%.17g");
    }

    /* A TOML value for a message, as rice's own messages write it: 'name', 4, True. */
    string py_repr_node (Json.Node n) {
        if (n.get_node_type () != Json.NodeType.VALUE)
            return n.get_node_type () == Json.NodeType.ARRAY ? "[…]" : "{…}";
        var t = n.get_value_type ();
        if (t == typeof (string))
            return Toml.py_repr (n.get_string ());
        if (t == typeof (int64))
            return n.get_int ().to_string ();
        if (t == typeof (double))
            return py_float (n.get_double ());
        if (t == typeof (bool))
            return n.get_boolean () ? "True" : "False";
        return "None";
    }

    /* A TOML value as text (rice.toml's radius: 4, or 4.5). */
    string py_str_node (Json.Node? n) {
        if (n == null || n.get_node_type () != Json.NodeType.VALUE)
            return "";
        var t = n.get_value_type ();
        if (t == typeof (string))
            return n.get_string ();
        if (t == typeof (int64))
            return n.get_int ().to_string ();
        if (t == typeof (double))
            return py_float (n.get_double ());
        if (t == typeof (bool))
            return n.get_boolean () ? "True" : "False";
        return "";
    }


    // ── The theme (rice's context (): rice.toml, then themes/NAME.toml) ──

    /* What it draws from: the theme's name, its colours, the UI font and the radius.
     * A missing or broken theme ends it with rice's words (exit 1). */
    public class Context : Object {
        public string theme;
        public Colours c = new Colours ();
        public string font_ui;
        public string radius;
    }

    int exit_status = 0;

    /* Ends it: the message on stderr, exit status 1. */
    errordomain Exit {
        NOW
    }

    void rice_exit (string message) throws Exit {
        stderr.printf ("%s\n", message);
        exit_status = 1;
        throw new Exit.NOW ("");
    }

    /* A TOML file's table (rice.toml with its defaults). One that can't be read, or
     * doesn't read, says where and what's wrong: "rice.toml, line 3: …. Fix it, then
     * try again." */
    Json.Object load_table (string path, bool lead = false) throws FileError {
        var name = path.has_prefix (Common.root () + "/") ? path.substring (Common.root ().length + 1) : path;
        try {
            return lead ? Leadfile.settings (path) : Toml.load (path).get_object ();
        } catch (GLib.Error e) {
            throw new FileError.FAILED ("%s %s, then try again.", Toml.said (e, name, path),
                                        (e is FileError.NOENT) ? "Put it back" : "Fix it");
        }
    }

    public Context context () throws Error {
        var lead_path = Common.root () + "/rice.toml";
        var lead = load_table (lead_path, true);
        var ctx = new Context ();
        ctx.theme = py_str_node (lead.get_member ("theme"));
        var themes = Common.root () + "/themes";
        var path = @"$themes/$(ctx.theme).toml";
        if (!FileUtils.test (path, FileTest.EXISTS)) {
            rice_exit ("plymouth-build: there's no theme %s. rice theme lists the %d there are.".printf (Toml.py_repr (ctx.theme),
                           Common.theme_names (themes).length));
        }
        var table = load_table (path);
        var hex = new Regex ("^#[0-9a-fA-F]{6}$");
        var name = Path.get_basename (path);
        if (table.has_member ("colors")) {
            if (table.get_member ("colors").get_node_type () != Json.NodeType.OBJECT)
                rice_exit ("plymouth-build: %s: colors = %s isn't a [colors] section. Fix it in themes/%s, then try again."
                           .printf (name, py_repr_node (table.get_member ("colors")), name));
            var colors = table.get_object_member ("colors");
            foreach (var k in colors.get_members ()) {
                var v = colors.get_member (k);
                var s = v.get_value_type () == typeof (string) ? v.get_string () : null;
                if (s == null || !hex.match (s))
                    rice_exit ("plymouth-build: %s: %s = %s isn't a #rrggbb colour. Fix it in themes/%s, then try again."
                               .printf (name, k, py_repr_node (v), name));
                ctx.c[k] = s.down ();
            }
        }
        foreach (var role in ROLES)
            if (ctx.c[role] == "")
                rice_exit ("plymouth-build: themes/%s has no %s colour. Add it, then try again.".printf (name, role));
        var variant = table.get_member ("variant");
        if (variant != null && !(variant.get_value_type () == typeof (string)
                                 && (variant.get_string () == "dark" || variant.get_string () == "light")))
            rice_exit ("plymouth-build: themes/%s.toml has variant = %s. Set it to \"dark\" or \"light\", then try again."
                       .printf (ctx.theme, py_repr_node (variant)));
        ctx.font_ui = py_str_node (lead.get_object_member ("font").get_member ("ui"));
        ctx.radius = py_str_node (lead.get_object_member ("shape").get_member ("radius"));
        return ctx;
    }

    // ── Drawing ──

    /* A w×h PNG of the SVG body, pixel for pixel. */
    public void draw (string path, int w, int h, string body) throws Error {
        var svg = @"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"$w\" height=\"$h\" viewBox=\"0 0 $w $h\">$body</svg>";
        string[] argv = {"rsvg-convert", "-w", w.to_string (), "-h", h.to_string (), "-o", path};
        Subprocess p;
        try {
            p = new Subprocess.newv (argv, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDERR_PIPE);
        } catch (Error e) {   // "rsvg-convert isn't installed. Install the librsvg package, then try again."
            throw new DrawError.FAILED ("%s", Common.not_run (e, "rsvg-convert"));
        }
        Bytes? said = null;
        try {
            p.communicate (new Bytes (svg.data), null, null, out said);
        } catch (IOError e) {   // it ended without reading it all: its exit status says why
        }
        p.wait ();
        if (p.get_if_signaled ())
            throw new DrawError.FAILED ("rsvg-convert was stopped (%s). Try again.".printf (signal_name (p.get_term_sig ())));
        var words = new ByteArray ();
        if (said != null)
            words.append (said.get_data ());
        words.append ({0});
        var why = ((string) words.data).make_valid ().strip ();
        why = Common.no_stop (why);
        if (p.get_exit_status () != 0 && why != "")
            throw new DrawError.FAILED ("rsvg-convert couldn't draw it: %s. Fix that, then try again.".printf (why));
        if (p.get_exit_status () != 0)
            throw new DrawError.FAILED ("rsvg-convert failed (exit status %d). Check that the librsvg package is "
                                        .printf (p.get_exit_status ()) + "installed whole, then try again.");
    }

    string signal_name (int sig) {
        string[] names = {"", "SIGHUP", "SIGINT", "SIGQUIT", "SIGILL", "SIGTRAP", "SIGABRT", "SIGBUS", "SIGFPE",
                          "SIGKILL", "SIGUSR1", "SIGSEGV", "SIGUSR2", "SIGPIPE", "SIGALRM", "SIGTERM"};
        return sig > 0 && sig < names.length ? names[sig] : "SIG%d".printf (sig);
    }

    /* The hyppuccin mug, centred on x = mx: three wisps of steam in palette hues
     * (y 10–62), the mug in the accent colour with a latte-art heart, and a saucer
     * (down to y 134). */
    public string mug (Colours c, double mx) {
        var steam = new StringBuilder ();
        double[] xs = {mx - 18, mx, mx + 18};
        string[] cols = {c["magenta"], c["red"], c["teal"]};
        for (var i = 0; i < 3; i++)
            steam.append (@"<path d=\"M$(py_float (xs[i])),62 c-9,-9 9,-17 0,-26 c-9,-9 9,-17 0,-26\" fill=\"none\" "
                          + @"stroke=\"$(cols[i])\" stroke-width=\"5\" stroke-linecap=\"round\"/>");
        return steam.str
            + @"<path d=\"M$(py_float (mx - 38)),70 H$(py_float (mx + 38)) V102 Q$(py_float (mx + 38)),124 $(py_float (mx + 16)),124 H$(py_float (mx - 16)) "
            + @"Q$(py_float (mx - 38)),124 $(py_float (mx - 38)),102 Z\" fill=\"$(c["accent"])\"/>"
            + @"<path d=\"M$(py_float (mx + 37)),80 h6 a12,12 0 0 1 0,24 h-6\" fill=\"none\" stroke=\"$(c["accent"])\" stroke-width=\"7\"/>"
            + @"<rect x=\"$(py_float (mx - 50))\" y=\"128\" width=\"100\" height=\"6\" rx=\"3\" fill=\"$(c["accent_hi"])\"/>"
            + @"<path transform=\"translate($(py_float (mx)),97)\" d=\"M0,9 C-14,0 -10,-11 -4,-11 C-1,-11 0,-8 0,-7 "
            + @"C0,-8 1,-11 4,-11 C10,-11 14,0 0,9 Z\" fill=\"$(c["crust"])\"/>";
    }

    /* The boot splash mark: the mug over a gradient "hyppuccin" wordmark, into dir. */
    public void logo (string dir, Colours c, string font) throws Error {
        var mx = LOGO_W / 2.0;
        var word = @"<defs><linearGradient id=\"g\" x1=\"0\" x2=\"1\" y1=\"0\" y2=\"0\">"
                   + @"<stop offset=\"0\" stop-color=\"$(c["magenta"])\"/><stop offset=\"0.5\" stop-color=\"$(c["accent"])\"/>"
                   + @"<stop offset=\"1\" stop-color=\"$(c["teal"])\"/></linearGradient></defs>"
                   + @"<text x=\"$(py_float (mx))\" y=\"182\" text-anchor=\"middle\" font-family=\"$(Markup.escape_text (font))\" font-size=\"34\" "
                   + @"font-weight=\"bold\" letter-spacing=\"1\" fill=\"url(#g)\">hyppuccin</text>";
        draw (dir + "/logo.png", LOGO_W, LOGO_H, word + mug (c, mx));
    }

    /* The lock screen's mug (hypr/hyprlock.conf.tmpl): the bar's drawing, a magenta
     * heart over an accent cup, not the boot splash's, as the lock screen isn't an
     * illustration (DESIGN.md → Exceptions). It fills the picture's width and stands on
     * its bottom edge, just above the clock. */
    public void lock_mug (string path) throws Error {
        var out_w = (int) Math.round (2 * LOCK_MUG_W);   // drawn at 2× and scaled down by hyprlock: crisp
        var out_h = 2 * LOCK_MUG_H;
        var x0 = BAR_MUG_EXTENT[0], x1 = BAR_MUG_EXTENT[2], y1 = BAR_MUG_EXTENT[3];
        var pad = 0.1;                       // grid units: room for the edges' smoothing
        var w = x1 - x0 + 2 * pad;
        var h = w * out_h / out_w;
        string text;
        readable (BAR_MUG ());
        FileUtils.get_contents (BAR_MUG (), out text);
        MatchInfo m;
        if (!new Regex ("<svg[^>]*>(.*)</svg>", RegexCompileFlags.DOTALL).match (text, 0, out m))
            throw new DrawError.FAILED ("desktop/mug.svg has no <svg> drawing. Check desktop/mug.svg.tmpl, "
                                        + "then run rice apply again.");
        var shapes = m.fetch (1);
        var body = @"<svg viewBox=\"$(fixed (x0 - pad, 3)) $(fixed (y1 + pad - h, 3)) $(fixed (w, 3)) $(fixed (h, 3))\" "
                   + @"width=\"$out_w\" height=\"$out_h\">$shapes</svg>";
        draw (path, out_w, out_h, body);
    }

    /* A row of dots in palette hues; a wave runs through them, lifting and brightening
     * each in turn. Frames loop seamlessly. */
    public void spinner (string dir, Colours c) throws Error {
        string[] hues = {c["red"], c["yellow_hi"], c["yellow"], c["green"], c["teal"], c["accent"], c["magenta"]};
        var w = DOTS * DOT + (DOTS - 1) * GAP;
        var h = DOT + WAVE + 2;
        for (var f = 0; f < SPIN_FRAMES; f++) {
            var t = 2 * Math.PI * f / SPIN_FRAMES;
            var dots = new StringBuilder ();
            for (var i = 0; i < int.min (DOTS, hues.length); i++) {
                var lift = Math.pow (double.max (0.0, Math.sin (t - i * 0.55)), 2);   // 0 at rest, 1 at the crest
                var x = DOT / 2.0 + i * (DOT + GAP);
                var y = h - 1 - DOT / 2.0 - WAVE * lift;
                dots.append (@"<circle cx=\"$(fixed (x, 2))\" cy=\"$(fixed (y, 2))\" r=\"$(py_float (DOT / 2.0))\" fill=\"$(hues[i])\" "
                             + @"fill-opacity=\"$(fixed (0.35 + 0.65 * lift, 3))\"/>");
            }
            draw (dir + "/spin-%02d.png".printf (f), w, h, dots.str);
        }
    }

    public void entry (string dir, Colours c, string radius) throws Error {
        draw (dir + "/entry.png", ENTRY_W, ENTRY_H,
              @"<rect x=\"0.5\" y=\"0.5\" width=\"$(ENTRY_W - 1)\" height=\"$(ENTRY_H - 1)\" rx=\"$radius\" "
              + @"fill=\"$(c["field"])\" stroke=\"$(c["border_hi"])\" stroke-width=\"1\"/>");
        draw (dir + "/bullet.png", 10, 10, @"<circle cx=\"5\" cy=\"5\" r=\"4\" fill=\"$(c["accent"])\"/>");
    }

    /* The *.png in a folder (hidden ones too). */
    string[] pngs (string dir) throws Error {
        string[] found = {};
        var d = Dir.open (dir);
        string? name;
        while ((name = d.read_name ()) != null)
            if (name.has_suffix (".png"))
                found += name;
        return found;
    }

    /* Draws them all in a folder of their own, then puts them in place of the old ones:
     * when drawing fails, those stay. */
    public void run () throws Error {
        var ctx = context ();
        var out_dir = OUT ();
        if (Posix.mkdir (out_dir, 0777) != 0 && !(Posix.errno == Posix.EEXIST && FileUtils.test (out_dir, FileTest.IS_DIR)))
            throw file_error ("make", out_dir, Posix.errno);
        clear_old (out_dir);
        var dir = DirUtils.mkdtemp (out_dir + "/.new-XXXXXX");
        if (dir == null)
            throw file_error ("make a folder in", out_dir, Posix.errno);
        var mug_png = dir + "/lock-mug.png";
        try {
            logo (dir, ctx.c, ctx.font_ui);
            spinner (dir, ctx.c);
            entry (dir, ctx.c, ctx.radius);
            lock_mug (mug_png);
            put (mug_png, LOCK_MUG ());
            var drawn = pngs (dir);
            foreach (var name in drawn)
                put (@"$dir/$name", @"$out_dir/$name");
            foreach (var old in pngs (out_dir))
                if (!(old in drawn) && Posix.unlink (@"$out_dir/$old") != 0)
                    throw file_error ("remove", @"$out_dir/$old", Posix.errno);
            stdout.printf ("plymouth-build: drew %d images (%s)\n", drawn.length, ctx.theme);
        } finally {
            clear (dir);
        }
    }

    /* What a run that was killed left there (rice runs one at a time, under its lock). */
    void clear_old (string out_dir) throws Error {
        string[] old = {};
        var d = Dir.open (out_dir);
        string? name;
        while ((name = d.read_name ()) != null)
            if (name.has_prefix (".new-"))
                old += name;
        foreach (var o in old)
            clear (@"$out_dir/$o");
    }

    /* The folder they were drawn in, gone, with what a failure left in it. */
    void clear (string dir) {
        try {
            foreach (var left in pngs (dir))
                Posix.unlink (@"$dir/$left");
        } catch (Error e) {
        }
        Posix.rmdir (dir);
    }

    /* A new image in its place, over the old one. */
    void put (string from, string to) throws FileError {
        if (FileUtils.rename (from, to) != 0)
            throw file_error ("write", to, Posix.errno);
    }

    int main (string[] args) {
        Posix.signal (Posix.Signal.PIPE, Posix.SIG_IGN);   // a closed pipe is an error, not the end
        if (args.length == 2 && (args[1] == "-h" || args[1] == "--help")) {   // before anything is drawn
            stdout.printf ("%s\n", HELP);
            return 0;
        }
        if (args.length > 1) {
            stderr.printf ("plymouth-build: it takes no arguments. See plymouth-build --help.\n");
            return 2;
        }
        try {
            run ();
        } catch (Exit e) {
            return exit_status;
        } catch (DrawError e) {   // rsvg-convert missing, or it failed: its sentence says what to do
            stderr.printf ("plymouth-build: couldn't draw the images: %s\n", e.message);
            return 1;
        } catch (Error e) {
            stderr.printf ("plymouth-build: %s\n", e.message);
            return 1;
        }
        return 0;
    }
}
