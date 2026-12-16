#!/usr/bin/env -S python3 -B
"""Draw the hyppuccin images from the active rice theme: the boot splash
(plymouth/rice/*.png) and the lock screen's mug (hypr/lock-mug.png, the bar's mug).

`rice apply` renders rice.script and rice.plymouth from their templates and runs
this when they change; `rice plymouth` runs it and prints the install commands.
Images are SVG drawn here and rasterised with rsvg-convert, at 1:1 pixel size.
"""
import importlib.util
import math
import re
import subprocess
import sys
from importlib.machinery import SourceFileLoader
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "rice"
sys.dont_write_bytecode = True   # loading rice leaves no __pycache__ behind
_loader = SourceFileLoader("rice", str(HERE.parent / "rice"))   # the rice CLI, as a module
rice = importlib.util.module_from_spec(importlib.util.spec_from_loader("rice", _loader))
_loader.exec_module(rice)

LOGO_W, LOGO_H = 240, 196   # px, the hyppuccin mark: mug + wordmark
DOTS = 7              # spinner: a wave of palette-coloured dots
DOT, GAP = 10, 8      # px, dot diameter and spacing
WAVE = 12             # px, how high a dot rises at the crest
SPIN_FRAMES = 72      # one frame per refresh (50 Hz) → one wave every ~1.4 s
ENTRY_W, ENTRY_H = 300, 44
LOCK_MUG = HERE.parent / "hypr/lock-mug.png"   # the lock screen's mug
LOCK_MUG_H = 96       # px, its height on the lock screen
LOCK_MUG_W = LOCK_MUG_H * 12 / 13   # px, its width: hyprlock.conf.tmpl sizes it by this side
BAR_MUG = HERE.parent / "waybar/mug.svg"   # the bar's mug, drawn by `rice apply` from mug.svg.tmpl
BAR_MUG_EXTENT = 2, 1.4, 17.75, 16.5   # its drawing on its 18-unit grid: x0, y0, x1, y1 (the handle's line included)


def draw(path, w, h, body):
    """A w×h PNG of the SVG body, pixel for pixel."""
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">{body}</svg>'
    subprocess.run(["rsvg-convert", "-w", str(w), "-h", str(h), "-o", str(path)],
                   input=svg.encode(), check=True)


def mug(c, mx):
    """The hyppuccin mug, centred on x = mx: three wisps of steam in palette
    hues (y 10–62), the mug in the accent colour with a latte-art heart, and a
    saucer (down to y 134)."""
    steam = "".join(
        f'<path d="M{x},62 c-9,-9 9,-17 0,-26 c-9,-9 9,-17 0,-26" fill="none" '
        f'stroke="{col}" stroke-width="5" stroke-linecap="round"/>'
        for x, col in ((mx - 18, c.magenta), (mx, c.red), (mx + 18, c.teal)))
    return steam + (
        f'<path d="M{mx-38},70 H{mx+38} V102 Q{mx+38},124 {mx+16},124 H{mx-16} '
        f'Q{mx-38},124 {mx-38},102 Z" fill="{c.accent}"/>'
        f'<path d="M{mx+37},80 h6 a12,12 0 0 1 0,24 h-6" fill="none" stroke="{c.accent}" stroke-width="7"/>'
        f'<rect x="{mx-50}" y="128" width="100" height="6" rx="3" fill="{c.accent_hi}"/>'
        f'<path transform="translate({mx},97)" d="M0,9 C-14,0 -10,-11 -4,-11 C-1,-11 0,-8 0,-7 '
        f'C0,-8 1,-11 4,-11 C10,-11 14,0 0,9 Z" fill="{c.crust}"/>')


def logo(c, font):
    """The boot splash mark: the mug over a gradient "hyppuccin" wordmark."""
    mx = LOGO_W / 2
    word = (f'<defs><linearGradient id="g" x1="0" x2="1" y1="0" y2="0">'
            f'<stop offset="0" stop-color="{c.magenta}"/><stop offset="0.5" stop-color="{c.accent}"/>'
            f'<stop offset="1" stop-color="{c.teal}"/></linearGradient></defs>'
            f'<text x="{mx}" y="182" text-anchor="middle" font-family="{font}" font-size="34" '
            f'font-weight="bold" letter-spacing="1" fill="url(#g)">hyppuccin</text>')
    draw(OUT / "logo.png", LOGO_W, LOGO_H, word + mug(c, mx))


def lock_mug():
    """The lock screen's mug (hypr/hyprlock.conf.tmpl): the bar's drawing, a magenta
    heart over an accent cup, not the boot splash's, as the lock screen isn't an
    illustration (DESIGN.md → Exceptions). It fills the picture's width and stands on
    its bottom edge, just above the clock."""
    out_w, out_h = round(2 * LOCK_MUG_W), 2 * LOCK_MUG_H   # drawn at 2× and scaled down by hyprlock: crisp
    x0, _y0, x1, y1 = BAR_MUG_EXTENT
    pad = 0.1                           # grid units: room for the edges' smoothing
    w = x1 - x0 + 2 * pad
    h = w * out_h / out_w
    shapes = re.search(r"<svg[^>]*>(.*)</svg>", BAR_MUG.read_text(), re.S)[1]
    body = (f'<svg viewBox="{x0 - pad:.3f} {y1 + pad - h:.3f} {w:.3f} {h:.3f}" '
            f'width="{out_w}" height="{out_h}">{shapes}</svg>')
    draw(LOCK_MUG, out_w, out_h, body)


def spinner(c):
    """A row of dots in palette hues; a wave runs through them, lifting and
    brightening each in turn. Frames loop seamlessly."""
    hues = [c.red, c.yellow_hi, c.yellow, c.green, c.teal, c.accent, c.magenta][:DOTS]
    w = DOTS * DOT + (DOTS - 1) * GAP
    h = DOT + WAVE + 2
    for f in range(SPIN_FRAMES):
        t = 2 * math.pi * f / SPIN_FRAMES
        dots = []
        for i, col in enumerate(hues):
            lift = max(0.0, math.sin(t - i * 0.55)) ** 2     # 0 at rest, 1 at the crest
            x = DOT / 2 + i * (DOT + GAP)
            y = h - 1 - DOT / 2 - WAVE * lift
            dots.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="{DOT / 2}" fill="{col}" '
                        f'fill-opacity="{0.35 + 0.65 * lift:.3f}"/>')
        draw(OUT / f"spin-{f:02d}.png", w, h, "".join(dots))


def entry(c, radius):
    draw(OUT / "entry.png", ENTRY_W, ENTRY_H,
         f'<rect x="0.5" y="0.5" width="{ENTRY_W - 1}" height="{ENTRY_H - 1}" rx="{radius}" '
         f'fill="{c.field}" stroke="{c.border_hi}" stroke-width="1"/>')
    draw(OUT / "bullet.png", 10, 10, f'<circle cx="5" cy="5" r="4" fill="{c.accent}"/>')


def main():
    if sys.argv[1:] in (["-h"], ["--help"]):   # before anything is drawn
        print("plymouth/build.py draws the boot splash and the lock screen's mug from the active theme.\n"
              "It takes no arguments.")
        sys.exit(0)
    if sys.argv[1:]:
        print("build.py: it takes no arguments. See plymouth/build.py --help.", file=sys.stderr)
        sys.exit(2)
    ctx = rice.context()
    OUT.mkdir(exist_ok=True)
    for old in OUT.glob("*.png"):
        old.unlink()
    logo(ctx["c"], ctx["font"].ui)
    spinner(ctx["c"])
    entry(ctx["c"], ctx["shape"].radius)
    lock_mug()
    print(f"plymouth: drew {len(list(OUT.glob('*.png')))} images ({ctx['theme']})")


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.CalledProcessError) as e:   # rsvg-convert missing, or it failed
        print(f"plymouth: couldn't draw the images ({e}). rsvg-convert comes with the librsvg "
              "package: check that it's installed.", file=sys.stderr)
        sys.exit(1)
