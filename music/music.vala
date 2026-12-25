/* music.vala — Music (bin/music), hyppuccin's own music player in the terminal:
 * DESIGN.md › Make it simple, one job: it plays your music.
 *
 *   music          the songs in your music folder (library.vala), as an album plays them;
 *                  it opens on the song it was on, paused where it was
 *   music FOLDER   the songs in FOLDER and its folders, played from the first
 *   music FILE     FILE, and the songs after it in its folder
 *
 * The list is a Menu in terminal cells: a search field that counts, the songs, Enter
 * plays the chosen one and the list on from it. Four views, Linked pills beside the
 * search field, Tab goes through them: All (the songs), Artists (Enter opens one: its
 * albums, then an album: its songs), Albums and Playlists (your own, in your music
 * folder only). Esc goes back up, and the box's title says where it is (Abba · Gold).
 *
 * Playlists are .m3u8 files in the music folder's Playlists folder (playlists.vala).
 * F7 makes one and F2 renames it, the name typed in its row, as Files names a folder.
 * Ctrl + C copies the chosen or marked rows' songs (an artist's, an album's, a
 * playlist's), Ctrl + V pastes them after a playlist's chosen song, Ctrl + X and
 * Ctrl + V move them, Delete takes them out of it, or a playlist to the Trash; Insert
 * and Shift + an arrow mark. Each change is written at once, and Ctrl + Z undoes it,
 * Ctrl + Y does it again. Under the songs, what plays: its title,
 * artist and album, and where it is on a Slider, which a click moves. Space plays or
 * pauses, Left and Right go back and on 10 seconds, Alt + Left and Alt + Right to the
 * previous and next song. The last line is the Key bar, and F1 shows every key; both
 * come from one table (Tui.Keys). It plays only while it's open: Esc, or the window
 * closing, stops the music, and it remembers the song and where (state.vala).
 *
 * The sound is GStreamer's (player.vala); the desktop sees it through MPRIS
 * (mpris.vala): the bar's now-playing item, the media drawer and the media keys.
 * tests/music_test.vala checks it end to end, in pseudo-terminals, playing into a silent
 * sink; tests/music_core_test.vala checks the parts. */
namespace Music {

    const string HELP = """music plays your music, in the terminal.

  music          the songs in your music folder: type to find one, Enter plays it
  music FOLDER   the songs in FOLDER and the folders in it, from the first
  music FILE     FILE, then the songs after it in its folder
  music --help   this text

Your music folder is ~/Music, or the one chosen in Settings → Default apps. Tab
shows all the songs, the artists, the albums or your playlists. Enter opens an
artist, an album or a playlist, and Esc goes back. Space plays or pauses, Left and
Right go back and on 10 seconds, and Alt + Left and Alt + Right go to the previous
and next song. Esc closes Music, and the music stops. Next time it opens on that
song, paused where it was. F1 shows every key.

F7 makes a playlist and F2 renames it. Ctrl + C copies a song, an artist, an
album or a playlist, and Ctrl + V pastes the songs into a playlist. Delete takes
them out again. Playlists are .m3u8 files in the Playlists folder in your music
folder, and other players read them too.

The bar's now-playing item and the media keys work it too.""";

    const unichar PLAY_GLYPH = 0xF040A;    // play, as the bar's media buttons (Media.PLAY)
    const unichar PAUSE_GLYPH = 0xF03E4;   // pause (Media.PAUSE)
    const int64 SKIP = 10 * TimeSpan.SECOND;
    const int64 RESTART_AFTER = 3 * TimeSpan.SECOND;   // Previous, further in than this: the song's start
    const int TICK = 500;                  // ms between redraws while it plays: the time and its Slider
    const int SAVE_EVERY = 10;             // s between saves of where it is, while it plays
    const int READING_AFTER = 300;         // ms before "Reading your music…" shows
    const int64 MULTI_CLICK = 400000;      // µs: a double click
    const int WHEEL_ROWS = 3;
    const int FIELD_ROOM = 24;             // cells a search field keeps beside the views' pills

    enum View { ALL, ARTISTS, ALBUMS, PLAYLISTS }    // in VIEWS' order (state.vala)
    const string[] VIEW_NAMES = {"All", "Artists", "Albums", "Playlists"};
    enum Kind { SONGS, ARTISTS, ALBUMS, PLAYLISTS }  // what a list's rows are
    enum Naming { NONE, NEW, RENAME }                // a playlist's name being typed

    /* A view's place, kept while another one is shown. */
    class Place : Object {
        public int artist = -1;
        public int album = -1;
        public string? playlist = null;   // the playlist open, by its file
        public int item = -1;             // the chosen row's key (row_key)
    }

    /* A change to the playlists, which Ctrl + Z undoes and Ctrl + Y does again. */
    class Change : Object {
        public enum What { SONGS, MADE, RENAMED, TRASHED }
        public What what;
        public string said;                      // what the status line said of it
        public string undid = "";                // SONGS: and what it says when it's undone
        public string path = "";                 // the playlist's file (RENAMED: its new one)
        public string was = "";                  // RENAMED: its file before
        public string before = "";               // SONGS: the file before, letter for letter, and after
        public string after = "";
        public int[] cut = {};                   // SONGS: what Ctrl + X took with it, for Ctrl + V
        public int[] moved = {};                 // SONGS: the cut songs a Ctrl + V put here
        public string[] paths = {};              // TRASHED: the playlists' files
        public Trash.Trashed[] trashed = {};     // and where they went

        public Change (What what, string said) {
            this.what = what;
            this.said = said;
        }
    }

    class App : Object, Controls {
        MainLoop loop = new MainLoop ();
        Tui.Terminal? term = null;
        Tui.Screen screen;
        Tui.Keys keys = new Tui.Keys ();
        bool wants_play = false;   // it was playing, not paused: so is what follows a song that fails
        Tui.KeyRow[] list_bar = {};
        Tui.KeyRow[] sheet_bar = {};
        Tui.KeyRow[] playlists_bar = {};
        Tui.KeyRow[] marked_bar = {};
        Tui.KeyRow[] naming_bar = {};
        Tui.KeyRow all_keys;
        Tui.Cheatsheet? sheet = null;
        Notes.Field find = new Notes.Field ();
        string status_text = "";
        Tui.Tone status_tone = Tui.Tone.MUTED;

        Player player;
        Mpris? mpris = null;
        State state;

        string folder;               // where the songs come from
        bool deep;                   // and the folders in it
        string? named = null;        // a song given: played once the list is read
        bool from_folder = false;    // a folder given: played from its first song
        bool own_folder;             // the music folder: nothing given
        Library.Song[] songs = {};
        Library.Groups groups = new Library.Groups ({}, "");
        View view = View.ALL;
        int artist = -1;             // the artist opened (into groups.artists), in Artists
        int album = -1;              // the album opened (into groups.albums)
        Place[] places = {new Place (), new Place (), new Place (), new Place ()};   // each view's, while it isn't shown
        Library.Playlist[] playlists = {};
        int playlist = -1;           // the playlist open (into playlists), in Playlists
        int[] shown_entry = {};      // in a playlist: each row's place in it
        HashTable<string, Library.Song> by_path = new HashTable<string, Library.Song> (str_hash, str_equal);
        HashTable<string, int> index_at = new HashTable<string, int> (str_hash, str_equal);   // a song's index, by its path
        HashTable<string, int> left_at = new HashTable<string, int> (str_hash, str_equal);    // where a playlist was left
        GenericSet<string> marks = new GenericSet<string> (str_hash, str_equal);   // the marked rows' keys
        int[] copied = {};           // the songs Ctrl + C or Ctrl + X took
        bool cut_pending = false;    // Ctrl + X took them: one paste moves them
        Files.Clip clip = new Files.Clip ();   // the desktop's, for a name's Ctrl + V
        bool desktop_paste = Files.Clip.desktop_clipboard ("wl-paste");
        string own_text = "";        // what a name's Ctrl + C or Ctrl + X took
        bool shift_run = false;      // Shift + an arrow, the last key: its run marks (or unmarks) on
        bool shift_marks = true;
        GenericArray<Change> done = new GenericArray<Change> ();
        GenericArray<Change> undone = new GenericArray<Change> ();
        bool status_undo = false;    // Undo follows the status line
        int undo_x = -1;             // where it was drawn, for a click on it
        Naming naming = Naming.NONE;
        Notes.Field name_field = new Notes.Field ();
        uint names = 0;              // how often it was opened: a paste that comes late goes only where it was asked
        int pasting = 0;             // pastes on their way into it
        bool enter_waits = false;    // Enter was pressed meanwhile
        int name_x = -1;             // the name field's cursor, as drawn
        int name_y = -1;
        int[] pills = {};            // where the views' pills were drawn, for a click on one
        bool read = false;           // the list is read
        bool reading_shown = false;
        bool view_picked = false;    // you went to a view before the list was read: it stays
        Cancellable reading = new Cancellable ();
        int[] shown = {};            // the rows the find finds: songs, artists or albums (kind ())
        int chosen = 0;              // the chosen row (into shown)
        int top = 0;
        int[] queue = {};            // what plays, in order (indices into songs)
        int at = -1;                 // the song playing in queue (-1: none)
        string art = "";
        uint tick = 0;
        int ticks = 0;
        int64 click_time = 0;
        int click_y = -1;
        int slider_x = -1;           // where the time line (a Slider) was drawn, for a click on it
        int slider_w = 0;
        int slider_y = -1;

        public App (string folder, bool deep, string? named, bool from_folder) throws Error {
            this.folder = folder;
            this.deep = deep;
            this.named = named;
            this.from_folder = from_folder;
            own_folder = named == null && !from_folder;
            Gst.Element? sink = null;
            var test_sink = Environment.get_variable ("MUSIC_TEST_SINK");   // the checks' silent sink
            if (test_sink != null && test_sink != "")
                sink = Gst.parse_bin_from_description (test_sink, true);
            player = new Player (sink);
            state = State.load ();
            player.volume = state.volume;
            player.started.connect (on_started);
            player.ended.connect (on_ended);
            player.failed.connect (on_failed);
            player.again.connect (() => { player.next = gapless_next (); });
            player.seeked.connect ((at) => {
                if (mpris != null)
                    mpris.moved (at);
            });
            player.notify["mode"].connect (on_mode);
            make_keys ();
        }

        public int run () {
            term = new Tui.Terminal ();
            try {
                term.start ();
            } catch (IOError e) {
                printerr ("music: needs a terminal. Open it in kitty, or run it from one.\n");
                return 1;
            }
            screen = new Tui.Screen (term.width, term.height);
            // TagLib writes what it makes of a damaged file to stderr, the screen: not while it's Music's
            var saved_err = Posix.dup (2);
            var nothing = Posix.open ("/dev/null", Posix.O_WRONLY);
            if (nothing >= 0) {
                Posix.dup2 (nothing, 2);
                Posix.close (nothing);
            }
            term.key.connect (on_key);
            term.resized.connect ((w, h) => {
                screen.resize (w, h);
                draw ();
            });
            term.ending.connect ((sig) => {   // the window closed, or a signal: the place kept
                remember ();
                player.stop ();
            });
            mpris = new Mpris (this);
            announce ();
            start_reading ();
            draw ();
            loop.run ();
            reading.cancel ();
            term.stop ();
            if (saved_err >= 0) {
                Posix.dup2 (saved_err, 2);
                Posix.close (saved_err);
            }
            return 0;
        }

        // ── The list ──

        void start_reading () {
            Timeout.add (READING_AFTER, () => {
                if (!read) {
                    reading_shown = true;
                    draw ();
                }
                return Source.REMOVE;
            });
            var where = folder;
            var all = deep;
            var stop = reading;
            new Thread<bool> ("music-library", () => {
                var found = Library.scan (where, all, stop);
                var grouped = new Library.Groups (found, where);
                var box = new Found (found, grouped);
                Idle.add (() => {
                    if (!stop.is_cancelled ())
                        list_read (box.songs, box.groups);
                    return Source.REMOVE;
                });
                return true;
            });
        }

        void list_read (Library.Song[] found, Library.Groups grouped) {
            songs = found;
            groups = grouped;
            for (var i = 0; i < songs.length; i++) {
                by_path[songs[i].path] = songs[i];
                index_at[songs[i].path] = i;
            }
            reload_playlists ();
            read = true;
            if (own_folder && !view_picked)   // the view it was in; a folder or a file given: its songs
                for (var v = 0; v < views (); v++)
                    if (VIEWS[v] == state.view)
                        view = (View) v;
            refill (-1);
            if (named != null) {
                var named_was = named;
                var i = index_of_path (named);
                named = null;
                if (i >= 0) {
                    choose_for_song (i);
                    play_list (all_songs (), i, 0, true);
                } else
                    say ("Couldn't play %s: it isn't a song.".printf (Path.get_basename (named_was).make_valid ()), Tui.Tone.ERROR);
            } else if (from_folder) {
                if (songs.length > 0)
                    play_list (all_songs (), 0, 0, true);
            } else if (state.song != "") {   // where it was: the song, paused there
                var i = index_of_path (state.song);
                if (i >= 0) {
                    choose_for_song (i);
                    play_list (all_songs (), i, state.at, false);
                }
            }
            draw ();
        }

        int[] all_songs () {
            var all = new int[songs.length];
            for (var i = 0; i < songs.length; i++)
                all[i] = i;
            return all;
        }

        int index_of_path (string path) {
            return index_at.contains (path) ? index_at[path] : -1;
        }

        /* How many views there are: Playlists only in your own music folder's Music. */
        int views () {
            return own_folder ? VIEW_NAMES.length : VIEW_NAMES.length - 1;
        }

        /* What the rows are: in All, an album and a playlist, songs; the artists, the
         * albums (all of them, or an artist's), or the playlists. */
        Kind kind () {
            if (view == View.PLAYLISTS)
                return playlist >= 0 ? Kind.SONGS : Kind.PLAYLISTS;
            if (view == View.ALL || album >= 0)
                return Kind.SONGS;
            return view == View.ARTISTS && artist < 0 ? Kind.ARTISTS : Kind.ALBUMS;
        }

        bool in_playlist () {
            return view == View.PLAYLISTS && playlist >= 0;
        }

        string playlists_folder () {
            return Library.Playlist.folder (folder);
        }

        /* The playlists read again (after a change here, or another program's); the one
         * open stays open, by its file (gone: the list of them). */
        void reload_playlists () {
            string? open = playlist >= 0 ? playlists[playlist].path : null;
            playlists = own_folder ? Library.Playlist.read_all (playlists_folder ()) : new Library.Playlist[0];
            playlist = -1;
            for (var p = 0; open != null && p < playlists.length; p++)
                if (playlists[p].path == open)
                    playlist = p;
        }

        int playlist_at (string path) {
            for (var p = 0; p < playlists.length; p++)
                if (playlists[p].path == path)
                    return p;
            return -1;
        }

        // a row's key: in a playlist its place there (a song can be in it twice), else its item
        int row_key (int r) {
            if (r < 0 || r >= shown.length)
                return -1;
            return in_playlist () ? shown_entry[r] : shown[r];
        }

        // the playlist's songs the list knows, as rows: their indices, and places in it
        void playlist_rows (Library.Playlist p, string q, out int[] rows, out int[] places) {
            int[] r = {}, e = {};
            for (var i = 0; i < p.songs.length; i++) {
                var song = index_of_path (p.songs[i]);
                if (song >= 0 && (q == "" || songs[song].matches (q))) {
                    r += song;
                    e += i;
                }
            }
            rows = r;
            places = e;
        }

        /* The rows again, for what the find holds; the chosen row stays on keep (a song,
         * an artist or an album, as kind () says), else on the first. */
        void refill (int keep) {
            int[] rows = {};
            int[] places_in = {};
            var q = find.value.strip ();
            switch (kind ()) {
            case Kind.SONGS:
                if (in_playlist ()) {
                    playlist_rows (playlists[playlist], q, out rows, out places_in);
                } else if (album >= 0) {
                    foreach (var i in groups.albums[album].songs)
                        if (q == "" || songs[i].matches (q))
                            rows += i;
                } else {
                    for (var i = 0; i < songs.length; i++)
                        if (q == "" || songs[i].matches (q))
                            rows += i;
                }
                break;
            case Kind.ARTISTS:
                for (var a = 0; a < groups.artists.length; a++)
                    if (q == "" || groups.artists[a].matches (q))
                        rows += a;
                break;
            case Kind.PLAYLISTS:
                for (var p = 0; p < playlists.length; p++)
                    if (q == "" || playlists[p].matches (q))
                        rows += p;
                break;
            default:
                if (artist >= 0) {
                    foreach (var a in groups.artists[artist].albums)
                        if (q == "" || groups.albums[a].matches (q))
                            rows += a;
                } else {
                    for (var a = 0; a < groups.albums.length; a++)
                        if (q == "" || groups.albums[a].matches (q))
                            rows += a;
                }
                break;
            }
            shown = rows;
            shown_entry = places_in;
            chosen = 0;
            top = 0;
            for (var r = 0; keep >= 0 && r < shown.length; r++)
                if (row_key (r) == keep)
                    chosen = r;
        }

        // the level changed: marks and the find were the last one's
        void new_level () {
            find.set_value ("");
            marks.remove_all ();
        }

        // the chosen row's song, artist or album (-1: none)
        int chosen_item () {
            return chosen >= 0 && chosen < shown.length ? shown[chosen] : -1;
        }

        Library.Song? chosen_song () {
            return kind () == Kind.SONGS && chosen_item () >= 0 ? songs[chosen_item ()] : null;
        }

        int chosen_index () {
            return kind () == Kind.SONGS ? chosen_item () : -1;
        }

        /* Whether the row item holds song: it's the song, or its artist, album or
         * playlist has it. */
        bool holds (int item, int song) {
            if (item < 0 || song < 0)
                return false;
            switch (kind ()) {
            case Kind.SONGS:
                return item == song;
            case Kind.ARTISTS:
                return groups.artist_of (song) == item;
            case Kind.PLAYLISTS:
                return songs[song].path in playlists[item].songs;
            default:
                return groups.album_of (song) == item;
            }
        }

        /* The row that holds song chosen, when there's one: the chosen one, or the first
         * after it (a playlist can hold a song twice, and two can hold the same). */
        void choose_for_song (int song) {
            for (var n = 0; n < shown.length; n++) {
                var r = (chosen + n) % shown.length;
                if (holds (shown[r], song)) {
                    chosen = r;
                    return;
                }
            }
        }

        /* Into the chosen artist (its albums), album or playlist (their songs). */
        void open_chosen () {
            var item = chosen_item ();
            if (item < 0)
                return;
            switch (kind ()) {
            case Kind.ARTISTS:
                artist = item;
                break;
            case Kind.ALBUMS:
                album = item;
                break;
            case Kind.PLAYLISTS:
                playlist = item;
                break;
            default:
                return;
            }
            new_level ();
            var path = in_playlist () ? playlists[playlist].path : "";
            if (in_playlist () && left_at.contains (path)) {   // where it was left
                refill (left_at[path]);
                return;
            }
            refill (-1);
            choose_for_song (current_index ());   // what plays, when it's in here
        }

        /* Back up a level, the row it came from chosen (false: it's at the top). */
        bool back () {
            int came;
            if (playlist >= 0) {
                left_at[playlists[playlist].path] = row_key (chosen);
                came = playlist;
                playlist = -1;
            } else if (album >= 0) {
                came = album;
                album = -1;
            } else if (artist >= 0) {
                came = artist;
                artist = -1;
            } else {
                return false;
            }
            new_level ();
            refill (came);
            return true;
        }

        /* Another view, where it was left (the first time: on what plays). Playlists are
         * read again: another program may have changed them. */
        void show_view (View to) {
            if (to == view)
                return;
            var was = places[view];
            was.artist = artist;
            was.album = album;
            was.playlist = playlist >= 0 ? playlists[playlist].path : null;
            was.item = row_key (chosen);
            view = to;
            view_picked = true;
            var place = places[to];
            artist = place.artist;
            album = place.album;
            playlist = -1;
            if (to == View.PLAYLISTS) {
                reload_playlists ();
                if (place.playlist != null)
                    playlist = playlist_at (place.playlist);
            }
            new_level ();
            refill (place.item);
            if (place.item < 0)
                choose_for_song (current_index ());
        }


        // ── Playing ──

        Library.Song? current () {
            return at >= 0 && at < queue.length ? songs[queue[at]] : null;
        }

        int current_index () {
            return at >= 0 && at < queue.length ? queue[at] : -1;
        }

        /* list from its song number i, from µs into it, playing or paused there. */
        void play_list (int[] list, int i, int64 from, bool play) {
            queue = list;
            go (i, from, play);
        }

        void go (int i, int64 from, bool play) {
            at = i;
            var s = current ();
            if (s == null)
                return;
            player.load (s.uri (), from, play);
            now_playing (from);
            draw ();   // asked from the bus too, where no key draws after it
        }

        /* The song changed: its cover, the place kept (from where it starts: at the
         * gapless step, the player still says where the last one was). */
        void now_playing (int64 from = 0) {
            var s = current ();
            art = s != null ? cover (s.path) : "";
            player.next = gapless_next ();
            remember (from);
            announce ();
        }

        /* The song after this one, handed over to follow it with no gap, when it looks
         * sound: TagLib read its length, and it's there. One that isn't plays after a
         * moment's gap (on_ended), so its failing can't cut this one short. */
        string? gapless_next () {
            if (!has_next ())
                return null;
            var n = songs[queue[at + 1]];
            return n.length > 0 && FileUtils.test (n.path, FileTest.IS_REGULAR) ? n.uri () : null;
        }

        void on_started (string uri, bool follows) {
            if (!follows)
                return;   // the song loaded began
            for (var q = at + 1; q < queue.length; q++) {   // a song after it, gapless (a short one in between may be gone already)
                if (songs[queue[q]].uri () != uri)
                    continue;
                // the chosen row goes on with it, but never from under a name being typed
                var follow = naming == Naming.NONE && holds (chosen_item (), current_index ());
                at = q;
                if (follow)
                    choose_for_song (current_index ());
                now_playing ();
                draw ();
                return;
            }
        }

        /* A song played to its end with nothing handed over after it: the next one, or,
         * at the list's end, it stops on its last song. */
        void on_ended () {
            if (has_next ()) {
                go (at + 1, 0, true);
                return;
            }
            remember (0);
            announce ();
            draw ();
        }

        void on_failed (string uri, string why) {
            var i = -1;   // its place: this song's, or one after it (it can be in the list twice)
            for (var q = int.max (at, 0); q < queue.length && i < 0; q++)
                if (songs[queue[q]].uri () == uri)
                    i = q;
            var name = i >= 0 ? songs[queue[i]].title : Path.get_basename (File.new_for_uri (uri).get_path () ?? uri);
            say ("Couldn't play %s: %s.".printf (name, why), Tui.Tone.ERROR);
            if (i >= 0 && i + 1 < queue.length) {   // on to the next song
                go (i + 1, 0, wants_play);
            } else {
                if (i >= 0)
                    at = i;
                announce ();
            }
            draw ();
        }

        void on_mode () {
            if (player.mode != Mode.STOPPED)
                wants_play = player.mode == Mode.PLAYING;
            if (player.mode == Mode.PLAYING) {
                if (tick == 0)
                    tick = Timeout.add (TICK, on_tick);
            } else {
                if (tick != 0) {
                    Source.remove (tick);
                    tick = 0;
                }
                if (player.mode == Mode.PAUSED)
                    remember ();
            }
            announce ();
            draw ();
        }

        bool on_tick () {
            if (++ticks % (SAVE_EVERY * 1000 / TICK) == 0)
                remember ();
            draw ();
            return Source.CONTINUE;
        }

        /* The song and where (from: µs into it; -1: where the player is), for next time. */
        void remember (int64 from = -1) {
            var s = current ();
            if (s != null) {
                state.song = s.path;
                state.at = from >= 0 ? from : player.mode == Mode.STOPPED ? 0 : player.position ();
            }
            state.volume = player.volume;
            if (own_folder && read)   // until then it's still where it opened
                state.view = VIEWS[view];
            state.save ();
        }

        /* The desktop told (MPRIS). */
        void announce () {
            if (mpris == null)
                return;
            var s = current ();
            var length = s == null ? 0 : player.duration () > 0 ? player.duration () : s.length;
            mpris.show (s == null ? Mode.STOPPED : player.mode, s, at, length, art, s != null,
                        at >= 0 && at + 1 < queue.length, player.volume);
        }

        bool has_next () {
            return at >= 0 && at + 1 < queue.length;
        }

        // Controls: what the keys, and the bus, ask

        public void go_next () {
            if (!has_next ())
                return;
            go (at + 1, 0, player.mode != Mode.PAUSED);
        }

        public void go_previous () {
            if (current () == null)
                return;
            if (player.position () > RESTART_AFTER || at == 0)
                player.seek (0);
            else
                go (at - 1, 0, player.mode != Mode.PAUSED);
        }

        public void play () {
            if (current () == null)
                play_chosen ();
            else
                player.play ();
        }

        public void pause () {
            player.pause ();
        }

        public void toggle () {
            if (current () == null)
                play_chosen ();
            else
                player.toggle ();
        }

        public void stop () {
            remember ();
            player.stop ();
        }

        public void seek_to (int64 at) {
            player.seek (at);
            draw ();
        }

        public int64 position () {
            return player.position ();
        }

        public void set_volume (double v) {
            player.volume = v;
            announce ();
        }

        public void quit () {
            remember ();
            player.stop ();
            loop.quit ();
        }

        /* The chosen song, and the rows shown on from it. */
        void play_chosen () {
            if (chosen_song () == null)
                return;
            play_list (shown, chosen, 0, true);
        }

        void skip (int64 by) {
            if (current () == null)
                return;
            var length = player.duration ();
            var to = player.position () + by;
            if (length > 0 && to >= length) {   // past its end: the next song
                if (has_next ())
                    go_next ();
                return;
            }
            player.seek (int64.max (to, 0));
        }

        void say (string text, Tui.Tone tone = Tui.Tone.MUTED) {
            status_text = text;
            status_tone = tone;
            status_undo = false;   // say_done () adds it
        }

        // ── Playlists: marks, copy and paste, names, the Trash, Undo ──

        string mark_key (int r) {
            return row_key (r).to_string ();
        }

        bool marked (int r) {
            return marks.contains (mark_key (r));
        }

        void toggle_mark (int r) {
            if (r < 0 || r >= shown.length)
                return;
            var key = mark_key (r);
            if (marks.contains (key))
                marks.remove (key);
            else
                marks.add (key);
        }

        /* The rows a key works on: the marked ones shown, or the chosen one. */
        int[] targets () {
            int[] rows = {};
            if (marks.length > 0) {
                for (var r = 0; r < shown.length; r++)
                    if (marked (r))
                        rows += r;
                return rows;
            }
            if (chosen >= 0 && chosen < shown.length)
                rows += chosen;
            return rows;
        }

        // the songs of the rows: a song's, an artist's (album by album), an album's, a playlist's
        int[] songs_of (int[] rows) {
            int[] out_ = {};
            var k = kind ();
            foreach (var r in rows) {
                var item = shown[r];
                switch (k) {
                case Kind.SONGS:
                    out_ += item;
                    break;
                case Kind.ARTISTS:
                    foreach (var a in groups.artists[item].albums)
                        foreach (var i in groups.albums[a].songs)
                            out_ += i;
                    break;
                case Kind.ALBUMS:
                    foreach (var i in groups.albums[item].songs)
                        out_ += i;
                    break;
                default:
                    foreach (var path in playlists[item].songs) {
                        var i = index_of_path (path);
                        if (i >= 0)
                            out_ += i;
                    }
                    break;
                }
            }
            return out_;
        }

        // "One", or "3 songs"
        string songs_words (int[] list) {
            return list.length == 1 ? songs[list[0]].title : "%d songs".printf (list.length);
        }

        void say_done (Change c) {
            done.add (c);
            undone.remove_range (0, undone.length);
            say (c.said);
            status_undo = true;
        }

        void copy_songs () {
            var list = songs_of (targets ());
            if (list.length == 0) {
                say ("No songs to copy.");
                return;
            }
            copied = list;
            cut_pending = false;
            marks.remove_all ();
            say (in_playlist () ? "Copied %s.".printf (songs_words (list))
                                : "Copied %s. Ctrl + V in a playlist pastes %s.".printf (songs_words (list),
                                                                                        list.length == 1 ? "it" : "them"));
        }

        bool same_songs (string[] a, string[] b) {
            if (a.length != b.length)
                return false;
            for (var i = 0; i < a.length; i++)
                if (a[i] != b[i])
                    return false;
            return true;
        }

        /* The open playlist's songs now: written, kept for Undo, and said. When another
         * program wrote it since it was read, nothing changes, and it's read again. */
        bool change_songs (int[] gone, int at, string[] more, string said, string undid, int keep) {
            var was = playlists[playlist];
            var p = Library.Playlist.read (was.path);
            if (p == null || !same_songs (p.songs, was.songs)) {
                reload_playlists ();
                marks.remove_all ();
                refill (-1);
                say (p == null ? cant_read (was.path).message + "."
                               : "%s changed on disk, so it was read again. Try once more.".printf (was.name), Tui.Tone.ERROR);
                return false;
            }
            playlists[playlist] = p;
            var c = new Change (Change.What.SONGS, said);
            c.undid = undid;
            c.path = p.path;
            c.before = p.text;
            p.take (gone);
            p.insert (at, more);
            if (!save (p)) {
                reload_playlists ();
                refill (row_key (chosen));
                return false;
            }
            c.after = p.text;
            marks.remove_all ();
            refill (keep);
            say_done (c);
            return true;
        }

        // why the playlist at path couldn't be read: gone, or not
        Error cant_read (string path) {
            if (FileUtils.test (path, FileTest.EXISTS))
                return new IOError.FAILED ("%s can't be read".printf (name_of (path)));
            return new IOError.NOT_FOUND ("%s isn't there any more".printf (name_of (path)));
        }

        bool save (Library.Playlist p) {
            try {
                p.save (by_path);
                return true;
            } catch (Error e) {
                say ("Couldn't save %s: %s.".printf (p.name, e.message), Tui.Tone.ERROR);
                return false;
            }
        }

        // the rows' places in the open playlist
        int[] entries_of (int[] rows) {
            int[] list = {};
            foreach (var r in rows)
                list += shown_entry[r];
            return list;
        }

        void cut_songs () {
            var rows = targets ();
            if (!in_playlist () || rows.length == 0)
                return;
            var list = songs_of (rows);
            var first = rows[0];
            var name = playlists[playlist].name;
            if (!change_songs (entries_of (rows), 0, {}, "Cut %s from %s. Ctrl + V pastes %s.".printf (songs_words (list), name,
                                                                                        list.length == 1 ? "it" : "them"),
                               "Put %s back in %s.".printf (songs_words (list), name), -1))
                return;
            copied = list;
            cut_pending = true;
            done[done.length - 1].cut = list;
            chosen = int.min (first, int.max (shown.length - 1, 0));
        }

        void remove_songs () {
            var rows = targets ();
            if (!in_playlist () || rows.length == 0)
                return;
            var first = rows[0];
            var list = songs_of (rows);
            var name = playlists[playlist].name;
            if (change_songs (entries_of (rows), 0, {}, "Removed %s from %s.".printf (songs_words (list), name),
                              "Put %s back in %s.".printf (songs_words (list), name), -1))
                chosen = int.min (first, int.max (shown.length - 1, 0));
        }

        /* What Ctrl + C or Ctrl + X took, after the chosen song. */
        void paste_songs () {
            if (!in_playlist ())
                return;
            if (copied.length == 0) {
                say ("Nothing to paste yet. Ctrl + C copies the chosen song, or an album.");
                return;
            }
            var p = playlists[playlist];
            var at = chosen >= 0 && chosen < shown.length ? shown_entry[chosen] + 1 : p.songs.length;
            string[] more = {};
            foreach (var i in copied)
                more += songs[i].path;
            var said = (cut_pending ? "Moved %s to %s." : "Added %s to %s.").printf (songs_words (copied), p.name);
            if (!change_songs ({}, at, more, said, "Took %s back out of %s.".printf (songs_words (copied), p.name), at))
                return;
            if (cut_pending) {
                done[done.length - 1].moved = copied;
                copied = {};
                cut_pending = false;
            }
        }

        void trash_playlists () {
            var rows = targets ();
            if (kind () != Kind.PLAYLISTS || rows.length == 0)
                return;
            var c = new Change (Change.What.TRASHED, "");
            string? problem = null;
            foreach (var r in rows) {
                var p = playlists[shown[r]];
                try {
                    c.trashed += Trash.move (p.path);
                    c.paths += p.path;
                } catch (Error e) {
                    problem = problem ?? "Couldn't move %s to the Trash: %s.".printf (p.name, e.message);
                }
            }
            var first = rows[0];
            marks.remove_all ();
            reload_playlists ();
            refill (-1);
            chosen = int.min (first, int.max (shown.length - 1, 0));
            if (c.paths.length > 0) {
                c.said = trashed_words (c.paths);
                say_done (c);
            }
            if (problem != null)
                say (c.paths.length > 0 ? c.said + " " + problem : problem, Tui.Tone.ERROR);
        }

        void start_new () {
            if (view != View.PLAYLISTS || playlist >= 0)
                return;
            naming = Naming.NEW;
            opened_name ();
            name_field.set_value ("");
        }

        void start_rename () {
            if (kind () != Kind.PLAYLISTS || chosen_item () < 0)
                return;
            naming = Naming.RENAME;
            opened_name ();
            name_field.set_value (playlists[chosen_item ()].name);
            name_field.text.select_all ();
        }

        void opened_name () {
            names++;
            pasting = 0;
            enter_waits = false;
        }

        void name_key (Tui.Key k) {
            enter_waits = false;
            if (k.matches (Tui.KeyKind.ESC)) {
                naming = Naming.NONE;
            } else if (k.kind == Tui.KeyKind.ENTER) {
                if (pasting > 0) {   // what's pasted belongs to the name
                    enter_waits = true;
                    return;
                }
                var was = naming;
                naming = Naming.NONE;
                if (was == Naming.NEW)
                    make_playlist (name_field.value.strip ());
                else
                    rename_playlist (name_field.value.strip ());
            } else if (k.matches (Tui.KeyKind.DELETE)) {   // Field leaves Delete to the app
                name_field.text.delete_forward ();
            } else {
                string taken;
                bool paste, edited;
                if (!name_field.text_key (k, out taken, out paste))
                    name_field.key (k, true, out edited);
                if (taken != "") {
                    own_text = taken;
                    term.set_clipboard (taken);
                }
                if (paste)
                    paste_name.begin ();
            }
        }

        /* Ctrl + V in a name: the desktop's clipboard, else what a name's Ctrl + C or X took. */
        async void paste_name () {
            var asked_in = names;
            pasting++;
            var t = yield clip.text ();
            if (asked_in != names)   // another name by now
                return;
            pasting--;
            if (naming == Naming.NONE)   // Esc came first
                return;
            name_field.paste (t ?? own_text);
            if (enter_waits && pasting == 0)
                name_key (new Tui.Key (Tui.KeyKind.ENTER));
            draw ();
        }

        void make_playlist (string typed) {
            var name = typed != "" ? typed : Library.Playlist.free_name (playlists_folder ());
            Library.Playlist made;
            try {
                made = Library.Playlist.make (playlists_folder (), name);
            } catch (Error e) {
                say ("Couldn't make the playlist: %s.".printf (e.message), Tui.Tone.ERROR);
                return;
            }
            find.set_value ("");
            marks.remove_all ();
            reload_playlists ();
            refill (playlist_at (made.path));
            var c = new Change (Change.What.MADE, "Made the playlist %s.".printf (made.name));
            c.path = made.path;
            say_done (c);
        }

        void rename_playlist (string to) {
            var item = chosen_item ();
            if (kind () != Kind.PLAYLISTS || item < 0)
                return;
            var p = playlists[item];
            var was = p.path;
            var old_name = p.name;
            if (to == old_name)
                return;
            try {
                p.rename (to);
            } catch (Error e) {
                say ("Couldn't rename it: %s.".printf (e.message), Tui.Tone.ERROR);
                return;
            }
            moved_playlist (was, p.path);
            marks.remove_all ();   // they're kept by row, and the rows are in another order now
            reload_playlists ();
            refill (playlist_at (p.path));
            var c = new Change (Change.What.RENAMED, "Renamed %s to %s.".printf (old_name, p.name));
            c.path = p.path;
            c.was = was;
            say_done (c);
        }

        // a playlist's file moved: where it was left goes with it
        void moved_playlist (string from, string to) {
            if (left_at.contains (from)) {
                left_at[to] = left_at[from];
                left_at.remove (from);
            }
        }

        // the playlist at path, read again, its name for words
        string name_of (string path) {
            return new Library.Playlist (path).name;
        }

        void undo_redo (bool undo) {
            var from = undo ? done : undone;
            if (from.length == 0) {
                say (undo ? "Nothing to undo." : "Nothing to redo.");
                return;
            }
            var c = from[from.length - 1];
            from.remove_index (from.length - 1);
            string? said = null, problem = null;
            try {
                said = replay (c, undo);
                (undo ? undone : done).add (c);
            } catch (Error e) {
                problem = "Couldn't %s it: %s.".printf (undo ? "undo" : "redo", e.message);
                if (e is IOError.EXISTS && c.what == Change.What.RENAMED)   // Undo has no other name to pick
                    problem = "Couldn't %s it: %s is taken now. Rename that one, then this one by hand.".printf (   // the same key
                                  undo ? "undo" : "redo", name_of (undo ? c.was : c.path));   // would undo that rename first
                if (can_wait (c, undo, e))   // a full disk, a folder that's locked: the same key again, later
                    from.add (c);
            }
            reload_playlists ();   // after a problem too: some of it may be done, or the disk has changed
            marks.remove_all ();
            var keep = row_key (chosen);
            if (kind () == Kind.PLAYLISTS)
                keep = playlist_at (c.what == Change.What.RENAMED ? (undo ? c.was : c.path) : c.path);
            refill (keep);
            say (problem ?? said, problem != null ? Tui.Tone.ERROR : Tui.Tone.MUTED);
        }

        /* Whether c can still be undone (or done again) once what stopped it is out of the way. */
        bool can_wait (Change c, bool undo, Error e) {
            if (e is IOError.NOT_FOUND || e is IOError.WRONG_ETAG || e is Trash.TrashError)
                return false;   // (one whose name is taken is still in the Trash: Files puts it back)
            if (c.what == Change.What.TRASHED || c.what == Change.What.MADE) {
                if (undo == (c.what == Change.What.TRASHED)) {   // out of the Trash: while it's in there
                    foreach (var t in c.trashed)
                        if (Trash.exists (t.trashed))
                            return true;
                    return false;
                }
                return FileUtils.test (c.what == Change.What.MADE ? c.path : c.paths.length > 0 ? c.paths[0] : "", FileTest.EXISTS);
            }
            return true;
        }

        // the part of c that was done, when the rest couldn't be: undone or done again on its own
        void part_done (Change c, bool undo, Trash.Trashed[] some) {
            if (some.length == 0)
                return;
            var part = new Change (Change.What.TRASHED, "");
            part.trashed = some;
            foreach (var t in some)
                part.paths += t.original;
            part.said = trashed_words (part.paths);
            (undo ? undone : done).add (part);
        }

        string trashed_words (string[] paths) {
            return "Moved %s to the Trash.".printf (paths.length == 1 ? name_of (paths[0]) : "%d playlists".printf (paths.length));
        }

        /* A cut lasts until it's pasted or undone: undoing the paste, or doing the cut again,
         * makes it wait again. What was copied since stays. */
        void follow_cut (Change c, bool undo) {
            var taken = c.cut.length > 0 ? c.cut : c.moved;
            if (taken.length == 0)
                return;
            var waits = undo == (c.moved.length > 0);
            if (waits && (copied.length == 0 || !undo)) {
                copied = taken;
                cut_pending = true;
            } else if (!waits && cut_pending) {
                copied = {};
                cut_pending = false;
            }
        }

        // c undone, or done again → what to say
        string replay (Change c, bool undo) throws Error {
            switch (c.what) {
            case Change.What.SONGS:
                var p = Library.Playlist.read (c.path);
                if (p == null)
                    throw cant_read (c.path);
                if (p.text != (undo ? c.after : c.before))   // what another program wrote would be lost
                    throw new IOError.WRONG_ETAG ("%s changed on disk since".printf (p.name));
                p.write (undo ? c.before : c.after);
                follow_cut (c, undo);
                return undo ? c.undid : c.said;
            case Change.What.MADE:
                if (undo) {
                    c.trashed = {Trash.move (c.path)};
                    return "Moved %s to the Trash.".printf (name_of (c.path));
                }
                Trash.restore (c.trashed[0]);
                return c.said;
            case Change.What.RENAMED:
                var p = Library.Playlist.read (undo ? c.path : c.was);
                if (p == null)
                    throw cant_read (undo ? c.path : c.was);
                var now = p.path;
                p.move (undo ? c.was : c.path);
                moved_playlist (now, p.path);
                return undo ? "Renamed %s back to %s.".printf (name_of (c.path), p.name) : c.said;
            default:
                if (undo) {
                    string[] back = {};
                    Trash.Trashed[] some = {}, rest = {};
                    Error? first = null;   // what stops one doesn't stop the others
                    foreach (var t in c.trashed) {
                        try {
                            Trash.restore (t);
                            back += name_of (t.original);
                            some += t;
                        } catch (Error e) {
                            first = first ?? e;
                            rest += t;
                        }
                    }
                    if (first != null) {
                        part_done (c, true, some);
                        c.trashed = rest;
                        c.paths = {};
                        foreach (var t in rest)
                            c.paths += t.original;
                        c.said = trashed_words (c.paths);
                        throw first;
                    }
                    return "Put %s back from the Trash.".printf (back.length == 1 ? back[0] : "%d playlists".printf (back.length));
                }
                Trash.Trashed[] again = {};
                string[] left = {};
                Error? stopped = null;
                foreach (var path in c.paths) {
                    try {
                        again += Trash.move (path);
                    } catch (Error e) {
                        stopped = stopped ?? e;
                        left += path;
                    }
                }
                if (stopped != null) {
                    part_done (c, false, again);
                    c.paths = left;
                    c.said = trashed_words (left);
                    throw stopped;
                }
                c.trashed = again;
                return c.said;
            }
        }

        // ── Keys and the mouse ──

        void make_keys () {
            var enter = new Tui.Key (Tui.KeyKind.ENTER);
            var esc = new Tui.Key (Tui.KeyKind.ESC);
            var playing = "Playing", list = "The list", marking = "Marking", lists = "Playlists", mouse_ = "The mouse";
            var play_row = keys.add (playing, "Play", "Enter", enter).sheet ("Play the chosen song")
                               .when (() => chosen_song () != null
                                            && (chosen_index () != current_index () || player.mode == Mode.STOPPED));
            var open_row = keys.add (list, "Open", "Enter", enter).sheet ("Open the chosen row")
                               .when (() => kind () != Kind.SONGS && chosen_item () >= 0);
            var toggle_row = keys.add (playing, "%s", "Space", new Tui.Key.typed (' ')).sheet ("Play or pause")
                                 .name (() => player.mode == Mode.PLAYING ? "Pause" : "Play")
                                 .when (() => current () != null && find.value == "");
            var next_row = keys.add (playing, "Next", "Alt + Right", new Tui.Key (Tui.KeyKind.RIGHT, Tui.Mods.ALT))
                               .sheet ("Next song").when (() => has_next ());
            var previous_row = keys.add (playing, "Previous", "Alt + Left", new Tui.Key (Tui.KeyKind.LEFT, Tui.Mods.ALT))
                                   .sheet ("Previous song, or its start").when (() => current () != null);
            keys.add (playing, "Back 10 seconds", "Left");
            keys.add (playing, "On 10 seconds", "Right");
            keys.add (list, "Next view", "Tab");
            keys.add (list, "Previous view", "Shift + Tab");
            keys.add (list, "Find in the list", "Typing").or ("Ctrl + F");
            keys.add (list, "Up and down the list", "Up, Down");
            keys.add (list, "A page at a time", "Page Up, Page Down");
            keys.add (list, "First, last", "Home, End");
            var clear = keys.add (list, "Clear", "Esc", esc).sheet ("Clear the find").when (() => find.value != "");
            var back_row = keys.add (list, "Back", "Esc", esc).sheet ("Go back").or ("Alt + Up")
                               .when (() => find.value == "" && marks.length == 0 && !at_top ());
            var close = keys.add (list, "Close", "Esc", esc).sheet ("Close Music: the music stops")
                            .when (() => find.value == "" && marks.length == 0 && at_top ());
            all_keys = keys.add (list, "All keys", "F1", new Tui.Key (Tui.KeyKind.F1));
            keys.add (marking, "Mark while moving", "Shift + an arrow");
            var mark = keys.add (marking, "Mark", "Insert", new Tui.Key (Tui.KeyKind.INSERT)).sheet ("Mark, then the next row")
                           .when (() => chosen_item () >= 0);
            var mark_all = keys.add (marking, "Mark all", "Ctrl + A", new Tui.Key.typed ('a', Tui.Mods.CTRL))
                               .when (() => find.value == "" && marks.length < shown.length);
            var unmark = keys.add (marking, "Unmark", "Esc", esc).sheet ("Unmark all")
                             .when (() => find.value == "" && marks.length > 0);
            var copy = keys.add (lists, "Copy", "Ctrl + C", new Tui.Key.typed ('c', Tui.Mods.CTRL))
                           .sheet ("Copy the chosen row's songs")
                           .when (() => own_folder && targets ().length > 0);
            var cut = keys.add (lists, "Cut", "Ctrl + X", new Tui.Key.typed ('x', Tui.Mods.CTRL))
                          .sheet ("Cut songs from a playlist").when (() => in_playlist () && targets ().length > 0);
            var paste = keys.add (lists, "Paste", "Ctrl + V", new Tui.Key.typed ('v', Tui.Mods.CTRL))
                            .sheet ("Paste after the chosen song").when (() => in_playlist () && copied.length > 0);
            var remove = keys.add (lists, "Remove", "Delete", new Tui.Key (Tui.KeyKind.DELETE))
                             .sheet ("Remove from the playlist").when (() => in_playlist () && targets ().length > 0);
            var new_list = keys.add (lists, "New playlist", "F7", new Tui.Key (Tui.KeyKind.F7))
                               .when (() => view == View.PLAYLISTS && playlist < 0);
            var rename = keys.add (lists, "Rename", "F2", new Tui.Key (Tui.KeyKind.F2)).sheet ("Rename the chosen playlist")
                             .when (() => kind () == Kind.PLAYLISTS && chosen_item () >= 0);
            var trash = keys.add (lists, "To the Trash", "Delete", new Tui.Key (Tui.KeyKind.DELETE))
                            .sheet ("Move playlists to the Trash").when (() => kind () == Kind.PLAYLISTS && targets ().length > 0);
            keys.add (lists, Tui.UNDO, Tui.UNDO_KEY);
            keys.add (lists, "Redo", "Ctrl + Y");
            var naming_ = "Typing a name";
            var done_row = keys.add (naming_, "Done", "Enter", enter).sheet ("Make or rename the playlist");
            var cancel = keys.add (naming_, "Cancel", "Esc", esc);
            var name_all = keys.add (naming_, "Select all", "Ctrl + A", new Tui.Key.typed ('a', Tui.Mods.CTRL))
                               .when (() => name_field.value != "");
            keys.add (naming_, "Select", "Shift + an arrow");
            var name_copy = keys.add (naming_, "Copy", "Ctrl + C", new Tui.Key.typed ('c', Tui.Mods.CTRL))
                                .when (() => name_field.text.has_selection);
            keys.add (naming_, "Cut", "Ctrl + X");
            var name_paste = keys.add (naming_, "Paste", "Ctrl + V", new Tui.Key.typed ('v', Tui.Mods.CTRL))
                                 .when (() => own_text != "" || desktop_paste);
            keys.add (mouse_, "Choose a row", "Click");
            keys.add (mouse_, "Play it, or open it", "Double click");
            keys.add (mouse_, "Mark or unmark one", "Ctrl + click");
            keys.add (mouse_, "Mark a run", "Shift + click");
            keys.add (mouse_, "Another view", "Click its name");
            keys.add (mouse_, "Skip to a place", "Click the time line");
            keys.add (mouse_, "Scroll", "Wheel");
            keys.add (mouse_, "Press a key on the bar", "Click");
            var close_sheet = keys.add ("", "Close", "Esc", esc);
            list_bar = {play_row, open_row, toggle_row, next_row, previous_row, clear, back_row, close, copy};
            playlists_bar = {play_row, open_row, toggle_row, paste, remove, new_list, trash, clear, back_row, close, rename,
                             cut, copy, next_row, previous_row};
            marked_bar = {copy, cut, remove, trash, unmark, mark_all, mark};
            naming_bar = {done_row, cancel, name_all, name_copy, name_paste};
            sheet_bar = {close_sheet};
        }

        /* What the Key bar offers now (its rows show as KeyRow.when says). */
        Tui.KeyRow[] bar () {
            if (sheet != null)
                return sheet_bar;
            if (naming != Naming.NONE)
                return naming_bar;
            if (marks.length > 0)
                return marked_bar;
            return view == View.PLAYLISTS ? playlists_bar : list_bar;
        }

        // nothing open in this view: Esc closes
        bool at_top () {
            return artist < 0 && album < 0 && playlist < 0;
        }

        void on_key (Tui.Key key) {
            var k = key;
            // a click on a hint of the Key bar does what its key does
            if (k.kind == Tui.KeyKind.MOUSE && k.action == Tui.MouseAction.PRESS && k.button == 1
                && k.y == screen.height - 1) {
                var row = keys.hint_at (k.x, k.y);
                if (row == null || row.press == null)
                    return;
                k = row.press;
            }
            if (k.kind != Tui.KeyKind.MOUSE) {
                if (!status_undo)   // Undo stays until the next change
                    say ("");
            }
            if (k.matches (Tui.KeyKind.F1))   // every key; F1 or Esc again, and all is as it was
                sheet = sheet == null ? keys.sheet () : null;
            else if (sheet != null && k.matches (Tui.KeyKind.ESC))
                sheet = null;
            else if (sheet != null)
                sheet.scroll (k);
            else if (naming != Naming.NONE && k.kind != Tui.KeyKind.MOUSE)
                name_key (k);
            else if (naming != Naming.NONE)
                return;   // the mouse waits while a name is typed
            else if (k.kind == Tui.KeyKind.MOUSE)
                mouse (k);
            else
                list_key (k);
            draw ();
        }

        void list_key (Tui.Key k) {
            var rows = int.max (list_rows () - 1, 1);
            var finding = find.value != "";
            var was_run = shift_run;
            shift_run = false;
            if (!read && !k.is_text () && k.kind != Tui.KeyKind.ESC && k.kind != Tui.KeyKind.TAB && k.kind != Tui.KeyKind.BACKSPACE)
                return;   // the rows aren't drawn yet: no key takes one that can't be seen
            if (k.matches (Tui.KeyKind.ESC)) {
                if (finding) {
                    find.set_value ("");
                    refill (row_key (chosen));
                } else if (marks.length > 0) {
                    marks.remove_all ();
                } else if (!back ()) {
                    quit ();
                }
            } else if ((k.matches (Tui.KeyKind.UP, Tui.Mods.SHIFT) || k.matches (Tui.KeyKind.DOWN, Tui.Mods.SHIFT))
                       && shown.length > 0) {
                if (!was_run)   // the run marks on, or unmarks on, as its first row says
                    shift_marks = !marked (chosen);
                if (shift_marks)
                    marks.add (mark_key (chosen));
                else
                    marks.remove (mark_key (chosen));
                chosen = (chosen + (k.kind == Tui.KeyKind.UP ? -1 : 1)).clamp (0, shown.length - 1);
                shift_run = true;
            } else if (k.matches (Tui.KeyKind.INSERT)) {
                toggle_mark (chosen);
                chosen = int.min (chosen + 1, int.max (shown.length - 1, 0));
            } else if (k.matches_char ('a', Tui.Mods.CTRL) && !finding) {
                for (var r = 0; r < shown.length; r++)
                    marks.add (mark_key (r));
            } else if (k.matches_char ('c', Tui.Mods.CTRL)) {
                if (own_folder)
                    copy_songs ();
            } else if (k.matches_char ('x', Tui.Mods.CTRL)) {
                cut_songs ();
            } else if (k.matches_char ('v', Tui.Mods.CTRL)) {
                paste_songs ();
            } else if (k.matches (Tui.KeyKind.DELETE)) {
                if (in_playlist ())
                    remove_songs ();
                else
                    trash_playlists ();
            } else if (k.matches (Tui.KeyKind.F7)) {
                start_new ();
            } else if (k.matches (Tui.KeyKind.F2)) {
                start_rename ();
            } else if (k.matches_char ('z', Tui.Mods.CTRL)) {
                undo_redo (true);
            } else if (k.matches_char ('y', Tui.Mods.CTRL)) {
                undo_redo (false);
            } else if (k.matches (Tui.KeyKind.ENTER)) {
                if (kind () == Kind.SONGS)
                    play_chosen ();
                else
                    open_chosen ();
            } else if (k.matches (Tui.KeyKind.UP, Tui.Mods.ALT)) {
                back ();
            } else if (k.matches (Tui.KeyKind.TAB)) {
                show_view ((View) ((view + 1) % views ()));
            } else if (k.matches (Tui.KeyKind.TAB, Tui.Mods.SHIFT)) {
                show_view ((View) ((view + views () - 1) % views ()));
            } else if (k.matches_char (' ') && !finding) {
                toggle ();
            } else if (k.matches (Tui.KeyKind.RIGHT, Tui.Mods.ALT)) {
                go_next ();
            } else if (k.matches (Tui.KeyKind.LEFT, Tui.Mods.ALT)) {
                go_previous ();
            } else if (k.matches (Tui.KeyKind.LEFT) && !finding) {
                skip (-SKIP);
            } else if (k.matches (Tui.KeyKind.RIGHT) && !finding) {
                skip (SKIP);
            } else if (k.matches (Tui.KeyKind.UP)) {
                chosen = int.max (chosen - 1, 0);
            } else if (k.matches (Tui.KeyKind.DOWN)) {
                chosen = int.min (chosen + 1, int.max (shown.length - 1, 0));
            } else if (k.matches (Tui.KeyKind.PAGE_UP)) {
                chosen = int.max (chosen - rows, 0);
            } else if (k.matches (Tui.KeyKind.PAGE_DOWN)) {
                chosen = int.min (chosen + rows, int.max (shown.length - 1, 0));
            } else if (k.matches (Tui.KeyKind.HOME)) {
                chosen = 0;
            } else if (k.matches (Tui.KeyKind.END)) {
                chosen = int.max (shown.length - 1, 0);
            } else if (k.matches_char ('f', Tui.Mods.CTRL)) {
                find.text.select_all ();
            } else {
                bool edited = false;
                var took = k.is_text () || k.kind == Tui.KeyKind.PASTE || k.kind == Tui.KeyKind.BACKSPACE
                           || (finding && (k.kind == Tui.KeyKind.LEFT || k.kind == Tui.KeyKind.RIGHT))
                           || k.matches_char ('a', Tui.Mods.CTRL);
                if (took && find.key (k, false, out edited) && edited)
                    refill (-1);
            }
        }

        void mouse (Tui.Key k) {
            var rows = list_rows ();
            switch (k.action) {
            case Tui.MouseAction.WHEEL_UP:
                top = int.max (top - WHEEL_ROWS, 0);
                chosen = chosen.clamp (top, int.max (top + rows - 1, 0));
                return;
            case Tui.MouseAction.WHEEL_DOWN:
                top = int.max (int.min (top + WHEEL_ROWS, shown.length - rows), 0);
                chosen = chosen.clamp (top, int.max (int.min (top + rows, shown.length) - 1, 0));
                return;
            case Tui.MouseAction.PRESS:
                if (k.button != 1)
                    return;
                var now = get_monotonic_time ();
                var again = now - click_time < MULTI_CLICK && k.y == click_y;
                click_time = again ? 0 : now;   // a third click starts over
                click_y = k.y;
                var pill = k.y == 1 ? Tui.pill_at (pills, k.x) : -1;
                if (pill >= 0) {
                    show_view ((View) pill);
                    return;
                }
                if (k.y == slider_y && k.x >= slider_x && k.x < slider_x + slider_w && slider_w > 0) {
                    var length = player.duration ();
                    var s = current ();
                    if (length <= 0 && s != null)
                        length = s.length;
                    if (length > 0)
                        player.seek ((int64) (Tui.fraction_at (slider_x, slider_w, k.x) * length));
                    return;
                }
                if (k.y == screen.height - 2 && undo_x >= 0 && k.x >= undo_x && k.x < undo_x + Tui.UNDO.length) {
                    undo_redo (true);
                    return;
                }
                var r = top + k.y - 3;
                if (k.y < 3 || k.y >= 3 + rows || r >= shown.length)
                    return;
                if (Tui.Mods.CTRL in k.mods) {
                    toggle_mark (r);
                    chosen = r;
                    return;
                }
                if (Tui.Mods.SHIFT in k.mods) {
                    for (var m = int.min (chosen, r); m <= int.max (chosen, r); m++)
                        marks.add (mark_key (m));
                    chosen = r;
                    return;
                }
                if (again && r == chosen) {
                    if (kind () == Kind.SONGS)
                        play_chosen ();
                    else
                        open_chosen ();
                    return;
                }
                chosen = r;
                return;
            default:
                return;
            }
        }

        // ── Drawing ──
        //
        // A rounded box, its title where it is (an artist, an album): the views' pills
        // and the search field, a line, the rows, and under a line what plays (its
        // title, then the time on a Slider). Under the box the status line, and the Key
        // bar last.

        bool playing_shown () {
            return current () != null && screen.height - 2 >= 10;
        }

        int list_rows () {
            var bh = screen.height - 2;
            return int.max (playing_shown () ? bh - 7 : bh - 4, 0);
        }

        void draw () {
            if (term == null || !term.running)
                return;
            screen.clear ();
            slider_w = 0;
            slider_y = -1;
            var w = screen.width, h = screen.height;
            if (sheet != null) {
                screen.hide_cursor ();
                if (h >= 3)
                    sheet.draw (screen, 0, 0, w, h - 2);
            } else {
                draw_list ();
            }
            undo_x = -1;
            if (h >= 2)
                undo_x = Tui.status_line (screen, 0, h - 2, w, status_text, status_tone, status_undo && sheet == null);
            if (h >= 1)
                keys.draw_bar (screen, 0, h - 1, w, bar (), sheet != null ? null : all_keys);
            term.present (screen);
        }

        // no songs at all: but the playlists are still there to see
        bool nothing_here () {
            return songs.length == 0 && kind () != Kind.PLAYLISTS;
        }

        void draw_list () {
            var w = screen.width, h = screen.height;
            if (w < 8 || h < 7) {
                screen.hide_cursor ();
                return;
            }
            var bh = h - 2;
            Tui.box (screen, 0, 0, w, bh, "border_hi", where_title ());
            string count;
            if (!read || nothing_here ())
                count = "";
            else if (find.value.strip () == "")
                count = how_many (shown.length);
            else
                count = shown.length == 0 ? "none found" : "%d found".printf (shown.length);
            var fx = 1;   // the search field, after the views' pills when they fit
            pills = {};
            var names = VIEW_NAMES[0:views ()];
            if (w - 2 >= 2 + Tui.linked_pills_width (names) + FIELD_ROOM)
                fx = 2 + Tui.linked_pills (screen, 2, 1, names, view, out pills) + 1;
            var cx = Tui.search_field (screen, fx, 1, w - 1 - fx, find.value, find.text.cursor.col, count);
            find.mark_selection (screen, 1, cx);
            Tui.hline (screen, 0, 2, w, "border_hi");
            var rows = list_rows ();
            if (!read) {
                if (reading_shown)
                    Tui.empty_state (screen, 1, 3, w - 2, rows, "Reading your music\u2026");
            } else if (nothing_here ()) {
                var where = Common.home_path (folder);
                Tui.empty_state (screen, 1, 3, w - 2, rows,
                                 own_folder
                                 ? "No songs in %s yet.\nPut some there, then open Music again.".printf (where)
                                 : "No songs in %s.".printf (where));
            } else if (shown.length == 0 && find.value.strip () != "" && naming != Naming.NEW) {
                Tui.empty_state (screen, 1, 3, w - 2, rows, "No matches");
            } else if (shown.length == 0 && find.value.strip () == "" && view == View.PLAYLISTS && naming != Naming.NEW) {
                Tui.empty_state (screen, 1, 3, w - 2, rows,
                                 in_playlist () ? (playlists[playlist].songs.length > 0
                                                   ? "%s in %s now.".printf (playlists[playlist].songs.length == 1 ? "Its song isn't" : "Its songs aren't",
                                                                              Common.home_path (folder))
                                                   : "No songs in it yet.\nCtrl + C copies songs anywhere, and Ctrl + V pastes them here.")
                                                : "No playlists yet.\nF7 makes one.");
            } else {
                var y0 = 3;
                if (naming == Naming.NEW && rows > 0) {   // the new playlist's field, a row of its own at the top
                    Tui.row (screen, 1, 3, w - 2, "", null, string.nfill (Tui.text_width (Tui.glyph (PLAY_GLYPH, ">")), ' '), true);
                    draw_name (1, 3, w - 2, Library.Playlist.free_name (playlists_folder ()));
                    y0 = 4;
                    rows--;
                }
                if (chosen < top)
                    top = chosen;
                if (chosen >= top + rows)
                    top = chosen - rows + 1;
                top = top.clamp (0, int.max (shown.length - rows, 0));
                var g_play = Tui.glyph (PLAY_GLYPH, ">");
                var g_pause = Tui.glyph (PAUSE_GLYPH, "|");
                var blank = string.nfill (Tui.text_width (g_play), ' ');
                var kind = kind ();
                for (var i = 0; i < rows && top + i < shown.length; i++) {
                    var item = shown[top + i];
                    var y = y0 + i;
                    var is_chosen = top + i == chosen && naming != Naming.NEW;   // the new playlist's row is the chosen one
                    var is_marked = marked (top + i);
                    var now = holds (item, current_index ());
                    var g = !now ? blank : player.mode == Mode.PLAYING ? g_play : g_pause;
                    string title, about;
                    if (kind == Kind.SONGS) {
                        title = songs[item].title;
                        about = note (songs[item]);
                    } else if (kind == Kind.ARTISTS) {
                        var a = groups.artists[item];
                        title = a.name;
                        about = a.albums.length == 1 ? "1 album" : "%d albums".printf (a.albums.length);
                    } else if (kind == Kind.PLAYLISTS) {
                        title = playlists[item].name;
                        var n = known (playlists[item]);
                        about = n == 1 ? "1 song" : "%d songs".printf (n);
                    } else {
                        var a = groups.albums[item];
                        title = a.name;
                        var n = a.songs.length == 1 ? "1 song" : "%d songs".printf (a.songs.length);
                        about = artist >= 0 ? n : "%s \u00b7 %s".printf (a.artist, n);
                    }
                    var renaming = is_chosen && naming == Naming.RENAME;
                    Tui.row (screen, 1, y, w - 2, renaming ? "" : title, renaming ? null : about, g, is_chosen, is_marked);
                    if (now)
                        screen.put (2, y, g, Tui.Style (player.mode == Mode.PLAYING ? "accent" : "muted",
                                                        Tui.row_background (is_chosen, is_marked)));
                    if (renaming)
                        draw_name (1, y, w - 2, "");
                }
            }
            if (playing_shown ())
                draw_playing (w, bh);
            if (naming != Naming.NONE && name_y >= 0)
                screen.set_cursor (name_x, name_y);
            else
                screen.set_cursor (cx, 1);
        }

        // how many of a playlist's songs the list has
        int known (Library.Playlist p) {
            var n = 0;
            foreach (var path in p.songs)
                if (index_at.contains (path))
                    n++;
            return n;
        }

        /* A playlist's name being typed, over its row (as Files names a folder): the
         * field's colour, bright text, the cursor kept in sight. */
        void draw_name (int x, int y, int w, string placeholder) {
            var tx = x + 1 + Tui.text_width (Tui.glyph (PLAY_GLYPH, ">")) + 2;
            var room = x + w - 1 - tx;
            name_y = -1;
            if (room <= 1)
                return;
            screen.fill (tx - 1, y, room + 1, 1, Tui.Style (null, "field"));
            var v = name_field.value;
            name_y = y;
            if (v == "") {
                screen.put (tx, y, Tui.fit (placeholder, room), Tui.Style ("muted", "field"));
                name_x = tx;
                return;
            }
            var cur = name_field.text.cursor.col;
            var bw = Tui.text_width (v.substring (0, cur));
            var seen = v;
            var scrolled = false;
            if (bw >= room) {   // what's left of the cursor fits, with a cell for it
                var cut = bw - (room - 1);
                var dropped = 0;
                var i = 0;
                while (dropped < cut && i < v.length) {
                    var j = Tui.cluster_end (v, i);
                    dropped += Tui.cluster_width (v, i, j);
                    i = j;
                }
                seen = v.substring (i);
                bw -= dropped;
                scrolled = true;
            }
            screen.put (tx, y, seen, Tui.Style ("bright", "field"), room);
            name_x = tx + bw;
            if (!scrolled)
                name_field.mark_selection (screen, y, name_x);
        }

        /* A song row's note: the artist and the length; in an album, the artist only
         * when it isn't the album's (a compilation's songs). */
        string note (Library.Song s) {
            var who = s.who ();
            if (album >= 0 && who.casefold () == groups.albums[album].artist.casefold ())
                who = "";
            var length = s.length > 0 ? Library.clock (s.length) : "";
            return who != "" && length != "" ? "%s \u00b7 %s".printf (who, length) : who + length;
        }

        /* How many rows there are, in their words: 3 songs, 1 artist, 2 albums. */
        string how_many (int n) {
            switch (kind ()) {
            case Kind.SONGS:
                return n == 1 ? "1 song" : "%d songs".printf (n);
            case Kind.ARTISTS:
                return n == 1 ? "1 artist" : "%d artists".printf (n);
            case Kind.PLAYLISTS:
                return n == 1 ? "1 playlist" : "%d playlists".printf (n);
            default:
                return n == 1 ? "1 album" : "%d albums".printf (n);
            }
        }

        /* The box's title: the artist opened, and the album (Abba · Gold), as the line of
         * what plays names them; nothing at a view's top. */
        string? where_title () {
            if (in_playlist ())
                return playlists[playlist].name;
            string[] parts = {};
            if (artist >= 0)
                parts += groups.artists[artist].name;
            if (album >= 0) {
                if (artist < 0)
                    parts += groups.albums[album].artist;
                parts += groups.albums[album].name;
            }
            return parts.length > 0 ? string.joinv (" \u00b7 ", parts) : null;
        }

        /* What plays, in the box's last rows: the glyph, the title and who, then the time
         * on a Slider (a level you set: a click jumps there). */
        void draw_playing (int w, int bh) {
            var s = current ();
            Tui.hline (screen, 0, bh - 4, w, "border_hi");
            var playing = player.mode == Mode.PLAYING;
            var g = playing ? Tui.glyph (PLAY_GLYPH, ">") : Tui.glyph (PAUSE_GLYPH, "|");
            var x = 2;
            var right = w - 2;
            x += screen.put (x, bh - 3, g, Tui.Style (playing ? "accent" : "muted", null)) + 2;
            var tw = screen.put (x, bh - 3, Tui.fit (s.title, int.max (right - x, 0)), Tui.Style ("bright", null, true));
            x += tw;
            string[] about = {};
            if (s.who () != "")
                about += s.who ();
            if (s.album != "")
                about += s.album;
            if (about.length > 0 && right - x - 2 > 3)
                screen.put (x + 2, bh - 3, Tui.fit (string.joinv (" \u00b7 ", about), right - x - 2), Tui.Style ("muted", null));
            var length = player.duration ();
            if (length <= 0)
                length = s.length;
            var pos = player.position ();
            var left = Library.clock (pos);
            var total = length > 0 ? Library.clock (length) : "";
            var y = bh - 2;
            screen.put (2, y, left, Tui.Style ("muted", null));
            var mx = 2 + Tui.text_width (left) + 2;
            var tx = right - Tui.text_width (total);
            var mw = tx - 2 - mx;
            if (total != "")
                screen.put (tx, y, total, Tui.Style ("muted", null));
            if (mw >= 4) {
                Tui.slider (screen, mx, y, mw, length > 0 ? (double) pos / length : 0.0, player.mode != Mode.PLAYING);
                slider_x = mx;
                slider_w = mw;
                slider_y = y;
            }
        }
    }

    /* The list, handed from the thread that read it. */
    class Found : Object {
        public Library.Song[] songs;
        public Library.Groups groups;

        public Found (owned Library.Song[] songs, Library.Groups groups) {
            this.songs = (owned) songs;
            this.groups = groups;
        }
    }

    int main (string[] args) {
        Intl.setlocale (LocaleCategory.ALL, "");
        string? target = null;
        var names_only = false;
        for (var i = 1; i < args.length; i++) {
            var a = args[i];
            if (!names_only && (a == "-h" || a == "--help")) {
                stdout.puts (HELP + "\n");
                return 0;
            }
            if (!names_only && a == "--") {
                names_only = true;
                continue;
            }
            if (!names_only && a.has_prefix ("-") && a != "-")
                Common.refuse ("%s isn't an option it takes.".printf (a));
            if (target != null)
                Common.refuse ("it plays one file or folder at a time.");
            target = a;
        }
        var folder = Library.music_folder ();
        var deep = true;
        string? named = null;
        var from_folder = false;
        if (target != null) {
            var f = Common.file_given (target);
            var path = f.get_path ();
            if (path == null) {
                printerr ("music: %s isn't a file on this computer.\n", target);
                return 1;
            }
            if (FileUtils.test (path, FileTest.IS_DIR)) {
                folder = path;
                from_folder = true;
            } else if (FileUtils.test (path, FileTest.EXISTS)) {
                folder = Path.get_dirname (path);
                deep = false;
                named = path;
            } else {
                printerr ("music: %s isn't there. Check the name, then try again.\n", Common.home_path (path));
                return 1;
            }
        }
        if (!Posix.isatty (0) || !Posix.isatty (1)) {
            printerr ("music: needs a terminal. Open it in kitty, or run it from one.\n");
            return 1;
        }
        Tui.keep_warnings ();
        Gst.init (ref args);   // not before: its first start looks at every plugin, too long for --help
        Gst.Debug.set_active (false);
        App app;
        try {
            app = new App (folder, deep, named, from_folder);
        } catch (Error e) {
            printerr ("music: %s.\n", e.message);
            return 1;
        }
        var status = app.run ();
        Tui.say_warnings ("music");
        return status;
    }
}
