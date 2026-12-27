/* mimeapps.vala — which app opens each kind of file and link: the freedesktop defaults
 * in ~/.config/mimeapps.list, which every app that opens a file or a link asks (GIO,
 * xdg-open, Firefox, Files). Settings → Default apps is built on it, and Super + E's
 * launcher (hypr/scripts/file-manager.vala) reads the folders' choice through GIO and
 * knows a file manager by on_super_e.
 *
 *   KINDS ()                the kinds Settings lists, each with its types: the first is
 *                           the one GIO lists apps for
 *   kind (id)               one of them, or null
 *   apps (kind)             the apps that open it, by name: GIO's for its first type (the
 *                           ones it shows), hyppuccin's own (`also`) and the one in use
 *   current (kind)          the app that opens it now (GIO's answer), or null
 *   choose (kind, app)      app opens it from now on: the default for each of its types
 *                           that app opens. Returns what it changed, for put_back
 *   put_back (change)       the lines choose changed, as they were
 *   on_super_e (app)        whether Super + E opens app once it opens folders: a file
 *                           manager (is_file_manager) or Files (is_files)
 *
 * GIO writes the choice (set_as_default_for_type) and drops the list's comments, which
 * choose puts back. A desktop's own list in the same folder
 * (~/.config/hyprland-mimeapps.list) comes before mimeapps.list, so a default there for
 * the same types is taken out: else the choice wouldn't win.
 *
 * Files, Music, Videos and the viewer list their kind's types (install.sh), so they open
 * them until someone chooses another app. Notes lists none, so it never opens a text file
 * until it's chosen: it's offered here as `also`, and gets every type of the kind. Browser
 * is offered the same way, so links stay with the browser you use.
 * The viewer keeps out of the app drawer (NoDisplay), and so out of
 * the apps GIO shows: it's offered as `also` for images and PDFs. */
namespace Mimeapps {
    public const string[] GROUPS = {"Default Applications", "Added Associations", "Removed Associations"};

    public class Kind : Object {
        public string id;
        public string[] types;
        public string[] also;

        public Kind (string id, string[] types, string[] also = {}) {
            this.id = id;
            this.types = types;
            this.also = also;
        }
    }

    Kind[]? kinds_made = null;

    public Kind[] KINDS () {
        if (kinds_made == null)
            kinds_made = {
                new Kind ("browser", {"x-scheme-handler/https", "x-scheme-handler/http", "text/html",
                                      "application/xhtml+xml"}, {"hyppuccin-browser.desktop"}),
                new Kind ("mail", {"x-scheme-handler/mailto"}),
                new Kind ("folders", {"inode/directory"}, {"hyppuccin-files.desktop"}),
                new Kind ("text", {"text/plain", "text/markdown"}, {"hyppuccin-notes.desktop"}),
                new Kind ("images", {"image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp", "image/tiff",
                                     "image/svg+xml", "image/avif", "image/heif", "image/jxl"}, {"hyppuccin-viewer.desktop"}),
                new Kind ("pdf", {"application/pdf"}, {"hyppuccin-viewer.desktop"}),
                new Kind ("video", {"video/mp4", "video/matroska", "video/webm", "video/quicktime", "video/vnd.avi",
                                    "video/mpeg", "video/ogg"}, {"hyppuccin-videos.desktop"}),
                new Kind ("music", {"audio/mpeg", "audio/flac", "audio/ogg", "audio/x-vorbis+ogg", "audio/x-opus+ogg",
                                    "audio/vnd.wave", "audio/mp4", "audio/aac"}, {"hyppuccin-music.desktop"})
            };
        return kinds_made;
    }

    public Kind? kind (string id) {
        foreach (var k in KINDS ())
            if (k.id == id)
                return k;
        return null;
    }

    /* The app that opens the kind now, or null: GIO's answer for its first type. */
    public AppInfo? current (Kind kind) {
        return AppInfo.get_default_for_type (kind.types[0], false);
    }

    /* The apps that open the kind, by name: the ones GIO lists for its first type and
     * shows, hyppuccin's own that are installed, and the one in use (even one hidden from
     * menus, such as kitty's URL launcher), each once. */
    public AppInfo[] apps (Kind kind) {
        var seen = new GenericSet<string> (str_hash, str_equal);
        var found = new GenericArray<AppInfo> ();
        var now = current (kind);
        AppInfo[] all = {};
        foreach (var a in AppInfo.get_all_for_type (kind.types[0]))
            if (a.should_show () || (now != null && a.get_id () == now.get_id ()))
                all += a;
        foreach (var id in kind.also) {
            var own = new DesktopAppInfo (id);
            if (own != null)
                all += own;
        }
        if (now != null)
            all += now;
        foreach (var a in all) {
            var id = a.get_id () ?? "";
            if (id != "" && !seen.contains (id)) {
                seen.add (id);
                found.add (a);
            }
        }
        found.sort ((x, y) => strcmp (x.get_display_name ().casefold (), y.get_display_name ().casefold ()));
        return found.data;
    }

    /* An app that calls itself a file manager: FileManager in its desktop file's
     * Categories. kitty opens folders too, and isn't one. */
    public bool is_file_manager (AppInfo? app) {
        if (!(app is DesktopAppInfo))
            return false;
        var categories = ((DesktopAppInfo) app).get_categories () ?? "";
        foreach (var c in categories.split (";"))
            if (c == "FileManager")
                return true;
        return false;
    }

    /* Files, hyppuccin's own file manager (bin/files). It opens folders, but
     * doesn't list FileManager, so it's known by its name. */
    public bool is_files (AppInfo? app) {
        return app != null && app.get_id () == "hyppuccin-files.desktop";
    }

    /* Whether Super + E opens app once it's what opens folders: a file manager, or Files
     * (hypr/scripts/file-manager.vala). */
    public bool on_super_e (AppInfo? app) {
        return is_file_manager (app) || is_files (app);
    }

    /* Whether app opens type: a type it lists, or one that type is a kind of (Markdown is
     * text). An app that lists none (Notes) opens what it's chosen for. */
    public bool opens (AppInfo app, string type) {
        var listed = app.get_supported_types ();
        if (listed == null || listed.length == 0)
            return true;
        foreach (var t in listed)
            if (ContentType.is_a (type, t))
                return true;
        return false;
    }

    /* The lists that hold your choices: a desktop's own (XDG_CURRENT_DESKTOP, each name
     * lower case) and mimeapps.list, in ~/.config. */
    public string[] desktop_lists () {
        string[] paths = {};
        foreach (var d in (Environment.get_variable ("XDG_CURRENT_DESKTOP") ?? "").split (":"))
            if (d.strip () != "")
                paths += Path.build_filename (Environment.get_user_config_dir (), d.strip ().ascii_down () + "-mimeapps.list");
        return paths;
    }

    public string LIST () {
        return Path.build_filename (Environment.get_user_config_dir (), "mimeapps.list");
    }

    string? read (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return null;
        }
        return text;
    }

    string?[] texts (string[] paths) {
        string?[] all = {};
        foreach (var p in paths)
            all += read (p);
        return all;
    }

    KeyFile load (string path, out bool there) throws Error {
        var kf = new KeyFile ();
        there = FileUtils.test (path, FileTest.EXISTS);
        if (there)
            kf.load_from_file (path, KeyFileFlags.KEEP_COMMENTS | KeyFileFlags.KEEP_TRANSLATIONS);
        return kf;
    }

    /* Written where a link goes, so a list kept elsewhere (dotfiles) stays a link. */
    void save (KeyFile kf, string path) throws Error {
        kf.save_to_file (Posix.realpath (path) ?? path);
    }

    /* A list's value, or null when it has no such line. */
    string? value_of (KeyFile kf, string group, string type) throws Error {
        return kf.has_group (group) && kf.has_key (group, type) ? kf.get_value (group, type) : null;
    }

    /* Makes it value (null: no line); whether that changed it. */
    bool set_line (KeyFile kf, string group, string type, string? value) throws Error {
        if (value_of (kf, group, type) == value)
            return false;
        if (value != null)
            kf.set_value (group, type, value);
        else
            kf.remove_key (group, type);
        return true;
    }

    /* The lines a choice may change, as they were: for each list, whether it was there,
     * and each group's value for each of the kind's types (null: no line). */
    public class Change : Object {
        public string[] paths = {};
        public bool[] there = {};
        public string[] keys = {};      // path \n group \n type
        public string?[] values = {};
        internal string?[] text = {};    // each list's whole text before…
        internal string?[] left = {};    // …and as the choice left it

        public Change (Kind kind) throws Error {
            string[] all = {LIST ()};
            foreach (var p in desktop_lists ())
                all += p;
            string[] p = {};
            bool[] w = {};
            string[] k = {};
            string?[] v = {};
            foreach (var path in all) {
                bool was;
                var kf = load (path, out was);
                p += path;
                w += was;
                foreach (var g in GROUPS) {
                    foreach (var t in kind.types) {
                        k += path + "\n" + g + "\n" + t;
                        v += value_of (kf, g, t);
                    }
                }
            }
            paths = p;
            text = texts (p);
            there = w;
            keys = k;
            values = v;
        }
    }

    /* app opens kind from now on: it becomes the default for the kind's first type and
     * each other type it opens, and a desktop's own default for them goes. Returns the
     * lines as they were, for put_back. When a list can't be written, it throws, and they
     * are as they were. */
    public Change choose (Kind kind, AppInfo app) throws Error {
        var was = new Change (kind);
        try {
            write_choice (kind, app);
        } catch (Error e) {
            try {
                put_back (was);
            } catch (Error again) {   // the same list, still not written: e says why
            }
            throw e;
        }
        was.left = texts (was.paths);
        return was;
    }

    void write_choice (Kind kind, AppInfo app) throws Error {
        foreach (var path in desktop_lists ()) {
            bool there;
            var kf = load (path, out there);
            var dropped = false;
            foreach (var t in kind.types)
                if (t == kind.types[0] || opens (app, t))
                    dropped = set_line (kf, GROUPS[0], t, null) || dropped;
            if (dropped)
                save (kf, path);
        }
        bool had;
        var list = load (LIST (), out had);
        // GIO writes mimeapps.list and forgets what it had read of both lists
        foreach (var t in kind.types)
            if (t == kind.types[0] || opens (app, t))
                app.set_as_default_for_type (t);
        if (!had)
            return;
        // the list as it was, comments and all, with the lines GIO wrote
        bool there;
        var written = load (LIST (), out there);
        foreach (var g in GROUPS)
            foreach (var t in kind.types)
                set_line (list, g, t, value_of (written, g, t));
        save (list, LIST ());
    }

    /* The lines choose changed, as they were. A list that wasn't there goes again,
     * if nothing else was written to it since. */
    public void put_back (Change change) throws Error {
        for (var i = 0; i < change.paths.length; i++) {
            var path = change.paths[i];
            if (change.left.length > i && change.left[i] != null && change.text[i] != null && read (path) == change.left[i]) {
                if (change.left[i] != change.text[i])   // nobody wrote it since: letter for letter
                    FileUtils.set_contents (Posix.realpath (path) ?? path, change.text[i]);
                continue;
            }
            bool there;
            var kf = load (path, out there);
            if (!there && !change.there[i])
                continue;
            var changed = false;
            var prefix = path + "\n";
            for (var k = 0; k < change.keys.length; k++) {
                if (!change.keys[k].has_prefix (prefix))
                    continue;
                var parts = change.keys[k].substring (prefix.length).split ("\n", 2);
                changed = set_line (kf, parts[0], parts[1], change.values[k]) || changed;
            }
            if (!changed)
                continue;
            var empty = true;
            foreach (var g in kf.get_groups ()) {
                if (kf.get_keys (g).length > 0) {
                    empty = false;
                    break;
                }
            }
            if (!change.there[i] && empty)
                FileUtils.unlink (path);
            else
                save (kf, path);
        }
    }
}
