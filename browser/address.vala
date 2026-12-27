/* What's typed in Browser's field, and what a page's address says: words to search for or
 * a site to go to, the site's name, and the name a download is saved under. No window here. */
namespace Address {
    public const string SEARCH = "https://duckduckgo.com/?q=%s";
    public string? engine;   // the one you typed in the settings, %s where the words go; SEARCH without it

    /* Where the text goes, or null for none. guess: it was taken for a site by its looks
     * (node.js), so when there's no such site, it's searched for instead. */
    public string? where_to (string typed, out bool guess) {
        guess = false;
        var text = typed.strip ();
        if (text == "")
            return null;
        var spaced = Regex.match_simple ("\\s", text);
        if (!spaced && Regex.match_simple ("^(https?|file)://.", text, RegexCompileFlags.CASELESS))
            return text;
        if (!spaced && is_here (text))
            return "http://" + text;
        if (!spaced && is_site (text)) {
            guess = true;
            return "https://" + text;
        }
        return search_for (text);
    }

    public string search_for (string text) {
        var words = Uri.escape_string (text.strip (), null, false);
        return (engine != null && engine != "" ? engine : SEARCH).replace ("%s", words);
    }

    /* A search engine as typed: "" for none, null with the reason when it can't be one. */
    public string? engine_from (string typed, out string? why) {
        why = null;
        var text = typed.strip ();
        if (text == "")
            return "";
        if (!("%s" in text)) {
            if (!text.has_suffix ("=")) {   // …/search?q= can only go on one way
                why = "Put %s where your words go, like " + SEARCH;
                return null;
            }
            text += "%s";
        }
        if (!("://" in text))
            text = "https://" + text;
        try {
            if (Regex.match_simple ("^https?://[^/?#%\\s]+[/?#]\\S*$", text, RegexCompileFlags.CASELESS)
                && Uri.is_valid (text.replace ("%s", "x"), UriFlags.NONE))
                return text;
        } catch (UriError e) {   // said below
        }
        why = "That isn't a search engine's address. One looks like " + SEARCH;
        return null;
    }

    /* A homepage as typed: "" for none, null with the reason when it isn't an address. */
    public string? homepage (string typed, out string? why) {
        why = null;
        if (typed.strip () == "")
            return "";
        bool guess;
        var uri = where_to (typed, out guess);
        if (uri != search_for (typed))
            return uri;
        why = "That isn't an address. One looks like example.org";
        return null;
    }

    string host_part (string text) {
        return Regex.split_simple ("[/?#]", text)[0];
    }

    /* This computer, or one named by its numbers: 192.168.1.1, [::1]:8080, localhost:3000. */
    bool is_here (string text) {
        var host = host_part (text);
        MatchInfo m;
        try {
            if (!new Regex ("^(localhost|[0-9.]+|\\[[0-9a-f:.]+\\])(:[0-9]{1,5})?$", RegexCompileFlags.CASELESS).match (host, 0, out m))
                return false;
        } catch (RegexError e) {
            return false;
        }
        var name = m.fetch (1);
        if (name.down () == "localhost")
            return true;
        if (name.has_prefix ("["))
            return new InetAddress.from_string (name.substring (1, name.length - 2)) != null;
        return name.split (".").length == 4 && new InetAddress.from_string (name) != null;
    }

    /* A name with a dot in it, and letters after the last one: example.org/page. */
    bool is_site (string text) {
        return Regex.match_simple ("^([\\pL\\pN]([\\pL\\pN-]*[\\pL\\pN])?\\.)+(\\pL{2,}|xn--[a-z0-9-]+)\\.?(:[0-9]{1,5})?$",
                                   host_part (text), RegexCompileFlags.CASELESS);
    }

    /* The site a page is from, as the field names it: example.org. The name as the network has it
     * (xn--…), so one written in letters that only look the same shows itself. */
    public string site_of (string? uri) {
        if (uri == null || uri == "" || uri.has_prefix ("about:"))
            return "";
        try {
            var u = Uri.parse (uri, UriFlags.NON_DNS | UriFlags.ENCODED);
            if (u.get_scheme () == "file")
                return Path.get_basename (Uri.unescape_string (u.get_path ()) ?? u.get_path ());
            var host = u.get_host () ?? "";
            if (host == "")
                return u.get_scheme () + ":";
            if (host.has_prefix ("www.") && host.split (".").length > 2)
                host = host.substring (4);
            return u.get_port () > 0 ? "%s:%d".printf (host, u.get_port ()) : host;
        } catch (UriError e) {
            return uri;
        }
    }

    /* The scheme, lower case. */
    public string scheme_of (string uri) {
        return (Uri.parse_scheme (uri) ?? "").down ();
    }

    /* A file name from what a site suggests: no folders, never hidden, not too long. */
    public string file_name (string? suggested) {
        var name = (suggested ?? "").make_valid ().replace ("/", "_").replace ("\\", "_");
        try {
            name = new Regex ("[\\x00-\\x1f\\x7f\\x{202a}-\\x{202e}\\x{2066}-\\x{2069}]").replace (name, -1, 0, "");
        } catch (RegexError e) {
        }
        name = name.strip ();
        while (name.has_prefix ("."))
            name = name.substring (1);
        if (name == "")
            return "download";
        while (name.length > 200) {   // bytes: the folder takes 255, and WebKit adds its own ending meanwhile
            var dot = name.last_index_of (".");
            var end = dot > 0 && name.length - dot < 20 ? name.substring (dot) : "";
            var stem = name.substring (0, name.length - end.length);
            name = stem.substring (0, stem.index_of_nth_char (stem.char_count () - 1)) + end;
        }
        return name;
    }

    /* `name` in `dir`, or the first of "name (2).ext", "name (3).ext"… that isn't taken. */
    public string free_path (string dir, string name) {
        var path = Path.build_filename (dir, name);
        var dot = name.last_index_of (".");
        if (dot > 4 && name.substring (0, dot).has_suffix (".tar"))
            dot -= 4;
        var stem = dot > 0 ? name.substring (0, dot) : name, end = dot > 0 ? name.substring (dot) : "";
        for (var n = 2; FileUtils.test (path, FileTest.EXISTS) || FileUtils.test (path, FileTest.IS_SYMLINK); n++)
            path = Path.build_filename (dir, "%s (%d)%s".printf (stem, n, end));
        return path;
    }
}
