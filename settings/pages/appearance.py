"""Appearance: colour theme, wallpaper, fonts, shape and glass (rice.toml)."""
import os

from gi.repository import Pango
from panel import GLib, label, sh

from core import RICE, lead, run, save, switch_theme, theme_names
from ui import dropdown, fraction, group, page, pill, row, spin


def fonts(mono=False):
    out = run("fc-list", ":spacing=100" if mono else ":", "family").stdout
    return sorted({f.split(",")[0].strip() for f in out.splitlines() if f.strip()}, key=str.lower)


def font_sample(lab, family):
    lab.set_markup(f"<span font_family='{GLib.markup_escape_text(family)}'>The quick brown fox · 0123</span>")


def appearance_page(win):
    L = lead()
    wp = os.path.basename(os.path.expanduser(L["wallpaper"]["path"]))
    wp_label = label(wp, "muted", ellipsize=Pango.EllipsizeMode.MIDDLE, max_width_chars=28)

    def font_row(title, sub, key, families):
        """A font dropdown with a sample of the picked one (the current one is always listed)."""
        cur = L["font"][key]
        sample = label("", "muted")
        font_sample(sample, cur)

        def pick(family):
            font_sample(sample, family)
            save("font", key, family)
        return row(title, sub, sample, dropdown(families if cur in families else [cur, *families], cur, pick,
                                                search=True, width=240))

    def pick_theme(name):
        if name != L["theme"]:
            switch_theme(win, name, "appearance")

    g = L["glass"]
    return page(
        "Appearance", "Colours, fonts, shapes and glass for the whole desktop (rice.toml).",
        group("Theme",
              row("Colour theme", "Every app, the bar, menus, lock and login screen",
                  dropdown(theme_names(), L["theme"], pick_theme, search=True, width=220)),
              row("Make your own", "Theme maker: pick ten colours, preview, save",
                  pill("Open…", lambda: win.show_page("thememaker"))),
              row("Wallpaper", None, wp_label, pill("Choose…", lambda: sh(str(RICE), "wallpaper")))),
        group("Fonts",
              font_row("Interface", None, "ui", fonts()),
              font_row("Monospace", "Terminal, tooltips, cheatsheet", "mono", fonts(mono=True)),
              row("GTK apps", "Text size in px (16 px = 12 pt). Most GTK apps follow straight away",
                  spin("font", "gtk_size", L["font"].get("gtk_size", 16), 8, 32)),
              row("Qt apps", "Text size in px. Qt and KDE apps pick it up when restarted",
                  spin("font", "qt_size", L["font"].get("qt_size", 16), 8, 32))),
        group("Shape and spacing",
              row("Corner radius", "Windows, bar, menus, notifications, lock (px)",
                  spin("shape", "radius", L["shape"]["radius"], 0, 20)),
              row("Outline opacity", "The thin outline of windows, bar, menus and notifications: lower blends it in, so rounded corners look smoother",
                  fraction("shape", "border_opacity", L["shape"].get("border_opacity", 1), 0.2, 1)),
              row("Gaps between windows", "px; Hyprland doubles it between two windows",
                  spin("layout", "gaps_in", L["layout"]["gaps_in"], 0, 30)),
              row("Gaps to the screen edge", "px; the bar floats the same distance",
                  spin("layout", "gaps_out", L["layout"]["gaps_out"], 0, 40)),
              row("Window border", "px", spin("layout", "border_size", L["layout"]["border_size"], 0, 6))),
        group("Glass",
              row("Opacity", "Drawers, menus, tooltips, kitty: lower is more see-through",
                  fraction("glass", "opacity", g["opacity"], 0.3, 1)),
              row("Bar opacity", "The bar sits on the wallpaper: more solid keeps it the theme's colour",
                  fraction("glass", "bar", g.get("bar", g["opacity"]), 0.3, 1)),
              row("Notification opacity", "Cards pop up over anything, so usually more solid",
                  fraction("glass", "notifications", g["notifications"], 0.5, 1)),
              row("Blur radius", None, spin("glass", "blur_size", g["blur_size"], 0, 30)),
              row("Blur passes", "More passes: smoother, stronger blur",
                  spin("glass", "blur_passes", g["blur_passes"], 1, 6))),
    )
