/* state.vala — what Music remembers between runs: the song it was on, where in it, the
 * volume and the view. A plain text file, one key=value line each (DESIGN.md › Programs:
 * plain text state), in $XDG_STATE_HOME/rice/music, written whole in one step:
 *
 *   song=/home/you/Music/Album/01 Song.flac
 *   at=83000000          µs into it
 *   volume=80            %
 *   view=artists         all, artists, albums or playlists
 *
 * And a song's cover, for the media drawer (MPRIS's artUrl): the picture its file
 * carries, else the folder's (cover.jpg, folder.png…), as a file:// URI. */
namespace Music {

    public const string[] VIEWS = {"all", "artists", "albums", "playlists"};   // as the state file names them

    public class State : Object {
        public string song = "";
        public int64 at = 0;
        public double volume = 1.0;
        public string view = "all";

        public static string file () {
            return Path.build_filename (Common.STATE_DIR (), "rice", "music");
        }

        /* What was remembered (no file, or a line it can't read: as new). */
        public static State load () {
            var s = new State ();
            string text;
            try {
                FileUtils.get_contents (file (), out text);
            } catch (FileError e) {
                return s;
            }
            foreach (var line in text.split ("\n")) {
                var eq = line.index_of ("=");
                if (eq <= 0)
                    continue;
                var value = line.substring (eq + 1);
                switch (line.substring (0, eq).strip ()) {
                case "song":
                    s.song = value;
                    break;
                case "at":
                    s.at = int64.max (int64.parse (value.strip ()), 0);
                    break;
                case "volume":
                    int64 v;
                    if (int64.try_parse (value.strip (), out v))
                        s.volume = v.clamp (0, 100) / 100.0;
                    break;
                case "view":
                    if (value.strip () in VIEWS)
                        s.view = value.strip ();
                    break;
                default:   // a line of a later version: left as it is
                    break;
                }
            }
            return s;
        }

        /* Written (false: it couldn't be, and nothing is lost but the place). */
        public bool save () {
            var path = file ();
            DirUtils.create_with_parents (Path.get_dirname (path), 0700);
            // a name a line can't hold: no song remembered
            var text = "song=%s\nat=%lld\nvolume=%d\nview=%s\n".printf ("\n" in song ? "" : song, at,
                                                                           (int) Math.round (volume.clamp (0.0, 1.0) * 100),
                                                                           view in VIEWS ? view : "all");
            try {
                FileUtils.set_contents (path, text);
            } catch (FileError e) {
                return false;
            }
            return true;
        }
    }

    // a folder's picture of the album, by the names people give it
    const string[] COVER_NAMES = {"cover", "folder", "front", "album", "albumart"};
    const string[] COVER_KINDS = {"jpg", "jpeg", "png", "webp"};

    /* The cover of the song at path, as a file:// URI ("": none). The picture its file
     * carries is written to $XDG_CACHE_HOME/rice/music-cover/ (only the current one is
     * kept there); else the folder's picture. */
    public string cover (string path) {
        string type;
        var bytes = Tags.picture (path, out type);
        var dir = Path.build_filename (Common.CACHE_DIR (), "rice", "music-cover");
        if (bytes != null) {
            var ext = type == "image/png" ? "png" : type == "image/webp" ? "webp" : "jpg";
            // named by what it holds: another picture is another address, so nobody shows the old one
            var name = "%s.%s".printf (Checksum.compute_for_bytes (ChecksumType.SHA1, bytes), ext);
            var to = Path.build_filename (dir, name);
            forget_covers (dir, name);
            if (FileUtils.test (to, FileTest.EXISTS) || written (dir, to, bytes))
                return File.new_for_path (to).get_uri ();
        } else {
            forget_covers (dir, "");
        }
        var folder = Path.get_dirname (path);
        try {
            var e = File.new_for_path (folder).enumerate_children ("standard::name", FileQueryInfoFlags.NONE);
            FileInfo? info;
            string best = "";
            var best_rank = int.MAX;
            while ((info = e.next_file ()) != null) {
                var name = info.get_name ();
                var dot = name.last_index_of_char ('.');
                if (dot <= 0)
                    continue;
                var stem = Common.lower (name.substring (0, dot));
                var ext = Common.lower (name.substring (dot + 1));
                if (!(ext in COVER_KINDS))
                    continue;
                for (var i = 0; i < COVER_NAMES.length; i++)
                    if (stem == COVER_NAMES[i] && i < best_rank) {
                        best_rank = i;
                        best = name;
                    }
            }
            if (best != "")
                return File.new_for_path (Path.build_filename (folder, best)).get_uri ();
        } catch (Error err) {
        }
        return "";
    }

    bool written (string dir, string to, Bytes bytes) {
        DirUtils.create_with_parents (dir, 0700);
        try {
            FileUtils.set_data (to, bytes.get_data ());
        } catch (FileError e) {
            return false;
        }
        return true;
    }

    /* Every cover but keep. */
    void forget_covers (string dir, string keep) {
        try {
            var d = Dir.open (dir);
            string? name;
            while ((name = d.read_name ()) != null)
                if (name != keep)
                    FileUtils.remove (Path.build_filename (dir, name));
        } catch (FileError e) {
        }
    }
}
