/* The checks of Music's core (music/*.vala but the app), for ./test: the songs of a
 * folder in album order and the cache of their tags, the tags TagLib reads, a song's
 * cover, what Music remembers, one song playing on GStreamer (into a silent sink:
 * fakesink, so nothing is ever heard), and Music on the session bus as an MPRIS player,
 * read back as the bar reads it (playerctl). Each check is a line, "PASS name" or "FAIL
 * name<TAB>detail".
 *
 *   music-core-test     in a world of its own: its own HOME and XDG folders, songs it
 *                       writes (silent WAV files it tags with TagLib); the bus is the
 *                       one ./test gives it (tests/bus.conf), and without one the MPRIS
 *                       checks are left out */
namespace MusicCoreTest {
    int failed = 0;
    string tmp;
    string home;
    string music;

    // a 1 × 1 PNG: the cover a song carries
    const string PNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";

    [CCode (cname = "g_reload_user_special_dirs_cache")]
    extern void reload_user_dirs ();

    void second_name (string path, string name) {
        Posix.link (path, name);
    }

    /* Choosing the music and videos folders, as Settings does (UserDirs.choose): what the
     * file says after, and what can't be one. */
    void folders_chosen () {
        if (Environment.find_program_in_path ("xdg-user-dirs-update") == null) {
            stdout.printf ("# no xdg-user-dirs here: choosing the folders isn't checked\n");
            return;
        }
        var file = Path.build_filename (tmp, "config", "user-dirs.dirs");
        var films = Path.build_filename (home, "Films é, and 'more'");
        DirUtils.create_with_parents (films, 0755);
        string? why = null;
        try {
            UserDirs.choose (UserDirectory.VIDEOS, films);
        } catch (Error e) {
            why = e.message;
        }
        check ("a videos folder chosen is the one, whatever letters it has", why == null && UserDirs.videos () == films
               && "XDG_VIDEOS_DIR=\"$HOME/Films é, and 'more'\"" in read_file (file), (why ?? "") + read_file (file));
        check ("…and the music folder stays", UserDirs.music () == Path.build_filename (home, "Music"), UserDirs.music ());
        // your own lines stay, and so does a link
        var dots = Path.build_filename (tmp, "dots.dirs");
        write_file (dots, "# mine\nMY_OWN=\"x\"\nXDG_MUSIC_DIR=\"$HOME/Music\"\n  XDG_VIDEOS_DIR=\"$HOME/Old\"\n# end");
        FileUtils.remove (file);
        FileUtils.symlink (dots, file);
        why = null;
        try {
            UserDirs.choose (UserDirectory.VIDEOS, films);
        } catch (Error e) {
            why = e.message;
        }
        check ("choosing one changes its line alone, where the file is", why == null && UserDirs.videos () == films
               && FileUtils.test (file, FileTest.IS_SYMLINK)
               && read_file (dots) == "# mine\nMY_OWN=\"x\"\nXDG_MUSIC_DIR=\"$HOME/Music\"\nXDG_VIDEOS_DIR=\"$HOME/Films é, and 'more'\"\n# end",
               (why ?? "") + read_file (dots));
        FileUtils.remove (file);
        write_file (file, read_file (dots) + "\n");
        reload_user_dirs ();
        foreach (var bad in new string[] {home, Path.build_filename (home, "a \"best\" one"), Path.build_filename (home, "$5")}) {
            why = null;
            try {
                UserDirs.choose (UserDirectory.VIDEOS, bad);
            } catch (Error e) {
                why = e.message;
            }
            check ("%s can't be it: it says so, and nothing changes".printf (bad == home ? "home itself" : Path.get_basename (bad)),
                   why != null && UserDirs.videos () == films, "%s, %s".printf (why ?? "taken", UserDirs.videos ()));
        }
        // xdg-user-dirs-update failing, by a stand-in: with its reason, and without a word (it's asked when there's no file)
        var kept = read_file (file);
        FileUtils.remove (file);
        reload_user_dirs ();
        var path = Environment.get_variable ("PATH");
        var stand = Path.build_filename (tmp, "no-room");
        DirUtils.create_with_parents (stand, 0755);
        Environment.set_variable ("PATH", stand + ":" + path, true);
        string[] said = {};
        foreach (var script in new string[] {"echo no room >&2; exit 1", "exit 1"}) {
            try {
                FileUtils.set_contents (Path.build_filename (stand, "xdg-user-dirs-update"), "#!/bin/sh\n" + script + "\n");
                FileUtils.chmod (Path.build_filename (stand, "xdg-user-dirs-update"), 0755);
                UserDirs.choose (UserDirectory.VIDEOS, home + "/Other");
                said += "taken";
            } catch (Error e) {
                said += e.message;
            }
        }
        Environment.set_variable ("PATH", path, true);
        check ("a folder that couldn't be saved says so, with the reason when there is one", said.length == 2
               && said[0] == "xdg-user-dirs-update couldn't save it: no room" && said[1] == "xdg-user-dirs-update couldn't save it."
               && UserDirs.videos () == Path.build_filename (home, "Videos"), string.joinv (" / ", said));
        write_file (file, kept);
        reload_user_dirs ();
        // at login, xdg-user-dirs drops a folder that's gone (a drive that isn't there)
        DirUtils.remove (films);
        try {
            Process.spawn_sync (home, {"xdg-user-dirs-update"}, null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL
                                | SpawnFlags.STDERR_TO_DEV_NULL, null);
        } catch (Error e) {
            check ("xdg-user-dirs-update runs", false, e.message);
        }
        reload_user_dirs ();
        check ("one that's gone at login is ~/Videos again", UserDirs.videos () == Path.build_filename (home, "Videos"),
               UserDirs.videos ());
        FileUtils.remove (file);
        FileUtils.remove (Path.build_filename (tmp, "config", "user-dirs.locale"));
        reload_user_dirs ();
    }

    delegate bool Done ();

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.printf ("PASS %s\n", name);
        } else {
            stdout.printf ("FAIL %s\t%s\n", name.make_valid ().replace ("\n", " "), (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
            failed++;
        }
        stdout.flush ();
    }

    bool wait_for (Done done, double seconds = 4) {
        var end = get_monotonic_time () + (int64) (seconds * TimeSpan.SECOND);
        while (!done ()) {
            if (get_monotonic_time () > end)
                return false;
            MainContext.default ().iteration (false);
            Thread.usleep (2000);
        }
        return true;
    }

    /* A while, the main loop turning. */
    void pause_for (int ms) {
        var end = get_monotonic_time () + ms * 1000;
        wait_for (() => get_monotonic_time () > end, ms / 1000.0 + 1);
    }

    void write_file (string path, string text) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            check ("writes " + path, false, e.message);
        }
    }

    string read_file (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text;
        } catch (FileError e) {
            return "";
        }
    }

    uint8[] read_bytes (string uri) {
        try {
            uint8[] data;
            FileUtils.get_data (File.new_for_uri (uri).get_path () ?? "", out data);
            return data;
        } catch (FileError e) {
            return {};
        }
    }

    void le (uint8[] b, int at, uint v, int bytes) {
        for (var i = 0; i < bytes; i++)
            b[at + i] = (uint8) ((v >> (8 * i)) & 0xff);
    }

    /* A WAV file of silence, seconds long (8 kHz, mono, 16 bits). */
    string wav (string path, double seconds) {
        var n = (int) (seconds * 8000);
        var size = n * 2;
        var b = new uint8[44 + size];
        Memory.copy (b, "RIFF", 4);
        le (b, 4, 36 + size, 4);
        Memory.copy ((uint8*) b + 8, "WAVEfmt ", 8);
        le (b, 16, 16, 4);
        le (b, 20, 1, 2);       // PCM
        le (b, 22, 1, 2);       // mono
        le (b, 24, 8000, 4);
        le (b, 28, 16000, 4);
        le (b, 32, 2, 2);
        le (b, 34, 16, 2);
        Memory.copy ((uint8*) b + 36, "data", 4);
        le (b, 40, size, 4);
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_data (path, b);
        } catch (FileError e) {
            check ("writes " + path, false, e.message);
        }
        return path;
    }

    /* Tags written with TagLib: pairs of a tag's name (TITLE, ARTIST, ALBUM, ALBUMARTIST,
     * TRACKNUMBER, DISCNUMBER) and its value. */
    void tag (string path, string[] pairs) {
        var f = TagLib.file_new (path);
        if (f == null || !TagLib.file_is_valid (f)) {
            check ("TagLib opens " + Path.get_basename (path), false);
            return;
        }
        for (var i = 0; i + 1 < pairs.length; i += 2)
            TagLib.property_set (f, pairs[i], pairs[i + 1]);
        if (!TagLib.file_save (f))
            check ("TagLib saves " + Path.get_basename (path), false);
        TagLib.file_free (f);
    }

    /* A picture put in the song's file, as a front cover, or as kind, after those it has. */
    void tag_picture (string path, uint8[] data, string mime, string kind = "Front Cover", bool more = false) {
        var f = TagLib.file_new (path);
        var attrs = new TagLib.Attribute[4];
        attrs[0].key = (char*) "data";
        attrs[0].value.type = 9;   // TagLib_Variant_ByteVector
        attrs[0].value.size = data.length;
        attrs[0].value.text = (char*) data;
        attrs[1].key = (char*) "mimeType";
        attrs[1].value.type = 7;   // TagLib_Variant_String
        attrs[1].value.text = (char*) mime;
        attrs[2].key = (char*) "description";
        attrs[2].value.type = 7;
        attrs[2].value.text = (char*) "";
        attrs[3].key = (char*) "pictureType";
        attrs[3].value.type = 7;
        attrs[3].value.text = (char*) kind;
        void*[] list = {&attrs[0], &attrs[1], &attrs[2], &attrs[3], null};
        var ok = (more ? TagLib.complex_property_set_append (f, "PICTURE", (void**) list)
                       : TagLib.complex_property_set (f, "PICTURE", (void**) list)) && TagLib.file_save (f);
        TagLib.file_free (f);
        check ("a picture is put in a song's file (the checks' own TagLib writing)", ok);
    }

    string titles (Library.Song[] songs) {
        string[] t = {};
        foreach (var s in songs)
            t += s.title;
        return string.joinv (", ", t);
    }

    // ── By artist and by album ──

    string names_of_albums (Library.Groups g, int[] which) {
        string[] t = {};
        foreach (var a in which)
            t += "%s (%s)".printf (g.albums[a].name, g.albums[a].artist);
        return string.joinv (", ", t);
    }

    void groups () {
        var root = Path.build_filename (tmp, "grouped");
        tag (wav (Path.build_filename (root, "Abba", "Gold", "2.wav"), 0.2),
             {"TITLE", "Two", "ARTIST", "Abba", "ALBUM", "Gold", "TRACKNUMBER", "2"});
        tag (wav (Path.build_filename (root, "Abba", "Gold", "1.wav"), 0.2),
             {"TITLE", "One", "ARTIST", "Abba", "ALBUM", "Gold", "TRACKNUMBER", "1"});
        tag (wav (Path.build_filename (root, "Abba", "Arrival", "d.wav"), 0.2),
             {"TITLE", "Dancing", "ARTIST", "ABBA", "ALBUM", "Arrival"});
        tag (wav (Path.build_filename (root, "Comp", "x.wav"), 0.2),
             {"TITLE", "Ex", "ARTIST", "X", "ALBUMARTIST", "Various", "ALBUM", "Hits"});
        tag (wav (Path.build_filename (root, "Comp", "y.wav"), 0.2),
             {"TITLE", "Why", "ARTIST", "Y", "ALBUMARTIST", "Various", "ALBUM", "Hits"});
        tag (wav (Path.build_filename (root, "Zed", "Gold", "z.wav"), 0.2), {"TITLE", "Zee", "ARTIST", "Zed", "ALBUM", "Gold"});
        tag (wav (Path.build_filename (root, "Zed", "Singles", "b.wav"), 0.2), {"TITLE", "Bee", "ARTIST", "Zed"});
        wav (Path.build_filename (root, "loose", "untagged.wav"), 0.2);
        wav (Path.build_filename (root, "root.wav"), 0.2);
        var songs = Library.scan (root, true);
        var g = new Library.Groups (songs, root);

        string[] artists = {};
        foreach (var a in g.artists)
            artists += "%s %d".printf (a.name, a.songs);
        check ("artists: A to Z, a compilation under its album artist, the ones with no tag last",
               string.joinv (", ", artists) == "Abba 3, Various 2, Zed 2, Unknown artist 2", string.joinv (", ", artists));
        var all = new int[g.albums.length];
        for (var i = 0; i < all.length; i++)
            all[i] = i;
        check ("albums: A to Z, then by artist; with no tag, the folder's name; none of its own last",
               names_of_albums (g, all) == "Arrival (Abba), Gold (Abba), Gold (Zed), Hits (Various), loose (Unknown artist), "
                                           + "Singles (Zed), Unknown album (Unknown artist)", names_of_albums (g, all));
        check ("an artist's albums, A to Z", names_of_albums (g, g.artists[0].albums) == "Arrival (Abba), Gold (Abba)"
                                              && names_of_albums (g, g.artists[2].albums) == "Gold (Zed), Singles (Zed)",
               names_of_albums (g, g.artists[0].albums) + " | " + names_of_albums (g, g.artists[2].albums));
        check ("an artist named alike, case aside, is one, named as most of its songs name it",
               g.artists[0].name == "Abba" && g.artists[0].albums.length == 2);
        string[] gold = {};
        foreach (var i in g.albums[1].songs)
            gold += songs[i].title;
        check ("an album's songs in its order: by track", string.joinv (", ", gold) == "One, Two", string.joinv (", ", gold));
        var two = -1, bee = -1;
        for (var i = 0; i < songs.length; i++) {
            if (songs[i].title == "Two")
                two = i;
            if (songs[i].title == "Bee")
                bee = i;
        }
        check ("a song's album and artist", g.album_of (two) == 1 && g.artist_of (two) == 0 && g.album_of (bee) == 5
                                            && g.artist_of (bee) == 2 && g.album_of (-1) == -1 && g.artist_of (99) == -1,
               "%d %d %d %d".printf (g.album_of (two), g.artist_of (two), g.album_of (bee), g.artist_of (bee)));
        check ("finding an album: every word, in its name or its artist, case aside",
               g.albums[2].matches ("gold ZED") && !g.albums[1].matches ("gold zed") && g.albums[3].matches ("vari"));
        check ("finding an artist: every word of its name", g.artists[0].matches ("AB") && !g.artists[0].matches ("ab zed"));
        var none = new Library.Groups ({}, root);
        check ("no songs: no artists, no albums", none.artists.length == 0 && none.albums.length == 0);
    }

    // ── Playlists ──

    void playlists () {
        var root = Path.build_filename (tmp, "listed");
        var one = song_at (root, "Abba/Gold/one.wav", {"TITLE", "One", "ARTIST", "Abba", "ALBUM", "Gold"}, 2.4);
        var two = song_at (root, "Zed/two.wav", {"TITLE", "Two"}, 0.2);
        var folder = Library.Playlist.folder (root);
        check ("playlists live in the music folder's Playlists folder", folder == Path.build_filename (root, "Playlists"));
        check ("no playlists yet: none, and no folder made for them",
               Library.Playlist.read_all (folder).length == 0 && !FileUtils.test (folder, FileTest.EXISTS));
        check ("a free name: New playlist", Library.Playlist.free_name (folder) == "New playlist");
        Library.Playlist trip;
        try {
            trip = Library.Playlist.make (folder, "Road trip");
        } catch (Error e) {
            check ("a playlist is made", false, e.message);
            return;
        }
        check ("a playlist is made: an .m3u8 file, empty", read_file (trip.path) == "#EXTM3U\n"
               && trip.path == Path.build_filename (folder, "Road trip.m3u8") && trip.name == "Road trip", trip.path);
        var taken = "";
        try {
            Library.Playlist.make (folder, "Road trip");
        } catch (Error e) {
            taken = (e is IOError.EXISTS) ? e.message : "";
        }
        check ("a name that's taken isn't made again, and says so", taken == "there's a playlist called Road trip already. Pick another name", taken);
        check ("a name can't be empty, hold a / or start with a dot",
               Library.Playlist.fault (" ") != "" && Library.Playlist.fault ("a/b") == "a name can't have a / in it"
               && Library.Playlist.fault (".x") == "a name can't start with a dot" && Library.Playlist.fault ("Fine, yes") == "");
        var gone = Path.build_filename (root, "Gone", "gone.wav");
        var songs = Library.scan (root, true);
        var known = new HashTable<string, Library.Song> (str_hash, str_equal);
        foreach (var s in songs)
            known[s.path] = s;
        trip.insert (0, {two, one, gone, one});
        try {
            trip.save (known);
        } catch (Error e) {
            check ("a playlist is saved", false, e.message);
        }
        var text = read_file (trip.path);
        check ("saved as players write it: #EXTINF (length, -1 when unknown; artist - title), then the path from the Playlists folder",
               text == "#EXTM3U\n#EXTINF:-1,Two\n../Zed/two.wav\n#EXTINF:2,Abba - One\n../Abba/Gold/one.wav\n"
                       + "../Gone/gone.wav\n#EXTINF:2,Abba - One\n../Abba/Gold/one.wav\n", text);
        var back = Library.Playlist.read (trip.path);
        check ("…read back: its songs in order, one that's gone kept in its place, a song twice twice",
               back != null && string.joinv ("|", back.songs) == string.joinv ("|", new string[] {two, one, gone, one}),
               back == null ? "null" : string.joinv ("|", back.songs));

        // a playlist another player wrote
        var theirs = Path.build_filename (folder, "theirs.m3u");
        write_file (theirs, "\xef\xbb\xbf#EXTM3U\r\n#EXTINF:1,Who - What\r\n../Zed/two.wav\r\n\r\n# a note\r\n"
                            + File.new_for_path (one).get_uri () + "\r\n" + one + "\r\nhttp://radio.example/stream\r\n");
        var them = Library.Playlist.read (theirs);
        check ("another player's: a byte order mark, CRLF, comments, a path, a file:// URI and a stream",
               them != null && string.joinv ("|", them.songs) == string.joinv ("|", new string[] {two, one, one,
                                                                                                "http://radio.example/stream"}),
               them == null ? "null" : string.joinv ("|", them.songs));
        try {
            them.save (null);
        } catch (Error e) {
        }
        check ("…saved again, every line as it was", read_file (theirs) == "#EXTM3U\r\n#EXTINF:1,Who - What\r\n../Zed/two.wav\r\n# a note\r\n"
                                                      + File.new_for_path (one).get_uri () + "\r\n" + one + "\r\nhttp://radio.example/stream\r\n",
               read_file (theirs));

        // what another player wrote between the songs
        var noted = Path.build_filename (folder, "noted.m3u8");
        write_file (noted, "#EXTM3U url-tvg=\"x\"\n#PLAYLIST:Drive\n# side one\n#EXTINF:9,Their words\n../Zed/two.wav\n"
                           + "#EXTINF:-1,Radio Paradise\n#EXTVLCOPT:network-caching=1000\nhttp://radio.example/stream\n"
                           + "#EXTINF:33,Long gone\n../Gone/gone.wav\n# the end\n");
        var kept = Library.Playlist.read (noted);
        kept.insert (0, {one});
        kept.insert (4, {two});
        try {
            kept.save (known);
        } catch (Error e) {
        }
        check ("…its own lines stay with their songs: a stream's name, a song's that's gone, comments; a song here is named anew",
               read_file (noted) == "#EXTM3U url-tvg=\"x\"\n#PLAYLIST:Drive\n#EXTINF:2,Abba - One\n../Abba/Gold/one.wav\n# side one\n"
                                    + "#EXTINF:-1,Two\n../Zed/two.wav\n#EXTINF:-1,Radio Paradise\n#EXTVLCOPT:network-caching=1000\n"
                                    + "http://radio.example/stream\n#EXTINF:33,Long gone\n../Gone/gone.wav\n#EXTINF:-1,Two\n../Zed/two.wav\n"
                                    + "# the end\n", read_file (noted));
        var kept_at = Path.build_filename (tmp, "elsewhere.m3u8");
        var link = Path.build_filename (tmp, "linked.m3u8");
        var linked_ok = false;
        try {
            FileUtils.set_contents (kept_at, "#EXTM3U\nold.mp3\n");
            FileUtils.symlink (kept_at, link);
            var linked = Library.Playlist.read (link);
            linked.take ({0});
            linked.insert (0, {"http://radio.example/x"});
            linked.save (null);
            string there;
            FileUtils.get_contents (kept_at, out there);
            linked_ok = FileUtils.test (link, FileTest.IS_SYMLINK) && there == "#EXTM3U\nhttp://radio.example/x\n";
        } catch (Error e) {
        }
        check ("a playlist that's a link stays one, and what it goes to is written", linked_ok);
        FileUtils.remove (noted);
        string[] odd = {Path.build_filename (folder, "#1 hit.wav"), Path.build_filename (folder, " spaced.wav"),
                        Path.build_filename (root, "two\nlines.wav"), Path.build_filename (root, "Beyonc\xe9.wav")};
        kept.take ({0, 1, 2, 3, 4});
        kept.insert (0, odd);
        try {
            kept.save (null);
        } catch (Error e) {
        }
        back = Library.Playlist.read (noted);
        check ("a song whose name starts with # or a space, holds a line break or isn't UTF-8 is read back as it was",
               back != null && string.joinv ("|", back.songs) == string.joinv ("|", odd), read_file (noted));
        FileUtils.remove (noted);

        // whose lines are whose
        write_file (noted, "#EXTM3U\n# first\n#EXTVLCOPT:start-time=30\n../Zed/two.wav\n# second\n../Zed/two.wav\n"
                           + "file://nas/x.mp3\n#EXTM3U again\n../Gone/gone.wav\n");
        kept = Library.Playlist.read (noted);
        var before = kept.text;
        kept.take ({0});
        var wrote = "";
        try {
            kept.save (null);
            wrote = read_file (noted);
            kept.write (before);
        } catch (Error e) {
        }
        check ("a song taken out takes its own lines along: comments stay, and so do the lines of the same song further on",
               wrote == "#EXTM3U\n# first\n# second\n../Zed/two.wav\nfile://nas/x.mp3\n#EXTM3U again\n../Gone/gone.wav\n"
               && read_file (noted) == before, wrote);
        var lines = Path.build_filename (root, "two\nlines.wav");
        var broken = new Library.Song (lines);
        broken.title = Library.stem (lines);
        var them_all = new HashTable<string, Library.Song> (str_hash, str_equal);
        them_all[lines] = broken;
        kept.take ({0, 1, 2, 3});
        kept.insert (0, {lines});
        try {
            kept.save (them_all);
        } catch (Error e) {
        }
        back = Library.Playlist.read (noted);
        check ("an untagged song with a line break in its name makes one entry", back.songs.length == 1 && back.songs[0] == lines, read_file (noted));
        try {
            FileUtils.set_data (noted, {'#', 'a', '\n', 'b', '\n', 0, 'c', '\n'});
        } catch (FileError e) {
        }
        check ("a file with a NUL in it isn't taken for a playlist: the rest would be lost", Library.Playlist.read (noted) == null);
        write_file (noted, "#EXTM3U\n../Zed/two.wav\n");
        var second = Path.build_filename (tmp, "second name.m3u8");
        second_name (noted, second);
        kept = Library.Playlist.read (noted);
        kept.insert (1, {gone});
        var why = "";
        try {
            kept.save (null);
            FileUtils.chmod (noted, 0444);
            kept.save (null);
        } catch (Error e) {
            why = e.message;
        }
        check ("a playlist with a second name keeps it, and a read-only one stays as it is", read_file (second) == read_file (noted)
               && read_file (noted).has_suffix ("../Gone/gone.wav\n") && (why == "it's read-only" || Posix.getuid () == 0), why + read_file (second));
        FileUtils.remove (second);
        FileUtils.remove (noted);
        var latin = Path.build_filename (folder, "caf\xe9.m3u8");
        write_file (latin, "#EXTM3U\n");
        var cafe = Library.Playlist.read (latin);
        check ("a playlist whose name isn't UTF-8 has one that can be shown", cafe.name == "caf\xef\xbf\xbd", cafe.name);
        try {
            cafe.rename ("caf\xc3\xa9");
        } catch (Error e) {
        }
        check ("…and is renamed, its kind kept", cafe.path == Path.build_filename (folder, "caf\xc3\xa9.m3u8")
               && FileUtils.test (cafe.path, FileTest.EXISTS), cafe.path.make_valid ());
        FileUtils.remove (latin);
        FileUtils.remove (cafe.path);
        write_file (Path.build_filename (folder, ".hidden.m3u8"), "#EXTM3U\n");
        write_file (Path.build_filename (folder, "cut.m3u8\xe9"), "#EXTM3U\n");   // a name that stops in the middle of a letter
        write_file (Path.build_filename (folder, "notes.txt"), "not a playlist\n");
        DirUtils.create_with_parents (Path.build_filename (folder, "A folder.m3u8"), 0755);
        try {
            Library.Playlist.make (folder, "after");
        } catch (Error e) {
        }
        string[] names = {};
        foreach (var p in Library.Playlist.read_all (folder))
            names += p.name;
        check ("every playlist there, A to Z, case aside; hidden ones, folders and other files aren't",
               string.joinv (", ", names) == "after, Road trip, theirs", string.joinv (", ", names));
        check ("a free name, when New playlist is taken: New playlist 2", make_named (folder, "New playlist")
               && Library.Playlist.free_name (folder) == "New playlist 2");
        try {
            them.rename ("Mine");
        } catch (Error e) {
            check ("a playlist is renamed", false, e.message);
        }
        check ("renamed: its file too, its kind (.m3u) kept", them.name == "Mine" && them.path.has_suffix ("/Mine.m3u")
               && FileUtils.test (them.path, FileTest.EXISTS) && !FileUtils.test (theirs, FileTest.EXISTS), them.path);
        var refused = "";
        try {
            them.rename ("road TRIP");
        } catch (Error e) {
            refused = e.message;
        }
        check ("…not to a name that's taken (case aside, as the list sorts them)",
               refused == "" ? false : FileUtils.test (them.path, FileTest.EXISTS), refused);
        try {
            trip.rename ("ROAD TRIP");
        } catch (Error e) {
            check ("only its case changed: renamed", false, e.message);
        }
        check ("only its case changed: renamed", trip.name == "ROAD TRIP" && FileUtils.test (trip.path, FileTest.EXISTS), trip.path);
    }

    bool make_named (string folder, string name) {
        try {
            Library.Playlist.make (folder, name);
            return true;
        } catch (Error e) {
            return false;
        }
    }

    string song_at (string root, string rel, string[] tags, double seconds) {
        var path = Path.build_filename (root, rel);
        tag (wav (path, seconds), tags);
        return path;
    }

    /* Names in an old encoding (Latin-1), and tags with breaks in them. */
    void odd_names () {
        var root = Path.build_filename (tmp, "odd");
        var path = wav (Path.build_filename (root, "Beyonc\xe9", "d\xe9j\xe0 vu\xe9.wav"), 0.2);
        song_at (root, "tabs/one.wav", {"TITLE", "One", "ALBUMARTIST", "Va\tri\nous"}, 0.2);
        var songs = Library.scan (root, true);
        Library.Song? s = null, tabs = null;
        foreach (var x in songs) {
            if (x.path == path)
                s = x;
            else
                tabs = x;
        }
        check ("a song whose name isn't UTF-8 is there, with a title that can be shown",
               songs.length == 2 && s != null && s.title == "d\xef\xbf\xbdj\xef\xbf\xbd vu\xef\xbf\xbd" && s.matches ("VU"),
               s == null ? "none" : s.title.make_valid ());
        var g = new Library.Groups (songs, root);
        var album = s == null ? -1 : g.album_of (path == songs[0].path ? 0 : 1);
        check ("…and its folder's name, as its album", album >= 0 && g.albums[album].name == "Beyonc\xef\xbf\xbd",
               album < 0 ? "none" : g.albums[album].name.make_valid ());
        check ("an album artist is one line, as every tag", tabs != null && tabs.album_artist == "Va ri ous",
               tabs == null ? "none" : tabs.album_artist);
        var cache = read_file (Library.cache_file ());
        check ("…so the cache holds its song", (Path.build_filename (root, "tabs", "one.wav") + "\t") in cache
               && "\tVa ri ous\t" in cache, cache.make_valid ());
        // a cache an earlier version wrote, the title in it as the file's name had it
        write_file (Library.cache_file (), "music-library 1\n%s\t%lld\t%lld\tvu\xe9\t\t\t\t0\t0\t0\n".printf (path, s.mtime, s.size));
        var again = Library.scan (Path.get_dirname (path), false);
        check ("…and one kept from before is made so too", again.length == 1 && again[0].title == "vu\xef\xbf\xbd",
               again.length == 1 ? again[0].title.make_valid () : "none");
    }

    // ── The library ──

    void library () {
        var abba = Path.build_filename (music, "Abba", "Gold");
        tag (wav (Path.build_filename (abba, "two.wav"), 0.2), {"TITLE", "Two", "ARTIST", "Abba", "ALBUM", "Gold",
                                                              "TRACKNUMBER", "2", "DISCNUMBER", "1/2"});
        tag (wav (Path.build_filename (abba, "ten.wav"), 0.2), {"TITLE", "Ten", "ARTIST", "Abba", "ALBUM", "Gold",
                                                              "TRACKNUMBER", "10", "DISCNUMBER", "1/2"});
        tag (wav (Path.build_filename (abba, "second.wav"), 0.2), {"TITLE", "Second disc", "ARTIST", "Abba",
                                                                 "ALBUM", "Gold", "TRACKNUMBER", "1", "DISCNUMBER", "2/2"});
        var comp = Path.build_filename (music, "Comp");
        tag (wav (Path.build_filename (comp, "x.wav"), 0.2), {"TITLE", "Ex", "ARTIST", "X", "ALBUMARTIST", "Various",
                                                            "ALBUM", "Hits", "TRACKNUMBER", "1"});
        tag (wav (Path.build_filename (comp, "a.wav"), 0.2), {"TITLE", "Ay hit", "ARTIST", "A", "ALBUMARTIST", "Various",
                                                            "ALBUM", "Hits", "TRACKNUMBER", "2"});
        var zed = Path.build_filename (music, "Zed", "Album B");
        tag (wav (Path.build_filename (zed, "02 b.wav"), 0.2), {"TITLE", "Bee", "ARTIST", "Zed", "ALBUM", "Album B",
                                                              "TRACKNUMBER", "2"});
        tag (wav (Path.build_filename (zed, "01 a.wav"), 2.4), {"TITLE", "Ay", "ARTIST", "Zed", "ALBUM", "Album B",
                                                              "TRACKNUMBER", "1"});
        wav (Path.build_filename (music, "loose", "song 10.wav"), 0.2);
        wav (Path.build_filename (music, "loose", "song 2.wav"), 0.2);
        wav (Path.build_filename (music, ".hidden", "h.wav"), 0.2);
        wav (Path.build_filename (zed, ".secret.wav"), 0.2);
        write_file (Path.build_filename (music, "notes.txt"), "not a song\n");
        write_file (Path.build_filename (music, "list.m3u"), "loose/song 2.wav\n");
        write_file (Path.build_filename (zed, "cover.jpg"), "not really a jpeg\n");

        var songs = Library.scan (music, true);
        var want = "Two, Ten, Second disc, song 2, song 10, Ex, Ay hit, Ay, Bee";
        check ("a folder's songs play as their albums do: by artist (the album's first), album, disc, track; untagged by folder and name",
               titles (songs) == want, titles (songs));
        var all_tagged = songs.length == 9;
        foreach (var s in songs)
            if (s.title == "")
                all_tagged = false;
        check ("hidden files and folders, text, playlists and pictures aren't songs", all_tagged, titles (songs));
        Library.Song? ay = null, loose = null;
        foreach (var s in songs) {
            if (s.title == "Ay")
                ay = s;
            if (s.title == "song 2")
                loose = s;
        }
        check ("a song's tags are read: title, artist, album, track and its length",
               ay != null && ay.artist == "Zed" && ay.album == "Album B" && ay.track == 1 && ay.length == 2 * TimeSpan.SECOND,
               ay == null ? "no Ay" : "%s / %s / %d / %lld".printf (ay.artist, ay.album, ay.track, ay.length));
        check ("a song with no tags is called by its file's name", loose != null && loose.artist == "" && loose.album == "");
        var two = songs[0];
        check ("the disc is the first number of DISCNUMBER (\"1/2\")", two.disc == 1 && songs[2].disc == 2,
               "%d, %d".printf (two.disc, songs[2].disc));
        check ("a song names its artist; a compilation's has its album artist too",
               songs[5].who () == "X" && songs[5].album_artist == "Various");
        check ("a song is a file:// URI to the player", ay != null && ay.uri () == File.new_for_path (ay.path).get_uri ());

        var only = Library.scan (Path.build_filename (music, "loose"), false);
        check ("a folder on its own is only that folder's songs", titles (only) == "song 2, song 10", titles (only));
        check ("…and the music folder's own files are none: its songs are in folders",
               Library.scan (music, false).length == 0);
        check ("a folder that isn't there has no songs", Library.scan (Path.build_filename (tmp, "nowhere"), true).length == 0);

        // a find: every word, case aside, in the title, artist or album
        var found = 0;
        foreach (var s in songs)
            if (s.matches ("abba TWO"))
                found++;
        check ("a find finds every word, case aside, in a title and an artist", found == 1);
        found = 0;
        foreach (var s in songs)
            if (s.matches ("gold"))
                found++;
        check ("…and in an album", found == 3);
        found = 0;
        foreach (var s in songs)
            if (s.matches ("various"))
                found++;
        check ("…and in an album artist", found == 2);
        check ("…and a word nothing has finds nothing", !songs[0].matches ("abba zzz"));

        // the cache
        var cache = read_file (Library.cache_file ());
        check ("what TagLib read is kept in ~/.cache/rice/music-library, a song a line",
               cache.has_prefix ("music-library 1\n") && cache.split ("\n").length == 1 + 9 + 1 + 0, cache);
        var ay_path = Path.build_filename (zed, "01 a.wav");
        write_file (Library.cache_file (), cache.replace ("\tAy\tZed\t", "\tCached\tZed\t"));
        var again = Library.scan (music, true);
        check ("a song that didn't change is read from the cache, not the file", titles (again).contains ("Cached"),
               titles (again));
        try {   // an older time: the file changed
            File.new_for_path (ay_path).set_attribute_uint64 ("time::modified", 1000000000, FileQueryInfoFlags.NONE);
        } catch (Error e) {
            check ("a song's time is set", false, e.message);
        }
        again = Library.scan (music, true);
        check ("…and one that changed is read again", titles (again).contains ("Ay, Bee") && !titles (again).contains ("Cached"),
               titles (again));
        FileUtils.remove (Path.build_filename (music, "loose", "song 10.wav"));
        wav (Path.build_filename (tmp, "elsewhere", "far.wav"), 0.2);
        Library.scan (music, true);
        Library.scan (Path.build_filename (tmp, "elsewhere"), false);
        cache = read_file (Library.cache_file ());
        check ("a song that's gone leaves the cache, and another folder's songs join it",
               !cache.contains ("song 10.wav") && cache.contains ("far.wav") && cache.contains ("01 a.wav"));
        ay = null;
        foreach (var s in again)
            if (s.path == ay_path)
                ay = s;
        write_file (Library.cache_file (), "music-library 0\n%s\t%lld\t%lld\tOld\t\t\t\t0\t0\t0\n"
                                             .printf (ay_path, ay.mtime, ay.size));
        again = Library.scan (music, true);
        check ("an older cache is read again from the files", !titles (again).contains ("Old"), titles (again));

        // a link in it that leads back to it
        var looped = Path.build_filename (tmp, "looped");
        song_at (looped, "Abba/Gold/one.wav", {"TITLE", "One"}, 0.2);
        FileUtils.symlink (looped, Path.build_filename (looped, "Abba", "back"));
        var once = Library.scan (looped, true);
        check ("a folder a link leads back to is read once, its songs listed once", titles (once) == "One",
               "%d songs".printf (once.length));

        // the music folder
        check ("the music folder is ~/Music when xdg-user-dirs names none",
               Library.music_folder () == Path.build_filename (home, "Music"), Library.music_folder ());
        write_file (Path.build_filename (tmp, "config", "user-dirs.dirs"), "XDG_MUSIC_DIR=\"$HOME/Tunes\"\n");
        reload_user_dirs ();
        check ("…and the one it names when it does", Library.music_folder () == Path.build_filename (home, "Tunes"),
               Library.music_folder ());
        FileUtils.remove (Path.build_filename (tmp, "config", "user-dirs.dirs"));
        reload_user_dirs ();
        folders_chosen ();

        check ("a length is m:ss, and h:mm:ss from an hour",
               Library.clock (5 * TimeSpan.SECOND) == "0:05" && Library.clock (754 * TimeSpan.SECOND) == "12:34"
               && Library.clock (3723 * TimeSpan.SECOND) == "1:02:03" && Library.clock (-5) == "0:00");
        check ("an audio type is a song, a playlist isn't",
               Library.is_song ("audio/flac") && Library.is_song ("audio/mpeg") && !Library.is_song ("audio/x-mpegurl")
               && !Library.is_song ("text/plain") && !Library.is_song ("video/mp4"));
    }

    // ── Tags and covers ──

    void covers () {
        var bad = Path.build_filename (tmp, "bad", "broken.wav");
        write_file (bad, "RIFF but not really a song");
        var t = Tags.read (bad);
        check ("a damaged song has no tags (and doesn't stop the list)",
               t == null || (t.title == "" && t.artist == "" && t.length == 0));
        var text = Path.build_filename (tmp, "bad", "words.txt");
        write_file (text, "not a song at all");
        check ("a file that isn't a song has none at all", Tags.read (text) == null);
        check ("…nor does one that isn't there", Tags.read (Path.build_filename (tmp, "none.wav")) == null);

        var png = Base64.decode (PNG);
        var one = wav (Path.build_filename (tmp, "covers", "a", "one.wav"), 0.2);
        tag_picture (one, png, "image/png");
        string type;
        var got = Tags.picture (one, out type);
        check ("the picture a song's file carries is read, with its type",
               got != null && got.length == png.length && type == "image/png",
               got == null ? "none" : "%d bytes, %s".printf ((int) got.length, type));
        var uri = Music.cover (one);
        var dir = Path.build_filename (tmp, "cache", "rice", "music-cover");
        var written = uri.has_prefix ("file://") ? File.new_for_uri (uri).get_path () ?? "" : "";
        check ("a song's own cover is written to ~/.cache/rice/music-cover, for the media drawer",
               written.has_prefix (dir + "/") && written.has_suffix (".png") && read_file (written).length > 0
               && FileUtils.test (written, FileTest.EXISTS), uri);
        var folder = Path.build_filename (tmp, "covers", "b");
        var two = wav (Path.build_filename (folder, "two.wav"), 0.2);
        write_file (Path.build_filename (folder, "Folder.JPG"), "a picture");
        write_file (Path.build_filename (folder, "Cover.png"), "a picture");
        write_file (Path.build_filename (folder, "back.jpg"), "a picture");
        write_file (Path.build_filename (folder, "cover\xe9.jpg"), "a picture");   // a name that stops in the middle of a letter
        var c2 = Music.cover (two);
        check ("a song with none gets its folder's picture, cover before folder, case aside",
               c2 == File.new_for_path (Path.build_filename (folder, "Cover.png")).get_uri (), c2);
        check ("…and the last song's own cover is let go", !FileUtils.test (written, FileTest.EXISTS));
        tag_picture (two, png, "image/png");
        var first = Music.cover (two);
        uint8[] other = png;
        other += 0;
        tag_picture (two, other, "image/png");
        var second = Music.cover (two);
        check ("a cover changed in the song's file is the new one, at an address of its own",
               second != first && read_bytes (second).length == other.length, "%s, %d bytes".printf (second, read_bytes (second).length));
        uint8[] back_cover = other;
        back_cover += 0;
        tag_picture (two, back_cover, "image/png", "Back Cover");
        check ("a song with only a back cover shows that", Tags.picture (two, out type).length == back_cover.length);
        tag_picture (two, png, "image/png", "Front Cover", true);
        got = Tags.picture (two, out type);
        check ("…and one with a front cover too shows the front", got != null && got.length == png.length,
               got == null ? "none" : "%d bytes".printf ((int) got.length));
        var three = wav (Path.build_filename (tmp, "covers", "c", "three.wav"), 0.2);
        write_file (Path.build_filename (tmp, "covers", "c", "back.jpg"), "a picture");
        check ("a song with no picture at all has none", Music.cover (three) == "");
    }

    // ── What Music remembers ──

    void remembering () {
        var s = Music.State.load ();
        check ("nothing remembered: no song, the start, full volume, all the songs",
               s.song == "" && s.at == 0 && s.volume == 1.0 && s.view == "all");
        s.song = "/music/a b.flac";
        s.at = 83000000;
        s.volume = 0.8;
        s.view = "albums";
        check ("the song, where, the volume and the view are saved", s.save ());
        var text = read_file (Music.State.file ());
        check ("…as plain lines in ~/.local/state/rice/music",
               text == "song=/music/a b.flac\nat=83000000\nvolume=80\nview=albums\n" && Music.State.file ().has_prefix (tmp),
               text);
        var back = Music.State.load ();
        check ("…and read back as they were", back.song == "/music/a b.flac" && back.at == 83000000 && back.volume == 0.8
                                              && back.view == "albums");
        s.song = "/music/Beyonc\xe9.flac";
        check ("a song whose name isn't UTF-8 is remembered as it is",
               s.save () && Music.State.load ().song == "/music/Beyonc\xe9.flac");
        s.song = "/music/two\nlines.flac";
        s.save ();
        check ("…and one a line can't hold isn't", Music.State.load ().song == "", Music.State.load ().song);
        write_file (Music.State.file (), "song=/x.ogg\nat=-5\nvolume=400\nview=genres\nlater=yes\nnonsense\n");
        back = Music.State.load ();
        check ("a line of a later version is passed over, and numbers out of range kept in it; a view it hasn't, all",
               back.song == "/x.ogg" && back.at == 0 && back.volume == 1.0 && back.view == "all");
    }

    // ── Playing ──

    Gst.Element silent () {
        try {
            return Gst.parse_bin_from_description ("fakesink sync=true", true);
        } catch (Error e) {
            error ("fakesink: %s", e.message);
        }
    }

    void playing () {
        Music.Player p;
        try {
            p = new Music.Player (silent ());
        } catch (Error e) {
            check ("the player starts (GStreamer's playbin is there)", false, e.message);
            return;
        }
        var long_one = wav (Path.build_filename (tmp, "play", "long.wav"), 6);
        var short_b = wav (Path.build_filename (tmp, "play", "b.wav"), 0.6);
        var short_c = wav (Path.build_filename (tmp, "play", "c.wav"), 0.6);
        var c = File.new_for_path (short_c).get_uri ();
        string[] started = {};
        var ended = 0;
        string[] failed_ = {};
        int64[] seeks = {};
        p.started.connect ((uri) => started += uri);
        p.ended.connect (() => ended++);
        p.failed.connect ((uri, why) => failed_ += why);
        p.seeked.connect ((at) => seeks += at);
        var uri = File.new_for_path (long_one).get_uri ();

        p.load (uri);
        check ("a song plays: it's started, and the player says it plays",
               wait_for (() => started.length == 1, 4) && started[0] == uri && p.mode == Music.Mode.PLAYING);
        check ("…and moves on in time", wait_for (() => p.position () > 300000, 3), "%lld".printf (p.position ()));
        check ("its length is known", wait_for (() => p.duration () > 0, 2)
                                      && (p.duration () - 6 * TimeSpan.SECOND).abs () < 50000,
               "%lld".printf (p.duration ()));
        p.pause ();
        pause_for (150);
        var held = p.position ();
        pause_for (400);
        check ("paused, it stays where it is", p.mode == Music.Mode.PAUSED && (p.position () - held).abs () < 30000,
               "%lld → %lld".printf (held, p.position ()));
        p.seek (4 * TimeSpan.SECOND);
        check ("a jump goes there, and says so",
               wait_for (() => (p.position () - 4 * TimeSpan.SECOND).abs () < 100000, 3) && seeks.length == 1
               && seeks[0] == 4 * TimeSpan.SECOND, "%lld".printf (p.position ()));
        p.play ();
        check ("played again, it goes on from there",
               wait_for (() => p.position () > 4 * TimeSpan.SECOND + 200000, 3) && p.mode == Music.Mode.PLAYING);
        p.seek (99 * TimeSpan.SECOND);
        check ("a jump past the end stops at the end", wait_for (() => ended == 1, 3), "ended %d".printf (ended));
        check ("…and the player stops, the song still loaded", p.mode == Music.Mode.STOPPED && p.uri == uri
                                                               && p.position () == 0);
        p.play ();
        check ("played after its end, it plays from the start",
               wait_for (() => p.mode == Music.Mode.PLAYING && p.position () > 100000 && p.position () < 2 * TimeSpan.SECOND, 3),
               "%lld".printf (p.position ()));

        // loaded paused somewhere: nothing heard, ready to go on from there
        started = {};
        p.load (uri, 3 * TimeSpan.SECOND, false);
        check ("a song loaded paused at a place is there, and doesn't move",
               wait_for (() => started.length == 1, 3) && p.mode == Music.Mode.PAUSED
               && (p.position () - 3 * TimeSpan.SECOND).abs () < 100000, "%lld".printf (p.position ()));
        pause_for (400);
        check ("…and stays there", (p.position () - 3 * TimeSpan.SECOND).abs () < 100000, "%lld".printf (p.position ()));
        p.play ();
        check ("…then plays on from it", wait_for (() => p.position () > 3 * TimeSpan.SECOND + 200000, 3),
               "%lld".printf (p.position ()));
        p.load (uri, 2 * TimeSpan.SECOND, true);
        check ("a song loaded playing at a place starts there",
               wait_for (() => p.position () > 2 * TimeSpan.SECOND + 100000, 3) && p.position () < 4 * TimeSpan.SECOND,
               "%lld".printf (p.position ()));

        // a jump takes a moment to land: till then, it says where it's going (paused, nothing
        // asks again once it has landed). A slow sink makes the moment long enough to see
        try {
            var slow = new Music.Player (Gst.parse_bin_from_description ("identity sleep-time=300000 ! fakesink sync=true",
                                                                         true));
            var slow_started = 0;
            slow.started.connect (() => slow_started++);
            slow.load (uri, 0, false);
            wait_for (() => slow_started == 1, 3);
            pause_for (900);
            slow.seek (2 * TimeSpan.SECOND);
            var asked = slow.position ();
            check ("while a jump lands, the player says where it's going", asked == 2 * TimeSpan.SECOND,
                   "%lld".printf (asked));
            slow.stop ();
        } catch (Error e) {
            check ("while a jump lands, the player says where it's going", false, e.message);
        }

        // one song into the next, with no gap
        started = {};
        ended = 0;
        // a song of 3 s: a shorter one is read whole at once, and next can come too late
        var a = File.new_for_path (wav (Path.build_filename (tmp, "play", "a.wav"), 3)).get_uri ();
        var b = File.new_for_path (short_b).get_uri ();
        p.load (a);
        p.next = b;
        check ("the next song starts as the last ends, with nothing between",
               wait_for (() => started.length == 2, 6) && started[0] == a && started[1] == b && ended == 0 && p.uri == b,
               string.joinv (", ", started));
        started = {};
        ended = 0;
        p.load (a);
        p.next = c;
        wait_for (() => started.length == 1, 3);
        var waiting = p.next == c;   // not handed over yet
        p.next = null;
        check ("…and a song taken back isn't played", wait_for (() => ended == 1, 6) && waiting && started.length == 1 && p.uri == a,
               "%s, %d".printf (string.joinv (", ", started), ended));
        var begun = "";
        var h = p.started.connect ((uri, follows) => begun += follows ? "next " : "loaded ");
        p.load (a);
        p.next = a;
        check ("a song after itself is told as the next one", wait_for (() => begun == "loaded next ", 6), begun);
        p.disconnect (h);
        p.stop ();
        ended = 0;
        started = {};
        p.load (c);
        check ("…and the last song's end ends it", wait_for (() => ended == 1, 3) && p.mode == Music.Mode.STOPPED);

        // songs that can't be played
        var broken = Path.build_filename (tmp, "play", "broken.wav");
        write_file (broken, "RIFF\x01\x02\x03\x04WAVEjunk junk junk junk junk junk junk junk junk junk junk junk");
        p.load (File.new_for_path (broken).get_uri ());
        check ("a damaged song can't be played, and says so",
               wait_for (() => failed_.length == 1, 4) && p.mode == Music.Mode.STOPPED,
               string.joinv ("; ", failed_));
        check ("…in words: the file may be damaged, or its kind can't be played",
               failed_.length == 1 && (failed_[0] == "the file may be damaged" || failed_[0] == "its kind of file can't be played here"),
               string.joinv ("; ", failed_));
        failed_ = {};
        p.load (File.new_for_path (Path.build_filename (tmp, "play", "gone.wav")).get_uri ());
        check ("a song that's gone says it isn't there any more",
               wait_for (() => failed_.length == 1, 4) && failed_[0] == "it isn't there any more", string.joinv ("; ", failed_));
        p.volume = 0.25;
        check ("the volume is set and read back", (p.volume - 0.25).abs () < 0.001);
        p.volume = 3;
        check ("…kept in 0 to 1", p.volume == 1.0);
        // after a stop nothing is handed over any more, so whoever plays on is told
        p.stop ();
        started = {};
        var handed = p.again.connect (() => { p.next = b; });
        p.load (a);
        p.stop ();
        p.play ();
        check ("played again after a stop, the next song still follows with no gap", p.next == b
               && wait_for (() => started.length == 2, 6) && started[1] == b, string.joinv (", ", started));
        p.disconnect (handed);
        p.stop ();
        check ("stopped, it's nowhere", p.mode == Music.Mode.STOPPED && p.position () == 0);
    }

    // ── On the bus ──

    class Fake : Object, Music.Controls {
        public string[] asked = {};
        public int64 where = 7000000;
        public double vol = -1;

        public void go_next () { asked += "next"; }
        public void go_previous () { asked += "previous"; }
        public void play () { asked += "play"; }
        public void pause () { asked += "pause"; }
        public void toggle () { asked += "toggle"; }
        public void stop () { asked += "stop"; }
        public void seek_to (int64 at) { asked += "seek %lld".printf (at); }
        public int64 position () { return where; }
        public void set_volume (double v) { vol = v; asked += "volume"; }
        public void quit () { asked += "quit"; }
    }

    DBusConnection client;

    Variant? call (string name, string iface, string method, Variant? args) {
        string err;
        return call_err (name, iface, method, args, out err);
    }

    Variant? call_err (string name, string iface, string method, Variant? args, out string err) {
        Variant? result = null;
        var done = false;
        var why = "";
        client.call.begin (name, "/org/mpris/MediaPlayer2", iface, method, args, null, DBusCallFlags.NONE, 3000, null,
                           (o, res) => {
                               try {
                                   result = client.call.end (res);
                               } catch (Error e) {
                                   why = e.message;
                               }
                               done = true;
                           });
        wait_for (() => done, 4);
        err = why;
        return result;
    }

    Variant? prop (string iface, string name) {
        var r = call (Music.BUS_NAME, "org.freedesktop.DBus.Properties", "Get", new Variant ("(ss)", iface, name));
        return r == null ? null : r.get_child_value (0).get_variant ();
    }

    /* A value of MPRIS's metadata as text (a list: its first; "": not there). */
    string said (Variant? meta, string key) {
        if (meta == null)
            return "";
        var v = new VariantDict (meta).lookup_value (key, null);
        if (v == null)
            return "";
        if (v.is_of_type (VariantType.STRING_ARRAY)) {
            var all = v.get_strv ();
            return all.length > 0 ? all[0] : "";
        }
        if (v.is_of_type (VariantType.INT64))
            return v.get_int64 ().to_string ();
        if (v.is_of_type (VariantType.STRING) || v.is_of_type (VariantType.OBJECT_PATH))
            return v.get_string ();
        return v.print (false);
    }

    /* A command run while the main loop turns (the player it asks is in this program). */
    string ask (string[] argv) {
        var out_text = "";
        var done = false;
        try {
            var p = new Subprocess.newv (argv, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
            p.communicate_utf8_async.begin (null, null, (o, res) => {
                try {
                    string o_text, e_text;
                    p.communicate_utf8_async.end (res, out o_text, out e_text);
                    out_text = o_text ?? "";
                } catch (Error e) {
                }
                done = true;
            });
        } catch (Error e) {
            return "";
        }
        wait_for (() => done, 6);
        return out_text.strip ();
    }

    void on_the_bus () {
        var address = Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS") ?? "";
        if (address == "" || "no-bus" in address) {
            stdout.printf ("# no session bus of the checks' own: MPRIS isn't checked\n");
            return;
        }
        try {
            client = new DBusConnection.for_address_sync (address, DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                                   | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        } catch (Error e) {
            check ("a connection to the checks' bus", false, e.message);
            return;
        }
        var fake = new Fake ();
        var m = new Music.Mpris (fake);
        var owned_name = wait_for (() => {
            var r = call ("org.freedesktop.DBus", "org.freedesktop.DBus", "NameHasOwner", new Variant ("(s)", Music.BUS_NAME));
            return r != null && r.get_child_value (0).get_boolean ();
        }, 4);
        check ("Music is on the session bus as org.mpris.MediaPlayer2.music", owned_name);
        if (!owned_name)
            return;
        var identity = prop ("org.mpris.MediaPlayer2", "Identity");
        var entry = prop ("org.mpris.MediaPlayer2", "DesktopEntry");
        check ("it's called Music, and its app is hyppuccin-music",
               identity != null && identity.get_string () == "Music" && entry != null
               && entry.get_string () == "hyppuccin-music");
        var status = prop ("org.mpris.MediaPlayer2.Player", "PlaybackStatus");
        check ("with nothing loaded it's stopped", status != null && status.get_string () == "Stopped");

        string[] changed = {};
        client.signal_subscribe (null, "org.freedesktop.DBus.Properties", "PropertiesChanged", "/org/mpris/MediaPlayer2",
                                 null, DBusSignalFlags.NONE, (c, sender, path, iface, member, args) => {
                                     var props = args.get_child_value (1);
                                     foreach (var kv in props)
                                         changed += kv.get_child_value (0).get_string ();
                                 });
        int64[] seeked = {};
        client.signal_subscribe (null, "org.mpris.MediaPlayer2.Player", "Seeked", "/org/mpris/MediaPlayer2",
                                 null, DBusSignalFlags.NONE, (c, sender, path, iface, member, args) => {
                                     seeked += args.get_child_value (0).get_int64 ();
                                 });
        var song = new Library.Song ("/music/Zed/Album B/01 a.flac");
        song.title = "Ay";
        song.artist = "Zed";
        song.album = "Album B";
        song.album_artist = "Zed";
        song.track = 1;
        m.show (Music.Mode.PLAYING, song, 3, 125 * TimeSpan.SECOND, "file:///cache/cover.png", true, true, 0.5);
        check ("a change is announced: the status, the song, what can be done",
               wait_for (() => "PlaybackStatus" in changed && "Metadata" in changed && "CanGoNext" in changed, 3),
               string.joinv (", ", changed));
        status = prop ("org.mpris.MediaPlayer2.Player", "PlaybackStatus");
        var meta = prop ("org.mpris.MediaPlayer2.Player", "Metadata");
        check ("what plays is read as every player says it: title, artist, album, length, cover, file",
               status != null && status.get_string () == "Playing" && meta != null
               && said (meta, "xesam:title") == "Ay" && said (meta, "xesam:artist") == "Zed"
               && said (meta, "xesam:album") == "Album B" && said (meta, "mpris:length") == "125000000"
               && said (meta, "mpris:artUrl") == "file:///cache/cover.png" && said (meta, "xesam:url") == song.uri ()
               && said (meta, "mpris:trackid") == "/org/hyppuccin/music/track/3",
               meta == null ? "none" : meta.print (true));
        var vol = prop ("org.mpris.MediaPlayer2.Player", "Volume");
        var pos = prop ("org.mpris.MediaPlayer2.Player", "Position");
        check ("the volume, and where it is (asked for when it's read)",
               vol != null && vol.get_double () == 0.5 && pos != null && pos.get_int64 () == 7000000);
        changed = {};
        m.show (Music.Mode.PLAYING, song, 3, 125 * TimeSpan.SECOND, "file:///cache/cover.png", true, true, 0.5);
        pause_for (300);
        check ("nothing changed, nothing is announced", changed.length == 0, string.joinv (", ", changed));

        string err;
        call_err (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "PlayPause", null, out err);
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "Next", null);
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "Previous", null);
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "Pause", null);
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "Play", null);
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "Stop", null);
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "Seek", new Variant ("(x)", (int64) 5000000));
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "Seek", new Variant ("(x)", int64.MAX));
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "SetPosition",
              new Variant ("(ox)", "/org/hyppuccin/music/track/3", (int64) 60000000));
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2.Player", "SetPosition",
              new Variant ("(ox)", "/org/hyppuccin/music/track/9", (int64) 1000));
        call (Music.BUS_NAME, "org.freedesktop.DBus.Properties", "Set",
              new Variant ("(ssv)", "org.mpris.MediaPlayer2.Player", "Volume", new Variant.double (0.3)));
        var asked = string.joinv (", ", fake.asked);
        check ("the media keys and the drawer's buttons work it: play/pause, next, previous, pause, play, stop",
               err == "" && asked.has_prefix ("toggle, next, previous, pause, play, stop"), err + " " + asked);
        check ("a jump from where it is, and to a place in the song it plays (not another's)",
               asked.contains ("stop, seek 12000000, seek 9223372036854775807, seek 60000000, volume") && !asked.contains ("seek 1000"), asked);
        check ("the drawer's volume slider sets the volume", (fake.vol - 0.3).abs () < 0.0001);
        call (Music.BUS_NAME, "org.freedesktop.DBus.Properties", "Set",
              new Variant ("(ssv)", "org.mpris.MediaPlayer2.Player", "Volume", new Variant.double (5)));
        check ("…kept in 0 to 1", fake.vol == 1.0);
        m.moved (42000000);
        check ("a jump is announced (Seeked)", wait_for (() => seeked.length == 1, 3) && seeked[0] == 42000000);
        call (Music.BUS_NAME, "org.mpris.MediaPlayer2", "Quit", null);
        check ("Quit closes Music", fake.asked.length > 0 && fake.asked[fake.asked.length - 1] == "quit");

        if (Environment.find_program_in_path ("playerctl") != null) {
            var line = ask ({"playerctl", "-p", "music", "metadata", "--format",
                             "{{playerName}}|{{status}}|{{title}}|{{artist}}|{{album}}|{{mpris:length}}"});
            check ("the bar reads it as it reads any player (playerctl)",
                   line == "music|Playing|Ay|Zed|Album B|125000000", line);
            fake.asked = {};
            ask ({"playerctl", "-p", "music", "play-pause"});
            check ("…and the media keys reach it (playerctl play-pause)", "toggle" in fake.asked,
                   string.joinv (", ", fake.asked));
        } else {
            stdout.printf ("# playerctl isn't installed: the bar's side isn't checked\n");
        }

        DBusConnection own;   // a second Music is a second program: a connection of its own
        try {
            own = new DBusConnection.for_address_sync (address, DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                                | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        } catch (Error e) {
            check ("a second connection to the checks' bus", false, e.message);
            return;
        }
        var second = new Music.Mpris (new Fake (), own);
        var instance = "%s.instance%d".printf (Music.BUS_NAME, (int) Posix.getpid ());
        check ("a second Music takes a name of its own", wait_for (() => {
            var r = call ("org.freedesktop.DBus", "org.freedesktop.DBus", "NameHasOwner", new Variant ("(s)", instance));
            return r != null && r.get_child_value (0).get_boolean ();
        }, 4), instance);
        m.show (Music.Mode.STOPPED, null, -1, 0, "", false, false, 1);
        status = prop ("org.mpris.MediaPlayer2.Player", "PlaybackStatus");
        meta = prop ("org.mpris.MediaPlayer2.Player", "Metadata");
        check ("nothing loaded again: stopped, and no song",
               status != null && status.get_string () == "Stopped" && meta != null
               && said (meta, "xesam:title") == "" && said (meta, "mpris:trackid") == "/org/mpris/MediaPlayer2/TrackList/NoTrack");
        second.dispose ();
        m.dispose ();
        check ("closed, it leaves the bus", wait_for (() => {
            var r = call ("org.freedesktop.DBus", "org.freedesktop.DBus", "NameHasOwner", new Variant ("(s)", Music.BUS_NAME));
            return r != null && !r.get_child_value (0).get_boolean ();
        }, 4));
    }

    int main (string[] args) {
        try {
            tmp = DirUtils.make_tmp ("music-core-XXXXXX");
        } catch (FileError e) {
            check ("a folder of the checks' own", false, e.message);
            return 1;
        }
        home = Path.build_filename (tmp, "home");
        music = Path.build_filename (home, "Music");
        foreach (var d in new string[] {"config", "state", "cache", "data", "run"})
            DirUtils.create_with_parents (Path.build_filename (tmp, d), 0700);
        DirUtils.create_with_parents (music, 0755);
        string[,] env = {{"HOME", home}, {"XDG_CONFIG_HOME", tmp + "/config"}, {"XDG_STATE_HOME", tmp + "/state"},
                         {"XDG_CACHE_HOME", tmp + "/cache"}, {"XDG_DATA_HOME", tmp + "/data"},
                         {"XDG_RUNTIME_DIR", tmp + "/run"}, {"GST_REGISTRY", tmp + "/gst-registry.bin"}};
        for (var i = 0; i < env.length[0]; i++)
            Environment.set_variable (env[i, 0], env[i, 1], true);
        Gst.init (ref args);
        Gst.Debug.set_active (false);

        library ();
        groups ();
        odd_names ();
        playlists ();
        covers ();
        remembering ();
        playing ();
        on_the_bus ();

        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
        } catch (SpawnError e) {
        }
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
