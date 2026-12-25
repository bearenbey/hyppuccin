/* Appearance: colour theme, wallpaper, fonts, shape and glass (rice.toml). */
namespace PageAppearance {
    public string[] fonts (bool mono = false) {
        var out_text = Core.run ({"fc-list", mono ? ":spacing=100" : ":", "family"}).stdout;
        var seen = new GenericSet<string> (str_hash, str_equal);
        var names = new GenericArray<string> ();
        foreach (var f in out_text.split ("\n")) {
            if (f.strip () == "")
                continue;
            var name = f.split (",")[0].strip ().replace ("\\-", "-");   // Foo\-Bar, as fc-list writes it
            if (!seen.contains (name)) {
                seen.add (name);
                names.add (name);
            }
        }
        names.sort ((a, b) => {   // A to Z, whatever the case
            var c = strcmp (Common.lower (a), Common.lower (b));
            return c != 0 ? c : strcmp (a, b);
        });
        return names.steal ();
    }

    /* Short, so the row keeps room for its subtitle at a larger text size */
    public void font_sample (Gtk.Label lab, string family) {
        lab.set_markup ("<span font_family='%s'>Aa 0123</span>".printf (Markup.escape_text (family)));
    }

    /* A font dropdown with a sample of the picked one (the current one is always listed). */
    Gtk.Widget font_row (Json.Object L, string title, string sub, string key, string[] families) {
        var cur = Core.text (Core.table (L, "font"), key);
        var sample = Panel.label ("", {"muted"});
        font_sample (sample, cur);
        string[] listed = families;
        if (!(cur in families)) {
            listed = {cur};
            foreach (var f in families)
                listed += f;
        }
        return Ui.row (title, sub, {sample, Ui.dropdown (listed, cur, (family) => {
            font_sample (sample, family);
            Core.save ("font", key, Core.str_value (family));
        }, null, true, 18)});
    }

    public Gtk.Widget appearance_page (Window.Window win) throws GLib.Error {
        var L = Core.lead ();
        var wp = Path.get_basename (expanduser (Core.text (Core.table (L, "wallpaper"), "path")));
        var wp_label = Panel.label (wp, {"muted"});
        wp_label.ellipsize = Pango.EllipsizeMode.MIDDLE;
        wp_label.max_width_chars = 28;
        var theme = Core.text (L, "theme");
        var font = Core.table (L, "font");
        var shape = Core.table (L, "shape");
        var layout = Core.table (L, "layout");
        var g = Core.table (L, "glass");
        return Ui.page ("Appearance", "Colours, fonts, shapes and glass for the whole desktop (rice.toml).", {
            Ui.group ("Theme", {
                Ui.row ("Colour theme", "The whole desktop. Qt apps on restart",
                        {Ui.dropdown (Core.theme_names (), theme, (name) => {
                            Core.switch_theme (win, name, "appearance");
                        }, null, true, 17)}),
                Ui.row ("Make your own", "Theme maker: pick ten colours, preview, save",
                        {Panel.pill ("Open…", () => win.show_page ("thememaker"))}),
                Ui.row ("Wallpaper", null, {wp_label, Panel.pill ("Choose…", () => Panel.sh ({Core.RICE (), "wallpaper"}))})
            }),
            Ui.group ("Fonts", {
                font_row (L, "Interface", "Qt apps on restart", "ui", fonts ()),   // rice: qt6ct.conf, kdeglobals
                font_row (L, "Monospace", "Qt apps on restart", "mono", fonts (true)),
                Ui.row ("hyppuccin", "Text size in px of the bar, drawers, menus and Settings",
                        {Ui.spin ("font", "size", Core.get (font, "size"), 10, 18)}),
                Ui.row ("GTK apps", "Text size in px (16 px = 12 pt). Most GTK apps follow at once",
                        {Ui.spin ("font", "gtk_size", Core.get (font, "gtk_size") ?? Core.int_value (16), 8, 32)}),
                Ui.row ("Qt apps", "Text size in px. Qt and KDE apps pick it up when restarted",
                        {Ui.spin ("font", "qt_size", Core.get (font, "qt_size") ?? Core.int_value (16), 8, 32)}),
                Ui.row ("Terminal", "Text size in px for kitty. Open windows follow at once",
                        {Ui.spin ("font", "term_size", Core.get (font, "term_size") ?? Core.int_value (16), 8, 32)})
            }),
            Ui.group ("Shape and spacing", {
                Ui.row ("Corner radius", "Windows, bar, menus, notifications, lock (px)",
                        {Ui.spin ("shape", "radius", Core.get (shape, "radius"), 0, 20)}),
                Ui.row ("Gaps between windows", "px, and Hyprland doubles it between two windows",
                        {Ui.spin ("layout", "gaps_in", Core.get (layout, "gaps_in"), 0, 30)}),
                Ui.row ("Edge gaps", "px to the screen's edge, and the bar floats the same distance",
                        {Ui.spin ("layout", "gaps_out", Core.get (layout, "gaps_out"), 0, 40)}),
                Ui.row ("Window border", "px", {Ui.spin ("layout", "border_size", Core.get (layout, "border_size"), 0, 6)}),
                Ui.disclosure ("Advanced", "Outline opacity", {
                    Ui.row ("Outline opacity", "Lower blends edges in",
                            {Ui.fraction ("shape", "border_opacity", Core.number (shape, "border_opacity", 1), 0.2, 1)})
                }, "shape")
            }),
            Ui.group ("Glass", {
                Ui.row ("Opacity", "Drawers, menus, kitty",
                        {Ui.fraction ("glass", "opacity", Core.number (g, "opacity"), 0.3, 1)}),
                Ui.row ("Bar opacity", "Solid keeps the colour",
                        {Ui.fraction ("glass", "bar", Core.number (g, "bar", Core.number (g, "opacity")), 0.3, 1)}),
                Ui.row ("Notification opacity", "Usually more solid",
                        {Ui.fraction ("glass", "notifications", Core.number (g, "notifications"), 0.5, 1)}),
                Ui.disclosure ("Advanced", "Blur radius and passes", {
                    Ui.row ("Blur radius", null, {Ui.spin ("glass", "blur_size", Core.get (g, "blur_size"), 0, 30)}),
                    Ui.row ("Blur passes", "More passes: smoother, stronger blur",
                            {Ui.spin ("glass", "blur_passes", Core.get (g, "blur_passes"), 1, 6)})
                }, "glass")
            })
        });
    }

    /* ~ and ~/… under the home folder. */
    string expanduser (string p) {
        if (p == "~")
            return Environment.get_home_dir ();
        return p.has_prefix ("~/") ? Path.build_filename (Environment.get_home_dir (), p.substring (2)) : p;
    }
}
