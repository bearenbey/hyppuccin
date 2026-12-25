/* tags.vala — what a song's file says about it, read with TagLib's C library (taglib,
 * tag_c.h, bound here: it has no Vala binding of its own): its title, artist, album
 * artist, album, disc, track and length, and the picture it carries (its cover).
 *
 *   Tags.read (path)        the tags, or null for a file TagLib can't read as a song
 *   Tags.picture (path)     the cover it carries: its bytes and its type, or null
 *
 * TagLib's strings are freed here, one by one (its own list of them is shared by every
 * thread, and the library is read in a thread of its own). */
namespace Tags {

    bool ready = false;
    Mutex setting_up;

    /* TagLib's strings as UTF-8, each freed by whoever asked for it. */
    void set_up () {
        setting_up.lock ();
        if (!ready) {
            TagLib.set_strings_unicode (true);
            TagLib.set_string_management_enabled (false);
            ready = true;
        }
        setting_up.unlock ();
    }

    /* A string of TagLib's as Music keeps it: a copy on one line, its ends trimmed. */
    public string one_line (char* s, bool strip = true) {
        var line = ((string) s).make_valid ().replace ("\n", " ").replace ("\r", " ").replace ("\t", " ");
        return strip ? line.strip () : line;
    }

    /* A string TagLib gave, copied (one_line) and freed. */
    string taken (char* s) {
        if (s == null)
            return "";
        var copy = one_line (s);
        TagLib.free (s);
        return copy;
    }

    /* The first value of a tag TagLib names (ALBUMARTIST, DISCNUMBER), or "". */
    string first (void* file, string name) {
        var props = TagLib.property_get (file, name);
        if (props == null)
            return "";
        var v = props[0] != null ? one_line (props[0]) : "";
        TagLib.property_free (props);
        return v;
    }

    /* The number s starts with ("1/2": 1), or 0. */
    int64 leading_number (string s) {
        int64 n = 0;
        for (var i = 0; i < s.length && s[i].isdigit () && n < 100000; i++)
            n = n * 10 + (s[i] - '0');
        return n;
    }

    /* What a song's file says. Titles and names come as they're tagged ("" for none). */
    public class Read : Object {
        public string title = "";
        public string artist = "";
        public string album_artist = "";
        public string album = "";
        public int disc = 0;
        public int track = 0;
        public int64 length = 0;   // µs (TagLib knows whole seconds); 0: not known
    }

    /* The tags of the file at path, or null when TagLib can't read it as a song. */
    public Read? read (string path) {
        set_up ();
        var file = TagLib.file_new (path);
        if (file == null)
            return null;
        if (!TagLib.file_is_valid (file)) {
            TagLib.file_free (file);
            return null;
        }
        var r = new Read ();
        var tag = TagLib.file_tag (file);
        if (tag != null) {
            r.title = taken (TagLib.tag_title (tag));
            r.artist = taken (TagLib.tag_artist (tag));
            r.album = taken (TagLib.tag_album (tag));
            r.track = (int) uint.min (TagLib.tag_track (tag), 9999);
        }
        r.album_artist = first (file, "ALBUMARTIST");
        r.disc = (int) leading_number (first (file, "DISCNUMBER")).clamp (0, 999);   // "1/2": the first
        var props = TagLib.file_audioproperties (file);
        if (props != null)
            r.length = (int64) int.max (TagLib.audioproperties_length (props), 0) * TimeSpan.SECOND;
        TagLib.file_free (file);
        return r;
    }

    /* The picture a song's file carries (its front cover, or the first one): its bytes,
     * and its type in type ("image/jpeg"). null: none, or the file can't be read. */
    public Bytes? picture (string path, out string type) {
        type = "";
        set_up ();
        var file = TagLib.file_new (path);
        if (file == null)
            return null;
        Bytes? bytes = null;
        if (TagLib.file_is_valid (file)) {
            void** props = TagLib.complex_property_get (file, "PICTURE");
            if (props != null) {
                void** from = props;   // the first one, or the front cover when there is one
                for (var i = 0; props[i] != null; i++) {
                    TagLib.PictureData one = {};
                    TagLib.picture_from_complex_property (props + i, ref one);
                    if (one.pictureType != null && (string) one.pictureType == "Front Cover") {
                        from = props + i;
                        break;
                    }
                }
                TagLib.PictureData pic = {};
                TagLib.picture_from_complex_property (from, ref pic);
                if (pic.data != null && pic.size > 0) {
                    var buf = new uint8[pic.size];
                    Memory.copy (buf, pic.data, pic.size);
                    bytes = new Bytes.take ((owned) buf);
                    type = pic.mimeType != null ? ((string) pic.mimeType).make_valid () : "";
                }
                TagLib.complex_property_free (props);
            }
        }
        TagLib.file_free (file);
        return bytes;
    }
}
