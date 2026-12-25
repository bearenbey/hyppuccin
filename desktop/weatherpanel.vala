/* The weather drawer: drops down under the bar's weather (its
 * click; again to close).
 *
 *   weatherpanel [CITY]   on its own (default: rice.toml [weather]; Settings → Weather's
 *                         "Open forecast"), sharing the bar's cache
 *
 * Shows current conditions, today's details, the next hours and a 3-day forecast, one
 * drawer wide. Opens at once from the cache; refreshes in the background if it's stale. */
namespace Weatherpanel {
    string? TIME_ = null;

    /* Times of day as the bar's clock shows them (read as the drawer opens). */
    public string TIME () {
        if (TIME_ == null)
            TIME_ = Common.time_format ();
        return TIME_;
    }

    /* The narrow hour cards: 15:00 or 3 PM. */
    public string HOUR () {
        return TIME () == "%H:%M" ? TIME () : "%-I %p";
    }

    /* Text and colours are kit classes; only the forecast's own layout is here: the hour
     * cards are narrow columns (DESIGN.md → The kit). The day rows line their values up
     * by size groups (forecast ()). */
    public string CSS () {
        return "\n.hour       { padding: %dpx 0; }\n".printf (Panel.S ());
    }

    public Gtk.Widget with_classes (Gtk.Widget widget, string[] classes) {
        foreach (var c in classes)
            widget.add_css_class (c);
        return widget;
    }

    /* obj's member `key` as text, or DataError. */
    string str_at (Json.Node obj, string key) throws Weather.DataError {
        return Drawers.str (Weather.member (obj, key));
    }

    /* The condition's glyph, in teal: the weather is information (DESIGN.md → Colour). */
    public Gtk.Label icon (Json.Node code, bool night, string[] classes, float xalign = 0) throws Weather.DataError {
        string[] all = {"teal"};
        foreach (var c in classes)
            all += c;
        return Panel.label (Weather.icon_for (Weather.int_of (code), night), all, xalign);
    }

    /* The drawer's top line: the city, and when the weather was fetched. */
    public Gtk.Widget head (string glyph, double mtime, bool refreshing) {
        var upd = refreshing ? "Refreshing…"
                : mtime != 0 ? "Updated " + new DateTime.from_unix_local ((int64) mtime).format (TIME ()) : "";
        return Panel.header (glyph, "Weather · " + Weather.CITY, upd);
    }

    /* The condition in words, the spaces around it off. */
    string condition (Json.Node of) throws Weather.DataError {
        return str_at (Weather.item (Weather.member (of, "weatherDesc"), 0), "value").strip ();
    }

    /* Now: the condition, temperature, feels like / high / low. */
    public Gtk.Widget hero (Json.Node cur, Json.Node today, bool night) throws Weather.DataError {
        var code = Weather.member (cur, "weatherCode");
        var left = Panel.vbox ({Panel.label (Weather.temp (cur, "temp_"), {"text-display", "bold", "bright", "mono"}),
                                Drawers.wrapped (Panel.label (condition (cur), {"bold"}))});   // long words wrap
        left.valign = Gtk.Align.CENTER;
        left.hexpand = true;
        Gtk.Widget?[] facts = {};
        string[] keys = {"Feels like", "High", "Low"};
        string[] values = {Weather.temp (cur, "FeelsLike"), Weather.temp (today, "maxtemp"), Weather.temp (today, "mintemp")};
        for (var i = 0; i < keys.length; i++) {
            var k = Panel.label (keys[i], {"text-small", "muted"});
            k.hexpand = true;
            facts += Panel.hbox ({k, Panel.label (values[i], {"text-small", "bright", "mono"}, 1)}, Panel.M ());
        }
        var right = Panel.vbox (facts, Panel.XS ());
        right.valign = Gtk.Align.CENTER;
        var glyph = icon (code, night, {"icon", "text-title"});
        glyph.valign = Gtk.Align.CENTER;
        return Panel.card ({Panel.hbox ({glyph, left, right}, Panel.M ())});
    }

    /* Four facts, two by two. */
    public Gtk.Widget stats (Json.Node cur, DateTime? rise, DateTime? sset) throws Weather.DataError {
        string[] keys = {"Humidity", "Wind", "Sunrise", "Sunset"};
        string[] values = {str_at (cur, "humidity") + "%", Weather.wind (cur) + " " + str_at (cur, "winddir16Point"),
                           rise != null ? rise.format (TIME ()) : "--", sset != null ? sset.format (TIME ()) : "--"};
        Gtk.Widget[] cards = {};
        for (var i = 0; i < keys.length; i++)
            cards += Panel.card ({Drawers.ell (Panel.label (keys[i], {"text-small", "muted"})),
                                  Drawers.ell (Panel.label (values[i], {"text-large", "bold", "bright"}))},
                                 Panel.XXS ());
        Gtk.Widget?[] rows = {};
        foreach (var i in new int[] {0, 2}) {
            var row = Panel.hbox ({cards[i], cards[i + 1]}, Panel.S ());
            row.homogeneous = true;
            rows += row;
        }
        return Drawers.below (Panel.vbox (rows, Panel.S ()), Panel.S ());
    }

    /* "2026-12-19" → that day (local time), or DataError. */
    DateTime date_of (string text) throws Weather.DataError {
        var parts = text.split ("-");
        if (parts.length != 3 || parts[0].length != 4 || parts[1].length != 2 || parts[2].length != 2)
            throw new Weather.DataError.UNEXPECTED ("not a date");
        var y = Common.to_int (parts[0]), m = Common.to_int (parts[1]), d = Common.to_int (parts[2]);
        if (y == null || m == null || d == null || m < 1 || m > 12 || d < 1 || d > 31)
            throw new Weather.DataError.UNEXPECTED ("not a date");
        var day = new DateTime.local ((int) y, (int) m, (int) d, 0, 0, 0);
        if (day == null || day.get_day_of_month () != d)
            throw new Weather.DataError.UNEXPECTED ("not a day of that month");
        return day;
    }

    /* The next 8 three-hour slots, spilling into tomorrow: two rows of four. */
    public Gtk.Widget next_hours (Json.Node data, DateTime now) throws Weather.DataError {
        DateTime[] times = {};
        Json.Node[] hours = {};
        var all = Weather.member (data, "weather");
        var list = Common.elements (all);
        if (all.get_node_type () != Json.NodeType.ARRAY)
            throw new Weather.DataError.UNEXPECTED ("weather");
        for (var i = 0; i < list.length && i < 3; i++) {
            var day = list[i];
            var d = date_of (str_at (day, "date"));
            var hourly = Weather.member (day, "hourly");
            if (hourly.get_node_type () != Json.NodeType.ARRAY)
                throw new Weather.DataError.UNEXPECTED ("hourly");
            foreach (var h in hourly.get_array ().get_elements ()) {
                var hour = Weather.int_of (Weather.member (h, "time")) / 100;
                if (hour < 0 || hour > 23)
                    throw new Weather.DataError.UNEXPECTED ("not an hour");
                var t = new DateTime.local (d.get_year (), d.get_month (), d.get_day_of_month (), (int) hour, 0, 0);
                if (t.compare (now) > 0) {
                    times += t;
                    hours += h;
                }
            }
        }
        Gtk.Widget[] cards = {};
        for (var i = 0; i < times.length && i < 8; i++) {
            var t = times[i];
            var h = hours[i];
            var at = t.get_hour ();
            cards += with_classes (Panel.card ({
                Panel.label (t.format (HOUR ()), {"text-small", "muted", "mono"}, 0.5f),
                icon (Weather.member (h, "weatherCode"), at < 7 || at >= 18, {"icon", "text-large"}, 0.5f),
                Panel.label (Weather.temp (h, "temp"), {"bold", "bright", "mono"}, 0.5f),
                Panel.label (str_at (h, "chanceofrain") + "%", {"text-small", "subtle", "mono"}, 0.5f)
            }, Panel.XS ()), {"hour"});
        }
        Gtk.Widget?[] rows = {};
        for (var i = 0; i < cards.length; i += 4) {
            var row = Panel.hbox (cards[i:int.min (i + 4, cards.length)], Panel.S ());
            row.homogeneous = true;
            rows += row;
        }
        return Panel.vbox (rows, Panel.S ());
    }

    /* A row a day, shaped like the kit's rows: the glyph, the day over its condition, then
     * the chance of rain, the low and the high. Each column is as wide as its widest value
     * (a size group), so the rows line up and still fit one drawer at any text size. */
    public Gtk.Widget forecast (Json.Node[] days, DateTime today) throws Weather.DataError {
        Gtk.SizeGroup[] columns = {};
        for (var i = 0; i < 4; i++)
            columns += new Gtk.SizeGroup (Gtk.SizeGroupMode.HORIZONTAL);
        Gtk.Widget?[] rows = {};
        for (var i = 0; i < days.length && i < 3; i++) {
            var day = days[i];
            var d = date_of (str_at (day, "date"));
            var mid = Weather.item (Weather.member (day, "hourly"), 4);  // midday conditions
            int64? rain = null;
            foreach (var h in Common.elements (Weather.member (day, "hourly"))) {
                var r = Weather.int_of (Weather.member (h, "chanceofrain"));
                if (rain == null || r > rain)
                    rain = r;
            }
            if (rain == null)
                throw new Weather.DataError.UNEXPECTED ("no hours");
            Gtk.Widget[] values = {
                icon (Weather.member (mid, "weatherCode"), false, {"icon", "text-large"}, 0.5f),
                Panel.label (Kit.glyph (0xF058C) + " " + rain.to_string () + "%", {"text-small", "subtle", "mono"}, 1),
                Panel.label (Weather.temp (day, "mintemp"), {"muted", "mono"}, 1),
                Panel.label (Weather.temp (day, "maxtemp"), {"bold", "bright", "mono"}, 1)
            };
            for (var c = 0; c < 4; c++)
                columns[c].add_widget (values[c]);
            var same_day = d.get_year () == today.get_year () && d.get_day_of_year () == today.get_day_of_year ();
            var what = Panel.vbox ({Panel.label (same_day ? "Today" : d.format ("%a %d"), {"bold"}),
                                    Drawers.ell (Panel.label (condition (mid), {"text-small", "subtle"}))});
            what.valign = Gtk.Align.CENTER;
            what.hexpand = true;
            rows += with_classes (Panel.hbox ({values[0], what, values[1], values[2], values[3]}, Panel.S ()), {"card"});
        }
        return Panel.vbox (rows, Panel.XS ());
    }

    public Gtk.Widget build_content (Json.Node? data, double mtime, bool stale, bool refreshing,
                                     bool unreadable = false) throws Weather.DataError {
        if (data == null || !Common.truthy (data)) {
            var why = refreshing ? "Loading weather…"
                    : unreadable ? "Couldn't read wttr.in's answer. Try again in a minute."
                    : "Couldn't reach wttr.in. Try again in a minute.";
            var said = Drawers.wrapped (Panel.label (why, {"muted"}, 0.5f));
            said.justify = Gtk.Justification.CENTER;
            said.margin_top = said.margin_bottom = Panel.L ();
            said.max_width_chars = 40;
            return Panel.vbox ({head (Weather.OFFLINE, mtime, refreshing), said});
        }
        var cur = Weather.item (Weather.member (data, "current_condition"), 0);
        var days = Weather.days (data);
        if (days.length == 0)
            throw new Weather.DataError.UNEXPECTED ("too few days");
        var now = new DateTime.now_local ();
        var sun = Weather.sun (Weather.item (Weather.member (days[0], "astronomy"), 0));
        return Panel.vbox ({head (Weather.icon_for (Weather.int_of (Weather.member (cur, "weatherCode")), sun.night), mtime,
                                  refreshing),
                            hero (cur, days[0], sun.night), stats (cur, sun.rise, sun.sset),
                            Panel.section ("Next hours"), next_hours (data, now),
                            Panel.section ("Forecast"), forecast (days, now),
                            stale ? Drawers.wrapped (Panel.label ("Couldn't reach wttr.in. Try again in a minute.",
                                                                  {"note"})) : null});
    }

    /* The file's times set to t (seconds since 1970); quietly not when it's gone. */
    void touch (string path, double t) {
        var times = new Posix.timespec[2];
        times[0] = Posix.timespec () {
            tv_sec = (time_t) Math.floor (t), tv_nsec = (long) ((t - Math.floor (t)) * 1e9)
        };
        times[1] = times[0];
        Posix.utimensat (Posix.AT_FDCWD, path, times, 0);
    }

    /* What `holder` shows now, in place of what it showed. */
    void show (Gtk.Box holder, Json.Node? data, double mtime, bool stale, bool refreshing) {
        var child = holder.get_first_child ();
        if (child != null)
            holder.remove (child);
        Gtk.Widget content;
        try {
            content = build_content (data, mtime, stale, refreshing);
        } catch (Weather.DataError e) {   // not what wttr.in normally sends
            try {
                content = build_content (null, mtime, stale, false, true);
            } catch (Weather.DataError e2) {
                assert_not_reached ();
            }
        }
        holder.append (content);
    }

    /* Show the cache in `holder` at once, and fetch when it's old (or `force`: you asked). */
    void update (Gtk.Box holder, bool force) {
        double mtime;
        var data = Weather.load_cache (out mtime);
        var fresh = data != null && Common.truthy (data) && Weather.is_fresh (mtime);
        show (holder, data, mtime, false, !fresh || force);
        if (fresh && !force)
            return;
        if (force)   // mark the cache as old so fetch () goes online but can still fall back to it
            touch (Weather.CACHE, 0);
        var into = WeakRef (holder);   // not held: a drawer closed meanwhile mustn't be freed by this thread
        Panel.background (() => {
            bool stale;
            var fetched = Weather.fetch (out stale);
            if (stale && force && mtime != 0)   // offline: keep the real "updated" time
                touch (Weather.CACHE, mtime);
            double m;
            Weather.load_cache (out m);
            var shown = fetched != null && Common.truthy (fetched) ? fetched : data;
            var when = m != 0 ? m : mtime;
            GLib.Idle.add (() => {
                var still = (Gtk.Box?) into.get ();
                if (still != null)
                    show (still, shown, when, stale, false);
                return Source.REMOVE;
            });
            Common.bar_signal ();   // the bar picks up the new data
        });
    }

    public Gtk.Widget build (Panel.Panel? win) {
        Weather.load ();
        var outer = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        Theme.load ();
        outer.set_size_request (Theme.SIZE["drawer"], -1);   // one drawer wide (DESIGN.md → Sizes)
        var holder = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        outer.append (holder);
        // the units you chose: USCS, or metric (m) with the wind in m/s (M)
        var address = "wttr.in/%s?%s".printf (Uri.escape_string (Weather.CITY, "/", false), Weather.IMPERIAL ? "u" : "mM");
        outer.append (Panel.footer ({Panel.button (Kit.glyph (0xF0450) + "  Refresh", () => update (holder, true))},
                                    {Panel.button (Kit.glyph (0xF0A33) + "  Full forecast",
                                                   () => Panel.in_terminal ({"curl", "-s", address}, true))}));
        update (holder, false);
        return outer;
    }

    /* How the desktop opens it (drawers.vala), afresh: the bar's clock read again. */
    public Drawers.Spec DRAWER () {
        TIME_ = Common.time_format ();
        return new Drawers.Spec () { build_window = build, css = CSS () };
    }

#if WEATHERPANEL_MAIN
    const string DOC = """
weatherpanel shows the forecast in a window of its own, as Settings → Weather →
Open forecast does.

  weatherpanel           the forecast for rice.toml's city (Settings → Weather)
  weatherpanel CITY      the forecast for CITY
  weatherpanel --help    this text
""";

    int main (string[] args) {
        if (args.length > 1 && (args[1] == "-h" || args[1] == "--help")) {
            stdout.puts (DOC.strip () + "\n");
            return 0;
        }
        if (args.length > 1 && args[1].has_prefix ("-"))
            Common.refuse ("%s isn't an option it takes.".printf (args[1]));
        if (args.length > 2)
            Common.refuse ("it takes one city at most.");
        // a city given on the command line (the bar's cache for it is shared)
        Weather.load (args.length > 1 && args[1] != "" ? args[1] : null);
        var spec = DRAWER ();
        Panel.run ((win) => spec.build_window (win), spec.css);
        return 0;
    }
#endif
}
