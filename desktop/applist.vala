/* Which apps the app drawer shows, and in what order. The app
 * drawer and Settings → Launcher both ask here, so they always agree.
 *
 * desktop/apps.txt lists the installed apps it shows, and without that file it shows
 * them all. Your own entries in ~/.local/share/applications always show. The order is
 * rice.toml's [launcher]. */
namespace Applist {
    public string HOME () {
        return Environment.get_home_dir ();
    }

    public string LIST () {
        return Path.build_filename (Common.root (), "desktop", "apps.txt");
    }

    public string USER_APPS () {
        return Path.build_filename (Common.folder_of ("XDG_DATA_HOME", ".local/share"), "applications");
    }

    /* A path without doubled or trailing slashes and "." parts, so two can be compared. */
    string tidy (string path) {
        string[] parts = {};
        foreach (var p in path.split ("/"))
            if (p != "" && p != ".")
                parts += p;
        var joined = string.joinv ("/", parts);
        return path.has_prefix ("/") ? "/" + joined : joined;
    }

    /* Where installed apps put theirs, the first one wins. Never your own folder, even
     * when XDG_DATA_DIRS has it. */
    public string[] SYSTEM_DIRS () {
        var dirs = Environment.get_variable ("XDG_DATA_DIRS");
        string[] all = {};
        foreach (var d in (dirs != null && dirs != "" ? dirs : "/usr/local/share:/usr/share").split (":"))
            if (d != "")
                all += tidy (d + "/applications");
        all += "/var/lib/flatpak/exports/share/applications";
        all += tidy (HOME () + "/.local/share/flatpak/exports/share/applications");
        var user = tidy (USER_APPS ());
        string[] out_dirs = {};
        foreach (var d in all)
            if (d != user)
                out_dirs += d;
        return out_dirs;
    }

    /* "<count> <id>" lines, most used first. */
    public string HISTORY () {
        return Path.build_filename (Common.CACHE_DIR (), "rice", "apps-used");
    }

    /* An app's ID: the name of its .desktop file, without the ending. */
    public string app_id (string text) {
        var id = text.make_valid ().strip ();   // as the history holds it
        return id.has_suffix (".desktop") ? id.substring (0, id.length - ".desktop".length) : id;
    }

    /* The IDs in apps.txt, in its order, or null without the file. */
    public string[]? listed () {
        string text;
        try {
            FileUtils.get_contents (LIST (), out text);
        } catch (FileError e) {
            return null;
        }
        string[] ids = {};
        foreach (var line in Common.lines (text.make_valid ()))   // bytes that aren't UTF-8 would stop the drawer
            if (line.strip () != "" && !line.chug ().has_prefix ("#"))
                ids += app_id (line);
        return ids;
    }

    /* Whether the drawer shows the app of this .desktop file (keep: listed ()). */
    public bool shown (string path, string[]? keep) {
        if (keep == null)
            return true;
        var file = tidy (path);
        var parent = Path.get_dirname (file);
        if (!(parent in SYSTEM_DIRS ()))
            return true;
        var name = Path.get_basename (file);
        var dot = name.last_index_of (".");
        var stem = dot > 0 ? name.substring (0, dot) : name;
        return stem in keep;
    }

    /* ID → how often the drawer started it. */
    public HashTable<string, int> used () {
        var out_used = new HashTable<string, int> (str_hash, str_equal);
        string text;
        try {
            FileUtils.get_contents (HISTORY (), out text);
        } catch (FileError e) {
            return out_used;
        }
        foreach (var line in Common.lines (text.make_valid ())) {   // a file's name needn't be UTF-8
            var space = line.index_of (" ");
            var n = space >= 0 ? line.substring (0, space) : line;
            var app = space >= 0 ? line.substring (space + 1) : "";
            if (Common.all_digits (n) && app != "")
                out_used[app_id (app)] = int.parse (n);
        }
        return out_used;
    }

    /* The IDs of names (ID → name) in the drawer's order (launcher: rice.toml's
     * [launcher]): most used first, A to Z, or yours. What it says nothing of follows
     * A to Z. */
    public string[] ordered (HashTable<string, string> names, Json.Object launcher) {
        string[] ids = {};
        foreach (var id in names.get_keys ())
            ids += id;
        qsort_with_data<string> (ids, sizeof (string), (a, b) => {
            var by_name = strcmp (names[a].casefold (), names[b].casefold ());
            return by_name != 0 ? by_name : strcmp (a, b);
        });
        var sort_node = launcher.get_member ("sort");
        var sort = sort_node == null ? "used"
            : sort_node.get_value_type () == typeof (string) ? sort_node.get_string () : "";
        if (sort == "custom") {
            string[] first = {};
            var order = launcher.get_member ("order");
            if (order != null && order.get_node_type () == Json.NodeType.ARRAY)
                foreach (var e in order.get_array ().get_elements ()) {
                    if (e.get_value_type () != typeof (string))
                        continue;
                    var a = app_id (e.get_string ());
                    if (names.contains (a) && !(a in first))
                        first += a;
                }
            string[] out_ids = first;
            foreach (var a in ids)
                if (!(a in first))
                    out_ids += a;
            return out_ids;
        }
        if (sort == "name")
            return ids;
        var count = used ();
        qsort_with_data<string> (ids, sizeof (string),   // stable: as often used stays A to Z
                                 (a, b) => (count.contains (b) ? count[b] : 0) - (count.contains (a) ? count[a] : 0));
        return ids;
    }
}
