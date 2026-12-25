/* folder.vala — what a pane of Files shows: a folder's entries, sorted as people read
 * them (folders first, then by name: "file2" before "file10", "a" beside "A"), hidden
 * ones left out until they're asked for (Ctrl + H), found by their words, and kept up to
 * date while the folder changes on disk. The Trash is a folder too (TRASH): its entries
 * are what's in it (tools/trash.vala), newest first.
 *
 *   var f = new Folder (path, show_hidden);
 *   if (!f.load ()) show (f.error);            // "You don't have permission to open /root."
 *   foreach (var e in f.entries.data) …         // what's shown
 *   var found = f.find ("hol pic");             // every word in the name: found.length
 *   f.changed.connect (() => …);  f.watch ();   // one changed per burst of changes
 *   glyph (e).text ()                           // its glyph (or plain mark on the console)
 *
 * Loading is one enumeration with only the attributes shown, so 10,000 entries take a
 * few tens of milliseconds. The content type comes from the name (fast); open.vala looks
 * inside a file when it opens it. */
namespace Files {

    /* The Trash, as a pane's folder (State remembers it as this too). */
    public const string TRASH = "trash:///";

    public enum Kind {
        FOLDER,
        FILE,
        LINK,       // a link whose target is there (dir says whether it's a folder)
        BROKEN,     // a link whose target isn't
        SPECIAL     // a device, a pipe, a socket
    }

    /* One thing in a folder. */
    public class Entry : Object {
        public string name;           // as shown (a name that isn't UTF-8: its readable form)
        public string path;           // where it is (in the Trash: Trashed.trashed)
        public Kind kind;
        public bool dir;              // opens as a folder: a folder, or a link to one
        public bool hidden;           // .name, or listed in the folder's .hidden
        public int64 size;            // bytes (a link: its target's)
        public int64 mtime;           // when it last changed, seconds since 1970 (in the Trash: when it went)
        public string content_type;   // from the name: "inode/directory", "image/png"…
        public string? target;        // a link's target, as the link says it
        public bool executable;       // a program or a script you may run (it's still only opened)
        public Trash.Trashed? trashed;  // in the Trash: the item (where it was: trashed.original)
        internal string key = "";     // the sort key

        /* When it last changed (in the Trash: when it went), in local time; null for a time
         * no calendar has (past the year 9999). */
        public DateTime? modified () {
            return new DateTime.from_unix_local (mtime);
        }

        /* The muted note at the right of its row: a file's size and when it changed
         * ("4.2 MB · 14:03"), a folder's when, a link's target ("→ photo.jpg"), and in
         * the Trash the folder it came from and when it went. clock_format:
         * Common.time_format () (Tui.when). */
        public string note (DateTime now, string clock_format) {
            var at = modified ();
            var when = at != null ? Tui.when (at, now, clock_format) : "";
            if (trashed != null)
                return dotted (tilde (Path.get_dirname (trashed.original)), when);
            if (kind == Kind.LINK || kind == Kind.BROKEN)
                return "→ " + (target ?? "");
            if (dir || kind == Kind.SPECIAL)
                return when;
            return dotted (size_text (size), when);
        }

        static string dotted (string what, string when) {
            return when != "" ? "%s · %s".printf (what, when) : what;
        }
    }

    /* A path as a pane's title says it: ~ for home, ~/x in it. */
    public string tilde (string path) {
        if (path == TRASH)
            return "Trash";
        var home = home_dir ();
        return path == home ? "~" : Common.home_path (path);
    }

    /* The home folder ($HOME, read each call: checks move it). */
    public string home_dir () {
        var home = Environment.get_variable ("HOME");
        return home != null && home != "" ? home : Environment.get_home_dir ();
    }

    /* A size as the note says it: "4.2 MB". */
    public string size_text (int64 bytes) {
        return format_size ((uint64) int64.max (bytes, 0));
    }

    /* The nearest folder at or above path that's there (home when none is). */
    public string nearest (string path) {
        if (path == TRASH)
            return path;
        var p = Path.is_absolute (path) ? File.new_for_path (path).get_path () : home_dir ();
        while (p != null && !FileUtils.test (p, FileTest.IS_DIR)) {
            var up = Path.get_dirname (p);
            p = up != p ? up : null;
        }
        return p ?? home_dir ();
    }

    /* Why a folder couldn't be opened, in words. */
    public string open_error (string path, GLib.Error e) {
        var where = tilde (path);
        if (e is IOError.PERMISSION_DENIED)
            return "You don't have permission to open %s.".printf (where);
        if (e is IOError.NOT_FOUND)
            return "%s isn't there any more.".printf (where);
        if (e is IOError.NOT_DIRECTORY)
            return "%s isn't a folder.".printf (where);
        return "Couldn't open %s: %s.".printf (where, e.message);
    }

    // What one enumeration asks for: nothing more (fast-content-type: from the name only)
    const string ATTRS = "standard::name,standard::display-name,standard::type,standard::size,"
                         + "standard::is-hidden,standard::is-symlink,standard::symlink-target,"
                         + "standard::fast-content-type,time::modified,unix::mode";

    /* An entry from what GIO says of it (links followed: their target's type, size and
     * time; a broken link stays a link). */
    Entry entry_of (string folder, FileInfo info) {
        var e = new Entry ();
        e.name = info.get_display_name ();
        e.path = Path.build_filename (folder, info.get_name ());
        e.hidden = info.get_is_hidden ();
        e.size = info.get_size ();
        e.mtime = (int64) info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED);
        e.content_type = info.get_attribute_string (FileAttribute.STANDARD_FAST_CONTENT_TYPE) ?? "application/octet-stream";
        var type = info.get_file_type ();
        if (info.get_is_symlink ()) {
            e.target = info.get_symlink_target ();
            e.kind = type == FileType.SYMBOLIC_LINK ? Kind.BROKEN : Kind.LINK;
        } else {
            e.kind = type == FileType.DIRECTORY ? Kind.FOLDER : type == FileType.SPECIAL ? Kind.SPECIAL : Kind.FILE;
        }
        e.dir = type == FileType.DIRECTORY;
        if (type == FileType.REGULAR) {
            var mode = info.get_attribute_uint32 (FileAttribute.UNIX_MODE);
            e.executable = (mode & 0111) != 0
                           && (ContentType.can_be_executable (e.content_type)
                               || e.content_type == "application/octet-stream");   // no ending: a program, likely
        }
        return e;
    }

    /* folders first, then names as people read them; then the name itself (ties) */
    int by_name (Entry a, Entry b) {
        if (a.dir != b.dir)
            return a.dir ? -1 : 1;
        var c = strcmp (a.key, b.key);
        return c != 0 ? c : strcmp (a.name, b.name);
    }

    /* newest first (the Trash) */
    int by_time (Entry a, Entry b) {
        if (a.mtime != b.mtime)
            return a.mtime > b.mtime ? -1 : 1;
        return by_name (a, b);
    }

    /* Whether name holds every word of query, case aside ("" holds all). */
    public bool name_matches (string name, string query) {
        return Common.every_word (name.casefold (), query);
    }

    /* A folder's entries, sorted, and kept up to date (watch ()). */
    public class Folder : Object {
        public string path { get; private set; }

        /* Shown: hidden entries too. Setting it shows or hides them without reading again. */
        public bool show_hidden {
            get {
                return _show_hidden;
            }
            set {
                _show_hidden = value;
                filter ();
            }
        }

        /* What's shown, in order. */
        public GenericArray<Entry> entries = new GenericArray<Entry> ();
        /* Every entry, hidden ones too. */
        public GenericArray<Entry> all = new GenericArray<Entry> ();
        /* Why it couldn't be read, in words (null: it was). */
        public string? error = null;
        /* It was a drive's, and the drive has been unmounted: what's at path now is the bare
         * folder under it (error is set too). */
        public bool left = false;
        string changed_at = "";   // the folder's own time when it was read last
        uint64 dev = 0;   // the drive it was on when it was read first
        /* How long the last load took, µs. */
        public int64 load_time = 0;

        /* It changed on disk and was read again (after watch (); a burst of changes is
         * told once, about 100 ms after it starts). */
        public signal void changed ();

        bool _show_hidden = false;
        GenericArray<FileMonitor> monitors = new GenericArray<FileMonitor> ();
        uint settle = 0;

        public Folder (string path, bool show_hidden = false) {
            this.path = path == TRASH ? TRASH : (File.new_for_path (path).get_path () ?? path);
            _show_hidden = show_hidden;
        }

        ~Folder () {
            unwatch ();
        }

        public bool in_trash {
            get {
                return path == TRASH;
            }
        }

        /* Read it (again). false: error says why, and there are no entries. */
        public bool load () {
            var started = get_monotonic_time ();
            changed_at = mtime ();
            var list = new GenericArray<Entry> ();
            error = null;
            try {
                if (in_trash)
                    read_trash (list);
                else if (unmounted ())
                    throw new IOError.NOT_FOUND ("its drive isn't there any more");
                else
                    read (list);
            } catch (GLib.Error e) {
                error = open_error (path, e);
                list = new GenericArray<Entry> ();
            }
            foreach (var e in list.data)
                e.key = (e.name.casefold ()).collate_key_for_filename ();
            if (in_trash)
                list.sort (by_time);
            else
                list.sort (by_name);
            all = list;
            filter ();
            load_time = get_monotonic_time () - started;
            return error == null;
        }

        bool unmounted () {
            var now = Trash.device (path + "/.");
            left = dev != 0 && now != 0 && now != dev && now == Trash.device (path + "/..");
            if (now != 0 && !left)
                dev = now;
            return left;
        }

        void read (GenericArray<Entry> list) throws GLib.Error {
            var en = File.new_for_path (path).enumerate_children (ATTRS, FileQueryInfoFlags.NONE);
            FileInfo? info;
            while ((info = en.next_file ()) != null)
                list.add (entry_of (path, info));
            en.close ();
        }

        void read_trash (GenericArray<Entry> list) throws GLib.Error {
            foreach (var t in Trash.list ()) {
                FileInfo info;
                try {   // the item itself: a link in the Trash is a link
                    info = File.new_for_path (t.trashed).query_info (ATTRS, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                } catch (GLib.Error e) {
                    continue;   // its .trashinfo without the file: nothing to show
                }
                var e = entry_of (Path.get_dirname (t.trashed), info);
                if (info.get_is_symlink ())
                    e.kind = FileUtils.test (t.trashed, FileTest.EXISTS) ? Kind.LINK : Kind.BROKEN;
                e.name = Filename.display_name (t.name);
                e.hidden = t.name.has_prefix (".");
                e.mtime = t.when != null ? t.when.to_unix () : e.mtime;
                e.trashed = t;
                list.add (e);
            }
        }

        void filter () {
            var shown = new GenericArray<Entry> ();
            foreach (var e in all.data)
                if (_show_hidden || !e.hidden)
                    shown.add (e);
            entries = shown;
        }

        /* The shown entries whose names hold every word of query (case aside). */
        public GenericArray<Entry> find (string query) {
            var found = new GenericArray<Entry> ();
            foreach (var e in entries.data)
                if (name_matches (e.name, query))
                    found.add (e);
            return found;
        }

        /* Follow changes on disk: each burst is read again once, and told (changed).
         * unwatch () stops it (a Folder let go stops by itself). */
        public void watch () {
            unwatch ();
            string[] folders = in_trash ? info_folders () : new string[] {path};
            foreach (var f in folders) {
                try {
                    var m = File.new_for_path (f).monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
                    m.changed.connect (on_change);   // a method: the monitor doesn't keep the Folder
                    monitors.add (m);
                } catch (GLib.Error e) {
                }
            }
            if (mtime () != changed_at)   // between the reading and this
                soon ();
        }

        /* When it changed last; the Trash: each of its folders. */
        string mtime () {
            var said = "";
            foreach (var f in in_trash ? info_folders () : new string[] {path}) {
                Posix.Stat st;
                if (Posix.stat (f, out st) == 0)
                    said += "%lld.%09ld ".printf ((int64) st.st_mtim.tv_sec, st.st_mtim.tv_nsec);
            }
            return said;
        }

        static string[] info_folders () {
            string[] out_f = {};
            foreach (var top in Trash.trashes ())
                out_f += Path.build_filename (top, "info");
            return out_f;
        }

        public void unwatch () {
            foreach (var m in monitors.data)
                m.cancel ();
            monitors = new GenericArray<FileMonitor> ();
            if (settle != 0) {
                GLib.Source.remove (settle);
                settle = 0;
            }
        }

        void on_change (File file, File? other, FileMonitorEvent event) {
            soon ();
        }

        /* A change: read again about 100 ms after the first of a burst (longer when a
         * read takes long, so a big folder being filled isn't read without a break). */
        void soon () {
            if (settle != 0)
                return;
            var wait = (uint) int64.max (100, load_time * 2 / 1000);
            settle = Timeout.add (wait, () => {
                settle = 0;
                load ();
                changed ();
                return false;
            });
        }
    }

    // ── Glyphs (DESIGN.md › Icons: Material Design, one meaning, one glyph) ──

    // The same codes hyppuccin uses for these elsewhere: folder and file as Home cleanup
    // (settings/pages/home_cleanup.vala), a link to a file or folder as Neovim's file tree
    // (nvim/lua/hyppuccin/plugins.lua), text as About's licence row
    public const unichar GLYPH_FOLDER = 0xF024B;        // folder
    public const unichar GLYPH_FILE = 0xF0214;          // file
    public const unichar GLYPH_TEXT = 0xF0219;          // file-document: text and code
    public const unichar GLYPH_IMAGE = 0xF021F;         // file-image
    public const unichar GLYPH_AUDIO = 0xF0223;         // file-music
    public const unichar GLYPH_VIDEO = 0xF022B;         // file-video
    public const unichar GLYPH_ARCHIVE = 0xF05C4;       // zip-box
    public const unichar GLYPH_PDF = 0xF0226;           // file-pdf-box
    public const unichar GLYPH_PROGRAM = 0xF018D;       // console: a program or script (Neovim's shell scripts)
    public const unichar GLYPH_LINK = 0xF1177;          // file-link
    public const unichar GLYPH_FOLDER_LINK = 0xF19EE;   // folder-arrow-right
    public const unichar GLYPH_BROKEN = 0xF0338;        // link-off
    public const unichar GLYPH_SPECIAL = 0xF107B;       // file-cog: a device, a pipe, a socket

    /* A glyph and the plain mark the Linux console shows in its place (as ls -F marks:
     * / a folder, * a program, @ a link, ! a broken one, = a special file, - the rest). */
    public struct Glyph {
        public unichar code;
        public string plain;

        public Glyph (unichar code, string plain) {
            this.code = code;
            this.plain = plain;
        }

        /* What a row shows (Tui.glyph: the plain mark on the Linux console). */
        public string text () {
            return Tui.glyph (code, plain);
        }
    }

    const string[] ARCHIVES = {"application/zip", "application/x-tar", "application/x-compressed-tar",
                               "application/x-bzip", "application/x-bzip2", "application/x-bzip-compressed-tar",
                               "application/x-bzip2-compressed-tar", "application/gzip", "application/x-gzip",
                               "application/x-xz", "application/x-xz-compressed-tar", "application/x-7z-compressed",
                               "application/vnd.rar", "application/x-rar", "application/x-rar-compressed",
                               "application/zstd", "application/x-zstd-compressed-tar", "application/x-lzma",
                               "application/x-lzma-compressed-tar", "application/x-lz4", "application/x-cpio",
                               "application/x-archive", "application/java-archive", "application/x-zstd",
                               "application/vnd.debian.binary-package", "application/x-rpm"};

    /* By kind first, then by content type (a link: by where it goes). */
    public Glyph glyph (Entry e) {
        switch (e.kind) {
            case Kind.FOLDER:
                return Glyph (GLYPH_FOLDER, "/");
            case Kind.LINK:
                return e.dir ? Glyph (GLYPH_FOLDER_LINK, "@") : Glyph (GLYPH_LINK, "@");
            case Kind.BROKEN:
                return Glyph (GLYPH_BROKEN, "!");
            case Kind.SPECIAL:
                return Glyph (GLYPH_SPECIAL, "=");
            default:
                break;
        }
        var t = e.content_type;
        if (t == "application/pdf")
            return Glyph (GLYPH_PDF, "-");
        if (t.has_prefix ("image/"))
            return Glyph (GLYPH_IMAGE, "-");
        if (t.has_prefix ("audio/"))
            return Glyph (GLYPH_AUDIO, "-");
        if (t.has_prefix ("video/"))
            return Glyph (GLYPH_VIDEO, "-");
        if (t in ARCHIVES)
            return Glyph (GLYPH_ARCHIVE, "-");
        if (e.executable)
            return Glyph (GLYPH_PROGRAM, "*");
        if (t.has_prefix ("text/") || ContentType.is_a (t, "text/plain"))
            return Glyph (GLYPH_TEXT, "-");
        return Glyph (GLYPH_FILE, "-");
    }
}
