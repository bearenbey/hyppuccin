"""Shared theme maths for tools/make-themes.py and Settings → Theme maker.

A theme file fills ~40 colour roles (see themes/catppuccin-mocha.toml). Most of them
are in-between shades, so a theme can be made from ten seed colours: derive() mixes
the rest, render() writes the .toml text with the same order and comments as Mocha.
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
THEMES = ROOT / "themes"
BLACK, WHITE = "#000000", "#ffffff"
MADE_MARK = "# Made with Settings → Theme maker"

# (seed, label, what it's for), in the order the theme maker shows them
SEEDS = [
    ("base", "Background", "Windows, bar, menus, terminal"),
    ("fg", "Text", "Main text; fainter shades are mixed towards the background"),
    ("accent", "Accent", "Selections, active workspace, buttons, terminal blue"),
    ("red", "Red", "Errors, critical, destructive buttons"),
    ("orange", "Orange", "Terminal bright yellow"),
    ("yellow", "Yellow", "Warnings, night light"),
    ("green", "Green", "OK, charging"),
    ("cyan", "Cyan", "Status icons, links, terminal cyan"),
    ("blue", "Blue", "Graphs"),
    ("magenta", "Magenta", "Terminal magenta, tiling colours"),
]


def rgb(x):
    x = x.lstrip("#")
    return [int(x[i:i + 2], 16) for i in (0, 2, 4)]


def mix(a, b, t):
    """a moved towards b by t (0..1)."""
    a, b = rgb(a), rgb(b)
    return "#" + "".join(f"{round(a[i] + (b[i] - a[i]) * t):02x}" for i in range(3))


def luminance(c):
    def ch(v):
        v /= 255
        return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (ch(v) for v in rgb(c))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def is_light(base):
    return luminance(base) > 0.4


def derive(s):
    """All colour roles from the seeds in SEEDS. Light or dark follows the background."""
    base, fg, acc = s["base"], s["fg"], s["accent"]
    light = is_light(base)
    ink = BLACK if light else WHITE     # where "stronger" text and bright hues go
    deep = mix(base, BLACK, 0.1 if light else 0.4)

    def tone(t):                        # background → text
        return mix(base, fg, t)
    # light themes: faint text a step stronger, or it vanishes on a pale bar
    m, o, c, sub = (0.5, 0.58, 0.68, 0.82) if light else (0.43, 0.53, 0.64, 0.78)
    return {
        "shadow": mix(fg, BLACK, 0.3) if light else mix(base, BLACK, 0.55),
        "crust": deep, "field": mix(base, BLACK, 0.05 if light else 0.2),
        "sidebar": mix(base, BLACK, 0.03 if light else 0.1), "base": base,
        "header": tone(0.04), "hover": tone(0.08), "border": tone(0.13), "surface": tone(0.18),
        "selection": mix(base, acc, 0.18 if light else 0.22), "border_hi": tone(0.22), "black_hi": tone(0.3),
        "overlay": tone(o), "muted": tone(m), "comment": tone(c), "subtle": tone(sub), "fg": fg,
        "bright": mix(fg, ink, 0.35 if not light else 0.3), "white": mix(fg, ink, 0.75 if not light else 0.6),
        "accent": acc, "accent_hi": mix(acc, ink, 0.25 if not light else 0.2),
        "accent_bg": mix(base, acc, 0.3 if light else 0.35), "accent_dim": mix(base, acc, 0.2 if light else 0.25),
        "critical_bg": mix(base, s["red"], 0.08), "urgent_bg": mix(base, s["red"], 0.14),
        "teal": s["cyan"], "yellow": s["yellow"], "yellow_hi": s["orange"],
        "green": s["green"], "green_hi": mix(s["green"], ink, 0.2),
        "blue": s["blue"], "blue_hi": mix(s["blue"], ink, 0.25),
        "magenta": s["magenta"], "magenta_hi": mix(s["magenta"], ink, 0.2),
        "cyan": s["cyan"], "cyan_hi": mix(s["cyan"], ink, 0.2),
        "red": s["red"], "red_hi": mix(s["red"], ink, 0.2), "red_dark": mix(s["red"], BLACK, 0.15),
    }


def seeds_of(colors):
    """The seed colours of an existing theme's [colors] table."""
    pick = {"orange": "yellow_hi", "cyan": "teal"}
    return {k: colors[pick.get(k, k)] for k, _, _ in SEEDS}


def render(title, url, variant, roles, extra_head=""):
    """The .toml text: Mocha's layout and comments with these colours."""
    body = (THEMES / "catppuccin-mocha.toml").read_text().split("[colors]", 1)[1]
    body = re.sub(r'^([a-z_]+)(\s*=\s*)"#[0-9a-fA-F]{6}"',
                  lambda m: f'{m.group(1)}{m.group(2)}"{roles[m.group(1)]}"', body, flags=re.M)
    body = re.sub(r"#\s+[A-Z][a-z]+[0-9]?: ", "# ", body)   # Mocha's palette names ("Surface0: ")
    if variant == "light":
        body = body.replace("darkest → lightest", "deepest → most raised (light theme: recessed = darker)")
        body = body.replace("dimmest → brightest", "faintest → strongest")
    head = f"# {title}" + (f" — {url}" if url else "") + "\n"
    head += extra_head
    head += ("# Colour roles are the same in every theme; each app's module maps them to its own settings.\n"
             "# What each role means: DESIGN.md → Colour.\n"
             "# Values don't have to be unique.\n\n")
    head += f'variant = "{variant}"   # dark | light: GTK/Qt colour scheme and icon set follow it\n\n'
    return head + "[colors]" + body


def slug(name):
    return re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")


def user_made(name):
    """True for themes saved by the theme maker (those it may replace or delete)."""
    p = THEMES / f"{name}.toml"
    try:
        return MADE_MARK in p.read_text()[:400]
    except OSError:
        return False
