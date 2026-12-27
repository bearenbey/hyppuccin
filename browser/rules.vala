/* Filter lists (filters.vala says which), written as the rules WebKit's own
 * blocker reads. Three kinds of list come out: harmful (sites that aren't opened at all), ads
 * (what a page may not load) and hiding (what's left of an ad on a page). What WebKit's
 * blocker has no word for is left out: scripts that change a page, picking parts by their
 * text, changing addresses. A filter that would be read half is left out whole. */
namespace Rules {
    public const string LISTS = "/usr/lib/ublock-origin/assets";
    const int MOST = 40000;   // rules in one of WebKit's lists; it takes several

    const string[] TYPES = {"image", "style-sheet", "script", "font", "media", "fetch", "websocket", "ping", "other", "svg-document"};

    /* One list's filters: what may load, and what's hidden. */
    public class Source : Object {
        public string id;
        public string[] net = {};
        public string[] hide = {};
        public bool danger;    // of harmful sites
        public bool hosts;     // a name on its own is a site, as in a list of harmful ones
        public int left_out = 0;

        public Source (string id, string[] lines, bool danger, bool hosts = false) {
            this.id = id;
            this.danger = danger;
            this.hosts = danger || hosts;
            string[] net = {}, hide = {};
            foreach (var line in lines)
                if (is_hiding (line))
                    hide += line;
                else
                    net += line;
            this.net = net;
            this.hide = hide;
        }
    }

    /* Whether a filter comes out as anything, all of it. */
    public bool works (string line) {
        var set = new Set ();
        set.take ({new Source ("", filters (line), false, true)});
        return set.left_out == 0 && set.says_something ();
    }

    public class Set : Object {
        string[] block = {};
        string[] important = {};
        string[] allow = {};
        string[] popup = {};
        string[] harmful = {};
        string[] harmful_allow = {};
        string[] generic_off = {};   // pages where the hiding for every site is off
        string[] hiding_off = {};    // …and all of it
        string[] generic = {};       // selectors for every site, and the sites each one isn't for
        string[] generic_not = {};
        string[] own = {};           // rules for some sites
        HashTable<string, bool> bad = new HashTable<string, bool> (str_hash, str_equal);
        HashTable<string, string> shown = new HashTable<string, string> (str_hash, str_equal);   // selector → sites it isn't hidden on
        public int left_out = 0;

        /* What the lists say; the exceptions first, as one list's can be for another's. */
        public void take (Source[] from) {
            foreach (var s in from)
                foreach (var l in s.net)
                    note_bad (l);
            foreach (var s in from)
                foreach (var l in s.hide)
                    note_shown (l);
            foreach (var s in from) {
                var before = left_out;
                foreach (var l in s.net)
                    network (l, s.danger, s.hosts);
                foreach (var l in s.hide)
                    hiding (l);
                s.left_out = left_out - before;
            }
        }

        public bool says_something () {
            return block.length + important.length + allow.length + popup.length + harmful.length + harmful_allow.length + generic_off.length
                   + hiding_off.length + generic.length + own.length > 0 || bad.size () > 0 || shown.size () > 0;
        }

        /* The part of all that goes in WebKit's list number i. */
        string[] part (string[] all, int i) {
            return all[int.min (all.length, i * MOST):int.min (all.length, (i + 1) * MOST)];
        }

        int parts (int length) {
            return (length + MOST - 1) / MOST;
        }

        string numbered (string name, int i) {
            return i == 0 ? name : @"$name-$(i + 1)";
        }

        /* name → the list, as WebKit's JSON. */
        public HashTable<string, string> written () {
            var all = new HashTable<string, string> (str_hash, str_equal);
            for (var i = 0; i < parts (harmful.length); i++)   // WebKit's exceptions only reach their own list
                all[numbered ("harmful", i)] = json ({new Lines (part (harmful, i)), new Lines (harmful_allow)});
            // a page you go to yourself is never an ad: that's harmful's to say
            string[] page = {"{\"trigger\":{\"url-filter\":\".*\",\"resource-type\":[\"document\"],\"load-context\":[\"top-frame\"]},"
                             + "\"action\":{\"type\":\"ignore-previous-rules\"}}"};
            for (var i = 0; i < int.max (parts (block.length), important.length + popup.length > 0 ? 1 : 0); i++)
                all[@"ads-$(i + 1)"] = json ({new Lines (part (block, i)), new Lines (allow),
                                              new Lines (i == 0 ? important : new string[0]), new Lines (page),
                                              new Lines (i == 0 ? popup : new string[0])});
            string[] everywhere = {};
            for (var i = 0; i < generic.length; i++)
                everywhere += hide_rule (".*", "", generic_not[i], generic[i]);
            for (var i = 0; i < int.max (parts (everywhere.length), parts (own.length)); i++)
                all[numbered ("hiding", i)] = json ({new Lines (part (everywhere, i)), new Lines (generic_off), new Lines (part (own, i)),
                                                     new Lines (hiding_off)});
            return all;
        }

        // ── What may load ──

        void note_bad (string line) {
            string pattern;
            var opts = options (line, out pattern);
            if (!("badfilter" in opts))
                return;
            bad[key (pattern, opts)] = true;
        }

        string key (string pattern, string[] opts) {
            string[] rest = {};
            foreach (var o in opts)
                if (o != "badfilter")
                    rest += o;
            return pattern + "$" + string.joinv (",", rest);
        }

        void network (string line, bool danger, bool hosts) {
            string text;
            var opts = options (line, out text);
            if ("badfilter" in opts)
                return;
            if (bad.size () > 0 && key (text, opts) in bad)
                return;
            var allowed = text.has_prefix ("@@");
            var pattern = allowed ? text.substring (2) : text;
            string[] types = {}, not_types = {};
            string sites = "", not_sites = "", load = "";
            bool doc = false, all = false, is_popup = false, match_case = false, strong = false, no_generic = false, no_hiding = false;
            foreach (var o in opts) {
                var no = o.has_prefix ("~");
                var name = no ? o.substring (1) : o;
                var eq = name.index_of ("=");
                var value = eq >= 0 ? name.substring (eq + 1) : "";
                if (eq >= 0)
                    name = name.substring (0, eq);
                string? type = null;
                switch (name) {
                case "third-party": case "3p":
                    load = no ? "first-party" : "third-party";
                    break;
                case "first-party": case "1p":
                    load = no ? "third-party" : "first-party";
                    break;
                case "script": type = "script"; break;
                case "image": type = "image"; break;
                case "stylesheet": case "css": type = "style-sheet"; break;
                case "font": type = "font"; break;
                case "media": type = "media"; break;
                case "xmlhttprequest": case "xhr": type = "fetch"; break;
                case "websocket": type = "websocket"; break;
                case "ping": case "beacon": type = "ping"; break;
                case "other": case "object": type = "other"; break;
                case "subdocument": case "frame": type = "document"; break;
                case "document": case "doc":
                    if (!no)
                        doc = true;
                    break;
                case "all":
                    doc = all = true;
                    break;
                case "popup":
                    if (!no)
                        is_popup = true;
                    break;
                case "domain": case "from":
                    if (!split_sites (value, "|", ref sites, ref not_sites)) {
                        left_out++;
                        return;
                    }
                    break;
                case "match-case": match_case = true; break;
                case "important": strong = true; break;
                case "generichide": case "ghide": no_generic = true; break;
                case "elemhide": case "ehide": no_hiding = true; break;
                case "redirect": case "reason": break;   // blocked is close enough to replaced by nothing
                default:
                    if (name.replace ("_", "") == "")
                        break;
                    left_out++;
                    return;
                }
                if (type != null) {
                    if (no)
                        not_types += type;
                    else
                        types += type;
                }
            }
            var where = regex (pattern, hosts);
            if (where == null || (allowed && is_popup)) {
                left_out++;
                return;
            }
            if (allowed && (no_generic || no_hiding || doc)) {
                var off = rule (where, match_case, {}, load, sites, not_sites, "ignore-previous-rules");
                if (no_generic)
                    generic_off += off;
                else
                    hiding_off += off;
                if (doc) {   // the whole page is let be, and so is all it loads
                    harmful_allow += off;
                    var host = only_host (pattern);
                    if (host != null)
                        allow += rule (".*", false, {}, "", host, "", "ignore-previous-rules");
                }
                return;
            }
            if (no_generic || no_hiding) {
                left_out++;
                return;
            }
            if (is_popup)
                popup += rule (where, match_case, {"popup"}, load, sites, not_sites, "block");
            if ((danger || doc) && !allowed) {
                var kinds = doc && !all && types.length == 0 ? new string[] {"document"} : types;
                harmful += rule (where, match_case, kinds, load, sites, not_sites, "block");
                if (danger || types.length == 0)
                    return;
            }
            if (is_popup && types.length == 0)
                return;
            if (types.length == 0 && not_types.length > 0) {
                foreach (var t in TYPES)
                    if (!(t in not_types))
                        types += t;
                if (!("document" in not_types))
                    types += "document";
            }
            var made = rule (where, match_case, types, load, sites, not_sites, allowed ? "ignore-previous-rules" : "block");
            if (allowed) {
                allow += made;
                if (danger)
                    harmful_allow += made;
            } else if (strong) {
                important += made;
            } else if (where != ".*" || sites != "") {   // never everything, everywhere
                block += made;
            }
        }

        // ── What's hidden ──

        /* A hiding line's sites and selector; null for one WebKit can't do. */
        string? selector (string line, out string sites, out bool shown_again) {
            sites = "";
            shown_again = false;
            var at = line.index_of ("##");
            var again = line.index_of ("#@#");
            if (again >= 0 && (at < 0 || again < at)) {
                shown_again = true;
                at = again;
            }
            if (at < 0)
                return null;   // #?#, #$#: more than hiding
            sites = line.substring (0, at);
            var s = line.substring (at + (shown_again ? 3 : 2)).strip ();
            if (s == "" || s.has_prefix ("+js") || s.has_prefix ("^") || !s.is_ascii () || "{" in s
                || Regex.match_simple (":(has-text|upward|remove|remove-attr|remove-class|style|xpath|matches-[a-z-]+|min-text-length|watch-attr|others|"
                                       + "nth-ancestor|contains|if|if-not|shadow|spath|-abp-[a-z-]+)(\\(|$)", s))
                return null;
            return s;
        }

        void note_shown (string line) {
            string sites;
            bool again;
            var s = selector (line, out sites, out again);
            if (s != null && again)
                shown[s] = (shown[s] ?? "") + "," + (sites == "" ? "*" : sites) + ",";
        }

        void hiding (string line) {
            string sites;
            bool again;
            var s = selector (line, out sites, out again);
            if (s == null) {
                left_out++;
                return;
            }
            if (again)
                return;
            var off = shown[s] ?? "";
            if (",*," in off)
                return;
            string on = "", not_on = "";
            string[] endings = {};
            foreach (var site in sites.split (",")) {
                site = site.strip ();
                if (site == "" || (off != "" && @",$site," in off))
                    continue;
                if (site.has_suffix (".*") && !site.has_prefix ("~")) {
                    var name = clean_site (site.substring (0, site.length - 2) + ".x");
                    if (name != null)
                        endings += name.substring (0, name.length - 2);
                } else {
                    split_sites (site, ",", ref on, ref not_on);
                }
            }
            if (on == "" && endings.length == 0) {
                if (Regex.match_simple ("(^|,)[^~,]", sites))
                    return;   // for some sites, and none of them is left
                foreach (var site in off.split (","))
                    if (site != "" && !site.has_prefix ("~"))
                        split_sites (site, ",", ref not_on, ref on);
                generic += s;
                generic_not += not_on;
                return;
            }
            if (on != "")
                own += hide_rule (".*", on, "", s);
            foreach (var name in endings)   // google.*: any ending
                own += hide_rule ("^https?://([^/:]*\\\\.)?" + name.replace (".", "\\\\.") + "\\\\.[a-z.]+[/:]", "", "", s);
        }

        string hide_rule (string where, string on, string not_on, string s) {
            return "{\"trigger\":{\"url-filter\":\"" + where + "\"" + sites_of (on, not_on)
                 + "},\"action\":{\"type\":\"css-display-none\",\"selector\":\"" + quoted (s) + "\"}}";
        }
    }

    // ── Reading a line ──

    /* The filters in a list: no comments, and only the parts meant for a browser like this one. */
    public string[] lines (string path) {
        string text;
        try {
            FileUtils.get_contents (path, out text);
        } catch (FileError e) {
            printerr ("browser: %s\n", e.message);
            return {};
        }
        return filters (text);
    }

    public string[] filters (string text) {
        string[] found = {};
        bool[] on = {};      // each !#if around this line, and whether it holds
        foreach (var raw in text.split ("\n")) {
            var line = raw.strip ();
            if (line.has_prefix ("!#if ")) {
                on += holds (line.substring (5));
                continue;
            }
            if (line == "!#else" && on.length > 0) {
                on[on.length - 1] = !on[on.length - 1];
                continue;
            }
            if (line == "!#endif") {
                on = on[0:int.max (0, on.length - 1)];
                continue;
            }
            var skip = line == "" || line.has_prefix ("!") || (line.has_prefix ("[") && line.has_suffix ("]"))
                       || (line.has_prefix ("#") && !is_hiding (line));
            foreach (var o in on)
                skip = skip || !o;
            if (skip)
                continue;
            if (Regex.match_simple ("^(127\\.0\\.0\\.1|0\\.0\\.0\\.0|::1?)\\s", line)) {   // a hosts file: an address, then a site
                var site = Regex.split_simple ("\\s+", line)[1];
                if (Regex.match_simple ("^[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+)*\\.[A-Za-z][A-Za-z0-9-]*$", site) && site != "localhost.localdomain")
                    found += "||" + site + "^";
                continue;
            }
            found += line;
        }
        return found;
    }

    /* !#if a && !b, a || b: only ext_ublock holds, as the lists are uBlock Origin's. */
    bool holds (string when) {
        foreach (var any in when.replace ("(", "").replace (")", "").split ("||")) {
            var all = true;
            foreach (var one in any.split ("&&")) {
                var name = one.strip ();
                var no = name.has_prefix ("!");
                all = all && ((no ? name.substring (1).strip () : name) == "ext_ublock") != no;
            }
            if (all)
                return true;
        }
        return false;
    }

    public bool is_hiding (string line) {
        return Regex.match_simple ("^[^/$|\\s]*#@?[$?%]*#", line) || ("##" in line && !line.has_prefix ("|") && !line.has_prefix ("@@"));
    }

    /* The text before a filter's $, and what stands after it. */
    string[] options (string line, out string pattern) {
        pattern = line;
        var at = line.last_index_of ("$");
        if (at < 0)
            return {};
        var regex_end = line.last_index_of ("/$");   // domain=/…$/ has a $ of its own
        if (regex_end > 0 && regex_end < at)
            at = regex_end + 1;
        var after = line.substring (at + 1);
        if (after == "" || !Regex.match_simple ("^~?[a-z0-9_-]+(=[^,]*)?(,|$)", after))
            return {};
        pattern = line.substring (0, at);
        return after.split (",");
    }

    /* The sites in a list like a.com|~b.a.com, added to on and not_on as JSON. Only false when leaving
     * one out would make the filter wider. */
    bool split_sites (string list, string by, ref string on, ref string not_on) {
        var wanted = false;
        foreach (var one in list.split (by)) {
            var no = one.has_prefix ("~");
            var site = clean_site (no ? one.substring (1) : one);
            wanted = wanted || !no;
            if (site == null) {
                if (no)
                    return false;
                continue;
            }
            if (no)
                not_on += (not_on == "" ? "" : ",") + "\"*" + site + "\"";
            else
                on += (on == "" ? "" : ",") + "\"*" + site + "\"";
        }
        return !wanted || on != "";
    }

    /* A site's name as WebKit wants it, or null: a pattern, or no name at all. */
    string? clean_site (string name) {
        var site = Hostname.to_ascii (name.strip ());
        if (site == null || !Regex.match_simple ("^[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+)*$", site))
            return null;
        return site.down ();
    }

    /* ||site^ on its own: its site, as JSON. */
    string? only_host (string pattern) {
        if (!pattern.has_prefix ("||"))
            return null;
        var site = clean_site (pattern.substring (2).replace ("^", ""));
        return site != null ? "\"*" + site + "\"" : null;
    }

    /* A filter's pattern as WebKit's kind of regex, already escaped for JSON; null when it can't be. */
    public string? regex (string given, bool hosts = false) {
        var p = given;
        if (p == "" || p == "*")
            return ".*";
        if (!p.is_ascii ()) {
            var host = p.has_prefix ("||") && p.has_suffix ("^") ? Hostname.to_ascii (p.substring (2, p.length - 3)) : null;
            if (host == null || !host.is_ascii ())
                return null;
            p = "||" + host + "^";
        }
        if (p.length > 2 && p.has_prefix ("/") && p.has_suffix ("/")) {
            var r = p.substring (1, p.length - 2);
            // what WebKit has no word for: either-or, counts, looking around, word ends, \d and its like
            if (Regex.match_simple ("[|{}]|\\(\\?|\\\\[A-Za-z0-9]|\\*\\?|\\+\\?|\\?\\?|.\\^(?<!\\[\\^)|\\$.|[*+?]\\)?[*+]", r) || r.replace ("\\/", "/") == "")
                return null;
            try {
                new Regex (r);
            } catch (RegexError e) {
                return null;
            }
            return quoted (r.replace ("\\/", "/"));
        }
        if (hosts && Regex.match_simple ("^[a-z0-9-]+(\\.[a-z0-9-]+)+$", p))
            p = "||" + p + "^";
        var start = "";
        if (p.has_prefix ("||")) {
            p = p.substring (2);
            start = p.has_prefix ("*") || p.has_prefix (".") ? "^[a-z-]+://[^/]*" : "^[a-z-]+://([^/]*\\\\.)?";
        } else if (p.has_prefix ("|")) {
            p = p.substring (1);
            start = "^";
        }
        var end = "";
        if (p.has_suffix ("|")) {
            p = p.substring (0, p.length - 1);
            end = "$";
        }
        while (p.has_prefix ("*"))
            p = p.substring (1);
        while (p.has_suffix ("*"))
            p = p.substring (0, p.length - 1);
        if (p == "")
            return start == "" && end == "" ? ".*" : null;
        var plain_host = start.has_suffix ("?") && Regex.match_simple ("^[A-Za-z0-9._-]+\\^$", p);
        var out_text = new StringBuilder (start);
        for (var i = 0; i < p.length; i++) {
            var c = p[i];
            if (c == '^')
                out_text.append (plain_host ? "[/:]" : "[^a-zA-Z0-9_.%-]");
            else if (c == '*')
                out_text.append (".*");
            else if (c.isalnum () || "/_-:=&,;%~@!#'<> ".index_of_char (c) >= 0)
                out_text.append_c (c);
            else if (c == '"')
                out_text.append ("\\\"");
            else if (c == '\\')
                out_text.append ("\\\\\\\\");
            else
                out_text.append ("\\\\").append_c (c);
        }
        return out_text.append (end).str;
    }

    string quoted (string s) {
        var b = new StringBuilder ();
        for (var i = 0; i < s.length; i++) {
            var c = s[i];
            if (c == '"' || c == '\\')
                b.append_c ('\\').append_c (c);
            else if (c < 0x20)
                b.append (" ");
            else
                b.append_c (c);
        }
        return b.str;
    }

    string sites_of (string on, string not_on) {   // WebKit takes one of the two
        return on != "" ? ",\"if-domain\":[" + on + "]" : not_on != "" ? ",\"unless-domain\":[" + not_on + "]" : "";
    }

    string rule (string where, bool match_case, string[] types, string load, string on, string not_on, string action) {
        var b = new StringBuilder ("{\"trigger\":{\"url-filter\":\"");
        b.append (where).append ("\"");
        if (match_case)
            b.append (",\"url-filter-is-case-sensitive\":true");
        if (types.length > 0)
            b.append (",\"resource-type\":[\"").append (string.joinv ("\",\"", types)).append ("\"]");
        if (load != "")
            b.append (",\"load-type\":[\"").append (load).append ("\"]");
        return b.append (sites_of (on, not_on)).append ("},\"action\":{\"type\":\"").append (action).append ("\"}}").str;
    }

    class Lines {
        public string[] all;
        public Lines (string[] all) {
            this.all = all;
        }
    }

    string json (Lines[] parts) {
        var b = new StringBuilder ("[");
        foreach (var part in parts)
            foreach (var r in part.all) {
                if (b.len > 1)
                    b.append (",\n");
                b.append (r);
            }
        return b.append ("]").str;
    }
}
