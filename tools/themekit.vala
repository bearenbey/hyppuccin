/* Shared theme maths for make-themes and Settings → Theme maker.
 *
 * A theme file fills ~40 colour roles (see themes/catppuccin-mocha.toml). Most of them are
 * in-between shades, so a theme can be made from ten seed colours: derive () mixes the
 * rest, render () writes the .toml text with the same order and comments as Mocha.
 * Colours are "#rrggbb"; seeds and roles are name → colour tables. */
namespace Themekit {
    /* A role a theme lacks (MISSING: its name is the message), or catppuccin-mocha.toml
     * without its [colors] section (NO_COLORS). */
    public errordomain KeyError {
        MISSING,
        NO_COLORS
    }

    public const string BLACK = "#000000";
    public const string WHITE = "#ffffff";
    public const string MADE_MARK = "# Made with Settings → Theme maker";

    public string ROOT () {
        return Common.root ();
    }

    public string THEMES () {
        return Path.build_filename (ROOT (), "themes");
    }

    public struct Seed {
        public string name;
        public string label;
        public string what;
    }

    /* (seed, label, what it's for), in the order the theme maker shows them */
    public const Seed[] SEEDS = {
        {"base", "Background", "Windows, bar, menus, terminal"},
        {"fg", "Text", "Main text; fainter shades are mixed from it"},
        {"accent", "Accent", "Selections, active workspace, buttons, terminal blue"},
        {"red", "Red", "Errors, critical, destructive buttons"},
        {"orange", "Orange", "Terminal bright yellow"},
        {"yellow", "Yellow", "Warnings, night light"},
        {"green", "Green", "OK, charging"},
        {"cyan", "Cyan", "Status icons, links, terminal cyan"},
        {"blue", "Blue", "Graphs"},
        {"magenta", "Magenta", "Terminal magenta, tiling colours"}
    };

    int hex2 (string s, int at) {
        var v = 0;
        for (var i = at; i < at + 2 && i < s.length; i++)
            v = v * 16 + s[i].xdigit_value ().clamp (0, 15);
        return v;
    }

    /* "#rrggbb" → {r, g, b}, 0-255 */
    public int[] rgb (string x) {
        var s = x;
        while (s.has_prefix ("#"))
            s = s.substring (1);
        return {hex2 (s, 0), hex2 (s, 2), hex2 (s, 4)};
    }

    /* a moved towards b by t (0..1). */
    public string mix (string a, string b, double t) {
        var x = rgb (a);
        var y = rgb (b);
        var s = "#";
        for (var i = 0; i < 3; i++)   // rounded, a half to the even number
            s += "%02x".printf ((int) Math.rint (x[i] + (y[i] - x[i]) * t));
        return s;
    }

    double channel (int value) {
        var v = value / 255.0;
        return v <= 0.03928 ? v / 12.92 : Math.pow ((v + 0.055) / 1.055, 2.4);
    }

    public double luminance (string c) {
        var v = rgb (c);
        return 0.2126 * channel (v[0]) + 0.7152 * channel (v[1]) + 0.0722 * channel (v[2]);
    }

    public double contrast (string a, string b) {
        var la = luminance (a);
        var lb = luminance (b);
        return (double.max (la, lb) + 0.05) / (double.min (la, lb) + 0.05);
    }

    public bool is_light (string base_colour) {
        return luminance (base_colour) > 0.4;
    }

    /* All colour roles from the seeds in SEEDS. Light or dark follows the background. */
    public HashTable<string, string> derive (HashTable<string, string> s) {
        var base_colour = s["base"];
        var fg = s["fg"];
        var acc = s["accent"];
        var light = is_light (base_colour);
        var ink = light ? BLACK : WHITE;   // where "stronger" text and bright hues go
        var deep = mix (base_colour, BLACK, light ? 0.1 : 0.4);
        // light themes: faint text a step stronger, or it vanishes on a pale bar
        double m = light ? 0.5 : 0.43, o = light ? 0.58 : 0.53, c = light ? 0.68 : 0.64, sub = light ? 0.82 : 0.78;
        var r = new HashTable<string, string> (str_hash, str_equal);
        r["shadow"] = light ? mix (fg, BLACK, 0.3) : mix (base_colour, BLACK, 0.55);
        r["crust"] = deep;
        r["field"] = mix (base_colour, BLACK, light ? 0.05 : 0.2);
        r["sidebar"] = mix (base_colour, BLACK, light ? 0.03 : 0.1);
        r["base"] = base_colour;
        r["header"] = mix (base_colour, fg, 0.04);   // tone (t): background → text
        r["hover"] = mix (base_colour, fg, 0.08);
        r["border"] = mix (base_colour, fg, 0.13);
        r["surface"] = mix (base_colour, fg, 0.18);
        r["selection"] = mix (base_colour, acc, light ? 0.18 : 0.22);
        r["border_hi"] = mix (base_colour, fg, 0.22);
        r["black_hi"] = mix (base_colour, fg, 0.3);
        r["overlay"] = mix (base_colour, fg, o);
        r["muted"] = mix (base_colour, fg, m);
        r["comment"] = mix (base_colour, fg, c);
        r["subtle"] = mix (base_colour, fg, sub);
        r["fg"] = fg;
        r["bright"] = mix (fg, ink, light ? 0.3 : 0.35);
        r["white"] = mix (fg, ink, light ? 0.6 : 0.75);
        r["accent"] = acc;
        r["accent_hi"] = mix (acc, ink, light ? 0.2 : 0.25);
        r["accent_bg"] = mix (base_colour, acc, light ? 0.3 : 0.35);
        r["accent_dim"] = mix (base_colour, acc, light ? 0.2 : 0.25);
        r["critical_bg"] = mix (base_colour, s["red"], 0.08);
        r["urgent_bg"] = mix (base_colour, s["red"], 0.14);
        r["teal"] = s["cyan"];
        r["yellow"] = s["yellow"];
        r["yellow_hi"] = s["orange"];
        r["green"] = s["green"];
        r["green_hi"] = mix (s["green"], ink, 0.2);
        r["blue"] = s["blue"];
        r["blue_hi"] = mix (s["blue"], ink, 0.25);
        r["magenta"] = s["magenta"];
        r["magenta_hi"] = mix (s["magenta"], ink, 0.2);
        r["cyan"] = s["cyan"];
        r["cyan_hi"] = mix (s["cyan"], ink, 0.2);
        r["red"] = s["red"];
        r["red_hi"] = mix (s["red"], ink, 0.2);
        r["red_dark"] = mix (s["red"], BLACK, 0.15);
        return r;
    }

    /* The seed colours of an existing theme's [colors] table (as Toml reads it). */
    public HashTable<string, string> seeds_of (Json.Object colors) throws KeyError {
        var out_ = new HashTable<string, string> (str_hash, str_equal);
        foreach (var seed in SEEDS) {
            var role = seed.name == "orange" ? "yellow_hi" : seed.name == "cyan" ? "teal" : seed.name;
            var colour = colors.get_member (role);
            if (colour == null || colour.get_value_type () != typeof (string))   // a number isn't one either
                throw new KeyError.MISSING ("%s", role);
            out_[seed.name] = colour.get_string ();
        }
        return out_;
    }

    /* The .toml text: Mocha's layout and comments with these colours. */
    public string render (string title, string url, string variant, HashTable<string, string> roles,
                          string extra_head = "") throws GLib.Error {
        string mocha;
        FileUtils.get_contents (Path.build_filename (THEMES (), "catppuccin-mocha.toml"), out mocha);
        if (!mocha.validate ())
            throw new ConvertError.ILLEGAL_SEQUENCE ("couldn't read themes/catppuccin-mocha.toml: it isn't UTF-8 text");
        var at = mocha.index_of ("[colors]");
        if (at < 0)
            throw new KeyError.NO_COLORS ("catppuccin-mocha.toml has no [colors] section");
        var body = mocha.substring (at + "[colors]".length);
        string? missing = null;
        var re = new Regex ("^([a-z_]+)(\\s*=\\s*)\"#[0-9a-fA-F]{6}\"", RegexCompileFlags.MULTILINE | RegexCompileFlags.NEWLINE_LF);
        body = re.replace_eval (body, -1, 0, 0, (m, result) => {
            var name = m.fetch (1);
            var colour = roles[name];
            if (colour == null && missing == null)
                missing = name;
            result.append ("%s%s\"%s\"".printf (name, m.fetch (2), colour ?? ""));
            return false;
        });
        if (missing != null)
            throw new KeyError.MISSING ("%s", missing);
        if (variant == "light") {
            body = body.replace ("darkest → lightest", "deepest → most raised (light theme: recessed = darker)");
            body = body.replace ("dimmest → brightest", "faintest → strongest");
        }
        // the title is a comment, so it keeps to its line: a pasted name can have a line's end in it
        var line = new StringBuilder ();
        unichar c;
        for (int i = 0; title.get_next_char (ref i, out c);)
            line.append_unichar (c.iscntrl () ? ' ' : c);
        var head = "# " + line.str + (url != "" ? " — " + url : "") + "\n";
        head += extra_head;
        head += "# Colour roles are the same in every theme; each app's module maps them to its own settings.\n"
                + "# What each role means: DESIGN.md → Colour.\n"
                + "# Values don't have to be unique.\n\n";
        head += "variant = \"%s\"   # dark | light: GTK/Qt colour scheme and icon set follow it\n\n".printf (variant);
        return head + "[colors]" + body;
    }

    public string slug (string name) {
        try {
            var s = new Regex ("[^a-z0-9]+").replace (Common.lower (name), -1, 0, "-");
            int a = 0, b = s.length;
            while (a < b && s[a] == '-')
                a++;
            while (b > a && s[b - 1] == '-')
                b--;
            return s.substring (a, b - a);
        } catch (RegexError e) {
            GLib.error ("themekit: %s", e.message);   // a typo here
        }
    }

    /* True for themes saved by the theme maker (those it may replace or delete). */
    public bool user_made (string name) {
        string text;
        try {
            FileUtils.get_contents (Path.build_filename (THEMES (), name + ".toml"), out text);
        } catch (FileError e) {
            return false;
        }
        text = text.make_valid ();   // counted in characters: a byte that isn't UTF-8 would skip the ones after it
        if (text.char_count () > 400)
            text = text.substring (0, text.index_of_nth_char (400));
        return text.contains (MADE_MARK);
    }
}
