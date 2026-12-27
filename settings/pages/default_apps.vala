/* Default apps: which app opens each kind of file and link (the freedesktop defaults in
 * ~/.config/mimeapps.list, through tools/mimeapps.vala). A pick applies at once, and the
 * status line under the row's title says what changed, with Undo. The folders' app is
 * also Super + E's when it's a file manager (Mimeapps.on_super_e), and the line says so
 * then. Settings installs nothing: a kind no installed app opens says so.
 *
 * And where your music, videos and downloads are (tools/userdirs.vala): Choose… asks for a
 * folder. Music and Videos open on theirs from then on, and Browser and other apps download
 * into the last, with Undo too. */
namespace PageDefaultApps {
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C

    /* What a kind's row says: its title, a subtitle, a glyph (Files' for the same kinds:
     * DESIGN.md → Icons, one meaning, one glyph) and the line after a pick. */
    class Words : Object {
        public string title;
        public string sub;
        public string glyph;
        public string said;   // "Images open in %s."

        public Words (string title, string sub, string glyph, string said) {
            this.title = title;
            this.sub = sub;
            this.glyph = glyph;
            this.said = said;
        }
    }

    Words words_of (string id) {
        switch (id) {
        case "browser":
            return new Words ("Web browser", "Links and web pages", "\xf3\xb0\x96\x9f", "Links open in %s.");   // U+F059F web
        case "mail":
            return new Words ("Mail", "Email links", "\xf3\xb0\x87\xae", "Email links open in %s.");   // U+F01EE email
        case "folders":
            return new Words ("Folders", "Folders you open", "\xf3\xb0\x89\x8b", "Folders open in %s.");   // U+F024B folder
        case "text":
            return new Words ("Text", "Plain text and Markdown files", "\xf3\xb0\x88\x99",   // U+F0219 file-document
                              "Text files open in %s.");
        case "images":
            return new Words ("Images", "PNG, JPEG, GIF, WebP and more", "\xf3\xb0\x88\x9f",   // U+F021F file-image
                              "Images open in %s.");
        case "pdf":
            return new Words ("PDF", "PDF documents", "\xf3\xb0\x88\xa6", "PDFs open in %s.");   // U+F0226 file-pdf-box
        case "video":
            return new Words ("Video", "MP4, MKV, WebM and more", "\xf3\xb0\x88\xab", "Videos play in %s.");   // U+F022B file-video
        default:
            return new Words ("Music", "MP3, FLAC, Ogg and more", "\xf3\xb0\x88\xa3", "Music plays in %s.");   // U+F0223 file-music
        }
    }

    /* One kind's row: its dropdown of apps, the one shown, and its status line. */
    class Choice : Object {
        public Mimeapps.Kind kind;
        public Words words;
        public AppInfo[] apps;
        public string[] ids = {};
        public string[] names = {};
        public string shown = "";   // the id the dropdown shows ("": none opens it yet)
        public Gtk.DropDown? dd = null;
        public Ui.Line line = Ui.message ();
        bool syncing = false;

        public Choice (Mimeapps.Kind kind) {
            this.kind = kind;
            this.words = words_of (kind.id);
            apps = Mimeapps.apps (kind);
            var now = Mimeapps.current (kind);
            shown = now != null ? (now.get_id () ?? "") : "";
            if (shown == "") {   // none chosen yet
                ids += "";
                names += "None";
            }
            foreach (var a in apps) {
                ids += a.get_id () ?? "";
                names += a.get_display_name ();
            }
        }

        AppInfo? app_of (string id) {
            foreach (var a in apps)
                if (a.get_id () == id)
                    return a;
            return null;
        }

        /* The line after a pick of id (again: after the Undo that brought it back). A file
         * manager chosen for folders is Super + E's too, and the line says so. */
        string said (string id, bool again = false) {
            var form = kind.id == "folders" && Mimeapps.on_super_e (app_of (id)) ? "Folders and Super + E open %s."
                                                                                 : words.said;
            if (again)
                form = form.substring (0, form.length - 1) + " again.";
            return DONE + "  " + form.printf (name_of (id));
        }

        string name_of (string id) {
            for (var i = 0; i < ids.length; i++)
                if (ids[i] == id)
                    return names[i];
            return id;
        }

        /* The dropdown shows id again (after an Undo, or a pick that failed). */
        void show (string id) {
            shown = id;
            for (var i = 0; i < ids.length; i++) {
                if (ids[i] == id && dd != null) {
                    syncing = true;
                    dd.selected = i;
                    syncing = false;
                    return;
                }
            }
        }

        public void picked (string id) {
            if (syncing || id == shown)
                return;
            if (id == "") {   // "None" isn't a choice: it only says none was made
                show (shown);
                return;
            }
            var app = app_of (id);
            if (app == null)
                return;
            var before = shown;
            Mimeapps.Change was;
            try {
                was = Mimeapps.choose (kind, app);
            } catch (GLib.Error e) {
                show (before);
                line.say (Core.not_saved (new IOError.FAILED ("%s", e.message)), true);
                return;
            }
            shown = id;
            line.say (said (id), false, () => {
                Mimeapps.put_back (was);
                show (before);
                return before != "" ? said (before, true) : null;   // none before: the dropdown's None says it
            });
        }

        public Gtk.Widget row () {
            if (apps.length == 0)
                return Ui.row (words.title, words.sub, {Ui.value ("None installed", Theme.COLORS["muted"])}, words.glyph);
            dd = Ui.dropdown (ids, shown, (id) => picked (id), names, false, 15);
            var r = Ui.row (words.title, words.sub, {dd}, words.glyph);
            var text = ((Gtk.Box) r.get_first_child ()).get_last_child () as Gtk.Box;   // the glyph, then title and subtitle
            if (text != null)
                text.append (line);   // under the row's title, as in Bar's Visible icons
            return r;
        }
    }

    Gtk.Widget group (string title, string[] kinds) {
        Gtk.Widget?[] rows = {};
        foreach (var id in kinds) {
            var k = Mimeapps.kind (id);
            if (k != null)
                rows += new Choice (k).row ();
        }
        return Ui.group (title, rows);
    }

    // ── Your music, videos and downloads folders ──

    /* Asks for a folder, starting at one: the file dialog, unless a check answers (ask). */
    public delegate void Got (string? path);   // null: it isn't on this computer
    [CCode (has_target = false)]
    public delegate void Ask (Gtk.Window win, string title, string start, owned Got got);
    public Ask? ask = null;

    void ask_folder (Gtk.Window win, string title, string start, owned Got got) {
        if (ask != null) {
            ask (win, title, start, (owned) got);
            return;
        }
        var dialog = new Gtk.FileDialog ();
        dialog.title = title;
        if (FileUtils.test (start, FileTest.IS_DIR))
            dialog.initial_folder = File.new_for_path (start);
        dialog.select_folder.begin (win, null, (o, res) => {
            string? path;
            try {
                path = dialog.select_folder.end (res).get_path ();
            } catch (GLib.Error e) {   // cancelled
                return;
            }
            got (path);
        });
    }

    /* One folder's row: where it is, Choose… and its status line. */
    class Place : Object {
        UserDirectory which;
        string form;     // what it's for: "Music opens on %s"
        string title;
        string glyph;
        Gtk.Label? sub = null;
        Ui.Line line = Ui.message ();

        public Place (UserDirectory which, string form, string title, string glyph) {
            this.which = which;
            this.form = form;
            this.title = title;
            this.glyph = glyph;
        }

        string here () {
            return Term.home (UserDirs.folder (which));
        }

        /* The row says where it is now. → the line that says so too */
        string moved (string end) {
            if (sub != null)
                sub.set_label (here ());
            return DONE + "  " + form.printf (here ()) + end;
        }

        void picked (string? path) {
            if (path == null) {   // a phone, a server
                line.say ("That folder isn't on this computer. Choose one that is.", true);
                return;
            }
            var before = UserDirs.folder (which);
            if (path == before)
                return;
            try {
                UserDirs.choose (which, path);
            } catch (GLib.Error e) {
                line.say (e.message, true);
                return;
            }
            var said = moved (".");
            if (path.has_prefix ("/run/media/"))   // a drive you plug in: not there at login, it's forgotten
                said += " Log in without that drive, and it goes back to %s.".printf (Term.home (UserDirs.usual (which)));
            line.say (said, false, () => {
                UserDirs.choose (which, before);
                return moved (" again.");
            });
        }

        public Gtk.Widget row (Gtk.Window win) {
            var choose = Panel.pill ("Choose…", () => ask_folder (win, "Choose your %s".printf (Common.lower (title)),
                                                                  UserDirs.folder (which), (path) => picked (path)));
            var r = Ui.row (title, here (), {choose}, glyph, null, false, false, true);
            var text = ((Gtk.Box) r.get_first_child ()).get_last_child () as Gtk.Box;   // the glyph, then title and subtitle
            if (text != null) {
                sub = text.get_last_child () as Gtk.Label;
                text.append (line);
            }
            return r;
        }
    }

    Gtk.Widget places (Gtk.Window win) {
        if (Environment.find_program_in_path ("xdg-user-dirs-update") == null)
            return Ui.group ("Your folders", {Ui.needs ("Folders", "xdg-user-dirs")});
        return Ui.group ("Your folders", {
            new Place (UserDirectory.MUSIC, "Music opens on %s", "Music folder", "\xf3\xb0\x9d\x9a").row (win),      // U+F075A music, as in Files' places
            new Place (UserDirectory.VIDEOS, "Videos opens on %s", "Videos folder", "\xf3\xb0\x95\xa7").row (win),    // U+F0567 video
            new Place (UserDirectory.DOWNLOAD, "Downloads go to %s", "Downloads folder", "\xf3\xb0\x87\x9a").row (win)    // U+F01DA download
        });
    }

    public Gtk.Widget default_apps_page (Window.Window win) throws GLib.Error {
        return Ui.page ("Default apps", "What opens your files and links, and where your music, videos and downloads are.", {
            group ("Internet", {"browser", "mail"}),
            group ("Files", {"folders", "text", "images", "pdf"}),
            group ("Media", {"video", "music"}),
            places (win)
        });
    }
}
