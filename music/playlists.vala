/* playlists.vala — your playlists: plain .m3u8 files in the music folder's Playlists
 * folder, so other players read them too, and they travel with the music. A playlist is
 * its songs' paths in order, each written relative to the Playlists folder
 * (../Abba/Gold/one.flac) after an #EXTINF line that names it (its length, artist and
 * title), as players write them.
 *
 *   Playlist.folder (music)          MUSIC/Playlists
 *   Playlist.read_all (folder)       every playlist there, A to Z (.m3u8 and .m3u)
 *   Playlist.make (folder, name)     a new, empty one; IOError.EXISTS when the name's taken
 *   Playlist.fault (name)            why a name can't be a playlist's ("" when it can)
 *   p.save (known)                   written whole, in one step
 *   p.rename (name)                  IOError.EXISTS when the name's taken
 *
 * A song a playlist names that isn't there any more stays in it, in its place, and so
 * does a line that names a stream: only Music's list leaves them out. Each line stays as
 * it was written, and the # lines other players wrote stay with the song they stand
 * before; only the #EXTINF of a song Music has is written anew. */
namespace Library {

    public const string PLAYLISTS = "Playlists";
    public const string PLAYLIST_EXT = ".m3u8";
    public const string NEW_PLAYLIST = "New playlist";

    public class Playlist : Object {
        public string path;
        public string[] songs { get; private set; }   // its songs' paths, in order; a line that isn't a file as it was (take, insert)
        public string text = "";       // the file, as it was read or written last
        string[] raw = {};             // each one's line in the file ("": not in it yet)
        string[] above = {};           // and the # lines before it
        string below = "";             // and after the last one
        string head = "#EXTM3U\n";     // the lines about the whole list
        string eol = "\n";
        string? folded = null;

        public Playlist (string path) {
            songs = {};
            this.path = path;
        }

        /* Its name: the file's, without .m3u8 or .m3u, as text (it may be in any encoding). */
        public string name {
            owned get {
                return stem_of (Path.get_basename (path)).make_valid ();
            }
        }

        public static string folder (string music) {
            return Path.build_filename (music, PLAYLISTS);
        }

        public bool matches (string query) {
            if (folded == null)
                folded = name.casefold ();
            return Common.every_word (folded, query);
        }

        /* The playlist at path (null: it can't be read). */
        public static Playlist? read (string path) {
            string text;
            size_t length;
            try {
                FileUtils.get_contents (path, out text, out length);
            } catch (FileError e) {
                return null;
            }
            if (text.length != length)   // a NUL in it (UTF-16, half a disk): what follows it would be lost
                return null;
            var p = new Playlist (path);
            p.text = text;
            if ("\r\n" in text)
                p.eol = "\r\n";
            var dir = Path.get_dirname (path);
            string[] list = {}, raw = {}, above = {};
            var before = "";
            var headed = false;
            foreach (var one in text.split ("\n")) {
                var line = one.strip ();
                if (line.has_prefix ("\xef\xbb\xbf"))   // a byte order mark some players write
                    line = line.substring (3);
                if (line == "")
                    continue;
                if (line.has_prefix ("#EXTM3U") && !headed) {
                    p.head = line + "\n" + (p.head.has_prefix ("#EXTM3U\n") ? p.head.substring (8) : p.head);
                    headed = true;
                    continue;
                }
                if (line.has_prefix ("#PLAYLIST:") && list.length == 0) {   // the list's own name
                    p.head += line + "\n";
                    continue;
                }
                if (line.has_prefix ("#")) {
                    before += line + "\n";
                    continue;
                }
                if (line.has_prefix ("file:///") || line.has_prefix ("file://localhost/"))
                    list += File.new_for_uri (line).get_path () ?? line;
                else if (line.contains ("://"))
                    list += line;   // a stream, or a file on another computer: kept as it is
                else
                    list += File.new_for_path (Path.is_absolute (line) ? line : Path.build_filename (dir, line)).get_path ();
                raw += line;
                above += before;
                before = "";
            }
            p.below = before;
            p.songs = list;
            p.raw = raw;
            p.above = above;
            return p;
        }

        /* Without the ones at places. A song's own lines (#EXT…) go with it, and a comment
         * stays where it is. */
        public void take (int[] places) {
            var gone = new bool[songs.length];
            foreach (var i in places)
                if (i >= 0 && i < gone.length)
                    gone[i] = true;
            string[] s = {}, r = {}, a = {};
            var left = "";
            for (var i = 0; i < gone.length; i++) {
                if (gone[i]) {
                    foreach (var line in above[i].split ("\n"))
                        if (line != "" && !line.has_prefix ("#EXT"))
                            left += line + "\n";
                    continue;
                }
                s += songs[i];
                r += raw[i];
                a += left + above[i];
                left = "";
            }
            below = left + below;
            songs = s;
            raw = r;
            above = a;
        }

        /* With these paths too, from place at on. */
        public void insert (int at, string[] paths) {
            string[] s = {}, r = {}, a = {};
            for (var i = 0; i <= songs.length; i++) {
                if (i == at.clamp (0, songs.length))
                    foreach (var path in paths) {
                        s += path;
                        r += "";
                        a += "";
                    }
                if (i < songs.length) {
                    s += songs[i];
                    r += raw[i];
                    a += above[i];
                }
            }
            songs = s;
            raw = r;
            above = a;
        }

        /* Every playlist in folder, A to Z by name. */
        public static Playlist[] read_all (string folder) {
            var found = new GenericArray<Playlist> ();
            try {
                var e = File.new_for_path (folder).enumerate_children ("standard::name,standard::type",
                                                                       FileQueryInfoFlags.NONE);
                FileInfo? info;
                while ((info = e.next_file ()) != null) {
                    var n = info.get_name ();
                    if (n.has_prefix (".") || info.get_file_type () != FileType.REGULAR || !is_playlist_name (n))
                        continue;
                    var p = read (Path.build_filename (folder, n));
                    if (p != null)
                        found.add (p);
                }
            } catch (Error e) {
            }
            found.sort ((a, b) => strcmp (a.name.casefold ().collate_key_for_filename (),
                                          b.name.casefold ().collate_key_for_filename ()));
            return found.data;
        }

        /* Why name can't be a playlist's, for the middle of a sentence ("": it can). */
        public static string fault (string name) {
            if (name.strip () == "")
                return "it needs a name";
            if ("/" in name)
                return "a name can't have a / in it";
            if (name.has_prefix ("."))
                return "a name can't start with a dot";
            return "";
        }

        /* A new, empty playlist called name in folder (made if it isn't there). */
        public static Playlist make (string folder, string name) throws Error {
            var why = fault (name);
            if (why != "")
                throw new IOError.INVALID_ARGUMENT (why);
            DirUtils.create_with_parents (folder, 0755);
            if (taken (folder, name))
                throw new IOError.EXISTS ("there's a playlist called %s already. Pick another name".printf (name));
            var p = new Playlist (Path.build_filename (folder, name + PLAYLIST_EXT));
            p.save (null);
            return p;
        }

        /* "New playlist", or "New playlist 2"… when it's taken. */
        public static string free_name (string folder) {
            var n = NEW_PLAYLIST;
            for (var k = 2; taken (folder, n); k++)
                n = "%s %d".printf (NEW_PLAYLIST, k);
            return n;
        }

        // a playlist of that name is there already, as .m3u8 or .m3u, case aside (but
        // the one at but: a playlist renamed to its own name in another case)
        static bool taken (string folder, string name, string? but = null) {
            var want = name.casefold ();
            try {
                var e = File.new_for_path (folder).enumerate_children ("standard::name", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                FileInfo? info;
                while ((info = e.next_file ()) != null) {
                    var n = info.get_name ();
                    if (is_playlist_name (n) && stem_of (n).make_valid ().casefold () == want && Path.build_filename (folder, n) != but)
                        return true;
                }
            } catch (Error e) {
            }
            return false;
        }

        /* The playlist called name now: its file renamed, its kind (.m3u8, .m3u) kept. */
        public void rename (string to) throws Error {
            var why = fault (to);
            if (why != "")
                throw new IOError.INVALID_ARGUMENT (why);
            var dir = Path.get_dirname (path);
            var file = Path.get_basename (path);
            var ext = file.substring (stem_of (file).length);
            var moved = Path.build_filename (dir, to + ext);
            if (moved == path)
                return;
            move (moved);
        }

        /* Its file called moved from now on, letter for letter (Undo: a name may be in any encoding). */
        public void move (string moved) throws Error {
            var name = stem_of (Path.get_basename (moved)).make_valid ();
            if (taken (Path.get_dirname (moved), name, path))
                throw new IOError.EXISTS ("there's a playlist called %s already. Pick another name".printf (name));
            if (FileUtils.rename (path, moved) != 0)
                throw new IOError.FAILED (strerror (errno));
            path = moved;
            folded = null;
        }

        /* Written whole, in one step. known gives what an #EXTINF line says of a song. */
        public void save (HashTable<string, Song>? known) throws Error {
            var dir = Path.get_dirname (path);
            var b = new StringBuilder ();
            put (b, head);
            for (var i = 0; i < songs.length; i++) {
                var s = songs[i];
                var song = known != null ? known[s] : null;
                foreach (var line in above[i].split ("\n"))
                    if (line != "" && !(song != null && line.has_prefix ("#EXTINF:")))
                        put (b, line + "\n");
                if (song != null) {
                    var who = song.who ();
                    var title = song.title != "" ? song.title : stem_of (Path.get_basename (s));
                    put (b, "#EXTINF:%lld,%s\n".printf (song.length > 0 ? (song.length + 500000) / 1000000 : -1,
                                                        who != "" ? who + " - " + title : title));
                }
                var line = raw[i];
                if (line == "") {
                    line = Path.is_absolute (s) ? relative (dir, s) : s;
                    if (line.has_prefix ("#") || line != line.strip () || "\n" in line || "\r" in line || line.contains ("://") && line != s)
                        line = File.new_for_path (s).get_uri ();   // it would be read back as something else
                    raw[i] = line;
                }
                put (b, line + "\n");
            }
            put (b, below);
            write (b.str);
        }

        // text, its lines ended as the file's are
        void put (StringBuilder b, string text) {
            if (eol == "\n")
                b.append (text);
            else
                foreach (var line in text.split ("\n"))
                    if (line != "")
                        b.append (line).append (eol);
        }

        /* The whole file, in one step: where a link goes (it stays one), and where it is when
         * it has a second name. One you made read-only stays as it is. */
        public void write (string text) throws Error {
            DirUtils.create_with_parents (Path.get_dirname (path), 0755);
            var real = Posix.realpath (path) ?? path;
            Posix.Stat st;
            var there = Posix.stat (real, out st) == 0;
            if (there && Posix.access (real, Posix.W_OK) != 0)
                throw new IOError.PERMISSION_DENIED ("it's read-only");
            if (there && st.st_nlink > 1)
                Leadfile.write_atomic (real, text);
            else
                FileUtils.set_contents (real, text);
            this.text = text;
        }

        // path as seen from the folder dir: ../Abba/Gold/one.flac (as it is, with only / shared)
        static string relative (string dir, string path) {
            var a = dir.split ("/");
            var b = path.split ("/");
            var i = 0;
            while (i < a.length && i < b.length - 1 && a[i] == b[i])
                i++;
            if (i <= 1)
                return path;
            string[] parts = {};
            for (var j = i; j < a.length; j++)
                if (a[j] != "")
                    parts += "..";
            for (var j = i; j < b.length; j++)
                parts += b[j];
            return string.joinv ("/", parts);
        }

        static bool is_playlist_name (string n) {
            var low = Common.lower (n);
            return low.has_suffix (PLAYLIST_EXT) || low.has_suffix (".m3u");
        }

        static string stem_of (string n) {
            var low = Common.lower (n);
            if (low.has_suffix (PLAYLIST_EXT))
                return n.substring (0, n.length - PLAYLIST_EXT.length);
            if (low.has_suffix (".m3u"))
                return n.substring (0, n.length - 4);
            return n;
        }
    }
}
