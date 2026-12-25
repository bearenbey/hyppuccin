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
    const string LATTE = "dc8a78 dd7878 ea76cb 8839ef d20f39 e64553 fe640b df8e1d 40a02b 179299 04a5e5 209fb5 1e66f5 7287fd 4c4f69 5c5f77 6c6f85 7c7f93 8c8fa1 9ca0b0 acb0be bcc0cc ccd0da eff1f5 e6e9ef dce0e8";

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
        string[] vals = LATTE.split (" ");
        var latte = table ();
        for (int i = 0; i < k.length; i++)   // LATTE names every colour of K
            latte[k[i]] = "#" + vals[i];
        write ("catppuccin-latte", "Catppuccin Latte", "https://catppuccin.com/palette", "light", catppuccin (latte, "light"));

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

        // Dayfox — https://github.com/EdenEast/nightfox.nvim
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

        // GitHub Light — https://primer.style/foundations/color (default scheme, terminal ANSI)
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

        // Flexoki — https://stephango.com/flexoki (the light one uses the 600 accents)
        var fx = dict ({ "black", "#100f0f", "b950", "#1c1b1a", "b900", "#282726", "b850", "#343331", "b800", "#403e3c", "b700", "#575653", "b600", "#6f6e69", "b500", "#878580", "b300", "#b7b5ac",
            "b200", "#cecdc3", "b150", "#dad8ce", "b100", "#e6e4d9", "b50", "#f2f0e5", "paper", "#fffcf0" });
        var a4 = dict ({ "red", "#d14d41", "orange", "#da702c", "yellow", "#d0a215", "green", "#879a39", "cyan", "#3aa99f", "blue", "#4385be", "purple", "#8b7ec8", "magenta", "#ce5d97" });
        var a6 = dict ({ "red", "#af3029", "orange", "#bc5215", "yellow", "#ad8301", "green", "#66800b", "cyan", "#24837b", "blue", "#205ea6", "purple", "#5e409d", "magenta", "#a02f6f" });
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

        // Night Owl — https://github.com/sdras/night-owl-vscode-theme
        palette ("night-owl", "Night Owl", "https://github.com/sdras/night-owl-vscode-theme", "dark", dict ({
            "deep", "#010e1a", "base", "#011627", "s1", "#0b2942", "s2", "#122d42", "s3", "#1d3b53", "s4", "#4b6479",
            "faint", "#4b6479", "comment", "#637777", "subtle", "#a7b3c4", "fg", "#d6deeb",
            "accent", "#82aaff", "red", "#ef5350", "orange", "#f78c6c", "yellow", "#ecc48d", "green", "#addb67", "cyan", "#7fdbca",
            "blue", "#82aaff", "magenta", "#c792ea", "magenta_hi", "#ff5874", "sel", "#1d3b53" }),
              dict ({ "green_hi", "#22da6e", "cyan_hi", "#21c7a8", "yellow_hi", "#ffeb95" }));

        // Oxocarbon — https://github.com/nyoom-engineering/oxocarbon.nvim (IBM Carbon)
        palette ("oxocarbon", "Oxocarbon", "https://github.com/nyoom-engineering/oxocarbon.nvim", "dark", dict ({
            "deep", "#0f0f0f", "base", "#161616", "s1", "#262626", "s2", "#393939", "s3", "#525252", "s4", "#6f6f6f",
            "faint", "#6f6f6f", "comment", "#8d8d8d", "subtle", "#c6c6c6", "fg", "#dde1e6",
            "accent", "#78a9ff", "red", "#ee5396", "orange", "#ff7eb6", "yellow", "#ffe97b", "green", "#42be65", "cyan", "#08bdba",
            "blue", "#33b1ff", "magenta", "#be95ff", "magenta_hi", "#ff7eb6" }),
              dict ({ "cyan_hi", "#3ddbd9", "blue_hi", "#82cfff" }));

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

        // Edge — https://github.com/sainnhe/edge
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

        // Alucard (Dracula's light theme) — https://draculatheme.com/spec
        palette ("alucard", "Alucard", "https://draculatheme.com/spec", "light", dict ({
            "deep", "#efeddc", "base", "#fffbeb", "s1", "#f5f2df", "s2", "#e6e3d1", "s3", "#cfcfde", "s4", "#b8b5a6",
            "faint", "#8f8a72", "comment", "#6c664b", "subtle", "#45403a", "fg", "#1f1f1f",
            "accent", "#644ac9", "red", "#cb3a2a", "orange", "#a34d14", "yellow", "#846e15", "green", "#14710a", "cyan", "#036a96",
            "blue", "#036a96", "magenta", "#644ac9", "magenta_hi", "#a3144d", "sel", "#cfcfde" }));

        // Monokai Pro — https://monokai.pro/
        palette ("monokai-pro", "Monokai Pro", "https://monokai.pro/", "dark", dict ({
            "deep", "#221f22", "base", "#2d2a2e", "s1", "#363337", "s2", "#403e41", "s3", "#5b595c", "s4", "#727072",
            "faint", "#727072", "comment", "#939293", "subtle", "#c1c0c0", "fg", "#fcfcfa",
            "accent", "#ffd866", "red", "#ff6188", "orange", "#fc9867", "yellow", "#ffd866", "green", "#a9dc76", "cyan", "#78dce8",
            "blue", "#78dce8", "magenta", "#ab9df2", "magenta_hi", "#ff6188", "sel", "#403e41" }));

        // Ayu Light — https://github.com/ayu-theme/ayu-colors
        palette ("ayu-light", "Ayu Light", "https://github.com/ayu-theme/ayu-colors", "light", dict ({
            "deep", "#e7eaed", "base", "#fcfcfc", "s1", "#f3f4f5", "s2", "#e7eaed", "s3", "#d8dce1", "s4", "#c0c5cb",
            "faint", "#adaeb1", "comment", "#8a9199", "subtle", "#6c7379", "fg", "#5c6166",
            "accent", mix ("#ffaa33", BLACK, 0.3), "red", "#f07171", "orange", "#fa8d3e", "yellow", "#f2ae49", "green", "#86b300", "cyan", "#4cbf99",
            "blue", "#399ee6", "magenta", "#a37acc", "magenta_hi", "#ed9366", "accent_bg", "#ffd9a3" }),
              dict ({ "accent_hi", "#fa8d3e" }));

        // Modus Operandi — https://protesilaos.com/emacs/modus-themes
        palette ("modus-operandi", "Modus Operandi", "https://protesilaos.com/emacs/modus-themes", "light", dict ({
            "deep", "#e0e0e0", "base", "#ffffff", "s1", "#f2f2f2", "s2", "#e0e0e0", "s3", "#c4c4c4", "s4", "#9f9f9f",
            "faint", "#7f7f7f", "comment", "#595959", "subtle", "#3a3a3a", "fg", "#000000",
            "accent", "#0031a9", "red", "#a60000", "orange", "#a0132f", "yellow", "#6f5500", "green", "#006800", "cyan", "#005e8b",
            "blue", "#0031a9", "magenta", "#721045", "magenta_hi", "#531ab6", "sel", "#bdbdbd" }));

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
        steps ("spacemacs-light", "Spacemacs Light", "https://github.com/nashamri/spacemacs-theme", "light", "#fbf8ef", "#655370",
              H ("#f2241f", "#e18254", "#b1951d", "#67b11d", "#2d9574", "#3a81c3", "#6c3163", "#a45bad"),
              null, { "accent", "#6c3163", "deep", "#efeae9", "s1", "#f4f0e5", "comment", mix ("#fbf8ef", "#655370", 0.68) });

        // Gotham — https://github.com/whatyouhide/vim-gotham
        steps ("gotham", "Gotham", "https://github.com/whatyouhide/vim-gotham", "dark", "#0c1014", "#99d1ce",
              H ("#c23127", "#d26937", "#edb443", "#2aa889", "#33859e", "#3d8fb8", "#888ca6", "#4e5166"),
              null, { "accent", "#2aa889", "s1", "#11151c", "s2", "#091f2e", "s3", "#0a3749", "s4", "#245361", "faint", "#245361", "comment", "#599cab" });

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

        // Selenized White — https://github.com/jan-warchol/selenized
        steps ("selenized-white", "Selenized White", "https://github.com/jan-warchol/selenized", "light", "#ffffff", "#474747",
              H ("#d6000c", "#d04a00", "#c49700", "#1d9700", "#00ad9c", "#0064e4", "#dd0f9d", "#7f51d6"),
              dict ({ "red_hi", "#bf0000", "green_hi", "#008400", "blue_hi", "#0054cf", "cyan_hi", "#009a8a" }),
              { "s1", "#f4f4f4", "s2", "#ebebeb", "s3", "#cdcdcd", "faint", "#878787", "comment", "#777777", "subtle", "#5a5a5a" });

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

        // PaperColor Light — https://github.com/NLKNguyen/papercolor-theme
        steps ("papercolor-light", "PaperColor Light", "https://github.com/NLKNguyen/papercolor-theme", "light", "#eeeeee", "#444444",
              H ("#af0000", "#d75f00", "#d75f00", "#008700", "#005f87", "#0087af", "#8700af", "#d70087"),
              null, { "accent", "#0087af", "comment", "#878787", "sel", "#d0d0d0" });

        // Light+ (VS Code's classic light theme) — https://github.com/microsoft/vscode
        steps ("light-plus", "Light+", "https://github.com/microsoft/vscode/tree/main/extensions/theme-defaults", "light", "#ffffff", "#000000",
              H ("#cd3131", "#a31515", "#795e26", "#008000", "#267f99", "#0000ff", "#af00db", "#001080"),
              null, { "accent", "#0066b8", "comment", "#6a737d", "sel", "#add6ff" });

        // Monokai Pro's filters — https://monokai.pro/ (values from loctvl842/monokai-pro.nvim)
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

        // Atelier — https://atelierbram.github.io/syntax-highlighting/atelier-schemes/ (base16 schemes)
        string ATELIER = "https://github.com/atelierbram/syntax-highlighting";
        base16 ("atelier-dune-light", "Atelier Dune Light", ATELIER, "light",
              "fefbec e8e4cf a6a28c 999580 7d7a68 6e6b5e 292824 20201d d73737 b65611 ae9513 60ac39 1fad83 6684e1 b854d4 d43552", {});
        base16 ("atelier-lakeside-light", "Atelier Lakeside Light", ATELIER, "light",
              "ebf8ff c1e4f6 7ea2b4 7195a8 5a7b8c 516d7b 1f292e 161b1d d22d72 935c25 8a8a0f 568c3b 2d8f6f 257fad 6b6bb8 b72dd2", {});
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
