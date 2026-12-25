/* tools/make-themes.vala — bin/make-themes: the themes/*.toml that come from published
 * palettes, written with themekit's maths (Themekit). An unchanged theme isn't rewritten,
 * so it keeps its mtime. */

namespace MakeThemes {

    const string HELP = """make-themes writes the themes/*.toml that come from published palettes.

  make-themes           write them again in themes/ (one that hasn't changed is left as it is)
  make-themes --help    this text

That's every theme but catppuccin-mocha and tokyonight-night, which were tuned by hand.
Each theme fills every colour role of catppuccin-mocha.toml, in its order and with its
comments. The in-between roles (header, hover, selection, accent_bg, *_hi …) are mixed
from the palette. Light themes set variant = "light" and use their faint-text roles
one step stronger, or inactive text vanishes on a pale bar. To add a theme: add its
palette and a write (), palette () or steps () call at the end of tools/make-themes.vala,
run make and this, then `rice check` and `rice theme NAME`.""";

    const string BLACK = "#000000";   // themekit's BLACK and WHITE
    const string WHITE = "#ffffff";

    string mix (string a, string b, double t) {
        return Themekit.mix (a, b, t);
    }

    /* A table of colours: role (or palette step) → #rrggbb. */
    HashTable<string, string> table () {
        return new HashTable<string, string> (str_hash, str_equal);
    }

    /* A table of kv: key, value, key, value… */
    HashTable<string, string> dict (string[] kv) {
        var d = table ();
        for (int i = 0; i + 1 < kv.length; i += 2)
            d[kv[i]] = kv[i + 1];
        return d;
    }

    /* A copy of base with kv's keys set (key, value, key, value…). */
    HashTable<string, string> merged (HashTable<string, string> @base, string[] kv) {
        var d = table ();
        @base.foreach ((k, v) => d[k] = v);
        for (int i = 0; i + 1 < kv.length; i += 2)
            d[kv[i]] = kv[i + 1];
        return d;
    }

    /* d's k, or dflt when it has none. */
    string get_or (HashTable<string, string> d, string k, string dflt) {
        unowned string? v = d[k];
        return v ?? dflt;
    }

    /* What stops it: msg on stderr, exit 1. */
    void quit (string msg) {
        stderr.printf ("%s\n", msg);
        Process.exit (1);
    }

    /* What it says when a theme file can't be read or written: "make-themes: couldn't
       write themes/x.toml (permission denied). Check the folder, then run make-themes again." */
    string os_error (string doing, Error e, string name) {
        var why = e.message.substring (e.message.last_index_of (": ") + 2);   // GLib's words end with the reason
        if (why.length > 1 && why[1].islower ())
            why = why.substring (0, 1).down () + why.substring (1);
        var mend = !(e is FileError) ? "Fix it" : e is FileError.NOENT && doing == "read" ? "Put it back" : "Check the folder";
        return @"make-themes: couldn't $doing themes/$name.toml ($why). $mend, then run make-themes again.";
    }

    void write (string name, string title, string url, string variant, HashTable<string, string> r) {
        string path = Path.build_filename (Themekit.THEMES (), name + ".toml");
        string text = "";
        if (Themekit.user_made (name)) {   // the theme maker's mark is in it
            stderr.printf ("make-themes: themes/%s.toml is one of your own, so it stays as it is.\n", name);
            return;
        }
        try {
            text = Themekit.render (title, url, variant, r);
        } catch (Themekit.KeyError.NO_COLORS e) {   // Mocha without [colors]
            quit ("make-themes: themes/catppuccin-mocha.toml has no [colors] section, and every theme is written "
                  + "from it. Put it back, then run make-themes again.");
        } catch (Themekit.KeyError e) {   // a role the theme lacks
            quit (@"make-themes: $name has no $(e.message) colour, which every theme needs. "
                  + "Add it in tools/make-themes.vala, then run make and make-themes again.");
        } catch (Error e) {
            quit (os_error ("read", e, "catppuccin-mocha"));
        }
        string? old = null;
        if (FileUtils.test (path, FileTest.EXISTS)) {
            try {
                FileUtils.get_contents (path, out old);
                // \r\n line ends are no change; one that isn't UTF-8 never matches, so it's written again
                old = old.make_valid ().replace ("\r\n", "\n").replace ("\r", "\n");
            } catch (FileError e) {
                quit (os_error ("read", e, name));
            }
        }
        if (old == null || old != text) {   // unchanged themes keep their mtime
            try {
                FileUtils.set_contents (path, text);   // whole or not at all: the old one stays when it fails
            } catch (FileError e) {
                quit (os_error ("write", e, name));
            }
        }
    }

    HashTable<string, string> catppuccin (HashTable<string, string> p, string variant) {
        bool light = variant == "light";
        string ink = light ? BLACK : WHITE;          // direction of "stronger" text
        return dict ({
            "shadow", !light ? mix (p["crust"], BLACK, 0.35) : mix (p["overlay0"], BLACK, 0.45),
            "crust", p["crust"], "field", p["mantle"], "sidebar", mix (p["mantle"], p["base"], 0.5), "base", p["base"],
            "header", mix (p["base"], p["surface0"], 0.3), "hover", mix (p["base"], p["surface0"], 0.6),
            "border", p["surface0"], "surface", mix (p["surface0"], p["surface1"], 0.45),
            "selection", mix (p["base"], p["blue"], !light ? 0.22 : 0.18), "border_hi", p["surface1"], "black_hi", p["surface2"],
            // light: faint text one palette step stronger, or it vanishes on a pale bar
            "overlay", p[light ? "overlay2" : "overlay1"], "muted", p[light ? "overlay1" : "overlay0"],
            "comment", p[light ? "subtext0" : "overlay2"], "subtle", p[light ? "subtext1" : "subtext0"], "fg", p["text"],
            "bright", mix (p["text"], ink, 0.35), "white", mix (p["text"], ink, 0.75),
            "accent", p["blue"], "accent_hi", p["lavender"], "accent_bg", mix (p["base"], p["blue"], !light ? 0.35 : 0.3),
            "accent_dim", mix (p["base"], p["blue"], !light ? 0.25 : 0.2),
            "critical_bg", mix (p["base"], p["red"], 0.08), "urgent_bg", mix (p["base"], p["red"], !light ? 0.12 : 0.15),
            "teal", p["teal"], "yellow", p["yellow"], "yellow_hi", p["peach"], "green", p["green"], "green_hi", mix (p["green"], ink, 0.25),
            "blue", p["sapphire"], "blue_hi", mix (p["sapphire"], ink, 0.25), "magenta", p["mauve"], "magenta_hi", p["pink"],
            "cyan", p["sky"], "cyan_hi", mix (p["sky"], ink, 0.25), "red", p["red"], "red_hi", p["maroon"], "red_dark", mix (p["red"], BLACK, 0.13) });
    }

    const string K = "rosewater flamingo pink mauve red maroon peach yellow green teal sky sapphire blue lavender text subtext1 subtext0 overlay2 overlay1 overlay0 surface2 surface1 surface0 base mantle crust";
    const string[] CAT_FLAVOURS = { "latte", "frappe", "macchiato" };
    const string[] CAT = {
        "dc8a78 dd7878 ea76cb 8839ef d20f39 e64553 fe640b df8e1d 40a02b 179299 04a5e5 209fb5 1e66f5 7287fd 4c4f69 5c5f77 6c6f85 7c7f93 8c8fa1 9ca0b0 acb0be bcc0cc ccd0da eff1f5 e6e9ef dce0e8",
        "f2d5cf eebebe f4b8e4 ca9ee6 e78284 ea999c ef9f76 e5c890 a6d189 81c8be 99d1db 85c1dc 8caaee babbf1 c6d0f5 b5bfe2 a5adce 949cbb 838ba7 737994 626880 51576d 414559 303446 292c3c 232634",
        "f4dbd6 f0c6c6 f5bde6 c6a0f6 ed8796 ee99a0 f5a97f eed49f a6da95 8bd5ca 91d7e3 7dc4e4 8aadf4 b7bdf8 cad3f5 b8c0e0 a5adcb 939ab7 8087a2 6e738d 5b6078 494d64 363a4f 24273a 1e2030 181926",
    };

    // Tokyo Night Storm / Moon — https://github.com/folke/tokyonight.nvim (extras)
    HashTable<string, string> tokyonight (HashTable<string, string> t) {
        string b = t["bg"];
        return dict ({
            "shadow", mix (t["bg_dark"], BLACK, 0.5), "crust", mix (t["bg_dark"], BLACK, 0.2), "field", t["bg_dark"], "sidebar", mix (t["bg_dark"], b, 0.5), "base", b,
            "header", mix (b, t["hl"], 0.4), "hover", t["hl"], "border", mix (t["hl"], t["gutter"], 0.5), "surface", t["gutter"],
            "selection", mix (b, t["blue"], 0.22), "border_hi", t["tblack"], "black_hi", t["tblack"],
            "overlay", t["dark3"], "muted", t["comment"], "comment", t["dark5"], "subtle", t["fg_dark"], "fg", t["fg"],
            "bright", mix (t["fg"], WHITE, 0.35), "white", mix (t["fg"], WHITE, 0.75),
            "accent", t["blue"], "accent_hi", mix (t["blue"], WHITE, 0.25), "accent_bg", t["blue7"], "accent_dim", mix (b, t["blue"], 0.25),
            "critical_bg", mix (b, t["red"], 0.08), "urgent_bg", mix (b, t["red"], 0.14),
            "teal", t["green1"], "yellow", t["yellow"], "yellow_hi", t["orange"], "green", t["green"], "green_hi", mix (t["green"], WHITE, 0.2),
            "blue", t["blue1"], "blue_hi", t["blue5"], "magenta", t["magenta"], "magenta_hi", t["purple"],
            "cyan", t["cyan"], "cyan_hi", t["blue6"], "red", t["red"], "red_hi", mix (t["red"], WHITE, 0.2), "red_dark", t["red1"] });
    }

    /* A theme from a palette's own steps. p: deep (darkest bg, light: most recessed), base,
       s1..s4 (surfaces/borders, base → text), faint, comment, subtle, fg (text, faint → main),
       accent, red, orange, yellow, green, cyan, blue, magenta, magenta_hi; optional sel, accent_bg.
       hi: the palette's own bright hues (green_hi, blue_hi, cyan_hi, red_hi, accent_hi). */
    void palette (string name, string title, string url, string variant, HashTable<string, string> p,
                  HashTable<string, string>? hi = null) {
        bool light = variant == "light";
        string ink = light ? BLACK : WHITE;
        string b = p["base"];
        var h = hi ?? table ();
        double k = light ? 0.2 : 0.25;            // how far "_hi" hues move towards ink
        write (name, title, url, variant, dict ({
            "shadow", light ? mix (p["faint"], BLACK, 0.45) : mix (p["deep"], BLACK, 0.5),
            "crust", light ? p["deep"] : mix (p["deep"], BLACK, 0.2), "field", light ? mix (p["deep"], b, 0.3) : p["deep"],
            "sidebar", mix (p["deep"], b, 0.6), "base", b, "header", mix (b, p["s1"], 0.5), "hover", p["s1"], "border", p["s2"],
            "surface", mix (p["s2"], p["s3"], 0.5), "selection", get_or (p, "sel", mix (b, p["accent"], light ? 0.18 : 0.22)),
            "border_hi", p["s3"], "black_hi", p["s4"],
            "overlay", mix (p["faint"], p["comment"], 0.4), "muted", p["faint"], "comment", p["comment"], "subtle", p["subtle"], "fg", p["fg"],
            "bright", mix (p["fg"], ink, light ? 0.3 : 0.35), "white", mix (p["fg"], ink, light ? 0.6 : 0.75),
            "accent", p["accent"], "accent_hi", get_or (h, "accent_hi", mix (p["accent"], ink, k)),
            "accent_bg", get_or (p, "accent_bg", mix (b, p["accent"], light ? 0.3 : 0.35)), "accent_dim", mix (b, p["accent"], light ? 0.2 : 0.25),
            "critical_bg", mix (b, p["red"], 0.08), "urgent_bg", mix (b, p["red"], light ? 0.15 : 0.14),
            "teal", p["cyan"], "yellow", p["yellow"], "yellow_hi", p["orange"], "green", p["green"], "green_hi", get_or (h, "green_hi", mix (p["green"], ink, k)),
            "blue", p["blue"], "blue_hi", get_or (h, "blue_hi", mix (p["blue"], ink, k)), "magenta", p["magenta"], "magenta_hi", p["magenta_hi"],
            "cyan", p["cyan"], "cyan_hi", get_or (h, "cyan_hi", mix (p["cyan"], ink, k)), "red", p["red"], "red_hi", get_or (h, "red_hi", mix (p["red"], ink, light ? 0.15 : 0.2)),
            "red_dark", mix (p["red"], BLACK, light ? 0.12 : 0.15) }));
    }

    /* palette() for palettes that publish a background, text and hues but no full ramp:
       deep/s1..s4/faint/comment/subtle are mixed from base → fg (the theme maker's way);
       any step the palette does publish (comment, s1 …) is passed in `own` and wins. */
    void steps (string name, string title, string url, string variant, string @base, string fg,
                HashTable<string, string> hues, HashTable<string, string>? hi = null, string[] own = {}) {
        bool light = variant == "light";
        string[] keys = { "s1", "s2", "s3", "s4", "faint", "comment", "subtle" };
        double[] t = light ? new double[] { 0.05, 0.1, 0.16, 0.27, 0.45, 0.58, 0.8 }
                           : new double[] { 0.06, 0.11, 0.17, 0.28, 0.4, 0.52, 0.75 };
        var p = table ();
        for (int i = 0; i < keys.length; i++)
            p[keys[i]] = mix (@base, fg, t[i]);
        p["deep"] = mix (@base, BLACK, light ? 0.08 : 0.3);
        p["base"] = @base;
        p["fg"] = fg;
        hues.foreach ((k, v) => p[k] = v);
        if (!p.contains ("accent"))
            p["accent"] = hues["blue"];
        p = merged (p, own);
        palette (name, title, url, variant, p, hi);
    }

    /* steps()'s hues, positionally in this order. */
    HashTable<string, string> H (string red, string orange, string yellow, string green, string cyan, string blue,
                                 string magenta, string magenta_hi) {
        return dict ({ "red", red, "orange", orange, "yellow", yellow, "green", green, "cyan", cyan, "blue", blue,
                       "magenta", magenta, "magenta_hi", magenta_hi });
    }

    /* A Monokai Pro filter from its fifteen published colours (dark2 … dimmed5, in that
       order), mapped the way monokai-pro above is. */
    void monokai_pro (string name, string title, string variant, string colours) {
        string[] keys = "dark2 dark1 background text accent1 accent2 accent3 accent4 accent5 accent6 dimmed1 dimmed2 dimmed3 dimmed4 dimmed5".split (" ");
        string[] vals = Regex.split_simple ("\\s+", colours.strip ());
        if (vals.length != keys.length)
            quit (@"make-themes: $name has $(vals.length) colours, where a Monokai Pro filter has $(keys.length). "
                  + "Fix it in tools/make-themes.vala, then run make and make-themes again.");
        var c = table ();
        for (int i = 0; i < keys.length; i++)
            c[keys[i]] = "#" + vals[i];
        bool light = variant == "light";
        var hues = dict ({ "red", c["accent1"], "orange", c["accent2"], "yellow", c["accent3"], "green", c["accent4"], "cyan", c["accent5"],
                           "blue", c["accent5"], "magenta", c["accent6"], "magenta_hi", c["accent1"], "sel", c["dimmed5"] });
        HashTable<string, string> p;
        if (light) {   // faint text one step stronger; the yellow accent deepened, as Ayu Light's
            p = merged (hues, { "deep", c["dark1"], "base", c["background"], "s1", c["dark1"], "s2", c["dimmed5"], "s3", c["dimmed4"], "s4", c["dimmed3"],
                                "faint", c["dimmed2"], "comment", c["dimmed1"], "subtle", mix (c["dimmed1"], c["text"], 0.5), "fg", c["text"],
                                "accent", mix (c["accent3"], BLACK, 0.2), "accent_bg", mix (c["background"], c["accent3"], 0.3) });
        } else {
            p = merged (hues, { "deep", c["dark1"], "base", c["background"], "s1", mix (c["background"], c["dimmed5"], 0.5), "s2", c["dimmed5"],
                                "s3", c["dimmed4"], "s4", c["dimmed3"], "faint", c["dimmed3"], "comment", c["dimmed2"], "subtle", c["dimmed1"], "fg", c["text"],
                                "accent", c["accent3"] });
        }
        palette (name, title, "https://monokai.pro/", variant, p);
    }

    /* A theme from a base16 scheme's sixteen colours (base00 … base0F, as published):
       base00 … base02 the surfaces, base03 … base06 the text (faint → main: base06, a step
       stronger than base16's usual base05, or body text is too faint on glass), base08 …
       base0F the hues. `own` wins, for schemes whose base02 is a dark selection colour. */
    void base16 (string name, string title, string url, string variant, string scheme, string[] own = {}) {
        string[] b = {};
        foreach (unowned string v in Regex.split_simple ("\\s+", scheme.strip ()))
            b += "#" + v;
        bool light = variant == "light";
        var p = dict ({ "deep", light ? mix (b[0], b[1], 0.6) : mix (b[0], BLACK, 0.3), "base", b[0],
                        "s1", b[1], "s2", mix (b[1], b[2], 0.3), "s3", mix (b[1], b[2], 0.55), "s4", b[2],
                        "faint", b[3], "comment", b[4], "subtle", b[5], "fg", b[6],
                        "accent", b[13], "red", b[8], "orange", b[9], "yellow", b[10], "green", b[11], "cyan", b[12], "blue", b[13],
                        "magenta", b[14], "magenta_hi", b[15] });
        p = merged (p, own);
        palette (name, title, url, variant, p);
    }

    /* Every theme, in the order they're written. */
    void make () {
        string[] k = K.split (" ");
        for (int f = 0; f < CAT_FLAVOURS.length; f++) {
            string flav = CAT_FLAVOURS[f];
            string[] vals = CAT[f].split (" ");
            var p = table ();
            for (int i = 0; i < k.length; i++)   // CAT's lines name every colour of K
                p[k[i]] = "#" + vals[i];
            string var_ = flav == "latte" ? "light" : "dark";
            string pretty = flav == "latte" ? "Latte" : (flav == "frappe" ? "Frappé" : "Macchiato");
            write (@"catppuccin-$flav", @"Catppuccin $pretty", "https://catppuccin.com/palette", var_, catppuccin (p, var_));
        }

        // Dracula — https://draculatheme.com/spec
        string bg = "#282a36", cl = "#44475a", fg = "#f8f8f2", cm = "#6272a4";
        string cy = "#8be9fd", gr = "#50fa7b", orn = "#ffb86c", pk = "#ff79c6", pu = "#bd93f9", rd = "#ff5555", ye = "#f1fa8c";
        write ("dracula", "Dracula", "https://draculatheme.com/spec", "dark", dict ({
            "shadow", "#0f1015", "crust", "#191a21", "field", "#21222c", "sidebar", mix ("#21222c", bg, 0.5), "base", bg,
            "header", mix (bg, cl, 0.3), "hover", mix (bg, cl, 0.5), "border", mix (bg, cl, 0.6), "surface", mix (bg, cl, 0.8),
            "selection", cl, "border_hi", cl, "black_hi", mix (cl, cm, 0.5),
            "overlay", mix (cm, fg, 0.15), "muted", cm, "comment", mix (cm, fg, 0.3), "subtle", mix (cm, fg, 0.6), "fg", fg,
            "bright", mix (fg, WHITE, 0.4), "white", WHITE,
            "accent", pu, "accent_hi", "#d6acff", "accent_bg", mix (bg, pu, 0.35), "accent_dim", mix (bg, pu, 0.25),
            "critical_bg", mix (bg, rd, 0.08), "urgent_bg", mix (bg, rd, 0.14),
            "teal", cy, "yellow", ye, "yellow_hi", orn, "green", gr, "green_hi", "#69ff94", "blue", "#8be9fd", "blue_hi", "#a4ffff",
            "magenta", pk, "magenta_hi", "#ff92df", "cyan", cy, "cyan_hi", "#a4ffff", "red", rd, "red_hi", "#ff6e6e", "red_dark", mix (rd, BLACK, 0.15) }));

        // Solarized — https://ethanschoonover.com/solarized/
        string b03 = "#002b36", b02 = "#073642", b01 = "#586e75", b00 = "#657b83", b0 = "#839496", b1 = "#93a1a1", b2 = "#eee8d5", b3 = "#fdf6e3";
        string Y = "#b58900", O = "#cb4b16", R = "#dc322f", M = "#d33682", V = "#6c71c4", B = "#268bd2", C = "#2aa198", G = "#859900";
        var hues = dict ({ "teal", C, "yellow", Y, "yellow_hi", O, "green", G, "blue", B, "magenta", M, "magenta_hi", V, "cyan", C, "red", R, "red_dark", mix (R, BLACK, 0.15) });
        write ("solarized-dark", "Solarized Dark", "https://ethanschoonover.com/solarized/", "dark", merged (hues, {
            "shadow", mix (b03, BLACK, 0.6), "crust", mix (b03, BLACK, 0.35), "field", mix (b03, BLACK, 0.18), "sidebar", mix (b03, BLACK, 0.09), "base", b03,
            "header", mix (b03, b02, 0.5), "hover", b02, "border", mix (b02, b01, 0.25), "surface", mix (b02, b01, 0.4),
            "selection", mix (b03, B, 0.25), "border_hi", mix (b02, b01, 0.5), "black_hi", b01,
            "overlay", mix (b01, b00, 0.5), "muted", b01, "comment", b00, "subtle", mix (b00, b0, 0.5), "fg", b0, "bright", b1, "white", b2,
            "accent", B, "accent_hi", mix (B, WHITE, 0.3), "accent_bg", mix (b03, B, 0.4), "accent_dim", mix (b03, B, 0.25),
            "critical_bg", mix (b03, R, 0.1), "urgent_bg", mix (b03, R, 0.18),
            "green_hi", mix (G, WHITE, 0.25), "blue_hi", mix (B, WHITE, 0.25), "cyan_hi", mix (C, WHITE, 0.25), "red_hi", mix (R, WHITE, 0.2) }));
        write ("solarized-light", "Solarized Light", "https://ethanschoonover.com/solarized/", "light", merged (hues, {
            "shadow", mix (b01, BLACK, 0.5), "crust", mix (b2, b1, 0.3), "field", mix (b2, b1, 0.12), "sidebar", mix (b3, b2, 0.6), "base", b3,
            "header", mix (b3, b2, 0.4), "hover", b2, "border", mix (b2, b1, 0.35), "surface", mix (b2, b1, 0.5),
            "selection", mix (b3, B, 0.18), "border_hi", mix (b2, b1, 0.65), "black_hi", b1,
            "overlay", mix (b1, b0, 0.8), "muted", mix (b1, b0, 0.6), "comment", b0, "subtle", mix (b0, b00, 0.6), "fg", mix (b00, b01, 0.5), "bright", b01, "white", b02,
            "accent", B, "accent_hi", mix (B, BLACK, 0.2), "accent_bg", mix (b3, B, 0.3), "accent_dim", mix (b3, B, 0.2),
            "critical_bg", mix (b3, R, 0.08), "urgent_bg", mix (b3, R, 0.15),
            "green_hi", mix (G, BLACK, 0.2), "blue_hi", mix (B, BLACK, 0.2), "cyan_hi", mix (C, BLACK, 0.2), "red_hi", mix (R, BLACK, 0.15) }));

        // Nord — https://www.nordtheme.com/docs/colors-and-palettes
        string n0 = "#2e3440", n1 = "#3b4252", n2 = "#434c5e", n3 = "#4c566a", n3b = "#616e88", n4 = "#d8dee9", n5 = "#e5e9f0", n6 = "#eceff4";
        string n7 = "#8fbcbb", n8 = "#88c0d0", n9 = "#81a1c1", n10 = "#5e81ac", n11 = "#bf616a", n12 = "#d08770", n13 = "#ebcb8b", n14 = "#a3be8c", n15 = "#b48ead";
        write ("nord", "Nord", "https://www.nordtheme.com/docs/colors-and-palettes", "dark", dict ({
            "shadow", mix (n0, BLACK, 0.55), "crust", mix (n0, BLACK, 0.25), "field", mix (n0, BLACK, 0.12), "sidebar", mix (n0, BLACK, 0.06), "base", n0,
            "header", mix (n0, n1, 0.5), "hover", n1, "border", n2, "surface", mix (n2, n3, 0.5), "selection", mix (n0, n8, 0.22),
            "border_hi", n3, "black_hi", mix (n3, n3b, 0.5), "overlay", mix (n3b, n4, 0.2), "muted", n3b, "comment", mix (n3b, n4, 0.4),
            "subtle", mix (n4, n3b, 0.25), "fg", n4, "bright", n5, "white", n6,
            "accent", n8, "accent_hi", mix (n8, WHITE, 0.25), "accent_bg", mix (n0, n10, 0.55), "accent_dim", mix (n0, n8, 0.25),
            "critical_bg", mix (n0, n11, 0.1), "urgent_bg", mix (n0, n11, 0.18),
            "teal", n7, "yellow", n13, "yellow_hi", n12, "green", n14, "green_hi", mix (n14, WHITE, 0.2), "blue", n9, "blue_hi", mix (n9, WHITE, 0.25),
            "magenta", n15, "magenta_hi", mix (n15, WHITE, 0.2), "cyan", n8, "cyan_hi", n7, "red", n11, "red_hi", mix (n11, WHITE, 0.2), "red_dark", mix (n11, BLACK, 0.15) }));

        // Gruvbox — https://github.com/morhetz/gruvbox
        write ("gruvbox-dark", "Gruvbox Dark", "https://github.com/morhetz/gruvbox", "dark", dict ({
            "shadow", "#0d0e0f", "crust", mix ("#1d2021", BLACK, 0.2), "field", "#1d2021", "sidebar", mix ("#1d2021", "#282828", 0.5), "base", "#282828",
            "header", "#32302f", "hover", mix ("#32302f", "#3c3836", 0.6), "border", "#3c3836", "surface", mix ("#3c3836", "#504945", 0.4),
            "selection", mix ("#282828", "#83a598", 0.25), "border_hi", "#504945", "black_hi", "#928374",
            "overlay", "#928374", "muted", "#7c6f64", "comment", "#a89984", "subtle", "#d5c4a1", "fg", "#ebdbb2", "bright", "#fbf1c7", "white", mix ("#fbf1c7", WHITE, 0.4),
            "accent", "#83a598", "accent_hi", mix ("#83a598", WHITE, 0.25), "accent_bg", mix ("#282828", "#458588", 0.5), "accent_dim", mix ("#282828", "#83a598", 0.25),
            "critical_bg", mix ("#282828", "#fb4934", 0.08), "urgent_bg", mix ("#282828", "#fb4934", 0.14),
            "teal", "#8ec07c", "yellow", "#fabd2f", "yellow_hi", "#fe8019", "green", "#b8bb26", "green_hi", mix ("#b8bb26", WHITE, 0.2),
            "blue", "#83a598", "blue_hi", mix ("#83a598", WHITE, 0.25), "magenta", "#d3869b", "magenta_hi", mix ("#d3869b", WHITE, 0.2),
            "cyan", "#8ec07c", "cyan_hi", mix ("#8ec07c", WHITE, 0.2), "red", "#fb4934", "red_hi", mix ("#fb4934", WHITE, 0.2), "red_dark", "#cc241d" }));
        var gb = dict ({ "bg0", "#fbf1c7", "bg0s", "#f2e5bc", "bg1", "#ebdbb2", "bg2", "#d5c4a1", "bg3", "#bdae93", "bg4", "#a89984", "gray", "#928374", "fg4", "#7c6f64", "fg3", "#665c54", "fg2", "#504945", "fg1", "#3c3836", "fg0", "#282828" });
        write ("gruvbox-light", "Gruvbox Light", "https://github.com/morhetz/gruvbox", "light", dict ({
            "shadow", mix (gb["fg4"], BLACK, 0.4), "crust", mix (gb["bg0s"], gb["bg1"], 0.6), "field", gb["bg0s"], "sidebar", mix (gb["bg0"], gb["bg0s"], 0.5), "base", gb["bg0"],
            "header", mix (gb["bg0"], gb["bg0s"], 0.6), "hover", gb["bg1"], "border", gb["bg2"], "surface", mix (gb["bg2"], gb["bg3"], 0.4),
            "selection", mix (gb["bg0"], "#076678", 0.18), "border_hi", gb["bg3"], "black_hi", gb["bg4"],
            "overlay", mix (gb["gray"], gb["fg4"], 0.5), "muted", gb["gray"], "comment", gb["fg4"], "subtle", gb["fg3"], "fg", gb["fg1"], "bright", gb["fg0"], "white", mix (gb["fg0"], BLACK, 0.4),
            "accent", "#076678", "accent_hi", "#458588", "accent_bg", mix (gb["bg0"], "#076678", 0.3), "accent_dim", mix (gb["bg0"], "#076678", 0.2),
            "critical_bg", mix (gb["bg0"], "#9d0006", 0.08), "urgent_bg", mix (gb["bg0"], "#9d0006", 0.15),
            "teal", "#427b58", "yellow", "#b57614", "yellow_hi", "#af3a03", "green", "#79740e", "green_hi", "#98971a", "blue", "#076678", "blue_hi", "#458588",
            "magenta", "#8f3f71", "magenta_hi", "#b16286", "cyan", "#427b58", "cyan_hi", "#689d6a", "red", "#9d0006", "red_hi", "#cc241d", "red_dark", mix ("#9d0006", BLACK, 0.1) }));

        // Rosé Pine — https://rosepinetheme.com/palette
        var rp = dict ({ "base", "#191724", "surface", "#1f1d2e", "overlay", "#26233a", "muted", "#6e6a86", "subtle", "#908caa", "text", "#e0def4", "love", "#eb6f92", "gold", "#f6c177", "rose", "#ebbcba", "pine", "#31748f", "foam", "#9ccfd8", "iris", "#c4a7e7", "low", "#21202e", "med", "#403d52", "high", "#524f67" });
        write ("rose-pine", "Rosé Pine", "https://rosepinetheme.com/palette", "dark", dict ({
            "shadow", mix (rp["base"], BLACK, 0.55), "crust", mix (rp["base"], BLACK, 0.3), "field", mix (rp["base"], BLACK, 0.15), "sidebar", mix (rp["base"], BLACK, 0.07), "base", rp["base"],
            "header", rp["surface"], "hover", rp["overlay"], "border", mix (rp["overlay"], rp["med"], 0.5), "surface", rp["med"],
            "selection", mix (rp["base"], rp["iris"], 0.22), "border_hi", rp["high"], "black_hi", mix (rp["high"], rp["muted"], 0.5),
            "overlay", mix (rp["muted"], rp["subtle"], 0.4), "muted", rp["muted"], "comment", rp["subtle"], "subtle", mix (rp["subtle"], rp["text"], 0.45), "fg", rp["text"],
            "bright", mix (rp["text"], WHITE, 0.35), "white", mix (rp["text"], WHITE, 0.75),
            "accent", rp["iris"], "accent_hi", mix (rp["iris"], WHITE, 0.25), "accent_bg", mix (rp["base"], rp["iris"], 0.35), "accent_dim", mix (rp["base"], rp["iris"], 0.25),
            "critical_bg", mix (rp["base"], rp["love"], 0.08), "urgent_bg", mix (rp["base"], rp["love"], 0.14),
            "teal", rp["foam"], "yellow", rp["gold"], "yellow_hi", rp["rose"], "green", mix (rp["pine"], rp["foam"], 0.5), "green_hi", rp["foam"],
            "blue", rp["foam"], "blue_hi", mix (rp["foam"], WHITE, 0.25), "magenta", rp["iris"], "magenta_hi", rp["rose"],
            "cyan", rp["foam"], "cyan_hi", mix (rp["foam"], WHITE, 0.25), "red", rp["love"], "red_hi", mix (rp["love"], WHITE, 0.2), "red_dark", mix (rp["love"], BLACK, 0.15) }));
        var dw = dict ({ "base", "#faf4ed", "surface", "#fffaf3", "overlay", "#f2e9e1", "muted", "#9893a5", "subtle", "#797593", "text", "#575279", "love", "#b4637a", "gold", "#ea9d34", "rose", "#d7827e", "pine", "#286983", "foam", "#56949f", "iris", "#907aa9", "low", "#f4ede8", "med", "#dfdad9", "high", "#cecacd" });
        write ("rose-pine-dawn", "Rosé Pine Dawn", "https://rosepinetheme.com/palette", "light", dict ({
            "shadow", mix (dw["muted"], BLACK, 0.45), "crust", mix (dw["overlay"], dw["med"], 0.4), "field", dw["overlay"], "sidebar", mix (dw["base"], dw["overlay"], 0.5), "base", dw["base"],
            "header", dw["surface"], "hover", mix (dw["overlay"], dw["med"], 0.3), "border", dw["med"], "surface", mix (dw["med"], dw["high"], 0.5),
            "selection", mix (dw["base"], dw["iris"], 0.2), "border_hi", dw["high"], "black_hi", mix (dw["high"], dw["muted"], 0.4),
            "overlay", mix (dw["muted"], dw["subtle"], 0.6), "muted", mix (dw["muted"], dw["subtle"], 0.4), "comment", dw["subtle"], "subtle", mix (dw["subtle"], dw["text"], 0.5), "fg", dw["text"],
            "bright", mix (dw["text"], BLACK, 0.3), "white", mix (dw["text"], BLACK, 0.6),
            "accent", dw["iris"], "accent_hi", mix (dw["iris"], BLACK, 0.2), "accent_bg", mix (dw["base"], dw["iris"], 0.3), "accent_dim", mix (dw["base"], dw["iris"], 0.2),
            "critical_bg", mix (dw["base"], dw["love"], 0.08), "urgent_bg", mix (dw["base"], dw["love"], 0.15),
            "teal", dw["foam"], "yellow", dw["gold"], "yellow_hi", dw["rose"], "green", dw["pine"], "green_hi", mix (dw["pine"], BLACK, 0.2),
            "blue", dw["foam"], "blue_hi", mix (dw["foam"], BLACK, 0.2), "magenta", dw["iris"], "magenta_hi", dw["rose"],
            "cyan", dw["foam"], "cyan_hi", mix (dw["foam"], BLACK, 0.2), "red", dw["love"], "red_hi", mix (dw["love"], BLACK, 0.15), "red_dark", mix (dw["love"], BLACK, 0.15) }));

        // Everforest — https://github.com/sainnhe/everforest/blob/master/palette.md (medium)
        var ef = dict ({ "dim", "#232a2e", "bg0", "#2d353b", "bg1", "#343f44", "bg2", "#3d484d", "bg3", "#475258", "bg4", "#4f585e", "bg5", "#56635f", "fg", "#d3c6aa", "red", "#e67e80", "orange", "#e69875", "yellow", "#dbbc7f", "green", "#a7c080", "aqua", "#83c092", "blue", "#7fbbb3", "purple", "#d699b6", "g0", "#7a8478", "g1", "#859289", "g2", "#9da9a0" });
        write ("everforest-dark", "Everforest Dark", "https://github.com/sainnhe/everforest", "dark", dict ({
            "shadow", mix (ef["dim"], BLACK, 0.5), "crust", mix (ef["dim"], BLACK, 0.2), "field", ef["dim"], "sidebar", mix (ef["dim"], ef["bg0"], 0.5), "base", ef["bg0"],
            "header", mix (ef["bg0"], ef["bg1"], 0.6), "hover", ef["bg1"], "border", ef["bg2"], "surface", ef["bg3"], "selection", mix (ef["bg0"], ef["green"], 0.2),
            "border_hi", ef["bg4"], "black_hi", ef["bg5"], "overlay", ef["g1"], "muted", ef["g0"], "comment", ef["g2"], "subtle", mix (ef["g2"], ef["fg"], 0.5), "fg", ef["fg"],
            "bright", mix (ef["fg"], WHITE, 0.35), "white", mix (ef["fg"], WHITE, 0.7),
            "accent", ef["green"], "accent_hi", mix (ef["green"], WHITE, 0.25), "accent_bg", mix (ef["bg0"], ef["green"], 0.35), "accent_dim", mix (ef["bg0"], ef["green"], 0.25),
            "critical_bg", mix (ef["bg0"], ef["red"], 0.1), "urgent_bg", mix (ef["bg0"], ef["red"], 0.16),
            "teal", ef["aqua"], "yellow", ef["yellow"], "yellow_hi", ef["orange"], "green", ef["green"], "green_hi", mix (ef["green"], WHITE, 0.2),
            "blue", ef["blue"], "blue_hi", mix (ef["blue"], WHITE, 0.25), "magenta", ef["purple"], "magenta_hi", mix (ef["purple"], WHITE, 0.2),
            "cyan", ef["aqua"], "cyan_hi", mix (ef["aqua"], WHITE, 0.2), "red", ef["red"], "red_hi", mix (ef["red"], WHITE, 0.2), "red_dark", mix (ef["red"], BLACK, 0.15) }));
        var el = dict ({ "dim", "#efebd4", "bg0", "#fdf6e3", "bg1", "#f4f0d9", "bg2", "#efebd4", "bg3", "#e6e2cc", "bg4", "#e0dcc7", "bg5", "#bdc3af", "fg", "#5c6a72", "red", "#f85552", "orange", "#f57d26", "yellow", "#dfa000", "green", "#8da101", "aqua", "#35a77c", "blue", "#3a94c5", "purple", "#df69ba", "g0", "#a6b0a0", "g1", "#939f91", "g2", "#829181" });
        write ("everforest-light", "Everforest Light", "https://github.com/sainnhe/everforest", "light", dict ({
            "shadow", mix (el["fg"], BLACK, 0.3), "crust", mix (el["bg3"], el["bg4"], 0.5), "field", el["bg2"], "sidebar", mix (el["bg0"], el["bg1"], 0.6), "base", el["bg0"],
            "header", mix (el["bg0"], el["bg1"], 0.5), "hover", el["bg1"], "border", el["bg4"], "surface", mix (el["bg4"], el["bg5"], 0.4),
            "selection", mix (el["bg0"], el["green"], 0.18), "border_hi", el["bg5"], "black_hi", el["g0"],
            "overlay", mix (el["g2"], el["fg"], 0.25), "muted", el["g2"], "comment", mix (el["g2"], el["fg"], 0.45), "subtle", mix (el["g2"], el["fg"], 0.7), "fg", el["fg"],
            "bright", mix (el["fg"], BLACK, 0.3), "white", mix (el["fg"], BLACK, 0.6),
            "accent", el["green"], "accent_hi", mix (el["green"], BLACK, 0.2), "accent_bg", mix (el["bg0"], el["green"], 0.3), "accent_dim", mix (el["bg0"], el["green"], 0.2),
            "critical_bg", mix (el["bg0"], el["red"], 0.08), "urgent_bg", mix (el["bg0"], el["red"], 0.14),
            "teal", el["aqua"], "yellow", el["yellow"], "yellow_hi", el["orange"], "green", el["green"], "green_hi", mix (el["green"], BLACK, 0.2),
            "blue", el["blue"], "blue_hi", mix (el["blue"], BLACK, 0.2), "magenta", el["purple"], "magenta_hi", mix (el["purple"], BLACK, 0.15),
            "cyan", el["aqua"], "cyan_hi", mix (el["aqua"], BLACK, 0.2), "red", el["red"], "red_hi", mix (el["red"], BLACK, 0.15), "red_dark", mix (el["red"], BLACK, 0.15) }));

        // Kanagawa (Wave) — https://github.com/rebelot/kanagawa.nvim
        var kg = dict ({ "ink0", "#16161d", "ink1", "#181820", "ink2", "#1a1a22", "ink3", "#1f1f28", "ink4", "#2a2a37", "ink5", "#363646", "ink6", "#54546d", "wb1", "#223249", "wb2", "#2d4f67", "white", "#dcd7ba", "old", "#c8c093", "gray", "#727169", "kgray", "#717c7c", "crystal", "#7e9cd8", "violet", "#938aa9", "oni", "#957fb8", "spring", "#7fb4ca", "light", "#a3d4d5", "aqua", "#7aa89f", "green", "#98bb6c", "boat", "#c0a36e", "carp", "#e6c384", "sakura", "#d27e99", "wred", "#e46876", "peach", "#ff5d62", "orange", "#ffa066", "autumn", "#c34043" });
        write ("kanagawa", "Kanagawa", "https://github.com/rebelot/kanagawa.nvim", "dark", dict ({
            "shadow", kg["ink0"], "crust", kg["ink1"], "field", kg["ink2"], "sidebar", mix (kg["ink2"], kg["ink3"], 0.5), "base", kg["ink3"],
            "header", mix (kg["ink3"], kg["ink4"], 0.5), "hover", kg["ink4"], "border", kg["ink5"], "surface", mix (kg["ink5"], kg["ink6"], 0.4),
            "selection", kg["wb1"], "border_hi", kg["ink6"], "black_hi", kg["gray"],
            "overlay", mix (kg["gray"], kg["old"], 0.25), "muted", kg["gray"], "comment", mix (kg["gray"], kg["old"], 0.5), "subtle", kg["old"], "fg", kg["white"],
            "bright", mix (kg["white"], WHITE, 0.35), "white", mix (kg["white"], WHITE, 0.7),
            "accent", kg["crystal"], "accent_hi", kg["spring"], "accent_bg", kg["wb2"], "accent_dim", mix (kg["ink3"], kg["crystal"], 0.25),
            "critical_bg", mix (kg["ink3"], kg["peach"], 0.08), "urgent_bg", mix (kg["ink3"], kg["peach"], 0.14),
            "teal", kg["aqua"], "yellow", kg["carp"], "yellow_hi", kg["orange"], "green", kg["green"], "green_hi", mix (kg["green"], WHITE, 0.2),
            "blue", kg["spring"], "blue_hi", kg["light"], "magenta", kg["oni"], "magenta_hi", kg["violet"],
            "cyan", kg["aqua"], "cyan_hi", kg["light"], "red", kg["wred"], "red_hi", kg["peach"], "red_dark", kg["autumn"] }));

        // One Dark (Atom) — https://github.com/atom/atom/tree/master/packages/one-dark-syntax
        var od = dict ({ "darker", "#21252b", "bg", "#282c34", "line", "#2c313c", "sel", "#3e4451", "gutter", "#4b5263", "comment", "#5c6370", "fg", "#abb2bf", "red", "#e06c75", "dred", "#be5046", "green", "#98c379", "yellow", "#e5c07b", "dyellow", "#d19a66", "blue", "#61afef", "magenta", "#c678dd", "cyan", "#56b6c2" });
        write ("one-dark", "One Dark", "https://github.com/atom/atom/tree/master/packages/one-dark-ui", "dark", dict ({
            "shadow", mix (od["darker"], BLACK, 0.5), "crust", mix (od["darker"], BLACK, 0.2), "field", od["darker"], "sidebar", mix (od["darker"], od["bg"], 0.5), "base", od["bg"],
            "header", od["line"], "hover", mix (od["line"], od["sel"], 0.5), "border", mix (od["line"], od["sel"], 0.6), "surface", od["sel"],
            "selection", mix (od["bg"], od["blue"], 0.2), "border_hi", od["gutter"], "black_hi", od["comment"],
            "overlay", mix (od["comment"], od["fg"], 0.25), "muted", od["comment"], "comment", mix (od["comment"], od["fg"], 0.4), "subtle", mix (od["comment"], od["fg"], 0.7), "fg", od["fg"],
            "bright", mix (od["fg"], WHITE, 0.4), "white", mix (od["fg"], WHITE, 0.75),
            "accent", od["blue"], "accent_hi", mix (od["blue"], WHITE, 0.25), "accent_bg", mix (od["bg"], od["blue"], 0.35), "accent_dim", mix (od["bg"], od["blue"], 0.25),
            "critical_bg", mix (od["bg"], od["red"], 0.08), "urgent_bg", mix (od["bg"], od["red"], 0.14),
            "teal", od["cyan"], "yellow", od["yellow"], "yellow_hi", od["dyellow"], "green", od["green"], "green_hi", mix (od["green"], WHITE, 0.2),
            "blue", od["blue"], "blue_hi", mix (od["blue"], WHITE, 0.25), "magenta", od["magenta"], "magenta_hi", mix (od["magenta"], WHITE, 0.2),
            "cyan", od["cyan"], "cyan_hi", mix (od["cyan"], WHITE, 0.2), "red", od["red"], "red_hi", mix (od["red"], WHITE, 0.2), "red_dark", od["dred"] }));

        // Tokyo Night Day — https://github.com/folke/tokyonight.nvim (extras/day)
        var td = dict ({ "bg", "#e1e2e7", "bg_dark", "#d0d5e3", "hl", "#c4c8da", "tblack", "#a1a6c5", "fg", "#3760bf", "fg_dark", "#6172b0", "gutter", "#a8aecb", "dark3", "#8990b3", "comment", "#848cb5", "dark5", "#68709a", "blue", "#2e7de9", "cyan", "#007197", "blue1", "#188092", "magenta", "#9854f1", "purple", "#7847bd", "orange", "#b15c00", "yellow", "#8c6c3e", "green", "#587539", "green1", "#387068", "teal", "#118c74", "red", "#f52a65", "red1", "#c64343" });
        write ("tokyonight-day", "Tokyo Night Day", "https://github.com/folke/tokyonight.nvim", "light", dict ({
            "shadow", mix (td["dark5"], BLACK, 0.4), "crust", mix (td["bg_dark"], td["hl"], 0.3), "field", td["bg_dark"], "sidebar", mix (td["bg"], td["bg_dark"], 0.5), "base", td["bg"],
            "header", mix (td["bg"], td["bg_dark"], 0.35), "hover", mix (td["bg_dark"], td["hl"], 0.5), "border", td["hl"], "surface", mix (td["hl"], td["gutter"], 0.4),
            "selection", mix (td["bg"], td["blue"], 0.18), "border_hi", td["gutter"], "black_hi", td["tblack"],
            "overlay", td["dark3"], "muted", td["comment"], "comment", td["dark5"], "subtle", td["fg_dark"], "fg", td["fg"],
            "bright", mix (td["fg"], BLACK, 0.3), "white", mix (td["fg"], BLACK, 0.6),
            "accent", td["blue"], "accent_hi", mix (td["blue"], BLACK, 0.2), "accent_bg", mix (td["bg"], td["blue"], 0.3), "accent_dim", mix (td["bg"], td["blue"], 0.2),
            "critical_bg", mix (td["bg"], td["red"], 0.08), "urgent_bg", mix (td["bg"], td["red"], 0.14),
            "teal", td["teal"], "yellow", td["yellow"], "yellow_hi", td["orange"], "green", td["green"], "green_hi", td["green1"],
            "blue", td["blue1"], "blue_hi", td["cyan"], "magenta", td["magenta"], "magenta_hi", td["purple"],
            "cyan", td["cyan"], "cyan_hi", td["blue1"], "red", td["red"], "red_hi", td["red1"], "red_dark", td["red1"] }));
        var tn_common = dict ({ "gutter", "#3b4261", "dark3", "#545c7e", "dark5", "#737aa2", "blue7", "#394b70", "blue5", "#89ddff", "blue6", "#b4f9f8" });
        write ("tokyonight-storm", "Tokyo Night Storm", "https://github.com/folke/tokyonight.nvim", "dark", tokyonight (merged (tn_common, {
            "bg", "#24283b", "bg_dark", "#1f2335", "hl", "#292e42", "tblack", "#414868", "fg", "#c0caf5", "fg_dark", "#a9b1d6", "comment", "#565f89",
            "blue", "#7aa2f7", "cyan", "#7dcfff", "blue1", "#2ac3de", "magenta", "#bb9af7", "purple", "#9d7cd8", "orange", "#ff9e64", "yellow", "#e0af68",
            "green", "#9ece6a", "green1", "#73daca", "red", "#f7768e", "red1", "#db4b4b" })));
        write ("tokyonight-moon", "Tokyo Night Moon", "https://github.com/folke/tokyonight.nvim", "dark", tokyonight (merged (tn_common, {
            "bg", "#222436", "bg_dark", "#1e2030", "hl", "#2f334d", "tblack", "#444a73", "fg", "#c8d3f5", "fg_dark", "#828bb8", "comment", "#636da6",
            "blue", "#82aaff", "cyan", "#86e1fc", "blue1", "#65bcff", "magenta", "#c099ff", "purple", "#fca7ea", "orange", "#ff966c", "yellow", "#ffc777",
            "green", "#c3e88d", "green1", "#4fd6be", "red", "#ff757f", "red1", "#c53b53" })));

        // Kanagawa Dragon / Lotus — https://github.com/rebelot/kanagawa.nvim
        var kd = dict ({ "b0", "#0d0c0c", "b1", "#12120f", "b2", "#1d1c19", "b3", "#181616", "b4", "#282727", "b5", "#393836", "b6", "#625e5a", "white", "#c5c9c5", "green", "#87a987", "green2", "#8a9a7b",
            "pink", "#a292a3", "orange", "#b6927b", "orange2", "#b98d7b", "gray", "#a6a69c", "gray2", "#9e9b93", "gray3", "#7a8382", "blue2", "#8ba4b0", "violet", "#8992a7",
            "red", "#c4746e", "aqua", "#8ea4a2", "ash", "#737c73", "teal", "#949fb5", "yellow", "#c4b28a", "wb1", "#223249", "wb2", "#2d4f67" });
        write ("kanagawa-dragon", "Kanagawa Dragon", "https://github.com/rebelot/kanagawa.nvim", "dark", dict ({
            "shadow", kd["b0"], "crust", kd["b1"], "field", mix (kd["b1"], kd["b3"], 0.5), "sidebar", mix (kd["b3"], kd["b1"], 0.3), "base", kd["b3"],
            "header", kd["b2"], "hover", kd["b4"], "border", mix (kd["b4"], kd["b5"], 0.5), "surface", kd["b5"],
            "selection", mix (kd["b3"], kd["blue2"], 0.22), "border_hi", mix (kd["b5"], kd["b6"], 0.5), "black_hi", kd["b6"],
            "overlay", mix (kd["ash"], kd["gray3"], 0.5), "muted", kd["ash"], "comment", kd["gray3"], "subtle", kd["gray2"], "fg", kd["white"],
            "bright", mix (kd["white"], WHITE, 0.35), "white", mix (kd["white"], WHITE, 0.7),
            "accent", kd["blue2"], "accent_hi", mix (kd["blue2"], WHITE, 0.25), "accent_bg", mix (kd["b3"], kd["blue2"], 0.35), "accent_dim", mix (kd["b3"], kd["blue2"], 0.25),
            "critical_bg", mix (kd["b3"], kd["red"], 0.08), "urgent_bg", mix (kd["b3"], kd["red"], 0.14),
            "teal", kd["aqua"], "yellow", kd["yellow"], "yellow_hi", kd["orange"], "green", kd["green"], "green_hi", mix (kd["green"], WHITE, 0.2),
            "blue", kd["teal"], "blue_hi", mix (kd["teal"], WHITE, 0.25), "magenta", kd["pink"], "magenta_hi", kd["violet"],
            "cyan", kd["aqua"], "cyan_hi", mix (kd["aqua"], WHITE, 0.25), "red", kd["red"], "red_hi", mix (kd["red"], WHITE, 0.2), "red_dark", mix (kd["red"], BLACK, 0.15) }));
        var kl = dict ({ "ink1", "#545464", "ink2", "#43436c", "gray2", "#716e61", "gray3", "#8a8980", "w0", "#d5cea3", "w1", "#dcd5ac", "w2", "#e5ddb0", "w3", "#f2ecbc", "w4", "#e7dba0", "w5", "#e4d794",
            "violet1", "#a09cac", "violet2", "#766b90", "violet4", "#624c83", "blue4", "#4d699b", "blue5", "#5d57a3", "green", "#6f894e", "green2", "#6e915f", "pink", "#b35b79",
            "orange", "#cc6d00", "yellow2", "#836f4a", "red", "#c84053", "red2", "#d7474b", "aqua", "#597b75", "teal1", "#4e8ca2", "teal2", "#6693bf", "blue3", "#9fb5c9" });
        write ("kanagawa-lotus", "Kanagawa Lotus", "https://github.com/rebelot/kanagawa.nvim", "light", dict ({
            "shadow", mix (kl["gray2"], BLACK, 0.4), "crust", kl["w0"], "field", kl["w1"], "sidebar", mix (kl["w3"], kl["w2"], 0.6), "base", kl["w3"],
            "header", mix (kl["w3"], kl["w2"], 0.4), "hover", kl["w2"], "border", kl["w4"], "surface", kl["w5"],
            "selection", mix (kl["w3"], kl["blue4"], 0.18), "border_hi", mix (kl["w0"], kl["gray3"], 0.35), "black_hi", kl["violet1"],
            "overlay", mix (kl["gray3"], kl["gray2"], 0.6), "muted", kl["gray3"], "comment", kl["gray2"], "subtle", mix (kl["gray2"], kl["ink1"], 0.6), "fg", kl["ink1"],
            "bright", kl["ink2"], "white", mix (kl["ink2"], BLACK, 0.45),
            "accent", kl["blue4"], "accent_hi", kl["blue5"], "accent_bg", mix (kl["w3"], kl["blue4"], 0.3), "accent_dim", mix (kl["w3"], kl["blue4"], 0.2),
            "critical_bg", mix (kl["w3"], kl["red"], 0.08), "urgent_bg", mix (kl["w3"], kl["red"], 0.15),
            "teal", kl["aqua"], "yellow", kl["yellow2"], "yellow_hi", kl["orange"], "green", kl["green"], "green_hi", kl["green2"],
            "blue", kl["teal1"], "blue_hi", kl["teal2"], "magenta", kl["violet4"], "magenta_hi", kl["pink"],
            "cyan", kl["aqua"], "cyan_hi", kl["teal1"], "red", kl["red"], "red_hi", kl["red2"], "red_dark", mix (kl["red"], BLACK, 0.12) }));

        // Nightfox / Dayfox — https://github.com/EdenEast/nightfox.nvim
        var nf = dict ({ "bg0", "#131a24", "bg1", "#192330", "bg2", "#212e3f", "bg3", "#29394f", "bg4", "#39506d", "fg0", "#d6d6d7", "fg1", "#cdcecf", "fg2", "#aeafb0", "fg3", "#71839b",
            "sel0", "#2b3b51", "sel1", "#3c5372", "comment", "#738091", "black", "#393b44", "red", "#c94f6d", "green", "#81b29a", "yellow", "#dbc074", "blue", "#719cd6",
            "magenta", "#9d79d6", "cyan", "#63cdcf", "orange", "#f4a261", "pink", "#d67ad2", "red_b", "#d16983", "green_b", "#8ebaa4", "blue_b", "#86abdc", "magenta_b", "#baa1e2", "cyan_b", "#7ad5d6" });
        write ("nightfox", "Nightfox", "https://github.com/EdenEast/nightfox.nvim", "dark", dict ({
            "shadow", mix (nf["bg0"], BLACK, 0.5), "crust", mix (nf["bg0"], BLACK, 0.2), "field", nf["bg0"], "sidebar", mix (nf["bg0"], nf["bg1"], 0.5), "base", nf["bg1"],
            "header", mix (nf["bg1"], nf["bg2"], 0.5), "hover", nf["bg2"], "border", nf["bg3"], "surface", mix (nf["bg3"], nf["bg4"], 0.4),
            "selection", nf["sel0"], "border_hi", nf["bg4"], "black_hi", mix (nf["bg4"], nf["fg3"], 0.4),
            "overlay", nf["fg3"], "muted", mix (nf["fg3"], nf["bg4"], 0.3), "comment", nf["comment"], "subtle", nf["fg2"], "fg", nf["fg1"],
            "bright", nf["fg0"], "white", mix (nf["fg0"], WHITE, 0.6),
            "accent", nf["blue"], "accent_hi", nf["blue_b"], "accent_bg", nf["sel1"], "accent_dim", mix (nf["bg1"], nf["blue"], 0.25),
            "critical_bg", mix (nf["bg1"], nf["red"], 0.08), "urgent_bg", mix (nf["bg1"], nf["red"], 0.14),
            "teal", nf["cyan"], "yellow", nf["yellow"], "yellow_hi", nf["orange"], "green", nf["green"], "green_hi", nf["green_b"],
            "blue", nf["blue"], "blue_hi", nf["blue_b"], "magenta", nf["magenta"], "magenta_hi", nf["pink"],
            "cyan", nf["cyan"], "cyan_hi", nf["cyan_b"], "red", nf["red"], "red_hi", nf["red_b"], "red_dark", mix (nf["red"], BLACK, 0.15) }));
        var dx = dict ({ "bg0", "#e4dcd4", "bg1", "#f6f2ee", "bg2", "#dbd1dd", "bg3", "#d3c7bb", "bg4", "#aab0ad", "fg0", "#302b5d", "fg1", "#3d2b5a", "fg2", "#643f61", "fg3", "#824d5b",
            "sel0", "#e7d2be", "sel1", "#a4c1c2", "comment", "#837a72", "red", "#a5222f", "green", "#396847", "yellow", "#ac5402", "blue", "#2848a9", "magenta", "#6e33ce",
            "cyan", "#287980", "orange", "#955f61", "pink", "#a440b5" });
        write ("dayfox", "Dayfox", "https://github.com/EdenEast/nightfox.nvim", "light", dict ({
            "shadow", mix (dx["comment"], BLACK, 0.45), "crust", mix (dx["bg0"], dx["bg3"], 0.4), "field", dx["bg0"], "sidebar", mix (dx["bg1"], dx["bg0"], 0.4), "base", dx["bg1"],
            "header", mix (dx["bg1"], dx["bg0"], 0.25), "hover", mix (dx["bg1"], dx["bg0"], 0.6), "border", dx["bg3"], "surface", mix (dx["bg3"], dx["bg4"], 0.4),
            "selection", dx["sel0"], "border_hi", mix (dx["bg3"], dx["bg4"], 0.6), "black_hi", dx["bg4"],
            "overlay", mix (dx["comment"], dx["bg4"], 0.3), "muted", mix (dx["comment"], dx["bg4"], 0.15), "comment", dx["comment"], "subtle", dx["fg3"], "fg", dx["fg1"],
            "bright", dx["fg0"], "white", mix (dx["fg0"], BLACK, 0.45),
            "accent", dx["blue"], "accent_hi", mix (dx["blue"], BLACK, 0.2), "accent_bg", mix (dx["bg1"], dx["blue"], 0.3), "accent_dim", mix (dx["bg1"], dx["blue"], 0.2),
            "critical_bg", mix (dx["bg1"], dx["red"], 0.08), "urgent_bg", mix (dx["bg1"], dx["red"], 0.15),
            "teal", dx["cyan"], "yellow", dx["yellow"], "yellow_hi", dx["orange"], "green", dx["green"], "green_hi", mix (dx["green"], BLACK, 0.2),
            "blue", dx["blue"], "blue_hi", mix (dx["blue"], BLACK, 0.2), "magenta", dx["magenta"], "magenta_hi", dx["pink"],
            "cyan", dx["cyan"], "cyan_hi", mix (dx["cyan"], BLACK, 0.2), "red", dx["red"], "red_hi", mix (dx["red"], WHITE, 0.15), "red_dark", mix (dx["red"], BLACK, 0.12) }));

        // GitHub Dark / Light — https://primer.style/foundations/color (default schemes, terminal ANSI)
        var gd = dict ({ "inset", "#010409", "canvas", "#0d1117", "subtle", "#161b22", "muted", "#21262d", "border", "#30363d", "neutral", "#484f58", "fgs", "#6e7681", "fgm", "#8b949e", "fg", "#e6edf3",
            "blue", "#58a6ff", "blue_b", "#79c0ff", "accent_bg", "#1f6feb", "green", "#3fb950", "green_b", "#56d364", "yellow", "#d29922", "yellow_b", "#e3b341", "orange", "#db6d28",
            "red", "#f85149", "red_a", "#ff7b72", "red_b", "#ffa198", "purple", "#bc8cff", "purple_b", "#d2a8ff", "pink", "#db61a2", "cyan", "#39c5cf", "cyan_b", "#56d4dd" });
        write ("github-dark", "GitHub Dark", "https://primer.style/foundations/color", "dark", dict ({
            "shadow", gd["inset"], "crust", mix (gd["inset"], gd["canvas"], 0.5), "field", gd["inset"], "sidebar", mix (gd["canvas"], gd["subtle"], 0.5), "base", gd["canvas"],
            "header", gd["subtle"], "hover", gd["muted"], "border", gd["border"], "surface", mix (gd["border"], gd["neutral"], 0.4),
            "selection", mix (gd["canvas"], gd["blue"], 0.2), "border_hi", gd["neutral"], "black_hi", gd["fgs"],
            "overlay", mix (gd["fgs"], gd["fgm"], 0.5), "muted", gd["fgs"], "comment", gd["fgm"], "subtle", mix (gd["fgm"], gd["fg"], 0.45), "fg", gd["fg"],
            "bright", mix (gd["fg"], WHITE, 0.45), "white", WHITE,
            "accent", gd["blue"], "accent_hi", gd["blue_b"], "accent_bg", mix (gd["canvas"], gd["accent_bg"], 0.45), "accent_dim", mix (gd["canvas"], gd["blue"], 0.25),
            "critical_bg", mix (gd["canvas"], gd["red"], 0.08), "urgent_bg", mix (gd["canvas"], gd["red"], 0.14),
            "teal", gd["cyan"], "yellow", gd["yellow"], "yellow_hi", gd["orange"], "green", gd["green"], "green_hi", gd["green_b"],
            "blue", gd["blue"], "blue_hi", gd["blue_b"], "magenta", gd["purple"], "magenta_hi", gd["pink"],
            "cyan", gd["cyan"], "cyan_hi", gd["cyan_b"], "red", gd["red_a"], "red_hi", gd["red_b"], "red_dark", mix (gd["red"], BLACK, 0.2) }));
        var gl = dict ({ "canvas", "#ffffff", "inset", "#f6f8fa", "muted", "#eaeef2", "border", "#d0d7de", "neutral", "#afb8c1", "fgs", "#6e7781", "fgm", "#57606a", "fg", "#1f2328", "fgb", "#24292f",
            "blue", "#0969da", "blue_b", "#218bff", "green", "#1a7f37", "green_d", "#116329", "yellow", "#9a6700", "orange", "#bc4c00", "red", "#cf222e", "red_d", "#a40e26",
            "purple", "#8250df", "pink", "#bf3989", "cyan", "#1b7c83", "cyan_b", "#3192aa" });
        write ("github-light", "GitHub Light", "https://primer.style/foundations/color", "light", dict ({
            "shadow", mix (gl["fgm"], BLACK, 0.4), "crust", mix (gl["muted"], gl["border"], 0.4), "field", gl["inset"], "sidebar", mix (gl["canvas"], gl["inset"], 0.6), "base", gl["canvas"],
            "header", gl["inset"], "hover", gl["muted"], "border", gl["border"], "surface", mix (gl["border"], gl["neutral"], 0.4),
            "selection", mix (gl["canvas"], gl["blue"], 0.15), "border_hi", gl["neutral"], "black_hi", mix (gl["neutral"], gl["fgs"], 0.5),
            "overlay", mix (gl["fgs"], gl["neutral"], 0.2), "muted", gl["fgs"], "comment", gl["fgm"], "subtle", mix (gl["fgm"], gl["fg"], 0.5), "fg", gl["fg"],
            "bright", mix (gl["fg"], BLACK, 0.4), "white", BLACK,
            "accent", gl["blue"], "accent_hi", mix (gl["blue"], BLACK, 0.2), "accent_bg", mix (gl["canvas"], gl["blue"], 0.25), "accent_dim", mix (gl["canvas"], gl["blue"], 0.18),
            "critical_bg", mix (gl["canvas"], gl["red"], 0.07), "urgent_bg", mix (gl["canvas"], gl["red"], 0.13),
            "teal", gl["cyan"], "yellow", gl["yellow"], "yellow_hi", gl["orange"], "green", gl["green"], "green_hi", gl["green_d"],
            "blue", gl["blue"], "blue_hi", gl["blue_b"], "magenta", gl["purple"], "magenta_hi", gl["pink"],
            "cyan", gl["cyan"], "cyan_hi", gl["cyan_b"], "red", gl["red"], "red_hi", gl["red_d"], "red_dark", gl["red_d"] }));

        // Flexoki — https://stephango.com/flexoki (dark uses the 400 accents, light the 600s)
        var fx = dict ({ "black", "#100f0f", "b950", "#1c1b1a", "b900", "#282726", "b850", "#343331", "b800", "#403e3c", "b700", "#575653", "b600", "#6f6e69", "b500", "#878580", "b300", "#b7b5ac",
            "b200", "#cecdc3", "b150", "#dad8ce", "b100", "#e6e4d9", "b50", "#f2f0e5", "paper", "#fffcf0" });
        var a4 = dict ({ "red", "#d14d41", "orange", "#da702c", "yellow", "#d0a215", "green", "#879a39", "cyan", "#3aa99f", "blue", "#4385be", "purple", "#8b7ec8", "magenta", "#ce5d97" });
        var a6 = dict ({ "red", "#af3029", "orange", "#bc5215", "yellow", "#ad8301", "green", "#66800b", "cyan", "#24837b", "blue", "#205ea6", "purple", "#5e409d", "magenta", "#a02f6f" });
        write ("flexoki-dark", "Flexoki Dark", "https://stephango.com/flexoki", "dark", dict ({
            "shadow", mix (fx["black"], BLACK, 0.5), "crust", mix (fx["black"], BLACK, 0.2), "field", fx["black"], "sidebar", mix (fx["black"], fx["b950"], 0.5), "base", fx["b950"],
            "header", mix (fx["b950"], fx["b900"], 0.5), "hover", fx["b900"], "border", fx["b850"], "surface", fx["b800"],
            "selection", mix (fx["b950"], a4["blue"], 0.22), "border_hi", mix (fx["b800"], fx["b700"], 0.5), "black_hi", fx["b700"],
            "overlay", mix (fx["b600"], fx["b500"], 0.5), "muted", fx["b600"], "comment", fx["b500"], "subtle", fx["b300"], "fg", fx["b200"],
            "bright", fx["b100"], "white", fx["paper"],
            "accent", a4["blue"], "accent_hi", mix (a4["blue"], WHITE, 0.25), "accent_bg", mix (fx["b950"], a4["blue"], 0.35), "accent_dim", mix (fx["b950"], a4["blue"], 0.25),
            "critical_bg", mix (fx["b950"], a4["red"], 0.08), "urgent_bg", mix (fx["b950"], a4["red"], 0.14),
            "teal", a4["cyan"], "yellow", a4["yellow"], "yellow_hi", a4["orange"], "green", a4["green"], "green_hi", mix (a4["green"], WHITE, 0.2),
            "blue", a4["blue"], "blue_hi", mix (a4["blue"], WHITE, 0.25), "magenta", a4["purple"], "magenta_hi", a4["magenta"],
            "cyan", a4["cyan"], "cyan_hi", mix (a4["cyan"], WHITE, 0.25), "red", a4["red"], "red_hi", mix (a4["red"], WHITE, 0.2), "red_dark", a6["red"] }));
        write ("flexoki-light", "Flexoki Light", "https://stephango.com/flexoki", "light", dict ({
            "shadow", mix (fx["b600"], BLACK, 0.4), "crust", fx["b100"], "field", fx["b50"], "sidebar", mix (fx["paper"], fx["b50"], 0.6), "base", fx["paper"],
            "header", mix (fx["paper"], fx["b50"], 0.5), "hover", fx["b50"], "border", fx["b150"], "surface", fx["b200"],
            "selection", mix (fx["paper"], a6["blue"], 0.15), "border_hi", mix (fx["b200"], fx["b300"], 0.5), "black_hi", fx["b300"],
            "overlay", mix (fx["b500"], fx["b300"], 0.25), "muted", fx["b500"], "comment", fx["b600"], "subtle", fx["b700"], "fg", fx["b900"],
            "bright", fx["b950"], "white", fx["black"],
            "accent", a6["blue"], "accent_hi", a4["blue"], "accent_bg", mix (fx["paper"], a6["blue"], 0.28), "accent_dim", mix (fx["paper"], a6["blue"], 0.18),
            "critical_bg", mix (fx["paper"], a6["red"], 0.07), "urgent_bg", mix (fx["paper"], a6["red"], 0.13),
            "teal", a6["cyan"], "yellow", a6["yellow"], "yellow_hi", a6["orange"], "green", a6["green"], "green_hi", mix (a6["green"], BLACK, 0.2),
            "blue", a6["blue"], "blue_hi", a4["blue"], "magenta", a6["purple"], "magenta_hi", a6["magenta"],
            "cyan", a6["cyan"], "cyan_hi", mix (a6["cyan"], BLACK, 0.2), "red", a6["red"], "red_hi", a4["red"], "red_dark", mix (a6["red"], BLACK, 0.12) }));

        // Monokai (classic) — https://monokai.pro/ (original TextMate theme by Wimer Hazenberg)
        palette ("monokai", "Monokai", "https://monokai.pro/", "dark", dict ({
            "deep", "#1e1f1c", "base", "#272822", "s1", "#3e3d32", "s2", "#49483e", "s3", "#5b5a4c", "s4", "#6f6d5c",
            "faint", "#75715e", "comment", "#90908a", "subtle", "#cfcfc2", "fg", "#f8f8f2",
            "accent", "#66d9ef", "red", "#f92672", "orange", "#fd971f", "yellow", "#e6db74", "green", "#a6e22e", "cyan", "#a1efe4",
            "blue", "#66d9ef", "magenta", "#ae81ff", "magenta_hi", "#f92672", "sel", "#49483e" }));

        // Night Owl — https://github.com/sdras/night-owl-vscode-theme
        palette ("night-owl", "Night Owl", "https://github.com/sdras/night-owl-vscode-theme", "dark", dict ({
            "deep", "#010e1a", "base", "#011627", "s1", "#0b2942", "s2", "#122d42", "s3", "#1d3b53", "s4", "#4b6479",
            "faint", "#4b6479", "comment", "#637777", "subtle", "#a7b3c4", "fg", "#d6deeb",
            "accent", "#82aaff", "red", "#ef5350", "orange", "#f78c6c", "yellow", "#ecc48d", "green", "#addb67", "cyan", "#7fdbca",
            "blue", "#82aaff", "magenta", "#c792ea", "magenta_hi", "#ff5874", "sel", "#1d3b53" }),
              dict ({ "green_hi", "#22da6e", "cyan_hi", "#21c7a8", "yellow_hi", "#ffeb95" }));

        // Palenight — https://github.com/whizkydee/vscode-palenight-theme (Material Theme)
        palette ("palenight", "Palenight", "https://github.com/whizkydee/vscode-palenight-theme", "dark", dict ({
            "deep", "#202331", "base", "#292d3e", "s1", "#32374d", "s2", "#3a3f58", "s3", "#444267", "s4", "#4e5579",
            "faint", "#676e95", "comment", "#7f85a3", "subtle", "#959dcb", "fg", "#a6accd",
            "accent", "#82aaff", "red", "#f07178", "orange", "#f78c6c", "yellow", "#ffcb6b", "green", "#c3e88d", "cyan", "#89ddff",
            "blue", "#82aaff", "magenta", "#c792ea", "magenta_hi", "#ff5370", "sel", "#3c435e" }));

        // Oxocarbon — https://github.com/nyoom-engineering/oxocarbon.nvim (IBM Carbon)
        palette ("oxocarbon", "Oxocarbon", "https://github.com/nyoom-engineering/oxocarbon.nvim", "dark", dict ({
            "deep", "#0f0f0f", "base", "#161616", "s1", "#262626", "s2", "#393939", "s3", "#525252", "s4", "#6f6f6f",
            "faint", "#6f6f6f", "comment", "#8d8d8d", "subtle", "#c6c6c6", "fg", "#dde1e6",
            "accent", "#78a9ff", "red", "#ee5396", "orange", "#ff7eb6", "yellow", "#ffe97b", "green", "#42be65", "cyan", "#08bdba",
            "blue", "#33b1ff", "magenta", "#be95ff", "magenta_hi", "#ff7eb6" }),
              dict ({ "cyan_hi", "#3ddbd9", "blue_hi", "#82cfff" }));

        // Rosé Pine Moon — https://rosepinetheme.com/palette
        palette ("rose-pine-moon", "Rosé Pine Moon", "https://rosepinetheme.com/palette", "dark", dict ({
            "deep", "#1d1b2c", "base", "#232136", "s1", "#2a273f", "s2", "#393552", "s3", "#44415a", "s4", "#56526e",
            "faint", "#6e6a86", "comment", "#908caa", "subtle", "#b9b6d2", "fg", "#e0def4",
            "accent", "#c4a7e7", "red", "#eb6f92", "orange", "#ea9a97", "yellow", "#f6c177", "green", "#3e8fb0", "cyan", "#9ccfd8",
            "blue", "#9ccfd8", "magenta", "#c4a7e7", "magenta_hi", "#ea9a97" }),
              dict ({ "green_hi", "#9ccfd8" }));

        // Duskfox / Terafox — https://github.com/EdenEast/nightfox.nvim
        palette ("duskfox", "Duskfox", "https://github.com/EdenEast/nightfox.nvim", "dark", dict ({
            "deep", "#191726", "base", "#232136", "s1", "#2d2a45", "s2", "#373354", "s3", "#4b4673", "s4", "#63577d",
            "faint", "#6e6a86", "comment", "#817c9c", "subtle", "#cdcbe0", "fg", "#e0def4",
            "accent", "#569fba", "red", "#eb6f92", "orange", "#ea9a97", "yellow", "#f6c177", "green", "#a3be8c", "cyan", "#9ccfd8",
            "blue", "#569fba", "magenta", "#c4a7e7", "magenta_hi", "#eb98c3", "sel", "#433c59", "accent_bg", "#63577d" }),
              dict ({ "red_hi", "#f083a2", "green_hi", "#b1d196", "blue_hi", "#65b1cd", "cyan_hi", "#a6dae3" }));
        palette ("terafox", "Terafox", "https://github.com/EdenEast/nightfox.nvim", "dark", dict ({
            "deep", "#0f1c1e", "base", "#152528", "s1", "#1d3337", "s2", "#254147", "s3", "#2d4f56", "s4", "#425e5e",
            "faint", "#587b7b", "comment", "#6d7f8b", "subtle", "#cbd9d8", "fg", "#e6eaea",
            "accent", "#5a93aa", "red", "#e85c51", "orange", "#ff8349", "yellow", "#fda47f", "green", "#7aa4a1", "cyan", "#a1cdd8",
            "blue", "#5a93aa", "magenta", "#ad5c7c", "magenta_hi", "#cb7985", "sel", "#293e40", "accent_bg", "#425e5e" }),
              dict ({ "red_hi", "#eb746b", "green_hi", "#8eb2af", "blue_hi", "#73a3b7", "cyan_hi", "#afd4de" }));

        // Gruvbox Material (dark, medium) — https://github.com/sainnhe/gruvbox-material
        palette ("gruvbox-material", "Gruvbox Material", "https://github.com/sainnhe/gruvbox-material", "dark", dict ({
            "deep", "#1d2021", "base", "#282828", "s1", "#32302f", "s2", "#3c3836", "s3", "#45403d", "s4", "#5a524c",
            "faint", "#7c6f64", "comment", "#928374", "subtle", "#a89984", "fg", "#d4be98",
            "accent", "#7daea3", "red", "#ea6962", "orange", "#e78a4e", "yellow", "#d8a657", "green", "#a9b665", "cyan", "#89b482",
            "blue", "#7daea3", "magenta", "#d3869b", "magenta_hi", "#e78a4e" }));

        // One Light (Atom) — https://github.com/atom/atom/tree/master/packages/one-light-syntax
        palette ("one-light", "One Light", "https://github.com/atom/atom/tree/master/packages/one-light-ui", "light", dict ({
            "deep", "#e5e5e6", "base", "#fafafa", "s1", "#f0f0f1", "s2", "#e5e5e6", "s3", "#d4d4d6", "s4", "#bfbfc2",
            "faint", "#a0a1a7", "comment", "#7f818a", "subtle", "#696c77", "fg", "#383a42",
            "accent", "#4078f2", "red", "#e45649", "orange", "#986801", "yellow", "#c18401", "green", "#50a14f", "cyan", "#0184bc",
            "blue", "#4078f2", "magenta", "#a626a4", "magenta_hi", "#ca1243" }));

        // Selenized Light — https://github.com/jan-warchol/selenized
        palette ("selenized-light", "Selenized Light", "https://github.com/jan-warchol/selenized", "light", dict ({
            "deep", "#e4dbc3", "base", "#fbf3db", "s1", "#f2ead1", "s2", "#ece3cc", "s3", "#d5cdb6", "s4", "#b9b2a0",
            "faint", "#909995", "comment", "#7e8a87", "subtle", "#53676d", "fg", "#3a4d53",
            "accent", "#0072d4", "red", "#d2212d", "orange", "#c25d1e", "yellow", "#ad8900", "green", "#489100", "cyan", "#009c8f",
            "blue", "#0072d4", "magenta", "#ca4898", "magenta_hi", "#8762c6" }),
              dict ({ "red_hi", "#cc1729", "green_hi", "#428b00", "blue_hi", "#006dce", "cyan_hi", "#00978a" }));

        // Nordfox / Dawnfox — https://github.com/EdenEast/nightfox.nvim
        palette ("nordfox", "Nordfox", "https://github.com/EdenEast/nightfox.nvim", "dark", dict ({
            "deep", "#232831", "base", "#2e3440", "s1", "#39404f", "s2", "#444c5e", "s3", "#4f6074", "s4", "#5a657d",
            "faint", "#60728a", "comment", "#7e8188", "subtle", "#abb1bb", "fg", "#cdcecf",
            "accent", "#81a1c1", "red", "#bf616a", "orange", "#c9826b", "yellow", "#ebcb8b", "green", "#a3be8c", "cyan", "#88c0d0",
            "blue", "#81a1c1", "magenta", "#b48ead", "magenta_hi", "#bf88bc", "sel", "#3e4a5b", "accent_bg", "#4f6074" }),
              dict ({ "red_hi", "#d06f79", "green_hi", "#b1d196", "blue_hi", "#8cafd2", "cyan_hi", "#93ccdc" }));
        palette ("dawnfox", "Dawnfox", "https://github.com/EdenEast/nightfox.nvim", "light", dict ({
            "deep", "#ebe5df", "base", "#faf4ed", "s1", "#f2ebe4", "s2", "#ebe0df", "s3", "#d8d3d8", "s4", "#bdbfc9",
            "faint", "#9893a5", "comment", "#797593", "subtle", "#625c87", "fg", "#575279",
            "accent", "#286983", "red", "#b4637a", "orange", "#d7827e", "yellow", "#ea9d34", "green", "#618774", "cyan", "#56949f",
            "blue", "#286983", "magenta", "#907aa9", "magenta_hi", "#d685af", "sel", "#d0d8d8" }));

        // Selenized Dark — https://github.com/jan-warchol/selenized
        palette ("selenized-dark", "Selenized Dark", "https://github.com/jan-warchol/selenized", "dark", dict ({
            "deep", "#0c3440", "base", "#103c48", "s1", "#184956", "s2", "#1f5260", "s3", "#2d5b69", "s4", "#4a6d75",
            "faint", "#72898f", "comment", "#8a9fa1", "subtle", "#adbcbc", "fg", "#cad8d9",
            "accent", "#4695f7", "red", "#fa5750", "orange", "#ed8649", "yellow", "#dbb32d", "green", "#75b938", "cyan", "#41c7b9",
            "blue", "#4695f7", "magenta", "#f275be", "magenta_hi", "#af88eb" }),
              dict ({ "red_hi", "#ff665c", "green_hi", "#84c747", "blue_hi", "#58a3ff", "cyan_hi", "#53d6c7" }));

        // Horizon — https://github.com/jolbol1/vscode-theme-horizon
        palette ("horizon", "Horizon", "https://github.com/jolbol1/vscode-theme-horizon", "dark", dict ({
            "deep", "#16161c", "base", "#1c1e26", "s1", "#232530", "s2", "#2e303e", "s3", "#3d4051", "s4", "#4b4e63",
            "faint", "#6c6f93", "comment", "#7f82a4", "subtle", "#bbbbbb", "fg", "#d5d8da",
            "accent", "#e95678", "red", "#e95678", "orange", "#fab795", "yellow", "#fac29a", "green", "#29d398", "cyan", "#59e1e3",
            "blue", "#26bbd9", "magenta", "#ee64ac", "magenta_hi", "#b877db" }),
              dict ({ "accent_hi", "#ec6a88", "red_hi", "#ec6a88", "green_hi", "#3fdaa4", "cyan_hi", "#6be4e6", "blue_hi", "#3fc4de" }));

        // Synthwave '84 — https://github.com/robb0wen/synthwave-vscode
        palette ("synthwave-84", "Synthwave '84", "https://github.com/robb0wen/synthwave-vscode", "dark", dict ({
            "deep", "#171520", "base", "#262335", "s1", "#2a2139", "s2", "#34294f", "s3", "#463465", "s4", "#495495",
            "faint", "#6d77b3", "comment", "#848bbd", "subtle", "#bbbbbb", "fg", "#f0eff1",
            "accent", "#ff7edb", "red", "#fe4450", "orange", "#f97e72", "yellow", "#fede5d", "green", "#72f1b8", "cyan", "#36f9f6",
            "blue", "#2ee2fa", "magenta", "#ff7edb", "magenta_hi", "#b893ce" }));

        // Cyberdream — https://github.com/scottmckendry/cyberdream.nvim
        palette ("cyberdream", "Cyberdream", "https://github.com/scottmckendry/cyberdream.nvim", "dark", dict ({
            "deep", "#101213", "base", "#16181a", "s1", "#1e2124", "s2", "#2a2e33", "s3", "#3c4048", "s4", "#4f5560",
            "faint", "#6b7385", "comment", "#7b8496", "subtle", "#c5c9d0", "fg", "#ffffff",
            "accent", "#5ea1ff", "red", "#ff6e5e", "orange", "#ffbd5e", "yellow", "#f1ff5e", "green", "#5eff6c", "cyan", "#5ef1ff",
            "blue", "#5ea1ff", "magenta", "#ff5ef1", "magenta_hi", "#bd5eff" }));

        // Ayu Dark — https://github.com/ayu-theme/ayu-colors
        palette ("ayu-dark", "Ayu Dark", "https://github.com/ayu-theme/ayu-colors", "dark", dict ({
            "deep", "#07090d", "base", "#0b0e14", "s1", "#131721", "s2", "#1b1f29", "s3", "#2d3640", "s4", "#3e4b59",
            "faint", "#565b66", "comment", "#6c7380", "subtle", "#acb6bf", "fg", "#bfbdb6",
            "accent", "#e6b450", "red", "#f07178", "orange", "#ff8f40", "yellow", "#ffb454", "green", "#aad94c", "cyan", "#95e6cb",
            "blue", "#59c2ff", "magenta", "#d2a6ff", "magenta_hi", "#f29668", "sel", "#1b3a5b" }));

        // Sonokai / Edge — https://github.com/sainnhe/sonokai, https://github.com/sainnhe/edge
        palette ("sonokai", "Sonokai", "https://github.com/sainnhe/sonokai", "dark", dict ({
            "deep", "#222327", "base", "#2c2e34", "s1", "#33353f", "s2", "#363944", "s3", "#3b3e48", "s4", "#414550",
            "faint", "#686e7e", "comment", "#7f8490", "subtle", "#b6b7b9", "fg", "#e2e2e3",
            "accent", "#76cce0", "red", "#fc5d7c", "orange", "#f39660", "yellow", "#e7c664", "green", "#9ed072", "cyan", "#76cce0",
            "blue", "#76cce0", "magenta", "#b39df3", "magenta_hi", "#fc5d7c" }));
        palette ("edge-dark", "Edge Dark", "https://github.com/sainnhe/edge", "dark", dict ({
            "deep", "#202023", "base", "#2c2e34", "s1", "#33353f", "s2", "#363944", "s3", "#3b3e48", "s4", "#414550",
            "faint", "#677080", "comment", "#758094", "subtle", "#a3abb7", "fg", "#c5cdd9",
            "accent", "#6cb6eb", "red", "#ec7279", "orange", "#deb974", "yellow", "#deb974", "green", "#a0c980", "cyan", "#5dbbc1",
            "blue", "#6cb6eb", "magenta", "#d38aea", "magenta_hi", "#ec7279" }));
        palette ("edge-light", "Edge Light", "https://github.com/sainnhe/edge", "light", dict ({
            "deep", "#dde2e7", "base", "#fafafa", "s1", "#eef1f4", "s2", "#e8ebf0", "s3", "#dde2e7", "s4", "#bac3cb",
            "faint", "#949cab", "comment", "#7f8899", "subtle", "#646a77", "fg", "#4b505b",
            "accent", "#5079be", "red", "#d05858", "orange", "#be7e05", "yellow", "#be7e05", "green", "#608e32", "cyan", "#3a8b84",
            "blue", "#5079be", "magenta", "#b05ccc", "magenta_hi", "#d05858" }));

        // Gruvbox Material Light (medium) — https://github.com/sainnhe/gruvbox-material
        palette ("gruvbox-material-light", "Gruvbox Material Light", "https://github.com/sainnhe/gruvbox-material", "light", dict ({
            "deep", "#eee0b7", "base", "#fbf1c7", "s1", "#f4e8be", "s2", "#eee0b7", "s3", "#e5d5ad", "s4", "#ddccab",
            "faint", "#a89984", "comment", "#928374", "subtle", "#7c6f64", "fg", "#654735",
            "accent", "#45707a", "red", "#c14a4a", "orange", "#c35e0a", "yellow", "#b47109", "green", "#6c782e", "cyan", "#4c7a5d",
            "blue", "#45707a", "magenta", "#945e80", "magenta_hi", "#c14a4a" }));

        // Alucard (Dracula's light theme) — https://draculatheme.com/spec
        palette ("alucard", "Alucard", "https://draculatheme.com/spec", "light", dict ({
            "deep", "#efeddc", "base", "#fffbeb", "s1", "#f5f2df", "s2", "#e6e3d1", "s3", "#cfcfde", "s4", "#b8b5a6",
            "faint", "#8f8a72", "comment", "#6c664b", "subtle", "#45403a", "fg", "#1f1f1f",
            "accent", "#644ac9", "red", "#cb3a2a", "orange", "#a34d14", "yellow", "#846e15", "green", "#14710a", "cyan", "#036a96",
            "blue", "#036a96", "magenta", "#644ac9", "magenta_hi", "#a3144d", "sel", "#cfcfde" }));

        // Doom One — https://github.com/doomemacs/themes
        palette ("doom-one", "Doom One", "https://github.com/doomemacs/themes", "dark", dict ({
            "deep", "#1b2229", "base", "#282c34", "s1", "#2e323b", "s2", "#3f444a", "s3", "#4b5059", "s4", "#5b6268",
            "faint", "#5b6268", "comment", "#73797e", "subtle", "#9ca0a4", "fg", "#bbc2cf",
            "accent", "#51afef", "red", "#ff6c6b", "orange", "#da8548", "yellow", "#ecbe7b", "green", "#98be65", "cyan", "#46d9ff",
            "blue", "#51afef", "magenta", "#c678dd", "magenta_hi", "#a9a1e1", "sel", "#3f444a" }));

        // Zenburn — https://github.com/jnurmine/Zenburn
        palette ("zenburn", "Zenburn", "https://github.com/jnurmine/Zenburn", "dark", dict ({
            "deep", "#2b2b2b", "base", "#3f3f3f", "s1", "#494949", "s2", "#4f4f4f", "s3", "#5f5f5f", "s4", "#6f6f6f",
            "faint", "#7f9f7f", "comment", "#8f8f8f", "subtle", "#c3c3b3", "fg", "#dcdccc",
            "accent", "#8cd0d3", "red", "#cc9393", "orange", "#dfaf8f", "yellow", "#f0dfaf", "green", "#7f9f7f", "cyan", "#93e0e3",
            "blue", "#8cd0d3", "magenta", "#dc8cc3", "magenta_hi", "#ec93d3" }),
              dict ({ "green_hi", "#bfebbf", "red_hi", "#dca3a3", "blue_hi", "#94bff3", "cyan_hi", "#a0edf0" }));

        // Iceberg — https://github.com/cocopon/iceberg.vim
        palette ("iceberg-dark", "Iceberg Dark", "https://github.com/cocopon/iceberg.vim", "dark", dict ({
            "deep", "#0f1117", "base", "#161821", "s1", "#1e2132", "s2", "#272c42", "s3", "#2e3244", "s4", "#444b71",
            "faint", "#6b7089", "comment", "#7c8095", "subtle", "#a3a5b1", "fg", "#c6c8d1",
            "accent", "#84a0c6", "red", "#e27878", "orange", "#e2a478", "yellow", "#e2a478", "green", "#b4be82", "cyan", "#89b8c2",
            "blue", "#84a0c6", "magenta", "#a093c7", "magenta_hi", "#ada0d3" }),
              dict ({ "red_hi", "#e98989", "green_hi", "#c0ca8e", "blue_hi", "#91acd1", "cyan_hi", "#95c4ce" }));
        palette ("iceberg-light", "Iceberg Light", "https://github.com/cocopon/iceberg.vim", "light", dict ({
            "deep", "#dcdfe7", "base", "#e8e9ec", "s1", "#dfe1e8", "s2", "#d2d4de", "s3", "#c6c8d1", "s4", "#a5a9b9",
            "faint", "#8389a3", "comment", "#737a96", "subtle", "#525770", "fg", "#33374c",
            "accent", "#2d539e", "red", "#cc517a", "orange", "#c57339", "yellow", "#c57339", "green", "#668e3d", "cyan", "#3f83a6",
            "blue", "#2d539e", "magenta", "#7759b4", "magenta_hi", "#cc517a" }));

        // Melange — https://github.com/savq/melange-nvim
        palette ("melange", "Melange", "https://github.com/savq/melange-nvim", "dark", dict ({
            "deep", "#201d1b", "base", "#292522", "s1", "#34302c", "s2", "#403a36", "s3", "#4d4641", "s4", "#867462",
            "faint", "#867462", "comment", "#968673", "subtle", "#c1a78e", "fg", "#ece1d7",
            "accent", "#e49b5d", "red", "#d47766", "orange", "#e49b5d", "yellow", "#ebc06d", "green", "#85b695", "cyan", "#89b3b6",
            "blue", "#a3a9ce", "magenta", "#cf9bc2", "magenta_hi", "#b380b0" }));

        // Carbonfox — https://github.com/EdenEast/nightfox.nvim
        palette ("carbonfox", "Carbonfox", "https://github.com/EdenEast/nightfox.nvim", "dark", dict ({
            "deep", "#0c0c0c", "base", "#161616", "s1", "#252525", "s2", "#353535", "s3", "#484848", "s4", "#535353",
            "faint", "#6e6f70", "comment", "#808080", "subtle", "#b6b8bb", "fg", "#f2f4f8",
            "accent", "#78a9ff", "red", "#ee5396", "orange", "#3ddbd9", "yellow", "#08bdba", "green", "#25be6a", "cyan", "#33b1ff",
            "blue", "#78a9ff", "magenta", "#be95ff", "magenta_hi", "#ff7eb6", "sel", "#2a2a2a" }));

        // Poimandres — https://github.com/drcmda/poimandres-theme
        palette ("poimandres", "Poimandres", "https://github.com/drcmda/poimandres-theme", "dark", dict ({
            "deep", "#171922", "base", "#1b1e28", "s1", "#252b37", "s2", "#303340", "s3", "#3a3f50", "s4", "#506477",
            "faint", "#506477", "comment", "#767c9d", "subtle", "#a6accd", "fg", "#e4f0fb",
            "accent", "#5de4c7", "red", "#d0679d", "orange", "#fcc5e9", "yellow", "#fffac2", "green", "#5de4c7", "cyan", "#89ddff",
            "blue", "#add7ff", "magenta", "#fae4fc", "magenta_hi", "#f087bd", "sel", "#303340" }));

        // Monokai Pro — https://monokai.pro/
        palette ("monokai-pro", "Monokai Pro", "https://monokai.pro/", "dark", dict ({
            "deep", "#221f22", "base", "#2d2a2e", "s1", "#363337", "s2", "#403e41", "s3", "#5b595c", "s4", "#727072",
            "faint", "#727072", "comment", "#939293", "subtle", "#c1c0c0", "fg", "#fcfcfa",
            "accent", "#ffd866", "red", "#ff6188", "orange", "#fc9867", "yellow", "#ffd866", "green", "#a9dc76", "cyan", "#78dce8",
            "blue", "#78dce8", "magenta", "#ab9df2", "magenta_hi", "#ff6188", "sel", "#403e41" }));

        // Tomorrow / Tomorrow Night — https://github.com/chriskempson/tomorrow-theme
        palette ("tomorrow-night", "Tomorrow Night", "https://github.com/chriskempson/tomorrow-theme", "dark", dict ({
            "deep", "#161719", "base", "#1d1f21", "s1", "#282a2e", "s2", "#373b41", "s3", "#4b5057", "s4", "#5a5f66",
            "faint", "#737573", "comment", "#969896", "subtle", "#b4b7b4", "fg", "#c5c8c6",
            "accent", "#81a2be", "red", "#cc6666", "orange", "#de935f", "yellow", "#f0c674", "green", "#b5bd68", "cyan", "#8abeb7",
            "blue", "#81a2be", "magenta", "#b294bb", "magenta_hi", "#cc6666", "sel", "#373b41" }));
        palette ("tomorrow", "Tomorrow", "https://github.com/chriskempson/tomorrow-theme", "light", dict ({
            "deep", "#e0e0e0", "base", "#ffffff", "s1", "#efefef", "s2", "#e0e0e0", "s3", "#d6d6d6", "s4", "#b9b9b9",
            "faint", "#a5a7a3", "comment", "#8e908c", "subtle", "#6e6e6d", "fg", "#4d4d4c",
            "accent", "#4271ae", "red", "#c82829", "orange", "#f5871f", "yellow", "#eab700", "green", "#718c00", "cyan", "#3e999f",
            "blue", "#4271ae", "magenta", "#8959a8", "magenta_hi", "#c82829", "sel", "#d6d6d6" }));

        // Ayu Mirage / Ayu Light — https://github.com/ayu-theme/ayu-colors
        palette ("ayu-mirage", "Ayu Mirage", "https://github.com/ayu-theme/ayu-colors", "dark", dict ({
            "deep", "#171b24", "base", "#1f2430", "s1", "#242936", "s2", "#2d3446", "s3", "#3a4254", "s4", "#4c566a",
            "faint", "#6c7a8b", "comment", "#7f8ba0", "subtle", "#b8b6ae", "fg", "#cccac2",
            "accent", "#ffcc66", "red", "#f28779", "orange", "#ffa659", "yellow", "#ffd173", "green", "#d5ff80", "cyan", "#95e6cb",
            "blue", "#73d0ff", "magenta", "#dfbfff", "magenta_hi", "#f29e74", "sel", "#33415e" }));
        palette ("ayu-light", "Ayu Light", "https://github.com/ayu-theme/ayu-colors", "light", dict ({
            "deep", "#e7eaed", "base", "#fcfcfc", "s1", "#f3f4f5", "s2", "#e7eaed", "s3", "#d8dce1", "s4", "#c0c5cb",
            "faint", "#adaeb1", "comment", "#8a9199", "subtle", "#6c7379", "fg", "#5c6166",
            "accent", mix ("#ffaa33", BLACK, 0.3), "red", "#f07171", "orange", "#fa8d3e", "yellow", "#f2ae49", "green", "#86b300", "cyan", "#4cbf99",
            "blue", "#399ee6", "magenta", "#a37acc", "magenta_hi", "#ed9366", "accent_bg", "#ffd9a3" }),
              dict ({ "accent_hi", "#fa8d3e" }));

        // GitHub Dark Dimmed — https://primer.style/primitives
        palette ("github-dark-dimmed", "GitHub Dark Dimmed", "https://primer.style/primitives", "dark", dict ({
            "deep", "#1c2128", "base", "#22272e", "s1", "#2d333b", "s2", "#373e47", "s3", "#444c56", "s4", "#545d68",
            "faint", "#636e7b", "comment", "#768390", "subtle", "#909dab", "fg", "#adbac7",
            "accent", "#539bf5", "red", "#f47067", "orange", "#f69d50", "yellow", "#c69026", "green", "#57ab5a", "cyan", "#39c5cf",
            "blue", "#539bf5", "magenta", "#b083f0", "magenta_hi", "#e275ad" }),
              dict ({ "red_hi", "#ff938a", "green_hi", "#6bc46d", "blue_hi", "#6cb6ff", "cyan_hi", "#56d4dd", "accent_hi", "#6cb6ff" }));

        // Moonfly — https://github.com/bluz71/vim-moonfly-colors
        palette ("moonfly", "Moonfly", "https://github.com/bluz71/vim-moonfly-colors", "dark", dict ({
            "deep", "#000000", "base", "#080808", "s1", "#1c1c1c", "s2", "#262626", "s3", "#323437", "s4", "#4e4e4e",
            "faint", "#626262", "comment", "#808080", "subtle", "#9e9e9e", "fg", "#bdbdbd",
            "accent", "#80a0ff", "red", "#ff5d5d", "orange", "#de935f", "yellow", "#e3c78a", "green", "#8cc85f", "cyan", "#79dac8",
            "blue", "#80a0ff", "magenta", "#cf87e8", "magenta_hi", "#ff5189" }),
              dict ({ "green_hi", "#36c692", "blue_hi", "#74b2ff", "red_hi", "#ff5189" }));

        // Oceanic Next — https://github.com/voronianski/oceanic-next-color-scheme
        palette ("oceanic-next", "Oceanic Next", "https://github.com/voronianski/oceanic-next-color-scheme", "dark", dict ({
            "deep", "#14232b", "base", "#1b2b34", "s1", "#26353e", "s2", "#343d46", "s3", "#4f5b66", "s4", "#65737e",
            "faint", "#65737e", "comment", "#7d8b96", "subtle", "#a7adba", "fg", "#c0c5ce",
            "accent", "#6699cc", "red", "#ec5f67", "orange", "#f99157", "yellow", "#fac863", "green", "#99c794", "cyan", "#5fb3b3",
            "blue", "#6699cc", "magenta", "#c594c5", "magenta_hi", "#ab7967", "sel", "#343d46" }));

        // Modus Vivendi / Operandi — https://protesilaos.com/emacs/modus-themes
        palette ("modus-vivendi", "Modus Vivendi", "https://protesilaos.com/emacs/modus-themes", "dark", dict ({
            "deep", "#000000", "base", "#000000", "s1", "#1e1e1e", "s2", "#303030", "s3", "#535353", "s4", "#646464",
            "faint", "#757575", "comment", "#989898", "subtle", "#c6c6c6", "fg", "#ffffff",
            "accent", "#2fafff", "red", "#ff5f59", "orange", "#fec43f", "yellow", "#d0bc00", "green", "#44bc44", "cyan", "#00d3d0",
            "blue", "#2fafff", "magenta", "#feacd0", "magenta_hi", "#b6a0ff", "sel", "#2f3849" }));
        palette ("modus-operandi", "Modus Operandi", "https://protesilaos.com/emacs/modus-themes", "light", dict ({
            "deep", "#e0e0e0", "base", "#ffffff", "s1", "#f2f2f2", "s2", "#e0e0e0", "s3", "#c4c4c4", "s4", "#9f9f9f",
            "faint", "#7f7f7f", "comment", "#595959", "subtle", "#3a3a3a", "fg", "#000000",
            "accent", "#0031a9", "red", "#a60000", "orange", "#a0132f", "yellow", "#6f5500", "green", "#006800", "cyan", "#005e8b",
            "blue", "#0031a9", "magenta", "#721045", "magenta_hi", "#531ab6", "sel", "#bdbdbd" }));

        // Material Ocean — https://github.com/material-theme/vsc-material-theme
        palette ("material-ocean", "Material Ocean", "https://github.com/material-theme/vsc-material-theme", "dark", dict ({
            "deep", "#090b10", "base", "#0f111a", "s1", "#1a1c25", "s2", "#1f2233", "s3", "#292d3e", "s4", "#464b5d",
            "faint", "#464b5d", "comment", "#676e95", "subtle", "#8f93a2", "fg", "#babed8",
            "accent", "#84ffff", "red", "#f07178", "orange", "#f78c6c", "yellow", "#ffcb6b", "green", "#c3e88d", "cyan", "#89ddff",
            "blue", "#82aaff", "magenta", "#c792ea", "magenta_hi", "#ff5370", "sel", "#1f2233" }));

        // Everblush — https://github.com/Everblush/everblush.nvim
        palette ("everblush", "Everblush", "https://github.com/Everblush/everblush.nvim", "dark", dict ({
            "deep", "#0f1517", "base", "#141b1e", "s1", "#1b2225", "s2", "#232a2d", "s3", "#2d3437", "s4", "#3b4245",
            "faint", "#5b6265", "comment", "#6f7679", "subtle", "#b3b9b8", "fg", "#dadada",
            "accent", "#67b0e8", "red", "#e57474", "orange", "#fcb163", "yellow", "#e5c76b", "green", "#8ccf7e", "cyan", "#6cbfbf",
            "blue", "#67b0e8", "magenta", "#c47fd5", "magenta_hi", "#e57474" }),
              dict ({ "red_hi", "#ef7e7e", "green_hi", "#96d988", "blue_hi", "#71baf2", "cyan_hi", "#74c7c7" }));

        // Light Owl (Night Owl's light theme) — https://github.com/sdras/night-owl-vscode-theme
        palette ("light-owl", "Light Owl", "https://github.com/sdras/night-owl-vscode-theme", "light", dict ({
            "deep", "#f0f0f0", "base", "#fbfbfb", "s1", "#f2f2f2", "s2", "#e0e7ea", "s3", "#d9d9d9", "s4", "#c0c4cc",
            "faint", "#989fb1", "comment", mix ("#989fb1", "#403f53", 0.3), "subtle", "#5f6577", "fg", "#403f53",
            "accent", "#288ed7", "red", "#de3d3b", "orange", "#aa0982", "yellow", "#daaa01", "green", "#08916a", "cyan", "#2aa298",
            "blue", "#288ed7", "magenta", "#d6438a", "magenta_hi", "#994cc3", "sel", "#e0e0e0" }));   // comment one step stronger

        // Material Darker / Lighter — https://github.com/material-theme/vsc-material-theme
        steps ("material-darker", "Material Darker", "https://github.com/material-theme/vsc-material-theme", "dark", "#212121", "#eeffff",
              H ("#f07178", "#f78c6c", "#ffcb6b", "#c3e88d", "#89ddff", "#82aaff", "#c792ea", "#ff5370"),
              null, { "accent", "#ff9800", "comment", mix ("#616161", "#eeffff", 0.2), "faint", "#616161", "sel", "#404040" });   // Material's #545454 comments are ~2:1: a step stronger
        steps ("material-lighter", "Material Lighter", "https://github.com/material-theme/vsc-material-theme", "light", "#fafafa", "#546e7a",
              H ("#e53935", "#f76d47", "#f6a434", "#91b859", "#39adb5", "#6182b8", "#7c4dff", "#ff5370"),
              null, { "accent", "#00a1b1", "comment", mix ("#90a4ae", "#546e7a", 0.45), "faint", "#90a4ae", "sel", "#e7e7e8" });   // comments a step stronger

        // Spacemacs — https://github.com/nashamri/spacemacs-theme
        // (themes whose syntax comments are coloured keep neutral UI comments: the role is faint UI text)
        steps ("spacemacs-dark", "Spacemacs Dark", "https://github.com/nashamri/spacemacs-theme", "dark", "#292b2e", "#b2b2b2",
              H ("#f2241f", "#e18254", "#b1951d", "#67b11d", "#2d9574", "#4f97d7", "#bc6ec5", "#a45bad"),
              null, { "accent", "#bc6ec5", "deep", "#212026", "s1", "#34323e", "comment", mix ("#292b2e", "#b2b2b2", 0.62) });
        steps ("spacemacs-light", "Spacemacs Light", "https://github.com/nashamri/spacemacs-theme", "light", "#fbf8ef", "#655370",
              H ("#f2241f", "#e18254", "#b1951d", "#67b11d", "#2d9574", "#3a81c3", "#6c3163", "#a45bad"),
              null, { "accent", "#6c3163", "deep", "#efeae9", "s1", "#f4f0e5", "comment", mix ("#fbf8ef", "#655370", 0.68) });

        // Darcula (JetBrains) — https://plugins.jetbrains.com/plugin/12275-dracula-theme (IntelliJ default dark)
        steps ("darcula", "Darcula", "https://www.jetbrains.com/help/idea/user-interface-themes.html", "dark", "#2b2b2b", "#a9b7c6",
              H ("#ff6b68", "#cc7832", "#ffc66d", "#6a8759", "#299999", "#6897bb", "#9876aa", "#cc7832"),
              null, { "accent", "#4a88c7", "comment", "#808080", "s1", "#313335", "s2", "#3c3f41", "sel", "#214283" });

        // Mellow — https://github.com/mellow-theme/mellow.nvim
        steps ("mellow", "Mellow", "https://github.com/mellow-theme/mellow.nvim", "dark", "#161617", "#c9c7cd",
              H ("#f5a191", "#e6b99d", "#e6b99d", "#90b99f", "#ea83a5", "#aca1cf", "#e29eca", "#f5a191"),
              null, { "accent", "#aca1cf", "comment", "#757581", "s1", "#1b1b1d", "s2", "#2a2a2d", "s3", "#3e3e43", "s4", "#57575f" });

        // Base16 Eighties — https://github.com/chriskempson/base16
        steps ("eighties", "Eighties", "https://github.com/chriskempson/base16", "dark", "#2d2d2d", "#d3d0c8",
              H ("#f2777a", "#f99157", "#ffcc66", "#99cc99", "#66cccc", "#6699cc", "#cc99cc", "#d27b53"),
              null, { "s1", "#393939", "s2", "#515151", "s4", "#747369", "comment", "#a09f93", "sel", "#515151" });

        // Srcery — https://srcery.sh/
        steps ("srcery", "Srcery", "https://srcery.sh/", "dark", "#1c1b19", "#fce8c3",
              H ("#ef2f27", "#ff5f00", "#fbb829", "#519f50", "#0aaeb3", "#2c78bf", "#e02c6d", "#ff5c8f"),
              dict ({ "red_hi", "#f75341", "green_hi", "#98bc37", "blue_hi", "#68a8e4", "cyan_hi", "#2be4d0" }),
              { "accent", "#fbb829", "deep", "#121212", "comment", "#918175", "sel", "#303030" });

        // Gotham — https://github.com/whatyouhide/vim-gotham
        steps ("gotham", "Gotham", "https://github.com/whatyouhide/vim-gotham", "dark", "#0c1014", "#99d1ce",
              H ("#c23127", "#d26937", "#edb443", "#2aa889", "#33859e", "#3d8fb8", "#888ca6", "#4e5166"),
              null, { "accent", "#2aa889", "s1", "#11151c", "s2", "#091f2e", "s3", "#0a3749", "s4", "#245361", "faint", "#245361", "comment", "#599cab" });

        // Jellybeans — https://github.com/nanotech/jellybeans.vim
        steps ("jellybeans", "Jellybeans", "https://github.com/nanotech/jellybeans.vim", "dark", "#151515", "#e8e8d3",
              H ("#cf6a4c", "#ffb964", "#fad07a", "#99ad6a", "#8fbfdc", "#8197bf", "#c6b6ee", "#f0a0c0"),
              null, { "comment", "#888888", "sel", "#404040" });

        // Embark — https://github.com/embark-theme/vim
        steps ("embark", "Embark", "https://github.com/embark-theme/vim", "dark", "#1e1c31", "#cbe3e7",
              H ("#f48fb1", "#f2b482", "#ffe6b3", "#a1efd3", "#87dfeb", "#91ddff", "#d4bfff", "#f02e6e"),
              null, { "accent", "#d4bfff", "deep", "#100e23", "s1", "#2d2b40", "s2", "#3e3859", "comment", "#8a889d" });

        // Vitesse — https://github.com/antfu/vscode-theme-vitesse
        steps ("vitesse-dark", "Vitesse Dark", "https://github.com/antfu/vscode-theme-vitesse", "dark", "#121212", "#dbd7ca",
              H ("#cb7676", "#c99076", "#e6cc77", "#4d9375", "#5eaab5", "#6394bf", "#d9739f", "#4c9a91"),
              null, { "accent", "#4d9375", "comment", "#758575" });
        steps ("vitesse-light", "Vitesse Light", "https://github.com/antfu/vscode-theme-vitesse", "light", "#ffffff", "#393a34",
              H ("#ab5959", "#b07d48", "#bda437", "#1e754f", "#2993a3", "#296aa3", "#a13865", "#2f798a"),
              null, { "accent", "#1e754f", "comment", "#7f8a7f" });

        // Andromeda — https://github.com/EliverLara/Andromeda
        steps ("andromeda", "Andromeda", "https://github.com/EliverLara/Andromeda", "dark", "#23262e", "#d5ced9",
              H ("#ee5d43", "#f39c12", "#ffe66d", "#96e072", "#00e8c6", "#7cb7ff", "#c74ded", "#ff00aa"),
              null, { "accent", "#00e8c6", "comment", "#a0a1a7" });

        // Shades of Purple — https://github.com/ahmadawais/shades-of-purple-vscode
        steps ("shades-of-purple", "Shades of Purple", "https://github.com/ahmadawais/shades-of-purple-vscode", "dark", "#2d2b55", "#ffffff",
              H ("#ff628c", "#ff9d00", "#fad000", "#a5ff90", "#9effff", "#7c9fff", "#b362ff", "#ff628c"),
              null, { "accent", "#fad000", "deep", "#1e1e3f" });

        // Panda — https://github.com/tinkertrain/panda-syntax-vscode
        steps ("panda", "Panda", "https://github.com/tinkertrain/panda-syntax-vscode", "dark", "#292a2b", "#e6e6e6",
              H ("#ff2c6d", "#ffb86c", "#ffcc95", "#19f9d8", "#6fc1ff", "#45a9f9", "#b084eb", "#ff75b5"),
              null, { "accent", "#19f9d8", "comment", "#757b8a" });

        // Snazzy — https://github.com/sindresorhus/hyper-snazzy
        steps ("snazzy", "Snazzy", "https://github.com/sindresorhus/hyper-snazzy", "dark", "#282a36", "#eff0eb",
              H ("#ff5c57", "#ff9f43", "#f3f99d", "#5af78e", "#9aedfe", "#57c7ff", "#ff6ac1", "#ff5c57"),
              null, { "accent", "#57c7ff", "comment", "#78787e" });

        // Selenized Black / White — https://github.com/jan-warchol/selenized
        steps ("selenized-black", "Selenized Black", "https://github.com/jan-warchol/selenized", "dark", "#181818", "#b9b9b9",
              H ("#ed4a46", "#e67f43", "#dbb32d", "#70b433", "#3fc5b7", "#368aeb", "#eb6eb7", "#a580e2"),
              dict ({ "red_hi", "#ff5e56", "green_hi", "#83c746", "blue_hi", "#4f9cfe", "cyan_hi", "#56d8c9" }),
              { "s1", "#252525", "s2", "#2c2c2c", "s3", "#3b3b3b", "faint", "#777777", "comment", "#868686", "subtle", "#a3a3a3" });
        steps ("selenized-white", "Selenized White", "https://github.com/jan-warchol/selenized", "light", "#ffffff", "#474747",
              H ("#d6000c", "#d04a00", "#c49700", "#1d9700", "#00ad9c", "#0064e4", "#dd0f9d", "#7f51d6"),
              dict ({ "red_hi", "#bf0000", "green_hi", "#008400", "blue_hi", "#0054cf", "cyan_hi", "#009a8a" }),
              { "s1", "#f4f4f4", "s2", "#ebebeb", "s3", "#cdcdcd", "faint", "#878787", "comment", "#777777", "subtle", "#5a5a5a" });

        // Melange Light — https://github.com/savq/melange-nvim
        steps ("melange-light", "Melange Light", "https://github.com/savq/melange-nvim", "light", "#f1f1f1", "#54433a",
              H ("#bf0021", "#bc5c00", "#a06d00", "#3a684a", "#3d6568", "#465aa4", "#904180", "#c77b8b"),
              null, { "accent", "#bc5c00", "s1", "#e9e1db", "s2", "#d9d3ce", "comment", "#7d6658" });

        // Zenbones — https://github.com/zenbones-theme/zenbones.nvim
        steps ("zenbones-light", "Zenbones Light", "https://github.com/zenbones-theme/zenbones.nvim", "light", "#f0edec", "#2c363c",
              H ("#a8334c", "#944927", "#944927", "#4f6c31", "#3b8992", "#286486", "#88507d", "#a8334c"),
              null, { "comment", "#88807c" });
        steps ("zenbones-dark", "Zenbones Dark", "https://github.com/zenbones-theme/zenbones.nvim", "dark", "#1c1917", "#b4bdc3",
              H ("#de6e7c", "#b77e64", "#b77e64", "#819b69", "#66a5ad", "#6099c0", "#b279a7", "#de6e7c"),
              null, { "comment", "#6e6763" });

        // Aura — https://github.com/daltonmenezes/aura-theme
        steps ("aura", "Aura", "https://github.com/daltonmenezes/aura-theme", "dark", "#15141b", "#edecee",
              H ("#ff6767", "#ffca85", "#ffca85", "#61ffca", "#61ffca", "#82e2ff", "#a277ff", "#f694ff"),
              null, { "accent", "#a277ff", "comment", "#6d6d6d" });

        // Cobalt2 — https://github.com/wesbos/cobalt2-vscode
        steps ("cobalt2", "Cobalt2", "https://github.com/wesbos/cobalt2-vscode", "dark", "#193549", "#ffffff",
              H ("#ff628c", "#ff9d00", "#ffc600", "#3ad900", "#80fcff", "#0088ff", "#fb94ff", "#ff628c"),
              null, { "accent", "#ffc600", "deep", "#122738", "s1", "#1f4662" });

        // Hardhacker — https://github.com/hardhackerlabs/theme-vim
        steps ("hardhacker", "Hardhacker", "https://github.com/hardhackerlabs/theme-vim", "dark", "#282433", "#eee9fc",
              H ("#e965a5", "#ebde76", "#ebde76", "#b1f2a7", "#b3f4f3", "#b1baf4", "#e192ef", "#e965a5"),
              null, { "accent", "#e192ef", "comment", "#938aad" });

        // Bamboo — https://github.com/ribru17/bamboo.nvim
        steps ("bamboo", "Bamboo", "https://github.com/ribru17/bamboo.nvim", "dark", "#252623", "#f1e9d2",
              H ("#e75a7c", "#ff9966", "#dbb651", "#8fb573", "#70c2be", "#57a5e5", "#aaaaff", "#ff9999"),
              null, { "accent", "#8fb573", "comment", "#838781" });

        // Challenger Deep — https://challenger-deep-theme.github.io/
        steps ("challenger-deep", "Challenger Deep", "https://challenger-deep-theme.github.io/", "dark", "#1e1c31", "#cbe1e7",
              H ("#ff8080", "#ffb378", "#ffe9aa", "#95ffa4", "#aaffe4", "#91ddff", "#c991e1", "#ff5458"),
              dict ({ "green_hi", "#62d196", "blue_hi", "#65b2ff", "cyan_hi", "#63f2f1" }),
              { "accent", "#91ddff", "deep", "#100e23", "s1", "#2b2a3e", "s2", "#3e3859" });

        // Gruber Darker — https://github.com/rexim/gruber-darker-theme
        steps ("gruber-darker", "Gruber Darker", "https://github.com/rexim/gruber-darker-theme", "dark", "#181818", "#e4e4ef",
              H ("#f43841", "#cc8c3c", "#ffdd33", "#73c936", "#95a99f", "#96a6c8", "#9e95c7", "#ff4f58"),
              null, { "accent", "#ffdd33", "deep", "#101010", "s1", "#282828", "s2", "#453d41", "s3", "#484848", "s4", "#52494e" });

        // PaperColor Light — https://github.com/NLKNguyen/papercolor-theme
        steps ("papercolor-light", "PaperColor Light", "https://github.com/NLKNguyen/papercolor-theme", "light", "#eeeeee", "#444444",
              H ("#af0000", "#d75f00", "#d75f00", "#008700", "#005f87", "#0087af", "#8700af", "#d70087"),
              null, { "accent", "#0087af", "comment", "#878787", "sel", "#d0d0d0" });

        // Light+ (VS Code's classic light theme) — https://github.com/microsoft/vscode
        steps ("light-plus", "Light+", "https://github.com/microsoft/vscode/tree/main/extensions/theme-defaults", "light", "#ffffff", "#000000",
              H ("#cd3131", "#a31515", "#795e26", "#008000", "#267f99", "#0000ff", "#af00db", "#001080"),
              null, { "accent", "#0066b8", "comment", "#6a737d", "sel", "#add6ff" });

        // Dark+ (VS Code's classic dark theme, Light+'s pair) — https://github.com/microsoft/vscode
        steps ("dark-plus", "Dark+", "https://github.com/microsoft/vscode/tree/main/extensions/theme-defaults", "dark", "#1e1e1e", "#d4d4d4",
              H ("#f44747", "#ce9178", "#dcdcaa", "#6a9955", "#4ec9b0", "#569cd6", "#c586c0", "#9cdcfe"),
              null, { "deep", "#181818", "s1", "#252526", "s2", "#303031", "s3", "#3a3d41", "comment", "#9d9d9d", "sel", "#264f78" });

        // Monokai Pro's filters — https://monokai.pro/ (values from loctvl842/monokai-pro.nvim)
        monokai_pro ("monokai-pro-octagon", "Monokai Pro Octagon", "dark",
              "161821 1e1f2b 282a3a eaf2f1 ff657a ff9b5e ffd76d bad761 9cd1bb c39ac9 b2b9bd 888d94 696d77 535763 3a3d4b");
        monokai_pro ("monokai-pro-machine", "Monokai Pro Machine", "dark",
              "161b1e 1d2528 273136 f2fffc ff6d7e ffb270 ffed72 a2e57b 7cd5f1 baa0f8 b8c4c3 8b9798 6b7678 545f62 3a4449");
        monokai_pro ("monokai-pro-ristretto", "Monokai Pro Ristretto", "dark",
              "191515 211c1c 2c2525 fff1f3 fd6883 f38d70 f9cc6c adda78 85dacc a8a9eb c3b7b8 948a8b 72696a 5b5353 403838");
        monokai_pro ("monokai-pro-spectrum", "Monokai Pro Spectrum", "dark",
              "131313 191919 222222 f7f1ff fc618d fd9353 fce566 7bd88f 5ad4e6 948ae3 bab6c0 8b888f 69676c 525053 363537");
        monokai_pro ("monokai-pro-light", "Monokai Pro Light", "light",
              "d3cdcc ede7e5 faf4f2 29242a e14775 e16032 cc7a0a 269d69 1c8ca8 7058be 706b6e 918c8e a59fa0 bfb9ba d3cdcc");

        // Bluloco — https://github.com/uloco/bluloco.nvim (syntax colours as the hues; comments are the faint text)
        steps ("bluloco-dark", "Bluloco Dark", "https://github.com/uloco/bluloco.nvim", "dark", "#282c34", "#abb2bf",
              H ("#ff2e3f", "#ff936a", "#f9c859", "#3fc56b", "#5fb9bc", "#10b1fe", "#ff78f8", "#9f7efe"),
              dict ({ "red_hi", "#ff637f" }),
              { "accent", "#3691ff", "deep", "#21242d", "faint", "#636d83", "sel", "#274670" });
        steps ("bluloco-light", "Bluloco Light", "https://github.com/uloco/bluloco.nvim", "light", "#f9f9f9", "#383a42",
              H ("#d52753", "#df631c", "#c5a332", "#23974a", "#047485", "#0098dd", "#ce33c0", "#823ff1"),
              null, { "accent", "#275fe4", "deep", "#ecedee", "faint", "#a0a1a7", "sel", "#d2ecff" });   // #0099e1, its primary, is ~3:1 as a fill: its other blue

        // Nordic — https://github.com/AlexvZyl/nordic.nvim
        palette ("nordic", "Nordic", "https://github.com/AlexvZyl/nordic.nvim", "dark", dict ({
            "deep", "#191d24", "base", "#242933", "s1", "#2e3440", "s2", "#3b4252", "s3", "#434c5e", "s4", "#4c566a",
            "faint", "#60728a", "comment", mix ("#60728a", "#bbc3d4", 0.35), "subtle", mix ("#60728a", "#bbc3d4", 0.7), "fg", "#bbc3d4",
            "accent", "#81a1c1", "red", "#bf616a", "orange", "#d08770", "yellow", "#ebcb8b", "green", "#a3be8c", "cyan", "#8fbcbb",
            "blue", "#81a1c1", "magenta", "#b48ead", "magenta_hi", "#be9db8" }),
              dict ({ "red_hi", "#c5727a", "green_hi", "#b1c89d", "blue_hi", "#88c0d0", "cyan_hi", "#9fc6c5" }));

        // Tomorrow Night Blue / Bright — https://github.com/chriskempson/tomorrow-theme
        palette ("tomorrow-night-blue", "Tomorrow Night Blue", "https://github.com/chriskempson/tomorrow-theme", "dark", dict ({
            "deep", mix ("#002451", BLACK, 0.3), "base", "#002451", "s1", "#00346e", "s2", "#003f8e", "s3", mix ("#003f8e", "#7285b7", 0.35), "s4", mix ("#003f8e", "#7285b7", 0.6),
            "faint", mix ("#7285b7", "#002451", 0.2), "comment", "#7285b7", "subtle", mix ("#7285b7", "#ffffff", 0.5), "fg", "#ffffff",
            "accent", "#bbdaff", "red", "#ff9da4", "orange", "#ffc58f", "yellow", "#ffeead", "green", "#d1f1a9", "cyan", "#99ffff",
            "blue", "#bbdaff", "magenta", "#ebbbff", "magenta_hi", "#ff9da4", "sel", "#003f8e" }));
        palette ("tomorrow-night-bright", "Tomorrow Night Bright", "https://github.com/chriskempson/tomorrow-theme", "dark", dict ({
            "deep", "#000000", "base", "#000000", "s1", "#2a2a2a", "s2", "#424242", "s3", mix ("#424242", "#969896", 0.3), "s4", mix ("#424242", "#969896", 0.55),
            "faint", mix ("#969896", "#000000", 0.2), "comment", "#969896", "subtle", mix ("#969896", "#eaeaea", 0.5), "fg", "#eaeaea",
            "accent", "#7aa6da", "red", "#d54e53", "orange", "#e78c45", "yellow", "#e7c547", "green", "#b9ca4a", "cyan", "#70c0b1",
            "blue", "#7aa6da", "magenta", "#c397d8", "magenta_hi", "#d54e53", "sel", "#424242" }));

        // Apprentice — https://github.com/romainl/Apprentice (its brighter terminal colours as the hues)
        palette ("apprentice", "Apprentice", "https://github.com/romainl/Apprentice", "dark", dict ({
            "deep", "#1c1c1c", "base", "#262626", "s1", "#303030", "s2", "#444444", "s3", "#585858", "s4", "#6c6c6c",
            "faint", "#6c6c6c", "comment", mix ("#6c6c6c", "#bcbcbc", 0.35), "subtle", mix ("#6c6c6c", "#bcbcbc", 0.7), "fg", "#bcbcbc",
            "accent", "#87afd7", "red", "#af5f5f", "orange", "#ff8700", "yellow", "#ffffaf", "green", "#87af87", "cyan", "#5fafaf",
            "blue", "#87afd7", "magenta", "#8787af", "magenta_hi", mix ("#8787af", WHITE, 0.2) }));

        // Badwolf — https://github.com/sjl/badwolf
        palette ("badwolf", "Badwolf", "https://github.com/sjl/badwolf", "dark", dict ({
            "deep", "#141413", "base", "#1c1b1a", "s1", "#242321", "s2", "#35322d", "s3", "#45413b", "s4", "#666462",
            "faint", "#857f78", "comment", "#998f84", "subtle", "#d9cec3", "fg", "#f8f6f2",
            "accent", "#0a9dff", "red", "#ff2c4b", "orange", "#ffa724", "yellow", "#fade3e", "green", "#aeee00", "cyan", "#8cffba",
            "blue", "#0a9dff", "magenta", "#ff9eb8", "magenta_hi", mix ("#ff9eb8", WHITE, 0.2), "sel", "#45413b" }));
        string B16 = "https://github.com/tinted-theming/schemes";

        // Atelier — https://atelierbram.github.io/syntax-highlighting/atelier-schemes/ (base16 schemes)
        string ATELIER = "https://github.com/atelierbram/syntax-highlighting";
        base16 ("atelier-dune", "Atelier Dune", ATELIER, "dark",
              "20201d 292824 6e6b5e 7d7a68 999580 a6a28c e8e4cf fefbec d73737 b65611 ae9513 60ac39 1fad83 6684e1 b854d4 d43552", {});
        base16 ("atelier-dune-light", "Atelier Dune Light", ATELIER, "light",
              "fefbec e8e4cf a6a28c 999580 7d7a68 6e6b5e 292824 20201d d73737 b65611 ae9513 60ac39 1fad83 6684e1 b854d4 d43552", {});
        base16 ("atelier-lakeside", "Atelier Lakeside", ATELIER, "dark",
              "161b1d 1f292e 516d7b 5a7b8c 7195a8 7ea2b4 c1e4f6 ebf8ff d22d72 935c25 8a8a0f 568c3b 2d8f6f 257fad 6b6bb8 b72dd2",
              { "accent", mix ("#257fad", WHITE, 0.2) });   // its blue lightened: ~4:1 as a fill under dark text
        base16 ("atelier-lakeside-light", "Atelier Lakeside Light", ATELIER, "light",
              "ebf8ff c1e4f6 7ea2b4 7195a8 5a7b8c 516d7b 1f292e 161b1d d22d72 935c25 8a8a0f 568c3b 2d8f6f 257fad 6b6bb8 b72dd2", {});
        base16 ("atelier-sulphurpool", "Atelier Sulphurpool", ATELIER, "dark",
              "202746 293256 5e6687 6b7394 898ea4 979db4 dfe2f1 f5f7ff c94922 c76b29 c08b30 ac9739 22a2c9 3d8fd1 6679cc 9c637a", {});

        // Twilight, Railscasts, Paraíso, Chalk — base16 schemes (https://github.com/tinted-theming/schemes);
        // their base02 is a dark selection colour, so base03 is the step before the text
        base16 ("twilight", "Twilight", B16, "dark",
              "1e1e1e 323537 464b50 5f5a60 838184 a7a7a7 c3c3c3 ffffff cf6a4c cda869 f9ee98 8f9d6a afc4db 7587a6 9b859d 9b703f",
              { "s2", "#464b50", "s3", mix ("#464b50", "#5f5a60", 0.5), "s4", "#5f5a60", "faint", mix ("#5f5a60", "#838184", 0.4), "sel", "#464b50" });
        base16 ("railscasts", "Railscasts", B16, "dark",
              "2b2b2b 272935 3a4055 5a647e d4cfc9 e6e1dc f4f1ed f9f7f3 da4939 cc7833 ffc66d a5c261 519f50 6d9cbe b6b3eb bc9458",
              { "s1", mix ("#2b2b2b", "#3a4055", 0.4), "s2", "#3a4055", "s3", mix ("#3a4055", "#5a647e", 0.5), "s4", "#5a647e",
                  "faint", mix ("#5a647e", "#d4cfc9", 0.2), "comment", mix ("#5a647e", "#d4cfc9", 0.45), "subtle", mix ("#5a647e", "#d4cfc9", 0.8),
                  "fg", "#e6e1dc", "sel", "#3a4055" });
        base16 ("paraiso", "Paraíso", B16, "dark",
              "2f1e2e 41323f 4f424c 776e71 8d8687 a39e9b b9b6b0 e7e9db ef6155 f99b15 fec418 48b685 5bc4bf 06b6ef 815ba4 e96ba8",
              { "s2", "#4f424c", "s3", mix ("#4f424c", "#776e71", 0.5), "s4", "#776e71", "sel", "#4f424c",
                  "magenta", "#e96ba8", "magenta_hi", "#815ba4" });   // its purple is ~3:1: the pink leads the gradient
        base16 ("chalk", "Chalk", B16, "dark",
              "151515 202020 303030 505050 b0b0b0 d0d0d0 e0e0e0 f5f5f5 fb9fb1 eda987 ddb26f acc267 12cfc0 6fc2ef e1a3ee deaf8f",
              { "s2", "#303030", "s3", mix ("#303030", "#505050", 0.5), "s4", "#505050", "faint", mix ("#505050", "#b0b0b0", 0.35),
                  "comment", mix ("#505050", "#b0b0b0", 0.6), "subtle", "#b0b0b0", "fg", "#d0d0d0", "sel", "#303030" });

        // Quiet Light (VS Code) — https://github.com/microsoft/vscode/tree/main/extensions/theme-quietlight
        steps ("quiet-light", "Quiet Light", "https://github.com/microsoft/vscode/tree/main/extensions/theme-quietlight", "light", "#f5f5f5", "#333333",
              H ("#aa3731", "#9c5d27", "#765500", "#448c27", mix ("#4ec1e5", BLACK, 0.3), "#4b69c6", "#7a3e9d", "#705697"),
              null, { "accent", "#705697", "deep", "#ededf5", "sel", "#c9d0d9" });   // its info blue deepened: ~2:1 on the pale bar

        // GitHub High Contrast — https://primer.style/foundations/color (values from projekt0n/github-nvim-theme)
        palette ("github-dark-high-contrast", "GitHub Dark High Contrast", "https://primer.style/foundations/color", "dark", dict ({
            "deep", "#010409", "base", "#0a0c10", "s1", "#272b33", "s2", "#525964", "s3", "#7a828e", "s4", "#9ea7b3",
            "faint", "#9ea7b3", "comment", "#bdc4cc", "subtle", "#d9dee3", "fg", "#f0f3f6",
            "accent", "#409eff", "red", "#ff9492", "orange", "#fe9a2d", "yellow", "#f0b72f", "green", "#26cd4d", "cyan", "#39c5cf",
            "blue", "#71b7ff", "magenta", "#cb9eff", "magenta_hi", "#ff8dc7" }),
              dict ({ "red_hi", "#ffb1af", "green_hi", "#4ae168", "blue_hi", "#91cbff", "cyan_hi", "#56d4dd" }));
        palette ("github-light-high-contrast", "GitHub Light High Contrast", "https://primer.style/foundations/color", "light", dict ({
            "deep", "#e7ecf0", "base", "#ffffff", "s1", "#e7ecf0", "s2", "#acb6c0", "s3", "#88929d", "s4", "#66707b",
            "faint", "#66707b", "comment", "#4b535d", "subtle", "#343b43", "fg", "#0e1116",
            "accent", "#0349b4", "red", "#a0111f", "orange", "#873800", "yellow", "#744500", "green", "#055d20", "cyan", "#1b7c83",
            "blue", "#0349b4", "magenta", "#622cbc", "magenta_hi", "#971368" }),
              dict ({ "red_hi", "#86061d" }));
    }

    public int main (string[] args) {
        foreach (unowned string a in args[1:args.length]) {
            if (a == "-h" || a == "--help") {
                stdout.printf ("%s\n", HELP);
                return 0;
            }
        }
        if (args.length > 1) {   // it takes none: say so before rewriting anything (DESIGN.md → Programs)
            stderr.printf ("make-themes: unknown option %s. See make-themes --help.\n", args[1]);
            return 2;
        }
        make ();
        return 0;
    }
}
