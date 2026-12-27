/* The desktop's resident half, which `desktop` starts at login: the
 * bar (bar.vala), its drawers (drawers.vala), the volume pop-up (osd.vala) and the menus
 * (menus.vala), each built once, and the screenshots (screenshot.vala), in one process. Other programs reach it on the session
 * bus, as org.hyppuccin.Desktop: `desktop --help` says how. One at a time: a second one
 * stops at once. */

[DBus (name = "org.hyppuccin.Desktop.Error")]
public errordomain DesktopError {
    UNKNOWN
}

[DBus (name = "org.hyppuccin.Desktop")]
public class Front : Object {
    DesktopShell.Pieces own;

    public Front (DesktopShell.Pieces own) {
        this.own = own;
    }

    public void show (string what) throws DesktopError, DBusError, IOError {
        Common.event ("ASKED show " + what);
        if (what == "bar") {
            own.bars.shown (true);
        } else if (!Names.shows (what)) {
            throw new DesktopError.UNKNOWN ("Nothing called %s to show.", what);
        } else if (what in Names.DRAWERS) {
            own.show_drawer (what, null);
        } else if (what in Names.POPUPS) {
            own.popup.ask (what);
        } else {
            own.menus.show (what);
        }
    }

    public void screenshot (string what) throws DesktopError, DBusError, IOError {
        Common.event ("ASKED screenshot " + what);
        if (!(what in Names.SCREENSHOTS))
            throw new DesktopError.UNKNOWN ("No screenshot called %s.", what);
        own.shots.take (what);
    }

    public void hide (string what) throws DesktopError, DBusError, IOError {
        Common.event ("ASKED hide " + what);
        if (what == "bar")
            own.bars.shown (false);
        else if (what == "drawer")
            own.drawers.close ();
    }

    /* Start again from what's on disk (rice apply): the answer leaves first. */
    public void reload () throws DesktopError, DBusError, IOError {
        Common.event ("ASKED reload");
        GLib.Idle.add (() => {
            try {
                own.conn.flush_sync ();
            } catch (Error e) {
            }
            DesktopShell.start_again ();
            return Source.REMOVE;
        });
    }
}

namespace DesktopShell {
    const string DOC = """
desktop-shell is the desktop: the bar, its drawers, the menus, the volume pop-up and the
screenshots.

  desktop-shell           run it (the session starts it at login, through desktop)
  desktop-shell --help    this text

One runs at a time. desktop --help says how to reach the running one.
""";

    string exe;
    string[] args;

    /* Its pieces, built once; the bar only once the bus name is this one's. */
    public class Pieces : Object {
        public DBusConnection conn;
        public Osd.Popup popup;
        public Menus.Menus menus;
        public Screenshot.Taker shots;
        public Drawers.Drawers drawers;
        public Bar.Bars? bars = null;

        public Pieces (Gtk.Application app) {
            popup = new Osd.Popup (app);
            menus = new Menus.Menus (app);
            shots = new Screenshot.Taker (app);
            drawers = new Drawers.Drawers (app);
            GLib.Idle.add (menus.warm);   // the app drawer, ready before it's asked for
        }

        /* One drawer at a time: the notification centre closes, in its own process. */
        public void show_drawer (string name, Panel.Where? where) {
            conn.call.begin ("org.freedesktop.Notifications", "/org/hyppuccin/Notifications",
                             "org.hyppuccin.Notifications", "Hide", null, null,
                             DBusCallFlags.NO_AUTO_START, 2000, null);
            drawers.show (name, where);
        }
    }

    /* The same program again, from what's on disk now (the path, not /proc/self/exe:
     * after `make`, that's the old file). */
    public void start_again () {
        Common.log_line ("starting again");
        Posix.execv (exe, args);
    }

    /* This process's children from before `desktop reload` gave it a new program: the old
     * watchers' followers, which ended with it. Nothing here waits for them, so each would
     * stay a zombie. Asked before this program starts a child of its own. */
    int[] leftovers () {
        var me = ((int) Posix.getpid ()).to_string ();
        int[] found = {};
        try {
            var dir = Dir.open ("/proc");
            string? name;
            while ((name = dir.read_name ()) != null) {
                int64 pid;
                if (!int64.try_parse (name, out pid, null, 10))
                    continue;
                string stat;
                try {
                    FileUtils.get_contents ("/proc/%s/stat".printf (name), out stat);
                } catch (FileError e) {
                    continue;
                }
                var at = stat.last_index_of (") ");
                if (at < 0)
                    continue;
                var rest = stat.substring (at + 2).split (" ");   // state, ppid, …
                if (rest.length > 1 && rest[1] == me)
                    found += (int) pid;
            }
        } catch (FileError e) {
        }
        return found;
    }

    /* Wait for those of `pids` that have ended; one still running is left to a later call. */
    void reap (int[] pids) {
        foreach (var pid in pids) {
            int status;
            Posix.waitpid ((Posix.pid_t) pid, out status, Posix.WNOHANG);
        }
    }

    int main (string[] argv) {
        try {
            exe = FileUtils.read_link ("/proc/self/exe");
        } catch (FileError e) {
            exe = argv[0];
        }
        args = argv;
        Common.command (argv, DOC);
        Common.keep_log ("desktop");
        var old = leftovers ();   // before any child of ours
        reap (old);
        GLib.Timeout.add_seconds (5, () => {   // one that was still ending
            reap (old);
            return Source.REMOVE;
        });
        if (Kit.test_windows ())
            Environment.set_prgname ("rice-test");
        var app = new Gtk.Application (null, ApplicationFlags.DEFAULT_FLAGS);   // no id: the bus name keeps it to one
        app.hold ();   // alive with no window open
        string? why = null;
        Pieces? own = null;
        var named = false;
        app.activate.connect (() => {
            Kit.load_style ();
            own = new Pieces (app);
            Bus.own_name (BusType.SESSION, Names.BUS, BusNameOwnerFlags.DO_NOT_QUEUE,
                (conn) => {
                    own.conn = conn;
                    try {
                        conn.register_object (Names.OBJECT, new Front (own));
                    } catch (IOError e) {
                        why = "it couldn't offer itself on the session bus: " + e.message;
                        app.quit ();
                    }
                },
                () => {
                    named = true;
                    // only now: a second one must not draw bars before it learns it's one too many
                    own.bars = new Bar.Bars (app, own.menus.show, own.show_drawer);
                    app.shutdown.connect (() => own.bars.stop ());
                    Common.event ("READY");
                },
                (conn) => {
                    if (!named) {   // another one has it, or there's no bus
                        why = conn != null ? "it's running already." : "it couldn't reach the session bus.";
                        app.quit ();
                    }
                });
        });
        Panel.quit_on_term (app);
        app.run (null);
        if (why != null)
            printerr ("desktop: %s\n", why);
        Common.log_line ("exit");
        if (why != null)
            return 1;
        return 0;
    }
}
