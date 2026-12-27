/* The vault's checks (desktop/vault.vala), for ./test. Each is a line, "PASS name" or
 * "FAIL name<TAB>detail".
 *
 *   vault-test TREE
 *
 * All of it runs with a gocryptfs and a fusermount3 of its own, which move a plain folder to where
 * the vault opens and back, and write what's mounted in a list of their own: a sandbox and GitHub
 * can't mount anything. Where this computer can, the same runs again with the real gocryptfs.
 * HOME, the documents and the runtime folder are the test's, and its passwords are made up. */
namespace VaultChecks {

int failed = 0;
string scratch;
string? how = null;    // before each name: which gocryptfs
bool real = false;

void check (string name, bool ok, string? detail = "") {
    if (ok) {
        print ("PASS vault: %s%s\n", how ?? "", name);
    } else {
        print ("FAIL vault: %s%s\t%s\n", how ?? "", name, (detail ?? "").make_valid ().replace ("\n", " | "));
        failed++;
    }
    stdout.flush ();
}

string at (string rel) {
    return Path.build_filename (scratch, rel);
}

void write (string path, string text, int mode = 0644) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0755);
    try {
        FileUtils.set_contents (path, text);
    } catch (FileError e) {
        printerr ("vault-test: %s\n", e.message);
    }
    FileUtils.chmod (path, mode);
}

string read (string path) {
    return Common.read (path) ?? "(not there)";
}

bool there (string path) {
    return FileUtils.test (path, FileTest.EXISTS) || FileUtils.test (path, FileTest.IS_SYMLINK);
}

string run (string script, string[] args = {}) {
    string[] argv = {"sh", "-c", script, "sh"};
    foreach (var a in args)
        argv += a;
    return Common.cmd_out (argv, 20);
}

delegate void Try () throws Vault.Error;

/* What it said when it couldn't; "" when it could. */
string refused (Try t) {
    try {
        t ();
    } catch (Vault.Error e) {
        return e.message;
    }
    return "";
}

/* The plain files under a folder that have `word` in them. */
string holding (string folder, string word) {
    return run ("grep -rlF -- \"$1\" \"$2\" 2>/dev/null", {word, folder}).strip ();
}

const string GOCRYPTFS = """#!/bin/sh
# keeps the password's checksum in gocryptfs.conf, and what's in the vault in $VAULT_PLAIN
init= dir= to= last=
printf '%s\n' "$*" >> "$VAULT_CALLS"
for a in "$@"; do
    [ "$a" = -init ] && init=1
    [ "$last" = dirs2 ] && to=$a last=
    [ "$last" = dirs ] && dir=$a last=dirs2
    [ "$a" = -- ] && last=dirs
done
sum=$(sha256sum | cut -c1-64)
if [ -n "$init" ]; then
    [ -e "$VAULT_BROKEN" ] && { cat "$VAULT_BROKEN" >&2; exit 6; }
    echo "$sum" > "$dir/gocryptfs.conf"; mkdir -p "$VAULT_PLAIN"; exit 0
fi
[ "$sum" = "$(cat "$dir/gocryptfs.conf")" ] || { echo "failed to unlock"; echo "Password incorrect." >&2; exit 12; }
[ -n "$(cat "$VAULT_BROKEN" 2>/dev/null)" ] && { echo "first line" >&2; cat "$VAULT_BROKEN" >&2; exit 19; }
rmdir "$to" && mv "$VAULT_PLAIN" "$to" || exit 10
[ -e "$VAULT_BARE" ] && { rm -r "$to/Logins" "$to/Documents"; chmod 0500 "$to"; }
echo "239 56 0:81 / $to rw,nosuid shared:269 - fuse.gocryptfs vault rw,user_id=1000" >> "$VAULT_MOUNTS"
""";

const string FUSERMOUNT = """#!/bin/sh
printf 'fusermount3 %s\n' "$*" >> "$VAULT_CALLS"
[ -e "$VAULT_STUCK" ] && { echo "it won't let go" >&2; exit 1; }
[ "$1" = -u ] && [ -e "$VAULT_BUSY" ] && { echo "Device or resource busy" >&2; exit 1; }
chmod 0700 "$2"; mv "$2" "$VAULT_PLAIN" && mkdir "$2" && : > "$VAULT_MOUNTS"
""";

void nothing_yet () {
    var none = Vault.state ();
    DirUtils.create_with_parents (Vault.FOLDER (), 0755);
    var empty = Vault.state ();
    write (Path.build_filename (Vault.FOLDER (), "holiday.txt"), "mine");
    var taken = Vault.state ();
    var no = refused (() => Vault.create ("a long password"));
    check ("no folder, or an empty one, is no vault yet; one of yours is left alone", none == Vault.State.NONE
           && empty == Vault.State.NONE && taken == Vault.State.TAKEN && no != ""
           && read (Path.build_filename (Vault.FOLDER (), "holiday.txt")) == "mine", no);
    FileUtils.unlink (Path.build_filename (Vault.FOLDER (), "holiday.txt"));
    DirUtils.remove (Vault.FOLDER ());
    var short_one = refused (() => Vault.create ("seven77"));
    if (!real) {
        write (at ("broken"), "no room\n");
        var no_room = refused (() => Vault.create ("a long password"));
        FileUtils.unlink (at ("broken"));
        check ("when it can't be made, it says why, and leaves no folder", no_room == "Couldn't make the vault: no room"
               && !there (Vault.FOLDER ()), no_room);
    }
    var eight = refused (() => Vault.create ("eight888"));
    refused (() => Vault.shut ());
    check ("eight will do", eight == "" && Vault.state () == Vault.State.LOCKED, eight);
    run ("rm -r \"$1/me/Documents/Vault\" \"$1/plain\"", {scratch});
    check ("a password under eight characters makes no vault", "8 characters" in short_one && !there (Vault.FOLDER ()), short_one);
}

const string WORD = "correct horse £ é";

void open_and_shut () {
    var made = refused (() => Vault.create (WORD));
    check ("made, it's open, with its two folders", made == "" && Vault.state () == Vault.State.OPEN && Vault.is_open ()
           && there (Vault.DOCUMENTS ()) && there (Path.get_dirname (Vault.LOGINS ())), made);
    check ("the bar says so", string.joinv (" ", Vault.view ()) == Vault.GLYPH + " Open open", string.joinv (" ", Vault.view ()));
    Posix.Stat s;
    Posix.stat (Vault.FOLDER (), out s);
    check ("nobody else can look into its folder", (s.st_mode & 0077) == 0, "%o".printf ((uint) s.st_mode));
    var shut = refused (() => Vault.shut ());
    check ("locked, what was open is gone, path and all", shut == "" && Vault.state () == Vault.State.LOCKED && !there (Vault.MOUNT ())
           && Vault.view ()[2] == "locked", shut);
    check ("locking a locked one is no error", refused (() => Vault.shut ()) == "");
    string wrong = "";
    try {
        Vault.enter ("not it");
    } catch (Vault.Error e) {
        wrong = ((e is Vault.Error.PASSWORD) ? "password: " : "other: ") + e.message;
    }
    check ("another password doesn't open it, and says so", wrong == "password: That isn't the password." && !Vault.is_open ()
           && !there (Vault.MOUNT ()), wrong);
    check ("no password isn't tried", refused (() => Vault.enter ("")) == "Type the vault's password.");
    check ("the right one opens it, and once more is no error", refused (() => Vault.enter (WORD)) == "" && Vault.is_open ()
           && refused (() => Vault.enter (WORD)) == "");
}

string names (GenericArray<Vault.Login> all) {
    string[] n = {};
    foreach (var l in all.data)
        n += "%s/%s/%s".printf (l.site, l.user, l.password);
    return string.joinv (" ", n);
}

void passwords () throws Vault.Error {
    check ("no passwords yet is none, not an error", Vault.logins ().length == 0);
    var a = new Vault.Login ("", "Example.org", "ann", "pw \"1\" \\ é");
    var b = new Vault.Login ("", "example.org", "bob", "secret-of-bob");
    Vault.save (new Vault.Login ("", "zoo.test", "", "z"));
    Vault.save (b);
    Vault.save (a);
    var all = names (Vault.logins ());
    check ("kept whole, by website and then by name", all == "Example.org/ann/pw \"1\" \\ é example.org/bob/secret-of-bob zoo.test//z", all);
    Vault.save (new Vault.Login (b.id, "example.org", "bob", "new-of-bob"));
    all = names (Vault.logins ());
    check ("a changed one takes its own place, and no other's", all == "Example.org/ann/pw \"1\" \\ é example.org/bob/new-of-bob zoo.test//z", all);
    Vault.save (new Vault.Login (a.id, "Example.org", "ann", "first"));
    Vault.save (a);
    check ("…the first one too", names (Vault.logins ()) == all, names (Vault.logins ()));
    var gone = Vault.forget (a.id);
    var without = names (Vault.logins ());
    Vault.save (gone);
    check ("a deleted one comes back as it was", !("ann" in without) && names (Vault.logins ()) == all && Vault.forget ("nobody") == null, without);
    check ("no website, or no password, isn't saved", refused (() => Vault.save (new Vault.Login ("", " ", "x", "y"))) == "Type the website."
           && refused (() => Vault.save (new Vault.Login ("", "x", "x", ""))) == "Type the password." && names (Vault.logins ()) == all);
    Posix.Stat s;
    Posix.stat (Vault.LOGINS (), out s);
    check ("only you can read them", (s.st_mode & 0077) == 0, "%o".printf ((uint) s.st_mode));

    var good = read (Vault.LOGINS ());
    foreach (var bad in new string[] {"", "{", "[]", "{\"logins\": 3}", "{\"version\": 1, \"logins\": [3]}", "{\"version\": 2, \"logins\": []}"}) {
        write (Vault.LOGINS (), bad, 0600);
        var said = refused (() => Vault.save (new Vault.Login ("", "new.test", "", "x")));
        if (said == "" || read (Vault.LOGINS ()) != bad)
            check ("a file it can't read is never written over: " + bad, false, said);
    }
    write (Vault.LOGINS (), good, 0600);
    check ("a file it can't read is never written over", names (Vault.logins ()) == all);
}

void locked_out () {
    var before = refused (() => Vault.shut ());
    var folder = at ("outside");
    write (Path.build_filename (folder, "late.txt"), "late");
    string[] said = {before == "" ? "said" : "", refused (() => Vault.save (new Vault.Login ("", "late.test", "", "late-secret"))),
                     refused (() => Vault.logins ()), refused (() => Vault.documents ()),
                     refused (() => Vault.take_in (Path.build_filename (folder, "late.txt"))),
                     refused (() => Vault.take_out ("x", folder))};
    check ("locked, nothing is read or written, and each says why", !("" in said) && "locked" in said[1] && "locked" in said[2]
           && read (Path.build_filename (folder, "late.txt")) == "late", string.joinv (" | ", said));
    // it locked by itself, and left the empty folder it was mounted on
    DirUtils.create (Vault.MOUNT (), 0700);
    var late = refused (() => Vault.save (new Vault.Login ("", "late.test", "", "late-secret")));
    check ("a save that comes late never lands beside the vault, unencrypted", late != "" && holding (Common.RUNTIME_DIR (), "late-secret") == ""
           && !there (Vault.LOGINS ()), late);
    write (Path.build_filename (Vault.MOUNT (), "mine.txt"), "mine");
    var full = refused (() => Vault.enter (WORD));
    check ("it doesn't open over a folder with something in it", full != "" && read (Path.build_filename (Vault.MOUNT (), "mine.txt")) == "mine", full);
    FileUtils.unlink (Path.build_filename (Vault.MOUNT (), "mine.txt"));
    check ("the empty one is no hindrance", refused (() => Vault.enter (WORD)) == "" && Vault.is_open ());
}

string listed () {
    string[] n = {};
    try {
        foreach (var d in Vault.documents ().data)
            n += "%s:%s".printf (d.name, d.size.to_string ());
    } catch (Vault.Error e) {
        return e.message;
    }
    return string.joinv (" ", n);
}

void documents () throws Vault.Error {
    var out_folder = at ("outside");
    var pass = Path.build_filename (out_folder, "passport.pdf");
    var big = string.nfill (300000, 'p');
    write (pass, big);
    run ("touch -d '2020-02-03 04:05:06' \"$1\"", {pass});
    var name = Vault.take_in (pass);
    check ("a file moves in: it's there, and no longer where it was", name == "passport.pdf" && !there (pass) && listed () == "passport.pdf:300000"
           && read (Path.build_filename (Vault.DOCUMENTS (), name)) == big, listed ());
    write (pass, "another");
    var second = Vault.take_in (pass);
    check ("one of the same name goes beside it, never over it", second == "passport (2).pdf"
           && listed () == "passport (2).pdf:7 passport.pdf:300000", listed ());
    write (pass, "in the way");
    var back = Vault.take_out ("passport.pdf", out_folder);
    check ("out again it's the same file, beside what's there now", back == Path.build_filename (out_folder, "passport (2).pdf")
           && read (back) == big && read (pass) == "in the way" && listed () == "passport (2).pdf:7", back);
    check ("…with its own date", run ("date -r \"$1\" +%F", {back}).strip () == "2020-02-03", run ("date -r \"$1\" +%F", {back}));
    FileUtils.unlink (pass);
    check ("Undo gives it the name it had", Vault.take_out ("passport (2).pdf", out_folder, "passport.pdf") == pass && read (pass) == "another");

    var dotted = Path.build_filename (out_folder, ".env");
    write (dotted, "one");
    Vault.take_in (dotted);
    write (dotted, "two");
    check ("a hidden file's second one stays hidden", Vault.take_in (dotted) == ".env (2)", listed ());
    foreach (var n in new string[] {".env", ".env (2)"})
        FileUtils.unlink (Path.build_filename (Vault.DOCUMENTS (), n));

    // what mustn't go in
    var link = Path.build_filename (out_folder, "link");
    FileUtils.symlink (pass, link);
    Posix.mkfifo (Path.build_filename (out_folder, "pipe"), 0600);
    check ("a link, a folder and a pipe stay out, and stay", "is a link" in refused (() => Vault.take_in (link))
           && "isn't a file" in refused (() => Vault.take_in (out_folder)) && "isn't a file" in refused (() => Vault.take_in (Path.build_filename (out_folder, "pipe")))
           && there (link) && there (pass) && listed () == "", listed ());
    check ("a file that isn't there is said", refused (() => Vault.take_in (at ("nothing"))) != "" && listed () == "");
    var before = listed ();
    var sick = refused (() => Vault.take_in ("/proc/self/mem"));   // a file whose reading fails, as on a bad disk
    check ("a file that can't be read to its end stays, and no half of it is left", "couldn't read" in sick && listed () == before, sick);
    write (Path.build_filename (Vault.DOCUMENTS (), "own.txt"), "own");
    check ("the vault's own folders are no place to move to or from", "already" in refused (() => Vault.take_in (Path.build_filename (Vault.DOCUMENTS (), "own.txt")))
           && "vault's own" in refused (() => Vault.take_out ("own.txt", Vault.FOLDER ()))
           && "vault's own" in refused (() => Vault.take_out ("own.txt", Vault.MOUNT ())) && listed () == "own.txt:3", listed ());

    // it can't be written there, or can't be removed here: both sides stay as they were
    var shut = at ("read-only");
    write (Path.build_filename (shut, "stays.txt"), "stays");
    FileUtils.chmod (shut, 0500);
    if (Posix.getuid () != 0) {
        var no = refused (() => Vault.take_out ("own.txt", shut));
        check ("out to a folder that can't be written: it stays in the vault", no != "" && listed () == "own.txt:3", no);
        no = refused (() => Vault.take_in (Path.build_filename (shut, "stays.txt")));
        check ("in from a folder it can't leave: it stays, and no copy is left in the vault", no != "" && listed () == "own.txt:3"
               && read (Path.build_filename (shut, "stays.txt")) == "stays", no);
    }
    FileUtils.chmod (shut, 0700);
    write (pass, string.nfill (200000, 'f'));
    {
        var small = run ("ulimit -f 1; trap '' XFSZ; \"$1\" --big \"$2\"", {Common.argv ()[0], pass});
        check ("a disk that's full halfway: the file stays, whole, and no half of it is left", "file too large" in small
               && read (pass).length == 200000 && listed () == "own.txt:3", "%s|%s|%d".printf (small, listed (), read (pass).length));
    }
    var odd = Path.build_filename (out_folder, "-odd é\n$(x) name");
    write (odd, "odd");
    check ("any name goes in and out", Vault.take_in (odd) == Path.get_basename (odd) && Vault.take_out (Path.get_basename (odd), out_folder) == odd
           && read (odd) == "odd");
}

/* vault-test --big FILE: a process of its own, which may write only 512 bytes to a file (ulimit) */
int big_one (string path) {
    try {
        print ("moved to %s\n", Vault.take_in (path));
    } catch (Vault.Error e) {
        print ("%s\n", e.message);
    }
    return 0;
}

void busy () {
    var doc = Path.build_filename (Vault.DOCUMENTS (), "own.txt");
    var held = real ? FileStream.open (doc, "r") : null;
    if (!real)
        write (at ("busy"), "");
    var said = refused (() => Vault.shut ());
    check ("it locks while a program has a file of it open", said == "" && !Vault.is_open () && !there (doc), said);
    held = null;
    FileUtils.unlink (at ("busy"));
    if (real)
        run ("n=0; while pgrep -f -- \"-fsname vault -- $1\" >/dev/null && [ $n -lt 50 ]; do sleep 0.1; n=$((n+1)); done", {Vault.FOLDER ()});
}

void nothing_leaks () {
    var found = holding (Vault.FOLDER (), "secret-of-bob") + holding (Vault.FOLDER (), "own") + holding (Common.RUNTIME_DIR (), "own");
    check ("locked, no password and no document can be read anywhere", found == "", found);
}

void clipboard () {
    write (at ("bin/timeout"), "#!/bin/sh\nprintf '%s\\n' \"$*\" > \"$VAULT_CALLS.copy\"\ncat > \"$VAULT_CALLS.word\"\n", 0755);
    var said = refused (() => Vault.copy ("top secret"));
    for (var i = 0; i < 200 && read (at ("calls.word")) != "top secret"; i++)
        Thread.usleep (10000);
    check ("a copied password is a secret for 30 seconds, and on no command line", said == "" && read (at ("calls.word")) == "top secret"
           && read (at ("calls.copy")) == "30 wl-copy --foreground --sensitive --type text/plain", said + read (at ("calls.copy")) + read (at ("calls.word")));
}

void strong () throws Vault.Error {
    var seen = new GenericSet<string> (str_hash, str_equal);
    var right = true;
    for (var i = 0; i < 300; i++) {
        var p = Vault.strong ();
        seen.add (p);
        right = right && p.length == 20 && /[a-z]/.match (p) && /[A-Z]/.match (p) && /[2-9]/.match (p) && /[^A-Za-z0-9]/.match (p)
                && !/[O0Il1\s"'\\]/.match (p);
    }
    check ("a made password: 20 characters of every kind, none that look alike, never the same", right && seen.length == 300,
           "%u of 300".printf (seen.length));
}

void with_stand_ins () throws Vault.Error {
    var calls = read (at ("calls"));
    check ("the password is on no command line, and the vault opens with nothing in it allowed to run", !("horse" in calls)
           && "-noexec" in calls && "-idle 10m" in calls && "-scryptn 17" in calls, calls);
    write (at ("broken"), "the disk said no\n");
    var said = refused (() => Vault.enter (WORD));
    FileUtils.unlink (at ("broken"));
    check ("when gocryptfs can't, its last line says why", said == "Couldn't open the vault: the disk said no" && !there (Vault.MOUNT ()), said);
    refused (() => Vault.enter (WORD));
    // something with the desktop's name, which notes each poke
    var poked = run ("sh -c 'trap \"echo poked >> \\\"$0\\\"\" USR1; echo ready > \"$0\"; n=0; while [ $n -lt 100 ]; do sleep 0.05; n=$((n+1)); done' "
                     + "\"$1/pokes\" desktop-shell > /dev/null 2>&1 & echo $!; while [ ! -s \"$1/pokes\" ]; do sleep 0.02; done", {scratch});
    write (at ("run/rice-bar/bar.pid"), poked);
    refused (() => Vault.shut ());
    Thread.usleep (200000);
    var once = read (at ("pokes"));
    refused (() => Vault.enter (WORD));
    Thread.usleep (200000);
    check ("the bar is told at once, both ways", once == "ready\npoked" && read (at ("pokes")) == "ready\npoked\npoked", read (at ("pokes")));
    Posix.kill ((Posix.pid_t) int.parse (poked), Posix.Signal.TERM);
    FileUtils.unlink (at ("run/rice-bar/bar.pid"));
    write (at ("stuck"), "");
    said = refused (() => Vault.shut ());
    check ("when it can't be locked, it says so, and says it's open", said == "Couldn't lock the vault: it won't let go"
           && Vault.state () == Vault.State.OPEN, said);
    FileUtils.unlink (at ("stuck"));
    refused (() => Vault.shut ());
    if (Posix.getuid () != 0) {
        write (at ("bare"), "");
        said = refused (() => Vault.enter (WORD));
        check ("one that can't be used isn't left open", said != "" && !Vault.is_open () && !there (Vault.MOUNT ()), said);
        FileUtils.unlink (at ("bare"));
    }
    var path = Environment.get_variable ("PATH");
    Environment.set_variable ("PATH", at ("empty"), true);
    var state = Vault.state ();
    Environment.set_variable ("PATH", path, true);
    check ("without gocryptfs it says what it needs", state == Vault.State.NEEDS);
    write (at ("mounts"), "1 2 0:8 / %s-other rw - fuse.gocryptfs vault rw\n1 2 0:8 / %s rw - ext4 x rw\n".printf (Vault.MOUNT (), Vault.MOUNT ()));
    check ("another mount isn't the vault", !Vault.is_open ());
    FileUtils.unlink (at ("mounts"));
}

/* The program: its line for the bar, and lock. */
void program (string tree) {
    var bin = Path.build_filename (tree, "bin/vault");
    var said = run ("\"$1\"; \"$1\" lock; echo $?; \"$1\" open 2>/dev/null; echo $?", {bin});
    check ("vault prints its view, and lock is quiet with nothing to lock", "\"class\": \"locked\"" in said && said.has_suffix ("}\n0\n2\n"), said);
    var help = run ("\"$1\" --help; echo $?", {bin});
    check ("--help says how to use it", help == Vault.DOC + "\n0\n", help);
}

void everything () {
    try {
        nothing_yet ();
        open_and_shut ();
        passwords ();
        locked_out ();
        var files = run ("ls /proc/$PPID/fd | wc -l");
        Vault.shut ();
        Vault.enter (WORD);
        documents ();
        check ("no file is left open after them", run ("ls /proc/$PPID/fd | wc -l") == files, run ("ls -l /proc/$PPID/fd"));
        busy ();
        nothing_leaks ();
        if (real) {   // the program reads the kernel's own list, so only here
            Vault.enter (WORD);
            var bin = Path.build_filename (Environment.get_variable ("HYPPUCCIN_ROOT"), "bin/vault");
            var open = run ("\"$1\"", {bin});
            var said = run ("\"$1\" lock 2>&1; echo $?", {bin});
            check ("vault says it's open, and vault lock locks it", "\"class\": \"open\"" in open && said.strip () == "0" && !Vault.is_open ()
                   && !there (Vault.MOUNT ()), open + said);
        }
    } catch (Vault.Error e) {
        check ("ran to its end", false, e.message);
    }
}

int main (string[] args) {
    if (args.length == 3 && args[1] == "--big") {
        scratch = Environment.get_variable ("VAULT_SCRATCH");
        Vault.mounts = Environment.get_variable ("VAULT_REAL") != null ? null : at ("mounts");
        return big_one (args[2]);
    }
    if (args.length != 2) {
        printerr ("usage: vault-test TREE\n");
        return 2;
    }
    try {
        scratch = DirUtils.make_tmp ("vault-test-XXXXXX");
    } catch (FileError e) {
        printerr ("vault-test: %s\n", e.message);
        return 2;
    }
    var path = Environment.get_variable ("PATH") ?? "/usr/bin";
    Environment.set_variable ("HOME", at ("me"), true);
    Environment.set_variable ("XDG_CONFIG_HOME", at ("me/.config"), true);
    Environment.set_variable ("XDG_RUNTIME_DIR", at ("run"), true);
    Environment.set_variable ("HYPPUCCIN_ROOT", args[1], true);
    Environment.set_variable ("VAULT_SCRATCH", scratch, true);
    foreach (var v in new string[] {"calls", "plain", "mounts", "busy", "broken", "bare", "stuck"})
        Environment.set_variable ("VAULT_" + v.up (), at (v), true);
    DirUtils.create_with_parents (at ("run"), 0700);
    DirUtils.create_with_parents (at ("me/Documents"), 0755);
    write (at ("bin/gocryptfs"), GOCRYPTFS, 0755);
    write (at ("bin/fusermount3"), FUSERMOUNT, 0755);

    Environment.set_variable ("PATH", at ("bin") + ":" + path, true);
    Vault.mounts = at ("mounts");
    everything ();
    try {
        with_stand_ins ();
        clipboard ();
        strong ();
    } catch (Vault.Error e) {
        check ("ran to its end", false, e.message);
    }
    program (args[1]);

    // the real one
    Environment.set_variable ("PATH", path, true);
    Environment.set_variable ("VAULT_REAL", "1", true);
    Vault.mounts = null;
    run ("rm -rf \"$1\"/me/Documents/Vault \"$1\"/outside \"$1\"/read-only", {scratch});
    var can = run ("d=$1/try; mkdir -p $d/c $d/m && echo x | gocryptfs -init -q -scryptn 10 -- $d/c && echo x | gocryptfs -q -- $d/c $d/m "
                   + "&& fusermount3 -u $d/m && echo yes 2>/dev/null", {scratch});
    if (can.strip () == "yes") {
        how = "the real gocryptfs: ";
        real = true;
        everything ();
    }
    if (!Vault.is_open () && "vault-test-" in scratch)
        run ("rm -rf --one-file-system \"$1\"", {scratch});
    print ("END\n");
    return failed > 0 ? 1 : 0;
}
}
