/* The bar's weather item, from wttr.in, fetched with curl.
 *
 *   weather [CITY]     its view, once (city and units: rice.toml [weather])
 *   weather --refresh  drop the cache and update the bar
 *
 * Also the weather drawer's (fetch (), the icons and the unit helpers temp () / wind ())
 * and Settings → Weather's (temp () and the cache). CITY, IMPERIAL and CACHE are set by
 * load (), which every function here calls first. */
namespace Weather {
    public const string DOC = """weather prints the bar's weather item, from wttr.in.

  weather              print it once, as the bar shows it: one JSON line. The city
                       and the units are rice.toml's [weather]
  weather CITY         the same, for CITY
  weather --refresh    drop the cache and update the bar
  weather --help       this text

The weather drawer and Settings → Weather read the same forecast, and the same cache.""";

    public string CITY;        // rice.toml [weather] city, or the one given on the command line
    public bool IMPERIAL;      // rice.toml [weather] units; Settings → Weather sets it as they change
    public string CACHE;       // CITY's cache file
    public const int MAX_AGE = 600;  // seconds; the bar asks every 15 min, this just avoids double fetches
    bool loaded = false;

    /* What wttr.in had in it that wasn't what it sends: a key or an item missing, or a
     * value of another type. */
    public errordomain DataError {
        UNEXPECTED
    }

    /* Set CITY, IMPERIAL and CACHE (once): `city` given on the command line (bin/weather
     * CITY, the drawer's), else rice.toml [weather] (theme.ini). Again with again = true. */
    public void load (string? city = null, bool again = false) {
        if (loaded && !again)
            return;
        Theme.load ();
        CITY = city != null ? city : Theme.WEATHER_CITY;
        IMPERIAL = Theme.WEATHER_UNITS == "imperial";
        CACHE = cache_path (CITY);
        loaded = true;
    }

    /* Cache file for a city; any characters in the name are safe ("Frankfurt/Main"). */
    public string cache_path (string city) {
        var slug = Common.lower (city);
        try {
            slug = new Regex ("[^a-z0-9]+").replace (slug, -1, 0, "-");
        } catch (RegexError e) {
        }
        while (slug.has_prefix ("-"))
            slug = slug.substring (1);
        while (slug.has_suffix ("-"))
            slug = slug.substring (0, slug.length - 1);
        if (slug == "")
            slug = "here";
        // 東京 and Москва keep none of their letters above, and 48.1,11.5 and 48.1,-11.5 are the same digits
        if (!city.is_ascii () || Regex.match_simple ("[0-9].*[.,+-]|[.,+-].*[0-9]", city))
            slug += "-" + Checksum.compute_for_string (ChecksumType.SHA1, city).substring (0, 8);
        return Path.build_filename (Common.CACHE_DIR (), "rice", @"weather-$slug.json");
    }

    // wttr.in (WorldWeatherOnline) condition codes → Material Design nerd-font glyphs, all
    // drawn in teal, as information (the bar: view () below; the drawer)
    public const string[] KINDS = {"clear", "partly", "cloudy", "fog", "drizzle", "rain", "sleet", "snow", "storm"};

    /* CODES[kind]: its condition codes. */
    public int[] CODES (string kind) {
        switch (kind) {
        case "clear": return {113};
        case "partly": return {116};
        case "cloudy": return {119, 122};
        case "fog": return {143, 248, 260};
        case "drizzle": return {176, 263, 266, 293, 296, 353};
        case "rain": return {299, 302, 305, 308, 356, 359};
        case "sleet": return {179, 182, 185, 281, 284, 311, 314, 317, 320, 350, 362, 365, 374, 377};
        case "snow": return {227, 230, 323, 326, 329, 332, 335, 338, 368, 371, 392, 395};
        case "storm": return {200, 386, 389};
        default: return {};
        }
    }

    /* ICON[name]: a kind's glyph, by day ("clear") or night ("clear-night"), or null. */
    public string? ICON (string name) {
        switch (name) {
        case "clear": return "\xf3\xb0\x96\x99";         // U+F0599
        case "clear-night": return "\xf3\xb0\x96\x94";   // U+F0594
        case "partly": return "\xf3\xb0\x96\x95";        // U+F0595
        case "partly-night": return "\xf3\xb0\xbc\xb1";  // U+F0F31
        case "cloudy": return "\xf3\xb0\x96\x90";        // U+F0590
        case "fog": return "\xf3\xb0\x96\x91";           // U+F0591
        case "drizzle": return "\xf3\xb0\x96\x97";       // U+F0597
        case "rain": return "\xf3\xb0\x96\x96";          // U+F0596
        case "sleet": return "\xf3\xb0\x99\xbf";         // U+F067F
        case "snow": return "\xf3\xb0\x96\x98";          // U+F0598
        case "storm": return "\xf3\xb0\x99\xbe";         // U+F067E
        default: return null;
        }
    }

    public const string OFFLINE = "\xf3\xb0\x85\xa4";   // md-cloud_off_outline (U+F0164): no weather to show (F0590 is cloudy)

    /* A JSON value as a whole number: one in a string, or a number (cut to a whole one). */
    public int64 int_of (Json.Node? node) throws DataError {
        if (node != null && node.get_node_type () == Json.NodeType.VALUE) {
            var t = node.get_value_type ();
            if (t == typeof (int64))
                return node.get_int ();
            if (t == typeof (double))
                return (int64) node.get_double ();
            if (t == typeof (string)) {
                var v = Common.to_int (node.get_string ());
                if (v != null)
                    return v;
            }
        }
        throw new DataError.UNEXPECTED ("not a whole number");
    }

    /* A JSON value as text: a string as it is, a number with the digits it needs. */
    string str_of (Json.Node? node) throws DataError {
        if (node == null || node.get_node_type () != Json.NodeType.VALUE)
            throw new DataError.UNEXPECTED ("not a value");
        var t = node.get_value_type ();
        if (t == typeof (string))
            return node.get_string ();
        if (t == typeof (int64))
            return node.get_int ().to_string ();
        if (t == typeof (double))
            return Common.float_repr (node.get_double ());
        throw new DataError.UNEXPECTED ("not a value");
    }

    /* obj[key], or DataError: a missing key, or obj not an object. */
    public Json.Node member (Json.Node? obj, string key) throws DataError {
        if (obj == null || obj.get_node_type () != Json.NodeType.OBJECT || !obj.get_object ().has_member (key))
            throw new DataError.UNEXPECTED (key);
        return obj.get_object ().get_member (key);
    }

    /* list[i], or DataError. */
    public Json.Node item (Json.Node? list, uint i) throws DataError {
        if (list == null || list.get_node_type () != Json.NodeType.ARRAY || i >= list.get_array ().get_length ())
            throw new DataError.UNEXPECTED ("list index out of range");
        return list.get_array ().get_element (i);
    }

    public string kind (int64 code) {
        foreach (var k in KINDS)
            foreach (var c in CODES (k))
                if (c == code)
                    return k;
        return "cloudy";
    }

    public string icon_for (int64 code, bool night = false) {
        var k = kind (code);
        return ICON (night ? k + "-night" : k) ?? ICON (k);
    }

    public string deg (int64 t) {
        return @"$t°";   // a number, not wttr.in's text: "-0" is 0 here, never "-0°"
    }

    // wttr.in gives every temperature twice: temp_C/temp_F, FeelsLikeC/F, maxtempC/F, tempC/F …
    /* deg () of obj[key + "C" or "F"] in the configured units; key like "temp_", "FeelsLike". */
    public string temp (Json.Node obj, string key) throws DataError {
        load ();
        return deg (int_of (member (obj, key + (IMPERIAL ? "F" : "C"))));
    }

    public string wind (Json.Node obj) throws DataError {
        load ();
        return IMPERIAL ? str_of (member (obj, "windspeedMiles")) + " mph"
                        : str_of (member (obj, "windspeedKmph")) + " km/h";
    }

    /* The cached wttr.in data, or null; `mtime`: when it was fetched (s), or 0. */
    public Json.Node? load_cache (out double mtime) {
        load ();
        mtime = 0;
        var parser = new Json.Parser ();
        try {
            parser.load_from_file (CACHE);
            var info = File.new_for_path (CACHE).query_info (FileAttribute.TIME_MODIFIED + ","
                                                             + FileAttribute.TIME_MODIFIED_USEC,
                                                             FileQueryInfoFlags.NONE);
            var root = parser.get_root ();
            if (root == null)
                return null;
            mtime = (double) info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED)
                    + info.get_attribute_uint32 (FileAttribute.TIME_MODIFIED_USEC) / 1e6;
            return root.copy ();
        } catch (Error e) {
            return null;
        }
    }

    /* Whether data from `mtime` is new enough. From after now (the clock was ahead) it isn't. */
    public bool is_fresh (double mtime) {
        return 0 <= get_real_time () / 1e6 - mtime < MAX_AGE;
    }

    /* wttr.in's data: the cache while it's fresh, else a new fetch, else the old cache
     * (stale = true) or null. */
    public Json.Node? fetch (out bool stale) {
        double mtime;
        var data = load_cache (out mtime);   // the city too
        stale = false;
        if (is_fresh (mtime))
            return data;
        var url = "https://wttr.in/%s?format=j1".printf (Uri.escape_string (CITY, "/", false));
        // redirects followed, an HTTP error is no answer, 10 s at most
        var body = Common.cmd_out ({"curl", "-sfL", "-m", "10", "-A", "curl/8", url}, 12);
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (body);
            var fresh = parser.get_root ();
            item (member (fresh, "current_condition"), 0);  // sanity check
            try {
                Common.write_atomic (CACHE, body);
            } catch (FileError e) {   // a full disk: it's shown all the same, only not kept
                printerr ("weather: %s\n", e.message);
            }
            return fresh.copy ();
        } catch (Error e) {   // fall back to stale data rather than an empty bar
            stale = true;
            return load_cache (out mtime);
        }
    }

    /* wttr.in's "07:41 AM" as a time of day (on 1 January 2000, UTC: only its hour and
     * minute count), or null (e.g. "No sunrise" in polar summer). */
    public DateTime? clock (string s) {
        var text = s.strip ();   // kept: the match reads it
        try {
            MatchInfo m;
            if (!new Regex ("^(1[0-2]|0[1-9]|[1-9]):([0-5]\\d|\\d)\\s+(am|pm)$", RegexCompileFlags.CASELESS)
                    .match (text, 0, out m))
                return null;
            var h = int.parse (m.fetch (1)) % 12 + (Common.lower (m.fetch (3)) == "pm" ? 12 : 0);
            return new DateTime (new TimeZone.utc (), 2000, 1, 1, h, int.parse (m.fetch (2)), 0);
        } catch (RegexError e) {
            return null;
        }
    }

    /* The forecast days from today on: just after midnight wttr.in still lists
     * yesterday first. */
    public Json.Node[] days (Json.Node data) throws DataError {
        var today = new DateTime.now_local ().format ("%Y-%m-%d");
        var all = member (data, "weather");
        if (all.get_node_type () != Json.NodeType.ARRAY)
            throw new DataError.UNEXPECTED ("weather");
        Json.Node[] from_today = {}, every = {};
        foreach (var d in all.get_array ().get_elements ()) {
            every += d;
            if (strcmp (str_of (member (d, "date")), today) >= 0)
                from_today += d;
        }
        return from_today.length > 0 ? from_today : every;
    }

    /* A day's sunrise and sunset (null where there's none), and whether it's night now. */
    public class Sun : Object {
        public DateTime? rise;
        public DateTime? sset;
        public bool night;
    }

    /* (sunrise, sunset, night_now) from a day's astronomy entry. */
    public Sun sun (Json.Node astro) throws DataError {
        var s = new Sun ();
        s.rise = clock (str_of (member (astro, "sunrise")));
        s.sset = clock (str_of (member (astro, "sunset")));
        var now = new DateTime.now_local ();
        int64 at = ((int64) now.get_hour () * 3600 + now.get_minute () * 60 + now.get_second ()) * 1000000
                   + now.get_microsecond ();
        s.night = s.rise != null && s.sset != null && !(of_day (s.rise) <= at <= of_day (s.sset));
        return s;
    }

    int64 of_day (DateTime t) {
        return ((int64) t.get_hour () * 3600 + t.get_minute () * 60) * 1000000;
    }

    /* {text, class} for the bar: the glyph in its status colour, the temperature. The
     * class is the condition's kind, with " stale" while it shows old data. */
    public string[] view () {
        load ();
        bool stale;
        var data = fetch (out stale);
        string text;
        int64 code;
        try {
            var cur = item (member (data, "current_condition"), 0);
            var ds = days (data);
            if (ds.length == 0)
                throw new DataError.UNEXPECTED ("list index out of range");
            var night = sun (item (member (ds[0], "astronomy"), 0)).night;
            code = int_of (member (cur, "weatherCode"));
            // the glyph keeps its status colour (teal; yellow while it shows old data, wttr.in
            // out of reach); the temperature takes the CSS colour, which turns bright on hover
            var glyph = Common.span (icon_for (code, night), Theme.COLORS[stale ? "yellow" : "teal"]);
            text = @"$glyph  $(temp (cur, "temp_"))";
        } catch (DataError e) {   // no data, or not what wttr.in sends
            return {Common.span (OFFLINE, Theme.COLORS["muted"]) + "  --", "offline"};
        }
        return {text, stale ? kind (code) + " stale" : kind (code)};
    }

#if WEATHER_MAIN
    int main (string[] args) {
        var rest = args[1:args.length];
        load (rest.length > 0 && !rest[0].has_prefix ("-") ? rest[0] : null);
        if (rest.length > 0 && (rest[0] == "-h" || rest[0] == "--help")) {
            print ("%s\n", DOC.strip ());
        } else if (rest.length == 1 && rest[0] == "--refresh") {
            Common.remove (CACHE);
            Common.bar_signal ();
        } else if (rest.length > 0 && rest[0].has_prefix ("-")) {
            Common.refuse (@"$(rest[0]) isn't an option it takes.");
        } else if (rest.length > 1) {
            Common.refuse ("one city at a time. A name with a space goes in quotes (\"%s\").".printf (
                string.joinv (" ", rest)));
        } else {
            var v = view ();
            var cls = v[1].split (" ");
            // the class: a name, or a list: [kind, "stale"]
            print ("{\"text\": %s, \"class\": %s}\n", Common.json_string (v[0]),
                   cls.length > 1 ? "[%s]".printf (string.joinv (", ", quoted (cls))) : Common.json_string (v[1]));
        }
        return 0;
    }

    string[] quoted (string[] names) {
        string[] out_q = {};
        foreach (var n in names)
            out_q += Common.json_string (n);
        return out_q;
    }
#endif
}
