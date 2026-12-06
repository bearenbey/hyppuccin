"""Theme maker: a theme from ten colours, previewed, saved as themes/<name>.toml
(tools/themekit.py mixes the other roles, like tools/make-themes.py)."""
import math
import re
import tomllib

import themekit as TK
from gi.repository import Gdk
from panel import FONT_UI, RADIUS, S, M, Gtk, hbox, label, vbox

from core import THEMES, lead, switch_theme, theme_names
from ui import dropdown, group, main_action, message, page, pill, row, value


def theme_colors(name):
    try:
        with open(THEMES / f"{name}.toml", "rb") as f:
            return tomllib.load(f).get("colors", {})
    except (OSError, tomllib.TOMLDecodeError):
        return {}


def hex_rgba(hexstr):
    c = Gdk.RGBA()
    c.parse(hexstr)
    return c


def rgba_hex(c):
    return "#" + "".join(f"{round(v * 255):02x}" for v in (c.red, c.green, c.blue))


def draw_preview(r, cr, w, h, font):
    """A small desktop in the derived roles: bar, a window with text levels, a
    selected row, an accent button, terminal colours. A picture, so its numbers are
    own sizes (DESIGN.md → Exceptions: theme previews), drawn to fit its 250 px."""
    def col(name, a=1.0):
        x = TK.rgb(r[name])
        cr.set_source_rgba(x[0] / 255, x[1] / 255, x[2] / 255, a)

    def rect(x, y, rw, rh, rad=RADIUS):
        rad = min(rad, rh / 2, rw / 2)
        cr.new_sub_path()
        cr.arc(x + rw - rad, y + rad, rad, -math.pi / 2, 0)
        cr.arc(x + rw - rad, y + rh - rad, rad, 0, math.pi / 2)
        cr.arc(x + rad, y + rh - rad, rad, math.pi / 2, math.pi)
        cr.arc(x + rad, y + rad, rad, math.pi, 3 * math.pi / 2)
        cr.close_path()

    def text(x, y, t, name, size=12, bold=False):
        col(name)
        cr.select_font_face(font, 0, 1 if bold else 0)
        cr.set_font_size(size)
        cr.move_to(x, y)
        cr.show_text(t)

    col("crust"); cr.rectangle(0, 0, w, h); cr.fill()
    # bar
    rect(10, 10, w - 20, 30); col("base"); cr.fill_preserve(); col("border"); cr.set_line_width(1); cr.stroke()
    rect(22, 16, 26, 18); col("accent"); cr.fill()
    text(31, 29, "1", "crust", 11, True)
    for i, n in enumerate("234"):
        text(60 + i * 18, 29, n, "muted", 11)
    text(w / 2 - 28, 29, "12:34", "fg", 12, True)
    for i, hue in enumerate(("teal", "green", "yellow", "red", "magenta")):
        cr.arc(w - 120 + i * 20, 25, 5, 0, 2 * math.pi); col(hue); cr.fill()
    # window
    wx, wy, ww, wh = 10, 52, w - 20, h - 62
    rect(wx, wy, ww, wh); col("base"); cr.fill_preserve(); col("border_hi"); cr.stroke()
    cr.rectangle(wx + 1, wy + 1, ww - 2, 26); col("header"); cr.fill()
    text(wx + 12, wy + 18, "Window title", "bright", 12, True)
    text(wx + 12, wy + 48, "Main text: the quick brown fox", "fg", 13)
    text(wx + 12, wy + 68, "Secondary text", "subtle", 12)
    text(wx + 140, wy + 68, "comment", "comment", 12)
    text(wx + 220, wy + 68, "faint / inactive", "muted", 12)
    rect(wx + 8, wy + 80, ww / 2 - 16, 24); col("selection"); cr.fill()
    text(wx + 16, wy + 96, "Selected row", "fg", 12)
    rect(wx + 8, wy + 110, ww / 2 - 16, 24); col("hover"); cr.fill()
    text(wx + 16, wy + 126, "Hovered row", "fg", 12)
    rect(wx + 8, wy + 140, 90, 26); col("accent"); cr.fill()
    text(wx + 22, wy + 158, "Button", "crust", 12, True)
    rect(wx + 106, wy + 140, 90, 26); col("field"); cr.fill_preserve(); col("border"); cr.stroke()
    text(wx + 114, wy + 158, "Search…", "muted", 12)
    # terminal palette
    tx = wx + ww / 2 + 8
    rect(tx, wy + 80, ww / 2 - 16, wh - 92); col("crust"); cr.fill()
    names = ("red", "green", "yellow", "accent", "magenta", "cyan", "subtle", "red_hi", "green_hi",
             "yellow_hi", "accent_hi", "magenta_hi", "cyan_hi", "fg")
    for i, n in enumerate(names):
        cx, cy = tx + 14 + (i % 7) * 22, wy + 98 + (i // 7) * 22
        cr.arc(cx, cy, 7, 0, 2 * math.pi); col(n); cr.fill()
    text(tx + 10, wy + 160, "$ ls ~/rice", "fg", 12)


def theme_maker_page(win):
    L = lead()
    st = {"seeds": TK.seeds_of(theme_colors(L["theme"])), "from": L["theme"]}
    buttons, entries = {}, {}
    status = label("", "hint", wrap=True)   # what Save will do
    warn = label("", "note", wrap=True)   # what's hard to read in these colours
    kind = value("")
    area = Gtk.DrawingArea(content_height=250, hexpand=True)   # own size: a picture (the theme on a small desktop)
    area.add_css_class("preview")
    area.set_overflow(Gtk.Overflow.HIDDEN)   # the picture keeps inside the frame's rounded corners
    area.set_draw_func(lambda _a, cr, w, h: draw_preview(TK.derive(st["seeds"]), cr, w, h, FONT_UI))
    name = Gtk.Entry(placeholder_text="My theme", width_chars=22)
    line, say = message(xalign=0)   # under Start: a deleted theme's Undo
    saved, say_saved = message(xalign=0)   # under Save: how saving went

    def update():
        s = st["seeds"]
        kind.set_label("Light theme" if TK.is_light(s["base"]) else "Dark theme")
        r = TK.derive(s)
        notes = []
        if TK.contrast(s["fg"], s["base"]) < 4.5:
            notes.append(f"Text on background is hard to read (contrast {TK.contrast(s['fg'], s['base']):.1f}, aim for 4.5+).")
        if TK.contrast(r["crust"], s["accent"]) < 3:
            notes.append("Text on accent buttons is faint: try a darker or lighter accent.")
        warn.set_label(" ".join(notes))
        warn.set_visible(bool(notes))
        area.queue_draw()
        slugged = TK.slug(name.get_text())
        if slugged and (THEMES / f"{slugged}.toml").exists():
            status.set_label(f"Replaces your theme “{slugged}”." if TK.user_made(slugged)
                             else f"“{slugged}” is a bundled theme: choose another name.")
        else:
            status.set_label(f"Saves themes/{slugged}.toml" if slugged else "Give it a name to save it.")

    def set_seed(key, hexstr, from_entry=False):
        st["seeds"][key] = hexstr
        if not from_entry and entries[key].get_text() != hexstr:
            entries[key].set_text(hexstr)
        if from_entry:
            buttons[key].set_rgba(hex_rgba(hexstr))
        update()

    def color_row(key, title, sub):
        b = Gtk.ColorDialogButton(dialog=Gtk.ColorDialog(with_alpha=False))
        b.set_rgba(hex_rgba(st["seeds"][key]))
        b.connect("notify::rgba", lambda w, _p: set_seed(key, rgba_hex(w.get_rgba())))
        e = Gtk.Entry(text=st["seeds"][key], width_chars=8, max_length=7)
        e.add_css_class("swatch-hex")

        def typed(w):
            t = w.get_text().strip()
            t = t if t.startswith("#") else "#" + t
            if re.fullmatch(r"#[0-9a-fA-F]{6}", t) and t.lower() != st["seeds"][key]:
                set_seed(key, t.lower(), from_entry=True)
        e.connect("changed", typed)
        buttons[key], entries[key] = b, e
        return row(title, sub, e, b)

    def start_from(theme):
        st["from"] = theme
        for k, v in TK.seeds_of(theme_colors(theme)).items():
            st["seeds"][k] = v
            buttons[k].set_rgba(hex_rgba(v))
            entries[k].set_text(v)
        delete_btn.set_visible(TK.user_made(theme) and theme != L["theme"])
        update()

    def save_theme(use):
        say("")
        say_saved("")
        title = name.get_text().strip()
        slugged = TK.slug(title)
        if not slugged:
            say_saved("Give the theme a name first.", bad=True)
            return
        path = THEMES / f"{slugged}.toml"
        if path.exists() and not TK.user_made(slugged):
            say_saved(f"“{slugged}” is a bundled theme: choose another name.", bad=True)
            return
        variant = "light" if TK.is_light(st["seeds"]["base"]) else "dark"
        try:
            path.write_text(TK.render(title, "", variant, TK.derive(st["seeds"]), extra_head=TK.MADE_MARK + "\n"))
        except OSError as e:
            say_saved(f"Not saved: {e}", bad=True)
            return
        win.forget("appearance")   # its theme list
        if use or slugged == lead()["theme"]:   # saved over the theme in use: the desktop redraws
            switch_theme(win, slugged, "thememaker")
        else:
            show_from(slugged)   # this page's own list has it too (and Delete), the line under Save follows
            say_saved(f"\U000F012C  Saved {slugged}.")

    def show_from(theme):
        """The theme list again (a theme was deleted or put back), starting from theme."""
        pick.remove(pick.get_last_child())
        pick.append(dropdown(theme_names(), theme, start_from, search=True, em=20))
        win.forget("appearance")   # its theme list
        start_from(theme)

    def delete_theme():
        theme = st["from"]
        if not TK.user_made(theme) or theme == lead()["theme"]:
            return
        path = THEMES / f"{theme}.toml"
        say_saved("")
        try:
            text = path.read_text()
            path.unlink()
        except OSError as e:
            say(f"Not deleted: {e}", bad=True)
            return
        show_from(lead()["theme"])
        say(f"\U000F012C  Deleted {theme}.", undo=lambda: put_back(path, text, theme))

    def put_back(path, text, theme):
        path.write_text(text)
        show_from(theme)
        return f"\U000F012C  {theme} is back."

    delete_btn = pill("Delete this theme", delete_theme)
    delete_btn.set_visible(TK.user_made(st["from"]) and st["from"] != L["theme"])
    pick = hbox(delete_btn, dropdown(theme_names(), st["from"], start_from, search=True, em=20), spacing=S)
    name.connect("changed", lambda _e: update())
    name.connect("activate", lambda _e: save_theme(False))   # Enter saves it
    color_rows = [color_row(k, t, sub) for k, t, sub in TK.SEEDS]
    update()
    return page(
        "Theme maker", "Pick ten colours, and every other shade is mixed from them, as in the bundled themes.",
        group("Start",
              row("Start from", "Loads that theme's main colours", pick),
              row("Name", None, name),
              row("Style", "Follows the background colour", kind)),
        line,
        group("Preview", vbox(area, warn, spacing=S, margin_top=S, margin_bottom=S,
                              margin_start=M, margin_end=M)),
        group("Colours", *color_rows),
        vbox(hbox(pill("Save", lambda: save_theme(False)),
                  main_action("Save and use", lambda: save_theme(True)), spacing=S),
             status, saved, spacing=S, margin_top=M),
    )
