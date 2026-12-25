/* Weather: the bar's city (checked with wttr.in first) and units (rice.toml [weather]).
 * wttr.in is asked with curl. */
namespace PageWeather {
    class Lookup : Object {
        public Gtk.Entry entry;
        public Ui.Line found;
        int asked = 0;   // how many lookups so far: only the latest one's answer counts

        public void lookup () {
            var city = entry.get_text ().strip ();
            if (city == "")
                return;
            found.say ("Looking up %s…".printf (city), false, null, "muted");
            var nth = ++asked;
            Panel.background (() => {
                var url = "https://wttr.in/%s?format=j1".printf (Uri.escape_string (city, "/", false));
                // redirects followed, 12 s at most; the HTTP status on the last line
                var r = Core.run ({"curl", "-sL", "-m", "12", "-A", "curl/8", "-w", "\n%{http_code}", url}, 15);
                var body = r.stdout;
                var nl = body.last_index_of ("\n");
                var code = nl >= 0 ? int.parse (body.substring (nl + 1).strip ()) : 0;
                body = nl >= 0 ? body.substring (0, nl) : "";
                if (r.returncode != 0 || code == 0) {   // no network, a timeout
                    Core.later (() => done (nth, city, null, "Couldn't reach wttr.in. Try again in a minute."));
                    return;
                }
                if (code >= 400) {
                    Core.later (() => done (nth, city, null, code == 404
                        ? "wttr.in doesn't know %s. Check the spelling, or try a town nearby.".printf (city)
                        : "Couldn't reach wttr.in. Try again in a minute."));
                    return;
                }
                string said;
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (body);
                    var data = parser.get_root ();
                    var cur = Weather.item (Weather.member (data, "current_condition"), 0);
                    var area = Weather.item (Weather.member (data, "nearest_area"), 0);
                    string[] parts = {};
                    foreach (var k in new string[] {"areaName", "region", "country"}) {
                        var x = Weather.member (area, k);
                        if (x.get_node_type () == Json.NodeType.ARRAY && x.get_array ().get_length () > 0) {
                            var v = Weather.member (Weather.item (x, 0), "value");
                            if (v.get_value_type () == typeof (string) && v.get_string () != "")
                                parts += v.get_string ();
                        }
                    }
                    var desc = Weather.member (Weather.item (Weather.member (cur, "weatherDesc"), 0), "value");
                    if (desc.get_value_type () != typeof (string))
                        throw new Weather.DataError.UNEXPECTED ("weatherDesc");
                    said = "\xf3\xb0\x84\xac" + "  %s · %s %s".printf (string.joinv (", ", parts),   // U+F012C
                                                                       Weather.temp (cur, "temp_"), desc.get_string ().strip ());
                } catch (GLib.Error e) {   // an answer without the weather in it (bad JSON, a missing field)
                    string why = e.message.char_count () > 40 ? e.message.substring (0, e.message.index_of_nth_char (40))
                                                           : e.message;
                    Core.later (() => done (nth, city, null, "wttr.in's answer for %s had no weather in it (%s). ".printf (city, why)
                                                        + "Try again in a minute."));
                    return;
                }
                // prime the bar's cache for the new city, so it shows at once (else the bar fetches it)
                try {
                    Common.write_atomic (Weather.cache_path (city), body);
                } catch (FileError e) {
                }
                Core.later (() => done (nth, city, said, null));
            });
        }

        void done (int nth, string city, string? ok, string? err) {
            if (nth != asked)   // another city was asked for meanwhile
                return;
            if (ok != null) {
                var entries = new Json.Object ();
                entries.set_string_member ("city", city);
                var not_saved = Core.save_keys ("weather", entries);
                found.say (not_saved != "" ? not_saved : ok, not_saved != "");
            } else {
                var keeps = "";
                try {
                    keeps = Core.text (Core.table (Core.lead (), "weather"), "city");
                } catch (GLib.Error e) {
                }
                found.say (err + (keeps != "" ? " The bar keeps %s.".printf (keeps) : ""), true);
            }
        }
    }

    public Gtk.Widget weather_page (Window.Window win) throws GLib.Error {
        var w = Core.table (Core.lead (), "weather");
        var st = new Lookup ();
        st.entry = new Gtk.Entry ();
        st.entry.text = Core.text (w, "city");
        st.entry.placeholder_text = "City, e.g. Lisbon";
        st.entry.width_chars = 22;
        st.found = Ui.message ();
        st.entry.activate.connect (() => st.lookup ());
        var line = Panel.vbox ({st.found});
        line.margin_start = Kit.M ();
        line.margin_end = Kit.M ();
        line.margin_bottom = Kit.S ();
        return Ui.page ("Weather", "The bar's weather and its forecast drawer (wttr.in, rice.toml [weather]).", {
            Ui.group ("Location", {
                Ui.row ("City", "Press Enter: wttr.in checks it, then it's saved", {st.entry}),
                line
            }),
            Ui.group ("Units", {
                Ui.row ("Units", null, {Ui.dropdown ({"metric", "imperial"}, Core.text (w, "units"), (u) => {
                    Core.save ("weather", "units", Core.str_value (u));
                    Weather.load ();
                    Weather.IMPERIAL = u == "imperial";   // the lookup's line too
                }, {"Metric (°C, km/h)", "Imperial (°F, mph)"}, false, 15)})
            }),
            Ui.group ("Forecast", {Ui.row ("Forecast", "Next hours and three days", {
                Panel.pill ("Open forecast", () => Panel.sh ({Path.build_filename (Core.ROOT (), "bin/weatherpanel")})),
                Panel.pill ("Refresh now", () => Panel.sh ({Path.build_filename (Core.ROOT (), "bin/weather"), "--refresh"}))
            })})
        });
    }
}
