/* open.vala — what Enter does to an entry. A folder is the pane's own job (it goes in).
 * A file opens in its default app, the one the desktop opens its type with
 * (AppInfo.get_default_for_type, after a look inside it: a README with no ending is
 * text). A script or a program is opened like any file, never run. An app that runs in a
 * terminal (Terminal=true) runs in this one: Files gives the terminal back and takes it
 * again after (run_here). The others start on their own (setsid), so closing Files'
 * terminal doesn't close them. Starting an app is tools/launch.vala's job, which the app
 * drawer and Super + E's launcher share.
 *
 *   var o = opener.open (entry);    // o.how: FOLDER, APP (started), TERMINAL or NONE
 *   if (o.how == How.TERMINAL) { term.stop (); opener.run_here (o); term.start (); }
 *   if (o.how == How.NONE) status (o.problem);   // "No app opens .xyz files. …"
 *
 * The seams (default_for, type_of, start, run) are what the checks replace: no real app
 * ever starts in a check. */
namespace Files {

    public enum How {
        FOLDER,     // go in (the app's job)
        APP,        // its app was started, on its own
        TERMINAL,   // its app runs in this terminal: run_here (argv)
        NONE        // nothing opens it: problem says why
    }

    /* What opening an entry comes to. */
    public class Opening : Object {
        public How how = How.NONE;
        public string path = "";
        public string folder = "";        // where the app starts: the Path key, or the file's folder
        public AppInfo? app = null;
        public string[] argv = {};        // APP: what was started; TERMINAL: what runs here
        public string? problem = null;    // NONE (or APP that failed to start): in words
    }

    [CCode (has_target = false)]
    public delegate AppInfo? DefaultFor (string content_type);
    [CCode (has_target = false)]
    public delegate string TypeOf (string path);
    [CCode (has_target = false)]
    public delegate void Start (string[] argv, string folder) throws GLib.Error;
    [CCode (has_target = false)]
    public delegate int Run (string[] argv, string folder) throws GLib.Error;

    /* The content type of the file at path, from its name and a look inside (links
     * followed): what the desktop opens it as. */
    public string sniffed_type (string path) {
        try {
            var info = File.new_for_path (path).query_info (FileAttribute.STANDARD_CONTENT_TYPE, FileQueryInfoFlags.NONE);
            var type = info.get_content_type () ?? "application/octet-stream";
            if (type != "application/x-zerosize")
                return type;
            // nothing in it yet: what its name says, or text to write in
            type = ContentType.guess (Path.get_basename (path), null, null);
            return type != "application/octet-stream" && type != "application/x-zerosize" ? type : "text/plain";
        } catch (GLib.Error e) {
            return "application/octet-stream";
        }
    }

    /* Whether app runs in a terminal (Terminal=true in its desktop file). */
    public bool is_terminal_app (AppInfo? app) {
        return Launch.is_terminal (app);
    }

    /* "No app opens .xyz files. …" for a name, by its ending. */
    public string no_app_text (string name) {
        var dot = name.last_index_of (".");
        if (dot > 0 && dot < name.length - 1)
            return "No app opens %s files. Install one that does, then try again.".printf (Common.lower (name.substring (dot)));
        return "No app opens %s. Install one that does, then try again.".printf (name);
    }

    public class Opener : Object {
        /* The app the desktop opens a type with (null: none). */
        public DefaultFor default_for = (t) => AppInfo.get_default_for_type (t, false);
        /* A file's content type, looked at inside. */
        public TypeOf type_of = sniffed_type;
        /* Start argv on its own, in folder. */
        public Start start = (argv, folder) => Launch.detached (argv, folder);
        /* Run argv in this terminal, in folder, and wait. → its exit status */
        public Run run = run_in_terminal;

        /* What Enter on e does, without doing it. */
        public Opening plan (Entry e) {
            var o = new Opening ();
            o.path = e.path;
            o.folder = Path.get_dirname (e.path);
            if (e.dir) {
                o.how = How.FOLDER;
                return o;
            }
            if (e.kind == Kind.BROKEN) {
                o.problem = "%s leads to %s, which isn't there.".printf (e.name, e.target ?? "a file");
                return o;
            }
            if (e.kind == Kind.SPECIAL) {
                o.problem = "%s is a device, a pipe or a socket: there's nothing in it to open.".printf (e.name);
                return o;
            }
            var type = type_of (e.path);
            var app = default_for (type);
            if (app == null) {
                if (!FileUtils.test (e.path, FileTest.EXISTS)) {   // it went before the list said so
                    o.problem = "%s isn't there any more.".printf (e.name);
                    return o;
                }
                o.problem = e.executable && !ContentType.is_a (type, "text/plain")
                            ? "%s is a program. Run it in a terminal.".printf (e.name)
                            : no_app_text (e.name);
                return o;
            }
            o.app = app;
            var desktop = (DesktopAppInfo) app;   // every app GLib knows here is a desktop file's
            try {
                o.argv = Launch.command (desktop, {e.path});
            } catch (ShellError err) {
                o.problem = "Couldn't open %s: %s's desktop file can't be read.".printf (e.name, app.get_display_name ());
                return o;
            }
            var path_key = desktop.get_string ("Path");
            if (path_key != null && path_key != "")
                o.folder = path_key;
            o.how = is_terminal_app (app) ? How.TERMINAL : How.APP;
            return o;
        }

        /* Open e: a folder and a terminal app are told (the app goes in, or runs it
         * here); another app is started on its own now. */
        public Opening open (Entry e) {
            var o = plan (e);
            if (o.how != How.APP)
                return o;
            try {
                start (o.argv, o.folder);
            } catch (GLib.Error err) {
                o.how = How.NONE;
                o.problem = "Couldn't open %s with %s: %s.".printf (e.name, o.app.get_display_name (), err.message);
            }
            return o;
        }

        /* Run a TERMINAL opening in this terminal and wait for it (the app has given the
         * terminal back first). → its exit status, or -1 when it couldn't start (problem
         * says why). */
        public int run_here (Opening o) {
            try {
                return run (o.argv, o.folder);
            } catch (GLib.Error err) {
                o.problem = "Couldn't open %s with %s: %s.".printf (Path.get_basename (o.path),
                                                                  o.app != null ? o.app.get_display_name () : o.argv[0],
                                                                  err.message);
                return -1;
            }
        }
    }

    /* argv in this terminal, its keys and output the terminal's, waited for. Ctrl + C and
     * Ctrl + \ there are the app's: the terminal sends them to Files too, which lets them by
     * until the app has ended (as a shell does). */
    public int run_in_terminal (string[] argv, string folder) throws GLib.Error {
        int status;
        var on_int = Posix.signal (Posix.Signal.INT, Posix.SIG_IGN);
        var on_quit = Posix.signal (Posix.Signal.QUIT, Posix.SIG_IGN);
        try {
            Process.spawn_sync (folder, argv, null, SpawnFlags.SEARCH_PATH | SpawnFlags.CHILD_INHERITS_STDIN, () => {
                Posix.signal (Posix.Signal.INT, Posix.SIG_DFL);   // what's ignored stays so in a new program
                Posix.signal (Posix.Signal.QUIT, Posix.SIG_DFL);
            }, null, null, out status);
        } finally {
            Posix.signal (Posix.Signal.INT, on_int);
            Posix.signal (Posix.Signal.QUIT, on_quit);
        }
        return Process.if_exited (status) ? Process.exit_status (status) : -1;
    }
}
