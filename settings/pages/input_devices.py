"""Input devices: keyboard layouts and keys, all mice, your mice (pages/mice.py), the
cursor theme and the touchpad (rice.toml [input])."""
import json
import re
import struct
from pathlib import Path

from gi.repository import Gdk
from panel import S, GLib, Gtk, button, hbox, label, sh, vbox

from core import DATA_HOME, HOME, lead, read_text, save
from pages.mice import SPEED_SUB, accel_switch, mice_group, speed_slider
from ui import choice, clear, dropdown, group, in_place, message, number_slider, page, reuse, row, spin, toggle

XKB_LIST = Path("/usr/share/X11/xkb/rules/base.lst")
LAYOUT_SWITCHES = [("grp:alt_shift_toggle", "Alt+Shift"), ("grp:ctrl_shift_toggle", "Ctrl+Shift"),
                   ("grp:caps_toggle", "Caps Lock"), ("grp:toggle", "Right Alt"),
                   ("grp:shifts_toggle", "Both Shift keys"), ("", "No shortcut (only the bar/Settings)")]
CAPS_MODES = [("", "Caps Lock"), ("caps:escape", "Escape"), ("ctrl:nocaps", "Another Ctrl"), ("caps:none", "Nothing")]
ICON_DIRS = (DATA_HOME / "icons", HOME / ".icons", Path("/usr/share/icons"))   # first one wins
# the cursor preview: arrow, link, text, busy, move (each by its usual names)
PREVIEW_CURSORS = (("left_ptr", "default"), ("pointer", "hand2", "hand1"), ("xterm", "text"),
                   ("watch", "wait"), ("fleur", "move", "grabbing"))
XCURSOR_IMAGE = 0xFFFD_0002   # an Xcursor file's image chunk type (not a colour)


def xkb_layouts():
    """[(code, description)]: "us" → English (US), "tr:f" → Turkish (F), from xkeyboard-config."""
    out, section = [], None
    try:
        lines = XKB_LIST.read_text(errors="replace").splitlines()
    except OSError:
        return [("us", "English (US)")]
    for line in lines:
        if line.startswith("! "):
            section = line[2:].strip()
            continue
        if not line.strip():
            continue
        if section == "layout":
            code, desc = line.split(None, 1)
            out.append((code, desc.strip()))
        elif section == "variant":
            code, rest = line.split(None, 1)
            lay, _, desc = rest.partition(":")
            out.append((f"{lay.strip()}:{code}", desc.strip()))
    return sorted(out, key=lambda x: x[1].lower())


def has_touchpad():
    try:
        d = json.loads(sh("hyprctl", "devices", "-j", wait=True) or "{}")
    except ValueError:
        return False
    return any("touchpad" in m.get("name", "") for m in d.get("mice", []))


# ── the cursor theme ──

def cursor_themes():
    """{folder: (name, path)} of the installed cursor themes: Xcursor ones (a cursors/
    folder) and hyprcursor ones (a manifest)."""
    out = {}
    for base in ICON_DIRS:
        for d in sorted(base.glob("*/")) if base.is_dir() else ():
            if d.name == "default" or d.name in out:
                continue
            if (d / "cursors").is_dir() or (d / "manifest.hl").exists() or (d / "manifest.toml").exists():
                m = re.search(r"^Name=(.+)$", read_text(d / "index.theme"), re.M)
                out[d.name] = (m.group(1).strip() if m else d.name, d)
    return out


def xcursor_image(path, size=32):   # own size: a picture (the cursor as its file draws it)
    """The frame nearest `size` px of an Xcursor file as a texture, or None. The format:
    "Xcur", header size, version, a table of (type, nominal size, offset); an image chunk
    is a 36-byte header (width, height at 16 and 20) and then premultiplied ARGB pixels."""
    try:
        data = Path(path).read_bytes()
        if data[:4] != b"Xcur":
            return None
        hsize, _ver, ntoc = struct.unpack_from("<III", data, 4)
        images = [struct.unpack_from("<III", data, hsize + 12 * n) for n in range(ntoc)]
        images = [(sub, pos) for kind, sub, pos in images if kind == XCURSOR_IMAGE]
        _sub, pos = min(images, key=lambda im: abs(im[0] - size))
        w, h = struct.unpack_from("<II", data, pos + 16)
        pixels = data[pos + 36:pos + 36 + w * h * 4]
        if len(pixels) != w * h * 4:
            return None
    except (OSError, struct.error, ValueError):
        return None
    return Gdk.MemoryTexture.new(w, h, Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED, GLib.Bytes.new(pixels), w * 4)


def cursor_preview(theme_dir):
    """The theme's arrow, link, text, busy and move cursors side by side."""
    pics = []
    for names in PREVIEW_CURSORS:
        tex = next((t for n in names if (t := xcursor_image(theme_dir / "cursors" / n))), None)
        if tex:
            pic = Gtk.Picture.new_for_paintable(tex)
            pic.set_can_shrink(False)
            pics.append(pic)
    return hbox(*pics, spacing=S) if pics else label("no preview: a hyprcursor-only theme", "muted")


def cursor_group(i):
    """The cursor theme, previewed."""
    themes = cursor_themes()
    state = {"theme": i.get("cursor_theme", "Adwaita")}
    names = sorted(themes, key=lambda k: themes[k][0].lower())
    if state["theme"] not in themes:
        names.insert(0, state["theme"])   # set in rice.toml but not installed (any more)
    preview = vbox()

    def show(name):
        clear(preview)
        preview.append(cursor_preview(themes[name][1]) if name in themes else label("not installed", "muted"))

    def pick(name):
        if name != state["theme"]:
            state["theme"] = name
            show(name)
            save("input", "cursor_theme", name)
    show(state["theme"])
    shown = [themes[n][0] if n in themes else n for n in names]
    shown = [f"{s} ({n})" if shown.count(s) > 1 else s for s, n in zip(shown, names, strict=True)]   # two "Adwaita"s
    return group("Cursor", row("Theme", "GTK4 apps follow at once, others when restarted. The size is in Accessibility",
                               preview, dropdown(names, state["theme"], pick, names=shown, search=True, em=15)))


# ── the page ──

def layouts_group(i):
    """The keyboard layouts (the first is the default) and the shortcut that switches them."""
    known = xkb_layouts()
    names = dict(known)
    # gone_at: where a removed layout was, while its Undo line shows there
    state = {"layouts": list(i.get("layouts", ["us"])), "gone_at": None}
    lay_box = vbox()
    line, say = message(xalign=0)
    gone_row = in_place(line)

    def set_layouts(new, gone_at=None):
        state["layouts"], state["gone_at"] = new, gone_at
        save("input", "layouts", new)
        add_dd.set_selected(0)
        if gone_at is None:
            say("")
        draw_layouts()

    def remove(code):
        before = state["layouts"]
        say(f"\U000F012C  Removed {names.get(code, code)}.", undo=lambda: set_layouts(before))
        set_layouts([x for x in before if x != code], gone_at=before.index(code))

    def add_layout(code):
        if code and code not in state["layouts"]:
            set_layouts(state["layouts"] + [code])

    def draw_layouts():
        clear(lay_box)
        ls = state["layouts"]
        rows = []
        for n, code in enumerate(ls):
            rows.append(row(
                names.get(code, code), ("default · " if n == 0 else "") + code,
                button("\U000F0737", lambda c=code: set_layouts([c] + [x for x in ls if x != c]),
                       tooltip="Make it the default") if n > 0 else None,
                button("\U000F0156", lambda c=code: remove(c), tooltip="Remove") if len(ls) > 1 else None,
                icon="\U000F030C", active=n == 0))
        if state["gone_at"] is not None:
            rows.insert(state["gone_at"], reuse(gone_row))
        for r in rows:
            lay_box.append(r)
        lay_box.append(row("Add a layout", "Type to search, e.g. “turkish” or “german”", add_dd))
        switch_row.set_visible(len(ls) > 1)

    add_dd = dropdown(["", *(c for c, _ in known)], "", add_layout, names=["Choose…"] + [f"{d}  ({c})" for c, d in known],
                      search=True, em=23)
    switch_row = row("Switch layouts with", None,
                     choice("input", "switch", LAYOUT_SWITCHES, i.get("switch", "grp:alt_shift_toggle")))
    draw_layouts()
    return group("Keyboard layouts", lay_box, switch_row)


def input_page(_win):
    i = lead().get("input", {})
    tp = i.get("touchpad", {})
    layouts = layouts_group(i)

    test = Gtk.Entry(placeholder_text="Type here to try the keyboard", hexpand=True)
    keyboard = group("Keyboard",
                     row("Caps Lock key works as", None, choice("input", "caps", CAPS_MODES, i.get("caps", ""))),
                     row("Delay before a held key repeats", "ms",
                         spin("input", "repeat_delay", i.get("repeat_delay", 600), 150, 1500, 50)),
                     row("Repeat speed", "keys per second", spin("input", "repeat_rate", i.get("repeat_rate", 25), 5, 80)),
                     row("Num Lock on at login", None, toggle("input", "numlock", i.get("numlock", False))),
                     row("Try it", None, test))

    mouse = group("All mice",
                  row("Pointer speed", SPEED_SUB,
                      speed_slider(i.get("sensitivity", 0.0), lambda v: save("input", "sensitivity", v))),
                  row("Pointer acceleration", "Off: the pointer moves exactly as far as the mouse (gaming)",
                      accel_switch(i.get("accel", "adaptive"), lambda a: save("input", "accel", a))),
                  row("Left-handed", "Swap the left and right buttons",
                      toggle("input", "left_handed", i.get("left_handed", False))),
                  row("Natural scrolling", "The wheel moves the content, like on a phone",
                      toggle("input", "natural_scroll", i.get("natural_scroll", False))))

    mice = mice_group(i)
    cursor = cursor_group(i)

    touch = None
    if has_touchpad():
        touch = group("Touchpad",
                      row("Tap to click", None, toggle("input.touchpad", "tap_to_click", tp.get("tap_to_click", True))),
                      row("Natural scrolling", "Two fingers move the content, like on a phone",
                          toggle("input.touchpad", "natural_scroll", tp.get("natural_scroll", False))),
                      row("Ignore while typing", "No stray clicks from your palms",
                          toggle("input.touchpad", "disable_while_typing", tp.get("disable_while_typing", True))),
                      row("Scroll speed", None,
                          number_slider("input.touchpad", "scroll_factor", tp.get("scroll_factor", 1.0), 0.2, 3, 0.1,
                                        10, lambda v: f"{v:.1f}×")))

    return page("Input devices", "Keyboard layouts and keys, mice and touchpad. Saved in rice.toml [input]; "
                "Hyprland reloads, so changes work right away.",
                layouts, keyboard, mouse, mice, cursor, touch)
