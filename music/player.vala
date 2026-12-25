/* player.vala — one song playing, with GStreamer's playbin: its sound only (a song's
 * cover is a picture stream in it, and nothing is shown), gapless into the next song
 * when one is set (next), and where it is, in µs.
 *
 *   load (uri, at, play)    a song, from at µs, playing or paused there
 *   play (), pause (), toggle (), stop ()
 *   seek (at)               to at µs (held until the song is ready, when it isn't yet)
 *   position (), duration ()  µs; duration -1 while it isn't known
 *   next                    the song that follows, gapless (null: it ends there). A short
 *                           song is read whole at once, before its start is told: then
 *                           next comes too late, and the song simply ends (ended ())
 *   started (uri, follows)  a song began: the one loaded, or (follows) next
 *   ended ()                a song played to its end, and nothing followed it
 *   failed (uri, why)       a song can't be played; why is in words
 *
 * The sound goes where the desktop's goes (playbin's own choice), or to sink: the checks
 * give a silent one (fakesink), so nothing is ever heard. */
namespace Music {

    public enum Mode {
        STOPPED, PLAYING, PAUSED
    }

    public class Player : Object {
        const int FLAG_AUDIO = 0x2;          // playbin's flags: the sound
        const int FLAG_SOFT_VOLUME = 0x10;   // and its own volume

        dynamic Gst.Element bin;
        uint watch = 0;
        int64 pending_seek = -1;    // µs, for when the song is ready
        int64 seeking = -1;         // µs, a seek on its way: where it is can't be asked until it lands
        bool pending_play = false;  // and then play
        bool ready = false;         // prerolled: a seek works now
        Mutex next_lock = Mutex ();
        string? _next = null;       // what follows (next_lock)
        bool begun = false;         // the song loaded has started: one that starts now is next
        string[] starting = {};     // songs handed to playbin that haven't started yet, in order (next_lock)

        public Mode mode { get; private set; default = Mode.STOPPED; }
        public string? uri { get; private set; default = null; }

        public string? next {
            owned get {
                next_lock.lock ();
                var n = _next;
                next_lock.unlock ();
                return n;
            }
            set {
                next_lock.lock ();
                _next = value;
                next_lock.unlock ();
            }
        }

        public double volume {
            get {
                double v = 1.0;
                bin.get ("volume", out v);
                return v;
            }
            set {
                bin.set ("volume", value.clamp (0.0, 1.0));
            }
        }

        public signal void started (string uri, bool follows);
        public signal void ended ();
        public signal void again ();   // the song that had stopped is loaded once more: what follows it isn't known
        public signal void failed (string uri, string why);
        public signal void seeked (int64 at);

        /* Throws when GStreamer's playbin isn't installed (gst-plugins-base). */
        public Player (Gst.Element? sink = null) throws Error {
            var made = Gst.ElementFactory.make ("playbin", "music");
            if (made == null)
                throw new IOError.NOT_FOUND ("needs the gst-plugins-base package");
            bin = made;
            bin.set ("flags", FLAG_AUDIO | FLAG_SOFT_VOLUME);
            if (sink != null)
                bin.set ("audio-sink", sink);
            bin.about_to_finish.connect (on_about_to_finish);
            watch = bin.get_bus ().add_watch (Priority.DEFAULT, on_message);
        }

        public override void dispose () {
            if (watch != 0) {
                Source.remove (watch);
                watch = 0;
            }
            if (bin != null)
                bin.set_state (Gst.State.NULL);
            base.dispose ();
        }

        public void load (string uri, int64 at = 0, bool play = true) {
            reset ();
            this.uri = uri;
            next_lock.lock ();
            starting = {uri};
            next_lock.unlock ();
            bin.set ("uri", uri);
            pending_seek = at > 0 ? at : -1;
            pending_play = play && at > 0;   // ready paused, moved there, then played: nothing heard from 0
            bin.set_state (play && at <= 0 ? Gst.State.PLAYING : Gst.State.PAUSED);
            mode = play ? Mode.PLAYING : Mode.PAUSED;
        }

        public void play () {
            if (uri == null)
                return;
            if (mode == Mode.STOPPED) {   // it played to its end, or stopped: from the start
                load (uri, 0, true);
                again ();
                return;
            }
            if (pending_seek >= 0 && !ready) {
                pending_play = true;
            } else {
                bin.set_state (Gst.State.PLAYING);
            }
            mode = Mode.PLAYING;
        }

        public void pause () {
            if (uri == null || mode != Mode.PLAYING)
                return;
            pending_play = false;
            bin.set_state (Gst.State.PAUSED);
            mode = Mode.PAUSED;
        }

        public void toggle () {
            if (mode == Mode.PLAYING)
                pause ();
            else
                play ();
        }

        /* Nothing loaded, at the start. */
        public void stop () {
            reset ();
            mode = Mode.STOPPED;
        }

        /* Nothing loaded, and nothing the last song said still waiting to be heard: NULL,
         * not READY, so a song that failed leaves nothing behind for the next (and the
         * pipeline's bus is flushed on the way). */
        void reset () {
            bin.set_state (Gst.State.NULL);
            next_lock.lock ();
            starting = {};
            _next = null;
            next_lock.unlock ();
            begun = false;
            ready = false;
            pending_seek = -1;
            seeking = -1;
            pending_play = false;
        }

        public void seek (int64 at) {
            if (uri == null)
                return;
            var length = duration ();
            if (length > 0)
                at = int64.min (at, length - 1);
            at = int64.max (at, 0);
            if (mode == Mode.STOPPED) {   // after its end: from there, paused
                load (uri, at, false);
                again ();
                seeked (at);
                return;
            }
            if (!ready)
                pending_seek = at;
            else
                seek_now (at);
            seeked (at);
        }

        void seek_now (int64 at) {
            seeking = bin.seek_simple (Gst.Format.TIME, Gst.SeekFlags.FLUSH | Gst.SeekFlags.ACCURATE, at * 1000) ? at : -1;
        }

        /* Where it is, µs (0 when stopped). */
        public int64 position () {
            if (mode == Mode.STOPPED || uri == null)
                return 0;
            if (pending_seek >= 0)
                return pending_seek;
            if (seeking >= 0)
                return seeking;
            int64 ns = 0;
            if (!bin.query_position (Gst.Format.TIME, out ns) || ns < 0)
                return 0;
            return ns / 1000;
        }

        /* The song's length, µs; -1 while it isn't known. */
        public int64 duration () {
            int64 ns = 0;
            if (uri == null || !bin.query_duration (Gst.Format.TIME, out ns) || ns <= 0)
                return -1;
            return ns / 1000;
        }

        // GStreamer's streaming thread: the song that follows, without a gap. A short
        // song is read whole at once, so this can come before its start is told.
        void on_about_to_finish (Gst.Element playbin) {
            next_lock.lock ();
            var n = _next;
            _next = null;
            if (n != null)
                starting += n;
            next_lock.unlock ();
            if (n != null)
                playbin.set ("uri", n);
        }

        /* The first song handed over that hasn't started (null: none), taken when take. */
        string? first_starting (bool take) {
            next_lock.lock ();
            string? first = starting.length > 0 ? starting[0] : null;
            if (take && starting.length > 0)
                starting = starting[1:starting.length];
            next_lock.unlock ();
            return first;
        }

        bool on_message (Gst.Bus bus, Gst.Message m) {
            switch (m.type) {
            case Gst.MessageType.STREAM_START:
                var now = first_starting (true);
                if (now != null) {
                    var follows = begun;
                    begun = true;
                    uri = now;
                    started (now, follows);
                }
                break;
            case Gst.MessageType.ASYNC_DONE:
                ready = true;
                seeking = -1;   // a seek landed (or the song is ready)
                if (pending_seek >= 0) {
                    var at = pending_seek;
                    pending_seek = -1;
                    seek_now (at);
                }
                if (seeking < 0 && pending_play) {   // there, or it can't be moved in: from where it is
                    pending_play = false;
                    if (mode == Mode.PLAYING)
                        bin.set_state (Gst.State.PLAYING);
                }
                break;
            case Gst.MessageType.EOS:
                reset ();
                mode = Mode.STOPPED;
                ended ();
                break;
            case Gst.MessageType.ERROR:
                // one failure comes as a few errors: the most telling one says it
                var was = first_starting (false) ?? uri ?? "";   // a song set gapless fails before it starts
                int rank;
                var words = why (m, out rank);
                bin.set_state (Gst.State.READY);   // its threads stopped, what they said is all here
                Gst.Message? more;
                while ((more = bus.pop_filtered (Gst.MessageType.ERROR)) != null) {
                    int r;
                    var w = why (more, out r);
                    if (r > rank) {
                        rank = r;
                        words = w;
                    }
                }
                reset ();
                mode = Mode.STOPPED;
                failed (was, words);
                break;
            default:
                break;
            }
            return Source.CONTINUE;
        }

        /* What an error message says went wrong, in words, after a song's name; rank: how
         * telling it is (a failed state change says least). */
        static string why (Gst.Message m, out int rank) {
            GLib.Error err;
            string debug;
            m.parse_error (out err, out debug);
            rank = 2;
            if (err is Gst.StreamError.CODEC_NOT_FOUND || err is Gst.CoreError.MISSING_PLUGIN)
                return "its kind of file can't be played here";
            if (err is Gst.StreamError.TYPE_NOT_FOUND || err is Gst.StreamError.WRONG_TYPE)
                return "the file may be damaged";   // what it is can't be told from what's in it
            if (err is Gst.ResourceError.NOT_FOUND)
                return "it isn't there any more";
            if (err is Gst.ResourceError.NOT_AUTHORIZED || err is Gst.ResourceError.OPEN_READ)
                return "it can't be read";
            if (err is Gst.ResourceError) {
                var lines = err.message.split ("\n");
                var said = lines.length > 0 ? Common.no_stop (lines[0]) : "";
                return "the sound can't be played" + (said != "" ? ": " + said : "");
            }
            rank = (err is Gst.CoreError) ? 0 : 1;
            return "the file may be damaged";
        }
    }
}
