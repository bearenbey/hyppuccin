/* The vault: a folder in your documents that holds only encrypted files. gocryptfs makes it,
 * opens it and encrypts what goes in, so any Linux with gocryptfs opens it too. In it are your
 * passwords for websites (Logins/passwords.json) and your documents (Documents/).
 *
 *   vault         the bar's item, once
 *   vault lock    lock it
 *
 * While it's open, what's in it is at MOUNT (), a folder only you can read, in the runtime
 * folder. Locked, that path leads nowhere: everything written goes into a folder that's only
 * there while the vault is open, so nothing can land beside it unencrypted.
 *
 * It locks when the screen does (hypridle.conf, lock.sh), at login and log out, and after
 * IDLE unused. No password is ever on a command line: gocryptfs and wl-copy read it from
 * their stdin. */
namespace Vault {
    public const string DOC = """vault prints the bar's vault item, and locks the vault.

  vault           print it once, as the bar shows it: one JSON line
  vault lock      lock it (nothing happens when it's locked already)
  vault --help    this text

The vault is the folder Vault in your documents. Only the bar's drawer opens it,
because its password is always typed. Without hyppuccin, gocryptfs opens it:
gocryptfs ~/Documents/Vault AN-EMPTY-FOLDER""";

    public errordomain Error {
        NO,         // it can't be done, and the message says why
        PASSWORD    // that isn't the password
    }

    public enum State {
        NEEDS,      // gocryptfs isn't installed
        NONE,       // no vault yet
        TAKEN,      // a folder called Vault that isn't one
        LOCKED,
        OPEN
    }

    public const string GLYPH = "\xf3\xb0\xa9\xaa";   // U+F0A6A safe
    public const string IDLE = "10m";       // unused for this long, and gocryptfs locks it
    public const string COST = "17";        // scrypt's: each guess at the password takes about 0.2 s and 128 MB
    public const int LEAST = 8;             // characters of the vault's password
    public const int CLEARS = 30;           // s, until a copied password is gone from the clipboard
    const int VERSION = 1;                  // passwords.json's

    public string? mounts = null;   // the tests' seam: the kernel's list of what's mounted

    [CCode (cname = "mkdirat", cheader_filename = "sys/stat.h")]
    extern int mkdirat (int folder, string name, Posix.mode_t mode);
    [CCode (cname = "futimens", cheader_filename = "sys/stat.h")]
    extern int futimens (int fd, [CCode (array_length = false)] Posix.timespec[] times);
    [CCode (cname = "posix_fadvise", cheader_filename = "fcntl.h")]
    extern int fadvise (int fd, int64 from, int64 length, int advice);
    [CCode (cname = "POSIX_FADV_DONTNEED", cheader_filename = "fcntl.h")]
    extern const int DONTNEED;

    /* The folder with the encrypted files. */
    public string FOLDER () {
        var home = Environment.get_variable ("HOME") ?? Environment.get_home_dir ();
        var xdg = Environment.get_user_special_dir (UserDirectory.DOCUMENTS);
        return Path.build_filename (xdg != null && xdg != "" && xdg != home ? xdg : Path.build_filename (home, "Documents"), "Vault");
    }

    /* Where it's open. */
    public string MOUNT () {
        return Path.build_filename (Common.RUNTIME_DIR (), "hyppuccin-vault");
    }

    public string LOGINS () {
        return Path.build_filename (MOUNT (), "Logins", "passwords.json");
    }

    public string DOCUMENTS () {
        return Path.build_filename (MOUNT (), "Documents");
    }

    /* Whether it's open: the kernel's list says so, and the folder itself isn't asked, which
     * would count as using it. */
    public bool is_open () {
        // the list writes these four as octal
        var at = MOUNT ().replace ("\\", "\\134").replace (" ", "\\040").replace ("\t", "\\011").replace ("\n", "\\012");
        foreach (var line in Common.lines (Common.read (mounts ?? "/proc/self/mountinfo") ?? "")) {
            var words = line.split (" ");
            if (words.length > 4 && words[4] == at && " - fuse.gocryptfs " in line)
                return true;
        }
        return false;
    }

    public State state () {
        if (is_open ())
            return State.OPEN;
        if (Environment.find_program_in_path ("gocryptfs") == null)
            return State.NEEDS;
        if (FileUtils.test (Path.build_filename (FOLDER (), "gocryptfs.conf"), FileTest.EXISTS))
            return State.LOCKED;
        try {
            return Dir.open (FOLDER ()).read_name () == null ? State.NONE : State.TAKEN;
        } catch (FileError e) {
            // a folder that can't be read, or a file of that name, isn't "none yet"
            return e is FileError.NOENT && !FileUtils.test (FOLDER (), FileTest.IS_SYMLINK) ? State.NONE : State.TAKEN;
        }
    }

    // ── Open and lock ──

    /* Run gocryptfs with the password on its stdin. → its exit status */
    int crypt (string[] argv, string password, out string said) throws Error {
        try {
            var p = new Subprocess.newv (argv, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_PIPE);
            Bytes err;
            p.communicate (new Bytes (password.data), null, null, out err);
            said = last_line (err);
            return p.get_if_exited () ? p.get_exit_status () : -1;
        } catch (GLib.Error e) {
            throw new Error.NO (Common.not_run (e, "gocryptfs"));
        }
    }

    string last_line (Bytes b) {
        var text = new StringBuilder ();
        text.append_len ((string) b.get_data (), (ssize_t) b.get_size ());
        var lines = Common.lines (text.str.make_valid ().strip ());
        return lines.length > 0 ? lines[lines.length - 1] : "";
    }

    /* Make the vault, and open it. */
    public void create (string password) throws Error {
        if (password.char_count () < LEAST)
            throw new Error.NO ("Use at least %d characters.".printf (LEAST));
        if (state () != State.NONE)
            throw new Error.NO ("There's a Vault folder already.");
        if (DirUtils.create_with_parents (FOLDER (), 0700) != 0)
            throw new Error.NO (Common.couldnt ("make", FOLDER (), Posix.errno));
        string said;
        if (crypt ({"gocryptfs", "-init", "-q", "-scryptn", COST, "--", FOLDER ()}, password, out said) != 0) {
            DirUtils.remove (FOLDER ());   // only when it's empty
            throw new Error.NO (said != "" ? "Couldn't make the vault: " + said : "Couldn't make the vault.");
        }
        enter (password);
    }

    public void enter (string password) throws Error {
        if (is_open ())
            return;
        if (password == "")
            throw new Error.PASSWORD ("Type the vault's password.");
        // what a gocryptfs that crashed left mounted has gone from the list, or it's detached here
        var at = MOUNT ();
        DirUtils.remove (at);
        if (DirUtils.create (at, 0700) != 0)   // there already, with something in it, or somebody else's
            throw new Error.NO (Common.couldnt ("make", at, Posix.errno));
        string said;
        var status = crypt ({"gocryptfs", "-q", "-nosuid", "-nodev", "-noexec", "-idle", IDLE, "-fsname", "vault", "--", FOLDER (), at},
                            password, out said);
        if (status != 0) {
            DirUtils.remove (at);
            if (status == 12)   // gocryptfs's own number for it
                throw new Error.PASSWORD ("That isn't the password.");
            throw new Error.NO (said != "" ? "Couldn't open the vault: " + said : "Couldn't open the vault.");
        }
        try {
            rooms (at);
        } catch (Error e) {
            shut ();
            throw e;
        }
        Common.bar_signal ();
    }

    /* The two folders in it, made through the open vault itself: were it locked in between, a path
     * would make them outside. */
    void rooms (string at) throws Error {
        var fd = Posix.open (at, Posix.O_RDONLY | Posix.O_DIRECTORY | Posix.O_CLOEXEC);
        if (fd < 0)
            throw new Error.NO (Common.couldnt ("open", at, Posix.errno));
        var why = 0;
        if (!is_open ())
            why = Posix.ENOENT;
        foreach (var name in new string[] {"Logins", "Documents"})
            if (why == 0 && mkdirat (fd, name, 0700) != 0 && Posix.errno != Posix.EEXIST)
                why = Posix.errno;
        Posix.close (fd);
        if (why != 0)
            throw new Error.NO (Common.couldnt ("make its folders in", at, why));
    }

    /* Lock it, also while a program has a file of it open: that program keeps that one file until
     * it lets go, and nothing else can be opened. */
    public void shut () throws Error {
        if (!is_open ())
            return;
        string out_text, err_text = "";
        var status = -1;
        foreach (var how in new string[] {"-u", "-uz"}) {
            try {
                status = Common.capture ({"fusermount3", how, MOUNT ()}, out out_text, out err_text);
            } catch (GLib.Error e) {
                err_text = e.message;
            }
            if (status == 0)
                break;
        }
        if (status != 0 && is_open ())
            throw new Error.NO ("Couldn't lock the vault: " + err_text.strip ());
        DirUtils.remove (MOUNT ());
        Common.bar_signal ();
    }

    // ── Passwords ──

    public class Login : Object {
        public string id;          // its own, so two for one website stay two
        public string site;
        public string user;
        public string password;

        public Login (string id, string site, string user, string password) {
            this.id = id;
            this.site = site;
            this.user = user;
            this.password = password;
        }
    }

    Mutex writing;   // one change at a time: each reads the list, and writes it whole

    /* Every login, by website. Throws when they can't be read: that's not the same as none, and
     * nothing may be written over them then. */
    public GenericArray<Login> logins () throws Error {
        var found = new GenericArray<Login> ();
        string text;
        size_t size;
        try {
            FileUtils.get_contents (LOGINS (), out text, out size);
        } catch (FileError e) {
            if (e is FileError.NOENT && is_open ())
                return found;
            throw new Error.NO (is_open () ? "Couldn't read the passwords. Nothing was changed." : "The vault is locked.");
        }
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text, (ssize_t) size);
        } catch (GLib.Error e) {
            throw new Error.NO ("Couldn't read the passwords. Nothing was changed.");
        }
        var root = parser.get_root ();
        var list = root != null && root.get_node_type () == Json.NodeType.OBJECT ? root.get_object ().get_member ("logins") : null;
        if (list == null || list.get_node_type () != Json.NodeType.ARRAY)
            throw new Error.NO ("Couldn't read the passwords. Nothing was changed.");
        if ((int) (Common.number (root.get_object ().get_member ("version")) ?? 0) > VERSION)
            throw new Error.NO ("A newer hyppuccin wrote these passwords. Update this one to read them.");
        foreach (var n in Common.elements (list)) {
            if (n.get_node_type () != Json.NodeType.OBJECT)
                throw new Error.NO ("Couldn't read the passwords. Nothing was changed.");
            var o = n.get_object ();
            found.add (new Login (Common.text_of (o, "id"), Common.text_of (o, "site"), Common.text_of (o, "user"),
                                  Common.text_of (o, "password")));
        }
        found.sort ((a, b) => {
            var c = a.site.casefold ().collate (b.site.casefold ());
            return c != 0 ? c : a.user.collate (b.user);
        });
        return found;
    }

    void keep (GenericArray<Login> all) throws Error {
        var b = new Json.Builder ();
        b.begin_object ().set_member_name ("version").add_int_value (VERSION).set_member_name ("logins").begin_array ();
        foreach (var l in all.data)
            b.begin_object ().set_member_name ("id").add_string_value (l.id).set_member_name ("site").add_string_value (l.site)
             .set_member_name ("user").add_string_value (l.user).set_member_name ("password").add_string_value (l.password).end_object ();
        b.end_array ().end_object ();
        var g = new Json.Generator ();
        g.root = b.get_root ();
        try {   // beside it, onto the disk, then in its place. Locked, its folder isn't there, and it fails
            FileUtils.set_contents_full (LOGINS (), g.to_data (null), -1, FileSetContentsFlags.CONSISTENT | FileSetContentsFlags.DURABLE, 0600);
        } catch (FileError e) {
            throw new Error.NO (is_open () ? "Couldn't save it: " + e.message : "The vault is locked. Nothing was saved.");
        }
    }

    /* Add a login, or put it in the place of the one with its id. */
    public void save (Login l) throws Error {
        if (l.site.strip () == "" || l.password == "")
            throw new Error.NO (l.site.strip () == "" ? "Type the website." : "Type the password.");
        writing.lock ();
        try {
            var all = logins ();
            var at = place (all, l.id);
            if (l.id == "")
                l.id = Uuid.string_random ();
            if (at >= 0)
                all[at] = l;
            else
                all.add (l);
            keep (all);
        } finally {
            writing.unlock ();
        }
    }

    /* Take a login out. → what it was, for Undo (save () puts it back); null when it's gone already */
    public Login? forget (string id) throws Error {
        writing.lock ();
        try {
            var all = logins ();
            var at = place (all, id);
            if (at < 0)
                return null;
            var was = all[at];
            all.remove_index (at);
            keep (all);
            return was;
        } finally {
            writing.unlock ();
        }
    }

    int place (GenericArray<Login> all, string id) {
        for (var i = 0; i < all.length; i++)
            if (id != "" && all[i].id == id)
                return i;
        return -1;
    }

    // Letters, digits and signs that can't be taken for one another (no O and 0, no l, I and 1)
    const string[] SETS = {"abcdefghijkmnopqrstuvwxyz", "ABCDEFGHJKLMNPQRSTUVWXYZ", "23456789", "!#%+-=?@_"};

    /* A strong password: `length` characters from the kernel's own random bytes, some of each set. */
    public string strong (int length = 20) throws Error {
        var all = string.joinv ("", SETS);
        var random = FileStream.open ("/dev/urandom", "rb");
        if (random == null)
            throw new Error.NO ("Couldn't make a password. Type one.");
        while (true) {
            var made = new StringBuilder ();
            uint8 b[1];
            while (made.len < length) {
                if (random.read (b) != 1)
                    throw new Error.NO ("Couldn't make a password. Type one.");
                if (b[0] < 256 - 256 % all.length)   // the rest would make the first ones likelier
                    made.append_c (all[b[0] % all.length]);
            }
            var each = true;
            foreach (var s in SETS) {
                var some = false;
                for (var i = 0; i < made.len; i++)
                    some = some || s.index_of_char (made.str[i]) >= 0;
                each = each && some;
            }
            if (each)
                return made.str;
        }
    }

    /* Onto the clipboard for CLEARS seconds, marked as a secret, so the clipboard history leaves it
     * out. wl-copy holds it, and what it holds goes with it. Something else copied meanwhile stays. */
    public void copy (string text) throws Error {
        try {
            var p = new Subprocess.newv ({"timeout", CLEARS.to_string (), "wl-copy", "--foreground", "--sensitive", "--type", "text/plain"},
                                         SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
            size_t n;
            var pipe = p.get_stdin_pipe ();
            pipe.write_all (text.data, out n);
            pipe.close ();
        } catch (GLib.Error e) {
            throw new Error.NO ("Couldn't copy it.");
        }
    }

    // ── Documents ──

    public class Document : Object {
        public string name;
        public int64 size;
    }

    public GenericArray<Document> documents () throws Error {
        var found = new GenericArray<Document> ();
        try {
            var each = File.new_for_path (DOCUMENTS ()).enumerate_children ("standard::name,standard::size,standard::type",
                                                                            FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
            FileInfo? i;
            while ((i = each.next_file ()) != null)
                if (i.get_file_type () == FileType.REGULAR)
                    found.add (new Document () { name = i.get_name (), size = i.get_size () });
        } catch (GLib.Error e) {
            throw new Error.NO (is_open () ? "Couldn't read the documents." : "The vault is locked.");
        }
        found.sort ((a, b) => Common.path_cmp (a.name, b.name));
        return found;
    }

    /* Move the file at `path` into the vault, under the name `named` (null: its own). → its name there */
    public string take_in (string path, string? named = null) throws Error {
        if (!is_open ())
            throw new Error.NO ("The vault is locked.");
        if (inside (path))
            throw new Error.NO ("That's in the vault already.");
        return Path.get_basename (move (path, DOCUMENTS (), named ?? Path.get_basename (path)));
    }

    /* Move the document `name` out of the vault into `folder`, unencrypted, under the name `named`
     * (null: its own). → where it is now */
    public string take_out (string name, string folder, string? named = null) throws Error {
        if (!is_open ())
            throw new Error.NO ("The vault is locked.");
        if (inside (folder))
            throw new Error.NO ("That folder is the vault's own. Choose another one.");
        return move (Path.build_filename (DOCUMENTS (), name), folder, named ?? name);
    }

    bool inside (string path) {
        var real = (Posix.realpath (path) ?? path) + "/";
        foreach (var own in new string[] {FOLDER (), MOUNT ()})
            if (real.has_prefix ((Posix.realpath (own) ?? own) + "/"))
                return true;
        return false;
    }

    /* The file at `from` into the folder `to`, called name: copied, onto the disk, read back and compared, and
     * only then does the first one go. It never takes another file's place. Whatever fails, the
     * first one stays and the copy goes. */
    string move (string from, string to, string name) throws Error {
        var shown = Filename.display_basename (from);
        var src = Posix.open (from, Posix.O_RDONLY | Posix.O_NOFOLLOW | Posix.O_NONBLOCK | Posix.O_CLOEXEC);
        if (src < 0)
            throw new Error.NO (Posix.errno == Posix.ELOOP ? shown + " is a link. Choose the file itself."
                                                           : Common.couldnt ("read", from, Posix.errno));
        string? path = null;
        var dst = -1;
        try {
            Posix.Stat before, after, there;
            if (Posix.fstat (src, out before) != 0 || !Posix.S_ISREG (before.st_mode))
                throw new Error.NO (shown + " isn't a file. Only files go in and out.");
            for (var n = 1; dst < 0; n++) {
                path = Path.build_filename (to, n == 1 ? name : numbered (name, n));
                dst = Posix.open (path, Posix.O_RDWR | Posix.O_CREAT | Posix.O_EXCL | Posix.O_CLOEXEC, 0600);
                if (dst < 0 && (Posix.errno != Posix.EEXIST || n > 999)) {
                    var why = Posix.errno;
                    var where = path;
                    path = null;   // nothing of ours is there
                    throw new Error.NO (Common.couldnt ("write", where, why));
                }
            }
            var sum = pour (src, dst, from, path);
            if (Posix.fsync (dst) != 0)
                throw new Error.NO (Common.couldnt ("write", path, Posix.errno));
            fadvise (dst, 0, 0, DONTNEED);   // read back from where it is, not from memory
            Posix.lseek (dst, 0, Posix.SEEK_SET);
            if (pour (dst, -1, path, path) != sum)
                throw new Error.NO ("The copy of %s isn't the same as the file. Nothing was moved.".printf (shown));
            // changed or replaced meanwhile: then what's there now was never copied
            var asked = Posix.fstat (src, out after) + Posix.lstat (from, out there);
            if (asked != 0 || after.st_size != before.st_size
                || after.st_mtim.tv_sec != before.st_mtim.tv_sec || after.st_mtim.tv_nsec != before.st_mtim.tv_nsec
                || there.st_ino != before.st_ino || there.st_dev != before.st_dev)
                throw new Error.NO (shown + " changed while it was copied. Nothing was moved. Try again.");
            Posix.timespec times[2] = {before.st_atim, before.st_mtim};
            futimens (dst, times);
            settle (to);
            if (FileUtils.unlink (from) != 0)
                throw new Error.NO (Common.couldnt ("remove", from, Posix.errno) + " Nothing was moved.");
            settle (Path.get_dirname (from));
            Posix.close (dst);
            Posix.close (src);
            return path;
        } catch (Error e) {
            if (dst >= 0)
                Posix.close (dst);
            if (path != null)
                FileUtils.unlink (path);
            Posix.close (src);
            throw e;
        }
    }

    /* Everything from src into dst (dst < 0: only read). → its checksum */
    string pour (int src, int dst, string from, string to) throws Error {
        var sum = new Checksum (ChecksumType.SHA256);
        var buffer = new uint8[1 << 17];
        while (true) {
            var n = Posix.read (src, buffer, buffer.length);
            if (n < 0 && Posix.errno == Posix.EINTR)
                continue;
            if (n < 0)
                throw new Error.NO (Common.couldnt ("read", from, Posix.errno));
            if (n == 0)
                return sum.get_string ();
            sum.update (buffer, (size_t) n);
            ssize_t done = 0;
            while (dst >= 0 && done < n) {
                var w = Posix.write (dst, (uint8*) buffer + done, (size_t) (n - done));
                if (w < 0 && Posix.errno == Posix.EINTR)
                    continue;
                if (w < 0)
                    throw new Error.NO (Common.couldnt ("write", to, Posix.errno));
                done += w;
            }
        }
    }

    /* What a folder holds, onto the disk (not every kind of disk can: then it's as good as it gets). */
    void settle (string folder) {
        var fd = Posix.open (folder, Posix.O_RDONLY | Posix.O_DIRECTORY | Posix.O_CLOEXEC);
        if (fd < 0)
            return;
        Posix.fsync (fd);
        Posix.close (fd);
    }

    /* passport.pdf → passport (2).pdf */
    string numbered (string name, int n) {
        var dot = name.last_index_of (".");
        return dot > 0 ? "%s (%d)%s".printf (name.substring (0, dot), n, name.substring (dot)) : "%s (%d)".printf (name, n);
    }

    /* {icon, text, class} for the bar (bard reads it). */
    public string[] view () {
        var open = is_open ();
        return {GLYPH, open ? "Open" : "Locked", open ? "open" : "locked"};
    }

#if VAULT_MAIN
    int main (string[] args) {
        if (Common.command (args, DOC, {"lock"}) == "lock") {
            try {
                shut ();
            } catch (Error e) {
                printerr ("vault: %s\n", e.message);
                return 1;
            }
        } else {
            Common.print_view (view ());
        }
        return 0;
    }
#endif
}
