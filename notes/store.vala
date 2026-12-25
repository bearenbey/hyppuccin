/* store.vala — the notes folder: the notes in it (*.md, subfolders too, hidden files and
 * folders left out), newest first; finding them by their words; making one from a name;
 * reading one, and saving it in one step (a temp file renamed over it, so a note is
 * never half-written); telling when someone else changed it on disk; removing one to
 * the Trash and putting it back (Undo), with its time (tools/trash.vala: hyppuccin's one
 * Trash, where file managers find it too).
 *
 * The folder is bin/notesdir's: [notes] folder in rice.toml, ~/Notes when
 * it's unset (Notesdir.folder (), hypr/scripts/notesdir.vala).
 *
 * Errors are StoreErrors whose message says what happened, in a sentence ("Couldn't save
 * Ideas.md (no space left on device)."); the app adds what to do. */
namespace Notes {

    public errordomain StoreError {
        NAME,       // a name that can't be a note's
        CHANGED,    // someone else changed the note on disk since it was read or saved
        NOT_TEXT,   // a file that isn't UTF-8 text: Notes leaves it as it is
        TAKEN,      // putting a note back: another note has its name now
        FAILED      // reading, writing or moving failed; the message says why
    }

    /* What's known of a file on disk, to tell a change: whether it's there, its time (ns
     * since 1970), its size and its inode (a file saved by renaming over it has a new one).
     * Its permissions are kept for a note that's brought back; they tell no change. */
    public struct Stamp {
        public bool exists;
        public int64 mtime;
        public int64 size;
        public uint64 inode;
        public uint mode;

        public bool equal (Stamp o) {
            return exists == o.exists && (!exists || (mtime == o.mtime && size == o.size && inode == o.inode));
        }
    }

    /* A note in the folder. */
    public class Note : Object {
        public string path;    // where it is
        public string name;    // in the folder, without .md: "Ideas", "work/Plan"
        public int64 mtime;    // when it last changed: ns since 1970
        public int64 size;

        /* When it last changed, in local time. */
        public DateTime modified () {
            return new DateTime.from_unix_local (mtime / 1000000000).add_seconds ((mtime % 1000000000) / 1e9);
        }
    }

    /* A note that a search found, and where. */
    public class Found : Object {
        public Note note;
        public int line;    // the first line with the words, from 0 (-1: only the name has them)
        public string text; // that line ("" when line is -1)
    }

    /* A note that was removed, to put back (Undo): it's in the Trash meanwhile. */
    public class Removed : Object {
        public string path;      // where it was
        public string name;
        public Trash.Trashed item;
        public int64 mtime;

        /* Whether it's still in the Trash, to put back. */
        public bool in_trash {
            get {
                return Trash.exists (item.trashed);
            }
        }
    }

    /* A note's text read before, kept while the file stays the same. */
    class Cached {
        public Stamp stamp;
        public string text;
        public string folded;   // casefolded, for searches
    }

    public class Store : Object {
        /* The notes folder. */
        public string folder { get; private set; }

        HashTable<string, Cached> cache = new HashTable<string, Cached> (str_hash, str_equal);
        GenericArray<FileMonitor> monitors = new GenericArray<FileMonitor> ();
        uint settle = 0;

        /* Something in the folder changed on disk: a note made, saved, removed, moved
         * (after watch (); a burst of changes is told once). */
        public signal void changed ();

        public Store (string folder) {
            var f = folder;
            while (f.length > 1 && f.has_suffix ("/"))
                f = f.substring (0, f.length - 1);
            this.folder = f;
        }

        /* The store for the folder rice.toml names (Notesdir.folder ()). */
        public static Store from_settings () throws GLib.Error {
            return new Store (Notesdir.folder ());
        }

        // ── Files ──

        static int64 ns (Posix.timespec t) {
            return (int64) t.tv_sec * 1000000000 + (int64) t.tv_nsec;
        }

        static Stamp stamp_of (Posix.Stat st) {
            return Stamp () {exists = true, mtime = ns (st.st_mtim), size = (int64) st.st_size, inode = (uint64) st.st_ino,
                             mode = (uint) (st.st_mode & 07777)};
        }

        /* What's on disk at path now. */
        public static Stamp stamp (string path) {
            Posix.Stat st;
            if (Posix.stat (path, out st) != 0)
                return Stamp () {exists = false};
            return stamp_of (st);
        }

        /* Whether path changed on disk since `known` (from read or save): someone else
         * wrote it, removed it or put another file there. */
        public bool changed_on_disk (string path, Stamp known) {
            return !stamp (path).equal (known);
        }

        /* A file's name as the person knows it: its path in the folder. */
        string shown (string path) {
            var f = folder.has_suffix ("/") ? folder : folder + "/";
            return (path.has_prefix (f) ? path.substring (f.length) : Common.home_path (path)).make_valid ();
        }

        static string reason () {
            return Common.reason (Posix.errno);
        }

        /* The text of the note at path, as it is on disk, and its stamp. A file that isn't
         * UTF-8 text (or holds a NUL) is refused: editing it would change it. */
        public string read (string path, out Stamp stamp) throws StoreError {
            var fd = Posix.open (path, Posix.O_RDONLY | Posix.O_NONBLOCK | Posix.O_CLOEXEC);   // a pipe never waits
            if (fd < 0)
                throw new StoreError.FAILED ("Couldn't read %s (%s).", shown (path), reason ());
            Posix.Stat st;
            Posix.fstat (fd, out st);
            if (!Posix.S_ISREG (st.st_mode) && !Posix.S_ISDIR (st.st_mode)) {   // (a folder says so itself)
                Posix.close (fd);
                throw new StoreError.NOT_TEXT ("%s is a pipe or a device, so Notes leaves it as it is.", shown (path));
            }
            var data = new ByteArray ();
            var chunk = new uint8[65536];
            while (true) {
                var n = Posix.read (fd, chunk, chunk.length);
                if (n < 0 && Posix.errno == Posix.EINTR)
                    continue;
                if (n < 0) {
                    var why = reason ();
                    Posix.close (fd);
                    throw new StoreError.FAILED ("Couldn't read %s (%s).", shown (path), why);
                }
                if (n == 0)
                    break;
                data.append (chunk[0:(int) n]);
            }
            Posix.close (fd);
            stamp = stamp_of (st);
            var len = data.len;
            if (Posix.memchr (data.data, 0, len) != null)
                throw new StoreError.NOT_TEXT ("%s isn't plain text (it holds NUL bytes), so Notes leaves it as it is.", shown (path));
            data.append ({0});
            var text = (string) data.data;
            if (!text.validate ((ssize_t) len))
                throw new StoreError.NOT_TEXT ("%s isn't UTF-8 text, so Notes leaves it as it is.", shown (path));
            return text.substring (0, (long) len);
        }

        /* The file path names: a symbolic link's target, one that isn't there too. */
        static string target_of (string path) {
            var p = path;
            for (var k = 0; k < 40; k++) {   // as many links as Linux follows
                var real = Posix.realpath (p);
                if (real != null)
                    return real;
                try {
                    var to = FileUtils.read_link (p);
                    p = Path.is_absolute (to) ? to : Path.build_filename (Path.get_dirname (p), to);
                } catch (FileError e) {
                    return p;
                }
            }
            return path;
        }

        /* The permissions a new file gets: what the umask leaves. */
        static int new_mode () {
            var mask = Posix.umask (0);
            Posix.umask (mask);
            return (int) (0666 & ~mask);
        }

        /* text saved to path in one step (a symbolic link stays one: its file is saved).
         * known: the stamp from when the note was read or last saved; if the file changed
         * on disk since, nothing is written (CHANGED). A missing folder is made again, and
         * a missing file with the permissions known has, else a new file's.
         * → the stamp now */
        public Stamp save (string path, string text, Stamp? known = null) throws StoreError {
            if (known != null && changed_on_disk (path, known))
                throw new StoreError.CHANGED ("%s changed on disk since Notes read it.", shown (path));
            var real = target_of (path);
            var dir = Path.get_dirname (real);
            if (!FileUtils.test (dir, FileTest.IS_DIR) && DirUtils.create_with_parents (dir, 0777) != 0)
                throw new StoreError.FAILED ("Couldn't save %s (%s).", shown (path), reason ());
            var mode = -1;   // the file's own
            if (!stamp (real).exists)
                mode = known != null && known.mode != 0 ? (int) known.mode : new_mode ();
            try {
                Leadfile.write_atomic (real, text, mode);
            } catch (GLib.Error e) {   // "couldn't write PATH (WHY)": the why
                var msg = e.message;
                var open = msg.last_index_of (" (");
                var why = open >= 0 && msg.has_suffix (")") ? msg.substring (open + 2, msg.length - open - 3) : msg;
                throw new StoreError.FAILED ("Couldn't save %s (%s).", shown (path), why);
            }
            var now = stamp (real);
            forget (path);
            return now;
        }

        /* The file at path copied to `to` (a new one) byte for byte, whatever it holds. */
        public void copy (string path, string to) throws StoreError {
            try {
                File.new_for_path (path).copy (File.new_for_path (to), FileCopyFlags.NONE);
            } catch (GLib.Error e) {
                if (!(e is IOError.EXISTS))
                    FileUtils.unlink (to);   // never leave half a copy
                var why = (e is IOError.NO_SPACE) ? Common.reason (Posix.ENOSPC)
                          : (e is IOError.PERMISSION_DENIED) ? Common.reason (Posix.EACCES) : e.message;
                throw new StoreError.FAILED ("Couldn't copy %s (%s).", shown (path), why);
            }
        }

        void forget (string path) {
            cache.remove (path);
        }

        // ── The notes ──

        Note note_for (string path, string name, Stamp st) {
            var n = new Note ();
            n.path = path;
            n.name = name.make_valid ();   // to read; a name that isn't UTF-8 stays as it is in path
            n.mtime = st.mtime;
            n.size = st.size;
            return n;
        }

        void walk (string dir, string prefix, GenericArray<Note> into, HashTable<string, bool> seen, int depth) {
            if (depth > 32)
                return;
            Posix.Stat dst;
            if (Posix.stat (dir, out dst) != 0)
                return;
            var key = "%llu:%llu".printf ((uint64) dst.st_dev, (uint64) dst.st_ino);
            if (seen.contains (key))   // a link back to a folder already read
                return;
            seen.insert (key, true);
            Dir d;
            try {
                d = Dir.open (dir);
            } catch (FileError e) {
                return;
            }
            string? entry;
            while ((entry = d.read_name ()) != null) {
                if (entry.has_prefix ("."))
                    continue;
                var path = Path.build_filename (dir, entry);
                Posix.Stat st;
                if (Posix.stat (path, out st) != 0)
                    continue;
                if (Posix.S_ISDIR (st.st_mode)) {
                    walk (path, prefix + entry + "/", into, seen, depth + 1);
                } else if (Posix.S_ISREG (st.st_mode) && entry.has_suffix (".md") && entry.length > 3) {
                    into.add (note_for (path, prefix + entry.substring (0, entry.length - 3), stamp_of (st)));
                }
            }
        }

        /* The notes, newest first (by name when two changed at the same time). */
        public GenericArray<Note> list () {
            var notes = new GenericArray<Note> ();
            walk (folder, "", notes, new HashTable<string, bool> (str_hash, str_equal), 0);
            notes.sort ((a, b) => a.mtime != b.mtime ? (a.mtime > b.mtime ? -1 : 1) : strcmp (a.name, b.name));
            return notes;
        }

        /* The note at path (one in the folder), or null when it isn't there. */
        public Note? note_at (string path) {
            var st = stamp (path);
            if (!st.exists)
                return null;
            var f = folder.has_suffix ("/") ? folder : folder + "/";
            var rel = path.has_prefix (f) ? path.substring (f.length) : Path.get_basename (path);
            return note_for (path, rel.has_suffix (".md") ? rel.substring (0, rel.length - 3) : rel, st);
        }

        /* The notes with every word of query in their name or text, whatever the
         * case, newest first; each with the first line that has the words (all of them if
         * one line does, else the first that has one). */
        public GenericArray<Found> search (string query) {
            var found = new GenericArray<Found> ();
            string[] words = {};
            foreach (var w in Regex.split_simple ("\\s+", query.casefold ()))
                if (w != "")
                    words += w;
            var notes = list ();   // kept: .data on a temporary would be freed under the loop
            foreach (var note in notes.data) {
                Cached? c = cache.lookup (note.path);   // owned: a new one may take its place
                if (c == null || c.text == null || !c.stamp.equal (stamp (note.path))) {
                    Stamp st = stamp (note.path);
                    var text = "";
                    try {
                        text = read (note.path, out st);
                    } catch (StoreError e) {   // it can't be read, or isn't text: its name can still match
                    }
                    c = new Cached ();
                    c.stamp = st;
                    c.text = text;
                    c.folded = text.casefold ();
                    cache.insert (note.path, c);
                }
                var head = note.name.casefold ();
                var all = true;
                foreach (var w in words)
                    if (!(w in head) && !(w in c.folded))
                        all = false;
                if (!all)
                    continue;
                var f = new Found ();
                f.note = note;
                f.line = -1;
                f.text = "";
                if (words.length > 0) {
                    var folded = c.folded.split ("\n");
                    var any = -1;
                    for (var i = 0; i < folded.length && f.line < 0; i++) {
                        var every = true;
                        foreach (var w in words) {
                            if (w in folded[i]) {
                                if (any < 0)
                                    any = i;
                            } else {
                                every = false;
                            }
                        }
                        if (every)
                            f.line = i;
                    }
                    if (f.line < 0)
                        f.line = any;
                    if (f.line >= 0) {
                        var lines = c.text.split ("\n");   // casefolding keeps the line ends where they were
                        f.text = f.line < lines.length ? lines[f.line].replace ("\r", "") : "";
                    }
                }
                found.add (f);
            }
            return found;
        }

        // ── Making, removing, putting back ──

        /* The bytes a note's name leaves free for the names made from it: the temp file of a
         * save, its .trashinfo, "NAME (changed elsewhere).md". */
        const int NAME_ROOM = 20;

        /* Where the note called name is (name: the person's words; a .md at its end is
         * fine). A name that can't be a file's: NAME. */
        public string path_for (string name) throws StoreError {
            var n = name.strip ();
            if (n.has_suffix (".md"))
                n = n.substring (0, n.length - 3).strip ();
            if (n == "")
                throw new StoreError.NAME ("A note needs a name. Type one first.");
            if (n.has_prefix ("."))
                throw new StoreError.NAME ("A note's name can't start with a dot: the note would be hidden. Start it with something else.");
            if (n.length + 3 > 255)
                throw new StoreError.NAME ("That name is too long for a file. Make it shorter.");
            return Path.build_filename (folder, n + ".md");
        }

        /* The note called name: the one that's there (whatever the case of its name), or a
         * new, empty one. "/" can't be in a new note's name. */
        public Note create (string name) throws StoreError {
            var path = path_for (name);
            var st = stamp (path);
            if (st.exists)
                return note_at (path);
            var want = path.substring (folder.length).casefold ();
            Note? like = null;
            var alike = 0;
            var notes = list ();
            foreach (var n in notes.data)
                if (n.path.substring (folder.length).make_valid ().casefold () == want) {
                    like = n;
                    alike++;
                }
            if (alike == 1)   // with more than one, none is the one
                return like;
            var rel = path.substring (folder.length + 1);
            if ("/" in rel)
                throw new StoreError.NAME ("A note's name can't have a / in it. Take it out, or use another character.");
            if (rel.length + NAME_ROOM > 255)
                throw new StoreError.NAME ("That name is too long for a file. Make it shorter.");
            if (DirUtils.create_with_parents (folder, 0777) != 0)
                throw new StoreError.FAILED ("Couldn't make the notes folder %s (%s).", Common.home_path (folder), reason ());
            var fd = Posix.open (target_of (path), Posix.O_WRONLY | Posix.O_CREAT | Posix.O_EXCL, 0666);
            if (fd < 0 && Posix.errno != Posix.EEXIST)
                throw new StoreError.FAILED ("Couldn't make %s (%s).", shown (path), reason ());
            if (fd >= 0)
                Posix.close (fd);
            var made = note_at (path);
            if (made == null)
                throw new StoreError.FAILED ("Couldn't make %s (%s).", shown (path), reason ());
            return made;
        }

        /* The note at path, moved to the Trash (where file managers find it too). → what
         * puts it back */
        public Removed remove (string path) throws StoreError {
            var st = stamp (path);
            if (!st.exists)
                throw new StoreError.FAILED ("Couldn't remove %s (%s).", shown (path), Common.reason (Posix.ENOENT));
            Trash.Trashed item;
            try {
                item = Trash.move (path);
            } catch (GLib.Error e) {
                throw new StoreError.FAILED ("Couldn't remove %s (%s).", shown (path), e.message);
            }
            forget (path);
            var r = new Removed ();
            r.path = path;
            r.name = shown (path);
            if (r.name.has_suffix (".md"))
                r.name = r.name.substring (0, r.name.length - 3);
            r.item = item;
            r.mtime = st.mtime;
            return r;
        }

        /* A removed note back where it was, with its time (Undo). Another note there now:
         * TAKEN, and the removed one stays in the Trash. → the note */
        public Note restore (Removed r) throws StoreError {
            try {
                Trash.restore (r.item);
            } catch (Trash.TrashError.TAKEN e) {
                throw new StoreError.TAKEN ("Another note is called %s now. Rename it, then put this one back.", r.name);
            } catch (GLib.Error e) {
                throw new StoreError.FAILED ("Couldn't put %s back (%s).", r.name, e.message);
            }
            var n = note_at (r.path);
            if (n == null)
                throw new StoreError.FAILED ("Couldn't put %s back (%s).", r.name, Common.reason (Posix.ENOENT));
            return n;
        }

        // ── Watching ──

        void watch_dir (File dir) {
            try {
                var m = dir.monitor_directory (FileMonitorFlags.WATCH_MOVES);
                m.changed.connect (on_change);
                monitors.add (m);
            } catch (GLib.Error e) {   // a folder that can't be watched: the list is read again on request
            }
        }

        void on_change (File file, File? other, FileMonitorEvent event) {
            var name = file.get_basename () ?? "";
            var came = event == FileMonitorEvent.CREATED || event == FileMonitorEvent.MOVED_IN ? file
                     : event == FileMonitorEvent.RENAMED ? other : null;
            if (came != null && !(came.get_basename () ?? ".").has_prefix (".") && a_folder (came.get_path ()))
                watch_tree (came.get_path ());
            if (name.has_prefix (".") && !(other != null && !(other.get_basename () ?? ".").has_prefix (".")))
                return;   // a temp file of an atomic save, until it's renamed into place
            if (settle != 0)
                return;
            settle = Timeout.add_full (Priority.DEFAULT, 50, () => {
                settle = 0;
                changed ();
                return Source.REMOVE;
            });
        }

        /* changed is told when something in the folder (or a subfolder) changes on disk (a
         * folder that isn't there yet: call it again once a note is made). */
        public void watch () {
            unwatch ();
            watch_tree (folder);
        }

        static bool a_folder (string path) {
            return FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK);
        }

        /* The folder top and those in it: one can come with folders in it already. */
        void watch_tree (string top) {
            var dirs = new GenericArray<string> ();
            dirs.add (top);
            for (var i = 0; i < dirs.length && i < 1000; i++) {
                watch_dir (File.new_for_path (dirs[i]));
                try {
                    var d = Dir.open (dirs[i]);
                    string? e;
                    while ((e = d.read_name ()) != null) {
                        var p = Path.build_filename (dirs[i], e);
                        if (!e.has_prefix (".") && a_folder (p))
                            dirs.add (p);
                    }
                } catch (FileError e) {
                }
            }
        }

        /* changed isn't told any more. */
        public void unwatch () {
            foreach (var m in monitors.data)
                m.cancel ();
            monitors = new GenericArray<FileMonitor> ();
            if (settle != 0) {
                Source.remove (settle);
                settle = 0;
            }
        }
    }
}
