/* groups.vala — the songs by artist and by album, for Music's Artists and Albums views.
 *
 *   var g = new Library.Groups (songs, root)   songs as scan () gives them, root their folder
 *   g.artists        A to Z, Unknown artist last; each with its albums, A to Z
 *   g.albums         A to Z by name, then by artist; Unknown album last
 *   g.album_of (i)   song i's album (an index into albums); its artist is the album's
 *
 * An album's artist is its album artist, else its artist, so a compilation stays whole
 * under one name; a song with neither is Unknown artist's. Names alike, case aside, are
 * one artist (or album), named as most of its songs name it. An album is its tag, else the
 * folder it's in (as the list's order takes it), else, in the music folder itself,
 * Unknown album. An album's songs keep the list's order: disc, track, then name. */
namespace Library {

    public const string UNKNOWN_ARTIST = "Unknown artist";
    public const string UNKNOWN_ALBUM = "Unknown album";

    public class Album : Object {
        public string name = "";
        public string artist = "";     // who it's by, as the Artists view names them
        public int artist_index = -1;  // into Groups.artists
        public int[] songs = {};       // its songs, in its order (indices into the list)
        public bool unknown;           // no tag, and no folder of its own
        internal Array<int> gathered = new Array<int> ();
        internal Spelling spelling = new Spelling ();
        internal Artist by;
        internal string order = "";
        string? folded = null;

        internal Album (Artist by, bool unknown) {
            this.by = by;
            this.unknown = unknown;
        }

        /* Every word of query in its name or its artist, case aside. */
        public bool matches (string query) {
            if (folded == null)
                folded = (name + "\n" + artist).casefold ();
            return Common.every_word (folded, query);
        }
    }

    public class Artist : Object {
        public string name = "";
        public bool unknown;           // no artist tag on its songs
        public int[] albums = {};      // indices into Groups.albums, A to Z
        public int songs = 0;
        internal Array<int> gathered = new Array<int> ();
        internal Spelling spelling = new Spelling ();
        string? folded = null;

        internal Artist (bool unknown) {
            this.unknown = unknown;
        }

        public bool matches (string query) {
            if (folded == null)
                folded = name.casefold ();
            return Common.every_word (folded, query);
        }
    }

    public class Groups : Object {
        public Artist[] artists = {};
        public Album[] albums = {};
        int[] album_at = {};   // a song's album (into albums)

        public Groups (Song[] songs, string root) {
            var by_artist = new HashTable<string, Artist> (str_hash, str_equal);
            var by_album = new HashTable<string, Album> (str_hash, str_equal);
            var made_artists = new GenericArray<Artist> ();
            var made_albums = new GenericArray<Album> ();
            var of_song = new Album[songs.length];
            for (var i = 0; i < songs.length; i++) {
                var s = songs[i];
                var who = s.album_artist != "" ? s.album_artist : s.artist;
                var artist_key = who.casefold ();
                var artist = by_artist[artist_key];
                if (artist == null) {
                    artist = new Artist (who == "");
                    by_artist[artist_key] = artist;
                    made_artists.add (artist);
                }
                artist.spelling.saw (who != "" ? who : UNKNOWN_ARTIST);
                artist.songs++;
                var folder = folder_in (Path.get_dirname (s.path), root);
                string name, album_key;
                if (s.album != "") {
                    name = s.album;
                    album_key = artist_key + "\x01" + s.album.casefold ();
                } else {
                    name = folder != "" ? Path.get_basename (folder).make_valid () : UNKNOWN_ALBUM;
                    album_key = artist_key + "\x02" + folder;   // a folder's own: two named alike stay two
                }
                var album = by_album[album_key];
                if (album == null) {
                    album = new Album (artist, s.album == "" && folder == "");
                    by_album[album_key] = album;
                    made_albums.add (album);
                }
                album.spelling.saw (name);
                album.gathered.append_val (i);
                of_song[i] = album;
            }
            foreach (var a in made_artists.data)
                a.name = a.spelling.best;
            foreach (var a in made_albums.data) {
                a.name = a.spelling.best;
                a.artist = a.by.name;
                a.order = a.name.casefold ().collate_key_for_filename () + "\x01"
                          + a.artist.casefold ().collate_key_for_filename ();
            }
            made_albums.sort ((a, b) => a.unknown != b.unknown ? (a.unknown ? 1 : -1) : strcmp (a.order, b.order));
            made_artists.sort ((a, b) => {
                if (a.unknown != b.unknown)
                    return a.unknown ? 1 : -1;
                return strcmp (a.name.casefold ().collate_key_for_filename (),
                               b.name.casefold ().collate_key_for_filename ());
            });
            artists = made_artists.data;
            albums = made_albums.data;
            var artist_at = new HashTable<Artist, int> (direct_hash, direct_equal);
            for (var a = 0; a < artists.length; a++)
                artist_at[artists[a]] = a;
            var album_index = new HashTable<Album, int> (direct_hash, direct_equal);
            for (var a = 0; a < albums.length; a++) {
                album_index[albums[a]] = a;
                albums[a].artist_index = artist_at[albums[a].by];
                albums[a].by.gathered.append_val (a);   // albums are A to Z already: so are each artist's
            }
            foreach (var a in albums)
                a.songs = a.gathered.data;
            foreach (var a in artists)
                a.albums = a.gathered.data;
            album_at = new int[songs.length];
            for (var i = 0; i < songs.length; i++)
                album_at[i] = album_index[of_song[i]];
        }

        /* Song i's album, an index into albums (-1: no such song). */
        public int album_of (int song) {
            return song >= 0 && song < album_at.length ? album_at[song] : -1;
        }

        /* Song i's artist, an index into artists (-1: no such song). */
        public int artist_of (int song) {
            var a = album_of (song);
            return a >= 0 ? albums[a].artist_index : -1;
        }
    }

    /* The name most songs give a thing (the first of those, at a tie). */
    internal class Spelling : Object {
        public string best = "";
        int most = 0;
        HashTable<string, int> seen = new HashTable<string, int> (str_hash, str_equal);

        public void saw (string name) {
            var n = seen[name] + 1;
            seen[name] = n;
            if (n > most) {
                most = n;
                best = name;
            }
        }
    }
}
