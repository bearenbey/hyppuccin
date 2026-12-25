/* files/jobs.vala — what Files does to files: copy, move, move to the Trash, delete
 * forever (what's in the Trash), rename and make a folder, each in a thread of its own so
 * the screen stays live through a 4 GB copy; and the journal that undoes them.
 *
 *   var jobs = new Files.Jobs ();
 *   var job = jobs.copy ({"/home/me/a.jpg", "/home/me/b.jpg"}, "/home/me/Pictures");
 *   job.progress.connect (() => meter (job.fraction, job.doing ()));   // at most every 100 ms
 *   job.done.connect (() => say (job.text (), job.problem != null));    // "Copied 2 files to Pictures."
 *   job.stop ();                                                        // Esc: "Stopped copying: 40 of 120 copied."
 *   jobs.undo ();  jobs.redo ();                                        // Ctrl + Z, Ctrl + Y: jobs too
 *
 * job.made: where what it was given is now (to choose it in the pane). Files.name_problem ()
 * says why a typed name can't be one, before a rename or a new folder is tried.
 *
 * The signals come on the main loop of the thread that started the job. Jobs run side by
 * side; each one's undo goes in the journal when it ends (stopped ones too), in the order
 * they end. Undo and Redo keep that order: they wait for each other, and for what was only
 * just started (Ctrl + Z right after F2 undoes that rename, not the job before it). A new
 * job empties the redo list. Jobs.taking () says which running job has a file already: two
 * at once on one file would pull it apart.
 *
 * The rules: links are copied and moved as links, never followed; a copy keeps the times
 * and the permissions (not the owner). A move on one drive is a rename; across drives
 * it's a copy, then the original goes, all or nothing for each file or folder; one that
 * changed while it was copied stays, as the copy lacks what's new. A folder
 * never goes into itself. A name that's taken: in the same folder (a copy of a file onto
 * itself) the copy is "name (copy).ext", then "name (copy 2).ext"; anywhere else the old
 * one goes to the Trash first, so Undo brings it back; a folder onto a folder merges, by
 * the same rule for each file in it. Out of the Trash, a copy or a move takes the name
 * the file had before it went (the Trash may call it "a.2.txt"); a move takes its
 * .trashinfo away too, and Undo puts both back, so it's in the Trash as before. */
namespace Files {

    /* What a job does. */
    public enum JobKind { COPY, MOVE, TRASH, DELETE, RENAME, NEW_FOLDER, UNDO, REDO }

    // ── Seams: the checks slow jobs down, and move as if across drives ──

    /* Called in the job's thread before each file and each piece of a big one. */
    [CCode (has_target = false)]
    public delegate void Pace (string name);
    public Pace? pace = null;
    public bool across_drives = false;   // true: every move copies, then removes (as between drives)

    [CCode (cname = "copy_file_range", cheader_filename = "unistd.h", feature_test_macro = "_GNU_SOURCE")]
    extern ssize_t copy_file_range (int fd_in, int64* off_in, int fd_out, int64* off_out, size_t len, uint flags);
    [CCode (cname = "SEEK_DATA", cheader_filename = "unistd.h", feature_test_macro = "_GNU_SOURCE")]
    extern const int SEEK_DATA;
    [CCode (cname = "SEEK_HOLE", cheader_filename = "unistd.h", feature_test_macro = "_GNU_SOURCE")]
    extern const int SEEK_HOLE;
    [CCode (cname = "AT_FDCWD", cheader_filename = "fcntl.h")]
    extern const int AT_FDCWD;

    const int64 CHUNK = 4 << 20;                  // a big file is copied in pieces this size
    const int64 REPORT_EVERY = 100 * 1000;        // µs between progress signals
    public const int HISTORY = 100;               // jobs the journal keeps

    errordomain Halt {
        STOPPED,   // stop (): the job ends where it is
        FATAL      // the place it writes to can't take more (full, read-only): the rest would fail too
    }

    /* What a job did to one file or folder, and so what undoes it. */
    enum Did {
        COPIED,       // a: the copy (undo: to the Trash; item: it there)
        MOVED,        // a → b (a rename too)
        TRASHED,      // item: it in the Trash (a: where it was)
        UNMADE,       // a: a folder a merge emptied and removed (mode, times: its own)
        NEW_FOLDER,   // a: the folder
        UNTRASHED     // a: the .trashinfo of what a move took out of the Trash (info: what it said)
    }

    class Step : Object {
        public Did did;
        public string a;
        public string b;
        public Trash.Trashed? item = null;
        public bool folder = false;     // it's a folder (for the words)
        public bool replaced = false;   // TRASHED: the old one a copy or a move took the place of
        public Step? taker = null;      // replaced: the step of the one that took its place
        public bool alone = false;      // COPIED, MOVED: its file is gone for good
        public Posix.mode_t mode = 0;
        public Posix.timespec atime;
        public Posix.timespec mtime;
        public string? name = null;     // MOVED out of the Trash: what it was called before it went there
        public string info = "";        // UNTRASHED: the .trashinfo's text, for putting it back

        public Step (Did did, string a, string b = "") {
            this.did = did;
            this.a = a;
            this.b = b;
        }

        /* It counts in the words: one of the files the job was about, not a replaced one. */
        public bool counts {
            get {
                return !replaced && did != Did.UNMADE && did != Did.UNTRASHED;
            }
        }
    }

    /* A job in the journal: its steps, and its words. */
    class Record : Object {
        public JobKind kind;
        public GenericArray<Step> steps = new GenericArray<Step> ();
        public string said = "";   // the job's own words, for Redo
        public string what = "";   // "report.pdf", "3 files"
        public string noun = "files";
        public string from = "";   // MOVE: the folder they came from; RENAME: the old name
        public string to = "";     // COPY, MOVE: the folder they went to; RENAME: the new name
        public bool partly = false;   // COPY: stopped, so a folder's copy may be half of it: "Copied Trip" isn't so
        public int by = 0;         // the turn of the job that put it in the journal
        public int put = 0;        // its place among all that were ever put there

        /* The entry with only these of its steps: a part's words say what that part is. */
        public Record with_steps (GenericArray<Step> list) {
            var e = new Record ();
            e.kind = kind;
            e.said = said;
            e.what = what;
            e.noun = noun;
            e.from = from;
            e.to = to;
            e.partly = partly;
            foreach (var s in list.data)
                e.steps.add (s);
            if (list.length != steps.length)
                e.recount ();
            return e;
        }

        /* Its words again, from the steps there are: what was done, not what was asked. */
        public void recount () {
            int files = 0, folders = 0;
            string one = "";
            foreach (var s in steps.data)
                if (s.counts) {
                    if (s.folder)
                        folders++;
                    else
                        files++;
                    one = s.name ?? Path.get_basename (s.a);
                }
            noun = folders == 0 ? "files" : files == 0 ? "folders" : "items";
            what = files + folders == 1 ? one : "%d %s".printf (files + folders, noun);
            switch (kind) {
                case JobKind.COPY: said = partly ? "Put what was copied back from the Trash." : "Copied %s to %s.".printf (what, to); break;
                case JobKind.MOVE: said = "Moved %s to %s.".printf (what, to); break;
                case JobKind.TRASH: said = "Moved %s to the Trash.".printf (what); break;
                default: break;
            }
        }
    }

    internal enum Side { SOURCE, DEST }

    internal enum Verb { COPY, MOVE, TRASH, DELETE, RENAME, MAKE, PUT_BACK }

    enum Outcome { DONE, KEEP, DROP }   // a step undone or redone; to try again later; gone for good

    // ── Words ──

    /* A folder as the words name it: "Pictures", "your home folder". */
    public string place_name (string folder) {
        var home = Environment.get_variable ("HOME") ?? Environment.get_home_dir ();
        if (folder == home)
            return "your home folder";
        if (folder == "/")
            return "the file system";
        return Path.get_basename (folder);
    }

    /* The drive path is on, when it isn't connected now: its name (/run/media/you/STICK), or null. */
    public string? drive_away (string path) {
        if (!path.has_prefix (DRIVES))
            return null;
        var parts = path.substring (DRIVES.length).split ("/");   // you, the drive, and what's on it
        if (parts.length < 3 || Trash.exists (DRIVES + parts[0] + "/" + parts[1]))
            return null;
        return parts[1];
    }

    public unowned string DRIVES = "/run/media/";   // where udisks2 mounts them; the checks have their own

    /* The name of what's at path: what a Trash item was called before it went (the Trash
     * may call it "a.2.txt"), else its own. */
    public string item_name (string path) {
        var t = Trash.find (path);
        return t != null ? t.name : Path.get_basename (path);
    }

    /* What a list of paths is, in words: "report.pdf", "3 files", "2 folders",
     * "2 files and a folder". */
    string what_of (string[] paths, out string noun) {
        int files = 0, folders = 0;
        foreach (var p in paths)
            if (FileUtils.test (p, FileTest.IS_DIR) && !FileUtils.test (p, FileTest.IS_SYMLINK))
                folders++;
            else
                files++;
        noun = folders == 0 ? "files" : files == 0 ? "folders" : "items";
        if (paths.length == 1)
            return item_name (paths[0]);
        if (folders == 0)
            return "%d files".printf (files);
        if (files == 0)
            return "%d folders".printf (folders);
        return "%s and %s".printf (files == 1 ? "a file" : "%d files".printf (files),
                                   folders == 1 ? "a folder" : "%d folders".printf (folders));
    }

    /* Why a name can't be one, or null when it can. */
    public string? name_problem (string name) {
        if (name.strip () == "")
            return "a name can't be empty. Type one.";
        if ("/" in name)
            return "a name can't have a / in it. Take it out, or use another character.";
        if (name == "." || name == "..")
            return ". and .. are names every folder keeps for itself. Pick another.";
        if (name.length > 255)
            return "the name is too long. Use a shorter one.";
        return null;
    }

    /* The errno a GLib.Error from the Trash or GIO stands for (0: none of these). */
    int errno_of (GLib.Error e) {
        if (e is FileError.NOSPC)
            return Posix.ENOSPC;
        if (e is FileError.ACCES || e is FileError.PERM)
            return Posix.EACCES;
        if (e is FileError.ROFS)
            return Posix.EROFS;
        if (e is FileError.NOENT)
            return Posix.ENOENT;
        if (e is IOError.NO_SPACE)
            return Posix.ENOSPC;
        if (e is IOError.PERMISSION_DENIED)
            return Posix.EACCES;
        if (e is IOError.READ_ONLY)
            return Posix.EROFS;
        if (e is IOError.NOT_FOUND)
            return Posix.ENOENT;
        if (e is IOError.FILENAME_TOO_LONG)
            return Posix.ENAMETOOLONG;
        if (e is IOError.EXISTS)
            return Posix.EEXIST;
        if (e is IOError.BUSY)
            return Posix.EBUSY;
        if (e is IOError.NOT_EMPTY)
            return Posix.ENOTEMPTY;
        if (e is IOError.INVALID_ARGUMENT)
            return Posix.EINVAL;
        if (e is IOError.CANCELLED)
            return Posix.ECANCELED;
        return 0;
    }

    /* Why something failed, then what to do: the part of a sentence after "Couldn't copy
     * photo.jpg: ". side: whether the file itself (SOURCE) or the place it was going
     * (DEST) failed; folder: the folder to name (null: the one path is in). */
    internal string why (Verb verb, int err, Side side, string path, string? folder) {
        var where = Common.home_path (folder ?? Path.get_dirname (path));
        switch (err) {
            case Posix.ENOSPC:
                return "the drive is full. Free some space, then try again.";
            case Posix.EDQUOT:
                return "you've used all the space you're allowed on that drive. Free some, then try again.";
            case Posix.EACCES:
            case Posix.EPERM:
                if (verb == Verb.COPY && side == Side.SOURCE)
                    return "you don't have permission to read it. Ask for access, or leave it out.";
                if (verb == Verb.MOVE && side == Side.SOURCE)
                    return "you don't have permission in %s. Copy it instead, or ask for access.".printf (where);
                if (verb == Verb.COPY || verb == Verb.MOVE)
                    return "you don't have permission in %s. Pick another folder, or ask for access.".printf (where);
                if (verb == Verb.DELETE)
                    return "you don't have permission to remove it. Ask for access, then try again.";
                return "you don't have permission in %s. Ask for access, then try again.".printf (where);
            case Posix.EROFS:
                if (verb == Verb.MOVE && side == Side.SOURCE)
                    return "it's on a drive that can only be read. Copy it instead.";
                if ((verb == Verb.COPY || verb == Verb.MOVE) && side == Side.DEST)
                    return "%s is on a drive that can only be read. Pick another folder.".printf (where);
                return "it's on a drive that can only be read.";
            case Posix.ENOENT:
                if (verb == Verb.PUT_BACK && folder != null)   // an Undo has no other folder to pick
                    return "%s isn't there any more. Move it by hand to where you want it.".printf (where);
                if (side == Side.DEST && folder != null)
                    return "%s isn't there any more. Pick another folder.".printf (where);
                return "it isn't there any more.";
            case Posix.ENAMETOOLONG:
                if (verb == Verb.RENAME || verb == Verb.MAKE)
                    return "the name is too long. Use a shorter one.";
                return "its name is too long for %s. Rename it shorter, then try again.".printf (where);
            case Posix.EEXIST:
            case Posix.ENOTEMPTY:
                return "something else is called that there now. Move it away, then try again.";
            case Posix.EBUSY:
            case Posix.ETXTBSY:
                return "it's in use. Close what's using it, then try again.";
            case Posix.EIO:
                return "the drive couldn't be read or written. Check it, then try again.";
            case Posix.EINVAL:
                return "the drive doesn't take that name. Rename it, then try again.";
            case Posix.EFBIG:
                return "it's too big for that drive. Pick another one.";
            case Posix.ENOTSUP:
                return "it's a device or a socket, not a file. Leave it out.";
            default:
                return Common.reason (err) + ". Try again.";
        }
    }

    /* "copy photo.jpg", "move photo.jpg to the Trash": what Couldn't is followed by. */
    internal string verb_phrase (Verb verb, string name) {
        switch (verb) {
            case Verb.COPY: return "copy " + name;
            case Verb.MOVE: return "move " + name;
            case Verb.TRASH: return "move %s to the Trash".printf (name);
            case Verb.DELETE: return "delete %s forever".printf (name);
            case Verb.RENAME: return "rename " + name;
            case Verb.MAKE: return "make the folder " + name;
            default: return "put %s back".printf (name);
        }
    }

    // ── A job ──

    public class Job : Object {
        public JobKind kind { get; private set; }
        public int files_done { get; private set; }
        public int files_total { get; private set; default = -1; }   // -1: still counting
        public int64 bytes_done { get; private set; }
        public int64 bytes_total { get; private set; }
        public string current { get; private set; default = ""; }   // the name it's on
        public bool running { get; private set; default = true; }
        public bool stopped { get; private set; }
        public string said { get; private set; default = ""; }      // what it did: "Copied 3 files to Pictures."
        public string? problem { get; private set; }                // what failed, why, and what to do
        /* Where what it was given is now (for choosing it in the pane). */
        public string[] made {
            owned get {
                string[] list = {};
                foreach (var p in made_list.data)
                    list += p;
                return list;
            }
        }
        GenericArray<string> made_list = new GenericArray<string> ();
        string what = "";         // what it was given, in words: "report.pdf", "3 files"
        string noun = "files";    // "files", "folders" or "items"

        /* Where it is: on the main loop, at most every 100 ms. */
        public signal void progress ();
        /* It ended (done, failed or stopped): on the main loop, once. */
        public signal void done ();

        // What it was given
        internal string[] paths = {};
        internal string folder = "";
        internal string name = "";
        internal Trash.Trashed[] items = {};
        internal Record? entry = null;   // UNDO, REDO: what it undoes or redoes; the rest: what it did (at the end)
        internal Jobs? owner = null;
        internal int64 asked = 0;   // when it was asked for
        internal int turn = 0;      // the how-manieth job it is
        internal int seen = 0;      // what the journal had held by then: an Undo takes nothing newer…
        internal GenericArray<Job> after = new GenericArray<Job> ();   // …but what these left, which it waits for
        internal Job? meant = null;        // UNDO: the job still running that it's there to undo
        internal string? instead = null;   // UNDO: that one's words, when it left nothing to undo
        /* It has started: it isn't waiting for its turn any more. */
        public bool begun { get; internal set; default = false; }
        internal bool replays {
            get {
                return kind == JobKind.UNDO || kind == JobKind.REDO;
            }
        }

        Cancellable cancel = new Cancellable ();
        MainContext context;
        Thread<bool>? thread = null;

        // The thread's own, read on the main loop once it's done
        internal GenericArray<Step> steps = new GenericArray<Step> ();   // what it did (UNDO, REDO: the steps it undid or redid)
        internal GenericArray<Step> kept = new GenericArray<Step> ();    // UNDO, REDO: to try again later
        GenericSet<string> no_info = new GenericSet<string> (str_hash, str_equal);   // UNDO: what can't go back into the Trash now
        GenericArray<Step> remade = new GenericArray<Step> ();           // UNDO: the folders it made again
        int w_files = 0;
        int w_files_total = -1;
        int64 w_bytes = 0;
        int64 w_bytes_total = 0;
        string w_current = "";
        int64 last_report = 0;
        bool count_leaves = false;   // COPY: files_done counts each file in the folders
        int items_done = 0;          // of what it was given, done in full
        int items_total = 0;
        int main_total = 0;          // UNDO, REDO: the steps that count in the words
        int main_done = 0;
        int replaced = 0;
        string replaced_name = "";   // the last one replaced
        int replaced_back = 0;
        int already = 0;             // MOVE: already there
        int problems = 0;
        string? first_phrase = null; // the first problem: "copy photo.jpg"
        string? first_why = null;    //    "the drive is full. Free some space, then try again."
        string? first_whole = null;  //    or a whole sentence of its own
        string? as_name = null;      // COPY of one file into its own folder: the copy's name
        bool halted = false;
        bool from_trash = false;     // COPY, MOVE: what it was given came out of the Trash
        HashTable<string, bool> predicted = new HashTable<string, bool> (str_hash, str_equal);
        // the first failure of an all-or-nothing copy (a move across drives)
        int last_err = 0;
        bool last_reading = false;   // the file itself failed (else the place it was going)
        string last_path = "";       // the file that failed
        string? last_folder = null;  // the folder the words name (null: the one last_path is in)
        bool last_changed = false;   // last_path changed while it was copied
        string? last_mount = null;   // "a drive is mounted inside it, at …": it can't leave its drive
        bool landed = false;         // something of the copy is where it goes: this job made that
        HashTable<string, Posix.Stat?> copied = new HashTable<string, Posix.Stat?> (str_hash, str_equal);   // as each was
        HashTable<string, Posix.Stat?> laid = new HashTable<string, Posix.Stat?> (str_hash, str_equal);     // its copies, as this job made them

        internal Job (JobKind kind) {
            this.kind = kind;
        }

        /* Whether it changed anything, once it has ended: what Undo undoes. */
        public bool did_something {
            get {
                return steps.length > 0;
            }
        }

        /* Stop it where it is: what's done stays done (and Undo undoes it). One that still
         * waits for its turn ends at once. */
        public void stop () {
            cancel.cancel ();
            if (owner != null && owner.dropped (this))
                finish ();
        }

        /* How far it is, from 0 to 1: by the bytes when it copies, else by the files. */
        public double fraction {
            get {
                if (bytes_total > 0)
                    return double.min (1, (double) bytes_done / bytes_total);
                if (files_total > 0)
                    return double.min (1, (double) files_done / files_total);
                return running ? 0 : 1;
            }
        }

        /* Where it is, in words for the status line: "Copying photo.jpg · 3 of 120". */
        public string doing () {
            var on = current != "" ? current : what;
            string verb;
            switch (kind) {
                case JobKind.COPY: verb = "Copying " + on; break;
                case JobKind.MOVE: verb = "Moving " + on; break;
                case JobKind.TRASH: verb = "Moving %s to the Trash".printf (on); break;
                case JobKind.DELETE: verb = "Deleting " + on; break;
                case JobKind.RENAME: verb = "Renaming " + on; break;
                case JobKind.NEW_FOLDER: verb = "Making the folder " + on; break;
                case JobKind.UNDO: verb = "Undoing"; break;
                default: verb = "Redoing"; break;
            }
            if (files_total < 0)
                return verb + ": counting the files";
            if (files_total <= 1)
                return verb;
            return "%s · %d of %d".printf (verb, int.min (files_done + 1, files_total), files_total);
        }

        /* What the status line says when it ends: the problem when there's one, else what it did. */
        public string text () {
            if (problem != null && said != "")
                return said + " " + problem;
            return problem ?? said;
        }

        // ── Running it ──

        internal void start () {
            context = MainContext.ref_thread_default ();
            if (kind == JobKind.COPY)
                count_leaves = true;
            if (kind == JobKind.DELETE) {   // the words, from what's there before it changes
                string[] trashed = {};
                foreach (var t in items)
                    trashed += t.trashed;
                what = items.length == 1 ? items[0].name : what_of (trashed, out noun);
            } else if (kind == JobKind.NEW_FOLDER) {
                what = name;
            } else if (kind != JobKind.UNDO && kind != JobKind.REDO) {
                what = what_of (paths, out noun);
            }
            thread = new Thread<bool> ("files-job", () => {
                try {
                    work ();
                } catch (Halt h) {
                    halted = h is Halt.FATAL;
                }
                post (() => {
                    finish ();
                    return false;
                });
                return true;
            });
        }

        void post (owned SourceFunc fn) {
            var src = new IdleSource ();
            src.set_callback ((owned) fn);
            src.attach (context);
        }

        /* The counters to the main loop (every REPORT_EVERY at most, unless now). */
        void report (bool now = false) {
            var t = get_monotonic_time ();
            if (!now && t - last_report < REPORT_EVERY)
                return;
            last_report = t;
            var f = w_files;
            var ft = w_files_total;
            var b = w_bytes;
            var bt = w_bytes_total;
            var c = w_current;
            post (() => {
                if (!running)
                    return false;
                files_done = f;
                files_total = ft;
                bytes_done = b;
                bytes_total = bt;
                current = c;
                progress ();
                return false;
            });
        }

        void stop_here () throws Halt {
            if (cancel.is_cancelled ())
                throw new Halt.STOPPED ("stopped");
        }

        /* On to the next file: name it, let the checks slow it, stop when asked. */
        void step_on (string path) throws Halt {
            stop_here ();
            w_current = Path.get_basename (path);
            if (pace != null)
                pace (w_current);
            report ();
            stop_here ();
        }

        void work () throws Halt {
            switch (kind) {
                case JobKind.COPY: copy_all (); break;
                case JobKind.MOVE: move_all (); break;
                case JobKind.TRASH: trash_all (); break;
                case JobKind.DELETE: delete_all (); break;
                case JobKind.RENAME: rename_one (); break;
                case JobKind.NEW_FOLDER: make_folder (); break;
                case JobKind.UNDO: replay (true); break;
                case JobKind.REDO: replay (false); break;
            }
        }

        // ── Problems ──

        void note (string phrase, string why_text) {
            problems++;
            if (first_phrase == null && first_whole == null) {
                first_phrase = phrase;
                first_why = why_text;
            }
        }

        void note_whole (string sentence) {
            problems++;
            if (first_phrase == null && first_whole == null)
                first_whole = sentence;
        }

        /* A file that failed, and why (errno); a full or read-only place ends the job. */
        void fail (Verb verb, string path, int err, Side side, string? folder) throws Halt {
            note (verb_phrase (verb, Path.get_basename (path)), why (verb, err, side, path, folder));
            if (side == Side.DEST && (err == Posix.ENOSPC || err == Posix.EDQUOT || err == Posix.EROFS))
                throw new Halt.FATAL ("full");
        }

        void fail_error (Verb verb, string path, GLib.Error e, Side side, string? folder) throws Halt {
            if (e is IOError.CANCELLED)
                throw new Halt.STOPPED ("stopped");
            if (e is Trash.TrashError.NO_TRASH) {
                note (verb_phrase (verb, Path.get_basename (path)),
                      "its drive has no Trash you can write to. Move it to your home folder first.");
                return;
            }
            if (e is Trash.TrashError) {
                note (verb_phrase (verb, Path.get_basename (path)), e.message + ".");
                return;
            }
            var err = errno_of (e);
            if (err != 0)
                fail (verb, path, err, side, folder);
            else
                note (verb_phrase (verb, Path.get_basename (path)), e.message + ". Try again.");
        }

        // ── Looking ──

        static string[] names_in (string folder, out int err) {
            err = 0;
            string[] names = {};
            Dir dir;
            try {
                dir = Dir.open (folder);
            } catch (FileError e) {
                err = (e is FileError.NOENT) ? Posix.ENOENT : (e is FileError.ACCES || e is FileError.PERM) ? Posix.EACCES : Posix.EIO;
                return names;
            }
            string? n;
            while ((n = dir.read_name ()) != null)
                names += n;
            return names;
        }

        /* The files (and folders, with dirs) under path and their bytes, added to the totals. */
        void count_tree (string path, bool dirs = false) throws Halt {
            Posix.Stat st;
            if (Posix.lstat (path, out st) != 0)
                return;
            if (Posix.S_ISDIR (st.st_mode)) {
                int err;
                foreach (var n in names_in (path, out err)) {
                    stop_here ();
                    count_tree (Path.build_filename (path, n), dirs);
                }
                if (dirs)
                    w_files_total++;
            } else {
                w_files_total++;
                if (Posix.S_ISREG (st.st_mode))
                    w_bytes_total += (int64) st.st_size;
            }
        }

        static int64 bytes_under (string path) {
            Posix.Stat st;
            if (Posix.lstat (path, out st) != 0)
                return 0;
            if (Posix.S_ISREG (st.st_mode))
                return (int64) st.st_size;
            if (!Posix.S_ISDIR (st.st_mode))
                return 0;
            int64 n = 0;
            int err;
            foreach (var name in names_in (path, out err))
                n += bytes_under (Path.build_filename (path, name));
            return n;
        }

        static bool same (Posix.Stat a, Posix.Stat b) {
            return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
        }

        /* Whether src is a folder that dest is, or is inside. */
        static bool into_itself (string src, string dest) {
            Posix.Stat st;
            if (Posix.lstat (src, out st) != 0 || !Posix.S_ISDIR (st.st_mode))
                return false;
            var a = Posix.realpath (src);
            var b = Posix.realpath (dest);
            if (a == null || b == null)
                return false;
            if (b == a || b.has_prefix (a == "/" ? "/" : a + "/"))
                return true;
            Posix.Stat up;   // the same folder can be mounted in a second place: there it has another path
            for (var p = b; ; p = Path.get_dirname (p)) {
                if (Posix.stat (p, out up) == 0 && same (st, up))
                    return true;
                if (p == "/")
                    return false;
            }
        }

        /* The first folder under (and above) path that you can't change, so path can't be
         * removed from it; null when it all can be. */
        static string? unremovable (string path) {
            if (Posix.access (Path.get_dirname (path), Posix.W_OK | Posix.X_OK) != 0)
                return Path.get_dirname (path);
            Posix.Stat st;
            if (Posix.lstat (path, out st) != 0 || !Posix.S_ISDIR (st.st_mode))
                return null;
            if (Posix.access (path, Posix.W_OK | Posix.X_OK | Posix.R_OK) != 0)
                return path;
            int err;
            foreach (var n in names_in (path, out err)) {
                var deeper = unremovable (Path.build_filename (path, n));
                if (deeper != null)
                    return deeper;
            }
            return null;
        }

        /* Permissions a copy keeps: all of them, but set-user and set-group only when the
         * original is yours (a copy is always yours). */
        static Posix.mode_t mode_of (Posix.Stat st) {
            var m = st.st_mode & 07777;
            if (st.st_uid != Posix.getuid ())
                m &= ~06000;
            return (Posix.mode_t) m;
        }

        static void keep_folder_looks (string dst, Posix.Stat st) {
            Posix.chmod (dst, mode_of (st));
            Posix.timespec[] times = {st.st_atim, st.st_mtim};
            Posix.utimensat (AT_FDCWD, dst, times, 0);
        }

        /* The copy's name when it's copied into its own folder: "photo (copy).jpg", then
         * "photo (copy 2).jpg" (a copy of a copy counts on: never "(copy) (copy)"). */
        public static string copy_name (string path, bool folder) {
            var dir = Path.get_dirname (path);
            string stem, ext;
            if (folder) {
                stem = Path.get_basename (path);
                ext = "";
            } else {
                Trash.split_ext (Path.get_basename (path), out stem, out ext);
            }
            try {
                MatchInfo m;
                if (new Regex ("^(.*) \\(copy( \\d+)?\\)$", RegexCompileFlags.RAW).match (stem, 0, out m))   // RAW: any bytes
                    stem = m.fetch (1);
            } catch (RegexError e) {
            }
            for (var k = 1; ; k++) {
                var n = Trash.fitting (stem, k == 1 ? " (copy)" : " (copy %d)".printf (k), ext, Trash.NAME_MAX);
                var p = Path.build_filename (dir, n);
                if (!Trash.exists (p))
                    return p;
            }
        }

        // ── Copying ──

        /* The bytes of in to out (size of them), holes kept as holes; → 0, the errno (reading:
         * whether reading failed), or ECANCELED. end: how far the file went (it may shrink). */
        int copy_bytes (int input, int output, int64 size, out bool reading, out int64 end) {
            reading = false;
            end = size;
            int64 off = 0;
            var sparse = true;
            var ranges = true;
            uint8[]? buf = null;
            while (off < size) {
                if (cancel.is_cancelled ())
                    return Posix.ECANCELED;
                int64 data = off, hole = size;
                if (sparse) {
                    var d = (int64) Posix.lseek (input, (Posix.off_t) off, SEEK_DATA);
                    if (d < 0 && Posix.errno == Posix.ENXIO) {   // only a hole is left, or it was cut short here
                        Posix.Stat now;
                        if (Posix.fstat (input, out now) == 0 && now.st_size < size)
                            end = int64.max (off, now.st_size);
                        w_bytes += size - off;
                        return 0;
                    } else if (d < 0) {
                        sparse = false;
                    } else {
                        data = d;
                        var h = (int64) Posix.lseek (input, (Posix.off_t) data, SEEK_HOLE);
                        hole = h < 0 ? size : int64.min (h, size);
                        w_bytes += data - off;
                    }
                }
                var pos = data;
                while (pos < hole) {
                    if (cancel.is_cancelled ())
                        return Posix.ECANCELED;
                    if (pace != null)
                        pace (w_current);
                    var want = (size_t) int64.min (CHUNK, hole - pos);
                    ssize_t n = -1;
                    if (ranges) {
                        int64 ip = pos, op = pos;
                        n = copy_file_range (input, &ip, output, &op, want, 0);
                        if (n < 0) {
                            var e = Posix.errno;
                            if (e == Posix.EXDEV || e == Posix.ENOSYS || e == Posix.EOPNOTSUPP || e == Posix.EINVAL
                                || e == Posix.EBADF || e == Posix.ETXTBSY || e == Posix.EPERM) {
                                ranges = false;   // pieces read and written by hand from here
                            } else {
                                reading = !(e == Posix.ENOSPC || e == Posix.EDQUOT || e == Posix.EFBIG || e == Posix.EROFS);
                                return e;
                            }
                        }
                    }
                    if (!ranges) {
                        if (buf == null)
                            buf = new uint8[CHUNK];
                        n = Posix.pread (input, buf, want, (Posix.off_t) pos);
                        if (n < 0) {
                            reading = true;
                            return Posix.errno;
                        }
                        ssize_t put = 0;
                        while (put < n) {
                            var w = Posix.pwrite (output, (uint8*) buf + put, n - put, (Posix.off_t) (pos + put));
                            if (w < 0) {
                                reading = false;
                                return Posix.errno;
                            }
                            put += w;
                        }
                    }
                    if (n == 0) {   // shorter than it was: what's there is copied
                        end = pos;
                        return 0;
                    }
                    pos += n;
                    w_bytes += n;
                    report ();
                }
                off = hole;
            }
            return 0;
        }

        /* A file copied to dst (which mustn't be there): its bytes, and its permissions and
         * times where the drive takes them. → 0 or the errno (ECANCELED: stopped); a
         * half-made copy is removed. */
        int copy_file (string src, string dst, out bool reading) {
            reading = true;
            var input = Posix.open (src, Posix.O_RDONLY | Posix.O_NOFOLLOW | Posix.O_NONBLOCK | Posix.O_CLOEXEC);
            if (input < 0)
                return Posix.errno;
            Posix.Stat st;   // what's opened now: it may have been written, or replaced, since it was listed
            if (Posix.fstat (input, out st) != 0 || !Posix.S_ISREG (st.st_mode)) {
                Posix.close (input);
                return Posix.ENOTSUP;
            }
            reading = false;
            var output = Posix.open (dst, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_EXCL | Posix.O_CLOEXEC, 0600);
            if (output < 0) {
                var e = Posix.errno;
                Posix.close (input);
                return e;
            }
            Posix.Stat mine, now;
            var known = Posix.fstat (output, out mine) == 0;
            int64 end;
            var err = copy_bytes (input, output, (int64) st.st_size, out reading, out end);
            if (err == 0) {
                Posix.timespec[] times = {st.st_atim, st.st_mtim};
                if (Posix.ftruncate (output, (Posix.off_t) end) != 0)
                    err = Posix.errno;
                Posix.fchmod (output, mode_of (st));   // refused by a FAT stick someone else mounted, say
                Posix.futimens (output, times);
            }
            Posix.close (input);
            if (Posix.close (output) != 0 && err == 0)
                err = Posix.errno;
            var there = Posix.lstat (dst, out now) == 0;
            if (err != 0 && known && there && same (mine, now))   // (not what someone put in its place)
                Posix.unlink (dst);
            return err;
        }

        /* A link copied as a link (its target as it's written), with its times. */
        static int copy_link (string src, string dst, Posix.Stat st, out bool reading) {
            reading = true;
            string target;
            try {
                target = FileUtils.read_link (src);
            } catch (FileError e) {
                return (e is FileError.NOENT) ? Posix.ENOENT : (e is FileError.ACCES) ? Posix.EACCES : Posix.EIO;
            }
            reading = false;
            if (Posix.symlink (target, dst) != 0)
                return Posix.errno;
            Posix.timespec[] times = {st.st_atim, st.st_mtim};
            Posix.utimensat (AT_FDCWD, dst, times, Posix.AT_SYMLINK_NOFOLLOW);
            return 0;
        }

        /* src copied to dst, which isn't there: a folder with all in it. record: the copy is
         * a step of its own (it's made in a folder that was there). strict: all or nothing,
         * the first failure in last_err (else each failure is said, and the rest go on).
         * → whether all of it was copied. */
        bool copy_new (string src, string dst, Posix.Stat st, bool record, bool strict) throws Halt {
            step_on (src);
            if (Posix.S_ISDIR (st.st_mode)) {
                if (Posix.mkdir (dst, 0700) != 0)
                    return failed (Verb.COPY, src, Posix.errno, Side.DEST, Path.get_dirname (dst), strict);
                landed = true;
                if (strict) {
                    copied[src] = st;
                    laid_down (dst);
                }
                if (record) {
                    var s = new Step (Did.COPIED, dst);
                    s.folder = true;
                    steps.add (s);
                }
                var ok = true;
                try {
                    int err;
                    var names = names_in (src, out err);
                    if (err != 0)
                        ok = failed (Verb.COPY, src, err, Side.SOURCE, null, strict);
                    foreach (var n in names) {
                        if (!ok && strict)
                            break;
                        var child = Path.build_filename (src, n);
                        Posix.Stat cs;
                        if (Posix.lstat (child, out cs) != 0) {
                            ok = failed (Verb.COPY, child, Posix.errno, Side.SOURCE, null, strict) && ok;
                            continue;
                        }
                        if (!copy_new (child, Path.build_filename (dst, n), cs, false, strict))
                            ok = false;
                    }
                } finally {
                    keep_folder_looks (dst, st);
                }
                return ok;
            }
            int err;
            bool reading = false;
            if (Posix.S_ISREG (st.st_mode)) {
                err = copy_file (src, dst, out reading);
            } else if (Posix.S_ISLNK (st.st_mode)) {
                err = copy_link (src, dst, st, out reading);
            } else if (Posix.S_ISFIFO (st.st_mode)) {
                err = Posix.mkfifo (dst, mode_of (st)) == 0 ? 0 : Posix.errno;
            } else {
                err = Posix.ENOTSUP;
                reading = true;
            }
            if (err == Posix.ECANCELED)
                throw new Halt.STOPPED ("stopped");
            if (err != 0)
                return failed (Verb.COPY, src, err, reading ? Side.SOURCE : Side.DEST, reading ? null : Path.get_dirname (dst),
                               strict);
            landed = true;
            if (strict) {
                copied[src] = st;
                laid_down (dst);
            }
            if (record)
                steps.add (new Step (Did.COPIED, dst));
            if (count_leaves)
                w_files++;
            report ();
            return true;
        }

        /* A failure: said (not strict) or kept in last_err (strict). → false */
        bool failed (Verb verb, string path, int err, Side side, string? folder, bool strict) throws Halt {
            if (strict) {
                if (last_err == 0) {
                    last_err = err;
                    last_reading = side == Side.SOURCE;
                    last_path = path;
                    last_folder = folder;
                }
                return false;
            }
            fail (verb, path, err, side, folder);
            return false;
        }

        /* The old dst to the Trash, so src can take its place. → its step, or null when it
         * can't go (said). */
        Step? put_away (string dst, Verb verb, string src) throws Halt {
            try {
                var t = Trash.move (dst);
                var s = new Step (Did.TRASHED, dst);
                s.item = t;
                s.replaced = true;
                s.folder = FileUtils.test (t.trashed, FileTest.IS_DIR) && !FileUtils.test (t.trashed, FileTest.IS_SYMLINK);
                steps.add (s);
                return s;
            } catch (GLib.Error e) {
                var reason = (e is Trash.TrashError) ? e.message : errno_of (e) != 0 ? Common.reason (errno_of (e)) : e.message;
                note (verb_phrase (verb, Path.get_basename (src)),
                      "the one in %s couldn't go to the Trash (%s). Rename one of them, then try again.".printf (
                          place_name (Path.get_dirname (dst)), reason));
                return null;
            }
        }

        /* src would replace a folder it's in: to the Trash that would go, and src with it. */
        void holds_it (Verb verb, string src) {
            note (verb_phrase (verb, Path.get_basename (src)),
                  "it's in the folder it would replace. Rename one of them, then try again.");
        }

        /* old made room for the last file that was put at path. */
        void made_room (Step old, string path) {
            for (var i = steps.length - 1; i >= 0; i--) {
                var s = steps[i];
                if ((s.did == Did.COPIED && s.a == path) || (s.did == Did.MOVED && s.b == path)) {
                    old.taker = s;
                    return;
                }
            }
        }

        /* What put_away () took, back in its place (src couldn't take it). */
        void bring_back (Step s) {
            try {
                Trash.restore (s.item);
                steps.remove (s);
            } catch (GLib.Error e) {   // it stays in the Trash, and Undo tries again
            }
        }

        /* src copied to dst by the rules (see the top of this file). → where the copy is, or
         * null when it failed (said). */
        string? copy_item (string src, string dst) throws Halt {
            stop_here ();
            Posix.Stat st, dt;
            if (Posix.lstat (src, out st) != 0) {
                fail (Verb.COPY, src, Posix.errno, Side.SOURCE, null);
                return null;
            }
            var target = dst;
            Step? old = null;
            if (Posix.lstat (dst, out dt) == 0) {
                if (same (st, dt)) {   // into its own folder
                    target = copy_name (dst, Posix.S_ISDIR (st.st_mode));
                } else if (Posix.S_ISDIR (st.st_mode) && Posix.S_ISDIR (dt.st_mode)) {   // a folder onto a folder
                    var before = problems;
                    int err;
                    var names = names_in (src, out err);
                    if (err != 0)
                        fail (Verb.COPY, src, err, Side.SOURCE, null);
                    foreach (var n in names)
                        copy_item (Path.build_filename (src, n), Path.build_filename (dst, n));
                    return problems == before ? dst : null;
                } else {
                    if (into_itself (dst, Path.get_dirname (src))) {
                        holds_it (Verb.COPY, src);
                        return null;
                    }
                    old = put_away (dst, Verb.COPY, src);
                    if (old == null)
                        return null;
                }
            }
            var ok = false;
            try {
                ok = copy_new (src, target, st, true, false);
            } finally {   // the copy failed or stopped: the old one back in its place
                if (old != null && !Trash.exists (target))
                    bring_back (old);
                else if (old != null) {
                    made_room (old, target);
                    if (ok)
                        was_replaced (dst);
                }
            }
            return ok ? target : null;
        }

        /* Whether the folder it goes to is there (else that's said, once). */
        bool folder_there (Verb verb) {
            if (FileUtils.test (folder, FileTest.IS_DIR))
                return true;
            note (verb_phrase (verb, what), "%s isn't there any more. Pick another folder.".printf (Common.home_path (folder)));
            return false;
        }

        void copy_all () throws Halt {
            items_total = paths.length;
            if (!folder_there (Verb.COPY))
                return;
            w_files_total = 0;
            foreach (var p in paths)
                count_tree (p);
            report (true);
            foreach (var p in paths) {
                stop_here ();
                if (into_itself (p, folder)) {
                    note (verb_phrase (Verb.COPY, Path.get_basename (p)),
                          "a folder can't go inside itself. Pick a folder outside it.");
                    continue;
                }
                var before = problems;
                var item = Trash.find (p);   // out of the Trash: the name it had (the trashed one stays)
                var name = item != null ? item.name : Path.get_basename (p);
                if (item != null)
                    from_trash = true;
                var target = copy_item (p, Path.build_filename (folder, name));
                if (target != null && problems == before) {
                    items_done++;
                    made_list.add (target);
                    if (paths.length == 1 && Path.get_basename (target) != name)
                        as_name = Path.get_basename (target);
                }
            }
        }

        // ── Moving ──

        /* from renamed to to (which isn't there), or across drives copied there and then
         * removed: all or nothing. → 0, or the errno (last_path, last_reading: where). */
        int relocate (string from, string to) throws Halt {
            last_err = 0;
            last_path = from;
            last_reading = true;
            last_folder = null;
            last_changed = false;
            last_mount = null;
            landed = false;
            copied.remove_all ();
            laid.remove_all ();
            var err = across_drives ? Posix.EXDEV : Trash.rename_new (from, to);
            if (err != Posix.EXDEV) {
                if (err != 0 && Trash.exists (from) && Posix.access (Path.get_dirname (from), Posix.W_OK) == 0) {
                    last_reading = false;   // its own folder is fine: the other one isn't
                    last_folder = Path.get_dirname (to);
                }
                return err;
            }
            Posix.Stat st;
            if (Posix.lstat (from, out st) != 0)
                return Posix.errno;
            var cant = unremovable (from);
            if (cant != null) {   // it couldn't leave: say so before anything is copied
                last_folder = cant;
                return Posix.EACCES;
            }
            try {   // nor could a drive that's mounted inside it, and its files aren't this folder's
                Trash.no_mount_in (from);
            } catch (GLib.Error e) {
                last_mount = e.message;
                return Posix.EBUSY;
            }
            var counted = false;   // its bytes are in the total already, by itself or by the folder it's in
            for (var p = from; !counted && p.length > 1; p = Path.get_dirname (p))
                counted = predicted.contains (p);
            if (!counted) {
                w_bytes_total += bytes_under (from);
                report (true);
            }
            bool ok;
            try {
                ok = copy_new (from, to, st, false, true);
            } catch (Halt h) {
                if (landed)
                    take_back ();
                throw h;
            }
            if (!ok || !as_copied (from)) {
                if (landed)
                    take_back ();
                return last_changed ? Posix.EBUSY : last_err;
            }
            copied.remove_all ();
            try {
                Trash.remove_tree (from);
            } catch (GLib.Error e) {   // copied, but not all of the original could go: both stay
                note (verb_phrase (Verb.MOVE, Path.get_basename (from)),
                      "it's copied, but not all of it could be removed from %s (%s). Remove the rest by hand.".printf (
                          place_name (Path.get_dirname (from)), e.message));
            }
            return 0;
        }

        /* Whether path, and all in it, is still what was copied, so it can go: a file made
         * or written meanwhile isn't in the copy (then last_path says which). */
        bool as_copied (string path) {
            Posix.Stat st;
            if (Posix.lstat (path, out st) != 0)
                return true;   // gone already
            var was = copied[path];
            var ok = was != null && (was.st_mode & Posix.S_IFMT) == (st.st_mode & Posix.S_IFMT);
            if (ok && Posix.S_ISDIR (st.st_mode)) {
                int err;
                foreach (var n in names_in (path, out err))
                    if (!as_copied (Path.build_filename (path, n)))
                        return false;
                return true;
            }
            if (ok && was.st_size == st.st_size && was.st_mtim.tv_sec == st.st_mtim.tv_sec
                && was.st_mtim.tv_nsec == st.st_mtim.tv_nsec)
                return true;
            last_changed = true;
            last_path = path;
            return false;
        }

        void laid_down (string dst) {
            Posix.Stat st;
            if (Posix.lstat (dst, out st) == 0)
                laid[dst] = st;
        }

        /* A copy that couldn't be finished goes again: only what this job made, as it made
         * it. What came into the folder meanwhile (yours, or another job's) stays there. */
        void take_back () {
            string[] mine = {};
            Posix.Stat st;
            foreach (var p in laid.get_keys ())
                if (Posix.lstat (p, out st) == 0 && same (st, laid[p])) {
                    mine += p;
                    if (Posix.S_ISDIR (st.st_mode) && (st.st_mode & 0700) != 0700)
                        Posix.chmod (p, (st.st_mode & 07777) | 0700);
                }
            qsort_with_data<string> (mine, sizeof (string), (a, b) => strcmp (b, a));   // what's in a folder before it
            foreach (var p in mine) {
                if (Posix.lstat (p, out st) != 0)
                    continue;
                var was = laid[p];
                if (Posix.S_ISDIR (st.st_mode))
                    Posix.rmdir (p);   // refused while something else is in it
                else if (st.st_size == was.st_size && st.st_mtim.tv_sec == was.st_mtim.tv_sec
                         && st.st_mtim.tv_nsec == was.st_mtim.tv_nsec)
                    Posix.unlink (p);
            }
            laid.remove_all ();
        }

        /* What relocate () said went wrong, in words. A file deep in a folder names itself:
         * the folder stayed where it was, all of it. */
        void move_failed (Verb verb, string from, string to, int err) throws Halt {
            if (last_mount != null) {
                note (verb_phrase (verb, Path.get_basename (from)),
                      "%s. Unmount it, then try again.".printf (last_mount));
                return;
            }
            if (last_changed) {
                note (verb_phrase (verb, Path.get_basename (from)),
                      last_path == from ? "it changed while it was copied, so it stayed where it was. Try again."
                      : "%s in it changed while it was copied, so all of it stayed where it was. Try again.".printf (
                            Path.get_basename (last_path)));
                return;
            }
            var full = err == Posix.ENOSPC || err == Posix.EDQUOT || err == Posix.EROFS;
            if (last_path != from && !full) {
                note (verb_phrase (verb, Path.get_basename (from)),
                      "%s in it couldn't be %s (%s), so all of it stayed where it was. Fix that, then try again.".printf (
                          Path.get_basename (last_path), last_reading ? "read" : "copied", Common.reason (err)));
                return;
            }
            fail (verb, from, err, last_reading ? Side.SOURCE : Side.DEST,
                  last_reading ? last_folder : last_folder ?? Path.get_dirname (to));
        }

        /* A folder a merge emptied, removed (its looks kept, for Undo). */
        void unmake (string folder, Posix.Stat st) {
            if (Posix.rmdir (folder) != 0)
                return;   // something's left in it: it stays
            var s = new Step (Did.UNMADE, folder);
            s.folder = true;
            s.mode = (Posix.mode_t) (st.st_mode & 07777);
            s.atime = st.st_atim;
            s.mtime = st.st_mtim;
            steps.add (s);
        }

        /* src moved to dst, by the rules. → where it is now, or null (failed, said, or it
         * was there already). */
        string? move_item (string src, string dst) throws Halt {
            step_on (src);
            Posix.Stat st, dt;
            if (Posix.lstat (src, out st) != 0) {
                fail (Verb.MOVE, src, Posix.errno, Side.SOURCE, null);
                return null;
            }
            Step? old = null;
            if (Posix.lstat (dst, out dt) == 0) {
                if (same (st, dt)) {
                    already++;
                    return null;
                }
                if (Posix.S_ISDIR (st.st_mode) && Posix.S_ISDIR (dt.st_mode)) {   // a folder onto a folder
                    var before = problems;
                    int err;
                    var names = names_in (src, out err);
                    if (err != 0)
                        fail (Verb.MOVE, src, err, Side.SOURCE, null);
                    foreach (var n in names)
                        move_item (Path.build_filename (src, n), Path.build_filename (dst, n));
                    if (problems == before)
                        unmake (src, st);
                    return problems == before ? dst : null;
                }
                if (into_itself (dst, Path.get_dirname (src))) {
                    holds_it (Verb.MOVE, src);
                    return null;
                }
                old = put_away (dst, Verb.MOVE, src);
                if (old == null)
                    return null;
            }
            var err = -1;
            try {
                err = relocate (src, dst);
            } finally {   // it couldn't take the old one's place: that one back
                if (old != null && !Trash.exists (dst))
                    bring_back (old);
                else if (old != null && err == 0)
                    was_replaced (dst);
            }
            if (err != 0) {
                move_failed (Verb.MOVE, src, dst, err);
                return null;
            }
            var s = new Step (Did.MOVED, src, dst);
            s.folder = Posix.S_ISDIR (st.st_mode);
            steps.add (s);
            if (old != null)
                made_room (old, dst);
            return dst;
        }

        void move_all () throws Halt {
            items_total = paths.length;
            if (!folder_there (Verb.MOVE))
                return;
            w_files_total = paths.length;
            Posix.Stat fs;
            var dest_dev = Posix.stat (folder, out fs) == 0 ? fs.st_dev : 0;
            foreach (var p in paths) {
                Posix.Stat st;
                if (across_drives || (Posix.lstat (p, out st) == 0 && st.st_dev != dest_dev)) {
                    predicted[p] = true;
                    w_bytes_total += bytes_under (p);
                }
            }
            report (true);
            foreach (var p in paths) {
                stop_here ();
                if (into_itself (p, folder)) {
                    note (verb_phrase (Verb.MOVE, Path.get_basename (p)),
                          "a folder can't go inside itself. Pick a folder outside it.");
                    w_files++;
                    continue;
                }
                var before = problems;
                var was = already;
                // out of the Trash: the name it had, and its .trashinfo goes too (kept for Undo)
                var item = Trash.find (p);
                string? said_info = null;
                if (item != null) {
                    from_trash = true;
                    try {
                        FileUtils.get_contents (item.info, out said_info);
                    } catch (FileError e) {
                        said_info = null;
                    }
                }
                var target = move_item (p, Path.build_filename (folder, item != null ? item.name : Path.get_basename (p)));
                if (target != null && problems == before && already == was) {
                    items_done++;
                    made_list.add (target);
                    if (item != null)
                        foreach (var done in steps.data)
                            if (done.did == Did.MOVED && done.a == p)
                                done.name = item.name;
                    if (item != null && said_info != null && FileUtils.unlink (item.info) == 0) {
                        var s = new Step (Did.UNTRASHED, item.info);
                        s.info = said_info;
                        steps.add (s);
                    }
                }
                w_files++;
                report ();
            }
        }

        // ── The Trash, renaming, a new folder ──

        void trash_all () throws Halt {
            items_total = paths.length;
            w_files_total = paths.length;
            report (true);
            foreach (var p in paths) {
                step_on (p);
                var folder_too = FileUtils.test (p, FileTest.IS_DIR) && !FileUtils.test (p, FileTest.IS_SYMLINK);
                try {
                    var t = Trash.move (p);
                    var s = new Step (Did.TRASHED, p);
                    s.item = t;
                    s.folder = folder_too;
                    steps.add (s);
                    items_done++;
                } catch (GLib.Error e) {
                    fail_error (Verb.TRASH, p, e, Side.SOURCE, null);
                }
                w_files++;
            }
        }

        void delete_all () throws Halt {
            items_total = items.length;
            w_files_total = 0;
            foreach (var t in items)
                count_tree (t.trashed, true);
            report (true);
            foreach (var t in items) {
                step_on (t.original);
                try {
                    Trash.delete_forever (t, cancel, (p) => {
                        w_files++;
                        w_current = Path.get_basename (p);
                        if (pace != null)
                            pace (w_current);
                        report ();
                    });
                    items_done++;
                } catch (GLib.Error e) {
                    fail_error (Verb.DELETE, t.original, e, Side.SOURCE, null);
                }
            }
        }

        /* The case of a name's letters changed, where src and dst are one file to the drive:
         * rename () may say yes there and do nothing, so it goes by way of another name. */
        static int recase (string src, string dst) {
            var dir = Path.get_dirname (dst);
            int err;
            if (FileUtils.rename (src, dst) != 0)
                return Posix.errno;
            if (Path.get_basename (dst) in names_in (dir, out err))
                return 0;
            var between = "";
            for (var k = 1; between == "" || Trash.exists (between); k++)
                between = Path.build_filename (dir, ".renaming-%d".printf (k));
            err = Trash.rename_new (src, between);
            if (err != 0)
                return err;
            err = Trash.rename_new (between, dst);
            if (err != 0)
                Trash.rename_new (between, src);
            return err;
        }

        void rename_one () throws Halt {
            items_total = 1;
            w_files_total = 1;
            var src = paths[0];
            var dir = Path.get_dirname (src);
            var bad = name_problem (name);
            if (bad != null) {
                note (verb_phrase (Verb.RENAME, Path.get_basename (src)), bad);
                return;
            }
            if (name == Path.get_basename (src))
                return;
            var dst = Path.build_filename (dir, name);
            Posix.Stat st, dt;
            if (Posix.lstat (src, out st) != 0) {
                fail (Verb.RENAME, src, Posix.errno, Side.SOURCE, null);
                return;
            }
            int err = 0;
            // the same file by a name the folder doesn't list: only the case of its letters
            // changes (on a FAT stick). One it lists is a hard link, a name of its own
            if (Posix.lstat (dst, out dt) == 0 && same (st, dt) && !(name in names_in (dir, out err)))
                err = recase (src, dst);
            else
                err = Trash.rename_new (src, dst);
            if (err == Posix.EEXIST) {
                note (verb_phrase (Verb.RENAME, Path.get_basename (src)),
                      "there's already %s called %s here. Pick another name.".printf (
                          FileUtils.test (dst, FileTest.IS_DIR) ? "a folder" : "a file", name));
                return;
            }
            if (err != 0) {
                fail (Verb.RENAME, src, err, Side.SOURCE, null);
                return;
            }
            var s = new Step (Did.MOVED, src, dst);
            s.folder = Posix.S_ISDIR (st.st_mode);
            steps.add (s);
            items_done++;
            made_list.add (dst);
            w_files = 1;
        }

        void make_folder () throws Halt {
            items_total = 1;
            w_files_total = 1;
            var dst = Path.build_filename (folder, name);
            var bad = name_problem (name);
            if (bad != null) {
                note (verb_phrase (Verb.MAKE, name), bad);
                return;
            }
            if (Posix.mkdir (dst, 0777) != 0) {
                var err = Posix.errno;
                if (err == Posix.EEXIST)
                    note (verb_phrase (Verb.MAKE, name), "there's already %s called %s here. Pick another name.".printf (
                              FileUtils.test (dst, FileTest.IS_DIR) ? "a folder" : "a file", name));
                else
                    fail (Verb.MAKE, dst, err, Side.DEST, folder);
                return;
            }
            var s = new Step (Did.NEW_FOLDER, dst);
            s.folder = true;
            steps.add (s);
            items_done++;
            made_list.add (dst);
            w_files = 1;
        }

        // ── Undo and Redo ──

        void replay (bool undo) throws Halt {
            if (entry == null)   // what it waited for left nothing to undo
                return;
            try {
                replay_steps (undo);
            } finally {
                foreach (var s in remade.data) {
                    Posix.chmod (s.a, s.mode);
                    Posix.timespec[] times = {s.atime, s.mtime};
                    Posix.utimensat (AT_FDCWD, s.a, times, 0);
                }
            }
        }

        void replay_steps (bool undo) throws Halt {
            var list = entry.steps;
            w_files_total = list.length;
            foreach (var s in list.data)
                if (s.counts)
                    main_total++;
            report (true);
            var n = list.length;
            for (var k = 0; k < n; k++) {
                var s = list[undo ? n - 1 - k : k];
                Outcome r;
                try {
                    if (!undo || s.taker == null || !steps.find (s.taker))   // the old one comes back with its taker's going: no stop between
                        step_on (s.a);
                    r = undo ? undo_step (s) : redo_step_of (s, list);
                } catch (Halt h) {   // stopped: this step and the rest stay to do
                    if (!undo)
                        old_back (s);
                    for (var j = k; j < n; j++)
                        keep (list[undo ? n - 1 - j : j], undo);
                    throw h;
                }
                if (r == Outcome.DROP)
                    s.alone = true;
                if (r == Outcome.DONE) {
                    if (undo && s.taker != null && s.taker.alone) {
                        // the old one is back for good: Redo has nothing to put in its place
                    } else if (undo)
                        steps.insert (0, s);
                    else
                        steps.add (s);
                    if (s.counts)
                        main_done++;
                    else if (s.replaced)
                        replaced_back++;
                } else if (r == Outcome.KEEP) {
                    if (!undo)
                        old_back (s);
                    keep (s, undo);
                }
                w_files++;
                report ();
            }
        }

        /* An old file makes room again only for what can take its place: else it stays. */
        Outcome redo_step_of (Step s, GenericArray<Step> list) throws Halt {
            if (s.alone)
                return gone (s.a, s.did != Did.MOVED);
            var one = s.taker;
            if (one == null)
                return redo_step (s);
            if (!list.find (one)) {   // an Undo stopped between the two: the other one waits in the entry before
                if (waits (one))
                    return Outcome.KEEP;
            } else if (away (one) != null)
                return Outcome.KEEP;   // said at its own turn
            if (!Trash.exists (s.a))
                return Outcome.DROP;   // it went already: nothing to make room for
            if (!one.alone && !(one.did == Did.MOVED ? Trash.exists (one.a) : one.item != null && Trash.holds (one.item)))
                one.alone = true;
            return one.alone ? Outcome.DROP : redo_step (s);
        }

        /* s couldn't take its place again: the old one that made room for it comes back, to go again with it. */
        void old_back (Step s) {
            for (var i = 0; i < steps.length; i++) {
                var old = steps[i];
                if (old.taker != s || Trash.exists (old.a))
                    continue;
                try {
                    Trash.restore (old.item);
                } catch (GLib.Error e) {
                    return;   // it's in the Trash, and Undo brings it back
                }
                steps.remove_index (i);
                replaced_back--;
                keep (old, false);
                return;
            }
        }

        void keep (Step s, bool undo) {
            if (undo)
                kept.insert (0, s);
            else
                kept.add (s);
        }

        /* (Not "press Ctrl + Z again": what was just moved away would be the first to come back.) */
        void taken (string path) {
            var name = Path.get_basename (path);
            note_whole ("Couldn't put %s back: something else is called that there now. Move that away, then put %s back by hand.".printf (
                            name, name));
        }

        /* The drive a step needs, whichever end of it is there, when it isn't connected. */
        string? away (Step s) {
            foreach (var path in new string?[] {s.a, s.b, s.item != null ? s.item.original : null}) {
                var drive = path != null ? drive_away (path) : null;
                if (drive != null)
                    return drive;
            }
            return null;
        }

        /* A step on a drive that isn't connected waits for it. */
        bool waits (Step s) {
            var drive = away (s);
            if (drive != null)
                note_whole ("%s isn't connected. Connect it, then try again.".printf (drive));
            return drive != null;
        }

        /* What a step needs isn't at path. */
        Outcome gone (string path, bool trash) {
            note_whole (trash ? "%s isn't in the Trash any more, so it can't come back.".printf (Path.get_basename (path))
                              : "%s isn't there any more, so it can't go back.".printf (Path.get_basename (path)));
            return Outcome.DROP;
        }

        Outcome back_from_trash (Step s, string original, bool undo) throws Halt {
            try {
                Trash.restore (s.item);
                return Outcome.DONE;
            } catch (GLib.Error e) {
                if (e is Trash.TrashError.TAKEN) {
                    taken (original);
                    return Outcome.KEEP;
                }
                if (e is IOError.NOT_FOUND) {
                    return gone (original, true);
                }
                fail_error (Verb.PUT_BACK, original, e, Side.DEST, Path.get_dirname (original));
                return Outcome.KEEP;
            }
        }

        Outcome to_trash (Step s, string path, bool undo) throws Halt {
            if (!Trash.exists (path)) {
                return gone (path, false);
            }
            try {
                s.item = Trash.move (path);
                return Outcome.DONE;
            } catch (GLib.Error e) {
                fail_error (Verb.TRASH, path, e, Side.SOURCE, null);
                return Outcome.KEEP;
            }
        }

        Outcome move_back (string from, string to, bool undo) throws Halt {
            if (!Trash.exists (from)) {
                return gone (from, false);
            }
            Posix.Stat a, b;
            int err = 0;
            Posix.lstat (from, out a);
            if (Posix.lstat (to, out b) == 0) {
                if (same (a, b) && !(Path.get_basename (to) in names_in (Path.get_dirname (to), out err))
                    && recase (from, to) == 0)
                    return Outcome.DONE;
                taken (to);
                return Outcome.KEEP;
            }
            DirUtils.create_with_parents (Path.get_dirname (to), 0777);
            err = relocate (from, to);
            if (err == 0)
                return Outcome.DONE;
            if (err == Posix.EEXIST)
                taken (to);
            else
                move_failed (undo ? Verb.PUT_BACK : Verb.MOVE, from, to, err);
            return Outcome.KEEP;
        }

        /* UNTRASHED: where the file was in the Trash, from its .trashinfo's path. */
        static string untrashed (Step s) {
            var name = Path.get_basename (s.a);
            return Path.build_filename (Path.get_dirname (Path.get_dirname (s.a)), "files",
                                        name.substring (0, name.length - ".trashinfo".length));
        }

        /* path, or a folder it's in, can't go back into the Trash now. Without its .trashinfo the
         * Trash wouldn't show it, so it stays where it is. */
        bool stays (string path) {
            for (var p = path; p.length > 1; p = Path.get_dirname (p))
                if (no_info.contains (p))
                    return true;
            return false;
        }

        Outcome undo_step (Step s) throws Halt {
            if (waits (s))
                return Outcome.KEEP;
            switch (s.did) {
                case Did.COPIED:   // the copy goes to the Trash
                    return to_trash (s, s.a, true);
                case Did.MOVED:
                    if (stays (s.a))
                        return Outcome.KEEP;
                    return move_back (s.b, s.a, true);
                case Did.TRASHED:
                    return back_from_trash (s, s.item.original, true);
                case Did.UNMADE:
                    if (stays (s.a))
                        return Outcome.KEEP;
                    Posix.Stat st;
                    if (Posix.lstat (s.a, out st) == 0 && !Posix.S_ISDIR (st.st_mode)) {
                        taken (s.a);
                        return Outcome.KEEP;
                    }
                    if (Posix.mkdir (s.a, s.mode | 0700) == 0 || Posix.errno == Posix.EEXIST) {
                        remade.add (s);   // its looks come last: what goes back into it changes them
                        return Outcome.DONE;
                    }
                    fail (Verb.PUT_BACK, s.a, Posix.errno, Side.DEST, Path.get_dirname (s.a));
                    return Outcome.KEEP;
                case Did.UNTRASHED:   // its .trashinfo back (the move back puts the file beside it)
                    if (Trash.exists (untrashed (s))) {   // something else has its place there
                        taken (untrashed (s));
                        no_info.add (untrashed (s));
                        return Outcome.KEEP;
                    }
                    DirUtils.create_with_parents (Path.get_dirname (s.a), 0700);   // Trash/info can be gone
                    try {
                        FileUtils.set_contents (s.a, s.info);
                        return Outcome.DONE;
                    } catch (FileError e) {
                        no_info.add (untrashed (s));
                        fail_error (Verb.PUT_BACK, untrashed (s), e, Side.DEST, Path.get_dirname (s.a));
                        return Outcome.KEEP;
                    }
                default:   // NEW_FOLDER: removed while it's empty
                    if (Posix.rmdir (s.a) == 0 || Posix.errno == Posix.ENOENT)
                        return Outcome.DONE;
                    if (Posix.errno == Posix.ENOTEMPTY || Posix.errno == Posix.EEXIST) {
                        note_whole ("%s has files in it now, so it stays.".printf (Path.get_basename (s.a)));
                        return Outcome.DROP;
                    }
                    fail (Verb.DELETE, s.a, Posix.errno, Side.SOURCE, null);
                    return Outcome.KEEP;
            }
        }

        Outcome redo_step (Step s) throws Halt {
            if (waits (s))
                return Outcome.KEEP;
            switch (s.did) {
                case Did.COPIED:   // the copy back from the Trash
                    return back_from_trash (s, s.a, false);
                case Did.MOVED:
                    return move_back (s.a, s.b, false);
                case Did.TRASHED:
                    return to_trash (s, s.item.original, false);
                case Did.UNMADE:
                    if (Posix.rmdir (s.a) == 0 || Posix.errno == Posix.ENOENT)
                        return Outcome.DONE;
                    return Outcome.DROP;   // something's in it now: it stays
                case Did.UNTRASHED:   // taken out of the Trash again (unless the move of it couldn't be)
                    if (Trash.exists (untrashed (s)))
                        return Outcome.KEEP;
                    if (FileUtils.unlink (s.a) == 0 || Posix.errno == Posix.ENOENT)
                        return Outcome.DONE;
                    return Outcome.DROP;
                default:   // NEW_FOLDER
                    var err = Posix.mkdir (s.a, 0777) == 0 ? 0 : Posix.errno;
                    if (err == 0 || FileUtils.test (s.a, FileTest.IS_DIR))
                        return Outcome.DONE;
                    if (err == Posix.EEXIST) {
                        taken (s.a);
                        return Outcome.KEEP;
                    }
                    fail (Verb.MAKE, s.a, err, Side.DEST, Path.get_dirname (s.a));
                    return Outcome.KEEP;
            }
        }

        // ── The end ──

        void was_replaced (string path) {
            replaced++;
            replaced_name = Path.get_basename (path);
        }

        /* " The old photo.jpg is in the Trash.", " The 2 old ones are in the Trash." */
        string replaced_words () {
            if (replaced == 0)
                return "";
            return replaced == 1 ? " The old %s is in the Trash.".printf (replaced_name)
                                 : " The %d old ones are in the Trash.".printf (replaced);
        }

        /* "Copied 3 files to Pictures.", "Copied 2 of 3 files to Pictures." */
        string done_words () {
            var all = items_done == items_total;
            var count = all ? what : "%d of %d %s".printf (items_done, items_total, noun);
            switch (kind) {
                case JobKind.COPY:
                    if (as_name != null)
                        return "Copied %s as %s.".printf (what, as_name);
                    return "Copied %s to %s.".printf (count, place_name (folder)) + replaced_words ();
                case JobKind.MOVE:
                    return "Moved %s to %s.".printf (count, place_name (folder)) + replaced_words ();
                case JobKind.TRASH:
                    return "Moved %s to the Trash.".printf (count);
                case JobKind.DELETE:
                    return "Deleted %s forever.".printf (count);
                case JobKind.RENAME:
                    return "Renamed %s to %s.".printf (Path.get_basename (paths[0]), name);
                default:
                    return "Made the folder %s.".printf (name);
            }
        }

        string stopped_words () {
            switch (kind) {
                case JobKind.COPY: return "Stopped copying: %d of %d copied.".printf (w_files, w_files_total) + replaced_words ();
                case JobKind.MOVE: return "Stopped moving: %d of %d moved.".printf (items_done, items_total) + replaced_words ();
                case JobKind.TRASH: return "Stopped moving to the Trash: %d of %d moved.".printf (items_done, items_total);
                case JobKind.DELETE: return "Stopped deleting: %d of %d deleted.".printf (w_files, w_files_total);
                case JobKind.UNDO: return "Stopped undoing: %d of %d undone.".printf (main_done, main_total);
                case JobKind.REDO: return "Stopped redoing: %d of %d redone.".printf (main_done, main_total);
                default: return "Stopped.";
            }
        }

        /* What the job took the place of, for one file or for more (an Undo stopped halfway leaves only these). */
        string what_replaced () {
            return (main_total > 0 ? main_total : replaced_back) == 1 ? "What it replaced" : "What they replaced";
        }

        /* An Undo that found what the job made gone already: there's nothing to do again. */
        internal bool nothing_left {
            get {
                if (kind != JobKind.UNDO || main_total == 0)
                    return false;
                foreach (var s in steps.data)
                    if (s.counts)
                        return false;
                foreach (var s in kept.data)
                    if (s.counts)
                        return false;
                return true;
            }
        }

        /* Undo's words: "Moved report.pdf back to Downloads.", "Put 2 of 3 files back from the Trash." */
        string undo_words () {
            var e = entry;
            var all = main_done == main_total;
            var count = all ? e.what : "%d of %d %s".printf (main_done, main_total, e.noun);
            var back = replaced_back > 0 ? " %s is back.".printf (what_replaced ()) : "";
            if (main_done == 0)   // the copy itself was gone already
                return back.strip ();
            switch (e.kind) {
                case JobKind.COPY:
                    if (main_total == 1)
                        return "Moved the copy to the Trash." + back;
                    return (all ? "Moved the %d copies to the Trash.".printf (main_total)
                                : "Moved %d of the %d copies to the Trash.".printf (main_done, main_total)) + back;
                case JobKind.MOVE:
                    return "Moved %s back to %s.".printf (count, e.from) + back;
                case JobKind.TRASH:
                    return "Put %s back from the Trash.".printf (count);
                case JobKind.RENAME:
                    return "Renamed %s back to %s.".printf (e.to, e.from);
                default:
                    return "Removed the folder %s.".printf (e.what);
            }
        }

        /* Redo's words: the job's own, or how much of it was done again. */
        string redo_words () {
            var e = entry;
            if (main_done == main_total)
                return e.said;
            var count = "%d of %d %s".printf (main_done, main_total, e.noun);
            switch (e.kind) {
                case JobKind.COPY: return "Put %s copies back from the Trash.".printf (count.replace (" " + e.noun, ""));
                case JobKind.MOVE: return "Moved %s to %s again.".printf (count, e.to);
                case JobKind.TRASH: return "Moved %s to the Trash again.".printf (count);
                default: return e.said;
            }
        }

        void finish () {
            if (thread != null)
                thread.join ();
            thread = null;
            files_done = w_files;
            files_total = w_files_total;
            bytes_done = w_bytes;
            bytes_total = w_bytes_total;
            current = "";
            stopped = cancel.is_cancelled () && !halted;

            if (kind == JobKind.UNDO) {
                said = main_done > 0 || replaced_back > 0 ? undo_words () : "";
            } else if (kind == JobKind.REDO) {
                said = main_done > 0 ? redo_words () : replaced_back > 0 ? what_replaced () + " is in the Trash again." : "";
            } else if (stopped) {
                said = begun ? stopped_words () : "Stopped.";
            } else if (kind == JobKind.MOVE && items_done == 0 && already > 0 && problems == 0) {
                said = paths.length == 1 ? "%s is in %s already.".printf (what, place_name (folder))
                                         : "They're in %s already.".printf (place_name (folder));
            } else if (items_done > 0) {
                said = done_words ();
            }
            if (replays && entry == null)
                said = !begun ? "Stopped." : instead ?? (kind == JobKind.UNDO ? NOTHING_TO_UNDO : NOTHING_TO_REDO);
            else if (stopped && replays)
                said = stopped_words ();

            if (problems > 0) {
                if (first_whole != null)
                    problem = problems > 1 ? first_whole + " %d more couldn't either.".printf (problems - 1) : first_whole;
                else
                    problem = "Couldn't %s%s: %s".printf (first_phrase, problems > 1 ? " (and %d more)".printf (problems - 1) : "",
                                                         first_why);
            }

            if (kind != JobKind.UNDO && kind != JobKind.REDO && kind != JobKind.DELETE && steps.length > 0) {
                var e = new Record ();
                e.kind = kind;
                e.said = said;
                e.what = what;
                e.noun = noun;
                foreach (var s in steps.data)
                    e.steps.add (s);
                if (kind == JobKind.COPY || kind == JobKind.MOVE) {
                    e.to = place_name (folder);
                    e.from = from_trash ? "the Trash" : paths.length > 0 ? place_name (Path.get_dirname (paths[0])) : "";
                } else if (kind == JobKind.RENAME) {
                    e.from = Path.get_basename (paths[0]);
                    e.to = name;
                }
                e.partly = stopped && kind == JobKind.COPY;
                if (stopped || items_done < items_total)
                    e.recount ();
                entry = e;
            }
            running = false;
            if (owner != null)
                owner.finished (this);
            done ();
        }
    }

    // ── The jobs, and the journal ──

    public const string NOTHING_TO_UNDO = "Nothing to undo.";
    public const string NOTHING_TO_REDO = "Nothing to redo.";

    public class Jobs : Object {
        const int64 JUST_NOW = 1000000;   // µs: a job younger than this is what Ctrl + Z means
        int turns = 0;
        int puts = 0;

        GenericArray<Record> undos = new GenericArray<Record> ();
        GenericArray<Record> redos = new GenericArray<Record> ();

        /* The jobs still running, oldest first. */
        public GenericArray<Job> running = new GenericArray<Job> ();

        /* Undo or Redo became possible, or stopped being. */
        public signal void changed ();

        public bool can_undo {
            get {
                return undos.length > 0;
            }
        }

        public bool can_redo {
            get {
                return redos.length > 0;
            }
        }

        GenericArray<Job> waiting = new GenericArray<Job> ();   // in running too, not started yet

        Job launch (Job job) {
            job.owner = this;
            job.asked = get_monotonic_time ();
            job.turn = ++turns;
            job.seen = puts;
            job.after = before (job);
            running.add (job);
            if (!must_wait (job)) {
                begin (job);
                return job;
            }
            waiting.add (job);
            var look = new TimeoutSource ((uint) (JUST_NOW / 1000) + 1);
            look.set_callback (() => {
                too_long (job);
                return false;
            });
            look.attach (MainContext.ref_thread_default ());
            return job;
        }

        /* What job goes after: an Undo or a Redo after the others before it, an Undo after the
         * job it means, and anything else after an Undo or a Redo that was only just asked for. */
        GenericArray<Job> before (Job job) {
            var now = get_monotonic_time ();
            var list = new GenericArray<Job> ();
            foreach (var other in running.data)
                if (other == job.meant || (other.replays && (job.replays || now - other.asked < JUST_NOW)))
                    list.add (other);
            return list;
        }

        /* The job an Undo means when that one still runs: the newest just started that no Undo
         * means yet. null when what was asked for last is in the journal already. */
        Job? just_started () {
            var now = get_monotonic_time ();
            Job? newest = null;
            var taken = 0;   // the records that the Undos still waiting will take
            foreach (var other in running.data) {
                if (other.kind == JobKind.UNDO && !other.begun && other.meant == null)
                    taken++;
                if (other.replays || now - other.asked >= JUST_NOW)
                    continue;
                var its = false;
                foreach (var undo in running.data)
                    its = its || undo.meant == other;
                if (!its)
                    newest = other;   // running has the oldest first
            }
            var at = undos.length - 1 - taken;
            return newest != null && at >= 0 && undos[at].by > newest.turn ? null : newest;
        }

        bool must_wait (Job job) {
            foreach (var other in job.after.data)
                if (other.running)
                    return true;
            return false;
        }

        /* job has waited for a second. An Undo doesn't let the job it's there to undo go on
         * to its end: that one stops, and what it did is undone. Anything else that isn't an
         * Undo or a Redo waits no longer. */
        void too_long (Job job) {
            if (!waiting.find (job))
                return;
            if (!job.replays) {
                job.after = new GenericArray<Job> ();
            } else if (job.meant != null && job.meant.running) {
                job.meant.stop ();
            }
            begin_waiting ();
        }

        /* job was still waiting for its turn, and gives it up. */
        internal bool dropped (Job job) {
            return waiting.remove (job);
        }

        void begin (Job job) {
            if (job.replays) {
                var from = job.kind == JobKind.UNDO ? undos : redos;
                for (var i = from.length - 1; i >= 0 && job.entry == null; i--)   // the newest it can mean
                    if (job.meant != null ? from[i].by == job.meant.turn
                                          : from[i].put <= job.seen || from_one_of (job.after, from[i].by)) {
                        job.entry = from[i];
                        from.remove_index (i);
                        changed ();
                    }
                // it left nothing: its own words say why. "Nothing to undo" isn't so while there are older steps
                if (job.entry == null && job.meant != null && (job.meant.stopped || from.length > 0))
                    job.instead = job.meant.said;
                job.meant = null;
            } else if (redos.length > 0) {
                redos = new GenericArray<Record> ();
                changed ();
            }
            job.after = new GenericArray<Job> ();   // let go of: each holds those before it
            job.begun = true;
            job.start ();
        }

        static bool from_one_of (GenericArray<Job> jobs, int turn) {
            foreach (var j in jobs.data)
                if (j.turn == turn)
                    return true;
            return false;
        }

        void begin_waiting () {
            for (var i = 0; i < waiting.length; ) {
                var job = waiting[i];
                if (must_wait (job)) {
                    i++;
                    continue;
                }
                waiting.remove_index (i);
                begin (job);
            }
        }

        /* The running job that has one of paths already, or something in it, or what it's
         * in: null when they're free. A copy leaves its files where they are, so it has them
         * only for the same copy again (into folder). */
        public Job? taking (JobKind kind, string[] paths, string folder = "") {
            foreach (var job in running.data) {
                if (job.kind == JobKind.COPY && (kind != JobKind.COPY || job.folder != folder))
                    continue;
                foreach (var a in job.paths)
                    foreach (var b in paths)
                        if (a == b || a.has_prefix (b + "/") || b.has_prefix (a + "/"))
                            return job;
            }
            return null;
        }

        /* paths copied into folder. */
        public Job copy (string[] paths, string folder) {
            var job = new Job (JobKind.COPY);
            job.paths = paths;
            job.folder = folder;
            return launch (job);
        }

        /* paths moved into folder. */
        public Job move (string[] paths, string folder) {
            var job = new Job (JobKind.MOVE);
            job.paths = paths;
            job.folder = folder;
            return launch (job);
        }

        /* paths moved to the Trash. */
        public Job trash (string[] paths) {
            var job = new Job (JobKind.TRASH);
            job.paths = paths;
            return launch (job);
        }

        /* What's in the Trash, gone for good (it can't be undone: Files asks first). */
        public Job delete_forever (Trash.Trashed[] items) {
            var job = new Job (JobKind.DELETE);
            job.items = items;
            return launch (job);
        }

        /* path renamed to name, in its folder. */
        public Job rename (string path, string name) {
            var job = new Job (JobKind.RENAME);
            job.paths = {path};
            job.name = name;
            return launch (job);
        }

        /* A new folder called name in folder. */
        public Job new_folder (string folder, string name) {
            var job = new Job (JobKind.NEW_FOLDER);
            job.folder = folder;
            job.name = name;
            return launch (job);
        }

        /* The last job undone (Ctrl + Z), or null when there's none. */
        public Job? undo () {
            return replay (JobKind.UNDO);
        }

        /* The last undo done again (Ctrl + Y), or null when there's none. */
        public Job? redo () {
            return replay (JobKind.REDO);
        }

        Job? replay (JobKind kind) {
            var job = new Job (kind);
            job.meant = kind == JobKind.UNDO ? just_started () : null;
            // nothing now, and nothing it waits for that could leave something
            if ((kind == JobKind.UNDO ? undos : redos).length == 0 && before (job).length == 0)
                return null;
            return launch (job);
        }

        void push (GenericArray<Record> to, Record e, Job by) {
            e.by = by.turn;
            e.put = ++puts;
            to.add (e);
            if (to.length > HISTORY)
                to.remove_index (0);
        }

        internal void finished (Job job) {
            running.remove (job);
            if (job.kind == JobKind.UNDO || job.kind == JobKind.REDO) {
                var done_to = job.kind == JobKind.UNDO ? redos : undos;
                var kept_to = job.kind == JobKind.UNDO ? undos : redos;
                if (job.steps.length > 0 && !job.nothing_left)
                    push (done_to, job.entry.with_steps (job.steps), job);
                if (job.kept.length > 0)
                    push (kept_to, job.entry.with_steps (job.kept), job);
            } else if (job.kind != JobKind.DELETE && job.steps.length > 0) {
                push (undos, job.entry, job);
            }
            changed ();
            begin_waiting ();
        }
    }
}
