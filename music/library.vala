/* library.vala — the songs Music plays: every song in a folder and the folders in it,
 * with their tags (tags.vala), in the order an album plays.
 *
 *   Library.music_folder ()     your music folder (tools/userdirs.vala), else ~/Music
 *   Library.scan (folder, deep) its songs, sorted: by artist (the album's, else the
 *                               song's), album, disc, track, then the file's name. A song
 *                               with no tags goes by its folder, and its file's name is
 *                               its title. deep: the folders in it too (hidden ones aren't)
 *   Library.is_song (type)      whether a file of this type plays (audio, not a playlist)
 *   Song.matches (query)        whether a find finds it: every word of query, case aside,
 *                               in its title, artist or album, as Files finds names
 *
 * What TagLib read is kept in ~/.cache/rice/music-library, one line a song, and read
 * again only for a file that changed (its size or time), so a big library opens in a
 * moment the second time. scan () runs in any thread: it touches nothing else. */
namespace Library {

    const int CACHE_VERSION = 1;
    // playlists and cue sheets are audio/ types GIO knows, but they hold no sound
    const string[] NOT_SONGS = {"audio/x-mpegurl", "audio/mpegurl", "audio/x-scpls", "audio/x-ms-asx",
                                "audio/x-ms-wax", "audio/x-ms-wvx", "audio/x-ms-wmx"};

    public class Song : Object {
        public string path;
        public string title = "";          // never "": the file's name without its extension when untagged
        public string artist = "";
        public string album_artist = "";
        public string album = "";
        public int disc = 0;
        public int track = 0;
        public int64 length = 0;           // µs, 0: not known
        public int64 mtime = 0;            // the file's, for the cache
        public int64 size = 0;
        public bool tagged = false;        // TagLib read it
        internal string key = "";          // the order (scan ())
        string folded = "";                // what a find looks in

        public Song (string path) {
            this.path = path;
        }

        /* The artist a row names: the song's, else the album's. */
        public string who () {
            return artist != "" ? artist : album_artist;
        }

        public bool matches (string query) {
            if (folded == "")
                folded = (title + "\n" + who () + "\n" + album_artist + "\n" + album).casefold ();
            return Common.every_word (folded, query);
        }

        /* The file's URI, as GStreamer and MPRIS name it. */
        public string uri () {
            return File.new_for_path (path).get_uri ();
        }
    }

    public string music_folder () {
        return UserDirs.music ();
    }

    public bool is_song (string type) {
        return type.has_prefix ("audio/") && !(type in NOT_SONGS);
    }

    /* The cache's file: $XDG_CACHE_HOME/rice/music-library. */
    public string cache_file () {
        return Path.build_filename (Common.CACHE_DIR (), "rice", "music-library");
    }

    /* A file's name without its extension, as text (a name may be in any encoding): an
     * untagged song's title. */
    public string stem (string path) {
        var file = Path.get_basename (path);   // one_line only looks at it: handed over as it is, nobody frees it
        var name = Tags.one_line (file, false);   // a line of a playlist, and of the cache
        var dot = name.last_index_of_char ('.');
        return dot > 0 ? name.substring (0, dot) : name;
    }

    /* The songs in folder (and, deep, in the folders in it), sorted. */
    public Song[] scan (string folder, bool deep, Cancellable? stop = null) {
        var cached = read_cache ();
        var found = new GenericArray<Song> ();
        var seen = new GenericSet<string> (str_hash, str_equal);   // folders read: a link back is read once
        var fresh = 0;
        walk (folder, deep, cached, found, seen, ref fresh, stop);
        var was = 0;   // songs the cache had here
        cached.foreach ((path, s) => {
            if (covers (folder, deep, path))
                was++;
        });
        foreach (var s in found.data)
            s.key = order_key (s, folder);
        found.sort ((a, b) => strcmp (a.key, b.key));
        if ((fresh > 0 || was != found.length) && (stop == null || !stop.is_cancelled ()))
            write_cache (found, cached, folder, deep);
        return found.steal ();
    }

    /* Whether a scan of folder (deep: and the folders in it) looks at path. */
    bool covers (string folder, bool deep, string path) {
        if (!deep)
            return Path.get_dirname (path) == folder;
        return path.has_prefix (folder.has_suffix ("/") ? folder : folder + "/");
    }

    void walk (string dir, bool deep, HashTable<string, Song> cached, GenericArray<Song> found,
               GenericSet<string> seen, ref int fresh, Cancellable? stop) {
        if (stop != null && stop.is_cancelled ())
            return;
        FileEnumerator e;
        try {
            var info = File.new_for_path (dir).query_info ("id::file", FileQueryInfoFlags.NONE);
            var id = info.get_attribute_string ("id::file") ?? dir;
            if (id in seen)
                return;
            seen.add (id);
            e = File.new_for_path (dir).enumerate_children (
                "standard::name,standard::type,standard::fast-content-type,standard::is-hidden,standard::size,"
                + "time::modified", FileQueryInfoFlags.NONE);
        } catch (Error err) {
            return;   // can't be read: nothing from it
        }
        string[] folders = {};
        try {
            FileInfo? info;
            while ((info = e.next_file ()) != null) {
                var name = info.get_name ();
                if (name.has_prefix (".") || info.get_is_hidden ())
                    continue;
                var path = Path.build_filename (dir, name);
                if (info.get_file_type () == FileType.DIRECTORY) {
                    if (deep)
                        folders += path;
                    continue;
                }
                var type = info.get_attribute_string ("standard::fast-content-type") ?? "";
                if (info.get_file_type () != FileType.REGULAR || !is_song (type))
                    continue;
                var mtime = (int64) info.get_attribute_uint64 ("time::modified");
                var size = info.get_size ();
                var song = cached[path];
                if (song == null || !song.tagged || song.mtime != mtime || song.size != size) {
                    song = new Song (path);
                    song.mtime = mtime;
                    song.size = size;
                    var t = Tags.read (path);
                    if (t != null) {
                        song.title = t.title;
                        song.artist = t.artist;
                        song.album_artist = t.album_artist;
                        song.album = t.album;
                        song.disc = t.disc;
                        song.track = t.track;
                        song.length = t.length;
                    }
                    song.tagged = true;   // read: what it says is known, even "nothing"
                    fresh++;
                }
                if (song.title == "")
                    song.title = stem (path);
                found.add (song);
            }
            e.close ();
        } catch (Error err) {
        }
        foreach (var f in folders)
            walk (f, deep, cached, found, seen, ref fresh, stop);
    }

    /* The order: the artist (the album's, else the song's; untagged: its folder), the
     * album (untagged: its folder), disc, track, then the file's name, each as people
     * sort them (numbers by value, case aside). \x01 parts them: a shorter name first. */
    string order_key (Song s, string root) {
        var rel = folder_in (Path.get_dirname (s.path), root).make_valid ();
        var who = s.album_artist != "" ? s.album_artist : s.artist != "" ? s.artist : rel;
        var album = s.album != "" ? s.album : rel;
        return "%s\x01%s\x01%04d%05d\x01%s".printf (who.casefold ().collate_key_for_filename (),
                                                    album.casefold ().collate_key_for_filename (),
                                                    s.disc, s.track,
                                                    Path.get_basename (s.path).make_valid ().collate_key_for_filename ());
    }

    /* folder as named from root, the list's folder: Abba/Gold ("": root itself). */
    string folder_in (string folder, string root) {
        var rel = folder.has_prefix (root) ? folder.substring (root.length) : folder;
        while (rel.has_prefix ("/"))
            rel = rel.substring (1);
        return rel;
    }

    // ── The cache: path, time, size, then the tags; tab-separated, a song a line ──

    HashTable<string, Song> read_cache () {
        var songs = new HashTable<string, Song> (str_hash, str_equal);
        string text;
        try {
            FileUtils.get_contents (cache_file (), out text);
        } catch (FileError e) {
            return songs;
        }
        var lines = text.split ("\n");
        if (lines.length == 0 || lines[0] != "music-library %d".printf (CACHE_VERSION))
            return songs;   // an older one: read again
        for (var i = 1; i < lines.length; i++) {
            var f = lines[i].split ("\t");
            if (f.length != 10)
                continue;
            var s = new Song (f[0]);
            s.mtime = int64.parse (f[1]);
            s.size = int64.parse (f[2]);
            s.title = f[3].make_valid ();   // an older one kept a name as it was
            s.artist = f[4];
            s.album_artist = f[5];
            s.album = f[6];
            s.disc = int.parse (f[7]);
            s.track = int.parse (f[8]);
            s.length = int64.parse (f[9]);
            s.tagged = true;
            songs[s.path] = s;
        }
        return songs;
    }

    /* The songs found, and those kept from before that the scan didn't look at (another
     * folder's songs, `music FOLDER`): what it looked at and didn't find is gone. */
    void write_cache (GenericArray<Song> found, HashTable<string, Song> before, string folder, bool deep) {
        var b = new StringBuilder ("music-library %d\n".printf (CACHE_VERSION));
        var written = new GenericSet<string> (str_hash, str_equal);
        foreach (var s in found.data) {
            line (b, s);
            written.add (s.path);
        }
        before.foreach ((path, s) => {
            if (!(path in written) && !covers (folder, deep, path))
                line (b, s);
        });
        var file = cache_file ();
        DirUtils.create_with_parents (Path.get_dirname (file), 0700);
        try {
            FileUtils.set_contents (file, b.str);
        } catch (FileError e) {
        }
    }

    void line (StringBuilder b, Song s) {
        if ("\t" in s.path || "\n" in s.path)
            return;   // a name a line can't hold: read again next time
        b.append_printf ("%s\t%lld\t%lld\t%s\t%s\t%s\t%s\t%d\t%d\t%lld\n", s.path, s.mtime, s.size, s.title, s.artist,
                         s.album_artist, s.album, s.disc, s.track, s.length);
    }

    /* m:ss, or h:mm:ss from an hour, for µs. */
    public string clock (int64 us) {
        var secs = int64.max (us, 0) / TimeSpan.SECOND;
        if (secs >= 3600)
            return "%lld:%02lld:%02lld".printf (secs / 3600, secs / 60 % 60, secs % 60);
        return "%lld:%02lld".printf (secs / 60, secs % 60);
    }
}
