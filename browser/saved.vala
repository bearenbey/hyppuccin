/* What Browser keeps for you: the homepage and the search engine you typed in Browser's
 * settings, and your bookmarks. Files in ~/.local/share/hyppuccin/browser that only you can read. */
namespace Saved {
    void keep (string file, string text) {
        DirUtils.create_with_parents (Path.get_dirname (file), 0700);
        try {
            FileUtils.set_contents_full (file, text, -1, FileSetContentsFlags.CONSISTENT, 0600);
        } catch (FileError e) {
            printerr ("browser: %s\n", e.message);
        }
    }

    string kept (string file) {
        string text = "";
        try {
            if (FileUtils.test (file, FileTest.EXISTS))
                FileUtils.get_contents (file, out text);
        } catch (FileError e) {
            printerr ("browser: %s\n", e.message);
        }
        return text;
    }

    /* Lines of "homepage ADDRESS", "search ADDRESS" and "dark yes" or "dark no"; what you left alone has none. */
    public class Settings : Object {
        string file;
        public string home = "";
        public string search = "";
        public string dark = "";   // websites: yes, no, or as the theme is

        public Settings (string file) {
            this.file = file;
            foreach (var line in kept (file).split ("\n")) {
                if (line.has_prefix ("homepage "))
                    home = line.substring (9);
                else if (line.has_prefix ("search "))
                    search = line.substring (7);
                else if (line == "dark yes" || line == "dark no")
                    dark = line.substring (5);
            }
            Address.engine = search;
        }

        /* Each says why it can't be kept, or null once it is. */
        public string? set_home (string typed) {
            string? why;
            var uri = Address.homepage (typed, out why);
            if (uri == null)
                return why;
            home = uri;
            write ();
            return null;
        }

        public string? set_search (string typed) {
            string? why;
            var uri = Address.engine_from (typed, out why);
            if (uri == null)
                return why;
            search = uri;
            Address.engine = uri;
            write ();
            return null;
        }

        public void set_dark (bool on) {
            dark = on ? "yes" : "no";
            write ();
        }

        void write () {
            keep (file, (home != "" ? "homepage " + home + "\n" : "") + (search != "" ? "search " + search + "\n" : "")
                  + (dark != "" ? "dark " + dark + "\n" : ""));
        }
    }

    public class Bookmark : Object {
        public string uri;
        public string title;
        public Bookmark (string uri, string title) {
            this.uri = uri;
            this.title = title;
        }
    }

    /* A line each, the address and the title with a tab between; the newest first. */
    public class Bookmarks : Object {
        string file;
        public GenericArray<Bookmark> all = new GenericArray<Bookmark> ();

        public signal void changed ();

        public Bookmarks (string file) {
            this.file = file;
            foreach (var line in kept (file).split ("\n")) {
                var tab = line.index_of ("\t");
                if (tab > 0)
                    all.add (new Bookmark (line.substring (0, tab), line.substring (tab + 1)));
            }
        }

        public int find (string uri) {
            for (var i = 0; i < all.length; i++)
                if (all[i].uri == uri)
                    return i;
            return -1;
        }

        public void add (string uri, string? title, int at = 0) {
            if (find (uri) >= 0)
                return;
            var name = Regex.split_simple ("\\s+", (title ?? "").strip ());
            var text = string.joinv (" ", name);
            all.insert (at.clamp (0, all.length), new Bookmark (uri, text != "" ? text : Address.site_of (uri)));
            write ();
        }

        public void remove (string uri) {
            var at = find (uri);
            if (at < 0)
                return;
            all.remove_index (at);
            write ();
        }

        void write () {
            var text = new StringBuilder ();
            foreach (var b in all.data)
                text.append (b.uri).append_c ('\t').append (b.title).append_c ('\n');
            keep (file, text.str);
            changed ();
        }
    }
}
