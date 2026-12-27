/* What Browser's buttons open: the bookmarks, under their button, and the small settings window
 * (its filter lists are in listpage.vala). */
namespace Browser {
    string REMOVE () { return Kit.glyph (0xF0A7A); }   // trash-can-outline, as in Files

    const int LIST_WIDTH = 360;    // own size
    const int LIST_HEIGHT = 400;   // own size: then it scrolls

    /* A pop-up under a button is a surface, as a dropdown's list is in Settings. It and the settings
     * window are solid, not glass: a page can be white, and their text has to be read over it. */
    public string css () {
        return Kit.base_css () + "popover contents { background: %s; border: 1px solid %s;\n".printf (
                   Theme.COLORS["base"], Theme.COLORS["border_hi"])
             + "  border-radius: %dpx; box-shadow: none; padding: %dpx; }\n".printf (Theme.RADIUS, Kit.S ())
             + "popover contents { font-family: \"%s\"; font-size: %dpx; font-weight: %d; color: %s; }\n".printf (
                   Theme.FONT_UI, Theme.TYPE["body"], Theme.WEIGHT, Theme.COLORS["fg"])
             + "#browser-settings { background: %s; backdrop-filter: none; }\n".printf (Theme.COLORS["base"])
             + "button.pill.danger { background: %s; border-color: %s; color: %s; font-weight: 700; }\n".printf (   // as in Settings
                   Theme.COLORS["red_dark"], Theme.COLORS["red_dark"], Theme.COLORS["crust"])
             + ".sheet { border: 1px solid %s; border-radius: %dpx; }\n".printf (Theme.COLORS["border"], Theme.RADIUS)   // the page
             + ".over-page { background: %s; border: 1px solid %s; border-radius: %dpx; padding: %dpx %dpx; }\n".printf (
                   Theme.COLORS["base"], Theme.COLORS["border"], Theme.RADIUS, Kit.XS (), Kit.S ())   // the status line
             + list_css ();
    }

    public class BookmarkList : Gtk.Popover {
        public Gtk.Button mark;     // this page, in or out
        public Gtk.Box rows;
        Window window;
        Saved.Bookmark? gone = null;   // just removed: its row is an Undo
        int gone_at = 0;

        public BookmarkList (Window window) {
            this.window = window;
            has_arrow = false;
            halign = Gtk.Align.END;   // its right edge under the button's, inside the window
            mark = button ("", {"pill"}, () => window.turn_bookmark ());
            mark.valign = Gtk.Align.START;
            rows = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            var scroll = new Gtk.ScrolledWindow ();
            scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scroll.propagate_natural_height = true;
            scroll.max_content_height = LIST_HEIGHT;
            scroll.child = rows;
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, Kit.S ());
            box.width_request = LIST_WIDTH;
            box.append (mark);
            box.append (scroll);
            child = box;
            closed.connect (() => {
                gone = null;
            });
        }

        public void show_list () {
            gone = null;
            fill ();
            popup ();
        }

        public void fill () {
            var here = window.can_bookmark ();
            mark.label = here && bookmarks.find (window.page) >= 0 ? "Remove this page" : "Bookmark this page";
            mark.sensitive = here;
            Gtk.Widget? w;
            while ((w = rows.get_first_child ()) != null)
                rows.remove (w);
            for (var i = 0; i <= bookmarks.all.length; i++) {
                if (gone != null && i == gone_at)
                    rows.append (undo_row ());
                if (i < bookmarks.all.length)
                    rows.append (row (bookmarks.all[i]));
            }
            if (rows.get_first_child () == null)
                rows.append (Kit.label ("Pages you bookmark show up here.", {"empty"}));
        }

        Gtk.Widget row (Saved.Bookmark b) {
            var title = Kit.label (b.title, {"title"});
            title.ellipsize = Pango.EllipsizeMode.END;
            var sub = Kit.label (Address.site_of (b.uri), {"sub"});
            sub.ellipsize = Pango.EllipsizeMode.END;
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            text.append (title);
            text.append (sub);
            var go = new Gtk.Button ();
            go.child = text;
            go.add_css_class ("item");
            go.hexpand = true;
            go.tooltip_text = b.uri;
            go.clicked.connect (() => {
                popdown ();
                window.open (b.uri);
            });
            var bin = button (REMOVE (), {"flat", "icon"}, () => {
                gone_at = bookmarks.find (b.uri);
                gone = b;
                bookmarks.remove (b.uri);
            });
            bin.tooltip_text = "Remove";
            return Kit.hbox ({go, bin}, Kit.XS ());
        }

        Gtk.Widget undo_row () {
            var said = Kit.label ("Removed " + gone.title, {"muted", "text-small"});
            said.ellipsize = Pango.EllipsizeMode.END;
            said.hexpand = true;
            var line = Kit.hbox ({said, button ("Undo", {"flat", "text-small"}, () => {
                var b = gone;
                gone = null;
                bookmarks.add (b.uri, b.title, gone_at);
            })}, Kit.XS ());
            line.add_css_class ("item");
            return line;
        }

        /* A change made somewhere else, a key or another window: the row's Undo is over. */
        public void follow () {
            if (gone != null && bookmarks.find (gone.uri) >= 0)
                gone = null;
            if (visible)
                fill ();
        }
    }

    /* Asks for a folder, starting at one: the file dialog, unless a check answers (ask_folder). */
    public delegate void Got (string? path);   // null: it isn't on this computer
    [CCode (has_target = false)]
    public delegate void AskFolder (Gtk.Window over, string start, owned Got got);
    public AskFolder? ask_folder = null;

    void choose_folder (Gtk.Window over, string start, owned Got got) {
        if (ask_folder != null) {
            ask_folder (over, start, (owned) got);
            return;
        }
        var dialog = new Gtk.FileDialog ();
        dialog.title = "Choose your downloads folder";
        if (FileUtils.test (start, FileTest.IS_DIR))
            dialog.initial_folder = File.new_for_path (start);
        dialog.select_folder.begin (over, null, (o, r) => {
            string? path;
            try {
                path = dialog.select_folder.end (r).get_path ();
            } catch (Error e) {   // cancelled
                return;
            }
            got (path);
        });
    }

    public class SettingsWindow : Gtk.Window {
        public Gtk.Button? choose = null;     // the downloads folder; none without xdg-user-dirs
        public Gtk.Label folder;
        public Gtk.Button undo;
        string before = "";                   // the folder Undo goes back to
        public Gtk.Entry home;
        public Gtk.Entry search;
        public Gtk.Button clear;
        public Gtk.Label said;
        public Gtk.Button? to_lists = null;   // none without the package
        public ListPage? lists = null;
        public Gtk.Stack pages;
        uint sure = 0;   // the second click is waited for

        public SettingsWindow (Gtk.Window over) {
            Object (transient_for: over, title: "Browser settings", resizable: false, default_width: 480);   // own size
            decorated = false;
            home = new Gtk.Entry ();
            home.placeholder_text = "example.org";
            home.text = settings.home;
            search = new Gtk.Entry ();
            search.placeholder_text = Address.SEARCH;
            search.text = settings.search;
            said = Kit.label ("Enter saves what you type.", {"hint"});
            said.wrap = true;
            home.activate.connect (() => {
                tell (settings.set_home (home.text), settings.home != "" ? "Saved. New windows open it, and so does Alt + Home."
                                                                         : "Saved. New windows open empty.");
            });
            search.activate.connect (() => {
                tell (settings.set_search (search.text), settings.search != "" ? "Saved. Searches go to " + Address.site_of (settings.search) + "."
                                                                               : "Saved. Searches go to DuckDuckGo.");
            });
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, Kit.XS ());
            box.append (Kit.label ("Homepage", {"bright"}));
            box.append (home);
            var second = Kit.label ("Search engine", {"bright"});
            second.margin_top = Kit.M ();
            box.append (second);
            box.append (search);
            var how = Kit.label ("Its address, with %s where your words go.", {"hint"});
            box.append (how);
            var ads = Kit.label ("Ads and trackers", {"bright"});
            ads.margin_top = Kit.M ();
            box.append (ads);
            if (blocker != null && blocker.installed ()) {
                box.append (Kit.label ("What's kept out, by lists you can turn on and off.", {"hint"}));
                to_lists = button ("Filter lists", {"pill"}, () => {
                    lists.fill ();
                    pages.visible_child = lists;
                });
                to_lists.halign = Gtk.Align.START;
                box.append (to_lists);
            } else {
                box.append (Kit.label ("Needs the ublock-origin package", {"hint"}));
            }
            var down = Kit.label ("Downloads", {"bright"});
            down.margin_top = Kit.M ();
            box.append (down);
            folder = Kit.label ("Needs the xdg-user-dirs package", {"hint"});
            folder.ellipsize = Pango.EllipsizeMode.MIDDLE;
            box.append (folder);
            if (Environment.find_program_in_path ("xdg-user-dirs-update") != null) {
                folder.label = where_to ();
                choose = button ("Choose…", {"pill"}, () => choose_folder (this, UserDirs.downloads (), (path) => picked (path)));
                choose.halign = Gtk.Align.START;
                box.append (choose);
            }
            var third = Kit.label ("What sites left here", {"bright"});
            third.margin_top = Kit.M ();
            box.append (third);
            box.append (Kit.label ("Cookies, history and saved files. You'll be logged out.", {"hint"}));
            clear = button (CLEAR, {"pill"}, ask_clear);
            clear.halign = Gtk.Align.START;
            box.append (clear);
            said.hexpand = true;
            undo = button ("Undo", {"flat", "text-small"}, put_back);
            undo.visible = false;
            box.append (Kit.hbox ({said, undo}, Kit.S ()));
            box.margin_top = box.margin_bottom = box.margin_start = box.margin_end = Kit.L ();
            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            pages = new Gtk.Stack ();   // as big as the first page: the lists scroll
            pages.add_child (box);
            if (to_lists != null) {
                lists = new ListPage (blocker, () => {
                    pages.visible_child = box;
                });
                pages.add_child (lists);
            }
            root.append (pages);
            root.add_css_class ("root");
            root.name = "browser-settings";
            child = root;
            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect ((kv, code, state) => {
                if (lists != null && pages.visible_child == lists && lists.on_key (kv, state))
                    return true;
                if (kv == Gdk.Key.z && (state & Gdk.ModifierType.CONTROL_MASK) != 0 && undo.visible && !(get_focus () is Gtk.Text)) {
                    put_back ();
                    return true;
                }
                if (kv != Gdk.Key.Escape)
                    return false;
                close ();
                return true;
            });
            ((Gtk.Widget) this).add_controller (keys);
            close_request.connect (() => {
                if (sure != 0)
                    Source.remove (sure);
                sure = 0;
                return false;
            });
        }

        string where_to () {
            return "They go to " + Common.home_path (UserDirs.downloads ()) + ".";
        }

        /* The folder every app downloads into, not only Browser: Settings → Default apps has it too. */
        void picked (string? path) {
            var was = UserDirs.downloads ();
            if (path == was)
                return;
            if (path == null) {   // a phone, a server
                tell ("That folder isn't on this computer. Choose one that is.", "");
                return;
            }
            if (move_to (path, "Saved. Other apps that ask for it use it too.")) {
                before = was;
                undo.visible = true;
            }
        }

        void put_back () {
            move_to (before, "Back as it was.");
        }

        bool move_to (string path, string done) {
            string? why = null;
            try {
                UserDirs.choose (UserDirectory.DOWNLOAD, path);
            } catch (Error e) {
                why = e.message;
            }
            folder.label = where_to ();
            tell (why, done);
            return why == null;
        }

        const string CLEAR = "Clear";

        /* It can't be undone, so it's a confirm pill: a second click within 3 s. */
        void ask_clear () {
            if (sure == 0) {
                clear.label = CLEAR + "? Click again";
                clear.add_css_class ("danger");
                sure = GLib.Timeout.add (3000, () => {
                    calm ();
                    return Source.REMOVE;
                });
                return;
            }
            Source.remove (sure);
            calm ();
            clear.sensitive = false;
            ((Window) transient_for).clear.begin ((o, r) => {
                var why = ((Window) o).clear.end (r);
                clear.sensitive = true;
                tell (why, "Cleared. Your bookmarks and settings are still here.");
            });
        }

        void calm () {
            sure = 0;
            clear.label = CLEAR;
            clear.remove_css_class ("danger");
        }

        void tell (string? why, string done) {
            undo.visible = false;
            said.label = why ?? done;
            said.css_classes = why != null ? new string[] {"note", "bad"} : new string[] {"hint"};
            if (why == null) {   // as it's kept: with https:// in front
                home.text = settings.home;
                search.text = settings.search;
            }
        }
    }
}
