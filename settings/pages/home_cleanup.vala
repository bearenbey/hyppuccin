/* Home cleanup: what removed apps left in your home folder (tools/cleanup.vala, which
 * lists it in a terminal too). An app's leftovers move to the Trash at once, and Undo
 * puts them back where they were. */
namespace PageHomeCleanup {
    public const string APP_ICON = "\xf3\xb1\xa7\x99";      // U+F19D9
    public const string FOLDER_ICON = "\xf3\xb0\x89\x8b";   // U+F024B
    public const string FILE_ICON = "\xf3\xb0\x88\x94";     // U+F0214
    public const string TRASH_ICON = "\xf3\xb0\xa9\xba";    // U+F0A7A

    /* A path that went to the Trash, and where it is there. */
    class Moved : Object {
        public string path;
        public global::Trash.Trashed trashed;

        public Moved (string path, global::Trash.Trashed trashed) {
            this.path = path;
            this.trashed = trashed;
        }
    }

    class State : Object {
        public Gtk.Box body;
        public Ui.Line status;
        public Ui.Line gone;
        public Gtk.Box gone_row;
        public int gone_at = -1;   // -1: no app's line in place
        public Cleanup.Leftover[] found = {};
        int changes = 0;   // moved or put back so far: what look () found before one is out of date
        public HashTable<string, int64?> sizes = new HashTable<string, int64?> (str_hash, str_equal);

        /* Find it all, sizes too, away from the window (a big cache takes a while). */
        public void look () {
            status.say ("Looking through your home folder…", false, null, "muted");
            var before = changes;
            Panel.background (() => {
                bool known;
                var there = global::Cleanup.leftovers (out known);
                var measured = new HashTable<string, int64?> (str_hash, str_equal);
                foreach (var l in there)
                    measured[l.path] = global::Cleanup.size (l.path);
                Core.later (() => {
                    if (changes != before) {
                        look ();
                        return;
                    }
                    draw (there, measured);
                    if (!known) {
                        if (there.length == 0)
                            Ui.clear (body);   // not "nothing left behind": nobody knows
                        status.say (global::Cleanup.cant_tell (), true);
                    }
                });
            });
        }

        int64 size_of (string path) {
            var v = sizes[path];
            return v != null ? (!) v : 0;
        }

        /* One group: each app's row, then the places it left; a moved app's Undo line in
         * its place. The sizes are a column, as wide as the widest. */
        public void draw (Cleanup.Leftover[] now, HashTable<string, int64?> measured) {
            status.say ("");
            found = now;
            sizes = measured;
            Ui.clear (body);
            var apps = global::Cleanup.by_app (now);
            int64[] totals = {};
            var chars = global::Cleanup.room (0).char_count ();
            foreach (var a in apps) {
                int64 total = -1;
                foreach (var item in a.items)
                    total = global::Cleanup.plus (total, size_of (item.path));
                totals += total;
                chars = int.max (chars, global::Cleanup.room (total).char_count ());
            }
            sizes.foreach ((p, n) => chars = int.max (chars, global::Cleanup.room ((!) n).char_count ()));
            Gtk.Widget?[] rows = {};
            for (var n = 0; n < apps.length; n++) {
                if (n == gone_at)
                    rows += Ui.reuse (gone_row);
                foreach (var r in app_rows (apps[n], totals[n], chars, n))
                    rows += r;
            }
            if (gone_at >= 0 && gone_at >= apps.length)
                rows += Ui.reuse (gone_row);
            body.append (rows.length > 0 ? Ui.group (null, rows)
                                         : Ui.group (null, {Ui.empty ("Removed apps left nothing behind.")}));
        }

        Gtk.Label size_value (int64 n, int chars) {
            var v = Ui.value (global::Cleanup.room (n));
            v.width_chars = chars;
            return v;
        }

        /* The app (when it went, Move to Trash, how much it left), then each place. */
        Gtk.Widget[] app_rows (Cleanup.AppLeftovers a, int64 total, int chars, int n) {
            var when = a.items[0].when;
            var app = a.app;
            Cleanup.Leftover[] items = a.items.data;
            Gtk.Widget[] rows = {
                Ui.row (app, when != "" ? "Removed on %s".printf (when) : "A Flatpak that isn't installed",
                        {Panel.button (TRASH_ICON, () => move (app, items, n), {}, "Move to Trash"),
                         size_value (total, chars)}, APP_ICON, null, false, true)
            };
            foreach (var item in items) {
                var dir = FileUtils.test (item.path, FileTest.IS_DIR) && !FileUtils.test (item.path, FileTest.IS_SYMLINK);
                rows += Ui.row (Term.home (item.path), null, {size_value (size_of (item.path), chars)},
                                dir ? FOLDER_ICON : FILE_ICON);
            }
            return rows;
        }

        /* Everything the app left goes to the Trash; its rows turn into the Undo line. An
         * app installed again since the page looked keeps it: it's in use. */
        void move (string app, Cleanup.Leftover[] items, int n) {
            var before = found;
            var had = sizes;
            changes++;
            if (global::Cleanup.installed ().contains (app) || global::Cleanup.flatpaks ().contains (app)) {
                Cleanup.Leftover[] others = {};
                foreach (var x in before)
                    if (x.app != app)
                        others += x;
                if (gone_at > n)   // the other line's place moves up with the rows
                    gone_at--;
                draw (others, had);
                status.say ("%s is installed again, so its files stay.".printf (app), false, null, "yellow");
                return;
            }
            var moved = new GenericArray<Moved> ();
            string? problem = null;
            foreach (var item in items) {
                try {
                    moved.add (new Moved (item.path, global::Trash.move (item.path)));
                } catch (GLib.Error e) {
                    problem = "Couldn't move %s: %s. Fix that, then try again.".printf (Term.home (item.path), e.message);
                }
            }
            gone_at = n;
            var gone_paths = new GenericSet<string> (str_hash, str_equal);
            foreach (var m in moved)
                gone_paths.add (m.path);
            Cleanup.Leftover[] left = {};
            foreach (var x in before)
                if (!gone_paths.contains (x.path))
                    left += x;
            draw (left, had);   // at once: the line is in place for Ctrl + Z
            Ui.UndoFunc? undo = null;
            if (moved.length > 0)
                undo = () => put_back (moved, before);
            if (problem != null) {
                gone.say (problem, true, (owned) undo);
            } else {
                int64 freed = -1;
                foreach (var p in gone_paths.get_values ())
                    freed = global::Cleanup.plus (freed, size_of (p));
                gone.say ("\xf3\xb0\x84\xac" + "  Moved what %s left to the Trash. Empty it to free %s.".printf (   // U+F012C
                              app, freed < 0 ? "its space" : global::Cleanup.room (freed)), false, (owned) undo);
            }
        }

        /* Everything back where it was, and its rows. What can't go back stays in moved, for
         * the next try, and the line says why; what isn't in the Trash any more is lost. */
        string? put_back (GenericArray<Moved> moved, Cleanup.Leftover[] before) throws GLib.Error {
            GLib.Error? first = null;
            string? lost = null;
            changes++;
            for (var i = moved.length - 1; i >= 0; i--) {
                try {
                    global::Trash.restore (moved[i].trashed);
                    moved.remove_index (i);
                } catch (IOError.NOT_FOUND e) {
                    lost = moved[i].path;
                    moved.remove_index (i);
                } catch (GLib.Error e) {
                    if (first == null)
                        first = e;
                }
            }
            if (first == null && lost != null)
                first = new IOError.NOT_FOUND ("%s isn't in the Trash any more, so it can't come back.", Term.home (lost));
            if (first != null) {
                look ();   // what's where now, with the line still in its place to say what didn't go back
                throw first;
            }
            gone_at = -1;
            Cleanup.Leftover[] there = {};
            foreach (var x in before)
                if (global::Trash.exists (x.path))   // not what an earlier try found lost
                    there += x;
            draw (there, sizes);   // the app's rows come back in their place
            return null;
        }
    }

    public Gtk.Widget home_cleanup_page (Window.Window win) throws GLib.Error {
        var st = new State ();
        st.body = Panel.vbox ({});
        st.status = Ui.message ();
        st.gone = Ui.message ();
        st.gone_row = Ui.in_place (st.gone);
        st.look ();
        return Ui.page ("Home cleanup", "What removed apps left in your home folder.", {st.status, st.body});
    }
}
