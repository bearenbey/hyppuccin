/* The menus the desktop shows (menu.vala is the piece they're made of): the app
 * drawer, the power menu, the window switcher, the wallpaper picker and the pick menus
 * for the clipboard, emoji and the calculator. Each says what it lists and what a pick
 * does.
 *
 *     desktop show apps|power|logout|windows|wallpapers|clipboard|emoji|calculator
 *
 * The same name again closes it; another one takes its place. */
namespace Menus {
    public string ROOT () {
        return Common.root ();
    }

    public string HOME () {
        return Environment.get_home_dir ();
    }

    public string CACHE () {
        return Common.CACHE_DIR ();
    }

    public string WALLPAPERS () {
        return Path.build_filename (HOME (), "Pictures/wallpapers");
    }

    /* 16:9 previews, remade when the picture is newer */
    public string PREVIEWS () {
        return Path.build_filename (CACHE (), "setwall");
    }

    /* emoji, group, subgroup, name, keywords (tools/emoji: bin/emoji) */
    public string EMOJI () {
        return Path.build_filename (ROOT (), "desktop", "emoji.txt");
    }

    /* rice.toml's [section], or an empty table. */
    public Json.Object settings (string section) {
        try {
            var doc = Toml.load (Common.RICE_TOML ());
            var table = doc.get_object ().get_member (section);
            if (table != null && table.get_node_type () == Json.NodeType.OBJECT)
                return table.get_object ();
        } catch (Error e) {
        }
        return new Json.Object ();
    }

    // ── The app drawer ──

    /* The argv an app's desktop entry starts, its field codes filled in or dropped
     * (tools/launch.vala, which Super + E and Files share), in kitty when it runs in a
     * terminal. An Exec line that can't be read throws, as GLib.shell_parse_argv does; an
     * app D-Bus starts (or one with no Exec line) is started by GIO: gio launch. */
    public string[] command (DesktopAppInfo app) throws ShellError {
        var argv = Launch.command (app);
        return Launch.is_terminal (app) && !Launch.by_gio (app) && argv.length > 0 ? Launch.in_kitty (argv) : argv;
    }

    /* The apps to show: the ones picked in Settings → Launcher, and your own entries (applist). */
    public DesktopAppInfo[] installed () {
        var keep = Applist.listed ();
        DesktopAppInfo[] apps = {};
        foreach (var a in AppInfo.get_all ()) {
            if (!(a is DesktopAppInfo))
                continue;
            var d = (DesktopAppInfo) a;
            if (a.should_show () && Applist.shown (d.get_filename () ?? "", keep))
                apps += d;
        }
        return apps;
    }

    /* The apps Settings → Launcher shows, in its order: most used first (counted here),
     * A to Z, or yours. */
    public class Apps : Menu.Source {
        public Apps () {
            name = "apps";
            width = 820;   // own size: the app drawer's width
            search = "Search apps…";
            lines = 3;
            columns = 5;
            wide = true;
            Theme.load ();
            icon_size = Theme.SIZE["icon_lg"];
        }

        /* searched besides the name */
        static string words (DesktopAppInfo a) {
            string[] w = {a.get_generic_name () ?? ""};
            var keywords = a.get_keywords ();
            if (keywords != null)
                foreach (var k in keywords)
                    w += k;
            w += a.get_executable () ?? "";
            w += a.get_categories () ?? "";
            return string.joinv (" ", w);
        }

        public override GenericArray<Menu.Item> items () {
            var apps = new HashTable<string, DesktopAppInfo> (str_hash, str_equal);
            var names = new HashTable<string, string> (str_hash, str_equal);
            foreach (var a in installed ()) {
                var id = Applist.app_id (a.get_id () ?? "");
                apps[id] = a;
                names[id] = a.get_display_name ();
            }
            var out_items = new GenericArray<Menu.Item> ();
            foreach (var id in Applist.ordered (names, settings ("launcher"))) {
                var a = apps[id];
                var item = new Menu.Item (a.get_display_name (), "", a.get_icon (), "", "", words (a));
                item.app = a;
                out_items.add (item);
            }
            return out_items;
        }

        public override bool pick (Menu.Item item, Menu.View view) throws Error {
            var app = (DesktopAppInfo) item.app;
            var argv = command (app);
            if (argv.length == 0)
                argv = {"gio", "launch", app.get_filename ()};
            // on its own (setsid -f), in its own folder (the Path key) or the home folder
            // (in a folder of its own GLib forks anyway: the desktop's descriptors are closed
            // for it, so the app never holds one)
            var path = app.get_string ("Path");
            Launch.detached (argv, path != null && path != "" ? path : HOME ());
            var sort = settings ("launcher").get_member ("sort");
            var by = sort != null && sort.get_value_type () == typeof (string) ? sort.get_string () : null;
            if (by != "name" && by != "custom") {   // most used first: a start counts
                var seen = Applist.used ();
                var i = Applist.app_id (app.get_id () ?? "");
                seen[i] = (seen.contains (i) ? seen[i] : 0) + 1;
                string[] order = {};
                foreach (var id in seen.get_keys ())
                    order += id;
                qsort_with_data<string> (order, sizeof (string),
                                         (a, b) => seen[a] != seen[b] ? seen[b] - seen[a] : strcmp (a, b));
                var text = new StringBuilder ();
                foreach (var a in order)
                    text.append ("%d %s\n".printf (seen[a], a));
                try {
                    Common.write_atomic (Applist.HISTORY (), text.str);
                } catch (FileError e) {   // the app has started: only its count is lost
                    printerr ("apps menu: %s\n", e.message);
                }
            }
            return false;
        }
    }

    // ── The power menu ──

    /* Lock, Suspend (when it's turned on: rice.toml [power]), Log out, Reboot, Shut
     * down, under how long the computer has been up. What can't be undone asks again,
     * with the action and Cancel (DESIGN.md → Be considerate). `logout` (Super + M)
     * goes straight to that question. */
    public class Power : Menu.Source {
        public const string[] ASK = {"Log out", "Reboot", "Shut down"};
        public string? asking = null;

        public Power () {
            name = "power";
            width = 0;   // as wide as its tiles
            search = null;
            lines = 1;
            columns = 5;   // as many as its tiles (items)
            controls = true;
            tile_width = 100;   // own size: a power menu tile's width
            mode = "power";
        }

        public override void opened () {
            asking = mode == "logout" ? "Log out" : null;
        }

        public GenericArray<Menu.Item> tiles () {
            var out_items = new GenericArray<Menu.Item> ();
            if (asking != null) {
                out_items.add (new Menu.Item (asking, "", null, Kit.glyph (0xF012C), "", "", false, asking));
                out_items.add (new Menu.Item ("Cancel", "", null, Kit.glyph (0xF0156)));
                return out_items;
            }
            out_items.add (new Menu.Item ("Lock", "", null, Kit.glyph (0xF033E)));
            var suspend = settings ("power").get_member ("suspend");
            if (suspend != null && suspend.get_value_type () == typeof (bool) && suspend.get_boolean ())
                out_items.add (new Menu.Item ("Suspend", "", null, Kit.glyph (0xF0904)));
            out_items.add (new Menu.Item ("Log out", "", null, Kit.glyph (0xF0343)));
            out_items.add (new Menu.Item ("Reboot", "", null, Kit.glyph (0xF0709)));
            out_items.add (new Menu.Item ("Shut down", "", null, Kit.glyph (0xF0425)));
            return out_items;
        }

        public override GenericArray<Menu.Item> items () {
            var got = tiles ();
            columns = got.length;   // one row
            return got;
        }

        public override string? line () {
            if (asking != null)
                return asking + "?";
            var up = Common.cmd_out ({"uptime", "-p"}).strip ();   // "up 6 hours"
            if (up == "")
                return "";
            var first = up.get_char (0);
            return first.toupper ().to_string () + up.substring (first.to_string ().length);
        }

        /* The menu is gone when systemd says no (another program holds it back), so a notification says why. */
        void ask_systemd (string what, string words) throws Error {
            Common.spawn ({"sh", "-c", "why=$(systemctl \"$1\" 2>&1) || notify-send -a 'Power menu' -i dialog-warning \"Couldn't $2\" \"$why\"",
                           "_", what, words});
        }

        public override bool pick (Menu.Item item, Menu.View view) throws Error {
            if (item.title == "Cancel")
                return false;
            if (item.data != null && item.data != "") {   // the answer to "…?"
                if (item.data == "Log out")
                    Common.spawn ({"sh", "-c", "hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'"});
                else if (item.data == "Reboot")
                    ask_systemd ("reboot", "reboot");
                else if (item.data == "Shut down")
                    ask_systemd ("poweroff", "shut down");
                return false;
            }
            if (item.title in ASK) {
                asking = item.title;
                return true;   // it loads again, with the question
            }
            if (item.title == "Lock")
                Common.spawn ({Path.build_filename (ROOT (), "hypr/scripts/lock.sh")});
            else if (item.title == "Suspend")
                ask_systemd ("suspend", "suspend");   // hypridle locks first
            return false;
        }
    }

    // ── The window switcher ──

    /* Every window, the one in use first, then by when each was last used: its app's
     * icon, its title, its workspace. Enter goes to it. */
    public class Windows : Menu.Source {
        public Json.Array clients = new Json.Array ();
        public HashTable<string, Icon> icons = new HashTable<string, Icon> (str_hash, str_equal);

        public Windows () {
            name = "windows";
            search = "Search windows…";
            Theme.load ();
            icon_size = Theme.SIZE["icon"];
        }

        public override void fetch () throws Error {
            var parser = new Json.Parser ();
            try {
                var text = Common.cmd_out ({"hyprctl", "-j", "clients"});
                parser.load_from_data (text != "" ? text : "[]");
                var root = parser.get_root ();
                clients = root != null && root.get_node_type () == Json.NodeType.ARRAY ? root.get_array () : new Json.Array ();
            } catch (Error e) {
                clients = new Json.Array ();
            }
        }

        /* The icon of the app a window's class names; a window with no class has none (every
         * app without a StartupWMClass would match it). */
        public Icon? icon (string cls) {
            if (cls == "")
                return null;
            if (!icons.contains (cls)) {
                DesktopAppInfo? found = null;
                foreach (var id in new string[] {cls, Common.lower (cls)}) {
                    found = new DesktopAppInfo (id + ".desktop");   // null: no such entry
                    if (found != null)
                        break;
                }
                if (found == null) {
                    foreach (var a in AppInfo.get_all ()) {
                        if (a is DesktopAppInfo && (((DesktopAppInfo) a).get_startup_wm_class () ?? "") == cls) {
                            found = (DesktopAppInfo) a;
                            break;
                        }
                    }
                }
                icons[cls] = found != null && found.get_icon () != null
                    ? found.get_icon () : new ThemedIcon.from_names ({Common.lower (cls), "application-x-executable"});
            }
            return icons[cls];
        }

        int history (Json.Object c, int fallback) {
            var n = c.get_member ("focusHistoryID");
            return n != null && n.get_value_type () == typeof (int64) ? (int) n.get_int () : fallback;
        }

        public override GenericArray<Menu.Item> items () {
            icons.remove_all ();   // an app installed since has its icon now
            var shown = new GenericArray<Json.Object> ();
            foreach (var node in clients.get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var c = node.get_object ();
                var mapped = c.get_member ("mapped");
                var ws = c.get_member ("workspace");
                var where = ws != null && ws.get_node_type () == Json.NodeType.OBJECT
                    ? Common.text_of (ws.get_object (), "name") : "";
                if ((mapped == null || Common.truthy (mapped))
                    && !where.has_prefix ("special:rice-tests"))   // the tests' hidden windows
                    shown.add (c);
            }
            shown.sort_with_data ((a, b) => history (a, 999) - history (b, 999));
            var out_items = new GenericArray<Menu.Item> ();
            foreach (var c in shown) {
                var title = Common.text_of (c, "title");
                var cls = Common.text_of (c, "class");
                var ws = c.get_member ("workspace");
                var where = ws != null && ws.get_node_type () == Json.NodeType.OBJECT
                    ? Common.text_of (ws.get_object (), "name") : "";
                out_items.add (new Menu.Item (title != "" ? title : cls, where, icon (cls), "", "", cls,
                                              history (c, -1) == 0, Common.text_of (c, "address")));
            }
            return out_items;
        }

        public override bool pick (Menu.Item item, Menu.View view) throws Error {
            Common.spawn ({"hyprctl", "dispatch", "hl.dsp.focus({ window = \"address:%s\" })".printf (item.data)});
            return false;
        }
    }

    // ── The wallpaper picker ──

    /* A file name's ending (".png") and the rest; one that starts or ends with its only dot
     * has no ending. */
    internal string suffix (string name) {
        var i = name.last_index_of (".");
        return i > 0 && i < name.length - 1 ? name.substring (i) : "";
    }

    internal string stem (string name) {
        var i = name.last_index_of (".");
        return i > 0 && i < name.length - 1 ? name.substring (0, i) : name;
    }

    int64 mtime (string path) throws FileError {
        Posix.Stat st;
        if (Posix.stat (path, out st) != 0)
            throw new FileError.NOENT ("%s: %s", path, Posix.strerror (Posix.errno));
        return (int64) st.st_mtim.tv_sec * 1000000000 + st.st_mtim.tv_nsec;
    }

    /* Run argv with nothing in or out, given `timeout` s: past it, it's killed, and
     * that's an error, as when it can't start. Either error says so in Common.not_run's
     * words. → whether it ended well. */
    internal bool run_quiet (string[] argv, int timeout) throws Error {
        Pid pid;
        try {
            Process.spawn_async (null, argv, null,
                                 SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD
                                 | SpawnFlags.STDOUT_TO_DEV_NULL
                                 | SpawnFlags.STDERR_TO_DEV_NULL, null, out pid);
        } catch (SpawnError e) {
            throw new SpawnError.FAILED ("%s", Common.not_run (e, argv[0]));
        }
        var end = get_monotonic_time () + timeout * TimeSpan.SECOND;
        int status;
        while (Posix.waitpid (pid, out status, Posix.WNOHANG) == 0) {
            if (get_monotonic_time () > end) {
                Posix.kill (pid, Posix.Signal.KILL);
                Posix.waitpid (pid, out status, 0);
                Process.close_pid (pid);
                throw new IOError.TIMED_OUT ("%s", Common.no_answer (argv[0], timeout));
            }
            Thread.usleep (5000);
        }
        Process.close_pid (pid);
        return Process.if_exited (status) && Process.exit_status (status) == 0;
    }

    public int PREVIEW_WAIT = 60;   // s one preview may take (the tests wait less)

    /* Make the 16:9 preview of a wallpaper if there's none of this picture. A preview has its
     * picture's own time, so another picture put in its place, a newer or an older one, gets a
     * new preview. It's made beside its place: half of one never passes for whole. */
    public void preview (string name) throws Error {
        var src = Path.build_filename (WALLPAPERS (), name);
        var out_path = Path.build_filename (PREVIEWS (), name + ".jpg");
        var when = mtime (src) / 1000;   // µs, as fine as it can be set
        try {
            if (mtime (out_path) / 1000 == when)
                return;
        } catch (FileError e) {
        }
        var tmp = Path.build_filename (PREVIEWS (), "." + name + ".new.jpg");
        try {
            if (!run_quiet ({"ffmpeg", "-loglevel", "error", "-y", "-i", src, "-frames:v", "1", "-update", "1", "-q:v", "3",   // update: a % in the name isn't a number's place
                    "-vf", "scale=528:297:force_original_aspect_ratio=increase,crop=528:297", tmp}, PREVIEW_WAIT))
                throw new IOError.FAILED ("ffmpeg couldn't read %s.", name);
            var info = new FileInfo ();
            info.set_attribute_uint64 (FileAttribute.TIME_MODIFIED, when / 1000000);
            info.set_attribute_uint32 (FileAttribute.TIME_MODIFIED_USEC, (uint32) (when % 1000000));
            File.new_for_path (tmp).set_attributes_from_info (info, FileQueryInfoFlags.NONE);
            if (FileUtils.rename (tmp, out_path) != 0)
                throw new FileError.FAILED ("%s: %s", out_path, Posix.strerror (Posix.errno));
        } catch (Error e) {
            FileUtils.unlink (tmp);
            throw e;
        }
    }

    /* ~ and ~/… as the home folder. */
    string expanduser (string path) {
        if (path == "~")
            return HOME ();
        return path.has_prefix ("~/") ? HOME () + path.substring (1) : path;
    }

    /* The pictures in ~/Pictures/wallpapers as 16:9 previews, the one in use selected.
     * Enter sets it everywhere (setwall). */
    public class Wallpapers : Menu.Source {
        public string[] files = {};
        public string current = "";

        public Wallpapers () {
            name = "wallpapers";
            width = 900;   // own size: the wallpaper picker's width
            search = "Search wallpapers…";
            lines = 2;
            columns = 3;
            picture_size = {264, 149};   // own size: a 16:9 preview (a column of 900 is 263 wide)
            empty = "No pictures in ~/Pictures/wallpapers. Add some, then open it again.";
        }

        public override void fetch () throws Error {
            string[] found = {};
            try {
                var dir = Dir.open (WALLPAPERS ());
                string? name;
                while ((name = dir.read_name ()) != null)
                    if (FileUtils.test (Path.build_filename (WALLPAPERS (), name), FileTest.IS_REGULAR)
                        && Common.lower (suffix (name)) in new string[] {".png", ".jpg", ".jpeg", ".webp"})
                        found += name;
            } catch (FileError e) {
                found = {};
            }
            qsort_with_data<string> (found, sizeof (string), (a, b) => strcmp (a, b));
            files = found;
            if (DirUtils.create_with_parents (PREVIEWS (), 0777) != 0)
                throw new FileError.FAILED ("%s: %s", PREVIEWS (), Posix.strerror (Posix.errno));
            string[] names = files;
            var errors = new Error?[names.length];
            int next = 0;
            var n = int.min ((int) get_num_processors (), names.length);
            Thread<void>[] pool = {};
            for (var w = 0; w < n; w++)
                pool += new Thread<void> ("preview", () => {
                    while (true) {
                        var i = AtomicInt.add (ref next, 1);
                        if (i >= names.length)
                            break;
                        try {
                            preview (names[i]);
                        } catch (Error e) {
                            errors[i] = e.copy ();
                        }
                    }
                });
            foreach (var t in pool)
                t.join ();
            // one picture without a preview is still there, its tile empty; none at all (no
            // ffmpeg): the menu says why
            var failed = 0;
            for (var i = 0; i < names.length; i++)
                if (errors[i] != null) {
                    printerr ("wallpapers menu: %s: %s\n", names[i], errors[i].message);
                    failed++;
                }
            if (failed > 0 && failed == names.length)
                throw errors[0].copy ();
            var keep = new GenericSet<string> (str_hash, str_equal);
            foreach (var f in files)
                keep.add (f + ".jpg");
            try {
                var dir = Dir.open (PREVIEWS ());   // the previews of wallpapers that are gone
                string? old;
                string[] gone = {};
                while ((old = dir.read_name ()) != null)
                    if (old.has_suffix (".jpg") && !keep.contains (old))
                        gone += old;
                foreach (var g in gone)
                    FileUtils.unlink (Path.build_filename (PREVIEWS (), g));
            } catch (FileError e) {
            }
            var path = settings ("wallpaper").get_member ("path");
            var chosen = expanduser (path != null && path.get_value_type () == typeof (string) ? path.get_string () : "");
            current = "";   // the file among them that it is, also through a link (setwall keeps where that leads)
            foreach (var f in files)
                if (chosen != "" && Common.resolve (Path.build_filename (WALLPAPERS (), f)) == Common.resolve (chosen))
                    current = f;
        }

        public override GenericArray<Menu.Item> items () {
            var out_items = new GenericArray<Menu.Item> ();
            foreach (var f in files)
                out_items.add (new Menu.Item (stem (f).make_valid (), "", null, "", Path.build_filename (PREVIEWS (), f + ".jpg"), "",
                                              f == current, Path.build_filename (WALLPAPERS (), f)));
            return out_items;
        }

        public override int selected (GenericArray<Menu.Item> items) {
            for (var i = 0; i < items.length; i++)
                if (items[i].active)
                    return i;
            return 0;
        }

        public override bool pick (Menu.Item item, Menu.View view) throws Error {
            Common.spawn ({Path.build_filename (ROOT (), "hypr/scripts/setwall.sh"), item.data});
            return false;
        }
    }

    // ── The pick menus: what you pick is copied ──

    /* What you copied since you logged in (cliphist). Enter copies it again. */
    public class Clipboard : Menu.Source {
        public string[] lines_seen = {};

        public Clipboard () {
            name = "clipboard";
            width = 680;   // own size: the clipboard's width
            search = "Search clipboard…";
            lines = 10;
            empty = "Nothing copied yet";
        }

        public override void fetch () throws Error {
            string text, err;
            // it ends with status 1 too when nothing was ever copied, and says so
            if (Common.capture ({"cliphist", "list"}, out text, out err) != 0 && !("store something first" in err))
                throw new IOError.FAILED ("cliphist: %s", err.strip () != "" ? err.strip () : "it stopped halfway");
            lines_seen = Common.lines (text);
        }

        public override GenericArray<Menu.Item> items () {
            var out_items = new GenericArray<Menu.Item> ();
            foreach (var line in lines_seen) {
                var tab = line.index_of ("\t");
                var after = tab >= 0 ? line.substring (tab + 1) : "";
                out_items.add (new Menu.Item (after != "" ? after : line, "", null, "", "", "", false, line));
            }
            return out_items;
        }

        public override bool pick (Menu.Item item, Menu.View view) throws Error {
            // an entry that's gone by now decodes to nothing, and copying that would clear the
            // clipboard: a file first (yours alone, mktemp), and copied only when there's something in it
            Common.spawn ({"sh", "-c", "f=$(mktemp \"${XDG_RUNTIME_DIR:-/tmp}/clip.XXXXXX\") || exit; "
                           + "printf \"%s\\n\" \"$1\" | cliphist decode > \"$f\" && [ -s \"$f\" ] && wl-copy < \"$f\"; rm -f \"$f\"",
                           "_", item.data});
            return false;
        }
    }

    /* Every emoji, by its name and keywords (emoji.txt, from Unicode's data). Enter copies it. */
    public class Emoji : Menu.Source {
        public GenericArray<Menu.Item>? all = null;

        public Emoji () {
            name = "emoji";
            search = "Search emoji…";
            lines = 9;
            empty = "No matches";
        }

        public override GenericArray<Menu.Item> items () {
            if (all == null) {
                all = new GenericArray<Menu.Item> ();
                try {
                    string text;
                    FileUtils.get_contents (EMOJI (), out text);
                    foreach (var line in Common.lines (text)) {
                        if (line == "#" || line.has_prefix ("# "))   // its header (#️⃣ is an emoji)
                            continue;
                        var f = line.split ("\t");
                        string[] p = {"", "", "", "", ""};
                        for (var i = 0; i < 5 && i < f.length; i++)
                            p[i] = f[i];
                        all.add (new Menu.Item (p[3], "", null, p[0], "", "%s %s %s".printf (p[4], p[1], p[2]), false, p[0]));
                    }
                } catch (FileError e) {
                    empty = "The emoji list is missing. hyppuccin update brings it back.";
                }
            }
            return all;
        }

        public override bool pick (Menu.Item item, Menu.View view) throws Error {
            Common.spawn ({"wl-copy", item.data});
            return false;
        }
    }

    /* A sum as you type it (qalc: units, percentages, conversions). Enter copies the
     * result. */
    public class Calculator : Menu.Source {
        public string asked = "";
        public GenericArray<Menu.Item> rows = new GenericArray<Menu.Item> ();
        string worked_out = "";   // the sum that rows has the result of: asked, or the one before it
        public uint timer = 0;

        public Calculator () {
            name = "calculator";
            width = 480;   // own size: the calculator's width
            search = "Calculate…  (e.g. 240 * 15%, 5 km to mi)";
            lines = 1;
            counted = false;
            empty = "";
        }

        public override GenericArray<Menu.Item> items () {
            asked = "";
            rows = new GenericArray<Menu.Item> ();
            return new GenericArray<Menu.Item> ();
        }

        public override GenericArray<Menu.Item>? query (string text) {
            if (text == "")
                return new GenericArray<Menu.Item> ();
            if (text != asked) {
                asked = text;
                if (timer != 0)
                    GLib.Source.remove (timer);
                timer = Timeout.add (120, () => work (text));   // after a pause in typing
            }
            return rows;
        }

        public bool work (string text) {
            timer = 0;
            new Thread<void> ("qalc", () => {
                // exchange rates a day old at most; a space first, so
                // what's typed is never taken for an option (-5 + 3)
                var out_text = Common.cmd_out ({"qalc", "-s", "update_exchange_rates 1days", "-t", " " + text}).strip ();
                Idle.add (() => done (text, out_text));
            });
            return false;
        }

        public bool done (string text, string out_text) {
            if (text == asked && view != null) {
                rows = new GenericArray<Menu.Item> ();
                worked_out = text;
                if (out_text != "")
                    rows.add (new Menu.Item (out_text, "", null, "", "", "", false, out_text));
                view.refilter ();
            }
            return false;
        }

        public override bool pick (Menu.Item item, Menu.View view) throws Error {
            if (worked_out != asked)   // the row still has the last sum's result
                throw new IOError.PENDING ("%s isn't worked out yet", asked);
            Common.spawn ({"wl-copy", item.data});
            return false;
        }
    }

    /* A new source of the menu called name (Names.MENUS; logout is power's), or null. */
    public Menu.Source? SOURCES (string name) {
        switch (name) {
            case "apps": return new Apps ();
            case "power": return new Power ();
            case "windows": return new Windows ();
            case "wallpapers": return new Wallpapers ();
            case "clipboard": return new Clipboard ();
            case "emoji": return new Emoji ();
            case "calculator": return new Calculator ();
            default: return null;
        }
    }

    /* Each menu, built the first time it's asked for and kept (hidden) after. */
    public class Menus : Object {
        public Gtk.Application app;
        public HashTable<string, Menu.Menu> built = new HashTable<string, Menu.Menu> (str_hash, str_equal);
        public uint asked = 0;

        public Menus (Gtk.Application app) {
            this.app = app;
        }

        /* The menu called name, built now if it isn't yet (null for a name it doesn't know). */
        public Menu.Menu? menu (string name) {
            if (!built.contains (name)) {
                var source = SOURCES (name);
                if (source == null)
                    return null;
                built[name] = new Menu.Menu (app, source);
                source.view = built[name].view;
            }
            return built[name];
        }

        /* Open the menu what names (logout: the power menu, on its question), or close it
         * if it's open; another one open closes first. It reads (fetch) off the main
         * loop, then opens on the screen in use; a newer show wins. */
        public void show (string what) {
            var name = what == "logout" ? "power" : what;
            Menu.Menu? shown = null;
            foreach (var m in built.get_values ())
                if (m.shown) {
                    shown = m;
                    break;
                }
            if (shown != null) {
                shown.close ();
                if (shown == built[name])
                    return;   // its key again: closed
            }
            var menu = this.menu (name);
            if (menu == null) {
                warning ("no menu called %s", what);
                return;
            }
            var source = menu.view.source;
            source.mode = what;
            var n = ++asked;
            Panel.background (() => {
                var wrong = "";
                source.reading.lock ();   // asked for again before it opened: the first read ends first
                try {
                    source.fetch ();
                } catch (Error e) {   // the menu opens and says why its list isn't there
                    wrong = e.message;
                    printerr ("%s menu: %s\n", source.name, wrong);
                }
                source.reading.unlock ();
                var where = Panel.screen ();
                Idle.add (() => {
                    if (n == asked) {
                        source.wrong = wrong;
                        open (menu, where);
                    }
                    return GLib.Source.REMOVE;
                });
            });
        }

        void open (Menu.Menu menu, string? where) {
            menu.view.source.opened ();
            menu.open (where);
        }

        /* Build the app drawer ahead, and load its icons, so the first open is quick.
         * → false, for Idle.add. */
        public bool warm () {
            var menu = this.menu ("apps");
            var theme = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ());
            foreach (var item in menu.view.source.items ())
                if (item.gicon != null)
                    theme.lookup_by_gicon (item.gicon, Theme.SIZE["icon_lg"], 1, Gtk.TextDirection.NONE, 0);
            return false;
        }
    }
}
