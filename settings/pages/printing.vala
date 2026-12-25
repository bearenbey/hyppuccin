/* Printing: printers through CUPS (./install.sh --with-printing adds it). Without CUPS
 * the page says what it needs. */
namespace PagePrinting {
    public const string DRIVERS = "For older printers that need a driver (gutenprint)";
    public bool PRINT_INSTALLED () {
        return FileUtils.test ("/usr/bin/lpadmin", FileTest.EXISTS);
    }

    public const string PRINTER_ICON = "\xf3\xb0\x90\xaa";   // U+F042A

    public int LPSTAT_WAIT = 10;   // seconds

    /* lpstat's words in English, whatever your language: they're read below. */
    Core.Result lpstat (string option) {
        return Core.run ({"env", "LC_ALL=C.UTF-8", "LANGUAGE=", "lpstat", option}, LPSTAT_WAIT);
    }

    /* {ok: bool, late: bool (it's on, but doesn't answer), error: str, printers: [{name, uri, state}], default: str, jobs: [str]} */
    public Json.Object printers () {
        var out_ = new Json.Object ();
        out_.set_boolean_member ("ok", true);
        out_.set_string_member ("error", "");
        var list = new Json.Array ();
        out_.set_array_member ("printers", list);
        out_.set_string_member ("default", "");
        var jobs = new Json.Array ();
        out_.set_array_member ("jobs", jobs);
        var r = lpstat ("-v");
        var err = r.stderr.strip ();
        var late = Common.no_answer ("lpstat", LPSTAT_WAIT);
        // a warning beside the printers is no failure
        if ((r.returncode != 0 || r.stdout.strip () == "") && err != "" && !err.contains ("No destinations")) {
            out_.set_boolean_member ("ok", false);
            out_.set_boolean_member ("late", err == late);
            out_.set_string_member ("error", err);
            return out_;
        }
        Core.Result[] more = {};   // it can stop answering between two of them, and that isn't "none"
        foreach (var option in new string[] {"-p", "-d", "-o"}) {
            more += lpstat (option);
            if (more[more.length - 1].stderr.strip () == late) {
                out_.set_boolean_member ("ok", false);
                out_.set_boolean_member ("late", true);
                out_.set_string_member ("error", late);
                return out_;
            }
        }
        var states = new HashTable<string, string> (str_hash, str_equal);
        try {
            var state_re = new Regex ("^printer (\\S+) (?:is )?(.*?)(?:\\.\\s|$)");
            var device_re = new Regex ("^device for (\\S+): (\\S+)");
            foreach (var line in Common.lines (more[0].stdout)) {
                MatchInfo m;
                if (state_re.match (line, 0, out m))
                    states[m.fetch (1)] = m.fetch (2);
            }
            foreach (var line in Common.lines (r.stdout)) {
                MatchInfo m;
                if (device_re.match (line, 0, out m)) {
                    var p = new Json.Object ();
                    var name = m.fetch (1);
                    p.set_string_member ("name", name);
                    p.set_string_member ("uri", m.fetch (2));
                    p.set_string_member ("state", states[name] ?? "");
                    list.add_object_element (p);
                }
            }
        } catch (RegexError e) {
        }
        var d = more[1].stdout;
        var colon = d.index_of (":");
        out_.set_string_member ("default", d.contains ("destination:") && colon >= 0 ? d.substring (colon + 1).strip () : "");
        foreach (var ln in Common.lines (more[2].stdout)) {
            var words = words_of (ln);
            if (words.length > 0)
                jobs.add_string_element (words[0]);
        }
        return out_;
    }

    string[] words_of (string text) {
        string[] words = {};
        foreach (var w in text.split_set (" \t\n\r\x0b\x0c"))
            if (w != "")
                words += w;
        return words;
    }

    /* dnssd://HP%20LaserJet%20M110._ipp._tcp.local/?uuid=… → HP-LaserJet-M110;
     * usb://HP/LaserJet%20M110?serial=… → HP-LaserJet-M110 */
    public string printer_name (string uri) {
        string rest = uri.contains ("://") ? uri.substring (uri.index_of ("://") + 3) : uri;
        var slash = rest.index_of ("/");
        if (uri.has_prefix ("usb://")) {   // the maker's name alone would be the same for two of theirs
            if (rest.contains ("?"))
                rest = rest.substring (0, rest.index_of ("?"));
        } else if (slash >= 0)
            rest = rest.substring (0, slash);
        var dot = rest.index_of ("._");
        if (dot >= 0)
            rest = rest.substring (0, dot);
        var host = Uri.unescape_string (rest) ?? rest;
        try {
            var name = new Regex ("[^A-Za-z0-9_-]+").replace (host, -1, 0, "-");
            while (name.has_prefix ("-"))
                name = name.substring (1);
            while (name.has_suffix ("-"))
                name = name.substring (0, name.length - 1);
            if (name.length > 60)
                name = name.substring (0, 60);
            return name != "" ? name : "Printer";
        } catch (RegexError e) {
            return "Printer";
        }
    }

    class Printing : Object {
        public Gtk.Box holder;
        public Gtk.Box found;
        public Ui.Line msg;
        public Gtk.Entry addr;
        // name → address. CUPS takes Office and office for one printer, so the names are in small letters
        HashTable<string, string> known = new HashTable<string, string> (str_hash, str_equal);
        HashTable<string, string> adding = new HashTable<string, string> (str_hash, str_equal);   // …and those added here

        /* Run a CUPS command in the background, report how it went, show the new state. */
        public void act (string[] cmd, string done_text, string? adds = null) {
            string[] argv = cmd;
            Panel.background (() => {
                var r = Core.run (argv, 60);
                Core.later (() => {
                    if (adds != null && r.returncode != 0)   // one that's there stays: a list asked for before may lack it
                        adding.remove (Common.lower (adds));
                    acted (r, done_text);
                });
            });
        }

        void acted (Core.Result r, string done_text) {
            if (r.returncode != 0) {
                var why = (r.stderr != "" ? r.stderr : r.stdout).strip ();
                if (why == "")
                    why = "no reason given";
                why = Common.no_stop (why);
                msg.say ("CUPS couldn't do it: %s. Check that the printer is on. The details are at localhost:631.".printf (why),
                         true);
            } else {
                msg.say (done_text);
            }
            refresh ();
        }

        public void refresh () {
            Panel.background (() => {
                var d = printers ();
                Core.later (() => draw (d));
            });
        }

        void learn (Json.Object d) {
            known.remove_all ();
            foreach (var pn in Core.get (d, "printers").get_array ().get_elements ())
                known[Common.lower (Core.text (pn.get_object (), "name"))] = Core.text (pn.get_object (), "uri");
        }

        void draw (Json.Object d) {
            Theme.load ();
            Ui.clear (holder);
            if (Core.flag (d, "late")) {
                holder.append (Ui.group ("Printing service", {Ui.row (
                    "Printing doesn't answer", Core.text (d, "error"), {Panel.pill ("Try again", () => refresh ())},
                    Ui.WARN, Theme.COLORS["yellow"])}));
                return;
            }
            if (!Core.flag (d, "ok")) {
                holder.append (Ui.group ("Printing service", {Ui.row (
                    "Printing is off", Core.text (d, "error"),
                    {Panel.pill ("Start it", () => Core.in_popup ("rice-popup", "Start printing",
                                                                  "sudo systemctl enable --now cups.socket avahi-daemon.service",
                                                                  () => refresh ()))},
                    Ui.WARN, Theme.COLORS["yellow"])}));
                return;
            }
            Gtk.Widget?[] rows = {};
            var def = Core.text (d, "default");
            learn (d);
            foreach (var pn in Core.get (d, "printers").get_array ().get_elements ()) {
                var p = pn.get_object ();
                var n = Core.text (p, "name");
                var state = Core.text (p, "state");
                if (state == "")
                    state = "?";
                var first = state.get_char (0).to_string ();
                var cap = Common.upper (first) + state.substring (first.length);   // sentence case: "Idle · ipp://…"
                rows += Ui.row (n, "%s · %s".printf (cap, Core.text (p, "uri")), {
                    Panel.pill ("Default", () => act ({"lpoptions", "-d", n}, "\xf3\xb0\x84\xac" + "  %s is the default.".printf (n)),
                                n == def),
                    Panel.pill ("Test page", () => act ({"lp", "-d", n, "/usr/share/cups/data/testprint"},
                                                        "\xf3\xb0\x84\xac" + "  Test page sent to %s.".printf (n))),
                    Ui.confirm_button ("Remove", null, () => remove (n, "\xf3\xb0\x84\xac" + "  Removed %s.".printf (n)))
                }, PRINTER_ICON);
            }
            holder.append (rows.length > 0 ? Ui.group ("Printers (%d)".printf (rows.length), rows)
                                           : Ui.group ("Printers", {Ui.empty ("No printers yet. Search the network below, "
                                                                              + "or add one by its address.")}));
            string[] jobs = {};
            foreach (var j in Core.get (d, "jobs").get_array ().get_elements ())
                jobs += j.get_string ();
            var shown = jobs.length > 6 ? jobs[0:6] : jobs;
            holder.append (Ui.group ("Print queue", {jobs.length > 0 ? Ui.row (
                "%s waiting".printf (Core.plural (jobs.length, "job")), string.joinv (", ", shown),
                {Ui.confirm_button ("Cancel all", null, () => act ({"cancel", "-a"}, "\xf3\xb0\x84\xac" + "  Queue cleared."))})
                : (Gtk.Widget) Ui.empty ("Nothing waiting")}));
        }

        public void search () {
            msg.say ("Searching the network and USB… (this takes about 15 s)", false, null, "muted");
            Ui.clear (found);
            Panel.background (() => {
                var r = Core.run ({"lpinfo", "-v", "--include-schemes", "dnssd,ipp,ipps,usb", "--timeout", "12"}, 40);
                Core.later (() => show_found (r));
            });
        }

        void show_found (Core.Result r) {
            // "network dnssd://…" for a printer found; a backend on its own is just "network ipp"
            string[] uris = {};
            foreach (var ln in Common.lines (r.stdout)) {
                var rest = ln.chug ();
                var space = -1;
                for (var i = 0; i < rest.length && space < 0; i++)
                    if (rest[i].isspace ())
                        space = i;
                if (space < 0)
                    continue;
                var second = rest.substring (space).chug ();
                if (second != "" && ln.contains ("://"))
                    uris += second;
            }
            if (r.returncode != 0 && uris.length == 0) {
                msg.say ("The search failed: %s. Try again, or add the printer by its address.".printf (Core.gist (r)), true);
                return;
            }
            if (uris.length > 0)
                msg.say ("\xf3\xb0\x84\xac" + "  Found %s.".printf (Core.plural (uris.length, "printer")));
            else
                msg.say ("No printers found. Is it on and on the same network? You can also add it by address.", false,
                         null, "yellow");
            Gtk.Widget?[] rows = {};
            foreach (var u in uris) {
                var uri = u;
                rows += Ui.row (printer_name (uri), uri, {Panel.pill ("Add", () => add (uri))}, PRINTER_ICON);
            }
            Ui.clear (found);   // another search's, still running when this one started
            if (rows.length > 0)
                found.append (Ui.group ("Found", rows));
        }

        /* printer_name, with a number after it when another printer has that name: lpadmin
         * would change that one. */
        string free_name (string uri) {
            var name = printer_name (uri);
            var free = name;
            for (var n = 2; (known[Common.lower (free)] ?? uri) != uri || (adding[Common.lower (free)] ?? uri) != uri; n++)
                free = "%s-%d".printf (name, n);
            return free;
        }

        /* The names are read first: the page may not have them yet, and another app can add one too. */
        public void add (string uri) {
            msg.say ("Adding %s…".printf (printer_name (uri)), false, null, "muted");
            Panel.background (() => {
                var d = printers ();
                Core.later (() => {
                    if (Core.flag (d, "ok"))
                        learn (d);
                    add_as (free_name (uri), uri);
                });
            });
        }

        void remove (string name, string done_text) {
            adding.remove (Common.lower (name));
            act ({"lpadmin", "-x", name}, done_text);
        }

        void add_as (string name, string uri) {
            adding[Common.lower (name)] = uri;
            // IPP Everywhere: driverless, works with nearly every printer made since ~2013
            act ({"lpadmin", "-p", name, "-E", "-v", uri, "-m", "everywhere"},
                 "\xf3\xb0\x84\xac" + "  Added %s. Apps' print dialogs show it now.".printf (name),
                 name);
        }

        public void add_typed () {
            var uri = addr.get_text ().strip ();
            if (uri != "")
                add (uri);
        }
    }

    /* The page: the printers, or what they need when CUPS isn't installed. */
    public Gtk.Widget page (Window.Window win) throws GLib.Error {
        return PRINT_INSTALLED () ? printing_page (win) : needs_page ();
    }

    public Gtk.Widget needs_page () {
        return Ui.page ("Printing", "Printers through CUPS.", {Ui.group ("Printers", {Ui.needs ("Printing", "cups")})});
    }

    public Gtk.Widget printing_page (Window.Window win) throws GLib.Error {
        var st = new Printing ();
        st.holder = Panel.vbox ({});
        st.found = Panel.vbox ({});
        st.msg = Ui.message ();
        st.addr = new Gtk.Entry ();
        st.addr.placeholder_text = "ipp://printer.local/ipp/print";
        st.addr.hexpand = true;
        st.addr.activate.connect (() => st.add_typed ());   // Enter adds it
        var form = Panel.hbox ({st.addr, Panel.pill ("Add", () => st.add_typed ())}, Kit.S ());
        form.add_css_class ("row");
        st.refresh ();
        return Ui.page ("Printing", "Printers through CUPS. Modern ones need no driver, and apps list them once added.", {
            st.holder,
            Ui.group ("Add a printer", {
                Ui.row ("Search for printers", "On the network and USB: most printers announce themselves",
                        {Ui.main_action ("Search", () => st.search ())}, "\xf3\xb0\x8d\x89"),   // U+F0349
                form,
                Ui.row ("Everything else", DRIVERS, {Ui.link_button ("localhost:631", "http://localhost:631")})
            }),
            st.msg, st.found
        });
    }
}
