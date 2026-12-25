/* The pictures beside the one shown, which the viewer's Left and Right step through:
 * in Files' order (natural and case-insensitive, so "photo2" comes before "photo10").
 * A picture is a file glycin reads, told from its name only, so a folder of thousands
 * lists at once. Hidden ones count only when the one opened is hidden itself. */
namespace Pictures {
    HashTable<string, bool>? known = null;

    /* The types glycin reads (image/png, image/jpeg…), as it lists them. */
    public HashTable<string, bool> TYPES () {
        if (known == null) {
            known = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var t in Gly.Loader.get_mime_types ())
                known[t] = true;
        }
        return known;
    }

    /* Whether a content type is a picture glycin reads (an alias too: image/x-png). */
    public bool is_picture (string type) {
        if (TYPES ().contains (type))
            return true;
        if (!type.has_prefix ("image/"))
            return false;
        foreach (var t in TYPES ().get_keys ())
            if (ContentType.is_a (type, t))
                return true;
        return false;
    }

    public bool is_pdf (string type) {
        return ContentType.is_a (type, "application/pdf");
    }

    class Found : Object {
        public string path;
        public string key;
        public string name;
    }

    int by_name (Found a, Found b) {
        var c = strcmp (a.key, b.key);
        return c != 0 ? c : strcmp (a.name, b.name);
    }

    /* The pictures in path's folder, sorted, path itself among them even when its name
     * doesn't say it's one. Just path when the folder can't be read. */
    public string[] beside (string path) {
        var dir = Path.get_dirname (path);
        var own = Path.get_basename (path);
        var hidden = own.has_prefix (".");
        var list = new GenericArray<Found> ();
        var has_own = false;
        try {
            var en = File.new_for_path (dir).enumerate_children (
                "standard::name,standard::display-name,standard::type,standard::is-hidden,standard::fast-content-type",
                FileQueryInfoFlags.NONE);
            FileInfo? info;
            while ((info = en.next_file ()) != null) {
                var name = info.get_name ();
                var mine = name == own;
                if (!mine && (info.get_file_type () == FileType.DIRECTORY || (info.get_is_hidden () && !hidden)))
                    continue;
                var type = info.get_attribute_string (FileAttribute.STANDARD_FAST_CONTENT_TYPE) ?? "";
                if (!mine && !is_picture (type))
                    continue;
                var f = new Found ();
                f.path = Path.build_filename (dir, name);
                f.name = info.get_display_name ();
                f.key = f.name.casefold ().collate_key_for_filename ();
                list.add (f);
                has_own = has_own || mine;
            }
        } catch (GLib.Error e) {
            return {path};
        }
        if (!has_own)
            return {path};
        list.sort (by_name);
        string[] out_ = {};
        foreach (var f in list.data)
            out_ += f.path;
        return out_;
    }

    /* Where path is in list, or -1. */
    public int index_of (string[] list, string path) {
        for (var i = 0; i < list.length; i++)
            if (list[i] == path)
                return i;
        return -1;
    }
}
