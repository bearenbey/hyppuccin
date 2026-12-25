/* Super + E: your file manager, in your home folder (bin/file-manager).
 *
 * It opens the file manager you install: any app that calls itself one (FileManager in
 * its desktop file's Categories). With several, your default for folders wins (Settings →
 * Default apps, or `xdg-mime default NAME.desktop inode/directory`); with none, a
 * notification says how to get one. File managers that run in a terminal (yazi, ranger…)
 * open in kitty. To always run one command instead, set fileManager in hypr/hyprland.lua.
 * Starting an app is tools/launch.vala's job, which the app drawer and Files share. Files,
 * hyppuccin's own file manager (bin/files), opens here once it's your default for folders
 * (Settings → Default apps), never by itself: until then it opens from the app drawer. */
namespace FileManager {
    const string DOC = """
file-manager opens your file manager in your home folder (Super + E).

  file-manager           open it (with none installed, a notification says how to get one)
  file-manager --help    this text

Several installed: your default for folders wins (Settings → Default apps, or
xdg-mime default NAME.desktop inode/directory).
""";

    public string HOME () {
        return Environment.get_home_dir ();
    }

    /* The file manager to open, or null. The default app for folders counts when it's a
     * file manager or Files (kitty opens folders too, and isn't one); else the first file
     * manager installed. Files is never found by itself (tools/mimeapps.vala). */
    public AppInfo? pick () {
        var default_app = AppInfo.get_default_for_type ("inode/directory", false);
        if (default_app != null && Mimeapps.on_super_e (default_app))
            return default_app;
        var seen = new GenericSet<string> (str_hash, str_equal);
        var found = new GenericArray<AppInfo> ();
        var apps = new GenericArray<AppInfo> ();
        foreach (var app in AppInfo.get_recommended_for_type ("inode/directory"))
            apps.add (app);
        foreach (var app in AppInfo.get_all ())
            apps.add (app);
        foreach (var app in apps.data) {
            var id = app.get_id ();
            if (Mimeapps.is_file_manager (app) && app.should_show () && !seen.contains (id)) {
                seen.add (id);
                found.add (app);
            }
        }
        return found.length > 0 ? found[0] : null;
    }

    /* kitty's command for a file manager that runs in a terminal (at home), else null. */
    public string[]? terminal_command (AppInfo app) {
        if (!Launch.is_terminal (app))
            return null;
        string[] words;
        try {
            words = Launch.command ((DesktopAppInfo) app);
        } catch (ShellError e) {
            words = {app.get_executable ()};
        }
        return Launch.in_kitty (words, HOME ());
    }

    int main (string[] args) {
        if (args.length > 1 && (args[1] == "-h" || args[1] == "--help")) {
            stdout.puts (DOC.strip () + "\n");
            return 0;
        }
        if (args.length > 1) {   // a mistake in the arguments: exit 2 (DESIGN.md → Programs)
            stderr.printf ("file-manager: %s isn't %s it takes. See file-manager --help.\n", args[1],
                           args[1].has_prefix ("-") ? "an option" : "a command");
            return 2;
        }
        var app = pick ();
        if (app == null) {   // a problem: stderr and the exit status say it too (DESIGN.md → Programs)
            try {
                Process.spawn_sync (null, {"notify-send", "-a", "File manager", "-i", "system-file-manager",
                                           "No file manager chosen",
                                           "Choose Files in Settings → Default apps, and the File manager shortcut opens it."},
                                    null, SpawnFlags.SEARCH_PATH | SpawnFlags.CHILD_INHERITS_STDIN, null, null, null, null);
            } catch (SpawnError e) {
                stderr.printf ("file-manager: %s\n", e.message);
            }
            stderr.printf ("file-manager: no file manager chosen. Choose Files in Settings → Default apps, then try again.\n");
            return 1;
        }
        var cmd = terminal_command (app);
        if (cmd != null) {
            try {   // in a session of its own, as it outlives this
                Launch.detached (cmd, HOME ());
            } catch (SpawnError e) {
                stderr.printf ("file-manager: %s\n", e.message);
                return 1;
            }
            return 0;
        }
        var uris = new List<string> ();
        uris.append (File.new_for_path (HOME ()).get_uri ());
        try {
            app.launch_uris (uris, null);
        } catch (Error e) {
            stderr.printf ("file-manager: %s\n", e.message);
            return 1;
        }
        // Some open over D-Bus (DBusActivatable): send that call before this exits
        try {
            Bus.get_sync (BusType.SESSION).flush_sync ();
        } catch (Error e) {
        }
        return 0;
    }
}
