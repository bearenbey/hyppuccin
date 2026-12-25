/* What every page of the Settings app shares: paths, rice.toml,
 * running commands, the `rice apply` that follows a change, and floating-kitty popups.
 *
 * rice.toml's settings come as Json.Object (Toml's reading, every missing setting at
 * its default: Leadfile.settings). A value to save is a Json.Node: bool_value (),
 * int_value (), float_value (), str_value (), list_value () make one. Reading a value
 * out of a table: get (), table (), text (), whole (), number (), flag (), texts (). */
namespace Core {
    // ── paths (computed when asked: HYPPUCCIN_ROOT and HOME may name others) ──

    public string ROOT () {
        return Common.root ();
    }

    public string LEAD () {
        return Path.build_filename (ROOT (), "rice.toml");
    }

    /* rice, the program (bin/rice). */
    public string RICE () {
        return Path.build_filename (ROOT (), "bin/rice");
    }

    public string THEMES () {
        return Path.build_filename (ROOT (), "themes");
    }

    public string POPUP () {
        return Path.build_filename (ROOT (), "hypr/scripts/popup.sh");
    }

    /* the terminal pieces, for the pop-ups */
    public string TERM_SH () {
        return Path.build_filename (ROOT (), "tools/term.sh");
    }

    public string HOME () {
        return Environment.get_home_dir ();
    }

    public string DATA_HOME () {
        return Common.folder_of ("XDG_DATA_HOME", ".local/share");
    }

    public string STATE_HOME () {
        return Common.STATE_DIR ();
    }

    public string LOCAL_BIN () {
        return Path.build_filename (HOME (), ".local/bin");
    }

    /* stderr, when Settings wasn't started from a terminal (rice-settings) */
    public string LOG () {
        return Path.build_filename (STATE_HOME (), "rice/settings.log");
    }

    // ── rice.toml, this user ──

    /* rice.toml, every setting it lacks at hyppuccin's default (Leadfile.DEFAULTS). */
    public Json.Object lead () throws GLib.Error {
        return Leadfile.settings (LEAD ());
    }

    public string[] theme_names () {
        return Common.theme_names (THEMES ());
    }

    /* A shortcut's keys now, from rice.toml [shortcuts.APP], as people read them
     * ("Super + Alt + S"; more than one joined by "or"); "" when it has none. */
    public string shortcut_keys (string name, string app = "desktop") throws GLib.Error {
        var all = Shortcuts.values (lead (), app);
        var keys = all[name];
        if (keys == null)
            return "";
        string[] shown = {};
        foreach (var k in keys)
            shown += Shortcuts.shown (app, k);
        return string.joinv (" or ", shown);
    }

    // ── values in and out of rice.toml's tables ──

    /* t's member key, or null. */
    public Json.Node? get (Json.Object t, string key) {
        return t.has_member (key) ? t.get_member (key) : null;
    }

    /* t's table key, or an empty one. */
    public Json.Object table (Json.Object t, string key) {
        var n = get (t, key);
        return n != null && n.get_node_type () == Json.NodeType.OBJECT ? n.get_object () : new Json.Object ();
    }

    /* t's text key, or def (a missing or other kind of value). */
    public string text (Json.Object t, string key, string def = "") {
        var n = get (t, key);
        return n != null && n.get_value_type () == typeof (string) ? n.get_string () : def;
    }

    /* t's number key, or def. */
    public double number (Json.Object t, string key, double def = 0) {
        return Common.number (get (t, key)) ?? def;
    }

    /* t's whole number key (a float cut to one), or def. */
    public int64 whole (Json.Object t, string key, int64 def = 0) {
        var v = Common.number (get (t, key));
        return v != null ? (int64) v : def;
    }

    /* t's key as a yes or no (Common.truthy ()), def when it's missing. */
    public bool flag (Json.Object t, string key, bool def = false) {
        var n = get (t, key);
        return n == null ? def : Common.truthy (n);
    }

    /* t's list of texts key (its texts; other members left out), [] when missing. */
    public string[] texts (Json.Object t, string key) {
        string[] out_ = {};
        var n = get (t, key);
        if (n != null && n.get_node_type () == Json.NodeType.ARRAY)
            foreach (var e in n.get_array ().get_elements ())
                if (e.get_value_type () == typeof (string))
                    out_ += e.get_string ();
        return out_;
    }

    public Json.Node bool_value (bool v) {
        var n = new Json.Node (Json.NodeType.VALUE);
        n.set_boolean (v);
        return n;
    }

    public Json.Node int_value (int64 v) {
        var n = new Json.Node (Json.NodeType.VALUE);
        n.set_int (v);
        return n;
    }

    public Json.Node float_value (double v) {
        var n = new Json.Node (Json.NodeType.VALUE);
        n.set_double (v);
        return n;
    }

    public Json.Node str_value (string v) {
        var n = new Json.Node (Json.NodeType.VALUE);
        n.set_string (v);
        return n;
    }

    public Json.Node list_value (string[] v) {
        var a = new Json.Array ();
        foreach (var s in v)
            a.add_string_element (s);
        var n = new Json.Node (Json.NodeType.ARRAY);
        n.set_array (a);
        return n;
    }

    // ── files and commands ──

    /* A JSON file's data, def if it's missing or not JSON. */
    public Json.Node? read_json (string path, Json.Node? def = null) {
        var p = new Json.Parser ();
        try {
            p.load_from_file (path);
            var root = p.get_root ();
            return root != null ? root.copy () : def;
        } catch (GLib.Error e) {
            return def;
        }
    }

    /* A file's text, "" if it can't be read (sysinfo's read_text). */
    public string read_text (string path) {
        return Sysinfo.read_text (path);
    }

    /* This user: name, full name, picture (sysinfo's account). */
    public Sysinfo.Account account () {
        return Sysinfo.account ();
    }

    /* How a command ended, and what it printed. */
    public class Result : Object {
        public string[] args;
        public int returncode;
        public string stdout;
        public string stderr;

        public Result (string[] args, int returncode, string stdout, string stderr) {
            this.args = args;
            this.returncode = returncode;
            this.stdout = stdout;
            this.stderr = stderr;
        }
    }

    /* Run a command to the end with its output captured and no terminal (stdin is
     * /dev/null, as GLib gives it). A missing program or a timeout
     * comes back as a failed result with the reason in stderr, so callers only ever
     * look at the result. */
    public Result run (string[] cmd, int timeout = 15) {
        string out_text, err_text;
        bool late;
        int status;
        try {
            status = Common.spawn_read (cmd, timeout, true, out out_text, out err_text, out late);
        } catch (SpawnError e) {   // "nmcli isn't installed. …", as the drawers say it
            return new Result (cmd, 1, "", e.message);
        }
        if (late)
            return new Result (cmd, 1, "", Common.no_answer (program_of (cmd), timeout));
        var code = Process.if_exited (status) ? Process.exit_status (status) : -(int) Process.term_sig (status);
        return new Result (cmd, code, out_text, err_text);
    }

    /* The program cmd is about: the one env starts, when it's there for a variable (LC_ALL=C). */
    string program_of (string[] cmd) {
        var i = 0;
        if (cmd[0] == "env")
            for (i = 1; i < cmd.length - 1 && cmd[i].contains ("="); i++) {
            }
        return cmd[i];
    }

    /* The gist of a failed command: the last line it printed. */
    public string last_line (Result r) {
        var text = (r.stderr != "" ? r.stderr : r.stdout).strip ();
        if (text == "")
            return "?";
        var lines = text.split ("\n");
        return lines[lines.length - 1];
    }

    /* last_line, to go inside a sentence of Settings' own: its first sentence, without
     * the program's "name: " before it or the full stop after it. "rice: rice.toml,
     * line 3: …. Fix it, then …" → "rice.toml, line 3: …". */
    public string gist (Result r) {
        var line = last_line (r);
        var own = r.args.length > 0 ? Path.get_basename (r.args[0]) + ": " : "";
        if (own != ": " && line.has_prefix (own))
            line = line.substring (own.length);
        var end = line.index_of (". ");
        if (end > 0)
            line = line.substring (0, end);
        line = Common.no_stop (line);
        return line;
    }

    public bool unit_active (string unit) {
        return run ({"systemctl", "is-active", unit}).stdout.strip () == "active";
    }

    /* Call fn () once on the UI thread: from a worker thread, or after the current
     * event (ms > 0: that much later). What fn returns can't make it repeat. */
    public void later (owned Kit.Callback fn, int ms = 0) {
        if (ms > 0) {
            Timeout.add (ms, () => {
                fn ();
                return GLib.Source.REMOVE;
            });
        } else {
            GLib.Idle.add (() => {
                fn ();
                return GLib.Source.REMOVE;
            });
        }
    }

    public void submap (string name) {
        run ({"hyprctl", "dispatch", "hl.dsp.submap('%s')".printf (name)});
    }

    /* The bash a pop-up runs, in the terminal pieces (DESIGN.md → Terminal output;
     * tools/term.sh, whose functions shell_cmd may use too): the title, the command,
     * then the result: done when it worked, the error line when it didn't (done = null:
     * the command says how it went itself), and a muted line before it closes. */
    public string popup_script (string title, string shell_cmd, string? done = "Done.") {
        var result = done != null && done != ""
            ? "rc=$?; if [ $rc = 0 ]; then last %s; else echo; error \"It didn't finish (exit code $rc). ".printf (Common.quote (done))
              + "The lines above say why: close this and try again.\"; fi; "
            : "";
        return ". %s; title %s; echo\n%s\n%sany_key".printf (
            Common.quote (TERM_SH ()), Common.quote (title), shell_cmd, result);
    }

    /* Run a shell command (bash) in a floating kitty, in the terminal pieces
     * (popup_script), that waits for a key at the end; on_done () runs (on the UI
     * thread) once that window is closed. Its own session (setsid -w), cwd HOME,
     * ~/.local/bin first on PATH. */
    public void in_popup (string cls, string title, string shell_cmd, owned Kit.Callback? on_done = null,
                          string? done = "Done.") {
        var path = LOCAL_BIN () + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin:/bin");
        var env = Environ.set_variable (Environ.get (), "PATH", path, true);
        string[] argv = {"setsid", "-w", POPUP (), cls, title, "bash", "-c", popup_script (title, shell_cmd, done)};
        Pid pid;
        try {
            Process.spawn_async (HOME (), argv, env,
                                 SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD,
                                 null, out pid);
        } catch (SpawnError e) {
            warning ("%s", e.message);
            return;
        }
        ChildWatch.add (pid, (p, status) => {   // reaps it when the window closes (no zombie)
            Process.close_pid (p);
            if (on_done != null)
                on_done ();
        });
    }

    // ── saving and applying ──

    /* A time of day (now, or t: seconds since 1970) as the bar's clock shows it ([bar]
     * clock_24h): 15:05 or 03:05 PM, with seconds 15:05:09 or 03:05:09 PM. */
    public string time_of_day (double? t = null, bool seconds = false) {
        var fmt = Common.time_format ();
        var when = t != null ? new DateTime.from_unix_local ((int64) Math.floor ((!) t))
                             : new DateTime.now_local ();
        return when.format (seconds ? fmt.replace ("%M", "%M:%S") : fmt);
    }

    /* Runs `rice apply` APPLY_MS after the last change (sliders and spin buttons change
     * many times a second), and shows progress in the sidebar's status line (status: a
     * label, set by the Window). */
    public class Applier : Object {
        public const int APPLY_MS = 700;
        public Gtk.Label? status = null;
        public uint src = 0;
        public bool running = false;
        public bool again = false;
        public Kit.Callback? applied = null;   // the Window takes on the new look

        public void show (string text, string? cls = null) {
            if (status == null)
                return;
            status.set_label (text);
            foreach (var c in new string[] {"busy", "bad"})
                status.remove_css_class (c);
            if (cls != null)
                status.add_css_class (cls);
        }

        public void soon () {
            show ("Saved · applying…", "busy");
            if (src != 0)
                GLib.Source.remove (src);
            src = Timeout.add (APPLY_MS, start);
        }

        bool start () {
            src = 0;
            if (running) {
                again = true;
                return GLib.Source.REMOVE;
            }
            running = true;
            Panel.background (() => {
                var r = run ({RICE (), "apply"}, 120);
                later (() => done (r));
            });
            return GLib.Source.REMOVE;
        }

        void done (Result r) {
            running = false;
            if (again) {
                again = false;
                start ();
                return;
            }
            if (applied != null)
                applied ();
            if (r.returncode != 0) {
                show (not_applied (r), "bad");
            } else {
                show ("Applied " + time_of_day (null, true));
            }
        }

        /* On the way out: a change still waiting for its apply (or saved while one
         * ran) gets a `rice apply` that outlives the window. */
        public void flush () {
            if (src != 0)
                GLib.Source.remove (src);
            if (src != 0 || again) {
                src = 0;
                again = false;
                Panel.sh ({RICE (), "apply"});
            }
        }
    }

    string not_applied (Result r) {
        return "Saved, but rice apply failed: %s. Run rice apply in a terminal to see why.".printf (gist (r));
    }

    public Applier applier;

    Applier the_applier () {
        if (applier == null)
            applier = new Applier ();
        return applier;
    }

    /* Why a change to rice.toml wasn't saved, for the status line: a rice.toml that
     * doesn't read says where ("Not saved: rice.toml, line 3: …. Fix it, then try
     * again."), one that can't be read or written says why. When rice.toml reads, the new value
     * is what TOML can't hold. */
    public string not_saved (GLib.Error e) {
        if (e is Toml.Error) {
            try {
                Toml.load (LEAD ());
                return "Not saved: rice.toml can't hold that value. Change it, then try again.";
            } catch (GLib.Error unread) {
            }
        }
        if (e is Toml.Error || (e is FileError && !(e is FileError.FAILED)))   // FAILED: Leadfile's own words
            return "Not saved: %s %s, then try again.".printf (Toml.said (e, "rice.toml", LEAD ()),
                                                               (e is FileError.NOENT) ? "Put it back" : "Fix it");
        return e.message.has_suffix (".") ? "Not saved: " + e.message
                                           : "Not saved: %s. Fix that, then try again.".printf (e.message);
    }

    /* Change one rice.toml value in place (section null = the top level), apply soon.
     * A section an older rice.toml doesn't have yet ([displays] …) is added. False when it
     * wasn't saved; the sidebar says why. */
    public bool save (string? section, string key, Json.Node value) {
        try {
            try {
                Leadfile.set_key (LEAD (), section, key, value);
            } catch (Leadfile.KeyError e) {
                var entries = new Json.Object ();
                entries.set_member (key, value.copy ());
                Leadfile.set_section (LEAD (), section ?? "", entries);
            }
        } catch (GLib.Error e) {
            the_applier ().show (not_saved (e), "bad");
            return false;
        }
        the_applier ().soon ();
        return true;
    }

    /* Change several values of one rice.toml section in place (comments stay), in one
     * write, then apply soon. Returns why it wasn't saved, or "" when it was. */
    public string save_keys (string? section, Json.Object entries) {
        try {
            try {
                Leadfile.set_keys (LEAD (), section, entries);
            } catch (Leadfile.KeyError e) {   // a section an older rice.toml doesn't have yet
                Leadfile.set_section (LEAD (), section ?? "", entries);
            }
        } catch (GLib.Error e) {
            return not_saved (e);
        }
        the_applier ().soon ();
        return "";
    }

    /* Rewrite a rice.toml section, whose tables are all in entries (its comments stay), apply soon.
     * Returns why it wasn't saved, or "" when it was. */
    public string save_section (string section, Json.Object entries) {
        try {
            Leadfile.set_section (LEAD (), section, entries, true);
        } catch (GLib.Error e) {
            return not_saved (e);
        }
        the_applier ().soon ();
        return "";
    }

    /* Refresh the visible page's Live view, if it has one (Appearance etc. don't). */
    public void live_refresh (bool force = false, int delay = 0) {
        if (Panel.live != null)
            Panel.live.refresh (force, false, delay);
    }

    /* `rice theme NAME` in the background; then the new colours here, on the page in view
     * by then (page_id when there's none), or the error. rice saves the theme before it
     * applies it, so when only the apply failed the theme is NAME all the same. */
    public void switch_theme (Window.Window win, string name, string page_id) {
        the_applier ().show ("Switching to %s…".printf (name), "busy");
        Panel.background (() => {
            var r = run ({RICE (), "theme", name}, 120);
            var now = "";
            try {
                now = text (lead (), "theme");
            } catch (GLib.Error e) {   // rice said so too
            }
            if (r.returncode != 0 && now != name) {
                later (() => applier.show ("Theme not switched: %s. Fix that, then try again.".printf (gist (r)), "bad"));
            } else {
                later (() => {
                    string at = win.stack.get_visible_child_name () ?? page_id;   // a copy: its page is rebuilt
                    win.restyle (at);
                });
                later (() => applier.show (r.returncode == 0 ? "Theme: %s".printf (name) : not_applied (r),
                                           r.returncode == 0 ? null : "bad"));
            }
        });
    }

    // ── words ──

    /* plural (1, "job") → "1 job", plural (3, "job") → "3 jobs". */
    public string plural (int64 n, string word) {
        return "%s %s%s".printf (n.to_string (), word, n != 1 ? "s" : "");
    }

    /* 12345 → "12 345". */
    public string thousands (int64 n) {
        var digits = (n < 0 ? -n : n).to_string ();
        var b = new StringBuilder (n < 0 ? "-" : "");
        for (var i = 0; i < digits.length; i++) {
            if (i > 0 && (digits.length - i) % 3 == 0)
                b.append_c (' ');
            b.append_c (digits[i]);
        }
        return b.str;
    }

    /* Classes without an Object base that the pages' worker threads use, registered
     * here on the UI thread before any thread starts: two threads registering two such
     * types at once can abort ("cannot register existing fundamental type"). */
    public Type[] thread_types () {
        return {typeof (Panel.Live.Fetched), typeof (Gpu.Card), typeof (Gpu.Detail), typeof (Gpu.Stats),
                typeof (Battery.State), typeof (Updates.Pkg), typeof (Updates.Data), typeof (Health.Jiffies),
                typeof (Health.Memory), typeof (Health.Temp), typeof (Health.Disk), typeof (Health.Group),
                typeof (Health.Procs), typeof (Health.Issue), typeof (Weather.Sun), typeof (Wifi.Link),
                typeof (Wifi.Network), typeof (Wifi.Vpn), typeof (Bluetooth.Adapter), typeof (Bluetooth.Device),
                typeof (Monitors.Output), typeof (Monitors.Setting), typeof (Brightness.Display),
                typeof (Brightness.Screen), typeof (Brightness.Held), typeof (Sysinfo.Account),
                typeof (Sysinfo.GpuInfo), typeof (Sysinfo.DiskInfo), typeof (Leadfile.Lock), typeof (Leadfile.Entry),
                typeof (Leadfile.KeyValues)};
    }

    /* Make sure the applier exists before the window hands it its label, and the
     * threads' types are known before any thread runs. */
    public void init () {
        thread_types ();
        the_applier ();
    }
}
