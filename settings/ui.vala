/* The Settings app's widget kit and stylesheet, built on the drawers'
 * kit (Panel): pages, groups and rows, and the controls that save to rice.toml.
 *
 * A piece that holds several children or widgets takes an array (null ones skipped);
 * a row's icon that is a widget is icon_widget. message () returns a Line, the status
 * line: line.say (text, bad, undo, tone) says how something went. */
namespace Ui {
    public const string WARN = "\xf3\xb0\x80\xa6";   // U+F0026: the icon of a row that says something is missing
    public const string INFO = "\xf3\xb0\x8b\xbd";   // U+F02FD: a fact that asks nothing of you (DESIGN.md → Icons)

    /* px (20 em): every slider, so they line up from row to row (kit's WIDE). */
    public int WIDE () {
        return Kit.wide ();
    }

    /* This app's stylesheet (on top of Panel.BASE_CSS ()), from the theme's colours now.
     * Every size is a design value (DESIGN.md). */
    public string css () {
        Theme.load ();
        var C = Theme.COLORS;
        var ty = Theme.TYPE;
        var z = Theme.SIZE;
        var R = Theme.RADIUS;
        int XXS = Kit.XXS (), XS = Kit.XS (), S = Kit.S (), M = Kit.M (), L = Kit.L (), XL = Kit.XL ();
        var b = new StringBuilder ();
        b.append ("\n");
        b.append (".sidebar { background: %s; border-right: 1px solid %s; padding: %dpx %dpx; }\n".printf (
            Kit.glass ("sidebar", Theme.GLASS), C["border"], L, S));
        b.append (".sidebar .apptitle { color: %s; font-size: %dpx; font-weight: 700; margin: %dpx %dpx %dpx %dpx; }\n".printf (
            C["bright"], ty["large"], XXS, S, M, S));
        b.append ("button.nav { background: none; border: none; box-shadow: none; border-radius: %dpx;\n".printf (R));
        b.append ("             min-height: %dpx; padding: 0 %dpx; color: %s; }\n".printf (z["control"], S, C["fg"]));
        b.append ("button.nav:hover { background: %s; color: %s; }\n".printf (C["hover"], C["bright"]));
        b.append ("button.nav.active { background: %s; color: %s; font-weight: 700; }\n".printf (C["accent"], C["crust"]));
        b.append ("button.nav.active:hover { background: %s; color: %s; }\n".printf (C["accent_hi"], C["crust"]));
        b.append ("button.nav.active:focus-visible { outline-color: %s; }\n".printf (C["crust"]));   // accent wouldn't show on it
        b.append ("button.nav .nicon { font-family: \"Symbols Nerd Font\"; font-size: %dpx; min-width: %dpx; color: %s; }\n".printf (
            ty["large"], z["icon"], C["teal"]));
        b.append ("button.nav.active .nicon { color: %s; }\n".printf (C["crust"]));
        b.append (".status { color: %s; font-size: %dpx; margin: 0 %dpx; }\n".printf (C["muted"], ty["small"], S));
        b.append (".status.bad { color: %s; }\n".printf (C["red"]));
        b.append (".page { padding: %dpx; }\n".printf (XL));
        b.append (".subnav { padding: %dpx %dpx 0 %dpx; }\n".printf (XL, XL, XL));
        b.append (".ptitle { color: %s; font-size: %dpx; font-weight: 700; }\n".printf (C["bright"], ty["title"]));
        b.append (".psub { color: %s; font-size: %dpx; margin-bottom: %dpx; }\n".printf (C["muted"], ty["small"], S));
        b.append (".group { background: %s; border: 1px solid %s; border-radius: %dpx; }\n".printf (
            Kit.glass ("header", 0.5), C["border"], R));
        b.append (".row { padding: %dpx %dpx; min-height: %dpx; }\n".printf (S, M, z["row"]));
        b.append (".row + .row { border-top: 1px solid %s; }\n".printf (C["border"]));
        b.append (".row .rtitle { color: %s; }\n".printf (C["fg"]));
        b.append (".row .rsub { color: %s; font-size: %dpx; }\n".printf (C["muted"], ty["small"]));
        b.append (".gcap { margin: %dpx 0 %dpx %dpx; }\n".printf (L, XS, XXS));
        b.append (".rval { color: %s; font-weight: 700; min-width: 3.5em; }\n".printf (C["bright"]));
        b.append (".found { font-size: %dpx; color: %s; }\n".printf (ty["small"], C["green"]));
        b.append (".found.bad { color: %s; }\n".printf (C["red"]));
        b.append (".found.yellow { color: %s; }\n".printf (C["yellow"]));
        b.append (".found.muted { color: %s; }\n".printf (C["muted"]));
        b.append ("dropdown > button { background: %s; border: 1px solid %s; box-shadow: none;\n".printf (C["header"], C["border"]));
        b.append ("                    border-radius: %dpx; color: %s; min-height: %dpx; padding: 0 %dpx; }\n".printf (
            R, C["fg"], z["control"], M));
        b.append ("dropdown > button:hover { background: %s; border-color: %s; color: %s; }\n".printf (
            C["hover"], C["border_hi"], C["bright"]));
        b.append ("/* a dropdown's list is a surface (DESIGN.md → Shape, lines and glass), its rows\n");
        b.append ("   list rows: keyboard selection as in States, hover stays hover */\n");
        b.append ("popover contents { background: %s; backdrop-filter: blur(%dpx); border: 1px solid %s; border-radius: %dpx;\n".printf (
            Kit.glass ("base"), Theme.GLASS_BLUR, C["border_hi"], R));
        b.append ("                   box-shadow: none; padding: %dpx; color: %s; }\n".printf (XS, C["fg"]));
        b.append ("popover listview { background: none; margin: 0; }\n");
        b.append ("popover listview row { border-radius: %dpx; }\n".printf (R));
        b.append ("popover listview row:selected { background: %s; box-shadow: inset 2px 0 0 0 %s;\n".printf (
            C["selection"], C["accent"]));
        b.append ("                                color: %s; }\n".printf (C["bright"]));
        b.append ("popover listview row:hover { background: %s; box-shadow: none; color: %s; }\n".printf (C["hover"], C["bright"]));
        b.append ("/* what kit.css's fade doesn't name (DESIGN.md → Motion) */\n");
        b.append ("popover listview row, expander-widget.more > box > title, expander-widget.more .rtitle {\n");
        b.append ("  transition-property: background-color, color, box-shadow;\n");
        b.append ("  transition-duration: %ss; transition-timing-function: ease; }\n".printf (Kit.num (Theme.MOTION)));
        b.append (".confirm { background: %s; border: 1px solid %s; border-radius: %dpx;\n".printf (
            Kit.glass ("header", 0.5), C["yellow"], R));
        b.append ("           padding: %dpx %dpx; margin-top: %dpx; }\n".printf (S, M, S));
        b.append (".confirm .ctext { color: %s; }\n".printf (C["yellow"]));
        b.append (".row .ricon { font-family: \"Symbols Nerd Font\"; font-size: %dpx; min-width: %dpx; color: %s; }\n".printf (
            ty["large"], z["icon"], C["muted"]));
        b.append (".row .ractive { color: %s; font-weight: 700; }\n".printf (C["bright"]));
        b.append (".row .rvalue { color: %s; }\n".printf (C["bright"]));
        b.append (".row .ctl { padding: 0; }\n");
        b.append (".hero-row .rtitle { font-size: %dpx; font-weight: 700; color: %s; }\n".printf (ty["large"], C["bright"]));
        b.append (".search { margin: 0 0 %dpx 0; }\n".printf (S));
        b.append (".empty { color: %s; padding: %dpx %dpx; }\n".printf (C["muted"], S, M));
        b.append ("expander-widget.more { border-top: 1px solid %s; }\n".printf (C["border"]));
        b.append ("expander-widget.more > box > title { padding: 0; }   /* the row inside brings its own */\n");
        b.append ("expander-widget.more > box > title > expander { -gtk-icon-source: none; -gtk-icon-size: 0; min-width: 0; min-height: 0;\n");
        b.append ("                                              margin: 0; padding: 0; }   /* the row has its own chevron */\n");
        b.append ("expander-widget.more > box > title:hover { background: %s; }\n".printf (C["hover"]));
        b.append ("expander-widget.more > box > title:hover .rtitle { color: %s; }\n".printf (C["bright"]));
        b.append ("expander-widget.more > box > box > .row { border-top: 1px solid %s; }\n".printf (C["border"]));
        b.append (".page .note { margin: %dpx %dpx 0 %dpx; }\n".printf (S, XXS, XXS));
        b.append (".linked button.pill { border-radius: 0; margin-left: -1px; }\n");
        b.append (".linked button.pill:first-child { border-radius: %dpx 0 0 %dpx; margin-left: 0; }\n".printf (R, R));
        b.append (".linked button.pill:last-child { border-radius: 0 %dpx %dpx 0; }\n".printf (R, R));
        b.append (".page .hint { margin: %dpx %dpx 0 %dpx; }\n".printf (XS, XXS, XXS));
        b.append (".about-head { margin: %dpx 0 %dpx 0; }\n".printf (S, XS));
        b.append (".row .link { color: %s; }   /* a link: teal, as the Theme maker names it */\n".printf (C["teal"]));
        b.append (".swatch-hex { font-family: \"%s\"; min-width: 6em; }\n".printf (Theme.FONT_MONO));
        b.append (".preview { border: 1px solid %s; border-radius: %dpx; }\n".printf (C["border"], R));
        b.append ("/* a colour button (Theme maker) is a control (DESIGN.md → Shape, lines and glass): 1px edge, the radius,\n");
        b.append ("   control high, the swatch filling it (its corners the radius inside the 1px edge) */\n");
        b.append ("colorbutton > button.color { background: %s; border: 1px solid %s; border-radius: %dpx;\n".printf (
            C["header"], C["border"], R));
        b.append ("                             box-shadow: none; padding: 0; min-width: %dpx; min-height: %dpx; }\n".printf (
            z["control"], z["control"]));
        b.append ("colorbutton > button.color:hover { border-color: %s; }\n".printf (C["border_hi"]));
        b.append ("colorbutton > button.color > colorswatch, colorbutton > button.color > colorswatch > overlay {\n");
        b.append ("  border: none; box-shadow: none; border-radius: %dpx; }\n".printf (int.max (R - 1, 0)));
        b.append ("button.pill.danger { background: %s; border-color: %s; color: %s; font-weight: 700; }\n".printf (
            C["red_dark"], C["red_dark"], C["crust"]));
        return b.str;
    }

    // ── layout ──

    public Gtk.Box page (string title, string sub, Gtk.Widget?[] children) {
        var s = Panel.label (sub, {"psub"});
        s.wrap = true;
        Gtk.Widget?[] all = {Panel.label (title, {"ptitle"}), s};
        foreach (var c in children)
            all += c;
        return Panel.vbox (all, Kit.XXS ());
    }

    public Gtk.Box group (string? title, Gtk.Widget?[] rows) {
        var g = Panel.vbox (rows);
        g.add_css_class ("group");
        return Panel.vbox ({title != null && title != "" ? Panel.label (Common.upper (title), {"caption", "gcap"}) : null, g});
    }

    /* One line of a group: [icon] title / sub ........ widgets (null ones skipped).
     * hero: the big first row of a group (a card, a connection, the battery …).
     * A subtitle fits on one line (DESIGN.md → Words). Ours are written to; cut: it's
     * someone else's text (an app's description), kept to one line and cut with …
     * icon_widget: a widget in the icon's place (a chevron). */
    public Gtk.Box row (string title, string? sub = null, Gtk.Widget?[] widgets = {}, string? icon = null,
                        string? icon_color = null, bool active = false, bool hero = false, bool cut = false,
                        Gtk.Widget? icon_widget = null) {
        var t = Panel.label (title, {"rtitle"});
        t.ellipsize = Pango.EllipsizeMode.END;
        if (active)
            t.add_css_class ("ractive");
        Gtk.Label? s = null;
        if (sub != null && sub != "") {
            s = Panel.label (sub, {"rsub"});
            if (cut)
                s.ellipsize = Pango.EllipsizeMode.END;
            else
                s.wrap = true;
        }
        var text = Panel.vbox ({t, s});
        text.hexpand = true;
        text.valign = Gtk.Align.CENTER;
        Gtk.Widget? leading = null;
        if (icon_widget != null)
            leading = icon_widget;
        else if (icon != null && icon != "")
            leading = icon_color != null && icon_color != "" ? Panel.colored (icon, icon_color, {"ricon"}, 0.5f)
                                                             : Panel.label (icon, {"ricon"}, 0.5f);
        // s between the glyph and the text, as in the drawers' items; m before the controls
        Gtk.Widget?[] all = {leading != null ? Panel.hbox ({leading, text}, Kit.S ()) : text};
        foreach (var w in widgets) {
            if (w == null)
                continue;
            w.valign = Gtk.Align.CENTER;
            all += w;
        }
        var r = Panel.hbox (all, Kit.M ());
        r.add_css_class ("row");
        if (hero)
            r.add_css_class ("hero-row");
        return r;
    }

    /* A row saying which package a feature needs (Settings installs nothing). */
    public Gtk.Box needs (string title, string pkg, string before = "") {
        Theme.load ();
        return row (title, "%sNeeds the %s package.".printf (before, pkg), {}, INFO,
                    Theme.COLORS["teal"]);   // a fact: nothing is wrong
    }

    /* Right-hand read-only value of a row; mono for a number that keeps changing. */
    public Gtk.Label value (string text, string? color = null, bool mono = false) {
        string[] classes = mono ? new string[] {"rvalue", "mono"} : new string[] {"rvalue"};
        var lab = Panel.colored (text, color, classes, 1);
        lab.selectable = true;
        return lab;
    }

    /* What an Undo does: puts back what was just changed or deleted, and returns the
     * line to show after it, or null for nothing more (a row that came back says it
     * itself). An error it throws is shown instead, and the Undo stays, to try again; with
     * IOError.NOT_FOUND it goes, as nothing is left to put back. */
    public delegate string? UndoFunc () throws GLib.Error;

    GenericArray<Line>? undoable_lines = null;   // status lines offering Undo, the latest last (Ctrl+Z: undo ())

    GenericArray<Line> undoable () {
        if (undoable_lines == null)
            undoable_lines = new GenericArray<Line> ();
        return undoable_lines;
    }

    /* The status line (message ()): how something went, hidden while it says nothing. */
    public class Line : Gtk.Box {
        public Gtk.Label lab;
        public Gtk.Button back;
        UndoFunc? undo_fn = null;

        public Line (float xalign = 0) {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: Kit.S ());
            lab = Panel.label ("", {"found"}, xalign);
            lab.wrap = true;
            // as wide as its text, wrapped only where the room ends: GTK otherwise sizes a
            // wrapping label for two lines in a row's text column (Default apps, Bar)
            lab.natural_wrap_mode = Gtk.NaturalWrapMode.NONE;
            append (lab);
            visible = false;
            back = Panel.button ("Undo", () => undo (), {"flat", "text-small"}, "Ctrl + Z");
            append (back);
        }

        /* The Undo, when the line offers one (the button, Ctrl+Z): false when it doesn't. */
        public bool undo () {
            if (undo_fn == null)
                return false;
            UndoFunc fn = (owned) undo_fn;
            say ("");   // taken away first, so it can't run twice
            try {
                var text = fn ();
                if (text != null)
                    say (text);
            } catch (GLib.Error e) {
                var why = e.message.has_prefix ("Not saved: ") ? e.message.substring (11) : e.message;   // said once
                say ("Couldn't undo: %s".printf (why.has_suffix (".") ? why : why + ". Fix that, then try again."), true,
                     (e is IOError.NOT_FOUND) ? null : (owned) fn);
            }
            return true;
        }

        /* Change it: green (done), red when bad, or the tone: "muted" for progress and
         * instructions ("Looking up Lisbon…", "Press the new key"), "yellow" for a
         * warning. With undo, it's the Undo piece (DESIGN.md → The kit): an Undo button
         * follows the text, and Ctrl+Z does the same while the line is on screen. The
         * next say () takes it away, so it stays until the next change. */
        public void say (string text, bool bad = false, owned UndoFunc? undo = null, string? tone = null) {
            lab.set_label (text);
            string[] classes = {"bad", "yellow", "muted"};
            bool[] on = {bad, tone == "yellow", tone == "muted"};
            for (var i = 0; i < classes.length; i++) {
                if (on[i])
                    lab.add_css_class (classes[i]);
                else
                    lab.remove_css_class (classes[i]);
            }
            visible = text != "";
            var offers = undo != null;
            undo_fn = (owned) undo;
            back.visible = offers;
            var lines = undoable ();
            var kept = new GenericArray<Line> ();   // pages rebuilt since drop out
            foreach (var ln in lines)
                if (ln != this && ln.get_root () != null)
                    kept.add (ln);
            undoable_lines = kept;
            if (offers)
                kept.add (this);
        }
    }

    /* The status line: how something went, hidden while it says nothing (see Line). A
     * deleted row's line takes its place: see in_place (). */
    public Line message (float xalign = 0) {
        return new Line (xalign);
    }

    /* Ctrl+Z: the Undo of the latest status line on screen that offers one, inside
     * `within` when given (the page being shown: while pages cross-fade, the one going
     * away is still on screen). False when there's none (the key goes on as usual). */
    public bool undo (Gtk.Widget? within = null) {
        var lines = undoable ();
        for (var i = (int) lines.length - 1; i >= 0; i--) {
            var line = lines[i];
            if (line.get_mapped () && (within == null || line.is_ancestor (within)))
                return line.undo ();
        }
        return false;
    }

    /* A status line as a row of its group, for the place of a row that went away: a
     * deleted entry turns into its Undo. The text fills the row, so Undo sits on the
     * right, where the row's own buttons were. Shown only while the line says something. */
    public Gtk.Box in_place (Line line) {
        line.get_first_child ().hexpand = true;
        var r = Panel.hbox ({line});
        r.add_css_class ("row");
        r.visible = line.visible;
        line.notify["visible"].connect (() => r.visible = line.visible);
        return r;
    }

    /* A widget out of the box it's in, to go into a view drawn again (a status line
     * that outlives the redraws of a live view). */
    public Gtk.Widget reuse (Gtk.Widget widget) {
        var parent = widget.get_parent ();
        if (parent is Gtk.Box)
            ((Gtk.Box) parent).remove (widget);
        else if (parent != null)
            widget.unparent ();
        return widget;
    }

    /* The empty state of a list or group: muted, centred (DESIGN.md → The kit). */
    public Gtk.Label empty (string text) {
        var l = Panel.label (text, {"empty"}, 0.5f);
        l.wrap = true;
        l.justify = Gtk.Justification.CENTER;
        return l;
    }

    /* The note under a live view when its last command failed (d["error"]). */
    public Gtk.Label? errors (Json.Object d) {
        var e = Core.text (d, "error");
        if (e == "")
            return null;
        return Drawers.wrapped (Panel.label (e, {"note", "bad"}));
    }

    /* Remove every child of a box (before drawing it again). */
    public void clear (Gtk.Box box) {
        Gtk.Widget? c;
        while ((c = box.get_first_child ()) != null)
            box.remove (c);
    }

    GenericSet<string>? opened = null;   // the disclosures that are open, by their id

    /* A row that opens to show more rows under it, laid out like the rows around it. With an
     * id it stays open when its page is drawn again (a live view, a new look). */
    public Gtk.Expander disclosure (string title, string? sub, Gtk.Widget?[] rows, string? id = null) {
        var chevron = Panel.label ("\xf3\xb0\x85\x82", {"ricon"}, 0.5f);   // U+F0142
        var head = row (title, sub, {}, null, null, false, false, false, chevron);
        var more = new Gtk.Expander (null);
        more.label_widget = head;
        more.child = Panel.vbox (rows);
        more.add_css_class ("more");
        more.notify["expanded"].connect (() => {
            chevron.set_label (more.expanded ? "\xf3\xb0\x85\x80" : "\xf3\xb0\x85\x82");   // U+F0140
            if (id != null && more.expanded)
                opened.add (id);
            else if (id != null)
                opened.remove (id);
        });
        if (opened == null)
            opened = new GenericSet<string> (str_hash, str_equal);
        more.expanded = id != null && opened.contains (id);
        return more;
    }

    // ── controls ──

    /* The one main action of a view (DESIGN.md → The kit → Main action): a pill in
     * accent. A pill with on = true is the chosen state, for choices only. */
    public Gtk.Button main_action (string text, owned Kit.Callback cb, string? tooltip = null, bool sensitive = true) {
        return Panel.button (text, (owned) cb, {"pill", "primary"}, tooltip, sensitive);
    }

    /* A pill that needs a second click within 3 s. cmd: an argv to run, or (cmd null)
     * action: a function to call. */
    public Gtk.Button confirm_button (string text, string[]? cmd, owned Kit.Callback? action = null) {
        var armed = false;
        uint timer = 0;
        Gtk.Button? b = null;
        SourceFunc disarm = () => {
            armed = false;
            timer = 0;
            b.set_label (text);
            b.remove_css_class ("danger");
            return GLib.Source.REMOVE;
        };
        string[]? argv = cmd;
        b = Panel.pill (text, () => {
            if (timer != 0)
                GLib.Source.remove (timer);
            if (!armed) {
                armed = true;
                b.set_label ("%s? Click again".printf (text));
                b.add_css_class ("danger");
                timer = Timeout.add (3000, () => disarm ());
                return;
            }
            disarm ();
            if (argv == null)
                action ();
            else
                Panel.sh (argv);
        });
        return b;
    }

    public Gtk.LinkButton link_button (string text, string url) {
        var b = new Gtk.LinkButton.with_label (url, text);
        b.add_css_class ("link");
        b.activate_link.connect (() => {
            Panel.sh ({"xdg-open", url});
            return true;   // handled: GTK doesn't open it too
        });
        return b;
    }

    public delegate void Pick (string option);

    /* What a dropdown of a set width shows of the pick: cut where the button ends, or a
     * long name would squeeze the row's own text away. */
    Gtk.ListItemFactory cut_to_fit () {
        var f = new Gtk.SignalListItemFactory ();
        f.setup.connect ((o) => {
            var l = new Gtk.Label (null);
            l.xalign = 0;
            l.ellipsize = Pango.EllipsizeMode.END;
            l.max_width_chars = 1;   // asks for no more than the button has
            l.hexpand = true;
            ((Gtk.ListItem) o).child = l;
        });
        f.bind.connect ((o) => {
            var item = (Gtk.ListItem) o;
            ((Gtk.Label) item.child).label = ((Gtk.StringObject) item.item).string;
        });
        return f;
    }

    /* names: what to show for each option (default: the options themselves). em: its
     * width in em, since it holds text (DESIGN.md → Space and size), with a longer name cut
     * on the button and whole in the list; else its own. */
    public Gtk.DropDown dropdown (string[] options, string current, owned Pick on_pick, string[]? names = null,
                                  bool search = false, double em = 0) {
        string[] opts = options;
        // appended one by one: gtk_string_list_new () reads to a NULL, which an array
        // made from a slice or a GenericArray doesn't end with
        var model = new Gtk.StringList (null);
        foreach (var s in names ?? options)
            model.append (s);
        var dd = new Gtk.DropDown (model, null);
        if (search) {
            dd.expression = new Gtk.PropertyExpression (typeof (Gtk.StringObject), null, "string");
            dd.enable_search = true;
        }
        if (em > 0) {
            dd.set_size_request ((int) Math.rint (em * Theme.TYPE["body"]), -1);
            dd.list_factory = dd.factory;   // GTK's own
            dd.factory = cut_to_fit ();
        }
        for (var i = 0; i < opts.length; i++) {
            if (opts[i] == current) {
                dd.selected = i;
                break;
            }
        }
        dd.notify["selected"].connect (() => {
            var n = dd.selected;
            if (n < opts.length)
                on_pick (opts[n]);
        });
        return dd;
    }

    /* [mute] ====slider==== [50%] sized for a row. */
    public Kit.Control volume_slider (int v, bool muted, owned Panel.Changed set_cb, owned Kit.Callback mute_cb,
                                      string icon, string muted_icon) {
        Theme.load ();
        var r = Panel.slider_row (muted ? muted_icon : icon, v, (owned) set_cb, 0, 100, 1,
                                  muted ? new string[] {"dim"} : new string[] {}, null,
                                  muted ? "Muted" : null, (owned) mute_cb, muted ? "Unmute" : "Mute",
                                  muted ? Theme.COLORS["muted"] : Theme.COLORS["teal"]);
        r.scale.hexpand = false;   // same slider width on every row
        r.scale.set_size_request (WIDE (), -1);
        return r;
    }

    public delegate string Fmt (double value);
    public delegate void Number (double value);

    /* Slider with a readout for a fractional value: it moves in whole steps of value ×
     * scale (opacity 0.85 → 85 at scale 100); fmt (value) is the readout. */
    public Gtk.Box value_slider (double value, double lo, double hi, double step, double scale, owned Fmt fmt,
                                 owned Number on_change) {
        var readout = Panel.label (fmt (value), {"rval", "mono"}, 1);
        var s = Panel.slider (Math.rint (value * scale), (v) => {
            var x = Math.rint (v / scale * 100) / 100;
            readout.set_label (fmt (x));
            on_change (x);
        }, Math.rint (lo * scale), Math.rint (hi * scale), Math.rint (step * scale));
        s.hexpand = false;   // same slider width on every row, lined up at the right
        s.set_size_request (WIDE (), -1);
        return Panel.hbox ({s, readout}, Kit.S ());
    }

    // controls that save to rice.toml [section] key

    /* value: as rice.toml has it (a number, or a number in a text: "6"); anything else
     * starts at the lowest. */
    public Gtk.SpinButton spin (string section, string key, Json.Node? value, double lo, double hi, double step = 1) {
        double? v = Common.number (value);
        if (v == null && value != null && value.get_value_type () == typeof (string)) {
            double parsed;
            if (double.try_parse (value.get_string ().strip (), out parsed))   // hand-edited rice.toml: "6" works
                v = parsed;
        }
        double now = v ?? lo;   // junk starts at the lowest
        // one typed by hand past the ends is in use all the same: shown as it is
        var s = new Gtk.SpinButton.with_range (double.min (lo, now), double.max (hi, now), step);
        s.set_value (now);
        s.value_changed.connect (() => Core.save (section, key, Core.int_value ((int64) s.get_value ())));
        return s;
    }

    public Gtk.Switch toggle (string section, string key, bool value) {
        return Panel.@switch (value, (on) => Core.save (section, key, Core.bool_value (on)));
    }

    /* Dropdown of (value, label) pairs. */
    public Gtk.DropDown choice (string section, string key, string[,] options, string current) {
        string[] vals = {}, names = {};
        for (var i = 0; i < options.length[0]; i++) {
            vals += options[i, 0];
            names += options[i, 1];
        }
        if (!(current in vals)) {   // typed by hand: it's in use, so it's here too
            vals += current;
            names += current != "" ? current : "None";
        }
        return dropdown (vals, current, (v) => Core.save (section, key, Core.str_value (v)), names);
    }

    /* value_slider that saves. */
    public Gtk.Box number_slider (string section, string key, double value, double lo, double hi, double step,
                                  double scale, owned Fmt fmt) {
        return value_slider (value, lo, hi, step, scale, (owned) fmt,
                             (v) => Core.save (section, key, Core.float_value (v)));
    }

    /* Slider for 0..1 values with a percentage readout. */
    public Gtk.Box fraction (string section, string key, double value, double lo, double hi) {
        return number_slider (section, key, value, lo, hi, 0.05, 100,
                              (v) => "%d%%".printf ((int) Math.rint (v * 100)));
    }

    // ── live views ──

    /* A live view as part of a page: a drawer's (get/build from a *panel) or the
     * page's own. Its callbacks reach it through Panel.live while the page is shown. */
    public Panel.Live embedded (owned Panel.GetFunc get, owned Panel.BuildFunc build, int interval = 2000) {
        return new Panel.Live ((owned) get, (owned) build, interval, false);   // no freeze while nmcli & co. answer
    }

    /* A drawer's view inside Settings: its sliders 20 em and at the right, lined up with
     * Settings' own slider rows (the drawer itself keeps its full-width ones). */
    public Gtk.Widget fit_sliders (Gtk.Widget view) {
        if (view is Gtk.Scale) {
            view.set_size_request (WIDE (), -1);
            view.halign = Gtk.Align.END;   // its place still takes the room; the slider keeps its 20 em
        }
        for (var child = view.get_first_child (); child != null; child = child.get_next_sibling ())
            fit_sliders (child);
        return view;
    }

    /* A drawer's view drawn as one row of a group. Its header names it, so no caption
     * goes above it. */
    public Gtk.Widget framed (Gtk.Widget widget) {
        widget.add_css_class ("group");
        widget.add_css_class ("row");
        return fit_sliders (widget);
    }

    /* A page that is one live view: a build () of a page module, or (frame = true) a
     * bar drawer's own view drawn as a row (Night light). */
    public Window.Build live_page (string title, string sub, owned Panel.GetFunc get, owned Panel.BuildFunc build,
                                   int interval = 2000, bool frame = false) {
        return (win) => {
            if (frame)   // each new view of the drawer gets Settings' sliders
                return page (title, sub, {framed (embedded (() => get (), (d) => fit_sliders (build (d)), interval))});
            return page (title, sub, {embedded (() => get (), (d) => build (d), interval)});
        };
    }
}
