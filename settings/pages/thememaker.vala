/* Theme maker: a theme from ten colours, previewed, saved as
 * themes/<name>.toml (tools/themekit.vala mixes the other roles, as it does for
 * make-themes). */
namespace PageThememaker {
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C
    const string NO_FILE_NAME = "The name needs a letter from a to z or a digit: its file is named after it.";
    Next? next = null;
    WeakRef on_page;   // the Maker of the page that's shown: a page drawn again has a new one

    /* What the line under Save says once the page is drawn again: a theme switch rebuilds
     * every page. undo: puts a replaced theme back. */
    class Next : Object {
        public string text;
        public Ui.UndoFunc? undo;
        public HashTable<string, string>? mix = null;   // colours changed since: they stay

        public Next (string text, owned Ui.UndoFunc? undo = null) {
            this.text = text;
            this.undo = (owned) undo;
        }
    }

    HashTable<string, string> copy_of (HashTable<string, string> seeds) {
        var c = new HashTable<string, string> (str_hash, str_equal);
        seeds.foreach ((k, v) => c[k] = v);
        return c;
    }

    public Json.Object theme_colors (string name) {
        try {
            var t = Toml.load (Path.build_filename (Core.THEMES (), name + ".toml"));
            if (t.get_node_type () == Json.NodeType.OBJECT) {
                var colors = t.get_object ().get_member ("colors");
                if (colors != null && colors.get_node_type () == Json.NodeType.OBJECT)
                    return colors.get_object ();
            }
        } catch (GLib.Error e) {
        }
        return new Json.Object ();
    }

    public Gdk.RGBA hex_rgba (string hexstr) {
        var c = Gdk.RGBA ();
        c.parse (hexstr);
        return c;
    }

    public string rgba_hex (Gdk.RGBA c) {
        return "#%02x%02x%02x".printf ((int) Math.rint (c.red * 255), (int) Math.rint (c.green * 255),
                                       (int) Math.rint (c.blue * 255));
    }

    /* A small desktop in the derived roles: bar, a window with text levels, a selected
     * row, an accent button, terminal colours. A picture, so its numbers are own sizes
     * (DESIGN.md → Exceptions: theme previews), drawn to fit its 250 px. */
    public void draw_preview (HashTable<string, string> r, Cairo.Context cr, int iw, int ih, string font) {
        double w = iw, h = ih;
        Preview p = {r, cr, font};
        p.col ("crust");
        cr.rectangle (0, 0, w, h);
        cr.fill ();
        // bar
        p.rect (10, 10, w - 20, 30);
        p.col ("base");
        cr.fill_preserve ();
        p.col ("border");
        cr.set_line_width (1);
        cr.stroke ();
        p.rect (22, 16, 26, 18);
        p.col ("accent");
        cr.fill ();
        p.text (31, 29, "1", "crust", 11, true);
        string[] more = {"2", "3", "4"};
        for (var i = 0; i < more.length; i++)
            p.text (60 + i * 18, 29, more[i], "muted", 11);
        p.text (w / 2 - 28, 29, "12:34", "fg", 12, true);
        string[] hues = {"teal", "green", "yellow", "red", "magenta"};
        for (var i = 0; i < hues.length; i++) {
            cr.arc (w - 120 + i * 20, 25, 5, 0, 2 * Math.PI);
            p.col (hues[i]);
            cr.fill ();
        }
        // window
        double wx = 10, wy = 52, ww = w - 20, wh = h - 62;
        p.rect (wx, wy, ww, wh);
        p.col ("base");
        cr.fill_preserve ();
        p.col ("border_hi");
        cr.stroke ();
        cr.rectangle (wx + 1, wy + 1, ww - 2, 26);
        p.col ("header");
        cr.fill ();
        p.text (wx + 12, wy + 18, "Window title", "bright", 12, true);
        p.text (wx + 12, wy + 48, "Main text: the quick brown fox", "fg", 13);
        p.text (wx + 12, wy + 68, "Secondary text", "subtle", 12);
        p.text (wx + 140, wy + 68, "comment", "comment", 12);
        p.text (wx + 220, wy + 68, "faint / inactive", "muted", 12);
        p.rect (wx + 8, wy + 80, ww / 2 - 16, 24);
        p.col ("selection");
        cr.fill ();
        p.text (wx + 16, wy + 96, "Selected row", "fg", 12);
        p.rect (wx + 8, wy + 110, ww / 2 - 16, 24);
        p.col ("hover");
        cr.fill ();
        p.text (wx + 16, wy + 126, "Hovered row", "fg", 12);
        p.rect (wx + 8, wy + 140, 90, 26);
        p.col ("accent");
        cr.fill ();
        p.text (wx + 22, wy + 158, "Button", "crust", 12, true);
        p.rect (wx + 106, wy + 140, 90, 26);
        p.col ("field");
        cr.fill_preserve ();
        p.col ("border");
        cr.stroke ();
        p.text (wx + 114, wy + 158, "Search…", "muted", 12);
        // terminal palette
        var tx = wx + ww / 2 + 8;
        p.rect (tx, wy + 80, ww / 2 - 16, wh - 92);
        p.col ("crust");
        cr.fill ();
        string[] names = {"red", "green", "yellow", "accent", "magenta", "cyan", "subtle", "red_hi", "green_hi",
                          "yellow_hi", "accent_hi", "magenta_hi", "cyan_hi", "fg"};
        for (var i = 0; i < names.length; i++) {
            var cx = tx + 14 + (i % 7) * 22;
            var cy = wy + 98 + (i / 7) * 22;
            cr.arc (cx, cy, 7, 0, 2 * Math.PI);
            p.col (names[i]);
            cr.fill ();
        }
        p.text (tx + 10, wy + 160, "$ ls ~/rice", "fg", 12);
    }

    /* draw_preview's pen: col, rect and text in the roles r. */
    struct Preview {
        public unowned HashTable<string, string> r;
        public unowned Cairo.Context cr;
        public unowned string font;

        public void col (string name, double a = 1.0) {
            var x = Themekit.rgb (r[name]);
            cr.set_source_rgba (x[0] / 255.0, x[1] / 255.0, x[2] / 255.0, a);
        }

        public void rect (double x, double y, double rw, double rh, double rad = -1) {
            if (rad < 0)
                rad = Theme.RADIUS;
            rad = double.min (rad, double.min (rh / 2, rw / 2));
            cr.new_sub_path ();
            cr.arc (x + rw - rad, y + rad, rad, -Math.PI / 2, 0);
            cr.arc (x + rw - rad, y + rh - rad, rad, 0, Math.PI / 2);
            cr.arc (x + rad, y + rh - rad, rad, Math.PI / 2, Math.PI);
            cr.arc (x + rad, y + rad, rad, Math.PI, 3 * Math.PI / 2);
            cr.close_path ();
        }

        public void text (double x, double y, string t, string name, double size = 12, bool bold = false) {
            col (name);
            cr.select_font_face (font, Cairo.FontSlant.NORMAL, bold ? Cairo.FontWeight.BOLD : Cairo.FontWeight.NORMAL);
            cr.set_font_size (size);
            cr.move_to (x, y);
            cr.show_text (t);
        }
    }

    /* The page's state and closures: the seeds, the theme it started from, the controls. */
    class Maker : Object {
        public Window.Window win;
        public string lead_theme;
        public HashTable<string, string> seeds;
        HashTable<string, string> loaded;   // the seeds as they were loaded or saved: others are your own mix
        public string from;
        string began;   // the theme the colours were loaded from: one without a colour it needs isn't it
        public HashTable<string, Gtk.ColorDialogButton> buttons = new HashTable<string, Gtk.ColorDialogButton> (str_hash, str_equal);
        public HashTable<string, Gtk.Entry> entries = new HashTable<string, Gtk.Entry> (str_hash, str_equal);
        public Gtk.Label status;
        public Gtk.Label warn;
        public Gtk.Label kind;
        public Gtk.DrawingArea area;
        public Gtk.Entry name;
        public Ui.Line line;
        public Ui.Line saved;
        public Gtk.Button delete_btn;
        public Gtk.Box pick;

        public Maker (Window.Window win) throws GLib.Error {
            this.win = win;
            lead_theme = Core.text (Core.lead (), "theme");
            seeds = Themekit.seeds_of (theme_colors (lead_theme));
            loaded = copy_of (seeds);
            from = began = lead_theme;
            status = Panel.label ("", {"hint"});   // what Save will do
            status.wrap = true;
            warn = Panel.label ("", {"note"});   // what's hard to read in these colours
            warn.wrap = true;
            kind = Ui.value ("");
            area = new Gtk.DrawingArea ();
            area.content_height = 250;   // own size: a picture (the theme on a small desktop)
            area.hexpand = true;
            area.add_css_class ("preview");
            area.overflow = Gtk.Overflow.HIDDEN;   // the picture keeps inside the frame's rounded corners
            area.set_draw_func ((a, cr, w, h) => draw_preview (Themekit.derive (seeds), cr, w, h, Theme.FONT_UI));
            name = new Gtk.Entry ();
            name.placeholder_text = "My theme";
            name.width_chars = 22;
            line = Ui.message (0);    // under Start: a deleted theme's Undo
            saved = Ui.message (0);   // under Save: how saving went
        }

        string theme_lead () {
            try {
                return Core.text (Core.lead (), "theme");
            } catch (GLib.Error e) {
                return lead_theme;
            }
        }

        public void update () {
            var s = seeds;
            kind.set_label (Themekit.is_light (s["base"]) ? "Light theme" : "Dark theme");
            var r = Themekit.derive (s);
            string[] notes = {};
            if (Themekit.contrast (s["fg"], s["base"]) < 4.5)
                notes += "Text on background is hard to read (contrast %s, aim for 4.5+).".printf (
                    Common.fixed (Themekit.contrast (s["fg"], s["base"]), 1));
            if (Themekit.contrast (r["crust"], s["accent"]) < 3)
                notes += "Text on accent buttons is faint: try a darker or lighter accent.";
            warn.set_label (string.joinv (" ", notes));
            warn.visible = notes.length > 0;
            area.queue_draw ();
            var slugged = Themekit.slug (name.get_text ());
            if (slugged != "" && FileUtils.test (Path.build_filename (Core.THEMES (), slugged + ".toml"), FileTest.EXISTS))
                status.set_label (Themekit.user_made (slugged) ? "Replaces your theme “%s”.".printf (slugged)
                                                               : "“%s” is a bundled theme: choose another name.".printf (slugged));
            else if (slugged != "")
                status.set_label ("Saves themes/%s.toml".printf (slugged));
            else
                status.set_label (name.get_text ().strip () != "" ? NO_FILE_NAME : "Give it a name to save it.");
        }

        /* Whether there's a mix of your own that isn't in a theme file. */
        bool mixed () {
            foreach (var seed in Themekit.SEEDS)
                if (Common.lower (seeds[seed.name]) != Common.lower (loaded[seed.name]))
                    return true;
            return false;
        }

        public void show_seeds (HashTable<string, string> s) {
            foreach (var seed in Themekit.SEEDS) {   // in the seeds' order
                var v = s[seed.name];
                seeds[seed.name] = v;
                buttons[seed.name].set_rgba (hex_rgba (v));
                entries[seed.name].set_text (v);
            }
            update ();
        }

        // your own mix, while the line offers it back
        HashTable<string, string>? kept_mix = null;
        HashTable<string, string> kept_loaded;
        string kept_from;

        /* Start from, picked: your own mix is replaced, so the line offers it back, also when
         * you look at another start after that. */
        public void pick_start (string theme) {
            if (mixed ()) {
                kept_mix = copy_of (seeds);
                kept_loaded = loaded;
                kept_from = began;
            } else if (!line.back.visible && !failed) {   // a theme that couldn't be loaded put nothing in its place
                kept_mix = null;
            }
            var mix = kept_mix;
            var before = kept_loaded;
            var was = kept_from;
            if (!start_from (theme)) {
                failed = true;
            } else if (mix != null) {
                failed = false;
                line.say (DONE + "  Started from %s.".printf (theme), false, () => {
                    show_from (was);
                    show_seeds (mix);
                    loaded = before;
                    kept_mix = null;
                    return DONE + "  Your colours are back.";
                });
            } else {
                failed = false;
                line.say ("");   // what it said was about the start before this one
            }
        }

        void set_seed (string key, string hexstr, bool from_entry = false) {
            seeds[key] = hexstr;
            if (!from_entry && entries[key].get_text () != hexstr)
                entries[key].set_text (hexstr);
            if (from_entry)
                buttons[key].set_rgba (hex_rgba (hexstr));
            update ();
        }

        public Gtk.Widget color_row (string key, string title, string sub) {
            var dialog = new Gtk.ColorDialog ();
            dialog.with_alpha = false;
            var b = new Gtk.ColorDialogButton (dialog);
            b.set_rgba (hex_rgba (seeds[key]));
            b.notify["rgba"].connect (() => set_seed (key, rgba_hex (b.get_rgba ())));
            var e = new Gtk.Entry ();
            e.text = seeds[key];
            e.width_chars = 8;
            e.max_length = 7;
            e.add_css_class ("swatch-hex");
            e.changed.connect (() => {
                var t = e.get_text ().strip ();
                t = t.has_prefix ("#") ? t : "#" + t;
                if (Regex.match_simple ("^#[0-9a-fA-F]{6}$", t) && t.length == 7 && Common.lower (t) != seeds[key])
                    set_seed (key, Common.lower (t), true);
            });
            buttons[key] = b;
            entries[key] = e;
            return Ui.row (title, sub, {e, b});
        }

        bool failed = false;   // the line says why a theme couldn't be loaded

        /* Load a theme's colours; false, with the reason on the line, when it lacks one. */
        bool start_from (string theme) {
            from = theme;
            delete_btn.visible = Themekit.user_made (theme) && theme != lead_theme;
            HashTable<string, string> got;
            try {
                got = Themekit.seeds_of (theme_colors (theme));
            } catch (Themekit.KeyError e) {
                line.say ("%s has no %s colour, so its colours aren't loaded. Add it to themes/%s.toml, or choose another.".printf (
                              theme, e.message, theme), true);
                return false;
            }
            show_seeds (got);
            loaded = copy_of (seeds);
            began = theme;
            return true;
        }

        /* Why a file wasn't written or deleted, with what to do. */
        string because (GLib.Error e) {
            return Common.no_stop (e.message) + ". Fix that, then try again.";
        }

        /* A theme saved over, back as it was; the desktop on `theme` again when that changed it. */
        Next replaced (string slugged, string path, string old, string? theme) {
            return new Next (DONE + "  Saved %s.".printf (slugged), () => {
                Leadfile.write_atomic (path, old);
                win.forget ("appearance");
                var text = DONE + "  %s is as it was.".printf (slugged);
                if (theme != null) {
                    next = new Next (text);
                    var now = on_page.get () as Maker ?? this;
                    next.mix = now.mixed () ? copy_of (now.seeds) : null;
                    Core.switch_theme (win, theme, "thememaker");
                } else {
                    show_again (slugged, null);
                }
                return text;
            });
        }

        public void save_theme (bool use) {
            line.say ("");
            saved.say ("");
            next = null;
            var title = name.get_text ().strip ();
            var slugged = Themekit.slug (title);
            if (slugged == "") {
                saved.say (title != "" ? NO_FILE_NAME : "Give the theme a name first.", true);
                return;
            }
            var path = Path.build_filename (Core.THEMES (), slugged + ".toml");
            if (FileUtils.test (path, FileTest.EXISTS) && !Themekit.user_made (slugged)) {
                saved.say ("“%s” is a bundled theme: choose another name.".printf (slugged), true);
                return;
            }
            string? old = null;   // the theme of yours it replaces
            var variant = Themekit.is_light (seeds["base"]) ? "light" : "dark";
            try {
                if (FileUtils.test (path, FileTest.EXISTS))
                    FileUtils.get_contents (path, out old);
                Leadfile.write_atomic (path, Themekit.render (title, "", variant, Themekit.derive (seeds),
                                                               Themekit.MADE_MARK + "\n"));
            } catch (Themekit.KeyError.MISSING e) {   // a role Mocha has and derive () doesn't make
                saved.say ("Not saved: the theme maker doesn't make the %s colour every theme needs.".printf (e.message), true);
                return;
            } catch (GLib.Error e) {
                saved.say ("Not saved: " + because (e), true);
                return;
            }
            win.forget ("appearance");   // its theme list
            var in_use = theme_lead ();
            if (use || slugged == in_use) {   // saved over the theme in use: the desktop redraws
                if (old != null) {
                    var now = replaced (slugged, path, old, in_use);
                    saved.say (now.text, false, () => now.undo ());   // until the page is drawn again
                    next = now;
                }
                Core.switch_theme (win, slugged, "thememaker");
            } else {
                show_from (slugged);   // this page's own list has it too (and Delete), the line under Save follows
                if (old != null) {
                    var now = replaced (slugged, path, old, null);
                    saved.say (now.text, false, () => now.undo ());
                } else {
                    saved.say (DONE + "  Saved %s.".printf (slugged));
                }
            }
        }

        /* The theme list again (a theme was deleted or put back), starting from theme. */
        public void show_from (string theme) {
            pick.remove (pick.get_last_child ());
            pick.append (Ui.dropdown (Core.theme_names (), theme, (t) => pick_start (t), null, true, 20));
            win.forget ("appearance");   // its theme list
            start_from (theme);
        }

        /* A theme that's back, and on top of it what you've mixed since, else what was mixed before. */
        void show_again (string theme, HashTable<string, string>? before) {
            var mix = mixed () ? copy_of (seeds) : before;
            show_from (theme);
            if (mix != null)
                show_seeds (mix);
        }

        public void delete_theme () {
            var theme = from;
            if (!Themekit.user_made (theme) || theme == theme_lead ())
                return;
            var path = Path.build_filename (Core.THEMES (), theme + ".toml");
            saved.say ("");
            next = null;
            var mix = mixed () ? copy_of (seeds) : null;
            string text;
            try {
                FileUtils.get_contents (path, out text);
                File.new_for_path (path).delete ();
            } catch (GLib.Error e) {
                line.say ("Not deleted: " + because (e), true);
                return;
            }
            show_from (theme_lead ());
            line.say (DONE + "  Deleted %s.".printf (theme), false, () => {
                Leadfile.write_atomic (path, text);
                show_again (theme, mix);
                return DONE + "  %s is back.".printf (theme);
            });
        }
    }

    public Gtk.Widget theme_maker_page (Window.Window win) throws GLib.Error {
        var st = new Maker (win);
        st.delete_btn = Panel.pill ("Delete this theme", () => st.delete_theme ());
        st.delete_btn.visible = Themekit.user_made (st.from) && st.from != st.lead_theme;
        st.pick = Panel.hbox ({st.delete_btn, Ui.dropdown (Core.theme_names (), st.from, (t) => st.pick_start (t), null,
                                                           true, 20)}, Kit.S ());
        st.name.changed.connect (() => st.update ());
        st.name.activate.connect (() => st.save_theme (false));   // Enter saves it
        Gtk.Widget?[] color_rows = {};
        foreach (var seed in Themekit.SEEDS)
            color_rows += st.color_row (seed.name, seed.label, seed.what);
        st.update ();
        if (next != null) {
            var said = (!) next;
            next = null;
            if (said.mix != null)
                st.show_seeds (said.mix);
            if (said.undo != null)
                st.saved.say (said.text, false, () => said.undo ());
            else
                st.saved.say (said.text);
        }
        var preview = Panel.vbox ({st.area, st.warn}, Kit.S ());
        preview.margin_top = Kit.S ();
        preview.margin_bottom = Kit.S ();
        preview.margin_start = Kit.M ();
        preview.margin_end = Kit.M ();
        var save = Panel.vbox ({Panel.hbox ({Panel.pill ("Save", () => st.save_theme (false)),
                                             Ui.main_action ("Save and use", () => st.save_theme (true))}, Kit.S ()),
                                st.status, st.saved}, Kit.S ());
        save.margin_top = Kit.M ();
        var content = Ui.page (
            "Theme maker", "Pick ten colours. Every other shade is mixed from them, as in the bundled themes.", {
                Ui.group ("Start", {
                    Ui.row ("Start from", "Loads that theme's main colours", {st.pick}),
                    Ui.row ("Name", null, {st.name}),
                    Ui.row ("Style", "Follows the background colour", {st.kind})
                }),
                st.line,
                Ui.group ("Preview", {preview}),
                Ui.group ("Colours", color_rows),
                save
            });
        on_page.set (st);
        content.set_data<Maker> ("theme-maker", st);   // the page's state lives as long as the page
        return content;
    }
}
