/* The bar's keep-awake item: holds a systemd idle inhibitor, which
 * hypridle honours.
 *
 *   idle          its view, once
 *   idle toggle   on (until turned off) / off
 *   idle hour     on for 1 hour (restarts the timer if already on) */
namespace Idle {
    public const string DOC = """idle prints the bar's keep-awake item, and holds a systemd idle inhibitor, which hypridle honours.

  idle           print it once, as the bar shows it: one JSON line
  idle toggle    keep awake until it's turned off, or turn it off
  idle hour      keep awake for an hour (an hour from now, if it's on already)
  idle --help    this text""";

    public const string WHO = "hyppuccin keep-awake";
    public const string OLD_WHO = "Waybar keep-awake";   // one a version before 3.0 started: still turned off by stop ()

    public string UNTIL () {
        return Common.RUNTIME_DIR () + "/idle-inhibit.until";
    }

    public string HYPRIDLE () {
        return Path.build_filename (Environment.get_home_dir (), ".config/hypr/hypridle.conf");
    }

    // md-sleep_off (kept awake) / md-sleep; coffee is hyppuccin's own
    public const string ON = "\xf3\xb0\x92\xb3";    // U+F04B3
    public const string OFF = "\xf3\xb0\x92\xb2";   // U+F04B2
    public const string LISTENER = "listener\\s*\\{[^}]*?timeout\\s*=\\s*(\\d+)[^}]*?on-timeout\\s*=\\s*([^\\n]+)";

    /* GLib.Idle's, passed on: this namespace hides GLib's in every file built beside it,
     * where `Idle.add (…)` means GLib's (the pop-up, the panels, the shell). */
    public uint add (owned SourceFunc function, int priority = Priority.DEFAULT_IDLE) {
        return GLib.Idle.add ((owned) function, priority);
    }

    public uint add_full (int priority, owned SourceFunc function) {
        return GLib.Idle.add_full (priority, (owned) function);
    }

    /* A hypridle listener (stages ()): what it does, after how many minutes. */
    public struct Stage {
        public string label;
        public int minutes;
    }

    double now () {
        return get_real_time () / 1e6;
    }

    /* Pids of our systemd-inhibit, found in /proc by its --who= (no pgrep process). */
    public int[] pids () {
        var ours = Common.pids_of ("systemd-inhibit", {@"--who=$WHO"});
        foreach (var p in Common.pids_of ("systemd-inhibit", {@"--who=$OLD_WHO"}))
            ours += p;
        return ours;
    }

    public void stop () {
        Common.kill (pids ());
        Common.remove (UNTIL ());
    }

    /* Keep awake for `seconds`, or until stop () (0). */
    public void start (int seconds = 0) {
        stop ();
        Common.spawn ({"systemd-inhibit", "--what=idle", @"--who=$WHO", "--why=Turned on from the bar",
                       "sleep", seconds != 0 ? seconds.to_string () : "infinity"});
        if (seconds != 0)   // "<end time> <duration>": the drawer highlights the duration it was started with
            try {
                Common.write_atomic (UNTIL (), @"$((int64) (now () + seconds)) $seconds");
            } catch (FileError e) {
                warning ("%s", e.message);
            }
    }

    /* The running timer's end and duration, each null without one. */
    void timer (out int64? end, out int64? duration) {
        end = duration = null;
        var parts = (Common.read (UNTIL ()) ?? "").split_set (" \t\n\r\x0b\x0c");
        string[] words = {};
        foreach (var p in parts)
            if (p != "")
                words += p;
        var e = words.length > 0 ? Common.to_int (words[0]) : null;
        var d = words.length > 1 ? Common.to_int (words[1]) : null;
        if (e == null || (words.length > 1 && d == null))
            return;
        end = e;
        duration = d;
    }

    /* When the keep-awake timer ends (epoch seconds), or null. */
    public int64? until () {
        int64? end, duration;
        timer (out end, out duration);
        return end;
    }

    /* The duration (seconds) the running timer was started with, or null. */
    public int64? duration () {
        int64? end, duration;
        timer (out end, out duration);
        return duration;
    }

    /* Each hypridle listener, in order (the keep-awake drawer's). conf: hypridle.conf's
     * text (null: read it). */
    public Stage[] stages (string? conf = null) {
        Stage[] out_stages = {};
        try {
            MatchInfo m;
            var text = conf ?? Common.read (HYPRIDLE ()) ?? "";   // kept: m reads it until the last match
            new Regex (LISTENER).match (text, 0, out m);
            while (m.matches ()) {
                var cmd = m.fetch (2);
                var label = "dim" in cmd || "brightness" in cmd ? "Dim" : "lock" in cmd ? "Lock"
                    : "dpms" in cmd ? "Screen off" : "suspend" in cmd ? "Suspend" : "Run";
                out_stages += Stage () { label = label, minutes = (int) (int64.parse (m.fetch (1), 10) / 60) };
                m.next ();
            }
        } catch (RegexError e) {
            assert_not_reached ();
        }
        return out_stages;
    }

    /* Other apps holding an idle inhibitor now (a video player, say). Read as JSON: in
     * the plain table, a name with a space ("Realtime Kit") shifts every column. */
    public string[] others () {
        string[] who = {};
        var parser = new Json.Parser ();
        try {
            var text = Common.cmd_out ({"systemd-inhibit", "--list", "--json=short", "--no-pager"});
            parser.load_from_data (text != "" ? text : "[]");
        } catch (Error e) {
            return {};
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.ARRAY)
            return {};
        foreach (var node in root.get_array ().get_elements ()) {
            // anything else than {"who": text, "what": text, …} spoils the whole list
            if (node.get_node_type () != Json.NodeType.OBJECT)
                return {};
            var o = node.get_object ();
            var what = o.get_member ("what");
            if (what == null || what.get_value_type () != typeof (string))
                return {};
            if (!(("idle" in what.get_string ().split (":"))))
                continue;
            var name = o.get_member ("who");
            if (name == null)
                return {};
            if (name.get_value_type () != typeof (string))
                continue;   // never a match: it isn't ours, and isn't text either
            var n = name.get_string ();
            if (n != WHO && n != OLD_WHO)
                who += n;
        }
        return who;
    }

    /* Whether keep-awake is on, and when it stops (null: until turned off). An expired
     * timer is cleaned up here. */
    public bool status (out int64? end) {
        var active = pids ().length > 0;
        end = active ? until () : null;
        if (end != null && end != 0 && end <= now ()) {
            stop ();
            active = false;
            end = null;
        }
        return active;
    }

    /* {icon, text, class} for the bar (bard reads it; `idle` prints it). */
    public string[] view () {
        int64? end;
        if (!status (out end))
            return {OFF, "Off", "deactivated"};
        var buf = new char[double.DTOSTR_BUF_SIZE];
        return {ON, end != null && end != 0 ? ((end - now ()) / 60).format (buf, "%.0f") + "m" : "On", "activated"};
    }

#if IDLE_MAIN
    int main (string[] args) {
        var cmd = Common.command (args, DOC, {"toggle", "hour"});
        if (cmd == "toggle") {
            if (pids ().length > 0)
                stop ();
            else
                start ();
            Thread.usleep (200000);
            Common.bar_signal ();
        } else if (cmd == "hour") {
            start (3600);
            Thread.usleep (200000);
            Common.bar_signal ();
        } else {
            Common.print_view (view ());
        }
        return 0;
    }
#endif
}
