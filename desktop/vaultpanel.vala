/* The vault's drawer (vault.vala): its password, then your passwords for websites and your
 * documents. A click on a website copies its password, a click on a document opens it. Files
 * go in with Add…, and out with the arrow on their row. Opened by clicking the bar's safe;
 * again (or Esc) closes it, and the vault stays open until it's locked.
 *
 * No password is kept longer than it's needed: the logins are read when the vault is open
 * and forgotten as the drawer closes, and what's typed sits in GTK's own guarded memory.
 *
 * The file chooser is a window, and a drawer lies over every window. So the drawer closes for
 * it, and opens again with what was done (reopen). */
namespace Vaultpanel {
    string EYE () { return Kit.glyph (0xF0208); }
    string EYE_OFF () { return Kit.glyph (0xF0209); }
    string USER () { return Kit.glyph (0xF0004); }      // account
    string EDIT () { return Kit.glyph (0xF03EB); }      // pencil
    string SITE () { return Kit.glyph (0xF033E); }      // lock
    string FILE () { return Kit.glyph (0xF0214); }      // file
    string OUT () { return Kit.glyph (0xF011D); }       // tray-arrow-up
    string INFO () { return Kit.glyph (0xF02FD); }      // information-outline
    public const string NAME = "vault";
    const int LOOK = 2;   // s, between two looks at whether it's still open

    public delegate void Reopen ();
    public Reopen? reopen = null;   // Drawers sets it: this drawer again, where it was

    /* The file chooser, unless a check answers: files to move in, or a folder to move out to.
     * got isn't called when it's cancelled. */
    public delegate void Got (string[] paths);
    public delegate void Ask (bool folder, owned Got got);
    public Ask? ask = null;

    public delegate void Job () throws Vault.Error;

    /* How something went, with its Undo when there is one. Kept over a closed drawer: what was
     * done while it was closed is said when it opens. */
    public class Note : Object {
        public string text;
        public bool bad;
        public Job? undo;

        public Note (string text, bool bad = false, owned Job? undo = null) {
            this.text = text;
            this.bad = bad;
            this.undo = (owned) undo;
        }
    }

    public Note? note = null;
    public string? working = null;   // "Moving in…", while it's under way
    unowned View? shown = null;      // the open drawer's, for what ends later

    /* A document that moved: its name in the vault, and where it was or is outside. */
    class Moved : Object {
        public string name;
        public string path;
    }

    void show_again () {
        if (shown != null)
            shown.fill ();
    }

    /* Run job off GTK's thread, then say how it went: `done` gives the Note. */
    delegate Note? Said ();
    void run (string what, owned Job job, owned Said done) {
        if (working != null)
            return;
        working = what;
        note = null;
        show_again ();
        new Thread<void> ("vault", () => {
            string? why = null;
            try {
                job ();
            } catch (Vault.Error e) {
                why = e.message;
            }
            Idle.add (() => {
                working = null;
                note = why != null ? new Note (why, true) : done ();
                show_again ();
                return Source.REMOVE;
            });
        });
    }

    void choose (bool folder, owned Got got) {
        Panel.close ();
        if (ask != null) {
            ask (folder, (owned) got);
            return;
        }
        var dialog = new Gtk.FileDialog ();
        dialog.title = folder ? "Choose where it goes" : "Choose what goes into the vault";
        if (folder)
            dialog.select_folder.begin (null, null, (o, r) => {
                try {
                    picked ({dialog.select_folder.end (r)}, (owned) got);
                } catch (Error e) {   // cancelled
                    reopen ();
                }
            });
        else
            dialog.open_multiple.begin (null, null, (o, r) => {
                try {
                    var list = dialog.open_multiple.end (r);
                    File[] files = {};
                    for (var i = 0; i < list.get_n_items (); i++)
                        files += (File) list.get_item (i);
                    picked (files, (owned) got);
                } catch (Error e) {
                    reopen ();
                }
            });
    }

    void picked (File[] files, owned Got got) {
        string[] paths = {};
        foreach (var f in files)
            if (f.get_path () != null)
                paths += f.get_path ();
        if (paths.length == files.length)
            got (paths);
        else   // a phone, a server
            note = new Note ("That isn't on this computer. Copy it here first.", true);
        reopen ();
    }

    string counted (int n, string one) {
        return n == 1 ? one : "%d files".printf (n);
    }

    /* Move files in. One that can't go stops the rest, and says how many went before it. */
    public void add_files (string[] paths) {
        string[] from = paths;
        var went = new GenericArray<Moved> ();
        run ("Moving in…", () => {
            foreach (var p in from)
                try {
                    went.add (new Moved () { name = Vault.take_in (p), path = p });
                } catch (Vault.Error e) {
                    throw new Vault.Error.NO (went.length > 0 ? "%s moved in, then: %s".printf (counted (went.length, "1 file"), e.message)
                                                              : e.message);
                }
        }, () => new Note ("%s moved in".printf (counted (went.length, Filename.display_name (went.length > 0 ? went[0].name : ""))),
                           false, () => {
            while (went.length > 0) {   // one that's back isn't asked again by a second try
                var m = went[went.length - 1];
                Vault.take_out (m.name, Path.get_dirname (m.path), Path.get_basename (m.path));
                went.remove_index (went.length - 1);
            }
        }));
    }

    public void take_out (string name, string folder) {
        var path = "";
        run ("Moving out…", () => {
            path = Vault.take_out (name, folder);
        }, () => new Note ("Moved to " + Filename.display_name (Common.home_path (path)), false, () => {
            Vault.take_in (path, name);
        }));
    }

    /* A field for a password: dots, in memory that isn't written to swap. */
    Gtk.Entry secret (string placeholder) {
        var e = new Gtk.Entry.with_buffer (new Gtk.PasswordEntryBuffer ());
        e.visibility = false;
        e.input_purpose = Gtk.InputPurpose.PASSWORD;
        e.placeholder_text = placeholder;
        e.hexpand = true;
        return e;
    }

    Gtk.Entry field (string placeholder, string text = "") {
        var e = new Gtk.Entry ();
        e.placeholder_text = placeholder;
        e.text = text;
        e.hexpand = true;
        return e;
    }

    public class View : Gtk.Box {
        public Vault.State state;
        public string find = "";                 // what's typed in the search
        public string bare = "";                 // the id of the login whose password is shown
        public Vault.Login? form = null;         // the one being added (no id yet) or changed
        public Gtk.Box? list = null;             // the websites
        GenericArray<Vault.Login>? logins = null;
        Gtk.Widget? first = null;                // the field to type in
        Gtk.Widget? line = null;                 // the status line
        // What's typed in, and the eye beside a password: here and not in the callbacks, where a
        // field that knows a callback that knows the field would keep both after the drawer closes
        Gtk.Entry? site = null;
        Gtk.Entry? user = null;
        Gtk.Entry? word = null;
        Gtk.Entry? again = null;
        Gtk.Entry? search = null;
        Gtk.Button? eye = null;
        uint timer = 0;

        public View () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            Theme.load ();
            set_size_request (Theme.SIZE["drawer"], -1);
            shown = this;
            var keys = new Gtk.ShortcutController ();
            keys.scope = Gtk.ShortcutScope.GLOBAL;
            keys.add_shortcut (new Gtk.Shortcut (Gtk.ShortcutTrigger.parse_string ("<Control>z"),
                                                 new Gtk.CallbackAction (undone)));
            add_controller (keys);
            fill ();
            map.connect (start);
        }

        static bool undone (Gtk.Widget w) {   // static: a method's callback would keep the view
            return ((View) w).undo ();
        }

        void start () {
            focus_first ();
            if (timer == 0)
                timer = Timeout.add_seconds (LOOK, look);
        }

        /* The drawer has closed: what it knew goes, and so do its buttons, whose callbacks keep it. */
        public override void unroot () {
            base.unroot ();
            if (timer != 0)
                Source.remove (timer);
            timer = 0;
            if (shown == this) {
                shown = null;
                if (working == null)
                    note = null;   // it was read
            }
            Idle.add (() => {
                logins = null;
                form = null;
                clear ();
                return Source.REMOVE;
            });
        }

        bool look () {
            if (Vault.is_open () != (state == Vault.State.OPEN) && working == null)
                fill ();
            return Source.CONTINUE;
        }

        void clear () {
            Gtk.Widget? child;
            while ((child = get_first_child ()) != null)
                remove (child);
            list = null;
            first = line = null;
            site = user = word = again = search = null;
            eye = null;
        }

        void focus_first () {
            if (first != null)
                first.grab_focus ();
        }

        /* The drawer, as things are now. */
        public void fill () {
            clear ();
            state = Vault.state ();
            if (state != Vault.State.OPEN) {
                logins = null;
                form = null;
                bare = "";
                find = "";
            }
            Gtk.Widget? right = null;
            if (state == Vault.State.OPEN)
                right = Panel.pill ("Lock", lock_it, false, null, working == null);
            append (Panel.header (Vault.GLYPH, "Vault", null, right));
            switch (state) {
            case Vault.State.NEEDS:
                append (Panel.item (INFO (), "Vault", "Needs the gocryptfs package.", "", false, null, Theme.COLORS["teal"]));
                break;
            case Vault.State.TAKEN:
                append (Drawers.wrapped (Panel.label ("%s is there already, and it isn't a vault. Give it another name first."
                                                      .printf (Common.home_path (Vault.FOLDER ())), {"note"})));
                break;
            case Vault.State.NONE:
                new_vault ();
                break;
            case Vault.State.LOCKED:
                locked ();
                break;
            default:
                if (form != null)
                    login_form ();
                else
                    open ();
                break;
            }
            say ();
            if (root is Gtk.Window)
                ((Gtk.Window) root).set_default_size (-1, -1);   // as tall as what's in it now, not as before
            if (get_mapped ())
                focus_first ();
        }

        /* The status line: what's under way, or how it went, with Undo after it. */
        void say () {
            line = null;
            if (working != null) {
                line = Panel.label (working, {"hint"});
            } else if (note != null) {
                var text = Drawers.wrapped (Panel.label (note.text, note.bad ? new string[] {"note", "bad"} : new string[] {"hint"}));
                text.hexpand = true;
                Gtk.Widget? back = note.undo != null ? Panel.button ("Undo", () => undo (), {"flat", "text-small"}, "Ctrl + Z") : null;
                line = Panel.hbox ({text, back});
            }
            if (line != null)
                append (line);
        }

        public bool undo () {
            if (note == null || note.undo == null || working != null)
                return false;
            var n = note;
            run ("Putting it back…", () => n.undo (), () => {
                logins = null;
                return new Note ("It's back");
            });
            return true;
        }

        void lock_it () {
            run ("Locking…", () => Vault.shut (), () => null);
        }

        // ── Locked ──

        void new_vault () {
            append (Drawers.wrapped (Panel.label ("Choose a password for your vault. Keep it well: without it, nobody can open the vault, "
                                                  + "and hyppuccin can't either.")));
            word = secret ("Password");
            again = secret ("The same again");
            append (Drawers.below (word, Panel.S ()));
            append (Drawers.below (again, Panel.S ()));
            word.activate.connect (() => again.grab_focus ());
            again.activate.connect (() => make ());
            main_action ("Make the vault", () => make ());
            first = word;
        }

        void make () {
            if (word.text != again.text) {
                note = new Note ("The two aren't the same.", true);
                say_again ();
                return;
            }
            var typed = word.text;
            run ("Making your vault…", () => Vault.create (typed), () => new Note ("It's in " + Common.home_path (Vault.FOLDER ())));
        }

        void locked () {
            word = secret ("Password");
            append (word);
            word.activate.connect (() => enter ());
            main_action ("Open", () => enter ());
            first = word;
        }

        void enter () {
            var typed = word.text;
            run ("Opening…", () => Vault.enter (typed), () => null);
        }

        void main_action (string text, owned Kit.Callback done) {
            var b = Panel.button (text, (owned) done, {"pill", "primary"}, null, working == null);
            append (Drawers.below (b, Panel.M ()));
        }

        // ── Open ──

        void open () {
            string? why = null;
            if (logins == null)
                try {
                    logins = Vault.logins ();
                } catch (Vault.Error e) {
                    why = e.message;
                }
            var add = Panel.pill ("Add", () => edit (new Vault.Login ("", "", "", "")), false, null, why == null && working == null);
            append (titled ("Passwords", add));
            first = add;   // until there's something to search
            list = Panel.vbox ({});
            if (why != null) {
                append (Drawers.wrapped (Panel.label (why, {"note", "bad"})));
            } else {
                if (logins.length > 0) {
                    search = field ("Search passwords…", find);
                    search.changed.connect (() => {
                        find = search.text;
                        fill_list ();
                    });
                    append (Drawers.below (search, 0));
                    search.margin_bottom = Panel.S ();
                    first = search;
                }
                append (Panel.scrolled (list, Theme.SIZE["row"] * 6));
                fill_list ();
            }

            append (titled ("Documents", Panel.pill ("Add…", () => choose (false, (paths) => add_files (paths)), false, null, working == null)));
            try {
                Gtk.Widget[] rows = {};
                foreach (var d in Vault.documents ().data)
                    rows += document_row (d);
                append (Panel.scrolled (Panel.item_list (rows, "No documents yet"), Theme.SIZE["row"] * 4));
            } catch (Vault.Error e) {
                append (Drawers.wrapped (Panel.label (e.message, {"note", "bad"})));
            }
            append (Panel.footer ({}, {Panel.button ("Change password", () => Panel.in_terminal (
                {"gocryptfs", "-passwd", "-scryptn", Vault.COST, "--", Vault.FOLDER ()}, true))}));
        }

        Gtk.Widget titled (string title, Gtk.Widget right) {
            var t = Panel.section (title);
            t.hexpand = true;
            right.valign = Gtk.Align.END;
            var row = Panel.hbox ({t, right});
            row.margin_bottom = Panel.XS ();
            return row;
        }

        /* The websites that match what's typed. */
        void fill_list () {
            if (list == null)
                return;
            Gtk.Widget? child;
            while ((child = list.get_first_child ()) != null)
                list.remove (child);
            Gtk.Widget[] rows = {};
            foreach (var l in logins.data)
                if (Common.every_word ((l.site + " " + l.user).casefold (), find.casefold ()))
                    rows += login_row (l);
            list.append (Panel.item_list (rows, find != "" ? "No match" : "No passwords yet"));
        }

        /* One website: a click on it copies its password; its buttons are beside it. */
        Gtk.Widget login_row (Vault.Login l) {
            var seen = l.id == bare;
            var row = Panel.item (SITE (), l.site, seen ? l.password : l.user, "", false, () => copy (l.password, "Password"));
            row.hexpand = true;
            Gtk.Widget? who = l.user != "" ? Panel.button (USER (), () => copy (l.user, "Username"), {"flat"}, "Copy the username") : null;
            var eye = Panel.button (seen ? EYE_OFF () : EYE (), () => {
                bare = seen ? "" : l.id;
                fill_list ();
            }, {"flat"}, seen ? "Hide the password" : "Show the password");
            return Panel.hbox ({row, who, eye, Panel.button (EDIT (), () => edit (l), {"flat"}, "Change it")}, 0);
        }

        Gtk.Widget document_row (Vault.Document d) {
            var name = d.name;
            var row = Panel.item (FILE (), Filename.display_name (name), GLib.format_size ((uint64) d.size), "", false, () => {
                Common.spawn ({"xdg-open", Path.build_filename (Vault.DOCUMENTS (), name)});
                Panel.close ();
            });
            row.hexpand = true;
            return Panel.hbox ({row, Panel.button (OUT (), () => choose (true, (paths) => take_out (name, paths[0])), {"flat"},
                                                   "Move it out of the vault", working == null)}, 0);
        }

        void copy (string text, string what) {
            try {
                Vault.copy (text);
                note = new Note ("%s copied. It leaves the clipboard in %d seconds.".printf (what, Vault.CLEARS));
            } catch (Vault.Error e) {
                note = new Note (e.message, true);
            }
            say_again ();
        }

        /* Only the status line anew: what was typed stays, and a click doesn't send a list back to its top. */
        void say_again () {
            if (line != null)
                remove (line);
            say ();
        }

        // ── Add and change ──

        void edit (Vault.Login l) {
            note = null;
            form = l;
            fill ();
        }

        void login_form () {
            var old = form;
            append (Panel.section (old.id == "" ? "Add a password" : "Change it"));
            site = field ("Website", old.site);
            user = field ("Username or email", old.user);
            word = secret ("Password");
            word.text = old.password;
            eye = Panel.button (EYE (), () => show_word (!word.visibility), {"flat"}, "Show or hide the password");
            append (site);
            append (Drawers.below (user, Panel.S ()));
            append (Drawers.below (Panel.hbox ({word, eye, Panel.pill ("Make one", () => make_one (), false,
                                                                       "A strong one, 20 characters")}), Panel.S ()));
            foreach (var e in new Gtk.Entry[] {site, user, word})
                e.activate.connect (() => keep ());
            append (Panel.footer ({Panel.button ("Save", () => keep (), {"pill", "primary"}), Panel.pill ("Cancel", () => back (null))},
                                  {old.id == "" ? null : Panel.button ("Delete", () => remove_it ())}));
            first = site;
        }

        void show_word (bool on) {
            word.visibility = on;
            eye.label = on ? EYE_OFF () : EYE ();
        }

        void make_one () {
            try {
                word.text = Vault.strong ();
                show_word (true);
            } catch (Vault.Error e) {
                note = new Note (e.message, true);
                say_again ();
            }
        }

        void keep () {
            try {
                Vault.save (new Vault.Login (form.id, site.text.strip (), user.text.strip (), word.text));
                back (new Note ("Saved"));
            } catch (Vault.Error e) {   // what was typed stays
                note = new Note (e.message, true);
                say_again ();
            }
        }

        void remove_it () {
            try {
                var was = Vault.forget (form.id);
                back (new Note ("%s deleted".printf (form.site), false, () => {
                    if (was != null)
                        Vault.save (was);
                }));
            } catch (Vault.Error e) {
                note = new Note (e.message, true);
                say_again ();
            }
        }

        void back (Note? said) {
            note = said;
            form = null;
            logins = null;
            fill ();
        }
    }

    /* How the desktop opens it (drawers.vala). */
    public Drawers.Spec DRAWER () {
        return new Drawers.Spec () { build_window = (win) => new View () };
    }
}
