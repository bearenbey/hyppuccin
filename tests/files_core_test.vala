/* Files' core (files/folder.vala, places.vala, clip.vala, state.vala, open.vala, with
 * tools/launch.vala), for ./test. Each check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   files-core-test [TREE]    TREE: the project (default: the one it's built in), for
 *                             tests/bus.conf
 *
 * Nothing here opens a window, starts an app or reaches the person's desktop. The checks
 * work in a folder of their own under TMPDIR, with their own HOME, XDG folders (so the
 * Trash is a scratch one) and PATH: wl-copy, wl-paste and the apps are stand-ins that
 * write down how they were run. The session and system buses point nowhere; drives come
 * from a fake source, and from a fake udisks2 on a D-Bus bus of the checks' own
 * (dbus-daemon with tests/bus.conf, stopped at the end). */
namespace FilesCoreTest {
    using Files;

    int failed = 0;
    string tmp;
    string home;
    string bins;
    string? stick = null;      // the folder a drive is on, for Trash.device_of

    /* detail: null counts as "" (GLib leaves out a call whose text is null, the check with it). */
    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.puts ("PASS " + name + "\n");
        } else {
            stdout.puts ("FAIL " + name + "\t" + (detail ?? "").make_valid ().replace ("\n", "\\n").replace ("\t", "\\t") + "\n");
            failed++;
        }
        stdout.flush ();
    }

    [CCode (cname = "AT_FDCWD", cheader_filename = "fcntl.h")]
    extern const int AT_FDCWD;

    // ── helpers ──

    void write (string path, string text, int mode = 0644) {
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        try {
            FileUtils.set_contents (path, text);
        } catch (FileError e) {
            stderr.printf ("files-core-test: %s\n", e.message);
        }
        Posix.chmod (path, (Posix.mode_t) mode);
    }

    string read (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            return "";
        }
        return text;
    }

    string mkdir (string path) {
        DirUtils.create_with_parents (path, 0755);
        return path;
    }

    void remove_tree (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            Posix.chmod (path, 0755);
            try {
                var d = Dir.open (path);
                string? e;
                while ((e = d.read_name ()) != null)
                    remove_tree (Path.build_filename (path, e));
            } catch (FileError e) {
            }
            DirUtils.remove (path);
        } else {
            FileUtils.unlink (path);
        }
    }

    /* A stand-in command first on PATH. */
    void stand_in (string name, string script) {
        write (Path.build_filename (bins, name), "#!/bin/sh\n" + script, 0755);
    }

    public delegate bool Cond ();

    /* Run the main loop until cond holds or ms pass. → cond */
    bool until (Cond cond, int ms) {
        var deadline = get_monotonic_time () + ms * 1000;
        var tick = Timeout.add (5, () => true);   // wakes the loop to look again
        while (!cond () && get_monotonic_time () < deadline)
            MainContext.default ().iteration (true);
        GLib.Source.remove (tick);
        return cond ();
    }

    void spin (int ms) {
        until (() => false, ms);
    }

    string names (GenericArray<Entry> list) {
        string[] n = {};
        foreach (var e in list.data)
            n += e.name;
        return string.joinv (", ", n);
    }

    /* GLib keeps a size's number and unit together with a no-break space: read as a space */
    string sp (string s) {
        return s.replace ("\u00a0", " ");
    }

    string joined (string[] a) {
        return string.joinv (" | ", a);
    }

    Entry? named (Folder f, string name) {
        foreach (var e in f.all.data)
            if (e.name == name)
                return e;
        return null;
    }

    // ── Folder: what a pane shows ──

    void folders () {
        var dir = mkdir (Path.build_filename (home, "sorted"));
        foreach (var d in new string[] {"beta", "Alpha"})
            mkdir (Path.build_filename (dir, d));
        foreach (var f in new string[] {"file10.txt", "Zed.txt", "file2.txt", "b.txt", "A.txt", "a.txt", ".secret", "listed"})
            write (Path.build_filename (dir, f), "x");
        write (Path.build_filename (dir, ".hidden"), "listed\n");
        var f = new Folder (dir);
        var ok = f.load ();
        check ("a folder shows its folders first, then names as people read them (file2 before file10, a beside A)",
               ok && names (f.entries) == "Alpha, beta, A.txt, a.txt, b.txt, file2.txt, file10.txt, Zed.txt", names (f.entries));
        var before = names (f.entries);
        f.show_hidden = true;
        check ("hidden files wait until they're asked for (dot files, and the names .hidden lists)",
               !(".secret" in before) && !("listed" in before) && !(".hidden" in before) && names (f.entries) == "Alpha, beta, .hidden, .secret, A.txt, a.txt, b.txt, file2.txt, file10.txt, listed, Zed.txt"
               && f.all.length == 11, names (f.entries));
        f.show_hidden = false;
        var found = f.find ("FILE 1");
        var all = f.find ("");
        check ("finding: every word must be in the name, in any case, with a count",
               names (found) == "file10.txt" && found.length == 1 && all.length == f.entries.length
               && f.find ("txt b").length == 1 && f.find ("zzz").length == 0, names (found));
        check ("a pane's title says ~ for home and ~/x in it",
               tilde (home) == "~" && tilde (dir) == "~/sorted" && tilde ("/etc") == "/etc" && tilde (TRASH) == "Trash",
               tilde (home) + " " + tilde (dir));

        // kinds
        var kinds = mkdir (Path.build_filename (home, "kinds"));
        write (Path.build_filename (kinds, "photo.jpg"), "123456789");
        write (Path.build_filename (kinds, "run.sh"), "#!/bin/sh\necho hi\n", 0755);
        write (Path.build_filename (kinds, "notes.md"), "# hi\n");
        mkdir (Path.build_filename (kinds, "inside"));
        FileUtils.symlink ("photo.jpg", Path.build_filename (kinds, "to-photo"));
        FileUtils.symlink ("inside", Path.build_filename (kinds, "to-inside"));
        FileUtils.symlink ("nowhere", Path.build_filename (kinds, "broken"));
        Posix.mkfifo (Path.build_filename (kinds, "pipe"), 0644);
        try {
            File.new_for_path (Path.build_filename (kinds, "photo.jpg"))
                .set_attribute_uint64 (FileAttribute.TIME_MODIFIED, 1700000000, FileQueryInfoFlags.NONE);
        } catch (GLib.Error e) {
        }
        var k = new Folder (kinds);
        k.load ();
        var photo = named (k, "photo.jpg");
        var script = named (k, "run.sh");
        var link = named (k, "to-photo");
        var dlink = named (k, "to-inside");
        var broken = named (k, "broken");
        var pipe = named (k, "pipe");
        var inside = named (k, "inside");
        check ("each entry knows its kind, size, time and type",
               photo != null && photo.kind == Kind.FILE && photo.size == 9 && photo.mtime == 1700000000
               && photo.content_type == "image/jpeg" && !photo.executable && !photo.dir
               && inside != null && inside.kind == Kind.FOLDER && inside.dir && inside.content_type == "inode/directory"
               && pipe != null && pipe.kind == Kind.SPECIAL && script != null && script.executable
               && photo.path == Path.build_filename (kinds, "photo.jpg"),
               photo == null ? "no photo.jpg" : "%d %lld %lld %s".printf (photo.kind, photo.size, photo.mtime, photo.content_type));
        var now = new DateTime.from_unix_local (1700000000);   // the same moment: today
        var at = new DateTime.from_unix_local (1700000000).format ("%H:%M");
        check ("each row's note: a file's size and when, a folder's when, where a link goes",
               photo != null && sp (photo.note (now, "%H:%M")) == "9 bytes · " + at && inside.note (now, "%H:%M") != ""
               && !(" · " in inside.note (now, "%H:%M")) && link.note (now, "%H:%M") == "\u2192 photo.jpg"
               && broken.note (now, "%H:%M") == "\u2192 nowhere",
               photo == null ? "" : photo.note (now, "%H:%M") + " / " + link.note (now, "%H:%M"));
        check ("a link says where it goes; one to a folder opens as a folder, and sorts with them; a broken one is told apart",
               link != null && link.kind == Kind.LINK && link.target == "photo.jpg" && !link.dir && link.size == 9
               && dlink != null && dlink.kind == Kind.LINK && dlink.dir && broken != null && broken.kind == Kind.BROKEN
               && broken.target == "nowhere" && names (k.entries).has_prefix ("inside, to-inside,"),
               names (k.entries));

        // a time no calendar has (a broken clock, a damaged drive)
        var late = Path.build_filename (kinds, "late.txt");
        write (late, "x");
        Posix.timespec far = Posix.timespec ();
        far.tv_sec = (time_t) 300000000000;
        Posix.timespec[] times = {far, far};
        Posix.utimensat (AT_FDCWD, late, times, 0);
        k.load ();
        Posix.Stat held;
        Posix.stat (late, out held);
        if ((int64) held.st_mtime != 300000000000)
            print ("# this drive can't hold a time no calendar has: its row isn't checked\n");
        var odd_time = named (k, "late.txt");
        if ((int64) held.st_mtime == 300000000000)
            check ("a file whose time no calendar has still has its row, with its size",
               odd_time != null && sp (odd_time.note (now, "%H:%M")) == "1 byte",
               odd_time != null ? odd_time.note (now, "%H:%M") : "no late.txt");

        // problems, in words
        var gone = new Folder (Path.build_filename (home, "gone"));
        check ("a folder that vanished says so, in words",
               !gone.load () && gone.error == "~/gone isn't there any more." && gone.entries.length == 0, gone.error ?? "");
        // a drive's folder, and then the bare one under it, once the drive is unmounted
        var bare = mkdir (Path.build_filename (home, "stick"));
        write (Path.build_filename (bare, "on it.txt"), "x");
        stick = bare;
        Trash.device_of = (p) => stick != null && p == stick + "/." ? 77 : 1;
        var on_it = new Folder (bare);
        var was_there = on_it.load () && on_it.load () && on_it.entries.length == 1;
        stick = null;
        var after = on_it.load ();
        var said = on_it.error ?? "";
        Trash.device_of = null;
        check ("a drive's folder that was unmounted says so, and doesn't show the bare one under it",
               was_there && !after && on_it.left && on_it.entries.length == 0 && said == "~/stick isn't there any more.", said);
        var locked = mkdir (Path.build_filename (home, "locked"));
        Posix.chmod (locked, 0);
        if (Posix.geteuid () != 0) {
            var l = new Folder (locked);
            check ("a folder you can't read says so, in words",
                   !l.load () && l.error == "You don't have permission to open ~/locked.", l.error ?? "");
        } else {
            stdout.puts ("# root reads every folder: one you can't read isn't checked\n");
        }
        Posix.chmod (locked, 0755);
        var file_as = new Folder (Path.build_filename (kinds, "photo.jpg"));
        check ("a file isn't a folder", !file_as.load () && file_as.error == "~/kinds/photo.jpg isn't a folder.",
               file_as.error ?? "");
        check ("a size reads as people say it, its number and unit kept together", size_text (4200000) == "4.2\u00a0MB"
               && size_text (0) == "0 bytes", size_text (4200000));
        check ("the nearest folder that's there, for one that's gone",
               nearest (Path.build_filename (kinds, "inside/a/b")) == Path.build_filename (kinds, "inside")
               && nearest ("/") == "/" && nearest ("relative") == home && nearest (TRASH) == TRASH,
               nearest (Path.build_filename (kinds, "inside/a/b")));
    }

    /* This thread's CPU time, in µs. */
    int64 thread_cpu () {
        Posix.timespec t;
        Posix.clock_gettime (Posix.CLOCK_THREAD_CPUTIME_ID, out t);
        return (int64) t.tv_sec * 1000000 + t.tv_nsec / 1000;
    }

    void big_folder () {
        var dir = mkdir (Path.build_filename (tmp, "big"));
        for (var i = 0; i < 10000; i++)
            write (Path.build_filename (dir, "file %d.txt".printf (i)), "");
        var f = new Folder (dir);
        // the CPU time the load takes in this thread (it reads in the thread that calls
        // it), not the clock, whose time counts the other programs' work too. About 26 ms
        // on a quiet machine; ./test runs every check program at once, and the shared
        // cores and caches make it up to 5 times as slow there, so the bound is 400 ms:
        // a load that grew with the square of the files would take seconds
        int64 best = int64.MAX;
        for (var i = 0; i < 3; i++) {
            var cpu = thread_cpu ();
            f.load ();
            best = int64.min (best, thread_cpu () - cpu);
        }
        check ("a folder of 10,000 files opens at once",
               f.entries.length == 10000 && best < 400000 && f.entries[2].name == "file 2.txt"
               && f.entries[10].name == "file 10.txt",
               "%d entries, best of 3: %lld ms of CPU".printf (f.entries.length, best / 1000));
        remove_tree (dir);
    }

    void watching () {
        var dir = mkdir (Path.build_filename (home, "watched"));
        write (Path.build_filename (dir, "first.txt"), "x");
        var f = new Folder (dir);
        f.load ();
        var told = 0;
        f.changed.connect (() => told++);
        f.watch ();
        spin (50);
        for (var i = 0; i < 40; i++)
            write (Path.build_filename (dir, "burst %d".printf (i)), "x");
        until (() => told > 0, 2000);
        spin (300);
        check ("a burst of changes on disk is read again and told once",
               told == 1 && f.entries.length == 41, "told %d times, %d entries".printf (told, f.entries.length));
        FileUtils.rename (Path.build_filename (dir, "first.txt"), Path.build_filename (dir, "renamed.txt"));
        until (() => told > 1, 2000);
        check ("a rename on disk shows by itself", told == 2 && named (f, "renamed.txt") != null && named (f, "first.txt") == null,
               "told %d, %s".printf (told, names (f.entries)));
        var quiet = mkdir (Path.build_filename (home, "between"));   // nothing watches this one yet
        var between = new Folder (quiet);
        between.load ();
        write (Path.build_filename (quiet, "between.txt"), "x");
        between.watch ();
        until (() => named (between, "between.txt") != null, 2000);
        check ("a file made between the reading and the watching shows too", named (between, "between.txt") != null);
        between.unwatch ();
        remove_tree (quiet);
        spin (300);
        told = 2;
        var mine_told = 0;
        try {   // a change unwatch () comes just after
            var other = new Folder (dir);
            other.load ();
            other.changed.connect (() => mine_told++);
            other.watch ();
            var seen = false;
            var eye = File.new_for_path (dir).monitor_directory (FileMonitorFlags.WATCH_MOVES, null);
            eye.changed.connect (() => { seen = true; });
            write (Path.build_filename (dir, "late"), "x");
            var noticed = until (() => seen, 2000);
            while (MainContext.default ().iteration (false)) {
            }
            other.unwatch ();
            until (() => told > 2, 2000);   // f, which still watches, has read it
            spin (50);
            check ("a folder no longer watched tells nothing more, a change just seen neither", noticed && told > 2 && mine_told == 0,
                   "told %d, %d".printf (told, mine_told));
        } catch (GLib.Error e) {
            check ("a folder no longer watched", false, e.message);
        }
        FileUtils.unlink (Path.build_filename (dir, "late"));
        remove_tree (dir);
        until (() => f.error != null, 2000);
        check ("a watched folder that's removed says so", f.error == "~/watched isn't there any more." && f.entries.length == 0,
               f.error ?? "no error");
        f.unwatch ();
        var g = new Folder (home);
        g.load ();
        g.watch ();
        check ("a pane's old folder, let go, stops watching (its watch doesn't keep it)", g.ref_count == 1,
               "held %u times".printf (g.ref_count));
    }

    void trash_folder () {
        var trash = Path.build_filename (tmp, "data", "Trash");
        string[,] items = {{"old.txt", "2026-01-01T10:00:00"}, {"new.txt", "2026-06-01T10:00:00"},
                           {".dotfile", "2026-03-01T10:00:00"}};
        for (var i = 0; i < items.length[0]; i++) {
            write (Path.build_filename (trash, "files", items[i, 0]), "x");
            write (Path.build_filename (trash, "info", items[i, 0] + ".trashinfo"),
                   "[Trash Info]\nPath=%s\nDeletionDate=%s\n".printf (Uri.escape_string (home + "/Old Folder/" + items[i, 0], "/", false),
                                                                       items[i, 1]));
        }
        var f = new Folder (TRASH);
        f.load ();
        var newest = f.entries.length > 0 ? f.entries[0] : null;
        var then = new DateTime.local (2026, 12, 19, 12, 0, 0);
        check ("a row in the Trash notes the folder it came from and when it went",
               newest != null && newest.note (then, "%H:%M") == "~/Old Folder · 1 Jun", newest != null ? newest.note (then, "%H:%M") : "");
        check ("the Trash is a folder: what's in it, newest first, by the names they had",
               names (f.entries) == "new.txt, old.txt" && newest != null && newest.trashed != null
               && newest.trashed.original == home + "/Old Folder/new.txt"
               && newest.path == Path.build_filename (trash, "files", "new.txt") && f.in_trash,
               names (f.entries));
        f.show_hidden = true;
        check ("hidden ones wait in the Trash too", names (f.entries) == "new.txt, .dotfile, old.txt", names (f.entries));
        var told = 0;
        f.changed.connect (() => told++);
        f.watch ();
        spin (50);
        FileUtils.unlink (Path.build_filename (trash, "info", "old.txt.trashinfo"));
        FileUtils.unlink (Path.build_filename (trash, "files", "old.txt"));
        until (() => told > 0, 2000);
        check ("the Trash follows changes too", told >= 1 && names (f.entries) == "new.txt, .dotfile", names (f.entries));
        f.unwatch ();
        f.load ();
        FileUtils.unlink (Path.build_filename (trash, "info", ".dotfile.trashinfo"));   // after the reading, before the watch
        f.watch ();
        until (() => f.entries.length == 1, 2000);
        check ("…also one that came between the reading and the watch", names (f.entries) == "new.txt", names (f.entries));
        f.unwatch ();
        remove_tree (trash);
    }

    // ── Glyphs ──

    void glyphs () {
        var dir = mkdir (Path.build_filename (home, "glyphs"));
        string[,] files = {{"photo.png", "%X".printf (GLYPH_IMAGE)}, {"song.mp3", "%X".printf (GLYPH_AUDIO)},
                           {"clip.mp4", "%X".printf (GLYPH_VIDEO)}, {"backup.tar.gz", "%X".printf (GLYPH_ARCHIVE)},
                           {"stuff.zip", "%X".printf (GLYPH_ARCHIVE)}, {"paper.pdf", "%X".printf (GLYPH_PDF)},
                           {"notes.md", "%X".printf (GLYPH_TEXT)}, {"main.c", "%X".printf (GLYPH_TEXT)},
                           {"data.json", "%X".printf (GLYPH_TEXT)}, {"blob.bin", "%X".printf (GLYPH_FILE)}};
        for (var i = 0; i < files.length[0]; i++)
            write (Path.build_filename (dir, files[i, 0]), "x");
        write (Path.build_filename (dir, "tool.sh"), "#!/bin/sh\n", 0755);
        mkdir (Path.build_filename (dir, "sub"));
        FileUtils.symlink ("notes.md", Path.build_filename (dir, "link"));
        FileUtils.symlink ("sub", Path.build_filename (dir, "sublink"));
        FileUtils.symlink ("nowhere", Path.build_filename (dir, "broken"));
        Posix.mkfifo (Path.build_filename (dir, "fifo"), 0644);
        var f = new Folder (dir);
        f.load ();
        string[] wrong = {};
        for (var i = 0; i < files.length[0]; i++) {
            var e = named (f, files[i, 0]);
            var got = e != null ? "%X".printf (glyph (e).code) : "missing";
            if (got != files[i, 1])
                wrong += "%s: %s, not %s (%s)".printf (files[i, 0], got, files[i, 1], e != null ? e.content_type : "");
        }
        check ("each file shows its type's glyph: image, audio, video, archive, PDF, text and code, other",
               wrong.length == 0, joined (wrong));
        string[,] kinds = {{"tool.sh", "%X".printf (GLYPH_PROGRAM), "*"}, {"sub", "%X".printf (GLYPH_FOLDER), "/"},
                           {"link", "%X".printf (GLYPH_LINK), "@"}, {"sublink", "%X".printf (GLYPH_FOLDER_LINK), "@"},
                           {"broken", "%X".printf (GLYPH_BROKEN), "!"}, {"fifo", "%X".printf (GLYPH_SPECIAL), "="},
                           {"notes.md", "%X".printf (GLYPH_TEXT), "-"}};
        wrong = {};
        for (var i = 0; i < kinds.length[0]; i++) {
            var e = named (f, kinds[i, 0]);
            var g = e != null ? glyph (e) : Glyph (0, "?");
            var got = "%X %s".printf (g.code, g.plain);
            if (got != kinds[i, 1] + " " + kinds[i, 2])
                wrong += "%s: %s".printf (kinds[i, 0], got);
        }
        check ("folders, programs, links, broken links and special files have glyphs of their own, and plain marks for the console",
               wrong.length == 0, joined (wrong));
        check ("folder and file keep the glyphs hyppuccin gives them elsewhere (Home cleanup, About, Neovim's tree)",
               GLYPH_FOLDER == 0xF024B && GLYPH_FILE == 0xF0214 && GLYPH_TRASH == 0xF0A7A && GLYPH_DRIVE == 0xF02CA
               && GLYPH_ROOT == 0xF01BC && GLYPH_LINK == 0xF1177 && GLYPH_FOLDER_LINK == 0xF19EE);
        remove_tree (dir);
    }

    /* The charset of the installed Symbols Nerd Font (or another Nerd Font), as ranges. */
    bool font_has (string charset, unichar c) {
        foreach (var r in charset.split (" ")) {
            if (r == "")
                continue;
            var dash = r.index_of ("-");
            var lo = (unichar) uint64.parse (dash >= 0 ? r.substring (0, dash) : r, 16);
            var hi = dash >= 0 ? (unichar) uint64.parse (r.substring (dash + 1), 16) : lo;
            if (c >= lo && c <= hi)
                return true;
        }
        return false;
    }

    void glyphs_in_font () {
        string list = "";
        try {
            Process.spawn_sync (null, {"fc-list", "--format=%{file}\t%{family}\n"}, null,
                                SpawnFlags.SEARCH_PATH | SpawnFlags.STDERR_TO_DEV_NULL, null, out list);
        } catch (SpawnError e) {
            stdout.puts ("# no fontconfig here: the font's glyphs aren't checked\n");
            return;
        }
        string? font = null;
        foreach (var line in list.split ("\n")) {
            var low = line.down ();
            if ("nerd font" in low && (font == null || "symbols nerd font" in low))
                font = line.split ("\t")[0];
        }
        if (font == null) {   // a bare CI machine
            stdout.puts ("# no Nerd Font here: its glyphs aren't checked\n");
            return;
        }
        string charset = "";
        try {
            Process.spawn_sync (null, {"fc-query", "--format=%{charset}", font}, null,
                                SpawnFlags.SEARCH_PATH | SpawnFlags.STDERR_TO_DEV_NULL, null, out charset);
        } catch (SpawnError e) {
        }
        unichar[] codes = {GLYPH_FOLDER, GLYPH_FILE, GLYPH_TEXT, GLYPH_IMAGE, GLYPH_AUDIO, GLYPH_VIDEO, GLYPH_ARCHIVE,
                           GLYPH_PDF, GLYPH_PROGRAM, GLYPH_LINK, GLYPH_FOLDER_LINK, GLYPH_BROKEN, GLYPH_SPECIAL,
                           GLYPH_HOME, GLYPH_DESKTOP, GLYPH_DOCUMENTS, GLYPH_DOWNLOADS, GLYPH_MUSIC, GLYPH_PICTURES,
                           GLYPH_VIDEOS, GLYPH_ROOT, GLYPH_TRASH, GLYPH_DRIVE};
        string[] missing = {};
        foreach (var c in codes)
            if (!font_has (charset.strip (), c))
                missing += "U+%X".printf (c);
        check ("every glyph Files shows is in the Nerd Font installed (%s)".printf (Path.get_basename (font)),
               charset.strip () != "" && missing.length == 0, joined (missing));
    }

    // ── Places ──

    /* A drive source of the checks' own: what it holds, and what was asked of it. */
    class FakeSource : DriveSource {
        public Files.Drive[] held = {};
        public bool is_missing = false;
        public string[] asked = {};
        public GLib.Error? next_error = null;

        public override bool missing {
            get {
                return is_missing;
            }
        }

        public override Files.Drive[] drives () {
            return held;
        }

        public override async string mount (Files.Drive d) throws GLib.Error {
            asked += "mount " + d.id;
            if (next_error != null)
                throw next_error;
            d.mount_point = "/run/media/test/" + d.name;
            changed ();
            return d.mount_point;
        }

        public override async void unmount (Files.Drive d) throws GLib.Error {
            asked += "unmount " + d.id;
            if (next_error != null)
                throw next_error;
            d.mount_point = null;
            changed ();
        }

        public override async void power_off (Files.Drive d) throws GLib.Error {
            asked += "power off " + d.id;
            if (next_error != null)
                throw next_error;
        }
    }

    Files.Drive drive (string id, string label, uint64 size, string? mounted) {
        var d = new Files.Drive ();
        d.id = id;
        d.device = "/dev/" + id;
        d.label = label;
        d.size = size;
        d.mount_point = mounted;
        return d;
    }

    string place_names (GenericArray<Place> list) {
        string[] n = {};
        foreach (var p in list.data)
            n += p.name;
        return string.joinv (", ", n);
    }

    void places () {
        var fake = new FakeSource ();
        fake.held = {drive ("sdb1", "SanDisk", 16000000000, null), drive ("sdc1", "", 16000000000, "/run/media/test/x")};
        var p = new Places (fake);
        var list = p.list ();
        check ("Ctrl + L lists Home, the XDG folders you have, File system, the Trash, then the drives",
               sp (place_names (list)) == "Home, Desktop, Documents, Pictures, File system, Trash, SanDisk, 16.0 GB drive",
               place_names (list));
        var ok = list.length == 8 && list[0].path == home && list[0].kind == PlaceKind.HOME
                 && list[2].path == Path.build_filename (home, "Documents") && list[2].note == "~/Documents"
                 && list[4].path == "/" && list[5].path == TRASH && list[5].kind == PlaceKind.TRASH
                 && list[6].path == null && list[6].drive == fake.held[0] && list[7].path == "/run/media/test/x"
                 && sp (list[6].note) == "16.0 GB" && list[3].code == GLYPH_PICTURES && list[6].code == GLYPH_DRIVE;
        check ("each place says where it goes; a drive that isn't mounted goes nowhere until it is", ok,
               list.length > 6 ? "%s %s".printf (list[6].path ?? "null", list[6].note) : place_names (list));
        var told = 0;
        p.changed.connect (() => told++);
        string? where = null;
        string? error = null;
        var done = false;
        p.mount.begin (fake.held[0], (o, r) => {
            try {
                where = p.mount.end (r);
            } catch (DriveError e) {
                error = e.message;
            }
            done = true;
        });
        until (() => done, 2000);
        check ("a drive mounts when it's picked, and says where it is",
               where == "/run/media/test/SanDisk" && error == null && told == 1 && joined (fake.asked) == "mount sdb1",
               "%s %s %s".printf (where ?? "null", error ?? "", joined (fake.asked)));
        done = false;
        where = null;
        p.mount.begin (fake.held[0], (o, r) => {
            try {
                where = p.mount.end (r);
            } catch (DriveError e) {
            }
            done = true;
        });
        until (() => done, 2000);
        check ("a drive that's mounted already just goes there", where == "/run/media/test/SanDisk"
               && fake.asked.length == 1, joined (fake.asked));
        fake.next_error = new IOError.DBUS_ERROR ("GDBus.Error:org.freedesktop.UDisks2.Error.DeviceBusy: Error unmounting /dev/sdb1: target is busy");
        done = false;
        p.unmount.begin (fake.held[0], (o, r) => {
            try {
                p.unmount.end (r);
            } catch (DriveError e) {
                error = e.message;
            }
            done = true;
        });
        until (() => done, 2000);
        check ("a drive in use says so, and what to do",
               error == "Couldn't unmount SanDisk: something is still using it. Close it, then try again.", error ?? "");
        string[,] said = {
            {"GDBus.Error:org.freedesktop.UDisks2.Error.NotAuthorizedCanObtain: Not authorized", "Couldn't open SanDisk: you aren't allowed to. Ask for access."},
            {"GDBus.Error:org.freedesktop.UDisks2.Error.NotAuthorizedDismissed: Dismissed", "Couldn't open SanDisk: the password was cancelled."},
            {"GDBus.Error:org.freedesktop.UDisks2.Error.Failed: Error mounting /dev/sdb1: wrong fs type.", "Couldn't open SanDisk: Error mounting /dev/sdb1: wrong fs type."}
        };
        string[] bad = {};
        for (var i = 0; i < said.length[0]; i++) {
            var got = Places.drive_error ("open", fake.held[0], new IOError.DBUS_ERROR (said[i, 0]));
            if (got != said[i, 1])
                bad += got;
        }
        var gone = Places.drive_error ("open", fake.held[0], new DBusError.SERVICE_UNKNOWN ("The name is not activatable"));
        check ("what went wrong with a drive is said plainly", bad.length == 0 && gone == Places.NEEDS_UDISKS, joined (bad) + " " + gone);
        check ("after unmounting: you can unplug it now", Places.unplug_text (fake.held[0]) == "You can unplug SanDisk now."
               && sp (Places.unplug_text (fake.held[1])) == "You can unplug 16.0 GB drive now.");
        fake.is_missing = true;
        fake.held = {};
        check ("without udisks2: no drives, and the app can say drives need the udisks2 package",
               p.needs_udisks () && place_names (p.list ()).has_suffix ("File system, Trash")
               && Places.NEEDS_UDISKS == "Drives need the udisks2 package.", place_names (p.list ()));
    }

    void drives_differ () {
        Files.Drive[] list = {};
        for (var i = 0; i < 9; i++) {   // the first two alike, each other one off in one thing
            var d = new Files.Drive ();
            d.id = i == 2 ? "sdc1" : "sdb1";
            d.device = i == 3 ? "/dev/sdc1" : "/dev/sdb1";
            d.label = i == 4 ? "OTHER" : "STICK";
            d.size = i == 5 ? 2000 : 1000;
            d.mount_point = i == 6 ? "/run/media/test/STICK" : null;
            d.drive_id = i == 7 ? "Other" : "Stick";
            d.can_power_off = i != 8;
            list += d;
        }
        string[] off = {};
        for (var i = 1; i < list.length; i++)
            if (list[0].same (list[i]) != (i == 1))
                off += i.to_string ();
        check ("a drive is the same until anything of it changes: what it is, its name, its size, where it's mounted", off.length == 0,
               joined (off));
    }

    // ── A fake udisks2, on the checks' own bus ──

    [DBus (name = "org.freedesktop.UDisks2.Error")]
    public errordomain FakeUdisksError {
        [DBus (name = "DeviceBusy")]
        DEVICE_BUSY,
        [DBus (name = "AlreadyMounted")]
        ALREADY_MOUNTED
    }

    /* What udisks2's objects hold: path → interface → property → value. */
    class FakeUdisks : Object {
        public HashTable<string, HashTable<string, HashTable<string, Variant>>> objects =
            new HashTable<string, HashTable<string, HashTable<string, Variant>>> (str_hash, str_equal);
        public string[] calls = {};
        public bool busy = false;
        public uint slow = 0;   // ms an unmount takes
        public string? meanwhile = null;   // where something else mounts a drive just before Files does
        public DBusConnection conn;
        public FakeManager manager;

        public void changed (string path, string iface, string key, Variant value) {
            objects[path][iface][key] = value;
            var props = new VariantBuilder (new VariantType ("a{sv}"));
            props.add ("{sv}", key, value);
            try {
                conn.emit_signal (null, path, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                  new Variant ("(sa{sv}as)", iface, props, new VariantBuilder (new VariantType ("as"))));
            } catch (GLib.Error e) {
            }
        }
    }

    [DBus (name = "org.freedesktop.DBus.ObjectManager")]
    class FakeManager : Object {
        public weak FakeUdisks state;

        public HashTable<ObjectPath, HashTable<string, HashTable<string, Variant>>> get_managed_objects () throws GLib.Error {
            var out_t = new HashTable<ObjectPath, HashTable<string, HashTable<string, Variant>>> (str_hash, str_equal);
            foreach (var path in state.objects.get_keys ())
                out_t[new ObjectPath (path)] = state.objects[path];
            return out_t;
        }

        public signal void interfaces_added (ObjectPath object_path, HashTable<string, HashTable<string, Variant>> interfaces);
    }

    [DBus (name = "org.freedesktop.UDisks2.Filesystem")]
    class FakeFilesystem : Object {
        public weak FakeUdisks state;
        public string path;

        public string mount (HashTable<string, Variant> options) throws GLib.Error {
            state.calls += "Mount " + path;
            if (state.meanwhile != null) {
                state.changed (path, "org.freedesktop.UDisks2.Filesystem", "MountPoints", mount_points (state.meanwhile));
                throw new FakeUdisksError.ALREADY_MOUNTED ("Device is already mounted");
            }
            var label = state.objects[path]["org.freedesktop.UDisks2.Block"]["IdLabel"].get_string ();
            var where = "/run/media/test/" + label;
            state.changed (path, "org.freedesktop.UDisks2.Filesystem", "MountPoints", mount_points (where));
            return where;
        }

        public async void unmount (HashTable<string, Variant> options) throws GLib.Error {
            state.calls += "Unmount " + path;
            if (state.slow > 0) {   // still writing what was copied
                Timeout.add (state.slow, unmount.callback);
                yield;
            }
            if (state.busy)
                throw new FakeUdisksError.DEVICE_BUSY ("Error unmounting: target is busy");
            state.changed (path, "org.freedesktop.UDisks2.Filesystem", "MountPoints", mount_points (null));
        }
    }

    [DBus (name = "org.freedesktop.UDisks2.Drive")]
    class FakeDrive : Object {
        public weak FakeUdisks state;
        public string path;

        public void power_off (HashTable<string, Variant> options) throws GLib.Error {
            state.calls += "PowerOff " + path;
        }
    }

    Variant mount_points (string? where) {
        var b = new VariantBuilder (new VariantType ("aay"));
        if (where != null)
            b.add_value (new Variant.bytestring (where));
        return b.end ();
    }

    const string BLOCKS = "/org/freedesktop/UDisks2/block_devices/";
    const string DRIVES = "/org/freedesktop/UDisks2/drives/";

    HashTable<string, HashTable<string, Variant>> block_object (string dev, string label, uint64 size, bool system,
                                                                bool ignore, string drive, bool fs, string? mounted) {
        var b = new HashTable<string, Variant> (str_hash, str_equal);
        b["Device"] = new Variant.bytestring ("/dev/" + dev);
        b["PreferredDevice"] = new Variant.bytestring ("/dev/" + dev);
        b["IdLabel"] = new Variant.string (label);
        b["Size"] = new Variant.uint64 (size);
        b["HintSystem"] = new Variant.boolean (system);
        b["HintIgnore"] = new Variant.boolean (ignore);
        b["Drive"] = new Variant.object_path (drive);
        var ifaces = new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
        ifaces["org.freedesktop.UDisks2.Block"] = b;
        if (fs) {
            var f = new HashTable<string, Variant> (str_hash, str_equal);
            f["MountPoints"] = mount_points (mounted);
            ifaces["org.freedesktop.UDisks2.Filesystem"] = f;
        }
        return ifaces;
    }

    HashTable<string, HashTable<string, Variant>> drive_object (bool can_power_off) {
        var d = new HashTable<string, Variant> (str_hash, str_equal);
        d["CanPowerOff"] = new Variant.boolean (can_power_off);
        d["Removable"] = new Variant.boolean (true);
        var ifaces = new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
        ifaces["org.freedesktop.UDisks2.Drive"] = d;
        return ifaces;
    }

    void add_object (FakeUdisks state, string path, HashTable<string, HashTable<string, Variant>> ifaces) throws GLib.Error {
        state.objects[path] = ifaces;
        if (ifaces.contains ("org.freedesktop.UDisks2.Filesystem")) {
            var fs = new FakeFilesystem ();
            fs.state = state;
            fs.path = path;
            state.conn.register_object (path, fs);
            fakes.add (fs);
        }
        if (ifaces.contains ("org.freedesktop.UDisks2.Drive")) {
            var d = new FakeDrive ();
            d.state = state;
            d.path = path;
            state.conn.register_object (path, d);
            fakes.add (d);
        }
    }

    GenericArray<Object> fakes;

    /* A dbus-daemon of the checks' own (tests/bus.conf: nothing can be started on it). */
    string? own_bus (string tree, out Pid pid) {
        pid = 0;
        if (Environment.find_program_in_path ("dbus-daemon") == null)
            return null;
        int out_fd;
        try {
            Process.spawn_async_with_pipes (null, {"dbus-daemon", "--config-file=" + Path.build_filename (tree, "tests/bus.conf"),
                                                   "--nofork", "--print-address=1"},
                                            null, SpawnFlags.SEARCH_PATH | SpawnFlags.STDERR_TO_DEV_NULL,
                                            null, out pid, null, out out_fd, null);
        } catch (SpawnError e) {
            return null;
        }
        try {
            var input = new DataInputStream (new UnixInputStream (out_fd, true));
            var line = input.read_line ();
            return line != null && line.strip () != "" ? line.strip () : null;
        } catch (GLib.Error e) {
            return null;
        }
    }

    Files.Drive[] wait_drives (DriveSource s, int want, int ms) {
        until (() => s.drives ().length == want, ms);
        return s.drives ();
    }

    string drive_names (Files.Drive[] list) {
        string[] n = {};
        foreach (var d in list)
            n += "%s %s %s".printf (d.name, d.device, d.mount_point ?? "-");
        return string.joinv (", ", n);
    }

    void udisks (string tree) throws GLib.Error {
        Pid pid;
        var address = own_bus (tree, out pid);
        if (address == null) {
            stdout.puts ("# no dbus-daemon here: udisks2's drives aren't checked, only the fake source's\n");
            return;
        }
        fakes = new GenericArray<Object> ();
        var flags = DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION;
        var client = new DBusConnection.for_address_sync (address, flags);
        var service = new DBusConnection.for_address_sync (address, flags);
        var src = new UDisks.on (client);
        until (() => src.missing, 3000);
        var p = new Places (src);
        check ("udisks2 that isn't on the bus: no drives, and the udisks2 package is asked for",
               p.needs_udisks () && src.drives ().length == 0);

        var state = new FakeUdisks ();
        state.conn = service;
        var manager = new FakeManager ();
        manager.state = state;
        state.manager = manager;
        service.register_object ("/org/freedesktop/UDisks2", manager);
        add_object (state, DRIVES + "SanDisk", drive_object (true));
        add_object (state, DRIVES + "Disk", drive_object (false));
        add_object (state, BLOCKS + "sdb1", block_object ("sdb1", "SANDISK", 16000000000, false, false, DRIVES + "SanDisk", true, null));
        add_object (state, BLOCKS + "sdc1", block_object ("sdc1", "", 2000000000, false, false, DRIVES + "Disk", true, "/run/media/test/x"));
        add_object (state, BLOCKS + "nvme0n1p2", block_object ("nvme0n1p2", "root", 500000000000, true, false, "/", true, "/"));
        add_object (state, BLOCKS + "sdd1", block_object ("sdd1", "RECOVERY", 1000000000, false, true, "/", true, null));
        add_object (state, BLOCKS + "sdb", block_object ("sdb", "", 16000000000, false, false, DRIVES + "SanDisk", false, null));
        var told = 0;
        src.changed.connect (() => told++);
        service.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                           new Variant ("(su)", UDisks.NAME, 0), null, DBusCallFlags.NONE, 2000);
        var found = wait_drives (src, 2, 3000);
        check ("udisks2's drives are listed: filesystems that aren't the system's own or hidden, by label or size",
               sp (drive_names (found)) == "2.0 GB drive /dev/sdc1 /run/media/test/x, SANDISK /dev/sdb1 -" && !src.missing
               && found.length == 2 && found[1].can_power_off && found[1].drive_id == DRIVES + "SanDisk"
               && !found[0].can_power_off,
               drive_names (found));
        if (found.length != 2) {
            Posix.kill (pid, Posix.Signal.TERM);
            return;
        }
        var stick = found[1];
        string? where = null;
        string? error = null;
        var done = false;
        p.mount.begin (stick, (o, r) => {
            try {
                where = p.mount.end (r);
            } catch (DriveError e) {
                error = e.message;
            }
            done = true;
        });
        until (() => done, 5000);
        var now = src.drives ();
        check ("a drive is mounted through udisks2 (Filesystem.Mount) and its mount point follows",
               where == "/run/media/test/SANDISK" && error == null && joined (state.calls) == "Mount " + BLOCKS + "sdb1"
               && now.length == 2 && now[1].mount_point == "/run/media/test/SANDISK",
               "%s %s %s %s".printf (where ?? "null", error ?? "", joined (state.calls), drive_names (now)));
        state.busy = true;
        state.calls = {};
        done = false;
        p.unmount.begin (now[1], (o, r) => {
            try {
                p.unmount.end (r);
            } catch (DriveError e) {
                error = e.message;
            }
            done = true;
        });
        until (() => done, 5000);
        check ("udisks2's own errors come out in words (a drive in use)",
               error == "Couldn't unmount SANDISK: something is still using it. Close it, then try again.", error ?? "");
        state.busy = false;
        src.mount_wait = 100;   // what a mount may take. An unmount writes out all that was copied first
        state.slow = 400;
        done = false;
        error = null;
        p.unmount.begin (src.drives ()[1], (o, r) => {
            try {
                p.unmount.end (r);
            } catch (DriveError e) {
                error = e.message;
            }
            done = true;
        });
        until (() => done, 5000);
        check ("an unmount takes as long as it takes: a slow stick isn't one that didn't answer", done && error == null, error ?? "");
        src.mount_wait = 120000;
        state.slow = 0;
        state.changed (BLOCKS + "sdb1", "org.freedesktop.UDisks2.Filesystem", "MountPoints", mount_points ("/run/media/x/SANDISK"));
        until (() => src.drives ()[1].mount_point != null, 5000);
        state.calls = {};
        done = false;
        error = null;
        p.power_off.begin (src.drives ()[1], (o, r) => {
            try {
                p.power_off.end (r);
            } catch (DriveError e) {
                error = e.message;
            }
            done = true;
        });
        until (() => done, 5000);
        check ("powering off unmounts first (Filesystem.Unmount, then Drive.PowerOff)",
               error == null && joined (state.calls) == "Unmount %ssdb1 | PowerOff %sSanDisk".printf (BLOCKS, DRIVES)
               && src.drives ()[1].mount_point == null,
               (error ?? "") + " " + joined (state.calls));
        state.meanwhile = "/run/media/other/SANDISK";
        done = false;
        p.mount.begin (src.drives ()[1], (o, r) => {
            try {
                where = p.mount.end (r);
            } catch (DriveError e) {
                error = e.message;
            }
            done = true;
        });
        until (() => done, 5000);
        check ("a drive something else has just mounted opens where that is, not where another drive is",
               done && error == null && where == "/run/media/other/SANDISK", (error ?? "") + " " + (where ?? "null"));
        state.meanwhile = null;
        // a stick with three filesystems on it
        add_object (state, DRIVES + "Big", drive_object (true));
        string[] parts = {};
        foreach (var n in new string[] {"sdf1", "sdf2", "sdf3"}) {
            var part = block_object (n, n.up (), 1000000000, false, false, DRIVES + "Big", true, "/run/media/test/" + n);
            add_object (state, BLOCKS + n, part);
            manager.interfaces_added (new ObjectPath (BLOCKS + n), part);
            parts += "Unmount " + BLOCKS + n;
        }
        found = wait_drives (src, 5, 3000);
        state.calls = {};
        done = false;
        error = null;
        foreach (var d in found)
            if (d.label == "SDF1")
                p.power_off.begin (d, (o, r) => {
                    try {
                        p.power_off.end (r);
                    } catch (DriveError e) {
                        error = e.message;
                    }
                    done = true;
                });
        until (() => done, 5000);
        parts += "PowerOff %sBig".printf (DRIVES);
        check ("powering off a stick with three filesystems unmounts each of them first",
               done && error == null && joined (state.calls) == joined (parts), (error ?? "") + " " + joined (state.calls));
        foreach (var n in new string[] {"sdf1", "sdf2", "sdf3"})
            state.objects.remove (BLOCKS + n);
        src.refresh.begin ();
        wait_drives (src, 2, 3000);
        told = 0;
        var ifaces = block_object ("sde1", "CARD", 64000000000, false, false, "/", true, null);
        add_object (state, BLOCKS + "sde1", ifaces);
        manager.interfaces_added (new ObjectPath (BLOCKS + "sde1"), ifaces);
        var more = wait_drives (src, 3, 3000);
        check ("a drive plugged in shows up by itself", more.length == 3 && more[1].name == "CARD" && told >= 1,
               "told %d: %s".printf (told, drive_names (more)));
        check ("one on no stick or disk of its own (udisks2 says /) has none to power off",
               more.length == 3 && more[1].drive_id == null && !more[1].can_power_off, more.length == 3 ? more[1].drive_id : "");

        told = 0;
        state.objects.remove (BLOCKS + "sdb1");   // the last of them
        src.refresh.begin ();
        more = wait_drives (src, 2, 3000);
        check ("a drive pulled out is told too, the last in the list as well", told == 1 && more.length == 2,
               "told %d: %s".printf (told, drive_names (more)));

        string[] turns = {"ReleaseName", "RequestName"};
        var stops = false;
        foreach (var turn in turns) {
            service.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", turn,
                               turn == "RequestName" ? new Variant ("(su)", UDisks.NAME, 0) : new Variant ("(s)", UDisks.NAME),
                               null, DBusCallFlags.NONE, 2000);
            if (turn == "ReleaseName")
                stops = until (() => src.missing && src.drives ().length == 0, 3000);
        }
        more = wait_drives (src, 2, 3000);
        check ("udisks2 that stops takes its drives along, and they're back when it starts again (installed meanwhile, say)",
               stops && more.length == 2 && !src.missing, "stopped %s: %s".printf (stops.to_string (), drive_names (more)));
        Posix.kill (pid, Posix.Signal.TERM);
    }

    // ── The clipboard ──

    void clipboard () {
        var log = Path.build_filename (tmp, "clip.log");
        var held = Path.build_filename (tmp, "clipboard");   // what the stand-in clipboard holds: TYPE files
        mkdir (held);
        // wl-copy: writes down how it was run, and holds what it was given (as the real one serves it)
        stand_in ("wl-copy", "echo \"wl-copy $*\" >> \"%s\"\n".printf (log)
                  + "if [ \"$1\" = --clear ]; then rm -f \"%s\"/*; exit 0; fi\n".printf (held)
                  + "[ -f \"%s/late\" ] && sleep 0.2\n".printf (tmp)
                  + "rm -f \"%s\"/*; cat > \"%s/text_uri-list\"\n".printf (held, held)
                  + "[ -f \"%s/lingers\" ] && exec sleep 3\n".printf (tmp));
        // wl-paste: --list-types lists what it holds; --type T prints it; nothing held: exit 1
        stand_in ("wl-paste", "echo \"wl-paste $*\" >> \"%s\"\n".printf (log)
                  + "[ -f \"%s/slow\" ] && exec sleep 5\n".printf (tmp)
                  + "set -- $*\n"
                  + "if [ \"$1\" = --list-types ]; then\n"
                  + "  ls \"%s\" | sed 's|_|/|' | grep . || { echo 'Nothing is copied' >&2; exit 1; }\n".printf (held)
                  + "  exit 0\nfi\n"
                  + "for t; do last=$t; done\n"
                  + "cat \"%s/$(echo \"$last\" | sed 's|/|_|')\"\n".printf (held)
                  + "[ ! -f \"%s/breaks\" ]\n".printf (tmp));
        foreach (var cmd in new string[] {"wl-copy", "wl-paste"})   // never the real ones: your clipboard stays yours
            if (Environment.find_program_in_path (cmd) != Path.build_filename (bins, cmd)) {
                check ("the clipboard's checks run on stand-ins", false, cmd + " isn't the stand-in");
                return;
            }
        var a = Path.build_filename (home, "a b.txt");
        var b = Path.build_filename (home, "c.txt");
        var clip = new Clip ();
        write (Path.build_filename (tmp, "lingers"), "");   // this wl-copy stays a while, serving
        var started = get_monotonic_time ();
        clip.copy ({a, b});
        var took = get_monotonic_time () - started;
        until (() => read (Path.build_filename (held, "text_uri-list")) != "", 2000);
        until (() => read (Path.build_filename (held, "text_uri-list")).has_suffix ("c.txt\r\n"), 2000);
        spin (50);   // it's past its look at "lingers"
        FileUtils.unlink (Path.build_filename (tmp, "lingers"));
        var uris = read (Path.build_filename (held, "text_uri-list"));
        check ("copied files go on the desktop's clipboard too, as file URIs (wl-copy --type text/uri-list), without waiting for it",
               read (log).strip () == "wl-copy --type text/uri-list"
               && uris == "file://%s/a%%20b.txt\r\nfile://%s/c.txt\r\n".printf (home, home) && took < 1500000,
               "%lld ms ".printf (took / 1000) + read (log) + uris);
        var p = paste (clip);
        check ("Files' own copy pastes as a copy", joined (p.paths) == a + " | " + b && !p.cut && p.from_desktop,
               joined (p.paths));

        FileUtils.unlink (log);
        clip.cut ({a});
        // the cut's own list, not the copy's still there before it
        until (() => read (Path.build_filename (held, "text_uri-list")) == "file://%s/a%%20b.txt\r\n".printf (home), 2000);
        p = paste (clip);
        var first = p.cut && joined (p.paths) == a;
        clip.pasted (p);
        // cleared, not only asked to be: wl-copy writes its line before it lets go of the files
        until (() => "--clear" in read (log) && !FileUtils.test (Path.build_filename (held, "text_uri-list"), FileTest.EXISTS), 2000);
        var again = paste (clip);
        check ("what Files cut pastes as a move, once (then the clipboard is cleared)",
               first && "wl-copy --clear" in read (log) && again.empty && !again.cut && !clip.has_own,
               "%s; then %s; %s".printf (joined (p.paths), joined (again.paths), read (log)));

        // pasted before wl-copy has the clipboard: what it still holds is older
        remove_tree (held);
        mkdir (held);
        write (Path.build_filename (held, "text_uri-list"), "file:///srv/older\n");
        write (Path.build_filename (tmp, "late"), "");
        clip.copy ({b});
        p = paste (clip);
        until (() => read (Path.build_filename (held, "text_uri-list")).has_suffix ("c.txt\r\n"), 2000);
        FileUtils.unlink (Path.build_filename (tmp, "late"));
        check ("a paste right after a copy pastes that copy", joined (p.paths) == b, joined (p.paths));
        spin (350);

        // something else is copied while the cut files are still being moved
        FileUtils.unlink (log);
        clip.cut ({a});
        until (() => read (Path.build_filename (held, "text_uri-list")) == "file://%s/a%%20b.txt\r\n".printf (home), 2000);
        p = paste (clip);
        remove_tree (held);
        mkdir (held);
        write (Path.build_filename (held, "text_plain"), "copied since\n");
        FileUtils.unlink (log);
        clip.pasted (p);
        until (() => "--list-types" in read (log), 2000);
        spin (200);
        check ("what's copied while cut files are being moved stays on the clipboard when the move ends",
               p.cut && read (Path.build_filename (held, "text_plain")) == "copied since\n" && !clip.has_own, read (log));
        // …and so do the same files, copied again
        clip.cut ({a});
        until (() => read (Path.build_filename (held, "text_uri-list")) == "file://%s/a%%20b.txt\r\n".printf (home), 2000);
        p = paste (clip);
        FileUtils.unlink (log);
        clip.pasted (p);
        clip.copy ({a});
        until (() => "--list-types" in read (log), 2000);
        spin (300);
        check ("…and so do the same files when they're copied again meanwhile", p.cut && !("--clear" in read (log))
               && read (Path.build_filename (held, "text_uri-list")) != "", read (log));
        remove_tree (held);
        mkdir (held);

        // another app's files
        write (Path.build_filename (held, "text_uri-list"), "# a comment\r\nfile:///srv/one\r\nfile://localhost/srv/two%20x\r\n");
        p = paste (clip);
        check ("another app's copied files paste as a copy (text/uri-list)",
               joined (p.paths) == "/srv/one | /srv/two x" && !p.cut && p.from_desktop && p.problem == null, joined (p.paths));
        remove_tree (held);
        mkdir (held);
        write (Path.build_filename (held, "x-special_gnome-copied-files"), "cut\nfile:///srv/moved\n");
        write (Path.build_filename (held, "text_uri-list"), "file:///srv/moved\n");
        p = paste (clip);
        check ("a file manager's cut files paste as a move (x-special/gnome-copied-files)",
               joined (p.paths) == "/srv/moved" && p.cut && p.problem == null, joined (p.paths) + " " + (p.problem ?? ""));
        write (Path.build_filename (held, "x-special_gnome-copied-files"), "copy\nfile:///srv/copied\n");
        p = paste (clip);
        check ("…and its copied ones as a copy", joined (p.paths) == "/srv/copied" && !p.cut && p.problem == null,
               joined (p.paths) + " " + (p.problem ?? ""));
        remove_tree (held);
        mkdir (held);
        write (Path.build_filename (held, "text_uri-list"), "https://example.org/x\nfile:///srv/ok\nsftp://host/y\n");
        p = paste (clip);
        var one = Clip.from_text ("https://example.org/x\n", false);
        check ("only files on this computer are pasted: the rest are refused, in words",
               joined (p.paths) == "/srv/ok" && p.problem == "Couldn't paste 2 of them: Files pastes only files on this computer."
               && one.empty && one.problem == "Couldn't paste https://example.org/x: Files pastes only files on this computer."
               && Clip.local_path ("file://elsewhere.example/srv/x") == null,
               (p.problem ?? "") + " / " + (one.problem ?? ""));
        remove_tree (held);
        mkdir (held);
        clip.copy ({b});
        until (() => read (Path.build_filename (held, "text_uri-list")) != "", 2000);
        spin (350);   // past the moment in which a paste takes Files' own list without asking (Clip.on_its_way)
        remove_tree (held);
        mkdir (held);
        write (Path.build_filename (held, "text_plain"), "just words\n");
        p = paste (clip);
        check ("with no files on the desktop's clipboard, Files' own list pastes", joined (p.paths) == b && !p.from_desktop,
               joined (p.paths));
        write (Path.build_filename (tmp, "slow"), "");
        started = get_monotonic_time ();
        p = paste (clip);
        took = get_monotonic_time () - started;
        FileUtils.unlink (Path.build_filename (tmp, "slow"));
        check ("a clipboard that doesn't answer doesn't hold Files up", took > 100000 && took < 1500000 && joined (p.paths) == b,
               "%lld ms".printf (took / 1000));
        write (Path.build_filename (held, "text_uri-list"), "file:///srv/half\n");
        write (Path.build_filename (tmp, "breaks"), "");
        p = paste (clip);
        FileUtils.unlink (Path.build_filename (tmp, "breaks"));
        check ("what wl-paste wrote before it failed isn't pasted", joined (p.paths) == b && !p.from_desktop, joined (p.paths));
        var display = Environment.get_variable ("WAYLAND_DISPLAY");
        Environment.unset_variable ("WAYLAND_DISPLAY");
        FileUtils.unlink (log);
        var plain = new Clip ();
        plain.copy ({a});
        p = paste (plain);
        spin (100);
        check ("outside Wayland only Files' own list is used (wl-copy and wl-paste never run)",
               read (log) == "" && joined (p.paths) == a, read (log));
        plain.cut ({a});
        p = paste (plain);
        plain.copy ({b});   // while a is being moved
        plain.pasted (p);
        var later = paste (plain);
        plain.cut ({a});
        plain.pasted (paste (plain));
        check ("…what's copied while cut files are being moved stays there too, and a cut pastes once",
               joined (later.paths) == b && !later.cut && paste (plain).empty, joined (later.paths));
        Environment.set_variable ("WAYLAND_DISPLAY", display, true);
    }

    Pasted paste (Clip clip) {
        Pasted? got = null;
        clip.paste.begin ((o, r) => got = clip.paste.end (r));
        until (() => got != null, 5000);
        return got ?? new Pasted ();
    }

    // ── What Files remembers ──

    void remembering () {
        var state_dir = Path.build_filename (tmp, "state");
        var pics = mkdir (Path.build_filename (home, "Pictures"));
        var deep = mkdir (Path.build_filename (home, "a"));
        var first = State.load ();
        check ("the first time, both panes are home and hidden files hidden",
               first.left == home && first.right == home && !first.hidden, first.left + " " + first.right);
        var s = new State ();
        s.left = pics;
        s.right = TRASH;
        s.hidden = true;
        try {
            s.save ();
        } catch (GLib.Error e) {
            check ("state is saved", false, e.message);
        }
        var file = Path.build_filename (state_dir, "rice", "files");
        var text = read (file);
        var back = State.load ();
        string[] left_over = {};
        try {
            var d = Dir.open (Path.build_filename (state_dir, "rice"));
            string? n;
            while ((n = d.read_name ()) != null)
                left_over += n;
        } catch (FileError e) {
        }
        check ("both panes' folders and hidden on/off are remembered, as plain lines in ~/.local/state/rice/files",
               text == "left=%s\nright=trash:///\nhidden=yes\n".printf (pics) && back.left == pics && back.right == TRASH
               && back.hidden && joined (left_over) == "files" && State.file () == file,
               text + " " + joined (left_over));
        write (file, "left=%s/b/c\nright=/nowhere/at/all\nhidden=no\nlater=kept\n".printf (deep));
        var fell = State.load ();
        check ("a remembered folder that's gone opens its nearest folder that's there",
               fell.left == deep && fell.right == "/" && !fell.hidden, fell.left + " " + fell.right);
        var odd = new State ();
        odd.left = home + "/two\nlines";
        check ("a folder whose name breaks a line isn't written as two", odd.text ().split ("\n").length == 4, odd.text ());
        Environment.unset_variable ("XDG_STATE_HOME");
        var fallback = State.file ();
        Environment.set_variable ("XDG_STATE_HOME", state_dir, true);
        check ("without XDG_STATE_HOME it's ~/.local/state/rice/files", fallback == home + "/.local/state/rice/files", fallback);
    }

    // ── Opening ──

    AppInfo? held_app;
    string[] started_argv;
    string started_folder;
    int starts = 0;

    void opening () {
        var apps = Path.build_filename (tmp, "share", "applications");
        write (Path.build_filename (apps, "viewer.desktop"),
               "[Desktop Entry]\nType=Application\nName=Viewer\nExec=viewer --title=%c %f\nMimeType=image/png;\n");
        write (Path.build_filename (apps, "editor.desktop"),
               "[Desktop Entry]\nType=Application\nName=Editor\nExec=nvim %F\nTerminal=true\n"
               + "MimeType=text/plain;application/x-shellscript;text/x-shellscript;\n");
        write (Path.build_filename (tmp, "config", "mimeapps.list"),
               "[Default Applications]\nimage/png=viewer.desktop\ntext/plain=editor.desktop\n"
               + "application/x-shellscript=editor.desktop\ntext/x-shellscript=editor.desktop\n");
        // GLib lists an app only when its command is there: stand-ins, which say if they ever run
        var ran = Path.build_filename (tmp, "apps-ran");
        foreach (var name in new string[] {"viewer", "nvim", "codes", "activated"})
            stand_in (name, "echo \"%s $*\" >> \"%s\"\n".printf (name, ran));
        var dir = mkdir (Path.build_filename (home, "open"));
        write (Path.build_filename (dir, "photo.png"), "\x89PNG\r\n\x1a\n");
        write (Path.build_filename (dir, "README"), "plain words\n");
        write (Path.build_filename (dir, "script.sh"), "#!/bin/sh\ntouch \"%s/RAN\"\n".printf (dir), 0755);
        uint8[] blob = {0, 1, 2, 3, 0xff, 0, 0xfe, 7};
        try {
            FileUtils.set_data (Path.build_filename (dir, "thing.xyzzy"), blob);
            uint8[] prog;
            FileUtils.get_data ("/bin/true", out prog);
            FileUtils.set_data (Path.build_filename (dir, "myprog"), prog);
        } catch (FileError e) {
        }
        Posix.chmod (Path.build_filename (dir, "myprog"), 0755);
        mkdir (Path.build_filename (dir, "sub"));
        FileUtils.symlink ("gone.txt", Path.build_filename (dir, "dead"));
        var f = new Folder (dir);
        f.load ();
        var o = new Opener ();
        o.start = (argv, folder) => {
            FilesCoreTest.started_argv = argv;
            FilesCoreTest.started_folder = folder;
            FilesCoreTest.starts++;
        };
        o.run = (argv, folder) => {
            FilesCoreTest.started_argv = argv;
            FilesCoreTest.started_folder = folder;
            return 0;
        };

        var sub = o.open (named (f, "sub"));
        check ("Enter on a folder goes in (the pane's job: nothing starts)", sub.how == How.FOLDER && starts == 0);
        var png = o.open (named (f, "photo.png"));
        check ("a file opens in its default app, on its own, with the file, in its folder",
               png.how == How.APP && starts == 1 && joined (started_argv) == "viewer | --title=Viewer | " + dir + "/photo.png"
               && started_folder == dir && png.app != null && png.app.get_id () == "viewer.desktop",
               "%d %s %s".printf (png.how, joined (started_argv), png.problem ?? ""));
        var readme = o.open (named (f, "README"));
        check ("a terminal app runs in Files' own terminal (no new window): the app gives it back, then takes it again",
               readme.how == How.TERMINAL && starts == 1 && joined (readme.argv) == "nvim | " + dir + "/README"
               && is_terminal_app (readme.app) && o.run_here (readme) == 0 && joined (started_argv) == joined (readme.argv),
               "%d %s %s".printf (readme.how, joined (readme.argv), readme.problem ?? ""));
        var script = o.open (named (f, "script.sh"));
        spin (100);
        check ("a script is opened in its app, never run",
               script.how == How.TERMINAL && joined (script.argv) == "nvim | " + dir + "/script.sh"
               && !FileUtils.test (Path.build_filename (dir, "RAN"), FileTest.EXISTS) && named (f, "script.sh").executable,
               "%d %s".printf (script.how, joined (script.argv)));
        string[] empty_types = {};
        foreach (var n in new string[] {"empty.txt", "empty", "empty.png"}) {
            write (Path.build_filename (dir, n), "");
            empty_types += sniffed_type (Path.build_filename (dir, n));
        }
        check ("a file with nothing in it yet opens as what its name says, else as text",
               joined (empty_types) == "text/plain | text/plain | image/png", joined (empty_types));
        var none = o.open (named (f, "thing.xyzzy"));
        check ("a file no app opens says so, and what to do",
               none.how == How.NONE && none.problem == "No app opens .xyzzy files. Install one that does, then try again."
               && starts == 1, none.problem ?? "");
        var prog = o.open (named (f, "myprog"));
        check ("a program isn't run: Files says to run it in a terminal",
               prog.how == How.NONE && prog.problem == "myprog is a program. Run it in a terminal." && starts == 1,
               prog.problem ?? "");
        var dead = o.open (named (f, "dead"));
        check ("a broken link says where it led", dead.how == How.NONE && dead.problem == "dead leads to gone.txt, which isn't there.",
               dead.problem ?? "");
        check ("no app ever started in these checks", read (ran) == "", read (ran));
        check ("with no ending, the name is said", no_app_text ("Makefile2") == "No app opens Makefile2. Install one that does, then try again.");

        o.run = (argv, folder) => {
            throw new SpawnError.NOENT ("nvim isn't installed");
        };
        check ("a terminal app that can't start: which file, which app and why", o.run_here (readme) == -1
               && readme.problem == "Couldn't open README with Editor: nvim isn't installed.", readme.problem);

        // the signals the terminal sends Files too, let by only while the app runs
        var ours = ignored ("/proc/self/status");
        var its = Path.build_filename (tmp, "its-status");
        var meanwhile = Path.build_filename (tmp, "ours-meanwhile");
        var ran_well = false;
        try {
            ran_well = run_in_terminal ({"sh", "-c", "grep SigIgn /proc/self/status > \"$1\"; grep SigIgn /proc/$PPID/status > \"$2\"", "sh", its, meanwhile}, dir) == 0;
        } catch (GLib.Error e) {
        }
        uint64 keys = 1 << (Posix.Signal.INT - 1) | 1 << (Posix.Signal.QUIT - 1);
        check ("Ctrl + C and Ctrl + \\ are an app's in the terminal, and Files' again once it ended",
               ran_well && (ours & keys) == 0 && (ignored (its) & keys) == 0 && (ignored (meanwhile) & keys) == keys && ignored ("/proc/self/status") == ours,
               "%s, %llx, %llx, %llx, %llx".printf (ran_well.to_string (), ours, ignored (its), ignored (meanwhile), ignored ("/proc/self/status")));

        // started for real, through setsid, with a stand-in app that writes its session down
        var out_file = Path.build_filename (tmp, "session");
        stand_in ("standin-app", "echo noise\nawk '{print $6}' /proc/$$/stat > \"%s\"\n".printf (out_file));
        try {
            Launch.detached ({"standin-app"}, dir);
        } catch (SpawnError e) {
        }
        until (() => read (out_file).strip () != "", 3000);
        var sid = read (out_file).strip ();
        check ("an app Files starts has a session of its own: closing the terminal doesn't close it",
               sid != "" && sid != ((int) Posix.getsid (0)).to_string (), "its session %s, ours %d".printf (sid, (int) Posix.getsid (0)));
        var real = new Opener ();
        held_app = new DesktopAppInfo ("viewer.desktop");   // read while its program is there
        real.default_for = (t) => FilesCoreTest.held_app;
        FileUtils.unlink (Path.build_filename (bins, "viewer"));
        var missing = real.open (named (f, "photo.png"));
        check ("an app that isn't installed any more says so", missing.how == How.NONE
               && missing.problem == "Couldn't open photo.png with Viewer: viewer isn't installed.", missing.problem ?? "");
    }

    /* The signals a process ignores, from its /proc status (all of them when it can't be read). */
    uint64 ignored (string status) {
        foreach (var line in read (status).split ("\n"))
            if (line.has_prefix ("SigIgn:"))
                return uint64.parse (line.substring (7).strip (), 16);
        return uint64.MAX;
    }

    void launching () {
        var path = Path.build_filename (tmp, "share", "applications", "codes.desktop");
        write (path, "[Desktop Entry]\nType=Application\nName=Codes\nIcon=codes-icon\n"
               + "Exec=codes --name=%c %i -f %f --all %F --uri %u %U --desktop %k 100%% %d %D %n %N %v %m\n");
        var app = new DesktopAppInfo.from_filename (path);
        string[] with_files = {};
        string[] without = {};
        try {
            with_files = Launch.command (app, {"/srv/a b", "/srv/c"});
            without = Launch.command (app);
        } catch (ShellError e) {
        }
        check ("an app's command fills in its field codes (the files, its name, icon and desktop file), as the spec says",
               joined (with_files) == "codes | --name=Codes | --icon | codes-icon | -f | /srv/a b | --all | /srv/a b | /srv/c"
               + " | --uri | file:///srv/a%20b | file:///srv/a%20b | file:///srv/c | --desktop | " + path + " | 100%"
               && joined (without) == "codes | --name=Codes | --icon | codes-icon | -f | --all | --uri | --desktop | " + path + " | 100%",
               joined (with_files) + " /// " + joined (without));
        write (path, "[Desktop Entry]\nType=Application\nName=Codes\nExec=sh -c \"app %f\"\n");
        try {
            without = Launch.command (new DesktopAppInfo.from_filename (path));
        } catch (ShellError e) {
        }
        check ("…a file code with more in its argument leaves the rest when there are no files", joined (without) == "sh | -c | app ",
               joined (without));
        var dbus = Path.build_filename (tmp, "share", "applications", "activated.desktop");
        write (dbus, "[Desktop Entry]\nType=Application\nName=Activated\nDBusActivatable=true\nExec=activated %U\n");
        string[] gio = {};
        try {
            gio = Launch.command (new DesktopAppInfo.from_filename (dbus), {"/srv/x"});
        } catch (ShellError e) {
        }
        check ("an app D-Bus starts is started by GIO (gio launch)", joined (gio) == "gio | launch | " + dbus + " | /srv/x",
               joined (gio));
        check ("an app that runs in a terminal opens in kitty when Super + E starts it, in the folder given",
               joined (Launch.in_kitty ({"yazi"}, "/srv")) == "kitty | --directory | /srv | -e | yazi");
    }

    int main (string[] args) {
        var tree = args.length > 1 ? args[1] : "";
        if (tree == "") {
            try {
                var exe = FileUtils.read_link ("/proc/self/exe");
                tree = Path.get_dirname (Path.get_dirname (Path.get_dirname (exe)));
            } catch (FileError e) {
                tree = ".";
            }
        }
        try {
            tmp = DirUtils.make_tmp ("files-core-XXXXXX");
        } catch (FileError e) {
            check ("a scratch folder for the checks", false, e.message);
            return 1;
        }
        // a world of the checks' own, before GLib reads any of it (it keeps its first answers)
        home = mkdir (Path.build_filename (tmp, "home"));
        bins = mkdir (Path.build_filename (tmp, "bin"));
        mkdir (Path.build_filename (tmp, "share"));
        mkdir (Path.build_filename (tmp, "empty"));
        mkdir (Path.build_filename (tmp, "data"));
        if (FileUtils.test ("/usr/share/mime", FileTest.IS_DIR))   // content types, but no apps of the system's
            FileUtils.symlink ("/usr/share/mime", Path.build_filename (tmp, "share", "mime"));
        foreach (var d in new string[] {"Desktop", "Documents", "Pictures"})
            mkdir (Path.build_filename (home, d));
        write (Path.build_filename (tmp, "config", "user-dirs.dirs"),
               "XDG_DESKTOP_DIR=\"$HOME/Desktop\"\nXDG_DOCUMENTS_DIR=\"$HOME/Documents\"\nXDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\n"
               + "XDG_MUSIC_DIR=\"$HOME/\"\nXDG_PICTURES_DIR=\"$HOME/Pictures\"\n");
        Environment.set_variable ("HOME", home, true);
        Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (tmp, "data"), true);
        Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (tmp, "config"), true);
        Environment.set_variable ("XDG_STATE_HOME", Path.build_filename (tmp, "state"), true);
        Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (tmp, "cache"), true);
        Environment.set_variable ("XDG_DATA_DIRS", Path.build_filename (tmp, "share"), true);
        Environment.set_variable ("XDG_CONFIG_DIRS", Path.build_filename (tmp, "empty"), true);
        Environment.set_variable ("PATH", bins + ":/usr/bin:/bin", true);
        Environment.set_variable ("WAYLAND_DISPLAY", "files-core-test", true);   // the stand-ins answer for it
        // no bus of the person's: the session and system buses point nowhere
        Environment.set_variable ("DBUS_SESSION_BUS_ADDRESS", "unix:path=" + Path.build_filename (tmp, "no-bus"), true);
        Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", "unix:path=" + Path.build_filename (tmp, "no-bus"), true);
        Environment.set_variable ("LC_ALL", "C.UTF-8", true);
        Intl.setlocale (LocaleCategory.ALL, "");
        Trash.mount_points = () => {   // the scratch home Trash only, never a drive's
            string[] none = {};
            return none;
        };

        folders ();
        big_folder ();
        watching ();
        trash_folder ();
        glyphs ();
        glyphs_in_font ();
        places ();
        try {
            drives_differ ();
            udisks (tree);
        } catch (GLib.Error e) {
            check ("udisks2 on the checks' own bus: the checks ran to the end", false, e.message);
        }
        clipboard ();
        remembering ();
        opening ();
        launching ();
        remove_tree (tmp);
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
