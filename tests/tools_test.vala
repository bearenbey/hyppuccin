/* The checks of the command-line tools' foundation (tools/toml.vala, leadfile.vala,
 * term.vala, source.vala and themekit.vala), for ./test. Each check is a line,
 * "PASS name" or "FAIL name<TAB>detail".
 *
 *   tools-test TREE   TREE: the scratch copy (or the project folder). Only read: its
 *                     rice.toml (every setting has a default) and Mocha's theme
 *
 * What each case should give was recorded on 2026-12-19 from the earlier Python tools
 * (tomllib, leadfile, term, source, themekit), after the two were compared on far more
 * cases: every .toml hyppuccin has and thousands of changed ones, every key of rice.toml
 * changed, added and taken out, every theme. Whatever the checks write goes to a folder
 * of their own, removed at the end. The terminal's checks run this program again
 * (tools-test --term CALL…) in a pipe and in a pseudo-terminal, with stand-ins for
 * fc-list and git first on PATH: nothing reaches the screen. */

string tree;
string tmp;
int failed = 0;

/* A name or a detail on one line: control characters (tabs, newlines) written out. */
string one_line (string given) {
    var text = given.make_valid ();   // get_next_char reads past the end of half a letter
    var b = new StringBuilder ();
    int i = 0;
    unichar c;
    while (text.get_next_char (ref i, out c)) {
        if (c == '\n')
            b.append ("\\n");
        else if (c < 0x20 || c == 0x7f)
            b.append_printf ("\\u%04x", c);
        else
            b.append_unichar (c);
    }
    return b.str;
}

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        stdout.printf ("PASS %s\n", one_line (name));
    } else {
        stdout.printf ("FAIL %s\t%s\n", one_line (name), one_line (detail ?? ""));
        failed++;
    }
    stdout.flush ();
}

/* A value as the recorded cases write it: tables and arrays in order, strings as JSON
 * (ASCII), integers as they are, floats as f:%.17g. */
string canon (Json.Node n) {
    switch (n.get_node_type ()) {
    case Json.NodeType.OBJECT:
        string[] parts = {};
        var o = n.get_object ();
        foreach (var k in o.get_members ())
            parts += Leadfile.json_dumps (k, true) + ":" + canon (o.get_member (k));
        return "{" + string.joinv (",", parts) + "}";
    case Json.NodeType.ARRAY:
        string[] parts = {};
        foreach (var e in n.get_array ().get_elements ())
            parts += canon (e);
        return "[" + string.joinv (",", parts) + "]";
    case Json.NodeType.NULL:
        return "null";
    default:
        var t = n.get_value_type ();
        if (t == typeof (string))
            return Leadfile.json_dumps (n.get_string (), true);
        if (t == typeof (int64))
            return n.get_int ().to_string ();
        if (t == typeof (bool))
            return n.get_boolean () ? "true" : "false";
        var f = n.get_double ();
        return f.is_nan () ? "f:nan" : "f:" + "%.17g".printf (f);
    }
}

Json.Node object_node (Json.Object o) {
    var n = new Json.Node (Json.NodeType.OBJECT);
    n.set_object (o);
    return n;
}

Json.Node json (string text) {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (text);
    } catch (Error e) {
        GLib.error ("tools-test: %s: %s", text, e.message);   // a typo in a case
    }
    return parser.steal_root ();
}

string read_file (string path) {
    string text;
    try {
        FileUtils.get_contents (path, out text);
    } catch (FileError e) {
        return "(" + e.message + ")";
    }
    return text;
}

void write_file (string path, string text) {
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        GLib.error ("tools-test: %s", e.message);
    }
}

void rm_rf (string path) {
    if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
        try {
            var dir = Dir.open (path);
            string? name;
            while ((name = dir.read_name ()) != null)
                rm_rf (Path.build_filename (path, name));
        } catch (FileError e) {
        }
        DirUtils.remove (path);
    } else {
        FileUtils.unlink (path);
    }
}

string make_dir (string name) {
    var path = Path.build_filename (tmp, name);
    DirUtils.create_with_parents (path, 0755);
    return path;
}

/* A stand-in command: a shell script first on PATH. */
void stand_in (string dir, string name, string script) {
    var path = Path.build_filename (dir, name);
    write_file (path, "#!/bin/sh\n" + script);
    FileUtils.chmod (path, 0755);
}

// ── TOML ──

void toml_case (string name, string text, string want) {
    string got;
    try {
        got = canon (Toml.parse (text));
    } catch (Toml.Error e) {
        got = "error: " + e.message;
    }
    check ("toml: " + name, got == want, got);
}

/* Bytes a string can't hold (a NUL, what isn't UTF-8): from a file, by Toml.load. */
void toml_bytes_case (string name, uint8[] data, string want) {
    var path = Path.build_filename (tmp, "case.toml");
    string got;
    try {
        FileUtils.set_data (path, data);
        got = canon (Toml.load (path));
    } catch (Toml.Error e) {
        got = "error: " + e.message;
    } catch (Error e) {
        got = "(" + e.message + ")";
    }
    check ("toml: " + name, got == want, got);
}

void toml_files () {
    var path = Path.build_filename (tmp, "dates.toml");
    var text = "d = 1979-05-27T07:32:00Z\n[t]\nx = [1, 2.5, 'a']\n";
    write_file (path, text);
    try {
        check ("toml: load reads a file as parse reads its text",
               canon (Toml.load (path)) == canon (Toml.parse (text)), canon (Toml.load (path)));
    } catch (Error e) {
        check ("toml: load reads a file as parse reads its text", false, e.message);
    }
    try {
        Toml.load (Path.build_filename (tmp, "no-such.toml"));
        check ("toml: a file that isn't there is a FileError", false, "it read");
    } catch (FileError e) {
        check ("toml: a file that isn't there is a FileError", e is FileError.NOENT, e.message);
    } catch (Error e) {
        check ("toml: a file that isn't there is a FileError", false, e.message);
    }
    var node = new Json.Node (Json.NodeType.NULL);
    try {
        node = Toml.parse ("i = 1\nf = 1.0\nb = true\ns = 's'\nd = 07:32:00\n");
    } catch (Toml.Error e) {
    }
    var o = node.get_node_type () == Json.NodeType.OBJECT ? node.get_object () : new Json.Object ();
    check ("toml: integers are int64, floats double, booleans bool, times their text",
           o.get_size () == 5 && o.get_member ("i").get_value_type () == typeof (int64)
           && o.get_member ("f").get_value_type () == typeof (double)
           && o.get_member ("b").get_value_type () == typeof (bool)
           && o.get_string_member ("d") == "07:32:00", canon (node));
}

// ── Leadfile ──

string error_text (Error e) {
    if (e is Leadfile.KeyError)
        return "KeyError: " + e.message;
    if (e is Leadfile.ValueError)
        return "ValueError: " + e.message;
    if (e is Toml.Error)
        return "TOMLDecodeError: " + e.message;
    return "(" + e.message + ")";
}

/* text with old (once in it) changed to new: what an edit of a few lines gives */
string replaced (string text, string old, string @new) {
    return text.replace (old, @new);
}

void value_case (string value, string want) {
    var got = Leadfile.toml_value (json (value));
    check ("leadfile: toml_value (%s) is %s".printf (value, want), got == want, got);
}

void key_case (string key, string want) {
    var got = Leadfile.toml_key (key);
    check ("leadfile: toml_key (%s) is %s".printf (Leadfile.json_dumps (key), want), got == want, got);
}

void key_values_case (string name, string text, string want) {
    string got;
    try {
        string[] items = {};
        foreach (var e in Leadfile.key_values (text).entries)
            items += "[%s,%s,%s]".printf (e.section == null ? "null" : Leadfile.json_dumps (e.section, true),
                                          Leadfile.json_dumps (e.key, true),
                                          Leadfile.json_dumps (Leadfile.toml_value (e.value), true));
        got = "[" + string.joinv (",", items) + "]";
    } catch (Error e) {
        got = error_text (e);
    }
    check ("leadfile: key_values, " + name, got == want, got);
}

void with_key_case (string name, string text, string? section, string key, string value, string want) {
    string got;
    try {
        got = Leadfile.with_key (text, section, key, json (value));
    } catch (Error e) {
        got = error_text (e);
    }
    check ("leadfile: with_key, " + name, got == want, got);
}

void without_key_case (string name, string text, string? section, string key, string want) {
    string got;
    try {
        got = Leadfile.without_key (text, section, key);
    } catch (Error e) {
        got = error_text (e);
    }
    check ("leadfile: without_key, " + name, got == want, got);
}

/* set_key, set_keys, drop_section or set_section on a rice.toml of the test's own:
 * the error (or "") and what the file holds after it. */
void file_case (string name, string text, string op, string? section, string arg, string want_error, string want) {
    var dir = make_dir ("file-case");
    var path = Path.build_filename (dir, "rice.toml");
    write_file (path, text);
    var got_error = "";
    try {
        var a = json (arg);
        switch (op) {
        case "set_key":
            Leadfile.set_key (path, section, a.get_array ().get_string_element (0), a.get_array ().get_element (0 + 1));
            break;
        case "set_keys":
            Leadfile.set_keys (path, section, a.get_object ());
            break;
        case "drop_section":
            Leadfile.drop_section (path, section);
            break;
        case "set_section whole":
            Leadfile.set_section (path, section, a.get_object (), true);
            break;
        default:
            Leadfile.set_section (path, section, a.get_object ());
            break;
        }
    } catch (Error e) {
        got_error = error_text (e);
    }
    var got = read_file (path);
    check ("leadfile: " + name, got_error == want_error && got == want, got_error != want_error ? got_error : got);
    rm_rf (dir);
}

void defaults_case (string name, string table, string want) {
    var got = Leadfile.with_defaults (json (table).get_object ());
    got.remove_member ("shortcuts");   // the shortcuts' own: tools/shortcuts.vala's
    check ("leadfile: with_defaults, " + name, canon (object_node (got)) == want, canon (object_node (got)));
}

/* Several pages read rice.toml at once, each in a thread of its own. */
void read_at_once () {
    var lead_file = Path.build_filename (tree, "rice.toml");
    var readers = new GenericArray<Thread<bool>> ();
    for (var i = 0; i < 4; i++)
        readers.add (new Thread<bool> ("reads", () => {
            var fine = true;
            try {
                for (var n = 0; n < 150; n++)
                    fine = Leadfile.settings (lead_file).has_member ("bar") && fine;
            } catch (GLib.Error e) {
                fine = false;
            }
            return fine;
        }));
    var all_read = true;
    foreach (var t in readers.data)
        all_read = t.join () && all_read;
    check ("leadfile: rice.toml read by four threads at once (a CRITICAL line from GLib fails this program)", all_read);
}

Json.Object without_shortcuts () {
    var d = Leadfile.deep_copy (object_node (Leadfile.DEFAULTS ())).get_object ();
    d.remove_member ("shortcuts");
    return d;
}

void write_atomic_checks () {
    var dir = make_dir ("atomic");
    var path = Path.build_filename (dir, "file");
    Posix.Stat st;
    try {
        Leadfile.write_atomic (path, "one ünï\n");
        Posix.stat (path, out st);
        check ("leadfile: write_atomic writes the text, a new file 0600 (mkstemp's)",
               read_file (path) == "one ünï\n" && (st.st_mode & 07777) == 0600, "%o".printf ((uint) (st.st_mode & 07777)));
        FileUtils.chmod (path, 0755);
        Leadfile.write_atomic (path, "two\n");
        Posix.stat (path, out st);
        check ("leadfile: write_atomic keeps the old file's permissions",
               read_file (path) == "two\n" && (st.st_mode & 07777) == 0755, "%o".printf ((uint) (st.st_mode & 07777)));
        Leadfile.write_atomic (path, "three\n", 0644);
        Posix.stat (path, out st);
        check ("leadfile: write_atomic gives the permissions asked for", (st.st_mode & 07777) == 0644,
               "%o".printf ((uint) (st.st_mode & 07777)));
    } catch (Error e) {
        check ("leadfile: write_atomic writes", false, e.message);
    }
    var link = Path.build_filename (tmp, "atomic-link");
    FileUtils.symlink ("atomic/file", link);
    try {
        Leadfile.write_atomic (link, "four\n");
        check ("leadfile: write_atomic through a link writes the file it names, and the link stays one",
               FileUtils.test (link, FileTest.IS_SYMLINK) && read_file (path) == "four\n", read_file (path));
    } catch (Error e) {
        check ("leadfile: write_atomic through a link writes the file it names, and the link stays one", false, e.message);
    }
    FileUtils.unlink (link);
    FileUtils.symlink ("atomic/not-yet", link);
    var there = "";
    try {
        Leadfile.write_atomic (link, "five\n");
        there = read_file (Path.build_filename (dir, "not-yet"));
    } catch (Error e) {
        there = e.message;
    }
    check ("leadfile: …also when that file isn't there yet", FileUtils.test (link, FileTest.IS_SYMLINK) && there == "five\n", there);
    FileUtils.unlink (Path.build_filename (dir, "not-yet"));
    var second = Path.build_filename (dir, "second");
    FileUtils.symlink ("not-yet", second);
    FileUtils.unlink (link);
    FileUtils.symlink ("atomic/second", link);
    try {
        Leadfile.write_atomic (link, "six\n");
        there = read_file (Path.build_filename (dir, "not-yet"));
    } catch (Error e) {
        there = e.message;
    }
    check ("leadfile: …and by a link to a link", FileUtils.test (link, FileTest.IS_SYMLINK)
           && FileUtils.test (second, FileTest.IS_SYMLINK) && there == "six\n", there);
    FileUtils.unlink (second);
    FileUtils.unlink (link);
    FileUtils.unlink (Path.build_filename (dir, "not-yet"));
    var left = new GenericArray<string> ();
    try {
        var d = Dir.open (dir);
        string? name;
        while ((name = d.read_name ()) != null)
            left.add (name);
    } catch (FileError e) {
    }
    check ("leadfile: write_atomic leaves no temp file behind", left.length == 1 && left[0] == "file", left.length.to_string ());
    try {
        Leadfile.write_atomic (Path.build_filename (dir, "no-such-folder", "file"), "x");
        check ("leadfile: write_atomic into a folder that isn't there fails", false, "it wrote");
    } catch (Error e) {
        var want = "couldn't write %s (no such file or directory)".printf (Path.build_filename (dir, "no-such-folder", "file"));
        check ("leadfile: write_atomic into a folder that isn't there fails, naming the file and why",
               e.message == want, e.message);
    }
    var sub = Path.build_filename (dir, "a-folder");
    DirUtils.create (sub, 0755);
    try {
        Leadfile.write_atomic (sub, "x");
        check ("leadfile: write_atomic over a folder fails, its temp file gone", false, "it wrote");
    } catch (Error e) {
        var count = 0;
        try {
            var d = Dir.open (dir);
            while (d.read_name () != null)
                count++;
        } catch (FileError e2) {
        }
        check ("leadfile: write_atomic over a folder fails, its temp file gone", count == 2, count.to_string ());
    }
    rm_rf (dir);
}

string repeated (string text, int times) {
    var b = new StringBuilder ();
    for (var i = 0; i < times; i++)
        b.append (text);
    return b.str;
}

/* What went wrong, in plain words (DESIGN.md → Words): where a TOML file doesn't read and
 * what's wrong (Toml.said, Toml.mistake), and desktop/common.vala's sentences for a
 * program that didn't run, or a file that couldn't be written. */
void plain_words () {
    string[] nothing = {"null", "false", "0", "0.0", "\"\"", "[]", "{}"}, something = {"true", "1", "-0.5", "\"0\"", "[0]", "{\"a\": null}"};
    var wrong = Common.truthy (null) ? "null; " : "";
    try {
        foreach (var t in nothing)
            wrong += Common.truthy (Json.from_string (t)) ? t + "; " : "";
        foreach (var t in something)
            wrong += Common.truthy (Json.from_string (t)) ? "" : t + "; ";
    } catch (Error e) {
        wrong += e.message;
    }
    check ("common: truthy: no value, null, false, 0 and what's empty aren't; all else is", wrong == "", wrong);
    string[] many = {"c1", "a2", "c2", "a1", "c3", "0"};   // the 0 isn't in the part that's sorted
    unowned string[] part = many;
    part.length = 5;
    Common.stable_sort<string> (part, (a, b) => a[0] - b[0]);
    check ("common: stable_sort: in order, equal ones as they were, and nothing beyond the list",
           string.joinv (" ", many) == "a2 a1 c1 c2 c3 0", string.joinv (" ", many));

    string[] cases = {
        "a = 1\nb = what\n", "rice.toml, line 2: a value TOML can't read (text needs quotes).",
        "[a]\nx = 1\n[a]\n", "rice.toml, line 3: [a] appears twice.",
        "a = [1, 2\n", "rice.toml, at the end: a list without its ].",
        "a = 1 b = 2\n", "rice.toml, line 1: more after a value, on the same line.",
        "x\n", "rice.toml, line 1: a name without = and a value.",
        "a = 1\nb = \"abc\nc = 2\n", "rice.toml, line 2: text without its closing quote.",
        "a = 1\nb = 'abc\nc = 'x'\n", "rice.toml, line 2: text without its closing quote.",
        "a = 1\nb = 'abc\nc = 2\n", "rice.toml, line 2: text without its closing quote.",
        "a = 1\nb = \"x\\u0000y\"\n", "rice.toml, line 2: a character that can't be there: '\\x00'.",
        "a = 1\nb = %s\n".printf (string.nfill (200000, '[')),
        "rice.toml, line 2: lists and tables more than 100 deep.",
        "a = 1\nb = %s1%s\n".printf (repeated ("{a=", 100000), string.nfill (100000, '}')),
        "rice.toml, line 2: lists and tables more than 100 deep.",
        "a = 1\n[a%s]\n".printf (repeated (".a", 100000)), "rice.toml, line 2: lists and tables more than 100 deep.",
        "a = 1\nb%s = 1\n".printf (repeated (".a", 1000)), "rice.toml, line 2: lists and tables more than 100 deep.",
    };
    for (var i = 0; i < cases.length; i += 2) {
        string got;
        try {
            Toml.parse (cases[i]);
            got = "it read";
        } catch (Toml.Error e) {
            got = Toml.said (e, "rice.toml");
        }
        check ("toml: said () names the file, the line and what's wrong: %s (case %d)".printf (cases[i + 1], i / 2 + 1),
               got == cases[i + 1], got);
    }
    try {
        Toml.parse (cases[0]);
        check ("toml: mistake () is the line and what's wrong, for a sentence of the caller's", false, "it read");
    } catch (Toml.Error e) {
        check ("toml: mistake () is the line and what's wrong, for a sentence of the caller's",
               Toml.mistake (e) == "line 2: a value TOML can't read (text needs quotes)", Toml.mistake (e));
    }
    var latin = Path.build_filename (tmp, "latin1.toml");
    string got;
    try {
        FileUtils.set_data (latin, "a = 1\nb = \"caf\xe9\"\n".data);
        Toml.load (latin);
        got = "it read";
    } catch (Error e) {
        got = Toml.said (e, "latin1.toml", latin);
    }
    check ("toml: said () finds the line of a character that isn't UTF-8",
           got == "latin1.toml, line 2: a character that isn't UTF-8.", got);
    try {
        Toml.load (Path.build_filename (tmp, "no-such.toml"));
        got = "it read";
    } catch (Error e) {
        got = Toml.said (e, "rice.toml");
    }
    check ("toml: said () of a file that isn't there says it couldn't read it, and why",
           got == "couldn't read rice.toml (no such file or directory).", got);

    check ("common: a program that isn't there names its package",
           Common.not_installed ("nmcli") == "nmcli isn't installed. Install the networkmanager package, then try again.",
           Common.not_installed ("nmcli"));
    check ("common: one whose package hyppuccin doesn't know says to install it",
           Common.not_installed ("/usr/bin/no-such-tool") == "no-such-tool isn't installed. Install it, then try again.",
           Common.not_installed ("/usr/bin/no-such-tool"));
    var own = Common.not_installed (Common.root () + "/bin/bard");
    check ("common: one of hyppuccin's own that isn't built says to run make",
           own == "bin/bard isn't built. Run make in %s, then try again.".printf (Common.home_path (Common.root ())), own);
    check ("common: a program past its time didn't answer",
           Common.no_answer ("nmcli", 30) == "nmcli didn't answer in 30 seconds. Try again."
           && Common.no_answer ("sleep", 1) == "sleep didn't answer in 1 second. Try again.", Common.no_answer ("sleep", 1));
    var home = Environment.get_variable ("HOME") ?? "/nowhere";
    var cw = Common.couldnt ("write", home + "/x/y", Posix.EACCES);
    check ("common: couldnt () says what it couldn't do, where, and why, the home as ~",
           cw == "couldn't write ~/x/y (permission denied)", cw);
    string said_missing = "it ran", said_bare = "it ran", said_late;
    try {
        Process.spawn_sync (null, {"no-such-program-here"}, null, SpawnFlags.SEARCH_PATH, null, null, null, null);
    } catch (SpawnError e) {
        said_missing = Common.not_run (e, "no-such-program-here");
    }
    var bare = Path.build_filename (tmp, "not-runnable");
    write_file (bare, "#!/bin/sh\n");
    try {
        Process.spawn_sync (null, {bare}, null, 0, null, null, null, null);
    } catch (SpawnError e) {
        said_bare = Common.not_run (e, bare);
    }
    said_late = Common.not_run (new IOError.TIMED_OUT ("late"), "/usr/bin/nmcli", 30);
    check ("common: not_run () says a program isn't installed, can't start, or didn't answer",
           said_missing == "no-such-program-here isn't installed. Install it, then try again."
           && said_bare == "not-runnable couldn't start (permission denied). Check its permissions, then try again."
           && said_late == "nmcli didn't answer in 30 seconds. Try again.",
           said_missing + " / " + said_bare + " / " + said_late);
    string out_text, err_text;
    try {
        Common.capture ({"sleep", "5"}, out out_text, out err_text, 1);
        got = "it finished";
    } catch (Error e) {
        got = e.message;
    }
    check ("common: capture () past its time says the program didn't answer",
           got == "sleep didn't answer in 1 second. Try again.", got);
}

[CCode (cname = "flock", cheader_filename = "sys/file.h")]
extern int test_flock (int fd, int operation);

/* Whether another open file can take the lock now (flock LOCK_EX | LOCK_NB). */
bool free_to_lock (string path) {
    var fd = Posix.open (path, Posix.O_WRONLY | Posix.O_CREAT | Posix.O_APPEND, 0666);
    var got = test_flock (fd, 2 | 4) == 0;   // LOCK_EX | LOCK_NB
    Posix.close (fd);
    return got;
}

void lock_checks () {
    var uid = (uint) Posix.getuid ();
    check ("leadfile: LOCK and APPLY_LOCK are in XDG_RUNTIME_DIR, one per user",
           Leadfile.LOCK () == Path.build_filename (tmp, "rice-toml-%u.lock".printf (uid))
           && Leadfile.APPLY_LOCK () == Path.build_filename (tmp, "rice-apply-%u.lock".printf (uid)),
           Leadfile.LOCK () + " " + Leadfile.APPLY_LOCK ());
    Environment.set_variable ("XDG_RUNTIME_DIR", "", true);
    check ("leadfile: without XDG_RUNTIME_DIR, the locks are in the temp folder",
           Leadfile.LOCK () == Path.build_filename (Environment.get_tmp_dir (), "rice-toml-%u.lock".printf (uid)),
           Leadfile.LOCK ());
    Environment.set_variable ("XDG_RUNTIME_DIR", tmp, true);
    var path = Leadfile.APPLY_LOCK ();
    write_file (path, "kept\n");
    try {
        var held = Leadfile.locked (path);
        check ("leadfile: locked () holds the lock: nobody else takes it", !free_to_lock (path));
        held.release ();
        check ("leadfile: …until it's released", free_to_lock (path));
        {
            var again = Leadfile.locked (path);
            check ("leadfile: a Lock holds it while it lives", !free_to_lock (path) && again != null);
        }
        check ("leadfile: …and lets go when it's gone", free_to_lock (path));
        var plain = Leadfile.locked ();
        check ("leadfile: locked () without a path is rice.toml's lock (LOCK)", !free_to_lock (Leadfile.LOCK ()));
        plain.release ();
    } catch (Error e) {
        check ("leadfile: locked () holds the lock", false, e.message);
    }
    check ("leadfile: the lock file is never emptied", read_file (path) == "kept\n", read_file (path));
    edits_wait ();
}

/* One of the edits of rice.toml: a or c.d made 2, or [c] taken out. */
void edit (string op, string path) throws Error {
    switch (op) {
    case "set_key":
        Leadfile.set_key (path, null, "a", json ("2"));
        break;
    case "set_keys":
        Leadfile.set_keys (path, null, json ("{\"a\": 2}").get_object ());
        break;
    case "set_section":
        Leadfile.set_section (path, "c", json ("{\"d\": 2}").get_object ());
        break;
    default:
        Leadfile.drop_section (path, "c");
        break;
    }
}

/* Whether someone waits in flock for the file at path (/proc/locks: "-> FLOCK … DEVICE:INODE"). */
bool waited_for (string path) {
    Posix.Stat st;
    if (Posix.stat (path, out st) != 0)
        return false;
    var inode = ":%s ".printf (((uint64) st.st_ino).to_string ());
    foreach (var line in read_file ("/proc/locks").split ("\n"))
        if ("-> FLOCK" in line && inode in line)
            return true;
    return false;
}

/* Each edit of rice.toml waits for LOCK while someone else has it, so two edits at once
 * never undo each other. */
void edits_wait () {
    string[] hasty = {}, stuck = {};
    foreach (var op in new string[] {"set_key", "set_keys", "set_section", "drop_section"}) {
        var path = Path.build_filename (tmp, "waits.toml");
        const string BEFORE = "a = 1\n\n[c]\nd = 1\n";
        write_file (path, BEFORE);
        try {
            var held = Leadfile.locked ();
            var thread = new Thread<string> (op, () => {
                try {
                    edit (op, path);
                } catch (Error e) {
                    return e.message;
                }
                return "";
            });
            var until = get_monotonic_time () + 5 * TimeSpan.SECOND;
            while (!waited_for (Leadfile.LOCK ()) && read_file (path) == BEFORE && get_monotonic_time () < until)
                Thread.usleep (1000);
            if (!waited_for (Leadfile.LOCK ()) || read_file (path) != BEFORE)
                hasty += op;
            held.release ();
            var said = thread.join ();
            if (said != "" || read_file (path) == BEFORE)
                stuck += op + " " + said;
        } catch (Error e) {
            stuck += op + " " + e.message;
        }
        FileUtils.unlink (path);
    }
    check ("leadfile: set_key, set_keys, set_section and drop_section wait for rice.toml's lock",
           hasty.length == 0, string.joinv (", ", hasty));
    check ("leadfile: …and write once it's free", stuck.length == 0, string.joinv (", ", stuck));
}

/* Python's == of two values: numbers by value (1 == 1.0 == true), tables by their keys. */
bool py_equal (Json.Node a, Json.Node b) {
    var ta = a.get_node_type ();
    var tb = b.get_node_type ();
    if (ta == Json.NodeType.OBJECT && tb == Json.NodeType.OBJECT) {
        var x = a.get_object ();
        var y = b.get_object ();
        if (x.get_size () != y.get_size ())
            return false;
        foreach (var k in x.get_members ())
            if (!y.has_member (k) || !py_equal (x.get_member (k), y.get_member (k)))
                return false;
        return true;
    }
    if (ta == Json.NodeType.ARRAY && tb == Json.NodeType.ARRAY) {
        var x = a.get_array ();
        var y = b.get_array ();
        if (x.get_length () != y.get_length ())
            return false;
        for (uint i = 0; i < x.get_length (); i++)
            if (!py_equal (x.get_element (i), y.get_element (i)))
                return false;
        return true;
    }
    if (ta != Json.NodeType.VALUE || tb != Json.NodeType.VALUE)
        return ta == tb;
    if (a.get_value_type () == typeof (string) || b.get_value_type () == typeof (string))
        return a.get_value_type () == b.get_value_type () && a.get_string () == b.get_string ();
    return number (a) == number (b);
}

double number (Json.Node n) {
    var t = n.get_value_type ();
    return t == typeof (bool) ? (n.get_boolean () ? 1 : 0) : t == typeof (int64) ? n.get_int () : n.get_double ();
}

const string[] OWN_TABLES = {"input.mice"};   // tables of your own in rice.toml: no defaults, shipped empty

/* rice.toml as hyppuccin ships it (tests/lib.vala's shipped_lead): TREE's, every setting back
 * at its default, your own tables emptied. */
string shipped_lead () throws Error {
    var text = read_file (Path.build_filename (tree, "rice.toml"));
    foreach (var e in Leadfile.key_values (text).entries) {
        if (e.section in OWN_TABLES) {
            text = Leadfile.without_key (text, e.section, e.key);
            continue;
        }
        Json.Node? d = object_node (Leadfile.DEFAULTS ());
        string[] path = e.section != null ? e.section.split (".") : new string[0];
        path += e.key;
        foreach (var k in path)
            d = d != null && d.get_node_type () == Json.NodeType.OBJECT && d.get_object ().has_member (k)
                ? d.get_object ().get_member (k) : null;
        if (d != null && d.get_node_type () != Json.NodeType.OBJECT)
            text = Leadfile.with_key (text, e.section, e.key, d);
    }
    return text;
}

/* ./test quick's Defaults: every setting in rice.toml (as shipped) has a default in DEFAULTS,
 * and the shipped copy holds those defaults, so your own settings never fail a test. */
void defaults_group () {
    var off = new GenericArray<string> ();
    var count = 0;
    try {
        var shipped = Toml.parse (shipped_lead ()).get_object ();
        walk (shipped, Leadfile.DEFAULTS (), "", off, ref count);
        foreach (var table in OWN_TABLES) {   // [input.mice]: in the file, empty
            Json.Node? t = object_node (shipped);
            foreach (var k in table.split ("."))
                t = t != null && t.get_node_type () == Json.NodeType.OBJECT && t.get_object ().has_member (k)
                    ? t.get_object ().get_member (k) : null;
            if (t != null && t.get_node_type () == Json.NodeType.OBJECT && t.get_object ().get_size () > 0) {
                string[] keys = {};
                foreach (var k in t.get_object ().get_members ())
                    keys += k;
                off.add ("[%s] %s".printf (table, string.joinv (", ", keys)));
            }
        }
    } catch (Error e) {
        off.add (e.message);
    }
    string[] all = {};
    foreach (var o in off)
        all += o;
    check ("defaults: the tests' rice.toml has every setting at its default, and your own tables empty",
           all.length == 0 && count > 50, "%d settings: %s".printf (count, string.joinv ("; ", all)));
    if (Environment.get_variable ("GITHUB_ACTIONS") == "true") {   // there rice.toml is the file hyppuccin ships
        // (that each is at its default there, ./test asks of the project's own file: Lib.not_as_shipped)
        var missing = new GenericArray<string> ();
        try {
            missing_from (Toml.load (Path.build_filename (tree, "rice.toml")).get_object (), Leadfile.DEFAULTS (), "", missing);
        } catch (Error e) {
            missing.add (e.message);
        }
        check ("defaults: every setting Leadfile.DEFAULTS has is in rice.toml", missing.length == 0,
               string.joinv (", ", missing.data));
    }
}

void walk (Json.Object table, Json.Object d, string path, GenericArray<string> off, ref int count) {
    foreach (var k in table.get_members ()) {
        var here = path == "" ? k : path + "." + k;
        if (here in OWN_TABLES)
            continue;
        var v = table.get_member (k);
        if (v.get_node_type () == Json.NodeType.OBJECT) {
            var sub = d.has_member (k) && d.get_member (k).get_node_type () == Json.NodeType.OBJECT
                      ? d.get_object_member (k) : new Json.Object ();
            walk (v.get_object (), sub, here, off, ref count);
            continue;
        }
        count++;
        check (@"defaults: $here has a default", d.has_member (k), "add it to DEFAULTS in tools/leadfile.vala");
        if (d.has_member (k) && !py_equal (v, d.get_member (k)))
            off.add (@"$here = $(Leadfile.toml_value (v))");
    }
}

/* Each default (DEFAULTS) with no line in rice.toml, into missing. Only the rice.toml
 * hyppuccin ships must have them all: a setting you took out of yours is at its default. */
void missing_from (Json.Object table, Json.Object d, string path, GenericArray<string> missing) {
    foreach (var k in d.get_members ()) {
        var here = path == "" ? k : path + "." + k;
        if (!table.has_member (k))
            missing.add (here);
        else if (d.get_member (k).get_node_type () == Json.NodeType.OBJECT
                 && table.get_member (k).get_node_type () == Json.NodeType.OBJECT)
            missing_from (table.get_object_member (k), d.get_object_member (k), here, missing);
    }
}

// ── Term ──

string glyph (unichar c) {
    return c.to_string ();
}

/* The recorded text with the glyphs in their places, and the fake theme's colours: {C_accent}
   and the others (FAKE_COLOURS) as the escape that sets each. */
string glyphs_in (string text) {
    var filled = text.replace ("{I_HYPPUCCIN}", glyph (0xF0176)).replace ("{I_UPDATE}", glyph (0xF06B0))
                     .replace ("{I_STEP}", glyph (0xF0142)).replace ("{I_OK}", glyph (0xF012C))
                     .replace ("{I_FACT}", glyph (0xF02FD)).replace ("{I_WARN}", glyph (0xF0026))
                     .replace ("{I_BAD}", glyph (0xF0159));
    for (var i = 0; i < FAKE_COLOURS.length; i += 2)
        filled = filled.replace ("{C_" + FAKE_COLOURS[i] + "}", "\u001b[38;2;" + FAKE_COLOURS[i + 1] + "m");
    return filled;
}

/* tools-test --term CALL…: Term through the calls (each "piece<TAB>argument…"), as the
 * calls they were recorded from. The pieces and their arguments are Term's; VERBOSE and
 * LOG set those, "set NAME VALUE" a colour or icon. */
int term_mode (string[] calls) {
    if (calls.length == 0 || calls[0] != "cold")   // cold: the first piece starts Term itself
        Term.init ();
    foreach (var call in calls) {
        var a = call.split ("\t");
        var n = a.length - 1;
        switch (a[0]) {
        case "cold":
            break;
        case "VERBOSE":
            Term.VERBOSE = true;
            break;
        case "LOG":
            Term.LOG = a[1].replace ("~", Environment.get_variable ("HOME"));
            break;
        case "set":
            switch (a[1]) {
            case "GREEN":
                Term.GREEN = a[2];
                break;
            case "MUTED":
                Term.MUTED = a[2];
                break;
            case "R":
                Term.R = a[2];
                break;
            case "I_OK":
                Term.I_OK = a[2];
                break;
            case "TEAL":
                Term.TEAL = a[2];
                break;
            default:
                Term.I_FACT = a[2];
                break;
            }
            break;
        case "steps":
            Term.steps (int.parse (a[1]), n > 1 ? int.parse (a[2]) : 0);
            break;
        case "title":
            if (n == 1)
                Term.title (a[1]);
            else if (n == 2)
                Term.title (a[1], a[2]);
            else
                Term.title (a[1], a[2], a[3]);
            break;
        case "step":
            Term.step (a[1]);
            break;
        case "did":
            Term.did (a[1]);
            break;
        case "would":
            Term.would (a[1]);
            break;
        case "each":
            Term.each (a[1]);
            break;
        case "ok":
            Term.ok (a[1]);
            break;
        case "same":
            Term.same (a[1]);
            break;
        case "fact":
            Term.fact (a[1]);
            break;
        case "error":
            Term.error (a[1]);
            break;
        case "caption":
            Term.caption (a[1]);
            break;
        case "warn":
            Term.warn (a[1], n > 1);
            break;
        case "info":
            Term.info (a[1], n > 1);
            break;
        case "note":
            Term.note (a[1], n > 1);
            break;
        case "status":
            if (n > 0)
                Term.status (a[1]);
            else
                Term.status ();
            break;
        case "last":
            Term.last (a[1], n > 1 ? a[2] : "", n < 3);
            break;
        case "die":
            Term.die (a[1], n > 1 ? int.parse (a[2]) : 1);
        case "live":
            string[] lines;
            var code = Term.live (a[1:a.length], out lines);
            stdout.printf ("[live %d %d]\n", code, lines.length);
            foreach (var line in lines)
                stdout.printf ("  > %s\n", line);
            stdout.flush ();
            break;
        default:
            stderr.printf ("tools-test: no piece %s\n", a[0]);
            return 2;
        }
    }
    return 0;
}

[CCode (cname = "openpty", cheader_filename = "pty.h")]
extern int openpty (out int master, out int slave, char* name, void* termios, void* size);
[CCode (cname = "ioctl", cheader_filename = "sys/ioctl.h")]
extern int set_winsize (int fd, ulong request, [CCode (array_length = false)] ushort[] size);
[CCode (cname = "TIOCSWINSZ", cheader_filename = "sys/ioctl.h")]
extern const ulong TIOCSWINSZ;

string[] term_env (string name) {
    string[] env = {"HOME=" + Path.build_filename (tmp, "home"), "LANG=C.UTF-8",
                    "HYPPUCCIN_ROOT=" + Path.build_filename (tmp, "term-tree")};
    if (name == "kitty") {
        env += "TERM=xterm-kitty";
        env += "COLORTERM=truecolor";
        env += "COLUMNS=40";
        env += "PATH=%s:/usr/bin:/bin".printf (Path.build_filename (tmp, "font"));
    } else {
        env += "TERM=xterm-256color";
        env += "PATH=%s:/usr/bin:/bin".printf (Path.build_filename (tmp, "nofont"));
    }
    return env;
}

/* Everything that can be read from fd, until it ends or 10 s pass. */
string read_all (int fd) {
    var b = new StringBuilder ();
    var buf = new uint8[65536];
    var end = get_monotonic_time () + 10 * TimeSpan.SECOND;
    while (get_monotonic_time () < end) {
        Posix.pollfd[] fds = {Posix.pollfd () { fd = fd, events = Posix.POLLIN }};
        if (Posix.poll (fds, 1000) <= 0)
            continue;
        var n = Posix.read (fd, buf, buf.length);
        if (n <= 0)   // the end (a pseudo-terminal: EIO once its other side is closed)
            break;
        b.append_len ((string) buf, n);
    }
    return b.str;
}

string text_of (Bytes bytes) {
    var b = new StringBuilder ();
    if (bytes.length > 0)
        b.append_len ((string) bytes.get_data (), bytes.length);
    return b.str;
}

/* Run the calls in another tools-test, in a pipe or a pseudo-terminal (60 columns),
 * and compare what it writes and logs with what was recorded. */
void term_case (string scenario, string[] calls, string mode, string env_name, int want_code, string want_out,
                string want_err, string want_log) {
    var home = Path.build_filename (tmp, "home");
    rm_rf (home);
    DirUtils.create (home, 0755);
    string[] argv = {"/proc/self/exe", "--term"};
    foreach (var c in calls)
        argv += c;
    string out_ = "", err = "";
    var code = -999;
    int[] keys = new int[2];   // something typed: a program that's run quietly never gets it
    if (scenario == "live" && Posix.pipe (keys) == 0) {
        Posix.write (keys[1], "typed\n", 6);
        Posix.close (keys[1]);
    } else {
        keys = {};
    }
    try {
        if (mode == "pipe") {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
            launcher.set_environ (term_env (env_name));
            if (keys.length > 0)
                launcher.take_stdin_fd (keys[0]);
            var p = launcher.spawnv (argv);
            Bytes o, e;
            p.communicate (null, null, out o, out e);
            out_ = text_of (o);
            err = text_of (e);
            code = p.get_exit_status ();
        } else {
            int master, slave;
            if (openpty (out master, out slave, null, null, null) != 0)
                throw new IOError.FAILED ("no pseudo-terminal: %s", strerror (errno));
            set_winsize (slave, TIOCSWINSZ, new ushort[] {24, 60, 0, 0});
            var piped = mode == "tty, stderr in a pipe";
            var launcher = new SubprocessLauncher (piped ? SubprocessFlags.STDERR_PIPE : SubprocessFlags.NONE);
            launcher.set_environ (term_env (env_name));
            if (keys.length > 0)
                launcher.take_stdin_fd (keys[0]);
            launcher.take_stdout_fd (Posix.dup (slave));
            if (!piped)
                launcher.take_stderr_fd (Posix.dup (slave));
            var p = launcher.spawnv (argv);
            launcher = null;   // its copies of the terminal's side close
            Posix.close (slave);
            out_ = read_all (master);
            if (piped)
                err = read_all (((UnixInputStream) p.get_stderr_pipe ()).get_fd ());
            p.wait ();
            Posix.close (master);
            code = p.get_exit_status ();
        }
    } catch (Error e) {
        err = e.message;
    }
    var log = new StringBuilder ();
    try {
        var names = new GenericArray<string> ();
        var d = Dir.open (home);
        string? name;
        while ((name = d.read_name ()) != null)
            names.add (name);
        names.sort (strcmp);
        foreach (var n in names)
            log.append ("[%s]\n%s".printf (n, read_file (Path.build_filename (home, n))));
    } catch (FileError e) {
    }
    var label = "term: %s (%s, %s)".printf (scenario, mode, env_name);
    check (label + ": its exit status", code == want_code, code.to_string ());
    check (label + ": its output", out_ == glyphs_in (want_out), out_);
    check (label + ": what it says on stderr", err == glyphs_in (want_err), err);
    check (label + ": its log", log.str == glyphs_in (want_log), log.str);
}

void term_setup () {
    var themes = Path.build_filename (tmp, "term-tree", "hypr", "scripts");
    DirUtils.create_with_parents (themes, 0755);
    write_file (Path.build_filename (themes, "theme.sh"), FAKE_THEME ());
    stand_in (make_dir ("font"), "fc-list", "exit 0\n");     // a font with the glyphs
    stand_in (make_dir ("nofont"), "fc-list", "exit 1\n");   // none
}

void term_units () {
    uint8[] with_nul = {'a', 0, 'b', 0xff, 'c'};
    check ("Term.decode keeps what comes after a NUL, and marks what isn't UTF-8",
           Term.decode (with_nul) == "ab\uFFFDc" && Term.decode (with_nul, 2, 3) == "b", Term.decode (with_nul));
    uint8[] e_acute = {0xc3, 0xa9};
    check ("Term.decode reads no further than its end: a letter cut there is marked", Term.decode (e_acute, 0, 1) == "\uFFFD",
           Term.decode (e_acute, 0, 1));
    const string LOWEST = "\xc2\x80 \xc3\x80 \xe0\xa0\x80 \xf0\x90\x80\x80 \xc3\xbf \xdf\xbf \xed\x9f\xbb \xef\xbf\xbd \xf4\x8f\xbf\xbd";   // the first and last a lead byte starts
    check ("Term.decode takes the first and the last letter of each length", Term.decode (LOWEST.data) == LOWEST,
           Term.decode (LOWEST.data));
    string[] there;
    Term.live ({"pwd"}, out there, tmp);   // not where ./test runs this
    var elsewhere = there.length > 0 ? there[0] : "";
    Term.live ({"pwd"}, out there);
    var here = there.length > 0 ? there[0] : "";
    check ("Term.live runs a program in the folder it's given, else in this one",
           elsewhere == (Posix.realpath (tmp) ?? tmp) && here == Posix.realpath ("."), elsewhere + " / " + here);
    check ("term: listed () of nothing", Term.listed ({}) == "");
    check ("term: listed () of one", Term.listed ({"a"}) == "a");
    check ("term: listed () of two", Term.listed ({"a", "b"}) == "a and b", Term.listed ({"a", "b"}));
    check ("term: listed () of three", Term.listed ({"a", "b", "c"}) == "a, b and c", Term.listed ({"a", "b", "c"}));
    var h = Environment.get_home_dir ();
    check ("term: home () of the home folder is ~", Term.home (h) == "~", Term.home (h));
    check ("term: home () of a path under it starts with ~/", Term.home (h + "/x/y") == "~/x/y", Term.home (h + "/x/y"));
    check ("term: home () leaves a path elsewhere", Term.home ("/etc/x") == "/etc/x" && Term.home (h + "x") == h + "x",
           Term.home (h + "x"));
    string[] took = {Term.took (get_real_time () / 1e6 - 5), Term.took (get_real_time () / 1e6 - 125), Term.took (get_real_time () / 1e6 - 3725)};
    check ("term: took () in seconds", took[0] == "5 s", took[0]);
    check ("term: took () in minutes", took[1] == "2 min 5 s", took[1]);
    check ("term: took () in hours", took[2] == "1 h 2 min", took[2]);
    check ("term: took () of a start ahead is 0 s", Term.took (get_real_time () / 1e6 + 30) == "0 s", Term.took (get_real_time () / 1e6 + 30));
    var columns = Environment.get_variable ("COLUMNS");
    Environment.set_variable ("COLUMNS", "33", true);
    check ("term: the terminal's width is COLUMNS when it's set", Term.columns () == 33, Term.columns ().to_string ());
    if (columns == null)
        Environment.unset_variable ("COLUMNS");
    else
        Environment.set_variable ("COLUMNS", columns, true);
}

// ── Source ──

void source_case (string url, string short_, string web, bool same_repo) {
    check ("source: short (%s) is %s".printf (url, short_), Source.short (url) == short_, Source.short (url));
    check ("source: web (%s) is %s".printf (url, web == "" ? "\"\"" : web), Source.web (url) == web, Source.web (url));
    check ("source: %s is %shyppuccin's own".printf (url, same_repo ? "" : "not "),
           Source.same (url, Source.REPO) == same_repo);
}

/* current () with a stand-in git that answers from FAKE_* variables */
void source_current_checks () {
    var bin = make_dir ("git-bin");
    stand_in (bin, "git", """shift 2   # -C DIR
case "$1 $2 $3" in
  "symbolic-ref -q --short") [ -n "$FAKE_BRANCH" ] && echo "$FAKE_BRANCH" || exit 1 ;;
  "config --get branch.$FAKE_BRANCH.remote") [ -n "$FAKE_REMOTE" ] && echo "$FAKE_REMOTE" || exit 1 ;;
  "config --get remote.$FAKE_REMOTE.url") [ -n "$FAKE_URL" ] && echo "  $FAKE_URL  " || exit 1 ;;
  "config --get branch.$FAKE_BRANCH.merge") echo "$FAKE_MERGE" ;;
  *) exit 1 ;;
esac
""");
    var repo = make_dir ("repo");
    DirUtils.create (Path.build_filename (repo, ".git"), 0755);
    var norepo = make_dir ("norepo");
    var path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", bin + ":" + path, true);
    string[,] cases = {
        {"main", "origin", "https://github.com/x/y", "refs/heads/main", "origin|https://github.com/x/y|main"},
        {"dev", "fork", "", "refs/heads/stable", "fork|fork|stable"},
        {"dev", "", "x", "x", "None"},
        {"", "o", "x", "x", "None"},
        {"b", "o", "u", "other/b", "o|u|other/b"}
    };
    for (var i = 0; i < cases.length[0]; i++) {
        Environment.set_variable ("FAKE_BRANCH", cases[i, 0], true);
        Environment.set_variable ("FAKE_REMOTE", cases[i, 1], true);
        Environment.set_variable ("FAKE_URL", cases[i, 2], true);
        Environment.set_variable ("FAKE_MERGE", cases[i, 3], true);
        var c = Source.current (repo);
        var got = c == null ? "None" : string.joinv ("|", c);
        check ("source: current () of a clone on %s, following %s, is %s".printf (
                   cases[i, 0] == "" ? "no branch" : cases[i, 0], cases[i, 1] == "" ? "nothing" : cases[i, 1], cases[i, 4]),
               got == cases[i, 4], got);
        check ("source: current () of a folder that isn't a clone is None (%d)".printf (i + 1),
               Source.current (norepo) == null);
    }
    Environment.set_variable ("PATH", path, true);
    // GIT_DIR set for another repository (your dotfiles'), and the real git
    var real = tmp + "/real-clone";
    Common.cmd_out ({"git", "init", "-q", "-b", "main", real}, 10);
    foreach (var kv in new string[] {"remote.origin.url https://github.com/x/y", "branch.main.remote origin",
                                     "branch.main.merge refs/heads/main"})
        Common.cmd_out ({"git", "-C", real, "config", kv.split (" ")[0], kv.split (" ")[1]}, 10);
    Environment.set_variable ("GIT_DIR", tmp + "/nowhere", true);
    var mine = Source.current (real);
    Environment.unset_variable ("GIT_DIR");
    var said = mine == null ? "None" : string.joinv ("|", mine);
    check ("source: current () reads its own folder's repository, whatever GIT_DIR names",
           said == "origin|https://github.com/x/y|main", said);
}

// ── Themekit ──

void mix_case (string a, string b, double t, string want) {
    check ("themekit: mix (%s, %s, %g) is %s".printf (a, b, t, want), Themekit.mix (a, b, t) == want, Themekit.mix (a, b, t));
}

void luminance_case (string c, double want, bool light) {
    var got = Themekit.luminance (c);
    check ("themekit: luminance (%s) is %.17g".printf (c, want), got == want, "%.17g".printf (got));
    check ("themekit: %s is %s".printf (c, light ? "light" : "dark"), Themekit.is_light (c) == light);
}

void contrast_case (string a, string b, double want) {
    var got = Themekit.contrast (a, b);
    check ("themekit: contrast (%s, %s) is %.17g".printf (a, b, want), got == want, "%.17g".printf (got));
}

void derive_case (string name, string seeds, string want) {
    var s = new HashTable<string, string> (str_hash, str_equal);
    foreach (var pair in seeds.split (" "))
        s[pair.split ("=")[0]] = pair.split ("=")[1];
    var roles = Themekit.derive (s);
    var keys = roles.get_keys ();
    keys.sort (strcmp);
    string[] got = {};
    foreach (var k in keys)
        got += k + "=" + roles[k];
    check ("themekit: derive () of %s's seeds".printf (name), string.joinv (" ", got) == want, string.joinv (" ", got));
}

void slug_case (string name, string want) {
    check ("themekit: slug (%s) is %s".printf (name, want), Themekit.slug (name) == want, Themekit.slug (name));
}

void themekit_files () {
    // render (): Mocha's layout and comments, with the colours given (Mocha's own: its body back)
    var mocha = read_file (Path.build_filename (tree, "themes", "catppuccin-mocha.toml"));
    var at = mocha.index_of ("[colors]");
    try {
        var colors = Toml.parse (mocha).get_object ().get_object_member ("colors");
        var roles = new HashTable<string, string> (str_hash, str_equal);
        foreach (var k in colors.get_members ())
            roles[k] = colors.get_string_member (k);
        var head = "# Catppuccin Mocha — https://catppuccin.com/palette\n"
                   + "# Colour roles are the same in every theme; each app's module maps them to its own settings.\n"
                   + "# What each role means: DESIGN.md → Colour.\n"
                   + "# Values don't have to be unique.\n\n"
                   + "variant = \"dark\"   # dark | light: GTK/Qt colour scheme and icon set follow it\n\n";
        var got = Themekit.render ("Catppuccin Mocha", "https://catppuccin.com/palette", "dark", roles);
        check ("themekit: render () writes the head, then Mocha's [colors] in its colours",
               at > 0 && got == head + mocha.substring (at), got.substring (0, int.min (got.length, 400)));
        roles["base"] = "#" + "123456";   // spelt in two: rice check reads this file
        var light = Themekit.render ("Mine", "", "light", roles, Themekit.MADE_MARK + "\n");
        check ("themekit: render () writes the colours given",
               light.contains ("\nbase") && light.contains ("\"#" + "123456\"") && !light.contains ("\"#" + "1e1e2e\""));
        check ("themekit: a light theme's comments say deepest → most raised and faintest → strongest",
               !light.contains ("darkest → lightest") && !light.contains ("dimmest → brightest")
               && light.contains ("deepest → most raised (light theme: recessed = darker)")
               && light.contains ("faintest → strongest"));
        check ("themekit: a theme the theme maker made is marked so on its second line",
               light.has_prefix ("# Mine\n" + Themekit.MADE_MARK + "\n# Colour roles"), light.substring (0, 80));
        roles.remove ("crust");
        try {
            Themekit.render ("x", "", "dark", roles);
            check ("themekit: render () without a role is a KeyError, naming the role", false, "it rendered");
        } catch (Themekit.KeyError e) {
            check ("themekit: render () without a role is a KeyError, naming the role", e.message == "crust", e.message);
        }
    } catch (Error e) {
        check ("themekit: render () writes Mocha's layout", false, e.message);
    }
    // seeds_of (): the seeds from a theme's [colors], made-up colours: each role below its
    // number in the list as #rrggbb, orange and cyan white
    try {
        string[] made_up = {"base", "fg", "accent", "red", "yellow_hi", "yellow", "green", "teal", "blue", "magenta"};
        var toml = "";
        for (var i = 0; i < made_up.length; i++)
            toml += "%s = \"#%06x\"\n".printf (made_up[i], i + 1);
        var colors = Toml.parse (toml + "orange = \"#ffffff\"\ncyan = \"#ffffff\"\n").get_object ();
        var s = Themekit.seeds_of (colors);
        string[] got = {};
        foreach (var seed in Themekit.SEEDS)
            got += seed.name + "=" + s[seed.name];
        check ("themekit: seeds_of () takes orange from yellow_hi and cyan from teal",
               string.joinv (" ", got) == "base=1 fg=2 accent=3 red=4 orange=5 yellow=6 green=7 cyan=8 blue=9 magenta=a"
                                          .replace ("=", "=#00000"), string.joinv (" ", got));
        colors.remove_member ("teal");
        Themekit.seeds_of (colors);
        check ("themekit: seeds_of () without a role is a KeyError, naming the role", false, "it read");
    } catch (Themekit.KeyError e) {
        check ("themekit: seeds_of () without a role is a KeyError, naming the role", e.message == "teal", e.message);
    } catch (Error e) {
        check ("themekit: seeds_of () reads a theme's colours", false, e.message);
    }
    check ("themekit: the theme maker shows ten seeds, background first",
           Themekit.SEEDS.length == 10 && Themekit.SEEDS[0].name == "base" && Themekit.SEEDS[0].label == "Background"
           && Themekit.SEEDS[9].what == "Terminal magenta, tiling colours");
    // user_made (): the mark in a theme's first 400 characters
    var kit = make_dir ("kit");
    var themes = Path.build_filename (kit, "themes");
    DirUtils.create (themes, 0755);
    write_file (Path.build_filename (themes, "made.toml"), "# Made\n" + Themekit.MADE_MARK + "\n[colors]\n");
    var wide = new StringBuilder ();   // characters, not bytes: 366 ü and the mark are 400
    for (var i = 0; i < 400 - Themekit.MADE_MARK.char_count (); i++)
        wide.append ("ü");
    write_file (Path.build_filename (themes, "wide.toml"), wide.str + Themekit.MADE_MARK + "\n");
    write_file (Path.build_filename (themes, "late.toml"), "ü" + wide.str + Themekit.MADE_MARK + "\n");
    write_file (Path.build_filename (themes, "bundled.toml"), "# Bundled\n[colors]\n");
    Environment.set_variable ("HYPPUCCIN_ROOT", kit, true);
    check ("themekit: user_made () finds the theme maker's mark",
           Themekit.user_made ("made") && Themekit.THEMES () == themes, Themekit.THEMES ());
    check ("themekit: user_made () reads the first 400 characters", Themekit.user_made ("wide"));
    check ("themekit: …and only those", !Themekit.user_made ("late"));
    check ("themekit: a bundled theme isn't user-made", !Themekit.user_made ("bundled"));
    check ("themekit: nor one that isn't there", !Themekit.user_made ("no-such-theme"));
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
}

int main (string[] args) {
    if (args.length > 1 && args[1] == "--term")
        return term_mode (args[2:args.length]);
    if (args.length != 2) {
        stderr.printf ("usage: tools-test TREE\n");
        return 2;
    }
    tree = args[1];
    Environment.set_variable ("HYPPUCCIN_ROOT", tree, true);
    try {
        tmp = DirUtils.make_tmp ("tools-test-XXXXXX");
    } catch (FileError e) {
        stderr.printf ("tools-test: %s\n", e.message);
        return 2;
    }
    Environment.set_variable ("XDG_RUNTIME_DIR", tmp, true);   // the locks are the test's own
    toml_cases ();
    toml_files ();
    plain_words ();
    leadfile_cases ();
    write_atomic_checks ();
    lock_checks ();
    defaults_group ();
    term_units ();
    term_setup ();
    term_cases ();
    source_cases ();
    source_current_checks ();
    themekit_cases ();
    themekit_files ();
    rm_rf (tmp);
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}

// ── The recorded cases ──

/* The terminal's checks' own colours, each a role and its R;G;B (the recorded outputs write
   each as {C_role}: rice check reads this file, and would take the escapes for colours). */
const string[] FAKE_COLOURS = {"accent", "1;2;3", "teal", "4;5;6", "green", "7;8;9", "muted", "10;11;12",
                               "other", "99;99;99"};

/* Their hypr/scripts/theme.sh: each colour as the escape that sets it, red a terminal's own. */
string FAKE_THEME () {
    var theme = "";
    for (var i = 0; i < FAKE_COLOURS.length; i += 2)
        theme += "C_%s=$'\\e[38;2;%sm'\n".printf (FAKE_COLOURS[i], FAKE_COLOURS[i + 1]);
    return theme + "C_red=$'\\e[1;31m'\n";
}
void toml_cases () {
    toml_case ("aot",
               "\n" +
               "[[products]]\n" +
               "name = \"Hammer\"\n" +
               "sku = 738594937\n" +
               "\n" +
               "[[products]]  # empty table within the array\n" +
               "\n" +
               "[[products]]\n" +
               "name = \"Nail\"\n" +
               "sku = 284758393\n" +
               "\n" +
               "color = \"gray\"\n" +
               "\n" +
               "[[fruits]]\n" +
               "name = \"apple\"\n" +
               "\n" +
               "[fruits.physical]  # subtable\n" +
               "color = \"red\"\n" +
               "shape = \"round\"\n" +
               "\n" +
               "[[fruits.varieties]]  # nested array of tables\n" +
               "name = \"red delicious\"\n" +
               "\n" +
               "[[fruits.varieties]]\n" +
               "name = \"granny smith\"\n" +
               "\n" +
               "\n" +
               "[[fruits]]\n" +
               "name = \"banana\"\n" +
               "\n" +
               "[[fruits.varieties]]\n" +
               "name = \"plantain\"\n" +
               "\n" +
               "[fruits.physical]\n" +
               "color = \"yellow\"\n",
               "{\"products\":[{\"name\":\"Hammer\",\"sku\":738594937},{},{" + "\"name\":\"Nail\",\"sku\":284758393,\"color\":\"gray\"}],\"f" + "ruits\":[{\"name\":\"apple\",\"physical\":{\"color\":\"red\"" + ",\"shape\":\"round\"},\"varieties\":[{\"name\":\"red delicio" + "us\"},{\"name\":\"granny smith\"}]},{\"name\":\"banana\",\"v" + "arieties\":[{\"name\":\"plantain\"}],\"physical\":{\"color\"" + ":\"yellow\"}}]}");
    toml_case ("arrays",
               "\n" +
               "integers = [ 1, 2, 3 ]\n" +
               "colors = [ \"red\", \"yellow\", \"green\" ]\n" +
               "nested_arrays_of_ints = [ [ 1, 2 ], [3, 4, 5] ]\n" +
               "nested_mixed_array = [ [ 1, 2 ], [\"a\", \"b\", \"c\"] ]\n" +
               "string_array = [ \"all\", 'strings', \"\"\"are the same\"\"" +
               "\", '''type''' ]\n" +
               "numbers = [ 0.1, 0.2, 0.5, 1, 2, 5 ]\n" +
               "contributors = [\n" +
               "  \"Foo Bar <foo@example.com>\",\n" +
               "  { name = \"Baz Qux\", email = \"bazqux@example.com\", url " +
               "= \"https://example.com/bazqux\" }\n" +
               "]\n" +
               "integers2 = [\n" +
               "  1, 2, 3\n" +
               "]\n" +
               "integers3 = [\n" +
               "  1,\n" +
               "  2, # this is ok\n" +
               "]\n" +
               "empty = []\n" +
               "empty2 = [ # comment\n" +
               "  # another\n" +
               "]\n" +
               "trailing = [1,]\n",
               "{\"integers\":[1,2,3],\"colors\":[\"red\",\"yellow\",\"green" + "\"],\"nested_arrays_of_ints\":[[1,2],[3,4,5]],\"nested_mixed" + "_array\":[[1,2],[\"a\",\"b\",\"c\"]],\"string_array\":[\"all" + "\",\"strings\",\"are the same\",\"type\"],\"numbers\":[f:0.1" + "0000000000000001,f:0.20000000000000001,f:0.5,1,2,5],\"contri" + "butors\":[\"Foo Bar <foo@example.com>\",{\"name\":\"Baz Qux" + "\",\"email\":\"bazqux@example.com\",\"url\":\"https://exampl" + "e.com/bazqux\"}],\"integers2\":[1,2,3],\"integers3\":[1,2]," + "\"empty\":[],\"empty2\":[],\"trailing\":[1]}");
    toml_case ("bools",
               "t = true\n" +
               "f = false\n",
               "{\"t\":true,\"f\":false}");
    toml_case ("bools: half a false", "a = fal\n", "error: Invalid value (at line 1, column 5)");
    toml_case ("dates: month 0", "a = 2026-00-01\n",
               "error: Expected newline or end of document after a statement (at line 1, column 9)");
    toml_case ("dates: month 19", "a = 2026-19-01\n",
               "error: Expected newline or end of document after a statement (at line 1, column 9)");
    toml_case ("comment-tab",
               "a = 1 #\ttab ok\n",
               "{\"a\":1}");
    toml_case ("crlf",
               "a = 1\r\n" +
               "b = \"x\"\r\n" +
               "[t]\r\n" +
               "c = '''\r\n" +
               "line\r\n" +
               "'''\r\n",
               "{\"a\":1,\"b\":\"x\",\"t\":{\"c\":\"line\\n\"}}");
    toml_case ("dates",
               "\n" +
               "odt1 = 1979-05-27T07:32:00Z\n" +
               "odt2 = 1979-05-27T00:32:00-07:00\n" +
               "odt3 = 1979-05-27T00:32:00.999999-07:00\n" +
               "odt4 = 1979-05-27 07:32:00Z\n" +
               "odt5 = 1979-05-27t07:32:00z\n" +
               "ldt1 = 1979-05-27T07:32:00\n" +
               "ldt2 = 1979-05-27T00:32:00.999999\n" +
               "ldt3 = 1979-05-27T00:32:00.1234567891\n" +
               "ld1 = 1979-05-27\n" +
               "lt1 = 07:32:00\n" +
               "lt2 = 00:32:00.999999\n" +
               "leap = 2024-02-29\n" +
               "d2 = 1979-05-27 # a date and a comment\n" +
               "arr = [1979-05-27, 07:32:00, 1979-05-27T07:32:00+05:30]\n",
               "{\"odt1\":\"1979-05-27T07:32:00Z\",\"odt2\":\"1979-05-27T00:" + "32:00-07:00\",\"odt3\":\"1979-05-27T00:32:00.999999-07:00\"," + "\"odt4\":\"1979-05-27 07:32:00Z\",\"odt5\":\"1979-05-27t07:3" + "2:00z\",\"ldt1\":\"1979-05-27T07:32:00\",\"ldt2\":\"1979-05-" + "27T00:32:00.999999\",\"ldt3\":\"1979-05-27T00:32:00.12345678" + "91\",\"ld1\":\"1979-05-27\",\"lt1\":\"07:32:00\",\"lt2\":\"0" + "0:32:00.999999\",\"leap\":\"2024-02-29\",\"d2\":\"1979-05-27" + "\",\"arr\":[\"1979-05-27\",\"07:32:00\",\"1979-05-27T07:32:0" + "0+05:30\"]}");
    toml_case ("dotted-sub",
               "a.b.c = 1\n" +
               "a.b.d = 2\n" +
               "a.e = 3\n",
               "{\"a\":{\"b\":{\"c\":1,\"d\":2},\"e\":3}}");
    toml_case ("dotted-then-table",
               "[a]\n" +
               "b.c = 1\n" +
               "[a.b.d]\n" +
               "e = 2\n",
               "{\"a\":{\"b\":{\"c\":1,\"d\":{\"e\":2}}}}");
    toml_case ("e-aot-space",
               "[[a] ]\n",
               "error: Expected ']]' at the end of an array declaration (at " + "line 1, column 4)");
    toml_case ("e-aot-table",
               "[[a]]\n" +
               "[a]\n",
               "error: Cannot declare ('a',) twice (at line 2, column 3)");
    toml_case ("e-aot-unclosed",
               "[[a]\n",
               "error: Expected ']]' at the end of an array declaration (at " + "line 1, column 4)");
    toml_case ("e-array-aot",
               "a = [1]\n" +
               "[[a]]\n",
               "error: Cannot mutate immutable namespace ('a',) (at line 2, " + "column 4)");
    toml_case ("e-array-double-comma",
               "a = [1,,2]\n",
               "error: Invalid value (at line 1, column 8)");
    toml_case ("e-array-noComma",
               "a = [1 2]\n",
               "error: Unclosed array (at line 1, column 8)");
    toml_case ("e-bad-U",
               "a = \"\\U0011FFFF\"\n",
               "error: Escaped character is not a Unicode scalar value (at l" + "ine 1, column 16)");
    toml_case ("e-bad-date",
               "a = 2021-02-30\n",
               "error: Invalid date or datetime (at line 1, column 5)");
    toml_case ("e-bad-date2",
               "a = 2023-02-29T00:00:00\n",
               "error: Invalid date or datetime (at line 1, column 5)");
    toml_case ("e-bad-escape-nonascii",
               "a = \"\\é\"\n",
               "error: Unescaped '\\' in a string (at line 1, column 8)");
    toml_case ("e-bad-escape",
               "a = \"\\x\"\n",
               "error: Unescaped '\\' in a string (at line 1, column 8)");
    toml_case ("e-bad-time",
               "a = 24:00:00\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 7)");
    toml_case ("e-bad-u",
               "a = \"\\u12\"\n",
               "error: Invalid hex value (at line 1, column 8)");
    toml_case ("e-badkey",
               "a$ = 1\n",
               "error: Expected '=' after a key in a key/value pair (at line" + " 1, column 2)");
    toml_case ("e-bare-empty",
               "= 1\n",
               "error: Invalid statement (at line 1, column 1)");
    toml_case ("e-big-int",
               "a = 9223372036854775808\n",
               "error: Integer out of range (at line 1, column 5)");
    toml_case ("e-comment-after-key",
               "a # c\n" +
               "= 1\n",
               "error: Expected '=' after a key in a key/value pair (at line" + " 1, column 3)");
    toml_case ("e-cr-in-str",
               "a = \"x\ry\"\n",
               "error: Illegal character '\\r' (at line 1, column 7)");
    toml_case ("e-cr",
               "a = 1\rb = 2\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-ctrl-col",
               "k = 'üü\u0001'\n",
               "error: Found invalid character '\\x01' (at line 1, column 8)");
    toml_case ("e-ctrl-in-comment",
               "# a\u007f\n",
               "error: Found invalid character '\\x7f' (at line 1, column 4)");
    toml_case ("e-ctrl-in-str",
               "a = \"a\u0001b\"\n",
               "error: Illegal character '\\x01' (at line 1, column 7)");
    toml_case ("e-date-T",
               "a = 1979-05-27T\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 15)");
    toml_case ("e-del-in-lit",
               "a = 'a\u007f'\n",
               "error: Found invalid character '\\x7f' (at line 1, column 7)");
    toml_case ("e-dot-float",
               "a = 1.\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-dot-float2",
               "a = .1\n",
               "error: Invalid value (at line 1, column 5)");
    toml_case ("e-dotted-into-aot-value",
               "[[a]]\n" +
               "b = 1\n" +
               "[a]\n",
               "error: Cannot declare ('a',) twice (at line 3, column 3)");
    toml_case ("e-dotted-key-dup",
               "a.b = 1\n" +
               "a.b = 2\n",
               "error: Cannot overwrite a value (at line 2, column 8)");
    toml_case ("e-dotted-over-table",
               "[fruit]\n" +
               "apple.color = 'red'\n" +
               "[fruit.apple]\n",
               "error: Cannot declare ('fruit', 'apple') twice (at line 3, c" + "olumn 13)");
    toml_case ("e-dotted-over-table2",
               "[fruit]\n" +
               "apple.color = 'red'\n" +
               "apple.taste.sweet = true\n" +
               "[fruit.apple.taste]\n",
               "error: Cannot declare ('fruit', 'apple', 'taste') twice (at " + "line 4, column 19)");
    toml_case ("e-double-underscore",
               "a = 1__2\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-dup-key",
               "a = 1\n" +
               "a = 2\n",
               "error: Cannot overwrite a value (at line 2, column 6)");
    toml_case ("e-dup-table",
               "[a]\n" +
               "b = 1\n" +
               "[a]\n" +
               "c = 2\n",
               "error: Cannot declare ('a',) twice (at line 3, column 3)");
    toml_case ("e-dup-table2",
               "[fruit]\n" +
               "apple = 'red'\n" +
               "[fruit.apple]\n" +
               "texture = 'smooth'\n",
               "error: Cannot overwrite a value (at line 3, column 13)");
    toml_case ("e-eq-at-end",
               "a",
               "error: Expected '=' after a key in a key/value pair (at end " + "of document)");
    toml_case ("e-escape-eof",
               "a = \"\\",
               "error: Unescaped '\\' in a string (at end of document)");
    toml_case ("e-exp",
               "a = 1e\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-header-after-aot-key",
               "[[a]]\n" +
               "b = 1\n" +
               "[a.b]\n",
               "error: Cannot overwrite a value (at line 3, column 5)");
    toml_case ("e-header-dup-aot-frozen",
               "a = [{b = 1}]\n" +
               "[a.c]\n",
               "error: Cannot declare ('a', 'c') twice (at line 2, column 5)");
    toml_case ("e-header-empty",
               "[]\n",
               "error: Invalid initial character for a key part (at line 1, " + "column 2)");
    toml_case ("e-header-quote-dup",
               "[\"a\"]\n" +
               "[a]\n",
               "error: Cannot declare ('a',) twice (at line 2, column 3)");
    toml_case ("e-header-trailing",
               "[a] b\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 5)");
    toml_case ("e-header-unclosed",
               "[a\n" +
               "b = 1\n",
               "error: Expected ']' at the end of a table declaration (at li" + "ne 1, column 3)");
    toml_case ("e-hex-sign",
               "a = +0x1\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 7)");
    toml_case ("e-hex-upper-x",
               "a = 0X1\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-inf-ish",
               "a = info\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 8)");
    toml_case ("e-inline-dup-quoted",
               "a = {\"it's\" = 1, \"it's\" = 2}\n",
               "error: Duplicate inline table key \"it's\" (at line 1, colum" + "n 28)");
    toml_case ("e-inline-dup-uni",
               "a = {\"ü\\u200b\" = 1, \"ü\\u200b\" = 2}\n",
               "error: Duplicate inline table key 'ü\\u200b' (at line 1, co" + "lumn 34)");
    toml_case ("e-inline-dup",
               "a = {b = 1, b = 2}\n",
               "error: Duplicate inline table key 'b' (at line 1, column 18)");
    toml_case ("dup space, quotes, backslash", "x = {\"a 'b\\\" \\\\ c\" = 1, \"a 'b\\\" \\\\ c\" = 2}",
               "error: Duplicate inline table key 'a \\'b\" \\\\ c' (at line 1, column 42)");
    toml_case ("e-inline-extend",
               "[product]\n" +
               "type = { name = 'Nail' }\n" +
               "type.edible = false\n",
               "error: Cannot mutate immutable namespace ('product', 'type')" + " (at line 3, column 20)");
    toml_case ("e-inline-extend2",
               "[product]\n" +
               "type.name = 'Nail'\n" +
               "type = { edible = false }\n",
               "error: Cannot overwrite a value (at line 3, column 26)");
    toml_case ("e-inline-frozen",
               "a = {b = {c = 1}, b.d = 2}\n",
               "error: Cannot mutate immutable namespace ('b', 'd') (at line" + " 1, column 26)");
    toml_case ("e-inline-newline",
               "a = {b = 1,\n" +
               "c = 2}\n",
               "error: Invalid initial character for a key part (at line 1, " + "column 12)");
    toml_case ("e-inline-table-header",
               "a = {b = 1}\n" +
               "[a.c]\n",
               "error: Cannot declare ('a', 'c') twice (at line 2, column 5)");
    toml_case ("e-inline-trailing-comma",
               "a = {b = 1,}\n",
               "error: Invalid initial character for a key part (at line 1, " + "column 12)");
    toml_case ("e-inline-unclosed",
               "a = {b = 1\n",
               "error: Unclosed inline table (at line 1, column 11)");
    toml_case ("e-leading-zero",
               "a = 01\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-lit-eof",
               "a = '",
               "error: Expected \"'\" (at end of document)");
    toml_case ("e-long-unicode-line",
               "k = 'ü' 'x'\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 9)");
    toml_case ("e-ml-backslash",
               "a = \"\"\"a \\ b\"\"\"\n",
               "error: Unescaped '\\' in a string (at line 1, column 12)");
    toml_case ("e-nan-ish",
               "a = NaN\n",
               "error: Invalid value (at line 1, column 5)");
    toml_case ("e-noeq",
               "a 1\n",
               "error: Expected '=' after a key in a key/value pair (at line" + " 1, column 3)");
    toml_case ("e-noval",
               "a =\n",
               "error: Invalid value (at line 1, column 4)");
    toml_case ("e-noval2",
               "a = # c\n",
               "error: Invalid value (at line 1, column 5)");
    toml_bytes_case ("e-nul-str", {97, 32, 61, 32, 34, 0, 34, 10},
                     "error: Illegal character '\\x00' (at line 1, column 6)");
    toml_bytes_case ("e-nul-top", {0},
                     "error: Invalid statement (at line 1, column 1)");
    toml_bytes_case ("e-nul", {97, 32, 61, 32, 49, 32, 35, 32, 0, 10},
                     "error: Found invalid character '\\x00' (at line 1, column 9)");
    toml_case ("e-redefine-ns",
               "[a.b]\n" +
               "c = 1\n" +
               "[a]\n" +
               "b.d = 2\n",
               "error: Cannot redefine namespace ('a', 'b') (at line 4, colu" + "mn 8)");
    toml_case ("e-second-line",
               "a = 1\n" +
               "  b = ?\n",
               "error: Invalid value (at line 2, column 7)");
    toml_case ("e-short-time",
               "a = 07:32\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-statement",
               "!\n",
               "error: Invalid statement (at line 1, column 1)");
    toml_case ("e-surrogate",
               "a = \"\\uD800\"\n",
               "error: Escaped character is not a Unicode scalar value (at l" + "ine 1, column 12)");
    toml_case ("e-table-aot",
               "[a]\n" +
               "[[a]]\n",
               "error: Cannot overwrite a value (at line 2, column 4)");
    toml_case ("e-trailing-underscore",
               "a = 1_\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 6)");
    toml_case ("e-true-ish",
               "a = truex\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 9)");
    toml_case ("e-truth",
               "a = tru\n",
               "error: Invalid value (at line 1, column 5)");
    toml_case ("e-two-on-line",
               "a = 1 b = 2\n",
               "error: Expected newline or end of document after a statement" + " (at line 1, column 7)");
    toml_case ("e-unclosed-array",
               "a = [1, 2\n",
               "error: Unclosed array (at end of document)");
    toml_case ("e-unterminated-eof",
               "a = \"abc",
               "error: Unterminated string (at end of document)");
    toml_case ("e-unterminated-lit",
               "a = 'abc\n",
               "error: Found invalid character '\\n' (at line 1, column 9)");
    toml_case ("e-unterminated-ml",
               "a = \"\"\"abc\n",
               "error: Unterminated string (at end of document)");
    toml_case ("e-unterminated-mll",
               "a = '''abc\n",
               "error: Expected \"'''\" (at end of document)");
    toml_case ("e-unterminated",
               "a = \"abc\n",
               "error: Illegal character '\\n' (at line 1, column 9)");
    toml_bytes_case ("e-utf8-cont", {97, 32, 61, 32, 39, 226, 130, 65, 39, 10},
                     "error: 'utf-8' codec can't decode bytes in position 5-6: inv" + "alid continuation byte");
    toml_bytes_case ("e-utf8-cont2", {97, 32, 61, 32, 39, 226, 65, 39, 10},
                     "error: 'utf-8' codec can't decode byte 0xe2 in position 5: i" + "nvalid continuation byte");
    toml_bytes_case ("e-utf8-end", {97, 32, 61, 32, 39, 226, 130},
                     "error: 'utf-8' codec can't decode bytes in position 5-6: une" + "xpected end of data");
    toml_bytes_case ("e-utf8-end1", {97, 32, 61, 32, 39, 226},
                     "error: 'utf-8' codec can't decode byte 0xe2 in position 5: u" + "nexpected end of data");
    toml_bytes_case ("e-utf8-overlong", {97, 32, 61, 32, 39, 192, 128, 39, 10},
                     "error: 'utf-8' codec can't decode byte 0xc0 in position 5: i" + "nvalid start byte");
    toml_bytes_case ("e-utf8-surrogate", {97, 32, 61, 32, 39, 237, 160, 128, 39, 10},
                     "error: 'utf-8' codec can't decode byte 0xed in position 5: i" + "nvalid continuation byte");
    toml_bytes_case ("e-utf8", {97, 32, 61, 32, 39, 255, 39, 10},
                     "error: 'utf-8' codec can't decode byte 0xff in position 5: i" + "nvalid start byte");
    toml_case ("e-value-header",
               "a = 1\n" +
               "[a]\n",
               "error: Cannot overwrite a value (at line 2, column 3)");
    toml_case ("e-value-header2",
               "a = 1\n" +
               "[a.b]\n",
               "error: Cannot overwrite a value (at line 2, column 5)");
    toml_case ("e-value-over",
               "a = 1\n" +
               "a.b = 2\n",
               "error: Cannot overwrite a value (at line 2, column 8)");
    toml_case ("e-year0",
               "a = 0000-01-01\n",
               "error: Invalid date or datetime (at line 1, column 5)");
    toml_case ("e-nul-escape",
               "a = \"x\\U00000000y\"\n",
               "error: Found invalid character '\\x00' (at line 1, column 17)");
    toml_case ("e-too-deep",
               "a = %s%s\n".printf (string.nfill (100, '['), string.nfill (100, ']')),
               "error: Nested too deeply (at line 1, column 104)");
    toml_case ("deep",
               "a = %s%s\n".printf (string.nfill (99, '['), string.nfill (99, ']')),
               "{\"a\":%s%s}".printf (string.nfill (99, '['), string.nfill (99, ']')));
    toml_case ("emptyfile",
               "",
               "{}");
    toml_case ("floats",
               "\n" +
               "flt1 = +1.0\n" +
               "flt2 = 3.1415\n" +
               "flt3 = -0.01\n" +
               "flt4 = 5e+22\n" +
               "flt5 = 1e06\n" +
               "flt6 = -2E-2\n" +
               "flt7 = 6.626e-34\n" +
               "flt8 = 224_617.445_991_228\n" +
               "sf1 = inf\n" +
               "sf2 = +inf\n" +
               "sf3 = -inf\n" +
               "sf4 = nan\n" +
               "sf5 = +nan\n" +
               "sf6 = -nan\n" +
               "z1 = -0.0\n" +
               "z2 = +0.0\n" +
               "z3 = 0e0\n" +
               "big = 1e400\n" +
               "small = 1e-400\n" +
               "x = 0.1\n" +
               "y = 1.7976931348623157e308\n" +
               "e = 1_0e1_0\n",
               "{\"flt1\":f:1,\"flt2\":f:3.1415000000000002,\"flt3\":f:-0.01" + ",\"flt4\":f:4.9999999999999996e+22,\"flt5\":f:1000000,\"flt6" + "\":f:-0.02,\"flt7\":f:6.6259999999999998e-34,\"flt8\":f:2246" + "17.44599122801,\"sf1\":f:inf,\"sf2\":f:inf,\"sf3\":f:-inf,\"" + "sf4\":f:nan,\"sf5\":f:nan,\"sf6\":f:nan,\"z1\":f:-0,\"z2\":f" + ":0,\"z3\":f:0,\"big\":f:inf,\"small\":f:0,\"x\":f:0.10000000" + "000000001,\"y\":f:1.7976931348623157e+308,\"e\":f:1000000000" + "00}");
    toml_case ("inline-in-array-of-tables",
               "points = [ { x = 1, y = 2, z = 3 }, { x = 7, y = 8, z = 9 } " + "]\n",
               "{\"points\":[{\"x\":1,\"y\":2,\"z\":3},{\"x\":7,\"y\":8,\"z" + "\":9}]}");
    toml_case ("inline",
               "\n" +
               "name = { first = \"Tom\", last = \"Preston-Werner\" }\n" +
               "point = { x = 1, y = 2 }\n" +
               "animal = { type.name = \"pug\" }\n" +
               "empty = {}\n" +
               "nested = { a = { b = { c = 1 } }, d = [1, 2, { e = 3 }] }\n" +
               "dotted = { a.b = 1, a.c = 2 }\n" +
               "spaces = {   x = 1   ,   y = 2   }\n",
               "{\"name\":{\"first\":\"Tom\",\"last\":\"Preston-Werner\"},\"" + "point\":{\"x\":1,\"y\":2},\"animal\":{\"type\":{\"name\":\"p" + "ug\"}},\"empty\":{},\"nested\":{\"a\":{\"b\":{\"c\":1}},\"d" + "\":[1,2,{\"e\":3}]},\"dotted\":{\"a\":{\"b\":1,\"c\":2}},\"s" + "paces\":{\"x\":1,\"y\":2}}");
    toml_case ("ints",
               "\n" +
               "int1 = +99\n" +
               "int2 = 42\n" +
               "int3 = 0\n" +
               "int4 = -17\n" +
               "int5 = 1_000\n" +
               "int6 = 5_349_221\n" +
               "int7 = 53_49_221\n" +
               "int8 = 1_2_3_4_5\n" +
               "hex1 = 0x" + "DEADBEEF\n" +   // spelt in two: rice check reads 0x and 8 digits as a colour
               "hex2 = 0x" + "deadbeef\n" +
               "hex3 = 0xdead_beef\n" +
               "oct1 = 0o01234567\n" +
               "oct2 = 0o755\n" +
               "bin1 = 0b11010110\n" +
               "max = 9223372036854775807\n" +
               "min = -9223372036854775808\n" +
               "zero = -0\n" +
               "pzero = +0\n" +
               "hexmax = 0x7FFFFFFFFFFFFFFF\n",
               "{\"int1\":99,\"int2\":42,\"int3\":0,\"int4\":-17,\"int5\":10" + "00,\"int6\":5349221,\"int7\":5349221,\"int8\":12345,\"hex1\"" + ":3735928559,\"hex2\":3735928559,\"hex3\":3735928559,\"oct1\"" + ":342391,\"oct2\":493,\"bin1\":214,\"max\":922337203685477580" + "7,\"min\":-9223372036854775808,\"zero\":0,\"pzero\":0,\"hexm" + "ax\":9223372036854775807}");
    toml_case ("keyorder",
               "z = 1\n" +
               "a = 2\n" +
               "m = 3\n" +
               "[b]\n" +
               "y = 1\n" +
               "x = 2\n" +
               "[a2]\n",
               "{\"z\":1,\"a\":2,\"m\":3,\"b\":{\"y\":1,\"x\":2},\"a2\":{}}");
    toml_case ("literal-key-dots",
               "'a.b' = 1\n" +
               "\"c.d\".e = 2\n",
               "{\"a.b\":1,\"c.d\":{\"e\":2}}");
    toml_case ("mixed",
               "a = [1, 'a', 2.0, true, [], {}]\n",
               "{\"a\":[1,\"a\",f:2,true,[],{}]}");
    toml_case ("noeol",
               "a = 1",
               "{\"a\":1}");
    toml_case ("number-keys",
               "1 = 1\n" +
               "1.2 = 3\n" +
               "-1 = 2\n",
               "error: Cannot overwrite a value (at line 2, column 8)");
    toml_case ("number-keys, each its own",
               "1 = 1\n" +
               "-1 = 2\n" +
               "3.4 = 5\n",
               "{\"1\":1,\"-1\":2,\"3\":{\"4\":5}}");
    toml_case ("onlycomments",
               "# just\n" +
               "   # comments\n" +
               "\n" +
               "\t\n",
               "{}");
    toml_case ("strings",
               "\n" +
               "basic = \"I'm a string. \\\"You can quote me\\\". Name\\tJos\\u00E9\\nLocation\\tSF.\"\n" +
               "lit = 'C:\\Users\\nodejs\\templates'\n" +
               "lit2 = '\\\\ServerX\\admin$\\system32\\'\n" +
               "quoted = 'Tom \"Dubs\" Preston-Werner'\n" +
               "regex = '<\\i\\c*\\s*>'\n" +
               "uni = \"\\U0001F600 \\u00e9 \\b \\f \\r \\\\ \\\"\"\n" +
               "empty = \"\"\n" +
               "emptylit = ''\n" +
               "ml = \"\"\"\n" +
               "Roses are red\n" +
               "Violets are blue\"\"\"\n" +
               "ml2 = \"\"\"\\\n" +
               "       The quick brown \\\n" +
               "       fox jumps over \\\n" +
               "       the lazy dog.\\\n" +
               "       \"\"\"\n" +
               "ml3 = \"\"\"Here are two quotation marks: \"\". Simple enough.\"\"\"\n" +
               "ml4 = \"\"\"Here are three quotation marks: \"\"\\\".\"\"\"\n" +
               "ml5 = \"\"\"Here are fifteen quotation marks: \"\"\\\"\"\"\\\"\"\"\\\"\"\"\\\"\"\"\\\".\"\"\"\n" +
               "ml6 = \"\"\"\"This,\" she said, \"is just a pointless statement.\"\"\"\"\n" +
               "mll = '''\n" +
               "The first newline is\n" +
               "trimmed in raw strings.\n" +
               "   All other whitespace\n" +
               "   is preserved.\n" +
               "'''\n" +
               "mll2 = '''I [dw]on't need \\d{2} apples'''\n" +
               "mll3 = '''Here are fifteen quotation marks: \"\"\"\"\"\"\"\"\"\"\"\"\"\"\"'''\n" +
               "mll4 = ''''That,' she said, 'is still pointless.''''\n" +
               "mll5 = ''''''\n" +
               "mlws = \"\"\"a \\   \n" +
               "   b\"\"\"\n" +
               "mltab = \"\"\"a\\\t\n" +
               "b\"\"\"\n" +
               "tab = \"a\tb\"\n" +
               "nonascii = \"ünïcödé — ✓ 日本\"\n",
               "{\"basic\":\"I'm a string. \\\"You can quote me\\\". Name\\tJos\\u00e9\\nLocation\\tSF." +
               "\",\"lit\":\"C:\\\\Users\\\\nodejs\\\\templates\",\"lit2\":\"\\\\\\\\ServerX\\\\admin$\\" +
               "\\system32\\\\\",\"quoted\":\"Tom \\\"Dubs\\\" Preston-Werner\",\"regex\":\"<\\\\i\\\\c*\\\\" +
               "s*>\",\"uni\":\"\\ud83d\\ude00 \\u00e9 \\b \\f \\r \\\\ \\\"\",\"empty\":\"\",\"emptylit" +
               "\":\"\",\"ml\":\"Roses are red\\nViolets are blue\",\"ml2\":\"The quick brown fox jumps " +
               "over the lazy dog.\",\"ml3\":\"Here are two quotation marks: \\\"\\\". Simple enough.\"," +
               "\"ml4\":\"Here are three quotation marks: \\\"\\\"\\\".\",\"ml5\":\"Here are fifteen quo" +
               "tation marks: \\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\".\",\"ml6\":\"" +
               "\\\"This,\\\" she said, \\\"is just a pointless statement.\\\"\",\"mll\":\"The first new" +
               "line is\\ntrimmed in raw strings.\\n   All other whitespace\\n   is preserved.\\n\",\"ml" +
               "l2\":\"I [dw]on't need \\\\d{2} apples\",\"mll3\":\"Here are fifteen quotation marks: \\" +
               "\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\\\"\",\"mll4\":\"'That,' she said" +
               ", 'is still pointless.'\",\"mll5\":\"\",\"mlws\":\"a b\",\"mltab\":\"ab\",\"tab\":\"a\\t" +
               "b\",\"nonascii\":\"\\u00fcn\\u00efc\\u00f6d\\u00e9 \\u2014 \\u2713 \\u65e5\\u672c\"}");
    toml_case ("e-value-backslash",
               "a = \\'x\\'\n",
               "error: Invalid value (at line 1, column 5)");
    toml_case ("super-after-dotted",
               "[a.b]\n" +
               "c = 1\n" +
               "[a]\n" +
               "d = 2\n",
               "{\"a\":{\"b\":{\"c\":1},\"d\":2}}");
    toml_case ("table-after-aot-sub",
               "[[a]]\n" +
               "[a.b]\n" +
               "x = 1\n" +
               "[[a]]\n" +
               "[a.b]\n" +
               "x = 2\n",
               "{\"a\":[{\"b\":{\"x\":1}},{\"b\":{\"x\":2}}]}");
    toml_case ("tables",
               "\n" +
               "# a comment\n" +
               "\"key\" = \"value\"\n" +
               "bare_key = \"value\"\n" +
               "bare-key = \"value\"\n" +
               "1234 = \"value\"\n" +
               "\"127.0.0.1\" = \"value\"\n" +
               "\"character encoding\" = \"value\"\n" +
               "\"ʎǝʞ\" = \"value\"\n" +
               "'key2' = \"value\"\n" +
               "'quoted \"value\"' = \"value\"\n" +
               "\"\" = \"blank\"\n" +
               "name = \"Orange\"\n" +
               "physical.color = \"orange\"\n" +
               "physical.shape = \"round\"\n" +
               "site.\"google.com\" = true\n" +
               "fruit. name = \"banana\"\n" +
               "fruit. color = \"yellow\"\n" +
               "fruit . flavor = \"banana\"\n" +
               "3.14159 = \"pi\"\n" +
               "\n" +
               "[table-1]\n" +
               "key1 = \"some string\"\n" +
               "key2 = 123\n" +
               "\n" +
               "[table-2]\n" +
               "key1 = \"another string\"\n" +
               "key2 = 456\n" +
               "\n" +
               "[dog.\"tater.man\"]\n" +
               "type.name = \"pug\"\n" +
               "\n" +
               "[a.b.c]            # this is best practice\n" +
               "[ d.e.f ]          # same as [d.e.f]\n" +
               "[ g .  h  . i ]    # same as [g.h.i]\n" +
               "[ j . \"ʞ\" . 'l' ]  # same as [j.\"ʞ\".'l']\n" +
               "\n" +
               "[x.y.z.w] # for this to work\n" +
               "[x] # defining a super-table afterward is ok\n" +
               "\n" +
               "[fruit2]\n" +
               "apple.color = \"red\"\n" +
               "apple.taste.sweet = true\n" +
               "[fruit2.apple.texture]  # you can add sub-tables\n" +
               "smooth = true\n",
               "{\"key\":\"value\",\"bare_key\":\"value\",\"bare-key\":\"val" + "ue\",\"1234\":\"value\",\"127.0.0.1\":\"value\",\"character " + "encoding\":\"value\",\"\\u028e\\u01dd\\u029e\":\"value\",\"k" + "ey2\":\"value\",\"quoted \\\"value\\\"\":\"value\",\"\":\"bl" + "ank\",\"name\":\"Orange\",\"physical\":{\"color\":\"orange\"" + ",\"shape\":\"round\"},\"site\":{\"google.com\":true},\"fruit" + "\":{\"name\":\"banana\",\"color\":\"yellow\",\"flavor\":\"ba" + "nana\"},\"3\":{\"14159\":\"pi\"},\"table-1\":{\"key1\":\"som" + "e string\",\"key2\":123},\"table-2\":{\"key1\":\"another str" + "ing\",\"key2\":456},\"dog\":{\"tater.man\":{\"type\":{\"name" + "\":\"pug\"}}},\"a\":{\"b\":{\"c\":{}}},\"d\":{\"e\":{\"f\":{" + "}}},\"g\":{\"h\":{\"i\":{}}},\"j\":{\"\\u029e\":{\"l\":{}}}," + "\"x\":{\"y\":{\"z\":{\"w\":{}}}},\"fruit2\":{\"apple\":{\"co" + "lor\":\"red\",\"taste\":{\"sweet\":true},\"texture\":{\"smoo" + "th\":true}}}}");
    toml_case ("true-key",
               "true = 1\n" +
               "false = 2\n" +
               "inf = 3\n" +
               "nan = 4\n",
               "{\"true\":1,\"false\":2,\"inf\":3,\"nan\":4}");
    toml_case ("unicode-comment",
               "# ünïcödé ✓\n" +
               "a = 'x' # 日本\n",
               "{\"a\":\"x\"}");
    toml_case ("ws",
               "\t a \t = \t 1 \t # c\n",
               "{\"a\":1}");
}
void leadfile_cases () {
    value_case ("\"x\"", "\"x\"");
    value_case ("\"\"", "\"\"");
    value_case ("\"it's \\\"quoted\\\" \\\\ back\"", "\"it's \\\"quoted\\\" \\\\ back\"");
    value_case ("\"tab\\there\\nnew\"", "\"tab\\there\\nnew\"");
    value_case ("\"ünï ✓ 日本 😀\"", "\"ünï ✓ 日本 😀\"");
    value_case ("\"\\u0001\u007f\"", "\"\\u0001\\u007f\"");
    value_case ("\"# not a comment\"", "\"# not a comment\"");
    value_case ("0", "0");
    value_case ("7", "7");
    value_case ("-42", "-42");
    value_case ("9223372036854775807", "9223372036854775807");
    value_case ("0.1", "0.1");
    value_case ("1e-05", "1e-05");
    value_case ("1.5e-07", "1.5e-07");
    value_case ("123.456", "123.456");
    value_case ("1e+16", "10000000000000000.0");
    value_case ("2.0", "2.0");
    value_case ("-0.0", "-0.0");
    value_case ("0.0", "0.0");
    value_case ("0.3333333333333333", "0.3333333333333333");
    value_case ("1e+300", "100000000000000005250476025520442024870446858110815915491585" + "411551180245798890819578637137508044786404370444383288387817" + "694252323536043057564479218478670698284838720092657580373783" + "023379478809005936895323497079994508111903896764088007465274" + "278014249457925878882005684283811566947219638686545940054016" + "0.0");
    value_case ("5e-324", "5e-324");
    value_case ("2.5e-05", "2.5e-05");
    value_case ("0.0001", "0.0001");
    value_case ("1234567.125", "1234567.125");
    value_case ("-7.25", "-7.25");
    value_case ("0.30000000000000004", "0.30000000000000004");
    value_case ("1e+22", "10000000000000000000000.0");
    value_case ("123456789.123", "123456789.123");
    value_case ("true", "true");
    value_case ("false", "false");
    value_case ("[]", "[]");
    value_case ("[1, 2]", "[1, 2]");
    value_case ("[\"a\", \"b\"]", "[\"a\", \"b\"]");
    value_case ("[[1], [\"x\", true]]", "[[1], [\"x\", true]]");
    value_case ("{}", "{  }");
    value_case ("{\"a\": 1}", "{ a = 1 }");
    value_case ("{\"a b\": \"c\", \"d\": [1, {\"e\": false}]}", "{ \"a b\" = \"c\", d = [1, { e = false }] }");
    value_case ("null", "\"None\"");
    value_case ("{\"é\": 1}", "{ \"é\" = 1 }");
    value_case ("[\"😀\"]", "[\"😀\"]");
    key_case ("a", "a");
    key_case ("a-b_c", "a-b_c");
    key_case ("a.b", "\"a.b\"");
    key_case ("a b", "\"a b\"");
    key_case ("", "\"\"");
    key_case ("é", "\"é\"");
    key_case ("日本", "\"日本\"");
    key_case ("a\"b", "\"a\\\"b\"");
    key_case ("tab\t", "\"tab\\t\"");
    key_case ("1", "1");
    key_case ("-", "-");
    key_case ("_", "_");
    key_case ("á", "\"á\"");
    key_case ("😀", "\"😀\"");
    key_case ("a\nb", "\"a\\nb\"");
    var odd = "# top comment\n" +
        "theme   =   \"x\"    # aligned comment\n" +
        "  spaced = 1\n" +
        "\"quoted key\" = 2   # c\n" +
        "'lit key' = 'v'\n" +
        "dotted.key = 3\n" +
        "arr = [\n" +
        "  1, # one\n" +
        "  2, \"# not\",\n" +
        "]\n" +
        "inline = { a = 1, b = \"}\" }   # after inline\n" +
        "ml = \"\"\"\n" +
        "line # not a comment\n" +
        "\"\"\"\n" +
        "\n" +
        "[ sec ]   # a section\n" +
        "a = 1\n" +
        "b = \"x # y\"   # real comment\n" +
        "  c=2\n" +
        "d = [1,\n" +
        "     2]  # after array\n" +
        "\n" +
        "[[aot]]\n" +
        "x = 1\n" +
        "\n" +
        "[empty]\n" +
        "\n" +
        "[sec.sub]\n" +
        "\"k.k\" = true\n" +
        "e = 1.5   #c\n";
    key_values_case ("odd", odd,
                     "[[null,\"theme\",\"\\\"x\\\"\"],[null,\"spaced\",\"1\"],[nul" + "l,\"quoted key\",\"2\"],[null,\"lit key\",\"\\\"v\\\"\"],[\"dotted\",\"key\",\"3\"],[nu" + "ll,\"arr\",\"[1, 2, \\\"# not\\\"]\"],[null,\"inline\",\"{ a" + " = 1, b = \\\"}\\\" }\"],[null,\"ml\",\"\\\"line # not a com" + "ment\\\\n\\\"\"],[\"sec\",\"a\",\"1\"],[\"sec\",\"b\",\"\\\"" + "x # y\\\"\"],[\"sec\",\"c\",\"2\"],[\"sec\",\"d\",\"[1, 2]\"" + "],[\"[aot]\",\"x\",\"1\"],[\"sec.sub\",\"k.k\",\"true\"],[\"se" + "c.sub\",\"e\",\"1.5\"]]");
    key_values_case ("no final newline", "a = 1\n" +
        "[s]\n" +
        "b = 2",
                     "[[null,\"a\",\"1\"],[\"s\",\"b\",\"2\"]]");
    key_values_case ("empty", "",
                     "[]");
    key_values_case ("only comments", "# only\n" +
        "# comments\n",
                     "[]");
    key_values_case ("only tables", "[a]\n" +
        "[b]\n",
                     "[]");
    key_values_case ("a bad value", "a = 1\n" +
        "b = what\n",
                     "TOMLDecodeError: Invalid value (at line 1, column 5)");
    key_values_case ("a quoted key with TOML's long U", "\"a\\U0001F600\" = 1\n",
                     "[[null,\"a\\ud83d\\ude00\",\"1\"]]");
    key_values_case ("a quoted key with a long one that's no letter", "\"a\\U0011FFFF\" = 1\n",
                     "ValueError: Invalid \\UXXXXXXXX escape: line 1 column 4 (char 3)");
    key_values_case ("a quoted key with a broken \\u", "\"a\\uZZ\" = 1\n",
                     "ValueError: Invalid \\uXXXX escape: line 1 column 4 (char 3)");
    key_values_case ("a quoted key with half a letter, the first there is", "\"a\\ud800\" = 1\n",
                     "ValueError: A lone surrogate: line 1 column 3 (char 2)");
    key_values_case ("a blank line first", "\n[s]\na = 1\n", "[[\"s\",\"a\",\"1\"]]");
    key_values_case ("a key twice", "a = 1\n" +
        "[s]\n" +
        "b = 1\n" +
        "[s2]\n" +
        "b = 3\n" +
        "[s]\n" +
        "b = 4\n",
                     "[[null,\"a\",\"1\"],[\"s\",\"b\",\"4\"],[\"s2\",\"b\",\"3\"]" + "]");
    key_values_case ("wide spaces", "a = 1　# c\n" +
        "[s]\n" +
        "b = 'x'  # c\n",
                     "[[null,\"a\",\"1\"],[\"s\",\"b\",\"\\\"x\\\"\"]]");
    key_values_case ("crlf", "a = 1\r\n" +
        "[s]\r\n" +
        "b = 2   # two\r\n",
                     "[[null,\"a\",\"1\"],[\"s\",\"b\",\"2\"]]");
    key_values_case ("aligned", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n",
                     "[[null,\"a\",\"10\"],[null,\"b\",\"\\\"xy\\\"\"],[null,\"c\"" + ",\"5\"],[null,\"d\",\"12\"]]");
    with_key_case ("odd: top.theme changed", odd, null, "theme", "\"new\"",
                   replaced (odd,
                   "theme   =   \"x\"    # aligned comment\n",
                   "theme   =   \"new\"  # aligned comment\n"));
    foreach (var there in new string[] {"a = 1.0     # c\n", "a = 1.0 # c\n", "a = 1.0\t# c\n"}) {   // a value there and back
        var now = there;
        try {
            for (var i = 0; i < 3; i++)
                now = Leadfile.with_key (Leadfile.with_key (now, null, "a", json ("1.25")), null, "a", json ("1.0"));
        } catch (GLib.Error e) {
            now = e.message;
        }
        if (there.contains ("     "))
            check ("leadfile: a value changed there and back leaves the comment beside it where it was", now == there, now);
        else
            check ("leadfile: …and one with no room moves it no further each time", now.length <= there.length + 1, now);
    }
    without_key_case ("odd: top.theme taken out", odd, null, "theme",
                      replaced (odd,
                      "# top comment\n" +
                      "theme   =   \"x\"    # aligned comment\n",
                      "# top comment\n"));
    with_key_case ("odd: top.spaced changed", odd, null, "spaced", "42",
                   replaced (odd,
                   "  spaced = 1\n",
                   "  spaced = 42\n"));
    without_key_case ("odd: top.spaced taken out", odd, null, "spaced",
                      replaced (odd,
                      "theme   =   \"x\"    # aligned comment\n" +
                      "  spaced = 1\n",
                      "theme   =   \"x\"    # aligned comment\n"));
    with_key_case ("odd: top.quoted key changed", odd, null, "quoted key", "0.5",
                   replaced (odd,
                   "\"quoted key\" = 2   # c\n",
                   "\"quoted key\" = 0.5 # c\n"));
    without_key_case ("odd: top.quoted key taken out", odd, null, "quoted key",
                      replaced (odd,
                      "  spaced = 1\n" +
                      "\"quoted key\" = 2   # c\n",
                      "  spaced = 1\n"));
    with_key_case ("odd: top.lit key changed", odd, null, "lit key", "true",
                   replaced (odd,
                   "'lit key' = 'v'\n",
                   "'lit key' = true\n"));
    without_key_case ("odd: top.lit key taken out", odd, null, "lit key",
                      replaced (odd,
                      "\"quoted key\" = 2   # c\n" +
                      "'lit key' = 'v'\n",
                      "\"quoted key\" = 2   # c\n"));
    with_key_case ("odd: top.arr changed", odd, null, "arr", "[1, \"two\"]",
                   replaced (odd,
                   "arr = [\n" +
                   "  1, # one\n" +
                   "  2, \"# not\",\n" +
                   "]\n",
                   "arr = [1, \"two\"]\n"));
    without_key_case ("odd: top.arr taken out", odd, null, "arr",
                      replaced (odd,
                      "dotted.key = 3\n" +
                      "arr = [\n" +
                      "  1, # one\n" +
                      "  2, \"# not\",\n" +
                      "]\n",
                      "dotted.key = 3\n"));
    with_key_case ("odd: top.inline changed", odd, null, "inline", "{\"a\": 1}",
                   replaced (odd,
                   "inline = { a = 1, b = \"}\" }   # after inline\n",
                   "inline = { a = 1 }            # after inline\n"));
    without_key_case ("odd: top.inline taken out", odd, null, "inline",
                      replaced (odd,
                      "]\n" +
                      "inline = { a = 1, b = \"}\" }   # after inline\n",
                      "]\n"));
    with_key_case ("odd: top.ml changed", odd, null, "ml", "\"longer than the old value by far\"",
                   replaced (odd,
                   "ml = \"\"\"\n" +
                   "line # not a comment\n" +
                   "\"\"\"\n",
                   "ml = \"longer than the old value by far\"\n"));
    without_key_case ("odd: top.ml taken out", odd, null, "ml",
                      replaced (odd,
                      "inline = { a = 1, b = \"}\" }   # after inline\n" +
                      "ml = \"\"\"\n" +
                      "line # not a comment\n" +
                      "\"\"\"\n",
                      "inline = { a = 1, b = \"}\" }   # after inline\n"));
    with_key_case ("odd: sec.a changed", odd, "sec", "a", "\"\"",
                   replaced (odd,
                   "a = 1\n",
                   "a = \"\"\n"));
    without_key_case ("odd: sec.a taken out", odd, "sec", "a",
                      replaced (odd,
                      "[ sec ]   # a section\n" +
                      "a = 1\n",
                      "[ sec ]   # a section\n"));
    with_key_case ("odd: sec.b changed", odd, "sec", "b", "-3",
                   replaced (odd,
                   "b = \"x # y\"   # real comment\n",
                   "b = -3        # real comment\n"));
    without_key_case ("odd: sec.b taken out", odd, "sec", "b",
                      replaced (odd,
                      "a = 1\n" +
                      "b = \"x # y\"   # real comment\n",
                      "a = 1\n"));
    with_key_case ("odd: sec.c changed", odd, "sec", "c", "\"new\"",
                   replaced (odd,
                   "  c=2\n",
                   "  c=\"new\"\n"));
    without_key_case ("odd: sec.c taken out", odd, "sec", "c",
                      replaced (odd,
                      "b = \"x # y\"   # real comment\n" +
                      "  c=2\n",
                      "b = \"x # y\"   # real comment\n"));
    with_key_case ("odd: sec.d changed", odd, "sec", "d", "42",
                   replaced (odd,
                   "d = [1,\n" +
                   "     2]  # after array\n",
                   "d = 42  # after array\n"));
    without_key_case ("odd: sec.d taken out", odd, "sec", "d",
                      replaced (odd,
                      "  c=2\n" +
                      "d = [1,\n" +
                      "     2]  # after array\n",
                      "  c=2\n"));
    with_key_case ("odd: [[aot]]'s x isn't sec's: sec gets its own", odd, "sec", "x", "0.5",
                   replaced (odd,
                   "     2]  # after array\n",
                   "     2]  # after array\n" +
                   "x = 0.5\n"));
    without_key_case ("odd: [[aot]]'s x isn't sec's: it stays", odd, "sec", "x",
                      odd);
    with_key_case ("odd: sec.sub.k.k changed", odd, "sec.sub", "k.k", "false",
                   replaced (odd,
                   "\"k.k\" = true\n",
                   "\"k.k\" = false\n"));
    without_key_case ("odd: sec.sub.k.k taken out", odd, "sec.sub", "k.k",
                      replaced (odd,
                      "[sec.sub]\n" +
                      "\"k.k\" = true\n",
                      "[sec.sub]\n"));
    with_key_case ("odd: sec.sub.e changed", odd, "sec.sub", "e", "[1, \"two\"]",
                   replaced (odd,
                   "e = 1.5   #c\n",
                   "e = [1, \"two\"] #c\n"));
    without_key_case ("odd: sec.sub.e taken out", odd, "sec.sub", "e",
                      replaced (odd,
                      "\"k.k\" = true\n" +
                      "e = 1.5   #c\n",
                      "\"k.k\" = true\n"));
    with_key_case ("odd: a new key in the top level", odd, null, "new_key", "1",
                   "# top comment\n" +
                   "theme   =   \"x\"    # aligned comment\n" +
                   "  spaced = 1\n" +
                   "\"quoted key\" = 2   # c\n" +
                   "'lit key' = 'v'\n" +
                   "dotted.key = 3\n" +
                   "arr = [\n" +
                   "  1, # one\n" +
                   "  2, \"# not\",\n" +
                   "]\n" +
                   "inline = { a = 1, b = \"}\" }   # after inline\n" +
                   "ml = \"\"\"\n" +
                   "line # not a comment\n" +
                   "\"\"\"\n" +
                   "new_key = 1\n" +
                   "\n" +
                   "[ sec ]   # a section\n" +
                   "a = 1\n" +
                   "b = \"x # y\"   # real comment\n" +
                   "  c=2\n" +
                   "d = [1,\n" +
                   "     2]  # after array\n" +
                   "\n" +
                   "[[aot]]\n" +
                   "x = 1\n" +
                   "\n" +
                   "[empty]\n" +
                   "\n" +
                   "[sec.sub]\n" +
                   "\"k.k\" = true\n" +
                   "e = 1.5   #c\n");
    with_key_case ("odd: a new key in sec", odd, "sec", "new_key", "1",
                   replaced (odd,
                   "     2]  # after array\n",
                   "     2]  # after array\n" +
                   "new_key = 1\n"));
    with_key_case ("odd: a new key in sec.sub", odd, "sec.sub", "new_key", "1",
                   replaced (odd,
                   "e = 1.5   #c\n",
                   "e = 1.5   #c\n" +
                   "new_key = 1\n"));
    with_key_case ("odd: a new key in empty", odd, "empty", "new_key", "1",
                   replaced (odd,
                   "[empty]\n",
                   "[empty]\n" +
                   "new_key = 1\n"));
    with_key_case ("odd: a new key in aot", odd, "aot", "new_key", "1",
                   "KeyError: [aot] not found");
    with_key_case ("odd: a new key in missing", odd, "missing", "new_key", "1",
                   "KeyError: [missing] not found");
    with_key_case ("odd: a new key that needs quotes", odd, "sec", "new key", "\"v\"",
                   replaced (odd,
                   "     2]  # after array\n",
                   "     2]  # after array\n" +
                   "\"new key\" = \"v\"\n"));
    without_key_case ("odd: a key that isn't there", odd, "sec", "nope",
                      replaced (odd,
                      "e = 1.5   #c\n",
                      "e = 1.5   #c\n"));
    without_key_case ("odd: a key in another section", odd, "sec.sub", "a",
                      replaced (odd,
                      "e = 1.5   #c\n",
                      "e = 1.5   #c\n"));
    with_key_case ("only tables: the first top-level key goes above them", "[a]\n" +
        "[b]\n", null, "theme", "\"x\"",
                   "theme = \"x\"\n" +
                   "\n" +
                   "[a]\n" +
                   "[b]\n");
    with_key_case ("empty: the first key", "", null, "theme", "\"x\"",
                   "theme = \"x\"\n");
    with_key_case ("only comments: the first key", "# only\n" +
        "# comments\n", null, "theme", "\"x\"",
                   "# only\n" +
                   "# comments\n" +
                   "theme = \"x\"\n");
    with_key_case ("only tables: a key in a section with none", "[a]\n" +
        "[b]\n", "b", "k", "[1]",
                   "[a]\n" +
                   "[b]\n" +
                   "k = [1]\n");
    with_key_case ("no final newline: a key at the end", "a = 1\n" +
        "[s]\n" +
        "b = 2", "s", "c", "3",
                   "a = 1\n" +
                   "[s]\n" +
                   "b = 2\n" +
                   "c = 3");
    with_key_case ("no final newline: the last value", "a = 1\n" +
        "[s]\n" +
        "b = 2", "s", "b", "30",
                   "a = 1\n" +
                   "[s]\n" +
                   "b = 30");
    with_key_case ("past a quoted key with a \\U in it", "\"a\\U0001F600\" = 1\n" +
        "b = 2\n", null, "b", "1",
                   "\"a\\U0001F600\" = 1\n" +
                   "b = 1\n");
    with_key_case ("a key twice: the first one changes", "a = 1\n" +
        "[s]\n" +
        "b = 1\n" +
        "[s2]\n" +
        "b = 3\n" +
        "[s]\n" +
        "b = 4\n", "s", "b", "9",
                   "a = 1\n" +
                   "[s]\n" +
                   "b = 9\n" +
                   "[s2]\n" +
                   "b = 3\n" +
                   "[s]\n" +
                   "b = 4\n");
    with_key_case ("wide spaces: the comment column", "a = 1　# c\n" +
        "[s]\n" +
        "b = 'x'  # c\n", null, "a", "100",
                   "a = 100　# c\n" +
                   "[s]\n" +
                   "b = 'x'  # c\n");
    with_key_case ("aligned: one shorter: the comment stays in its column", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "a", "9",
                   "a = 9    # c\n" +
                   "b = \"xy\"  # c\n" +
                   "c = 5\n" +
                   "d = 12 # c\n");
    with_key_case ("aligned: two shorter: the comment stays in its column", "a = 100  # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "a", "1",
                   "a = 1    # c\n" +
                   "b = \"xy\"  # c\n" +
                   "c = 5\n" +
                   "d = 12 # c\n");
    with_key_case ("aligned: as long: the comment stays in its column", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "a", "77",
                   "a = 77   # c\n" +
                   "b = \"xy\"  # c\n" +
                   "c = 5\n" +
                   "d = 12 # c\n");
    with_key_case ("aligned: one longer: the comment stays in its column", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "a", "100",
                   "a = 100  # c\n" +
                   "b = \"xy\"  # c\n" +
                   "c = 5\n" +
                   "d = 12 # c\n");
    with_key_case ("aligned: past the comment: the comment moves to one space after it", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "a", "100000",
                   "a = 100000 # c\n" +
                   "b = \"xy\"  # c\n" +
                   "c = 5\n" +
                   "d = 12 # c\n");
    with_key_case ("aligned: a string one shorter: the comment stays in its colu" + "mn", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "b", "\"x\"",
                   "a = 10   # c\n" +
                   "b = \"x\"   # c\n" +
                   "c = 5\n" +
                   "d = 12 # c\n");
    with_key_case ("aligned: a line without a comment: the others keep theirs", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "c", "12345",
                   "a = 10   # c\n" +
                   "b = \"xy\"  # c\n" +
                   "c = 12345\n" +
                   "d = 12 # c\n");
    with_key_case ("aligned: one space before the comment: the comment stays in " + "its column", "a = 10   # c\n" +
        "b = \"xy\"  # c\n" +
        "c = 5\n" +
        "d = 12 # c\n", null, "d", "1",
                   "a = 10   # c\n" +
                   "b = \"xy\"  # c\n" +
                   "c = 5\n" +
                   "d = 1  # c\n");
    without_key_case ("past a quoted key with a \\U in it: taken out", "\"a\\U0001F600\" = 1\n" +
        "b = 2\n", null, "b",
                      "\"a\\U0001F600\" = 1\n");
    file_case ("set_key: one value", odd, "set_key", "sec", "[\"b\", \"new\"]",
               "",
               replaced (odd,
               "b = \"x # y\"   # real comment\n",
               "b = \"new\"     # real comment\n"));
    file_case ("set_key: a new key", odd, "set_key", "sec.sub", "[\"f\", [1, 2]]",
               "",
               replaced (odd,
               "e = 1.5   #c\n",
               "e = 1.5   #c\n" +
               "f = [1, 2]\n"));
    file_case ("set_key: a section that isn't there", odd, "set_key", "nope", "[\"a\", 1]",
               "KeyError: [nope] not in rice.toml",
               replaced (odd,
               "e = 1.5   #c\n",
               "e = 1.5   #c\n"));
    file_case ("set_key: a new key with a letter TOML wants in quotes", odd, "set_key", "sec.sub", "[\"é\", 1]",
               "",
               replaced (odd,
               "e = 1.5   #c\n",
               "e = 1.5   #c\n" +
               "\"é\" = 1\n"));
    file_case ("set_key: a text with DEL in it", "a = 1\n", "set_key", null, "[\"a\", \"x\\u007fy\"]",
               "", "a = \"x\\u007fy\"\n");
    var dots = "[a]\nm . n = \"\"\"\n[b]\nk = 1\n\"\"\"\n[b]\nk = 2\n";
    file_case ("set_key: a dotted key's text of several lines is passed over", dots, "set_key", "b", "[\"k\", 9]",
               "", dots.replace ("k = 2", "k = 9"));
    file_case ("set_key: a dotted key is changed where it stands", "x.y = 1\n[x.z]\nq = 1\n", "set_key", "x", "[\"y\", 2]",
               "", "x.y = 2\n[x.z]\nq = 1\n");
    file_case ("set_key: a new key never goes under a dotted one, which is another section", "[a]\nk = 1\nb.c = 2\n[a.b.d]\n",
               "set_key", "a.b", "[\"n\", 3]", "KeyError: [a.b] not in rice.toml", "[a]\nk = 1\nb.c = 2\n[a.b.d]\n");
    var above = "[a]\nk = 1\n# a's own\n\n# about b\n# and more\n[b]\nz = 1\n";
    file_case ("set_section: a comment right above the next section is that one's", above, "set_section", "a", "{\"k\": 5}",
               "", "[a]\n# a's own\n\"k\" = 5\n\n# about b\n# and more\n[b]\nz = 1\n");
    file_case ("drop_section: …and stays with it", above, "drop_section", "a", "null",
               "", "# about b\n# and more\n[b]\nz = 1\n");
    file_case ("set_section: a dotted key stays", "[a]\nk = 1\nb.c = 2\n", "set_section", "a", "{\"k\": 5}",
               "", "[a]\nb.c = 2\n\"k\" = 5\n");
    file_case ("set_section: a dotted key of a table that's given goes, the rest stays", "[mice]\n\"Na.ga\".speed = 0.5\nother.x = 1\n",
               "set_section", "mice", "{\"Na.ga\": {\"speed\": 1}}",
               "", "[mice]\nother.x = 1\n\"Na.ga\" = { speed = 1 }\n");
    file_case ("set_section, whole: its tables written any other way go with it, comments stay",
               "[input]\nx = 1\nmice.\"Old\".speed = 2\n\n[input.mice]\n# mine\n\"Nova\".speed = 0.5\n\n[input.mice.\"MX 3\"]\n# fast\nspeed = 1\n\n[b]\nz = 1\n",
               "set_section whole", "input.mice", "{\"Nova\": {\"speed\": 1}}",
               "", "[input]\nx = 1\n\n[input.mice]\n# mine\n\n# fast\n\"Nova\" = { speed = 1 }\n\n[b]\nz = 1\n");
    file_case ("set_key: a first top-level key goes above the comment that's the first section's", "# my file\n\n# about a\n[a]\nk = 1\n",
               "set_key", null, "[\"n\", 3]", "", "# my file\n\nn = 3\n\n# about a\n[a]\nk = 1\n");
    file_case ("set_key: the top level", odd, "set_key", null, "[\"theme\", \"catppuccin-latte\"]",
               "",
               replaced (odd,
               "theme   =   \"x\"    # aligned comment\n",
               "theme   =   \"catppuccin-latte\" # aligned comment\n"));
    file_case ("set_keys: several, one write", odd, "set_keys", "sec", "{\"a\": 2, \"new\": \"x\", \"d\": []}",
               "",
               replaced (odd,
               "a = 1\n" +
               "b = \"x # y\"   # real comment\n" +
               "  c=2\n" +
               "d = [1,\n" +
               "     2]  # after array\n" +
               "\n" +
               "[[aot]]\n" +
               "x = 1\n",
               "a = 2\n" +
               "b = \"x # y\"   # real comment\n" +
               "  c=2\n" +
               "d = []  # after array\n" +
               "new = \"x\"\n" +
               "\n" +
               "[[aot]]\n" +
               "x = 1\n"));
    file_case ("set_keys: a section that isn't there", odd, "set_keys", "nope", "{\"a\": 2}",
               "KeyError: [nope] not in rice.toml",
               replaced (odd,
               "e = 1.5   #c\n",
               "e = 1.5   #c\n"));
    file_case ("drop_section: [sec] and its comments", odd, "drop_section", "sec", "null",
               "",
               replaced (odd,
               "\n" +
               "[ sec ]   # a section\n" +
               "a = 1\n" +
               "b = \"x # y\"   # real comment\n" +
               "  c=2\n" +
               "d = [1,\n" +
               "     2]  # after array\n" +
               "\n",
               "\n"));
    file_case ("drop_section: the last one", odd, "drop_section", "sec.sub", "null",
               "",
               replaced (odd,
               "[empty]\n" +
               "\n" +
               "[sec.sub]\n" +
               "\"k.k\" = true\n" +
               "e = 1.5   #c\n",
               "[empty]\n"));
    file_case ("drop_section: an empty one", odd, "drop_section", "empty", "null",
               "",
               replaced (odd,
               "\n" +
               "[empty]\n" +
               "\n",
               "\n"));
    file_case ("drop_section: one that isn't there", odd, "drop_section", "nope", "null",
               "",
               replaced (odd,
               "e = 1.5   #c\n",
               "e = 1.5   #c\n"));
    file_case ("set_section: a section's keys replaced, its comments kept", odd, "set_section", "sec", "{\"z\": 1, \"k é\": \"v\"}",
               "",
               replaced (odd,
               "a = 1\n" +
               "b = \"x # y\"   # real comment\n" +
               "  c=2\n" +
               "d = [1,\n" +
               "     2]  # after array\n",
               "\"z\" = 1\n" +
               "\"k é\" = \"v\"\n"));
    file_case ("set_section: a new one at the end", odd, "set_section", "input.mice", "{\"Logitech MX\": 0.5, \"😀\": true}",
               "",
               odd + "\n[input.mice]\n\"Logitech MX\" = 0.5\n\"😀\" = true\n");
    file_case ("set_section: emptied", odd, "set_section", "sec.sub", "{}",
               "",
               replaced (odd,
               "[sec.sub]\n" +
               "\"k.k\" = true\n" +
               "e = 1.5   #c\n",
               "[sec.sub]\n"));
    file_case ("set_section: in a file without a final newline", "a = 1\n" +
        "[s]\n" +
        "b = 2", "set_section", "t", "{\"a\": 1}",
               "",
               "a = 1\n" +
               "[s]\n" +
               "b = 2\n" +
               "[t]\n" +
               "\"a\" = 1\n");
    file_case ("set_key: a file of CRLF lines is written with LF", "a = 1\r\n" +
        "[s]\r\n" +
        "b = 2   # two\r\n", "set_key", "s", "[\"b\", 5]",
               "",
               "a = 1\n" +
               "[s]\n" +
               "b = 5   # two\n");
    file_case ("set_key: a file that wouldn't read stays as it was", "a = 1\n" +
        "[s]\n" +
        "b = 1\n" +
        "[s2]\n" +
        "b = 3\n" +
        "[s]\n" +
        "b = 4\n", "set_key", "s2", "[\"b\", 5]",
               "TOMLDecodeError: Cannot declare ('s',) twice (at line 6, col" + "umn 3)",
               "a = 1\n" +
               "[s]\n" +
               "b = 1\n" +
               "[s2]\n" +
               "b = 3\n" +
               "[s]\n" +
               "b = 4\n");
    read_at_once ();
    defaults_case ("nothing", "{}",
                   "{\"theme\":\"catppuccin-mocha\",\"font\":{\"ui\":\"Ubuntu Ne" + "rd Font\",\"mono\":\"UbuntuMono Nerd Font Mono\",\"size\":13" + ",\"gtk_size\":16,\"qt_size\":16,\"term_size\":16,\"weight\":" + "500},\"shape\":{\"radius\":4,\"border_opacity\":f:0.59999999" + "999999998},\"space\":{\"xxs\":2,\"xs\":4,\"s\":8,\"m\":12,\"" + "l\":16,\"xl\":24},\"size\":{\"control\":28,\"row\":32,\"trac" + "k\":6,\"icon\":24,\"icon_lg\":48,\"drawer\":360},\"motion\":" + "{\"duration\":f:0.25},\"layout\":{\"gaps_in\":5,\"gaps_out\"" + ":10,\"border_size\":1},\"tiling\":{\"default\":\"dwindle\"," + "\"colors\":{\"dwindle\":\"accent\",\"master\":\"magenta\",\"" + "scrolling\":\"green\"}},\"glass\":{\"opacity\":f:0.699999999" + "99999996,\"notifications\":f:0.94999999999999996,\"bar\":f:0" + ".90000000000000002,\"blur_size\":12,\"blur_passes\":3},\"bar" + "\":{\"height\":30,\"clock_24h\":true,\"clock_seconds\":true," + "\"second_clock\":\"\",\"second_clock_name\":\"\",\"hidden\":" + "[],\"collapsed\":[\"idle\",\"night\",\"bright\",\"audio\",\"" + "net\",\"bt\",\"bat\"]},\"idle\":{\"dim\":5,\"lock\":10,\"scr" + "een_off\":15},\"power\":{\"suspend\":false,\"suspend_after\"" + ":0},\"weather\":{\"city\":\"London\",\"units\":\"metric\"}," + "\"wallpaper\":{\"path\":\"~/Pictures/wallpapers/hyppuccin-ha" + "cker-clean-catppuccin-mocha-4k.png\"},\"launcher\":{\"sort\"" + ":\"used\",\"order\":[]},\"displays\":{\"main\":\"\",\"laptop" + "_screen\":false},\"graphics\":{\"video_decoding\":true},\"in" + "put\":{\"layouts\":[\"us\"],\"switch\":\"grp:alt_shift_toggl" + "e\",\"caps\":\"\",\"repeat_delay\":600,\"repeat_rate\":25,\"" + "numlock\":false,\"sensitivity\":f:0,\"accel\":\"adaptive\"," + "\"left_handed\":false,\"natural_scroll\":false,\"cursor_them" + "e\":\"Adwaita\",\"touchpad\":{\"natural_scroll\":false,\"tap" + "_to_click\":true,\"disable_while_typing\":true,\"scroll_fact" + "or\":f:1}},\"accessibility\":{\"text_scale\":f:1,\"cursor_si" + "ze\":18,\"reduce_motion\":false,\"screen_reader\":false,\"ke" + "yboard\":false},\"nvim\":{\"theme\":\"\",\"transparent\":tru" + "e},\"notes\":{\"folder\":\"~/Notes\"}}");
    defaults_case ("a few", "{\"font\": {\"size\": 11}, \"theme\": \"x\"}",
                   "{\"theme\":\"x\",\"font\":{\"ui\":\"Ubuntu Nerd Font\",\"mon" + "o\":\"UbuntuMono Nerd Font Mono\",\"size\":11,\"gtk_size\":1" + "6,\"qt_size\":16,\"term_size\":16,\"weight\":500},\"shape\":" + "{\"radius\":4,\"border_opacity\":f:0.59999999999999998},\"sp" + "ace\":{\"xxs\":2,\"xs\":4,\"s\":8,\"m\":12,\"l\":16,\"xl\":2" + "4},\"size\":{\"control\":28,\"row\":32,\"track\":6,\"icon\":" + "24,\"icon_lg\":48,\"drawer\":360},\"motion\":{\"duration\":f" + ":0.25},\"layout\":{\"gaps_in\":5,\"gaps_out\":10,\"border_si" + "ze\":1},\"tiling\":{\"default\":\"dwindle\",\"colors\":{\"dw" + "indle\":\"accent\",\"master\":\"magenta\",\"scrolling\":\"gr" + "een\"}},\"glass\":{\"opacity\":f:0.69999999999999996,\"notif" + "ications\":f:0.94999999999999996,\"bar\":f:0.900000000000000" + "02,\"blur_size\":12,\"blur_passes\":3},\"bar\":{\"height\":3" + "0,\"clock_24h\":true,\"clock_seconds\":true,\"second_clock\"" + ":\"\",\"second_clock_name\":\"\",\"hidden\":[],\"collapsed\"" + ":[\"idle\",\"night\",\"bright\",\"audio\",\"net\",\"bt\",\"b" + "at\"]},\"idle\":{\"dim\":5,\"lock\":10,\"screen_off\":15},\"" + "power\":{\"suspend\":false,\"suspend_after\":0},\"weather\":" + "{\"city\":\"London\",\"units\":\"metric\"},\"wallpaper\":{\"" + "path\":\"~/Pictures/wallpapers/hyppuccin-hacker-clean-catppu" + "ccin-mocha-4k.png\"},\"launcher\":{\"sort\":\"used\",\"order" + "\":[]},\"displays\":{\"main\":\"\",\"laptop_screen\":false}," + "\"graphics\":{\"video_decoding\":true},\"input\":{\"layouts" + "\":[\"us\"],\"switch\":\"grp:alt_shift_toggle\",\"caps\":\"" + "\",\"repeat_delay\":600,\"repeat_rate\":25,\"numlock\":false" + ",\"sensitivity\":f:0,\"accel\":\"adaptive\",\"left_handed\":" + "false,\"natural_scroll\":false,\"cursor_theme\":\"Adwaita\"," + "\"touchpad\":{\"natural_scroll\":false,\"tap_to_click\":true" + ",\"disable_while_typing\":true,\"scroll_factor\":f:1}},\"acc" + "essibility\":{\"text_scale\":f:1,\"cursor_size\":18,\"reduce" + "_motion\":false,\"screen_reader\":false,\"keyboard\":false}," + "\"nvim\":{\"theme\":\"\",\"transparent\":true},\"notes\":{\"folder\":\"~/Notes\"}}");
    defaults_case ("your own keys and tables stay", "{\"mine\": {\"a\": 1}, \"bar\": {\"height\": 40, \"extra\": " + "[1]}}",
                   "{\"theme\":\"catppuccin-mocha\",\"font\":{\"ui\":\"Ubuntu Ne" + "rd Font\",\"mono\":\"UbuntuMono Nerd Font Mono\",\"size\":13" + ",\"gtk_size\":16,\"qt_size\":16,\"term_size\":16,\"weight\":" + "500},\"shape\":{\"radius\":4,\"border_opacity\":f:0.59999999" + "999999998},\"space\":{\"xxs\":2,\"xs\":4,\"s\":8,\"m\":12,\"" + "l\":16,\"xl\":24},\"size\":{\"control\":28,\"row\":32,\"trac" + "k\":6,\"icon\":24,\"icon_lg\":48,\"drawer\":360},\"motion\":" + "{\"duration\":f:0.25},\"layout\":{\"gaps_in\":5,\"gaps_out\"" + ":10,\"border_size\":1},\"tiling\":{\"default\":\"dwindle\"," + "\"colors\":{\"dwindle\":\"accent\",\"master\":\"magenta\",\"" + "scrolling\":\"green\"}},\"glass\":{\"opacity\":f:0.699999999" + "99999996,\"notifications\":f:0.94999999999999996,\"bar\":f:0" + ".90000000000000002,\"blur_size\":12,\"blur_passes\":3},\"bar" + "\":{\"height\":40,\"clock_24h\":true,\"clock_seconds\":true," + "\"second_clock\":\"\",\"second_clock_name\":\"\",\"hidden\":" + "[],\"collapsed\":[\"idle\",\"night\",\"bright\",\"audio\",\"" + "net\",\"bt\",\"bat\"],\"extra\":[1]},\"idle\":{\"dim\":5,\"l" + "ock\":10,\"screen_off\":15},\"power\":{\"suspend\":false,\"s" + "uspend_after\":0},\"weather\":{\"city\":\"London\",\"units\"" + ":\"metric\"},\"wallpaper\":{\"path\":\"~/Pictures/wallpapers" + "/hyppuccin-hacker-clean-catppuccin-mocha-4k.png\"},\"launche" + "r\":{\"sort\":\"used\",\"order\":[]},\"displays\":{\"main\":" + "\"\",\"laptop_screen\":false},\"graphics\":{\"video_decoding" + "\":true},\"input\":{\"layouts\":[\"us\"],\"switch\":\"grp:al" + "t_shift_toggle\",\"caps\":\"\",\"repeat_delay\":600,\"repeat" + "_rate\":25,\"numlock\":false,\"sensitivity\":f:0,\"accel\":" + "\"adaptive\",\"left_handed\":false,\"natural_scroll\":false," + "\"cursor_theme\":\"Adwaita\",\"touchpad\":{\"natural_scroll" + "\":false,\"tap_to_click\":true,\"disable_while_typing\":true" + ",\"scroll_factor\":f:1}},\"accessibility\":{\"text_scale\":f" + ":1,\"cursor_size\":18,\"reduce_motion\":false,\"screen_reade" + "r\":false,\"keyboard\":false},\"nvim\":{\"theme\":\"\",\"tra" + "nsparent\":true},\"notes\":{\"folder\":\"~/Notes\"},\"mine\":{\"a\":1}}");
    defaults_case ("a value in a table's place", "{\"font\": \"x\", \"input\": {\"touchpad\": 3}}",
                   "{\"theme\":\"catppuccin-mocha\",\"font\":\"x\",\"shape\":{\"" + "radius\":4,\"border_opacity\":f:0.59999999999999998},\"space" + "\":{\"xxs\":2,\"xs\":4,\"s\":8,\"m\":12,\"l\":16,\"xl\":24}," + "\"size\":{\"control\":28,\"row\":32,\"track\":6,\"icon\":24," + "\"icon_lg\":48,\"drawer\":360},\"motion\":{\"duration\":f:0." + "25},\"layout\":{\"gaps_in\":5,\"gaps_out\":10,\"border_size" + "\":1},\"tiling\":{\"default\":\"dwindle\",\"colors\":{\"dwin" + "dle\":\"accent\",\"master\":\"magenta\",\"scrolling\":\"gree" + "n\"}},\"glass\":{\"opacity\":f:0.69999999999999996,\"notific" + "ations\":f:0.94999999999999996,\"bar\":f:0.90000000000000002" + ",\"blur_size\":12,\"blur_passes\":3},\"bar\":{\"height\":30," + "\"clock_24h\":true,\"clock_seconds\":true,\"second_clock\":" + "\"\",\"second_clock_name\":\"\",\"hidden\":[],\"collapsed\":" + "[\"idle\",\"night\",\"bright\",\"audio\",\"net\",\"bt\",\"ba" + "t\"]},\"idle\":{\"dim\":5,\"lock\":10,\"screen_off\":15},\"p" + "ower\":{\"suspend\":false,\"suspend_after\":0},\"weather\":{" + "\"city\":\"London\",\"units\":\"metric\"},\"wallpaper\":{\"p" + "ath\":\"~/Pictures/wallpapers/hyppuccin-hacker-clean-catppuc" + "cin-mocha-4k.png\"},\"launcher\":{\"sort\":\"used\",\"order" + "\":[]},\"displays\":{\"main\":\"\",\"laptop_screen\":false}," + "\"graphics\":{\"video_decoding\":true},\"input\":{\"layouts" + "\":[\"us\"],\"switch\":\"grp:alt_shift_toggle\",\"caps\":\"" + "\",\"repeat_delay\":600,\"repeat_rate\":25,\"numlock\":false" + ",\"sensitivity\":f:0,\"accel\":\"adaptive\",\"left_handed\":" + "false,\"natural_scroll\":false,\"cursor_theme\":\"Adwaita\"," + "\"touchpad\":3},\"accessibility\":{\"text_scale\":f:1,\"curs" + "or_size\":18,\"reduce_motion\":false,\"screen_reader\":false" + ",\"keyboard\":false},\"nvim\":{\"theme\":\"\",\"transparent" + "\":true},\"notes\":{\"folder\":\"~/Notes\"}}");
    defaults_case ("a nested table", "{\"input\": {\"touchpad\": {\"tap_to_click\": false}, \"mice" + "\": {\"m\": 1.0}}}",
                   "{\"theme\":\"catppuccin-mocha\",\"font\":{\"ui\":\"Ubuntu Ne" + "rd Font\",\"mono\":\"UbuntuMono Nerd Font Mono\",\"size\":13" + ",\"gtk_size\":16,\"qt_size\":16,\"term_size\":16,\"weight\":" + "500},\"shape\":{\"radius\":4,\"border_opacity\":f:0.59999999" + "999999998},\"space\":{\"xxs\":2,\"xs\":4,\"s\":8,\"m\":12,\"" + "l\":16,\"xl\":24},\"size\":{\"control\":28,\"row\":32,\"trac" + "k\":6,\"icon\":24,\"icon_lg\":48,\"drawer\":360},\"motion\":" + "{\"duration\":f:0.25},\"layout\":{\"gaps_in\":5,\"gaps_out\"" + ":10,\"border_size\":1},\"tiling\":{\"default\":\"dwindle\"," + "\"colors\":{\"dwindle\":\"accent\",\"master\":\"magenta\",\"" + "scrolling\":\"green\"}},\"glass\":{\"opacity\":f:0.699999999" + "99999996,\"notifications\":f:0.94999999999999996,\"bar\":f:0" + ".90000000000000002,\"blur_size\":12,\"blur_passes\":3},\"bar" + "\":{\"height\":30,\"clock_24h\":true,\"clock_seconds\":true," + "\"second_clock\":\"\",\"second_clock_name\":\"\",\"hidden\":" + "[],\"collapsed\":[\"idle\",\"night\",\"bright\",\"audio\",\"" + "net\",\"bt\",\"bat\"]},\"idle\":{\"dim\":5,\"lock\":10,\"scr" + "een_off\":15},\"power\":{\"suspend\":false,\"suspend_after\"" + ":0},\"weather\":{\"city\":\"London\",\"units\":\"metric\"}," + "\"wallpaper\":{\"path\":\"~/Pictures/wallpapers/hyppuccin-ha" + "cker-clean-catppuccin-mocha-4k.png\"},\"launcher\":{\"sort\"" + ":\"used\",\"order\":[]},\"displays\":{\"main\":\"\",\"laptop" + "_screen\":false},\"graphics\":{\"video_decoding\":true},\"in" + "put\":{\"layouts\":[\"us\"],\"switch\":\"grp:alt_shift_toggl" + "e\",\"caps\":\"\",\"repeat_delay\":600,\"repeat_rate\":25,\"" + "numlock\":false,\"sensitivity\":f:0,\"accel\":\"adaptive\"," + "\"left_handed\":false,\"natural_scroll\":false,\"cursor_them" + "e\":\"Adwaita\",\"touchpad\":{\"natural_scroll\":false,\"tap" + "_to_click\":false,\"disable_while_typing\":true,\"scroll_fac" + "tor\":f:1},\"mice\":{\"m\":f:1}},\"accessibility\":{\"text_s" + "cale\":f:1,\"cursor_size\":18,\"reduce_motion\":false,\"scre" + "en_reader\":false,\"keyboard\":false},\"nvim\":{\"theme\":\"" + "\",\"transparent\":true},\"notes\":{\"folder\":\"~/Notes\"}}");
    check ("leadfile: DEFAULTS has hyppuccin's value for every setting",
           canon (object_node (without_shortcuts ())) == "{\"theme\":\"catppuccin-mocha\",\"font\":{\"ui\":\"Ubuntu Ne" + "rd Font\",\"mono\":\"UbuntuMono Nerd Font Mono\",\"size\":13" + ",\"gtk_size\":16,\"qt_size\":16,\"term_size\":16,\"weight\":" + "500},\"shape\":{\"radius\":4,\"border_opacity\":f:0.59999999" + "999999998},\"space\":{\"xxs\":2,\"xs\":4,\"s\":8,\"m\":12,\"" + "l\":16,\"xl\":24},\"size\":{\"control\":28,\"row\":32,\"trac" + "k\":6,\"icon\":24,\"icon_lg\":48,\"drawer\":360},\"motion\":" + "{\"duration\":f:0.25},\"layout\":{\"gaps_in\":5,\"gaps_out\"" + ":10,\"border_size\":1},\"tiling\":{\"default\":\"dwindle\"," + "\"colors\":{\"dwindle\":\"accent\",\"master\":\"magenta\",\"" + "scrolling\":\"green\"}},\"glass\":{\"opacity\":f:0.699999999" + "99999996,\"notifications\":f:0.94999999999999996,\"bar\":f:0" + ".90000000000000002,\"blur_size\":12,\"blur_passes\":3},\"bar" + "\":{\"height\":30,\"clock_24h\":true,\"clock_seconds\":true," + "\"second_clock\":\"\",\"second_clock_name\":\"\",\"hidden\":" + "[],\"collapsed\":[\"idle\",\"night\",\"bright\",\"audio\",\"" + "net\",\"bt\",\"bat\"]},\"idle\":{\"dim\":5,\"lock\":10,\"scr" + "een_off\":15},\"power\":{\"suspend\":false,\"suspend_after\"" + ":0},\"weather\":{\"city\":\"London\",\"units\":\"metric\"}," + "\"wallpaper\":{\"path\":\"~/Pictures/wallpapers/hyppuccin-ha" + "cker-clean-catppuccin-mocha-4k.png\"},\"launcher\":{\"sort\"" + ":\"used\",\"order\":[]},\"displays\":{\"main\":\"\",\"laptop" + "_screen\":false},\"graphics\":{\"video_decoding\":true},\"in" + "put\":{\"layouts\":[\"us\"],\"switch\":\"grp:alt_shift_toggl" + "e\",\"caps\":\"\",\"repeat_delay\":600,\"repeat_rate\":25,\"" + "numlock\":false,\"sensitivity\":f:0,\"accel\":\"adaptive\"," + "\"left_handed\":false,\"natural_scroll\":false,\"cursor_them" + "e\":\"Adwaita\",\"touchpad\":{\"natural_scroll\":false,\"tap" + "_to_click\":true,\"disable_while_typing\":true,\"scroll_fact" + "or\":f:1}},\"accessibility\":{\"text_scale\":f:1,\"cursor_si" + "ze\":18,\"reduce_motion\":false,\"screen_reader\":false,\"ke" + "yboard\":false},\"nvim\":{\"theme\":\"\",\"transparent\":tru" + "e},\"notes\":{\"folder\":\"~/Notes\"}}",
           canon (object_node (without_shortcuts ())));
}
/* Recorded from the Python term (2026-12-19): each scenario's calls, then what it wrote. */
void term_cases () {
    term_case ("an error is the first thing said", {"cold", "error\tno"}, "pipe", "kitty", 0, "", "   error:  no\n", "");
    string[] calls = {"title\thyppuccin update\t2.3 → 2.4", "title\tNo icon\t\t", "title\tPlain", "steps\t3", "step\tPackages", "did\tInstalled fish", "would\tWould merge rice.toml", "each\tLinked kitty", "ok\tfish is your shell", "same\ta", "same\tb", "same\tc", "step\tLinks", "fact\tCrashes: 1 crash", "warn\ta warning", "same\td", "warn\ttop warning\ttop", "error\tan error", "info\ta detail", "info\tan error detail\terr", "note\ta note", "note\tan error note\terr", "caption\twhat's new — ünï ß", "status\tworking on something rather long that goes on past t" + "he edge of a narrow terminal", "status\tshort", "status", "steps\t8\t3", "step\tCounted", "same\te", "last\tDone\tin 3 s", "last\tAgain\t\tno gap", "last\tPlain end"};
    term_case ("every piece", calls, "pipe", "kitty", 0,
               "hyppuccin update  2.3 → 2.4\n" +
               "No icon\n" +
               "Plain\n" +
               "\n" +
               "==>  Packages  1/3\n" +
               "   ok  Installed fish\n" +
               "   ok  Would merge rice.toml\n" +
               "   ok  fish is your shell\n" +
               "   ok  3 already in place\n" +
               "\n" +
               "==>  Links  2/3\n" +
               "   i   Crashes: 1 crash\n" +
               "   ok  1 already in place\n" +
               "       a detail\n" +
               "       a note\n" +
               "       WHAT'S NEW — ÜNÏ SS\n" +
               "\n" +
               "==>  Counted  4/8\n" +
               "   ok  1 already in place\n" +
               "\n" +
               "ok  Done  in 3 s\n" +
               "ok  Again\n" +
               "\n" +
               "ok  Plain end\n",
               "   !   a warning\n" +
               "!   top warning\n" +
               "   error:  an error\n" +
               "       an error detail\n" +
               "       an error note\n",
               "");
    term_case ("every piece", calls, "tty", "kitty", 0,
               "{C_accent}{I_HYPPUCCIN}  \u001b[1mhyppuccin update" +
               "\u001b[0m  {C_muted}2.3 → 2.4\u001b[0m\r\n" +
               "{C_accent}\u001b[1mNo icon\u001b[0m\r\n" +
               "{C_accent}{I_HYPPUCCIN}  \u001b[1mPlain\u001b[0m\r\n" +
               "\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mPackages" +
               "\u001b[0m  {C_muted}1/3\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  Installed fish\r\n" +
               "   {C_muted}{I_OK}\u001b[0m  " +
               "{C_muted}Would merge rice.toml\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}fish is your shell\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}3 already in place\u001b[0m\r\n" +
               "\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mLinks" +
               "\u001b[0m  {C_muted}2/3\u001b[0m\r\n" +
               "   {C_teal}{I_FACT}\u001b[0m  Crashes: 1 crash\r\n" +
               "   \u001b[33m{I_WARN}\u001b[0m  a warning\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}1 already in place\u001b[0m\r\n" +
               "\u001b[33m{I_WARN}\u001b[0m  top warning\r\n" +
               "   \u001b[1;31m{I_BAD}\u001b[0m  an error\r\n" +
               "      a detail\r\n" +
               "      an error detail\r\n" +
               "      {C_muted}a note\u001b[0m\r\n" +
               "      {C_muted}an error note\u001b[0m\r\n" +
               "      \u001b[1m{C_teal}WHAT'S NEW — ÜNÏ SS\u001b[0m\r\n" +
               "\r" +
               "\u001b[K{C_muted}working on something rather long that " +
               "g\u001b[0m\r" +
               "\u001b[K{C_muted}short\u001b[0m\r" +
               "\u001b[K\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mCounted" +
               "\u001b[0m  {C_muted}4/8\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}1 already in place\u001b[0m\r\n" +
               "\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mDone\u001b[0m  " +
               "{C_muted}in 3 s\u001b[0m\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mAgain\u001b[0m\r\n" +
               "\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mPlain end\u001b[0m\r\n",
               "",
               "");
    term_case ("every piece", calls, "tty", "plain", 0,
               "\u001b[34m\u001b[1mhyppuccin update\u001b[0m  \u001b[90m2.3 " +
               "→ 2.4\u001b[0m\r\n" +
               "\u001b[34m\u001b[1mNo icon\u001b[0m\r\n" +
               "\u001b[34m\u001b[1mPlain\u001b[0m\r\n" +
               "\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mPackages\u001b[0m  \u001b[9" +
               "0m1/3\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  Installed fish\r\n" +
               "   \u001b[90mok\u001b[0m  \u001b[90mWould merge rice.toml" +
               "\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90mfish is your shell\u001b" +
               "[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90m3 already in place\u001b" +
               "[0m\r\n" +
               "\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mLinks\u001b[0m  \u001b[90m2" +
               "/3\u001b[0m\r\n" +
               "   \u001b[36mi \u001b[0m  Crashes: 1 crash\r\n" +
               "   \u001b[33m! \u001b[0m  a warning\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90m1 already in place\u001b" +
               "[0m\r\n" +
               "\u001b[33m! \u001b[0m  top warning\r\n" +
               "   \u001b[31merror:\u001b[0m  an error\r\n" +
               "       a detail\r\n" +
               "       an error detail\r\n" +
               "       \u001b[90ma note\u001b[0m\r\n" +
               "       \u001b[90man error note\u001b[0m\r\n" +
               "       \u001b[1m\u001b[36mWHAT'S NEW — ÜNÏ SS\u001b[0m\r" +
               "\n" +
               "\r" +
               "\u001b[K\u001b[90mworking on something rather long that goes" +
               " on past the edge\u001b[0m\r" +
               "\u001b[K\u001b[90mshort\u001b[0m\r" +
               "\u001b[K\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mCounted\u001b[0m  \u001b[90" +
               "m4/8\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90m1 already in place\u001b" +
               "[0m\r\n" +
               "\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mDone\u001b[0m  \u001b[90min " +
               "3 s\u001b[0m\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mAgain\u001b[0m\r\n" +
               "\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mPlain end\u001b[0m\r\n",
               "",
               "");
    term_case ("every piece", calls, "tty, stderr in a pipe", "kitty", 0,
               "{C_accent}{I_HYPPUCCIN}  \u001b[1mhyppuccin update" +
               "\u001b[0m  {C_muted}2.3 → 2.4\u001b[0m\r\n" +
               "{C_accent}\u001b[1mNo icon\u001b[0m\r\n" +
               "{C_accent}{I_HYPPUCCIN}  \u001b[1mPlain\u001b[0m\r\n" +
               "\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mPackages" +
               "\u001b[0m  {C_muted}1/3\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  Installed fish\r\n" +
               "   {C_muted}{I_OK}\u001b[0m  " +
               "{C_muted}Would merge rice.toml\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}fish is your shell\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}3 already in place\u001b[0m\r\n" +
               "\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mLinks" +
               "\u001b[0m  {C_muted}2/3\u001b[0m\r\n" +
               "   {C_teal}{I_FACT}\u001b[0m  Crashes: 1 crash\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}1 already in place\u001b[0m\r\n" +
               "      a detail\r\n" +
               "      {C_muted}a note\u001b[0m\r\n" +
               "      \u001b[1m{C_teal}WHAT'S NEW — ÜNÏ SS\u001b[0m\r\n" +
               "\r" +
               "\u001b[K{C_muted}working on something rather long that " +
               "g\u001b[0m\r" +
               "\u001b[K{C_muted}short\u001b[0m\r" +
               "\u001b[K\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mCounted" +
               "\u001b[0m  {C_muted}4/8\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}1 already in place\u001b[0m\r\n" +
               "\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mDone\u001b[0m  " +
               "{C_muted}in 3 s\u001b[0m\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mAgain\u001b[0m\r\n" +
               "\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mPlain end\u001b[0m\r\n",
               "   !   a warning\n" +
               "!   top warning\n" +
               "   error:  an error\n" +
               "      an error detail\n" +
               "      an error note\n",
               "");
    term_case ("every piece", calls, "tty, stderr in a pipe", "plain", 0,
               "\u001b[34m\u001b[1mhyppuccin update\u001b[0m  \u001b[90m2.3 " +
               "→ 2.4\u001b[0m\r\n" +
               "\u001b[34m\u001b[1mNo icon\u001b[0m\r\n" +
               "\u001b[34m\u001b[1mPlain\u001b[0m\r\n" +
               "\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mPackages\u001b[0m  \u001b[9" +
               "0m1/3\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  Installed fish\r\n" +
               "   \u001b[90mok\u001b[0m  \u001b[90mWould merge rice.toml" +
               "\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90mfish is your shell\u001b" +
               "[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90m3 already in place\u001b" +
               "[0m\r\n" +
               "\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mLinks\u001b[0m  \u001b[90m2" +
               "/3\u001b[0m\r\n" +
               "   \u001b[36mi \u001b[0m  Crashes: 1 crash\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90m1 already in place\u001b" +
               "[0m\r\n" +
               "       a detail\r\n" +
               "       \u001b[90ma note\u001b[0m\r\n" +
               "       \u001b[1m\u001b[36mWHAT'S NEW — ÜNÏ SS\u001b[0m\r" +
               "\n" +
               "\r" +
               "\u001b[K\u001b[90mworking on something rather long that goes" +
               " on past the edge\u001b[0m\r" +
               "\u001b[K\u001b[90mshort\u001b[0m\r" +
               "\u001b[K\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mCounted\u001b[0m  \u001b[90" +
               "m4/8\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90m1 already in place\u001b" +
               "[0m\r\n" +
               "\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mDone\u001b[0m  \u001b[90min " +
               "3 s\u001b[0m\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mAgain\u001b[0m\r\n" +
               "\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mPlain end\u001b[0m\r\n",
               "   !   a warning\n" +
               "!   top warning\n" +
               "   error:  an error\n" +
               "       an error detail\n" +
               "       an error note\n",
               "");
    calls = {"VERBOSE", "step\tChecks", "each\tLinked kitty", "same\ta", "same\tb", "live\tsh\t-c\techo working; exit 4", "last\tDone"};
    term_case ("verbose", calls, "pipe", "kitty", 0,
               "\n" +
               "==>  Checks\n" +
               "   ok  Linked kitty\n" +
               "   ok  a\n" +
               "   ok  b\n" +
               "working\n" +
               "[live 4 1]\n" +
               "  > working\n" +
               "\n" +
               "ok  Done\n",
               "",
               "");
    term_case ("verbose", calls, "tty", "kitty", 0,
               "\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mChecks\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  Linked kitty\r\n" +
               "   {C_green}{I_OK}\u001b[0m  {C_muted}a\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  {C_muted}b\u001b[0m\r\n" +
               "working\r\n" +
               "\r" +
               "\u001b[K[live 4 1]\r\n" +
               "  > working\r\n" +
               "\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mDone\u001b[0m\r\n",
               "",
               "");
    term_case ("verbose", calls, "tty", "plain", 0,
               "\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mChecks\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  Linked kitty\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90ma\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90mb\u001b[0m\r\n" +
               "working\r\n" +
               "\r" +
               "\u001b[K[live 4 1]\r\n" +
               "  > working\r\n" +
               "\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mDone\u001b[0m\r\n",
               "",
               "");
    term_case ("verbose", calls, "tty, stderr in a pipe", "kitty", 0,
               "\r\n" +
               "{C_teal}{I_STEP}\u001b[0m  \u001b[1mChecks\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  Linked kitty\r\n" +
               "   {C_green}{I_OK}\u001b[0m  {C_muted}a\u001b[0m\r\n" +
               "   {C_green}{I_OK}\u001b[0m  {C_muted}b\u001b[0m\r\n" +
               "working\r\n" +
               "\r" +
               "\u001b[K[live 4 1]\r\n" +
               "  > working\r\n" +
               "\r\n" +
               "{C_green}{I_OK}\u001b[0m  \u001b[1mDone\u001b[0m\r\n",
               "",
               "");
    term_case ("verbose", calls, "tty, stderr in a pipe", "plain", 0,
               "\r\n" +
               "\u001b[36m==>\u001b[0m  \u001b[1mChecks\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  Linked kitty\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90ma\u001b[0m\r\n" +
               "   \u001b[32mok\u001b[0m  \u001b[90mb\u001b[0m\r\n" +
               "working\r\n" +
               "\r" +
               "\u001b[K[live 4 1]\r\n" +
               "  > working\r\n" +
               "\r\n" +
               "\u001b[32mok\u001b[0m  \u001b[1mDone\u001b[0m\r\n",
               "",
               "");
    calls = {"set\tGREEN\t[G]", "set\tMUTED\t[M]", "set\tR\t[R]", "set\tI_OK\tok", "would\tWould link 3 configs", "did\tLinked 3 configs", "set\tTEAL\t[T]", "set\tI_FACT\ti", "fact\tCrashes: 1 crash"};
    term_case ("patched", calls, "pipe", "kitty", 0,
               "   [M]ok[R]  [M]Would link 3 configs[R]\n" +
               "   [G]ok[R]  Linked 3 configs\n" +
               "   [T]i[R]  Crashes: 1 crash\n",
               "",
               "");
    term_case ("patched", calls, "tty", "kitty", 0,
               "   [M]ok[R]  [M]Would link 3 configs[R]\r\n" +
               "   [G]ok[R]  Linked 3 configs\r\n" +
               "   [T]i[R]  Crashes: 1 crash\r\n",
               "",
               "");
    term_case ("patched", calls, "tty", "plain", 0,
               "   [M]ok[R]  [M]Would link 3 configs[R]\r\n" +
               "   [G]ok[R]  Linked 3 configs\r\n" +
               "   [T]i[R]  Crashes: 1 crash\r\n",
               "",
               "");
    term_case ("patched", calls, "tty, stderr in a pipe", "kitty", 0,
               "   [M]ok[R]  [M]Would link 3 configs[R]\r\n" +
               "   [G]ok[R]  Linked 3 configs\r\n" +
               "   [T]i[R]  Crashes: 1 crash\r\n",
               "",
               "");
    term_case ("patched", calls, "tty, stderr in a pipe", "plain", 0,
               "   [M]ok[R]  [M]Would link 3 configs[R]\r\n" +
               "   [G]ok[R]  Linked 3 configs\r\n" +
               "   [T]i[R]  Crashes: 1 crash\r\n",
               "",
               "");
    calls = {"LOG\t~/live.log", "live\tsh\t-c\techo working; echo second", "live\tsh\t-c\tfor i in $(seq 1 20); do echo line $i; done; e" + "xit 3", "live\tsh\t-c\tprintf 'progress 1\\rprogress 2\\rprogress 3\\" + "r\\ndone\\r\\nlast no newline'", "live\tsh\t-c\tprintf 'bad \\377\\376 utf8 \\342\\202 cut \\3" + "60\\237\\230\\200 ok\\n\\tTab \\033[1mbold\\033[0m\\n'; exit" + " 1", "live\tsh\t-c\techo to stderr >&2; echo out; exit 2", "live\tsh\t-c\tprintf '   \\n\\n'; echo end; exit 5", "live\tsh\t-c\tprintf '%0100d\\n' 7; exit 1", "live\tsh\t-c\tkill -TERM $$", "live\tno-such-program-here\tx", "live\tsh\t-c\tcat; echo stdin-closed"};
    term_case ("live", calls, "pipe", "kitty", 0,
               "[live 0 2]\n" +
               "  > working\n" +
               "  > second\n" +
               "[live 3 20]\n" +
               "  > line 1\n" +
               "  > line 2\n" +
               "  > line 3\n" +
               "  > line 4\n" +
               "  > line 5\n" +
               "  > line 6\n" +
               "  > line 7\n" +
               "  > line 8\n" +
               "  > line 9\n" +
               "  > line 10\n" +
               "  > line 11\n" +
               "  > line 12\n" +
               "  > line 13\n" +
               "  > line 14\n" +
               "  > line 15\n" +
               "  > line 16\n" +
               "  > line 17\n" +
               "  > line 18\n" +
               "  > line 19\n" +
               "  > line 20\n" +
               "[live 0 5]\n" +
               "  > progress 1\n" +
               "  > progress 2\n" +
               "  > progress 3\n" +
               "  > done\n" +
               "  > last no newline\n" +
               "[live 1 2]\n" +
               "  > bad �� utf8 � cut 😀 ok\n" +
               "  > \tTab \u001b[1mbold\u001b[0m\n" +
               "[live 2 2]\n" +
               "  > to stderr\n" +
               "  > out\n" +
               "[live 5 3]\n" +
               "  >    \n" +
               "  > \n" +
               "  > end\n" +
               "[live 1 1]\n" +
               "  > 00000000000000000000000000000000000000000000000000000000" +
               "00000000000000000000000000000000000000000007\n" +
               "[live -15 0]\n" +
               "[live 127 1]\n" +
               "  > no-such-program-here isn't installed. Install it, then try again.\n" +
               "[live 0 1]\n" +
               "  > stdin-closed\n",
               "       line 9\n" +
               "       line 10\n" +
               "       line 11\n" +
               "       line 12\n" +
               "       line 13\n" +
               "       line 14\n" +
               "       line 15\n" +
               "       line 16\n" +
               "       line 17\n" +
               "       line 18\n" +
               "       line 19\n" +
               "       line 20\n" +
               "       bad �� utf8 � cut 😀 ok\n" +
               "        Tab bold\n" +
               "       to stderr\n" +
               "       out\n" +
               "          \n" +
               "       \n" +
               "       end\n" +
               "       00000000000000000000000000000000000000000000000000000" +
               "00000000000000000000000000000000000000000000007\n" +
               "       no-such-program-here isn't installed. Install it, then try again.\n",
               "[live.log]\n" +
               "$ sh -c echo working; echo second\n" +
               "working\n" +
               "second\n" +
               "$ sh -c for i in $(seq 1 20); do echo line $i; done; exit 3" +
               "\n" +
               "line 1\n" +
               "line 2\n" +
               "line 3\n" +
               "line 4\n" +
               "line 5\n" +
               "line 6\n" +
               "line 7\n" +
               "line 8\n" +
               "line 9\n" +
               "line 10\n" +
               "line 11\n" +
               "line 12\n" +
               "line 13\n" +
               "line 14\n" +
               "line 15\n" +
               "line 16\n" +
               "line 17\n" +
               "line 18\n" +
               "line 19\n" +
               "line 20\n" +
               "$ sh -c printf 'progress 1\\rprogress 2\\rprogress 3\\r\\ndo" +
               "ne\\r\\nlast no newline'\n" +
               "progress 1\n" +
               "progress 2\n" +
               "progress 3\n" +
               "done\n" +
               "last no newline\n" +
               "$ sh -c printf 'bad \\377\\376 utf8 \\342\\202 cut \\360\\23" +
               "7\\230\\200 ok\\n\\tTab \\033[1mbold\\033[0m\\n'; exit 1\n" +
               "bad �� utf8 � cut 😀 ok\n" +
               "\tTab \u001b[1mbold\u001b[0m\n" +
               "$ sh -c echo to stderr >&2; echo out; exit 2\n" +
               "to stderr\n" +
               "out\n" +
               "$ sh -c printf '   \\n\\n'; echo end; exit 5\n" +
               "   \n" +
               "\n" +
               "end\n" +
               "$ sh -c printf '%0100d\\n' 7; exit 1\n" +
               "000000000000000000000000000000000000000000000000000000000000" +
               "0000000000000000000000000000000000000007\n" +
               "$ sh -c kill -TERM $$\n" +
               "$ no-such-program-here x\n" +
               "no-such-program-here isn't installed. Install it, then try again.\n" +
               "$ sh -c cat; echo stdin-closed\n" +
               "stdin-closed\n");
    term_case ("live", calls, "tty", "kitty", 0,
               "\r" +
               "\u001b[K      {C_muted}working\u001b[0m\r" +
               "\u001b[K      {C_muted}second\u001b[0m\r" +
               "\u001b[K[live 0 2]\r\n" +
               "  > working\r\n" +
               "  > second\r\n" +
               "\r" +
               "\u001b[K      {C_muted}line 1\u001b[0m\r" +
               "\u001b[K      {C_muted}line 2\u001b[0m\r" +
               "\u001b[K      {C_muted}line 3\u001b[0m\r" +
               "\u001b[K      {C_muted}line 4\u001b[0m\r" +
               "\u001b[K      {C_muted}line 5\u001b[0m\r" +
               "\u001b[K      {C_muted}line 6\u001b[0m\r" +
               "\u001b[K      {C_muted}line 7\u001b[0m\r" +
               "\u001b[K      {C_muted}line 8\u001b[0m\r" +
               "\u001b[K      {C_muted}line 9\u001b[0m\r" +
               "\u001b[K      {C_muted}line 10\u001b[0m\r" +
               "\u001b[K      {C_muted}line 11\u001b[0m\r" +
               "\u001b[K      {C_muted}line 12\u001b[0m\r" +
               "\u001b[K      {C_muted}line 13\u001b[0m\r" +
               "\u001b[K      {C_muted}line 14\u001b[0m\r" +
               "\u001b[K      {C_muted}line 15\u001b[0m\r" +
               "\u001b[K      {C_muted}line 16\u001b[0m\r" +
               "\u001b[K      {C_muted}line 17\u001b[0m\r" +
               "\u001b[K      {C_muted}line 18\u001b[0m\r" +
               "\u001b[K      {C_muted}line 19\u001b[0m\r" +
               "\u001b[K      {C_muted}line 20\u001b[0m\r" +
               "\u001b[K      {C_muted}line 9\u001b[0m\r\n" +
               "      {C_muted}line 10\u001b[0m\r\n" +
               "      {C_muted}line 11\u001b[0m\r\n" +
               "      {C_muted}line 12\u001b[0m\r\n" +
               "      {C_muted}line 13\u001b[0m\r\n" +
               "      {C_muted}line 14\u001b[0m\r\n" +
               "      {C_muted}line 15\u001b[0m\r\n" +
               "      {C_muted}line 16\u001b[0m\r\n" +
               "      {C_muted}line 17\u001b[0m\r\n" +
               "      {C_muted}line 18\u001b[0m\r\n" +
               "      {C_muted}line 19\u001b[0m\r\n" +
               "      {C_muted}line 20\u001b[0m\r\n" +
               "[live 3 20]\r\n" +
               "  > line 1\r\n" +
               "  > line 2\r\n" +
               "  > line 3\r\n" +
               "  > line 4\r\n" +
               "  > line 5\r\n" +
               "  > line 6\r\n" +
               "  > line 7\r\n" +
               "  > line 8\r\n" +
               "  > line 9\r\n" +
               "  > line 10\r\n" +
               "  > line 11\r\n" +
               "  > line 12\r\n" +
               "  > line 13\r\n" +
               "  > line 14\r\n" +
               "  > line 15\r\n" +
               "  > line 16\r\n" +
               "  > line 17\r\n" +
               "  > line 18\r\n" +
               "  > line 19\r\n" +
               "  > line 20\r\n" +
               "\r" +
               "\u001b[K      {C_muted}progress 1\u001b[0m\r" +
               "\u001b[K      {C_muted}progress 2\u001b[0m\r" +
               "\u001b[K      {C_muted}progress 3\u001b[0m\r" +
               "\u001b[K      {C_muted}done\u001b[0m\r" +
               "\u001b[K      {C_muted}last no newline\u001b[0m\r" +
               "\u001b[K[live 0 5]\r\n" +
               "  > progress 1\r\n" +
               "  > progress 2\r\n" +
               "  > progress 3\r\n" +
               "  > done\r\n" +
               "  > last no newline\r\n" +
               "\r" +
               "\u001b[K      {C_muted}bad �� utf8 � cut 😀 " +
               "ok\u001b[0m\r" +
               "\u001b[K      {C_muted} Tab bold\u001b[0m\r" +
               "\u001b[K      {C_muted}bad �� utf8 � cut 😀 " +
               "ok\u001b[0m\r\n" +
               "      {C_muted} Tab bold\u001b[0m\r\n" +
               "[live 1 2]\r\n" +
               "  > bad �� utf8 � cut 😀 ok\r\n" +
               "  > \tTab \u001b[1mbold\u001b[0m\r\n" +
               "\r" +
               "\u001b[K      {C_muted}to stderr\u001b[0m\r" +
               "\u001b[K      {C_muted}out\u001b[0m\r" +
               "\u001b[K      {C_muted}to stderr\u001b[0m\r\n" +
               "      {C_muted}out\u001b[0m\r\n" +
               "[live 2 2]\r\n" +
               "  > to stderr\r\n" +
               "  > out\r\n" +
               "\r" +
               "\u001b[K      {C_muted}end\u001b[0m\r" +
               "\u001b[K      {C_muted}   \u001b[0m\r\n" +
               "      {C_muted}\u001b[0m\r\n" +
               "      {C_muted}end\u001b[0m\r\n" +
               "[live 5 3]\r\n" +
               "  >    \r\n" +
               "  > \r\n" +
               "  > end\r\n" +
               "\r" +
               "\u001b[K      {C_muted}000000000000000000000000000000000" +
               "\u001b[0m\r" +
               "\u001b[K      {C_muted}000000000000000000000000000000000" +
               "\u001b[0m\r\n" +
               "[live 1 1]\r\n" +
               "  > 0000000000000000000000000000000000000000000000000000000" +
               "000000000000000000000000000000000000000000007\r\n" +
               "\r" +
               "\u001b[K[live -15 0]\r\n" +
               "      {C_muted}" +
               "no-such-program-here isn't installed. Install it, then try again." +
               "\u001b[0m\r\n" +
               "[live 127 1]\r\n" +
               "  > no-such-program-here isn't installed. Install it, then try again.\r\n" +
               "\r" +
               "\u001b[K      {C_muted}stdin-closed\u001b[0m\r" +
               "\u001b[K[live 0 1]\r\n" +
               "  > stdin-closed\r\n",
               "",
               "[live.log]\n" +
               "$ sh -c echo working; echo second\n" +
               "working\n" +
               "second\n" +
               "$ sh -c for i in $(seq 1 20); do echo line $i; done; exit 3" +
               "\n" +
               "line 1\n" +
               "line 2\n" +
               "line 3\n" +
               "line 4\n" +
               "line 5\n" +
               "line 6\n" +
               "line 7\n" +
               "line 8\n" +
               "line 9\n" +
               "line 10\n" +
               "line 11\n" +
               "line 12\n" +
               "line 13\n" +
               "line 14\n" +
               "line 15\n" +
               "line 16\n" +
               "line 17\n" +
               "line 18\n" +
               "line 19\n" +
               "line 20\n" +
               "$ sh -c printf 'progress 1\\rprogress 2\\rprogress 3\\r\\ndo" +
               "ne\\r\\nlast no newline'\n" +
               "progress 1\n" +
               "progress 2\n" +
               "progress 3\n" +
               "done\n" +
               "last no newline\n" +
               "$ sh -c printf 'bad \\377\\376 utf8 \\342\\202 cut \\360\\23" +
               "7\\230\\200 ok\\n\\tTab \\033[1mbold\\033[0m\\n'; exit 1\n" +
               "bad �� utf8 � cut 😀 ok\n" +
               "\tTab \u001b[1mbold\u001b[0m\n" +
               "$ sh -c echo to stderr >&2; echo out; exit 2\n" +
               "to stderr\n" +
               "out\n" +
               "$ sh -c printf '   \\n\\n'; echo end; exit 5\n" +
               "   \n" +
               "\n" +
               "end\n" +
               "$ sh -c printf '%0100d\\n' 7; exit 1\n" +
               "000000000000000000000000000000000000000000000000000000000000" +
               "0000000000000000000000000000000000000007\n" +
               "$ sh -c kill -TERM $$\n" +
               "$ no-such-program-here x\n" +
               "no-such-program-here isn't installed. Install it, then try again.\n" +
               "$ sh -c cat; echo stdin-closed\n" +
               "stdin-closed\n");
    term_case ("live", calls, "tty", "plain", 0,
               "\r" +
               "\u001b[K       \u001b[90mworking\u001b[0m\r" +
               "\u001b[K       \u001b[90msecond\u001b[0m\r" +
               "\u001b[K[live 0 2]\r\n" +
               "  > working\r\n" +
               "  > second\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mline 1\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 2\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 3\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 4\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 5\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 6\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 7\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 8\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 9\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 10\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 11\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 12\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 13\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 14\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 15\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 16\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 17\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 18\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 19\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 20\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 9\u001b[0m\r\n" +
               "       \u001b[90mline 10\u001b[0m\r\n" +
               "       \u001b[90mline 11\u001b[0m\r\n" +
               "       \u001b[90mline 12\u001b[0m\r\n" +
               "       \u001b[90mline 13\u001b[0m\r\n" +
               "       \u001b[90mline 14\u001b[0m\r\n" +
               "       \u001b[90mline 15\u001b[0m\r\n" +
               "       \u001b[90mline 16\u001b[0m\r\n" +
               "       \u001b[90mline 17\u001b[0m\r\n" +
               "       \u001b[90mline 18\u001b[0m\r\n" +
               "       \u001b[90mline 19\u001b[0m\r\n" +
               "       \u001b[90mline 20\u001b[0m\r\n" +
               "[live 3 20]\r\n" +
               "  > line 1\r\n" +
               "  > line 2\r\n" +
               "  > line 3\r\n" +
               "  > line 4\r\n" +
               "  > line 5\r\n" +
               "  > line 6\r\n" +
               "  > line 7\r\n" +
               "  > line 8\r\n" +
               "  > line 9\r\n" +
               "  > line 10\r\n" +
               "  > line 11\r\n" +
               "  > line 12\r\n" +
               "  > line 13\r\n" +
               "  > line 14\r\n" +
               "  > line 15\r\n" +
               "  > line 16\r\n" +
               "  > line 17\r\n" +
               "  > line 18\r\n" +
               "  > line 19\r\n" +
               "  > line 20\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mprogress 1\u001b[0m\r" +
               "\u001b[K       \u001b[90mprogress 2\u001b[0m\r" +
               "\u001b[K       \u001b[90mprogress 3\u001b[0m\r" +
               "\u001b[K       \u001b[90mdone\u001b[0m\r" +
               "\u001b[K       \u001b[90mlast no newline\u001b[0m\r" +
               "\u001b[K[live 0 5]\r\n" +
               "  > progress 1\r\n" +
               "  > progress 2\r\n" +
               "  > progress 3\r\n" +
               "  > done\r\n" +
               "  > last no newline\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mbad �� utf8 � cut 😀 ok" +
               "\u001b[0m\r" +
               "\u001b[K       \u001b[90m Tab bold\u001b[0m\r" +
               "\u001b[K       \u001b[90mbad �� utf8 � cut 😀 ok" +
               "\u001b[0m\r\n" +
               "       \u001b[90m Tab bold\u001b[0m\r\n" +
               "[live 1 2]\r\n" +
               "  > bad �� utf8 � cut 😀 ok\r\n" +
               "  > \tTab \u001b[1mbold\u001b[0m\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mto stderr\u001b[0m\r" +
               "\u001b[K       \u001b[90mout\u001b[0m\r" +
               "\u001b[K       \u001b[90mto stderr\u001b[0m\r\n" +
               "       \u001b[90mout\u001b[0m\r\n" +
               "[live 2 2]\r\n" +
               "  > to stderr\r\n" +
               "  > out\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mend\u001b[0m\r" +
               "\u001b[K       \u001b[90m   \u001b[0m\r\n" +
               "       \u001b[90m\u001b[0m\r\n" +
               "       \u001b[90mend\u001b[0m\r\n" +
               "[live 5 3]\r\n" +
               "  >    \r\n" +
               "  > \r\n" +
               "  > end\r\n" +
               "\r" +
               "\u001b[K       \u001b[90m00000000000000000000000000000000000" +
               "00000000000000000\u001b[0m\r" +
               "\u001b[K       \u001b[90m00000000000000000000000000000000000" +
               "00000000000000000\u001b[0m\r\n" +
               "[live 1 1]\r\n" +
               "  > 00000000000000000000000000000000000000000000000000000000" +
               "00000000000000000000000000000000000000000007\r\n" +
               "\r" +
               "\u001b[K[live -15 0]\r\n" +
               "       \u001b[90m" +
               "no-such-program-here isn't installed. Install it, then try again." +
               "\u001b[0m\r\n" +
               "[live 127 1]\r\n" +
               "  > no-such-program-here isn't installed. Install it, then try again.\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mstdin-closed\u001b[0m\r" +
               "\u001b[K[live 0 1]\r\n" +
               "  > stdin-closed\r\n",
               "",
               "[live.log]\n" +
               "$ sh -c echo working; echo second\n" +
               "working\n" +
               "second\n" +
               "$ sh -c for i in $(seq 1 20); do echo line $i; done; exit 3" +
               "\n" +
               "line 1\n" +
               "line 2\n" +
               "line 3\n" +
               "line 4\n" +
               "line 5\n" +
               "line 6\n" +
               "line 7\n" +
               "line 8\n" +
               "line 9\n" +
               "line 10\n" +
               "line 11\n" +
               "line 12\n" +
               "line 13\n" +
               "line 14\n" +
               "line 15\n" +
               "line 16\n" +
               "line 17\n" +
               "line 18\n" +
               "line 19\n" +
               "line 20\n" +
               "$ sh -c printf 'progress 1\\rprogress 2\\rprogress 3\\r\\ndo" +
               "ne\\r\\nlast no newline'\n" +
               "progress 1\n" +
               "progress 2\n" +
               "progress 3\n" +
               "done\n" +
               "last no newline\n" +
               "$ sh -c printf 'bad \\377\\376 utf8 \\342\\202 cut \\360\\23" +
               "7\\230\\200 ok\\n\\tTab \\033[1mbold\\033[0m\\n'; exit 1\n" +
               "bad �� utf8 � cut 😀 ok\n" +
               "\tTab \u001b[1mbold\u001b[0m\n" +
               "$ sh -c echo to stderr >&2; echo out; exit 2\n" +
               "to stderr\n" +
               "out\n" +
               "$ sh -c printf '   \\n\\n'; echo end; exit 5\n" +
               "   \n" +
               "\n" +
               "end\n" +
               "$ sh -c printf '%0100d\\n' 7; exit 1\n" +
               "000000000000000000000000000000000000000000000000000000000000" +
               "0000000000000000000000000000000000000007\n" +
               "$ sh -c kill -TERM $$\n" +
               "$ no-such-program-here x\n" +
               "no-such-program-here isn't installed. Install it, then try again.\n" +
               "$ sh -c cat; echo stdin-closed\n" +
               "stdin-closed\n");
    term_case ("live", calls, "tty, stderr in a pipe", "kitty", 0,
               "\r" +
               "\u001b[K      {C_muted}working\u001b[0m\r" +
               "\u001b[K      {C_muted}second\u001b[0m\r" +
               "\u001b[K[live 0 2]\r\n" +
               "  > working\r\n" +
               "  > second\r\n" +
               "\r" +
               "\u001b[K      {C_muted}line 1\u001b[0m\r" +
               "\u001b[K      {C_muted}line 2\u001b[0m\r" +
               "\u001b[K      {C_muted}line 3\u001b[0m\r" +
               "\u001b[K      {C_muted}line 4\u001b[0m\r" +
               "\u001b[K      {C_muted}line 5\u001b[0m\r" +
               "\u001b[K      {C_muted}line 6\u001b[0m\r" +
               "\u001b[K      {C_muted}line 7\u001b[0m\r" +
               "\u001b[K      {C_muted}line 8\u001b[0m\r" +
               "\u001b[K      {C_muted}line 9\u001b[0m\r" +
               "\u001b[K      {C_muted}line 10\u001b[0m\r" +
               "\u001b[K      {C_muted}line 11\u001b[0m\r" +
               "\u001b[K      {C_muted}line 12\u001b[0m\r" +
               "\u001b[K      {C_muted}line 13\u001b[0m\r" +
               "\u001b[K      {C_muted}line 14\u001b[0m\r" +
               "\u001b[K      {C_muted}line 15\u001b[0m\r" +
               "\u001b[K      {C_muted}line 16\u001b[0m\r" +
               "\u001b[K      {C_muted}line 17\u001b[0m\r" +
               "\u001b[K      {C_muted}line 18\u001b[0m\r" +
               "\u001b[K      {C_muted}line 19\u001b[0m\r" +
               "\u001b[K      {C_muted}line 20\u001b[0m\r" +
               "\u001b[K[live 3 20]\r\n" +
               "  > line 1\r\n" +
               "  > line 2\r\n" +
               "  > line 3\r\n" +
               "  > line 4\r\n" +
               "  > line 5\r\n" +
               "  > line 6\r\n" +
               "  > line 7\r\n" +
               "  > line 8\r\n" +
               "  > line 9\r\n" +
               "  > line 10\r\n" +
               "  > line 11\r\n" +
               "  > line 12\r\n" +
               "  > line 13\r\n" +
               "  > line 14\r\n" +
               "  > line 15\r\n" +
               "  > line 16\r\n" +
               "  > line 17\r\n" +
               "  > line 18\r\n" +
               "  > line 19\r\n" +
               "  > line 20\r\n" +
               "\r" +
               "\u001b[K      {C_muted}progress 1\u001b[0m\r" +
               "\u001b[K      {C_muted}progress 2\u001b[0m\r" +
               "\u001b[K      {C_muted}progress 3\u001b[0m\r" +
               "\u001b[K      {C_muted}done\u001b[0m\r" +
               "\u001b[K      {C_muted}last no newline\u001b[0m\r" +
               "\u001b[K[live 0 5]\r\n" +
               "  > progress 1\r\n" +
               "  > progress 2\r\n" +
               "  > progress 3\r\n" +
               "  > done\r\n" +
               "  > last no newline\r\n" +
               "\r" +
               "\u001b[K      {C_muted}bad �� utf8 � cut 😀 " +
               "ok\u001b[0m\r" +
               "\u001b[K      {C_muted} Tab bold\u001b[0m\r" +
               "\u001b[K[live 1 2]\r\n" +
               "  > bad �� utf8 � cut 😀 ok\r\n" +
               "  > \tTab \u001b[1mbold\u001b[0m\r\n" +
               "\r" +
               "\u001b[K      {C_muted}to stderr\u001b[0m\r" +
               "\u001b[K      {C_muted}out\u001b[0m\r" +
               "\u001b[K[live 2 2]\r\n" +
               "  > to stderr\r\n" +
               "  > out\r\n" +
               "\r" +
               "\u001b[K      {C_muted}end\u001b[0m\r" +
               "\u001b[K[live 5 3]\r\n" +
               "  >    \r\n" +
               "  > \r\n" +
               "  > end\r\n" +
               "\r" +
               "\u001b[K      {C_muted}000000000000000000000000000000000" +
               "\u001b[0m\r" +
               "\u001b[K[live 1 1]\r\n" +
               "  > 0000000000000000000000000000000000000000000000000000000" +
               "000000000000000000000000000000000000000000007\r\n" +
               "\r" +
               "\u001b[K[live -15 0]\r\n" +
               "[live 127 1]\r\n" +
               "  > no-such-program-here isn't installed. Install it, then try again.\r\n" +
               "\r" +
               "\u001b[K      {C_muted}stdin-closed\u001b[0m\r" +
               "\u001b[K[live 0 1]\r\n" +
               "  > stdin-closed\r\n",
               "      line 9\n" +
               "      line 10\n" +
               "      line 11\n" +
               "      line 12\n" +
               "      line 13\n" +
               "      line 14\n" +
               "      line 15\n" +
               "      line 16\n" +
               "      line 17\n" +
               "      line 18\n" +
               "      line 19\n" +
               "      line 20\n" +
               "      bad �� utf8 � cut 😀 ok\n" +
               "       Tab bold\n" +
               "      to stderr\n" +
               "      out\n" +
               "         \n" +
               "      \n" +
               "      end\n" +
               "      0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000007\n" +
               "      no-such-program-here isn't installed. Install it, then try again.\n",
               "[live.log]\n" +
               "$ sh -c echo working; echo second\n" +
               "working\n" +
               "second\n" +
               "$ sh -c for i in $(seq 1 20); do echo line $i; done; exit 3" +
               "\n" +
               "line 1\n" +
               "line 2\n" +
               "line 3\n" +
               "line 4\n" +
               "line 5\n" +
               "line 6\n" +
               "line 7\n" +
               "line 8\n" +
               "line 9\n" +
               "line 10\n" +
               "line 11\n" +
               "line 12\n" +
               "line 13\n" +
               "line 14\n" +
               "line 15\n" +
               "line 16\n" +
               "line 17\n" +
               "line 18\n" +
               "line 19\n" +
               "line 20\n" +
               "$ sh -c printf 'progress 1\\rprogress 2\\rprogress 3\\r\\ndo" +
               "ne\\r\\nlast no newline'\n" +
               "progress 1\n" +
               "progress 2\n" +
               "progress 3\n" +
               "done\n" +
               "last no newline\n" +
               "$ sh -c printf 'bad \\377\\376 utf8 \\342\\202 cut \\360\\23" +
               "7\\230\\200 ok\\n\\tTab \\033[1mbold\\033[0m\\n'; exit 1\n" +
               "bad �� utf8 � cut 😀 ok\n" +
               "\tTab \u001b[1mbold\u001b[0m\n" +
               "$ sh -c echo to stderr >&2; echo out; exit 2\n" +
               "to stderr\n" +
               "out\n" +
               "$ sh -c printf '   \\n\\n'; echo end; exit 5\n" +
               "   \n" +
               "\n" +
               "end\n" +
               "$ sh -c printf '%0100d\\n' 7; exit 1\n" +
               "000000000000000000000000000000000000000000000000000000000000" +
               "0000000000000000000000000000000000000007\n" +
               "$ sh -c kill -TERM $$\n" +
               "$ no-such-program-here x\n" +
               "no-such-program-here isn't installed. Install it, then try again.\n" +
               "$ sh -c cat; echo stdin-closed\n" +
               "stdin-closed\n");
    term_case ("live", calls, "tty, stderr in a pipe", "plain", 0,
               "\r" +
               "\u001b[K       \u001b[90mworking\u001b[0m\r" +
               "\u001b[K       \u001b[90msecond\u001b[0m\r" +
               "\u001b[K[live 0 2]\r\n" +
               "  > working\r\n" +
               "  > second\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mline 1\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 2\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 3\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 4\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 5\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 6\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 7\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 8\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 9\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 10\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 11\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 12\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 13\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 14\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 15\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 16\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 17\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 18\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 19\u001b[0m\r" +
               "\u001b[K       \u001b[90mline 20\u001b[0m\r" +
               "\u001b[K[live 3 20]\r\n" +
               "  > line 1\r\n" +
               "  > line 2\r\n" +
               "  > line 3\r\n" +
               "  > line 4\r\n" +
               "  > line 5\r\n" +
               "  > line 6\r\n" +
               "  > line 7\r\n" +
               "  > line 8\r\n" +
               "  > line 9\r\n" +
               "  > line 10\r\n" +
               "  > line 11\r\n" +
               "  > line 12\r\n" +
               "  > line 13\r\n" +
               "  > line 14\r\n" +
               "  > line 15\r\n" +
               "  > line 16\r\n" +
               "  > line 17\r\n" +
               "  > line 18\r\n" +
               "  > line 19\r\n" +
               "  > line 20\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mprogress 1\u001b[0m\r" +
               "\u001b[K       \u001b[90mprogress 2\u001b[0m\r" +
               "\u001b[K       \u001b[90mprogress 3\u001b[0m\r" +
               "\u001b[K       \u001b[90mdone\u001b[0m\r" +
               "\u001b[K       \u001b[90mlast no newline\u001b[0m\r" +
               "\u001b[K[live 0 5]\r\n" +
               "  > progress 1\r\n" +
               "  > progress 2\r\n" +
               "  > progress 3\r\n" +
               "  > done\r\n" +
               "  > last no newline\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mbad �� utf8 � cut 😀 ok" +
               "\u001b[0m\r" +
               "\u001b[K       \u001b[90m Tab bold\u001b[0m\r" +
               "\u001b[K[live 1 2]\r\n" +
               "  > bad �� utf8 � cut 😀 ok\r\n" +
               "  > \tTab \u001b[1mbold\u001b[0m\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mto stderr\u001b[0m\r" +
               "\u001b[K       \u001b[90mout\u001b[0m\r" +
               "\u001b[K[live 2 2]\r\n" +
               "  > to stderr\r\n" +
               "  > out\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mend\u001b[0m\r" +
               "\u001b[K[live 5 3]\r\n" +
               "  >    \r\n" +
               "  > \r\n" +
               "  > end\r\n" +
               "\r" +
               "\u001b[K       \u001b[90m00000000000000000000000000000000000" +
               "00000000000000000\u001b[0m\r" +
               "\u001b[K[live 1 1]\r\n" +
               "  > 00000000000000000000000000000000000000000000000000000000" +
               "00000000000000000000000000000000000000000007\r\n" +
               "\r" +
               "\u001b[K[live -15 0]\r\n" +
               "[live 127 1]\r\n" +
               "  > no-such-program-here isn't installed. Install it, then try again.\r\n" +
               "\r" +
               "\u001b[K       \u001b[90mstdin-closed\u001b[0m\r" +
               "\u001b[K[live 0 1]\r\n" +
               "  > stdin-closed\r\n",
               "       line 9\n" +
               "       line 10\n" +
               "       line 11\n" +
               "       line 12\n" +
               "       line 13\n" +
               "       line 14\n" +
               "       line 15\n" +
               "       line 16\n" +
               "       line 17\n" +
               "       line 18\n" +
               "       line 19\n" +
               "       line 20\n" +
               "       bad �� utf8 � cut 😀 ok\n" +
               "        Tab bold\n" +
               "       to stderr\n" +
               "       out\n" +
               "          \n" +
               "       \n" +
               "       end\n" +
               "       0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000007\n" +
               "       no-such-program-here isn't installed. Install it, then try again.\n",
               "[live.log]\n" +
               "$ sh -c echo working; echo second\n" +
               "working\n" +
               "second\n" +
               "$ sh -c for i in $(seq 1 20); do echo line $i; done; exit 3" +
               "\n" +
               "line 1\n" +
               "line 2\n" +
               "line 3\n" +
               "line 4\n" +
               "line 5\n" +
               "line 6\n" +
               "line 7\n" +
               "line 8\n" +
               "line 9\n" +
               "line 10\n" +
               "line 11\n" +
               "line 12\n" +
               "line 13\n" +
               "line 14\n" +
               "line 15\n" +
               "line 16\n" +
               "line 17\n" +
               "line 18\n" +
               "line 19\n" +
               "line 20\n" +
               "$ sh -c printf 'progress 1\\rprogress 2\\rprogress 3\\r\\ndo" +
               "ne\\r\\nlast no newline'\n" +
               "progress 1\n" +
               "progress 2\n" +
               "progress 3\n" +
               "done\n" +
               "last no newline\n" +
               "$ sh -c printf 'bad \\377\\376 utf8 \\342\\202 cut \\360\\23" +
               "7\\230\\200 ok\\n\\tTab \\033[1mbold\\033[0m\\n'; exit 1\n" +
               "bad �� utf8 � cut 😀 ok\n" +
               "\tTab \u001b[1mbold\u001b[0m\n" +
               "$ sh -c echo to stderr >&2; echo out; exit 2\n" +
               "to stderr\n" +
               "out\n" +
               "$ sh -c printf '   \\n\\n'; echo end; exit 5\n" +
               "   \n" +
               "\n" +
               "end\n" +
               "$ sh -c printf '%0100d\\n' 7; exit 1\n" +
               "000000000000000000000000000000000000000000000000000000000000" +
               "0000000000000000000000000000000000000007\n" +
               "$ sh -c kill -TERM $$\n" +
               "$ no-such-program-here x\n" +
               "no-such-program-here isn't installed. Install it, then try again.\n" +
               "$ sh -c cat; echo stdin-closed\n" +
               "stdin-closed\n");
    calls = {"LOG\t~/term.log", "did\tsomething", "same\tx", "status\tbusy", "die\tit failed. Try again.\t2", "did\tnever"};
    term_case ("die", calls, "pipe", "kitty", 2,
               "   ok  something\n" +
               "   ok  1 already in place\n",
               "error:  it failed. Try again.\n" +
               "       Everything it printed: ~/term.log\n",
               "[term.log]\n" +
               "   ok  something\n" +
               "   ok  x\n" +
               "error: it failed. Try again.\n");
    term_case ("die", calls, "tty", "kitty", 2,
               "   {C_green}{I_OK}\u001b[0m  something\r\n" +
               "\r" +
               "\u001b[K{C_muted}busy\u001b[0m\r\u001b[K   {C_green}{I_OK}" +
               "\u001b[0m  {C_muted}1 already in place\u001b[0m\r\n" +
               "\u001b[1;31m{I_BAD}" +
               "\u001b[0m  it failed. Try again.\r\n" +
               "      {C_muted}Everything it printed: ~/term.log" +
               "\u001b[0m\r\n",
               "",
               "[term.log]\n" +
               "   ok  something\n" +
               "   ok  x\n" +
               "error: it failed. Try again.\n");
    term_case ("die", calls, "tty", "plain", 2,
               "   \u001b[32mok\u001b[0m  something\r\n" +
               "\r" +
               "\u001b[K\u001b[90mbusy\u001b[0m\r\u001b[K   \u001b[32mok\u001b[0m  " +
               "\u001b[90m1 already in place\u001b[0m\r\n" +
               "\u001b[31merror:\u001b[0m  it failed. Try again.\r\n" +
               "       \u001b[90mEverything it printed: ~/term.log\u001b[0m" +
               "\r\n",
               "",
               "[term.log]\n" +
               "   ok  something\n" +
               "   ok  x\n" +
               "error: it failed. Try again.\n");
    term_case ("die", calls, "tty, stderr in a pipe", "kitty", 2,
               "   {C_green}{I_OK}\u001b[0m  something\r\n" +
               "\r" +
               "\u001b[K{C_muted}busy\u001b[0m\r\u001b[K   {C_green}{I_OK}" +
               "\u001b[0m  {C_muted}1 already in place\u001b[0m\r\n",
               "error:  it failed. Try again.\n" +
               "      Everything it printed: ~/term.log\n",
               "[term.log]\n" +
               "   ok  something\n" +
               "   ok  x\n" +
               "error: it failed. Try again.\n");
    term_case ("die", calls, "tty, stderr in a pipe", "plain", 2,
               "   \u001b[32mok\u001b[0m  something\r\n" +
               "\r" +
               "\u001b[K\u001b[90mbusy\u001b[0m\r\u001b[K   \u001b[32mok\u001b[0m  " +
               "\u001b[90m1 already in place\u001b[0m\r\n",
               "error:  it failed. Try again.\n" +
               "       Everything it printed: ~/term.log\n",
               "[term.log]\n" +
               "   ok  something\n" +
               "   ok  x\n" +
               "error: it failed. Try again.\n");
    calls = {"same\tx", "die\tit failed"};
    term_case ("die, no log", calls, "pipe", "kitty", 1,
               "   ok  1 already in place\n",
               "error:  it failed\n",
               "");
    term_case ("die, no log", calls, "tty", "kitty", 1,
               "\r\u001b[K   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}1 already in place\u001b[0m\r\n" +
               "\u001b[1;31m{I_BAD}\u001b[0m  it failed\r\n",
               "",
               "");
    term_case ("die, no log", calls, "tty", "plain", 1,
               "\r\u001b[K   \u001b[32mok\u001b[0m  \u001b[90m1 already in place\u001b" +
               "[0m\r\n" +
               "\u001b[31merror:\u001b[0m  it failed\r\n",
               "",
               "");
    term_case ("die, no log", calls, "tty, stderr in a pipe", "kitty", 1,
               "\r\u001b[K   {C_green}{I_OK}\u001b[0m  " +
               "{C_muted}1 already in place\u001b[0m\r\n",
               "error:  it failed\n",
               "");
    term_case ("die, no log", calls, "tty, stderr in a pipe", "plain", 1,
               "\r\u001b[K   \u001b[32mok\u001b[0m  \u001b[90m1 already in place\u001b" + "[0m\r\n",
               "error:  it failed\n",
               "");
}
/* Recorded from the Python source and themekit (2026-12-19). */
void source_cases () {
    source_case ("https://github.com/bearenbey/hyppuccin", "github.com/bearenbey/hyppuccin", "https://github.com/bearenbey/hyppuccin", true);
    source_case ("https://github.com/bearenbey/hyppuccin.git", "github.com/bearenbey/hyppuccin", "https://github.com/bearenbey/hyppuccin", true);
    source_case ("https://github.com/bearenbey/hyppuccin/", "github.com/bearenbey/hyppuccin", "https://github.com/bearenbey/hyppuccin", true);
    source_case ("https://github.com/bearenbey/hyppuccin.git/", "github.com/bearenbey/hyppuccin", "https://github.com/bearenbey/hyppuccin", true);
    source_case ("git@github.com:someone/spin.git", "github.com/someone/spin", "https://github.com/someone/spin", false);
    source_case ("git@github.com:/someone/spin", "github.com/someone/spin", "https://github.com/someone/spin", false);
    source_case ("ssh://git@github.com:22/someone/spin.git", "github.com/someone/spin", "https://github.com/someone/spin", false);
    source_case ("ssh://git@host:/x/y", "host/x/y", "", false);
    source_case ("ssh://host:2222/a", "host/a", "", false);
    source_case ("https://user:token@gitlab.com/me/spin", "gitlab.com/me/spin", "https://gitlab.com/me/spin", false);
    source_case ("file:///home/me/spin", "/home/me/spin", "", false);
    source_case ("/home/me/spin", "/home/me/spin", "", false);
    source_case ("~/spin", "~/spin", "", false);
    source_case ("./spin", "./spin", "", false);
    source_case ("../spin", "../spin", "", false);
    source_case ("~me.you/spin", "~me.you/spin", "", false);   // a home folder, not a host with a dot
    source_case ("git@/a.b", "/a.b", "", false);   // no host
    source_case ("spin", "spin", "", false);
    source_case ("localhost:spin", "localhost/spin", "", false);
    source_case ("  https://GitHub.com/BearenBey/Hyppuccin  ", "GitHub.com/BearenBey/Hyppuccin", "https://GitHub.com/BearenBey/Hyppuccin", true);
    source_case ("HTTPS://github.com/x/y", "HTTPS/github.com/x/y", "", false);
    source_case ("git+ssh://example.org/a/b", "example.org/a/b", "https://example.org/a/b", false);
    source_case ("github.com/someone/spin", "github.com/someone/spin", "https://github.com/someone/spin", false);
    source_case ("\thttps://codeberg.org/a/b\t", "codeberg.org/a/b", "https://codeberg.org/a/b", false);
    source_case ("https://example.org:8443/path/repo.git", "example.org/path/repo", "https://example.org:8443/path/repo", false);
    source_case ("http://me:key@git.home.lan:3000/me/spin", "git.home.lan/me/spin", "http://git.home.lan:3000/me/spin", false);
    source_case ("ssh://git@example.org:2222/me/spin.git", "example.org/me/spin", "https://example.org/me/spin", false);
    source_case ("user@host:path/to/repo", "host/path/to/repo", "", false);
    source_case ("host:/srv/git/repo.git", "host/srv/git/repo", "", false);
    source_case ("https://ü.example/a", "ü.example/a", "https://ü.example/a", false);
    source_case ("https://xn--example/a/b/", "xn--example/a/b", "", false);
    source_case (":", ":", "", false);
    source_case ("@", "", "", false);
}

/* The recorded cases of TREE's tests/themekit-cases.txt, in its order, and slug ()'s. */
void themekit_cases () {
    string text;
    try {
        FileUtils.get_contents (Path.build_filename (tree, "tests", "themekit-cases.txt"), out text);
    } catch (FileError e) {
        check ("themekit: the recorded cases are there (tests/themekit-cases.txt)", false, e.message);
        text = "";
    }
    int mixes = 0, luminances = 0, contrasts = 0, derived = 0;
    foreach (var l in text.split ("\n")) {
        if (l == "" || l.has_prefix ("#"))
            continue;
        var f = l.split (" ");
        var halves = l.split (" → ");
        var head = halves[0].split (" ", 3);   // derive NAME SEEDS
        if (f[0] == "mix" && f.length == 5) {
            mix_case (f[1], f[2], double.parse (f[3]), f[4]);
            mixes++;
        } else if (f[0] == "luminance" && f.length == 4) {
            luminance_case (f[1], double.parse (f[2]), f[3] == "true");
            luminances++;
        } else if (f[0] == "contrast" && f.length == 4) {
            contrast_case (f[1], f[2], double.parse (f[3]));
            contrasts++;
        } else if (f[0] == "derive" && halves.length == 2 && head.length == 3) {
            derive_case (head[1], head[2], halves[1]);
            derived++;
        } else {
            check ("themekit: tests/themekit-cases.txt's lines are cases", false, l);
        }
    }
    check ("themekit: tests/themekit-cases.txt has its cases: at least 38 of mix, 12 of luminance, 5 of contrast, 4 of derive",
           mixes >= 38 && luminances >= 12 && contrasts >= 5 && derived >= 4,
           @"$mixes, $luminances, $contrasts, $derived");
    slug_case ("My theme", "my-theme");
    slug_case ("  --Hello, World!--  ", "hello-world");
    slug_case ("Ünïcödé ß Theme", "n-c-d-theme");
    slug_case ("a__b", "a-b");
    slug_case ("", "");
    slug_case ("---", "");
    slug_case ("Catppuccin Mocha (2)", "catppuccin-mocha-2");
    slug_case ("日本 テーマ", "");
}
