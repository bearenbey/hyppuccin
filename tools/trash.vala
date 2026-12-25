/* tools/trash.vala — hyppuccin's one Trash: the freedesktop.org Trash
 * (https://specifications.freedesktop.org/trash-spec/latest/), where every file manager
 * finds what went and puts it back. Notes (notes/store.vala), Home cleanup
 * (tools/cleanup.vala and its Settings page) and Files (files/jobs.vala) use it.
 *
 * A file on the home folder's drive goes to the home Trash, $XDG_DATA_HOME/Trash (read
 * each call: checks move it). A file on another drive goes to that drive's own Trash, in
 * its top folder: $topdir/.Trash/$uid when $topdir/.Trash is a folder with the sticky bit
 * that isn't a link, else $topdir/.Trash-$uid (made 0700). Each Trash holds files/NAME and
 * info/NAME.trashinfo, which says where it was (Path, percent-encoded; relative to $topdir
 * in a drive's Trash) and when it went (DeletionDate, local time). The .trashinfo is made
 * first, with O_EXCL, so two programs trashing "a.txt" at once never take the same NAME:
 * the second gets "a.2.txt".
 *
 *   var t = Trash.move (path);       // → Trashed: original, trashed, info, when
 *   Trash.restore (t);               // TrashError.TAKEN when something has its name now
 *   foreach (var t in Trash.list ()) // every Trash you can write, newest first
 *   Trash.delete_forever (t);        // folders too; links are removed, never followed
 *
 * Errors are GLib.IOErrors made from the errno (IOError.NO_SPACE, PERMISSION_DENIED…),
 * or TrashErrors; each message is the reason, for the middle of a sentence
 * ("permission denied"), so the caller says what happened and what to do. */
namespace Trash {

    public errordomain TrashError {
        TAKEN,      // putting back: something has the original's name now
        NO_TRASH,   // the file's drive has no Trash you can write to
        IN_TRASH,   // it's in a Trash already, or a Trash is inside it
        MOUNTED     // a drive is mounted there, or inside it: it isn't the folder's to lose
    }

    /* Something in a Trash. */
    public class Trashed : Object {
        public string original;   // where it was
        public string trashed;    // where it is now: TRASH/files/NAME
        public string info;       // its TRASH/info/NAME.trashinfo
        public DateTime? when;    // when it went (null: its .trashinfo doesn't say)

        /* The name it had. */
        public string name {
            owned get {
                return Path.get_basename (original);
            }
        }

        /* The Trash folder that holds it (TRASH above). */
        public string top {
            owned get {
                return Path.get_dirname (Path.get_dirname (info));
            }
        }
    }

    // ── Seams: the checks give these their own (plain functions: jobs call them from threads) ──

    /* The drive (st_dev) a path is on, the path itself not followed; 0 when it isn't there. */
    [CCode (has_target = false)]
    public delegate uint64 DeviceOf (string path);
    /* The mount points whose Trash list () looks in. */
    [CCode (has_target = false)]
    public delegate string[] MountPoints ();

    public DeviceOf? device_of = null;        // null: lstat's st_dev
    public MountPoints? mount_points = null;  // null: the mounted filesystems (/proc/self/mountinfo)

    uint64 device (string path) {
        if (device_of != null)
            return device_of (path);
        Posix.Stat st;
        return Posix.lstat (path, out st) == 0 ? (uint64) st.st_dev : 0;
    }

    // Filesystems that hold no files of anyone's: list () never looks there
    const string[] PSEUDO = {"proc", "sysfs", "cgroup", "cgroup2", "devpts", "devtmpfs", "mqueue", "debugfs",
                             "tracefs", "securityfs", "pstore", "bpf", "configfs", "fusectl", "hugetlbfs", "autofs",
                             "binfmt_misc", "efivarfs", "nsfs", "rpc_pipefs", "selinuxfs", "ramfs"};

    /* The mounted filesystems' folders; every one of them, or those that can hold files of yours. */
    string[] mounted (bool every = false) {
        if (mount_points != null)
            return mount_points ();
        string text;
        try {
            FileUtils.get_contents ("/proc/self/mountinfo", out text);
        } catch (FileError e) {
            return {};
        }
        string[] points = {};
        foreach (var line in text.split ("\n")) {
            // ID PARENT MAJ:MIN ROOT MOUNT-POINT OPTIONS [FIELDS…] - TYPE SOURCE OPTIONS
            var parts = line.split (" ");
            var dash = line.index_of (" - ");
            if (parts.length < 5 || dash < 0)
                continue;
            var after = line.substring (dash + 3).split (" ");
            if (after.length > 0 && !every && after[0] in PSEUDO)
                continue;
            points += unoctal (parts[4]);
        }
        return points;
    }

    /* A mount point as mountinfo writes it, with "\040" for a space, back to itself. */
    string unoctal (string s) {
        if (!("\\" in s))
            return s;
        var b = new StringBuilder ();
        for (var i = 0; i < s.length; i++) {
            if (s[i] == '\\' && i + 3 < s.length && s[i + 1].isdigit () && s[i + 2].isdigit () && s[i + 3].isdigit ()) {
                b.append_c ((char) ((s[i + 1] - '0') * 64 + (s[i + 2] - '0') * 8 + (s[i + 3] - '0')));
                i += 3;
            } else {
                b.append_c (s[i]);
            }
        }
        return b.str;
    }

    /* Stops at a path that a drive is mounted on or somewhere inside (sshfs, rclone, a bind
     * mount): Linux would rename the folder, mount and all, and deleting it empties the drive. */
    public void no_mount_in (string path) throws GLib.Error {
        Posix.Stat st;
        if (Posix.lstat (path, out st) != 0 || Posix.S_ISLNK (st.st_mode))
            return;
        var real = resolved (path);
        foreach (var point in mounted (true)) {
            if (point == real)
                throw new TrashError.MOUNTED ("a drive is mounted there");
            if (point.has_prefix (real == "/" ? "/" : real + "/"))
                throw new TrashError.MOUNTED ("a drive is mounted inside it, at %s", Common.home_path (point));
        }
    }

    // ── Small pieces Files' jobs share ──

    [CCode (cname = "renameat2", cheader_filename = "stdio.h,fcntl.h", feature_test_macro = "_GNU_SOURCE")]
    extern int renameat2 (int olddirfd, string oldpath, int newdirfd, string newpath, uint flags);
    [CCode (cname = "AT_FDCWD", cheader_filename = "fcntl.h")]
    extern const int AT_FDCWD;
    const uint RENAME_NOREPLACE = 1;

    /* Rename from to to, never over something already called to: → 0, or the errno
     * (EEXIST when to is taken, EXDEV when it's on another drive). On a filesystem
     * that can't promise it (EINVAL), it looks first and then renames. */
    public int rename_new (string from, string to) {
        if (renameat2 (AT_FDCWD, from, AT_FDCWD, to, RENAME_NOREPLACE) == 0)
            return 0;
        var err = Posix.errno;
        if (err != Posix.EINVAL && err != Posix.ENOSYS)
            return err;
        if (exists (to))
            return Posix.EEXIST;
        return FileUtils.rename (from, to) == 0 ? 0 : Posix.errno;
    }

    /* Whether something is at path (a broken link counts). */
    public bool exists (string path) {
        Posix.Stat st;
        return Posix.lstat (path, out st) == 0;
    }

    /* A name's stem and its extension: "photo.jpg" → "photo", ".jpg"; "notes.tar.gz" →
     * "notes", ".tar.gz"; ".bashrc" and "README" have none. */
    public void split_ext (string name, out string stem, out string ext) {
        var dot = name.last_index_of_char ('.');
        if (dot <= 0 || dot == name.length - 1) {
            stem = name;
            ext = "";
            return;
        }
        var before = name.substring (0, dot);
        if (before.has_suffix (".tar") && before.length > 4)
            dot -= 4;
        stem = name.substring (0, dot);
        ext = name.substring (dot);
    }

    public const int NAME_MAX = 255;   // bytes, Linux's own limit for a name

    /* stem + mark + ext as a name of at most most bytes: the stem gives way, whole letters
     * of it, and never the mark (" (copy 2)"), which makes the name one of its own. */
    public string fitting (string stem, string mark, string ext, int most) {
        var end = mark + ext;
        var room = most - end.length;
        if (stem.length <= room)
            return stem + end;
        if (room < 8 && ext != "")   // an "ending" as long as a name: it gives way too
            return fitting (stem + ext, mark, "", most);
        var n = room;
        while (n > 0 && (stem[n] & 0xc0) == 0x80)
            n--;
        return stem.substring (0, n > 0 ? n : room) + end;
    }

    /* An IOError from an errno, its message the reason ("no space left on device"). */
    public GLib.Error os_error (int number, string? text = null) {
        return new GLib.Error (IOError.quark (), IOError._from_errno (number), "%s", text ?? Common.reason (number));
    }

    /* The path as an absolute one, "." and ".." taken out (links aren't followed). */
    string absolute (string path) {
        return File.new_for_path (path).get_path () ?? path;
    }

    /* folder made with its missing parents (mode for each new one), or the errno. */
    int make_folders (string folder, int mode) {
        if (DirUtils.create_with_parents (folder, mode) == 0)
            return 0;
        return Posix.errno;
    }

    // ── Where a Trash is ──

    /* The home Trash: $XDG_DATA_HOME/Trash (~/.local/share/Trash). */
    public string home () {
        var data = Common.folder_of ("XDG_DATA_HOME", Path.build_filename (Environment.get_variable ("HOME")
                                                                           ?? Environment.get_home_dir (), ".local", "share"));
        return Path.build_filename (absolute (data), "Trash");
    }

    /* The top folder of the drive path is on: the highest folder above it on the same one. */
    string topdir_of (string path, uint64 dev) {
        var top = path;
        while (true) {
            var up = Path.get_dirname (top);
            if (up == top || device (up) != dev)
                return top;
            top = up;
        }
    }

    bool is_folder (string path, out Posix.Stat st) {
        return Posix.lstat (path, out st) == 0 && Posix.S_ISDIR (st.st_mode);
    }

    /* A drive's Trashes for you under topdir, that are there (or made, with make):
     * $topdir/.Trash/$uid first, then $topdir/.Trash-$uid. */
    string[] topdir_trashes (string topdir, bool make) {
        string[] found = {};
        var uid = "%u".printf ((uint) Posix.getuid ());
        Posix.Stat st;
        var shared = Path.build_filename (topdir, ".Trash");
        if (is_folder (shared, out st) && (st.st_mode & Posix.S_ISVTX) != 0) {   // lstat: a link isn't a folder
            var mine = Path.build_filename (shared, uid);
            if (is_folder (mine, out st) && st.st_uid == Posix.getuid ())
                found += mine;
            else if (make && !exists (mine) && Posix.mkdir (mine, 0700) == 0)
                found += mine;
        }
        if (make && found.length > 0)
            return found;
        var own = Path.build_filename (topdir, ".Trash-" + uid);
        if (is_folder (own, out st) && st.st_uid == Posix.getuid ())
            found += own;
        else if (make && !exists (own) && Posix.mkdir (own, 0700) == 0)
            found += own;
        return found;
    }

    /* The folder a drive's Trash at top keeps its paths relative to. */
    string? topdir_for (string top) {
        var up = Path.get_dirname (top);
        if (Path.get_basename (top).has_prefix (".Trash-"))
            return up;
        if (Path.get_basename (up) == ".Trash")
            return Path.get_dirname (up);
        return null;   // the home Trash: its paths are whole
    }

    /* The nearest folder at or above path that's there (for its drive). */
    string nearest (string path) {
        var p = path;
        while (!exists (p) && Path.get_dirname (p) != p)
            p = Path.get_dirname (p);
        return p;
    }

    // ── Moving to the Trash, and back ──

    /* path with the links on the way to it followed, not itself: where it really is. */
    string resolved (string path) {
        var up = Posix.realpath (Path.get_dirname (path));
        return up != null ? Path.build_filename (up, Path.get_basename (path)) : path;
    }

    /* path moved to the Trash: the home one, or its drive's own. → what puts it back */
    public Trashed move (string path) throws GLib.Error {
        var p = absolute (path);
        Posix.Stat st;
        if (Posix.lstat (p, out st) != 0)
            throw os_error (Posix.errno);
        var home_top = home ();
        var real = resolved (p);
        var real_top = Posix.realpath (home_top) ?? home_top;
        if (p == home_top || home_top.has_prefix (p + "/") || real == real_top || real_top.has_prefix (real + "/"))
            throw new TrashError.IN_TRASH ("the Trash is inside it");
        if (p.has_prefix (home_top + "/") || real.has_prefix (real_top + "/"))
            throw new TrashError.IN_TRASH ("it's in the Trash already");
        no_mount_in (p);
        var dev = device (p);
        string top, recorded;
        if (dev == device (nearest (home_top))) {
            top = home_top;
            recorded = p;
        } else {   // where it really is: a link may lead to that drive
            p = real;
            var topdir = topdir_of (p, dev);
            // a Btrfs subvolume isn't mounted by itself: a Trash in it would never be found again
            var points = mounted (true);
            if (points.length > 0 && !(topdir in points))
                throw new TrashError.NO_TRASH ("its drive has no Trash you can write to");
            var tops = topdir_trashes (topdir, true);
            if (tops.length == 0)
                throw new TrashError.NO_TRASH ("its drive has no Trash you can write to");
            top = tops[0];
            foreach (var t in new string[] {top, Path.build_filename (topdir, ".Trash"),
                                            Path.build_filename (topdir, ".Trash-%u".printf ((uint) Posix.getuid ()))})
                if (p == t || p.has_prefix (t + "/"))
                    throw new TrashError.IN_TRASH ("it's in the Trash already");
            if (top.has_prefix (p + "/"))
                throw new TrashError.IN_TRASH ("the Trash is inside it");
            recorded = topdir == "/" ? p.substring (1) : p.substring (topdir.length + 1);
        }
        var files = Path.build_filename (top, "files");
        var infos = Path.build_filename (top, "info");
        var err = make_folders (files, 0700);
        if (err == 0)
            err = make_folders (infos, 0700);
        if (err != 0)
            throw os_error (err);

        string stem, ext;
        split_ext (Path.get_basename (p), out stem, out ext);
        var date = new DateTime.now_local ().format ("%Y-%m-%dT%H:%M:%S");
        var text = "[Trash Info]\nPath=%s\nDeletionDate=%s\n".printf (Uri.escape_string (recorded, "/", false), date);
        for (var k = 1; ; k++) {   // a name of its own, claimed by its .trashinfo
            // (shorter than it was when it's very long: its .trashinfo keeps the whole name)
            var name = fitting (stem, k == 1 ? "" : ".%d".printf (k), ext, NAME_MAX - ".trashinfo".length);
            var info = Path.build_filename (infos, name + ".trashinfo");
            var fd = Posix.open (info, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_EXCL | Posix.O_CLOEXEC, 0600);
            if (fd < 0) {
                err = Posix.errno;
                if (err == Posix.EEXIST)
                    continue;
                throw os_error (err);
            }
            var wrote = Posix.write (fd, text, text.length);
            err = Posix.errno;
            if (Posix.close (fd) != 0 && wrote == text.length) {
                wrote = -1;
                err = Posix.errno;
            }
            if (wrote != text.length) {
                FileUtils.unlink (info);
                throw os_error (wrote < 0 ? err : Posix.ENOSPC);
            }
            var trashed = Path.build_filename (files, name);
            err = rename_new (p, trashed);
            if (err == Posix.EEXIST) {   // a file there without its .trashinfo: the next name
                FileUtils.unlink (info);
                continue;
            }
            if (err != 0) {
                FileUtils.unlink (info);
                throw os_error (err);
            }
            var t = new Trashed ();
            t.original = p;
            t.trashed = trashed;
            t.info = info;
            t.when = new DateTime.from_iso8601 (date, new TimeZone.local ());
            return t;
        }
    }

    const string WALL = "%Y-%m-%dT%H:%M:%S";   // as a .trashinfo has it: the clock's time, wherever that was

    /* Whether another file has t's place in the Trash now: one from elsewhere, or a later one from the same place. */
    bool taken_over (Trashed t) {
        var now = find (t.trashed);
        return now != null && (now.original != t.original
                               || (now.when != null && t.when != null && now.when.format (WALL) != t.when.format (WALL)));
    }

    /* Whether it's in the Trash still. */
    public bool holds (Trashed t) {
        return exists (t.trashed) && !taken_over (t);
    }

    /* What move () took, back where it was (with the folders above it, when they're gone
     * now). Something called that there now: TrashError.TAKEN, and it stays in the Trash. */
    public void restore (Trashed t) throws GLib.Error {
        if (exists (t.original))
            throw new TrashError.TAKEN ("%s is there again", Common.home_path (t.original));
        if (!holds (t))
            throw os_error (Posix.ENOENT, "it isn't in the Trash any more");
        var err = make_folders (Path.get_dirname (t.original), 0777);
        if (err != 0)
            throw os_error (err);
        err = rename_new (t.trashed, t.original);
        if (err == Posix.EEXIST)
            throw new TrashError.TAKEN ("%s is there again", Common.home_path (t.original));
        if (err == Posix.EXDEV) {   // the Trash isn't on its drive now: a file or a link copies across
            File.new_for_path (t.trashed).move (File.new_for_path (t.original),
                                                FileCopyFlags.NOFOLLOW_SYMLINKS | FileCopyFlags.ALL_METADATA);
            err = 0;
        }
        if (err != 0)
            throw os_error (err);
        FileUtils.unlink (t.info);
    }

    // ── What's in the Trash ──

    /* The Trashed for NAME in the Trash at top, from its .trashinfo; null when either
     * half is missing or the .trashinfo doesn't say where it was (a Path with ".." in it
     * doesn't: the spec allows none). Of two Paths or dates, the first counts. */
    Trashed? read_info (string top, string name, string? topdir) {
        var trashed = Path.build_filename (top, "files", name);
        var info = Path.build_filename (top, "info", name + ".trashinfo");
        if (!exists (trashed))
            return null;
        string text;
        try {
            FileUtils.get_contents (info, out text);
        } catch (FileError e) {
            return null;
        }
        string? path = null, date = null;
        var in_group = false;
        foreach (var raw in text.split ("\n")) {
            var line = raw.strip ();
            if (line.has_prefix ("["))
                in_group = line == "[Trash Info]";
            else if (in_group && path == null && line.has_prefix ("Path="))
                path = Uri.unescape_string (line.substring (5));
            else if (in_group && date == null && line.has_prefix ("DeletionDate="))
                date = line.substring (13);
        }
        if (path == null || path == "" || path == "/" || ".." in path.split ("/"))
            return null;
        if (topdir == null && !Path.is_absolute (path))   // nowhere it could go back to
            return null;
        var t = new Trashed ();
        t.original = Path.is_absolute (path) || topdir == null ? path : Path.build_filename (topdir, path);
        t.trashed = trashed;
        t.info = info;
        t.when = date != null ? new DateTime.from_iso8601 (date, new TimeZone.local ()) : null;
        return t;
    }

    /* The Trash folders list () looks in: the home one, then each mounted drive's that
     * you can write to. */
    public string[] trashes () {
        string[] tops = {home ()};
        var seen = new GenericSet<string> (str_hash, str_equal);
        seen.add (tops[0]);
        foreach (var point in mounted ())
            foreach (var top in topdir_trashes (point, false))
                if (!seen.contains (top) && Posix.access (top, Posix.W_OK) == 0) {
                    seen.add (top);
                    tops += top;
                }
        return tops;
    }

    /* Everything in the Trash (the home one and each drive's), newest first. */
    public Trashed[] list () {
        var all = new GenericArray<Trashed> ();
        var stamps = new HashTable<Trashed, int64?> (direct_hash, direct_equal);
        foreach (var top in trashes ()) {
            Dir dir;
            try {
                dir = Dir.open (Path.build_filename (top, "info"));
            } catch (FileError e) {
                continue;
            }
            var topdir = topdir_for (top);
            string? n;
            while ((n = dir.read_name ()) != null) {
                if (!n.has_suffix (".trashinfo") || n == ".trashinfo")
                    continue;
                var t = read_info (top, n.substring (0, n.length - 10), topdir);
                if (t == null)
                    continue;
                int64 stamp;
                if (t.when != null) {
                    stamp = t.when.to_unix ();
                } else {
                    Posix.Stat st;
                    stamp = Posix.stat (t.info, out st) == 0 ? (int64) st.st_mtime : 0;
                }
                stamps[t] = stamp;
                all.add (t);
            }
        }
        all.sort_with_data ((a, b) => {
            var x = (!) stamps[a], y = (!) stamps[b];
            return x != y ? (x > y ? -1 : 1) : strcmp (a.name, b.name);
        });
        return all.steal ();
    }

    /* The Trashed for a path in a Trash's files folder (as Files shows the Trash's
     * folders), or null when it isn't one. */
    public Trashed? find (string trashed) {
        var files = Path.get_dirname (trashed);
        if (Path.get_basename (files) != "files")
            return null;
        var top = Path.get_dirname (files);
        return read_info (top, Path.get_basename (trashed), topdir_for (top));
    }

    // ── Gone for good ──

    /* Called for each file, link or folder removed (Files counts them). */
    public delegate void Each (string path);

    /* path removed, a folder with all in it; links are removed, never followed. A folder
     * of yours that you can't change (0555) is made yours to change first. With a drive
     * mounted inside it, nothing goes. */
    public void remove_tree (string path, Cancellable? cancel = null, Each? each = null) throws GLib.Error {
        no_mount_in (path);
        remove_all (path, cancel, each);
    }

    void remove_all (string path, Cancellable? cancel, Each? each) throws GLib.Error {
        Posix.Stat st;
        if (Posix.lstat (path, out st) != 0)
            throw os_error (Posix.errno);
        if (Posix.S_ISDIR (st.st_mode)) {
            if (st.st_uid == Posix.getuid () && (st.st_mode & 0700) != 0700)
                Posix.chmod (path, (st.st_mode & 07777) | 0700);
            var names = new GenericArray<string> ();
            try {
                var dir = Dir.open (path);   // read whole and closed before going deeper: deep trees hold no folders open
                string? n;
                while ((n = dir.read_name ()) != null)
                    names.add (n);
            } catch (FileError e) {
                throw os_error ((e is FileError.NOENT) ? Posix.ENOENT : Posix.EACCES);
            }
            foreach (var name in names.data) {
                if (cancel != null && cancel.is_cancelled ())
                    throw new IOError.CANCELLED ("stopped");
                remove_all (Path.build_filename (path, name), cancel, each);
            }
            if (Posix.rmdir (path) != 0)
                throw os_error (Posix.errno);
        } else if (Posix.unlink (path) != 0) {
            throw os_error (Posix.errno);
        }
        if (each != null)
            each (path);
    }

    /* Whether t's two halves are in one Trash, as move () and list () make them: what
     * delete_forever () removes is never anything else. */
    bool is_whole (Trashed t) {
        var name = Path.get_basename (t.trashed);
        var top = t.top;
        var uid = "%u".printf ((uint) Posix.getuid ());
        var a_trash = top == home () || Path.get_basename (top) == ".Trash-" + uid
                      || (Path.get_basename (top) == uid && Path.get_basename (Path.get_dirname (top)) == ".Trash");
        return a_trash && name != "" && name != "." && name != ".." && Path.get_basename (t.info) == name + ".trashinfo"
               && Path.get_dirname (t.trashed) == Path.build_filename (top, "files")
               && Path.get_basename (Path.get_dirname (t.info)) == "info";
    }

    /* t gone for good: a folder with all in it (links removed, never followed), then
     * its .trashinfo. Stopped midway: what's left stays in the Trash. One that's gone already
     * leaves another file that has its place alone. */
    public void delete_forever (Trashed t, Cancellable? cancel = null, Each? each = null) throws GLib.Error {
        if (!is_whole (t))
            throw os_error (Posix.EINVAL, "it isn't in the Trash");
        if (taken_over (t))
            return;
        if (exists (t.trashed))
            remove_tree (t.trashed, cancel, each);
        if (FileUtils.unlink (t.info) != 0 && Posix.errno != Posix.ENOENT)
            throw os_error (Posix.errno);
    }
}
