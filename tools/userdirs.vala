/* userdirs.vala — your music, videos and downloads folders: the desktop's own setting for
 * them (~/.config/user-dirs.dirs, which xdg-user-dirs keeps and every app can read). Music
 * and Videos open on theirs, Browser downloads into its own, Files lists them as places, and
 * Settings → Default apps chooses them. So do Browser's settings, for the downloads.
 *
 *   UserDirs.music ()            your music folder, else ~/Music
 *   UserDirs.videos ()           your videos folder, else ~/Videos
 *   UserDirs.downloads ()        your downloads folder as it is now, else ~/Downloads: another
 *                                program may have changed it
 *   UserDirs.folder (which)      the same, by UserDirectory.MUSIC, .VIDEOS or .DOWNLOAD
 *   UserDirs.choose (which, to)  make `to` the one (a full path). Throws, in words, when it
 *                                can't be, and then it's the one it was
 *
 * The home folder itself stands for "none chosen" there, and at login a folder that's gone
 * goes back to it: then it's ~/Music, ~/Videos or ~/Downloads again. */
namespace UserDirs {

    [CCode (cname = "g_reload_user_special_dirs_cache")]
    extern void reload ();

    string home () {
        return Environment.get_variable ("HOME") ?? Environment.get_home_dir ();
    }

    public string music () {
        return folder (UserDirectory.MUSIC);
    }

    public string videos () {
        return folder (UserDirectory.VIDEOS);
    }

    public string downloads () {
        reload ();
        return folder (UserDirectory.DOWNLOAD);
    }

    public string folder (UserDirectory which) {
        var xdg = Environment.get_user_special_dir (which);
        return xdg != null && xdg != "" && xdg != home () ? xdg : usual (which);
    }

    /* Where it is when none was chosen. */
    public string usual (UserDirectory which) {
        return Path.build_filename (home (), which == UserDirectory.MUSIC ? "Music" : which == UserDirectory.VIDEOS ? "Videos" : "Downloads");
    }

    const string UNREADABLE = "Apps can't read a folder with \", $, ` or \\ in its name. Rename it, or choose another.";

    public void choose (UserDirectory which, string to) throws GLib.Error {
        if (to == home ())
            throw new IOError.FAILED ("Your home folder can't be the one. Choose a folder in it.");
        foreach (var c in new string[] {"\"", "$", "`", "\\", "\n"})   // the shell reads that file too
            if (c in to)
                throw new IOError.FAILED (UNREADABLE);
        var before = Environment.get_user_special_dir (which) ?? home ();
        save (which, to);
        if (Environment.get_user_special_dir (which) == to)
            return;
        save (which, before);   // GLib doesn't read these back as they were written
        throw new IOError.FAILED (UNREADABLE);
    }

    /* Only its own line changes, where the file is (a link stays one): xdg-user-dirs-update
     * writes the whole file again, without your comments. It makes the file when there's none. */
    void save (UserDirectory which, string path) throws GLib.Error {
        var name = which == UserDirectory.MUSIC ? "MUSIC" : which == UserDirectory.VIDEOS ? "VIDEOS" : "DOWNLOAD";
        var file = Path.build_filename (Environment.get_user_config_dir (), "user-dirs.dirs");
        if (FileUtils.test (file, FileTest.EXISTS)) {
            string text;
            FileUtils.get_contents (file, out text);
            Leadfile.write_atomic (file, with_line (text, "XDG_" + name + "_DIR", path));
            reload ();
            return;
        }
        string said;
        int status;
        Process.spawn_sync (null, {"xdg-user-dirs-update", "--set", name, path},
                            null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL, null, null, out said, out status);
        if (!Process.if_exited (status) || Process.exit_status (status) != 0)
            throw new IOError.FAILED ("xdg-user-dirs-update couldn't save it%s", said.strip () != "" ? ": " + said.strip () : ".");
        reload ();
    }

    /* text with key's line (the last one, which counts) naming path; at the end when it has none. */
    string with_line (string text, string key, string path) {
        var mine = home ();
        var to = path == mine ? "$HOME/" : path.has_prefix (mine + "/") ? "$HOME" + path.substring (mine.length) : path;
        var line = "%s=\"%s\"".printf (key, to);
        var lines = text.split ("\n");
        for (var i = lines.length - 1; i >= 0; i--) {
            if (lines[i].chug ().has_prefix (key) && lines[i].chug ().substring (key.length).chug ().has_prefix ("=")) {
                lines[i] = line;
                return string.joinv ("\n", lines);
            }
        }
        return text + (text == "" || text.has_suffix ("\n") ? "" : "\n") + line + "\n";
    }
}
