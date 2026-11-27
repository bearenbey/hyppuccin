#!/usr/bin/env -S python3 -B
"""Draw the boot splash images (plymouth/rice/*.png) from the active rice theme.

`rice apply` renders rice.script and rice.plymouth from their templates and runs
this when they change; `rice plymouth` runs it and prints the install commands.
Images are SVG drawn here and rasterised with rsvg-convert, at 1:1 pixel size.
"""
import math
import subprocess
import sys
from importlib.machinery import SourceFileLoader
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "rice"
rice = SourceFileLoader("rice", str(HERE.parent / "rice")).load_module()

LOGO_SVG = Path("/usr/share/pixmaps/archlinux-logo.svg")
LOGO_H = 104          # px, height of the Arch mark
SPIN = 40             # px, spinner box
SPIN_FRAMES = 72      # one frame per refresh (50 Hz) → ~0.7 turns a second
ENTRY_W, ENTRY_H = 300, 44


def png(name, svg, w, h):
    subprocess.run(["rsvg-convert", "-w", str(w), "-h", str(h), "-o", str(OUT / name)],
                   input=svg.encode(), check=True)


def svg(w, h, body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">{body}</svg>'


def logo(c):
    # The mark is the first (even-odd) path of the packaged logo; the ™ paths are dropped.
    text = LOGO_SVG.read_text()
    start = text.index('<path d="') + len('<path d="')
    d = text[start:text.index('"', start)]
    # its bounding box inside the 256×256 viewBox
    x0, y0, x1, y1 = 11.6, 12.07, 244.4, 237.0
    w = round(LOGO_H * (x1 - x0) / (y1 - y0))
    png("logo.png", svg(w, LOGO_H,
        f'<svg viewBox="{x0} {y0} {x1 - x0} {y1 - y0}" width="{w}" height="{LOGO_H}">'
        f'<path d="{d}" fill="{c.accent}" fill-rule="evenodd"/></svg>'), w, LOGO_H)


def spinner(c):
    r, sw = SPIN / 2 - 2.5, 3.5
    cx = cy = SPIN / 2
    track = f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="none" stroke="{c.border}" stroke-width="{sw}"/>'
    steps, sweep = 30, 130   # comet: 30 segments over 130°, fading towards the tail
    for f in range(SPIN_FRAMES):
        head = 360 * f / SPIN_FRAMES - 90
        segs = []
        for i in range(steps):
            a0 = math.radians(head - sweep * (i + 1) / steps)
            a1 = math.radians(head - sweep * i / steps)
            op = (1 - i / steps) ** 1.3
            p0 = (cx + r * math.cos(a0), cy + r * math.sin(a0))
            p1 = (cx + r * math.cos(a1), cy + r * math.sin(a1))
            cap = ' stroke-linecap="round"' if i == 0 else ""
            segs.append(f'<path d="M{p0[0]:.3f},{p0[1]:.3f} A{r},{r} 0 0 1 {p1[0]:.3f},{p1[1]:.3f}" '
                        f'fill="none" stroke="{c.accent}" stroke-opacity="{op:.3f}" stroke-width="{sw}"{cap}/>')
        png(f"spin-{f:02d}.png", svg(SPIN, SPIN, track + "".join(reversed(segs))), SPIN, SPIN)


def entry(c, radius):
    png("entry.png", svg(ENTRY_W, ENTRY_H,
        f'<rect x="0.5" y="0.5" width="{ENTRY_W - 1}" height="{ENTRY_H - 1}" rx="{radius}" '
        f'fill="{c.field}" stroke="{c.border_hi}" stroke-width="1"/>'), ENTRY_W, ENTRY_H)
    png("bullet.png", svg(10, 10, f'<circle cx="5" cy="5" r="4" fill="{c.accent}"/>'), 10, 10)


def main():
    ctx = rice.context()
    OUT.mkdir(exist_ok=True)
    for old in OUT.glob("*.png"):
        old.unlink()
    logo(ctx["c"])
    spinner(ctx["c"])
    entry(ctx["c"], ctx["shape"].radius)
    print(f"plymouth: drew {len(list(OUT.glob('*.png')))} images ({ctx['theme']})")


if __name__ == "__main__":
    sys.exit(main())
