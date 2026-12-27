/* Ads and trackers, kept out with uBlock Origin's lists (rules.vala) by WebKit's own blocker.
 * WebKit wants the lists compiled: some seconds of work, done by a Browser of its own
 * (browser --blocker) the first time and after an update of the lists. Until then, the
 * ones from before are used. A site you've turned it off for is remembered. */
namespace Blocker {
    const string VERSION = "1";   // up by one when rules.vala writes something else

    public class Shield : Object {
        string lists;
        string store_dir;
        string off_file;
        WebKit.UserContentFilter[] filters = {};
        GenericSet<string> off = new GenericSet<string> (str_hash, str_equal);
        public bool working = false;   // the lists are being compiled

        /* The filters are there, or others are. */
        public signal void changed ();

        public Shield (string lists, string store_dir, string off_file) {
            this.lists = lists;
            this.store_dir = store_dir;
            this.off_file = off_file;
            try {
                string text = "";
                if (FileUtils.test (off_file, FileTest.EXISTS) && FileUtils.get_contents (off_file, out text))
                    foreach (var site in text.split ("\n"))
                        if (site != "")
                            off.add (site);
            } catch (FileError e) {
                printerr ("browser: %s\n", e.message);
            }
        }

        public bool installed () {
            return FileUtils.test (lists, FileTest.IS_DIR);
        }

        public bool ready () {
            return filters.length > 0;
        }

        public bool on_for (string site) {
            return !(site in off);
        }

        public void turn (string site, bool on) {
            if (on)
                off.remove (site);
            else
                off.add (site);
            string[] all = {};
            off.foreach ((one) => {
                all += one;
            });
            try {
                FileUtils.set_contents_full (off_file, string.joinv ("\n", all) + "\n", -1, FileSetContentsFlags.CONSISTENT, 0600);
            } catch (FileError e) {
                printerr ("browser: %s\n", e.message);
            }
        }

        public void put_in (WebKit.UserContentManager m, bool on) {
            m.remove_all_filters ();
            if (on)
                foreach (var f in filters)
                    m.add_filter (f);
        }

        /* Loads what's compiled, and has the lists compiled when they've changed. make: how. */
        public async void start (string[] make) {
            if (!installed ())
                return;
            var kept = made (store_dir);
            if (kept.length > 0)
                yield load (kept);
            if (kept.length > 0 && filters.length > 0 && kept[0].has_prefix (stamp (lists) + "-"))
                return;
            working = true;
            try {
                yield new Subprocess.newv (make, SubprocessFlags.NONE).wait_check_async (null);
                yield load (made (store_dir));
            } catch (GLib.Error e) {
                printerr ("browser: the blocker's lists: %s\n", e.message);
            }
            working = false;
            changed ();
        }

        async void load (string[] names) {
            var store = new WebKit.UserContentFilterStore (store_dir);
            WebKit.UserContentFilter[] got = {};
            foreach (var n in names) {
                try {
                    got += yield store.load (n, null);
                } catch (GLib.Error e) {
                    printerr ("browser: the blocker's %s: %s\n", n, e.message);
                    return;   // all of them, or none: an exception may be in the one that's missing
                }
            }
            filters = got;
            changed ();
        }
    }

    /* The compiled lists in store_dir, by name. */
    string[] made (string store_dir) {
        string text = "";
        try {
            if (FileUtils.test (store_dir + "/ready", FileTest.EXISTS) && FileUtils.get_contents (store_dir + "/ready", out text))
                return text.strip ().split ("\n");
        } catch (FileError e) {
            printerr ("browser: %s\n", e.message);
        }
        return {};
    }

    /* Which lists, which WebKit and which rules.vala: another one, and they're compiled again. */
    string stamp (string lists) {
        var sum = new Checksum (ChecksumType.SHA256);
        var text = "%s %u.%u.%u".printf (VERSION, WebKit.get_major_version (), WebKit.get_minor_version (), WebKit.get_micro_version ());
        foreach (var f in Rules.files ()) {
            Posix.Stat s;
            if (Posix.stat (lists + "/" + f, out s) == 0)
                text += " %s %lld %lld".printf (f, (int64) s.st_size, (int64) s.st_mtime);
        }
        sum.update (text.data, text.length);
        return sum.get_string ().substring (0, 16);
    }

    /* browser --blocker: compiles the lists, then says so in `ready` and clears the old ones. */
    public int compile (string lists, string store_dir) {
        DirUtils.create_with_parents (store_dir, 0700);
        var set = new Rules.Set ();
        set.read (lists);
        var lists_json = set.written ();
        var id = stamp (lists);
        var store = new WebKit.UserContentFilterStore (store_dir);
        string[] names = {};
        foreach (var n in lists_json.get_keys_as_array ())
            names += id + "-" + n;
        var left = names.length;
        var failed = left == 0;
        var loop = new MainLoop ();
        foreach (var name in names) {
            var n = name;
            store.save.begin (n, new Bytes (lists_json[n.substring (id.length + 1)].data), null, (o, res) => {
                try {
                    store.save.end (res);
                } catch (GLib.Error e) {
                    printerr ("browser: the blocker's %s: %s\n", n, e.message);
                    failed = true;
                }
                if (--left == 0)
                    loop.quit ();
            });
        }
        if (left > 0)
            loop.run ();
        if (failed)
            return 1;
        try {
            FileUtils.set_contents (store_dir + "/ready", string.joinv ("\n", names) + "\n");
        } catch (FileError e) {
            printerr ("browser: %s\n", e.message);
            return 1;
        }
        store.fetch_identifiers.begin (null, (o, res) => {
            string[] gone = {};
            foreach (var n in store.fetch_identifiers.end (res))
                if (!(n in names))
                    gone += n;
            left = gone.length;
            if (left == 0)
                loop.quit ();
            foreach (var n in gone)
                store.remove.begin (n, null, (o2, res2) => {
                    try {
                        store.remove.end (res2);
                    } catch (GLib.Error e) {   // it stays, unused
                    }
                    if (--left == 0)
                        loop.quit ();
                });
        });
        loop.run ();
        return 0;
    }
}
