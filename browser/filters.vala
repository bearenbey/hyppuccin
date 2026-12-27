/* The filter lists Browser can use, and the ones you chose. Their names and addresses are
 * uBlock Origin's own (assets.json in Arch's ublock-origin package). A few come with the
 * package; another is downloaded when you turn it on, and again only when you ask. What you
 * turned on or off, and the filters you typed, are kept beside the bookmarks. */
namespace Lists {
    public const string MINE = "mine";   // your own filters, in the report

    /* The groups, as they're shown: uBlock Origin's name for one, and hyppuccin's. */
    public const string[] GROUPS = {"default", "ads", "privacy", "malware", "cookies", "social", "annoyances", "regions"};
    public const string[] NAMES = {"Built in", "Ads", "Trackers", "Harmful sites", "Cookie notices", "Social widgets", "Annoyances",
                                   "Languages and regions"};

    public class List : Object {
        public string id;
        public string title;
        public string about = "";    // a region's countries
        public string group;
        public string? here = null;  // the package's copy
        public string[] from = {};   // where it's downloaded, when the package has none
        public bool normally;        // on, until you say otherwise

        public bool harmful () {
            return group == "malware" || id == "ublock-badware";
        }
    }

    public class Choice : Object {
        public GenericArray<List> all = new GenericArray<List> ();
        public GenericArray<string> own = new GenericArray<string> ();
        public string assets;
        string kept;        // the folder of what you chose
        string downloads;
        HashTable<string, bool> turned = new HashTable<string, bool> (str_hash, str_equal);

        public Choice (string assets, string kept, string downloads) {
            this.assets = assets;
            this.kept = kept;
            this.downloads = downloads;
            if (FileUtils.test (assets + "/assets.json", FileTest.EXISTS))
                read ();
            foreach (var line in Saved.kept (kept + "/lists").split ("\n")) {
                if (line.has_prefix ("on "))
                    turned[line.substring (3)] = true;
                else if (line.has_prefix ("off "))
                    turned[line.substring (4)] = false;
            }
            foreach (var line in Saved.kept (kept + "/my-filters").split ("\n"))
                if (line.strip () != "")
                    own.add (line.strip ());
        }

        void read () {
            try {
                var parser = new Json.Parser ();
                parser.load_from_file (assets + "/assets.json");
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                    return;
                root.get_object ().foreach_member ((o, id, node) => {
                    if (node.get_node_type () == Json.NodeType.OBJECT && Regex.match_simple ("^[A-Za-z0-9_-]+$", id))
                        add (id, node.get_object ());
                });
            } catch (GLib.Error e) {
                printerr ("browser: %s\n", e.message);
            }
        }

        void add (string id, Json.Object o) {
            if (word (o, "content") != "filters")
                return;
            var l = new List ();
            l.id = id;
            l.group = word (o, "group2");
            if (!(l.group in GROUPS))
                l.group = word (o, "group") == "multipurpose" ? "ads" : word (o, "group");
            if (!(l.group in GROUPS))
                return;
            l.normally = !(o.has_member ("off") && o.get_boolean_member_with_default ("off", false));
            name (l, word (o, "title"));
            string[] from = {};
            foreach (var member in new string[] {"cdnURLs", "contentURL"})   // the first are whole; the others can be in parts
                foreach (var a in words (o, member)) {
                    if (a.has_prefix ("https://") && !(a in from))
                        from += a;
                    var file = assets + "/" + a.substring (a.has_prefix ("assets/") ? 7 : 0);
                    if (l.here == null && a.has_prefix ("assets/") && FileUtils.test (file, FileTest.IS_REGULAR))
                        l.here = file;
                }
            l.from = from;
            if (l.here != null || from.length > 0)
                all.add (l);
        }

        /* "🇪🇸es 🇲🇽mx: EasyList Spanish" is EasyList Spanish, for ES and MX. */
        void name (List l, string title) {
            l.title = title != "" ? title : l.id;
            var colon = title.index_of (": ");
            if (l.group != "regions" || colon < 0)
                return;
            string[] codes = {};
            foreach (var part in title.substring (0, colon).split (" ")) {
                var code = "";
                for (var i = 0; i < part.length; i++)
                    if (part[i] >= 'a' && part[i] <= 'z')
                        code += part[i].to_string ();
                if (code != "")
                    codes += code.up ();
            }
            l.about = string.joinv (", ", codes);
            l.title = title.substring (colon + 2);
        }

        string word (Json.Object o, string member) {
            return o.has_member (member) && o.get_member (member).get_value_type () == typeof (string) ? o.get_string_member (member) : "";
        }

        /* One address, or several. */
        string[] words (Json.Object o, string member) {
            if (word (o, member) != "")
                return {word (o, member)};
            string[] got = {};
            if (o.has_member (member) && o.get_member (member).get_node_type () == Json.NodeType.ARRAY)
                foreach (var n in o.get_array_member (member).get_elements ())
                    if (n.get_value_type () == typeof (string))
                        got += n.get_string ();
            return got;
        }

        public bool on (List l) {
            return l.id in turned ? turned[l.id] : l.normally;
        }

        public List[] chosen () {
            List[] some = {};
            foreach (var l in all.data)
                if (on (l))
                    some += l;
            return some;
        }

        public void turn (List l, bool on) {
            if (on == l.normally)
                turned.remove (l.id);
            else
                turned[l.id] = on;
            var text = "";
            foreach (var id in turned.get_keys ())
                text += (turned[id] ? "on " : "off ") + id + "\n";
            Saved.keep (kept + "/lists", text);
        }

        /* Says why a filter can't be kept, or null once it is. */
        public string? add_own (string typed, int at = -1) {
            var line = typed.strip ();
            if (line == "")
                return "Type a filter first.";
            if (own.find_with_equal_func (line, str_equal))
                return "That one is there already.";
            if (!Rules.works (line))
                return "Browser can't use that filter.";
            own.insert (at < 0 ? own.length : at.clamp (0, own.length), line);
            keep_own ();
            return null;
        }

        public void remove_own (string line) {
            uint at;
            if (!own.find_with_equal_func (line, str_equal, out at))
                return;
            own.remove_index (at);
            keep_own ();
        }

        void keep_own () {
            Saved.keep (kept + "/my-filters", own.length > 0 ? string.joinv ("\n", own.data) + "\n" : "");
        }

        /* Where the list is, on this computer or once it's downloaded. */
        public string path (List l) {
            return l.here ?? downloads + "/" + l.id + ".txt";
        }

        public bool there (List l) {
            return FileUtils.test (path (l), FileTest.IS_REGULAR);
        }

        /* The chosen lists that aren't here, or (again) all that come from elsewhere. Which ones
         * couldn't be had is in `failed`; one that's here already then stays as it was. */
        public void fetch (bool again) {
            var text = "";
            foreach (var l in chosen ())
                if (l.here == null && (again || !there (l)) && !download (l))
                    text += l.id + "\n";
            Saved.keep (downloads + "/failed", text);
        }

        public string[] failed () {
            var text = Saved.kept (downloads + "/failed").strip ();
            return text != "" ? text.split ("\n") : new string[0];
        }

        bool download (List l) {
            DirUtils.create_with_parents (downloads, 0700);
            var part = path (l) + ".part";
            foreach (var address in l.from) {
                try {
                    int status;
                    string said;
                    Process.spawn_sync (null, {"curl", "-sSfL", "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "10",
                                               "-m", "60", "--max-filesize", "30000000", "-o", part, address}, null,
                                        SpawnFlags.SEARCH_PATH, null, null, out said, out status);
                    if (status == 0 && is_list (part) && FileUtils.rename (part, path (l)) == 0)
                        return true;
                    printerr ("browser: %s: %s\n", address, said.strip () != "" ? said.strip () : "not a filter list");
                } catch (SpawnError e) {
                    printerr ("browser: %s\n", e.message);
                    break;
                }
            }
            FileUtils.unlink (part);
            return false;
        }

        /* A list, and not the page of a Wi-Fi that wants you to log in. */
        bool is_list (string file) {
            var text = Saved.kept (file);
            return text.validate () && !text.strip ().has_prefix ("<") && Rules.filters (text).length > 0;
        }

        /* What the rules are made from. */
        public Rules.Source[] sources () {
            Rules.Source[] some = {};
            foreach (var l in chosen ())
                if (there (l))
                    some += new Rules.Source (l.id, Rules.lines (path (l)), l.harmful ());
            if (own.length > 0)
                some += new Rules.Source (MINE, own.data, false, true);
            return some;
        }

        /* Changes when a list does, or your choice of them. */
        public string state () {
            var text = "";
            foreach (var l in chosen ()) {
                Posix.Stat s;
                if (Posix.stat (path (l), out s) == 0)
                    text += " %s %lld %lld".printf (l.id, (int64) s.st_size, (int64) s.st_mtime);
            }
            return text + "\n" + string.joinv ("\n", own.data);
        }
    }
}
