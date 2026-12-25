/* The bar's night light item (hyprsunset).
 *
 *   nightlight          its view, once
 *   nightlight toggle   on/off
 *   nightlight warmer   -250K (only while on)
 *   nightlight cooler   +250K (only while on)
 *
 * The chosen temperature is remembered between toggles and reboots. */
namespace Nightlight {
    public const string DOC = """nightlight prints the bar's night light item, and works hyprsunset.

  nightlight           print it once, as the bar shows it: one JSON line
  nightlight toggle    turn it on or off
  nightlight warmer    250K warmer, while it's on
  nightlight cooler    250K cooler, while it's on
  nightlight --help    this text

The warmth you chose is kept between toggles and reboots.""";

    public string STATE () {
        return Path.build_filename (Common.STATE_DIR (), "rice", "nightlight-temp");
    }

    public string OLD_STATE () {   // where it was until 2.2: moved on first read
        return Path.build_filename (Common.STATE_DIR (), "nightlight-temp");
    }

    public const int DEFAULT = 4000;
    public const int MIN = 2500;
    public const int MAX = 6000;
    public const int STEP = 250;
    public const string ON = "\xf3\xb0\x96\x94";    // U+F0594: moon
    public const string OFF = "\xf3\xb0\x96\x99";   // U+F0599: sun

    /* The saved temperature (K). */
    public int temp () {
        var state = STATE ();
        if (!FileUtils.test (state, FileTest.EXISTS) && FileUtils.test (OLD_STATE (), FileTest.EXISTS)) {
            DirUtils.create_with_parents (Path.get_dirname (state), 0777);
            FileUtils.rename (OLD_STATE (), state);
        }
        var t = Common.read_int (state);
        return t == null ? DEFAULT : (int) int64.min (MAX, int64.max (MIN, t));
    }

    public bool running () {
        return Common.pids_of ("hyprsunset").length > 0;
    }

    /* Remember the temperature (also the night light drawer's). */
    public void save (int t) {
        try {
            Common.write_atomic (STATE (), t.to_string ());
        } catch (FileError e) {
            warning ("%s", e.message);
        }
    }

    public void adjust (int delta) {
        if (!running ())
            return;
        var t = int.min (MAX, int.max (MIN, temp () + delta));
        save (t);
        Common.cmd_out ({"hyprctl", "hyprsunset", "temperature", t.to_string ()});
        Common.bar_signal ();
    }

    /* Turn hyprsunset on/off (on=null: flip it) at the saved temperature. */
    public void toggle (bool? on = null) {
        var pids = Common.pids_of ("hyprsunset");
        // a value of its own: valac would point a changed `on` at one that's gone after the if
        bool turn_on = on != null ? (bool) on : pids.length == 0;
        if (!turn_on)
            Common.kill (pids);
        else if (pids.length == 0)   // never a second one
            Common.spawn ({"hyprsunset", "-t", temp ().to_string ()});
    }

    public string feel (int t) {
        return t <= 3000 ? "Candlelight" : t <= 4000 ? "Warm" : t <= 5000 ? "Soft" : "Barely tinted";
    }

    /* {icon, text, class} for the bar (bard reads it). */
    public string[] view () {
        var on = running ();
        var t = temp ();
        return {on ? ON : OFF, on ? @"$(t)K" : "Off", on ? "on" : "off"};
    }

#if NIGHTLIGHT_MAIN
    int main (string[] args) {
        var cmd = Common.command (args, DOC, {"toggle", "warmer", "cooler"});
        if (cmd == "toggle") {
            toggle ();
            Thread.usleep (200000);
            Common.bar_signal ();
        } else if (cmd == "warmer") {
            adjust (-STEP);
        } else if (cmd == "cooler") {
            adjust (+STEP);
        } else {
            Common.print_view (view ());
        }
        return 0;
    }
#endif
}
