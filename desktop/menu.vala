/* A menu finds something and takes you there (DESIGN.md → One job per surface).
 *
 * It opens in the middle of the screen in use, on a surface with a menu's edge: a
 * search field that says how many match, a line of its own (the power menu's uptime),
 * then rows or tiles. Keys do what they do everywhere: type to search, the arrows
 * move, Enter picks, Esc closes. A click picks, and a click outside closes it. Moving
 * the pointer over a row selects it.
 *
 * What a menu lists, and what a pick does, is its Source (menus.vala). The desktop
 * builds each menu once and shows it again when asked, so it opens at once. Rows and
 * tiles are list views: only what's on screen is built, so 5,000 emoji stay quick.
 * With RICE_TEST_WINDOWS=1 a menu and its Outside are ordinary rice-test windows. */
namespace Menu {
    /* A wallpaper preview, read once: its file's mtime and its texture. */
    internal class Cached : Object {
        public int64 mtime;
        public Gdk.Texture texture;
    }

    HashTable<string, Cached>? pictures = null;

    /* path → (mtime, texture): a wallpaper preview is read once */
    internal HashTable<string, Cached> PICTURES () {
        if (pictures == null)
            pictures = new HashTable<string, Cached> (str_hash, str_equal);
        return pictures;
    }

    /* One thing a menu lists. It's also the list's object: made once (5,000 emoji at
     * every key add up), with the letters the search found in it (marks). */
    public class Item : Object {
        public string title;
        public string right;        // muted, on the right of a row (a window's workspace)
        public Icon? gicon;         // an app's icon
        public string glyph;        // a big glyph (the power menu's tiles), or an emoji before a row's title
        public string picture;      // a picture's path (a wallpaper's preview)
        public string words;        // more to search by (an app's keywords), never shown
        public bool active;         // in use (DESIGN.md → States): a bright bold title
        public string? data;        // what the source needs to act on it
        public AppInfo? app = null; // the app drawer's: the app
        public string low;          // the title in lower case, once, not at every key (5,000 emoji)
        public int[] marks = {};    // the positions the search found, in the title
        internal unichar[] low_chars;
        internal unichar[] title_chars;

        public Item (string title, string right = "", Icon? gicon = null, string glyph = "", string picture = "",
                     string words = "", bool active = false, string? data = null) {
            this.title = title;
            this.right = right;
            this.gicon = gicon;
            this.glyph = glyph;
            this.picture = picture;
            this.words = Common.lower (words);
            this.active = active;
            this.data = data;
            low = Common.lower (title);
            low_chars = chars (low);
            title_chars = chars (title);
        }
    }

    /* What a menu shows and does. The defaults are a list menu with a search field. */
    public class Source : Object {
        public string name = "menu";
        public int width = 560;              // own size: a menu's width (DESIGN.md → Exceptions); 0: its content's
        public string? search = "Search…";   // the search field's placeholder; null: no search field
        public int lines = 8;                // rows (or rows of tiles) it shows at once
        public int columns = 0;              // 0: rows; more: tiles, this many across
        public bool wide = false;            // the app drawer: xl inside (DESIGN.md → Space and size)
        public bool controls = false;        // tiles that are controls (the power menu's)
        public int icon_size = 0;            // an app icon's size in px in each row or tile; 0: none
        public int[] picture_size = {0, 0};  // a picture's (width, height): its tiles show pictures
        public int tile_width = 0;           // own size: a tile's width (the power menu's); 0: the grid shares it out
        public bool counted = true;          // the search field says how many match
        public string empty = "No matches";  // what it says when there's nothing in it at all
        public string wrong = "";            // why its list couldn't be read (Menus.show); "": it could
        public string mode = "";             // what it was asked for (Menus.show: logout opens the power menu)
        public weak View? view = null;       // the view showing it (Menus.menu)
        internal Mutex reading = Mutex ();   // held while fetch () runs: one at a time (Menus.show)

        /* The items, on the main thread (fetch () runs first, off it). */
        public virtual GenericArray<Item> items () {
            return new GenericArray<Item> ();
        }

        /* Slow reads (a command's output), off the main thread, before items (). */
        public virtual void fetch () throws Error {
        }

        public virtual string? line () {
            return null;
        }

        /* Items for what was typed, for a menu that works them out (the calculator);
         * null: filter items () by it. */
        public virtual GenericArray<Item>? query (string text) {
            return null;
        }

        /* Act on a picked item. Return true to keep the menu open: it loads again (the
         * power menu's question). */
        public virtual bool pick (Item item, View view) throws Error {
            return false;
        }

        /* The position selected when it opens. */
        public virtual int selected (GenericArray<Item> items) {
            return 0;
        }

        /* Just before it opens (the power menu: logout goes straight to its question). */
        public virtual void opened () {
        }
    }

    // ── Matching: every word typed must turn up, its letters in order ──

    internal unichar[] chars (string s) {
        unichar[] out_chars = {};
        int i = 0;
        unichar c;
        while (s.get_next_char (ref i, out c))
            out_chars += c;
        return out_chars;
    }

    /* Where w starts in t, at from or after it, or -1. */
    int index_of (unichar[] t, unichar[] w, int from) {
        for (var at = from; at + w.length <= t.length; at++) {
            var hit = true;
            for (var k = 0; k < w.length; k++) {
                if (t[at + k] != w[k]) {
                    hit = false;
                    break;
                }
            }
            if (hit)
                return at;
        }
        return -1;
    }

    int index_of_char (unichar[] t, unichar c, int from) {
        for (var i = from; i < t.length; i++)
            if (t[i] == c)
                return i;
        return -1;
    }

    /* Positions of the letters of w in t (both lower case), in order, or null. A run of
     * them that starts a word wins over scattered letters. */
    internal int[]? find (unichar[] w, unichar[] t) {
        var at = index_of (t, w, 0);
        while (at > 0 && t[at - 1].isalnum ()) {   // prefer a run that starts a word
            var nxt = index_of (t, w, at + 1);
            if (nxt < 0)
                break;
            at = nxt;
        }
        int[] pos = {};
        if (at >= 0) {
            for (var i = at; i < at + w.length; i++)
                pos += i;
            return pos;
        }
        var i = 0;
        foreach (var ch in w) {
            i = index_of_char (t, ch, i);
            if (i < 0)
                return null;
            pos += i;
            i++;
        }
        return pos;
    }

    /* Whether item matches every word of query: its score, and the positions found in
     * the title. A word's letters may lie apart in the title; in what isn't shown
     * (keywords) only as they were typed. Ties go to the shorter title, as in fzf. */
    public bool match (string query, Item item, out double score, out int[] marks) {
        score = 0;
        marks = {};
        var total = 0;
        var found = new GenericSet<int> (direct_hash, direct_equal);
        foreach (var word in Common.lower (query).split_set (" \t\n\r\f\v")) {
            if (word == "")
                continue;
            var pos = find (chars (word), item.low_chars);
            if (pos == null) {
                if (!(word in item.words))
                    return false;
                total -= 50;   // found only in what's not shown
                continue;
            }
            foreach (var p in pos)
                found.add (p);
            var gaps = pos[pos.length - 1] - pos[0] - pos.length + 1;
            var before = pos[0] - 1;
            var start = pos[0] == 0 || (before < item.title_chars.length && !item.title_chars[before].isalnum ());
            total += 100 - 20 * gaps - pos[0] + (start ? 30 : 0);
        }
        score = total - item.title_chars.length / 100.0;
        int[] sorted = {};
        foreach (var p in found.get_values ()) {   // in order (a few letters: insertion)
            sorted += p;
            for (var i = sorted.length - 1; i > 0 && sorted[i - 1] > sorted[i]; i--) {
                var t = sorted[i];
                sorted[i] = sorted[i - 1];
                sorted[i - 1] = t;
            }
        }
        marks = sorted;
        return true;
    }

    /* Pango markup of text with the matched letters bold in accent. */
    public string marked (string text, int[] marks) {
        Theme.load ();
        var out_text = new StringBuilder ();
        var i = 0;
        var at = 0;
        unichar ch;
        while (text.get_next_char (ref at, out ch)) {
            var e = Markup.escape_text (ch.to_string ());
            if (i in marks)
                out_text.append ("<span weight='bold' foreground='%s'>%s</span>".printf (Theme.COLORS["accent"], e));
            else
                out_text.append (e);
            i++;
        }
        return out_text.str;
    }

    internal Gdk.Texture? texture (string path) {
        Posix.Stat st;
        if (Posix.stat (path, out st) != 0)
            return null;
        var mtime = (int64) st.st_mtim.tv_sec * 1000000000 + st.st_mtim.tv_nsec;
        var got = PICTURES ()[path];
        if (got == null || got.mtime != mtime) {
            try {
                got = new Cached () { mtime = mtime, texture = Gdk.Texture.from_filename (path) };
                PICTURES ()[path] = got;
            } catch (Error e) {
                return null;
            }
        }
        return got.texture;
    }

    /* A row or a tile, and its title. */
    internal class Cell : Gtk.Box {
        public Gtk.Label title;

        public Cell (Gtk.Orientation orientation, int spacing) {
            Object (orientation: orientation, spacing: spacing);
        }
    }

    Gtk.Label label (string text, string css_class, float xalign = 0) {
        return Panel.label (text, {css_class}, xalign);
    }

    /* The menu's content: search field, line, rows or tiles, and its keys. The Menu
     * window holds it on screen; the tests hold it in a hidden window. */
    public class View : Gtk.Box {
        public Source source;
        Kit.Callback on_close;
        Kit.Callback? on_reload;   // the menu on screen loads again where it is; null: load ()
        public GenericArray<Item> all = new GenericArray<Item> ();   // what items () gave, in its order
        public Gtk.Text? text = null;
        public Gtk.Label? count = null;
        public Gtk.Label line_label;
        public GLib.ListStore store;
        public Gtk.SingleSelection sel;
        public Gtk.Widget list;   // a Gtk.GridView (tiles) or a Gtk.ListView (rows)
        public Gtk.ScrolledWindow scroll;
        public Gtk.Label empty_label;
        bool failed = false;   // the line says why the last pick failed
        uint settling = 0;     // the frames a list just filled is drawn without its fades (fresh)

        public View (Source source, owned Kit.Callback on_close, owned Kit.Callback? on_reload = null) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: source.wide ? Panel.L () : Panel.M ());
            this.source = source;
            this.on_close = (owned) on_close;
            this.on_reload = (owned) on_reload;
            add_css_class ("panel");
            add_css_class ("menu");
            if (source.wide)
                add_css_class ("wide");
            if (source.search != null && source.search != "") {
                text = new Gtk.Text ();
                text.placeholder_text = source.search;
                text.hexpand = true;
                text.changed.connect (() => refilter ());
                count = label ("", "count");
                count.visible = source.counted;
                var field = Panel.hbox ({label (Kit.glyph (0xF0349), "sicon"), text, count}, Panel.S ());   // search (DESIGN.md → Icons)
                field.add_css_class ("field");
                append (field);
            }
            line_label = label ("", "line", 0.5f);
            line_label.wrap = true;
            line_label.visible = false;
            append (line_label);

            store = new GLib.ListStore (typeof (Item));
            sel = new Gtk.SingleSelection (store);
            sel.autoselect = true;
            sel.can_unselect = false;
            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect (setup);
            factory.bind.connect ((f, obj) => {
                var li = (Gtk.ListItem) obj;
                fill ((Cell) li.get_child (), (Item) li.get_item ());
            });
            if (source.columns > 0) {
                var grid = new Gtk.GridView (sel, factory);
                grid.single_click_activate = true;
                grid.min_columns = source.columns;
                grid.max_columns = source.columns;
                if (source.controls)
                    grid.add_css_class ("controls");
                grid.activate.connect ((pos) => pick (pos));
                list = grid;
            } else {
                var rows = new Gtk.ListView (sel, factory);
                rows.single_click_activate = true;
                rows.activate.connect ((pos) => pick (pos));
                list = rows;
            }
            scroll = new Gtk.ScrolledWindow ();
            scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            scroll.child = list;
            if (source.columns > 0)
                scroll.add_css_class ("tiles");
            empty_label = label (source.empty, "empty", 0.5f);
            empty_label.valign = Gtk.Align.CENTER;
            empty_label.wrap = true;
            var over = new Gtk.Overlay ();
            over.child = scroll;
            over.add_overlay (empty_label);
            empty_label.can_target = false;
            append (over);

            var keys = new Gtk.EventControllerKey ();
            keys.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            keys.key_pressed.connect ((keyval, code, state) => key (keyval));
            add_controller (keys);
        }

        // ── cells ──

        void setup (Gtk.SignalListItemFactory factory, Object obj) {
            var li = (Gtk.ListItem) obj;
            li.set_child (cell ());
            li.set_focusable (source.search == null || source.search == "");   // with a search field, the keys stay there
        }

        internal Cell cell () {
            var s = source;
            var title = label ("", "title", s.columns > 0 ? 0.5f : 0f);
            title.ellipsize = Pango.EllipsizeMode.END;
            title.hexpand = s.columns == 0;
            Cell box;
            if (s.columns > 0) {
                box = new Cell (Gtk.Orientation.VERTICAL, Panel.S ());
                box.halign = Gtk.Align.FILL;
                if (s.tile_width > 0)
                    box.set_size_request (s.tile_width - 2 * 2, -1);   // its 2px edge is outside it
                // the tile's inset: an app's (l above, m below), a picture's (s), a control's
                box.margin_top = s.picture_size[0] > 0 ? Panel.S () : Panel.L ();
                box.margin_bottom = s.picture_size[0] > 0 ? Panel.S () : Panel.M ();
                box.margin_start = s.controls ? 0 : Panel.S ();
                box.margin_end = s.controls ? 0 : Panel.S ();
                if (s.icon_size > 0) {
                    var image = new Gtk.Image ();
                    image.pixel_size = s.icon_size;
                    image.halign = Gtk.Align.CENTER;
                    box.append (image);
                } else if (s.picture_size[0] > 0) {
                    // its column's width (the menu's own width shared out), its height
                    var pic = new Gtk.Picture ();
                    pic.content_fit = Gtk.ContentFit.COVER;
                    pic.can_shrink = true;
                    pic.set_size_request (-1, s.picture_size[1]);
                    pic.add_css_class ("picture");
                    box.append (pic);
                } else {
                    box.append (label ("", "glyph", 0.5f));
                }
                box.append (title);
            } else {
                box = new Cell (Gtk.Orientation.HORIZONTAL, Panel.S ());
                if (s.icon_size > 0) {
                    var image = new Gtk.Image ();
                    image.pixel_size = s.icon_size;
                    box.append (image);
                } else {   // an emoji before the title
                    var lead = label ("", "lead");
                    lead.visible = false;
                    box.append (lead);
                }
                box.append (title);
                box.append (label ("", "right", 1));
            }
            box.add_css_class (s.columns > 0 ? "tile" : "cell");
            box.title = title;
            return box;
        }

        /* Whether an app's icon can be drawn: its file is there, or the icon theme has it. */
        bool there (Icon icon) {
            if (icon is FileIcon)
                return ((FileIcon) icon).file.query_exists ();
            return Gtk.IconTheme.get_for_display (get_display ()).has_gicon (icon);
        }

        internal void fill (Cell box, Item it) {
            var first = box.get_first_child ();
            if (first is Gtk.Image) {
                if (it.gicon != null && there (it.gicon))
                    ((Gtk.Image) first).set_from_gicon (it.gicon);
                else
                    ((Gtk.Image) first).set_from_icon_name ("application-x-executable");
            } else if (first is Gtk.Picture) {
                ((Gtk.Picture) first).set_paintable (it.picture != "" ? texture (it.picture) : null);
            } else if (first != box.title && first is Gtk.Label) {
                ((Gtk.Label) first).set_label (it.glyph);
                first.visible = it.glyph != "";
            }
            box.title.set_markup (marked (it.title, it.marks));
            var last = box.get_last_child ();
            if (last != box.title && last is Gtk.Label) {
                ((Gtk.Label) last).set_label (it.right);
                last.visible = it.right != "";
            }
            if (it.active)
                box.add_css_class ("active");
            else
                box.remove_css_class ("active");
        }

        /* The list's height: `lines` rows or rows of tiles, so it keeps one size while you
         * type. A cell is measured inside the menu, where its text has the menu's size,
         * with the design values around it: a row's inset and gap, a tile's 2px edge and
         * gap (its own inset is in the cell). */
        public void size_list () {
            var s = source;
            var cell = this.cell ();
            fill (cell, new Item ("Ag", "1", null, Kit.glyph (0xF0425)));
            append (cell);   // inside the menu: its text sizes are the menu's
            int min, h, mb, nb;
            cell.measure (Gtk.Orientation.VERTICAL, -1, out min, out h, out mb, out nb);
            remove (cell);
            var unit = s.columns > 0 ? h + 2 * 2 + Panel.S () : h + 2 * Panel.S () + Panel.XXS ();
            // one line never scrolls; with a scroll bar it would still be as high as the bar's shortest
            scroll.vscrollbar_policy = s.lines > 1 ? Gtk.PolicyType.AUTOMATIC : Gtk.PolicyType.EXTERNAL;
            scroll.set_min_content_height (unit * s.lines);
            scroll.set_max_content_height (unit * s.lines);
        }

        // ── what it shows ──

        /* Fill it from the source, as it opens: the search cleared, the line set. Its
         * width and columns are the source's now (the power menu's question has two). */
        public void load () {
            var s = source;
            all = s.wrong == "" ? s.items () : new GenericArray<Item> ();
            set_size_request (s.width > 0 ? s.width : -1, -1);
            if (s.columns > 0) {
                ((Gtk.GridView) list).set_min_columns (s.columns);
                ((Gtk.GridView) list).set_max_columns (s.columns);
            }
            size_list ();
            show_line (s.line ());
            if (text != null)
                text.set_text ("");
            refilter (s.selected (all));
        }

        class Hit : Object {
            public double score;
            public int index;
            public Item item;
            public int[] marks;
        }

        /* The list is about to be filled: its rows are new, so nothing in it fades until
         * they've been drawn. Else the selection would blink at every letter typed. */
        void fresh () {
            list.add_css_class ("fresh");
            if (settling != 0)
                list.remove_tick_callback (settling);
            var frames = 0;
            settling = list.add_tick_callback ((w, clock) => {
                if (++frames < 3)
                    return GLib.Source.CONTINUE;
                w.remove_css_class ("fresh");
                settling = 0;
                return GLib.Source.REMOVE;
            });
        }

        public void refilter (int select = 0) {
            fresh ();
            var q = text != null ? text.get_text ().strip () : "";
            var made = source.query (q);
            var entries = new GenericArray<Item> ();
            if (made != null) {
                foreach (var it in made)
                    entries.add (entry (it));
            } else if (q != "") {
                var hits = new GenericArray<Hit> ();
                for (var i = 0; i < all.length; i++) {
                    double score;
                    int[] marks;
                    if (match (q, all[i], out score, out marks))
                        hits.add (new Hit () { score = score, index = i, item = all[i], marks = marks });
                }
                hits.sort ((a, b) => a.score > b.score ? -1 : a.score < b.score ? 1 : a.index - b.index);
                foreach (var h in hits)
                    entries.add (entry (h.item, h.marks));
            } else {
                foreach (var it in all)
                    entries.add (entry (it));
            }
            var add = new Object[entries.length];
            for (var i = 0; i < entries.length; i++)
                add[i] = entries[i];
            store.splice (0, store.get_n_items (), add);
            if (text != null)
                count.set_label (all.length > 0 || entries.length > 0 ? entries.length.to_string () : "");
            // why it's empty: it couldn't be read, nothing in it matches, or there's nothing
            empty_label.set_label (source.wrong != "" ? source.wrong : all.length > 0 ? "No matches" : source.empty);
            empty_label.visible = entries.length == 0;
            if (failed) {   // typed on since: the pick that failed is over
                failed = false;
                show_line (source.line ());
            }
            if (entries.length > 0)
                move_to (int.min (select, entries.length - 1));
        }

        /* The list's object for an item, with the letters found in it (it's the item). */
        public static Item entry (Item item, int[] marks = {}) {
            item.marks = marks;
            return item;
        }

        public void show_line (string? line) {
            line_label.set_label (line ?? "");
            line_label.visible = line != null && line != "";
        }

        // ── keys and picks ──

        void scroll_to (uint pos, Gtk.ListScrollFlags flags) {
            if (list is Gtk.GridView)
                ((Gtk.GridView) list).scroll_to (pos, flags, null);
            else
                ((Gtk.ListView) list).scroll_to (pos, flags, null);
        }

        public void move_to (int64 pos) {
            var n = store.get_n_items ();
            if (n == 0)
                return;
            var at = (uint) int64.max (0, int64.min (pos, (int64) n - 1));
            if (text != null) {   // the keys stay in the search field
                sel.set_selected (at);
                scroll_to (at, Gtk.ListScrollFlags.NONE);
            } else {              // the list has them: the focus moves with the selection
                scroll_to (at, Gtk.ListScrollFlags.FOCUS | Gtk.ListScrollFlags.SELECT);
            }
        }

        internal bool key (uint keyval) {
            if (keyval == Gdk.Key.Escape) {
                on_close ();
                return true;
            }
            if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter) {
                pick (sel.get_selected ());
                return true;
            }
            int64 step = int.max (source.columns, 1);
            var across = source.columns > 0 || source.search == null || source.search == "";   // tiles, or no text to move in
            int64 n = store.get_n_items ();
            int64? move = null;
            if (keyval == Gdk.Key.Down)
                move = step;
            else if (keyval == Gdk.Key.Up)
                move = -step;
            else if (across && keyval == Gdk.Key.Right)
                move = 1;
            else if (across && keyval == Gdk.Key.Left)
                move = -1;
            else if (text == null && keyval == Gdk.Key.Home)   // with no text to move in, Home and End go to the first and last
                move = -n;
            else if (text == null && keyval == Gdk.Key.End)
                move = n;
            if (move != null) {
                move_to ((int64) sel.get_selected () + (int64) move);
                return true;
            }
            if (keyval == Gdk.Key.Tab || keyval == Gdk.Key.ISO_Left_Tab)
                return true;   // nothing else to go to: the keys stay in the menu
            return false;
        }

        /* Pick what's at pos. A pick that fails (an error) says so in the menu's line, which
         * stays open, and on stderr. */
        public new void pick (uint pos) {
            if (pos == Gtk.INVALID_LIST_POSITION || pos >= store.get_n_items ())
                return;
            var item = (Item) store.get_item (pos);
            bool again;
            try {
                again = source.pick (item, this);
            } catch (Error e) {
                printerr ("%s menu: %s\n", source.name, e.message);
                failed = true;
                show_line (e.message);
                return;
            }
            if (again)
                reload_view ();
            else
                on_close ();
        }

        void reload_view () {
            if (on_reload != null)
                on_reload ();
            else
                load ();
        }
    }

    /* The menu on screen: a layer in the middle of the screen in use that takes the
     * keys, over a see-through layer that closes it on a click outside (as a drawer). */
    public class Menu : Gtk.Window {
        public View view;
        public Panel.Outside outside;
        public bool layered = !Kit.test_windows ();   // a layer; else the tests' ordinary window

        public Menu (Gtk.Application app, Source source) {
            Object (application: app, title: source.name);
            if (layered) {
                GtkLayerShell.init_for_window (this);
                GtkLayerShell.set_namespace (this, "menu");
                GtkLayerShell.set_layer (this, GtkLayerShell.Layer.TOP);
                GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.EXCLUSIVE);   // no anchor: in the middle
            }
            view = new View (source, close, reload);
            set_child (view);
            outside = new Panel.Outside (app, null, close);
        }

        void focus_view () {
            if (view.text != null) {
                view.text.grab_focus ();
            } else {
                view.list.grab_focus ();
                view.move_to (view.sel.get_selected ());   // the selection gets the focus too
            }
        }

        public void open (string? screen_name) {
            var monitor = Kit.monitor_named (screen_name);
            if (outside.layered)
                GtkLayerShell.set_monitor (outside, monitor);
            if (layered)
                GtkLayerShell.set_monitor (this, monitor);
            view.load ();
            outside.present ();
            present ();
            focus_view ();
        }

        /* Load again in place (the power menu's question): hidden for a moment, so the
         * window takes the new size, which may be smaller. */
        public void reload () {
            set_visible (false);
            view.load ();
            present ();
            focus_view ();
        }

        public new void close () {
            set_visible (false);
            outside.set_visible (false);
        }

        public bool shown {
            get {
                return get_visible ();
            }
        }
    }
}
