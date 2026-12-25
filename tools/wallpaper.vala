/* tools/wallpaper.vala — bin/wallpaper: the hyppuccin wallpapers, drawn as SVG and
 * rasterised with rsvg-convert. A scene comes out as it always has, character for
 * character: its random numbers come from tools/pyrandom.vala, where a seed always gives
 * the same ones, and a number is always written the same way (Num keeps whether it's
 * whole or a float, so 5 stays "5" and 5.0 stays "5.0"). */

namespace Wallpaper {

    const string HELP = """wallpaper draws the hyppuccin wallpaper in the active rice theme's colours.

  wallpaper [--lofi | --space | --hacker | --hacker-clean] [--theme NAME] [OUT.png [WIDTH HEIGHT]]
  wallpaper --help

Default: ~/Pictures/wallpapers/hyppuccin[-lofi|-space|-hacker[-clean]]-<theme>-4k.png at 3840x2160.
--theme NAME draws in themes/NAME.toml's colours instead of the active theme's (nothing
is switched: the desktop keeps its theme).

Default scene: a night sky over layered hills. The hyppuccin mug sits on the front hill, and
its three wisps of steam (the same hues as the boot splash) rise and spread
into ribbons across the sky. Drawn as SVG at 3840x2160 and rasterised with
rsvg-convert, so any output size stays sharp.

--lofi: a cosy desk by a rainy window at night, in the main scene's palette with
grain and a vignette: city lights and rain through the glass, a sleeping cat
and a plant on the sill, a warm desk lamp, books, a hyppuccin cassette and
the mug.

--space: a ringed planet whose rings are the steam colours, a nebula band,
a teal moon, a dense starfield and the mug floating by, trailing steam.

--hacker: digital rain and a glowing grid floor around a terminal running a
fake break-in, ACCESS GRANTED and a neofetch card with the mug as its logo.
--hacker-clean: the same scene without the terminal.""";

    const int W = 3840;           // design canvas; output is scaled from this
    const int H = 2160;
    const double CX = W / 2.0;    // a float: written 1920.0
    const int MUG_S = 5;          // mug scale (its splash geometry is ~100 px wide)
    const int SAUCER_Y = 1580;    // where the saucer rests


    // ── Numbers, as the SVG has them ──────────────────────────────────────────

    /* x in the fewest digits that read back as x, and "5.0" for a whole number. */
    string repr (double x) {
        return Common.float_repr (x);
    }

    /* x with n decimals. */
    string fixed (double x, int n) {
        return Common.fixed (x, n);
    }

    /* A whole number or a float, written "5" or "5.0": the mug's place and scale are whole
       in one scene and a float in another, and each keeps which it is. */
    struct Num {
        public double v;
        public bool real;   // a float

        public Num (double v, bool real) {
            this.v = v;
            this.real = real;
        }

        public string to_string () {
            return real ? repr (v) : ((int64) v).to_string ();
        }

        public Num plus (Num o) {
            return Num (v + o.v, real || o.real);
        }

        public Num minus (Num o) {
            return Num (v - o.v, real || o.real);
        }

        public Num times (Num o) {
            return Num (v * o.v, real || o.real);
        }
    }

    Num I (int v) {
        return Num (v, false);
    }

    Num F (double v) {
        return Num (v, true);
    }

    /* s, n times over. */
    string times_str (string s, int n) {
        var b = new StringBuilder ();
        for (int i = 0; i < n; i++)
            b.append (s);
        return b.str;
    }


    // ── The theme ───────────────────────────────────────────────────────────

    /* A theme's colours by role, "#rrggbb": c["fg"] is fg's colour. */
    class Colours : Object {
        HashTable<string, string> roles = new HashTable<string, string> (str_hash, str_equal);
        public string file = "";   // themes/NAME.toml

        public new void set (string role, string value) {
            roles[role] = value;
        }

        public new string get (string role) {
            unowned string? v = roles[role];
            if (v == null) {   // a role the theme hasn't (rice check says which it lacks)
                stderr.printf ("wallpaper: %s has no %s colour. Add it, then run this again.\n", file, role);
                Process.exit (1);
            }
            return v;
        }
    }

    /* themekit.mix, the theme maths everything shares. */
    string mix (string a, string b, double t) {
        return Themekit.mix (a, b, t);
    }


    // ── The pieces ──────────────────────────────────────────────────────────

    /* A whole wallpaper: body on the design canvas. */
    string svg (string body) {
        return @"<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"$W\" height=\"$H\" viewBox=\"0 0 $W $H\">$body</svg>";
    }

    /* A Gaussian blur filter whose region reaches pad % (vertically ypad %) past the shape. */
    string blur (string fid, int std, int pad, int ypad = -1) {
        ypad = ypad < 0 ? pad : ypad;
        return @"<filter id=\"$fid\" x=\"-$pad%\" y=\"-$ypad%\" width=\"$(100 + 2 * pad)%\" height=\"$(100 + 2 * ypad)%\">"
            + @"<feGaussianBlur stdDeviation=\"$std\"/></filter>";
    }

    /* Fine film grain over the whole canvas (also against banding in the gradients). */
    string grain (string fid, double freq, int seed, double alpha) {
        return @"<filter id=\"$fid\" x=\"0\" y=\"0\" width=\"100%\" height=\"100%\"><feTurbulence type=\"fractalNoise\" "
            + @"baseFrequency=\"$(repr (freq))\" numOctaves=\"2\" seed=\"$seed\"/><feColorMatrix type=\"saturate\" values=\"0\"/>"
            + @"<feComponentTransfer><feFuncA type=\"table\" tableValues=\"0 $(repr (alpha))\"/></feComponentTransfer></filter>";
    }

    /* Darker corners: the theme's shadow from `start` (0 = middle) out to the edges. */
    string vignette (string vid, Colours c, double start, double alpha) {
        return @"<radialGradient id=\"$vid\" cx=\"0.5\" cy=\"0.5\" r=\"0.75\">"
            + @"<stop offset=\"$(repr (start))\" stop-color=\"$(c["shadow"])\" stop-opacity=\"0\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(c["shadow"])\" stop-opacity=\"$(repr (alpha))\"/></radialGradient>";
    }

    /* Where the steam leaves a mug(c, x, y, s): y 62 of its 134-unit drawing, just above
       the rim (72 units up from the saucer's foot). */
    Num steam_y (Num y, Num s) {
        return y.minus (I (134).times (s)).plus (I (62).times (s));
    }

    /* Small steam: one wisp per colour, gap apart around x, rising from y in `turns`
       S-curves of curve = (sideways, up) units. */
    string wisps (int x, Num y, string[] cols, int gap, int[] curve, int turns, int width) {
        int a = curve[0], b = curve[1];
        string[] one = {};
        for (int i = 0; i < turns; i++)
            one += @"c-$a,-$a $a,-$b 0,-$(a + b)";
        string rise = string.joinv (" ", one);
        int[] dxs = { -gap, 0, gap };
        var out = new StringBuilder ();
        for (int i = 0; i < 3; i++)
            out.append (@"<path d=\"M$(x + dxs[i]),$y $rise\" fill=\"none\" stroke=\"$(cols[i])\" stroke-width=\"$width\" "
                        + "stroke-linecap=\"round\"/>");
        return out.str;
    }

    /* Closed path for one hill layer: a gentle bowl (rising at the edges by
       `bow`) plus a few sines, filled down to the bottom edge. waves: (frequency,
       amplitude) pairs, one after the other. */
    string hill (int y0, int amp, double[] waves, int bow, int seed) {
        var rnd = new Pyrandom.Random (seed);
        int n = waves.length / 2;
        double[] phases = new double[n];
        for (int k = 0; k < n; k++)
            phases[k] = rnd.uniform (0, 2 * Math.PI);
        string[] pts = {};
        for (int i = 0; i < 97; i++) {
            double x = (double) (W * i) / 96;
            double u = (x - CX) / CX;
            double sines = 0;
            for (int k = 0; k < n; k++)
                sines += waves[2 * k + 1] * amp * Math.sin (waves[2 * k] * Math.PI * u + phases[k]);
            double y = y0 - bow * u * u + sines;
            pts += fixed (x, 1) + "," + fixed (y, 1);
        }
        return @"M0,$H L" + string.joinv (" L", pts) + @" L$W,$H Z";
    }

    string stars (Colours c, int n, int seed) {
        var rnd = new Pyrandom.Random (seed);
        var out = new StringBuilder ();
        for (int i = 0; i < n; i++) {
            double x = rnd.uniform (0, W);
            double y = H * Math.pow (rnd.random (), 1.6) * 0.72;          // denser near the top
            string r = rnd.choice ({ "1.6", "1.8", "2.2", "2.6", "3.2", "4.2" });
            string col = rnd.choice ({ c["fg"], c["fg"], c["subtle"], c["accent_hi"], c["magenta_hi"], c["teal"] });
            out.append (@"<circle cx=\"$(fixed (x, 0))\" cy=\"$(fixed (y, 0))\" r=\"$r\" fill=\"$col\" "
                        + @"opacity=\"$(fixed (rnd.uniform (0.25, 0.85), 2))\"/>");
        }
        // a few bright ones with a soft halo
        for (int i = 0; i < 14; i++) {
            double x = rnd.uniform (150, W - 150), y = rnd.uniform (120, 1100);
            string col = rnd.choice ({ c["yellow"], c["accent_hi"], c["magenta_hi"], c["teal"], c["fg"] });
            out.append (@"<circle cx=\"$(fixed (x, 0))\" cy=\"$(fixed (y, 0))\" r=\"18\" fill=\"$col\" opacity=\"0.18\" filter=\"url(#soft)\"/>"
                        + @"<circle cx=\"$(fixed (x, 0))\" cy=\"$(fixed (y, 0))\" r=\"4.5\" fill=\"$col\"/>");
        }
        return out.str;
    }

    /* The splash mug (plymouth/build.vala) without its small steam, scaled by s,
       centred on x with the saucer resting on y. Its defaults: x = CX (a
       float), y = SAUCER_Y, s = MUG_S. */
    string mug (Colours c, Num x = F (CX), Num y = I (SAUCER_Y), Num s = I (MUG_S)) {
        string body = c["accent"], saucer = c["accent_hi"];
        return @"<g transform=\"translate($x,$(y.minus (I (134).times (s)))) scale($s)\">"
            + @"<path d=\"M-38,70 H38 V102 Q38,124 16,124 H-16 Q-38,124 -38,102 Z\" fill=\"$body\"/>"
            + @"<path d=\"M37,80 h6 a12,12 0 0 1 0,24 h-6\" fill=\"none\" stroke=\"$body\" stroke-width=\"7\"/>"
            + @"<rect x=\"-50\" y=\"128\" width=\"100\" height=\"6\" rx=\"3\" fill=\"$saucer\"/>"
            + "<path transform=\"translate(0,97)\" d=\"M0,9 C-14,0 -10,-11 -4,-11 C-1,-11 0,-8 0,-7 "
            + @"C0,-8 1,-11 4,-11 C10,-11 14,0 0,9 Z\" fill=\"$(c["crust"])\"/></g>";
    }

    /* Three wisps leave the cup as the splash's little S-curves, then widen
       into ribbons that sweep left, up and right across the sky. */
    string steam (Colours c) {
        int top = (int) steam_y (I (SAUCER_Y), I (MUG_S)).v - 20;     // just above the rim
        int d = 18 * MUG_S;
        string[] cols = { c["magenta"], c["red"], c["teal"] };
        string[] paths = {
            @"M$(repr (CX-d)),$top c-45,-45 45,-85 0,-130 c-45,-45 45,-85 0,-130 "
            + @"S$(repr (CX-260)),$(top-420) $(repr (CX-700)),$(top-480) S$(repr (CX-1500)),$(top-470) $(repr (CX-2050)),$(top-760)",
            @"M$(repr (CX)),$top c-45,-45 45,-85 0,-130 c-45,-45 45,-85 0,-130 "
            + @"S$(repr (CX+40)),$(top-560) $(repr (CX-60)),$(top-760) S$(repr (CX+150)),$(top-1000) $(repr (CX+700)),$(top-1040)",
            @"M$(repr (CX+d)),$top c-45,-45 45,-85 0,-130 c-45,-45 45,-85 0,-130 "
            + @"S$(repr (CX+300)),$(top-400) $(repr (CX+760)),$(top-440) S$(repr (CX+1550)),$(top-560) $(repr (CX+2050)),$(top-820)",
        };
        var glow = new StringBuilder ();
        var line = new StringBuilder ();
        for (int i = 0; i < 3; i++) {
            glow.append (@"<path d=\"$(paths[i])\" fill=\"none\" stroke=\"$(cols[i])\" stroke-width=\"110\" "
                         + "stroke-linecap=\"round\" opacity=\"0.22\" filter=\"url(#glow)\"/>");
            line.append (@"<path d=\"$(paths[i])\" fill=\"none\" stroke=\"$(cols[i])\" stroke-width=\"26\" "
                         + "stroke-linecap=\"round\"/>");
        }
        return @"<g mask=\"url(#fade)\">$(glow.str)$(line.str)</g>";
    }

    string wallpaper (Colours c, string font) {
        string sky_top = c["crust"], sky_bot = mix (c["base"], c["selection"], 0.35);
        // back → front: (y at centre, colour, waviness, bowl, seed)
        int[] ys = { 1330, 1450, 1570 };
        string[] layer_cols = { mix (c["selection"], c["magenta"], 0.18), mix (c["accent_dim"], c["selection"], 0.35),
                                mix (c["header"], c["accent_dim"], 0.45) };
        int[] amps = { 70, 60, 45 };
        int[] bows = { 160, 120, 90 };
        var hills = new StringBuilder ();
        for (int i = 0; i < 3; i++)
            hills.append (@"<path d=\"$(hill (ys[i], amps[i], { 1.3, 1, 2.7, 0.5, 5.1, 0.25 }, bows[i], i + 1))\" fill=\"$(layer_cols[i])\"/>");
        string front = @"<path d=\"$(hill (SAUCER_Y + 2, 0, {}, -300, 0))\" fill=\"$(c["field"])\"/>";
        string fronter = @"<path d=\"$(hill (1960, 30, { 1.7, 1, 3.3, 0.4 }, 260, 7))\" fill=\"$(c["crust"])\"/>";
        string word = @"<text x=\"$(repr (CX))\" y=\"$(SAUCER_Y + 230)\" text-anchor=\"middle\" font-family=\"$font\" "
            + "font-size=\"120\" font-weight=\"bold\" letter-spacing=\"6\" fill=\"url(#word)\">hyppuccin</text>";
        string defs = "<linearGradient id=\"sky\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
            + @"<stop offset=\"0\" stop-color=\"$sky_top\"/><stop offset=\"0.75\" stop-color=\"$sky_bot\"/></linearGradient>"
            + @"<radialGradient id=\"halo\" cx=\"$(repr (CX))\" cy=\"$(SAUCER_Y - 300)\" r=\"1500\" gradientUnits=\"userSpaceOnUse\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["accent"])\" stop-opacity=\"0.16\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(c["accent"])\" stop-opacity=\"0\"/></radialGradient>"
            + @"<linearGradient id=\"word\" x1=\"0\" x2=\"1\"><stop offset=\"0\" stop-color=\"$(c["magenta"])\"/>"
            + @"<stop offset=\"0.5\" stop-color=\"$(c["accent"])\"/><stop offset=\"1\" stop-color=\"$(c["teal"])\"/></linearGradient>"
            // ribbons fade out towards the screen edges and the bar
            + @"<radialGradient id=\"fadeg\" cx=\"$(repr (CX))\" cy=\"$(SAUCER_Y - 400)\" r=\"2100\" gradientUnits=\"userSpaceOnUse\">"
            + "<stop offset=\"0.35\" stop-color=\"#fff\"/><stop offset=\"1\" stop-color=\"#fff\" stop-opacity=\"0.05\"/></radialGradient>"
            + @"<mask id=\"fade\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"$W\" height=\"$H\">"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#fadeg)\"/></mask>"
            + blur ("glow", 40, 20) + blur ("soft", 8, 200)
            + grain ("grain", 0.9, 4, 0.05);
        string body = @"<defs>$defs</defs>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#sky)\"/>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#halo)\"/>"
            + stars (c, 420, 11) + hills.str + steam (c) + front + mug (c) + fronter + word
            + @"<rect width=\"$W\" height=\"$H\" filter=\"url(#grain)\"/>";
        return svg (body);
    }


    // ── lo-fi room ─────────────────────────────────────────────────────────────
    const int WIN_X0 = 1560;   // window frame: x0, y0, x1, y1
    const int WIN_Y0 = 220;
    const int WIN_X1 = 3480;
    const int WIN_Y1 = 1480;
    const int DESK_Y = 1720;   // desk top

    /* A hue of the lo-fi room, a little towards the background (t): near full strength, like
       the main scene. */
    string m (Colours c, string col, double t = 0.38) {
        return mix (col, c["base"], t * 0.25);
    }

    string lofi_room (Colours c, string font) {
        var rnd = new Pyrandom.Random (23);
        int x0 = WIN_X0, y0 = WIN_Y0, x1 = WIN_X1, y1 = WIN_Y1;
        int fw = 40;                                       // frame width
        int ix0 = x0 + fw, iy0 = y0 + fw, ix1 = x1 - fw, iy1 = y1 - fw;
        string frame = mix (c["header"], c["accent_dim"], 0.45);     // the main scene's hill colours
        string warm = c["accent_hi"];                      // room light: the main scene's blue halo, not a yellow cast

        // ── through the window: sky, moon, two skylines, rain ──
        var view = new StringBuilder ();
        view.append (@"<rect x=\"$ix0\" y=\"$iy0\" width=\"$(ix1-ix0)\" height=\"$(iy1-iy0)\" fill=\"url(#lsky)\"/>");
        for (int i = 0; i < 40; i++) {
            string cx = fixed (rnd.uniform (ix0, ix1), 0);
            string cy = fixed (rnd.uniform (iy0, iy0 + 600), 0);
            string r = rnd.choice ({ "2", "2.5", "3" });
            view.append (@"<circle cx=\"$cx\" cy=\"$cy\" "
                         + @"r=\"$r\" fill=\"$(c["fg"])\" opacity=\"$(fixed (rnd.uniform (0.2, 0.6), 2))\"/>");
        }
        view.append (@"<circle cx=\"3060\" cy=\"560\" r=\"300\" fill=\"$(m (c, c["yellow"]))\" opacity=\"0.12\" filter=\"url(#lblur)\"/>"
                     + @"<circle cx=\"3060\" cy=\"560\" r=\"115\" fill=\"$(m (c, c["yellow"], 0.15))\"/>"
                     + @"<circle cx=\"3010\" cy=\"530\" r=\"22\" fill=\"$(m (c, c["yellow"], 0.3))\"/>"
                     + @"<circle cx=\"3100\" cy=\"600\" r=\"14\" fill=\"$(m (c, c["yellow"], 0.3))\"/>");
        bool[] fars = { true, false };
        string[] colours = { mix (c["accent_dim"], c["selection"], 0.35), c["field"] };
        int[] hmins = { 380, 180 }, hmaxs = { 720, 470 };
        double[] lits = { 0.12, 0.28 };
        for (int s = 0; s < 2; s++) {
            bool far = fars[s];
            string colour = colours[s];
            double x = ix0 - rnd.uniform (0, 80);
            while (x < ix1) {
                double bw = rnd.uniform (110, 260), bh = rnd.uniform (hmins[s], hmaxs[s]);
                double top = iy1 - bh;
                view.append (@"<rect x=\"$(fixed (x, 0))\" y=\"$(fixed (top, 0))\" width=\"$(fixed (bw, 0))\" height=\"$(fixed (bh, 0))\" fill=\"$colour\"/>");
                if (!far && rnd.random () < 0.3)      // rooftop antenna
                    view.append (@"<rect x=\"$(fixed (x + bw*0.6, 0))\" y=\"$(fixed (top-70, 0))\" width=\"6\" height=\"70\" fill=\"$colour\"/>");
                for (int wy = (int) top + 30; wy < iy1 - 20; wy += far ? 46 : 52) {
                    for (int wx = (int) x + 22; wx < (int) (x + bw) - 26; wx += far ? 36 : 44) {
                        if (rnd.random () < lits[s]) {
                            string col = rnd.choice ({ m (c, c["yellow"], 0.3), m (c, c["yellow_hi"], 0.3),
                                                       m (c, c["yellow"], 0.45), m (c, c["teal"], 0.5) });
                            view.append (@"<rect x=\"$wx\" y=\"$wy\" width=\"$(far ? 14 : 18)\" "
                                         + @"height=\"$(far ? 20 : 26)\" fill=\"$col\" opacity=\"0.85\"/>");
                        }
                    }
                }
                x += bw + rnd.uniform (-10, 30);
            }
        }
        for (int i = 0; i < 260; i++) {                    // rain
            double x = rnd.uniform (ix0, ix1 + 120), y = rnd.uniform (iy0 - 100, iy1), ln = rnd.uniform (50, 120);
            view.append (@"<line x1=\"$(fixed (x, 0))\" y1=\"$(fixed (y, 0))\" x2=\"$(fixed (x - ln*0.2, 0))\" y2=\"$(fixed (y + ln, 0))\" "
                         + @"stroke=\"$(c["subtle"])\" stroke-width=\"3\" stroke-linecap=\"round\" "
                         + @"opacity=\"$(fixed (rnd.uniform (0.08, 0.22), 2))\"/>");
        }
        view.append (@"<path d=\"M$ix0,$(iy1-300) L$(ix0+700),$iy0 L$(ix0+900),$iy0 L$(ix0+200),$(iy1-300) Z\" "
                     + @"fill=\"$(c["white"])\" opacity=\"0.035\"/>");    // glass sheen
        string window = @"<rect x=\"$x0\" y=\"$y0\" width=\"$(x1-x0)\" height=\"$(y1-y0)\" rx=\"6\" fill=\"$frame\"/>"
            + @"<g clip-path=\"url(#lwin)\">$(view.str)</g>"
            + @"<rect x=\"$(repr ((x0+x1)/2.0 - 14))\" y=\"$iy0\" width=\"28\" height=\"$(iy1-iy0)\" fill=\"$frame\"/>"
            + @"<rect x=\"$ix0\" y=\"$(repr ((y0+y1)/2.0 - 14))\" width=\"$(ix1-ix0)\" height=\"28\" fill=\"$frame\"/>"
            // sill + its shadow on the wall
            + @"<rect x=\"$(x0-70)\" y=\"$(y1+30)\" width=\"$(x1-x0+140)\" height=\"24\" fill=\"$(c["crust"])\" opacity=\"0.35\"/>"
            + @"<rect x=\"$(x0-70)\" y=\"$(y1-6)\" width=\"$(x1-x0+140)\" height=\"40\" rx=\"4\" fill=\"$(mix (frame, c["fg"], 0.08))\"/>";

        int sill = y1 - 6;
        // ── on the sill: a plant and a sleeping cat ──
        string pot = m (c, c["red_dark"], 0.45);
        int[] angles = { -55, -25, 0, 25, 55, -80, 80 };
        string[] leaf_cols = { m (c, c["green"], 0.55), m (c, c["green"], 0.45), m (c, c["green"], 0.4),
                               m (c, c["green"], 0.5), m (c, c["green"], 0.6), m (c, c["teal"], 0.6), m (c, c["teal"], 0.6) };
        var leaves = new StringBuilder ();
        for (int i = 0; i < angles.length; i++)
            leaves.append (@"<ellipse cx=\"0\" cy=\"-95\" rx=\"34\" ry=\"100\" fill=\"$(leaf_cols[i])\" transform=\"translate(1760,$(sill-120)) rotate($(angles[i]))\"/>");
        string plant = leaves.str + @"<path d=\"M1680,$(sill-140) H1840 L1820,$sill H1700 Z\" fill=\"$pot\"/>"
            + @"<rect x=\"1670\" y=\"$(sill-150)\" width=\"180\" height=\"28\" rx=\"4\" fill=\"$(mix (pot, c["fg"], 0.1))\"/>";
        int cx = 3130, cy = sill;
        string fur = mix (c["surface"], c["base"], 0.2);          // lighter than the skyline behind it
        string cat = @"<g fill=\"$fur\" stroke=\"$(mix (fur, c["fg"], 0.25))\" stroke-width=\"3\">"
            + @"<ellipse cx=\"$cx\" cy=\"$(cy-62)\" rx=\"170\" ry=\"70\"/>"
            + @"<circle cx=\"$(cx-150)\" cy=\"$(cy-78)\" r=\"58\"/>"
            + @"<path d=\"M$(cx-200),$(cy-110) l-6,-62 l46,36 Z M$(cx-128),$(cy-122) l18,-58 l22,62 Z\"/>"
            + @"<path d=\"M$(cx+150),$(cy-30) c60,10 80,-20 70,-60\" fill=\"none\" stroke=\"$fur\" "
            + "stroke-width=\"30\" stroke-linecap=\"round\"/></g>"
            + @"<path d=\"M$(cx-180),$(cy-82) q12,8 24,0 M$(cx-140),$(cy-82) q12,8 24,0\" fill=\"none\" "
            + @"stroke=\"$(c["crust"])\" stroke-width=\"5\" stroke-linecap=\"round\" opacity=\"0.8\"/>";

        // ── desk lamp on the left, its warm light on wall and desk ──
        string lamp_col = c["accent_hi"];
        string lamp = @"<g stroke=\"$lamp_col\" stroke-width=\"22\" stroke-linecap=\"round\" fill=\"none\">"
            + @"<path d=\"M520,$(DESK_Y-20) L700,1180 L1020,1000\"/></g>"
            + @"<ellipse cx=\"520\" cy=\"$(DESK_Y-14)\" rx=\"130\" ry=\"26\" fill=\"$lamp_col\"/>"
            + @"<circle cx=\"700\" cy=\"1180\" r=\"22\" fill=\"$(mix (lamp_col, c["fg"], 0.2))\"/>"
            + @"<path d=\"M940,930 L1130,1020 L1080,1180 L800,1050 Z\" fill=\"$lamp_col\"/>"
            + @"<ellipse cx=\"940\" cy=\"1115\" rx=\"150\" ry=\"40\" transform=\"rotate(25 940 1115)\" fill=\"$(m (c, c["yellow"], 0.1))\"/>";

        // ── desk and what's on it ──
        string desk = mix (c["header"], c["accent_dim"], 0.3);
        var books = new StringBuilder ();
        int by = DESK_Y;
        int[] bws = { 620, 560, 590, 520 }, bhs = { 70, 60, 80, 55 }, dxs = { 0, 30, 10, 50 };
        string[] book_cols = { m (c, c["magenta"], 0.5), m (c, c["teal"], 0.5), m (c, c["accent"], 0.5), m (c, c["red"], 0.5) };
        for (int i = 0; i < 4; i++) {
            int bw = bws[i], bh = bhs[i], dx = dxs[i];
            by -= bh;
            books.append (@"<rect x=\"$(2050+dx)\" y=\"$by\" width=\"$bw\" height=\"$bh\" rx=\"6\" fill=\"$(book_cols[i])\"/>"
                          + @"<rect x=\"$(2050+dx+bw-30)\" y=\"$(by+10)\" width=\"22\" height=\"$(bh-20)\" fill=\"$(mix (c["fg"], c["base"], 0.3))\"/>"
                          + @"<rect x=\"$(2050+dx+40)\" y=\"$(repr (by + bh/2.0 - 4))\" width=\"$(fixed (bw*0.35, 0))\" height=\"8\" rx=\"4\" fill=\"$(c["crust"])\" opacity=\"0.25\"/>");
        }
        // cassette lying on the book stack
        int tx = 2160, ty = by - 40;
        string cassette = @"<g transform=\"translate($tx,$(ty-210)) rotate(-4)\">"
            + @"<rect width=\"400\" height=\"250\" rx=\"18\" fill=\"$(m (c, c["header"], 0.0))\" stroke=\"$(c["border_hi"])\" stroke-width=\"4\"/>"
            + @"<rect x=\"28\" y=\"24\" width=\"344\" height=\"150\" rx=\"10\" fill=\"$(m (c, c["yellow_hi"], 0.45))\"/>"
            + @"<rect x=\"28\" y=\"24\" width=\"344\" height=\"40\" rx=\"10\" fill=\"$(m (c, c["magenta"], 0.45))\"/>"
            + @"<text x=\"200\" y=\"54\" text-anchor=\"middle\" font-family=\"$font\" font-size=\"28\" "
            + @"font-weight=\"bold\" fill=\"$(c["crust"])\">hyppuccin · side a</text>"
            + @"<rect x=\"90\" y=\"88\" width=\"220\" height=\"64\" rx=\"32\" fill=\"$(c["crust"])\"/>"
            + @"<circle cx=\"132\" cy=\"120\" r=\"22\" fill=\"$(m (c, c["fg"], 0.3))\"/><circle cx=\"268\" cy=\"120\" r=\"22\" fill=\"$(m (c, c["fg"], 0.3))\"/>"
            + @"<circle cx=\"132\" cy=\"120\" r=\"8\" fill=\"$(c["crust"])\"/><circle cx=\"268\" cy=\"120\" r=\"8\" fill=\"$(c["crust"])\"/>"
            + @"<path d=\"M80,250 L100,200 H300 L320,250\" fill=\"$(mix (c["header"], c["crust"], 0.3))\"/></g>";
        int mug_x = 1350;
        string mug_steam = wisps (mug_x, steam_y (I (DESK_Y), F (3.2)).minus (I (14)),
                                  { m (c, c["magenta"], 0.3), m (c, c["red"], 0.3), m (c, c["teal"], 0.3) },
                                  58, { 28, 54 }, 3, 13);
        string deskbits = @"<ellipse cx=\"$mug_x\" cy=\"$(DESK_Y+4)\" rx=\"190\" ry=\"20\" fill=\"$(c["crust"])\" opacity=\"0.35\"/>"
            + mug_steam + mug (c, I (mug_x), I (DESK_Y), F (3.2)) + books.str + cassette;
        string desk_svg = @"<rect x=\"0\" y=\"$DESK_Y\" width=\"$W\" height=\"$(H-DESK_Y)\" fill=\"$desk\"/>"
            + @"<rect x=\"0\" y=\"$DESK_Y\" width=\"$W\" height=\"14\" fill=\"$(mix (desk, c["fg"], 0.1))\"/>"
            + @"<rect x=\"0\" y=\"$(DESK_Y+120)\" width=\"$W\" height=\"$(H-DESK_Y)\" fill=\"$(c["field"])\"/>"
            + @"<ellipse cx=\"1150\" cy=\"$(DESK_Y+40)\" rx=\"900\" ry=\"110\" fill=\"$warm\" opacity=\"0.16\" filter=\"url(#lblur)\"/>";

        string defs = "<linearGradient id=\"lsky\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
            + @"<stop offset=\"0\" stop-color=\"$(mix (c["crust"], c["accent_dim"], 0.35))\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(mix (c["selection"], c["magenta"], 0.18))\"/></linearGradient>"
            // the room: the main scene's sky gradient, with its blue halo
            + "<linearGradient id=\"lwall\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["crust"])\"/><stop offset=\"0.8\" stop-color=\"$(mix (c["base"], c["selection"], 0.35))\"/></linearGradient>"
            + "<radialGradient id=\"lhalo\" cx=\"2520\" cy=\"850\" r=\"1700\" gradientUnits=\"userSpaceOnUse\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["accent"])\" stop-opacity=\"0.14\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(c["accent"])\" stop-opacity=\"0\"/></radialGradient>"
            + @"<clipPath id=\"lwin\"><rect x=\"$ix0\" y=\"$iy0\" width=\"$(ix1-ix0)\" height=\"$(iy1-iy0)\"/></clipPath>"
            + "<radialGradient id=\"lamp\" cx=\"1000\" cy=\"1150\" r=\"1700\" gradientUnits=\"userSpaceOnUse\">"
            + @"<stop offset=\"0\" stop-color=\"$warm\" stop-opacity=\"0.10\"/>"
            + @"<stop offset=\"1\" stop-color=\"$warm\" stop-opacity=\"0\"/></radialGradient>"
            + vignette ("vig", c, 0.55, 0.5) + blur ("lblur", 50, 50) + grain ("lgrain", 0.75, 9, 0.08);
        string body = @"<defs>$defs</defs>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#lwall)\"/>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#lhalo)\"/>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#lamp)\"/>"
            + window + plant + cat + desk_svg + lamp + deskbits
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#vig)\"/>"
            + @"<rect width=\"$W\" height=\"$H\" filter=\"url(#lgrain)\"/>";
        return svg (body);
    }


    // ── space ──────────────────────────────────────────────────────────────────
    const int PLANET_X = 2980;     // cx, cy, r — bottom right, partly off screen
    const int PLANET_Y = 1760;
    const int PLANET_R = 640;
    const int RING_TILT = -14;     // degrees

    /* A four-pointed star with a soft halo. */
    string sparkle (int x, int y, int r, string col) {
        double k = r * 0.18;
        return @"<circle cx=\"$x\" cy=\"$y\" r=\"$(repr (r*1.4))\" fill=\"$col\" opacity=\"0.25\" filter=\"url(#ssoft)\"/>"
            + @"<path d=\"M$x,$(y-r) Q$(repr (x+k)),$(repr (y-k)) $(x+r),$y Q$(repr (x+k)),$(repr (y+k)) $x,$(y+r) "
            + @"Q$(repr (x-k)),$(repr (y+k)) $(x-r),$y Q$(repr (x-k)),$(repr (y-k)) $x,$(y-r) Z\" fill=\"$col\"/>";
    }

    string space_scene (Colours c, string font) {
        var rnd = new Pyrandom.Random (42);
        int px = PLANET_X, py = PLANET_Y, pr = PLANET_R;

        // nebula: palette gradient shown through fractal noise, inside a soft diagonal band
        string nebula = @"<rect width=\"$W\" height=\"$H\" fill=\"url(#neb1)\" filter=\"url(#clouds1)\" "
            + "mask=\"url(#band)\" opacity=\"0.75\"/>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#neb2)\" filter=\"url(#clouds2)\" "
            + "mask=\"url(#band)\" opacity=\"0.55\"/>";

        var stars = new StringBuilder ();
        for (int i = 0; i < 1100; i++) {
            double x = rnd.uniform (0, W), y = rnd.uniform (0, H);
            string r = rnd.choice ({ "1.4", "1.6", "1.8", "2.2", "2.6", "3.2" });
            string col = rnd.choice ({ c["fg"], c["fg"], c["fg"], c["subtle"], c["accent_hi"], c["magenta_hi"], c["teal"] });
            stars.append (@"<circle cx=\"$(fixed (x, 0))\" cy=\"$(fixed (y, 0))\" r=\"$r\" fill=\"$col\" "
                          + @"opacity=\"$(fixed (rnd.uniform (0.2, 0.9), 2))\"/>");
        }
        stars.append (sparkle (620, 980, 26, c["accent_hi"]) + sparkle (1500, 430, 18, c["fg"])
                      + sparkle (2300, 1020, 22, c["teal"]) + sparkle (3420, 560, 30, c["magenta_hi"])
                      + sparkle (1050, 1750, 20, c["yellow"]) + sparkle (2650, 300, 14, c["fg"])
                      + sparkle (300, 520, 14, c["teal"]) + sparkle (1880, 1500, 16, c["magenta_hi"]));

        // shooting star
        string comet = "<line x1=\"2050\" y1=\"200\" x2=\"2750\" y2=\"460\" stroke=\"url(#comet)\" stroke-width=\"5\" "
            + @"stroke-linecap=\"round\"/><circle cx=\"2750\" cy=\"460\" r=\"6\" fill=\"$(c["white"])\"/>";

        // small moon, upper left
        string moon = @"<circle cx=\"760\" cy=\"640\" r=\"190\" fill=\"$(c["teal"])\" opacity=\"0.18\" filter=\"url(#sglow)\"/>"
            + "<circle cx=\"760\" cy=\"640\" r=\"120\" fill=\"url(#moon)\"/>"
            + @"<circle cx=\"720\" cy=\"600\" r=\"22\" fill=\"$(c["crust"])\" opacity=\"0.18\"/>"
            + @"<circle cx=\"800\" cy=\"680\" r=\"14\" fill=\"$(c["crust"])\" opacity=\"0.18\"/>"
            + @"<circle cx=\"790\" cy=\"590\" r=\"9\" fill=\"$(c["crust"])\" opacity=\"0.18\"/>";

        // ringed planet: rings behind, planet, then the near half of the rings on top
        double[] ring_k = { 1.55, 1.68, 1.82, 1.93, 2.02, 2.12 };
        string[] ring_cols = { c["teal"], c["accent"], c["magenta"], c["red"], c["accent_hi"], c["magenta_hi"] };
        int[] ring_w = { 26, 46, 34, 16, 8, 5 };
        double[] ring_op = { 0.75, 0.85, 0.85, 0.8, 0.6, 0.4 };
        var rings_b = new StringBuilder ();
        for (int i = 0; i < 6; i++)
            rings_b.append (@"<ellipse cx=\"0\" cy=\"0\" rx=\"$(fixed (pr*ring_k[i], 0))\" ry=\"$(fixed (pr*ring_k[i]*0.2, 0))\" fill=\"none\" "
                            + @"stroke=\"$(ring_cols[i])\" stroke-width=\"$(ring_w[i])\" opacity=\"$(repr (ring_op[i]))\"/>");
        string rings = rings_b.str;
        int[] band_dy = { -330, -170, 40, 180, 380 }, band_h = { 40, 70, 30, 90, 50 };
        string[] band_cols = { c["magenta"], c["teal"], c["accent_hi"], c["magenta"], c["teal"] };
        double[] band_op = { 0.18, 0.12, 0.15, 0.12, 0.10 };
        var bands = new StringBuilder ();
        for (int i = 0; i < 5; i++)
            bands.append (@"<ellipse cx=\"0\" cy=\"$(band_dy[i])\" rx=\"$(fixed (pr*1.1, 0))\" ry=\"$(band_h[i])\" fill=\"$(band_cols[i])\" opacity=\"$(repr (band_op[i]))\"/>");
        string planet = @"<circle cx=\"0\" cy=\"0\" r=\"$(pr+60)\" fill=\"$(c["accent"])\" opacity=\"0.30\" filter=\"url(#sglow)\"/>"
            + @"<circle cx=\"0\" cy=\"0\" r=\"$pr\" fill=\"url(#planet)\"/>"
            + @"<g clip-path=\"url(#pclip)\">$(bands.str)"
            + @"<circle cx=\"0\" cy=\"0\" r=\"$pr\" fill=\"url(#pshade)\"/></g>";
        string saturn = @"<g transform=\"translate($px,$py) rotate($RING_TILT)\">"
            + @"$rings$planet<g clip-path=\"url(#front)\">$rings</g></g>";

        // the mug, floating and tilted, steam trailing off
        int mx = 1320, my = 1330;
        string mug_steam = wisps (0, I (0), { c["magenta"], c["red"], c["teal"] }, 56, { 28, 54 }, 3, 12);
        string floating = @"<g transform=\"translate($mx,$my) rotate(-16)\">"
            + @"<circle cx=\"0\" cy=\"-60\" r=\"330\" fill=\"$(c["accent"])\" opacity=\"0.12\" filter=\"url(#sglow)\"/>"
            + @"$mug_steam$(mug (c, I (0), I (220), F (3.1)))</g>";

        string[] fids = { "clouds1", "clouds2" };
        double[] freqs = { 0.0011, 0.0024 }, gains = { 2.2, 2.6 }, biases = { -0.85, -1.15 };
        int[] seeds = { 3, 8 };
        var clouds = new StringBuilder ();
        for (int i = 0; i < 2; i++)
            clouds.append (@"<filter id=\"$(fids[i])\" x=\"0\" y=\"0\" width=\"100%\" height=\"100%\" color-interpolation-filters=\"sRGB\">"
                           + @"<feTurbulence type=\"fractalNoise\" baseFrequency=\"$(repr (freqs[i]))\" numOctaves=\"5\" seed=\"$(seeds[i])\" result=\"n\"/>"
                           + @"<feColorMatrix in=\"n\" type=\"matrix\" values=\"0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  $(repr (gains[i])) 0 0 0 $(repr (biases[i]))\" result=\"a\"/>"
                           + "<feComposite in=\"SourceGraphic\" in2=\"a\" operator=\"in\"/></filter>");
        string defs = "<radialGradient id=\"space\" cx=\"0.35\" cy=\"0.45\" r=\"0.85\">"
            + @"<stop offset=\"0\" stop-color=\"$(mix (c["base"], c["selection"], 0.25))\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(c["crust"])\"/></radialGradient>"
            + "<linearGradient id=\"neb1\" x1=\"0\" y1=\"1\" x2=\"1\" y2=\"0\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["magenta"])\"/><stop offset=\"0.35\" stop-color=\"$(c["red"])\"/>"
            + @"<stop offset=\"0.65\" stop-color=\"$(c["accent"])\"/><stop offset=\"1\" stop-color=\"$(c["teal"])\"/></linearGradient>"
            + "<linearGradient id=\"neb2\" x1=\"0\" y1=\"0\" x2=\"1\" y2=\"1\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["accent"])\"/><stop offset=\"1\" stop-color=\"$(c["magenta"])\"/></linearGradient>"
            + clouds.str
            + "<mask id=\"band\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"3840\" height=\"2160\">"
            + "<path d=\"M-300,1900 C900,1300 2000,1000 4200,200\" fill=\"none\" stroke=\"#fff\" "
            + "stroke-width=\"1100\" filter=\"url(#bandblur)\"/></mask>"
            + blur ("bandblur", 260, 50) + blur ("sglow", 60, 50) + blur ("ssoft", 10, 200)
            + "<radialGradient id=\"planet\" cx=\"0.5\" cy=\"0.5\" r=\"0.5\" fx=\"0.3\" fy=\"0.28\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["accent_hi"])\"/><stop offset=\"0.35\" stop-color=\"$(c["accent"])\"/>"
            + @"<stop offset=\"0.75\" stop-color=\"$(c["accent_dim"])\"/><stop offset=\"1\" stop-color=\"$(c["crust"])\"/></radialGradient>"
            + "<radialGradient id=\"pshade\" cx=\"0.5\" cy=\"0.5\" r=\"0.5\" fx=\"0.3\" fy=\"0.28\">"
            + @"<stop offset=\"0.5\" stop-color=\"$(c["crust"])\" stop-opacity=\"0\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(c["crust"])\" stop-opacity=\"0.75\"/></radialGradient>"
            + "<radialGradient id=\"moon\" cx=\"0.5\" cy=\"0.5\" r=\"0.5\" fx=\"0.35\" fy=\"0.3\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["cyan_hi"])\"/><stop offset=\"0.6\" stop-color=\"$(c["teal"])\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(mix (c["teal"], c["crust"], 0.6))\"/></radialGradient>"
            + "<linearGradient id=\"comet\" x1=\"2050\" y1=\"200\" x2=\"2750\" y2=\"460\" gradientUnits=\"userSpaceOnUse\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["accent_hi"])\" stop-opacity=\"0\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(c["white"])\" stop-opacity=\"0.9\"/></linearGradient>"
            + @"<clipPath id=\"pclip\"><circle cx=\"0\" cy=\"0\" r=\"$pr\"/></clipPath>"
            + @"<clipPath id=\"front\"><rect x=\"$(-3*pr)\" y=\"0\" width=\"$(6*pr)\" height=\"$(3*pr)\"/></clipPath>"
            + vignette ("svig", c, 0.6, 0.5) + grain ("sgrain", 0.85, 5, 0.06);
        string body = @"<defs>$defs</defs>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#space)\"/>"
            + nebula + stars.str + comet + moon + saturn + floating
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#svig)\"/>"
            + @"<rect width=\"$W\" height=\"$H\" filter=\"url(#sgrain)\"/>";
        return svg (body);
    }


    // ── hacker ─────────────────────────────────────────────────────────────────
    const int TERM_X0 = 960;    // terminal window: x0, y0, x1, y1
    const int TERM_Y0 = 430;
    const int TERM_X1 = 2880;
    const int TERM_Y1 = 1690;
    const int HORIZON = 1560;   // grid floor's horizon

    string esc (string t) {
        return Common.esc (t);
    }

    /* One piece of a terminal line: (text, colour, bold). */
    struct Part {
        public string t;
        public string col;
        public bool b;
    }

    Part T (string t, string col, bool b = false) {
        return Part () { t = t, col = col, b = b };
    }

    /* (text, colour, bold) pieces → coloured <tspan>s for one terminal line. */
    string tspans (Part[] parts) {
        string bold = " font-weight=\"bold\"";
        var out = new StringBuilder ();
        foreach (var p in parts)
            out.append (@"<tspan fill=\"$(p.col)\"$(p.b ? bold : "")>$(esc (p.t))</tspan>");
        return out.str;
    }

    /* s's characters from a up to b. */
    string slice (string s, int a, int b) {
        long n = s.char_count ();
        b = (int) long.min (b, n);
        return s.substring (s.index_of_nth_char (a), s.index_of_nth_char (b) - s.index_of_nth_char (a));
    }

    /* The hacker scene's terminal: a fake break-in, ACCESS GRANTED and a neofetch
       card with the mug as its logo. */
    string terminal_window (Colours c, string font, Num radius) {
        int x0 = TERM_X0, y0 = TERM_Y0, x1 = TERM_X1, y1 = TERM_Y1;
        int tw = x1 - x0, th = y1 - y0;
        int fs = 38, lh = 54;
        int tx = x0 + 60, ty = y0 + 140;
        string fg = c["fg"];

        var rows = new StringBuilder ();
        Num[] ns = { I (0), I (1), I (2), I (3), I (4), I (5) };
        string prompt = tspans ({ T ("~ ", c["accent"], true), T ("❯ ", c["magenta"], true) });
        string bar = times_str ("█", 16) + times_str ("░", 4);
        string[] lines = {
            prompt + tspans ({ T ("ssh root@mainframe.hyppuccin", fg) }),
            tspans ({ T ("[+] ", c["green"], true), T ("resolving host ............. ", fg), T ("10.13.37.42", c["teal"]) }),
            tspans ({ T ("[+] ", c["green"], true), T ("bypassing firewall ......... ", fg), T ("done", c["green"], true) }),
            tspans ({ T ("[+] ", c["green"], true), T ("injecting payload .......... ", fg), T ("done", c["green"], true) }),
            tspans ({ T ("[*] ", c["yellow"], true), T ("decrypting  ", fg), T (slice (bar, 0, 6), c["magenta"]), T (slice (bar, 6, 11), c["red"]),
                      T (slice (bar, 11, 16), c["accent"]), T (slice (bar, 16, 20), c["border_hi"]), T ("  78%", c["yellow"], true) }),
            tspans ({ T ("[!] ", c["red"], true), T ("trace detected — rerouting via 7 proxies", c["subtle"]) }),
        };
        for (int i = 0; i < lines.length; i++)
            rows.append (line (tx, ty, lh, ns[i], lines[i]));
        // ACCESS GRANTED banner
        int by = ty + 6 * lh + 10;
        string banner = @"<rect x=\"$tx\" y=\"$by\" width=\"$(tw-120)\" height=\"110\" rx=\"$radius\" fill=\"$(c["green"])\" opacity=\"0.12\" "
            + @"stroke=\"$(c["green"])\" stroke-width=\"3\"/>"
            + @"<text x=\"$(repr (x0 + tw/2.0))\" y=\"$(by+76)\" text-anchor=\"middle\" font-size=\"64\" font-weight=\"bold\" "
            + @"letter-spacing=\"18\" fill=\"$(c["green"])\" filter=\"url(#hglow)\">ACCESS GRANTED</text>"
            + @"<text x=\"$(repr (x0 + tw/2.0))\" y=\"$(by+76)\" text-anchor=\"middle\" font-size=\"64\" font-weight=\"bold\" "
            + @"letter-spacing=\"18\" fill=\"$(c["green_hi"])\">ACCESS GRANTED</text>";
        double n0 = 8.9;
        Part[] rprompt = { T ("root", c["red"], true), T ("@", c["subtle"]), T ("mainframe", c["magenta"], true), T (" ~ # ", fg) };
        rows.append (line (tx, ty, lh, F (n0), tspans (rprompt) + tspans ({ T ("neofetch", fg) })));
        string[] info = {
            tspans ({ T ("root", c["red"], true), T ("@", c["subtle"]), T ("mainframe", c["magenta"], true) }),
            tspans ({ T ("─────────────────", c["border_hi"]) }),
            tspans ({ T ("OS     ", c["accent"], true), T ("hyppuccin linux x86_64", fg) }),
            tspans ({ T ("WM     ", c["accent"], true), T ("Hyprland", fg) }),
            tspans ({ T ("Theme  ", c["accent"], true), T ("Catppuccin Mocha", fg) }),
            tspans ({ T ("Term   ", c["accent"], true), T ("kitty", fg) }),
            tspans ({ T ("Uptime ", c["accent"], true), T ("1337 days, 4 h", fg) }),
        };
        int ix = tx + 470;
        for (int k = 0; k < info.length; k++)
            rows.append (@"<text x=\"$ix\" y=\"$(repr (ty + (n0 + 1.2 + k)*lh))\" xml:space=\"preserve\">$(info[k])</text>");
        string[] sw = { c["red"], c["yellow_hi"], c["yellow"], c["green"], c["teal"], c["accent"], c["magenta"], c["magenta_hi"] };
        double sy = ty + (n0 + 1.2 + info.length)*lh - 30;
        for (int i = 0; i < sw.length; i++)
            rows.append (@"<rect x=\"$(ix + i*58)\" y=\"$(repr (sy))\" width=\"50\" height=\"34\" rx=\"$radius\" fill=\"$(sw[i])\"/>");
        string logo = mug (c, I (tx + 190), F (ty + (n0 + 7.2) * lh), F (2.6));
        logo += wisps (tx + 190, steam_y (F (ty + (n0 + 7.2)*lh), F (2.6)).minus (I (10)), { c["magenta"], c["red"], c["teal"] }, 47, { 22, 42 }, 2, 10);
        double cursor_y = ty + (n0 + 9.6) * lh;
        var cursor = new StringBuilder ();
        foreach (var p in rprompt)
            cursor.append (@"<tspan fill=\"$(p.col)\" font-weight=\"$(p.b ? "bold" : "normal")\">$(esc (p.t))</tspan>");
        rows.append (@"<text x=\"$tx\" y=\"$(repr (cursor_y))\" xml:space=\"preserve\">"
                     + cursor.str
                     + @"</text><rect x=\"$(repr (tx + 19*fs*0.5 + 4))\" y=\"$(repr (cursor_y - fs + 6))\" width=\"$(repr (fs*0.5))\" height=\"$fs\" fill=\"$fg\"/>");

        string[] dot_cols = { c["red"], c["yellow"], c["green"] };
        var dots = new StringBuilder ();
        for (int i = 0; i < 3; i++)
            dots.append (@"<circle cx=\"$(x0 + 50 + i*44)\" cy=\"$(y0 + 40)\" r=\"13\" fill=\"$(dot_cols[i])\"/>");
        string title = @"<text x=\"$(repr (x0 + tw/2.0))\" y=\"$(y0 + 52)\" text-anchor=\"middle\" font-family=\"$font\" font-size=\"30\" fill=\"$(c["subtle"])\">"
            + "root@mainframe — kitty</text>";
        string frame = @"x=\"$x0\" y=\"$y0\" width=\"$tw\" height=\"$th\" rx=\"$radius\"";
        return @"<rect $frame fill=\"$(c["accent"])\" opacity=\"0.25\" filter=\"url(#tglow)\"/>"
            // colour-split glitch: offset copies of the border
            + @"<rect x=\"$(x0-10)\" y=\"$(y0+4)\" width=\"$tw\" height=\"$th\" rx=\"$radius\" fill=\"none\" stroke=\"$(c["red"])\" stroke-width=\"3\" opacity=\"0.55\"/>"
            + @"<rect x=\"$(x0+10)\" y=\"$(y0-4)\" width=\"$tw\" height=\"$th\" rx=\"$radius\" fill=\"none\" stroke=\"$(c["teal"])\" stroke-width=\"3\" opacity=\"0.55\"/>"
            + @"<rect $frame fill=\"$(c["crust"])\" opacity=\"0.93\" stroke=\"$(c["accent"])\" stroke-width=\"3\"/>"
            + @"<rect x=\"$x0\" y=\"$(y0 + 80)\" width=\"$tw\" height=\"2\" fill=\"$(c["border"])\"/>"
            + dots.str + title
            + @"<g font-family=\"$font\" font-size=\"$fs\">$(rows.str)$banner</g>$logo";
    }

    /* One line of the terminal's text, n lines down. */
    string line (int tx, int ty, int lh, Num n, string spans) {
        return @"<text x=\"$tx\" y=\"$(I (ty).plus (n.times (I (lh))))\" xml:space=\"preserve\">$spans</text>";
    }

    /* One depth of the hacker scene's rain: its glyphs, and in glow the heads that glow (or ""). */
    string rain_layer (Pyrandom.Random rnd, Colours c, string font, int step, int size, string weight, double alpha,
                       bool glowing, out string glow) {
        string glyphs = "0123456789ABCDEF{}[]#$%*+=;:/|";
        string[] glyph = {};
        for (int i = 0; i < glyphs.length; i++)
            glyph += glyphs.substring (i, 1);
        var glyphs_out = new StringBuilder ();
        var heads = new StringBuilder ();
        for (int i = 0; i < W / step + 1; i++) {
            int x = i * step + 14;
            string col = rnd.choice ({ c["green"], c["green"], c["teal"], c["accent"], c["magenta"], c["cyan"] });
            int drops = rnd.choice_int ({ 1, 1, 1, 2 });
            for (int d = 0; d < drops; d++) {
                double head = rnd.uniform (0, HORIZON + 300);
                int n = rnd.randint (8, 24);
                for (int k = 0; k < n; k++) {
                    double y = head - k * size * 1.24;
                    if (!(0 < y && y < HORIZON - 10))
                        continue;
                    string g = esc (rnd.choice (glyph));
                    if (k == 0 && glowing) {
                        glyphs_out.append (@"<text x=\"$x\" y=\"$(fixed (y, 0))\" fill=\"$(c["white"])\">$g</text>");
                        heads.append (@"<text x=\"$x\" y=\"$(fixed (y, 0))\" fill=\"$col\">$g</text>");
                    } else {
                        glyphs_out.append (@"<text x=\"$x\" y=\"$(fixed (y, 0))\" fill=\"$col\" "
                                           + @"opacity=\"$(fixed (alpha * (1 - (double) k / n) + 0.05, 2))\">$g</text>");
                    }
                }
            }
        }
        string g_open = @"<g font-family=\"$font\" font-size=\"$size\" font-weight=\"$weight\"";
        glow = heads.len > 0 ? g_open + " filter=\"url(#rglow)\">" + heads.str + "</g>" : "";
        return g_open + ">" + glyphs_out.str + "</g>";
    }

    string hacker_scene (Colours c, string font, Num radius, bool terminal = true) {
        var rnd = new Pyrandom.Random (1337);

        // digital rain in two depths: small, dim glyphs far back, and bigger, brighter
        // ones in front whose leading glyph glows. It stops at the horizon.
        string unused, glow;
        string back = rain_layer (rnd, c, font, 48, 22, "normal", 0.26, false, out unused);
        string front = rain_layer (rnd, c, font, 118, 38, "bold", 0.8, true, out glow);
        string rain = @"<g mask=\"url(#rainfade)\">$back$glow$front</g>";

        // the floor: a glowing perspective grid that fades into the distance, under a
        // sharp neon horizon with a soft bloom, and a faint glow rising behind it
        var lines_b = new StringBuilder ();
        for (int k = 1; k < 16; k++) {
            double y = HORIZON + (H - HORIZON) * Math.pow (k / 15.0, 2.2);
            lines_b.append (@"<line x1=\"0\" y1=\"$(fixed (y, 0))\" x2=\"$W\" y2=\"$(fixed (y, 0))\"/>");
        }
        for (int k = -24; k < 25; k++)
            lines_b.append (@"<line x1=\"$(repr (CX + k*40))\" y1=\"$HORIZON\" x2=\"$(repr (CX + k*520))\" y2=\"$H\"/>");
        string lines = lines_b.str;
        string skyglow = @"<ellipse cx=\"$(repr (CX))\" cy=\"$HORIZON\" rx=\"$(fixed (W * 0.45, 0))\" ry=\"300\" fill=\"url(#skyglow)\"/>";
        string floor = @"<rect x=\"0\" y=\"$HORIZON\" width=\"$W\" height=\"$(H-HORIZON)\" fill=\"url(#floor)\"/>"
            + "<g mask=\"url(#gridfade)\">"
            + @"<g stroke=\"$(c["magenta"])\" stroke-width=\"8\" opacity=\"0.3\" filter=\"url(#gglow)\">$lines</g>"
            + @"<g stroke=\"$(c["magenta"])\" stroke-width=\"2.5\" opacity=\"0.85\">$lines</g></g>"
            + @"<line x1=\"0\" y1=\"$HORIZON\" x2=\"$W\" y2=\"$HORIZON\" stroke=\"$(c["magenta"])\" stroke-width=\"16\" "
            + "opacity=\"0.55\" filter=\"url(#hbloom)\"/>"
            + @"<line x1=\"0\" y1=\"$HORIZON\" x2=\"$W\" y2=\"$HORIZON\" stroke=\"$(c["magenta_hi"])\" stroke-width=\"4\"/>";

        // a few thin glitch lines in the sky, and the corner HUD read-outs
        var slivers = new StringBuilder ();
        for (int i = 0; i < 7; i++) {
            string x = fixed (rnd.uniform (0, W-520), 0);
            string y = fixed (rnd.uniform (170, HORIZON-140), 0);
            string w = fixed (rnd.uniform (140, 520), 0);
            string h = rnd.choice ({ "2", "3", "4" });
            string fill = rnd.choice ({ c["magenta"], c["teal"], c["accent"] });
            slivers.append (@"<rect x=\"$x\" y=\"$y\" width=\"$w\" "
                            + @"height=\"$h\" fill=\"$fill\" opacity=\"0.5\"/>");
        }
        string hud = @"<g font-family=\"$font\" font-size=\"28\" fill=\"$(c["comment"])\">"
            + @"<text x=\"80\" y=\"$(H-80)\">SYS::0x1F3A // NODE 07 // LINK SECURE</text>"
            + @"<text x=\"$(W-80)\" y=\"$(H-80)\" text-anchor=\"end\">LAT 00.00 // LON 13.37 // 1337 ms</text>"
            + "<text x=\"80\" y=\"140\">[ hyppuccin // mainframe ]</text>"
            + @"<text x=\"$(W-80)\" y=\"140\" text-anchor=\"end\">PID 4096 // UID 0</text></g>";

        double hz = (double) HORIZON / H;
        string defs = "<linearGradient id=\"hbg\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
            + @"<stop offset=\"0\" stop-color=\"$(c["crust"])\"/><stop offset=\"0.55\" stop-color=\"$(mix (c["crust"], c["base"], 0.7))\"/>"
            + @"<stop offset=\"$(fixed (hz, 3))\" stop-color=\"$(mix (c["base"], c["accent"], 0.10))\"/><stop offset=\"$(fixed (hz + 0.001, 3))\" stop-color=\"$(c["crust"])\"/></linearGradient>"
            + "<linearGradient id=\"floor\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
            + @"<stop offset=\"0\" stop-color=\"$(mix (c["crust"], c["magenta"], 0.10))\"/><stop offset=\"1\" stop-color=\"$(c["crust"])\"/></linearGradient>"
            + @"<radialGradient id=\"skyglow\"><stop offset=\"0\" stop-color=\"$(c["magenta"])\" stop-opacity=\"0.26\"/>"
            + @"<stop offset=\"1\" stop-color=\"$(c["magenta"])\" stop-opacity=\"0\"/></radialGradient>"
            + "<linearGradient id=\"rfade\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
            + "<stop offset=\"0\" stop-color=\"#fff\" stop-opacity=\"0.55\"/><stop offset=\"0.4\" stop-color=\"#fff\"/>"
            + @"<stop offset=\"$(fixed (hz - 0.1, 3))\" stop-color=\"#fff\"/><stop offset=\"$(fixed (hz, 3))\" stop-color=\"#fff\" stop-opacity=\"0.1\"/></linearGradient>"
            + @"<mask id=\"rainfade\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"0\" width=\"$W\" height=\"$H\">"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#rfade)\"/></mask>"
            + "<linearGradient id=\"gfade\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\">"
            + "<stop offset=\"0\" stop-color=\"#fff\" stop-opacity=\"0.15\"/><stop offset=\"1\" stop-color=\"#fff\"/></linearGradient>"
            + @"<mask id=\"gridfade\" maskUnits=\"userSpaceOnUse\" x=\"0\" y=\"$HORIZON\" width=\"$W\" height=\"$(H - HORIZON)\">"
            + @"<rect y=\"$HORIZON\" width=\"$W\" height=\"$(H - HORIZON)\" fill=\"url(#gfade)\"/></mask>"
            + blur ("rglow", 9, 50) + blur ("gglow", 6, 5)
            + @"<filter id=\"hbloom\" filterUnits=\"userSpaceOnUse\" x=\"0\" y=\"$(HORIZON - 120)\" width=\"$W\" height=\"240\">"
            + "<feGaussianBlur stdDeviation=\"18\"/></filter>"
            + blur ("tglow", 50, 20) + blur ("hglow", 14, 20, 50)
            + vignette ("hvig", c, 0.6, 0.45);
        string body = @"<defs>$defs</defs>"
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#hbg)\"/>"
            + skyglow + rain + floor + slivers.str + (terminal ? terminal_window (c, font, radius) : "") + hud
            + @"<rect width=\"$W\" height=\"$H\" fill=\"url(#hvig)\"/>";
        return svg (body);
    }


    // ── rice's theme and settings, the part the wallpaper reads ──────────────

    /* A TOML value for a message, as rice's own messages write it: 'name', 4, True. */
    string value_repr (Json.Node v) {
        if (v.get_node_type () == Json.NodeType.VALUE) {
            Type t = v.get_value_type ();
            if (t == typeof (string))
                return Toml.py_repr (v.get_string ());
            if (t == typeof (bool))
                return v.get_boolean () ? "True" : "False";
            if (t == typeof (int64))
                return v.get_int ().to_string ();
            if (t == typeof (double))
                return repr (v.get_double ());
        }
        return Json.to_string (v, false);
    }

    /* A TOML value as text: a string as it is, anything else as value_repr () has it. */
    string value_str (Json.Node v) {
        if (v.get_node_type () == Json.NodeType.VALUE && v.get_value_type () == typeof (string))
            return v.get_string ();
        return value_repr (v);
    }

    /* "wallpaper: couldn't save ~/x.png (permission denied). …": a file it couldn't make
       or save, and what to do. */
    string os_error (string doing, string path, int err) {
        return @"wallpaper: $(Common.couldnt (doing, path, err)). Check the folder, then run this again.";
    }

    /* What stops it: msg on stderr, exit status 1. */
    void quit (string msg) {
        stderr.printf ("%s\n", msg);
        Process.exit (1);
    }

    string themes_dir () {
        return Themekit.THEMES ();
    }

    /* The file's table. A file that can't be read, or a broken one,
       stops it, saying where and what's wrong. */
    Json.Object load (string path) {
        try {
            return Toml.load (path).get_object ();
        } catch (Error e) {
            quit (load_error (e, path));
        }
        assert_not_reached ();
    }

    /* What it says of e: "wallpaper: rice.toml, line 3: …. Fix it, then run this again." */
    string load_error (Error e, string path) {
        var name = path.has_prefix (Themekit.ROOT () + "/") ? path.substring (Themekit.ROOT ().length + 1) : path;
        var mend = (e is FileError.NOENT) ? "Put it back" : "Fix it";
        return @"wallpaper: $(Toml.said (e, name, path)) $mend, then run this again.";
    }

    /* A theme's colours, or a clear message (exit 1) when it's
       missing or a colour isn't #rrggbb. */
    Colours load_theme (string name) {
        string path = Path.build_filename (themes_dir (), name + ".toml");
        string file = Path.get_basename (path);
        if (!FileUtils.test (path, FileTest.EXISTS)) {
            var n = Common.theme_names (themes_dir ()).length;
            quit (@"wallpaper: there's no theme $(Toml.py_repr (name)). rice theme lists the $n there are.");
        }
        var c = new Colours ();
        c.file = "themes/" + file;
        var top = load (path);
        if (!top.has_member ("colors"))
            return c;
        var node = top.get_member ("colors");
        if (node.get_node_type () != Json.NodeType.OBJECT)   // rice's words
            quit (@"wallpaper: $file: colors = $(value_repr (node)) isn't a [colors] section. Fix it in themes/$file, then try again.");
        var colors = node.get_object ();
        Regex hex;
        try {
            hex = new Regex ("^#[0-9a-fA-F]{6}$");
        } catch (RegexError e) {
            assert_not_reached ();
        }
        foreach (unowned string k in colors.get_members ()) {
            var v = colors.get_member (k);
            if (v.get_node_type () != Json.NodeType.VALUE || v.get_value_type () != typeof (string) || !hex.match (v.get_string ()))
                quit (@"wallpaper: $file: $k = $(value_repr (v)) isn't a #rrggbb colour. Fix it in themes/$file, then try again.");
            c[k] = v.get_string ().down ();
        }
        return c;
    }

    /* A theme's variant is "dark" or "light", or a clear message (exit 1). */
    void theme_variant (string name) {
        var top = load (Path.build_filename (themes_dir (), name + ".toml"));
        if (!top.has_member ("variant"))
            return;
        var v = top.get_member ("variant");
        if (v.get_value_type () != typeof (string) || (v.get_string () != "dark" && v.get_string () != "light"))
            quit (@"wallpaper: themes/$name.toml has variant = $(value_repr (v)). Set it to \"dark\" or \"light\", then try again.");
    }


    // ── The program ─────────────────────────────────────────────────────────

    const string[] SCENES = { "--lofi", "--space", "--hacker", "--hacker-clean" };

    /* A mistake in the arguments: said on stderr, exit status 2 (DESIGN.md → Programs). */
    void usage_error (string text) {
        stderr.printf ("wallpaper: %s See wallpaper --help.\n", text);
        Process.exit (2);
    }

    /* WIDTH or HEIGHT: digits only and above 0, without the zeros in front ("007" is "7"),
       or null. */
    string? positive (string a) {
        if (a == "")
            return null;
        var digits = new StringBuilder ();
        int i = 0;
        unichar ch;
        while (a.get_next_char (ref i, out ch)) {
            if (!ch.isdigit ())
                return null;
            if (digits.len > 0 || ch.digit_value () != 0)
                digits.append_c ((char) ('0' + ch.digit_value ()));
        }
        return digits.len > 0 ? digits.str : null;
    }

    /* p with ~ and ~user expanded, tidied (tidy_path ()). */
    string expanded_path (string p) {
        string path = p;
        if (path.has_prefix ("~")) {
            int slash = path.index_of_char ('/');
            string user = slash < 0 ? path.substring (1) : path.substring (1, slash - 1);
            string? home = null;
            if (user == "") {
                home = Environment.get_variable ("HOME") ?? Environment.get_home_dir ();
            } else {
                unowned Posix.Passwd? pw = Posix.getpwnam (user);
                if (pw != null)
                    home = pw.pw_dir;
            }
            if (home == null)
                quit (@"wallpaper: there's no user called $user, so ~$user isn't a folder. Give another OUT.png, then run this again.");
            path = home + (slash < 0 ? "" : path.substring (slash));
        }
        return Common.tidy_path (path);
    }

    /* The drawing's context: the theme's name and colours, the fonts and the corner
       radius, from rice.toml, with hyppuccin's default for what it lacks. */
    class Context : Object {
        public string theme;
        public Colours c;
        public string font_ui;     // the fonts as the SVG takes them: & and quotes escaped
        public string font_mono;
        public Num radius;
    }

    /* A section of rice.toml; one that isn't a section stops it, saying which. */
    Json.Object section (Json.Object lead, string name) {
        var node = lead.get_member (name);
        if (node.get_node_type () != Json.NodeType.OBJECT)
            quit (@"wallpaper: rice.toml: $name = $(value_repr (node)) isn't a section. Fix it, then run this again.");
        return node.get_object ();
    }

    Context context () {
        var ctx = new Context ();
        Json.Object lead;
        string path = Path.build_filename (Themekit.ROOT (), "rice.toml");
        try {
            lead = Leadfile.settings (path);   // a setting rice.toml lacks is at hyppuccin's default
        } catch (Error e) {
            quit (load_error (e, path));
            assert_not_reached ();
        }
        ctx.theme = value_str (lead.get_member ("theme"));
        ctx.c = load_theme (ctx.theme);   // first: exits with a clear message if the theme is missing
        theme_variant (ctx.theme);
        // the shortcuts too: a key in rice.toml that isn't one is said on stderr
        Shortcuts.hypr_table (lead);
        Shortcuts.kitty_lines (lead);
        Shortcuts.tmux_lines (lead);
        Shortcuts.nvim_lines (lead);
        var font = section (lead, "font");
        ctx.font_ui = Markup.escape_text (value_str (font.get_member ("ui")));
        ctx.font_mono = Markup.escape_text (value_str (font.get_member ("mono")));
        var radius = section (lead, "shape").get_member ("radius");
        if (radius.get_value_type () != typeof (double) && radius.get_value_type () != typeof (int64))
            quit (@"wallpaper: rice.toml: shape.radius = $(value_repr (radius)) isn't a number. Fix it, then run this again.");
        ctx.radius = radius.get_value_type () == typeof (double) ? F (radius.get_double ()) : I ((int) radius.get_int ());
        return ctx;
    }

    /* Hand p the SVG and wait for it to end: what it said on stderr, its first 200
       characters without the full stop at the end. */
    string draw (Subprocess p, string svg_text) throws Error {
        var pipe = p.get_stdin_pipe ();
        try {
            pipe.write_all (svg_text.data, null);
            pipe.close ();
        } catch (IOError e) {   // it ended without reading it all: its words and its exit status say why
        }
        var said = new ByteArray ();
        for (var b = p.get_stderr_pipe ().read_bytes (4096); b.get_size () > 0; b = p.get_stderr_pipe ().read_bytes (4096))
            said.append (b.get_data ());
        p.wait ();
        said.append ({ 0 });
        string text = Common.first_chars (((string) said.data).make_valid ().strip (), 200);
        text = Common.no_stop (text);
        return text;
    }

    public int main (string[] argv) {
        Posix.signal (Posix.Signal.PIPE, Posix.SIG_IGN);   // a closed pipe is an error, not the end
        string[] args = argv[1:argv.length];
        foreach (unowned string a in args) {
            if (a == "-h" || a == "--help") {
                stdout.printf ("%s\n", HELP);
                return 0;
            }
        }
        string? theme = null;
        for (int i = 0; i < args.length; i++) {
            if (args[i] == "--theme") {   // another theme's colours; fonts and shapes stay rice.toml's
                if (i + 1 >= args.length || args[i + 1] == "" || args[i + 1].has_prefix ("-"))
                    usage_error ("--theme needs a theme name: `rice theme` lists them.");
                theme = args[i + 1];
                string[] rest = args[0:i];
                foreach (unowned string a in args[i + 2:args.length])
                    rest += a;
                args = rest;
                break;
            }
        }
        foreach (unowned string a in args)
            if (a.has_prefix ("-") && !(a in SCENES))
                usage_error (@"unknown option $a.");
        string[] scenes = {}, rest = {};
        foreach (unowned string a in args) {
            if (a in SCENES)
                scenes += a;
            else
                rest += a;
        }
        if (scenes.length > 1)
            usage_error (@"one scene at a time: pick $(string.joinv (" or ", scenes)).");
        args = rest;
        string? w = W.to_string (), h = H.to_string ();
        if (args.length == 3) {
            w = positive (args[1]);
            h = positive (args[2]);
        }
        if (!(args.length == 0 || args.length == 1 || args.length == 3) || w == null || h == null)
            usage_error ("give OUT.png, or OUT.png WIDTH HEIGHT (in pixels), or neither.");
        var ctx = context ();
        if (theme != null) {
            ctx.theme = theme;
            ctx.c = load_theme (theme);   // exits with a clear message if it's missing
        }
        string style = scenes.length > 0 ? scenes[0].substring (2) : "";
        string name = @"hyppuccin$(style != "" ? "-" + style : "")-$(ctx.theme)-4k.png";
        string home = Environment.get_variable ("HOME") ?? Environment.get_home_dir ();
        string out_path = args.length > 0 ? expanded_path (args[0]) : Common.tidy_path (home + "/Pictures/wallpapers/" + name);
        string parent = Path.get_dirname (out_path);
        if (DirUtils.create_with_parents (parent, 0777) != 0)
            quit (os_error ("make", parent, errno));
        string svg_text;
        switch (style) {
        case "lofi":
            svg_text = lofi_room (ctx.c, ctx.font_mono);
            break;
        case "space":
            svg_text = space_scene (ctx.c, ctx.font_ui);
            break;
        case "hacker":
            svg_text = hacker_scene (ctx.c, ctx.font_mono, ctx.radius.times (I (2)));
            break;
        case "hacker-clean":
            svg_text = hacker_scene (ctx.c, ctx.font_mono, ctx.radius.times (I (2)), false);
            break;
        default:
            svg_text = wallpaper (ctx.c, ctx.font_ui);
            break;
        }
        // via a temp file: the old image (maybe the current wallpaper) is never half-overwritten
        string place = out_path;
        if (FileUtils.test (out_path, FileTest.IS_SYMLINK))   // it stays one, and its picture is the new one
            place = Common.resolve (out_path);
        int slash = place.last_index_of_char ('/');
        string tmp = place.substring (0, slash + 1) + "." + place.substring (slash + 1) + ".tmp";
        string? failed = null;
        try {
            var p = new Subprocess.newv ({ "rsvg-convert", "-w", w, "-h", h, "-o", tmp },
                                         SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDERR_PIPE);
            string text = draw (p, svg_text);
            if (p.get_if_signaled ()) {
                failed = @"wallpaper: rsvg-convert was stopped (signal $(p.get_term_sig ())). Try again.";
            } else if (p.get_exit_status () != 0 && text == "") {
                failed = @"wallpaper: rsvg-convert failed (exit status $(p.get_exit_status ())). Check that the librsvg "
                    + "package is installed whole, then try again.";
            } else if (p.get_exit_status () != 0) {
                failed = @"wallpaper: rsvg-convert couldn't draw it: $text. Fix that, then run this again.";
            } else if (FileUtils.rename (tmp, place) != 0) {
                failed = os_error ("save", out_path, errno);
            }
        } catch (Error e) {   // "rsvg-convert isn't installed. Install the librsvg package, then try again."
            failed = "wallpaper: " + Common.not_run (e, "rsvg-convert");
        }
        FileUtils.unlink (tmp);
        if (failed != null)
            quit (failed);
        stdout.printf ("%s\n", out_path);
        return 0;
    }
}
