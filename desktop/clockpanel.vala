/* The clock drawer: drops down under the bar's clock (its click;
 * again to close).
 *
 * Local time, named after the system's time zone: the drawer's one big value. The second
 * clock (rice.toml [bar] second_clock, Settings → Desktop → Bar) is a row below it, and a
 * month calendar with ISO week numbers comes last. Times follow the bar's clock
 * (rice.toml [bar] clock_24h). Calendar: scroll, the chevrons or ←/→ to change month;
 * click the month's name (or press Home) for today. */
namespace Clockpanel {
    // rice.toml [bar] as the drawer opened (DRAWER () reads it again)
    Json.Object? BAR_ = null;
    bool H24_ = true;
    string HM_;

    public Json.Object BAR () {
        if (BAR_ == null)
            read_bar ();
        return BAR_;
    }

    public bool H24 () {
        BAR ();
        return H24_;
    }

    /* Hours and minutes; 12 hours add AM/PM after them. */
    public string HM () {
        BAR ();
        return HM_;
    }

    void read_bar () {
        BAR_ = Common.bar_settings ();
        H24_ = Common.time_format (BAR_) == "%H:%M";
        HM_ = H24_ ? "%H:%M" : "%I:%M";
    }

    public const string CLOCK = "\xf3\xb0\xa5\x94";   // U+F0954: md-clock (as the bar's clock)
    public const string EARTH = "\xf3\xb0\x87\xa7";   // U+F01E7: md-earth

    /* Text, colours and the "today" mark are kit classes; only the calendar grid's own
     * layout is here (DESIGN.md → The kit). */
    public string CSS () {
        return "\n.cal-head { margin: %dpx 0 %dpx 0; }\n".printf (Panel.L (), Panel.XS ())
               + ".cal label { min-height: %dpx; }\n".printf (Theme.SIZE["control"])
               + ".cal .wk   { border-right: 1px solid %s; }\n".printf (Theme.COLORS["border"]);
    }

    /* '+2h' / '−1h30' relative to local time, or 'same time'. */
    public string fmt_offset (TimeZone tz) {
        var local = new DateTime.now_local ().get_utc_offset ();
        var there = new DateTime.now (tz).get_utc_offset ();
        var diff = (int) Math.floor ((there - local) / (double) TimeSpan.MINUTE);
        if (diff == 0)
            return "same time";
        var h = diff.abs () / 60, m = diff.abs () % 60;
        return (diff > 0 ? "+" : "−") + @"$(h)h" + (m != 0 ? "%02d".printf (m) : "");
    }

    /* A clock of the drawer: its name, and its time zone (null: local time). */
    public class Zone : Object {
        public string name;
        public string? tz;

        public Zone (string name, string? tz) {
            this.name = name;
            this.tz = tz;
        }
    }

    /* Here, then the second clock if set. */
    public Zone[] zones () {
        var real = Posix.realpath ("/etc/localtime") ?? "/etc/localtime";
        var at = real.index_of ("/zoneinfo/");
        var here = at >= 0 ? real.substring (at + "/zoneinfo/".length) : "";
        Zone[] out_zones = {new Zone (here != "" ? Common.city_of (here) : "Local time", null)};
        var second = setting ("second_clock");
        if (second != "") {
            if (zone_named (second) != null) {
                var name = setting ("second_clock_name");
                out_zones += new Zone (name != "" ? name : Common.city_of (second), second);
            }   // else not a time zone, typed by hand
        }
        return out_zones;
    }

    /* The time zone called `name`, or null for a name that isn't one. */
    TimeZone? zone_named (string name) {
        try {
            return new TimeZone.identifier (name);
        } catch (Error e) {
            return null;
        }
    }

    /* rice.toml's [bar] `key` as text, "" when it isn't set. */
    string setting (string key) {
        var n = BAR ().get_member (key);
        return Common.truthy (n) ? Drawers.str (n).strip () : "";
    }

    /* The local time: the drawer's header (the city, the time zone's abbreviation) and its
     * one big value, the time (seconds smaller), with the date under it. */
    public class Here : Gtk.Box {
        public Gtk.Label abbr;
        public Gtk.Label time;
        public Gtk.Label secs;
        public Gtk.Label sub;

        public Here (string city) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            abbr = Panel.label ("", {"muted"}, 1);
            time = Panel.label ("", {"text-display", "bold", "bright", "mono"});
            secs = Panel.label ("", {"bold", "muted", "mono"});
            secs.valign = Gtk.Align.END;
            secs.margin_bottom = Panel.XS ();
            sub = Panel.label ("", {"hero-sub"});
            append (Panel.header (CLOCK, city, null, abbr));
            append (Panel.hbox ({time, secs}, Panel.XS ()));
            append (sub);
        }

        public void tick () {
            var now = new DateTime.now_local ();
            time.set_label (now.format (HM ()));
            secs.set_label (now.format (H24 () ? "%S" : "%S %p"));
            sub.set_label (now.format ("%A, %-d %B"));
            abbr.set_label (now.format ("%Z"));
        }
    }

    /* The second clock: a row with the time there at title size (the local time is the one
     * big value), the date there and the offset; redrawn when its minute changes. */
    public class There : Gtk.Box {
        public string city;
        public TimeZone tz;
        string[]? shown = null;

        public There (string city, string tzname) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            margin_top = Panel.S ();
            this.city = city;
            tz = zone_named (tzname) ?? new TimeZone.utc ();
        }

        public void tick () {
            var now = new DateTime.now (tz);
            string[] now_shown = {now.format (H24 () ? HM () : HM () + " %p"),
                                  now.format ("%A, %-d %B") + " · " + fmt_offset (tz)};
            if (shown != null && shown[0] == now_shown[0] && shown[1] == now_shown[1])
                return;
            shown = now_shown;
            var child = get_first_child ();
            if (child != null)
                remove (child);
            append (Panel.item_list ({Panel.item (EARTH, city, now_shown[1], "", false, null, null,
                                                  Panel.label (now_shown[0], {"text-title", "bold", "bright", "mono"},
                                                               1))}));
        }
    }

    /* A day (no time of day, no time zone). */
    DateTime day (int year, int month, int d) {
        return new DateTime.utc (year, month, d, 0, 0, 0);
    }

    DateTime today () {
        var now = new DateTime.now_local ();
        return day (now.get_year (), now.get_month (), now.get_day_of_month ());
    }

    /* Month grid, Monday first, ISO week numbers on the left. */
    public class Calendar : Gtk.Box {
        public int year;
        public int month;
        public Gtk.Label month_label;
        public Gtk.Button title;
        public Gtk.Grid grid;

        public Calendar () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            var t = today ();
            year = t.get_year ();
            month = t.get_month ();

            var head = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            head.add_css_class ("cal-head");
            month_label = Panel.label ("", {"text-large", "bold", "bright"}, 0.5f);   // the button's own colour would win
            title = new Gtk.Button ();   // back to today
            title.child = month_label;
            title.hexpand = true;
            title.add_css_class ("flat");
            title.clicked.connect (() => go_today ());
            head.append (chevron (this, 0xF0141, -1, "Previous month"));
            head.append (title);
            head.append (chevron (this, 0xF0142, 1, "Next month"));

            grid = new Gtk.Grid ();
            grid.column_homogeneous = true;
            grid.add_css_class ("cal");
            append (head);
            append (grid);

            var scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL
                                                        | Gtk.EventControllerScrollFlags.DISCRETE);
            scroll.scroll.connect ((dx, dy) => {
                shift (dy > 0 ? 1 : -1);
                return true;
            });
            add_controller (scroll);
            render ();
        }

        static Gtk.Button chevron (Calendar cal, unichar glyph, int months, string tooltip) {
            unowned Calendar shifted = cal;   // not held: the calendar holds the button
            return Panel.button (Kit.glyph (glyph), () => shifted.shift (months), {"flat", "icon"}, tooltip);
        }

        public void go_today () {
            var t = today ();
            year = t.get_year ();
            month = t.get_month ();
            render ();
        }

        public void shift (int n) {
            var months = year * 12 + month - 1 + n;
            year = Common.floordiv (months, 12);
            month = Common.floormod (months, 12) + 1;
            render ();
        }

        public void put (string text, int col, int row, string[] classes = {}) {
            string[] all = {"mono"};
            foreach (var c in classes)
                all += c;
            grid.attach (Panel.label (text, all, 0.5f), col, row, 1, 1);
        }

        public void render () {
            Gtk.Widget? child;
            while ((child = grid.get_first_child ()) != null)
                grid.remove (child);
            var t = today ();
            var first = day (year, month, 1);
            month_label.set_label (first.format ("%B %Y"));

            put ("Wk", 0, 0, {"text-small", "muted"});
            var monday = day (2024, 1, 1);   // a Monday: Mon … Sun, meta text, as Wk (not captions)
            for (var i = 0; i < 7; i++) {
                var name = monday.add_days (i).format ("%a");
                put (name.substring (0, name.index_of_nth_char (int.min (2, name.char_count ()))), i + 1, 0,
                     {"text-small", "muted"});
            }

            // the weeks the month touches, Monday first, then more to six (constant height)
            var start = first.add_days (1 - first.get_day_of_week ());
            var last = first.add_months (1).add_days (-1);
            var weeks = 0;
            while (start.add_days (7 * weeks).compare (last) <= 0)
                weeks++;
            weeks = int.max (weeks, 6);
            for (var r = 1; r <= weeks; r++) {
                var week_start = start.add_days (7 * (r - 1));
                var this_week = week_start.get_week_numbering_year () == t.get_week_numbering_year ()
                                && week_start.get_week_of_year () == t.get_week_of_year ();
                put (week_start.get_week_of_year ().to_string (), 0, r,
                     this_week ? new string[] {"wk", "text-small", "accent", "bold"}
                               : new string[] {"wk", "text-small", "muted"});
                for (var c = 0; c < 7; c++) {
                    var d = week_start.add_days (c);
                    string[] cls = {};
                    if (d.get_month () != month)
                        cls += "disabled";
                    else if (d.compare (t) == 0)
                        cls += "chosen";
                    else if (c >= 5)
                        cls += "subtle";
                    put (d.get_day_of_month ().to_string (), c + 1, r, cls);
                }
            }
        }
    }

    public Calendar? cal = null;

    public Gtk.Widget build (Panel.Panel? win) {
        var zs = zones ();
        var here = new Here (zs[0].name);
        There[] others = {};
        for (var i = 1; i < zs.length; i++)
            others += new There (zs[i].name, zs[i].tz);
        cal = new Calendar ();
        var c = cal;
        Gtk.Widget?[] cards = {here};
        foreach (var o in others)
            cards += o;
        cards += c;
        var box = Panel.vbox (cards);
        box.set_size_request (Theme.SIZE["drawer"], -1);

        var ticker = new Ticker (here, others, c);
        ticker.tick ();
        box.map.connect (() => ticker.start ());
        box.unmap.connect (() => ticker.stop ());
        return box;
    }

    /* The drawer's clocks, a tick each second, on the second, only while it's shown:
     * closed, it stops, and nothing of the drawer is kept. */
    class Ticker : Object {
        Here here;
        There[] others;
        Calendar cal;
        DateTime shown_day;
        uint timer = 0;

        public Ticker (Here here, There[] others, Calendar cal) {
            this.here = here;
            this.others = others;
            this.cal = cal;
            shown_day = today ();
        }

        public bool tick () {
            here.tick ();
            foreach (var o in others)
                o.tick ();
            if (today ().compare (shown_day) != 0) {   // midnight: move the "today" mark
                shown_day = today ();
                cal.render ();
            }
            return Source.CONTINUE;
        }

        public void start () {
            if (timer != 0)
                return;
            tick ();
            timer = Timeout.add (1000 - new DateTime.now_local ().get_microsecond () / 1000, () => {
                tick ();
                timer = Timeout.add (1000, tick);
                return Source.REMOVE;
            });
        }

        public void stop () {
            if (timer != 0)
                Source.remove (timer);
            timer = 0;
        }
    }

    public bool on_key (uint keyval) {
        if (cal == null)
            return false;
        if (keyval == Gdk.Key.Left || keyval == Gdk.Key.Page_Up)
            cal.shift (-1);
        else if (keyval == Gdk.Key.Right || keyval == Gdk.Key.Page_Down)
            cal.shift (1);
        else if (keyval == Gdk.Key.Home)
            cal.go_today ();
        else
            return false;
        return true;
    }

    /* How the desktop opens it (drawers.vala), afresh: rice.toml [bar] read again. */
    public Drawers.Spec DRAWER () {
        read_bar ();
        cal = null;
        return new Drawers.Spec () { build_window = build, css = CSS (), on_key = on_key };
    }
}
