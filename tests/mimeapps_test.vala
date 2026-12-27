/* Settings → Default apps' core (tools/mimeapps.vala), for ./test. Each check is a line,
 * "PASS name" or "FAIL name<TAB>detail".
 *
 *   mimeapps-test [TREE]    TREE: the project, given by ./test (not needed here)
 *
 * Everything happens in a folder of its own under TMPDIR: its own HOME and XDG folders,
 * stand-in apps (their programs: true), the MIME database linked in, and Hyprland as the
 * desktop. Your mimeapps.list is never read or written: the checks stop first if the
 * config folder isn't theirs. */
namespace MimeappsTest {
    using Mimeapps;

    int failed = 0;
    string tmp;
    string config;

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.puts ("PASS " + name + "\n");
        } else {
            stdout.puts ("FAIL " + name + "\t" + (detail ?? "").make_valid ().replace ("\n", "\\n").replace ("\t", "\\t") + "\n");
            failed++;
        }
        stdout.flush ();
    }

    void write (string path, string text) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            printerr ("%s: %s\n", path, e.message);
        }
    }

    string read (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return "";
        }
        return text;
    }

    void remove_tree (string path) {
        try {
            var dir = Dir.open (path);
            string? name;
            while ((name = dir.read_name ()) != null) {
                var p = Path.build_filename (path, name);
                if (FileUtils.test (p, FileTest.IS_DIR) && !FileUtils.test (p, FileTest.IS_SYMLINK))
                    remove_tree (p);
                else
                    FileUtils.unlink (p);
            }
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    }

    /* A stand-in app: its program is true, so GIO reads it. GIO finds the apps for a
     * type through each folder's mimeinfo.cache (update-desktop-database writes it), so
     * each app goes in its folder's too. */
    void app (string dir, string id, string name, string mime, string more = "") {
        write (Path.build_filename (dir, id + ".desktop"),
               "[Desktop Entry]\nType=Application\nName=%s\nExec=true %%f\n%s%s".printf (
                   name, mime != "" ? "MimeType=%s\n".printf (mime) : "", more));
        if (mime == "")
            return;
        var cache = new KeyFile ();
        var path = Path.build_filename (dir, "mimeinfo.cache");
        try {
            if (FileUtils.test (path, FileTest.EXISTS))
                cache.load_from_file (path, KeyFileFlags.NONE);
            foreach (var t in mime.split (";")) {
                if (t == "")
                    continue;
                var was = cache.has_group ("MIME Cache") && cache.has_key ("MIME Cache", t)
                    ? cache.get_value ("MIME Cache", t) : "";
                cache.set_value ("MIME Cache", t, was + id + ".desktop;");
            }
            cache.save_to_file (path);
        } catch (GLib.Error e) {
            printerr ("%s: %s\n", path, e.message);
        }
    }

    string[] names (AppInfo[] apps) {
        string[] n = {};
        foreach (var a in apps)
            n += a.get_display_name ();
        return n;
    }

    string id_of (AppInfo? a) {
        return a != null ? (a.get_id () ?? "") : "none";
    }

    AppInfo? find (AppInfo[] apps, string id) {
        foreach (var a in apps)
            if (a.get_id () == id)
                return a;
        return null;
    }

    /* A list's value, or "-" when it has no such line. */
    string line (string path, string group, string key) {
        var kf = new KeyFile ();
        try {
            kf.load_from_file (path, KeyFileFlags.NONE);
            return kf.has_group (group) && kf.has_key (group, key) ? kf.get_value (group, key) : "-";
        } catch (GLib.Error e) {
            return "-";
        }
    }

    void checks () {
        var list = LIST ();
        var desk = Path.build_filename (config, "hyprland-mimeapps.list");
        var images = kind ("images");
        var folders = kind ("folders");
        var text = kind ("text");
        var mail = kind ("mail");

        // every type is one the MIME database knows by that name (not an alias)
        var known = new GenericSet<string> (str_hash, str_equal);
        foreach (var t in read ("/usr/share/mime/types").split ("\n"))
            known.add (t);
        string[] unknown = {};
        foreach (var k in KINDS ())
            foreach (var t in k.types)
                if (!t.has_prefix ("x-scheme-handler/") && !known.contains (t))
                    unknown += t;
        check ("every kind's types are the MIME database's own names", unknown.length == 0, string.joinv (", ", unknown));
        string[] ids = {};
        foreach (var k in KINDS ())
            ids += k.id;
        check ("the kinds: browser, mail, folders, text, images, PDF, video, music",
               string.joinv (" ", ids) == "browser mail folders text images pdf video music", string.joinv (" ", ids));

        // a desktop's own list wins over mimeapps.list: Hidden opens PNGs before any choice
        var now = current (images);
        check ("before a choice: the desktop's own list says what opens images", id_of (now) == "hidden.desktop", id_of (now));
        var listed = names (apps (images));
        check ("images: the apps that open them, by name, hidden ones only when in use",
               string.joinv (", ", listed) == "Gallery, Hidden, Viewer, Zoom", string.joinv (", ", listed));
        check ("mail: no app opens it, so there's none to offer", apps (mail).length == 0 && current (mail) == null,
               "%d apps, current %s".printf (apps (mail).length, id_of (current (mail))));

        // choosing: the default for each type the app opens, and the desktop's own line goes
        var desk_before = read (desk);
        Change? was = null;
        try {
            was = choose (images, find (apps (images), "gallery.desktop"));
        } catch (GLib.Error e) {
            check ("choosing Gallery for images", false, e.message);
            return;
        }
        string[] want = {"image/png", "image/jpeg"};
        string[] got = {};
        foreach (var t in want)
            got += line (list, "Default Applications", t);
        check ("a choice: Gallery opens the image types it lists", string.joinv (" ", got) == "gallery.desktop gallery.desktop",
               string.joinv (" ", got));
        check ("a choice: no line for a type the app doesn't open (GIF)",
               line (list, "Default Applications", "image/gif") == "-", line (list, "Default Applications", "image/gif"));
        check ("a choice: the desktop's own default for those types goes, the rest of its list stays",
               line (desk, "Default Applications", "image/png") == "-"
               && line (desk, "Default Applications", "video/mp4") == "player.desktop" && "# kept" in read (desk),
               read (desk));
        check ("a choice: …and so does its default for a type the app doesn't open (GIF)",
               line (desk, "Default Applications", "image/gif") == "zoom.desktop", read (desk));
        check ("a choice: GIO now says Gallery opens images", id_of (current (images)) == "gallery.desktop",
               id_of (current (images)));

        // Undo: both lists as they were (mimeapps.list wasn't there: it goes again)
        try {
            put_back (was);
        } catch (GLib.Error e) {
            check ("Undo of the image choice", false, e.message);
        }
        check ("Undo: mimeapps.list, which wasn't there, goes again", !FileUtils.test (list, FileTest.EXISTS), read (list));
        check ("Undo: the desktop's own default is back, the rest as it was",
               line (desk, "Default Applications", "image/png") == "hidden.desktop"
               && line (desk, "Default Applications", "video/mp4") == "player.desktop" && "# kept" in read (desk),
               read (desk) + " / was: " + desk_before);

        // Undo puts back exactly the lines it changed, in a list that has more in it
        write (list, "# yours\n[Default Applications]\nimage/png=zoom.desktop\nvideo/mp4=player.desktop\n\n"
                     + "[Added Associations]\nimage/png=zoom.desktop;\n");
        try {
            was = choose (images, find (apps (images), "gallery.desktop"));
            var chosen = line (list, "Default Applications", "image/png");
            put_back (was);
            check ("Undo in a list with more in it: the kind's lines as they were, the rest untouched",
                   chosen == "gallery.desktop"
                   && line (list, "Default Applications", "image/png") == "zoom.desktop"
                   && line (list, "Default Applications", "image/jpeg") == "-"
                   && line (list, "Added Associations", "image/png") == "zoom.desktop;"
                   && line (list, "Added Associations", "image/jpeg") == "-"
                   && line (list, "Default Applications", "video/mp4") == "player.desktop",
                   "chosen %s, then: %s".printf (chosen, read (list)));
        } catch (GLib.Error e) {
            check ("Undo in a list with more in it", false, e.message);
        }

        // another program's line, written after a choice made the list: Undo leaves it there
        FileUtils.unlink (list);
        try {
            was = choose (images, find (apps (images), "gallery.desktop"));
            write (list, read (list) + "\n[Added Associations]\nx-other/kind=other.desktop;\n");
            put_back (was);
            check ("Undo in a list that wasn't there, and has another program's line now: that line stays",
                   line (list, "Added Associations", "x-other/kind") == "other.desktop;"
                   && line (list, "Default Applications", "image/png") == "-"
                   && line (list, "Added Associations", "image/png") == "-", read (list));
        } catch (GLib.Error e) {
            check ("Undo in a list that has another program's line", false, e.message);
        }

        kept_checks (images);

        // Files, Music and Videos open their kinds until another app is chosen. One chosen stays,
        // and Notes, which lists no type, gets every type of the kind once it's chosen
        var offered = apps (folders);
        check ("folders open in Files until another app is chosen, though kitty's launcher opens them too",
               find (offered, "hyppuccin-files.desktop") != null && find (offered, "kitty-open.desktop") == null
               && id_of (current (folders)) == "hyppuccin-files.desktop"
               && id_of (current (kind ("music"))) == "hyppuccin-music.desktop",
               "%s; current %s".printf (string.joinv (", ", names (offered)), id_of (current (folders))));
        try {
            choose (folders, find (offered, "hyppuccin-files.desktop"));
            check ("folders: choosing Files makes it what opens them (and Super + E's file manager; kitty isn't one)",
                   line (list, "Default Applications", "inode/directory") == "hyppuccin-files.desktop"
                   && id_of (current (folders)) == "hyppuccin-files.desktop" && on_super_e (current (folders))
                   && !on_super_e (new DesktopAppInfo ("kitty-open.desktop")),
                   "%s; current %s".printf (line (list, "Default Applications", "inode/directory"), id_of (current (folders))));
            check ("folders: Super + E opens another file manager too, one that says it is", on_super_e (new DesktopAppInfo ("manager.desktop"))
                   && !on_super_e (null));
            choose (text, find (apps (text), "hyppuccin-notes.desktop"));
            check ("text: Notes, which lists no type, gets every type of the kind",
                   line (list, "Default Applications", "text/plain") == "hyppuccin-notes.desktop"
                   && line (list, "Default Applications", "text/markdown") == "hyppuccin-notes.desktop",
                   read (list));
            var links = kind ("browser");
            check ("links: they stay with the browser that lists them, and Browser is offered",
                   id_of (current (links)) == "fox.desktop" && string.joinv (", ", names (apps (links))) == "Browser, Fox",
                   "%s; current %s".printf (string.joinv (", ", names (apps (links))), id_of (current (links))));
            choose (links, find (apps (links), "hyppuccin-browser.desktop"));
            check ("links: chosen, Browser opens them all", id_of (current (links)) == "hyppuccin-browser.desktop"
                   && line (list, "Default Applications", "x-scheme-handler/http") == "hyppuccin-browser.desktop"
                   && line (list, "Default Applications", "text/html") == "hyppuccin-browser.desktop", read (list));
            choose (text, find (apps (text), "editor.desktop"));
            check ("text: an editor that lists plain text opens Markdown too (a kind of text)",
                   line (list, "Default Applications", "text/plain") == "editor.desktop"
                   && line (list, "Default Applications", "text/markdown") == "editor.desktop",
                   read (list));
            var music = kind ("music");
            choose (music, find (apps (music), "hyppuccin-music.desktop"));
            string[] not_music = {};
            foreach (var t in music.types)
                if (line (list, "Default Applications", t) != "hyppuccin-music.desktop")
                    not_music += t;
            check ("music: Music, which lists no type, is offered, and gets every kind of song",
                   not_music.length == 0, string.joinv (", ", not_music));
            var video = kind ("video");
            var player = id_of (current (video));
            var to_videos = find (apps (video), "hyppuccin-videos.desktop");
            check ("video: Videos is offered beside the player in use, which stays until it's chosen",
                   to_videos != null && player == "player.desktop" && find (apps (video), player) != null,
                   "%s; current %s".printf (string.joinv (", ", names (apps (video))), player));
            var had = line (desk, "Default Applications", "video/mp4");
            var before = choose (video, to_videos);
            string[] not_videos = {};
            foreach (var t in video.types)
                if (line (list, "Default Applications", t) != "hyppuccin-videos.desktop")
                    not_videos += t;
            check ("video: choosing Videos makes it open every kind of video",
                   not_videos.length == 0 && id_of (current (video)) == "hyppuccin-videos.desktop",
                   "%s; current %s".printf (string.joinv (", ", not_videos), id_of (current (video))));
            put_back (before);
            var left = line (list, "Default Applications", "video/mp4");
            check ("video: …and Undo gives the player back", line (desk, "Default Applications", "video/mp4") == had
                   && left != "hyppuccin-videos.desktop", read (desk) + read (list));
        } catch (GLib.Error e) {
            check ("choosing Files, Notes, Music and Videos", false, e.message);
        }

        // the viewer: offered for images and PDFs, though GIO hides it (NoDisplay)
        var pdf = kind ("pdf");
        check ("images and PDFs: the viewer is offered, though it keeps out of the app drawer",
               find (apps (images), "hyppuccin-viewer.desktop") != null && find (apps (pdf), "hyppuccin-viewer.desktop") != null,
               "%s; %s".printf (string.joinv (", ", names (apps (images))), string.joinv (", ", names (apps (pdf)))));
        try {
            choose (images, find (apps (images), "hyppuccin-viewer.desktop"));
            string[] not_it = {};
            foreach (var t in VIEWER_TYPES)
                if (!(t in pdf.types) && line (list, "Default Applications", t) != "hyppuccin-viewer.desktop")
                    not_it += t;
            check ("images: choosing the viewer makes it open every kind of picture",
                   not_it.length == 0, string.joinv (", ", not_it));
        } catch (GLib.Error e) {
            check ("images: choosing the viewer makes it open every kind of picture", false, e.message);
        }
    }

    /* What choosing and Undo leave alone: comments, lines nobody here knows, a list that's
     * a link, and every list when one can't be written. */
    void kept_checks (Kind images) {
        var list = LIST ();
        var desk = Path.build_filename (config, "hyprland-mimeapps.list");
        var list_was = read (list);
        var desk_was = read (desk);
        var gallery = find (apps (images), "gallery.desktop");
        var mine = "# top\n\n[Default Applications]\n# my own\nimage/png=zoom.desktop\nx-odd/thing=b.desktop\nx/y[de]=q\n\n"
                   + "[Odd group]\nk=v\n# end\n";
        write (list, mine);
        try {
            var was = choose (images, gallery);
            var after = read (list);
            check ("a choice keeps the list's comments and the lines nobody here knows",
                   line (list, "Default Applications", "image/png") == "gallery.desktop" && "# top\n" in after
                   && "# my own\n" in after && "x/y[de]=q\n" in after && "[Odd group]\nk=v\n# end\n" in after, after);
            check ("…and GIO says the choice", id_of (current (images)) == "gallery.desktop", id_of (current (images)));
            put_back (was);
            check ("…Undo too: letter for letter", read (list) == mine, read (list));
        } catch (GLib.Error e) {
            check ("a choice keeps the list's comments", false, e.message);
        }

        var dots = Path.build_filename (tmp, "dots");
        var real = Path.build_filename (dots, "mimeapps.list");
        write (real, mine);
        FileUtils.unlink (list);
        FileUtils.symlink (real, list);
        try {
            var was = choose (images, gallery);
            var chosen = line (real, "Default Applications", "image/png");
            put_back (was);
            check ("a list that's a link stays one, and what it goes to is written",
                   FileUtils.test (list, FileTest.IS_SYMLINK) && chosen == "gallery.desktop"
                   && line (real, "Default Applications", "image/png") == "zoom.desktop", chosen + "; " + read (real));
        } catch (GLib.Error e) {
            check ("a list that's a link stays one", false, e.message);
        }

        if (Posix.getuid () != 0) {
            write (desk, "[Default Applications]\nimage/png=hidden.desktop\n");
            FileUtils.unlink (list);
            FileUtils.symlink (real, list);
            FileUtils.chmod (dots, 0555);
            string? why = null;
            try {
                choose (images, gallery);
            } catch (GLib.Error e) {
                why = e.message;
            }
            FileUtils.chmod (dots, 0755);
            check ("a list that can't be written: it says so, and the desktop's own default is still there",
                   why != null && line (desk, "Default Applications", "image/png") == "hidden.desktop",
                   (why ?? "chosen") + "; " + read (desk));
        }
        FileUtils.unlink (list);
        write (list, list_was);
        write (desk, desk_was);
    }

    // the types install.sh's hyppuccin-viewer.desktop lists
    const string[] VIEWER_TYPES = {"image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp", "image/tiff",
                                   "image/svg+xml", "image/avif", "image/heif", "image/jxl", "application/pdf"};

    int main (string[] args) {
        try {
            tmp = DirUtils.make_tmp ("mimeapps-test-XXXXXX");
        } catch (FileError e) {
            printerr ("mimeapps-test: %s\n", e.message);
            return 2;
        }
        config = Path.build_filename (tmp, "config");
        var share = Path.build_filename (tmp, "share");
        var data = Path.build_filename (tmp, "data");
        // a world of its own, before GIO reads anything (GLib keeps its first answer)
        Environment.set_variable ("HOME", Path.build_filename (tmp, "home"), true);
        Environment.set_variable ("XDG_CONFIG_HOME", config, true);
        Environment.set_variable ("XDG_CONFIG_DIRS", Path.build_filename (tmp, "empty"), true);
        Environment.set_variable ("XDG_DATA_HOME", data, true);
        Environment.set_variable ("XDG_DATA_DIRS", share, true);
        Environment.set_variable ("XDG_CURRENT_DESKTOP", "Hyprland", true);
        Environment.set_variable ("GIO_USE_VFS", "local", true);
        DirUtils.create_with_parents (share, 0755);
        FileUtils.symlink ("/usr/share/mime", Path.build_filename (share, "mime"));   // what's a kind of what
        var system = Path.build_filename (share, "applications");
        app (system, "gallery", "Gallery", "image/png;image/jpeg;");
        app (system, "zoom", "Zoom", "image/png;image/gif;");
        app (system, "hidden", "Hidden", "image/png;", "NoDisplay=true\n");
        app (system, "player", "Player", "video/mp4;");
        app (system, "editor", "Editor", "text/plain;");
        app (system, "manager", "Manager", "", "Categories=System;FileManager;\n");
        app (system, "kitty-open", "kitty URL Launcher", "inode/directory;", "NoDisplay=true\n");
        var own = Path.build_filename (data, "applications");   // as install.sh writes them
        app (own, "hyppuccin-files", "Files", "inode/directory;");
        app (own, "hyppuccin-notes", "Notes", "");
        app (own, "hyppuccin-browser", "Browser", "", "Categories=Network;WebBrowser;\n");
        app (system, "fox", "Fox", "x-scheme-handler/https;x-scheme-handler/http;text/html;");
        app (own, "hyppuccin-music", "Music", string.joinv (";", kind ("music").types) + ";");
        app (own, "hyppuccin-videos", "Videos", string.joinv (";", kind ("video").types) + ";");
        // the viewer lists its types, and keeps out of the app drawer, as install.sh writes it
        app (own, "hyppuccin-viewer", "Viewer", string.joinv (";", VIEWER_TYPES) + ";", "NoDisplay=true\n");
        write (Path.build_filename (config, "hyprland-mimeapps.list"),
               "# kept\n[Default Applications]\nimage/png=hidden.desktop\nvideo/mp4=player.desktop\nimage/gif=zoom.desktop\n");
        if (Environment.get_user_config_dir () != config) {
            check ("the checks' config folder is their own (never yours)", false, Environment.get_user_config_dir ());
            remove_tree (tmp);
            return 1;
        }
        checks ();
        remove_tree (tmp);
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
