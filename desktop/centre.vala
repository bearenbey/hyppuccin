/* The notification centre: every notification that's waiting, by
 * the app it came from. It's a drawer with one subject (DESIGN.md → Make it simple): do
 * not disturb at the top, then the notifications, the newest first. It opens in the
 * corner where they show up, as wide as they are.
 *
 * An app with more than one shows its newest (a critical one before that), and the rest
 * on request. Dismissing is undone, not asked about: a dismissed one turns into a line
 * with Undo, in its place, and Ctrl + Z does the same. It stays until the next change
 * here. Keys do what they do everywhere: the arrows move, Enter picks, Home goes back to
 * the first, Esc closes.
 *
 * View is its content, a plain widget. Centre is its window: with RICE_TEST_WINDOWS=1,
 * the tests' ordinary ones. */
namespace Centre {
    public const string CLOSED = "\xf3\xb0\x85\x82";   // U+F0142: a row that opens (DESIGN.md → Icons)
    public const string OPEN = "\xf3\xb0\x85\x80";     // U+F0140: and it open
    public const uint MINUTE = 60000;   // ms

    /* A notification in a group, and whether it was just dismissed. */
    public class Row : Object {
        public Notice.Notice notice;
        public bool dismissed;

        public Row (Notice.Notice notice, bool dismissed) {
            this.notice = notice;
            this.dismissed = dismissed;
        }
    }

    /* An app's notifications: its key, its name, its rows. */
    public class Group : Object {
        public string key;
        public string app = "";
        public GenericArray<Row> rows = new GenericArray<Row> ();

        public Group (string key) {
            this.key = key;
        }
    }

    int newer (Row a, Row b) {   // the critical ones, then the newest: first
        var ca = a.notice.urgency == Notice.CRITICAL, cb = b.notice.urgency == Notice.CRITICAL;
        if (ca != cb)
            return ca ? -1 : 1;
        return a.notice.at > b.notice.at ? -1 : a.notice.at < b.notice.at ? 1 : 0;
    }

    double newest (Group g) {
        double most = double.MIN;
        var first = true;
        foreach (var r in g.rows) {
            if (first || r.notice.at > most)
                most = r.notice.at;
            first = false;
        }
        return most;
    }

    /* What it lists: the app with the newest one first, and in each the critical ones,
     * then the newest. The dismissed ones keep their place, so the line with Undo is
     * where they were. (Stable sorts.) */
    public GenericArray<Group> groups (GenericArray<Notice.Notice> notices, GenericArray<Notice.Notice> gone) {
        var found = new GenericArray<Group> ();
        var by_key = new HashTable<string, Group> (str_hash, str_equal);
        for (var pass = 0; pass < 2; pass++) {
            foreach (var n in pass == 0 ? notices : gone) {
                var g = by_key[n.key];
                if (g == null) {
                    g = new Group (n.key);
                    by_key[n.key] = g;
                    found.add (g);
                }
                g.rows.add (new Row (n, pass == 1));
            }
        }
        foreach (var g in found) {
            g.rows.sort (newer);
            g.app = g.rows[0].notice.app;
        }
        found.sort ((a, b) => {
            double x = newest (a), y = newest (b);
            return x > y ? -1 : x < y ? 1 : 0;
        });
        return found;
    }

    /* store: the notifications (Store.Store). */
    public class View : Gtk.Box {
        public Store.Store store;
        public HashTable<string, bool> more = new HashTable<string, bool> (str_hash, str_equal);   // the apps whose other ones are shown
        public Gtk.Button clear;
        public Gtk.Switch dnd;
        public Gtk.Box list;
        public Gtk.ScrolledWindow scroll;
        public GenericArray<GenericArray<Gtk.Widget>> rows = new GenericArray<GenericArray<Gtk.Widget>> ();   // what the arrows move over: the widgets of each line
        public GenericArray<Popups.NoticeBox> boxes = new GenericArray<Popups.NoticeBox> ();
        public uint timer = 0;
        public bool undo_shown = false;

        public View (Store.Store store) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            add_css_class ("centre");
            this.store = store;
            clear = Panel.button ("Clear all", store.dismiss_all, {"flat", "text-small"});
            dnd = Panel.@switch (store.dnd, store.set_dnd);
            append (Panel.header (Notif.BELL, "Notifications", null, clear));
            append (Panel.item_list ({Panel.item (Notif.DND, "Do not disturb", "Critical ones still show", "", false, null,
                                                  null, dnd)}));
            list = Panel.vbox ({});
            scroll = new Gtk.ScrolledWindow ();
            scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scroll.propagate_natural_height = true;
            scroll.vexpand = true;
            scroll.child = list;
            append (scroll);
            map.connect (() => run (true));
            unmap.connect (() => run (false));
            draw ();
        }

        /* The times go on only while it's open. */
        public void run (bool on) {
            if (on && timer == 0) {
                timer = Timeout.add (MINUTE, tick);
            } else if (!on && timer != 0) {
                Source.remove (timer);
                timer = 0;
            }
        }

        bool tick () {
            foreach (var box in boxes)
                box.tick ();
            return Source.CONTINUE;
        }

        static GenericArray<Gtk.Widget> line_of (Gtk.Widget[] widgets) {
            var line = new GenericArray<Gtk.Widget> ();
            foreach (var w in widgets)
                line.add (w);
            return line;
        }

        // ── what it shows ──

        /* Everything from the store again; the keys stay on the line they were on. */
        public void draw () {
            var at = where ();
            var waiting = store.waiting ();
            clear.visible = waiting.length > 0;
            if (dnd.active != store.dnd)   // turned on or off somewhere else (the bar)
                dnd.active = store.dnd;
            Gtk.Widget? child;
            while ((child = list.get_first_child ()) != null)
                list.remove (child);
            rows = new GenericArray<GenericArray<Gtk.Widget>> ();
            rows.add (line_of ({dnd}));
            boxes = new GenericArray<Popups.NoticeBox> ();
            undo_shown = false;
            foreach (var g in groups (waiting, store.gone))
                group (g.key, g.app, g.rows);
            if (waiting.length == 0 && !undo_shown) {   // the line with Undo says it already
                var none = Panel.label ("No notifications", {"empty"}, 0.5f);
                none.margin_top = Kit.S ();
                list.append (none);
            }
            if (at != null)
                focus (int.min (at[0], (int) rows.length - 1), 0);
        }

        void group (string key, string app, GenericArray<Row> lines) {
            var alive = new GenericArray<Notice.Notice> ();
            foreach (var r in lines)
                if (!r.dismissed)
                    alive.add (r.notice);
            if (alive.length == 0 && undo_shown)   // all of it went with the others: one line says so
                return;
            var box = Panel.vbox ({}, Kit.XS ());
            box.add_css_class ("group");
            var name = Panel.label (Common.upper (app), {"caption"});
            name.hexpand = true;
            name.ellipsize = Pango.EllipsizeMode.END;
            name.margin_start = Kit.XXS ();
            Gtk.Button? all_of_it = null;
            if (alive.length > 1) {
                uint[] ids = {};
                foreach (var n in alive)
                    ids += n.id;
                all_of_it = Panel.button (Popups.CLOSE, dismissing (store, ids), {"flat", "icon", "all"},
                                          "Dismiss all %u".printf (alive.length));
                rows.add (line_of ({all_of_it}));
            }
            if (alive.length > 0)
                box.append (Panel.hbox ({name, all_of_it}));
            var first = true;
            var more_shown = more.contains (key);
            foreach (var r in lines) {
                if (r.dismissed) {
                    if (!undo_shown)
                        box.append (undo_line ());
                } else if (first || more_shown) {
                    box.append (card (r.notice));
                    if (first && alive.length > 1)
                        box.append (others (key, (int) alive.length - 1, more_shown));
                    first = false;
                }
            }
            list.append (box);
        }

        Popups.NoticeBox card (Notice.Notice n) {
            var box = new Popups.NoticeBox (n, acting (store, n.id), dismissing (store, {n.id}), "Dismiss");
            box.focusable = true;
            boxes.add (box);
            var line = line_of ({box});
            foreach (var b in box.buttons)
                line.add (b);
            line.add (box.close);
            rows.add (line);
            return box;
        }

        /* The row that shows an app's other notifications, or hides them again. */
        Gtk.Widget others (string key, int count, bool more_shown) {
            var row = Panel.item (more_shown ? OPEN : CLOSED, "%d more".printf (count), "", "", false,
                                  unfolding (this, key, !more_shown));
            rows.add (line_of ({row}));
            return row;
        }

        /* What a dismissed one turns into (DESIGN.md → The kit: Undo). */
        Gtk.Widget undo_line () {
            undo_shown = true;
            var n = store.gone.length;
            var back = Panel.button ("Undo", undoing (store), {"flat", "text-small"}, "Ctrl + Z");
            var done = Panel.label (n == 1 ? "Dismissed" : "Dismissed %u notifications".printf (n), {"done"});
            done.hexpand = true;
            var line = Panel.hbox ({done, back});
            line.add_css_class ("undo");
            rows.add (line_of ({back}));
            return line;
        }

        // ── what its buttons do ──
        // Static, and given what they need (popups.vala says why): a callback made in a method
        // of the view would keep it, and all in it, after the centre has closed.

        static Popups.ActFunc acting (Store.Store store, uint id) {
            return (key) => store.act (id, key);
        }

        static Kit.Callback dismissing (Store.Store store, owned uint[] ids) {
            return () => store.dismiss (ids);
        }

        static Kit.Callback undoing (Store.Store store) {
            return () => store.undo ();
        }

        /* Show an app's other notifications (on), or hide them. */
        static Kit.Callback unfolding (View view, string key, bool on) {
            unowned View its = view;
            return () => {
                View held = its;
                if (on)
                    held.more[key] = true;
                else
                    held.more.remove (key);
                held.draw ();
            };
        }

        // ── keys ──

        /* {line, place in it} the keys are on, or null. */
        public int[]? where () {
            var root = get_root ();
            var now = root != null ? root.get_focus () : null;
            if (now == null)
                return null;
            for (var i = 0; i < rows.length; i++)
                for (var j = 0; j < rows[i].length; j++)
                    if (rows[i][j] == now)
                        return {i, j};
            return null;
        }

        public new void focus (int line, int place) {
            var row = rows[line];
            var w = row[int.max (0, int.min (place, (int) row.length - 1))];
            w.grab_focus ();
            if (w.get_parent () == null)
                return;
            Graphene.Rect box;   // into view, its whole card
            if (w.compute_bounds (list, out box) && w != dnd)
                scroll.get_vadjustment ().clamp_page (box.get_y (), box.get_y () + box.get_height ());
        }

        /* What a key does here; true when it did something. */
        public bool key (uint keyval, Gdk.ModifierType state) {
            if ((state & Gdk.ModifierType.CONTROL_MASK) != 0)
                return (keyval == Gdk.Key.z || keyval == Gdk.Key.Z) && store.undo ();
            int line = 0, place = 0;
            var at = where ();
            if (at != null) {
                line = at[0];
                place = at[1];
            }
            if (keyval == Gdk.Key.Up || keyval == Gdk.Key.Down) {
                focus (int.max (0, int.min (line + (keyval == Gdk.Key.Down ? 1 : -1), (int) rows.length - 1)), 0);
            } else if (keyval == Gdk.Key.Left || keyval == Gdk.Key.Right) {
                focus (line, place + (keyval == Gdk.Key.Right ? 1 : -1));
            } else if (keyval == Gdk.Key.Home) {
                focus (int.min (1, (int) rows.length - 1), 0);
            } else if ((keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter) && rows[line][place] is Popups.NoticeBox) {
                var box = (Popups.NoticeBox) rows[line][place];
                if (box.notice.default)
                    box.act ("default");
            } else {
                return false;
            }
            var window = get_root () as Gtk.Window;   // none once Enter closed it
            if (window != null)
                window.set_focus_visible (true);
            return true;
        }
    }

    /* Its window: a drawer's (Panel.Panel), in the right-hand corner. */
    public class Centre : Object, Store.InCentre {
        public Gtk.Application app;
        public Store.Store store;
        public Panel.Panel? win = null;
        public View? view = null;

        public Centre (Gtk.Application app, Store.Store store) {
            this.app = app;
            this.store = store;
        }

        public bool open {
            get {
                return win != null;
            }
        }

        public void toggle () {
            if (open)
                close ();
            else
                show ();
        }

        public void show () {
            var monitor = Panel.monitor (Panel.screen ());
            view = new View (store);
            view.set_size_request (Theme.SIZE["drawer"], -1);
            var box = Panel.vbox ({view});
            box.add_css_class ("panel");
            // as far right as it goes, also on a wider screen it moves to when this one is unplugged
            var corner = Panel.Where () { x = double.MAX, monitor = monitor };
            win = new Panel.Panel (app, box, null, "notification-centre", corner, close);
            var keys = new Gtk.EventControllerKey ();
            keys.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            var shown = view;
            keys.key_pressed.connect ((keyval, code, state) => shown.key (keyval, state));
            ((Gtk.Widget) win).add_controller (keys);
            win.open ();
            view.focus (int.min (1, (int) view.rows.length - 1), 0);
        }

        public void draw () {
            if (open)
                view.draw ();
        }

        /* Close it. What was dismissed is gone for good now: its apps are told. */
        public void close () {
            var was = win;
            win = null;
            view = null;
            if (was != null) {
                was.outside.destroy ();
                was.destroy ();
                store.closed ();
            }
        }
    }
}
