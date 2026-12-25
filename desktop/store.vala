/* The notifications there are, and what happens to them: they come
 * in, they're replaced, used, dismissed, brought back, and kept over a restart.
 * popups.vala shows them on screen and centre.vala in the notification centre; both ask
 * this what there is. */
namespace Store {
    // why one is gone, as the specification numbers it
    public const uint EXPIRED = 1;
    public const uint DISMISSED = 2;
    public const uint CLOSED = 3;
    public const uint OTHER = 4;
    public const int KEPT = 100;   // the most it keeps; then the oldest go

    /* "on" or "off" */
    public string DND () {
        return Path.build_filename (Common.STATE_DIR (), "rice/do-not-disturb");
    }

    /* Where they're kept over a restart: in this login's own folder, as focus mode's
     * state is, so the next login starts with none. Never on the disk. */
    public string saved_file () {
        return Path.build_filename (Common.RUNTIME_DIR (), "hypr", Environment.get_variable ("HYPRLAND_INSTANCE_SIGNATURE") ?? "",
                                    "notifications.json");
    }

    /* What shows them on screen (popups.vala's Popups): the store tells it. */
    public interface OnScreen : Object {
        public abstract void show (Notice.Notice n);
        public abstract void take (uint i, bool fade = true);
        public abstract void clear ();
        public abstract uint[] shown ();   // the ids on screen, in the order they came
    }

    /* The notification centre (centre.vala's Centre). */
    public interface InCentre : Object {
        public abstract bool open { get; }
        public abstract void toggle ();
        public abstract void draw ();
        public abstract void close ();
    }

    public delegate void Tell (string signal, Variant values);
    public delegate string? TokenFunc ();

    /* The notifications there are, and what happens to them. tell (signal, values) says
     * it on the bus; popups and centre show them (Notifications.Service gives it both). */
    public class Store {
        public Tell tell;
        public GenericArray<Notice.Notice> all = new GenericArray<Notice.Notice> ();    // the oldest first
        public GenericArray<Notice.Notice> gone = new GenericArray<Notice.Notice> ();   // just dismissed in the centre: Undo brings them back
        public uint last = 0;
        public bool dnd;
        public bool quiet = false;
        public OnScreen? popups = null;
        public InCentre? centre = null;
        public uint saving = 0;
        public TokenFunc read_token = token;   // the tests' stand-in: a real one needs a window on screen

        public Store (owned Tell tell) {
            this.tell = (owned) tell;
            dnd = Common.read (DND ()) == "on";
        }

        public Notice.Notice? find (uint i) {
            foreach (var n in all)
                if (n.id == i)
                    return n;
            return null;
        }

        static void drop (GenericArray<Notice.Notice> list, uint i) {
            for (var k = (int) list.length - 1; k >= 0; k--)
                if (list[k].id == i)
                    list.remove_index (k);
        }

        static bool holds (GenericArray<Notice.Notice> list, uint i) {
            foreach (var n in list)
                if (n.id == i)
                    return true;
            return false;
        }

        // ── from the apps ──

        /* Take a new one in. → its id: the one it replaces has it, else the next. */
        public uint notify (Notice.Notice n, uint replaces = 0) {
            uint same = 0;
            if (n.tag != "") {
                foreach (var o in all) {
                    if (o.tag == n.tag && o.key == n.key) {
                        same = o.id;
                        break;
                    }
                }
            }
            n.id = replaces != 0 ? replaces : same != 0 ? same : next_id ();
            drop (all, n.id);
            drop (gone, n.id);
            all.add (n);
            while (all.length > KEPT) {
                Notice.Notice? oldest = null;   // critical ones last, then by when they came; never the new one
                foreach (var o in all)
                    if (o != n && (oldest == null || sooner (o, oldest)))
                        oldest = o;
                close (oldest.id, OTHER);
            }
            if (centre.open) {
                if (n.transient && n.timeout != 0) {   // it's in the centre for as long as it'd be on screen
                    Timeout.add (n.timeout, () => {
                        if (find (n.id) == n)
                            expired (n.id);
                        return Source.REMOVE;
                    });
                }
            } else if ((dnd || quiet) && n.urgency != Notice.CRITICAL) {
                popups.take (n.id);
                if (n.transient) {   // after the app has its id
                    Idle.add (() => {
                        if (find (n.id) == n)   // else another has taken its place
                            close (n.id, EXPIRED);
                        return Source.REMOVE;
                    });
                }
            } else {
                popups.show (n);
            }
            changed ();
            return n.id;
        }

        static bool sooner (Notice.Notice a, Notice.Notice b) {
            var ca = a.urgency == Notice.CRITICAL, cb = b.urgency == Notice.CRITICAL;
            return ca != cb ? cb : a.at < b.at;
        }

        public uint next_id () {
            while (true) {
                last = (uint) ((uint64) last % 0xFFFFFFFF + 1);   // 0 means none
                if (find (last) == null && !holds (gone, last))
                    return last;
            }
        }

        /* One is gone for good, and its app is told. */
        public void close (uint i, uint why) {
            if (!holds (gone, i) && find (i) == null)
                return;
            drop (all, i);
            drop (gone, i);
            popups.take (i);
            tell ("NotificationClosed", new Variant ("(uu)", i, why));
            changed ();
        }

        // ── on screen ──

        /* Its time on screen is up: the centre keeps it, unless it was only for the moment. */
        public void expired (uint i) {
            leave (i, EXPIRED);
        }

        public void put_away (uint i) {
            leave (i, DISMISSED);
        }

        public void leave (uint i, uint why) {
            popups.take (i);
            var n = find (i);
            if (n != null && n.transient)
                close (i, why);
        }

        /* One of its actions: its app does it. Then it's done, unless it says it stays. */
        public void act (uint i, string key) {
            var n = find (i);
            if (n == null)
                return;
            var t = read_token ();
            if (t != null && t != "")
                tell ("ActivationToken", new Variant ("(us)", i, t));   // the app may take the focus with it
            tell ("ActionInvoked", new Variant ("(us)", i, key));
            centre.close ();
            if (n.resident)
                popups.take (i);
            else
                close (i, DISMISSED);
        }

        /* What lets the app bring its window forward (xdg-activation), or null. */
        public static string? token () {
            try {
                var info = AppInfo.create_from_commandline ("true", "hyppuccin", AppInfoCreateFlags.NONE);
                var display = Gdk.Display.get_default ();
                if (display == null)
                    return null;
                return display.get_app_launch_context ().get_startup_notify_id (info, new List<File> ());
            } catch (Error e) {
                return null;
            }
        }

        // ── in the centre ──

        public GenericArray<Notice.Notice> waiting () {
            return all.copy ((n) => n);
        }

        /* These go, and Undo brings them back until the next change. Only then are their
         * apps told: an app that heard it would do nothing more with one that came back. */
        public void dismiss (uint[] ids) {
            settle ();
            gone = new GenericArray<Notice.Notice> ();
            foreach (var i in ids) {
                var n = find (i);
                if (n != null) {
                    drop (all, i);
                    gone.add (n);
                }
            }
            foreach (var n in gone)
                popups.take (n.id);
            changed ();
        }

        public void dismiss_all () {
            uint[] ids = {};
            foreach (var n in all)
                ids += n.id;
            dismiss (ids);
        }

        /* Bring back what was dismissed last. → whether there was something. */
        public bool undo () {
            if (gone.length == 0)
                return false;
            var back = gone;
            gone = new GenericArray<Notice.Notice> ();
            var together = all.copy ((n) => n);
            foreach (var n in back)
                together.add (n);
            together.sort ((a, b) => a.at < b.at ? -1 : a.at > b.at ? 1 : 0);   // stable: as they were, when at the same time
            all = together;
            changed ();
            return true;
        }

        public void settle () {
            var was = gone;
            gone = new GenericArray<Notice.Notice> ();
            foreach (var n in was)
                tell ("NotificationClosed", new Variant ("(uu)", n.id, DISMISSED));
        }

        public void toggle () {
            if (!centre.open)
                popups.clear ();   // they're all in the centre
            centre.toggle ();
        }

        /* The centre has closed. */
        public void closed () {
            settle ();
            foreach (var n in waiting ())
                if (n.transient)
                    close (n.id, EXPIRED);
        }

        // ── silence ──

        public void set_dnd (bool on) {
            if (on != dnd) {
                dnd = on;
                try {
                    Common.write_atomic (DND (), on ? "on\n" : "off\n");
                } catch (FileError e) {
                    printerr ("notifications: %s\n", e.message);
                }
                hush ();
                changed ();
            }
        }

        public void set_quiet (bool on) {
            quiet = on;
            hush ();
            save_soon ();
        }

        public void hush () {
            if (dnd || quiet)
                foreach (var n in waiting ())
                    if (n.urgency != Notice.CRITICAL)
                        put_away (n.id);
        }

        // ── what the others see ──

        /* (how many are waiting, do not disturb), for the bar's bell: (ub). */
        public Variant state () {
            uint count = 0;
            foreach (var n in all)
                if (!n.transient)
                    count++;
            return new Variant ("(ub)", count, dnd);
        }

        public void changed () {
            tell ("Changed", state ());
            centre.draw ();
            save_soon ();
        }

        public void save_soon () {
            if (saving == 0) {
                saving = Timeout.add (200, () => {
                    saving = 0;
                    save ();
                    return Source.REMOVE;
                });
            }
        }

        /* Keep them for a restart; on_screen: those shown now show again after it. */
        public void save (bool on_screen = false) {
            if (saving != 0) {
                Source.remove (saving);
                saving = 0;
            }
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("last").add_int_value (last);
            b.set_member_name ("quiet").add_boolean_value (quiet);
            b.set_member_name ("on_screen").begin_array ();
            if (on_screen)
                foreach (var i in popups.shown ())
                    b.add_int_value (i);
            b.end_array ();
            b.set_member_name ("notices").begin_array ();
            foreach (var n in waiting ())
                if (!n.transient || on_screen)
                    b.add_value (n.saved ());
            b.end_array ();
            b.end_object ();
            try {
                Common.write_atomic (saved_file (), Common.dumps (b.get_root ()));
            } catch (FileError e) {
                printerr ("notifications: %s\n", e.message);
            }
        }

        /* Those from before a restart. The file goes first: if one of them is what
         * stopped this program, it starts without them the next time. */
        public void load () {
            Json.Node? kept = null;
            var text = Common.read (saved_file ());
            if (text != null) {
                var parser = new Json.Parser ();
                try {
                    parser.load_from_data (text);
                    kept = parser.get_root ();
                } catch (Error e) {
                    kept = null;
                }
            }
            Common.remove (saved_file ());
            if (kept == null || !Common.truthy (kept))
                return;
            Json.Object o;
            try {   // another version wrote it
                if (kept.get_node_type () != Json.NodeType.OBJECT)
                    throw new IOError.INVALID_DATA ("it isn't a table");
                o = kept.get_object ();
                var notices = member (o, "notices");
                if (notices.get_node_type () != Json.NodeType.ARRAY)
                    throw new IOError.INVALID_DATA ("its notices aren't a list");
                var found = new GenericArray<Notice.Notice> ();
                foreach (var d in notices.get_array ().get_elements ()) {
                    var n = Notice.Notice.from_saved (d);
                    var at = -1;
                    for (var k = 0; k < found.length; k++)
                        if (found[k].id == n.id)
                            at = k;
                    if (at >= 0)
                        found[at] = n;
                    else
                        found.add (n);
                }
                all = found;
                var l = member (o, "last");
                var q = member (o, "quiet");
                if (l.get_value_type () != typeof (int64) || q.get_value_type () != typeof (bool))
                    throw new IOError.INVALID_DATA ("last or quiet isn't what it should be");
                last = (uint) l.get_int ();
                quiet = q.get_boolean ();
            } catch (Error e) {
                printerr ("notifications: couldn't read the ones from before: %s\n", e.message);
                return;
            }
            var shown = o.get_member ("on_screen");
            if (shown == null || shown.get_node_type () != Json.NodeType.ARRAY)
                return;   // none to show again
            foreach (var i in shown.get_array ().get_elements ()) {
                if (i.get_value_type () != typeof (int64))
                    continue;
                var n = find ((uint) i.get_int ());
                if (n != null)
                    popups.show (n);
            }
            changed ();
        }

        static Json.Node member (Json.Object o, string name) throws Error {
            var m = o.get_member (name);
            if (m == null)
                throw new IOError.INVALID_DATA ("there's no %s in it", name);
            return m;
        }

    }
}
