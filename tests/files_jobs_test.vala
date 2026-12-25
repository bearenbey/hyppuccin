/* Files' jobs (files/jobs.vala) and hyppuccin's one Trash (tools/trash.vala), for
 * ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 * Nothing here opens a window or a terminal, or touches your files: it works in a folder
 * of its own under TMPDIR, with its own HOME and XDG folders, so the Trash it fills and
 * empties is a scratch one. The drives' Trashes it lists are its own (Trash.mount_points),
 * and "another drive" is a folder the seam Trash.device_of says is one. A move between
 * two real filesystems is checked too when /dev/shm is one of its own (a folder of the
 * checks' own there, removed at the end). */
namespace Trash {
    /* What mounted () reads, for the checks. */
    public string[] really_mounted () {
        return mounted ();
    }

    public string really_unoctal (string s) {
        return unoctal (s);
    }
}

namespace FilesJobsTest {
    int failed = 0;
    string tmp;
    string home;
    string data;
    string uid;
    string? subvolume = null;  // a folder with a device of its own that isn't mounted (Btrfs)
    string[]? drives = null;   // folders the seam calls drives of their own
    int pace_us = 0;           // how long each step of a job waits (Files.pace)

    [CCode (cname = "AT_FDCWD", cheader_filename = "fcntl.h")]
    extern const int AT_FDCWD;

    /* detail: null counts as "" (GLib leaves out a call whose text is null, the check with it). */
    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.puts ("PASS " + name + "\n");
        } else {
            stdout.puts ("FAIL " + name + "\t" + (detail ?? "").make_valid ().replace ("\n", "\\n").replace ("\t", "\\t") + "\n");
            failed++;
        }
    }

    // ── Seams ──

    uint64 fake_device (string path) {
        var up = Posix.realpath (Path.get_dirname (path));   // links on the way followed, as lstat does
        var real = up != null ? Path.build_filename (up, Path.get_basename (path)) : path;
        if (subvolume != null && (real == subvolume || real.has_prefix (subvolume + "/")))
            return 4141;
        if (drives != null)
            for (var i = 0; i < drives.length; i++)
                if (real == drives[i] || real.has_prefix (drives[i] + "/"))
                    return 4242 + i;
        Posix.Stat st;
        return Posix.lstat (path, out st) == 0 ? (uint64) st.st_dev : 0;
    }

    string[] fake_mounts () {
        return drives ?? new string[0];
    }

    void slow (string name) {
        if (pace_us > 0)
            Thread.usleep (pace_us);
        if (meanwhile_at != null && name == meanwhile_at && meanwhile_skip-- <= 0) {
            meanwhile_at = null;
            meanwhile ();
        }
    }

    [CCode (has_target = false)]
    delegate void Meanwhile ();
    string? meanwhile_at = null;       // once a job is on this name, meanwhile () happens (in its thread)
    string at_w;                       // the folder meanwhile () works in
    int meanwhile_skip = 0;            // not the first times: a move across drives names a file, then copies it
    Meanwhile? meanwhile = null;
    Files.Job? on_now = null;          // the job meanwhile () stops, once on_now_set is 1
    int on_now_set = 0;

    bool refuse_modes = false;         // as a drive that takes no permissions (a FAT stick someone else mounted)
    int modes_refused = 0;             // how often it said no

    /* The C library's fchmod, for this program: the real thing, until refuse_modes. */
    [CCode (cname = "fchmod")]
    public int fchmod (int fd, Posix.mode_t mode) {
        if (refuse_modes) {
            AtomicInt.inc (ref modes_refused);
            Posix.errno = Posix.EPERM;
            return -1;
        }
        return Posix.chmod ("/proc/self/fd/%d".printf (fd), mode);
    }

    // ── Helpers ──

    /* Root may read and change everything, so a check of what you may not is left out, with a line. */
    bool root_may (string what) {
        if (Posix.geteuid () != 0)
            return false;
        stdout.printf ("# root may do anything: %s isn't checked\n", what);
        return true;
    }

    void write (string path, string text) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            stderr.printf ("files-jobs-test: %s\n", e.message);
        }
    }

    string read (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {   // text is null now, whatever it was before
            return "";
        }
        return text;
    }

    bool there (string path) {
        return Trash.exists (path);
    }

    bool is_link (string path) {
        return FileUtils.test (path, FileTest.IS_SYMLINK);
    }

    string link_of (string path) {
        try {
            return FileUtils.read_link (path);
        } catch (FileError e) {
            return "";
        }
    }

    string[] names (string folder) {
        var list = new GenericArray<string> ();
        try {
            var d = Dir.open (folder);
            string? n;
            while ((n = d.read_name ()) != null)
                list.add (n);
        } catch (FileError e) {
        }
        list.sort (strcmp);
        string[] out_list = {};
        foreach (var n in list.data)
            out_list += n;
        return out_list;
    }

    string joined (string[] list) {
        return string.joinv ("|", list);
    }

    void set_time (string path, int64 sec, long nsec) {
        var t = Posix.timespec ();
        t.tv_sec = (time_t) sec;
        t.tv_nsec = nsec;
        Posix.timespec[] times = {t, t};
        Posix.utimensat (AT_FDCWD, path, times, Posix.AT_SYMLINK_NOFOLLOW);
    }

    int64 mtime_ns (string path) {
        Posix.Stat st;
        if (Posix.lstat (path, out st) != 0)
            return -1;
        return (int64) st.st_mtim.tv_sec * 1000000000 + st.st_mtim.tv_nsec;
    }

    uint mode_of (string path) {
        Posix.Stat st;
        return Posix.lstat (path, out st) == 0 ? (uint) (st.st_mode & 07777) : 0;
    }

    uint64 inode_of (string path) {
        Posix.Stat st;
        return Posix.lstat (path, out st) == 0 ? (uint64) st.st_ino : 0;
    }

    void remove_tree (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            Posix.chmod (path, 0700);
            foreach (var n in names (path))
                remove_tree (Path.build_filename (path, n));
            DirUtils.remove (path);
        } else {
            FileUtils.unlink (path);
        }
    }

    /* The job, once it has ended (the main loop turning meanwhile). */
    Files.Job? wait (Files.Job? job, int seconds = 60) {
        if (job == null)
            return null;
        var end = get_monotonic_time () + seconds * TimeSpan.SECOND;
        while (job.running && get_monotonic_time () < end)
            if (!MainContext.default ().iteration (false))
                Thread.usleep (1000);
        return job;
    }

    /* Stop the job stop_there () is given, once it's on name for the skip + 1st time. */
    void stop_at (string name, int skip = 0) {
        AtomicInt.set (ref on_now_set, 0);
        meanwhile = () => {
            while (AtomicInt.get (ref on_now_set) == 0)
                Thread.usleep (500);
            on_now.stop ();
        };
        meanwhile_skip = skip;
        meanwhile_at = name;
    }

    Files.Job? stop_there (Files.Job? job) {
        on_now = job;
        AtomicInt.set (ref on_now_set, 1);
        wait (job);
        on_now = null;
        meanwhile_at = null;
        return job;
    }

    string words (Files.Job? j) {
        return j == null ? "(no job)" : "said: %s | problem: %s".printf (j.said, j.problem ?? "");
    }

    /* The Trash's item that came from original, newest first (null: none). */
    Trash.Trashed? in_trash (string original) {
        foreach (var t in Trash.list ())
            if (t.original == original)
                return t;
        return null;
    }

    // ── The Trash ──

    void trash_home () throws Error {
        var docs = home + "/Documents";
        var odd = docs + "/my report é.txt";
        write (odd, "report\n");
        var t = Trash.move (odd);
        var info = read (t.info);
        MatchInfo m;
        var date_ok = false;
        if (/DeletionDate=(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)\n/.match (info, 0, out m)) {
            var when = new DateTime.from_iso8601 (m.fetch (1), new TimeZone.local ());
            date_ok = when != null && (new DateTime.now_local ().to_unix () - when.to_unix ()).abs () < 120;
        }
        check ("trash: a file goes to the home Trash ($XDG_DATA_HOME/Trash), its .trashinfo saying where it was "
               + "(percent-encoded) and when (local time)",
               t.trashed == data + "/Trash/files/my report é.txt" && !there (odd) && read (t.trashed) == "report\n"
               && info.has_prefix ("[Trash Info]\n") && ("\nPath=" + home + "/Documents/my%20report%20%C3%A9.txt\n") in info
               && date_ok && t.original == odd && t.when != null,
               t.trashed + " " + info);

        var other = tmp + "/data2";
        Environment.set_variable ("XDG_DATA_HOME", other, true);
        write (docs + "/moved.txt", "x");
        var t2 = Trash.move (docs + "/moved.txt");
        Environment.set_variable ("XDG_DATA_HOME", data, true);
        check ("trash: the home Trash is where XDG_DATA_HOME says now (read each time)",
               t2.trashed == other + "/Trash/files/moved.txt" && Trash.home () == data + "/Trash", t2.trashed);

        write (docs + "/a.txt", "1");
        write (home + "/a.txt", "2");
        write (docs + "/notes", "1");
        write (home + "/notes", "2");
        write (docs + "/backup.tar.gz", "1");
        write (home + "/backup.tar.gz", "2");
        string[] got = {};
        foreach (var p in new string[] {docs + "/a.txt", home + "/a.txt", docs + "/notes", home + "/notes",
                                        docs + "/backup.tar.gz", home + "/backup.tar.gz"})
            got += Path.get_basename (Trash.move (p).trashed);
        check ("trash: two of one name keep their own places: a.txt and a.2.txt, notes and notes.2, "
               + "backup.tar.gz and backup.2.tar.gz",
               joined (got) == "a.txt|a.2.txt|notes|notes.2|backup.tar.gz|backup.2.tar.gz", joined (got));

        DirUtils.create_with_parents (data + "/Trash/files", 0700);
        write (data + "/Trash/files/z.txt", "orphan");
        write (docs + "/z.txt", "mine");
        var tz = Trash.move (docs + "/z.txt");
        check ("trash: a file in the Trash without its .trashinfo is never replaced: the new one takes the next name",
               Path.get_basename (tz.trashed) == "z.2.txt" && read (data + "/Trash/files/z.txt") == "orphan"
               && read (tz.trashed) == "mine", tz.trashed);
    }

    /* Trashes count files of one name from threads of their own. */
    Thread<int> racer (owned string folder) {
        return new Thread<int> (null, () => {
            var bad = 0;
            for (var k = 0; k < 25; k++) {
                try {
                    Trash.move ("%s/%d/x.txt".printf (folder, k));
                } catch (Error e) {
                    bad++;
                }
            }
            return bad;
        });
    }

    void trash_race () {
        var race_data = tmp + "/race-data";
        Environment.set_variable ("XDG_DATA_HOME", race_data, true);
        var race = home + "/race";
        for (var th = 0; th < 8; th++)
            for (var k = 0; k < 25; k++)
                write ("%s/%d/%d/x.txt".printf (race, th, k), "%d-%d".printf (th, k));
        Thread<int>[] threads = {};
        for (var th = 0; th < 8; th++)
            threads += racer ("%s/%d".printf (race, th));
        var bad = 0;
        foreach (var t in threads)
            bad += t.join ();
        var files = names (race_data + "/Trash/files");
        var infos = names (race_data + "/Trash/info");
        var paths = new GenericSet<string> (str_hash, str_equal);
        var whole = true;
        foreach (var i in infos) {
            var text = read (race_data + "/Trash/info/" + i);
            var at = text.index_of ("Path=");
            if (at < 0) {
                whole = false;
                continue;
            }
            var p = Uri.unescape_string (text.substring (at + 5).split ("\n")[0]);
            paths.add (p);
            if (read (race_data + "/Trash/files/" + i.substring (0, i.length - 10)) != read_source_name (p))
                whole = false;
        }
        Environment.set_variable ("XDG_DATA_HOME", data, true);
        check ("trash: names are claimed with O_EXCL: 8 threads trashing 25 files called x.txt each give 200 places, "
               + "each with its own .trashinfo",
               bad == 0 && files.length == 200 && infos.length == 200 && paths.length == 200 && whole,
               "%d failed, %d files, %d infos, %u paths, whole %s".printf (bad, files.length, infos.length, paths.length,
                                                                           whole.to_string ()));
    }

    /* What race's x.txt at path held: "TH-K", from its folders' names. */
    string read_source_name (string path) {
        var parts = path.split ("/");
        return parts.length >= 3 ? "%s-%s".printf (parts[parts.length - 3], parts[parts.length - 2]) : "";
    }

    void trash_restore () throws Error {
        var docs = home + "/Documents";
        write (docs + "/keep.txt", "keep me\n");
        set_time (docs + "/keep.txt", 1620302400, 123456789);
        var before = mtime_ns (docs + "/keep.txt");
        var t = Trash.move (docs + "/keep.txt");
        Trash.restore (t);
        check ("trash: putting back brings it where it was, with its bytes and time, and its .trashinfo goes",
               read (docs + "/keep.txt") == "keep me\n" && mtime_ns (docs + "/keep.txt") == before && !there (t.info)
               && !there (t.trashed), "%lld %lld".printf (mtime_ns (docs + "/keep.txt"), before));

        write (home + "/deep/er/c.txt", "c");
        var tc = Trash.move (home + "/deep/er/c.txt");
        DirUtils.remove (home + "/deep/er");
        DirUtils.remove (home + "/deep");
        Trash.restore (tc);
        check ("trash: putting back makes the folders above it again", read (home + "/deep/er/c.txt") == "c");

        write (docs + "/taken.txt", "old");
        var tt = Trash.move (docs + "/taken.txt");
        write (docs + "/taken.txt", "new");
        var taken = false;
        try {
            Trash.restore (tt);
        } catch (Trash.TrashError.TAKEN e) {
            taken = true;
        }
        check ("trash: putting back where something has its name now is refused (TAKEN), and both stay",
               taken && read (docs + "/taken.txt") == "new" && read (tt.trashed) == "old" && there (tt.info));
    }

    void trash_drives () throws Error {
        var drive = drives[0], drive2 = drives[1], drive3 = drives[2], drive4 = drives[3];
        write (drive + "/docs/report.pdf", "pdf");
        var t = Trash.move (drive + "/docs/report.pdf");
        var top = drive + "/.Trash-" + uid;
        check ("trash: a file on another drive goes to that drive's own .Trash-UID (made 0700), its Path relative "
               + "to the drive's top",
               t.trashed == top + "/files/report.pdf" && ("\nPath=docs/report.pdf\n" in read (t.info))
               && (mode_of (top) & 0777) == 0700 && !there (data + "/Trash/files/report.pdf") && t.original == drive + "/docs/report.pdf",
               t.trashed + " " + read (t.info) + " %o".printf (mode_of (top)));

        subvolume = home + "/work";
        write (subvolume + "/plan.md", "plan");
        var refused = "";
        try {
            Trash.move (subvolume + "/plan.md");
        } catch (Trash.TrashError e) {
            refused = (e is Trash.TrashError.NO_TRASH) ? "refused" : e.message;
        }
        check ("trash: in a Btrfs subvolume, where nothing would find it again, it's refused, in words",
               refused == "refused" && joined (names (subvolume)) == "plan.md", refused + " " + joined (names (subvolume)));
        subvolume = null;

        DirUtils.create_with_parents (drive2 + "/.Trash", 0755);
        Posix.chmod (drive2 + "/.Trash", 01777);
        write (drive2 + "/x.txt", "x");
        var t2 = Trash.move (drive2 + "/x.txt");
        check ("trash: a drive's shared .Trash (a folder with the sticky bit) gets a folder of yours, .Trash/UID",
               t2.trashed == drive2 + "/.Trash/" + uid + "/files/x.txt" && ("\nPath=x.txt\n" in read (t2.info)), t2.trashed);

        DirUtils.create_with_parents (tmp + "/elsewhere-trash", 0755);
        Posix.chmod (tmp + "/elsewhere-trash", 01777);
        DirUtils.create_with_parents (drive3, 0755);
        FileUtils.symlink (tmp + "/elsewhere-trash", drive3 + "/.Trash");
        write (drive3 + "/y.txt", "y");
        var t3 = Trash.move (drive3 + "/y.txt");
        DirUtils.create_with_parents (drive4 + "/.Trash", 0755);
        Posix.chmod (drive4 + "/.Trash", 0777);
        write (drive4 + "/w.txt", "w");
        var t4 = Trash.move (drive4 + "/w.txt");
        check ("trash: a .Trash that's a link, or has no sticky bit, is passed over for .Trash-UID",
               t3.trashed == drive3 + "/.Trash-" + uid + "/files/y.txt" && names (tmp + "/elsewhere-trash").length == 0
               && t4.trashed == drive4 + "/.Trash-" + uid + "/files/w.txt" && !there (drive4 + "/.Trash/" + uid),
               t3.trashed + " " + t4.trashed);

        // a shared .Trash of its own: looked at, then moved to, with something else in your folder's place
        var drive5 = drives[4], drive6 = drives[5];
        foreach (var d in new string[] {drive5, drive6}) {
            DirUtils.create_with_parents (d + "/.Trash", 0755);
            Posix.chmod (d + "/.Trash", 01777);
            write (d + "/v.txt", "v");
        }
        Trash.list ();
        check ("trash: looking for what's in the Trash makes no folder on a drive", names (drive5 + "/.Trash").length == 0
               && !there (drive5 + "/.Trash-" + uid), joined (names (drive5 + "/.Trash")));
        write (drive6 + "/.Trash/" + uid, "a file");
        var t5 = Trash.move (drive5 + "/v.txt");
        var t6 = Trash.move (drive6 + "/v.txt");
        check ("trash: your folder in a shared .Trash is yours alone (0700); with something else there, it's .Trash-UID",
               t5.trashed == drive5 + "/.Trash/" + uid + "/files/v.txt" && (mode_of (drive5 + "/.Trash/" + uid) & 0777) == 0700
               && t6.trashed == drive6 + "/.Trash-" + uid + "/files/v.txt" && read (drive6 + "/.Trash/" + uid) == "a file",
               t5.trashed + " " + t6.trashed);

        // the list: newest first, from every Trash
        var a = in_trash (home + "/a.txt");
        string[] dated = {t.info, t2.info, a != null ? a.info : ""};
        string[] dates = {"2026-12-03T10:00:00", "2026-12-02T10:00:00", "2026-12-01T10:00:00"};
        for (var i = 0; i < dated.length; i++) {
            var text = read (dated[i]);
            var at = text.index_of ("DeletionDate=");
            if (at >= 0)
                write (dated[i], text.substring (0, at) + "DeletionDate=" + dates[i] + "\n");
        }
        write (data + "/Trash/info/ghost.trashinfo", "[Trash Info]\nPath=/nowhere/ghost\nDeletionDate=2026-12-05T10:00:00\n");
        Posix.chmod (drive4 + "/.Trash-" + uid, 0500);
        var all = Trash.list ();
        Posix.chmod (drive4 + "/.Trash-" + uid, 0700);
        int i_report = -1, i_x = -1, i_a = -1, i_y = -1, i_w = -1, i_ghost = -1, i_orphan = -1;
        var newest_first = true;
        for (var i = 0; i < all.length; i++) {
            var o = all[i].original;
            if (o == drive + "/docs/report.pdf") i_report = i;
            if (o == drive2 + "/x.txt") i_x = i;
            if (o == home + "/a.txt") i_a = i;
            if (o == drive3 + "/y.txt") i_y = i;
            if (o == drive4 + "/w.txt") i_w = i;
            if (o == "/nowhere/ghost") i_ghost = i;
            if (Path.get_basename (all[i].trashed) == "z.txt") i_orphan = i;
            if (i > 0 && all[i].when != null && all[i - 1].when != null && all[i].when.compare (all[i - 1].when) > 0)
                newest_first = false;
        }
        check ("trash: the list has the home Trash and each drive's, newest first, each with the whole path it came from",
               i_report >= 0 && i_x > i_report && i_a > i_x && i_y >= 0 && i_y < i_report && newest_first,
               "report %d, x %d, a %d, y %d, newest first %s".printf (i_report, i_x, i_a, i_y, newest_first.to_string ()));
        check ("trash: the list leaves out a .trashinfo without its file, and a file without its .trashinfo",
               i_ghost < 0 && i_orphan < 0, "ghost %d, orphan %d".printf (i_ghost, i_orphan));
        if (!root_may ("a drive's Trash you can't write to"))
            check ("trash: the list leaves out a drive's Trash you can't write to", i_w < 0, "at %d".printf (i_w));

        write (drive + "/.Trash-" + uid + "/files/whole.txt", "w");
        write (drive + "/.Trash-" + uid + "/info/whole.txt.trashinfo", "[Trash Info]\nPath=/srv/whole.txt\n");
        var whole = Trash.find (drive + "/.Trash-" + uid + "/files/whole.txt");
        check ("trash: a whole path in a drive's Trash is taken as it is", whole != null && whole.original == "/srv/whole.txt",
               whole != null ? whole.original : "not found");
        FileUtils.unlink (drive + "/.Trash-" + uid + "/files/whole.txt");
        FileUtils.unlink (drive + "/.Trash-" + uid + "/info/whole.txt.trashinfo");

        var f = Trash.find (t.trashed);
        check ("trash: find () knows a path in a Trash's files folder, and nothing else",
               f != null && f.original == drive + "/docs/report.pdf" && Trash.find (home + "/Documents/a") == null);
    }

    void trash_forever () throws Error {
        var outside = tmp + "/outside.txt";
        write (outside, "stay");
        write (tmp + "/outside-dir/kept.txt", "kept");
        var old = home + "/Old";
        write (old + "/a.txt", "a");
        FileUtils.symlink (outside, old + "/link");
        FileUtils.symlink (tmp + "/outside-dir", old + "/linkdir");
        write (old + "/ro/f.txt", "f");
        Posix.chmod (old + "/ro", 0555);
        var t = Trash.move (old);
        var said = "";
        try {
            Trash.delete_forever (t);
        } catch (Error e) {
            said = e.message;
        }
        check ("trash: deleting forever removes a folder with all in it (one you can't change too); links in it are "
               + "removed, never followed",
               said == "" && !there (t.trashed) && !there (t.info) && read (outside) == "stay"
               && read (tmp + "/outside-dir/kept.txt") == "kept", said + " " + joined (names (Path.get_dirname (t.trashed))));

        var fake = new Trash.Trashed ();
        fake.original = outside;
        fake.trashed = outside;
        fake.info = outside + ".trashinfo";
        var fake2 = new Trash.Trashed ();   // shaped like a Trash's, but not one
        write (tmp + "/notatrash/files/doc.txt", "doc");
        write (tmp + "/notatrash/info/doc.txt.trashinfo", "[Trash Info]\nPath=/x\n");
        fake2.original = "/x";
        fake2.trashed = tmp + "/notatrash/files/doc.txt";
        fake2.info = tmp + "/notatrash/info/doc.txt.trashinfo";
        Trash.Trashed[] shaped = {fake, fake2};
        // your number without a shared .Trash above it, and someone else's in one
        foreach (var top in new string[] {tmp + "/plain/" + uid, tmp + "/shared/.Trash/1" + uid}) {
            var x = new Trash.Trashed ();
            x.original = "/x";
            x.trashed = top + "/files/doc.txt";
            x.info = top + "/info/doc.txt.trashinfo";
            write (x.trashed, "doc");
            write (x.info, "[Trash Info]\nPath=/x\n");
            shaped += x;
        }
        var refused = 0;
        foreach (var x in shaped) {
            try {
                Trash.delete_forever (x);
            } catch (Error e) {
                refused++;
            }
        }
        check ("trash: deleting forever refuses anything that isn't in a Trash",
               refused == 4 && read (outside) == "stay" && read (tmp + "/notatrash/files/doc.txt") == "doc"
               && read (shaped[2].trashed) == "doc" && read (shaped[3].trashed) == "doc", "%d refused".printf (refused));

        var in_trash_refused = 0;
        foreach (var p in new string[] {Trash.home (), data, Trash.home () + "/files/a.txt"}) {
            try {
                Trash.move (p);
            } catch (Trash.TrashError.IN_TRASH e) {
                in_trash_refused++;
            }
        }
        check ("trash: the Trash, a folder holding it, and what's in it already can't go to the Trash",
               in_trash_refused == 3 && there (Trash.home () + "/files/a.txt"), "%d refused".printf (in_trash_refused));

        // a drive mounted in a folder (sshfs): the rename would take it along, and emptying the Trash empty it
        write (home + "/gone app/deep/drive/photo", "photo");
        var seams = Trash.mount_points;
        Trash.mount_points = () => {
            return {"/", home + "/gone app/deep/drive"};
        };
        string[] words = {};
        foreach (var p in new string[] {home + "/gone app", home + "/gone app/deep/drive"}) {
            try {
                Trash.move (p);
                words += "moved";
            } catch (Trash.TrashError.MOUNTED e) {
                words += e.message;
            }
        }
        try {
            Trash.remove_tree (home + "/gone app");
            words += "removed";
        } catch (Trash.TrashError.MOUNTED e) {
            words += "stays";
        }
        write (home + "/gone app/deep/beside", "x");
        var beside = Trash.move (home + "/gone app/deep/beside");
        Trash.mount_points = seams;
        check ("trash: a folder with a drive mounted in it neither goes to the Trash nor is deleted; what's beside the drive goes",
               words.length == 3 && words[0].has_prefix ("a drive is mounted inside it, at ") && words[0].has_suffix ("/gone app/deep/drive")
               && words[1] == "a drive is mounted there" && words[2] == "stays"
               && read (home + "/gone app/deep/drive/photo") == "photo" && there (beside.trashed), joined (words));
    }

    /* What other programs put in a Trash, and what they do to it meanwhile. */
    void trash_rules () throws Error {
        var files = data + "/Trash/files", infos = data + "/Trash/info";
        write (files + "/up.txt", "up");
        write (infos + "/up.txt.trashinfo", "[Trash Info]\nPath=/x/..\n");
        write (files + "/inside.txt", "inside");
        write (infos + "/inside.txt.trashinfo", "[Trash Info]\nPath=/x/../../y/inside.txt\n");
        write (files + "/twice.txt", "twice");
        write (infos + "/twice.txt.trashinfo", "[Trash Info]\nPath=/x/first.txt\nPath=/x/second.txt\nDeletionDate=2026-12-01T10:00:00\n"
                                               + "DeletionDate=2026-12-02T10:00:00\n");
        var twice = Trash.find (files + "/twice.txt");
        check ("trash: a Path with .. in it says nowhere (the spec), so nothing goes there; of two Paths or dates, the first counts",
               Trash.find (files + "/up.txt") == null && Trash.find (files + "/inside.txt") == null && twice != null
               && twice.original == "/x/first.txt" && twice.when != null && twice.when.get_day_of_month () == 1,
               twice != null ? twice.original : "not found");

        string[] says_nowhere = {"DeletionDate=2026-12-01T10:00:00\n", "Path=\n", "Path=/\n"};
        string[] found = {};
        for (var i = 0; i < says_nowhere.length; i++) {
            write (files + "/nowhere%d".printf (i), "x");
            write (infos + "/nowhere%d.trashinfo".printf (i), "[Trash Info]\n" + says_nowhere[i]);
            if (Trash.find (files + "/nowhere%d".printf (i)) != null)
                found += says_nowhere[i].strip ();
        }
        check ("trash: no Path, an empty one or / says nowhere too", found.length == 0, joined (found));

        string[] split = {"notes.txt", "notes|.txt", ".bashrc", ".bashrc|", "a.tar.gz", "a|.tar.gz", "README", "README|", "end.", "end.|"};
        string[] off = {};
        for (var i = 0; i < split.length; i += 2) {
            string stem, ext;
            Trash.split_ext (split[i], out stem, out ext);
            if (stem + "|" + ext != split[i + 1])
                off += stem + "|" + ext;
        }
        check ("a name's ending: none in a hidden file's name, both of .tar.gz", off.length == 0, string.joinv (" ", off));

        check ("a mount point as the kernel writes it: a space and a tab in it, and other letters as they are",
               Trash.really_unoctal ("/media/ann/My\\040USB\\011stick") == "/media/ann/My USB\tstick"
               && Trash.really_unoctal ("/x\\04") == "/x\\04", Trash.really_unoctal ("/media/ann/My\\040USB\\011stick"));

        var seams = Trash.mount_points;
        Trash.mount_points = null;
        var mounts = Trash.really_mounted ();
        Trash.mount_points = seams;
        check ("trash: the drives looked at are what's mounted, without the kernel's own (/proc)",
               "/" in mounts && !("/proc" in mounts), joined (mounts));

        // one name in the Trash, used again by something else
        write (home + "/tr/a/same.txt", "first");
        var t = Trash.move (home + "/tr/a/same.txt");
        Trash.delete_forever (t);
        write (home + "/tr/b/same.txt", "other");
        var other = Trash.move (home + "/tr/b/same.txt");
        var gone = false;
        try {
            Trash.restore (t);
        } catch (IOError.NOT_FOUND e) {
            gone = true;
        }
        check ("trash: putting back what's gone never brings another file that has its place in the Trash now",
               other.trashed == t.trashed && gone && !there (home + "/tr/a/same.txt") && read (other.trashed) == "other"
               && there (other.info));
        Trash.delete_forever (t);
        check ("trash: …and deleting what's gone leaves that one alone", there (other.trashed) && there (other.info));
        if (there (other.trashed)) {
            // the same place again, a day later
            var later = Trash.find (other.trashed);
            later.when = later.when.add_days (-1);
            gone = false;
            try {
                Trash.restore (later);
            } catch (IOError.NOT_FOUND e) {
                gone = true;
            }
            Trash.delete_forever (later);
            check ("trash: …nor is a later one from the same place taken for the first", gone && there (other.trashed) && !there (home + "/tr/b/same.txt"));
        }

        // your time zone changes between the two
        write (home + "/tr/b/zone.txt", "far");
        var far = Trash.move (home + "/tr/b/zone.txt");
        far.when = new DateTime.from_iso8601 (far.when.format ("%Y-%m-%dT%H:%M:%S"), new TimeZone.identifier ("Pacific/Kiritimati"));
        try {
            Trash.restore (far);
        } catch (Error e) {
        }
        check ("trash: …and one that went in another time zone is still itself", there (home + "/tr/b/zone.txt"));

        // through a link
        write (drives[0] + "/pics/one.jpg", "1");
        FileUtils.symlink (drives[0] + "/pics", home + "/to-drive");
        var said = "";
        Trash.Trashed? tl = null;
        try {
            tl = Trash.move (home + "/to-drive/one.jpg");
        } catch (Error e) {
            said = e.message;
        }
        var went = tl != null && tl.trashed == drives[0] + "/.Trash-" + uid + "/files/one.jpg"
                   && ("\nPath=pics/one.jpg\n" in read (tl.info));
        if (tl != null)
            Trash.restore (tl);
        check ("trash: a file seen through a link to a folder on another drive goes to that drive's Trash, and back",
               went && read (drives[0] + "/pics/one.jpg") == "1", said + " " + (tl != null ? tl.trashed + " " + read (tl.info) : ""));
        FileUtils.symlink (data + "/Trash", home + "/to-trash");
        var refused = false;
        try {
            Trash.move (home + "/to-trash/files/twice.txt");
        } catch (Trash.TrashError.IN_TRASH e) {
            refused = true;
        }
        check ("trash: what's in the Trash already is known through a link too", refused && there (files + "/twice.txt"));
    }

    // ── Copying ──

    void copying () throws Error {
        var jobs = new Files.Jobs ();
        var src = home + "/c/src/Album";
        var dst = home + "/c/dst";
        write (src + "/photo.jpg", "jpeg bytes");
        Posix.chmod (src + "/photo.jpg", 0640);
        set_time (src + "/photo.jpg", 1600000000, 123456789);
        write (src + "/run.sh", "#!/bin/sh\n");
        Posix.chmod (src + "/run.sh", 0755);
        FileUtils.symlink ("photo.jpg", src + "/link.jpg");
        set_time (src + "/link.jpg", 1500000000, 0);
        FileUtils.symlink ("nowhere", src + "/broken");
        DirUtils.create_with_parents (src + "/empty", 0700);
        Posix.chmod (src + "/empty", 0700);
        set_time (src + "/empty", 1400000000, 5);
        write (src + "/sub/deep.txt", "deep");
        set_time (src, 1300000000, 7);
        DirUtils.create_with_parents (dst, 0755);
        var j = wait (jobs.copy ({src}, dst));
        var c = dst + "/Album";
        check ("copy: the bytes, permissions and times of everything in a folder go with it",
               read (c + "/photo.jpg") == "jpeg bytes" && read (c + "/sub/deep.txt") == "deep"
               && mode_of (c + "/photo.jpg") == 0640 && mode_of (c + "/run.sh") == 0755 && mode_of (c + "/empty") == 0700
               && mtime_ns (c + "/photo.jpg") == mtime_ns (src + "/photo.jpg") && mtime_ns (c + "/empty") == mtime_ns (src + "/empty")
               && mtime_ns (c) == mtime_ns (src),
               "%o %o %lld/%lld %lld/%lld".printf (mode_of (c + "/photo.jpg"), mode_of (c + "/run.sh"), mtime_ns (c + "/photo.jpg"),
                                                  mtime_ns (src + "/photo.jpg"), mtime_ns (c), mtime_ns (src)));
        check ("copy: a link is copied as a link (a broken one too), never followed, with its own time",
               is_link (c + "/link.jpg") && link_of (c + "/link.jpg") == "photo.jpg" && is_link (c + "/broken")
               && link_of (c + "/broken") == "nowhere" && mtime_ns (c + "/link.jpg") == mtime_ns (src + "/link.jpg"));
        var made = j.made;
        check ("copy: the words say what went where: \"Copied Album to dst.\", and made names the copy",
               j.said == "Copied Album to dst." && j.problem == null && made.length == 1 && made[0] == c, words (j));

        // a big sparse file
        var big = home + "/c/big.img";
        var fd = Posix.open (big, Posix.O_CREAT | Posix.O_WRONLY, 0644);
        int64 size = 1 << 30;
        Posix.ftruncate (fd, (Posix.off_t) size);
        Posix.pwrite (fd, "head", 4, 0);
        Posix.pwrite (fd, "middle", 6, (Posix.off_t) (size / 2));
        Posix.pwrite (fd, "tail", 4, (Posix.off_t) (size - 4));
        Posix.close (fd);
        var started = get_monotonic_time ();
        var jb = wait (jobs.copy ({big}, dst));
        var took = (get_monotonic_time () - started) / 1000;
        var copy = dst + "/big.img";
        var buf = new uint8[7];
        var cfd = Posix.open (copy, Posix.O_RDONLY);
        var parts = "";
        foreach (var at in new int64[] {0, size / 2, size - 4}) {
            buf = new uint8[7];
            Posix.pread (cfd, buf, at == size - 4 || at == 0 ? 4 : 6, (Posix.off_t) at);
            parts += (string) buf + " ";
        }
        Posix.close (cfd);
        Posix.Stat st;
        Posix.stat (copy, out st);
        check ("copy: a big sparse file copies in moments and stays sparse, every byte in place",
               parts == "head middle tail " && (int64) st.st_size == size && (int64) st.st_blocks * 512 < (1 << 20)
               && took < 10000 && jb.bytes_total == size && jb.bytes_done == size,
               "%s %lld bytes, %lld on disk, %lld ms, %lld/%lld".printf (parts, (int64) st.st_size, (int64) st.st_blocks * 512,
                                                                        took, jb.bytes_done, jb.bytes_total));
        FileUtils.unlink (big);
        FileUtils.unlink (copy);

        // into its own folder
        var own = home + "/c/own";
        write (own + "/a.txt", "a");
        write (own + "/Projects/plan.md", "plan");
        var j1 = wait (jobs.copy ({own + "/a.txt"}, own));
        wait (jobs.copy ({own + "/a.txt"}, own));
        wait (jobs.copy ({own + "/a (copy).txt"}, own));
        wait (jobs.copy ({own + "/Projects"}, own));
        check ("copy: into its own folder, the copy is \"a (copy).txt\", then \"a (copy 2).txt\" (a copy of a copy "
               + "counts on); a folder's whole name: \"Projects (copy)\"",
               joined (names (own)) == "Projects|Projects (copy)|a (copy 2).txt|a (copy 3).txt|a (copy).txt|a.txt"
               && read (own + "/Projects (copy)/plan.md") == "plan" && j1.said == "Copied a.txt as a (copy).txt.",
               joined (names (own)) + " " + words (j1));

        // a name taken elsewhere
        write (home + "/c/r1/photo.jpg", "new");
        write (home + "/c/r2/photo.jpg", "old");
        var jr = wait (jobs.copy ({home + "/c/r1/photo.jpg"}, home + "/c/r2"));
        var old = in_trash (home + "/c/r2/photo.jpg");
        check ("copy: a name that's taken elsewhere: the old file goes to the Trash first, and the words say so",
               read (home + "/c/r2/photo.jpg") == "new" && old != null && read (old.trashed) == "old"
               && jr.said == "Copied photo.jpg to r2. The old photo.jpg is in the Trash.", words (jr));
        var ju = wait (jobs.undo ());
        var copy_in_trash = in_trash (home + "/c/r2/photo.jpg");
        check ("undo a copy that replaced: the copy goes to the Trash, the old file comes back",
               read (home + "/c/r2/photo.jpg") == "old" && copy_in_trash != null && read (copy_in_trash.trashed) == "new"
               && ju.said == "Moved the copy to the Trash. What it replaced is back.", words (ju));
        var jd = wait (jobs.redo ());
        check ("redo it: the copy is back from the Trash, the old one in the Trash again, in the job's own words",
               read (home + "/c/r2/photo.jpg") == "new" && jd.said == jr.said && !jobs.can_redo && jobs.can_undo, words (jd));
        write (home + "/c/r3/pic.jpg", "new");
        write (home + "/c/r4/pic.jpg", "old");
        wait (jobs.copy ({home + "/c/r3/pic.jpg"}, home + "/c/r4"));
        FileUtils.unlink (home + "/c/r4/pic.jpg");
        ju = wait (jobs.undo ());
        check ("undo a copy that replaced and is gone since: only the old file's return is said",
               read (home + "/c/r4/pic.jpg") == "old" && ju.said == "What it replaced is back.", words (ju));
        check ("…and there's nothing to redo: it would only take the old file away again", !jobs.can_redo);
        // two, and only one of the copies is gone
        foreach (var n in new string[] {"a.txt", "b.txt"}) {
            write (home + "/c/r5/" + n, "new");
            write (home + "/c/r6/" + n, "old");
        }
        wait (jobs.copy ({home + "/c/r5/a.txt", home + "/c/r5/b.txt"}, home + "/c/r6"));
        FileUtils.unlink (home + "/c/r6/a.txt");
        wait (jobs.undo ());
        var both = read (home + "/c/r6/a.txt") + read (home + "/c/r6/b.txt");
        jd = wait (jobs.redo ());
        check ("…and with one of two gone, Redo leaves that one's old file where it is", both == "oldold"
               && read (home + "/c/r6/a.txt") == "old" && read (home + "/c/r6/b.txt") == "new", both + " " + words (jd));
        // the same through a link to another drive, where the Trash knows them by another path
        foreach (var n in new string[] {"a.txt", "b.txt"}) {
            write (home + "/c/r7/" + n, "new");
            write (drives[0] + "/r8/" + n, "old");
        }
        FileUtils.symlink (drives[0] + "/r8", home + "/c/r8");
        wait (jobs.copy ({home + "/c/r7/a.txt", home + "/c/r7/b.txt"}, home + "/c/r8"));
        FileUtils.unlink (home + "/c/r8/a.txt");
        wait (jobs.undo ());
        jd = wait (jobs.redo ());
        check ("…through a link to another drive too", read (home + "/c/r8/a.txt") == "old" && read (home + "/c/r8/b.txt") == "new",
               read (home + "/c/r8/a.txt") + read (home + "/c/r8/b.txt") + " " + words (jd));
        // the copy is gone from the Trash before Redo: the old file has nothing to make room for
        write (home + "/c/r9/a.txt", "new");
        write (home + "/c/r10/a.txt", "old");
        wait (jobs.copy ({home + "/c/r9/a.txt"}, home + "/c/r10"));
        wait (jobs.undo ());
        foreach (var t in Trash.list ())
            if (t.original == home + "/c/r10/a.txt")
                Trash.delete_forever (t);
        jd = wait (jobs.redo ());
        check ("Redo of a copy that's gone from the Trash leaves the old file, and says why", read (home + "/c/r10/a.txt") == "old"
               && jd.problem == "a.txt isn't in the Trash any more, so it can't come back.", read (home + "/c/r10/a.txt") + " " + words (jd));

        // two of one name in one job: the second takes the place of the first
        write (home + "/c/r11/a.txt", "first");
        write (home + "/c/r12/a.txt", "second");
        DirUtils.create_with_parents (home + "/c/r13", 0755);
        wait (jobs.move ({home + "/c/r11/a.txt", home + "/c/r12/a.txt"}, home + "/c/r13"));
        var one_name = read (home + "/c/r13/a.txt");
        wait (jobs.undo ());
        var apart = read (home + "/c/r11/a.txt") + read (home + "/c/r12/a.txt");
        jd = wait (jobs.redo ());
        check ("two files of one name, moved to one folder: Undo parts them, and Redo does the same again", one_name == "second"
               && apart == "firstsecond" && read (home + "/c/r13/a.txt") == "second" && jd.problem == null && !there (home + "/c/r11/a.txt"),
               one_name + " " + apart + " " + read (home + "/c/r13/a.txt") + " " + words (jd));
        // a move across drives, its Redo stopped: the old file is back, and Redo is still there for both
        write (home + "/c/r14/long.txt", "new");
        write (home + "/c/r15/long.txt", "old");
        Files.across_drives = true;
        wait (jobs.move ({home + "/c/r14/long.txt"}, home + "/c/r15"));
        wait (jobs.undo ());
        stop_at ("long.txt", 1);
        var js2 = stop_there (jobs.redo ());
        var halfway = read (home + "/c/r15/long.txt") + read (home + "/c/r14/long.txt");
        jd = wait (jobs.redo ());
        Files.across_drives = false;
        check ("Redo of a move that replaced, stopped: the old file is back in its place, and Redo does both later", js2.stopped
               && halfway == "oldnew" && read (home + "/c/r15/long.txt") == "new" && !there (home + "/c/r14/long.txt")
               && in_trash (home + "/c/r15/long.txt") != null, halfway + " " + words (js2) + " " + words (jd));
        // an Undo stopped at the old file: it goes with the one that took its place, so there's no half
        write (home + "/c/r18/half.txt", "new");
        write (home + "/c/r19/half.txt", "old");
        wait (jobs.copy ({home + "/c/r18/half.txt"}, home + "/c/r19"));
        stop_at ("half.txt", 1);
        stop_there (jobs.undo ());
        check ("an Undo that's stopped never leaves neither file there", read (home + "/c/r19/half.txt") == "old",
               joined (names (home + "/c/r19")));
        // the first of two with one name is gone: that's said once
        write (home + "/c/r20/a.txt", "first");
        write (home + "/c/r21/a.txt", "second");
        DirUtils.create_with_parents (home + "/c/r22", 0755);
        wait (jobs.move ({home + "/c/r20/a.txt", home + "/c/r21/a.txt"}, home + "/c/r22"));
        wait (jobs.undo ());
        FileUtils.unlink (home + "/c/r20/a.txt");
        jd = wait (jobs.redo ());
        check ("Redo of two with one name, the first gone: the second goes, and one problem is one", read (home + "/c/r22/a.txt") == "second"
               && jd.problem == "a.txt isn't there any more, so it can't go back.", words (jd));
        // a move whose file is gone since the Undo
        write (home + "/c/r16/a.txt", "new");
        write (home + "/c/r17/a.txt", "old");
        wait (jobs.move ({home + "/c/r16/a.txt"}, home + "/c/r17"));
        wait (jobs.undo ());
        FileUtils.unlink (home + "/c/r16/a.txt");
        jd = wait (jobs.redo ());
        check ("Redo of a move whose file is gone leaves the old one, and says why", read (home + "/c/r17/a.txt") == "old"
               && jd.problem == "a.txt isn't there any more, so it can't go back.", read (home + "/c/r17/a.txt") + " " + words (jd));

        // a folder onto a folder
        write (home + "/c/m1/Album/a.jpg", "a");
        write (home + "/c/m1/Album/b.jpg", "b new");
        write (home + "/c/m1/Album/sub/c.jpg", "c");
        write (home + "/c/m2/Album/b.jpg", "b old");
        write (home + "/c/m2/Album/d.jpg", "d");
        DirUtils.create_with_parents (home + "/c/m2/Album/sub", 0755);
        var jm = wait (jobs.copy ({home + "/c/m1/Album"}, home + "/c/m2"));
        var m2 = home + "/c/m2/Album";
        var b_old = in_trash (m2 + "/b.jpg");
        check ("copy: a folder onto a folder merges, by the same rule for each file in it",
               joined (names (m2)) == "a.jpg|b.jpg|d.jpg|sub" && read (m2 + "/b.jpg") == "b new" && read (m2 + "/sub/c.jpg") == "c"
               && b_old != null && read (b_old.trashed) == "b old"
               && jm.said == "Copied Album to m2. The old b.jpg is in the Trash.",
               joined (names (m2)) + " " + words (jm));

        // problems
        write (home + "/c/A/sub/x.txt", "x");
        var ji = wait (jobs.copy ({home + "/c/A"}, home + "/c/A/sub"));
        var jj = wait (jobs.move ({home + "/c/A"}, home + "/c/A"));
        check ("a folder never goes into itself, or a folder in it: copying or moving it there says so",
               ji.problem == "Couldn't copy A: a folder can't go inside itself. Pick a folder outside it." && ji.said == ""
               && joined (names (home + "/c/A/sub")) == "x.txt"
               && jj.problem == "Couldn't move A: a folder can't go inside itself. Pick a folder outside it." && there (home + "/c/A"),
               words (ji) + " / " + words (jj));
        var jg = wait (jobs.copy ({home + "/c/ghost.txt"}, dst));
        check ("copy: a file that's gone: the problem says so", jg.problem == "Couldn't copy ghost.txt: it isn't there any more.",
               words (jg));
        if (!root_may ("a file or a folder you have no permission for"))
            copying_refused (jobs, dst);

        var nowhere = wait (jobs.copy ({home + "/c/own/a.txt", home + "/c/own/Projects"}, home + "/c/nowhere"));
        check ("copy: a folder to copy into that isn't there any more is said once",
               nowhere.problem == "Couldn't copy a file and a folder: ~/c/nowhere isn't there any more. Pick another folder."
               && nowhere.said == "" && !there (home + "/c/nowhere"), words (nowhere));
        DirUtils.create_with_parents (home + "/c/dst2", 0755);
        var several = wait (jobs.copy ({home + "/c/own/a.txt", home + "/c/ghost.txt", home + "/c/own/Projects"},
                                       home + "/c/dst2"));
        check ("copy: a part that failed: what went is counted, and the problem follows",
               several.said == "Copied 2 of 3 items to dst2." && several.problem == "Couldn't copy ghost.txt: it isn't there any more."
               && several.text () == "Copied 2 of 3 items to dst2. Couldn't copy ghost.txt: it isn't there any more.",
               words (several));
    }

    /* Copying what you may not read, or where you may not write. */
    void copying_refused (Files.Jobs jobs, string dst) {
        write (home + "/c/secret.txt", "s");
        Posix.chmod (home + "/c/secret.txt", 0);
        var js = wait (jobs.copy ({home + "/c/secret.txt"}, dst));
        DirUtils.create_with_parents (home + "/c/ro", 0755);
        Posix.chmod (home + "/c/ro", 0555);
        var jw = wait (jobs.copy ({home + "/c/own/a.txt"}, home + "/c/ro"));
        Posix.chmod (home + "/c/ro", 0755);
        check ("copy's problems say what happened and what to do: a file you can't read, a folder you can't write to",
               js.problem == "Couldn't copy secret.txt: you don't have permission to read it. Ask for access, or leave it out."
               && jw.problem == "Couldn't copy a.txt: you don't have permission in ~/c/ro. Pick another folder, or ask for access."
               && !there (dst + "/secret.txt"),
               words (js) + " / " + words (jw));

        var own = new Files.Jobs ();   // a journal with nothing else in it
        var old = home + "/c/taken/secret.txt";
        write (old, "the old one");
        var inode = inode_of (old);
        var jo = wait (own.copy ({home + "/c/secret.txt"}, home + "/c/taken"));
        Posix.chmod (home + "/c/secret.txt", 0644);
        check ("copy: a file that can't be read, onto a name that's taken: the old file is back in its place, out of the Trash",
               read (old) == "the old one" && inode_of (old) == inode && in_trash (old) == null && jo.problem != null
               && jo.said == "" && !own.can_undo, read (old) + " " + words (jo));
    }

    /* A copy and a move across drives, stopped once the old file has gone to the Trash for them. */
    void stopped_replacing () throws Error {
        var s = home + "/sr";
        write (s + "/from/photo.jpg", "new");
        write (s + "/to/photo.jpg", "old");
        var old = s + "/to/photo.jpg";
        var inode = inode_of (old);
        var jobs = new Files.Jobs ();
        stop_at ("photo.jpg");
        var jc = stop_there (jobs.copy ({s + "/from/photo.jpg"}, s + "/to"));
        check ("a copy onto a name that's taken, stopped: the old file is back in its place, out of the Trash",
               jc.stopped && read (old) == "old" && inode_of (old) == inode && in_trash (old) == null && !jobs.can_undo,
               read (old) + " " + words (jc));
        Files.across_drives = true;
        stop_at ("photo.jpg", 1);   // the first is the move's own look, before the old one goes
        var jm = stop_there (jobs.move ({s + "/from/photo.jpg"}, s + "/to"));
        Files.across_drives = false;
        check ("a move across drives onto a name that's taken, stopped: the old file is back, and the new one never left",
               jm.stopped && read (old) == "old" && inode_of (old) == inode && in_trash (old) == null
               && read (s + "/from/photo.jpg") == "new" && !jobs.can_undo, read (old) + " " + words (jm));
    }

    // ── Moving ──

    void moving () throws Error {
        var jobs = new Files.Jobs ();
        write (home + "/Downloads/report.pdf", "pdf");
        DirUtils.create_with_parents (home + "/Documents", 0755);
        var inode = inode_of (home + "/Downloads/report.pdf");
        var j = wait (jobs.move ({home + "/Downloads/report.pdf"}, home + "/Documents"));
        check ("move: on one drive it's a rename (the same file, not a copy)",
               inode_of (home + "/Documents/report.pdf") == inode && !there (home + "/Downloads/report.pdf")
               && j.said == "Moved report.pdf to Documents.", words (j));
        var ja = wait (jobs.move ({home + "/Documents/report.pdf"}, home + "/Documents"));
        check ("move: into the folder it's in already: nothing happens, and the words say where it is",
               ja.said == "report.pdf is in Documents already." && ja.problem == null && there (home + "/Documents/report.pdf"),
               words (ja));

        DirUtils.create_with_parents (home + "/Backup", 0755);
        Files.across_drives = true;
        var trip = home + "/Downloads/Trip";
        write (trip + "/a.jpg", "a");
        set_time (trip + "/a.jpg", 1600000000, 42);
        FileUtils.symlink ("a.jpg", trip + "/link.jpg");
        write (trip + "/sub/b.jpg", "b");
        var a_inode = inode_of (trip + "/a.jpg");
        var jt = wait (jobs.move ({trip}, home + "/Backup"));
        Files.across_drives = false;
        var b = home + "/Backup/Trip";
        check ("move: across drives it's a copy, then the original goes: bytes, links and times kept",
               !there (trip) && read (b + "/a.jpg") == "a" && read (b + "/sub/b.jpg") == "b" && link_of (b + "/link.jpg") == "a.jpg"
               && mtime_ns (b + "/a.jpg") == (int64) 1600000000 * 1000000000 + 42 && inode_of (b + "/a.jpg") != a_inode
               && jt.said == "Moved Trip to Backup.", words (jt));

        // between two real filesystems, when /dev/shm is one of its own
        Posix.Stat shm, mine;
        var shm_ok = Posix.stat ("/dev/shm", out shm) == 0;
        var mine_ok = Posix.stat (tmp, out mine) == 0;
        var far = shm_ok && mine_ok && shm.st_dev != mine.st_dev ? DirUtils.mkdtemp ("/dev/shm/files-jobs-XXXXXX") : null;
        if (far == null) {
            stdout.puts ("# no /dev/shm of its own to write to: a move between two real filesystems isn't checked\n");
        } else {
            write (home + "/Downloads/far.txt", "far away");
            var there_job = wait (jobs.move ({home + "/Downloads/far.txt"}, far));
            var went = read (far + "/far.txt") == "far away" && !there (home + "/Downloads/far.txt");
            var back = wait (jobs.undo ());
            check ("move: between two real filesystems (/dev/shm) it's copied and removed, and Undo brings it back",
                   went && read (home + "/Downloads/far.txt") == "far away" && !there (far + "/far.txt")
                   && there_job.said == "Moved far.txt to %s.".printf (Path.get_basename (far)),
                   words (there_job) + " / " + words (back));
            remove_tree (far);
        }

        // a name taken, and Undo
        write (home + "/m1/notes.txt", "new");
        write (home + "/m2/notes.txt", "old");
        var jr = wait (jobs.move ({home + "/m1/notes.txt"}, home + "/m2"));
        check ("move: a name that's taken: the old one goes to the Trash first, and the words say so",
               read (home + "/m2/notes.txt") == "new" && !there (home + "/m1/notes.txt")
               && jr.said == "Moved notes.txt to m2. The old notes.txt is in the Trash.", words (jr));
        var ju = wait (jobs.undo ());
        check ("undo that move: it goes back, and the one it replaced comes back from the Trash",
               read (home + "/m1/notes.txt") == "new" && read (home + "/m2/notes.txt") == "old"
               && ju.said == "Moved notes.txt back to m1. What it replaced is back.", words (ju));

        // a folder onto a folder
        write (home + "/mm1/Album/a.jpg", "a");
        write (home + "/mm1/Album/sub/c.jpg", "c");
        write (home + "/mm2/Album/d.jpg", "d");
        Posix.chmod (home + "/mm1/Album", 0750);
        var jm = wait (jobs.move ({home + "/mm1/Album"}, home + "/mm2"));
        var merged = joined (names (home + "/mm2/Album"));
        var emptied = !there (home + "/mm1/Album");
        var jmu = wait (jobs.undo ());
        check ("move: a folder onto a folder merges, and the folder it emptied goes; Undo puts it back as it was",
               merged == "a.jpg|d.jpg|sub" && emptied && jm.said == "Moved Album to mm2."
               && joined (names (home + "/mm1/Album")) == "a.jpg|sub" && read (home + "/mm1/Album/sub/c.jpg") == "c"
               && mode_of (home + "/mm1/Album") == 0750 && joined (names (home + "/mm2/Album")) == "d.jpg",
               merged + " " + words (jm) + " / " + words (jmu) + " " + joined (names (home + "/mm1/Album")));

        if (!root_may ("a move of what you have no permission for"))
            moving_refused (jobs);
    }

    void moving_refused (Files.Jobs jobs) {
        // a folder it can't leave
        write (home + "/locked/photo.jpg", "p");
        Posix.chmod (home + "/locked", 0555);
        Files.across_drives = true;
        var jl = wait (jobs.move ({home + "/locked/photo.jpg"}, home + "/Backup"));
        Files.across_drives = false;
        var jl2 = wait (jobs.move ({home + "/locked/photo.jpg"}, home + "/Backup"));
        Posix.chmod (home + "/locked", 0755);
        var want = "Couldn't move photo.jpg: you don't have permission in ~/locked. Copy it instead, or ask for access.";
        check ("move: from a folder you can't change, it says where and what to do, and copies nothing (across drives "
               + "or not)",
               jl.problem == want && jl2.problem == want && !there (home + "/Backup/photo.jpg") && there (home + "/locked/photo.jpg"),
               words (jl) + " / " + words (jl2));

        // a drive mounted in the folder (sshfs)
        write (home + "/with/deep/drive/photo", "photo");
        write (home + "/with/a.txt", "a");
        DirUtils.create_with_parents (home + "/Backup", 0755);
        var seams = Trash.mount_points;
        Trash.mount_points = () => {
            return {"/", home + "/with/deep/drive"};
        };
        Files.across_drives = true;
        var jd = wait (jobs.move ({home + "/with"}, home + "/Backup"));
        Files.across_drives = false;
        Trash.mount_points = seams;
        check ("move across drives: a folder with a drive mounted in it stays whole, nothing is copied, and it says why",
               (jd.problem ?? "").has_prefix ("Couldn't move with: a drive is mounted inside it, at ")
               && jd.problem.has_suffix ("deep/drive. Unmount it, then try again.") && !there (home + "/Backup/with")
               && read (home + "/with/a.txt") == "a" && read (home + "/with/deep/drive/photo") == "photo", words (jd));

        // one file in the folder can't be read
        var trip = home + "/half/Trip";
        DirUtils.create_with_parents (home + "/half/to", 0755);
        write (trip + "/a.txt", "a");
        write (trip + "/sub/secret.txt", "s");
        write (trip + "/z.txt", "z");
        Posix.chmod (trip + "/sub/secret.txt", 0);
        Files.across_drives = true;
        var jh = wait (jobs.move ({trip}, home + "/half/to"));
        Files.across_drives = false;
        Posix.chmod (trip + "/sub/secret.txt", 0644);
        check ("move across drives: one file in a folder can't be read: all of the folder stays, and no half-made copy",
               read (trip + "/a.txt") == "a" && read (trip + "/sub/secret.txt") == "s" && read (trip + "/z.txt") == "z"
               && !there (home + "/half/to/Trip") && jh.said == ""
               && jh.problem == "Couldn't move Trip: secret.txt in it couldn't be read (permission denied), so all of it stayed where it was. Fix that, then try again.",
               joined (names (trip)) + " " + joined (names (home + "/half/to")) + " " + words (jh));
    }

    // ── The Trash, delete forever, rename, new folder ──

    void small_jobs () throws Error {
        var jobs = new Files.Jobs ();
        var t = home + "/t";
        foreach (var n in new string[] {"one.txt", "two.txt", "three.txt"})
            write (t + "/" + n, n);
        var jt = wait (jobs.trash ({t + "/one.txt", t + "/two.txt", t + "/three.txt"}));
        var gone = names (t).length == 0;
        var ju = wait (jobs.undo ());
        var back = joined (names (t)) == "one.txt|three.txt|two.txt";
        var jr = wait (jobs.redo ());
        check ("trash: what it's given goes to the Trash; Undo puts it all back, Redo takes it again; the words count",
               gone && back && names (t).length == 0 && jt.said == "Moved 3 files to the Trash."
               && ju.said == "Put 3 files back from the Trash." && jr.said == "Moved 3 files to the Trash.",
               words (jt) + " / " + words (ju) + " / " + words (jr));

        write (t + "/x.txt", "x");
        write (t + "/y.txt", "y");
        var tx = Trash.move (t + "/x.txt");
        var ty = Trash.move (t + "/y.txt");
        jobs = new Files.Jobs ();   // a journal with nothing in it
        var jd = wait (jobs.delete_forever ({tx, ty}));
        write (t + "/z.txt", "z");
        var tz = Trash.move (t + "/z.txt");
        var jd1 = wait (jobs.delete_forever ({tz}));
        check ("delete forever: what's in the Trash is gone for good, in words; nothing goes in the journal",
               !there (tx.trashed) && !there (tx.info) && !there (ty.trashed) && !there (tz.trashed)
               && jd.said == "Deleted 2 files forever." && jd1.said == "Deleted z.txt forever." && !jobs.can_undo,
               words (jd) + " / " + words (jd1));

        var r = home + "/r";
        write (r + "/a.txt", "a");
        var jn = wait (jobs.rename (r + "/a.txt", "b.txt"));
        var renamed = read (r + "/b.txt") == "a" && !there (r + "/a.txt");
        var jnu = wait (jobs.undo ());
        var undone = read (r + "/a.txt") == "a" && !there (r + "/b.txt");
        wait (jobs.redo ());
        check ("rename: renamed in its folder; Undo renames it back, Redo again",
               renamed && undone && read (r + "/b.txt") == "a" && jn.said == "Renamed a.txt to b.txt."
               && jnu.said == "Renamed b.txt back to a.txt." && jn.made.length == 1 && jn.made[0] == r + "/b.txt",
               words (jn) + " / " + words (jnu));
        write (r + "/c.txt", "c");
        var p1 = wait (jobs.rename (r + "/b.txt", "c.txt")).problem;
        var p2 = wait (jobs.rename (r + "/b.txt", "x/y")).problem;
        var p3 = wait (jobs.rename (r + "/b.txt", "..")).problem;
        var p4 = wait (jobs.rename (r + "/b.txt", string.nfill (300, 'x'))).problem;
        var p5 = wait (jobs.rename (r + "/b.txt", "  ")).problem;
        check ("rename: a taken name, a /, . or .., a name too long or an empty one is refused, in words",
               p1 == "Couldn't rename b.txt: there's already a file called c.txt here. Pick another name."
               && p2 == "Couldn't rename b.txt: a name can't have a / in it. Take it out, or use another character."
               && p3 == "Couldn't rename b.txt: . and .. are names every folder keeps for itself. Pick another."
               && p4 == "Couldn't rename b.txt: the name is too long. Use a shorter one."
               && p5 == "Couldn't rename b.txt: a name can't be empty. Type one."
               && read (r + "/b.txt") == "a" && read (r + "/c.txt") == "c",
               "%s | %s | %s | %s | %s".printf (p1, p2, p3, p4, p5));

        jobs = new Files.Jobs ();
        var nf = home + "/nf";
        DirUtils.create_with_parents (nf, 0755);
        var jf = wait (jobs.new_folder (nf, "Projects"));
        var made = FileUtils.test (nf + "/Projects", FileTest.IS_DIR);
        var jfu = wait (jobs.undo ());
        var removed = !there (nf + "/Projects");
        var can_redo = jobs.can_redo;
        wait (jobs.redo ());
        var remade = FileUtils.test (nf + "/Projects", FileTest.IS_DIR);
        write (nf + "/Projects/plan.md", "plan");
        var jfu2 = wait (jobs.undo ());
        check ("new folder: made; Undo removes it while it's empty, and says so when it isn't",
               made && removed && can_redo && remade && jf.said == "Made the folder Projects."
               && jfu.said == "Removed the folder Projects." && there (nf + "/Projects/plan.md")
               && jfu2.problem == "Projects has files in it now, so it stays." && !jobs.can_undo,
               words (jf) + " / " + words (jfu) + " / " + words (jfu2));
        var jt2 = wait (jobs.new_folder (nf, "Projects"));
        check ("new folder: a name that's taken is refused, in words",
               jt2.problem == "Couldn't make the folder Projects: there's already a folder called Projects here. Pick another name.",
               words (jt2));

        wait (jobs.rename (r + "/c.txt", "d.txt"));
        wait (jobs.undo ());
        var redo_before = jobs.can_redo;
        var told_at_once = false;
        ulong told = jobs.changed.connect (() => told_at_once = !jobs.can_redo);
        var j_other = jobs.new_folder (nf, "Other");
        jobs.disconnect (told);
        check ("a new job empties the redo list, and says so before it's done", redo_before && !jobs.can_redo && told_at_once);
        wait (j_other);
    }

    // ── Progress, a live screen, and stopping ──

    void progress () throws Error {
        var jobs = new Files.Jobs ();
        DirUtils.create_with_parents (home + "/p/dst", 0755);
        var src = home + "/p/Fifty";
        var chunk = string.nfill (65536, 'p');
        for (var i = 0; i < 50; i++)
            write ("%s/f%02d.bin".printf (src, i), chunk);
        int[] files_seen = {};
        int64[] bytes_seen = {};
        var named = false;
        var doing_ok = false;
        var ticks = 0;
        var tick = Timeout.add (10, () => {
            ticks++;
            return true;
        });
        pace_us = 3000;
        var job = jobs.copy ({src}, home + "/p/dst");
        job.progress.connect (() => {
            files_seen += job.files_done;
            bytes_seen += job.bytes_done;
            if (job.current != "")
                named = true;
            if (/^Copying \S.* · \d+ of 50$/.match (job.doing ()))
                doing_ok = true;
        });
        wait (job);
        pace_us = 0;
        GLib.Source.remove (tick);
        var rising = true;
        for (var i = 1; i < files_seen.length; i++)
            if (files_seen[i] < files_seen[i - 1] || bytes_seen[i] < bytes_seen[i - 1])
                rising = false;
        check ("a copy says where it is as it goes: files and bytes rise to the totals, with the name it's on",
               files_seen.length >= 3 && rising && named && doing_ok && job.files_done == 50 && job.files_total == 50
               && job.bytes_done == 50 * 65536 && job.bytes_total == 50 * 65536 && job.fraction == 1,
               "%d reports, rising %s, named %s, doing %s, %d/%d files, %lld/%lld bytes".printf (
                   files_seen.length, rising.to_string (), named.to_string (), doing_ok.to_string (), job.files_done,
                   job.files_total, job.bytes_done, job.bytes_total));
        check ("the screen stays live through a copy: the main loop turns while it runs", ticks >= 5, "%d ticks".printf (ticks));

        // files with nothing in them have no bytes to tell of: each still counts
        for (var i = 0; i < 40; i++)
            write ("%s/p/Empty/e%02d".printf (home, i), "");
        pace_us = 10000;
        var on_the_way = false;
        var je = jobs.copy ({home + "/p/Empty"}, home + "/p/dst");
        je.progress.connect (() => {
            if (je.files_done > 0 && je.files_done < 40 && je.current.has_prefix ("e"))
                on_the_way = true;
        });
        wait (je);
        pace_us = 0;
        check ("…also through files with nothing in them", on_the_way && je.files_done == 40, "%d".printf (je.files_done));
        // slow ones: 0.15 s each, longer than it waits between two reports
        write (home + "/p/Slow/s1", "");
        write (home + "/p/Slow/s2", "");
        pace_us = 150000;
        var at_once = false;
        var jw = jobs.copy ({home + "/p/Slow"}, home + "/p/dst");
        jw.progress.connect (() => {
            if (jw.files_done == 0 && jw.current.has_prefix ("s"))
                at_once = true;
        });
        wait (jw);
        pace_us = 0;
        check ("…and it names a slow one before that's done", at_once && jw.files_done == 2, "%d".printf (jw.files_done));

        // stopped in the middle of many files
        var many = home + "/p/Many";
        for (var i = 0; i < 200; i++)
            write ("%s/m%03d.txt".printf (many, i), "file %d\n".printf (i));
        pace_us = 4000;
        var js = jobs.copy ({many}, home + "/p/dst");
        js.progress.connect (() => {
            if (js.files_done >= 20)
                js.stop ();
        });
        wait (js);
        pace_us = 0;
        var copied = names (home + "/p/dst/Many");
        var whole = true;
        foreach (var n in copied)
            if (read (home + "/p/dst/Many/" + n) != read (many + "/" + n))
                whole = false;
        check ("Esc stops a copy where it is: what's copied stays, whole, and the words say how far it got",
               js.stopped && copied.length >= 20 && copied.length < 200 && whole
               && js.said == "Stopped copying: %d of 200 copied.".printf (copied.length) && js.problem == null,
               "%d copied, %s".printf (copied.length, words (js)));
        var jsu = wait (jobs.undo ());
        check ("…and Undo moves what it copied to the Trash",
               jsu != null && !there (home + "/p/dst/Many") && jsu.said == "Moved the copy to the Trash." && names (many).length == 200,
               words (jsu));
        var jsr = wait (jobs.redo ());
        check ("…and Redo puts it back, and doesn't say it was stopped", names (home + "/p/dst/Many").length == copied.length
               && jsr.said == "Put what was copied back from the Trash." && !jsr.stopped, words (jsr));
        wait (jobs.undo ());

        // a copy and a move onto a drive that's unmounted before their Undo
        var drives = home + "/drives/";   // kept: DRIVES only points at it
        Files.DRIVES = drives;
        var stick = home + "/drives/me/STICK";
        DirUtils.create_with_parents (stick, 0755);
        write (home + "/p/away.txt", "away");
        write (home + "/p/moved.txt", "moved");
        wait (jobs.copy ({home + "/p/away.txt"}, stick));
        wait (jobs.move ({home + "/p/moved.txt"}, stick));
        FileUtils.rename (stick, home + "/unmounted");
        var early = wait (jobs.undo ());
        FileUtils.rename (home + "/unmounted", stick);
        var again = wait (jobs.undo ());
        check ("an Undo while its drive is away says so, and works once the drive is back", early.problem != null
               && "STICK isn't connected. Connect it, then try again." in early.problem && there (home + "/p/moved.txt")
               && !there (stick + "/moved.txt"), words (early) + words (again));
        FileUtils.rename (stick, home + "/unmounted");
        early = wait (jobs.undo ());
        FileUtils.rename (home + "/unmounted", stick);
        wait (jobs.undo ());
        check ("…and the copy's Undo too", early.problem != null && "STICK isn't connected." in early.problem
               && !there (stick + "/away.txt"), words (early));
        // …and two of one name from it, moved to one folder: the Redo waits as a whole
        write (stick + "/A/same.txt", "first");
        write (stick + "/B/same.txt", "second");
        DirUtils.create_with_parents (home + "/p/two", 0755);
        wait (jobs.move ({stick + "/A/same.txt", stick + "/B/same.txt"}, home + "/p/two"));
        wait (jobs.undo ());
        FileUtils.rename (stick, home + "/unmounted");
        early = wait (jobs.redo ());
        FileUtils.rename (home + "/unmounted", stick);
        var later = wait (jobs.redo ());
        check ("…and the Redo of two of one name, both later", (early.problem ?? "").has_prefix ("STICK isn't connected.")
               && read (home + "/p/two/same.txt") == "second" && later.problem == null, words (early) + words (later));
        // …a folder made on it, and a file that came from it: the place it goes back to is what's away
        write (stick + "/from.txt", "from");
        wait (jobs.move ({stick + "/from.txt"}, home + "/p"));
        FileUtils.rename (stick, home + "/unmounted");
        early = wait (jobs.undo ());
        FileUtils.rename (home + "/unmounted", stick);
        wait (jobs.undo ());
        check ("…and the Undo of a move off the drive", early.problem == "STICK isn't connected. Connect it, then try again."
               && there (stick + "/from.txt") && !there (home + "/p/from.txt"), words (early));
        wait (jobs.new_folder (stick, "Made"));
        FileUtils.rename (stick, home + "/unmounted");
        early = wait (jobs.undo ());
        FileUtils.rename (home + "/unmounted", stick);
        var kept = there (stick + "/Made");
        wait (jobs.undo ());
        check ("…and of a folder made on it", early.problem == "STICK isn't connected. Connect it, then try again." && kept
               && !there (stick + "/Made"), words (early));
        Files.DRIVES = "/run/media/";

        // …and of many that were marked, with the Undo stopped too
        string[] each = {};
        for (var i = 0; i < 60; i++)
            each += "%s/m%03d.txt".printf (many, i);
        DirUtils.create_with_parents (home + "/p/half", 0755);
        pace_us = 15000;   // slow enough to be stopped halfway, on a busy computer too
        var part = jobs.copy (each, home + "/p/half");
        part.progress.connect (() => {
            if (part.files_done >= 20)
                part.stop ();
        });
        wait (part);
        pace_us = 60000;   // it has only twenty to do
        var part_undo = jobs.undo ();
        part_undo.progress.connect (() => {
            if (part_undo.files_done >= 5)
                part_undo.stop ();
        });
        wait (part_undo);
        pace_us = 0;
        var left = names (home + "/p/half").length;
        var part_redo = wait (jobs.redo ());
        check ("a stopped copy whose Undo was stopped too: Redo still says that it put back what was copied", part.stopped && part_undo.stopped
               && left > 0 && names (home + "/p/half").length > left && part_redo.said == "Put what was copied back from the Trash.",
               "%d left, %s | %s | %s".printf (left, words (part), words (part_undo), words (part_redo)));

        // stopped in the middle of one big file
        var big = home + "/p/big.img";
        var fd = Posix.open (big, Posix.O_CREAT | Posix.O_WRONLY, 0644);
        int64 size = 512 << 20;
        Posix.ftruncate (fd, (Posix.off_t) size);
        var piece = new uint8[4 << 20];
        Memory.set (piece, 'b', piece.length);
        for (var k = 0; k < 8; k++)
            Posix.pwrite (fd, piece, piece.length, (Posix.off_t) k * (64 << 20));
        Posix.close (fd);
        piece = null;
        pace_us = 60000;
        var jb = jobs.copy ({big}, home + "/p/dst");
        jb.progress.connect (() => {
            if (jb.bytes_done > 0 && jb.bytes_done < size)
                jb.stop ();
        });
        wait (jb);
        pace_us = 0;
        check ("stopping in the middle of a big file leaves no half-made copy",
               jb.stopped && !there (home + "/p/dst/big.img") && jb.said == "Stopped copying: 0 of 1 copied.", words (jb));

        // a move across drives, stopped
        Files.across_drives = true;
        var far = home + "/p/Far";
        for (var i = 0; i < 100; i++)
            write ("%s/x%03d.txt".printf (far, i), "far %d\n".printf (i));
        pace_us = 4000;
        var jm = jobs.move ({far}, home + "/p/dst");
        jm.progress.connect (() => {
            if (jm.bytes_done > 0)
                jm.stop ();
        });
        wait (jm);
        pace_us = 0;
        Files.across_drives = false;
        check ("stopping a move across drives leaves the original whole, and no half-made copy",
               jm.stopped && names (far).length == 100 && !there (home + "/p/dst/Far") && jm.said == "Stopped moving: 0 of 1 moved.",
               "%d left, %s".printf (names (far).length, words (jm)));
        FileUtils.unlink (big);
    }

    /* Undo of a move whose folder is gone, and a move's bytes for the meter. */
    void moved_away () throws Error {
        var jobs = new Files.Jobs ();
        var m = home + "/ma";
        write (m + "/a/b/c.txt", "c");
        DirUtils.create_with_parents (m + "/to", 0755);
        var j = wait (jobs.move ({m + "/a/b/c.txt"}, m + "/to"));
        check ("move: on one drive there are no bytes to wait for", j.bytes_total == 0 && j.bytes_done == 0,
               "%lld of %lld bytes".printf (j.bytes_done, j.bytes_total));
        DirUtils.remove (m + "/a/b");
        DirUtils.remove (m + "/a");
        var u = wait (jobs.undo ());
        check ("undo a move whose folder is gone: the folders it was in are made again", read (m + "/a/b/c.txt") == "c"
               && !there (m + "/to/c.txt") && u.problem == null, words (u));
    }

    /* The files under folders, by what's in them, A to Z. */
    void contents (string folder, GenericArray<string> found) {
        foreach (var n in names (folder)) {
            var p = folder + "/" + n;
            if (FileUtils.test (p, FileTest.IS_DIR))
                contents (p, found);
            else
                found.add (read (p));
        }
    }

    /* Keys pressed faster than a job ends: nothing is lost, and Undo means the last thing done. */
    void two_at_once () throws Error {
        var jobs = new Files.Jobs ();
        var w = home + "/two";
        var whole = 0;
        var tried = "";
        foreach (var gap in new int[] {15, 45, 90, 140}) {   // ms after the first: the second move of the same folder
            var from = w + "/%d/from/Album".printf (gap), to = w + "/%d/to".printf (gap), bin = data + "/Trash/files";
            for (var i = 0; i < 12; i++)
                write (from + "/f%02d".printf (i), "%d-%02d".printf (gap, i));
            DirUtils.create_with_parents (to, 0755);
            Files.across_drives = true;
            pace_us = 8000;
            var one = jobs.move ({from}, to);
            for (var end = get_monotonic_time () + gap * 1000; get_monotonic_time () < end; )
                if (!MainContext.default ().iteration (false))
                    Thread.usleep (500);
            pace_us = 2000;   // and faster than it
            var two = jobs.move ({from}, to);
            wait (one);
            wait (two);
            pace_us = 0;
            Files.across_drives = false;
            var found = new GenericArray<string> ();
            contents (w + "/%d".printf (gap), found);
            contents (bin, found);
            var missing = 0;
            for (var i = 0; i < 12; i++)
                if (!found.find_with_equal_func ("%d-%02d".printf (gap, i), str_equal))
                    missing++;
            if (missing == 0)
                whole++;
            tried += "%d ms: %d missing · ".printf (gap, missing);
        }
        check ("move: the same folder moved twice at once, to another drive, loses nothing", whole == 4, tried);

        for (var i = 0; i < 4; i++)
            write (w + "/half/Album/%d.txt".printf (i), "half");
        DirUtils.create_with_parents (w + "/half/to", 0755);
        at_w = w + "/half/to/Album";
        AtomicInt.set (ref on_now_set, 0);
        meanwhile = () => {   // you put a file in it while it's being copied, change one for another, and add to one
            var there_now = names (at_w);
            var first = there_now[0];
            FileStream.open (at_w + "/" + there_now[1], "a").puts (" and yours");
            write (at_w + "/yours.txt", "yours");
            FileUtils.unlink (at_w + "/" + first);
            write (at_w + "/" + first, "yours too");
            while (AtomicInt.get (ref on_now_set) == 0)
                Thread.usleep (500);
            on_now.stop ();
        };
        meanwhile_skip = 0;
        try {
            var d = Dir.open (w + "/half/Album");   // the order it copies them in: the last one
            string? n;
            while ((n = d.read_name ()) != null)
                meanwhile_at = n;
        } catch (FileError e) {
        }
        Files.across_drives = true;
        var half = stop_there (jobs.move ({w + "/half/Album"}, w + "/half/to"));
        Files.across_drives = false;
        var kept = names (at_w);
        check ("a move that's stopped takes back its own copies only: what you put there stays",
               half.stopped && names (w + "/half/Album").length == 4 && kept.length == 3 && read (at_w + "/yours.txt") == "yours"
               && read (at_w + "/" + kept[0]) == "yours too" && read (at_w + "/" + kept[1]) == "half and yours", joined (kept) + " " + words (half));

        write (w + "/in/a.txt", "a");
        write (w + "/in/b.txt", "b");
        wait (jobs.rename (w + "/in/a.txt", "a1.txt"));
        pace_us = 60000;
        var copy = jobs.copy ({w + "/in/b.txt"}, w + "/in");
        var u = jobs.undo ();
        wait (copy);
        wait (u);
        pace_us = 0;
        check ("Undo right after a job begins undoes that job, not the one before it",
               u != null && joined (names (w + "/in")) == "a1.txt|b.txt" && u.said == "Moved the copy to the Trash.",
               joined (names (w + "/in")) + " " + words (u));

        // a job that takes longer than a second: Undo stops it, and takes back what it did
        for (var i = 0; i < 40; i++)
            write (w + "/long/%02d".printf (i), "long");
        DirUtils.create_with_parents (w + "/long to", 0755);
        wait (jobs.rename (w + "/in/a1.txt", "a2.txt"));
        pace_us = 50000;
        string[] many = {};
        for (var i = 0; i < 40; i++)
            many += w + "/long/%02d".printf (i);
        var longer = jobs.copy (many, w + "/long to");
        var ul = jobs.undo ();
        wait (longer);
        pace_us = 0;
        wait (ul);
        check ("…also when it takes long: it's stopped, and what it did is undone", longer.stopped && longer.did_something
               && names (w + "/long to").length == 0 && there (w + "/in/a2.txt") && ul.did_something, words (longer) + " / " + words (ul));

        // …and when it left nothing: that was the one meant, and the rename before it stays
        var fd = Posix.open (w + "/one.img", Posix.O_WRONLY | Posix.O_CREAT, 0644);
        var piece = new uint8[64 << 10];
        for (var k = 0; k < 40; k++)
            Posix.pwrite (fd, piece, piece.length, (Posix.off_t) k * (64 << 20));
        Posix.close (fd);
        pace_us = 60000;
        var one = jobs.copy ({w + "/one.img"}, w + "/long to");
        var uo = jobs.undo ();
        wait (one);
        pace_us = 0;
        wait (uo);
        FileUtils.unlink (w + "/one.img");
        check ("Undo of a job that left nothing doesn't undo the one before it", one.stopped && !one.did_something
               && there (w + "/in/a2.txt") && uo.said == one.said && uo.said != "", words (one) + " / " + words (uo));

        // a long copy, and a file to the Trash just after it: Undo means the file
        write (w + "/in/c.txt", "c");
        pace_us = 50000;
        var under = jobs.copy (many, w + "/long to");
        var away = jobs.trash ({w + "/in/c.txt"});
        wait (away);
        var ua = jobs.undo ();
        wait (ua);
        var goes_on = under.running && !under.stopped;
        // …and a Redo that finds nothing says so, and waits for no copy
        var nothing_again = jobs.copy ({w + "/in/a2.txt"}, w + "/long to");
        var again = jobs.redo ();
        var at_once = again == null || (again.begun && wait (again).said == "Nothing to redo.");
        pace_us = 0;
        wait (under);
        wait (nothing_again);
        check ("Undo takes back what was asked for last, and a long job started before it goes on", away.did_something
               && goes_on && !under.stopped && there (w + "/in/c.txt"), words (under) + " / " + words (ua));
        check ("Redo doesn't wait for a job that has just begun", at_once, words (again));
        FileUtils.unlink (w + "/in/c.txt");
        wait (jobs.undo ());
        wait (jobs.undo ());

        // two undos, the first a long one; a rename meanwhile is newer than both
        wait (jobs.rename (w + "/in/a2.txt", "a1.txt"));
        wait (jobs.copy (many, w + "/long to"));
        pace_us = 40000;
        var l1 = jobs.undo ();
        var l2 = jobs.undo ();
        var began = l1.begun && !l2.begun;
        var until_ = get_monotonic_time () + 1100000;
        while (get_monotonic_time () < until_)
            if (!MainContext.default ().iteration (false))
                Thread.usleep (500);
        var newer = wait (jobs.rename (w + "/in/b.txt", "newer.txt"));
        var still = l1.running;
        pace_us = 0;
        wait (l1);
        wait (l2);
        check ("a waiting Undo undoes what it was asked for, not what came after it", began && still && newer.did_something
               && there (w + "/in/newer.txt") && there (w + "/in/a2.txt"), joined (names (w + "/in")) + " " + words (l2));
        wait (jobs.undo ());
        wait (jobs.rename (w + "/in/a2.txt", "a1.txt"));

        // Esc on an Undo that waits: it ends at once, and the one before it goes on
        wait (jobs.copy (many[0:10], w + "/long to"));
        pace_us = 40000;
        var s1 = jobs.undo ();
        var s2 = jobs.undo ();
        s2.stop ();
        var gone_now = !s2.running && s2.stopped && s2.said == "Stopped." && s1.running && jobs.running.length == 1;
        pace_us = 0;
        wait (s1);
        check ("an Undo that's stopped while it waits ends at once, and undoes nothing", gone_now && s1.did_something && there (w + "/in/a1.txt"),
               words (s2) + " / " + words (s1));

        var made = wait (jobs.new_folder (w, "n"));
        wait (jobs.copy ({w + "/in/a1.txt", w + "/in/b.txt"}, w + "/n"));
        pace_us = 60000;
        var u1 = jobs.undo ();
        var u2 = jobs.undo ();
        var free = jobs.taking (Files.JobKind.MOVE, {w + "/in/a1.txt"}) == null;
        wait (u1);
        wait (u2);
        pace_us = 0;
        check ("Undo twice at once goes back two steps, one after the other",
               made != null && u2 != null && u2.problem == null && !there (w + "/n") && free, words (u1) + " / " + words (u2));
        var fresh = new Files.Jobs ();
        pace_us = 60000;
        var nothing = fresh.copy ({w + "/in/gone.txt"}, w + "/in");
        var un = fresh.undo ();
        wait (nothing);
        wait (un);
        pace_us = 0;
        check ("…and says so when what it waited for did nothing", un != null && un.text () == "Nothing to undo."
               && !un.did_something && !fresh.can_undo && fresh.undo () == null, words (un));

        wait (jobs.new_folder (w, "older"));   // a step from before, which isn't what this Undo is for
        pace_us = 60000;
        nothing = jobs.copy ({w + "/in/gone.txt"}, w + "/in");
        un = jobs.undo ();
        wait (nothing);
        wait (un);
        pace_us = 0;
        check ("…with an older step there: that one stays, and what the last one said does too", un != null
               && !un.did_something && there (w + "/older") && un.text () == nothing.said && nothing.problem != null, words (un) + " / " + words (nothing));

        DirUtils.create_with_parents (w + "/big/in", 0755);
        write (w + "/big/in/x", "x");
        pace_us = 60000;
        Files.across_drives = true;
        var mv = jobs.move ({w + "/big"}, w + "/in");
        string[] same = {w + "/big"}, inside = {w + "/big/in/x"}, above = {w}, other = {w + "/bigger"};
        var held = jobs.taking (Files.JobKind.MOVE, same) == mv && jobs.taking (Files.JobKind.TRASH, inside) == mv
                   && jobs.taking (Files.JobKind.RENAME, above) == mv && jobs.taking (Files.JobKind.MOVE, other) == null;
        wait (mv);
        Files.across_drives = false;
        var cp = jobs.copy ({w + "/in/b.txt"}, w);
        var copying = jobs.taking (Files.JobKind.COPY, {w + "/in/b.txt"}, w) == cp
                      && jobs.taking (Files.JobKind.COPY, {w + "/in/b.txt"}, w + "/in") == null
                      && jobs.taking (Files.JobKind.MOVE, {w + "/in/b.txt"}, w) == null;
        wait (cp);
        pace_us = 0;
        check ("a file that's being moved is taken, with what's in it and what it's in; one that's copied, for that copy alone",
               held && copying && jobs.taking (Files.JobKind.MOVE, same) == null, @"$held $copying");
    }

    /* Files that change between the look at them and the copy, and folders put back whole. */
    void as_it_is () throws Error {
        var jobs = new Files.Jobs ();
        at_w = home + "/by-then";
        var w = at_w;
        DirUtils.create_with_parents (w + "/to", 0755);
        write (w + "/log", string.nfill (5000, 'l'));
        meanwhile = () => write (at_w + "/log", "");
        meanwhile_skip = 0;
        meanwhile_at = "log";
        wait (jobs.copy ({w + "/log"}, w + "/to"));
        write (w + "/doc", "short");
        meanwhile = () => write (at_w + "/doc", "a longer text, saved just now");
        meanwhile_at = "doc";
        wait (jobs.copy ({w + "/doc"}, w + "/to"));
        Posix.Stat st;
        Posix.lstat (w + "/to/log", out st);
        check ("copy: a file cut short or written just before it's copied is copied as it is then",
               there (w + "/to/log") && st.st_size == 0 && read (w + "/to/doc") == "a longer text, saved just now",
               "%ld %s".printf ((long) st.st_size, read (w + "/to/doc")));

        // out of the Trash, back, and out again while the name is taken
        write (w + "/x", "mine");
        wait (jobs.trash ({w + "/x"}));
        var item = in_trash (w + "/x");
        wait (jobs.move ({item.trashed}, w + "/to"));
        wait (jobs.undo ());
        write (w + "/to/x", "another");
        wait (jobs.redo ());
        check ("Redo of a move out of the Trash that can't be leaves it there, listed",
               in_trash (w + "/x") != null && read (w + "/to/x") == "another", joined (names (data + "/Trash/info")));

        // two of one name out of the Trash, where the second is x.2.txt, and one of them can't go
        foreach (var from in new string[] {"one", "two"}) {
            write (w + "/" + from + "/same.txt", from);
            wait (jobs.trash ({w + "/" + from + "/same.txt"}));
        }
        var second = in_trash (w + "/two/same.txt");
        var gone_by_then = wait (jobs.move ({second.trashed, w + "/isn't there"}, w + "/to"));
        FileUtils.rename (data + "/Trash/info", data + "/Trash/info-gone");   // another program emptied it
        var back = wait (jobs.undo ());
        check ("what comes out of the Trash is said by its own name, and goes back in when Trash/info is gone",
               !second.trashed.has_suffix ("/same.txt") && gone_by_then.problem != null && back != null && back.problem == null
               && back.said.contains ("same.txt") && !(".2" in back.said) && in_trash (w + "/two/same.txt") != null,
               words (gone_by_then) + " | " + (back != null ? words (back) : "nothing to undo"));
        foreach (var n in names (data + "/Trash/info"))
            FileUtils.rename (data + "/Trash/info/" + n, data + "/Trash/info-gone/" + n);
        DirUtils.remove (data + "/Trash/info");
        FileUtils.rename (data + "/Trash/info-gone", data + "/Trash/info");

        // stopped after it replaced one
        foreach (var n in new string[] {"1.txt", "2.txt"}) {
            write (w + "/new/" + n, "new");
            write (w + "/old/" + n, "old");
        }
        stop_at ("2.txt");
        var js = stop_there (jobs.copy ({w + "/new/1.txt", w + "/new/2.txt"}, w + "/old"));
        check ("a stopped copy says which old file is in the Trash",
               js.said == "Stopped copying: 1 of 2 copied. The old 1.txt is in the Trash.", words (js));

        // a merged folder goes back with its own time and permissions
        write (w + "/m/Album/a", "a");
        write (w + "/n/Album/b", "b");
        Posix.timespec then = {1000000000, 0};
        Posix.timespec[] times = {then, then};
        Posix.utimensat (AT_FDCWD, w + "/m/Album", times, 0);
        wait (jobs.move ({w + "/m/Album"}, w + "/n"));
        var merged = !there (w + "/m/Album");
        wait (jobs.undo ());
        Posix.lstat (w + "/m/Album", out st);
        check ("undo a merge: the folder is back with its own time", merged && read (w + "/m/Album/a") == "a" && st.st_mtime == 1000000000,
               "%ld".printf ((long) st.st_mtime));
    }

    /* A name as long as Linux allows. */
    void long_names () throws Error {
        var jobs = new Files.Jobs ();
        var w = home + "/long";
        var stem = string.nfill (251, 'x');
        string[] all = {stem + ".txt", "é" + string.nfill (240, 'y') + "éééé.txt", "z." + string.nfill (253, 'z'),
                        "é" + string.nfill (100, 'w') + "." + string.nfill (152, 'v')};
        var off = "";
        foreach (var name in all) {
            var p = w + "/" + name;
            write (w + "/new", "first");   // GLib writes a file by a longer name first
            FileUtils.rename (w + "/new", p);
            wait (jobs.copy ({p}, w));
            wait (jobs.copy ({p}, w));
            var copies = names (w).length == 3;
            foreach (var n in names (w))
                copies = copies && n.validate () && n.length <= 255;
            wait (jobs.undo ());
            wait (jobs.undo ());
            var alone = names (w).length == 1 && read (p) == "first";
            var first = wait (jobs.trash ({p}));
            write (w + "/new", "second");
            FileUtils.rename (w + "/new", p);   // its name again: a name of its own in the Trash
            var second = wait (jobs.trash ({p}));
            var gone = names (w).length == 0;
            var listed = 0;
            foreach (var t in Trash.list ())
                if (t.original == p && t.name == name && Path.get_basename (t.trashed).validate ())
                    listed++;
            wait (jobs.undo ());
            var back = read (p) == "second";
            FileUtils.unlink (p);
            wait (jobs.undo ());
            if (!(copies && alone && gone && listed == 2 && back && read (p) == "first"))
                off += "%s…: %s %s %s %d %s %s | ".printf (name.substring (0, 2), copies.to_string (), alone.to_string (),
                                                          gone.to_string (), listed, words (first), words (second));
            FileUtils.unlink (p);
        }
        check ("a very long name copies, goes to the Trash (twice) and comes back whole", off == "", off);
        check ("a name that fits stays as it is", Trash.fitting ("photo", ".2", ".jpg", 245) == "photo.2.jpg");
    }

    /* Undo, Redo and deleting forever, stopped midway: what's left to do is still there. */
    void stopping_midway () throws Error {
        var jobs = new Files.Jobs ();
        var u = home + "/sm";
        foreach (var n in new string[] {"one.txt", "two.txt", "three.txt"})
            write (u + "/" + n, n);
        wait (jobs.trash ({u + "/one.txt", u + "/two.txt", u + "/three.txt"}));
        stop_at ("two.txt");   // Undo goes backwards: three.txt first
        var ju = stop_there (jobs.undo ());
        var part = joined (names (u));
        var both = jobs.can_undo && jobs.can_redo;
        var rest = wait (jobs.undo ());
        check ("Undo stopped midway: what's undone stays so, and Undo again does the rest",
               ju.stopped && ju.said == "Stopped undoing: 1 of 3 undone." && part == "three.txt" && both
               && joined (names (u)) == "one.txt|three.txt|two.txt" && read (u + "/one.txt") == "one.txt" && !jobs.can_undo
               && rest != null && rest.said == "Put 2 files back from the Trash.",
               part + " / " + joined (names (u)) + " " + words (ju) + " / " + words (rest));
        stop_at ("two.txt");
        var jr = stop_there (jobs.redo ());   // one.txt and two.txt: the last undo
        part = joined (names (u));
        var again = wait (jobs.redo ());
        var left = joined (names (u));
        wait (jobs.redo ());
        check ("Redo stopped midway: the same, and Redo again does the rest",
               jr.stopped && jr.said == "Stopped redoing: 1 of 2 redone." && part == "three.txt|two.txt" && left == "three.txt"
               && again != null && again.said == "Moved two.txt to the Trash." && names (u).length == 0 && !jobs.can_redo,
               part + " / " + left + " / " + joined (names (u)) + " " + words (jr) + " / " + words (again));

        foreach (var n in new string[] {"1", "2", "3"})   // one name in each: whichever goes first stops it
            write (u + "/Old/" + n + "/x.txt", n);
        write (u + "/later.txt", "later");
        var old = Trash.move (u + "/Old");
        var later = Trash.move (u + "/later.txt");
        stop_at ("x.txt");
        var jd = stop_there (jobs.delete_forever ({old, later}));
        var found = Trash.find (old.trashed);
        var kept = names (old.trashed);
        var whole = kept.length == 2;
        foreach (var n in kept)
            whole = whole && read (old.trashed + "/" + n + "/x.txt") == n;
        check ("deleting forever, stopped midway: what's left stays in the Trash, whole, and still knows where it was",
               jd.stopped && jd.said == "Stopped deleting: 2 of 8 deleted." && whole && found != null
               && found.original == u + "/Old" && read (later.trashed) == "later" && there (later.info),
               joined (kept) + " " + words (jd));
    }

    // ── The journal: Undo that can't be done in full ──

    void partial_undo () throws Error {
        var jobs = new Files.Jobs ();
        var from = home + "/pu/from";
        foreach (var n in new string[] {"a.txt", "b.txt", "c.txt"})
            write (from + "/" + n, n);
        DirUtils.create_with_parents (home + "/pu/to", 0755);
        wait (jobs.move ({from + "/a.txt", from + "/b.txt", from + "/c.txt"}, home + "/pu/to"));
        write (from + "/c.txt", "blocker");
        var ju = wait (jobs.undo ());
        var first = read (from + "/a.txt") == "a.txt" && read (from + "/b.txt") == "b.txt" && read (home + "/pu/to/c.txt") == "c.txt";
        check ("Undo that can't be done in full does what it can, and says what's left and what to do",
               first && ju.said == "Moved 2 of 3 files back to from."
               && ju.problem == "Couldn't put c.txt back: something else is called that there now. Move that away, then put c.txt back by hand."
               && jobs.can_undo, words (ju));
        FileUtils.unlink (from + "/c.txt");
        var ju2 = wait (jobs.undo ());
        check ("…and once that's fixed, Ctrl + Z again puts back the rest",
               read (from + "/c.txt") == "c.txt" && ju2.said == "Moved c.txt back to from." && ju2.problem == null && !jobs.can_undo,
               words (ju2));
        var jr = wait (jobs.redo ());
        check ("…and Redo does each part again", read (home + "/pu/to/c.txt") == "c.txt" && jr.said == "Moved c.txt to to."
               && jobs.can_redo, words (jr));

        var v = home + "/pu/v";
        write (v + "/v1.txt", "1");
        write (v + "/v2.txt", "2");
        wait (jobs.trash ({v + "/v1.txt", v + "/v2.txt"}));
        var item = in_trash (v + "/v1.txt");
        if (item != null)
            Trash.delete_forever (item);
        var jv = wait (jobs.undo ());
        check ("Undo after a file vanished: the rest comes back, and the words say which one can't",
               read (v + "/v2.txt") == "2" && !there (v + "/v1.txt") && jv.said == "Put 1 of 2 files back from the Trash."
               && jv.problem == "v1.txt isn't in the Trash any more, so it can't come back.", words (jv));
    }

    // ── What must never be lost: files that change under a job ──

    void changing () throws Error {
        var jobs = new Files.Jobs ();
        var g = home + "/g";
        DirUtils.create_with_parents (g + "/dst", 0755);

        // a move across drives, the file still being written
        Files.across_drives = true;
        write (g + "/log.txt", "start");
        meanwhile = () => {
            var f = FileStream.open (home + "/g/log.txt", "a");
            f.puts (" and the end");
        };
        meanwhile_skip = 1;
        meanwhile_at = "log.txt";
        var j = wait (jobs.move ({g + "/log.txt"}, g + "/dst"));
        check ("move across drives: a file that grew while it was copied stays where it was, whole, and says so",
               read (g + "/log.txt") == "start and the end" && !there (g + "/dst/log.txt") && j.said == ""
               && j.problem == "Couldn't move log.txt: it changed while it was copied, so it stayed where it was. Try again.",
               "%s | %s | %s".printf (read (g + "/log.txt"), read (g + "/dst/log.txt"), words (j)));

        foreach (var n in new string[] {"a.txt", "b.txt", "c.txt"})
            write (g + "/Work/" + n, n);
        meanwhile = () => write (home + "/g/Work/new.txt", "made meanwhile");
        meanwhile_skip = 0;
        meanwhile_at = "b.txt";
        var jn = wait (jobs.move ({g + "/Work"}, g + "/dst"));
        check ("move across drives: a file made in the folder while it was copied is never lost: all of it stays",
               read (g + "/Work/new.txt") == "made meanwhile" && names (g + "/Work").length == 4 && !there (g + "/dst/Work")
               && jn.problem == "Couldn't move Work: new.txt in it changed while it was copied, so all of it stayed where it was. Try again.",
               joined (names (g + "/Work")) + " " + joined (names (g + "/dst")) + " " + words (jn));
        FileUtils.unlink (g + "/Work/new.txt");
        var again = wait (jobs.move ({g + "/Work"}, g + "/dst"));
        check ("…and once it's quiet, it moves", !there (g + "/Work") && names (g + "/dst/Work").length == 3 && again.problem == null,
               words (again));

        Files.across_drives = false;
        write (g + "/half/a.txt", "a");
        write (g + "/half/b.txt", "b");
        var part = wait (jobs.move ({g + "/half/a.txt", g + "/half/ghost.txt", g + "/half/b.txt"}, g + "/dst"));
        var back = wait (jobs.undo ());
        var forth = wait (jobs.redo ());
        check ("a move that did 2 of 3: Undo and Redo say 2, not 3", part.said == "Moved 2 of 3 files to dst."
               && back.said == "Moved 2 files back to half." && forth.said == "Moved 2 files to dst.",
               words (part) + " / " + words (back) + " / " + words (forth));
        Files.across_drives = true;

        // stopped just as something else takes the name it goes to
        write (g + "/race.txt", "mine");
        AtomicInt.set (ref on_now_set, 0);
        meanwhile = () => {
            write (home + "/g/dst/race.txt", "someone else's");
            while (AtomicInt.get (ref on_now_set) == 0)
                Thread.usleep (500);
            on_now.stop ();
        };
        meanwhile_skip = 1;
        meanwhile_at = "race.txt";
        var js = jobs.move ({g + "/race.txt"}, g + "/dst");
        on_now = js;
        AtomicInt.set (ref on_now_set, 1);
        wait (js);
        on_now = null;
        check ("a stopped move removes only what it made: a file something else put there meanwhile stays",
               js.stopped && read (g + "/race.txt") == "mine" && read (g + "/dst/race.txt") == "someone else's", words (js));
        Files.across_drives = false;

        // onto the folder it's in
        write (g + "/tool/tool", "program");
        write (g + "/tool/README", "readme");
        var ju = wait (jobs.move ({g + "/tool/tool"}, g));
        var jc = wait (jobs.copy ({g + "/tool/tool"}, g));
        var want = "it's in the folder it would replace. Rename one of them, then try again.";
        check ("a file called as the folder it's in, moved or copied up: it says so, and both stay as they were",
               ju.problem == "Couldn't move tool: " + want && jc.problem == "Couldn't copy tool: " + want
               && read (g + "/tool/tool") == "program" && read (g + "/tool/README") == "readme",
               words (ju) + " / " + words (jc));

        // a drive that keeps no permissions
        write (g + "/fat.txt", "fat");
        AtomicInt.set (ref modes_refused, 0);
        refuse_modes = true;
        var jf = wait (jobs.copy ({g + "/fat.txt"}, g + "/dst"));
        refuse_modes = false;
        check ("copy: a drive that doesn't take permissions still gets the file",
               read (g + "/dst/fat.txt") == "fat" && jf.problem == null && AtomicInt.get (ref modes_refused) > 0,
               "refused %d times, %s".printf (AtomicInt.get (ref modes_refused), words (jf)));

        // two names of one file
        write (g + "/one.txt", "one file");
        Posix.link (g + "/one.txt", g + "/two.txt");
        var jr = wait (jobs.rename (g + "/one.txt", "two.txt"));
        check ("rename: a name that's another name of the same file (a hard link) is taken, like any other",
               jr.problem == "Couldn't rename one.txt: there's already a file called two.txt here. Pick another name."
               && jr.said == "" && there (g + "/one.txt") && there (g + "/two.txt"), words (jr));

        // a name that isn't UTF-8
        var odd = g + "/odd/caf\xe9.txt";
        write (odd, "odd");
        wait (jobs.copy ({odd}, g + "/odd"));
        wait (jobs.copy ({g + "/odd/caf\xe9 (copy).txt"}, g + "/odd"));
        wait (jobs.trash ({odd}));
        var trashed = !there (odd);
        wait (jobs.undo ());
        check ("a name that isn't UTF-8 copies, goes to the Trash and comes back as it was; a copy of its copy counts on",
               trashed && read (odd) == "odd" && read (g + "/odd/caf\xe9 (copy 2).txt") == "odd" && names (g + "/odd").length == 3,
               joined (names (g + "/odd")).escape ());
    }

    /* Undo and Redo when the Trash, or a folder, isn't as the job left it. */
    void undo_after_changes () throws Error {
        var jobs = new Files.Jobs ();
        var u = home + "/ua";
        DirUtils.create_with_parents (u + "/out", 0755);
        write (u + "/a/thing.txt", "A");
        var ta = Trash.move (u + "/a/thing.txt");
        wait (jobs.move ({ta.trashed}, u + "/out"));
        write (u + "/b/thing.txt", "B");
        var tb = Trash.move (u + "/b/thing.txt");   // takes the place A had there
        var ju = wait (jobs.undo ());
        wait (jobs.redo ());
        var still = Trash.find (tb.trashed);
        check ("undo a move out of the Trash whose place there is taken now: it says so, and the other's .trashinfo is never touched",
               tb.trashed == ta.trashed && ju.problem == "Couldn't put thing.txt back: something else is called that there now. "
                                                         + "Move that away, then put thing.txt back by hand."
               && read (u + "/out/thing.txt") == "A" && still != null && still.original == u + "/b/thing.txt" && !jobs.can_redo,
               words (ju));
        Trash.delete_forever (tb);
        wait (jobs.undo ());
        var back = Trash.find (ta.trashed);
        check ("…and once the place is free, Undo puts it back there", back != null && back.original == u + "/a/thing.txt"
               && read (back.trashed) == "A" && !there (u + "/out/thing.txt"));

        if (!root_may ("a Trash whose list can't be written")) {
            write (u + "/a/listed.txt", "L");
            var tl = Trash.move (u + "/a/listed.txt");
            wait (jobs.move ({tl.trashed}, u + "/out"));
            var infos = Path.get_dirname (Path.get_dirname (tl.trashed)) + "/info";
            Posix.chmod (infos, 0500);
            var jl = wait (jobs.undo ());
            Posix.chmod (infos, 0700);
            check ("…and when the Trash can't list it again, it stays where you see it, and that's said", read (u + "/out/listed.txt") == "L"
                   && !there (tl.trashed)
                   && jl.problem == "Couldn't put listed.txt back: you don't have permission in %s. Ask for access, then try again.".printf (
                       Common.home_path (infos)), words (jl));
        }

        write (u + "/m1/Album/x.jpg", "x");
        Posix.chmod (u + "/m1/Album", 0700);
        write (u + "/m2/Album/y.jpg", "y");
        wait (jobs.move ({u + "/m1/Album"}, u + "/m2"));
        write (u + "/m1/Album", "a file now");
        Posix.chmod (u + "/m1/Album", 0644);
        var jm = wait (jobs.undo ());
        check ("undo a merge where a file has the emptied folder's name now: the file stays as it is, and what moved stays too",
               read (u + "/m1/Album") == "a file now" && mode_of (u + "/m1/Album") == 0644 && read (u + "/m2/Album/x.jpg") == "x"
               && jm.problem != null && jobs.can_undo, "%o %s".printf (mode_of (u + "/m1/Album"), words (jm)));
    }

    /* A folder out of the Trash, merged into another, and the Trash can't take it back. */
    void merged_from_trash () throws Error {
        if (root_may ("a merged folder, and a Trash whose list can't be written"))
            return;
        var jobs = new Files.Jobs ();
        var u = tmp + "/merged-trash";
        write (u + "/a/Album/x.jpg", "x");
        write (u + "/out/Album/y.jpg", "y");
        var t = Trash.move (u + "/a/Album");
        wait (jobs.move ({t.trashed}, u + "/out"));
        var infos = Path.get_dirname (Path.get_dirname (t.trashed)) + "/info";
        Posix.chmod (infos, 0500);
        var j = wait (jobs.undo ());
        Posix.chmod (infos, 0700);
        check ("undo a merge out of a Trash that can't list the folder again: its files stay where you see them, and that's said",
               read (u + "/out/Album/x.jpg") == "x" && !there (t.trashed) && j.problem != null, words (j));
        write (u + "/b/Album/z.jpg", "z");
        var other = Trash.move (u + "/b/Album");   // takes the place the first one had
        j = wait (jobs.undo ());
        check ("…nor do they go into another folder that has its place in the Trash now", other.trashed == t.trashed
               && read (u + "/out/Album/x.jpg") == "x" && !there (other.trashed + "/x.jpg") && j.problem != null, words (j));
        Trash.delete_forever (other);
        wait (jobs.undo ());
        check ("…and once the place is free, all of it goes back", Trash.find (t.trashed) != null && read (t.trashed + "/x.jpg") == "x"
               && !there (u + "/out/Album/x.jpg") && read (u + "/out/Album/y.jpg") == "y");
    }

    // ── The words ──

    /* Out of the Trash (Files' Trash pane, F5 and F6): the name it had before it went, a
     * move takes its .trashinfo too and Undo puts both back, a copy leaves it in the Trash. */
    void out_of_trash () throws Error {
        var jobs = new Files.Jobs ();
        var w = home + "/w";
        write (w + "/report.txt", "first");
        var first = Trash.move (w + "/report.txt");
        write (w + "/report.txt", "second");
        var second = Trash.move (w + "/report.txt");   // the Trash calls it report.2.txt
        var out_dir = home + "/Out";
        DirUtils.create_with_parents (out_dir, 0755);
        var info = read (second.info);
        var listed = Trash.list ().length;
        var jm = wait (jobs.move ({second.trashed}, out_dir));
        var moved = read (out_dir + "/report.txt") == "second" && !there (second.trashed) && !there (second.info)
                    && Trash.list ().length == listed - 1 && jm.made.length == 1 && jm.made[0] == out_dir + "/report.txt";
        var ju = wait (jobs.undo ());
        var back = !there (out_dir + "/report.txt") && read (second.trashed) == "second" && read (second.info) == info
                   && Trash.list ().length == listed;
        var jr = wait (jobs.redo ());
        var again = read (out_dir + "/report.txt") == "second" && !there (second.trashed) && !there (second.info);
        check ("out of the Trash, a move takes the name it had and its .trashinfo too; Undo puts both back in the Trash, "
               + "Redo takes them again",
               second.trashed.has_suffix ("/report.2.txt") && moved && back && again && jm.said == "Moved report.txt to Out."
               && ju.said == "Moved report.txt back to the Trash." && jr.said == "Moved report.txt to Out.",
               "%s %s %s / %s / %s / %s".printf (moved.to_string (), back.to_string (), again.to_string (), words (jm),
                                                  words (ju), words (jr)));

        var copies = home + "/Copies";
        DirUtils.create_with_parents (copies, 0755);
        write (w + "/photo.jpg", "a");
        Trash.move (w + "/photo.jpg");
        write (w + "/photo.jpg", "b");
        var renamed = Trash.move (w + "/photo.jpg");   // photo.2.jpg in the Trash
        var jc = wait (jobs.copy ({first.trashed, renamed.trashed}, copies));
        check ("out of the Trash, a copy takes the names they had, and leaves them in the Trash as they were",
               joined (names (copies)) == "photo.jpg|report.txt" && read (copies + "/report.txt") == "first"
               && read (copies + "/photo.jpg") == "b" && read (first.trashed) == "first" && there (first.info)
               && read (renamed.trashed) == "b" && there (renamed.info) && jc.said == "Copied 2 files to Copies.",
               joined (names (copies)) + " " + words (jc));
        write (copies + "/photo.jpg", "old");
        var jc1 = wait (jobs.copy ({renamed.trashed}, copies));
        var old = in_trash (copies + "/photo.jpg");
        check ("…and one copied where its name is taken: the old one to the Trash, as anywhere",
               read (copies + "/photo.jpg") == "b" && old != null && read (old.trashed) == "old" && jc1.said == "Copied photo.jpg to Copies. The old photo.jpg is in the Trash.",
               words (jc1));
    }

    void the_words () {
        string[] got = {}, want = {};
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.COPY, "photo.jpg"),
                                        Files.why (Files.Verb.COPY, Posix.ENOSPC, Files.Side.DEST, "/x/photo.jpg", "/media/usb"));
        want += "Couldn't copy photo.jpg: the drive is full. Free some space, then try again.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.MOVE, "photo.jpg"),
                                        Files.why (Files.Verb.MOVE, Posix.EACCES, Files.Side.SOURCE, "/srv/photo.jpg", null));
        want += "Couldn't move photo.jpg: you don't have permission in /srv. Copy it instead, or ask for access.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.COPY, "photo.jpg"),
                                        Files.why (Files.Verb.COPY, Posix.EROFS, Files.Side.DEST, "/x/photo.jpg", "/media/cd"));
        want += "Couldn't copy photo.jpg: /media/cd is on a drive that can only be read. Pick another folder.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.MOVE, "photo.jpg"),
                                        Files.why (Files.Verb.MOVE, Posix.EROFS, Files.Side.SOURCE, "/media/cd/photo.jpg", null));
        want += "Couldn't move photo.jpg: it's on a drive that can only be read. Copy it instead.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.TRASH, "photo.jpg"),
                                        Files.why (Files.Verb.TRASH, Posix.ENOENT, Files.Side.SOURCE, "/x/photo.jpg", null));
        want += "Couldn't move photo.jpg to the Trash: it isn't there any more.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.COPY, "photo.jpg"),
                                        Files.why (Files.Verb.COPY, Posix.ENAMETOOLONG, Files.Side.DEST, "/x/photo.jpg", "/media/usb"));
        want += "Couldn't copy photo.jpg: its name is too long for /media/usb. Rename it shorter, then try again.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.COPY, "film.mkv"),
                                        Files.why (Files.Verb.COPY, Posix.EFBIG, Files.Side.DEST, "/x/film.mkv", "/media/usb"));
        want += "Couldn't copy film.mkv: it's too big for that drive. Pick another one.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.COPY, "photo.jpg"),
                                        Files.why (Files.Verb.COPY, Posix.ENOENT, Files.Side.DEST, "/x/photo.jpg", "/media/usb"));
        want += "Couldn't copy photo.jpg: /media/usb isn't there any more. Pick another folder.";
        got += "Couldn't %s: %s".printf (Files.verb_phrase (Files.Verb.MAKE, "a/b"), Files.name_problem ("a/b"));
        want += "Couldn't make the folder a/b: a name can't have a / in it. Take it out, or use another character.";
        var all = true;
        var detail = "";
        for (var i = 0; i < got.length; i++)
            if (got[i] != want[i]) {
                all = false;
                detail += got[i] + " | ";
            }
        check ("the words for a full drive, no permission, a read-only drive, a file that's gone, a name too long, "
               + "a file too big, a name with a /: what happened, then what to do", all, detail);
        check ("the folders the words name: your home folder, the file system, a folder by its name",
               Files.place_name (home) == "your home folder" && Files.place_name ("/") == "the file system"
               && Files.place_name (home + "/Pictures") == "Pictures");
        check ("what's on a drive that isn't connected is known by the drive's name, and what's just gone isn't",
               Files.drive_away ("/run/media/nobody/STICK/photo.jpg") == "STICK" && Files.drive_away (home + "/gone.txt") == null
               && Files.drive_away ("/run/media/nobody") == null);
    }

    delegate void Group () throws Error;

    /* A group of checks; one that throws says so, and the rest still run. */
    void run (string name, Group group) {
        try {
            group ();
        } catch (Error e) {
            check (name + ": the checks ran to the end", false, e.message);
        }
        Files.across_drives = false;
        pace_us = 0;
    }

    int main (string[] args) {
        try {
            tmp = DirUtils.make_tmp ("files-jobs-XXXXXX");
        } catch (FileError e) {
            check ("a scratch folder for the checks", false, e.message);
            return 1;
        }
        tmp = Posix.realpath (tmp) ?? tmp;
        home = Path.build_filename (tmp, "home");
        data = Path.build_filename (tmp, "data");
        uid = "%u".printf ((uint) Posix.getuid ());
        Environment.set_variable ("HOME", home, true);
        Environment.set_variable ("XDG_DATA_HOME", data, true);
        Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (tmp, "config"), true);
        Environment.set_variable ("XDG_STATE_HOME", Path.build_filename (tmp, "state"), true);
        Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (tmp, "cache"), true);
        Environment.set_variable ("LC_ALL", "C.UTF-8", true);
        Intl.setlocale (LocaleCategory.ALL, "");
        DirUtils.create_with_parents (home, 0700);
        drives = {tmp + "/drive", tmp + "/drive2", tmp + "/drive3", tmp + "/drive4", tmp + "/drive5", tmp + "/drive6"};
        Trash.device_of = fake_device;      // these folders are drives of their own
        Trash.mount_points = fake_mounts;   // the only drives list () looks at
        Files.pace = slow;

        run ("trash", trash_home);
        trash_race ();
        run ("putting back", trash_restore);
        run ("drives", trash_drives);
        run ("deleting forever", trash_forever);
        run ("the Trash's rules", trash_rules);
        run ("copy", copying);
        run ("stopped replacing", stopped_replacing);
        run ("move", moving);
        run ("small jobs", small_jobs);
        run ("progress", progress);
        run ("moved away", moved_away);
        run ("stopping midway", stopping_midway);
        run ("two at once", two_at_once);
        run ("long names", long_names);
        run ("as it is by then", as_it_is);
        run ("partial undo", partial_undo);
        run ("files that change", changing);
        run ("undo after changes", undo_after_changes);
        run ("out of the Trash", out_of_trash);
        run ("merged out of the Trash", merged_from_trash);
        the_words ();
        remove_tree (tmp);
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
