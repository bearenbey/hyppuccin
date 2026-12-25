/* The checks of the health check, the home cleanup and the shortcuts (tools/checkup.vala,
 * tools/cleanup.vala, tools/shortcuts.vala), for ./test: ./test quick's Health check,
 * Home cleanup, Shortcuts, Stock keys and Shortcut keys groups, and the parts of the
 * Settings shortcut and Undo checks that are about these modules. Each check is a line,
 * "PASS name" or "FAIL name<TAB>detail".
 *
 *   tools2-test TREE    TREE: the scratch copy, its rice.toml as shipped and its files
 *                       drawn (tests/lib.vala scratch_tree)
 *
 * Nothing real is read for a verdict or touched: the drives, the log and fwupd are
 * stand-ins, the home folder a temporary one, rice.toml the copy's; tmux, kitty and
 * Neovim (where they're installed) run with homes and sockets of their own. */

namespace Tools2Test {
string tree;
string tmp;   // the test's own folder, removed at the end
int failed = 0;
// Cleanup's paths are unowned: the strings they point at live here
string clean_log;
string clean_db;
string clean_flatpak;
string clean_more;
string checkup_log;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS %s\n", name);
    } else {
        print ("FAIL %s\t%s\n", name.replace ("\n", " "), (detail ?? "").make_valid ().replace ("\n", " ").replace ("\t", " "));
        failed++;
    }
    stdout.flush ();
}

// ── small helpers ──

void write (string path, string text) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        printerr ("tools2-test: %s\n", e.message);
    }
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

bool exists (string path) {
    Posix.Stat st;
    return Posix.lstat (path, out st) == 0;
}

string[] listdir (string path) {
    var names = new GenericArray<string> ();
    try {
        var dir = Dir.open (path);
        string? n;
        while ((n = dir.read_name ()) != null)
            names.add (n);
    } catch (FileError e) {
    }
    names.sort (strcmp);
    return names.data;
}

void remove_tree (string path) {
    Posix.Stat st;
    if (Posix.lstat (path, out st) != 0)
        return;
    if (Posix.S_ISDIR (st.st_mode))
        foreach (var n in listdir (path))
            remove_tree (path + "/" + n);
    if (Posix.S_ISDIR (st.st_mode))
        DirUtils.remove (path);
    else
        FileUtils.unlink (path);
}

/* A folder's files and folders copied, links followed. */
void copy_tree (string from, string to, string? leave_out = null) {
    DirUtils.create_with_parents (to, 0755);
    foreach (var n in listdir (from)) {
        if (n == leave_out)
            continue;
        var src = from + "/" + n;
        if (FileUtils.test (src, FileTest.IS_DIR)) {
            copy_tree (src, to + "/" + n, leave_out);
        } else if (FileUtils.test (src, FileTest.EXISTS)) {
            try {
                File.new_for_path (src).copy (File.new_for_path (to + "/" + n), FileCopyFlags.OVERWRITE);
            } catch (Error e) {
                printerr ("tools2-test: %s\n", e.message);
            }
        }
    }
}

string sha (string path) {
    uint8[] data;
    try {
        FileUtils.get_data (path, out data);
    } catch (FileError e) {
        return "";
    }
    return Checksum.compute_for_data (ChecksumType.SHA256, data);
}

string joined (string[] items, string sep = ", ") {
    return string.joinv (sep, items);
}

bool has (string[] list, string item) {
    foreach (var x in list)
        if (x == item)
            return true;
    return false;
}

string nul_log;   // PACMAN_LOG and LOG are unowned

/* A log's copy with NULs in front, as a power cut leaves them. */
void after_nuls (string from, string to) {
    try {
        uint8[] was;
        FileUtils.get_data (from, out was);
        var all = new ByteArray ();
        all.append (new uint8[64]);
        all.append ({'\n'});
        all.append (was);
        FileUtils.set_data (to, all.data);
    } catch (FileError e) {
        error ("tools2-test: %s", e.message);
    }
}

Json.Object obj (string json) {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (json);
    } catch (Error e) {
        error ("tools2-test: %s: %s", json, e.message);
    }
    return parser.get_root ().get_object ();
}

delegate int Body ();

/* Body in a process of its own, its stdout and stderr caught: → its exit status. The
 * commands end in Term.die (), which exits. */
int in_child (Body body, out string out_text, out string err_text) {
    int[] o = {0, 0};
    int[] e = {0, 0};
    Posix.pipe (o);
    Posix.pipe (e);
    stdout.flush ();
    stderr.flush ();
    var pid = Posix.fork ();
    if (pid == 0) {
        Posix.dup2 (o[1], 1);
        Posix.dup2 (e[1], 2);
        Posix.close (o[0]);
        Posix.close (e[0]);
        Posix.close (o[1]);
        Posix.close (e[1]);
        var code = body ();
        stdout.flush ();
        stderr.flush ();
        Posix._exit (code);
    }
    Posix.close (o[1]);
    Posix.close (e[1]);
    out_text = drain (o[0]);
    err_text = drain (e[0]);
    foreach (var l in err_text.split ("\n"))   // GLib's own words are no part of it: ./test looks for them
        if (" CRITICAL **" in l || "-CRITICAL **" in l)
            stderr.puts (l + "\n");
    int status;
    Posix.waitpid (pid, out status, 0);
    return Process.if_exited (status) ? Process.exit_status (status) : -1;
}

string drain (int fd) {
    var b = new StringBuilder ();
    var buf = new uint8[4096];
    ssize_t n;
    while ((n = Posix.read (fd, buf, buf.length)) > 0)
        b.append_len ((string) buf, n);
    Posix.close (fd);
    return b.str;
}

/* A command with an environment of its own, given `timeout` s: → its exit status, -1 when
 * it couldn't run or took too long. */
int run_env (string[] argv, string[]? env, out string out_text, out string err_text, int timeout = 20) {
    out_text = "";
    err_text = "";
    Pid pid;
    int out_fd, err_fd;
    try {
        Process.spawn_async_with_pipes (null, argv, env,
            SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD | SpawnFlags.LEAVE_DESCRIPTORS_OPEN, null, out pid, null, out out_fd, out err_fd);
    } catch (SpawnError e) {
        err_text = e.message;
        return -1;
    }
    var bufs = new StringBuilder[] {new StringBuilder (), new StringBuilder ()};
    int[] fds = {out_fd, err_fd};
    bool[] open = {true, true};
    var chunk = new uint8[65536];
    var end = get_monotonic_time () + timeout * TimeSpan.SECOND;
    var late = false;
    while (open[0] || open[1]) {
        var left = (int) ((end - get_monotonic_time ()) / 1000);
        if (left <= 0) {
            late = true;
            break;
        }
        Posix.pollfd[] polled = {};
        int[] which = {};
        for (var i = 0; i < 2; i++) {
            if (open[i]) {
                polled += Posix.pollfd () { fd = fds[i], events = Posix.POLLIN };
                which += i;
            }
        }
        if (Posix.poll (polled, left) <= 0)
            continue;
        for (var j = 0; j < polled.length; j++) {
            if (polled[j].revents == 0)
                continue;
            var n = Posix.read (fds[which[j]], chunk, chunk.length);
            if (n <= 0)
                open[which[j]] = false;
            else
                bufs[which[j]].append_len ((string) chunk, n);
        }
    }
    Posix.close (out_fd);
    Posix.close (err_fd);
    if (late)
        Posix.kill (pid, Posix.Signal.KILL);
    int status;
    Posix.waitpid (pid, out status, 0);
    Process.close_pid (pid);
    out_text = bufs[0].str;
    err_text = late ? @"timed out after $timeout s" : bufs[1].str;
    return late ? -1 : Process.if_exited (status) ? Process.exit_status (status) : -1;
}

/* This environment with a home, config, data and state of base's own. */
string[] own_env (string base_dir) {
    var env = Environ.get ();
    string[,] dirs = {{"HOME", "home"}, {"XDG_CONFIG_HOME", "home/.config"}, {"XDG_DATA_HOME", "data"},
                      {"XDG_STATE_HOME", "state"}, {"XDG_CACHE_HOME", "cache"}, {"TMUX_TMPDIR", "tmux"}};
    for (var i = 0; i < dirs.length[0]; i++) {
        var d = @"$base_dir/$(dirs[i, 1])";
        DirUtils.create_with_parents (d, 0700);
        env = Environ.set_variable (env, dirs[i, 0], d);
    }
    env = Environ.unset_variable (env, "TMUX");
    return env;
}

bool installed (string cmd) {
    return Environment.find_program_in_path (cmd) != null;
}

// ── Health check (tools/checkup.vala on stand-in readings) ──

string drive_line (Checkup.Check d) {
    return @"$(d.level) $(d.value) | $(d.todo)".chomp ();
}

void health_check () {
    var base_dir = tmp + "/checkup";
    var kept = base_dir + "/pacman.conf.pacnew";
    var gone = base_dir + "/mirrorlist.pacnew";
    write (kept, "");
    var stamp = "[2026-12-01T10:00:00+0000] [ALPM]";
    checkup_log = base_dir + "/pacman.log";
    write (checkup_log, @"$stamp warning: /etc/pacman.conf installed as $kept\n"
                        + @"$stamp warning: /etc/mirrorlist installed as $gone\n"   // merged since
                        + @"$stamp upgraded pacman (7.0.0-1 -> 7.1.0-1)\n");

    var read_ok = "\"SmartUpdated\": 1, \"SmartPowerOnHours\": 10";
    var fine = "\"percent_used\": 3, \"media_errors\": 0, \"avail_spare\": 100, \"spare_thresh\": 10";
    string[,] nvmes = {
        {@"{$read_ok, \"SmartCriticalWarning\": []}", @"{$fine}"},
        {@"{$read_ok, \"SmartCriticalWarning\": [\"temperature\"]}", @"{$fine}"},
        {@"{$read_ok, \"SmartCriticalWarning\": []}", @"{$fine, \"avail_spare\": 5}"},
        {@"{$read_ok, \"SmartCriticalWarning\": []}", @"{$fine, \"media_errors\": 2}"},
        {@"{$read_ok, \"SmartCriticalWarning\": []}", @"{$fine, \"percent_used\": 95}"},
        {"{}", "{}"}};
    string[] got = {};
    for (var i = 0; i < nvmes.length[0]; i++)
        got += drive_line (Checkup.nvme ("Drive", "/", obj (nvmes[i, 0]), obj (nvmes[i, 1])));
    string[] want = {"ok Healthy |", "critical Too hot | Let it cool down · /",
                     "critical No spare space | Back up what's on it, then replace it · /",
                     "warning 2 errors | Back up what's on it · /", "warning Nearly worn out | Back up what's on it · /",
                     "info Not read yet |"};
    check ("an NVMe drive: healthy; a critical warning, or spare space below its threshold, is critical; "
           + "media errors or nearly worn out, a warning; not read yet, a fact; each warning and critical one "
           + "says what to do, and where the drive is", joined (got, "\n") == joined (want, "\n"), joined (got, " / "));

    var hot = drive_line (Checkup.nvme ("Drive", "/", obj (@"{$read_ok, \"SmartCriticalWarning\": [\"temperature\", \"degraded\"]}"),
                                        obj (@"{$fine}")));
    check ("an NVMe drive that's hot and failing is failing: back it up, not only let it cool down",
           hot == "critical Unreliable | Back up what's on it, then replace it · /", hot);

    var half = drive_line (Checkup.nvme ("Drive", "/", obj (@"{$read_ok, \"SmartCriticalWarning\": [\"degraded\"]}"), obj ("{}")));
    check ("an NVMe drive that gives its warning and not its wear is failing, not unread",
           half == "critical Unreliable | Back up what's on it, then replace it · /", half);

    got = {};
    foreach (var a in new string[] {"{\"SmartUpdated\": 1, \"SmartFailing\": true}",
                                    "{\"SmartUpdated\": 1, \"SmartNumBadSectors\": 3}", "{\"SmartUpdated\": 1}",
                                    "{\"SmartUpdated\": 1, \"SmartNumBadSectors\": -1}", "{}"})
        got += drive_line (Checkup.ata ("Drive", "", obj (a)));
    want = {"critical Failing | Back up what's on it, then replace it", "warning 3 bad sectors | Back up what's on it",
            "ok Healthy |", "ok Healthy |", "info Not read yet |"};
    check ("a SATA drive: failing is critical, bad sectors a warning, each with what to do; an unknown "
           + "count (-1) isn't bad sectors, and a drive udisks2 hasn't read yet says so",
           joined (got, "\n") == joined (want, "\n"), joined (got, " / "));

    // the ISO's subvolumes: one filesystem; a disk for each
    var one = new HashTable<string, Checkup.Mount> (str_hash, str_equal);
    one["/"] = new Checkup.Mount ("/dev/a", "btrfs");
    one["/home"] = new Checkup.Mount ("/dev/a", "btrfs");
    one["/var/cache"] = new Checkup.Mount ("/dev/a", "btrfs");
    one["/boot"] = new Checkup.Mount ("/dev/b", "vfat");
    var own = new HashTable<string, Checkup.Mount> (str_hash, str_equal);
    own["/"] = new Checkup.Mount ("/dev/a", "ext4");
    own["/home"] = new Checkup.Mount ("/dev/h", "ext4");
    own["/var"] = new Checkup.Mount ("/dev/v", "ext4");
    var home_was = Environment.get_variable ("HOME");
    Environment.set_variable ("HOME", "/home/someone", true);
    var room = joined ({Checkup.make_room ("/", one), Checkup.make_room ("/boot", one), Checkup.make_room ("/", own),
                        Checkup.make_room ("/home", own), Checkup.make_room ("/var", own)}, "|");
    Environment.set_variable ("HOME", home_was, true);
    check ("how to make room on a full system disk, by what's on it: the Trash and paccache where home and "
           + "pacman's cache are (btrfs subvolumes count as one), kernels on /boot",
           room == "Empty the Trash, or run sudo paccache -r|Remove kernels you don't use|"
                   + "Delete what you don't need on it|Empty the Trash, or see Home cleanup|"
                   + "sudo paccache -r clears old packages", room);
    var where = Checkup.mounted ({"/var/log", "/", "/home", "/var/cache", "/boot"}) + " | "
                + Checkup.mounted ({"/boot", "/"});
    check ("where a drive is mounted, in a few words: / first, and the rest counted",
           where == "/, /boot and 3 more | / and /boot", where);
    var found = "%lld %lld %lld".printf (Checkup.error_count ("no errors found"), Checkup.error_count ("csum=2 verify=1"),
                                         Checkup.error_count ("odd"));
    check ("a scrub's errors counted from btrfs's summary", found == "0 3 1", found);
    var mid = Checkup.mid ("Up to date") + " | " + Checkup.mid ("UEFI dbx: x") + " | "
              + Checkup.mid ("NetworkManager failed", false);
    check ("its own words go on in sentence case after a colon; names and others' words stay as they are",
           mid == "up to date | UEFI dbx: x | NetworkManager failed", mid);

    Checkup.journal_stand_in = (args) => {
        return new string[] {"Scrub started:    Sat Dec  5 15:35:34 2026", "Status:           finished",
                             "Error summary:    csum=2"};
    };
    var scrub = Checkup.last_scrub ("/");
    var said = scrub == null ? "None" : scrub.unknown ? "unknown"
               : @"('$(scrub.when)', '$(scrub.status)', '$(scrub.summary)')";
    Checkup.journal_stand_in = (args) => { return new string[] {}; };
    var none = Checkup.last_scrub ("/");
    Checkup.journal_stand_in = (args) => {   // from a scrub whose start the log has let go
        return new string[] {"Error summary:    csum=9", "Scrub started:    Sat Dec  5 15:35:34 2026",
                             "Status:           finished", "Error summary:    no errors found", "Duration:         0:01:02"};
    };
    var later = Checkup.last_scrub ("/");
    var kept_to = later == null ? "None" : later.summary;
    said += " " + (none == null ? "None" : none.unknown ? "unknown" : none.when);
    Checkup.journal_stand_in = null;
    check ("a scrub's result from its service's log, and none when the log has none",
           said == "('Sat Dec 5 15:35:34 2026', 'finished', 'csum=2') None", said);
    check ("a scrub's result is from after its start, and only what its summary line says", kept_to == "no errors found", kept_to);
    var days = Checkup.day ("Thu Dec 31 15:35:34 2020") + ", " + Checkup.day ("Thu 2020-12-31 15:35:34 CET") + ", "
               + Checkup.day ("Tue Feb 30 15:35:34 2021");
    check ("a scrub's day: the last of a month too; a day no month has stays as it's written",
           days == "31 Dec 2020, 31 Dec 2020, Tue Feb 30 15:35:34 2021", days);
    var stopped = new Checkup.Scrub ();
    stopped.when = "Sat Dec 5 15:35:34 2025";
    stopped.status = "aborted";
    string level = "info", todo = "";
    var halfway = Checkup.scrubbed (stopped, ref level, ref todo) + @" $level";
    stopped.summary = "csum=2";
    halfway += " | " + Checkup.scrubbed (stopped, ref level, ref todo) + @" $level | $todo";
    check ("a scrub stopped halfway says so, and the errors it found are critical all the same",
           halfway == "verify aborted, 5 Dec 2025 info | verify aborted, 5 Dec 2025: 2 errors critical | "
                      + "2 errors found 5 Dec 2025: back up what's on it", halfway);
    var day = Checkup.day ("Sat Dec 5 15:35:34 2026") + " " + Checkup.day ("Fri 2025-11-27 17:25:41 CET");
    check ("its day as \"5 Dec\", with the year when it isn't this one",
           new DateTime.now_local ().get_year () == 2026 ? day == "5 Dec 27 Nov 2025" : day.has_suffix ("27 Nov 2025"),
           day);

    Regex hardware;
    try {
        hardware = new Regex (Checkup.HARDWARE, RegexCompileFlags.CASELESS);
    } catch (RegexError e) {
        error ("tools2-test: %s", e.message);
    }
    string[] trouble = {"nvme nvme0: I/O tag 12 (100c) QID 3 timeout, aborting", "BTRFS error (device nvme0n1p2): bdev",
                        "mce: [Hardware Error]: Machine check events logged", "blk_update_request: I/O error, dev sda"};
    string[] harmless = {"ACPI Error: No handler for Region [VRTC] (00000000ad5ff9fc) [SystemCMOS] (20250807/evregion-131)",
                         "i915 0000:00:02.0: [drm] *ERROR* Failed to disable qgv points: 0x307",
                         "virt/tdx: TDX not supported by the BIOS", "BTRFS info (device nvme0n1p2): first mount"};
    string[] seen = {};
    foreach (var l in trouble)
        seen += hardware.match (l) ? "True" : "False";
    foreach (var l in harmless)
        seen += hardware.match (l) ? "True" : "False";
    check ("kernel lines that mean trouble count, and the harmless ones (ACPI, i915, TDX) don't",
           joined (seen, " ") == "True True True True False False False False", joined (seen, " "));
    var crash = Checkup.crashed (obj ("{\"COREDUMP_EXE\": \"/usr/bin/python3.14\", "
                                      + "\"COREDUMP_CMDLINE\": \"python3 /usr/bin/powerprofilesctl get\"}")) + " "
                + Checkup.crashed (obj ("{\"COREDUMP_EXE\": \"/usr/bin/kitty\", \"COREDUMP_CMDLINE\": \"kitty -1\"}"));
    check ("a crash is named by the script an interpreter ran, or the program", crash == "powerprofilesctl kitty", crash);
    var bytes = Checkup.crashed (obj ("{\"COREDUMP_EXE\": [47, 98, 105, 110, 47, 97, 255], \"COREDUMP_CMDLINE\": null}"));
    check ("a crash whose path isn't UTF-8 (the log gives its bytes) is still named", bytes == "a\xef\xbf\xbd", bytes);
    Checkup.PACMAN_LOG = checkup_log;
    var pacnew = joined (Checkup.pacnews ());
    check ("config files to merge: those pacman's log names that are still there", pacnew == kept, pacnew);
    nul_log = base_dir + "/nul.log";
    after_nuls (checkup_log, nul_log);
    Checkup.PACMAN_LOG = nul_log;
    pacnew = joined (Checkup.pacnews ());
    Checkup.PACMAN_LOG = checkup_log;
    check ("…also after NULs in it, as a power cut leaves them", pacnew == kept, pacnew);

    // fwupd: a stand-in fwupdmgr first on PATH says what each test needs
    var bin = base_dir + "/bin";
    write (bin + "/fwupdmgr", @"#!/bin/sh\ncase \"$$1\" in\n  get-remotes) cat '$base_dir/remotes.json' ;;\n"
                              + @"  get-updates) cat '$base_dir/updates.json' ;;\nesac\n");
    FileUtils.chmod (bin + "/fwupdmgr", 0755);
    write (base_dir + "/remotes.json", "{\"Remotes\": [{\"Enabled\": true, \"Kind\": \"download\", \"Mtime\": 0}]}");
    write (base_dir + "/updates.json", "{\"Devices\": []}");
    var path_was = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", @"$bin:$path_was", true);
    var fw = Checkup.firmware ().value;
    write (base_dir + "/remotes.json", "{\"Remotes\": [{\"Enabled\": true, \"Kind\": \"download\", \"Mtime\": 1796759982}]}");
    var listed = new DateTime.from_unix_local (1796759982);   // 8 or 9 December 2026, by where you are
    var f = Checkup.firmware ();
    write (base_dir + "/updates.json", "{\"Error\": {\"Domain\": \"FwupdError\", \"Code\": 1, \"Message\": \"x\"}}");
    string[] ended = {};
    foreach (var status in new string[] {"1", "2"}) {   // it failed; there's nothing to update
        write (bin + "/fwupdmgr", @"#!/bin/sh\n[ \"$$1\" = get-remotes ] && exec cat '$base_dir/remotes.json'\n"
                                  + @"cat '$base_dir/updates.json'\nexit $status\n");
        ended += Checkup.firmware ().value;
    }
    write (base_dir + "/updates.json", "not JSON\n");
    foreach (var status in new string[] {"1", "2"}) {   // the same, in words
        write (bin + "/fwupdmgr", @"#!/bin/sh\n[ \"$$1\" = get-remotes ] && exec cat '$base_dir/remotes.json'\n"
                                  + @"cat '$base_dir/updates.json'\nexit $status\n");
        ended += Checkup.firmware ().value;
    }
    Environment.set_variable ("PATH", path_was, true);
    check ("firmware: fwupd failing (its error as JSON or not) is unknown, never up to date; nothing to update is up to date",
           joined (ended) == "Unknown, Up to date, Unknown, Up to date", joined (ended));
    check ("firmware: no list yet before fwupd has its list, then up to date by the list of its day",
           fw == "No list yet" && f.value == "Up to date" && f.sub.has_prefix (@"By fwupd's list from $(listed.get_day_of_month ()) Dec"),
           @"$fw / $(f.value) · $(f.sub)");
    // services: a stand-in systemctl with one failed of the system's and one of yours
    write (bin + "/systemctl", "#!/bin/sh\nif [ \"$1\" = --user ]; then echo 'pipewire.service loaded failed failed PipeWire';"
                               + " else echo 'foo.service loaded failed failed Foo'; fi\n");
    FileUtils.chmod (bin + "/systemctl", 0755);
    Checkup.journal_stand_in = (args) => { return null; };   // the log unread: only the services count
    Environment.set_variable ("PATH", @"$bin:$path_was", true);
    var services = Checkup.system ()[0];
    Environment.set_variable ("PATH", path_was, true);
    Checkup.journal_stand_in = null;
    check ("services: two failed are \"2 failed\", never \"2 faileds\"", services.title == "Services"
           && services.value == "2 failed" && services.sub == "foo.service and pipewire.service (user)",
           @"$(services.value) · $(services.sub)");

    // what can't be asked is unknown, never fine
    write (bin + "/systemctl", "#!/bin/sh\necho 'Failed to connect to bus' >&2\nexit 1\n");
    write (bin + "/journalctl", "#!/bin/sh\ncase \"$*\" in *json*) exit 3 ;; esac\necho one\n");
    FileUtils.chmod (bin + "/journalctl", 0755);
    write (base_dir + "/journal/0123/system.journal", "");
    Checkup.JOURNALS = {base_dir + "/no-journal", base_dir + "/journal"};
    Environment.set_variable ("PATH", @"$bin:$path_was", true);
    var unknown = "";
    foreach (var c in Checkup.system ())
        if (c.title == "Services" || c.title == "Crashes")
            unknown += @"$(c.title): $(c.value) $(c.level). ";
    write (bin + "/journalctl", "#!/bin/sh\nexit 3\n");
    FileUtils.chmod (bin + "/journalctl", 0755);
    var mute = "";
    foreach (var c in Checkup.system ())
        if (c.title == "System log")
            mute = @"$(c.value) $(c.sub)";
    check ("the system log: no answer isn't \"join the group\"", mute.has_prefix ("Unknown journalctl didn't answer"), mute);
    Environment.set_variable ("PATH", path_was, true);
    Checkup.JOURNALS = null;
    check ("services and crashes: no answer is unknown, never none", unknown == "Services: Unknown info. Crashes: Unknown info. ", unknown);

    write (base_dir + "/remotes.json", "{\"Remotes\": [{\"Enabled\": false, \"Kind\": \"download\", \"Mtime\": 5}]}");
    var closed = base_dir + "/closed";
    write (closed + "/10-a.pacnew", "");
    var log2 = base_dir + "/pacman2.log";
    write (log2, @"$stamp warning: $closed/10-a installed as $closed/10-a.pacnew\n");
    string? cache_was = Environment.get_variable ("XDG_CACHE_HOME");
    Environment.set_variable ("XDG_CACHE_HOME", base_dir + "/cache", true);
    write (base_dir + "/cache/rice/updates.json", "{\"time\": 5, \"repo\": [], \"aur\": [], \"errors\": [\"No network\"]}");
    Environment.set_variable ("PATH", @"$bin:$path_was", true);
    FileUtils.chmod (closed, 0);
    Checkup.PACMAN_LOG = log2;
    var soft = "";
    foreach (var c in Checkup.software ())
        if (c.title != "Packages nothing needs")
            soft += @"$(c.title): $(c.value) $(c.level). ";
    FileUtils.chmod (closed, 0755);
    Checkup.PACMAN_LOG = checkup_log;
    Environment.set_variable ("PATH", path_was, true);
    if (cache_was != null)
        Environment.set_variable ("XDG_CACHE_HOME", cache_was, true);
    else
        Environment.unset_variable ("XDG_CACHE_HOME");
    if (Posix.getuid () == 0)
        print ("# a config in a folder only root opens isn't checked, as root\n");
    else
        check ("software: a check that got no answer isn't up to date, a config in a folder only root opens counts, fwupd without a source says so",
           soft == "Updates: Unknown info. Configs to merge: 1 info. Firmware updates: Off info. ", soft);

    // the scrub's timer, and the log, by stand-ins of systemctl and journalctl
    write (bin + "/systemd-escape", "#!/bin/sh\necho -\n");
    write (bin + "/systemctl", "#!/bin/sh\necho ' Sat 2026-12-05 15:35:34 CET'\n");
    FileUtils.chmod (bin + "/systemd-escape", 0755);
    Environment.set_variable ("PATH", @"$bin:$path_was", true);
    string ran = Checkup.last_timer_run ("/") ?? "null";
    write (bin + "/systemctl", "#!/bin/sh\necho n/a\n");
    var never = Checkup.last_timer_run ("/");
    write (bin + "/systemctl", "#!/bin/sh\necho 'Failed to connect'\nexit 1\n");
    var failing = Checkup.last_timer_run ("/");
    write (bin + "/systemctl", "#!/bin/sh\necho \"$2\"\n");
    write (bin + "/systemd-escape", "#!/bin/sh\necho data-a.service\n");
    var odd_mount = Checkup.last_timer_run ("/data/a.service");
    write (bin + "/systemd-escape", "#!/bin/sh\nexit 1\n");
    var unnamed = Checkup.last_timer_run ("/");
    check ("the scrub's timer: null too when systemd-escape can't say its name", unnamed == null, unnamed ?? "null");
    check ("the scrub's timer: a disk whose folder ends in .service", odd_mount == "btrfs-scrub@data-a.service.timer", odd_mount);
    check ("the scrub timer's last run: systemd's time, nothing when it never ran, and null when systemd doesn't answer",
           ran == "Sat 2026-12-05 15:35:34 CET" && never == "" && failing == null, @"$ran / $(never ?? "null") / $(failing ?? "null")");
    write (base_dir + "/journal/0123/system.journal", "");
    write (bin + "/journalctl", "#!/bin/sh\necho one\necho two\nexit $(cat '%s/status')\n".printf (base_dir));
    FileUtils.chmod (bin + "/journalctl", 0755);
    Checkup.JOURNALS = {base_dir + "/no-journal", base_dir + "/journal"};
    string[] read_log = {};
    foreach (var status in new string[] {"0", "1", "2"}) {   // 1: nothing matched
        write (base_dir + "/status", status);
        var log_lines = Checkup.journal ({"-b"});
        read_log += log_lines == null ? "unread" : log_lines.length.to_string ();
    }
    Checkup.JOURNALS = {base_dir + "/no-journal"};
    write (base_dir + "/status", "0");
    read_log += Checkup.journal ({"-b"}) == null ? "unread" : "read";
    Checkup.JOURNALS = null;
    Environment.set_variable ("PATH", path_was, true);
    check ("the log: journalctl's lines, unread when it fails or there's none this account can read",
           joined (read_log) == "2, 2, unread, unread", joined (read_log));

    // the command, in a pipe: a plain line for each; exit 1 only when something needs a look
    string out_text, err_text;
    Checkup.everything_stand_in = () => { return new Checkup.Check[] {new Checkup.Check ("Battery", "Battery", "90%", "", "ok")}; };
    var code = in_child (() => Checkup.main_args ({}), out out_text, out err_text);
    var cmd = @"$code $(out_text.chomp ())";
    Checkup.everything_stand_in = () => { return new Checkup.Check[] {
        new Checkup.Check ("Battery", "Health", "70%", "Of its capacity when new", "warning", "", "", false, false, "",
                           "", "Replace it"),
        new Checkup.Check ("Software", "Firmware updates", "", "", "needs", "", "fwupd")}; };
    code = in_child (() => Checkup.main_args ({}), out out_text, out err_text);
    cmd += @" / $code $(out_text.chomp ().replace ("\n", " | "))";
    check ("the command: one plain line a check in a pipe; exit 1 only when something needs a look",
           cmd == "0 ok Battery: 90% / 1 warning Health: 70% · of its capacity when new · replace it | "
                  + "needs Firmware updates: the fwupd package isn't installed", cmd);

    // in a terminal: each check once, a critical one's what to do under it
    Checkup.everything_stand_in = () => { return new Checkup.Check[] {
        new Checkup.Check ("Drives", "Drive A", "Healthy", "/", "ok"),
        new Checkup.Check ("Drives", "Drive B", "Failing", "/b", "critical", "", "", false, false, "", "",
                           "Back up what's on it · /b")}; };
    code = in_child (() => {
        Term.init ();
        Term.TTY = true;
        return Checkup.main_args ({});
    }, out out_text, out err_text);
    var text = out_text + err_text;
    var tty = "%d %d %d %d %d".printf (code, text.split ("Drive A").length - 1, text.split ("Drive B").length - 1,
                                      err_text.split ("Back up").length - 1,
                                      err_text.split ("listed above, with what to do").length - 1);
    check ("in a terminal: each check on one line, a critical one's what to do under it on stderr, and the "
           + "end in red with what to do, exit 1", tty == "1 1 1 1 1", @"$tty: $text");
    check ("in a terminal: a check that's fine is marked so on stdout, a critical one is on stderr, and an empty "
           + "line stands before the group", Regex.match_simple ("\\x1b\\[K\\n *DRIVES\\n", out_text)
           && Regex.match_simple ("\\n   ?ok  Drive A: healthy", Term.strip_esc (out_text)) && !out_text.contains ("Drive B")
           && err_text.contains ("Drive B: failing"), @"$out_text / $err_text");
    Checkup.everything_stand_in = () => { return new Checkup.Check[] {
        new Checkup.Check ("Software", "Firmware updates", "", "", "needs", "", "fwupd")}; };
    code = in_child (() => {
        Term.init ();
        Term.TTY = true;
        return Checkup.main_args ({});
    }, out out_text, out err_text);
    check ("in a terminal: a missing package is a fact on stdout, so nothing needs a look, exit 0",
           code == 0 && out_text.contains ("needs the fwupd package") && out_text.contains ("Nothing needs a look")
           && err_text == "", @"$code $out_text $err_text");
    Checkup.everything_stand_in = null;
    code = in_child (() => Checkup.main_args ({"--bogus"}), out out_text, out err_text);
    check ("the command: an unknown option is said on stderr, exit 2",
           code == 2 && out_text == "" && err_text.contains ("Unknown option --bogus. See checkup --help."),
           @"$code $err_text");
    code = in_child (() => Checkup.main_args ({"--help"}), out out_text, out err_text);
    check ("the command: --help shows the help, exit 0",
           code == 0 && out_text.has_prefix ("checkup says how this computer") && err_text == "", @"$code $out_text");
}

/* The drives, the disks and the battery as the computer gives them: busctl's answers, a
 * mount list and a /sys of the test's own. */
void hardware_check () {
    var base_dir = tmp + "/hardware";
    var bin = base_dir + "/bin";
    var path_was = Environment.get_variable ("PATH");
    write (bin + "/busctl", @"#!/bin/sh\ncase \"$$*\" in\n  *GetManagedObjects*) exec cat '$base_dir/objects.json' ;;\n"
                            + @"  */drives/a*SmartGetAttributes*) exec cat '$base_dir/smart.json' ;;\nesac\nexit 1\n");
    FileUtils.chmod (bin + "/busctl", 0755);
    const string DRIVES = "/org/freedesktop/UDisks2/drives/";
    const string BLOCKS = "/org/freedesktop/UDisks2/block_devices/";
    var ata = "{\"SmartSupported\": {\"type\": \"b\", \"data\": true}, \"SmartEnabled\": {\"type\": \"b\", \"data\": %s}, "
              + "\"SmartUpdated\": {\"type\": \"t\", \"data\": 1}, \"SmartNumBadSectors\": {\"type\": \"x\", \"data\": 3}}";
    var model = @"{\"$(Checkup.DRIVE_IF)\": {\"Model\": {\"type\": \"s\", \"data\": \"%s\"}}%s}";
    var block = @"{\"$(Checkup.BLOCK_IF)\": {\"Drive\": {\"type\": \"o\", \"data\": \"$DRIVES%s\"}}, "
                + @"\"$(Checkup.FS_IF)\": {\"MountPoints\": {\"type\": \"aay\", \"data\": [%s]}}}";
    string[] objects = {
        @"\"$(DRIVES)a\": " + model.printf ("Fast", @", \"$(Checkup.NVME_IF)\": {\"SmartUpdated\": {\"type\": \"t\", \"data\": 1}, "
            + "\"SmartCriticalWarning\": {\"type\": \"as\", \"data\": []}, \"SmartPowerOnHours\": 1200}"),
        @"\"$(DRIVES)b\": " + model.printf ("Old", @", \"$(Checkup.ATA_IF)\": " + ata.printf ("true")),
        @"\"$(DRIVES)c\": " + model.printf ("Off", @", \"$(Checkup.ATA_IF)\": " + ata.printf ("false")),   // SMART is off
        @"\"$(DRIVES)d\": " + model.printf ("Stick", ""),   // nothing to read
        @"\"$(BLOCKS)a1\": " + block.printf ("a", "[47, 98, 111, 111, 116, 0]"),   // /boot, as bytes
        @"\"$(BLOCKS)a2\": " + block.printf ("a", "[47, 0]"),
        @"\"$(BLOCKS)b1\": " + block.printf ("b", "[47, 100, 0]")};
    write (base_dir + "/objects.json", @"{\"type\": \"a{oa{sa{sv}}}\", \"data\": [{$(joined (objects))}]}");
    write (base_dir + "/smart.json", "{\"type\": \"a{sv}\", \"data\": [{\"percent_used\": {\"type\": \"y\", \"data\": 3}, "
                                     + "\"media_errors\": {\"type\": \"t\", \"data\": 0}}]}");
    Environment.set_variable ("PATH", @"$bin:$path_was", true);
    string[] got = {};
    foreach (var d in Checkup.drives ())
        got += @"$(d.title) $(drive_line (d)) | $(d.sub)";
    write (base_dir + "/objects.json", "{\"type\": \"a{oa{sa{sv}}}\", \"data\": [{}]}");
    var nothing = Checkup.drives ();
    write (bin + "/busctl", "#!/bin/sh\nexit 1\n");
    var silent = Checkup.drives ();
    Environment.set_variable ("PATH", path_was, true);
    if (FileUtils.test (Checkup.UDISKS_SERVICE, FileTest.EXISTS)) {
        check ("the drives udisks2 lists: each that reports its health, by its model, with where it's mounted",
               same_text (got, {"Fast ok Healthy | | / and /boot · 3% worn · no errors · 1,200 hours on",
                                "Old warning 3 bad sectors | Back up what's on it · /d | /d · 3 bad sectors"}),
               joined (got, " / "));
        check ("no drive that reports its health, or udisks2 not answering, is said as a fact, never as healthy",
               nothing.length == 1 && drive_line (nothing[0]) == "info Nothing to read |"
               && silent.length == 1 && drive_line (silent[0]) == "info Unknown |",
               drive_line (nothing[0]) + " / " + drive_line (silent[0]));
    } else {
        print ("# the drives udisks2 lists aren't checked, as udisks2 isn't installed\n");
        check ("without udisks2, the drives' check names the package it needs",
               silent.length == 1 && silent[0].level == "needs" && silent[0].pkg == "udisks2", drive_line (silent[0]));
    }

    // two disks: the system's, listed twice, and one of your own with a space in its name
    var data = base_dir + "/my \\data";   // the kernel writes both as numbers
    DirUtils.create_with_parents (data, 0755);
    write (base_dir + "/proc/mounts", @"/dev/b $(data.replace ("\\", "\\134").replace (" ", "\\040")) ext4 rw 0 0\n/dev/a / ext4 rw 0 0\n"
                                      + "/dev/a /home ext4 rw 0 0\ntmpfs /tmp tmpfs rw 0 0\n");
    Health.FS_ROOT = base_dir;
    Checkup.journal_stand_in = (args) => { return null; };   // your real / may be btrfs: its scrub isn't read
    var disks = Checkup.filesystems ();
    Checkup.journal_stand_in = null;
    Health.FS_ROOT = null;
    got = {};
    foreach (var d in disks)
        got += @"$(d.title) $(d.level) $(d.value) $(d.todo)";
    var ok = disks.length == 2 && disks[0].title == "/" && disks[1].title == data;
    if (ok) {
        var level = Health.level (double.parse (disks[0].value), Health.DISK_USED);
        ok = disks[0].level == level && (disks[0].todo != "") == (level != "ok")
             && disks[1].level == "info" && disks[1].todo == "" && disks[0].value.has_suffix ("% full")
             && disks[0].sub.contains (" free");
    }
    check ("filesystems: the system's first and once, a data disk is a fact however full, one that's too full says what to do",
           ok, joined (got, " / "));

    // the battery: its colours change at 80 % and 60 % of its capacity when new
    var bat = base_dir + "/sys/class/power_supply/BAT0";
    write (bat + "/cycle_count", "12\n");
    write (bat + "/energy_now", "30000000\n");
    write (bat + "/energy_full_design", "100000000\n");
    Battery.FS_ROOT = base_dir;
    got = {};
    foreach (var full in new int[] {100, 80, 79, 60, 59}) {
        write (bat + "/energy_full", @"$(full)000000\n");
        foreach (var b in Checkup.battery ())
            got += drive_line (b);
    }
    write (bat + "/energy_full_design", "0\n");
    var unknown = Checkup.battery ().length;
    Battery.FS_ROOT = base_dir + "/no-battery";
    var none = Checkup.battery ().length;
    Battery.FS_ROOT = null;
    check ("the battery's health: a warning below 80%, critical below 60%, each with what to do; none without a battery",
           same_text (got, {"ok 100% |", "ok 80% |", "warning 79% | Replace it when it runs out too soon · 12 charge cycles",
                            "warning 60% | Replace it when it runs out too soon · 12 charge cycles",
                            "critical 59% | Time to replace it · 12 charge cycles"}) && unknown == 0 && none == 0,
           joined (got, " / ") + @" $unknown $none");
}

bool same_text (string[] a, string[] b) {
    return joined (a, "\n") == joined (b, "\n");
}

// ── Home cleanup (tools/cleanup.vala on a stand-in home, pacman.log and package list) ──

/* Cleanup's view of a stand-in home: HOME, PATH and its files, no XDG folders of your own. */
string[] saved_env;

/* A variable that's empty or no whole path is one that isn't set: your Flatpaks are still found, and stay. */
void flatpak_folder_checks () {
    var base_dir = tmp + "/flatpaks";
    var home = base_dir + "/flat-home";
    DirUtils.create_with_parents (home + "/.local/share/flatpak/app/org.test.Mine", 0755);
    stand_in_home (home, base_dir + "/no.log", base_dir + "/no-db", base_dir + "/no-flatpak", null, null);
    var was = Environment.get_variable ("FLATPAK_USER_DIR");
    string[] seen = {};
    foreach (var dir in new string[] {"", "beside", home + "/else"}) {
        Environment.set_variable ("FLATPAK_USER_DIR", dir, true);
        seen += ("org.test.Mine" in Cleanup.flatpaks ()).to_string ();
    }
    if (was != null)
        Environment.set_variable ("FLATPAK_USER_DIR", was, true);
    else
        Environment.unset_variable ("FLATPAK_USER_DIR");
    own_env_back ();
    check ("cleanup: FLATPAK_USER_DIR empty or no whole path: your Flatpaks are where they always are", joined (seen, " ") == "true true false",
           joined (seen, " "));
}

/* What cleanup would move, by its path in the home folder h. */
string would_go (string h) {
    string[] paths = {};
    foreach (var l in Cleanup.leftovers ())
        paths += l.path.substring (h.length + 1);
    return joined (paths);
}

void stand_in_home (string home, string pacman_log, string local_db, string flatpak, string? apps, string? bin) {
    saved_env = Environ.get ();
    Environment.set_variable ("HOME", home, true);
    if (bin != null)
        Environment.set_variable ("PATH", bin + ":/usr/bin", true);
    foreach (var k in new string[] {"XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME"})
        Environment.unset_variable (k);
    clean_log = pacman_log;
    clean_db = local_db;
    clean_flatpak = flatpak;
    Cleanup.LOG = clean_log;
    Cleanup.LOCAL_DB = clean_db;
    Cleanup.FLATPAK = clean_flatpak;
    clean_more = home + "/../installations.d";
    Cleanup.FLATPAK_MORE = clean_more;
    Cleanup.APPS = apps != null ? new string[] {apps} : new string[] {tmp + "/no-apps"};
}

void own_env_back () {
    foreach (var k in new string[] {"HOME", "PATH", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME"}) {
        var v = Environ.get_variable (saved_env, k);
        if (v != null)
            Environment.set_variable (k, v, true);
        else
            Environment.unset_variable (k);
    }
}

/* What must never go: the files of an app that's still here, however it's installed. */
void cleanup_keeps () {
    var base_dir = tmp + "/cleanup-keeps";
    var h = base_dir + "/home";
    var apps = base_dir + "/apps";
    var log = new StringBuilder ();
    foreach (var n in new string[] {"actions", "environ", "icon-of", "wineapp", "localbin", "cut", "goner"}) {
        log.append (@"[2026-12-01T10:00:00+0000] [ALPM] removed hyppuccin-$n (1.0-1)\n");
        write (@"$h/.config/hyppuccin-$n/x", "x");
    }
    write (base_dir + "/pacman.log", log.str);
    DirUtils.create_with_parents (base_dir + "/local", 0755);
    // an app that runs, with an action whose program is gone
    write (apps + "/hyppuccin-actions.desktop", "[Desktop Entry]\nExec=sh\n[Desktop Action x]\nExec=/nowhere/x\nIcon=x\n");
    write (apps + "/hyppuccin-environ.desktop", "[Desktop Entry]\nExec=env -u FOO sh\n");
    write (apps + "/other.desktop", "[Desktop Entry]\nExec = sh\nIcon = hyppuccin-icon-of\n");
    write (apps + "/wine/Programs/hyppuccin-wineapp.desktop", "[Desktop Entry]\nExec=sh\n");
    write (h + "/.local/bin/hyppuccin-localbin", "");
    write (h + "/.config/hyppuccin-cut\xc3", "x");   // a name that stops in the middle of a letter
    stand_in_home (h, base_dir + "/pacman.log", base_dir + "/local", base_dir + "/flatpak", apps, base_dir + "/bin");
    var go = would_go (h);
    check ("cleanup keeps the files of an app that's here: one with an action that's gone, one started with env -u, "
           + "one known by its icon, one in a folder of the app drawer's, one in ~/.local/bin",
           go == ".config/hyppuccin-cut, .config/hyppuccin-goner", go);
    uint8[] cut = {'c', 'u', 't', 0xc3, 0, 'm', 'o', 'r', 'e', 0};
    var its_key = Cleanup.key ((string) cut);
    check ("a file's name that stops in the middle of a letter is read to its end, and no further",
           its_key == "cut\xef\xbf\xbd", its_key.make_valid ());
    clean_db = base_dir + "/no-database";
    Cleanup.LOCAL_DB = clean_db;
    go = would_go (h);
    check ("cleanup moves nothing when pacman's list of what's installed can't be read", go == "", go);
    check ("two sizes together are unknown only when both are", Cleanup.plus (-1, -1) == -1 && Cleanup.plus (-1, 5) == 5
           && Cleanup.plus (5, -1) == 5 && Cleanup.plus (2, 3) == 5);
    string out_text, err_text;
    string[] said = {};
    foreach (var arg in new string[] {"", "--trash"}) {
        string[] args = arg == "" ? new string[] {} : new string[] {arg};
        var code = in_child (() => Cleanup.main_args (args), out out_text, out err_text);
        if (code != 1 || out_text != "" || !("can't be told" in err_text))
            said += @"$arg: $code $out_text $err_text";
    }
    check ("the command: when it can't look, it says so, exit 1; never that nothing was left behind", said.length == 0, joined (said));

    // Flatpaks on another drive: theirs while it's there, and nothing moves when it isn't
    clean_db = base_dir + "/local";
    Cleanup.LOCAL_DB = clean_db;
    write (base_dir + "/pacman.log", "");
    DirUtils.create_with_parents (h + "/.var/app/org.example.Far", 0755);
    DirUtils.create_with_parents (h + "/.var/app/org.example.Gone", 0755);
    DirUtils.create_with_parents (base_dir + "/drive/app/org.example.Far", 0755);
    write (base_dir + "/installations.d/drive.conf", @"[Installation \"drive\"]\nPath=$base_dir/drive\n");
    go = would_go (h);
    FileUtils.rename (base_dir + "/drive", base_dir + "/unplugged");
    go += " | " + would_go (h);
    check ("cleanup knows the Flatpaks installed on another drive, and leaves them all while that drive is away",
           go == ".var/app/org.example.Gone | ", go);
    FileUtils.rename (base_dir + "/unplugged", base_dir + "/drive");
    var with_db = clean_db;
    clean_db = base_dir + "/no-database";
    Cleanup.LOCAL_DB = clean_db;
    string shown, warned;
    var ended = in_child (() => Cleanup.main_args ({}), out shown, out warned);
    check ("a Flatpak's leftovers show without pacman's list too, and what couldn't be told is said", ended == 0
           && "org.example.Gone" in shown && "can't be told" in shown + warned, @"$ended $shown $warned");
    ended = in_child (() => Cleanup.main_args ({"--trash", "firefox"}), out shown, out warned);
    check ("…but an app that can't be looked up isn't said to have left nothing", ended == 1 && !("left nothing behind" in shown + warned)
           && "firefox can't be looked up" in shown + warned, @"$ended $shown $warned");
    clean_db = with_db;
    Cleanup.LOCAL_DB = clean_db;
    own_env_back ();
}

/* Its own small tools: names in order, a folder's size, the home folder. */
void cleanup_pieces () {
    var folder = tmp + "/cleanup-pieces";
    string[] names = {"m", "c", "z", "a", "q", "b", "y", "d"}, sorted = {"a", "b", "c", "d", "m", "q", "y", "z"};
    foreach (var n in names)
        write (@"$folder/$n", "");
    check ("cleanup: a folder's names come A to Z", joined (Cleanup.listdir (folder)) == joined (sorted),
           joined (Cleanup.listdir (folder)));
    write (folder + "/in/file", string.nfill (100000, 'x'));
    var fd = Posix.open (folder + "/in/file", Posix.O_RDONLY);
    Posix.fsync (fd);   // on the disk: its size there is known
    Posix.close (fd);
    Posix.Stat file, inner;
    Posix.lstat (folder + "/in/file", out file);
    Posix.lstat (folder + "/in", out inner);
    var want = ((int64) file.st_blocks + (int64) inner.st_blocks) * 512;
    check ("cleanup: a folder's size is all that's in it", Cleanup.size (folder) == want && want > 0,
           @"$(Cleanup.size (folder)), not $want");
    var home_was = Environment.get_variable ("HOME");
    unowned Posix.Passwd? pw = Posix.getpwuid (Posix.getuid ());
    if (pw != null) {
        var dir = pw.pw_dir;
        Environment.set_variable ("HOME", "", true);
        var got = Cleanup.home ();
        check ("cleanup: with an empty HOME, the home folder is the account's", got == dir, got);
    }
    if (home_was != null)
        Environment.set_variable ("HOME", home_was, true);
    string out_text, err_text;
    var code = in_child (() => Cleanup.main_args ({"--help"}), out out_text, out err_text);
    check ("cleanup --help shows the help, exit 0", code == 0 && out_text == Cleanup.HELP + "\n" && err_text == "", @"$code $out_text");
}

void home_cleanup () {
    var base_dir = tmp + "/cleanup";
    var h = base_dir + "/home";
    var local_db = base_dir + "/local";
    var bin = base_dir + "/bin";
    var apps = base_dir + "/apps";
    foreach (var d in new string[] {h + "/.config", h + "/.cache", h + "/.local/share", h + "/.local/state", local_db,
                                    bin, apps})
        DirUtils.create_with_parents (d, 0755);
    var stamp = "[2026-12-01T10:00:00+0000] [ALPM]";
    var log = new StringBuilder ();
    foreach (var what in new string[] {
            "installed hyppuccin-gone (1.0-1)", "removed hyppuccin-gone (1.0-1)",
            "removed hyppuccin-back (1.0-1)", "installed hyppuccin-back (1.0-1)",   // removed, then back
            "removed hyppuccin-kept (1.0-1)", "removed hyppuccin-cmd (1.0-1)", "removed hyppuccin-link (1.0-1)",
            "removed hyppuccin-app (1.0-1)", "removed hyppuccin-stale (1.0-1)", "removed pulse (1.0-1)",
            "removed hyppuccin-other-bin (1.0-1)"})   // -bin: its files have the app's name
        log.append (@"$stamp $what\n");
    write (base_dir + "/pacman.log", log.str);
    DirUtils.create (local_db + "/hyppuccin-kept-1.0-1", 0755);   // installed again by other means: pacman has it
    write (bin + "/hyppuccin-cmd", "");   // a command by that name
    write (apps + "/hyppuccin-app.desktop", "[Desktop Entry]\nExec=sh %U\n");   // an app that runs
    write (apps + "/hyppuccin-stale.desktop", "[Desktop Entry]\nExec=/nowhere/hyppuccin-stale\n");   // left behind
    string[] left = {".config/hyppuccin-gone/settings.ini", ".cache/hyppuccin-gone/x", ".local/state/hyppuccin-gonestaterc",
                     ".hyppuccin-gonerc", ".local/share/org.example.hyppuccin-gone/x", ".config/hyppuccin-stale.conf",
                     ".config/hyppuccin-other/x"};
    string[] kept = {".config/hyppuccin-back/x", ".config/hyppuccin-kept/x", ".config/hyppuccin-cmd/x",
                     ".config/hyppuccin-app/x", ".config/pulse/x", "hyppuccin-gone/x"};   // no dot: not a dotfile
    foreach (var f in left)
        write (@"$h/$f", Path.get_basename (f));
    foreach (var f in kept)
        write (@"$h/$f", Path.get_basename (f));
    FileUtils.symlink (tree + "/kitty", h + "/.config/hyppuccin-link");   // hyppuccin's own config, by a removed name
    DirUtils.create_with_parents (h + "/.var/app/org.example.Gone", 0755);
    DirUtils.create_with_parents (h + "/.var/app/org.example.Here", 0755);
    DirUtils.create_with_parents (base_dir + "/flatpak/app/org.example.Here", 0755);
    stand_in_home (h, base_dir + "/pacman.log", local_db, base_dir + "/flatpak", apps, bin);

    string[] found = {};
    string[] shown = {};
    foreach (var l in Cleanup.leftovers ()) {
        var rel = l.path.substring (h.length + 1);
        found += @"$(l.app) $(l.when != "" ? l.when : "-") $rel";
        shown += rel;
    }
    string[] expect = {".config/hyppuccin-gone", ".cache/hyppuccin-gone", ".local/state/hyppuccin-gonestaterc",
                       ".hyppuccin-gonerc", ".local/share/org.example.hyppuccin-gone", ".config/hyppuccin-stale.conf",
                       ".var/app/org.example.Gone", ".config/hyppuccin-other"};
    string[] missing = {}, extra = {};
    foreach (var e in expect)
        if (!has (shown, e))
            missing += e;
    foreach (var s in shown)
        if (!has (expect, s))
            extra += s;
    check ("it finds what a removed app left: its folders, an rc file, a dotfile, a reverse-DNS id, a Flatpak",
           missing.length == 0, joined (missing) + " / " + joined (found, " | "));
    check ("…and nothing else: an app back again, one pacman has, a command, an app that runs, a shared name, "
           + "hyppuccin's own link, a Flatpak that's there", extra.length == 0, joined (extra));
    check ("each under its package's name, with the day it went (hyppuccin-other-bin's: hyppuccin-other)",
           has (found, "hyppuccin-gone 1 Dec 2026 .config/hyppuccin-gone")
           && has (found, "hyppuccin-other-bin 1 Dec 2026 .config/hyppuccin-other"), joined (found[0:int.min (4, found.length)]));

    // the Trash: as file managers keep it (a .trashinfo with where it was), a second
    // thing of the same name beside the first, and back where it was
    var a = h + "/.config/hyppuccin-gone";
    var b = h + "/.cache/hyppuccin-gone";
    var said = "";
    try {
        var ta = Trash.move (a);
        var tb = Trash.move (b);
        var info = read (@"$(Trash.home ())/info/$(Path.get_basename (ta.trashed)).trashinfo");
        said = @"$(Path.get_basename (ta.trashed)) $(Path.get_basename (tb.trashed)) $(exists (a) ? "True" : "False") "
               + @"$(info.contains ("Path=" + a) ? "True" : "False") $(info.contains ("DeletionDate=") ? "True" : "False")";
        DirUtils.create (a, 0755);
        try {
            Trash.restore (ta);
        } catch (GLib.Error e) {
            said += "\nrefused";
        }
        DirUtils.remove (a);
        Trash.restore (ta);
        Trash.restore (tb);
        said += @"\n$(read (a + "/settings.ini")) [$(joined (listdir (Trash.home () + "/files")))] "
                + @"[$(joined (listdir (Trash.home () + "/info")))]";
    } catch (GLib.Error e) {
        said += " " + e.message;
    }
    check ("the Trash takes it, says where it was, and gives it back; never over something new there",
           said == "hyppuccin-gone hyppuccin-gone.2 False True True\nrefused\nsettings.ini [] []", said);

    // the command: in a terminal, how to move it all stands under the list
    string out_tty, err_tty;
    in_child (() => {
        Term.init ();
        Term.TTY = true;
        return Cleanup.main_args ({});
    }, out out_tty, out err_tty);
    check ("the command: in a terminal, under the list, how to move it", out_tty.contains ("Home cleanup")
           && out_tty.contains ("cleanup --trash moves it all to the Trash. --trash APP moves one app's.\n"), out_tty);

    // the command: in a pipe, a line for each; --trash APP moves only what APP left
    string out_text, err_text;
    in_child (() => Cleanup.main_args ({}), out out_text, out err_text);
    var lines = out_text.chomp ().split ("\n");
    var all_paths = true;
    foreach (var l in lines)
        if (!l.contains (" /"))
            all_paths = false;
    var code = in_child (() => Cleanup.main_args ({"--trash", "ORG.EXAMPLE.GONE"}), out out_text, out err_text);   // as the list's captions show it
    var cmd = @"$(lines.length) $(all_paths ? "True" : "False") $code "
              + @"$(exists (h + "/.var/app/org.example.Gone") ? "True" : "False") "
              + @"$(exists (h + "/.config/hyppuccin-gone") ? "True" : "False")";
    check ("the command: one line for each in a pipe; --trash APP moves only what APP left",
           cmd == @"$(expect.length) True 0 False True", cmd);
    code = in_child (() => Cleanup.main_args ({"--trash", "nothing-here"}), out out_text, out err_text);
    check ("the command: an app that left nothing is said on stderr, exit 2",
           code == 2 && err_text.contains ("nothing-here left nothing behind. cleanup lists what's there."),
           @"$code $err_text");
    code = in_child (() => Cleanup.main_args ({"--bogus"}), out out_text, out err_text);
    var code2 = in_child (() => Cleanup.main_args ({"--trash", "-x"}), out out_text, out err_text);
    check ("the command: an unknown option is said on stderr, exit 2", code == 2 && code2 == 2
           && err_text.contains ("Unknown option -x. See cleanup --help."), @"$code $code2 $err_text");

    if (Posix.getuid () != 0) {
        write (h + "/.config/hyppuccin-other/x", "x");
        FileUtils.chmod (h + "/.config/hyppuccin-other", 0);
        var shut = Cleanup.size (h + "/.config/hyppuccin-other");
        FileUtils.chmod (h + "/.config/hyppuccin-other", 0755);
        check ("a folder that can't be read has a size nobody knows, not \"Empty\"", Cleanup.room (shut) == "Unknown"
               && Cleanup.room (0) == "Empty", Cleanup.room (shut));
        DirUtils.create_with_parents (h + "/.local/share/flatpak/app/org.example.Hidden", 0755);
        DirUtils.create_with_parents (h + "/.var/app/org.example.Gone2", 0755);
        var before = would_go (h);
        FileUtils.chmod (h + "/.local/share/flatpak/app", 0);
        var shut_out = would_go (h);
        FileUtils.chmod (h + "/.local/share/flatpak/app", 0755);
        check ("Flatpaks' files stay when a folder Flatpaks are installed in can't be read", ".var/app/" in before
               && !(".var/app/" in shut_out), before + " / " + shut_out);
        remove_tree (h + "/.local/share/flatpak");
        remove_tree (h + "/.var/app/org.example.Gone2");
    } else {
        print ("# cleanup: folders that can't be read aren't checked, as root reads them all\n");
    }
    var once = Cleanup.leftovers ().length;
    Environment.set_variable ("XDG_STATE_HOME", h + "/.config", true);
    var caches = 0;
    foreach (var l in Cleanup.leftovers ())
        if (l.path == h + "/.config/hyppuccin-other")
            caches++;
    Environment.unset_variable ("XDG_STATE_HOME");
    check ("two of the folders it looks in are one: each thing is listed once", caches == 1, @"$caches, of $once");

    // --trash with no app moves all of it; what can't be moved is named, and the rest still goes
    var there = Cleanup.leftovers ().length;
    if (Posix.getuid () != 0) {
        FileUtils.chmod (h + "/.config", 0555);
        code = in_child (() => Cleanup.main_args ({"--trash"}), out out_text, out err_text);
        FileUtils.chmod (h + "/.config", 0755);
        check ("the command: what can't be moved to the Trash is named with why, and the rest goes, exit 1",
               code == 1 && there == 7 && would_go (h) == ".config/hyppuccin-gone, .config/hyppuccin-other, .config/hyppuccin-stale.conf"
               && out_text.contains ("Moved 4 of 7 to the Trash")
               && err_text.contains ("Couldn't move ~/.config/hyppuccin-gone to the Trash (permission denied). "
                                     + "Fix that, then run cleanup --trash again.")
               && err_text.contains ("3 couldn't be moved. Each one is listed above, with what to do."),
               @"$code $there $(would_go (h)) / $out_text / $err_text");
    } else {
        print ("# cleanup: what can't be moved isn't checked, as root moves it all\n");
    }
    code = in_child (() => Cleanup.main_args ({"--trash"}), out out_text, out err_text);
    var stay = true;
    foreach (var f in kept)
        stay = stay && exists (@"$h/$f");
    check ("the command: --trash with no app moves all that's left, and nothing else, exit 0",
           code == 0 && would_go (h) == "" && stay && err_text == ""
           && out_text.contains ("hyppuccin-gone, hyppuccin-other-bin and hyppuccin-stale left to the Trash"),
           @"$code $(would_go (h)) / $out_text / $err_text");
    code = in_child (() => Cleanup.main_args ({"--trash"}), out out_text, out err_text);
    check ("the command: --trash with nothing left behind says so, exit 0",
           code == 0 && out_text.contains ("Removed apps left nothing behind") && err_text == "", @"$code $out_text $err_text");
    own_env_back ();

    // Settings' Home cleanup (its Undo): two removed apps, one moved to the Trash and back
    var clean = tmp + "/cleanup-undo";
    var ch = clean + "/home";
    string[] cleaned = {ch + "/.config/hyppuccin-test-app/settings.ini", ch + "/.cache/hyppuccin-test-app/cache",
                        ch + "/.local/state/hyppuccin-test-apprc"};
    foreach (var f in cleaned)
        write (f, Path.get_basename (f) + "\n");
    write (ch + "/.config/hyppuccin-test-old/x", "x\n");
    DirUtils.create_with_parents (clean + "/local", 0755);
    write (clean + "/pacman.log", "[2026-12-01T10:00:00+0000] [ALPM] removed hyppuccin-test-app (1.0-1)\n"
                                  + "[2026-12-01T10:00:00+0000] [ALPM] removed hyppuccin-test-old (1.0-1)\n");
    stand_in_home (ch, clean + "/pacman.log", clean + "/local", clean + "/flatpak", null, null);
    nul_log = clean_log + ".nul";
    after_nuls (clean_log, nul_log);
    Cleanup.LOG = nul_log;
    var gone = Cleanup.removed ().size ();
    Cleanup.LOG = clean_log;
    check ("cleanup: what was removed after NULs in pacman's log counts too", gone > 0 && gone == Cleanup.removed ().size (),
           "%u, not %u".printf (gone, Cleanup.removed ().size ()));
    var groups = Cleanup.by_app (Cleanup.leftovers ());
    Cleanup.AppLeftovers? app = null;
    foreach (var g in groups)
        if (g.app == "hyppuccin-test-app")
            app = g;
    check ("cleanup: the removed app is listed, with the day it went",
           app != null && app.items.length == 3 && app.items[0].when == "1 Dec 2026"
           && groups.length == 2 && groups[1].app == "hyppuccin-test-old",
           app == null ? "not listed" : @"$(app.items.length) $(app.items[0].when)");
    if (app != null) {
        string[] before = {};
        foreach (var f in cleaned)
            before += sha (f);
        Trash.Trashed[] moved_to = {};
        foreach (var l in app.items) {
            try {
                moved_to += Trash.move (l.path);
            } catch (GLib.Error e) {
                printerr ("tools2-test: %s\n", e.message);
            }
        }
        var anything = false;
        foreach (var f in cleaned)
            if (exists (f))
                anything = true;
        var trashed = listdir (Trash.home () + "/files");
        check ("cleanup: what it left is in the Trash, nothing of it where it was", !anything && trashed.length == 3,
               joined (trashed));
        for (var i = moved_to.length - 1; i >= 0; i--) {
            try {
                Trash.restore (moved_to[i]);
            } catch (GLib.Error e) {
                printerr ("tools2-test: %s\n", e.message);
            }
        }
        string[] after = {};
        foreach (var f in cleaned)
            after += sha (f);
        check ("cleanup: everything is back, the same bytes, the Trash empty again",
               joined (after) == joined (before) && listdir (Trash.home () + "/files").length == 0,
               joined (listdir (Trash.home () + "/files")));
    }
    own_env_back ();
}

// ── Shortcuts: tools/shortcuts.vala against the rest of the copy ──

Json.Object shipped_shortcuts () {
    try {
        var root = Toml.load (tree + "/rice.toml").get_object ();
        if (root.has_member ("shortcuts"))
            return root.get_object_member ("shortcuts");
    } catch (Error e) {
        printerr ("tools2-test: rice.toml: %s\n", e.message);
    }
    return new Json.Object ();
}

bool same_json (Json.Node a, Json.Node b) {
    if (a.get_node_type () != b.get_node_type ())
        return false;
    switch (a.get_node_type ()) {
        case Json.NodeType.ARRAY:
            var x = a.get_array ();
            var y = b.get_array ();
            if (x.get_length () != y.get_length ())
                return false;
            for (var i = 0; i < x.get_length (); i++)
                if (!same_json (x.get_element (i), y.get_element (i)))
                    return false;
            return true;
        case Json.NodeType.OBJECT:
            var x = a.get_object ();
            var y = b.get_object ();
            if (x.get_size () != y.get_size ())
                return false;
            foreach (var k in x.get_members ())
                if (!y.has_member (k) || !same_json (x.get_member (k), y.get_member (k)))
                    return false;
            return true;
        default:
            return Json.to_string (a, false) == Json.to_string (b, false);
    }
}

string[] all_matches (string pattern, string text, int group = 1, RegexCompileFlags flags = 0) {
    string[] out_list = {};
    try {
        MatchInfo m;
        var re = new Regex (pattern, flags);
        for (re.match (text, 0, out m); m.matches (); m.next ())
            out_list += m.fetch (group);
    } catch (RegexError e) {
        printerr ("tools2-test: %s\n", e.message);
    }
    return out_list;
}

/* Every *.lua under a folder. */
void lua_files (string dir, GenericArray<string> files) {
    foreach (var n in listdir (dir)) {
        var p = dir + "/" + n;
        if (FileUtils.test (p, FileTest.IS_DIR))
            lua_files (p, files);
        else if (n.has_suffix (".lua"))
            files.add (p);
    }
}

void shortcut_names () {
    var shipped = shipped_shortcuts ();
    var apps = shipped.get_members ();
    string[] have = {};
    foreach (var a in apps)
        have += a;
    var all_there = have.length == Shortcuts.APPS.length;
    foreach (var a in Shortcuts.APPS)
        if (!has (have, a))
            all_there = false;
    check ("rice.toml has [shortcuts.*] for the desktop, kitty, tmux and Neovim only", all_there, joined (have));
    var defaults = Shortcuts.defaults ();
    foreach (var app in Shortcuts.APPS) {
        var want = defaults.get_object_member (app);
        var mine = shipped.has_member (app) && shipped.get_member (app).get_node_type () == Json.NodeType.OBJECT
                   ? shipped.get_object_member (app) : new Json.Object ();
        string[] off = {};
        foreach (var k in want.get_members ())
            if (!mine.has_member (k) || !same_json (mine.get_member (k), want.get_member (k)))
                off += k;
        foreach (var k in mine.get_members ())
            if (!want.has_member (k))
                off += k + ": not in tools/shortcuts.vala";
        check (@"rice.toml [shortcuts.$app] lists every shortcut, and no other", off.length == 0, joined (off));
    }
    var lead = new Json.Object ();
    lead.set_object_member ("shortcuts", shipped);
    var problems = Shortcuts.problems (lead);
    check ("the defaults clash nowhere and are all keys", problems.length == 0, joined (problems, " / "));

    var lua = read (tree + "/hypr/hyprland.lua");
    var bound = all_matches ("(?<![.\\w])bind\\(\"(\\w+)\"(?! \\.\\.)", lua);   // not hl.bind, not a loop's prefix
    var loops = all_matches ("(?<![.\\w])bind\\(\"(\\w+_)\" \\.\\.", lua);
    string[] names = {};
    foreach (var s in Shortcuts.DESKTOP ())
        names += s.name;
    // a loop's names: its prefix and a direction or a number (focus_mode isn't focus_'s)
    string[] unbound = {};
    foreach (var n in names) {
        var looped = false;
        foreach (var p in loops)
            if (Regex.match_simple ("^" + Regex.escape_string (p) + "(left|right|up|down|\\d+)$", n))
                looped = true;
        if (!has (bound, n) && !looped)
            unbound += n;
    }
    check ("hyprland.lua binds every desktop shortcut by name", unbound.length == 0 && names.length > 0, joined (unbound));
    string[] unknown = {};
    foreach (var n in bound)
        if (!has (names, n))
            unknown += n;
    check ("…and no name tools/shortcuts.vala doesn't have", unknown.length == 0 && bound.length > 0, joined (unknown));

    // shortcuts.lua maps only the keys you gave hyppuccin's commands (keys.lua)
    var files = new GenericArray<string> ();
    lua_files (tree + "/nvim", files);
    string[] own_maps = {};
    var maps = 0;
    foreach (var f in files) {
        if (Path.get_basename (f) == "shortcuts.lua")
            continue;
        foreach (var l in all_matches ("keymap\\.set\\([^\\n]*", read (f), 0)) {
            maps++;
            if (!l.contains ("buffer"))
                own_maps += l;
        }
    }
    check ("Neovim maps no key of its own (its dashboard, cheatsheet and pickers' keys are theirs)",
           own_maps.length == 0 && maps > 0, joined (own_maps, " | "));
    var commands = all_matches ("cmd\\(\"(\\w+)\"", read (tree + "/nvim/lua/hyppuccin/autocmds.lua"));
    string[] ours = {};
    foreach (var s in Shortcuts.NVIM ()) {
        if (s.@do.has_prefix ("Telescope") || s.@do.has_prefix ("NvimTree") || s.@do.has_prefix ("Mason")
            || s.@do.has_prefix ("Lazy"))
            continue;
        var c = s.@do;
        while (c.has_suffix ("!"))
            c = c.substring (0, c.length - 1);
        if (!has (ours, c))
            ours += c;
    }
    string[] only_cmd = {}, only_ours = {};
    foreach (var c in commands)
        if (!has (ours, c) && !has (only_cmd, c))
            only_cmd += c;
    foreach (var c in ours)
        if (!has (commands, c))
            only_ours += c;
    check ("every hyppuccin command in Neovim is in Settings → Shortcuts → Neovim, and only those",
           only_cmd.length == 0 && only_ours.length == 0 && commands.length > 0,
           @"in Neovim only: $(joined (only_cmd)); here only: $(joined (only_ours))");
    // what the dashboard's buttons run and the cheatsheet lists: { "glyph", "text", "Command" }, { "group", ":Command", … }
    string[] theirs = all_matches ("\\{ \"\\\\u\\{\\w+\\}\", \"[^\"]+\", \"([^\"]+)\" \\}", read (tree + "/nvim/lua/hyppuccin/dashboard.lua"));
    var buttons = theirs.length;
    foreach (var c in all_matches ("\\{ \"\\w+\", \":([^\"]+)\"", read (tree + "/nvim/lua/hyppuccin/cheatsheet.lua")))
        theirs += c;
    string[] stray = {}, does = {};
    foreach (var s in Shortcuts.NVIM ())
        does += s.@do;
    foreach (var c in theirs)
        if (!has (does, c))
            stray += c;
    check ("…and its dashboard and cheatsheet name no other command", stray.length == 0 && buttons > 0 && theirs.length > buttons,
           joined (stray));
}

// ── Stock keys: every default is the app's own key (DESIGN.md → Stock keys only) ──

/* The pieces of one call's arguments: (first argument, the others…). */
class Call {
    public string[] args = {};
}

string put (string s, HashTable<string, string> env, string[] order) {
    var text = s;
    foreach (var k in order) {
        try {
            text = new Regex ("(?<![\\w\"])" + k + "(?![\\w\"])").replace_literal (text, -1, 0, env[k]);
        } catch (RegexError e) {
        }
    }
    return text;
}

/* [(first argument, the others…)] of each `call(…)` in Lua text. Loops are unrolled
 * (`for _, d in ipairs({…})`, `for i = a, b`, a `local k = i % n` in them), and the loop's
 * variables and consts put in; the first argument's `..` joined, the others' spaces
 * dropped, so two configs' actions compare. */
Call[] lua_calls (string text, string call, string[]? consts = null) {
    Regex start, each_re, count_re, local_re, spaces;
    try {
        start = new Regex ("(?<![\\w.])" + Regex.escape_string (call) + "\\(");
        each_re = new Regex ("^\\s*for _, (\\w+) in ipairs\\(\\{(.*)\\}\\) do");
        count_re = new Regex ("^\\s*for (\\w+) = (\\d+), (\\d+) do");
        local_re = new Regex ("^\\s*local (\\w+) = (\\w+) % (\\d+)");
        spaces = new Regex ("\\s+");
    } catch (RegexError e) {
        error ("tools2-test: %s", e.message);
    }
    Call[] out_calls = {};
    var lines = text.split ("\n");
    for (var n = 0; n < lines.length; n++) {
        var line = start.match (lines[n]) ? lines[n] : before_comment (lines[n]);
        MatchInfo each = null, count = null;
        var is_each = each_re.match (line, 0, out each);
        var is_count = !is_each && count_re.match (line, 0, out count);
        if (is_each || is_count) {
            string[] body = {};
            n++;
            while (n < lines.length && lines[n].strip () != "end")
                body += lines[n++];
            var variable = is_each ? each.fetch (1) : count.fetch (1);
            string[] values = {};
            if (is_each) {
                values = all_matches ("\"[^\"]*\"", each.fetch (2), 0);
            } else {
                for (var i = int.parse (count.fetch (2)); i <= int.parse (count.fetch (3)); i++)
                    values += i.to_string ();
            }
            foreach (var v in values) {
                var env = new HashTable<string, string> (str_hash, str_equal);
                string[] order = {};
                for (var i = 0; consts != null && i + 1 < consts.length; i += 2) {
                    env[consts[i]] = consts[i + 1];
                    order += consts[i];
                }
                if (!env.contains (variable))
                    order += variable;
                env[variable] = v;
                foreach (var b in body) {
                    MatchInfo m;
                    if (local_re.match (b, 0, out m) && m.fetch (2) == variable) {
                        if (!env.contains (m.fetch (1)))
                            order += m.fetch (1);
                        env[m.fetch (1)] = (int.parse (v) % int.parse (m.fetch (3))).to_string ();
                    } else if (start.match (b)) {
                        out_calls += call_args (b, start, env, order, spaces);
                    }
                }
            }
        } else if (start.match (line)) {
            var env = new HashTable<string, string> (str_hash, str_equal);
            string[] order = {};
            for (var i = 0; consts != null && i + 1 < consts.length; i += 2) {
                env[consts[i]] = consts[i + 1];
                order += consts[i];
            }
            out_calls += call_args (line, start, env, order, spaces);
        }
    }
    return out_calls;
}

/* A line of Lua without its comment. */
string before_comment (string line) {
    var i = line.index_of ("--");
    return i < 0 ? line : line.substring (0, i);
}

Call call_args (string line, Regex start, HashTable<string, string> env, string[] order, Regex spaces) {
    MatchInfo m;
    start.match (line, 0, out m);
    int s, e;
    m.fetch_pos (0, out s, out e);
    string[] parts = {};
    var cur = new StringBuilder ();
    var depth = 0;
    unichar quote = 0;
    var esc = false;
    int i = e;
    unichar ch;
    var closed = false;
    while (line.get_next_char (ref i, out ch)) {
        if (quote != 0) {
            cur.append_unichar (ch);
            if (esc)
                esc = false;
            else if (ch == '\\')
                esc = true;
            else if (ch == quote)
                quote = 0;
            continue;
        }
        if (ch == '"' || ch == '\'') {
            quote = ch;
        } else if (ch == '(' || ch == '{' || ch == '[') {
            depth++;
        } else if (ch == ')' || ch == '}' || ch == ']') {
            if (depth == 0) {
                parts += cur.str;
                closed = true;
                break;
            }
            depth--;
        } else if (ch == ',' && depth == 0) {
            parts += cur.str;
            cur.truncate ();
            continue;
        }
        cur.append_unichar (ch);
    }
    var c = new Call ();
    if (parts.length == 0)
        return c;
    var first = new StringBuilder ();
    foreach (var p in put (parts[0], env, order).split (".."))
        first.append (strip_quotes (p.strip ()));
    c.args += first.str;
    for (var j = 1; j < parts.length; j++) {
        try {
            c.args += spaces.replace (put (parts[j], env, order), -1, 0, "");
        } catch (RegexError err) {
        }
    }
    return c;
}

string strip_quotes (string s) {
    int a = 0, b = s.length;
    while (a < b && s[a] == '"')
        a++;
    while (b > a && s[b - 1] == '"')
        b--;
    return s.substring (a, b - a);
}

// A job hyppuccin does its own way, on the example's key: what the example's action and
// ours must each match (on actions with their spaces dropped), and why
const string[,] SAME_JOB = {
    {"volume_up", "set-volume.*%\\+", "\"wpctlset-volume-l1@DEFAULT_AUDIO_SINK@5%\\+\"\\.\\.show\\.\\.\"volume\""},
    {"volume_down", "set-volume.*%-", "\"wpctlset-volume@DEFAULT_AUDIO_SINK@5%-\"\\.\\.show\\.\\.\"volume\""},
    {"mute", "set-mute@DEFAULT_AUDIO_SINK@", "\"wpctlset-mute@DEFAULT_AUDIO_SINK@toggle\"\\.\\.show\\.\\.\"volume\""},
    {"mute_mic", "set-mute@DEFAULT_AUDIO_SOURCE@", "\"wpctlset-mute@DEFAULT_AUDIO_SOURCE@toggle\"\\.\\.show\\.\\.\"mic\""},
    {"brightness_up", "brightnessctl.*%\\+", "brightness\\.\\.\"up\""},
    {"brightness_down", "brightnessctl.*%-", "brightness\\.\\.\"down\""},
    {"log_out", "hyprshutdown|exit\\(\\)", "desktop\\.\\.\"logout\""}
};

/* mine does what theirs does: the same action, or the same job hyppuccin's way (SAME_JOB). */
bool same_job (string name, string theirs, string? mine) {
    if (mine == theirs)
        return true;
    for (var i = 0; i < SAME_JOB.length[0]; i++)
        if (SAME_JOB[i, 0] == name)
            return mine != null && mine != "" && Regex.match_simple (SAME_JOB[i, 1], theirs)
                   && Regex.match_simple (SAME_JOB[i, 2], mine);
    return false;
}

string hypr_of (string keys) {
    try {
        return Shortcuts.hypr (keys);
    } catch (Shortcuts.ValueError e) {
        return "?" + e.message;
    }
}

void stock_keys () {
    var example = "/usr/share/hypr/hyprland.lua";
    if (FileUtils.test (example, FileTest.IS_REGULAR)) {
        var theirs = new HashTable<string, string> (str_hash, str_equal);
        foreach (var c in lua_calls (read (example), "hl.bind", {"mainMod", "\"SUPER\""})) {
            if (c.args.length > 1)
                theirs[c.args[0].up ()] = c.args[1];
        }
        var mine = new HashTable<string, string> (str_hash, str_equal);
        foreach (var c in lua_calls (read (tree + "/hypr/hyprland.lua"), "bind"))
            if (c.args.length > 1)
                mine[c.args[0]] = c.args[1];
        string[] ours = {"wallpaper", "vpn_check", "screen_reader"};   // hyppuccin's three (DESIGN.md)
        string[] off = {}, jobs = {}, taken = {};
        foreach (var s in Shortcuts.DESKTOP ()) {
            foreach (var k in s.keys) {
                var hk = hypr_of (k).up ();
                if (has (ours, s.name)) {
                    if (theirs.contains (hk) && !has (taken, s.name))
                        taken += s.name;
                } else if (!theirs.contains (hk)) {
                    off += @"$(s.name) $k";
                } else if (!same_job (s.name, theirs[hk], mine[s.name])) {
                    jobs += @"$(s.name) $k: $(theirs[hk]) / $(mine[s.name] ?? "None")";
                }
            }
        }
        check ("every desktop default is a key of Hyprland's example config (but hyppuccin's three)",
               off.length == 0 && theirs.size () > 0, joined (off));
        check ("…each doing the job it does there (or that job hyppuccin's way, SAME_JOB)", jobs.length == 0,
               joined (jobs, " | "));
        check ("…and hyppuccin's three are on keys it leaves free", taken.length == 0, joined (taken));
    } else {
        print ("SKIP Hyprland's example config isn't installed\n");
    }
    var env = own_env (tmp + "/stock");
    if (installed ("kitty")) {
        // kitty +runpy exec()s this: names reach the lambda as defaults
        var code = "import sys, json; from kitty.config import load_config\n"
                   + "maps = lambda *a, lc=load_config: sorted(repr((str(k), sorted({str((d.rest, d.definition)) for d in v})))"
                   + " for k, v in lc(*a).keyboard_modes[''].keymap.items())\n"
                   + "print(json.dumps(maps() == maps(sys.argv[-1])))";
        var conf = new StringBuilder ();
        foreach (var s in Shortcuts.KITTY ()) {
            try {
                conf.append (@"map $(Shortcuts.kitty (s.keys.length > 0 ? s.keys[0] : "")) $(s.@do)\n");
            } catch (Shortcuts.ValueError e) {
                conf.append (@"# $(e.message)\n");
            }
        }
        write (tmp + "/kitty-stock.conf", conf.str);
        string out_text, err_text;
        run_env ({"kitty", "+runpy", code, tmp + "/kitty-stock.conf"}, env, out out_text, out err_text);
        check ("every kitty default is kitty's own map (mapped again, nothing changes)", out_text.strip () == "true",
               (out_text + err_text).strip ());
    } else {
        print ("SKIP kitty isn't installed\n");
    }
    if (installed ("tmux")) {
        var sock = "t";   // in a folder of its own; short, as a socket's path holds 107 bytes
        string out_text, err_text, ignored_out, ignored_err;
        run_env ({"tmux", "-L", sock, "-f", "/dev/null", "start-server", ";", "list-keys"}, env, out out_text,
                 out err_text, 10);
        run_env ({"tmux", "-L", sock, "kill-server"}, env, out ignored_out, out ignored_err, 10);
        var stock = new HashTable<string, string> (str_hash, str_equal);
        foreach (var line in out_text.split ("\n")) {
            var w = Checkup_words (line);
            var i = -1;
            for (var j = 0; j < w.length; j++)
                if (w[j] == "-T" && i < 0)
                    i = j;
            if (i < 0 || w.length < i + 3)
                continue;
            var parts = split_max (line, i + 3);
            var key = parts[i + 2];
            if (key.has_prefix ("\\"))
                key = key.substring (1);
            else if (key.length > 2 && key[0] == key[key.length - 1] && (key[0] == '\'' || key[0] == '"'))
                key = key.substring (1, key.length - 2);
            var repeat = false;
            for (var j = 1; j < i; j++)
                if (w[j] == "-r")
                    repeat = true;
            stock[parts[i + 1] + "\n" + key] = @"$(repeat ? "True" : "False") $(parts[parts.length - 1].strip ())";
        }
        string[] off = {};
        var tmux_all = Shortcuts.TMUX ();
        foreach (var s in tmux_all[1:tmux_all.length]) {
            string opts, cmd;
            Shortcuts.tmux_split (s.@do, out opts, out cmd);
            string key;
            try {
                key = Shortcuts.tmux (s.keys.length > 0 ? s.keys[0] : "");
            } catch (Shortcuts.ValueError e) {
                key = "?";
            }
            if (stock[Shortcuts.tmux_table (opts) + "\n" + key] != @"$(opts.contains ("-r") ? "True" : "False") $cmd")
                off += s.name;
        }
        check ("every tmux default is tmux's own bind", stock.size () > 0 && off.length == 0,
               stock.size () == 0 ? err_text : joined (off));
    } else {
        print ("SKIP tmux isn't installed\n");
    }
    string[] keyed = {};
    foreach (var s in Shortcuts.NVIM ())
        if (s.keys.length > 0)
            keyed += s.name;
    check ("Neovim: none of hyppuccin's commands has a key out of the box (its keys are all its own)",
           keyed.length == 0 && Shortcuts.NVIM ().length > 0, joined (keyed));
}

string[] Checkup_words (string line) {
    string[] words = {};
    foreach (var w in line.split_set (" \t"))
        if (w != "")
            words += w;
    return words;
}

/* The first max words of a line, then the rest of it as one. */
string[] split_max (string line, int max) {
    string[] parts = {};
    var i = 0;
    while (i < line.length && (line[i] == ' ' || line[i] == '\t'))
        i++;
    while (i < line.length) {
        if (parts.length == max) {
            parts += line.substring (i);
            break;
        }
        var j = i;
        while (j < line.length && line[j] != ' ' && line[j] != '\t')
            j++;
        parts += line.substring (i, j - i);
        i = j;
        while (i < line.length && (line[i] == ' ' || line[i] == '\t'))
            i++;
    }
    return parts;
}

// ── Shortcut keys: in each app's words, and the drawn files in the apps themselves ──

/* keys in an app's words, null when it refuses them. */
string? converted (Shortcuts.Convert convert, string keys) {
    try {
        return convert (keys);
    } catch (Shortcuts.ValueError e) {
        return null;
    }
}

void shortcut_keys () {
    string[,] cases = {
        {"desktop", "Super + Shift + Left", "SUPER + SHIFT + left"}, {"desktop", "super+.", "SUPER + period"},
        {"kitty", "Ctrl + Shift + A M", "ctrl+shift+a>m"}, {"kitty", "Ctrl + Shift + ]", "ctrl+shift+]"},
        {"tmux", "Ctrl + B", "C-b"}, {"tmux", "Shift + r", "R"}, {"tmux", "Ctrl + Left", "C-Left"},
        {"nvim", "\\ n", "<Bslash>n"}, {"nvim", "Shift + n", "N"}, {"nvim", "Ctrl + P", "<C-p>"},
        {"nvim", "Space f f", "<Space>ff"}, {"nvim", "Ctrl + W v", "<C-w>v"}, {"nvim", "< x", "<lt>x"}};
    for (var i = 0; i < cases.length[0]; i++) {
        string got;
        try {
            Shortcuts.Convert convert = Shortcuts.converter (cases[i, 0]);
            got = convert (cases[i, 1]);
        } catch (Shortcuts.ValueError e) {
            got = e.message;
        }
        check (@"$(cases[i, 0]): $(cases[i, 1]) → $(cases[i, 2])", got == cases[i, 2], got);
    }
    string back1 = "", back2 = "";
    try {
        back1 = Shortcuts.from_hypr ("SUPER + SHIFT + left");
        back2 = Shortcuts.from_hypr ("SUPER + Return");
    } catch (Shortcuts.ValueError e) {
        back1 = e.message;
    }
    check ("Hyprland's keys read back (rice.toml [keybinds] before 2.1)",
           back1 == "Super + Shift + Left" && back2 == "Super + Enter", @"$back1 / $back2");
    string plus = converted (Shortcuts.from_hypr, "SUPER + SHIFT + plus") ?? "refused";
    check ("…also its plus, the sign that stands between keys", plus == "Super + Shift + Plus", plus);
    var pgdn = converted (Shortcuts.hypr, "Super + PgDn") ?? "refused";
    check ("PgDn is Page down, as PgUp is Page up", pgdn == converted (Shortcuts.hypr, "Super + PageDown"), pgdn);
    var hidden = Shortcuts.problems (obj ("{\"shortcuts\": {\"kitty\": {\"new_tab\": \"Ctrl + Shift + A\"}}}"));
    check ("kitty: a key that begins another's keys in a row is said, for that one no longer works", hidden.length == 4
           && "begins with it" in hidden[0] && "new_tab has Ctrl + Shift + A" in hidden[0], joined (hidden, " / "));
    check ("two keys that aren't keys aren't the same key", !Shortcuts.same ("desktop", "Hyper + Q", "Hyper + Q"));
    string[] ends = {};
    foreach (var k in new string[] {"+a", "SUPER+", "+SUPER + a"})
        ends += converted (Shortcuts.from_hypr, k) ?? "refused";
    check ("Hyprland's keys with a + at an end: it's part of the key unless one stands between keys, and isn't lost",
           joined (ends) == "+a, SUPER+, Super + A", joined (ends));
    var empty = new Json.Object ();
    var k0 = Shortcuts.kitty_lines (empty);
    var t0 = Shortcuts.tmux_lines (empty);
    var n0 = Shortcuts.nvim_lines (empty);
    check ("at their defaults, kitty, tmux and Neovim get nothing of ours",
           k0 == "" && t0 == "set -g prefix C-b\nbind C-b send-prefix" && n0 == "", @"$k0 / $t0 / $n0");
    var seen = false;
    foreach (var k in new string[] {"Super + N", "Ctrl + LeftButton", "XF86AudioMute"})
        if (converted (Shortcuts.nvim, k) != null)
            seen = true;
    check ("Neovim takes no key it can't see (Super, the mouse, media keys)", !seen);
    string[] refused = {}, known = {};
    foreach (var k in new string[] {"Foo", "Print", "F13", "XF86AudioMute", "Super + A", "LeftButton"})
        refused += converted (Shortcuts.tmux, k) ?? "-";
    foreach (var k in new string[] {"F12", "Shift + PageUp", "Plus", "BTab", "KP0", "é"})
        known += converted (Shortcuts.tmux, k) ?? "-";
    check ("tmux takes the keys it knows, and refuses a name it doesn't", joined (refused, " ") == "- - - - - -"
           && joined (known, " ") == "F12 S-PPage + BTab KP0 é", joined (refused, " ") + " / " + joined (known, " "));
    var media = converted (Shortcuts.kitty, "Ctrl + XF86AudioMute");
    check ("kitty: a media key keeps its name's spelling, the only one kitty knows", media == "ctrl+XF86AudioMute", media ?? "refused");
    var control = converted (Shortcuts.hypr, "Super + \x07");
    check ("a control character is no key", control == null, control ?? "");
    var ss = converted (Shortcuts.kitty, "Ctrl + ß");
    check ("a letter stays one letter: kitty's Ctrl + ß", ss == "ctrl+ß", ss ?? "refused");
    var lead = obj ("{\"shortcuts\": {\"tmux\": {\"new_window\": \"t\", \"next_window\": \"N\"}, "
                    + "\"kitty\": {\"copy\": \"Ctrl + C\", \"no_such\": \"Ctrl + D\"}, \"desktop\": {\"close_window\": \"Super + Hyper + Q\"}}}");
    var tm = Shortcuts.tmux_lines (lead, (t) => {}).split ("\n");
    check ("tmux: a moved key is bound, its default key unbound",
           has (tm, "unbind c") && has (tm, "unbind n") && has (tm, "bind N next-window") && has (tm, "bind t new-window"),
           joined (tm, " | "));
    var km = Shortcuts.kitty_lines (lead, (t) => {}).split ("\n");
    var mapped = false, pasted = false;
    foreach (var m in km) {
        var w = Checkup_words (m);
        if (w.length >= 2 && w[0] == "map" && w[1] == "ctrl+c")
            mapped = true;
        if (m.contains ("paste_from_clipboard"))
            pasted = true;
    }
    check ("kitty: a moved key is mapped; its default key reaches the program again",
           has (km, "map ctrl+shift+c") && mapped && !pasted, joined (km, " | "));
    var wrong = Shortcuts.problems (lead);
    check ("a shortcut hyppuccin doesn't have is said by its name, and a key that isn't one",
           wrong.length == 2 && has (wrong, "[shortcuts.kitty] no_such: hyppuccin has no shortcut by this name"),
           joined (wrong, " / "));
    string[] said = {};
    var hy = Shortcuts.hypr_table (lead, (t) => { said += t; });
    check ("a key that isn't one is left out, and said",
           hy.contains ("close_window = { desc = \"Windows|Close window\", keys = {  } }") && said.length > 0
           && said[0].contains ("Hyper"), joined (said));
    // keys as Settings writes and shows them
    check ("Settings: keys pressed in a row are written spaced, and shown with commas (kitty)",
           Shortcuts.written ({new Shortcuts.Step ({"Ctrl", "Shift"}, "P"), new Shortcuts.Step ({}, "Q"),
                               new Shortcuts.Step ({}, "G")}) == "Ctrl + Shift + P Q G"
           && Shortcuts.shown ("kitty", "Ctrl + Shift + P Q G") == "Ctrl + Shift + P, Q, G",
           Shortcuts.shown ("kitty", "Ctrl + Shift + P Q G"));
    check ("Settings: Neovim's \\ n is shown the way it's typed, and Shift + n is N, another key than n",
           Shortcuts.shown ("nvim", "\\ n") == "\\ n" && !Shortcuts.same ("nvim", "\\ N", "\\ n")
           && Shortcuts.same ("nvim", "\\ Shift + n", "\\ N"), Shortcuts.shown ("nvim", "\\ n"));
    string kitty_t = "", nvim_n = "";
    try {
        kitty_t = Shortcuts.normal ("kitty", "Ctrl + Alt + t");
        nvim_n = Shortcuts.normal ("nvim", "\\ Shift + n");
    } catch (Shortcuts.ValueError e) {
        kitty_t = e.message;
    }
    check ("Settings: keys are saved as written (kitty's Ctrl + Alt + T, Neovim's \\ N)",
           kitty_t == "Ctrl + Alt + T" && nvim_n == "\\ N", @"$kitty_t / $nvim_n");
    check ("Settings: a shortcut with no key reads Off; a key another shortcut has is the same key",
           Shortcuts.shown ("nvim", "") == "Off" && Shortcuts.same ("tmux", "n", "n")
           && Shortcuts.same ("desktop", "super+x", "Super + X"), Shortcuts.shown ("nvim", ""));

    // Settings speaks your language, and a key's name doesn't: in Turkish, the capital of i is İ
    string out_tr, err_tr;
    var locales = tmp + "/locales";
    DirUtils.create (locales, 0755);
    run_env ({"localedef", "-i", "tr_TR", "-f", "UTF-8", locales + "/tr_TR.UTF-8"}, null, out out_tr, out err_tr);
    var turkish = in_child (() => {
        Environment.set_variable ("LOCPATH", locales, true);
        if (Intl.setlocale (LocaleCategory.CTYPE, "tr_TR.UTF-8") == null)
            return 3;
        print ("%s, %s, %s", converted (Shortcuts.hypr, "super+shift+i") ?? "refused",
               converted (Shortcuts.kitty, "Ctrl + Shift + INSERT") ?? "refused", Cleanup.key ("GIMP"));
        return 0;
    }, out out_tr, out err_tr);
    if (turkish == 3)
        print ("SKIP a Turkish locale can't be made here\n");
    else
        check ("keys' and apps' names are the same in every language (Turkish has its own i)",
               out_tr == "SUPER + SHIFT + I, ctrl+shift+insert, gimp", out_tr);

    var env = own_env (tmp + "/keys");
    string[] loaded = {};
    if (installed ("tmux")) {
        var sock = "t";   // short, as above
        string out_text, err_text, ignored_out, ignored_err;
        // the whole prefix table: send-prefix is on your prefix, whichever key you gave it
        var code = run_env ({"tmux", "-L", sock, "-f", "/dev/null", "start-server", ";", "source-file",
                             tree + "/tmux/keys.conf", ";", "list-keys", "-T", "prefix"}, env, out out_text,
                            out err_text, 10);
        run_env ({"tmux", "-L", sock, "kill-server"}, env, out ignored_out, out ignored_err, 10);
        check ("tmux/keys.conf loads in tmux", code == 0 && out_text.contains ("send-prefix"),
               (out_text + err_text).strip ());
        // every sign as the prefix, and keys that aren't: the file still loads whole
        string[] broken = {};
        string[] prefixes = {"Foo", "Ctrl + Foo"};
        for (var c = '!'; c <= '~'; c++)
            if (c != '+' && (!c.isalnum () || c == 'c' || c == 'n'))   // c and n: defaults moved off below
                prefixes += c.to_string ();
        foreach (var p in new string[] {"'", "\"", ";", "#", "$", "~", "{", "\\"})
            prefixes += "Alt + " + p;
        foreach (var p in prefixes) {
            var given = new Json.Object ();
            var mine = new Json.Object ();
            mine.set_string_member ("prefix", p);
            mine.set_string_member ("new_window", "Ctrl + Y");
            mine.set_string_member ("next_window", "Foo");
            var in_app = new Json.Object ();
            in_app.set_object_member ("tmux", mine);
            given.set_object_member ("shortcuts", in_app);
            var conf = tmp + "/prefix.conf";
            write (conf, Shortcuts.tmux_lines (given, (t) => {}) + "\n");
            code = run_env ({"tmux", "-L", sock, "-f", "/dev/null", "start-server", ";", "source-file", conf, ";",
                             "show-options", "-g", "prefix", ";", "list-keys", "-T", "prefix"}, env, out out_text,
                            out err_text, 10);
            run_env ({"tmux", "-L", sock, "kill-server"}, env, out ignored_out, out ignored_err, 10);
            if (code != 0 || err_text != "" || !Regex.match_simple ("C-y +new-window", out_text)
                || !out_text.contains ("send-prefix")
                || out_text.contains ("prefix C-b\n") != p.has_suffix ("Foo"))
                broken += p;
        }
        check ("tmux: any sign can be the prefix, a key that isn't one leaves Ctrl + B, and tmux takes every line",
               broken.length == 0, joined (broken, " "));
        loaded += "tmux";
    }
    if (installed ("kitty")) {
        var code_py = "import sys; from kitty.config import load_config; "
                      + "o = load_config(sys.argv[-1]); print(len(o.keyboard_modes[''].keymap))";
        string out_text, err_text;
        var code = run_env ({"kitty", "+runpy", code_py, tree + "/kitty/kitty.conf"}, env, out out_text, out err_text);
        check ("kitty.conf (with keys.conf) loads in kitty, without complaints", code == 0 && err_text.strip () == "",
               (out_text + err_text).strip ());
        loaded += "kitty";
    }
    if (installed ("nvim")) {
        string detail;
        var ok = nvim_follows (out detail);
        check ("Neovim maps the keys you give, and follows keys.lua when it changes", ok, detail);
        loaded += "Neovim";
    }
    if (loaded.length < 3)
        print ("SKIP some apps aren't installed: only %s checked\n", joined (loaded));
}

/* A headless Neovim with a copy of nvim/ as its config: keys.lua drawn with a key
 * for :Themes is mapped at once, and cleared again. */
bool nvim_follows (out string detail) {
    var cfg = tmp + "/nvim-config";
    copy_tree (tree + "/nvim", cfg + "/nvim", "lazy-lock.json");
    var keys = cfg + "/nvim/lua/hyppuccin/keys.lua";
    write (keys, "return {\n\n}\n");   // as shipped, no keys: the ones you gave never fail it
    var given = Shortcuts.nvim_lines (obj ("{\"shortcuts\": {\"nvim\": {\"themes\": \"\\\\ n\"}}}"));
    var script = cfg + "/follow.lua";
    var keys_json = new Json.Node (Json.NodeType.VALUE);
    keys_json.set_string (keys);
    var given_json = new Json.Node (Json.NodeType.VALUE);
    given_json.set_string (given);
    write (script, """
vim.opt.rtp:prepend(vim.fn.stdpath("config"))
local sc = require("hyppuccin.shortcuts")
sc.setup()
local out = { vim.fn.maparg("<Bslash>n", "n") }
local function draw(rows)
  local f = io.open(%s, "w")
  f:write("return {\n" .. rows .. "\n}\n")
  f:close()
end
draw(%s)
vim.wait(3000, function() return vim.fn.maparg("<Bslash>n", "n") ~= "" end, 20)
out[2] = vim.fn.maparg("<Bslash>n", "n") .. " " .. tostring(sc.given.Themes)
draw("")
vim.wait(3000, function() return vim.fn.maparg("<Bslash>n", "n") == "" end, 20)
out[3] = vim.fn.maparg("<Bslash>n", "n")
io.stdout:write(vim.json.encode(out))
""".printf (Json.to_string (keys_json, false), Json.to_string (given_json, false)));
    var env = Environ.get ();
    env = Environ.set_variable (env, "XDG_CONFIG_HOME", cfg);
    env = Environ.set_variable (env, "XDG_STATE_HOME", tmp + "/nvim-state");
    env = Environ.set_variable (env, "XDG_DATA_HOME", tmp + "/nvim-data");
    string out_text, err_text;
    run_env ({"nvim", "--headless", "--clean", "-l", script}, env, out out_text, out err_text);
    detail = (out_text + err_text).strip ();
    return out_text == "[\"\",\"<Cmd>Themes<CR> \\\\ n\",\"\"]";
}

int main (string[] argv) {
    if (argv.length < 2 || !FileUtils.test (argv[1] + "/rice.toml", FileTest.EXISTS)) {
        printerr ("usage: tools2-test TREE (a scratch copy of the project, drawn)\n");
        return 2;
    }
    tree = argv[1];
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);   // Common.root (): the copy, never the live project
    try {
        tmp = DirUtils.make_tmp ("tools2-test-XXXXXX");
    } catch (FileError e) {
        printerr ("tools2-test: %s\n", e.message);
        return 2;
    }
    health_check ();
    hardware_check ();
    home_cleanup ();
    cleanup_keeps ();
    flatpak_folder_checks ();
    cleanup_pieces ();
    shortcut_names ();
    stock_keys ();
    shortcut_keys ();
    remove_tree (tmp);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}
}
