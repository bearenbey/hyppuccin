/* The theme for the desktop's own pieces: colours by role, fonts and
 * the design values (DESIGN.md), px; MOTION in s. Read from theme.ini, which `rice apply`
 * draws from theme.ini.tmpl, so a new theme never needs a build. Theme.load () reads it,
 * once, as a program starts; each value has its name in theme.ini. */
namespace Theme {
    public string FONT_UI;
    public string FONT_MONO;
    public int RADIUS;
    public int WEIGHT;                           // regular text (bold is 700)
    public HashTable<string, int> TYPE;          // TYPE["body"]
    public HashTable<string, int> SPACE;         // SPACE["s"]
    public HashTable<string, int> SIZE;          // SIZE["control"]
    public double MOTION;
    public int GAPS_OUT;
    public string TILING_DEFAULT;
    public int GLASS_BLUR;
    public double GLASS;                         // background opacity of frosted surfaces (rice.toml [glass])
    public double OUTLINE;                       // opacity of the drawers' outer outline (shape.border_opacity)
    public string WEATHER_CITY;
    public string WEATHER_UNITS;                 // metric | imperial
    public string[] TILINGS;                     // cycle order
    public HashTable<string, string> TILING_COLORS;   // layout → its colour's role (the workspace buttons)
    public int BAR_HEIGHT;                       // px (rice.toml [bar] height)
    public double GLASS_BAR;                     // the bar's own background opacity: it sits on the wallpaper
    public double GLASS_NOTICE;                  // a notification's: it pops up over anything
    public HashTable<string, string> COLORS;     // role → #rrggbb
    public string[] COLOR_NAMES;                 // the roles, in theme.ini's order

    bool loaded = false;

    public string desktop_dir () {
        return Path.build_filename (Common.root (), "desktop");
    }

    string get (KeyFile f, string group, string key) {
        try {
            return f.get_string (group, key);
        } catch (KeyFileError e) {
            warning ("theme.ini has no %s.%s (run rice apply)", group, key);
            return "";
        }
    }

    HashTable<string, int> ints (KeyFile f, string group) {
        var t = new HashTable<string, int> (str_hash, str_equal);
        try {
            foreach (var key in f.get_keys (group))
                t[key] = int.parse (get (f, group, key));
        } catch (KeyFileError e) {
            warning ("theme.ini has no [%s] (run rice apply)", group);
        }
        return t;
    }

    HashTable<string, string> texts (KeyFile f, string group, string[] skip, out string[] order) {
        var t = new HashTable<string, string> (str_hash, str_equal);
        string[] keys = {};
        try {
            foreach (var key in f.get_keys (group)) {
                if (key in skip)
                    continue;
                t[key] = get (f, group, key);
                keys += key;
            }
        } catch (KeyFileError e) {
            warning ("theme.ini has no [%s] (run rice apply)", group);
        }
        order = keys;
        return t;
    }

    /* Read theme.ini (once; again with again = true, after a theme change). */
    public void load (bool again = false) {
        if (loaded && !again)
            return;
        var f = new KeyFile ();
        try {
            f.load_from_file (Path.build_filename (desktop_dir (), "theme.ini"), KeyFileFlags.NONE);
        } catch (Error e) {
            warning ("theme.ini: %s (run rice apply)", e.message);
        }
        FONT_UI = get (f, "font", "ui");
        FONT_MONO = get (f, "font", "mono");
        WEIGHT = int.parse (get (f, "font", "weight"));
        RADIUS = int.parse (get (f, "shape", "radius"));
        OUTLINE = double.parse (get (f, "shape", "outline"));
        GLASS = double.parse (get (f, "glass", "opacity"));
        GLASS_BLUR = int.parse (get (f, "glass", "blur"));
        GLASS_BAR = double.parse (get (f, "glass", "bar"));
        GLASS_NOTICE = double.parse (get (f, "glass", "notifications"));
        GAPS_OUT = int.parse (get (f, "layout", "gaps_out"));
        BAR_HEIGHT = int.parse (get (f, "layout", "bar_height"));
        TILING_DEFAULT = get (f, "tiling", "default");
        TILING_COLORS = texts (f, "tiling", {"default"}, out TILINGS);
        WEATHER_CITY = get (f, "weather", "city");
        WEATHER_UNITS = get (f, "weather", "units");
        TYPE = ints (f, "type");
        SPACE = ints (f, "space");
        SIZE = ints (f, "size");
        MOTION = double.parse (get (f, "motion", "duration"));
        COLORS = texts (f, "colors", {}, out COLOR_NAMES);
        loaded = true;
    }
}
