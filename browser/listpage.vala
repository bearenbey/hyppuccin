/* The filter lists, a page of Browser's settings window: a group is a row that opens, with a
 * switch for each of its lists. The last group is your own filters. */
namespace Browser {
    string FOLDED () { return Kit.glyph (0xF0142); }   // chevron-right, as in Settings
    string UNFOLDED () { return Kit.glyph (0xF0140); }     // chevron-down

    /* A group is Settings' Disclosure. */
    string list_css () {
        return "expander-widget.more + expander-widget.more { border-top: 1px solid %s; }\n".printf (Theme.COLORS["border"])
             + "expander-widget.more > box > title { padding: 0; }\n"
             + "expander-widget.more > box > title > expander { -gtk-icon-source: none; -gtk-icon-size: 0; min-width: 0; min-height: 0;"
             + " margin: 0; padding: 0; }\n"
             + "expander-widget.more > box > title:hover { background: %s; }\n".printf (Theme.COLORS["hover"])
             + ".more .chevron { font-family: \"Symbols Nerd Font\"; font-size: %dpx; color: %s; }\n".printf (
                   Theme.TYPE["large"], Theme.COLORS["muted"]);
    }

    public class ListPage : Gtk.Box {
        public Gtk.Label said;
        public Gtk.Entry typed;          // a filter of your own
        public Gtk.Button again;
        public Gtk.Box mine;             // your filters' rows
        public HashTable<string, Gtk.Switch> switches = new HashTable<string, Gtk.Switch> (str_hash, str_equal);
        HashTable<string, Gtk.Label> subs = new HashTable<string, Gtk.Label> (str_hash, str_equal);
        HashTable<string, Gtk.Label> totals = new HashTable<string, Gtk.Label> (str_hash, str_equal);
        Blocker.Shield shield;
        Lists.Choice choice;
        Kit.Callback go_back;
        string? gone = null;   // just removed: its row is an Undo
        int gone_at = 0;
        bool asked = false;    // something was changed here, so how it went is said here

        public ListPage (Blocker.Shield shield, owned Kit.Callback go_back) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: Kit.S ());
            this.shield = shield;
            this.go_back = (owned) go_back;
            choice = shield.choice;
            var back = button (BACK (), {"flat", "icon", "text-title"}, () => this.go_back ());
            back.tooltip_text = "Back: Esc";
            var title = Kit.label ("Filter lists", {"bright"});
            title.hexpand = true;
            again = button ("Download again", {"flat", "text-small"}, () => {
                ask (true);
            });
            append (Kit.hbox ({back, title, again}, Kit.XS ()));

            var groups = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            for (var i = 0; i < Lists.GROUPS.length; i++) {
                var rows = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
                foreach (var l in in_group (Lists.GROUPS[i]))
                    rows.append (row (l));
                if (rows.get_first_child () != null)
                    groups.append (group (Lists.GROUPS[i], Lists.NAMES[i], rows));
            }
            mine = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            typed = new Gtk.Entry ();
            typed.placeholder_text = "example.org##.banner";
            typed.margin_start = typed.margin_end = Kit.S ();
            typed.margin_bottom = Kit.S ();
            typed.activate.connect (add_typed);
            var own = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            own.append (mine);
            own.append (typed);
            groups.append (group (Lists.MINE, "My filters", own));
            groups.valign = Gtk.Align.START;

            var scroll = new Gtk.ScrolledWindow ();
            scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scroll.vexpand = true;
            scroll.child = groups;
            append (scroll);
            said = Kit.label ("", {"hint"});
            said.wrap = true;
            append (said);
            margin_top = margin_bottom = margin_start = margin_end = Kit.L ();
            fill ();
            ulong id = 0;
            map.connect (() => {
                if (id == 0)
                    id = shield.progress.connect (on_progress);
                on_progress ();
            });
            unmap.connect (() => {
                if (id != 0)
                    shield.disconnect (id);
                id = 0;
            });
        }

        /* A group's lists: as uBlock Origin has them, and the regions by name. */
        Lists.List[] in_group (string name) {
            var some = new GenericArray<Lists.List> ();
            foreach (var l in choice.all.data)
                if (l.group == name)
                    some.add (l);
            if (name == "regions")
                some.sort ((a, b) => a.title.collate (b.title));
            return some.data;
        }

        Gtk.Widget group (string id, string name, Gtk.Widget rows) {
            var title = Kit.label (name, {"title"});
            title.hexpand = true;
            totals[id] = Kit.label ("", {"right"});
            var chevron = Kit.label (FOLDED (), {"chevron"});
            var head = Kit.hbox ({title, totals[id], chevron}, Kit.S ());
            head.add_css_class ("item");
            head.hexpand = true;
            var more = new Gtk.Expander (null);
            more.label_widget = head;
            more.child = rows;
            more.add_css_class ("more");
            more.notify["expanded"].connect (() => {
                chevron.label = more.expanded ? UNFOLDED () : FOLDED ();
            });
            return more;
        }

        Gtk.Widget row (Lists.List l) {
            var title = Kit.label (l.title, {"title"});
            title.ellipsize = Pango.EllipsizeMode.END;
            var sub = Kit.label ("", {"sub"});
            sub.ellipsize = Pango.EllipsizeMode.END;
            subs[l.id] = sub;
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            text.append (title);
            text.append (sub);
            text.hexpand = true;
            text.valign = Gtk.Align.CENTER;
            var sw = Panel.@switch (choice.on (l), (on) => {
                choice.turn (l, on);
                ask ();
            });
            sw.update_property (Gtk.AccessibleProperty.LABEL, l.title, -1);
            switches[l.id] = sw;
            var line = Kit.hbox ({text, sw}, Kit.S ());
            line.add_css_class ("item");
            return line;
        }

        void ask (bool once_more = false) {
            asked = true;
            shield.read.begin (once_more);
            fill ();
        }

        void on_progress () {
            fill ();
            if (shield.working) {
                say ("Reading the lists. The ones from before work until it's done.");
                return;
            }
            var missing = choice.failed ().length;
            if (shield.failed)
                say ("The lists couldn't be read, so the ones from before are still in use.", true);
            else if (missing > 0)
                say ((missing == 1 ? "A list" : @"$missing lists") + " couldn't be downloaded. Try again in a minute.", true);
            else
                say (asked ? "Done. The next page you open follows them." : "A list that isn't here yet is downloaded when you turn it on.");
        }

        void say (string text, bool bad = false) {
            said.label = text;
            said.css_classes = bad ? new string[] {"note", "bad"} : new string[] {"hint"};
        }

        /* What each row says, as things are now. */
        public void fill () {
            var elsewhere = false;
            foreach (var name in Lists.GROUPS) {
                var on = 0;
                foreach (var l in in_group (name)) {
                    if (choice.on (l)) {
                        on++;
                        elsewhere = elsewhere || l.here == null;
                    }
                    subs[l.id].label = about (l);
                    subs[l.id].visible = subs[l.id].label != "";
                }
                if (name in totals)
                    totals[name].label = on > 0 ? @"$on on" : "";
            }
            again.visible = elsewhere;
            again.sensitive = !shield.working;
            totals[Lists.MINE].label = choice.own.length > 0 ? "%d".printf (choice.own.length) : "";
            fill_mine ();
        }

        string about (Lists.List l) {
            int all, left_out;
            if (!choice.on (l))
                return l.about;
            if (shield.counts (l.id, out all, out left_out))
                return "%'d filters".printf (all) + (left_out > 0 ? ", %'d of them can't work here".printf (left_out) : "");
            return shield.working ? "Being read" : !choice.there (l) ? "Not downloaded" : l.about;
        }

        // ── My filters ──

        void fill_mine () {
            Gtk.Widget? w;
            while ((w = mine.get_first_child ()) != null)
                mine.remove (w);
            for (var i = 0; i <= choice.own.length; i++) {
                if (gone != null && i == gone_at)
                    mine.append (undo_row ());
                if (i < choice.own.length)
                    mine.append (own_row (choice.own[i], i));
            }
        }

        Gtk.Widget own_row (string line, int at) {
            var text = Kit.label (line, {"title", "mono"});
            text.ellipsize = Pango.EllipsizeMode.END;
            text.hexpand = true;
            var bin = button (REMOVE (), {"flat", "icon"}, () => {
                gone = line;
                gone_at = at;
                choice.remove_own (line);
                ask ();
            });
            bin.tooltip_text = "Remove";
            var row = Kit.hbox ({text, bin}, Kit.XS ());
            row.add_css_class ("item");
            return row;
        }

        Gtk.Widget undo_row () {
            var text = Kit.label ("Removed " + gone, {"muted", "text-small"});
            text.ellipsize = Pango.EllipsizeMode.END;
            text.hexpand = true;
            var row = Kit.hbox ({text, button ("Undo", {"flat", "text-small"}, undo)}, Kit.XS ());
            row.add_css_class ("item");
            return row;
        }

        public void undo () {
            var line = gone;
            gone = null;
            choice.add_own (line, gone_at);
            ask ();
        }

        void add_typed () {
            var why = choice.add_own (typed.text);
            if (why != null) {
                say (why, true);
                return;
            }
            gone = null;
            typed.text = "";
            ask ();
        }

        /* Esc goes back to the settings; Ctrl + Z undoes, unless it's the field's to do. */
        public bool on_key (uint kv, Gdk.ModifierType state) {
            if (kv == Gdk.Key.Escape) {
                go_back ();
                return true;
            }
            var focus = get_root () != null ? get_root ().get_focus () : null;
            if (kv != Gdk.Key.z || (state & Gdk.ModifierType.CONTROL_MASK) == 0 || gone == null || focus is Gtk.Text)
                return false;
            undo ();
            return true;
        }
    }
}
