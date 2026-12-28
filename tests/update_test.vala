/* `hyppuccin update` and `hyppuccin source` against a stand-in GitHub, for ./test. Each
 * check is a line, "PASS name" or "FAIL name<TAB>detail".
 *
 *   update-test TREE    TREE: a copy of the project with bin/hyppuccin built (make)
 *
 * Each scenario makes a bare repository (GitHub), a developers' clone that publishes
 * hyppuccin 1.8 and then a change, and a user's clone with its own HOME, XDG folders and
 * runtime folder, then runs the user's bin/hyppuccin update as you would. Forks and spins
 * are bare repositories next to it. The project is small and made up; bin/hyppuccin is
 * TREE's, copied into each clone (bin/ is built, not tracked), and the programs an update
 * runs (bin/rice, bin/desktop, bin/notifications, bin/plymouth-build) are stand-ins that
 * note their arguments. hyprctl, pkill, systemctl, sudo and update-desktop-database are
 * stand-ins first on PATH. Nothing reaches the desktop, the bus or the internet.
 *
 * The scenarios after them check what the move to Vala added: an update that brings new Vala
 * sources builds them (make) before anything reloads, and the rest runs from the new
 * build; without valac it's a to-do; a failed build keeps the old programs and says so;
 * bin/ and build/ are never one of the project's files. Then what must never happen: a
 * file of yours lost, or an update half done that the next run takes for a whole one. */

string tree;
string tmp;
string stand_ins;
int failed = 0;
string group;

void check (string name, bool ok, string? detail = "") {
    var full = group != "" ? group + ": " + name : name;
    if (ok) {
        print ("PASS %s\n", full);
    } else {
        print ("FAIL %s\t%s\n", full, (detail ?? "").make_valid ().replace ("\n", " / "));
        failed++;
    }
}

errordomain TestError {
    FAILED
}

// ── Files and programs ──

string read_file (string path) {
    try {
        string text;
        FileUtils.get_contents (path, out text);
        return text;
    } catch (FileError e) {
        return "";
    }
}

void write_file (string path, string text, int mode = 0644) throws Error {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    FileUtils.set_contents (path, text);
    FileUtils.chmod (path, mode);
}

bool exists (string path) {
    return FileUtils.test (path, FileTest.EXISTS);
}

bool lexists (string path) {
    Posix.Stat st;
    return Posix.lstat (path, out st) == 0;
}

bool is_link (string path) {
    return FileUtils.test (path, FileTest.IS_SYMLINK);
}

bool is_dir (string path) {
    return FileUtils.test (path, FileTest.IS_DIR);
}

bool executable (string path) {
    return Posix.access (path, Posix.X_OK) == 0;
}

void mkdirs (string path) {
    DirUtils.create_with_parents (path, 0755);
}

class Ran : Object {
    public int code;
    public string out_text;
    public string err_text;
}

/* Run argv in cwd with env, stdin from /dev/null. */
Ran run (string[] argv, string? cwd, string[] env) throws Error {
    var r = new Ran ();
    int status;
    string o, e;
    Process.spawn_sync (cwd, argv, env, SpawnFlags.SEARCH_PATH_FROM_ENVP | SpawnFlags.LEAVE_DESCRIPTORS_OPEN, null,
                        out o, out e, out status);
    r.out_text = o;
    r.err_text = e;
    r.code = Process.if_exited (status) ? Process.exit_status (status) : 128 + Process.term_sig (status);
    return r;
}

const string[] GIT = {"git", "-c", "user.name=hyppuccin test", "-c", "user.email=test@hyppuccin.invalid",
                      "-c", "init.defaultBranch=main", "-c", "advice.detachedHead=false", "-c", "core.quotepath=off"};

/* your own git settings (signing, hooks, a default branch …) stay out of it */
string[] git_env () {
    var env = Environ.get ();
    env = Environ.set_variable (env, "GIT_CONFIG_GLOBAL", "/dev/null");
    return Environ.set_variable (env, "GIT_CONFIG_NOSYSTEM", "1");
}

string git (string cwd, string[] args, string[]? env = null) throws Error {
    string[] argv = GIT;
    foreach (var a in args)
        argv += a;
    var r = run (argv, cwd, env ?? git_env ());
    if (r.code != 0)
        throw new TestError.FAILED ("git %s: %s", args[0], r.err_text.strip ());
    return r.out_text.strip ();
}

string lines (string name, int n = 10) {
    var b = new StringBuilder ();
    for (var i = 1; i <= n; i++)
        b.append ("%s line %d\n".printf (name, i));
    return b.str;
}

/* text with line n (from 1) replaced by new_line */
string edit (string text, int n, string new_line) {
    var ls = text.split ("\n");
    ls[n - 1] = new_line;
    return string.joinv ("\n", ls);
}

/* hyppuccin.vala, in miniature: what `hyppuccin source` looks for. Without a Makefile
 * nothing is built: the clone's bin/hyppuccin is this tree's. */
const string UPDATER = "// hyppuccin update, hyppuccin source …\n";

const string RICE_TOML = """# hyppuccin's settings
theme = "oxocarbon"

[font]
size = 13          # px
weight = 500

[layout]
gaps = 4

[bar]
height = 30
old = 1            # dropped in 1.9
""";

/* a program an update runs: it notes how it was run, in the user's calls.log (say: a shell
 * line before that), and ends with code */
string note (string name, int code = 0, string say = "") {
    return "#!/bin/sh\n%secho \"%s $*\" >> \"$HOME/../calls.log\"\nexit %d\n".printf (say, name, code);
}

/* Files to write: pairs of path and content (null: delete it); "+x path" makes it executable. */
void write_files (string root, string?[] files) throws Error {
    for (var i = 0; i + 1 < files.length; i += 2) {
        var rel = files[i];
        var mode = 0644;
        if (rel.has_prefix ("+x ")) {
            rel = rel.substring (3);
            mode = 0755;
        }
        var p = Path.build_filename (root, rel);
        if (files[i + 1] == null) {
            FileUtils.unlink (p);
            continue;
        }
        write_file (p, files[i + 1], mode);
    }
}

// ── The stand-in GitHub, and the people who use it ──

/* The stand-in GitHub (or a fork's, or a spin's home) and the developers' clone that
 * publishes to it. */
class Hub : Object {
    public string base_dir;
    public string bare;
    public string dev;

    /* updater false: from before hyppuccin had an updater */
    public Hub (string base_dir, string?[] files = {}, string name = "github", string first = "hyppuccin 1.8",
                bool updater = true) throws Error {
        this.base_dir = base_dir;
        bare = Path.build_filename (base_dir, name + ".git");
        dev = Path.build_filename (base_dir, name == "github" ? "dev" : name + "-dev");
        mkdirs (base_dir);
        git (base_dir, {"init", "-q", "--bare", bare});
        git (base_dir, {"init", "-q", dev});
        write_files (dev, {"VERSION", "1.8\n", "rice.toml", RICE_TOML});
        if (updater)
            write_files (dev, {"hyppuccin.vala", UPDATER});
        write_files (dev, files);
        git (dev, {"add", "-A"});
        git (dev, {"commit", "-qm", first});
        git (dev, {"remote", "add", "origin", bare});
        git (dev, {"push", "-q", "origin", "main"});
    }

    public Hub.fork_of (Hub hub, string name, string? at = null) throws Error {
        base_dir = hub.base_dir;
        bare = Path.build_filename (base_dir, name + ".git");
        dev = Path.build_filename (base_dir, name + "-dev");
        git (base_dir, {"clone", "-q", "--bare", hub.bare, bare});
        git (bare, {"update-ref", "refs/heads/main", git (hub.bare, {"rev-parse", at ?? "main"})});
        git (base_dir, {"clone", "-q", bare, dev});
    }

    public string head () throws Error {
        return git (bare, {"rev-parse", "main"});
    }

    /* A new hyppuccin on GitHub: files changed (null: deleted). */
    public string publish (string subject, string?[] files, string version = "1.9") throws Error {
        write_files (dev, files);
        write_files (dev, {"VERSION", version + "\n"});
        git (dev, {"add", "-A"});
        git (dev, {"commit", "-qm", subject});
        git (dev, {"push", "-q", "-f", "origin", "main"});
        return git (dev, {"rev-parse", "HEAD"});
    }

    public User user (string name = "you", string? depth = null) throws Error {
        return new User (this, name, depth);
    }
}

/* env with its own XDG folders, HOME and runtime folder under base, and nothing of the
 * desktop session (tests/lib.vala's own_dirs (base, home=True)). */
string[] own_dirs (string base_dir) {
    var env = Environ.get ();
    foreach (var k in new string[] {"HYPRLAND_INSTANCE_SIGNATURE", "WAYLAND_DISPLAY", "DISPLAY", "SWAYSOCK",
                                    "HYPPUCCIN_ROOT", "DBUS_SESSION_BUS_ADDRESS", "HYPPUCCIN_GREETD",
                                    "HYPPUCCIN_LOG", "HYPPUCCIN_STARTED", "HYPPUCCIN_VERBOSE", "HYPPUCCIN_STEPS"})
        env = Environ.unset_variable (env, k);
    env = Environ.set_variable (env, "GIT_CONFIG_NOSYSTEM", "1");
    env = Environ.set_variable (env, "LC_ALL", "C.UTF-8");
    string[] names = {"XDG_STATE_HOME", "state", "XDG_DATA_HOME", "data", "XDG_CACHE_HOME", "cache",
                      "HOME", "home", "XDG_CONFIG_HOME", "home/.config", "XDG_RUNTIME_DIR", "run"};
    for (var i = 0; i < names.length; i += 2) {
        var p = Path.build_filename (base_dir, names[i + 1]);
        mkdirs (p);
        env = Environ.set_variable (env, names[i], p);
    }
    FileUtils.chmod (Path.build_filename (base_dir, "run"), 0700);
    return Environ.set_variable (env, "PATH", stand_ins + ":" + (Environment.get_variable ("PATH") ?? "/usr/bin"));
}

/* bin/ of a clone, as make would leave it: this tree's hyppuccin, and stand-ins for the
 * programs an update runs. */
void install_bin (string root) throws Error {
    var bin = Path.build_filename (root, "bin");
    mkdirs (bin);
    uint8[] data;
    FileUtils.get_data (Path.build_filename (tree, "bin/hyppuccin"), out data);
    FileUtils.set_data (Path.build_filename (bin, "hyppuccin"), data);
    FileUtils.chmod (Path.build_filename (bin, "hyppuccin"), 0755);
    foreach (var name in new string[] {"rice", "desktop", "notifications", "plymouth-build"})
        write_file (Path.build_filename (bin, name), note (name), 0755);
}

/* Someone with hyppuccin installed: a clone, and a home of their own. */
class User : Object {
    public string[] env;
    public string home;
    public string root;
    public string dir;

    public User (Hub hub, string name, string? depth) throws Error {
        dir = Path.build_filename (hub.base_dir, name);
        env = own_dirs (dir);
        home = Path.build_filename (dir, "home");
        root = Path.build_filename (home, ".hyppuccin");
        string[] args = {"clone", "-q"};
        if (depth != null) {
            args += "--depth";
            args += depth;
            args += "file://" + hub.bare;
        } else {
            args += hub.bare;
        }
        args += root;
        git (hub.base_dir, args);
        install_bin (root);
    }

    public void set_env (string name, string value) {
        env = Environ.set_variable (env, name, value);
    }

    public string get_env (string name) {
        return Environ.get_variable (env, name) ?? "";
    }

    public Ran update (string[] args = {}, string command = "update") throws Error {
        string[] argv = {path ("bin/hyppuccin"), command};
        foreach (var a in args)
            argv += a;
        return run (argv, home, env);
    }

    public Ran source (string[] args = {}) throws Error {
        return update (args, "source");
    }

    public string config (string key) {
        string[] argv = GIT;
        argv += "config";
        argv += "--get";
        argv += key;
        try {
            return run (argv, root, git_env ()).out_text.strip ();
        } catch (Error e) {
            return "";
        }
    }

    /* What `hyppuccin source` remembers until the next update: anything at all. */
    public bool moved () {
        string[] argv = GIT;
        foreach (var a in new string[] {"rev-parse", "-q", "--verify", "refs/hyppuccin/moved-from"})
            argv += a;
        var tip = false;
        try {
            tip = run (argv, root, git_env ()).code == 0;
        } catch (Error e) {
        }
        return config ("hyppuccin.movedFrom") != "" || tip;
    }

    public string path (string rel) {
        return Path.build_filename (root, rel);
    }

    public string text (string rel) {
        return read_file (path (rel));
    }

    public string head () throws Error {
        return git (root, {"rev-parse", "HEAD"});
    }

    /* Everything in the clone but .git: path → mode and content (links as links). */
    public string files () {
        var out_lines = new GenericArray<string> ();
        walk_files (root, "", out_lines);
        out_lines.sort (strcmp);
        return string.joinv ("\n", out_lines.data);
    }

    void walk_files (string dir_path, string rel, GenericArray<string> out_lines) {
        try {
            var d = Dir.open (dir_path);
            string? n;
            while ((n = d.read_name ()) != null) {
                if (rel == "" && n == ".git")
                    continue;
                var p = Path.build_filename (dir_path, n);
                var r = rel == "" ? n : rel + "/" + n;
                if (is_link (p)) {
                    out_lines.add ("%s link %s".printf (r, FileUtils.read_link (p)));
                } else if (is_dir (p)) {
                    walk_files (p, r, out_lines);
                } else {
                    Posix.Stat st;
                    Posix.stat (p, out st);
                    uint8[] data;
                    FileUtils.get_data (p, out data);
                    out_lines.add ("%s %o %s".printf (r, (uint) (st.st_mode & 0777), Checksum.compute_for_data (ChecksumType.SHA256, data)));
                }
            }
        } catch (Error e) {
            out_lines.add ("%s unreadable".printf (rel));
        }
    }

    string? last_run () {
        var state = Path.build_filename (get_env ("XDG_STATE_HOME"), "rice");
        string? last = null;
        try {
            var d = Dir.open (state);
            string? n;
            while ((n = d.read_name ()) != null)
                if (n.has_prefix ("update-") && (last == null || strcmp (n, last) > 0))
                    last = n;
        } catch (FileError e) {
        }
        return last == null ? null : Path.build_filename (state, last);
    }

    /* The last update's output.log ("Everything it printed"). */
    public string log () {
        var last = last_run ();
        return last == null ? "" : read_file (Path.build_filename (last, "output.log"));
    }

    /* A file the update set aside: kind yours | hyppuccin. */
    public string backup (string kind, string rel) {
        var last = last_run ();
        return last == null ? "/nonexistent" : Path.build_filename (last, kind, rel);
    }
}

/* What it printed (both streams), for a check's detail. */
string said (Ran r) {
    var all = (r.out_text + r.err_text).strip ().split ("\n");
    var from = int.max (0, all.length - 6);
    return string.joinv (" / ", all[from:all.length]);
}

bool ran (Ran r, int code = 0, string what = "finished") {
    check (what, r.code == code, "exit %d: %s".printf (r.code, said (r)));
    return r.code == code;
}

bool has_line (string text, string pattern) {
    try {
        return new Regex (pattern, RegexCompileFlags.MULTILINE).match (text);
    } catch (RegexError e) {
        return false;
    }
}

Json.Node? toml (string text) {
    try {
        return Toml.parse (text);
    } catch (Error e) {
        return null;
    }
}

/* doc[k1][k2]…, or null */
Json.Node? at (Json.Node? doc, string[] keys) {
    var node = doc;
    foreach (var k in keys) {
        if (node == null || node.get_node_type () != Json.NodeType.OBJECT || !node.get_object ().has_member (k))
            return null;
        node = node.get_object ().get_member (k);
    }
    return node;
}

string shown (Json.Node? n) {
    return n == null ? "None" : Json.to_string (n, false);
}

// ── Scenarios ──

void up_to_date (string base_dir) throws Error {
    var you = new Hub (base_dir).user ();
    var r = you.update ();
    ran (r);
    check ("says it's up to date", "up to date" in r.out_text, said (r));
}

void check_only (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    hub.publish ("Change a.conf", {"conf/a.conf", lines ("a2")});
    var before = you.files ();
    var head = you.head ();
    var r = you.update ({"--check"});
    ran (r, 10, "exits 10: there's an update");
    check ("names both versions", "1.9 is available" in r.out_text && "you have 1.8" in r.out_text, said (r));
    check ("changes nothing", you.files () == before && you.head () == head);
}

void untouched_follow (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "conf/b.conf", lines ("b"), "conf/d.sh", "echo d\n"});
    var you = hub.user ();
    var target = hub.publish ("Change, delete, add, make executable",
                              {"conf/a.conf", lines ("a2"), "conf/b.conf", null, "conf/c.conf", lines ("c"),
                               "+x conf/d.sh", "echo d\n"});
    var r = you.update ();
    ran (r);
    check ("changed file follows", you.text ("conf/a.conf") == lines ("a2"));
    check ("deleted file goes", !exists (you.path ("conf/b.conf")));
    check ("the changed file's old version is set aside", read_file (you.backup ("yours", "conf/a.conf")) == lines ("a"));
    check ("…and the deleted file's", read_file (you.backup ("yours", "conf/b.conf")) == lines ("b"));
    check ("new file arrives", you.text ("conf/c.conf") == lines ("c"), you.text ("conf/c.conf"));
    check ("mode follows", executable (you.path ("conf/d.sh")));
    check ("the clone is on the new version", you.head () == target);
    check ("headline names both versions", "1.9 is available" in r.out_text, said (r));
    check ("the new version's half carries on the step count (Theme 2/2)",
           has_line (r.out_text, "^\\S+\\s+Theme\\s+2/2$"), said (r));
}

void merged (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/m.conf", lines ("m")});
    var you = hub.user ();
    var mine = edit (lines ("m"), 2, "my line 2");
    write_file (you.path ("conf/m.conf"), mine);
    hub.publish ("Change line 9", {"conf/m.conf", edit (lines ("m"), 9, "hyppuccin line 9")});
    var r = you.update ();
    ran (r);
    var text = you.text ("conf/m.conf");
    check ("your line stays", "my line 2" in text, text);
    check ("hyppuccin's line arrives", "hyppuccin line 9" in text, text);
    check ("your version before is set aside", read_file (you.backup ("yours", "conf/m.conf")) == mine);
    check ("says it merged", "Merged" in r.out_text, said (r));
}

void conflicts (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/k.conf", lines ("k"), "conf/del.conf", lines ("del")});
    var you = hub.user ();
    var mine = edit (lines ("k"), 3, "my line 3");
    write_file (you.path ("conf/k.conf"), mine);
    FileUtils.unlink (you.path ("conf/del.conf"));
    write_file (you.path ("conf/own.conf"), "a file of my own\n");
    var theirs = edit (lines ("k"), 3, "hyppuccin line 3");
    hub.publish ("Same lines, a file you deleted, a file you have",
                 {"conf/k.conf", theirs, "conf/del.conf", lines ("del2"), "conf/own.conf", "hyppuccin's own\n"});
    var r = you.update ();
    ran (r);
    check ("same lines changed: yours stays", you.text ("conf/k.conf") == mine);
    check ("…and hyppuccin's is set aside", read_file (you.backup ("hyppuccin", "conf/k.conf")) == theirs);
    check ("a file you deleted stays deleted", !exists (you.path ("conf/del.conf")));
    check ("a file of yours where hyppuccin adds one stays", you.text ("conf/own.conf") == "a file of my own\n");
    check ("says what it kept and why (under the warning: stderr)",
           "you and hyppuccin changed the same lines" in r.err_text && "you deleted it" in r.err_text, said (r));
    check ("…in its log too", "you deleted it" in you.log (), you.log ());
}

void union_file (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"desktop/apps.txt", "kitty\nfirefox\n"});
    var you = hub.user ();
    write_file (you.path ("desktop/apps.txt"), "kitty\nfirefox\ngimp\n");
    hub.publish ("A new app in the drawer", {"desktop/apps.txt", "kitty\nfirefox\nvlc\n"});
    ran (you.update ());
    var apps = you.text ("desktop/apps.txt");
    check ("both added apps are listed", "gimp\n" in apps && "vlc\n" in apps, apps);
}

const string OLD_LIST = "# Shown in the rofi launcher\n\nkitty\nfirefox\nvlc\n";
const string NEW_LIST = "# Shown in the app drawer\n\nkitty\nfirefox\nvlc\nblender\n";

/* Someone on 2.32, whose list is as change leaves it ("changed", "same", "deleted"),
 * after the update that takes the rofi folder away. Their home has what the old filter
 * left there, and a stand-in systemctl notes what it's asked. */
class Rofi : Object {
    public User you;
    public Ran r;
    public string units;
    public string apps;
    public string cache;
    public string calls_file;
}

Rofi from_rofi (Hub hub, string name, string change, string first, string last) throws Error {
    git (hub.bare, {"update-ref", "refs/heads/main", first});
    var o = new Rofi ();
    o.you = hub.user (name);   // cloned at the old version, then the new one is out
    git (hub.bare, {"update-ref", "refs/heads/main", last});
    var bins = Path.build_filename (hub.base_dir, name + "-bin");
    o.units = Path.build_filename (o.you.home, ".config/systemd/user");
    o.apps = Path.build_filename (o.you.get_env ("XDG_DATA_HOME"), "applications");
    o.cache = o.you.get_env ("XDG_CACHE_HOME");
    o.calls_file = Path.build_filename (bins, "calls");
    foreach (var d in new string[] {bins, o.units + "/default.target.wants", o.apps})
        mkdirs (d);
    write_file (bins + "/systemctl", "#!/bin/sh\necho \"$*\" >> \"%s\"\n".printf (o.calls_file), 0755);
    o.you.set_env ("PATH", bins + ":" + o.you.get_env ("PATH"));
    write_file (o.units + "/rofi-apps.path", "[Path]\nPathChanged=%h/.config/rofi/apps.txt\n");
    write_file (o.units + "/rofi-apps.service", "[Service]\nExecStart=%h/.config/rofi/scripts/apps-filter.py\n");
    FileUtils.symlink ("../rofi-apps.path", o.units + "/default.target.wants/rofi-apps.path");
    FileUtils.symlink (o.you.path ("rofi"), o.you.home + "/.config/rofi");
    write_file (o.apps + "/okular.desktop", "[Desktop Entry]\nName=Okular\nNoDisplay=true\nX-Rofi-Hidden=true\n");
    write_file (o.apps + "/locked.desktop", "[Desktop Entry]\nName=Locked\n");
    FileUtils.chmod (o.apps + "/locked.desktop", 0);   // one that can't be read keeps nothing of the rest from being done
    write_file (o.apps + "/mine.desktop", "[Desktop Entry]\nName=Mine\nNoDisplay=true\n");
    write_file (o.cache + "/rofi3.druncache", "7 kitty.desktop\n");
    if (change != "same")   // that one has no rice folder in its cache yet
        write_file (o.cache + "/rice/launcher.druncache", "1 kitty.desktop\n");
    var list = o.you.path ("rofi/apps.txt");
    if (change == "changed")
        write_file (list, OLD_LIST.replace ("vlc\n", "gimp\n"));
    else if (change == "deleted")
        FileUtils.unlink (list);
    o.r = o.you.update ();
    return o;
}

string[] names_in (string dir_path) {
    var names = new GenericArray<string> ();
    try {
        var d = Dir.open (dir_path);
        string? n;
        while ((n = d.read_name ()) != null)
            names.add (n);
    } catch (FileError e) {
    }
    names.sort (strcmp);
    return names.data;
}

void rofi_goes (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"rofi/apps.txt", OLD_LIST, "rofi/scripts/apps-filter.py", "filter\n",
                                  "systemd/rofi-apps.path", "unit\n"});
    var first = hub.head ();
    hub.publish ("The app drawer reads its own list", {"rofi/apps.txt", null, "rofi/scripts/apps-filter.py", null,
                 "systemd/rofi-apps.path", null, "desktop/apps.txt", NEW_LIST}, "3.0");
    var last = hub.head ();
    var changed = from_rofi (hub, "changed", "changed", first, last);
    var same = from_rofi (hub, "same", "same", first, last);
    var deleted = from_rofi (hub, "deleted", "deleted", first, last);
    var you = changed.you;
    var r = changed.r;
    ran (r);
    check ("your list moves to desktop/apps.txt: your app in, the one you took out stays out, hyppuccin's new one in",
           you.text ("desktop/apps.txt") == "# Shown in the app drawer\n\nkitty\nfirefox\nblender\ngimp\n"
           && "Your app list moved to desktop/apps.txt" in r.out_text, you.text ("desktop/apps.txt") + said (r));
    check ("…and the rofi folder goes", !exists (you.path ("rofi")), string.joinv (" ", names_in (you.root)));
    check ("~/.config/rofi isn't left pointing at nothing", is_dir (you.home + "/.config/rofi"), said (r));
    var calls = read_file (changed.calls_file);
    var first3 = calls.split ("\n");
    check ("the old unit is turned off, and doesn't stay behind as a failed one",
           first3.length >= 3 && first3[0] == "--user disable --now rofi-apps.path" && first3[1] == "--user daemon-reload"
           && first3[2] == "--user reset-failed rofi-apps.service", calls);
    check ("…all three of them", !lexists (changed.units + "/rofi-apps.path") && !lexists (changed.units + "/rofi-apps.service")
           && !lexists (changed.units + "/default.target.wants/rofi-apps.path"));
    var apps = names_in (changed.apps);
    string[] desktops = {};
    foreach (var a in apps)
        if (a.has_suffix (".desktop"))
            desktops += a;
    check ("the filter's hidden copies go, and an entry you hid yourself stays",
           desktops.length == 2 && "mine.desktop" in desktops && "locked.desktop" in desktops, string.joinv (" ", apps));
    check ("how often you used each app comes along, and rofi's own file stays",
           read_file (changed.cache + "/rice/apps-used") == "7 kitty.desktop\n" && exists (changed.cache + "/rofi3.druncache")
           && !exists (changed.cache + "/rice/launcher.druncache"));
    check ("…also into a cache without a rice folder", read_file (same.cache + "/rice/apps-used") == "7 kitty.desktop\n",
           said (same.r));
    check ("a list you never changed is hyppuccin's new one", same.r.code == 0 && same.you.text ("desktop/apps.txt") == NEW_LIST
           && !("moved to desktop" in same.r.out_text) && !exists (same.you.path ("rofi")), said (same.r));
    check ("a list you had deleted stays away: the drawer still shows every app",
           deleted.r.code == 0 && !exists (deleted.you.path ("desktop/apps.txt")), said (deleted.r));
    var before = you.text ("desktop/apps.txt");
    var had = read_file (changed.calls_file);
    hub.publish ("Later", {"README.md", "later\n"}, "3.1");
    r = you.update ();
    check ("the next update leaves all of it alone", r.code == 0 && you.text ("desktop/apps.txt") == before
           && !("rofi-apps" in read_file (changed.calls_file).substring (had.length)), said (r));
}

void settings (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var mine = RICE_TOML.replace ("size = 13 ", "size = 15 ").replace ("weight = 500", "weight = 600")
               .replace ("old = 1 ", "old = 2 ").replace ("[layout]\ngaps = 4\n", "[layout]\n") + "\n[mine]\nx = 1\ny.z = 2\n";
    write_file (you.path ("rice.toml"), mine);
    var new_text = RICE_TOML.replace ("weight = 500", "weight = 400").replace ("height = 30", "height = 32\nblur = true")
                   .replace ("old = 1            # dropped in 1.9\n", "").replace ("# hyppuccin's settings", "# hyppuccin's settings, 1.9");
    hub.publish ("New defaults", {"rice.toml", new_text});
    var r = you.update ();
    ran (r);
    var s = toml (you.text ("rice.toml"));
    check ("a value you changed stays", shown (at (s, {"font", "size"})) == "15", shown (at (s, {"font"})));
    check ("…also where the default moved, and it says so", shown (at (s, {"font", "weight"})) == "600"
           && "default is now 400" in r.out_text, said (r));
    check ("…and only there", count (r.out_text, "default is now") == 1 && !("font.size" in r.out_text), r.out_text);
    check ("a value you never changed follows the new default", shown (at (s, {"bar", "height"})) == "32", shown (at (s, {"bar"})));
    check ("a new setting arrives", shown (at (s, {"bar", "blur"})) == "true", shown (at (s, {"bar"})));
    check ("…counted on the rice.toml line, listed only with --verbose and in the log",
           "1 new" in r.out_text && !("bar.blur" in r.out_text) && "bar.blur" in you.log (), said (r));
    var its = new Hub (base_dir + "/untouched");
    var other = its.user ();
    write_file (other.path ("rice.toml"), RICE_TOML + "# a note of yours\n");
    its.publish ("One more", {"rice.toml", RICE_TOML.replace ("height = 30", "height = 30\nglow = true")});
    var told = other.update ();
    check ("…and with no setting of yours to keep, only the new one is told", told.code == 0 && "rice.toml: 1 new setting\n" in told.out_text
           && !("your 0 settings" in told.out_text), said (told));
    write_file (other.path ("rice.toml"), other.text ("rice.toml") + "# another note\r\n");   // a line end from another system
    its.publish ("One moved", {"rice.toml", RICE_TOML.replace ("height = 30", "height = 31\nglow = true")});
    var would = other.update ({"--dry-run"});
    told = other.update ();
    check ("your rice.toml is set aside letter for letter, its line ends too",
           read_file (other.backup ("yours", "rice.toml")).has_suffix ("# another note\r\n"), said (told));
    check ("…and with none to keep and none new, it's only updated", told.code == 0 && "rice.toml: updated\n" in told.out_text
           && "rice.toml: would be updated\n" in would.out_text && !("your 0 settings" in told.out_text + would.out_text),
           said (would) + said (told));
    check ("a dropped setting goes, and it says so", at (s, {"bar", "old"}) == null && "no longer a setting" in r.out_text, said (r));
    check ("a setting you deleted stays deleted", at (s, {"layout", "gaps"}) == null, shown (at (s, {"layout"})));
    check ("a section of your own stays, a key with a dot in it too", shown (at (s, {"mine"})) == "{\"x\":1,\"y\":{\"z\":2}}", shown (at (s, {"mine"})));
    check ("hyppuccin's new comments arrive", "settings, 1.9" in you.text ("rice.toml"));
    check ("your rice.toml before is set aside", read_file (you.backup ("yours", "rice.toml")) == mine);
}

/* Neovim's notes folder ([nvim] notes) became [notes] folder: yours moves over, one you
 * never changed follows hyppuccin's, and nothing is said about it. */
void notes_folder (string base_dir) throws Error {
    var before = RICE_TOML + "\n[nvim]\ntransparent = true\nnotes = \"~/Notes\"\n";
    var after = RICE_TOML + "\n[nvim]\ntransparent = true\n\n[notes]\nfolder = \"~/Notes\"   # where they are\n";
    var hub = new Hub (base_dir, {"rice.toml", before});
    var you = hub.user ();
    var other = hub.user ("other");
    write_file (you.path ("rice.toml"), before.replace ("~/Notes", "~/Documents/My notes"));
    write_file (other.path ("rice.toml"), before.replace ("size = 13 ", "size = 15 "));
    hub.publish ("Notes has a setting of its own", {"rice.toml", after}, "3.0");
    var r = you.update ();
    ran (r);
    var s = toml (you.text ("rice.toml"));
    check ("a notes folder of your own moves to [notes], and it says so",
           shown (at (s, {"notes", "folder"})) == "\"~/Documents/My notes\"" && at (s, {"nvim", "notes"}) == null
           && "Your notes folder moved to rice.toml [notes] folder" in r.out_text, you.text ("rice.toml") + said (r));
    check ("…with hyppuccin's comment beside it", "# where they are" in you.text ("rice.toml"), you.text ("rice.toml"));
    r = other.update ();
    ran (r, 0, "the other's update finished");
    s = toml (other.text ("rice.toml"));
    check ("one you never changed is hyppuccin's, and nothing is said",
           shown (at (s, {"notes", "folder"})) == "\"~/Notes\"" && shown (at (s, {"font", "size"})) == "15"
           && !("notes folder" in r.out_text), other.text ("rice.toml") + said (r));
    write_file (you.path ("rice.toml"), you.text ("rice.toml").replace ("My notes", "Later"));
    hub.publish ("Later", {"README.md", "later\n"}, "3.1");
    r = you.update ();
    ran (r, 0, "the next update finished");
    check ("the next update leaves it alone", shown (at (toml (you.text ("rice.toml")), {"notes", "folder"})) == "\"~/Documents/Later\""
           && !("notes folder" in r.out_text), you.text ("rice.toml") + said (r));
}

/* A rice.toml of yours that doesn't read is kept, saying where and what's wrong in plain
 * words; [keybinds] that isn't a section stops the move to names, saying what to fix. */
void unreadable_settings (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var mine = RICE_TOML.replace ("size = 13 ", "size = big ");
    var line = mine.substring (0, mine.index_of ("size = big ")).split ("\n").length;
    write_file (you.path ("rice.toml"), mine);
    hub.publish ("New defaults", {"rice.toml", RICE_TOML.replace ("weight = 500", "weight = 400")});
    var r = you.update ();
    ran (r);
    check ("a rice.toml of yours that doesn't read is kept, saying the line and what's wrong",
           "couldn't merge the settings: yours, line %d: a value TOML can't read (text needs quotes)".printf (line) in r.out_text + r.err_text
           && you.text ("rice.toml") == mine, said (r));

    hub = new Hub (base_dir + "-keys");
    you = hub.user ();
    write_file (you.path ("rice.toml"), "keybinds = 5\n" + RICE_TOML);
    hub.publish ("Stock keys only", {"README.md", "keys\n"}, "2.1");
    r = you.update ();
    check ("keybinds that isn't a section stops it, saying what to fix, exit 1",
           r.code == 1 && "rice.toml has keybinds = 5, not a [keybinds] section. Fix it, then run hyppuccin update again."
           in r.err_text, "exit %d: %s".printf (r.code, said (r)));
}

/* The user's rice.toml: [keybinds] (null if gone) and [shortcuts.desktop], as JSON. */
void desktop_keys (User you, out string kb, out string desk) {
    var s = toml (you.text ("rice.toml"));
    var k = at (s, {"keybinds"});
    kb = k == null ? "None" : shown (k);
    var d = at (s, {"shortcuts", "desktop"});
    desk = d == null ? "{}" : shown (d);
}

void moved_keys (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var mine = RICE_TOML + "\n[keybinds]\n# your changes\n\"SUPER + Q\" = \"SUPER + X\"\n\"SUPER + C\" = \"\"\n"
               + "\"SUPER + Return\" = \"SUPER + T\"\n\"XF86AudioPlay\" = \"SUPER + SHIFT + P\"\n"
               + "\"SUPER + L\" = \"SUPER + ALT + L\"\n\"SUPER + slash\" = \"SUPER + B\"\n\"SUPER + K\" = \"SUPER + B\"\n"
               + "\"SUPER + F\" = 5\n";
    write_file (you.path ("rice.toml"), mine);
    hub.publish ("Stock keys only", {"README.md", "keys\n"}, "2.1");
    var r = you.update ();
    ran (r);
    string kb, desk;
    desktop_keys (you, out kb, out desk);
    check ("each change follows its shortcut by name, whatever its key is now",
           desk == "{\"close_window\":\"Super + X\",\"settings\":\"\",\"terminal\":\"Super + T\","
                   + "\"play_pause\":[\"Super + Shift + P\",\"XF86AudioPause\"],\"lock\":\"Super + Alt + L\",\"fullscreen\":\"5\"}", desk);
    check ("…in [shortcuts.desktop], and [keybinds] goes, comments and all",
           kb == "None" && !("your changes" in you.text ("rice.toml")), you.text ("rice.toml"));
    var all = true;
    foreach (var s in new string[] {"Close window: Super + X", "Settings: Off", "Terminal: Super + T", "Lock: Super + Alt + L"})
        all = all && s in r.out_text;
    check ("it says what each shortcut's key is now", all, said (r));
    check ("a change to a shortcut that's gone is left out, and said by name (a warning: stderr)",
           "The shortcut list isn't a shortcut any more" in r.err_text
           && "Super + K wasn't one of the desktop's shortcuts, so your change to it was left out." in r.err_text
           && !("isn't a shortcut any more, so your change to it was left out. Set" in r.err_text) && !("Super + B" in desk), said (r));
    check ("…and what to know about 2.1", "Every key belongs to its app now" in r.err_text
           && "Super + C closes a window" in r.err_text, said (r));
    check ("…also in output.log", "Every key belongs to its app now" in you.log (), you.log ());
    hub.publish ("Later", {"README.md", "later\n"}, "2.2");
    r = you.update ();
    ran (r, 0, "the next update finished");
    string kb2, desk2;
    desktop_keys (you, out kb2, out desk2);
    check ("the next update leaves them where they are, and doesn't say it again",
           kb2 == "None" && desk2 == desk && !("Every key belongs to its app now" in r.out_text + r.err_text), said (r));
}

void keys_notice (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    write_file (you.path ("rice.toml"), RICE_TOML + "\n[keybinds]\n# your changes to Hyprland's shortcuts\n");
    hub.publish ("Stock keys only", {"README.md", "keys\n"}, "2.1");
    var r = you.update ();
    ran (r);
    check ("someone who changed no key is told about 2.1 too", "Every key belongs to its app now" in r.err_text, said (r));
    string kb, desk;
    desktop_keys (you, out kb, out desk);
    check ("…and nothing is said to have moved", !("[shortcuts.desktop]" in r.out_text) && kb == "None", said (r));
}

const string LOGIN = """# the login screen
[initial_session]
command = "start-hyprland"
user = "YOUR_USER"
""";

string user_name () {
    foreach (var name in new string[] {"LOGNAME", "USER", "LNAME", "USERNAME"}) {
        var v = Environment.get_variable (name);
        if (v != null && v != "")
            return v;
    }
    return Environment.get_user_name ();
}

void login_screen (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"greetd/config.toml", LOGIN});
    var you = hub.user ();
    var installed = you.home + "/greetd-config.toml";   // /etc/greetd/config.toml, as `hyppuccin greeter` put it
    write_file (installed, LOGIN.replace ("YOUR_USER", user_name ()));
    you.set_env ("HYPPUCCIN_GREETD", installed);
    hub.publish ("Reworded", {"greetd/config.toml", LOGIN.replace ("the login screen", "the login screen, reworded")});
    var r = you.update ();
    ran (r);
    check ("only a comment changed: no hyppuccin greeter to run", !("hyppuccin greeter" in r.out_text + r.err_text), said (r));
    hub.publish ("A new command", {"greetd/config.toml", LOGIN.replace ("start-hyprland", "start-hyprland --new")}, "2.0");
    r = you.update ();
    ran (r);
    check ("a setting changed: it asks for hyppuccin greeter (under the warning: stderr)", "hyppuccin greeter" in r.err_text, said (r));
    write_file (installed, LOGIN.replace ("YOUR_USER", user_name ()).replace ("\"start-hyprland\"", "[\"start-hyprland\"]"));
    hub.publish ("Reworded again", {"greetd/config.toml", LOGIN.replace ("the login screen", "the login screen, again")});
    r = you.update ();
    ran (r);
    check ("…and when the installed one has a list where a text goes", "hyppuccin greeter" in r.err_text, said (r));
    FileUtils.unlink (installed);
    hub.publish ("Another", {"greetd/config.toml", LOGIN.replace ("start-hyprland", "start-hyprland --newer")}, "2.1");
    r = you.update ();
    check ("…and when it can't read the installed one", "hyppuccin greeter" in r.err_text, said (r));
}

void redrawn (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"app/x.conf.tmpl", "colour = {{ c.accent }}\n", "app/x.conf", "colour = blue\n"});
    var you = hub.user ();
    write_file (you.path ("app/x.conf"), "colour = pink\n");   // drawn in your theme
    hub.publish ("A new template", {"app/x.conf.tmpl", "colour = {{ c.accent }}\nsize = 2\n",
                                    "app/x.conf", "colour = blue\nsize = 2\n",
                                    "app/y.conf.tmpl", "y = {{ c.teal }}\n", "app/y.conf", "y = cyan\n"});
    var r = you.update ();
    ran (r);
    check ("a drawn file isn't merged (rice apply redraws it)", you.text ("app/x.conf") == "colour = pink\n");
    check ("its template follows", "size = 2" in you.text ("app/x.conf.tmpl"));
    check ("a new drawn file arrives until it's drawn", exists (you.path ("app/y.conf")));
    check ("says it'll be redrawn", "redrawn from your theme" in r.out_text, said (r));
}

void own_commits (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    write_file (you.path ("conf/a.conf"), lines ("mine"));
    git (you.root, {"commit", "-qam", "My change"});
    hub.publish ("Change", {"conf/b.conf", lines ("b")});
    var before = you.files ();
    var head = you.head ();
    var r = you.update ();
    ran (r, 1, "refuses (exit 1)");
    check ("says why and what to do, on stderr", "of your own" in r.err_text && "pull --rebase" in r.err_text, said (r));
    check ("changes nothing", you.files () == before && you.head () == head);
}

void rewritten (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    var env = Environ.set_variable (git_env (), "GIT_COMMITTER_DATE", "2026-01-01T12:00:00");
    git (hub.dev, {"commit", "-q", "--amend", "--no-edit"}, env);   // same author time and subject, a new id
    var target = hub.publish ("Change after the rewrite", {"conf/a.conf", lines ("a2")});
    var r = you.update ();
    ran (r);
    check ("says the history was rewritten", "rewritten" in r.out_text, said (r));
    check ("updates anyway", you.head () == target && you.text ("conf/a.conf") == lines ("a2"));
}

int count (string text, string what) {
    var n = 0;
    var i = text.index_of (what);
    while (i >= 0) {
        n++;
        i = text.index_of (what, i + what.length);
    }
    return n;
}

void new_messages (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    hub.publish ("A change", {"conf/b.conf", lines ("b")});
    var you = hub.user ();
    var iso = hub.user ("iso", "1");
    var env = Environ.set_variable (git_env (), "GIT_COMMITTER_DATE", "2026-12-02T12:00:00");
    git (hub.dev, {"rebase", "-q", "--root", "--exec", "git commit -q --amend -m \"hyppuccin $(cat VERSION): files\""},
         Environ.set_variable (env, "GIT_EDITOR", "true"));
    var target = hub.publish ("hyppuccin 1.9: conf/c.conf", {"conf/c.conf", lines ("c")});
    foreach (var who in new User[] {you, iso}) {
        var r = who.update ();
        ran (r, 0, who == iso ? "a shallow clone updates" : "a clone updates");
        check ("…says the history was rewritten", "rewritten" in r.out_text, said (r));
        check ("…lists only the new commit", "conf/c.conf" in r.out_text && !("A change" in r.out_text)
               && count (r.out_text, "hyppuccin 1.") == 2, said (r));   // the headline and the new commit
        check ("…and brings it", who.head () == target && exists (who.path ("conf/c.conf")));
    }
}

string tree_of (string dir_path) {
    var out_lines = new GenericArray<string> ();
    tree_walk (dir_path, "", out_lines);
    out_lines.sort (strcmp);
    return string.joinv ("\n", out_lines.data);
}

void tree_walk (string dir_path, string rel, GenericArray<string> out_lines) {
    foreach (var n in names_in (dir_path)) {
        var r = rel == "" ? n : rel + "/" + n;
        out_lines.add (r);
        if (is_dir (Path.build_filename (dir_path, n)) && !is_link (Path.build_filename (dir_path, n)))
            tree_walk (Path.build_filename (dir_path, n), r, out_lines);
    }
}

void dry_run (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "conf/k.conf", lines ("k"), "conf/b.conf", lines ("b")});
    var you = hub.user ();
    write_file (you.path ("conf/k.conf"), edit (lines ("k"), 3, "mine"));
    hub.publish ("Changes", {"conf/a.conf", lines ("a2"), "conf/k.conf", edit (lines ("k"), 3, "theirs"),
                             "conf/b.conf", null, "conf/n.conf", lines ("n")});
    var before = you.files ();
    var head = you.head ();
    var state = tree_of (you.get_env ("XDG_STATE_HOME"));
    var r = you.update ({"--dry-run"});
    ran (r);
    check ("changes nothing", you.files () == before && you.head () == head && tree_of (you.get_env ("XDG_STATE_HOME")) == state);
    var o = r.out_text;
    check ("lists what it would update", "Would update 4 files" in o && "Remove conf/b.conf" in o, said (r));
    check ("…a changed file as updated, an added one as new", has_line (o, "Update\\s+conf/a\\.conf")
           && has_line (o, "New\\s+conf/n\\.conf") && !has_line (o, "New\\s+conf/a\\.conf"), said (r));
    check ("names what it would keep (a warning: stderr)", "Would keep your version of 1 file" in r.err_text, said (r));
    check ("says it changed nothing", "Dry run: nothing was changed" in o, said (r));
}

void interrupted (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "conf/b.conf", lines ("b"), "conf/c.conf", lines ("c")});
    var clean = hub.user ("clean");
    var cut = hub.user ("interrupted");
    hub.publish ("Several files", {"conf/a.conf", lines ("a2"), "conf/b.conf", null, "conf/c.conf", lines ("c2"),
                                   "conf/d.conf", lines ("d")});
    // an update cut off half way: some files written, HEAD not moved yet
    write_files (cut.root, {"conf/a.conf", lines ("a2"), "conf/b.conf", null});
    ran (clean.update (), 0, "a clean update finishes");
    ran (cut.update (), 0, "running it again finishes");
    check ("ends exactly like a clean update", cut.files () == clean.files () && cut.head () == clean.head ());
}

void shallow (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ("you", "1");   // like the ISO's copy
    var target = hub.publish ("Change", {"conf/a.conf", lines ("a2")});
    ran (you.update ());
    check ("updates", you.head () == target && you.text ("conf/a.conf") == lines ("a2"));
}

void never_fetched (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    foreach (var r in new string[] {"refs/remotes/origin/HEAD", "refs/remotes/origin/main"}) {   // like the ISO's seed
        string[] argv = GIT;
        foreach (var a in new string[] {"update-ref", "-d", "--no-deref", r})
            argv += a;
        run (argv, you.root, git_env ());
    }
    var target = hub.publish ("Change", {"conf/a.conf", lines ("a2")});
    ran (you.update ());
    check ("updates", you.head () == target);
}

void copy_tree (string from, string to) throws Error {
    var r = run ({"cp", "-a", from, to}, null, Environ.get ());
    if (r.code != 0)
        throw new TestError.FAILED ("cp: %s", r.err_text);
}

void not_a_clone (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var copy = base_dir + "/copy";
    copy_tree (hub.dev, copy);
    run ({"rm", "-rf", copy + "/.git"}, null, Environ.get ());
    install_bin (copy);
    var env = own_dirs (base_dir + "/copy-home");
    var r = run ({copy + "/bin/hyppuccin", "update"}, null, env);
    ran (r, 1, "refuses (exit 1)");
    check ("says it isn't a git clone", "isn't a git clone" in r.err_text, said (r));
}

/* The links that became copies, by what it printed (~ as the home folder). */
string named (string out_text, string phrase, string home) {
    var found = new GenericArray<string> ();
    foreach (var line in out_text.split ("\n")) {
        if (!(phrase in line))
            continue;
        string[] words = {};
        foreach (var piece in line.strip ().split (" "))
            if (piece != "")
                words += piece;
        var w = words.length > 1 ? words[1] : "";
        found.add (w.has_prefix ("~") ? home + w.substring (1) : w);
    }
    found.sort (strcmp);
    return string.joinv (" ", found.data);
}

void links (string base_dir) throws Error {
    string[] paths = {"conf/old.conf", "conf/edited.conf", "conf/stays.conf", "conf/yours-gone.conf", "conf/datafile",
                      "whole/init.lua", "whole/lua/a.lua", "partial/a.conf", "partial/b.conf", "mine/x.conf", "moved/a.conf",
                      "nested/sub/only.conf", "nested/keep.conf", "deep/sub/only.conf", "tidy/sub/only.conf"};
    string?[] files = {};
    foreach (var p in paths) {
        files += p;
        files += p + " v1\n";
    }
    var hub = new Hub (base_dir, files);
    var you = hub.user ();
    var cfg = you.get_env ("XDG_CONFIG_HOME"), data = you.get_env ("XDG_DATA_HOME");
    string[] made = {   // link, what it points at, whether it becomes a copy
        cfg + "/app/old.conf", "conf/old.conf", "yes",               // removed
        cfg + "/app/edited.conf", "conf/edited.conf", "",            // removed, but you edited it: it stays
        cfg + "/app/stays.conf", "conf/stays.conf", "",              // not removed
        cfg + "/app/yours-gone.conf", "conf/yours-gone.conf", "yes", // you deleted it, then hyppuccin did
        data + "/app/datafile", "conf/datafile", "yes",              // ~/.local/share too
        cfg + "/whole", "whole", "yes",                              // a whole folder removed
        cfg + "/partial", "partial", "",                             // one of two files removed
        cfg + "/mine", "mine", "",                                   // a file of yours is in it
        cfg + "/moved", "moved", "",                                 // a new file arrives in it
        cfg + "/nested-sub", "nested/sub", "yes",                    // emptied
        cfg + "/nested", "nested", "",                               // keep.conf stays
        cfg + "/deep", "deep", "yes",                                // emptied two folders down
        cfg + "/tidy", "tidy", "",                                   // an empty folder of yours is in it
        cfg + "/a/b/c/d/too-deep", "conf/old.conf", ""               // deeper than links are made: not looked at
    };
    for (var i = 0; i < made.length; i += 3) {
        mkdirs (Path.get_dirname (made[i]));
        FileUtils.symlink (you.path (made[i + 1]), made[i]);
    }
    write_file (you.path ("conf/edited.conf"), "my edit\n");
    FileUtils.unlink (you.path ("conf/yours-gone.conf"));
    write_file (you.path ("mine/notes.txt"), "my notes\n");
    mkdirs (you.path ("tidy/empty"));
    string?[] gone = {};
    foreach (var p in paths) {
        if (p == "conf/stays.conf" || p == "partial/b.conf" || p == "nested/keep.conf")
            continue;
        gone += p;
        gone += null;
    }
    gone += "moved/sub/new.conf";
    gone += "new\n";
    hub.publish ("Remove things", gone);
    var expected = new GenericArray<string> ();
    for (var i = 0; i < made.length; i += 3)
        if (made[i + 2] == "yes")
            expected.add (made[i]);
    expected.sort (strcmp);
    var want = string.joinv (" ", expected.data);
    var dry = you.update ({"--dry-run"});
    ran (dry, 0, "the dry run finishes");
    var predicted = named (dry.out_text, "would become your own copy", you.home);
    check ("the dry run predicts them", predicted == want, predicted);
    var r = you.update ();
    ran (r);
    var copies = named (r.out_text, "is now your own copy", you.home);
    check ("the update turns those into copies", copies == want, copies);
    var on_disk = new GenericArray<string> ();
    for (var i = 0; i < made.length; i += 3)
        if (!is_link (made[i]))
            on_disk.add (made[i]);
    on_disk.sort (strcmp);
    check ("on disk: those are copies, the rest still links", string.joinv (" ", on_disk.data) == want,
           string.joinv (" ", on_disk.data));
    check ("a folder copy has its files", read_file (cfg + "/whole/lua/a.lua") == "whole/lua/a.lua v1\n");
}

// ── Where updates come from: hyppuccin source ──

void source_says (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var r = you.source ();
    ran (r);
    check ("names where updates come from, and the branch", ("Updates come from " + Source.short (hub.bare)) in r.out_text
           && "main" in r.out_text, said (r));
    check ("…and how to go back to hyppuccin's own", Source.short (Source.REPO) in r.out_text && "--reset" in r.out_text, said (r));
    r = you.source ({"--nonsense"});
    ran (r, 2, "an unknown option: refuses (exit 2, as a mistake in the arguments)");
    r = you.source ({you.home + "/nothing-here"});
    ran (r, 1, "an address with nothing there: refuses (exit 1)");
    check ("…and says why, in git's words", "nothing-here" in r.err_text
           && "does not appear to be a git repository" in r.err_text, said (r));
    r = you.source ({hub.bare});
    ran (r, 0, "the same address again finishes");
    check ("…says so, and remembers nothing", "already come from" in r.out_text && !you.moved (), said (r));
}

void fork_ahead (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ("you", "1");   // like the ISO's copy
    var fork = new Hub.fork_of (hub, "fork");
    var target = fork.publish ("Fork change", {"conf/f.conf", "fork\n"}, "1.9");
    var r = you.source ({fork.bare});
    ran (r, 0, "hyppuccin source ADDRESS finishes");
    check ("says where updates come from now, and its version", ("Updates now come from " + Source.short (fork.bare)) in r.out_text
           && "hyppuccin 1.9" in r.out_text, said (r));
    check ("says it runs their code (a warning: stderr)", "Follow only someone you trust" in r.err_text, said (r));
    check ("the clone follows it", you.config ("remote.origin.url") == fork.bare);
    check ("…and nothing else changed yet", you.head () == hub.head () && !exists (you.path ("conf/f.conf")));
    r = you.update ();
    ran (r);
    check ("the update says it's switching", ("Switching to " + Source.short (fork.bare)) in r.out_text, said (r));
    check ("…lists what the fork has", "Fork change" in r.out_text, said (r));
    check ("…and brings it", you.head () == target && exists (you.path ("conf/f.conf")));
    check ("…then forgets where it came from", !you.moved ());
}

void fork_behind (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "conf/m.conf", lines ("m")});
    var first = hub.head ();
    var you = hub.user ();
    hub.publish ("Official fix", {"conf/a.conf", lines ("a2")});
    ran (you.update (), 0, "the official update finishes");
    var fork = new Hub.fork_of (hub, "spin", first);   // made before that fix
    var target = fork.publish ("Spin change", {"conf/s.conf", "spin\n"}, "1.8-spin");
    write_file (you.path ("conf/m.conf"), edit (lines ("m"), 2, "my line 2"));
    ran (you.source ({fork.bare}), 0, "hyppuccin source finishes");
    var r = you.update ();
    ran (r, 0, "the update finishes: the official commit isn't yours");
    check ("lists what only the spin has", "Spin change" in r.out_text && !("Official fix" in r.out_text), said (r));
    check ("says what the spin doesn't have", "doesn't have 1 of the changes" in r.out_text, said (r));
    check ("your files follow the spin", you.head () == target && you.text ("conf/a.conf") == lines ("a")
           && exists (you.path ("conf/s.conf")));
    check ("your edit stays", "my line 2" in you.text ("conf/m.conf"));
    check ("then it forgets where it came from", !you.moved ());
    r = you.update ();
    ran (r, 0, "the next update finishes");
    check ("…up to date", "up to date" in r.out_text, said (r));
}

void spin_from_scratch (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    var spin = new Hub (base_dir, {"conf/a.conf", lines ("spin a")}, "spin", "My spin 1.0");
    git (spin.dev, {"push", "-q", "origin", "main:stable"});
    var stable = spin.head ();
    spin.publish ("Not ready yet", {"conf/b.conf", "b\n"}, "2.0");   // main only
    ran (you.source ({spin.bare, "stable"}), 0, "hyppuccin source ADDRESS BRANCH finishes");
    check ("follows that branch", you.config ("branch.main.merge") == "refs/heads/stable");
    var r = you.update ();
    ran (r, 0, "the update finishes: none of its history is shared");
    check ("lists the spin's commits", "My spin 1.0" in r.out_text, said (r));
    check ("brings that branch", you.head () == stable && you.text ("conf/a.conf") == lines ("spin a")
           && !exists (you.path ("conf/b.conf")));
}

void own_commits_moved (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "conf/m.conf", lines ("m")});
    var first = hub.head ();
    var you = hub.user ();
    hub.publish ("Official fix", {"conf/a.conf", lines ("a2")});
    ran (you.update (), 0, "the official update finishes");
    write_file (you.path ("conf/m.conf"), edit (lines ("m"), 2, "my line 2"));
    git (you.root, {"commit", "-qam", "My change"});
    var fork = new Hub.fork_of (hub, "spin", first);
    fork.publish ("Spin change", {"conf/s.conf", "spin\n"});
    ran (you.source ({fork.bare}), 0, "hyppuccin source finishes");
    var before = you.files ();
    var head = you.head ();
    var r = you.update ();
    ran (r, 1, "the update refuses (exit 1)");
    check ("lists only your commit, above the error (both on stderr)", "My change" in r.err_text
           && !("Official fix" in r.out_text + r.err_text) && "1 commit of your own" in r.err_text, said (r));
    check ("changes nothing", you.files () == before && you.head () == head);
    var fix = "";
    foreach (var line in r.err_text.split ("\n")) {
        var i = line.index_of (" rebase ");
        if (i >= 0) {
            fix = line.substring (i + 8);
            break;
        }
    }
    check ("says how to keep it", fix.has_prefix ("--autostash --onto"), said (r));
    if (fix != "") {
        string[] args = {"rebase", "-q"};
        foreach (var w in fix.strip ().split (" "))
            args += w;
        git (you.root, args);
        r = you.update ();
        ran (r, 0, "after that git command, the update finishes");
        var log = git (you.root, {"log", "--format=%s"});
        check ("your commit is on top of the spin", log.has_prefix ("My change\nSpin change"), log);
    }
}

void your_fork (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ("you", "1");   // like the ISO's copy
    var fork = new Hub.fork_of (hub, "yours");
    ran (you.source ({fork.bare}), 0, "hyppuccin source YOUR_FORK finishes");
    var mine = edit (lines ("a"), 2, "my line 2");
    write_file (you.path ("conf/a.conf"), mine);
    git (you.root, {"add", "conf/a.conf"});
    git (you.root, {"commit", "-qm", "My change"});
    git (you.root, {"push", "-q"});
    check ("git push goes to your fork", git (fork.bare, {"rev-parse", "main"}) == you.head ());
    var r = you.update ();
    ran (r);
    check ("…which is then up to date, and done switching", "up to date" in r.out_text && !you.moved (), said (r));
    hub.publish ("Official fix", {"conf/b.conf", lines ("b")});
    git (fork.dev, {"pull", "-q", "--no-rebase", "origin", "main"});                  // Sync fork: your commits,
    git (fork.dev, {"pull", "-q", "--no-rebase", "--no-edit", hub.bare, "main"});     // hyppuccin's new ones,
    git (fork.dev, {"push", "-q", "origin", "main"});                                 // into your fork
    r = you.update ();
    ran (r, 0, "the update after Sync fork finishes");
    check ("brings hyppuccin's new version", "Official fix" in r.out_text && you.text ("conf/b.conf") == lines ("b"), said (r));
    check ("your change stays", you.text ("conf/a.conf") == mine && you.head () == fork.head ());
}

void going_back (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var fork = new Hub.fork_of (hub, "fork");
    fork.publish ("Fork change", {"conf/f.conf", "fork\n"});
    var other = new Hub.fork_of (hub, "other");
    ran (you.source ({fork.bare}), 0, "to a fork finishes");
    ran (you.source ({other.bare}), 0, "to another before updating finishes");
    check ("remembers where the files came from", you.config ("hyppuccin.movedFrom") == hub.bare + " main",
           you.config ("hyppuccin.movedFrom"));
    ran (you.source ({hub.bare}), 0, "back again finishes");
    check ("back where it came from: it forgets the move", !you.moved ());
    var r = you.update ();
    ran (r);
    check ("…and is up to date", "up to date" in r.out_text && !("Switching" in r.out_text), said (r));
}

void back_to_official (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var fork = new Hub.fork_of (hub, "fork");
    git (fork.dev, {"push", "-q", "origin", "main:stable"});
    var you = hub.user ();
    // git reads the stand-in GitHub in place of hyppuccin's own address
    write_file (you.home + "/.gitconfig", "[url \"%s\"]\n\tinsteadOf = %s\n".printf (hub.bare, Source.REPO));
    ran (you.source ({fork.bare, "stable"}), 0, "to a fork's branch finishes");
    var r = you.source ({"--reset"});
    ran (r, 0, "hyppuccin source --reset finishes");
    check ("updates come from hyppuccin's own repository and its branch again", you.config ("remote.origin.url") == Source.REPO
           && you.config ("branch.main.merge") == "refs/heads/main",
           you.config ("remote.origin.url") + " " + you.config ("branch.main.merge"));
    git (hub.dev, {"push", "-q", "origin", "main:dev"});
    ran (you.source ({Source.REPO, "dev"}), 0, "to another branch of hyppuccin's own finishes");
    r = you.source ({"--reset"});
    check ("--reset from another branch of hyppuccin's own goes back to its main one", r.code == 0
           && you.config ("branch.main.merge") == "refs/heads/main", said (r) + you.config ("branch.main.merge"));
    var target = hub.publish ("Official fix", {"conf/b.conf", lines ("b")});
    ran (you.update (), 0, "the update after it finishes");
    check ("…and brings its new version", you.head () == target && you.text ("conf/b.conf") == lines ("b"));
}

/* A clone whose branch follows nothing, or that's on no branch. */
void follows_nothing (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var head = you.head ();
    hub.publish ("Change", {"conf/a.conf", lines ("a")});
    git (you.root, {"config", "--unset", "branch.main.merge"});
    var r = you.update ();
    ran (r, 1, "a branch that follows no branch: refuses (exit 1)");
    check ("…says so, and changes nothing", "doesn't follow a repository" in r.err_text && you.head () == head, said (r));
    git (you.root, {"config", "branch.main.merge", "refs/heads/main"});
    git (you.root, {"checkout", "-q", "--detach"});
    r = you.update ();
    ran (r, 1, "no branch at all: refuses (exit 1)");
    check ("…says so, and changes nothing either", "isn't on a branch" in r.err_text && you.head () == head, said (r));
}

void not_hyppuccin (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var other = base_dir + "/other";
    git (base_dir, {"init", "-q", other});
    write_file (other + "/README.md", "something else\n");
    git (other, {"add", "-A"});
    git (other, {"commit", "-qm", "Something else"});
    var before = you.config ("remote.origin.url");
    var r = you.source ({other});
    ran (r, 1, "a repository without hyppuccin: refuses (exit 1)");
    check ("…says so", "doesn't look like hyppuccin" in r.err_text, said (r));
    r = you.source ({base_dir + "/nothing-here.git"});
    ran (r, 1, "an address that doesn't answer: refuses (exit 1)");
    check ("…says so", "Couldn't read" in r.err_text, said (r));
    check ("…and nothing changed", you.config ("remote.origin.url") == before && !you.moved ());
}

void bootstrap (string base_dir) throws Error {
    // from before hyppuccin had an updater: the update brings it (bin/hyppuccin is built, as
    // install.sh leaves it)
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")}, "github", "hyppuccin 1.8", false);
    var you = hub.user ();
    var target = hub.publish ("hyppuccin update", {"hyppuccin.vala", UPDATER, "conf/a.conf", lines ("a2")});
    git (you.root, {"fetch", "-q"});
    var r = run ({"./bin/hyppuccin", "update"}, you.root, you.env);
    ran (r);
    check ("updates", you.head () == target && you.text ("conf/a.conf") == lines ("a2"));
}

// ── What the move to Vala added ──

/* A project that builds: a Makefile (as hyppuccin's: `  valac  bin/NAME`, a program
 * replaced only when it builds) with bin/x from x.vala, and bin/hyppuccin, which the
 * build makes a stand-in that notes it ran and then runs the real one: the second half
 * of an update runs from what was just built. */
const string MAKEFILE = """all: bin/x bin/hyppuccin

bin/x: x.vala Makefile
	@mkdir -p bin build
	@echo "  valac  bin/x"
	@echo "make bin/x" >> "$$HOME/../calls.log"
	@valac -X -w -d build -o $(CURDIR)/bin/x x.vala

bin/hyppuccin: x.vala Makefile
	@echo "  valac  bin/hyppuccin"
	@printf '#!/bin/sh\necho "new hyppuccin $$*" >> "$$HOME/../calls.log"\nexec $(CURDIR)/build/real-hyppuccin "$$@"\n' > bin/hyppuccin.new
	@chmod +x bin/hyppuccin.new && mv bin/hyppuccin.new bin/hyppuccin
""";

string x_vala (string said_text) {
    return "int main () {\n    print (\"%s\\n\");\n    return 0;\n}\n".printf (said_text);
}

/* A user of a project that builds, built once (make), with the stand-ins noting in calls.log. */
User built_user (Hub hub, string name) throws Error {
    var you = hub.user (name);
    uint8[] data;
    FileUtils.get_data (Path.build_filename (tree, "bin/hyppuccin"), out data);
    mkdirs (you.path ("build"));
    FileUtils.set_data (you.path ("build/real-hyppuccin"), data);
    FileUtils.chmod (you.path ("build/real-hyppuccin"), 0755);
    var r = run ({"make", "-s", "bin/x"}, you.root, you.env);
    if (r.code != 0)
        throw new TestError.FAILED ("make: %s", r.err_text);
    FileUtils.unlink (you.dir + "/calls.log");
    you.set_env ("HYPRLAND_INSTANCE_SIGNATURE", "update-test");   // its reloads go to the stand-ins
    return you;
}

string program_says (User you) {
    try {
        return run ({you.path ("bin/x")}, null, you.env).out_text.strip ();
    } catch (Error e) {
        return "(didn't run)";
    }
}

/* PATH without valac: every program of PATH's folders but valac's, linked into one folder,
 * after the stand-ins. */
string path_without (string name, string[] also = {}) throws Error {
    var dir = Path.build_filename (tmp, "no-" + name);
    if (is_dir (dir))
        return stand_ins + ":" + dir;
    mkdirs (dir);
    foreach (var folder in (Environment.get_variable ("PATH") ?? "/usr/bin").split (":")) {
        foreach (var n in names_in (folder)) {
            var skip = n == name || n.has_prefix (name + "-");
            foreach (var a in also)
                skip = skip || n == a;
            var link = Path.build_filename (dir, n);
            if (!skip && !lexists (link))
                FileUtils.symlink (Path.build_filename (folder, n), link);
        }
    }
    return stand_ins + ":" + dir;
}

int index_in (string[] items, string item) {
    for (var i = 0; i < items.length; i++)
        if (items[i] == item)
            return i;
    return -1;
}

void builds (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"Makefile", MAKEFILE, "mk/x.mk", "# x\n", "x.vala", x_vala ("v1"), "desktop/x.css", "a\n"});
    var you = built_user (hub, "you");
    check ("the clone is built before the update", program_says (you) == "v1", program_says (you));
    hub.publish ("A new program", {"x.vala", x_vala ("v2"), "desktop/x.css", "b\n"}, "3.0");
    var r = you.update ();
    ran (r);
    check ("the new program is built", program_says (you) == "v2", program_says (you));
    var calls = read_file (you.dir + "/calls.log").strip ().split ("\n");
    var made = index_in (calls, "make bin/x"), finish = -1, applied = index_in (calls, "rice apply"),
        reloaded = index_in (calls, "desktop reload");
    for (var i = 0; i < calls.length; i++)
        if (calls[i].has_prefix ("new hyppuccin update --finish "))
            finish = i;
    check ("it builds before anything reloads: make, then rice apply, then the desktop's reload",
           made >= 0 && applied > made && reloaded > applied, string.joinv (" / ", calls));
    check ("…and the rest runs from what it just built (the new bin/hyppuccin)", finish > made && finish < applied,
           string.joinv (" / ", calls));
    check ("a step of its own: Files 1/3, Build 2/3, Theme 3/3", has_line (r.out_text, "^\\S+\\s+Files\\s+1/3$")
           && has_line (r.out_text, "^\\S+\\s+Build\\s+2/3$") && has_line (r.out_text, "^\\S+\\s+Theme\\s+3/3$"), said (r));
    check ("quiet: one line for what it built", "Built 2 programs" in r.out_text && !("valac" in r.out_text), r.out_text);
    check ("make's output is in the log", "$ make -j" in you.log () && "  valac  bin/x" in you.log (), you.log ());
    check ("it reloads as before, with the programs' names", "Reloaded desktop and notifications" in r.out_text, said (r));
    r = you.update ({"--verbose"});
    check ("the next update has nothing to build", r.code == 0 && !("Build" in r.out_text), said (r));
    hub.publish ("A newer program", {"x.vala", x_vala ("v3")});
    r = you.update ({"-v"});
    check ("with -v each program it built has its line", r.code == 0 && "Built bin/x" in r.out_text, said (r));
    // a change that isn't to the sources: no build step
    hub.publish ("Words", {"README.md", "words\n"}, "3.1");
    FileUtils.unlink (you.dir + "/calls.log");
    r = you.update ();
    check ("an update without new sources doesn't build (Theme 2/2)", r.code == 0 && !("make" in read_file (you.dir + "/calls.log"))
           && has_line (r.out_text, "^\\S+\\s+Theme\\s+2/2$"), said (r));
}

/* bin/NAME of the clone: a copy of sleep, written as make writes (a new file, then in place). */
void put_program (User you, string name) throws Error {
    uint8[] data;
    FileUtils.get_data (Environment.find_program_in_path ("sleep"), out data);
    var path = you.path ("bin/" + name);
    FileUtils.set_data (path + ".new", data);
    FileUtils.chmod (path + ".new", 0755);
    FileUtils.rename (path + ".new", path);
}

/* bin/NAME started, as the desktop runs from there; back once it runs as that file. */
Pid start (User you, string name) throws Error {
    var path = you.path ("bin/" + name);
    Pid pid;
    Process.spawn_async (null, {path, "60"}, null, SpawnFlags.DO_NOT_REAP_CHILD, null, out pid);
    for (var i = 0; i < 200; i++) {
        try {
            if (FileUtils.read_link ("/proc/%d/exe".printf ((int) pid)) == path)
                break;
        } catch (FileError e) {}
        Thread.usleep (10000);
    }
    return pid;
}

void stop (Pid pid) {
    Posix.kill (pid, Posix.Signal.TERM);
    int status;
    Posix.waitpid (pid, out status, 0);
    Process.close_pid (pid);
}

void rebuilt (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    you.set_env ("HYPRLAND_INSTANCE_SIGNATURE", "update-test");   // its reloads go to the stand-ins
    Pid[] running = {};
    try {
        put_program (you, "desktop-shell");
        put_program (you, "notifications");
        running += start (you, "desktop-shell");
        running += start (you, "notifications");
        // a build: new files in bin/, while the old ones run on (bin/notifications is the
        // stand-in again, which notes its reload)
        put_program (you, "desktop-shell");
        write_file (you.path ("bin/notifications.new"), note ("notifications"), 0755);
        FileUtils.rename (you.path ("bin/notifications.new"), you.path ("bin/notifications"));
        hub.publish ("Words", {"README.md", "words\n"}, "1.9");
        var r = you.update ();
        ran (r);
        var calls = read_file (you.dir + "/calls.log");
        check ("programs a build replaced are reloaded, though nothing in desktop/ changed",
               "desktop reload" in calls && "notifications reload" in calls
               && "Reloaded desktop and notifications" in r.out_text, calls + said (r));

        foreach (var pid in running)
            stop (pid);
        running = {};
        running += start (you, "desktop-shell");   // the desktop as built
        FileUtils.unlink (you.dir + "/calls.log");
        hub.publish ("More words", {"README.md", "more words\n"}, "1.91");
        r = you.update ();
        ran (r);
        calls = exists (you.dir + "/calls.log") ? read_file (you.dir + "/calls.log") : "";
        check ("…and a program that runs as built isn't", !("desktop reload" in calls) && !("notifications reload" in calls),
               calls + said (r));
    } finally {
        foreach (var pid in running)
            stop (pid);
    }
}

void no_valac (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"Makefile", MAKEFILE, "x.vala", x_vala ("v1")});
    var you = built_user (hub, "you");
    hub.publish ("A new program", {"x.vala", x_vala ("v2")}, "3.0");
    you.set_env ("PATH", path_without ("valac"));
    var r = you.update ();
    ran (r, 0, "finishes without valac");
    check ("nothing is built, and the old program stays", program_says (you) == "v1"
           && !("make" in read_file (you.dir + "/calls.log")) && !("Build" in r.out_text), said (r));
    check ("it's on the to-do list: install.sh installs what building takes (under the warning: stderr)",
           "To finish, run in a terminal:" in r.err_text
           && has_line (r.err_text, "^\\s+~/\\.hyppuccin/install\\.sh.*   new programs to build, and it installs valac and make first$"),
           said (r));
    check ("the steps are the usual two", has_line (r.out_text, "^\\S+\\s+Theme\\s+2/2$"), said (r));
    hub.publish ("More", {"x.vala", x_vala ("v3")}, "3.1");
    you.set_env ("PATH", path_without ("make"));
    r = you.update ();
    check ("…and without make", r.code == 0 && "it installs valac and make first" in r.err_text && program_says (you) == "v1",
           said (r));
}

void build_fails (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"Makefile", MAKEFILE, "x.vala", x_vala ("v1")});
    var you = built_user (hub, "you");
    var target = hub.publish ("A broken program", {"x.vala", "int main () { this is not Vala }\n"}, "3.0");
    var r = you.update ();
    ran (r, 1, "a failed build: exit 1, as a failed rice apply");
    check ("the old program stays", program_says (you) == "v1", program_says (you));
    check ("it says make failed, with make's last lines (stderr)", "make failed (above)" in r.err_text
           && "error" in r.err_text, said (r));
    check ("…and what to do", "hyppuccin 3.0 is in, but its new programs aren't built. Fix what make says above, then build them: make -C ~/.hyppuccin"
           in r.err_text, said (r));
    check ("the files are in all the same", you.head () == target, said (r));
    var calls = read_file (you.dir + "/calls.log");
    check ("the rest of the update ran from the old program (nothing new to run)", !("new hyppuccin" in calls)
           && "rice apply" in calls, calls);
}

void built_folders (string base_dir) throws Error {
    // hyppuccin's history tracking something in bin/ or build/ by mistake: still not one of the project's files
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "bin/tracked", "old\n", "build/tracked.c", "old\n"});
    var you = hub.user ();
    write_file (you.path ("bin/tracked"), "built here\n");
    write_file (you.path ("build/tracked.c"), "built here\n");
    write_file (you.path ("build/x/x.c"), "built\n");
    hub.publish ("Built folders", {"conf/a.conf", lines ("a2"), "bin/tracked", null, "build/tracked.c", "new\n",
                                   "bin/new", "new\n", "build/new.c", "new\n"});
    var bin_before = tree_of (you.path ("bin")) + read_file (you.path ("bin/tracked"));
    var build_before = tree_of (you.path ("build")) + read_file (you.path ("build/tracked.c"));
    var dry = you.update ({"--dry-run"});
    ran (dry, 0, "the dry run finishes");
    check ("the dry run lists none of them", !("bin/" in dry.out_text + dry.err_text) && !("build/" in dry.out_text + dry.err_text)
           && "Would update 2 files" in dry.out_text, said (dry));
    var r = you.update ();
    ran (r);
    check ("bin/ and build/ are left as they are: nothing removed, added or rewritten",
           tree_of (you.path ("bin")) + read_file (you.path ("bin/tracked")) == bin_before
           && tree_of (you.path ("build")) + read_file (you.path ("build/tracked.c")) == build_before,
           tree_of (you.path ("bin")) + " | " + tree_of (you.path ("build")));
    check ("…never set aside or listed", !exists (you.backup ("yours", "bin")) && !exists (you.backup ("hyppuccin", "bin"))
           && !exists (you.backup ("yours", "build")) && !exists (you.backup ("hyppuccin", "build"))
           && !has_line (you.log (), "(bin|build)/(tracked|new|x)"), you.log ());
    check ("the rest updates", you.text ("conf/a.conf") == lines ("a2"), said (r));
}

// ── Nothing lost, nothing left half done ──

/* Paths that change their kind: a file of yours where a new folder comes, and files,
 * folders and links hyppuccin turned into one another. */
void kinds (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "tofolder", "a file\n", "edited", lines ("e"),
                                  "tofile/x.conf", "x\n", "tofile/sub/y.conf", "y\n", "busy/x.conf", "x\n",
                                  "real/r.conf", "r\n", "tolink/z.conf", "z\n"});
    FileUtils.symlink ("real", hub.dev + "/unlink");
    git (hub.dev, {"add", "-A"});
    git (hub.dev, {"commit", "-q", "--amend", "--no-edit"});
    git (hub.dev, {"push", "-q", "-f", "origin", "main"});
    var you = hub.user ();
    write_file (you.path ("extras"), "a file of my own\n");
    write_file (you.path ("edited"), edit (lines ("e"), 2, "my line 2"));
    write_file (you.path ("busy/mine.conf"), "mine\n");
    DirUtils.create_with_parents (you.get_env ("XDG_CONFIG_HOME"), 0755);
    FileUtils.symlink (you.path ("tofile"), you.get_env ("XDG_CONFIG_HOME") + "/tofile");
    foreach (var p in new string[] {"tofolder", "edited", "tofile/x.conf", "tofile/sub/y.conf", "tofile/sub", "tofile",
                                    "busy/x.conf", "busy", "tolink/z.conf", "tolink", "unlink"})
        FileUtils.remove (Path.build_filename (hub.dev, p));
    FileUtils.symlink ("real", hub.dev + "/tolink");
    var target = hub.publish ("Kinds", {"conf/a.conf", lines ("a2"), "extras/new.conf", "new\n", "tofolder/n.conf", "n\n",
                                        "edited/n.conf", "n\n", "tofile", "now a file\n", "busy", "now a file\n",
                                        "unlink/r.conf", "r\n", "zz.conf", "last\n"});
    var before = you.files ();
    var dry = you.update ({"--dry-run"});
    ran (dry, 0, "the dry run finishes");
    check ("…says what's in the way, and changes nothing", "extras/new.conf (a file of yours is in the way)" in dry.err_text
           && you.files () == before, said (dry));
    check ("…and doesn't take a link to what stays for one that breaks", !("would become your own copy" in dry.out_text), said (dry));
    var r = you.update ();
    ran (r);
    check ("a file of yours where a new folder comes stays", you.text ("extras") == "a file of my own\n", you.files ());
    check ("…and hyppuccin's is set aside", read_file (you.backup ("hyppuccin", "extras/new.conf")) == "new\n");
    check ("a file you edited that became a folder stays, with hyppuccin's set aside",
           "my line 2" in you.text ("edited") && read_file (you.backup ("hyppuccin", "edited/n.conf")) == "n\n", said (r));
    check ("a file you never changed becomes the folder", you.text ("tofolder/n.conf") == "n\n", you.files ());
    check ("a folder you never changed becomes the file", !is_dir (you.path ("tofile"))
           && you.text ("tofile") == "now a file\n", you.files ());
    check ("…but one with a file of yours in it stays", you.text ("busy/mine.conf") == "mine\n"
           && "busy (a folder of yours is in the way)" in r.err_text, said (r));
    check ("a folder becomes a link", is_link (you.path ("tolink")), you.files ());
    check ("a link becomes a folder, and what it pointed at stays", !is_link (you.path ("unlink"))
           && you.text ("unlink/r.conf") == "r\n" && you.text ("real/r.conf") == "r\n", you.files ());
    check ("the rest is in", you.text ("zz.conf") == "last\n" && you.head () == target, said (r));
}

/* A project file you made a link (to your dotfiles, say) stays one. */
void your_links (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"desktop/apps.txt", "kitty\nfirefox\n", "conf/x.sh", "echo x\n"});
    var you = hub.user ();
    var dots = you.home + "/dots";
    string[] linked = {"rice.toml", "desktop/apps.txt", "conf/x.sh"};
    foreach (var p in linked) {
        var mine = Path.build_filename (dots, Path.get_basename (p));
        write_file (mine, you.text (p) + "# mine\n");
        FileUtils.unlink (you.path (p));
        FileUtils.symlink (mine, you.path (p));
    }
    hub.publish ("All three", {"rice.toml", RICE_TOML.replace ("weight = 500", "weight = 400"),
                               "desktop/apps.txt", "kitty\nfirefox\nvlc\n", "+x conf/x.sh", "echo x\n"});
    var r = you.update ();
    ran (r);
    foreach (var p in linked)
        check ("%s stays your link, and what it points at stays yours".printf (p), is_link (you.path (p))
               && you.text (p).has_suffix ("# mine\n") && "%s (yours is a link)".printf (p) in r.err_text, said (r));
    check ("hyppuccin's versions are set aside", "vlc" in read_file (you.backup ("hyppuccin", "desktop/apps.txt")));
}

/* A program of the clone's bin/ that stops hyppuccin dead, once (a closed terminal, a
 * power cut), then works like the stand-in. */
void put_killer (User you, string path, string name) throws Error {
    write_file (path, "#!/bin/sh\nif [ ! -e \"$HOME/../killed\" ]; then : > \"$HOME/../killed\"; kill -9 $PPID; exit 1; fi\n"
                      + note (name).substring (10), 0755);
}

void cut_in_theme (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/old.conf", "old\n"});
    var you = hub.user ();
    var link = you.get_env ("XDG_CONFIG_HOME") + "/old.conf";
    FileUtils.symlink (you.path ("conf/old.conf"), link);
    write_file (you.path ("rice.toml"), RICE_TOML + "\n[keybinds]\n\"SUPER + Q\" = \"SUPER + X\"\n");
    put_killer (you, you.path ("bin/rice"), "rice");
    hub.publish ("Remove a file", {"conf/old.conf", null}, "2.1");
    var r = you.update ();
    check ("stopped while it draws the theme", r.code != 0, said (r));
    r = you.update ({"--check"});
    ran (r, 10, "--check says there's something to do (exit 10)");
    var before = you.files ();
    r = you.update ({"--dry-run"});
    check ("--dry-run says so too, and changes nothing", r.code == 0 && "The last update isn't finished" in r.err_text
           && you.files () == before, said (r));
    r = you.update ();
    ran (r, 0, "running it again finishes");
    check ("…drawing the theme", "rice apply" in read_file (you.dir + "/calls.log"), said (r));
    check ("…and the rest is as it should be", read_file (link) == "old\n" && "close_window" in you.text ("rice.toml"), said (r));
    FileUtils.unlink (you.dir + "/calls.log");
    r = you.update ();
    check ("then it's up to date, with nothing left to do", r.code == 0 && "up to date" in r.out_text
           && !exists (you.dir + "/calls.log"), said (r));
}

/* rice apply can't draw the theme: the files are in, and it says what's left. */
void apply_fails (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    write_file (you.path ("bin/rice"), note ("rice", 1, "echo 'no such theme'\n"), 0755);
    var target = hub.publish ("Words", {"README.md", "words\n"});
    var r = you.update ();
    ran (r, 1, "exit 1");
    check ("it says rice apply failed, with what that said (stderr)", "rice apply failed (above)" in r.err_text
           && "no such theme" in r.err_text, said (r));
    check ("…and what to do", "hyppuccin 1.9 is in, but it isn't drawn in your theme yet. Fix what rice apply says above, "
           + "then run rice apply again." in r.err_text && !("hyppuccin is up to date" in r.out_text), said (r));
    check ("the files are in", you.head () == target && you.text ("README.md") == "words\n");
}

/* A git that sends hyppuccin a Ctrl + C (SIGINT) as it runs the subcommand named, then does it. */
string git_with_interrupt (string dir, string subcommand) throws Error {
    write_file (dir + "/git", "#!/bin/sh\ncase \" $* \" in *' %s '*) kill -INT $PPID;; esac\nexec '%s' \"$@\"\n".printf (
                    subcommand, Environment.find_program_in_path ("git")), 0755);
    return dir;
}

void ctrl_c (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    var path = you.get_env ("PATH");
    var target = hub.publish ("Change", {"conf/a.conf", lines ("a2")});
    var before = you.files ();
    var head = you.head ();
    you.set_env ("PATH", git_with_interrupt (base_dir + "/at-first", "update-ref --stdin") + ":" + path);
    var r = you.update ();
    check ("before the first file: it stops there and says how to go on (exit 1)", r.code == 1
           && "The update was interrupted. Run hyppuccin update again to finish it." in r.err_text, said (r));
    check ("…with no file written, and the old version still", you.files () == before && you.head () == head);
    you.set_env ("PATH", git_with_interrupt (base_dir + "/at-last", "reset") + ":" + path);
    r = you.update ();
    check ("after the last file: it stops too, before the theme", r.code == 1 && "The update was interrupted" in r.err_text
           && you.head () == target && !("rice apply" in read_file (you.dir + "/calls.log")), said (r));
    you.set_env ("PATH", path);
    r = you.update ();
    ran (r, 0, "running it again finishes");
    check ("…with the files in and the theme drawn", you.text ("conf/a.conf") == lines ("a2")
           && "rice apply" in read_file (you.dir + "/calls.log"), said (r));
}

void cut_in_build (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"Makefile", MAKEFILE, "x.vala", x_vala ("v1")});
    var you = built_user (hub, "you");
    var bins = base_dir + "/killer";
    put_killer (you, bins + "/make", "make");
    var path = you.get_env ("PATH");
    hub.publish ("A new program", {"x.vala", x_vala ("v2")}, "3.0");
    you.set_env ("PATH", bins + ":" + path);
    var r = you.update ();
    check ("stopped while it builds", r.code != 0 && program_says (you) == "v1", said (r));
    you.set_env ("PATH", path);
    hub.publish ("More", {"README.md", "more\n"}, "3.1");   // nothing to build in this one
    r = you.update ();
    ran (r, 0, "the next update finishes");
    check ("…and builds what the stopped one brought", program_says (you) == "v2", said (r));
}

/* Stopped while the files are written, by a folder it can't write in: what the first run
 * already did is read as such by the second. */
void cut_in_files (string base_dir) throws Error {
    if (Posix.getuid () == 0) {
        print ("# %s: not checked, as root writes in any folder\n", group);
        return;
    }
    var before = RICE_TOML + "\n[nvim]\nnotes = \"~/Notes\"\n";
    var after = RICE_TOML.replace ("weight = 500", "weight = 400") + "\n[nvim]\n\n[notes]\nfolder = \"~/Notes\"\n";
    var hub = new Hub (base_dir, {"rice.toml", before, "rofi/apps.txt", OLD_LIST, "zz/z.conf", "z1\n", "conf/a.conf", lines ("a")});
    var you = hub.user ();
    write_file (you.path ("rice.toml"), before.replace ("~/Notes", "~/Mine"));
    var target = hub.publish ("3.0", {"rice.toml", after, "rofi/apps.txt", null, "desktop/apps.txt", NEW_LIST,
                                      "conf/a.conf", edit (lines ("a"), 3, "two"), "zz/z.conf", "z2\n"}, "3.0");
    FileUtils.chmod (you.path ("zz"), 0555);
    var head = you.head ();
    var r = you.update ();
    FileUtils.chmod (you.path ("zz"), 0755);
    check ("a folder it can't write in stops it, saying which, and the version stays the old one",
           r.code == 1 && "Couldn't write ~/.hyppuccin/zz/" in r.err_text && "permission denied" in r.err_text
           && you.head () == head, said (r));
    check ("…in its log too", "Couldn't write ~/.hyppuccin/zz/" in you.log (), you.log ());
    Thread.usleep (1100000);   // the next run's folder is named after its second
    hub.publish ("3.1", {"conf/a.conf", edit (lines ("a"), 3, "three"),
                         "rice.toml", after.replace ("weight = 400", "weight = 450")}, "3.1");
    r = you.update ();
    ran (r, 0, "running it again finishes");
    check ("…the version it had begun", you.head () == target && you.text ("zz/z.conf") == "z2\n", said (r));
    check ("…and says there's a newer one", "hyppuccin 3.1 is out too" in r.out_text, said (r));
    check ("the app list hyppuccin brought stays", you.text ("desktop/apps.txt") == NEW_LIST, said (r));
    check ("your notes folder still moves", "folder = \"~/Mine\"" in you.text ("rice.toml"), you.text ("rice.toml"));
    r = you.update ();
    ran (r, 0, "the one after that finishes");
    check ("what the stopped update wrote isn't taken for your edits", "three" in you.text ("conf/a.conf")
           && "weight = 450" in you.text ("rice.toml"), you.text ("rice.toml") + said (r));
}

/* A disk with no room left (here: no file may grow past 20 KB). */
void full_disk (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/big.conf", lines ("small")});
    var you = hub.user ();
    var big = lines ("big", 5000);
    hub.publish ("A big file", {"conf/big.conf", big});
    var head = you.head ();
    var r = run ({"bash", "-c", "trap '' XFSZ; ulimit -f 20; exec \"$0\" update", you.path ("bin/hyppuccin")}, you.home, you.env);
    check ("it stops, saying what it couldn't write", r.code == 1 && "Couldn't write ~/.hyppuccin/conf/" in r.err_text, said (r));
    check ("the file is still the old one, whole, and no piece of the new one is left",
           you.text ("conf/big.conf") == lines ("small") && names_in (you.path ("conf")).length == 1 && you.head () == head,
           string.joinv (" ", names_in (you.path ("conf"))));
    ran (you.update (), 0, "with room again, it finishes");
    check ("…and the file is in", you.text ("conf/big.conf") == big);
}

/* A file you edited that isn't text (its NUL further in than git looks) is never merged. */
void not_text (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/data", lines ("d", 2000)});
    var you = hub.user ();
    var mine = new ByteArray ();
    mine.append (edit (lines ("d", 2000), 2, "my line 2").data);
    mine.append ({0});
    FileUtils.set_data (you.path ("conf/data"), mine.data);
    var theirs = edit (lines ("d", 2000), 1000, "hyppuccin line 1000");
    hub.publish ("Change line 1000", {"conf/data", theirs});
    var r = you.update ();
    ran (r);
    uint8[] now;
    FileUtils.get_data (you.path ("conf/data"), out now);
    check ("it stays as it is, and it says why", new Bytes (now).compare (new Bytes (mine.data)) == 0
           && "you changed it, and it isn't text" in r.err_text, said (r));
    check ("…and hyppuccin's is set aside", read_file (you.backup ("hyppuccin", "conf/data")) == theirs);
}

/* A file of yours that hyppuccin draws from now on is set aside before it's drawn over. */
void now_drawn (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"app/x.conf", lines ("x"), "app/same.conf", lines ("s")});
    var you = hub.user ();
    write_file (you.path ("app/x.conf"), lines ("mine"));
    write_file (you.path ("app/y.conf"), "my own\n");
    hub.publish ("Drawn now", {"app/x.conf", lines ("x"), "app/x.conf.tmpl", "x\n", "app/y.conf", "y\n", "app/y.conf.tmpl", "y\n",
                               "app/same.conf", lines ("s2"), "app/same.conf.tmpl", "s\n"});
    hub.publish ("And changed", {"app/x.conf", lines ("x2")});
    var r = you.update ();
    ran (r);
    check ("your edit is set aside", read_file (you.backup ("yours", "app/x.conf")) == lines ("mine"), said (r));
    check ("…and a file of your own", read_file (you.backup ("yours", "app/y.conf")) == "my own\n", said (r));
    check ("one you never changed isn't", !exists (you.backup ("yours", "app/same.conf")));
}

/* Settings saves something between the look at rice.toml and the writing of it. */
void saved_meanwhile (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var bins = base_dir + "/bins";
    write_file (bins + "/git", ("#!/bin/sh\ncase \" $* \" in *' ls-tree '*) n=$(cat \"$HOME/../n\" 2>/dev/null)x; echo \"$n\" > \"$HOME/../n\"\n"
                + "[ \"$n\" = xxx ] && sed -i 's/^size = 13/size = 17/' '%s';; esac\nexec '%s' \"$@\"\n").printf (
                    you.path ("rice.toml"), Environment.find_program_in_path ("git")), 0755);
    you.set_env ("PATH", bins + ":" + you.get_env ("PATH"));
    hub.publish ("New defaults", {"rice.toml", RICE_TOML.replace ("weight = 500", "weight = 400")});
    var r = you.update ();
    ran (r);
    check ("a setting saved while it updates stays", "size = 17" in you.text ("rice.toml")
           && "weight = 400" in you.text ("rice.toml"), you.text ("rice.toml"));
}

/* GIT_DIR and GIT_WORK_TREE name another repository (your dotfiles'). */
void other_repository (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    var dots = new Hub (base_dir + "/dots", {"mine.txt", "one\n"}, "dots", "My dotfiles");
    var their = dots.user ("me");
    dots.publish ("More dotfiles", {"mine.txt", "two\n"});
    var dots_head = their.head ();
    hub.publish ("Change", {"conf/a.conf", lines ("a2")});
    you.set_env ("GIT_DIR", their.path (".git"));
    var r = you.update ();
    you.env = Environ.unset_variable (you.env, "GIT_DIR");
    ran (r);
    check ("hyppuccin's own clone is updated", you.text ("conf/a.conf") == lines ("a2") && you.head () == hub.head (), said (r));
    check ("…and the other isn't touched", their.head () == dots_head && !exists (you.path ("mine.txt")), said (r));
}

/* Signed commits that your git shows as such, and a subject with a line separator in it,
 * in a rewritten history (its commits are compared one by one). */
void odd_commits (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a")});
    var you = hub.user ();
    write_file (you.home + "/gpg", "#!/bin/sh\ncat > /dev/null\ncase \"$*\" in *--verify*) echo 'gpg: Good signature' >&2;; "
                + "*) echo '[GNUPG:] SIG_CREATED x' >&2; echo '-----BEGIN PGP SIGNATURE-----'; echo; echo x; "
                + "echo '-----END PGP SIGNATURE-----';; esac\n", 0755);
    write_file (you.home + "/.gitconfig", "[log]\n\tshowSignature = true\n[gpg]\n\tprogram = %s/gpg\n".printf (you.home));
    var env = Environ.set_variable (git_env (), "GIT_COMMITTER_DATE", "2026-01-01T12:00:00");
    git (hub.dev, {"-c", "gpg.program=" + you.home + "/gpg", "commit", "-q", "--amend", "--no-edit", "-S"}, env);
    var signed_by = git (hub.dev, {"-c", "gpg.program=" + you.home + "/gpg", "log", "--show-signature", "--format=%h"});
    check ("the stand-in signature shows in git log", "Good signature" in signed_by, signed_by);
    var target = hub.publish ("Signed", {"conf/a.conf", lines ("a2")});
    var r = you.update ();
    ran (r);
    check ("signed commits: updates", you.head () == target, said (r));
    git (hub.dev, {"commit", "-q", "--amend", "--no-edit"}, env);
    target = hub.publish ("One\xe2\x80\xa8two", {"conf/a.conf", lines ("a3")}, "2.0");
    r = you.update ();
    ran (r, 0, "a subject with a line separator: finishes");
    check ("…and updates", you.head () == target && you.text ("conf/a.conf") == lines ("a3"), said (r));
}

/* An update while the second half of another still runs. */
void one_at_a_time (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    write_file (you.path ("bin/rice"), "#!/bin/sh\n'%s' update > \"$HOME/../second\" 2>&1\nexit 0\n".printf (you.path ("bin/hyppuccin")), 0755);
    hub.publish ("Words", {"README.md", "words\n"});
    var r = you.update ();
    ran (r);
    check ("the second one waits its turn", "Another hyppuccin update is running" in read_file (you.dir + "/second"),
           read_file (you.dir + "/second"));

    // the new bin/hyppuccin doesn't start: the first half does the rest itself, still alone
    var elsewhere = base_dir + "/elsewhere/hyppuccin";
    mkdirs (base_dir + "/elsewhere");
    copy_tree (you.path ("bin/hyppuccin"), elsewhere);
    FileUtils.chmod (you.path ("bin/hyppuccin"), 0644);
    you.set_env ("HYPPUCCIN_ROOT", you.root);
    FileUtils.unlink (you.dir + "/second");
    write_file (you.path ("bin/rice"), ("#!/bin/sh\n[ -e \"$HOME/../second\" ] && exit 0\n"
                + "'%s' update > \"$HOME/../second\" 2>&1\nexit 0\n").printf (elsewhere), 0755);
    hub.publish ("More words", {"README.md", "more words\n"}, "2.0");
    r = run ({elsewhere, "update"}, you.home, you.env);
    ran (r, 0, "one whose new program doesn't start finishes");
    check ("…and a second one waits its turn then too", "Another hyppuccin update is running" in read_file (you.dir + "/second"),
           read_file (you.dir + "/second"));
}

/* What it says when something of yours can't be read, and the commands it prints. */
void words (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/a.conf", lines ("a"), "greetd/config.toml", LOGIN});
    var you = hub.user ();
    uint8[] latin = "# caf\xe9\n".data;
    FileUtils.set_data (you.path ("rice.toml"), latin);
    hub.publish ("Both", {"conf/a.conf", lines ("a2"), "rice.toml", RICE_TOML.replace ("weight = 500", "weight = 400")});
    var head = you.head ();
    if (Posix.getuid () != 0) {
        FileUtils.chmod (you.path ("conf/a.conf"), 0);
        var refused = you.update ();
        check ("a file it can't read: it says which, why and what to do, and changes nothing", refused.code == 1
               && you.head () == head
               && "Couldn't read ~/.hyppuccin/conf/a.conf (permission denied). Fix that, then try again." in refused.err_text,
               said (refused));
        FileUtils.chmod (you.path ("conf/a.conf"), 0644);
    } else {
        print ("# %s: a file it can't read isn't checked, as root reads any\n", group);
    }
    var r = you.update ();
    ran (r);
    uint8[] now;
    FileUtils.get_data (you.path ("rice.toml"), out now);
    check ("a rice.toml that isn't UTF-8 is kept, in plain words", new Bytes (now).compare (new Bytes (latin)) == 0
           && "couldn't merge the settings: yours isn't UTF-8 text" in r.err_text, said (r));

    var spaced = Path.build_filename (you.home, "my desktop's");
    FileUtils.rename (you.root, spaced);
    you.root = spaced;
    r = you.update ({}, "greeter");
    var command = "";
    foreach (var line in r.out_text.split ("\n"))
        if (line.strip ().has_prefix ("sed "))
            command = line.substring (0, line.index_of ("| sudo"));
    var shell = run ({"sh", "-c", command}, "/", you.env);
    check ("hyppuccin greeter's command works from a folder with a space and a quote in its name",
           shell.code == 0 && "start-hyprland" in shell.out_text, command + shell.err_text);
    foreach (var bad in new string[] {"\xff", "a\xc3"}) {
        r = you.source ({bad});
        check ("hyppuccin source with an address that isn't UTF-8: refuses (exit 1)", r.code == 1
               && "Couldn't read" in r.err_text, "exit %d".printf (r.code));
    }
}

/* Permissions, a linked folder, a pipe, a git that was killed. */
void odd_places (string base_dir) throws Error {
    var hub = new Hub (base_dir, {"conf/secret.conf", lines ("s"), "conf/mixed.conf", lines ("m"), "conf/pipe.conf", "p\n",
                                  "away/x.conf", "x\n", "conf/z.conf", "z\n"});
    var you = hub.user ();
    FileUtils.chmod (you.path ("conf/secret.conf"), 0600);
    write_file (you.path ("conf/mixed.conf"), edit (lines ("m"), 2, "mine"), 0600);
    FileUtils.unlink (you.path ("conf/pipe.conf"));
    Posix.mkfifo (you.path ("conf/pipe.conf"), 0644);
    mkdirs (you.home + "/dots");
    FileUtils.rename (you.path ("away"), you.home + "/dots/away");
    FileUtils.symlink (you.home + "/dots/away", you.path ("away"));
    string[] locks = {".git/index.lock", ".git/refs/remotes/origin/main.lock", ".git/HEAD.lock"};
    foreach (var l in locks)
        write_file (you.path (l), "");
    var target = hub.publish ("Odd places", {"conf/secret.conf", lines ("s2"), "+x conf/mixed.conf", edit (lines ("m"), 9, "theirs"),
                                             "conf/pipe.conf", "p2\n", "away/x.conf", null, "conf/z.conf", "z2\n"});
    mkdirs (base_dir + "/living");   // a git at work in the folder keeps its lock, however old
    FileUtils.symlink (Environment.find_program_in_path ("sleep"), base_dir + "/living/git");
    var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
    launcher.set_cwd (you.root);
    var living = launcher.spawn (base_dir + "/living/git", "60");
    you.update ({"--check"});
    check ("a git that's at work keeps its lock", lexists (you.path (locks[0])));
    living.force_exit ();
    living.wait ();
    var r = you.update ();
    ran (r, 0, "a git that was killed had left it locked: the update opens it, and finishes");
    check ("…and says so", "had left this folder locked" in r.out_text && !lexists (you.path (locks[0])), said (r));
    check ("a pipe where a file was is in the way, and nothing waits for it", "conf/pipe.conf (" in r.err_text
           && read_file (you.backup ("hyppuccin", "conf/pipe.conf")) == "p2\n", said (r));
    check ("a folder you moved and linked back stays a link when its last file goes", is_link (you.path ("away"))
           && you.head () == target && you.text ("conf/z.conf") == "z2\n", said (r));
    var modes = "";
    foreach (var p in new string[] {you.path ("conf/secret.conf"), you.backup ("yours", "conf/secret.conf"),
                                    you.path ("conf/mixed.conf"), you.backup ("yours", "conf/mixed.conf")}) {
        Posix.Stat st;
        modes += Posix.stat (p, out st) == 0 ? "%o ".printf ((uint) (st.st_mode & 0777)) : "none ";
    }
    check ("a file only you may read stays that, and so does its copy", modes == "600 600 700 600 ", modes);
}

/* Settings is writing rice.toml while the update comes to it: the update waits its turn. */
void settings_first (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    hub.publish ("New defaults", {"rice.toml", RICE_TOML.replace ("weight = 500", "weight = 400")});
    var lead = you.path ("rice.toml");
    var lock_file = Path.build_filename (you.get_env ("XDG_RUNTIME_DIR"), "rice-toml-%u.lock".printf ((uint) Posix.getuid ()));
    var script = "cp '%s' \"$0.new\"; : > \"$0.ready\"; n=0; while [ $n -lt 100 ] && ! ls -d '%s'/rice/update-*/ >/dev/null 2>&1; do sleep 0.1; n=$((n+1)); done; "
                 .printf (lead, you.get_env ("XDG_STATE_HOME"))
                 + "sleep 1; sed -i 's/^size = 13/size = 17/' \"$0.new\"; mv \"$0.new\" '%s'".printf (lead);
    var settings = new Subprocess (SubprocessFlags.NONE, "flock", lock_file, "sh", "-c", script, base_dir + "/s");
    while (!exists (base_dir + "/s.ready"))
        Thread.usleep (20000);
    var r = you.update ();
    settings.wait ();
    ran (r);
    check ("a setting Settings was just saving stays, and the new default arrives", "size = 17" in you.text ("rice.toml")
           && "weight = 400" in you.text ("rice.toml"), you.text ("rice.toml"));
}

/* [[tables]] of your own in rice.toml. */
void table_lists (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var mine = RICE_TOML + "\n[[mine]]\nn = 1\n\n[[mine]]\nn = 2\n";
    write_file (you.path ("rice.toml"), mine);
    hub.publish ("New defaults", {"rice.toml", RICE_TOML.replace ("weight = 500", "weight = 400")});
    var r = you.update ();
    ran (r);
    check ("a rice.toml with [[mine]] twice stays as it is, and it says why", you.text ("rice.toml") == mine
           && "[[mine]] is a list of tables" in r.err_text, you.text ("rice.toml") + said (r));
}

/* One [[table]] of your own is no reason to miss the new defaults. */
void one_table (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    write_file (you.path ("rice.toml"), RICE_TOML + "\n[[mine]]\nn = 1\n");
    hub.publish ("New defaults", {"rice.toml", RICE_TOML.replace ("weight = 500", "weight = 400")});
    ran (you.update ());
    check ("one [[mine]] stays, and the new default arrives", "\n[[mine]]\nn = 1\n" in you.text ("rice.toml")
           && "weight = 400" in you.text ("rice.toml"), you.text ("rice.toml"));
}

/* hyppuccin source stopped between git's two settings. */
void cut_in_source (string base_dir) throws Error {
    var hub = new Hub (base_dir);
    var you = hub.user ();
    var spin = new Hub (base_dir, {"conf/a.conf", "a\n"}, "spin", "My spin 1.0");
    git (spin.dev, {"push", "-q", "origin", "main:stable"});
    git (spin.bare, {"symbolic-ref", "HEAD", "refs/heads/stable"});   // its default: you don't name it
    var bins = base_dir + "/bins", path_was = you.get_env ("PATH");
    write_file (bins + "/git", ("#!/bin/sh\ncase \" $* \" in *' branch.main.merge refs'*|*' set-url '*) n=$(cat '%s/n' 2>/dev/null)x; "
                + "echo $n > '%s/n'; [ $n = xx ] && exit 1;; esac\nexec '%s' \"$@\"\n")
                .printf (base_dir, base_dir, Environment.find_program_in_path ("git")), 0755);
    you.set_env ("PATH", bins + ":" + path_was);
    var first = you.source ({spin.bare});
    you.set_env ("PATH", path_was);
    write_file (you.path (".git/config.lock"), "");   // the git that was killed with it
    ran (you.source ({spin.bare}), 0, "the same command again finishes, past the lock git left");
    check ("…and follows both the address and the branch", first.code != 0 && you.config ("branch.main.merge") == "refs/heads/stable"
           && you.config ("remote.origin.url") == spin.bare, said (first) + you.config ("branch.main.merge"));
}

delegate void Scenario (string base_dir) throws Error;

void scenario (string title, string name, Scenario fn) {
    group = title;
    var base_dir = Path.build_filename (tmp, name);
    try {
        fn (base_dir);
    } catch (Error e) {
        check ("ran to the end", false, e.message);
    }
    group = "";
}

int main (string[] args) {
    if (args.length != 2) {
        printerr ("usage: update-test TREE\n");
        return 2;
    }
    tree = args[1];
    group = "";
    if (!FileUtils.test (Path.build_filename (tree, "bin/hyppuccin"), FileTest.IS_EXECUTABLE)) {
        printerr ("update-test: %s/bin/hyppuccin isn't built (make)\n", tree);
        return 2;
    }
    try {
        tmp = DirUtils.make_tmp ("update-test-XXXXXX");
        stand_ins = Path.build_filename (tmp, "stand-ins");
        foreach (var name in new string[] {"hyprctl", "pkill", "systemctl", "sudo", "update-desktop-database"})
            write_file (Path.build_filename (stand_ins, name), note (name), 0755);
    } catch (Error e) {
        printerr ("update-test: %s\n", e.message);
        return 2;
    }
    Environment.unset_variable ("HYPPUCCIN_ROOT");
    var older = "";
    foreach (var v in new string[] {"", "1.83", "2.0", "2.05", "2.1", "2.292", "3.01", "3.13", "4.12", "4.22", "4.43", "4.84",
                                    "4.105", "4.115", "5.16"}) {
        if (older != "" || v == "1.83")
            check ("%s comes before %s".printf (older != "" ? older : "none", v), Hyppuccin.number (older) < Hyppuccin.number (v),
                   "%g %g".printf (Hyppuccin.number (older), Hyppuccin.number (v)));
        older = v;
    }
    scenario ("Already up to date", "up_to_date", up_to_date);
    scenario ("--check", "check_only", check_only);
    scenario ("Files you never changed follow hyppuccin", "untouched_follow", untouched_follow);
    scenario ("Your edits are merged", "merged", merged);
    scenario ("Where you both changed something, yours stays", "conflicts", conflicts);
    scenario ("desktop/apps.txt keeps both new apps", "union", union_file);
    scenario ("Before 3.0: the rofi folder goes, your app list moves", "rofi_goes", rofi_goes);
    scenario ("rice.toml: your settings stay, new defaults arrive", "settings", settings);
    scenario ("Before 3.0: your notes folder moves to [notes]", "notes_folder", notes_folder);
    scenario ("Shortcuts you changed move to their names in [shortcuts.desktop]", "moved_keys", moved_keys);
    scenario ("What to know about 2.1 reaches everyone", "keys_notice", keys_notice);
    scenario ("A rice.toml that doesn't read, said in plain words", "unreadable_settings", unreadable_settings);
    scenario ("The login screen: hyppuccin greeter only when a setting changed", "login_screen", login_screen);
    scenario ("Theme files are redrawn, not merged", "redrawn", redrawn);
    scenario ("Commits of your own: it refuses", "own_commits", own_commits);
    scenario ("History rewritten on GitHub", "rewritten", rewritten);
    scenario ("Every commit message rewritten", "new_messages", new_messages);
    scenario ("--dry-run", "dry_run", dry_run);
    scenario ("An interrupted update finishes on the next run", "interrupted", interrupted);
    scenario ("A shallow clone (the ISO's)", "shallow", shallow);
    scenario ("A clone that never fetched (the ISO's seed)", "never_fetched", never_fetched);
    scenario ("A copy without .git: it refuses", "not_a_clone", not_a_clone);
    scenario ("Links that become copies, and the dry run's prediction", "links", links);
    scenario ("hyppuccin source: where updates come from", "source_says", source_says);
    scenario ("A fork that's ahead (from a shallow clone)", "fork_ahead", fork_ahead);
    scenario ("A fork without your newest updates: it follows the fork", "fork_behind", fork_behind);
    scenario ("A spin started from scratch, on a branch of its choosing", "spin_from_scratch", spin_from_scratch);
    scenario ("Commits of your own after a new source: it refuses", "own_commits_moved", own_commits_moved);
    scenario ("Your own fork: push to it, update from it, Sync fork", "your_fork", your_fork);
    scenario ("Changing source twice, then going back", "going_back", going_back);
    scenario ("hyppuccin source --reset", "back_to_official", back_to_official);
    scenario ("A clone that follows nothing: it refuses", "follows_nothing", follows_nothing);
    scenario ("Not hyppuccin, or no answer: it refuses", "not_hyppuccin", not_hyppuccin);
    scenario ("A clone from before hyppuccin update: it updates", "bootstrap", bootstrap);
    if (Environment.find_program_in_path ("valac") != null && Environment.find_program_in_path ("make") != null) {
        scenario ("New Vala sources are built before anything reloads", "builds", builds);
        scenario ("Without valac or make: a to-do, and the old programs", "no_valac", no_valac);
        scenario ("A build that fails keeps the old programs", "build_fails", build_fails);
    } else {
        print ("FAIL building\tvalac or make isn't installed, so the build checks didn't run\n");
        failed++;
    }
    scenario ("bin/ and build/ are built, never the project's files", "built_folders", built_folders);
    scenario ("A program a build replaced is reloaded", "rebuilt", rebuilt);
    scenario ("Paths that change their kind", "kinds", kinds);
    scenario ("A project file you made a link", "your_links", your_links);
    scenario ("Stopped while it draws the theme", "cut_in_theme", cut_in_theme);
    scenario ("rice apply fails", "apply_fails", apply_fails);
    scenario ("Ctrl + C while the files are written", "ctrl_c", ctrl_c);
    scenario ("Stopped while it builds", "cut_in_build", cut_in_build);
    scenario ("Stopped while it writes the files", "cut_in_files", cut_in_files);
    scenario ("A full disk", "full_disk", full_disk);
    scenario ("A file you edited that isn't text", "not_text", not_text);
    scenario ("A file of yours that is drawn from now on", "now_drawn", now_drawn);
    scenario ("A setting saved while it updates", "saved_meanwhile", saved_meanwhile);
    scenario ("Git told of another repository", "other_repository", other_repository);
    scenario ("Signed commits, and an odd subject", "odd_commits", odd_commits);
    scenario ("Odd places: closed files, a linked folder, a pipe, a killed git", "odd_places", odd_places);
    scenario ("Settings saves while the update waits", "settings_first", settings_first);
    scenario ("Lists of tables in rice.toml", "table_lists", table_lists);
    scenario ("One table of your own in rice.toml", "one_table", one_table);
    scenario ("Stopped while the source changes", "cut_in_source", cut_in_source);
    scenario ("One update at a time", "one_at_a_time", one_at_a_time);
    scenario ("What it says and prints", "words", words);
    run_quietly ({"rm", "-rf", tmp});
    stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
    return failed > 0 ? 1 : 0;
}

void run_quietly (string[] argv) {
    try {
        run (argv, null, Environ.get ());
    } catch (Error e) {
    }
}
