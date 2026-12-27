/* Ads and trackers, kept out with the lists you chose (filters.vala, rules.vala) by WebKit's own
 * blocker. WebKit wants the lists compiled: some seconds of work, done by a Browser of its own
 * (browser --blocker) the first time and when the lists change. It downloads the ones that
 * aren't here too. Until it's done, the ones from before are used. A site you've turned it off for is remembered. */
namespace Blocker {
    const string VERSION = "2";   // up by one when rules.vala writes something else

    public class Shield : Object {
        public Lists.Choice choice;
        string store_dir;
        string off_file;
        WebKit.UserContentFilter[] filters = {};
        GenericSet<string> off = new GenericSet<string> (str_hash, str_equal);
        public bool working = false;   // the lists are being compiled
        public bool failed = false;    // …and that went wrong
        public bool none = false;      // no list is on, and no filter of yours
        string[] make = {};
        bool wanted = false;           // the choice changed while it was working
        bool wanted_again = false;

        /* The filters are there, or others are. */
        public signal void changed ();
        /* It starts reading the lists, or it's done. */
        public signal void progress ();

        public Shield (Lists.Choice choice, string store_dir, string off_file) {
            this.choice = choice;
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
            return choice.all.length > 0;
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
            this.make = make;
            if (!installed ())
                return;
            var kept = made (store_dir);
            var loaded = kept.length > 0 && yield load (kept);
            if (loaded && kept[0].has_prefix (stamp (choice) + "-") && !missing ())
                return;
            yield read ();
        }

        bool missing () {
            foreach (var l in choice.chosen ())
                if (!choice.there (l))
                    return true;
            return false;
        }

        /* Reads the lists you chose; again: downloads them once more first. */
        public async void read (bool again = false) {
            wanted = true;
            wanted_again = wanted_again || again;
            if (working)
                return;
            working = true;
            progress ();
            while (wanted) {
                var argv = make;
                if (wanted_again)
                    argv += "again";
                wanted = wanted_again = false;
                try {
                    yield new Subprocess.newv (argv, SubprocessFlags.NONE).wait_check_async (null);
                    failed = !yield load (made (store_dir));
                } catch (GLib.Error e) {
                    printerr ("browser: the blocker's lists: %s\n", e.message);
                    failed = true;
                }
            }
            working = false;
            changed ();
            progress ();
        }

        async bool load (string[] names) {
            var store = new WebKit.UserContentFilterStore (store_dir);
            WebKit.UserContentFilter[] got = {};
            var nothing = names.length == 1 && names[0].has_suffix (NONE);
            foreach (var n in names) {
                if (nothing)
                    break;
                try {
                    got += yield store.load (n, null);
                } catch (GLib.Error e) {
                    printerr ("browser: the blocker's %s: %s\n", n, e.message);
                    return false;   // all of them, or none: an exception may be in the one that's missing
                }
            }
            filters = got;
            none = nothing;
            changed ();
            return nothing || got.length > 0;
        }

        /* How many filters a list has, and how many of them can't work here; false when it isn't in use. */
        public bool counts (string id, out int all, out int left_out) {
            all = left_out = 0;
            foreach (var line in Saved.kept (store_dir + "/report").split ("\n")) {
                var p = line.split ("\t");
                if (p.length == 3 && p[0] == id) {
                    all = int.parse (p[1]);
                    left_out = int.parse (p[2]);
                    return true;
                }
            }
            return false;
        }
    }

    const string NONE = "-none";   // the name that stands for no list at all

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
    string stamp (Lists.Choice choice) {
        var text = "%s %u.%u.%u".printf (VERSION, WebKit.get_major_version (), WebKit.get_minor_version (), WebKit.get_micro_version ())
                   + choice.state ();
        return Checksum.compute_for_string (ChecksumType.SHA256, text).substring (0, 16);
    }

    /* browser --blocker: downloads what's missing, compiles the lists, then says so in `ready`, how
     * many filters each has in `report`, and clears the old ones. */
    public int compile (Lists.Choice choice, string store_dir, bool again = false) {
        DirUtils.create_with_parents (store_dir, 0700);
        choice.fetch (again);
        var id = stamp (choice);
        var before = made (store_dir);
        if (before.length > 0 && before[0].has_prefix (id + "-"))
            return 0;
        var sources = choice.sources ();
        var set = new Rules.Set ();
        set.take (sources);
        var report = "";
        foreach (var s in sources)
            report += "%s\t%d\t%d\n".printf (s.id, s.net.length + s.hide.length, s.left_out);
        var lists_json = set.written ();
        var store = new WebKit.UserContentFilterStore (store_dir);
        string[] names = {};
        foreach (var n in lists_json.get_keys_as_array ())
            names += id + "-" + n;
        var left = names.length;
        var failed = false;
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
        if (names.length == 0)
            names = {id + NONE};
        try {
            FileUtils.set_contents (store_dir + "/report", report);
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
