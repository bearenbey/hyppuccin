/* launch.vala — starting an app from its desktop entry, as hyppuccin does it: the app
 * drawer (desktop/menus.vala), Super + E's launcher (hypr/scripts/file-manager.vala) and Files
 * (files/open.vala) share it.
 *
 *   command (app, files)        the argv its Exec line starts, field codes filled in
 *                               (%f %F %u %U with files, %i %c %k), the rest dropped
 *   by_gio (app)                whether GIO starts it (gio launch: D-Bus starts it)
 *   is_terminal (app)           Terminal=true: it runs in a terminal
 *   in_kitty (argv, folder)     that argv in a new kitty window (in folder)
 *   detached (argv, folder)     started on its own (setsid -f): closing what started it
 *                               doesn't close it, and its output goes nowhere
 *
 * An app D-Bus starts (DBusActivatable, maybe with no Exec line) is started its own way,
 * by GIO: `gio launch FILE.desktop [FILES]`. */
namespace Launch {
    // Deprecated by the Desktop Entry spec: dropped wherever they are
    public const string[] DEPRECATED = {"%d", "%D", "%n", "%N", "%v", "%m"};

    /* Whether the app runs in a terminal (Terminal=true in its desktop file). */
    public bool is_terminal (AppInfo? app) {
        return app is DesktopAppInfo && ((DesktopAppInfo) app).get_boolean ("Terminal");
    }

    /* Whether GIO starts it (gio launch): D-Bus starts it (DBusActivatable), or it has no
     * Exec line. */
    public bool by_gio (DesktopAppInfo app) {
        return app.get_boolean ("DBusActivatable") || (app.get_string ("Exec") ?? "") == "";
    }

    /* The argv app's desktop entry starts for files (paths; none: just the app), field codes
     * filled in as the Desktop Entry spec says: %f the first file, %F every file, %u and %U
     * the same as URIs, %i "--icon ICON", %c the app's name, %k its desktop file, %% a %.
     * An argument that's only a file code goes when there are no files; one with more in it
     * keeps the rest (sh -c "app %f"). An app D-Bus starts: gio launch. An Exec line that
     * can't be read throws, as shell_parse_argv does. */
    public string[] command (DesktopAppInfo app, string[] files = {}) throws ShellError {
        if (by_gio (app)) {
            string[] gio = {"gio", "launch", app.get_filename () ?? (app.get_id () ?? "")};
            foreach (var f in files)
                gio += f;
            return gio;
        }
        string[] words;
        Shell.parse_argv (app.get_string ("Exec") ?? "", out words);
        string[] paths = {};
        string[] uris = {};
        foreach (var f in files) {
            paths += f;
            uris += File.new_for_path (f).get_uri ();
        }
        string[] argv = {};
        foreach (var w in words) {
            if (w == "%F" || w == "%U") {
                foreach (var f in (w == "%F" ? paths : uris))
                    argv += f;
                continue;
            }
            if (w == "%i") {
                var icon = app.get_string ("Icon");
                if (icon != null && icon != "") {
                    argv += "--icon";
                    argv += icon;
                }
                continue;
            }
            if (w in DEPRECATED)
                continue;
            var filled = fill (w, app, paths.length > 0 ? paths[0] : null, uris.length > 0 ? uris[0] : null);
            if (filled != null)
                argv += filled;
        }
        return argv;
    }

    /* One argument with its field codes filled in; null when it was only a file code, with
     * no file to give it (the argument goes). */
    string? fill (string word, DesktopAppInfo app, string? path, string? uri) {
        var b = new StringBuilder ();
        var had_file = false;
        for (var i = 0; i < word.length; i++) {
            if (word[i] != '%' || i + 1 >= word.length) {
                b.append_c (word[i]);
                continue;
            }
            var code = word[++i];
            switch (code) {
                case '%':
                    b.append_c ('%');
                    break;
                case 'f':
                case 'F':
                    had_file = true;
                    if (path != null)
                        b.append (path);
                    break;
                case 'u':
                case 'U':
                    had_file = true;
                    if (uri != null)
                        b.append (uri);
                    break;
                case 'c':
                    b.append (app.get_name () ?? "");
                    break;
                case 'k':
                    b.append (app.get_filename () ?? "");
                    break;
                default:   // %i inside a word, the deprecated ones: dropped
                    break;
            }
        }
        if (had_file && path == null && b.len == 0)
            return null;
        return b.str;
    }

    /* argv in a new kitty window, in folder (null: kitty's own choice). */
    public string[] in_kitty (string[] argv, string? folder = null) {
        string[] k = {"kitty"};
        if (folder != null) {
            k += "--directory";
            k += folder;
        }
        k += "-e";
        foreach (var a in argv)
            k += a;
        return k;
    }

    /* argv started on its own: in a session of its own (setsid -f forks it off, so it
     * never lingers as a zombie of a long-running caller, and closing the terminal that
     * started it doesn't close it), in folder (null: home), its output dropped. Throws
     * when it can't be started: the program isn't installed (looked for first, as setsid's
     * child would fail quietly), or setsid isn't. */
    public void detached (string[] argv, string? folder = null) throws SpawnError {
        if (argv.length == 0 || Environment.find_program_in_path (argv[0]) == null)
            throw new SpawnError.NOENT ("%s isn't installed", argv.length > 0 ? argv[0] : "the app");
        string[] run = {"setsid", "-f"};
        foreach (var a in argv)
            run += a;
        var home = Environment.get_variable ("HOME") ?? Environment.get_home_dir ();
        Process.spawn_sync (folder ?? home, run, null,
                            SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                            null);
    }
}
