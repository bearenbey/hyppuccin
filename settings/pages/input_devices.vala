/* Input devices: keyboard layouts and keys, all mice, your
 * mice (PageMice), the cursor theme and the touchpad (rice.toml [input]). */
namespace PageInputDevices {
    public const string XKB_LIST = "/usr/share/X11/xkb/rules/base.lst";
    public const string[,] LAYOUT_SWITCHES = {
        {"grp:alt_shift_toggle", "Alt + Shift"}, {"grp:ctrl_shift_toggle", "Ctrl + Shift"},
        {"grp:caps_toggle", "Caps Lock"}, {"grp:toggle", "Right Alt"},
        {"grp:shifts_toggle", "Both Shift keys"}, {"", "No shortcut"}
    };
    public const string[,] CAPS_MODES = {
        {"", "Caps Lock"}, {"caps:escape", "Escape"}, {"ctrl:nocaps", "Another Ctrl"}, {"caps:none", "Nothing"}
    };
    // the cursor preview: arrow, link, text, busy, move (each by its usual names, space between)
    public const string[] PREVIEW_CURSORS = {"left_ptr default", "pointer hand2 hand1", "xterm text", "watch wait",
                                             "fleur move grabbing"};
    public const uint32 XCURSOR_IMAGE = 4294770690U;   // an Xcursor file's image chunk type (a number in the file, not a colour)
    const string DONE = "\xf3\xb0\x84\xac";   // U+F012C

    /* Where cursor themes are, the first one wins. */
    public string[] ICON_DIRS () {
        return {Path.build_filename (Core.DATA_HOME (), "icons"), Path.build_filename (Core.HOME (), ".icons"),
                "/usr/share/icons"};
    }

    /* A layout: "us" → English (US), "tr:f" → Turkish (F). */
    public class Layout : Object {
        public string code;
        public string desc;

        public Layout (string code, string desc) {
            this.code = code;
            this.desc = desc;
        }
    }

    /* A line's first word and the rest, without the space between; false when one's missing. */
    bool split_first (string line, out string first, out string rest) {
        var s = line.chug ();
        var at = 0;
        while (at < s.length && !s[at].isspace ())
            at++;
        first = s.substring (0, at);
        rest = s.substring (at).chug ();
        return first != "" && rest != "";
    }

    /* [Layout] from xkeyboard-config, by description. */
    public Layout[] xkb_layouts () {
        string text;
        try {
            FileUtils.get_contents (XKB_LIST, out text);
        } catch (FileError e) {
            return {new Layout ("us", "English (US)")};
        }
        var out_layouts = new GenericArray<Layout> ();
        string? section = null;
        foreach (var line in text.make_valid ().split ("\n")) {
            if (line.has_prefix ("! ")) {
                section = line.substring (2).strip ();
                continue;
            }
            if (line.strip () == "")
                continue;
            string code, rest;
            if (section == "layout") {
                if (split_first (line, out code, out rest))
                    out_layouts.add (new Layout (code, rest.strip ()));
            } else if (section == "variant") {
                if (split_first (line, out code, out rest)) {
                    var colon = rest.index_of (":");
                    var lay = colon >= 0 ? rest.substring (0, colon) : rest;
                    var desc = colon >= 0 ? rest.substring (colon + 1) : "";
                    out_layouts.add (new Layout ("%s:%s".printf (lay.strip (), code), desc.strip ()));
                }
            }
        }
        out_layouts.sort_with_data ((a, b) => strcmp (Common.lower (a.desc), Common.lower (b.desc)));   // stable
        return out_layouts.steal ();
    }

    public bool has_touchpad () {
        var text = Panel.sh ({"hyprctl", "devices", "-j"}, true);
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text != "" ? text : "{}");
        } catch (GLib.Error e) {
            return false;
        }
        var root = parser.get_root ();
        foreach (var m in Drawers.items (root, "mice"))
            if ("touchpad" in Drawers.text (m, "name"))
                return true;
        return false;
    }

    // ── the cursor theme ──

    /* An installed cursor theme: its name and folder. */
    public class CursorTheme : Object {
        public string name;
        public string dir;

        public CursorTheme (string name, string dir) {
            this.name = name;
            this.dir = dir;
        }
    }

    /* {folder: CursorTheme} of the installed cursor themes: Xcursor ones (a cursors/ folder)
     * and hyprcursor ones (a manifest); folders, in the order found. */
    public HashTable<string, CursorTheme> cursor_themes (out string[] order) {
        var out_themes = new HashTable<string, CursorTheme> (str_hash, str_equal);
        string[] found = {};
        Regex? name_re = null;
        try {
            name_re = new Regex ("^Name=(.+)$", RegexCompileFlags.MULTILINE);
        } catch (RegexError e) {
        }
        foreach (var @base in ICON_DIRS ()) {
            if (!FileUtils.test (@base, FileTest.IS_DIR))
                continue;
            string[] dirs = {};
            try {
                var dir = Dir.open (@base);
                string? n;
                while ((n = dir.read_name ()) != null)
                    if (!n.has_prefix (".") && FileUtils.test (Path.build_filename (@base, n), FileTest.IS_DIR))
                        dirs += n;
            } catch (FileError e) {
                continue;
            }
            qsort_with_data<string> (dirs, sizeof (string), (a, b) => strcmp (a, b));
            foreach (var n in dirs) {
                if (n == "default" || out_themes.contains (n))
                    continue;
                var d = Path.build_filename (@base, n);
                if (FileUtils.test (Path.build_filename (d, "cursors"), FileTest.IS_DIR)
                    || FileUtils.test (Path.build_filename (d, "manifest.hl"), FileTest.EXISTS)
                    || FileUtils.test (Path.build_filename (d, "manifest.toml"), FileTest.EXISTS)) {
                    var index = Core.read_text (Path.build_filename (d, "index.theme"));
                    MatchInfo? m = null;
                    var name = name_re != null && name_re.match (index, 0, out m) ? m.fetch (1).strip () : n;
                    out_themes[n] = new CursorTheme (name, d);
                    found += n;
                }
            }
        }
        order = found;
        return out_themes;
    }

    uint32 u32 (uint8[] data, size_t at) throws IOError {
        if (at + 4 > data.length)
            throw new IOError.INVALID_DATA ("unpack requires a buffer of 4 bytes");
        return data[at] | (data[at + 1] << 8) | (data[at + 2] << 16) | ((uint32) data[at + 3] << 24);
    }

    /* The frame nearest `size` px of an Xcursor file as a texture, or null. The format:
     * "Xcur", header size, version, a table of (type, nominal size, offset); an image chunk
     * is a 36-byte header (width, height at 16 and 20) and then premultiplied ARGB pixels. */
    public Gdk.Texture? xcursor_image (string path, int size = 32) {   // own size: a picture (the cursor as its file draws it)
        uint8[] data;
        try {
            FileUtils.get_data (path, out data);
            if (data.length < 4 || data[0] != 'X' || data[1] != 'c' || data[2] != 'u' || data[3] != 'r')
                return null;
            var hsize = u32 (data, 4);
            var ntoc = u32 (data, 12);
            int64 best_d = -1;
            uint32 pos = 0;
            for (uint32 n = 0; n < ntoc; n++) {
                var at = (size_t) hsize + 12 * n;
                if (u32 (data, at) != XCURSOR_IMAGE)
                    continue;
                var d = ((int64) u32 (data, at + 4) - size).abs ();
                if (best_d < 0 || d < best_d) {   // of two as near, the first
                    best_d = d;
                    pos = u32 (data, at + 8);
                }
            }
            if (best_d < 0)
                return null;
            var w = u32 (data, pos + 16);
            var h = u32 (data, pos + 20);
            if (w == 0 || h == 0 || w > data.length || h > data.length)   // then w * h * 4 can't overflow
                return null;
            var len = (size_t) w * h * 4;
            if ((size_t) pos + 36 + len > data.length)
                return null;
            var pixels = new Bytes (data[pos + 36:pos + 36 + len]);
            return new Gdk.MemoryTexture ((int) w, (int) h, Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED, pixels, w * 4);
        } catch (GLib.Error e) {
            return null;
        }
    }

    /* The theme's arrow, link, text, busy and move cursors side by side. */
    public Gtk.Widget cursor_preview (string theme_dir) {
        Gtk.Widget?[] pics = {};
        foreach (var names in PREVIEW_CURSORS) {
            Gdk.Texture? tex = null;
            foreach (var n in names.split (" ")) {
                tex = xcursor_image (Path.build_filename (theme_dir, "cursors", n));
                if (tex != null)
                    break;
            }
            if (tex != null) {
                var pic = new Gtk.Picture.for_paintable (tex);
                pic.can_shrink = false;
                pics += pic;
            }
        }
        return pics.length > 0 ? (Gtk.Widget) Panel.hbox (pics, Kit.S ())
                               : Panel.label ("No preview: a hyprcursor-only theme", {"muted"});
    }

    /* The cursor theme, previewed. */
    public Gtk.Widget cursor_group (Json.Object i) {
        string[] found;
        var themes = cursor_themes (out found);
        var theme = Core.text (i, "cursor_theme", "Adwaita");
        var by_name = new GenericArray<string> ();
        foreach (var n in found)
            by_name.add (n);
        by_name.sort_with_data ((a, b) => strcmp (Common.lower (themes[a].name), Common.lower (themes[b].name)));   // stable
        string[] names = {};
        if (!themes.contains (theme))
            names += theme;   // set in rice.toml but not installed (any more)
        foreach (var n in by_name)
            names += n;
        var preview = Panel.vbox ({});
        Pick show = (name) => {
            Ui.clear (preview);
            preview.append (themes.contains (name) ? cursor_preview (themes[name].dir)
                                                   : Panel.label ("Not installed", {"muted"}));
        };
        show (theme);
        string[] shown = {};
        foreach (var n in names)
            shown += themes.contains (n) ? themes[n].name : n;
        string[] labels = {};
        for (var k = 0; k < names.length; k++) {
            var count = 0;
            foreach (var s in shown)
                if (s == shown[k])
                    count++;
            labels += count > 1 ? "%s (%s)".printf (shown[k], names[k]) : shown[k];   // two "Adwaita"s
        }
        return Ui.group ("Cursor", {
            Ui.row ("Theme", "Some on restart", {preview, Ui.dropdown (names, theme, (name) => {
                if (name != theme) {
                    theme = name;
                    show (name);
                    Core.save ("input", "cursor_theme", Core.str_value (name));
                }
            }, labels, true, 15)})
        });
    }

    delegate void Pick (string name);
    delegate bool SetLayouts (string[] layouts, int gone_at);
    delegate string[] Layouts ();

    // ── the page ──

    /* The keyboard layouts (the first is the default) and the shortcut that switches them. */
    public Gtk.Widget layouts_group (Json.Object i) {
        var known = xkb_layouts ();
        var names = new HashTable<string, string> (str_hash, str_equal);
        foreach (var l in known)
            names[l.code] = l.desc;
        // gone_at: where a removed layout was, while its Undo line shows there
        string[] layouts = Core.texts (i, "layouts");
        if (layouts.length == 0)   // rice takes an empty list for this too
            layouts = {"us"};
        var gone_at = -1;
        var lay_box = Panel.vbox ({});
        var line = Ui.message (0);
        var gone_row = Ui.in_place (line);
        Gtk.DropDown? add_dd = null;
        Gtk.Widget? switch_row = null;
        Kit.Callback draw_layouts = () => {};

        // as rice.toml has them now: a change starts from there, not from what the page drew
        Layouts layouts_now = () => {
            string[] now = {};
            try {
                now = Core.texts (Core.table (Core.lead (), "input"), "layouts");
            } catch (GLib.Error e) {   // it doesn't read: saving says so
                now = layouts;
            }
            return now.length > 0 ? now : new string[] {"us"};
        };

        SetLayouts set_layouts = (@new, at) => {
            var saved = Core.save ("input", "layouts", Core.list_value (@new));
            if (saved) {
                layouts = @new;
                gone_at = at;
                if (at < 0)
                    line.say ("");
            }
            add_dd.set_selected (0);
            draw_layouts ();
            return saved;
        };

        Pick remove = (code) => {
            string[] before = layouts_now ();
            var n = names[code];
            string[] kept = {};
            var at = -1;
            for (var k = 0; k < before.length; k++) {
                if (before[k] == code && at < 0)
                    at = k;
                if (before[k] != code)
                    kept += before[k];
            }
            if (at < 0 || kept.length == 0) {   // changed by hand meanwhile: draw what's there
                layouts = before;
                draw_layouts ();
                return;
            }
            if (!set_layouts (kept, at))
                return;
            line.say (DONE + "  Removed %s.".printf (n ?? code), false, () => {
                string[] back = {};
                var others = layouts_now ();
                for (var k = 0; k <= others.length; k++) {
                    if (k == int.min (at, others.length) && !(code in others))
                        back += code;
                    if (k < others.length)
                        back += others[k];
                }
                if (!set_layouts (back, -1))
                    throw new IOError.FAILED ("rice.toml wasn't saved. Fix it, then try again.");
                return null;
            });
        };

        draw_layouts = () => {
            Ui.clear (lay_box);
            string[] ls = layouts;
            Gtk.Widget[] rows = {};
            for (var n = 0; n < ls.length; n++) {
                var code = ls[n];
                Gtk.Widget? make_default = null;
                if (n > 0)
                    make_default = Panel.button ("\xf3\xb0\x9c\xb7", () => {   // U+F0737
                        string[] first = {code};
                        foreach (var x in layouts_now ())
                            if (x != code)
                                first += x;
                        set_layouts (first, -1);
                    }, {}, "Make it the default");
                Gtk.Widget? rm = null;
                if (ls.length > 1)
                    rm = Panel.button ("\xf3\xb0\x85\x96", () => remove (code), {}, "Remove");   // U+F0156
                rows += Ui.row (names[code] ?? code, (n == 0 ? "Default · " : "") + code, {make_default, rm},
                                "\xf3\xb0\x8c\x8c");   // U+F030C
            }
            if (gone_at >= 0) {
                Gtk.Widget[] with_line = {};
                var place = int.min (gone_at, rows.length);
                for (var k = 0; k <= rows.length; k++) {
                    if (k == place)
                        with_line += Ui.reuse (gone_row);
                    if (k < rows.length)
                        with_line += rows[k];
                }
                rows = with_line;
            }
            foreach (var r in rows)
                lay_box.append (r);
            lay_box.append (Ui.row ("Add a layout", "Type a language to search", {Ui.reuse (add_dd)}));
            switch_row.visible = ls.length > 1;
        };

        string[] codes = {""}, shown = {"Choose…"};
        foreach (var l in known) {
            codes += l.code;
            shown += "%s  (%s)".printf (l.desc, l.code);
        }
        add_dd = Ui.dropdown (codes, "", (code) => {
            string[] more = layouts_now ();
            if (code != "" && !(code in more)) {
                more += code;
                set_layouts (more, -1);
            }
        }, shown, true, 23);
        switch_row = Ui.row ("Switch layouts with", null,
                             {Ui.choice ("input", "switch", LAYOUT_SWITCHES, Core.text (i, "switch", "grp:alt_shift_toggle"))});
        draw_layouts ();
        return Ui.group ("Keyboard layouts", {lay_box, switch_row});
    }

    /* A value of i as it is in rice.toml, or def's. */
    Json.Node given (Json.Object i, string key, Json.Node def) {
        var n = Core.get (i, key);
        return n != null ? n : def;
    }

    public Gtk.Widget input_page (Window.Window win) throws GLib.Error {
        var i = Core.table (Core.lead (), "input");
        var tp = Core.table (i, "touchpad");
        var layouts = layouts_group (i);

        var test = new Gtk.Entry ();
        test.placeholder_text = "Type here to try the keyboard";
        test.hexpand = true;
        var keyboard = Ui.group ("Keyboard", {
            Ui.row ("Caps Lock key", null, {Ui.choice ("input", "caps", CAPS_MODES, Core.text (i, "caps", ""))}),
            Ui.row ("Repeat delay", "Milliseconds before a held key repeats",
                    {Ui.spin ("input", "repeat_delay", given (i, "repeat_delay", Core.int_value (600)), 150, 1500, 50)}),
            Ui.row ("Repeat speed", "Keys per second",
                    {Ui.spin ("input", "repeat_rate", given (i, "repeat_rate", Core.int_value (25)), 5, 80)}),
            Ui.row ("Num Lock", "Turned on at login", {Ui.toggle ("input", "numlock", Core.flag (i, "numlock", false))}),
            Ui.row ("Try it", null, {test})
        });

        var mouse = Ui.group ("All mice", {
            Ui.row ("Pointer speed", PageMice.SPEED_SUB,
                    {PageMice.speed_slider (Core.number (i, "sensitivity", 0.0),
                                            (v) => Core.save ("input", "sensitivity", Core.float_value (v)))}),
            Ui.row ("Pointer acceleration", "Off: the pointer moves exactly as far as the mouse (gaming)",
                    {PageMice.accel_switch (Core.text (i, "accel", "adaptive"),
                                            (a) => Core.save ("input", "accel", Core.str_value (a)))}),
            Ui.row ("Left-handed", "Swap the left and right buttons",
                    {Ui.toggle ("input", "left_handed", Core.flag (i, "left_handed", false))}),
            Ui.row ("Natural scrolling", "The wheel moves the content, like on a phone",
                    {Ui.toggle ("input", "natural_scroll", Core.flag (i, "natural_scroll", false))})
        });

        var mice = PageMice.mice_group (i);
        var cursor = cursor_group (i);

        Gtk.Widget? touch = null;
        if (has_touchpad ())
            touch = Ui.group ("Touchpad", {
                Ui.row ("Tap to click", null, {Ui.toggle ("input.touchpad", "tap_to_click", Core.flag (tp, "tap_to_click", true))}),
                Ui.row ("Natural scrolling", "Two fingers move the content, like on a phone",
                        {Ui.toggle ("input.touchpad", "natural_scroll", Core.flag (tp, "natural_scroll", false))}),
                Ui.row ("Ignore while typing", "No stray clicks from your palms",
                        {Ui.toggle ("input.touchpad", "disable_while_typing", Core.flag (tp, "disable_while_typing", true))}),
                Ui.row ("Scroll speed", null,
                        {Ui.number_slider ("input.touchpad", "scroll_factor", Core.number (tp, "scroll_factor", 1.0), 0.2,
                                           3, 0.1, 10, (v) => Common.fixed (v, 1) + "×")})
            });

        return Ui.page ("Input devices", "Keyboard layouts and keys, mice and touchpad (rice.toml [input]).",
                        {layouts, keyboard, mouse, mice, cursor, touch});
    }
}
