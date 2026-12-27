/* The bar's watchers: what follows each thing the bar shows.
 *
 * The bar runs each one in a thread of its own, and each hands its view to the bar
 * whenever it changes. A watcher that ends (its event stream quit) or fails starts
 * again after a few seconds, without touching the others. What it follows dies with
 * the process (Common.follow).
 *
 *   bard [NAME …]   run these watchers (all of them, without names) and print each
 *                   view as it comes, one JSON line ({"watcher", "view"}), for testing.
 *                   SIGUSR1 re-reads the polled ones now. Ctrl + C ends it. */
namespace Bard {
    public const string DOC = """bard runs the bar's watchers, which follow each thing the bar shows.

  bard [NAME …]   run these watchers, or all of them, and print each view as it
                  comes: one JSON line ({"watcher", "view"}). SIGUSR1 reads the
                  polled ones again now, and Ctrl + C ends it
  bard --help     this text

The desktop runs each watcher in a thread of its own, and each hands its view to the
bar when it changes. A watcher that ends or fails starts again after a few seconds,
and the others carry on. What it follows ends with the desktop.""";

    /* The programs behind the watchers: hyppuccin doctor reads their names here, and runs
     * each once. */
    public const string[] SCRIPTS = {"audio", "battery", "bluetooth", "brightness", "health", "idle", "media",
                                     "nightlight", "notif", "updates", "vault", "wifi"};

    /* A watcher: follows one thing until it ends (keep_running starts it again). */
    public delegate void Watcher () throws Error;

    /* A polled module's view: {icon, text, class}, as its view () gives it. */
    public delegate string[] View ();

    /* watchers ()'s deliver: the function a watcher hands its view to. */
    public delegate Common.Show Deliver (string name);

    /* A flag a thread can wait for, with a time limit. */
    public class Event : Object {
        Mutex mutex;
        Cond cond;
        bool flag = false;

        public new void set () {
            mutex.lock ();
            flag = true;
            cond.broadcast ();
            mutex.unlock ();
        }

        public void clear () {
            mutex.lock ();
            flag = false;
            mutex.unlock ();
        }

        /* Whether it's set, without waiting (only the checks ask). */
        public bool is_set () {
            mutex.lock ();
            var f = flag;
            mutex.unlock ();
            return f;
        }

        /* → whether it's set, after at most `seconds` */
        public bool wait (double seconds) {
            mutex.lock ();
            var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
            while (!flag)
                if (!cond.wait_until (mutex, end))
                    break;
            var f = flag;
            mutex.unlock ();
            return f;
        }
    }

    HashTable<string, Event>? wake_events = null;   // name → Event: a poke (Common.bar_signal) re-runs the polled watchers now
    Mutex wake_lock;

    /* WAKE: name → its Event. */
    public HashTable<string, Event> WAKE () {
        wake_lock.lock ();
        if (wake_events == null)
            wake_events = new HashTable<string, Event> (str_hash, str_equal);
        var t = wake_events;
        wake_lock.unlock ();
        return t;
    }

    /* A watcher's Event, made when it's first asked for. */
    public Event wake_event (string name) {
        var t = WAKE ();
        wake_lock.lock ();
        var ev = t[name];
        if (ev == null) {
            ev = new Event ();
            t[name] = ev;
        }
        wake_lock.unlock ();
        return ev;
    }

    /* When to ask again after view v, s. */
    public int again_after (string[] v, int every) {
        var cls = v.length > 0 ? v[v.length - 1] : "";
        return cls == "offline" || cls == "error" || cls.has_suffix (" stale") ? int.min (every, 60) : every;
    }

    /* A module without an event stream (keep-awake, night light, brightness, updates,
     * the weather): out (view ()) every `every` s, and at once when woken. A view that says
     * it's offline or stale, or an error (its last word, the class), is asked again in a minute. */
    public Watcher polled (string name, owned View view, int every, owned Common.Show out) {
        var ev = wake_event (name);
        return () => {
            while (true) {
                var v = view ();
                out (v);
                ev.wait (again_after (v, every));
                ev.clear ();
            }
        };
    }

    /* A watcher with its name. */
    public class Entry : Object {
        public string name;
        public Watcher run;

        public Entry (string name, owned Watcher run) {
            this.name = name;
            this.run = (owned) run;
        }
    }

    /* name → the function that follows it, in the bar's order. deliver (name) gives the
     * function that watcher hands its view to: the bar's widgets. The workspace buttons
     * aren't a view of strings: they go to `buttons` (null: to deliver ("workspaces"),
     * as one JSON text, workspaces' buttons_json ()). */
    public GenericArray<Entry> watchers (Deliver deliver, owned Workspaces.Show? buttons = null) {
        var found = new GenericArray<Entry> ();
        Workspaces.Show ws_out;
        if (buttons != null) {
            ws_out = (owned) buttons;
        } else {
            var as_text = deliver ("workspaces");
            ws_out = (b) => as_text ({Workspaces.buttons_json (b)});
        }
        Workspaces.other_screen = () => wake_event ("bright").set ();
        var app = deliver ("app");   // from the same socket: the app in use
        Workspaces.in_front = (cls) => app ({Common.app_name (cls)});
        found.add (new Entry ("workspaces", () => Workspaces.run (ws_out)));
        var health = deliver ("health");
        found.add (new Entry ("health", () => Health.run (health)));
        var audio = deliver ("audio");
        found.add (new Entry ("audio", () => Audio.run (audio)));
        var net = deliver ("net");
        found.add (new Entry ("net", () => Wifi.run (net)));
        var bt = deliver ("bt");
        found.add (new Entry ("bt", () => Bluetooth.run (bt)));
        var bat = deliver ("bat");
        found.add (new Entry ("bat", () => Battery.run (bat)));
        var notif = deliver ("notif");
        found.add (new Entry ("notif", () => Notif.run (notif)));
        var media = deliver ("media");
        found.add (new Entry ("media", () => Media.run (media)));
        found.add (new Entry ("idle", polled ("idle", Idle.view, 60, deliver ("idle"))));
        found.add (new Entry ("night", polled ("night", Nightlight.view, 300, deliver ("night"))));
        found.add (new Entry ("bright", polled ("bright", Brightness.view, 60, deliver ("bright"))));
        found.add (new Entry ("vault", polled ("vault", Vault.view, 5, deliver ("vault"))));   // it also locks by itself
        found.add (new Entry ("upd", polled ("upd", Updates.view, 600, deliver ("upd"))));
        return found;
    }

    /* Run a watcher for ever. Every follower (pactl subscribe …) is started from this
     * thread, which never exits, so --pdeathsig (tied to the creating thread) fires only
     * when the process itself ends. A watcher that keeps failing at once (a tool missing,
     * D-Bus down) is retried with a growing pause, up to a minute, and its error is
     * logged once per streak, not every few seconds. */
    public void keep_running (string name, Watcher fn) {
        var delay = 3, streak = 0;
        while (true) {
            var started = get_monotonic_time ();
            string? err = null;
            try {
                fn ();
            } catch (Error e) {
                err = e.message + "\n";
            }
            if (get_monotonic_time () - started > 60 * TimeSpan.SECOND) {   // it ran fine for a while: start over
                delay = 3;
                streak = 0;
            }
            streak++;
            if (err != null && streak == 1)
                stderr.printf ("bard: the %s watcher failed. It tries again by itself, waiting longer each time, "
                               + "up to a minute.\n%s", name, err);
            Thread.usleep ((ulong) delay * 1000000);
            delay = int.min (delay * 2, 60);
        }
    }

    public void wake () {
        var t = WAKE ();
        wake_lock.lock ();
        var events = t.get_values ();
        wake_lock.unlock ();
        foreach (var ev in events)
            ev.set ();
    }

    Mutex printing;

    /* A test run's deliver (): each view as a JSON line, one at a time. */
    public Common.Show printed (string name) {
        var watcher = name;
        return (view) => {
            string[] parts = {};
            if (watcher == "workspaces" && view.length == 1)   // the buttons: an object, as workspaces gives it
                parts += view[0];
            else
                foreach (var v in view)
                    parts += Common.json_string (v);
            printing.lock ();
            print ("{\"watcher\": %s, \"view\": [%s]}\n", Common.json_string (watcher), string.joinv (", ", parts));
            stdout.flush ();
            printing.unlock ();
        };
    }

#if BARD_MAIN
    int main (string[] args) {
        foreach (var a in args[1:args.length])
            if (a == "-h" || a == "--help") {
                print ("%s\n", DOC.strip ());
                return 0;
            }
        var found = watchers (printed);
        string[] all = {};
        foreach (var e in found.data)
            all += e.name;
        var names = args.length > 1 ? args[1:args.length] : all;
        string[] unknown = {};
        foreach (var n in names)
            if (!(n in all))
                unknown += n;
        if (unknown.length > 0)
            Common.refuse ("No watcher is called %s. The watchers: %s.".printf (string.joinv (" or ", unknown),
                                                                                string.joinv (", ", all)));
        Unix.signal_add (Posix.Signal.USR1, () => {
            wake ();
            return Source.CONTINUE;
        });
        var loop = new MainLoop ();
        Unix.signal_add (Posix.Signal.INT, () => {   // Ctrl + C: the end, quietly
            loop.quit ();
            return Source.REMOVE;
        });
        foreach (var name in names)
            foreach (var e in found.data)
                if (e.name == name) {
                    var entry = e;
                    new Thread<void> (name, () => keep_running (entry.name, entry.run));
                    break;
                }
        loop.run ();
        return 0;
    }
#endif
}
