/* mpris.vala — Music on the session bus as an MPRIS player
 * (org.mpris.MediaPlayer2.music), the way every player tells the desktop what it plays:
 * the bar's now-playing item and the media drawer read it, and the media keys (playerctl)
 * work it. A second Music takes org.mpris.MediaPlayer2.music.instance<pid>.
 *
 *   new Mpris (controls)    on the bus; controls does what the bus asks (Controls)
 *   show (…)                what plays now, and how: the bus is told what changed
 *   moved (at)              a jump within the song (MPRIS's Seeked)
 *
 * Without a session bus it's simply not there. */
namespace Music {

    /* What a player on the bus asks Music to do. */
    public interface Controls : Object {
        public abstract void go_next ();
        public abstract void go_previous ();
        public abstract void play ();
        public abstract void pause ();
        public abstract void toggle ();
        public abstract void stop ();
        public abstract void seek_to (int64 at);   // µs
        public abstract int64 position ();          // µs
        public abstract void set_volume (double v);
        public abstract void quit ();
    }

    public const string BUS_NAME = "org.mpris.MediaPlayer2.music";
    const string OBJECT_PATH = "/org/mpris/MediaPlayer2";
    const string NO_TRACK = "/org/mpris/MediaPlayer2/TrackList/NoTrack";

    [DBus (name = "org.mpris.MediaPlayer2")]
    public class MprisRoot : Object {
        unowned Controls controls;

        public MprisRoot (Controls controls) {
            this.controls = controls;
        }

        public bool can_quit { get { return true; } }
        public bool can_raise { get { return false; } }
        public bool has_track_list { get { return false; } }
        public string identity { owned get { return "Music"; } }
        public string desktop_entry { owned get { return "hyppuccin-music"; } }
        public string[] supported_uri_schemes { owned get { return {"file"}; } }
        public string[] supported_mime_types { owned get { return song_types (); } }

        public void raise () throws GLib.Error {
        }

        public void quit () throws GLib.Error {
            controls.quit ();
        }
    }

    [DBus (name = "org.mpris.MediaPlayer2.Player")]
    public class MprisPlayer : Object {
        unowned Controls controls;

        public MprisPlayer (Controls controls) {
            this.controls = controls;
            metadata = new HashTable<string, Variant> (str_hash, str_equal);
            metadata["mpris:trackid"] = new Variant.object_path (NO_TRACK);
        }

        public string playback_status { owned get; internal set; default = "Stopped"; }
        public double rate { get { return 1.0; } set { } }   // one speed: a song as it was made
        public double minimum_rate { get { return 1.0; } }
        public double maximum_rate { get { return 1.0; } }
        public HashTable<string, Variant> metadata { owned get; internal set; }
        public double volume {
            get { return _volume; }
            set { controls.set_volume (value.clamp (0.0, 1.0)); }
        }
        // where the song is: asked for, never announced (MPRIS: Seeked says a jump)
        public int64 position { get { return controls.position (); } }
        public bool can_go_next { get; internal set; default = false; }
        public bool can_go_previous { get; internal set; default = false; }
        public bool can_play { get; internal set; default = false; }
        public bool can_pause { get; internal set; default = false; }
        public bool can_seek { get; internal set; default = false; }
        public bool can_control { get { return true; } }

        internal double _volume = 1.0;

        public signal void seeked (int64 position);

        public void next () throws GLib.Error {
            controls.go_next ();
        }

        public void previous () throws GLib.Error {
            controls.go_previous ();
        }

        public void pause () throws GLib.Error {
            controls.pause ();
        }

        public void play_pause () throws GLib.Error {
            controls.toggle ();
        }

        public void stop () throws GLib.Error {
            controls.stop ();
        }

        public void play () throws GLib.Error {
            controls.play ();
        }

        public void seek (int64 offset) throws GLib.Error {
            var now = controls.position ();
            if (can_seek)
                controls.seek_to (offset > int64.MAX - now ? int64.MAX : int64.max (now + offset, 0));
        }

        public void set_position (ObjectPath track_id, int64 position) throws GLib.Error {
            var now = metadata["mpris:trackid"];
            if (can_seek && position >= 0 && now != null && now.get_string () == (string) track_id)
                controls.seek_to (position);
        }

        public void open_uri (string uri) throws GLib.Error {
            throw new DBusError.NOT_SUPPORTED ("Music opens songs from its own list");
        }
    }

    /* The types MPRIS names: what playbin plays here (gst-plugins-good, gst-libav). */
    public string[] song_types () {
        return {"audio/mpeg", "audio/flac", "audio/ogg", "audio/x-vorbis+ogg", "audio/x-opus+ogg", "audio/vnd.wave",
                "audio/x-wav", "audio/mp4", "audio/x-m4a", "audio/aac", "audio/x-aiff", "audio/x-ms-wma", "audio/x-ape",
                "audio/x-wavpack"};
    }

    public class Mpris : Object {
        public MprisRoot root;
        public MprisPlayer player;
        DBusConnection? conn = null;
        uint[] objects = {};
        uint owner = 0;
        bool second = false;

        /* on: a connection of its own (the checks' second Music); null: the session bus. */
        public Mpris (Controls controls, DBusConnection? on = null) {
            root = new MprisRoot (controls);
            player = new MprisPlayer (controls);
            try {
                conn = on ?? Bus.get_sync (BusType.SESSION);
                objects += conn.register_object (OBJECT_PATH, root);
                objects += conn.register_object (OBJECT_PATH, player);
            } catch (Error e) {
                return;   // no session bus: the desktop doesn't hear of Music
            }
            owner = Bus.own_name_on_connection (conn, BUS_NAME, BusNameOwnerFlags.DO_NOT_QUEUE, null, on_lost);
        }

        /* The name is another Music's: this one's own instance name. */
        void on_lost (DBusConnection c, string name) {
            if (second)
                return;
            second = true;   // the first name's request is left as it is: released, GDBus would warn it never had it
            owner = Bus.own_name_on_connection (c, "%s.instance%d".printf (BUS_NAME, (int) Posix.getpid ()),
                                                BusNameOwnerFlags.DO_NOT_QUEUE);
        }

        public override void dispose () {
            if (conn != null)
                foreach (var id in objects)
                    conn.unregister_object (id);
            objects = {};
            if (owner != 0) {
                Bus.unown_name (owner);
                owner = 0;
            }
            base.dispose ();
        }

        /* Now: mode, the song (null: none) with its number in the list (its track id),
         * its length (µs, 0 unknown), its cover (a file:// URI, or ""), whether there's a
         * song before and after it, and the volume. What changed is announced, in one
         * PropertiesChanged (GDBus leaves that to the program). */
        public void show (Mode mode, Library.Song? song, int number, int64 length, string art, bool before, bool after,
                          double volume) {
            var changed = new VariantBuilder (new VariantType ("a{sv}"));
            var any = false;
            var status = mode == Mode.PLAYING ? "Playing" : mode == Mode.PAUSED ? "Paused" : "Stopped";
            if (player.playback_status != status) {
                player.playback_status = status;
                changed.add ("{sv}", "PlaybackStatus", new Variant.string (status));
                any = true;
            }
            var m = metadata_of (song, number, length, art);
            if (!same (m, player.metadata)) {
                player.metadata = m;
                changed.add ("{sv}", "Metadata", dict (m));
                any = true;
            }
            var loaded = song != null;
            string[] names = {"CanPlay", "CanPause", "CanSeek", "CanGoNext", "CanGoPrevious"};
            bool[] now = {loaded, loaded, loaded, after, before};
            bool[] was = {player.can_play, player.can_pause, player.can_seek, player.can_go_next, player.can_go_previous};
            for (var i = 0; i < names.length; i++) {
                if (now[i] == was[i])
                    continue;
                changed.add ("{sv}", names[i], new Variant.boolean (now[i]));
                any = true;
            }
            player.can_play = loaded;
            player.can_pause = loaded;
            player.can_seek = loaded;
            player.can_go_next = after;
            player.can_go_previous = before;
            if (player._volume != volume) {
                player._volume = volume;
                changed.add ("{sv}", "Volume", new Variant.double (volume));
                any = true;
            }
            if (!any || conn == null)
                return;
            try {
                conn.emit_signal (null, OBJECT_PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                  new Variant ("(sa{sv}as)", "org.mpris.MediaPlayer2.Player", changed, null));
            } catch (Error e) {
            }
        }

        static HashTable<string, Variant> metadata_of (Library.Song? song, int number, int64 length, string art) {
            var m = new HashTable<string, Variant> (str_hash, str_equal);
            if (song == null) {
                m["mpris:trackid"] = new Variant.object_path (NO_TRACK);
                return m;
            }
            m["mpris:trackid"] = new Variant.object_path ("/org/hyppuccin/music/track/%d".printf (number));
            m["xesam:url"] = song.uri ();
            m["xesam:title"] = song.title;
            if (song.who () != "")
                m["xesam:artist"] = new Variant.strv ({song.who ()});
            if (song.album_artist != "")
                m["xesam:albumArtist"] = new Variant.strv ({song.album_artist});
            if (song.album != "")
                m["xesam:album"] = song.album;
            if (song.track > 0)
                m["xesam:trackNumber"] = song.track;
            if (song.disc > 0)
                m["xesam:discNumber"] = song.disc;
            if (length > 0)
                m["mpris:length"] = new Variant.int64 (length);
            if (art != "")
                m["mpris:artUrl"] = art;
            return m;
        }

        static Variant dict (HashTable<string, Variant> m) {
            var b = new VariantBuilder (new VariantType ("a{sv}"));
            m.foreach ((k, v) => b.add ("{sv}", k, v));
            return b.end ();
        }

        public void moved (int64 at) {
            player.seeked (at);
        }

        static bool same (HashTable<string, Variant> a, HashTable<string, Variant> b) {
            if (a.size () != b.size ())
                return false;
            var all = true;
            a.foreach ((k, v) => {
                var o = b[k];
                if (o == null || !o.equal (v))
                    all = false;
            });
            return all;
        }
    }
}
