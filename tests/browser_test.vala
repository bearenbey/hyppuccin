/* Browser (browser/), for ./test. Each check is a line, "PASS name" or
 * "FAIL name<TAB>detail".
 *
 *   browser-test TREE core      what's typed and where it goes, a site's name, a download's
 *   browser-test TREE window    the window itself, out of sight, on pages served here: the
 *                               field, back and forward, new windows, a download, finding,
 *                               zooming, permissions, a page that can't be opened
 *
 * Nothing here goes on the network: the pages come from this program. */
namespace BrowserTest {
    int failed = 0;
    string tmp;
    string site;   // http://127.0.0.1:PORT

    void check (string name, bool ok, string? detail = "") {
        if (ok) {
            stdout.puts ("PASS " + name + "\n");
        } else {
            stdout.puts ("FAIL " + name + "\t" + (detail ?? "").make_valid ().replace ("\n", "\\n").replace ("\t", "\\t") + "\n");
            failed++;
        }
        stdout.flush ();
    }

    delegate bool Done ();

    bool wait_until (Done done, double seconds) {
        var end = get_monotonic_time () + (int64) (seconds * 1e6);
        var ctx = MainContext.default ();
        while (!done ()) {
            if (get_monotonic_time () > end)
                return false;
            ctx.iteration (false);
            Thread.usleep (1000);
        }
        return true;
    }

    // ── core ──

    void goes (string typed, string? where, bool guessed = false) {
        bool guess;
        var got = Address.where_to (typed, out guess);
        check (@"typed: $typed", got == where && guess == guessed, @"$(got ?? "null") $guess");
    }

    void core () {
        var s = Address.SEARCH.replace ("%s", "");
        goes ("", null);
        goes ("   ", null);
        goes ("how tall is a giraffe", s + "how%20tall%20is%20a%20giraffe");
        goes ("giraffe", s + "giraffe");
        goes ("a&b=c #1+1", s + "a%26b%3Dc%20%231%2B1");
        goes ("čaj", s + "%C4%8Daj");
        goes ("archlinux.org", "https://archlinux.org", true);
        goes ("  wiki.archlinux.org/title/GTK?a=b#c ", "https://wiki.archlinux.org/title/GTK?a=b#c", true);
        goes ("example.org:8443/x", "https://example.org:8443/x", true);
        goes ("münchen.de", "https://münchen.de", true);
        goes ("http://example.org/a", "http://example.org/a");
        goes ("HTTPS://example.org", "HTTPS://example.org");
        goes ("localhost:3000/x", "http://localhost:3000/x");
        goes ("192.168.1.1", "http://192.168.1.1");
        goes ("[::1]:8080", "http://[::1]:8080");
        goes ("3.14", s + "3.14");
        goes ("1.2.3.999", s + "1.2.3.999");
        goes ("what is node.js", s + "what%20is%20node.js");
        goes ("javascript:alert(1)", s + "javascript%3Aalert%281%29");
        goes ("a..b", s + "a..b");
        goes (".org", s + ".org");

        string[,] sites = {{"https://www.example.org/a?b", "example.org"}, {"https://example.org:8443/", "example.org:8443"},
                           {"http://www.org/", "www.org"}, {"https://bank.example.org.evil.com/", "bank.example.org.evil.com"},
                           {"https://bank.org@evil.com/", "evil.com"}, {"about:blank", ""}, {"", ""},
                           {"file:///srv/a%20b.html", "a b.html"}, {"data:text/html,x", "data:"},
                           {"https://xn--pple-43d.com/", "xn--pple-43d.com"}};
        for (var i = 0; i < sites.length[0]; i++)
            check ("the site of " + sites[i, 0], Address.site_of (sites[i, 0]) == sites[i, 1], Address.site_of (sites[i, 0]));

        string[,] names = {{"a.pdf", "a.pdf"}, {"../../.bashrc", "_.._.bashrc"}, {".bashrc", "bashrc"}, {"", "download"},
                           {"...", "download"}, {"a/b\\c", "a_b_c"}, {"x\n\x1b[31m.sh", "x[31m.sh"},
                           {"photo\xe2\x80\xaegpj.exe", "photogpj.exe"}};
        for (var i = 0; i < names.length[0]; i++)
            check ("a download called " + names[i, 0].escape (), Address.file_name (names[i, 0]) == names[i, 1],
                   Address.file_name (names[i, 0]));
        var long_name = Address.file_name (string.nfill (300, 'a') + ".pdf");
        check ("a very long name is cut, and keeps its ending", long_name.length <= 200 && long_name.has_suffix ("a.pdf"), long_name);

        string[] made = {"a.pdf", "b.tar.gz", "c"};
        foreach (var n in made)
            write (n);
        check ("a name that's free stays", Address.free_path (tmp, "z.pdf") == tmp + "/z.pdf");
        check ("a name that's taken gets a number", Address.free_path (tmp, "a.pdf") == tmp + "/a (2).pdf"
               && Address.free_path (tmp, "b.tar.gz") == tmp + "/b (2).tar.gz" && Address.free_path (tmp, "c") == tmp + "/c (2)",
               Address.free_path (tmp, "b.tar.gz"));
        write ("a (2).pdf");
        check ("…and the next one", Address.free_path (tmp, "a.pdf") == tmp + "/a (3).pdf");
        FileUtils.symlink ("/nowhere", tmp + "/gone.pdf");
        check ("a link that leads nowhere is taken too", Address.free_path (tmp, "gone.pdf") == tmp + "/gone (2).pdf");
    }

    void pattern (string filter, string? want) {
        var got = Rules.regex (filter);
        check (@"the filter $filter", got == want, got ?? "null");
    }

    /* Everything a few filters come out as. */
    string rules (string net, string hide = "", string danger = "") {
        var set = new Rules.Set ();
        set.take ({new Rules.Source ("net", Rules.filters (net), false), new Rules.Source ("danger", Rules.filters (danger), true),
                   new Rules.Source ("hide", Rules.filters (hide), false)});
        var all = set.written ();
        var text = "";
        foreach (var k in all.get_keys ()) {
            try {
                new Json.Parser ().load_from_data (all[k]);
            } catch (Error e) {
                check (@"$k is JSON", false, e.message);
            }
            text += k + ": " + all[k] + "\n";
        }
        return text;
    }

    void has (string name, string text, string[] parts, string[] not = {}) {
        var ok = true;
        foreach (var p in parts)
            ok = ok && p in text;
        foreach (var p in not)
            ok = ok && !(p in text);
        check (name, ok, text);
    }

    void lists () {
        pattern ("||ads.example.com^", "^[a-z-]+://([^/]*\\\\.)?ads\\\\.example\\\\.com[/:]");
        pattern ("/banner/*/ad_", "/banner/.*/ad_");
        pattern ("|https://x.com/a|", "^https://x\\\\.com/a$");
        pattern ("*", ".*");
        pattern ("/ad[0-9]+\\.js/", "ad[0-9]+\\\\.js");
        pattern ("/ad(s|v)/", null);
        pattern ("/ad\\d{3}/", null);
        has ("types, sites and third parties", rules ("||a.com^$script,3p,domain=b.com|c.com"),
             {"\"resource-type\":[\"script\"]", "\"load-type\":[\"third-party\"]", "\"if-domain\":[\"*b.com\",\"*c.com\"]", "\"block\""});
        has ("an exception comes after what it lets in", rules ("@@||a.com/ok.js\n||a.com^"), {"ok\\\\.js\"},\"action\":{\"type\":\"ignore-previous-rules\"}"});
        var text = rules ("@@||a.com/ok.js\n||a.com^");
        check ("…in the same list", text.index_of ("\"block\"") >= 0 && text.index_of ("\"block\"") < text.index_of ("ok\\\\.js"), text);
        has ("a filter WebKit would read half is left out", rules ("||a.com^$removeparam=x\n||b.com^$csp=y\n||c.com^$to=d.com\n||z.com^"),
             {"z\\\\.com"}, {"a\\\\.com", "b\\\\.com", "c\\\\.com"});
        has ("badfilter takes its filter away", rules ("||a.com^$script\n||a.com^$script,badfilter\n||z.com^"), {"z\\\\.com"}, {"a\\\\.com"});
        has ("one for no site we can name isn't one for all", rules ("*$script,domain=a.*\n||z.com^"), {"z\\\\.com"}, {"\"script\""});
        has ("!#if keeps other browsers' filters out", rules ("!#if env_mobile\n||a.com^\n!#else\n||b.com^\n!#endif\n!#if !ext_ubol\n||c.com^\n!#endif"),
             {"b\\\\.com", "c\\\\.com"}, {"a\\\\.com"});
        has ("a page you go to is opened, unless it's harmful", rules ("||a.com^", "", "||evil.com^"),
             {"harmful: [{\"trigger\":{\"url-filter\":\"^[a-z-]+://([^/]*\\\\.)?evil\\\\.com[/:]\"},\"action\":{\"type\":\"block\"}}]", "\"top-frame\""});
        has ("hiding: on every site, on one, and on any ending", rules ("", "##.ad\na.com##.b\ngoogle.*##.c"),
             {"\"selector\":\".ad\"", "\"if-domain\":[\"*a.com\"]},\"action\":{\"type\":\"css-display-none\",\"selector\":\".b\"", "google\\\\.[a-z.]+"});
        has ("hiding: not where a filter shows it again", rules ("", "##.ad\na.com#@#.ad\nb.com##.x\nb.com#@#.x\n##.y\n#@#.y"),
             {"\"unless-domain\":[\"*a.com\"]"}, {"\".x\"", "\".y\""});
        has ("hiding: what WebKit can't pick out is left out", rules ("", "a.com##.b:has-text(Ad)\na.com##+js(x)\na.com##^script\na.com#?#.c\n##.z"),
             {"\".z\""}, {"Ad", "js", "script", "\".c\""});
        has ("a hosts file's sites are kept out, and this computer isn't",
             rules ("# hosts\n127.0.0.1 localhost\n127.0.0.1 localhost.localdomain\n0.0.0.0 0.0.0.0\n127.0.0.1 a.com\n0.0.0.0 b.com # b"),
             {"a\\\\.com[/:]", "b\\\\.com[/:]"}, {"localhost", "0\\\\.0"});
        var many = new StringBuilder ();
        for (var i = 0; i < 40001; i++)
            many.append (@"##.a$i\n");
        has ("a long list is cut in parts, each with the exceptions", rules ("@@||b.com^$ehide", many.str),
             {"hiding: ", "hiding-2: ", "\".a0\"", "\".a40000\""});
        foreach (var good in new string[] {"example.org##.banner", "||ads.example.com^", "ads.example.com", "@@||a.com^", "a.com#@#.ad"})
            check (@"a filter of yours works: $good", Rules.works (good));
        foreach (var bad in new string[] {"", "! a note", "*", "a.com##+js(x)", "a.com##.b:has-text(Ad)", "||a.com^$removeparam=x"})
            check (@"…and one that can't doesn't: $bad", !Rules.works (bad));
    }

    // ── the filter lists ──

    void put (string file, string text) {
        DirUtils.create_with_parents (Path.get_dirname (file), 0755);
        try {
            FileUtils.set_contents (file, text);
        } catch (FileError e) {
            printerr ("%s\n", e.message);
        }
    }

    /* A small ublock-origin package, and a curl that has only good.txt. */
    Lists.Choice package () {
        var from = tmp + "/assets";
        put (from + "/ublock/filters.min.txt", "/banner.js\n##.ad\na.com##+js(x)\n");
        put (from + "/ublock/badware.min.txt", "/evil.html\n");
        put (from + "/assets.json", """{
"assets.json": {"content": "internal"},
"ublock-filters": {"content": "filters", "group": "default", "title": "Ads", "contentURL": ["https://x.test/f.txt", "assets/ublock/filters.min.txt"]},
"ublock-badware": {"content": "filters", "group": "default", "title": "Badware", "contentURL": "assets/ublock/badware.min.txt"},
"cookies": {"content": "filters", "group": "annoyances", "group2": "cookies", "off": true, "title": "Cookies",
            "contentURL": "https://x.test/parts.txt", "cdnURLs": ["https://x.test/gone.txt", "https://x.test/good.txt"]},
"spa-0": {"content": "filters", "group": "regions", "off": true, "title": "🇪🇸es 🇲🇽mx: EasyList Spanish", "contentURL": "https://x.test/login.txt"},
"plain": {"content": "filters", "group": "ads", "off": true, "title": "Not safe", "contentURL": "http://x.test/good.txt"},
"../up": {"content": "filters", "group": "ads", "off": true, "title": "Up", "contentURL": "https://x.test/good.txt"},
"odd": 3
}""");
        put (tmp + "/path/curl", """#!/bin/sh
echo "$*" >> '%s/curls'
while [ $# -gt 1 ]; do [ "$1" = -o ] && out=$2; shift; done
case $1 in
    */good.txt) echo '##.cookie' > "$out" ;;
    */login.txt) echo '<html>Log in</html>' > "$out" ;;
    *) echo 'curl: 404' >&2; exit 22 ;;
esac
""".printf (tmp));
        FileUtils.chmod (tmp + "/path/curl", 0755);
        if (!Environment.get_variable ("PATH").has_prefix (tmp))
            Environment.set_variable ("PATH", tmp + "/path:" + Environment.get_variable ("PATH"), true);
        return choice ();
    }

    Lists.Choice choice () {
        return new Lists.Choice (tmp + "/assets", tmp + "/chosen", tmp + "/downloaded");
    }

    Lists.List list (Lists.Choice c, string id) {
        foreach (var l in c.all.data)
            if (l.id == id)
                return l;
        error ("no list %s", id);
    }

    string ids (Lists.List[] some) {
        string[] all = {};
        foreach (var l in some)
            all += l.id;
        return string.joinv (" ", all);
    }

    void choosing () {
        check ("no package, no lists", new Lists.Choice (tmp + "/nothing", tmp + "/chosen", tmp + "/downloaded").all.length == 0);
        var c = package ();
        check ("the lists are the package's, with a safe name and address", ids (c.all.data) == "ublock-filters ublock-badware cookies spa-0", ids (c.all.data));
        check ("those that are on are uBlock Origin's choice", ids (c.chosen ()) == "ublock-filters ublock-badware", ids (c.chosen ()));
        var spa = list (c, "spa-0");
        check ("a region's list has its name and countries", spa.title == "EasyList Spanish" && spa.about == "ES, MX", @"$(spa.title) $(spa.about)");
        check ("cookie notices are a group", list (c, "cookies").group == "cookies");
        c.fetch (true);
        check ("what the package has isn't downloaded", !FileUtils.test (tmp + "/curls", FileTest.EXISTS));

        var before = c.state ();
        c.turn (list (c, "cookies"), true);
        c.turn (spa, true);
        c.turn (list (c, "ublock-badware"), false);
        c = choice ();
        check ("your choice is remembered", ids (c.chosen ()) == "ublock-filters cookies spa-0", ids (c.chosen ()));
        c.fetch (false);
        check ("a list is downloaded, from the next address when one fails", c.there (list (c, "cookies")) && c.state () != before);
        check ("a page to log in isn't a list", !c.there (spa) && string.joinv (" ", c.failed ()) == "spa-0", string.joinv (" ", c.failed ()));
        FileUtils.unlink (tmp + "/curls");
        c.turn (spa, false);
        c.fetch (false);
        check ("a list that's here isn't downloaded again", !FileUtils.test (tmp + "/curls", FileTest.EXISTS) && c.failed ().length == 0);
        c.fetch (true);
        check ("…unless you ask, and only over https", "--proto =https --proto-redir =https" in Saved.kept (tmp + "/curls"), Saved.kept (tmp + "/curls"));

        check ("a filter of yours is kept", c.add_own (" b.com##.x ") == null && choice ().own.length == 1 && choice ().own[0] == "b.com##.x");
        check ("…once", c.add_own ("b.com##.x") != null && c.add_own ("") != null && c.add_own ("a.com##+js(x)") != null && c.own.length == 1);
        c.add_own ("c.com");
        var sources = c.sources ();
        var set = new Rules.Set ();
        set.take (sources);
        check ("each list says how many of its filters can't work", sources.length == 3 && sources[0].id == "ublock-filters" && sources[0].left_out == 1
               && sources[1].left_out == 0 && sources[2].id == Lists.MINE && sources[2].net.length + sources[2].hide.length == 2);
        c.remove_own ("b.com##.x");
        c.remove_own ("c.com");
        check ("…and removed", choice ().own.length == 0);
        c.turn (list (c, "cookies"), false);
        c.turn (list (c, "ublock-badware"), true);
        check ("back as it was, nothing is kept of it", Saved.kept (tmp + "/chosen/lists") == "", Saved.kept (tmp + "/chosen/lists"));
    }

    void typed_engine (string typed, string? want) {
        string? why;
        var got = Address.engine_from (typed, out why);
        check (@"a search engine typed as '$typed'", got == want && (got == null) == (why != null), @"$(got ?? "null") $(why ?? "")");
    }

    void typed_home (string typed, string? want) {
        string? why;
        var got = Address.homepage (typed, out why);
        check (@"a homepage typed as '$typed'", got == want && (got == null) == (why != null), @"$(got ?? "null") $(why ?? "")");
    }

    void kept () {
        typed_engine ("", "");
        typed_engine ("https://search.example.org/find?q=%s&x=1", "https://search.example.org/find?q=%s&x=1");
        typed_engine (" example.org/?q= ", "https://example.org/?q=%s");
        typed_engine ("example.org", null);
        typed_engine ("https://%s.example.org/", null);
        typed_engine ("javascript:alert(%s)", null);
        typed_engine ("example.org/a b?q=%s", null);
        typed_home ("", "");
        typed_home ("example.org", "https://example.org");
        typed_home ("localhost:3000", "http://localhost:3000");
        typed_home ("my page", null);
        typed_home ("javascript:alert(1)", null);

        var file = tmp + "/new/settings";
        var s = new Saved.Settings (file);
        check ("no settings: no homepage, and DuckDuckGo", s.home == "" && Address.search_for ("a b") == "https://duckduckgo.com/?q=a%20b");
        check ("they're kept", s.set_home ("example.org") == null && s.set_search ("example.org/?q=%s") == null
               && new Saved.Settings (file).home == "https://example.org" && new Saved.Settings (file).search == "https://example.org/?q=%s");
        check ("words go to the engine you typed", Address.search_for ("a%s&b") == "https://example.org/?q=a%25s%26b", Address.search_for ("a%s&b"));
        check ("one that can't be is refused, and the last stays", s.set_search ("nonsense") != null && s.search == "https://example.org/?q=%s");
        Posix.Stat st;
        Posix.stat (file, out st);
        check ("only you can read them", (st.st_mode & 0777) == 0600);
        s.set_search ("");
        check ("emptied, it's DuckDuckGo again", new Saved.Settings (file).search == "" && Address.search_for ("a") == "https://duckduckgo.com/?q=a");

        var marks = new Saved.Bookmarks (tmp + "/new/bookmarks");
        marks.add ("https://a.org/", "A\tpage\n of mine");
        marks.add ("https://b.org/", "");
        marks.add ("https://a.org/", "again");
        var read = new Saved.Bookmarks (tmp + "/new/bookmarks");
        check ("bookmarks are kept, the newest first, each once", read.all.length == 2 && read.all[0].uri == "https://b.org/"
               && read.all[0].title == "b.org" && read.all[1].title == "A page of mine", "%d".printf (read.all.length));
        read.remove ("https://b.org/");
        check ("…and removed", new Saved.Bookmarks (tmp + "/new/bookmarks").all.length == 1);
    }

    void write (string name) {
        try {
            FileUtils.set_contents (tmp + "/" + name, "x");
        } catch (FileError e) {
            printerr ("%s\n", e.message);
        }
    }

    // ── window ──

    void answer (Soup.Server server, Soup.ServerMessage msg, string path, HashTable<string, string>? query) {
        msg.set_status (200, null);
        var html = "";
        switch (path) {
        case "/one":
            html = "<title>One</title><body style='background:lime'>one fish, Fish, red fish <a href='/two'>two</a>";
            break;
        case "/light":
            html = "<title>Light</title><style>body{background:white;color:black}.go{background:mediumblue;color:white}"
                 + ".card{background:whitesmoke;border:1px solid gainsboro;transition:background-color 1s}.photo{width:200px;height:200px;background:white url(/p.png);color:black}"
                 + "</style><p id=t>text</p><a id=a style='color:mediumblue'>link</a><div id=c class=card style='background-color:gainsboro'>card</div><button id=b class=go>go</button>"
                 + "<div id=p class=photo><span id=s>on it</span></div><img id=i src=/p.png>";
            break;
        case "/strict":   // as strict as archlinux.org
            msg.get_response_headers ().append ("Content-Security-Policy", "default-src 'self'; script-src 'self'; base-uri 'none'");
            html = "<html lang=en><title>Strict</title><link rel=stylesheet href=/strict.css><body class=''><p id=t>text</p><b id=m></b><i id=k>on it</i>";
            break;
        case "/strict.css":
            msg.set_response ("text/css", Soup.MemoryUse.COPY, ("body{background:aliceblue;color:black}#m{display:block;width:20px;height:20px;"
                              + "background:black;mask-image:linear-gradient(black,black)}#k{background:tomato;color:white}").data);
            return;
        case "/night":
            html = "<title>Night</title><style>body{background:black;color:gainsboro}</style><div id=w style='background:white;color:black'>own</div>";
            break;
        case "/ads":
            html = "<title>Ads</title><p class='ad'>buy</p><script src='/banner.js'></script><script src='/fine.js'></script>";
            break;
        case "/banner.js":
        case "/fine.js":
            asked += path + " ";
            msg.set_response ("text/javascript", Soup.MemoryUse.COPY, "".data);
            return;
        case "/slow":
            html = "<title>Slow</title>slow";
            msg.pause ();
            Timeout.add (700, () => {
                msg.unpause ();
                return Source.REMOVE;
            });
            break;
        case "/two":
            html = "<title>Two</title>two";
            break;
        case "/file":
            msg.get_response_headers ().append ("Content-Disposition", "attachment; filename=\"../../note.txt\"");
            msg.set_response ("text/plain", Soup.MemoryUse.COPY, "a file\n".data);
            return;
        case "/kept":
            html = "<title>" + (msg.get_request_headers ().get_one ("Cookie") ?? "none") + "</title>";
            msg.get_response_headers ().append ("Set-Cookie", "a=1");
            break;
        default:
            msg.set_status (404, null);
            html = "<title>Not here</title>";
            break;
        }
        msg.set_response ("text/html", Soup.MemoryUse.COPY, html.data);
    }

    string asked;   // the scripts pages asked for

    int count (Gtk.Widget w) {
        var n = 0;
        for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ())
            n++;
        return n;
    }

    Gtk.Button last_button (Gtk.Widget row) {
        return (Gtk.Button) row.get_last_child ();
    }

    void bookmarking (Browser.Window w) {
        var plain = w.marked.label;
        w.on_key (Gdk.Key.d, 0, Gdk.ModifierType.CONTROL_MASK);
        check ("Ctrl + D bookmarks the page, with its title", Browser.bookmarks.all.length == 1 && Browser.bookmarks.all[0].title == "One"
               && Browser.bookmarks.all[0].uri == site + "/one" && w.marked.label != plain);
        w.go (site + "/two");
        shows (w, "Two");
        check ("another page isn't one", w.marked.label == plain);
        w.marked.clicked ();
        check ("the button opens the list, with this page to add", w.list.visible && w.list.mark.label == "Bookmark this page" && count (w.list.rows) == 1);
        w.list.mark.clicked ();
        check ("…and adds it", count (w.list.rows) == 2 && w.list.mark.label == "Remove this page" && w.marked.label != plain);
        last_button (w.list.rows.get_last_child ()).clicked ();
        check ("a removed one leaves an Undo in its place", Browser.bookmarks.all.length == 1 && count (w.list.rows) == 2);
        last_button (w.list.rows.get_last_child ()).clicked ();
        check ("…which puts it back where it was", Browser.bookmarks.all.length == 2 && Browser.bookmarks.all[1].uri == site + "/one");
        ((Gtk.Button) w.list.rows.get_last_child ().get_first_child ()).clicked ();
        check ("a click opens one", shows (w, "One") && !w.list.visible, said (w));
        w.go ("http://127.0.0.1:1/");
        wait_until (() => w.problem != null, 10);
        check ("a page that didn't open can't be one", !w.can_bookmark ());
        w.go (site + "/one");
        shows (w, "One");
    }

    string style (Browser.Window w, string js) {
        run_js (w, "document.title='='+(()=>{const s=(i,p)=>getComputedStyle(document.getElementById(i))[p];return " + js + "})()");
        wait_until (() => w.title.has_prefix ("="), 5);
        var got = w.title;
        run_js (w, "document.title=''");
        wait_until (() => w.title == "Browser", 5);
        return got.has_prefix ("=") ? got.substring (1) : got;
    }

    /* As a page says a colour. */
    string rgb (int r, int g, int b) {
        return "rgb" + "(%d, %d, %d)".printf (r, g, b);
    }

    void darkness (Browser.Window w) {
        var body = "getComputedStyle(document.body).backgroundColor";
        Browser.settings.set_dark (false);
        Dark.tell (false);
        w.go (site + "/light");
        shows (w, "Light");
        var all = body + "+s('t','color')+s('c','backgroundColor')+s('b','backgroundColor')+s('p','backgroundColor')+s('s','color')";
        var before = style (w, all);
        check ("light: the page is as it's made", rgb (255, 255, 255) in before && rgb (220, 220, 220) in before, before);
        w.tone.clicked ();
        check ("the button makes a light page dark", wait_until (() => style (w, body) == rgb (28, 28, 28), 8), style (w, body));
        check ("…its text light", style (w, "s('t','color')").has_prefix ("rgb(2") || style (w, "s('t','color')").has_prefix ("rgba(2"), style (w, "s('t','color')"));
        var card = style (w, "s('c','backgroundColor')");
        check ("…a card with a style of its own too, at its end colour", wait_until (() => {
            card = style (w, "s('c','backgroundColor')");
            return card == rgb (44, 44, 44) || card == rgb (36, 36, 36);
        }, 5), card);
        check ("a button in a strong colour keeps it", style (w, "s('b','backgroundColor')+s('b','color')") == rgb (0, 0, 205) + rgb (255, 255, 255),
               style (w, "s('b','backgroundColor')+s('b','color')"));
        check ("a picture, and what's written on one, isn't touched", style (w, "s('p','backgroundColor')+s('s','color')+s('i','filter')")
               == rgb (255, 255, 255) + rgb (0, 0, 0) + "none", style (w, "s('p','backgroundColor')+s('s','color')+s('i','filter')"));
        run_js (w, "document.body.insertAdjacentHTML('beforeend','<div id=n style=\"background:#fff\">new</div>')");
        check ("what's added later goes dark too", wait_until (() => style (w, "s('n','backgroundColor')") == rgb (28, 28, 28), 5),
               style (w, "s('n','backgroundColor')"));
        run_js (w, "document.head.appendChild(document.createElement('style')).textContent='#z{color:red}'");
        wait_until (() => false, 0.6);
        check ("looked at again, the page stays dark", style (w, body) == rgb (28, 28, 28), style (w, body));
        w.go (site + "/strict");
        shows (w, "Strict");
        check ("a page with strict rules goes dark too", wait_until (() => style (w, body) == rgb (30, 31, 32) || style (w, body).has_prefix ("rgb(2")
               || style (w, body).has_prefix ("rgb(3"), 5), style (w, body));
        check ("…an icon cut out of its background can be seen", !(style (w, "s('m','backgroundColor')") in new string[] {rgb (0, 0, 0), ""}),
               style (w, "s('m','backgroundColor')"));
        check ("…and white on a strong colour stays white", style (w, "s('k','color')") == rgb (255, 255, 255), style (w, "s('k','color')"));
        w.go (site + "/night");
        shows (w, "Night");
        wait_until (() => false, 0.6);
        check ("a page that's dark already is left alone", style (w, "s('w','backgroundColor')+s('w','color')") == rgb (255, 255, 255) + rgb (0, 0, 0),
               style (w, "s('w','backgroundColor')"));
        w.go (site + "/light");
        shows (w, "Light");
        check ("the next page is dark from the start", wait_until (() => style (w, body) == rgb (28, 28, 28), 5));
        check ("…and it's remembered", new Saved.Settings (tmp + "/settings").dark == "yes");
        w.tone.clicked ();
        check ("clicked again, every colour is the page's own", wait_until (() => style (w, all) == before, 8), style (w, all));
        check ("…with nothing left on it", style (w, "document.querySelectorAll('[hyp-b],[hyp-c],[hyp-l],[hyp-on]').length") == "0");
        w.go (site + "/one");
        shows (w, "One");
    }

    /* Clear: a cookie, a page's storage and the way back, gone; bookmarks and settings stay. */
    void clearing (Gtk.Application app, WebKit.NetworkSession net, Browser.Window w) {
        Browser.settings.set_home (site + "/two");
        var kept = Browser.bookmarks.all.length;
        Browser.bookmarks.add (site + "/kept", "Kept");
        w.go (site + "/one");
        shows (w, "One");
        w.go (site + "/light");
        shows (w, "Light");
        run_js (w, "document.cookie='who=me;max-age=9999';localStorage.setItem('who','me')");
        var left = "(document.cookie+'|'+localStorage.getItem('who'))";
        check ("a site leaves a cookie and its storage", wait_until (() => style (w, left) == "who=me|me", 5), style (w, left));
        check ("…and there's a way back", w.back.sensitive);
        // a Hyprland without a screen gives only a program's first page a size (2026-12-27)
        var n = new Browser.Window (app, net);
        n.present ();
        n.go (site + "/one");
        shows (n, "One");
        var sizes = wait_until (() => style (n, "innerWidth") != "0", 2);
        n.close ();
        var s = new Browser.SettingsWindow (w);
        s.present ();
        s.clear.clicked ();
        check ("Clear asks for a second click", s.clear.has_css_class ("danger") && s.clear.label == "Clear? Click again", s.clear.label);
        wait_until (() => false, 0.3);
        check ("…and one click clears nothing", style (w, left) == "who=me|me", style (w, left));
        s.clear.clicked ();
        check ("the second click clears", wait_until (() => s.said.label.has_prefix ("Cleared"), 10), s.said.label);
        check ("…the page is loaded again", shows (w, "Light") && w.page == site + "/light", w.page);
        if (sizes)
            check ("…and has the window's size to be drawn in", wait_until (() => style (w, "innerWidth") == w.view.get_width ().to_string (), 5), style (w, "innerWidth"));
        check ("…the cookie and the storage are gone", wait_until (() => style (w, left) == "|null", 5), style (w, left));
        check ("…and so is the way back", !w.back.sensitive && !w.forward.sensitive);
        check ("bookmarks and the homepage stay", Browser.bookmarks.all.length == kept + 1 && Browser.settings.home == site + "/two");
        s.clear.clicked ();
        check ("left alone, it's calm again after 3 s", wait_until (() => !s.clear.has_css_class ("danger"), 5) && s.clear.label == "Clear");
        s.close ();
        w.go (site + "/one");
        check ("the window goes on as before", shows (w, "One") && wait_until (() => w.back.sensitive, 5));
        Browser.bookmarks.remove (site + "/kept");
        Browser.settings.set_home ("");
    }

    string picked;

    /* The downloads folder, in a home of the checks' own. */
    void downloading (Browser.SettingsWindow s, Browser.Window w) {
        if (!Environment.get_user_config_dir ().has_prefix (tmp + "/")) {
            check ("the downloads folder is chosen in the checks' own home", false, Environment.get_user_config_dir ());
            return;
        }
        if (s.choose == null) {
            check ("without xdg-user-dirs, the downloads folder says what it needs", "xdg-user-dirs" in s.folder.label, s.folder.label);
            return;
        }
        check ("the settings say where downloads go", s.folder.label == "They go to ~/Downloads.", s.folder.label);
        picked = "";
        Browser.ask_folder = (over, start, got) => got (picked == "" ? null : picked);
        picked = tmp + "/me/Kept here";
        s.choose.clicked ();
        check ("a folder chosen is the one, with Undo", UserDirs.downloads () == picked && s.folder.label == "They go to ~/Kept here."
               && s.undo.visible && !s.said.has_css_class ("bad"), s.folder.label + " " + s.said.label);
        w.go (site + "/file");
        check ("…and the next download goes there", wait_until (() => FileUtils.test (picked + "/note.txt", FileTest.EXISTS)
               && w.says.label == "Downloaded note.txt. It's in ~/Kept here.", 20), said (w));
        s.undo.clicked ();
        check ("Undo puts the old one back", UserDirs.downloads () == tmp + "/me/Downloads" && !s.undo.visible, s.folder.label);
        picked = "";
        s.choose.clicked ();
        check ("a folder on a phone isn't taken, and it says why", UserDirs.downloads () == tmp + "/me/Downloads" && s.said.has_css_class ("bad"), s.said.label);
        picked = tmp + "/me";
        s.choose.clicked ();
        check ("…nor is the home folder", UserDirs.downloads () == tmp + "/me/Downloads" && s.said.has_css_class ("bad") && !s.undo.visible, s.said.label);
        picked = "/proc/gone/Downloads";
        s.choose.clicked ();
        w.go (site + "/file");
        check ("a folder that isn't there: into ~/Downloads, and it says so", wait_until (() =>
               w.says.label == "Downloaded note.txt. It's in ~/Downloads." || w.says.label == "Downloaded note (1).txt. It's in ~/Downloads."
               || w.says.label.has_suffix ("It's in ~/Downloads.") && w.says.label.has_prefix ("Downloaded"), 20), said (w));
        s.undo.clicked ();
        Browser.ask_folder = null;
    }

    void setting (Gtk.Application app, WebKit.NetworkSession net, Browser.Window w) {
        var s = new Browser.SettingsWindow (w);
        s.present ();
        s.home.text = "no address";
        s.home.activate ();
        check ("a homepage that isn't one says so", s.said.has_css_class ("bad") && Browser.settings.home == "", s.said.label);
        s.home.text = site + "/two";
        s.home.activate ();
        check ("Enter saves the homepage", !s.said.has_css_class ("bad") && Browser.settings.home == site + "/two", s.said.label);
        s.search.text = site + "/one?q=";
        s.search.activate ();
        check ("…and the search engine", Browser.settings.search == site + "/one?q=%s" && s.search.text == site + "/one?q=%s", s.said.label);
        downloading (s, w);
        s.close ();
        var n = new Browser.Window (app, net);
        n.present ();
        n.start ();
        check ("a new window opens the homepage", shows (n, "Two"), said (n));
        n.go ("two words");
        check ("words go to your engine", shows (n, "One") && n.page == site + "/one?q=two%20words", said (n));
        n.on_key (Gdk.Key.Home, 0, Gdk.ModifierType.ALT_MASK);
        check ("Alt + Home goes home", shows (n, "Two"), said (n));
        n.close ();
        Browser.settings.set_home ("");
        Browser.settings.set_search ("");
    }

    /* The blocker, with lists of our own: /banner.js, .ad, and a harmful page. */
    void blocking (Browser.Window w) {
        check ("the lists are compiled", Blocker.compile (choice (), tmp + "/store") == 0);
        Browser.blocker.start.begin ({"false"});   // they're there: nothing to make
        check ("…and loaded", wait_until (() => Browser.blocker.ready (), 10));

        w.go (site + "/ads");
        shows (w, "Ads");
        run_js (w, "document.title=getComputedStyle(document.querySelector('.ad')).display");
        check ("an ad's script isn't asked for, and its place is hidden", wait_until (() => w.title == "none", 5) && !("/banner.js" in asked) && "/fine.js" in asked,
               asked + " " + w.title);
        check ("the shield can be clicked, and says what it does", w.shield.sensitive && "kept out on 127.0.0.1" in w.shield.tooltip_text, w.shield.tooltip_text);
        w.shield.clicked ();
        check ("clicked, it lets them in and loads the page again", wait_until (() => "/banner.js" in asked, 10) && shows (w, "Ads")
               && "let in on 127.0.0.1" in w.shield.tooltip_text, asked);
        run_js (w, "document.title=getComputedStyle(document.querySelector('.ad')).display");
        check ("…and nothing is hidden", wait_until (() => w.title == "block", 5), w.title);
        check ("the site is remembered", !new Blocker.Shield (choice (), tmp + "/store", tmp + "/let-in").on_for (site.substring (7)));
        asked = "";
        w.shield.clicked ();
        check ("clicked again, they're out again", wait_until (() => "/fine.js" in asked, 10) && shows (w, "Ads") && !("/banner.js" in asked),
               asked);
        w.go (site + "/evil.html");
        check ("a harmful page isn't opened, and says so", wait_until (() => w.problem != null, 10) && "harmful" in w.problem && w.shield.sensitive, said (w));
        w.go (site + "/one");
        shows (w, "One");
    }

    /* The settings' page of filter lists. browser-test itself compiles them (main, --blocker). */
    void listing (Browser.Window w) {
        var s = new Browser.SettingsWindow (w);
        s.present ();
        wait_until (() => s.get_height () > 0, 5);
        int wide = s.get_width (), high = s.get_height ();
        var c = Browser.blocker.choice;
        s.to_lists.clicked ();
        var l = s.lists;
        check ("Filter lists opens in the settings window", s.pages.visible_child == l && l.switches.size () == 4);
        wait_until (() => false, 0.4);
        check ("…which stays as big as it was", s.get_width () == wide && s.get_height () == high && high < 640, @"$wide×$high, $(s.get_width ())×$(s.get_height ())");

        Browser.blocker.start.begin ({"/proc/self/exe", tmp, "--blocker"});
        l.switches["cookies"].active = true;
        check ("a switch has its list read", Browser.blocker.working && c.on (list (c, "cookies")), l.said.label);
        check ("…and says when it's done", wait_until (() => !Browser.blocker.working, 30) && l.said.label.has_prefix ("Done"), l.said.label);
        int all, left_out;
        check ("the list says how many filters it has", Browser.blocker.counts ("cookies", out all, out left_out) && all == 1 && left_out == 0);
        l.switches["spa-0"].active = true;
        check ("a list that can't be downloaded says so", wait_until (() => !Browser.blocker.working, 30) && "couldn't be downloaded" in l.said.label
               && Browser.blocker.ready (), l.said.label);
        l.switches["spa-0"].active = false;
        l.typed.text = "a.com##+js(x)";
        l.typed.activate ();
        check ("a filter that can't work isn't taken", l.said.has_css_class ("bad") && c.own.length == 0, l.said.label);
        l.typed.text = "127.0.0.1##p";
        l.typed.activate ();
        check ("a filter of yours is", c.own.length == 1 && l.typed.text == "" && count (l.mine) == 1);
        check ("…and it works", wait_until (() => !Browser.blocker.working, 30));
        w.go (site + "/light");
        shows (w, "Light");
        run_js (w, "document.title=getComputedStyle(document.getElementById('t')).display");
        check ("…on the next page", wait_until (() => w.title == "none", 5), w.title);
        last_button (l.mine.get_first_child ()).clicked ();
        check ("removed, it offers Undo", c.own.length == 0 && count (l.mine) == 1);
        l.on_key (Gdk.Key.z, Gdk.ModifierType.CONTROL_MASK);
        check ("Ctrl + Z puts it back", c.own.length == 1, l.said.label);
        last_button (l.mine.get_first_child ()).clicked ();
        foreach (var sw in l.switches.get_values ())
            sw.active = false;
        check ("with every list off, nothing is kept out, and nothing is wrong", wait_until (() => !Browser.blocker.working, 30)
               && Browser.blocker.none && !Browser.blocker.failed && !w.shield.sensitive && "No filter list" in w.shield.tooltip_text, w.shield.tooltip_text);
        l.switches["ublock-filters"].active = l.switches["ublock-badware"].active = true;
        check ("on again, they're back", wait_until (() => !Browser.blocker.working, 30) && Browser.blocker.ready ());
        l.on_key (Gdk.Key.Escape, 0);
        check ("Esc goes back to the settings", s.pages.visible_child != l);
        s.close ();
        w.go (site + "/one");
        shows (w, "One");
    }

    bool shows (Browser.Window w, string title) {
        return wait_until (() => w.title == title && !w.view.is_loading, 20);
    }

    /* The same gap between the page and the field, and the window's other three edges. */
    bool framed (Browser.Window w) {
        var page = Graphene.Rect (), field = Graphene.Rect ();
        wait_until (() => w.top.get_height () > 0 && w.over.get_height () > 0, 5);
        wait_until (() => false, 0.2);
        return w.over.compute_bounds (w, out page) && w.top.compute_bounds (w, out field)
               && page.origin.x == Kit.S () && page.origin.x + page.size.width == w.get_width () - Kit.S ()
               && page.origin.y - (field.origin.y + field.size.height) == Kit.S () && page.origin.y + page.size.height == w.get_height () - Kit.S ()
               && w.over.has_css_class ("sheet") && w.over.overflow == Gtk.Overflow.HIDDEN;
    }

    string said (Browser.Window w) {
        return @"title $(w.title), page $(w.page), field $(w.field.text), problem $(w.problem ?? "none"), says $(w.says.label)";
    }

    void run_js (Browser.Window w, string js) {
        var ended = false;
        w.view.evaluate_javascript.begin (js, -1, null, null, null, (o, r) => {
            try {
                w.view.evaluate_javascript.end (r);
            } catch (Error e) {
            }
            ended = true;
        });
        wait_until (() => ended, 10);
    }

    void window (Gtk.Application app) {
        Soup.Server server;
        try {
            server = (Soup.Server) Object.new (typeof (Soup.Server));
            server.add_handler (null, answer);
            server.listen_local (0, Soup.ServerListenOptions.IPV4_ONLY);
            site = "http://127.0.0.1:%d".printf (server.get_uris ().data.get_port ());
        } catch (Error e) {
            check ("the pages are served", false, e.message);
            return;
        }
        asked = "";
        var net = Browser.session ();
        check ("the tests' cookies are kept nowhere", net.is_ephemeral);
        var down = tmp + "/me/Downloads";
        var downloads = new Browser.Downloads (app, net);
        Browser.blocker = new Blocker.Shield (package (), tmp + "/store", tmp + "/let-in");
        Browser.bookmarks = new Saved.Bookmarks (tmp + "/bookmarks");
        Browser.settings = new Saved.Settings (tmp + "/settings");
        var w = new Browser.Window (app, net);
        w.present ();
        check ("a new window says what to type, and can't go back or on", w.empty.visible && !w.view.visible
               && !w.back.sensitive && !w.forward.sensitive && w.title == "Browser", said (w));

        w.go (site + "/one");
        check ("a page opens, and names the window", shows (w, "One"), said (w));
        check ("the page is there, and the hint gone", w.view.visible && !w.empty.visible);
        check ("the page has the same gap on every side, and the theme's corners", framed (w));
        w.show_bars (false);
        check ("…and none when it fills the screen", w.over.margin_start == 0 && w.over.margin_end == 0 && w.over.margin_bottom == 0 && !w.over.has_css_class ("sheet"));
        w.show_bars (true);
        check ("…and they come back", framed (w));
        check ("the status line is out of the way while it has nothing to say", !w.line.visible);
        w.point_at (site + "/two");
        check ("…and names a link, over the page, in its corner", w.line.visible && w.says.label == site + "/two" && !w.side.visible
               && w.line.parent == w.over && w.line.halign == Gtk.Align.START && !w.line.can_target);
        wait_until (() => w.line.get_height () > 0, 5);
        w.make_way (5, w.over.get_height () - 5);
        check ("…and makes way for the pointer", w.line.halign == Gtk.Align.END);
        w.make_way (5, 5);
        check ("…and comes back", w.line.halign == Gtk.Align.START);
        w.show_bars (false);
        check ("…and isn't there when the page fills the screen", !w.line.visible);
        w.show_bars (true);
        w.point_at ("");
        check ("…and goes with the link", !w.line.visible);
        check ("a page that's there leaves no line in the field", wait_until (() => w.box.strength == 0, 5));
        w.go (site + "/slow");
        check ("a page that loads draws one", wait_until (() => w.box.strength == 1 && w.box.shown > 0 && w.box.shown < 1, 5) && w.view.is_loading
               && !w.line.visible);
        check ("…and it goes when the page is there", shows (w, "Slow") && wait_until (() => w.box.strength == 0, 5) && w.box.shown == 1, said (w));
        w.go (site + "/one");
        shows (w, "One");
        check ("the field names the site", w.field.text == site.substring (7), said (w));
        w.on_key (Gdk.Key.l, 0, Gdk.ModifierType.CONTROL_MASK);
        check ("Ctrl + L: the field, with the whole address, chosen", wait_until (() => {
            int a = 0, b = 0;
            return w.focus_widget == w.field && w.field.text == site + "/one" && w.field.get_selection_bounds (out a, out b) && b - a == w.field.text.length;
        }, 5), said (w));
        w.on_key (Gdk.Key.Escape, 0, 0);
        check ("Esc: back to the page, and the site's name", wait_until (() => w.field.text == site.substring (7), 5), said (w));

        w.go (site + "/two");
        check ("the next page", shows (w, "Two") && wait_until (() => w.back.sensitive, 5) && !w.forward.sensitive, said (w));
        w.on_key (Gdk.Key.Left, 0, Gdk.ModifierType.ALT_MASK);
        check ("Alt + Left goes back", shows (w, "One") && wait_until (() => w.forward.sensitive, 5), said (w));
        w.forward.clicked ();
        check ("the forward button goes on", shows (w, "Two"), said (w));

        w.go (site + "/one");
        shows (w, "One");
        w.on_key (Gdk.Key.f, 0, Gdk.ModifierType.CONTROL_MASK);
        w.find_text.text = "fish";
        check ("Ctrl + F counts what it finds", wait_until (() => w.find_count.label == "3", 10), w.find_count.label);
        w.find_text.text = "giraffe";
        check ("…and says when there's none", wait_until (() => w.find_count.label == "None", 10), w.find_count.label);
        w.on_key (Gdk.Key.Escape, 0, 0);
        check ("Esc closes the search", !w.finding.visible);
        w.on_key (Gdk.Key.plus, 0, Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK);
        check ("Ctrl + plus zooms, and the status line says so", (w.view.zoom_level - 1.1).abs () < 0.001
               && w.side.label == "Zoom 110%", w.side.label);
        w.on_key (Gdk.Key.@0, 0, Gdk.ModifierType.CONTROL_MASK);
        check ("Ctrl + 0 is its own size again", w.view.zoom_level == 1 && w.side.label == "Zoom 100%", w.side.label);
        check ("…and the line about it leaves by itself", wait_until (() => !w.line.visible, 8), w.side.label);

        w.go (site + "/file");
        check ("a download goes to Downloads, with no folder in its name", wait_until (() =>
               FileUtils.test (down + "/note.txt", FileTest.EXISTS) && w.says.label.has_prefix ("Downloaded"), 20), said (w));
        check ("…and the page before it stays", w.title == "One" && w.problem == null && w.view.visible, said (w));

        w.go ("http://127.0.0.1:1/");
        check ("a page that can't be opened says so in its place", wait_until (() => w.problem != null, 20)
               && w.empty.visible && !w.view.visible && w.empty.label == "Couldn't open 127.0.0.1:1. Try again in a minute.", said (w));
        w.go (site + "/two");
        check ("…and the next page takes its place", shows (w, "Two") && w.problem == null && w.view.visible && !w.empty.visible, said (w));

        blocking (w);
        listing (w);
        bookmarking (w);
        darkness (w);
        setting (app, net, w);
        clearing (app, net, w);
        w.go (site + "/kept");
        shows (w, "none");
        w.on_key (Gdk.Key.r, 0, Gdk.ModifierType.CONTROL_MASK);
        check ("Ctrl + R loads it again, and cookies are sent back", shows (w, "a=1"), said (w));

        w.go (site + "/one");
        shows (w, "One");
        run_js (w, "navigator.geolocation.getCurrentPosition(()=>{},()=>{document.title='refused'})");
        check ("a page that wants to know where you are has to ask", wait_until (() => w.asking.visible, 10), said (w));
        w.answer (false);
        check ("…and hears no", shows (w, "refused") && !w.asking.visible, said (w));

        foreach (var dark in new bool[] {true, false}) {
            Gtk.Settings.get_default ().gtk_interface_color_scheme = dark ? Gtk.InterfaceColorScheme.DARK : Gtk.InterfaceColorScheme.LIGHT;
            var want = dark ? "dark" : "light";
            check (@"a page is told the theme is $want", wait_until (() => {
                run_js (w, "document.title=matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light'");
                return w.title == want;
            }, 5), w.title);
        }

        var before = app.get_windows ().length ();
        w.on_key (Gdk.Key.n, 0, Gdk.ModifierType.CONTROL_MASK);
        check ("Ctrl + N opens a window", app.get_windows ().length () == before + 1);
        w.view.get_settings ().javascript_can_open_windows_automatically = true;   // as if clicked
        run_js (w, "window.open('/two')");
        Browser.Window? pop = null;
        check ("a page that wants a window gets one, with its page", wait_until (() => {
            foreach (var x in app.get_windows ())
                if (x.title == "Two")
                    pop = (Browser.Window) x;
            return pop != null && pop.view.visible && !pop.empty.visible;
        }, 20));
        foreach (var x in app.get_windows ().copy ())
            x.close ();
        check ("every window closes", wait_until (() => app.get_windows ().length () == 0, 10));
        Browser.blocker = new Blocker.Shield (new Lists.Choice (tmp + "/nothing", tmp + "/chosen", tmp + "/downloaded"), tmp + "/store", tmp + "/let-in");
        var bare = new Browser.Window (app, net);
        check ("without the package, the shield is off and says what it needs", !bare.shield.sensitive && "ublock-origin" in bare.shield.tooltip_text);
        var s = new Browser.SettingsWindow (bare);
        check ("…and the settings have no lists to show", s.to_lists == null && s.lists == null);
        s.destroy ();   // never shown, so there's nothing to close
        bare.destroy ();
        downloads = null;
        server.disconnect ();
    }

    int main (string[] args) {
        if (args.length >= 3 && args[2] == "--blocker") {   // Browser's errand, for the window's checks
            tmp = args[1];
            return Blocker.compile (choice (), tmp + "/store", "again" in args);
        }
        if (args.length != 3 || !(args[2] in new string[] {"core", "window"})) {
            printerr ("usage: browser-test TREE core|window\n");
            return 2;
        }
        Environment.set_variable ("HYPPUCCIN_ROOT", args[1], true);
        try {
            tmp = DirUtils.make_tmp ("browser-test-XXXXXX");
        } catch (FileError e) {
            printerr ("browser-test: %s\n", e.message);
            return 2;
        }
        foreach (var f in new string[] {"me", "config"})
            DirUtils.create_with_parents (tmp + "/" + f, 0755);
        Environment.set_variable ("HOME", tmp + "/me", true);   // never your folders
        Environment.set_variable ("XDG_CONFIG_HOME", tmp + "/config", true);
        if (args[2] == "core") {
            core ();
            lists ();
            choosing ();
            kept ();
        } else {
            Environment.set_variable ("RICE_TEST_WINDOWS", "1", true);
            Environment.set_variable ("GTK_A11Y", "test", true);
            Environment.set_prgname ("rice-test");
            if (Lib.in_hyprland () && !Lib.hide_test_windows ()) {
                check ("Hyprland keeps the test windows out of sight", false,
                       "hyprctl eval didn't take the rule; no window opens on your screen");
            } else {
                var app = new Gtk.Application (null, ApplicationFlags.NON_UNIQUE);
                app.activate.connect (() => {
                    app.hold ();
                    Theme.load ();
                    var style = new Gtk.CssProvider ();
                    style.parsing_error.connect ((part, e) => check ("Browser's stylesheet is read", false, e.message));
                    style.load_from_string (Browser.css ());
                    Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
                    window (app);
                    app.release ();
                });
                app.run (null);
            }
        }
        Lib.run ({"rm", "-rf", tmp});
        stdout.puts ("END\n");   // it ran to its last line (tests/lib.vala program_checks)
        return failed > 0 ? 1 : 0;
    }
}
