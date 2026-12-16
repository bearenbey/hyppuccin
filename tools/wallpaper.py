#!/usr/bin/env -S python3 -B
"""wallpaper.py draws the hyppuccin wallpaper from the active rice theme.

    tools/wallpaper.py [--lofi | --space | --hacker | --hacker-clean] [--theme NAME] [OUT.png [WIDTH HEIGHT]]

Default: ~/Pictures/wallpapers/hyppuccin[-lofi|-space|-hacker[-clean]]-<theme>-4k.png at 3840x2160.
--theme NAME draws in themes/NAME.toml's colours instead of the active theme's (nothing
is switched: the desktop keeps its theme).

Default scene: a night sky over layered hills. The hyppuccin mug sits on the front hill, and
its three wisps of steam (the same hues as the boot splash) rise and spread
into ribbons across the sky. Drawn as SVG at 3840x2160 and rasterised with
rsvg-convert, so any output size stays sharp.

--lofi: a cosy desk by a rainy window at night, in the main scene's palette with
grain and a vignette: city lights and rain through the glass, a sleeping cat
and a plant on the sill, a warm desk lamp, books, a hyppuccin cassette and
the mug.

--space: a ringed planet whose rings are the steam colours, a nebula band,
a teal moon, a dense starfield and the mug floating by, trailing steam.

--hacker: digital rain and a glowing grid floor around a terminal running a
fake break-in, ACCESS GRANTED and a neofetch card with the mug as its logo.
--hacker-clean: the same scene without the terminal.
"""
import importlib.util
import math
import random
import subprocess
import sys
from importlib.machinery import SourceFileLoader
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True   # loading rice and themekit leaves no __pycache__ behind
sys.path.insert(0, str(HERE))
from themekit import mix  # noqa: E402

_loader = SourceFileLoader("rice", str(HERE.parent / "rice"))   # the rice CLI, as a module
rice = importlib.util.module_from_spec(importlib.util.spec_from_loader("rice", _loader))
_loader.exec_module(rice)

W, H = 3840, 2160         # design canvas; output is scaled from this
CX = W / 2
MUG_S = 5                 # mug scale (its splash geometry is ~100 px wide)
SAUCER_Y = 1580           # where the saucer rests


def svg(body):
    """A whole wallpaper: body on the design canvas."""
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">{body}</svg>'


def blur(fid, std, pad, ypad=None):
    """A Gaussian blur filter whose region reaches pad % (vertically ypad %) past the shape."""
    ypad = pad if ypad is None else ypad
    return (f'<filter id="{fid}" x="-{pad}%" y="-{ypad}%" width="{100 + 2 * pad}%" height="{100 + 2 * ypad}%">'
            f'<feGaussianBlur stdDeviation="{std}"/></filter>')


def grain(fid, freq, seed, alpha):
    """Fine film grain over the whole canvas (also against banding in the gradients)."""
    return (f'<filter id="{fid}" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" '
            f'baseFrequency="{freq}" numOctaves="2" seed="{seed}"/><feColorMatrix type="saturate" values="0"/>'
            f'<feComponentTransfer><feFuncA type="table" tableValues="0 {alpha}"/></feComponentTransfer></filter>')


def vignette(vid, c, start, alpha):
    """Darker corners: the theme's shadow from `start` (0 = middle) out to the edges."""
    return (f'<radialGradient id="{vid}" cx="0.5" cy="0.5" r="0.75">'
            f'<stop offset="{start}" stop-color="{c.shadow}" stop-opacity="0"/>'
            f'<stop offset="1" stop-color="{c.shadow}" stop-opacity="{alpha}"/></radialGradient>')


def steam_y(y, s):
    """Where the steam leaves a mug(c, x, y, s): y 62 of its 134-unit drawing, just above
    the rim (72 units up from the saucer's foot)."""
    return y - 134 * s + 62 * s


def wisps(x, y, cols, gap, curve, turns, width):
    """Small steam: one wisp per colour, gap apart around x, rising from y in `turns`
    S-curves of curve = (sideways, up) units."""
    a, b = curve
    rise = " ".join([f"c-{a},-{a} {a},-{b} 0,-{a + b}"] * turns)
    return "".join(f'<path d="M{x + dx},{y} {rise}" fill="none" stroke="{col}" stroke-width="{width}" '
                   f'stroke-linecap="round"/>' for dx, col in zip((-gap, 0, gap), cols, strict=True))


def hill(y0, amp, waves, bow, seed):
    """Closed path for one hill layer: a gentle bowl (rising at the edges by
    `bow`) plus a few sines, filled down to the bottom edge."""
    rnd = random.Random(seed)
    phases = [(rnd.uniform(0, math.tau), f, a) for f, a in waves]
    pts = []
    for i in range(97):
        x = W * i / 96
        u = (x - CX) / CX
        y = y0 - bow * u * u + sum(a * amp * math.sin(f * math.pi * u + p) for p, f, a in phases)
        pts.append(f"{x:.1f},{y:.1f}")
    return f"M0,{H} L" + " L".join(pts) + f" L{W},{H} Z"


def stars(c, n, seed):
    rnd = random.Random(seed)
    out = []
    for _ in range(n):
        x = rnd.uniform(0, W)
        y = H * rnd.random() ** 1.6 * 0.72          # denser near the top
        r = rnd.choice((1.6, 1.8, 2.2, 2.6, 3.2, 4.2))
        col = rnd.choice((c.fg, c.fg, c.subtle, c.accent_hi, c.magenta_hi, c.teal))
        out.append(f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{r}" fill="{col}" '
                   f'opacity="{rnd.uniform(0.25, 0.85):.2f}"/>')
    # a few bright ones with a soft halo
    for _ in range(14):
        x, y = rnd.uniform(150, W - 150), rnd.uniform(120, 1100)
        col = rnd.choice((c.yellow, c.accent_hi, c.magenta_hi, c.teal, c.fg))
        out.append(f'<circle cx="{x:.0f}" cy="{y:.0f}" r="18" fill="{col}" opacity="0.18" filter="url(#soft)"/>'
                   f'<circle cx="{x:.0f}" cy="{y:.0f}" r="4.5" fill="{col}"/>')
    return "".join(out)


def mug(c, x=CX, y=SAUCER_Y, s=MUG_S):
    """The splash mug (plymouth/build.py) without its small steam, scaled by s,
    centred on x with the saucer resting on y."""
    body, saucer = c.accent, c.accent_hi
    return (f'<g transform="translate({x},{y - 134 * s}) scale({s})">'
            f'<path d="M-38,70 H38 V102 Q38,124 16,124 H-16 Q-38,124 -38,102 Z" fill="{body}"/>'
            f'<path d="M37,80 h6 a12,12 0 0 1 0,24 h-6" fill="none" stroke="{body}" stroke-width="7"/>'
            f'<rect x="-50" y="128" width="100" height="6" rx="3" fill="{saucer}"/>'
            f'<path transform="translate(0,97)" d="M0,9 C-14,0 -10,-11 -4,-11 C-1,-11 0,-8 0,-7 '
            f'C0,-8 1,-11 4,-11 C10,-11 14,0 0,9 Z" fill="{c.crust}"/></g>')


def steam(c):
    """Three wisps leave the cup as the splash's little S-curves, then widen
    into ribbons that sweep left, up and right across the sky."""
    top = steam_y(SAUCER_Y, MUG_S) - 20     # just above the rim
    d = 18 * MUG_S
    paths = (
        (c.magenta, f"M{CX-d},{top} c-45,-45 45,-85 0,-130 c-45,-45 45,-85 0,-130 "
                    f"S{CX-260},{top-420} {CX-700},{top-480} S{CX-1500},{top-470} {CX-2050},{top-760}"),
        (c.red,     f"M{CX},{top} c-45,-45 45,-85 0,-130 c-45,-45 45,-85 0,-130 "
                    f"S{CX+40},{top-560} {CX-60},{top-760} S{CX+150},{top-1000} {CX+700},{top-1040}"),
        (c.teal,    f"M{CX+d},{top} c-45,-45 45,-85 0,-130 c-45,-45 45,-85 0,-130 "
                    f"S{CX+300},{top-400} {CX+760},{top-440} S{CX+1550},{top-560} {CX+2050},{top-820}"),
    )
    glow = "".join(f'<path d="{p}" fill="none" stroke="{col}" stroke-width="110" '
                   f'stroke-linecap="round" opacity="0.22" filter="url(#glow)"/>' for col, p in paths)
    line = "".join(f'<path d="{p}" fill="none" stroke="{col}" stroke-width="26" '
                   f'stroke-linecap="round"/>' for col, p in paths)
    return f'<g mask="url(#fade)">{glow}{line}</g>'


def wallpaper(c, font):
    sky_top, sky_bot = c.crust, mix(c.base, c.selection, 0.35)
    layers = [   # back → front: (y at centre, colour, waviness, bowl, seed)
        (1330, mix(c.selection, c.magenta, 0.18), 70, 160, 1),
        (1450, mix(c.accent_dim, c.selection, 0.35), 60, 120, 2),
        (1570, mix(c.header, c.accent_dim, 0.45), 45, 90, 3),
    ]
    hills = "".join(
        f'<path d="{hill(y, amp, ((1.3, 1), (2.7, .5), (5.1, .25)), bow, seed)}" fill="{col}"/>'
        for y, col, amp, bow, seed in layers)
    front = f'<path d="{hill(SAUCER_Y + 2, 0, (), -300, 0)}" fill="{c.field}"/>'
    fronter = f'<path d="{hill(1960, 30, ((1.7, 1), (3.3, .4)), 260, 7)}" fill="{c.crust}"/>'
    word = (f'<text x="{CX}" y="{SAUCER_Y + 230}" text-anchor="middle" font-family="{font}" '
            f'font-size="120" font-weight="bold" letter-spacing="6" fill="url(#word)">hyppuccin</text>')
    defs = (
        f'<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="{sky_top}"/><stop offset="0.75" stop-color="{sky_bot}"/></linearGradient>'
        f'<radialGradient id="halo" cx="{CX}" cy="{SAUCER_Y - 300}" r="1500" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{c.accent}" stop-opacity="0.16"/>'
        f'<stop offset="1" stop-color="{c.accent}" stop-opacity="0"/></radialGradient>'
        f'<linearGradient id="word" x1="0" x2="1"><stop offset="0" stop-color="{c.magenta}"/>'
        f'<stop offset="0.5" stop-color="{c.accent}"/><stop offset="1" stop-color="{c.teal}"/></linearGradient>'
        # ribbons fade out towards the screen edges and the bar
        f'<radialGradient id="fadeg" cx="{CX}" cy="{SAUCER_Y - 400}" r="2100" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0.35" stop-color="#fff"/><stop offset="1" stop-color="#fff" stop-opacity="0.05"/></radialGradient>'
        f'<mask id="fade" maskUnits="userSpaceOnUse" x="0" y="0" width="{W}" height="{H}">'
        f'<rect width="{W}" height="{H}" fill="url(#fadeg)"/></mask>'
        + blur("glow", 40, 20) + blur("soft", 8, 200)
        + grain("grain", 0.9, 4, 0.05)
    )
    body = (f'<defs>{defs}</defs>'
            f'<rect width="{W}" height="{H}" fill="url(#sky)"/>'
            f'<rect width="{W}" height="{H}" fill="url(#halo)"/>'
            f'{stars(c, 420, 11)}{hills}{steam(c)}{front}{mug(c)}{fronter}{word}'
            f'<rect width="{W}" height="{H}" filter="url(#grain)"/>')
    return svg(body)


# ── lo-fi room ─────────────────────────────────────────────────────────────
WIN = (1560, 220, 3480, 1480)   # window frame: x0, y0, x1, y1
DESK_Y = 1720                   # desk top


def lofi_room(c, font):
    m = lambda col, t=0.38: mix(col, c.base, t * 0.25)   # hues stay near full strength, like the main scene
    rnd = random.Random(23)
    x0, y0, x1, y1 = WIN
    fw = 40                                        # frame width
    ix0, iy0, ix1, iy1 = x0 + fw, y0 + fw, x1 - fw, y1 - fw
    frame = mix(c.header, c.accent_dim, 0.45)     # the main scene's hill colours
    warm = c.accent_hi                            # room light: the main scene's blue halo, not a yellow cast

    # ── through the window: sky, moon, two skylines, rain ──
    view = [f'<rect x="{ix0}" y="{iy0}" width="{ix1-ix0}" height="{iy1-iy0}" fill="url(#lsky)"/>']
    for _ in range(40):
        view.append(f'<circle cx="{rnd.uniform(ix0, ix1):.0f}" cy="{rnd.uniform(iy0, iy0 + 600):.0f}" '
                    f'r="{rnd.choice((2, 2.5, 3))}" fill="{c.fg}" opacity="{rnd.uniform(.2, .6):.2f}"/>')
    view.append(f'<circle cx="3060" cy="560" r="300" fill="{m(c.yellow)}" opacity="0.12" filter="url(#lblur)"/>'
                f'<circle cx="3060" cy="560" r="115" fill="{m(c.yellow, 0.15)}"/>'
                f'<circle cx="3010" cy="530" r="22" fill="{m(c.yellow, 0.3)}"/>'
                f'<circle cx="3100" cy="600" r="14" fill="{m(c.yellow, 0.3)}"/>')
    for far, colour, hmin, hmax, lit in ((True, mix(c.accent_dim, c.selection, 0.35), 380, 720, 0.12),
                                         (False, c.field, 180, 470, 0.28)):
        x = ix0 - rnd.uniform(0, 80)
        while x < ix1:
            bw, bh = rnd.uniform(110, 260), rnd.uniform(hmin, hmax)
            top = iy1 - bh
            view.append(f'<rect x="{x:.0f}" y="{top:.0f}" width="{bw:.0f}" height="{bh:.0f}" fill="{colour}"/>')
            if not far and rnd.random() < 0.3:     # rooftop antenna
                view.append(f'<rect x="{x + bw*0.6:.0f}" y="{top-70:.0f}" width="6" height="70" fill="{colour}"/>')
            for wy in range(int(top) + 30, int(iy1) - 20, 46 if far else 52):
                for wx in range(int(x) + 22, int(x + bw) - 26, 36 if far else 44):
                    if rnd.random() < lit:
                        col = rnd.choice((m(c.yellow, .3), m(c.yellow_hi, .3), m(c.yellow, .45), m(c.teal, .5)))
                        view.append(f'<rect x="{wx}" y="{wy}" width="{14 if far else 18}" '
                                    f'height="{20 if far else 26}" fill="{col}" opacity="0.85"/>')
            x += bw + rnd.uniform(-10, 30)
    for _ in range(260):                           # rain
        x, y, ln = rnd.uniform(ix0, ix1 + 120), rnd.uniform(iy0 - 100, iy1), rnd.uniform(50, 120)
        view.append(f'<line x1="{x:.0f}" y1="{y:.0f}" x2="{x - ln*0.2:.0f}" y2="{y + ln:.0f}" '
                    f'stroke="{c.subtle}" stroke-width="3" stroke-linecap="round" '
                    f'opacity="{rnd.uniform(.08, .22):.2f}"/>')
    view.append(f'<path d="M{ix0},{iy1-300} L{ix0+700},{iy0} L{ix0+900},{iy0} L{ix0+200},{iy1-300} Z" '
                f'fill="{c.white}" opacity="0.035"/>')    # glass sheen
    window = (f'<rect x="{x0}" y="{y0}" width="{x1-x0}" height="{y1-y0}" rx="6" fill="{frame}"/>'
              f'<g clip-path="url(#lwin)">{"".join(view)}</g>'
              f'<rect x="{(x0+x1)/2 - 14}" y="{iy0}" width="28" height="{iy1-iy0}" fill="{frame}"/>'
              f'<rect x="{ix0}" y="{(y0+y1)/2 - 14}" width="{ix1-ix0}" height="28" fill="{frame}"/>'
              # sill + its shadow on the wall
              f'<rect x="{x0-70}" y="{y1+30}" width="{x1-x0+140}" height="24" fill="{c.crust}" opacity="0.35"/>'
              f'<rect x="{x0-70}" y="{y1-6}" width="{x1-x0+140}" height="40" rx="4" fill="{mix(frame, c.fg, 0.08)}"/>')

    sill = y1 - 6
    # ── on the sill: a plant and a sleeping cat ──
    pot = m(c.red_dark, 0.45)
    leaves = "".join(
        f'<ellipse cx="0" cy="-95" rx="34" ry="100" fill="{col}" transform="translate(1760,{sill-120}) rotate({a})"/>'
        for a, col in ((-55, m(c.green, .55)), (-25, m(c.green, .45)), (0, m(c.green, .4)),
                       (25, m(c.green, .5)), (55, m(c.green, .6)), (-80, m(c.teal, .6)), (80, m(c.teal, .6))))
    plant = (leaves + f'<path d="M1680,{sill-140} H1840 L1820,{sill} H1700 Z" fill="{pot}"/>'
             f'<rect x="1670" y="{sill-150}" width="180" height="28" rx="4" fill="{mix(pot, c.fg, 0.1)}"/>')
    cx, cy = 3130, sill
    fur = mix(c.surface, c.base, 0.2)          # lighter than the skyline behind it
    cat = (f'<g fill="{fur}" stroke="{mix(fur, c.fg, 0.25)}" stroke-width="3">'
           f'<ellipse cx="{cx}" cy="{cy-62}" rx="170" ry="70"/>'
           f'<circle cx="{cx-150}" cy="{cy-78}" r="58"/>'
           f'<path d="M{cx-200},{cy-110} l-6,-62 l46,36 Z M{cx-128},{cy-122} l18,-58 l22,62 Z"/>'
           f'<path d="M{cx+150},{cy-30} c60,10 80,-20 70,-60" fill="none" stroke="{fur}" '
           f'stroke-width="30" stroke-linecap="round"/></g>'
           f'<path d="M{cx-180},{cy-82} q12,8 24,0 M{cx-140},{cy-82} q12,8 24,0" fill="none" '
           f'stroke="{c.crust}" stroke-width="5" stroke-linecap="round" opacity="0.8"/>')

    # ── desk lamp on the left, its warm light on wall and desk ──
    lamp_col = c.accent_hi
    lamp = (f'<g stroke="{lamp_col}" stroke-width="22" stroke-linecap="round" fill="none">'
            f'<path d="M520,{DESK_Y-20} L700,1180 L1020,1000"/></g>'
            f'<ellipse cx="520" cy="{DESK_Y-14}" rx="130" ry="26" fill="{lamp_col}"/>'
            f'<circle cx="700" cy="1180" r="22" fill="{mix(lamp_col, c.fg, 0.2)}"/>'
            f'<path d="M940,930 L1130,1020 L1080,1180 L800,1050 Z" fill="{lamp_col}"/>'
            f'<ellipse cx="940" cy="1115" rx="150" ry="40" transform="rotate(25 940 1115)" fill="{m(c.yellow, .1)}"/>')

    # ── desk and what's on it ──
    desk = mix(c.header, c.accent_dim, 0.3)
    books = ""
    by = DESK_Y
    for bw, bh, col, dx in ((620, 70, m(c.magenta, .5), 0), (560, 60, m(c.teal, .5), 30),
                            (590, 80, m(c.accent, .5), 10), (520, 55, m(c.red, .5), 50)):
        by -= bh
        books += (f'<rect x="{2050+dx}" y="{by}" width="{bw}" height="{bh}" rx="6" fill="{col}"/>'
                  f'<rect x="{2050+dx+bw-30}" y="{by+10}" width="22" height="{bh-20}" fill="{mix(c.fg, c.base, 0.3)}"/>'
                  f'<rect x="{2050+dx+40}" y="{by+bh/2-4}" width="{bw*0.35:.0f}" height="8" rx="4" fill="{c.crust}" opacity="0.25"/>')
    # cassette lying on the book stack
    tx, ty = 2160, by - 40
    cassette = (f'<g transform="translate({tx},{ty-210}) rotate(-4)">'
                f'<rect width="400" height="250" rx="18" fill="{m(c.header, 0.0)}" stroke="{c.border_hi}" stroke-width="4"/>'
                f'<rect x="28" y="24" width="344" height="150" rx="10" fill="{m(c.yellow_hi, .45)}"/>'
                f'<rect x="28" y="24" width="344" height="40" rx="10" fill="{m(c.magenta, .45)}"/>'
                f'<text x="200" y="54" text-anchor="middle" font-family="{font}" font-size="28" '
                f'font-weight="bold" fill="{c.crust}">hyppuccin · side a</text>'
                f'<rect x="90" y="88" width="220" height="64" rx="32" fill="{c.crust}"/>'
                f'<circle cx="132" cy="120" r="22" fill="{m(c.fg, .3)}"/><circle cx="268" cy="120" r="22" fill="{m(c.fg, .3)}"/>'
                f'<circle cx="132" cy="120" r="8" fill="{c.crust}"/><circle cx="268" cy="120" r="8" fill="{c.crust}"/>'
                f'<path d="M80,250 L100,200 H300 L320,250" fill="{mix(c.header, c.crust, 0.3)}"/></g>')
    mug_x = 1350
    mug_steam = wisps(mug_x, steam_y(DESK_Y, 3.2) - 14, (m(c.magenta, .3), m(c.red, .3), m(c.teal, .3)),
                  58, (28, 54), 3, 13)
    deskbits = (f'<ellipse cx="{mug_x}" cy="{DESK_Y+4}" rx="190" ry="20" fill="{c.crust}" opacity="0.35"/>'
                + mug_steam + mug(c, mug_x, DESK_Y, 3.2) + books + cassette)
    desk_svg = (f'<rect x="0" y="{DESK_Y}" width="{W}" height="{H-DESK_Y}" fill="{desk}"/>'
                f'<rect x="0" y="{DESK_Y}" width="{W}" height="14" fill="{mix(desk, c.fg, 0.1)}"/>'
                f'<rect x="0" y="{DESK_Y+120}" width="{W}" height="{H-DESK_Y}" fill="{c.field}"/>'
                f'<ellipse cx="1150" cy="{DESK_Y+40}" rx="900" ry="110" fill="{warm}" opacity="0.16" filter="url(#lblur)"/>')

    defs = (
        f'<linearGradient id="lsky" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="{mix(c.crust, c.accent_dim, 0.35)}"/>'
        f'<stop offset="1" stop-color="{mix(c.selection, c.magenta, 0.18)}"/></linearGradient>'
        # the room: the main scene's sky gradient, with its blue halo
        f'<linearGradient id="lwall" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="{c.crust}"/><stop offset="0.8" stop-color="{mix(c.base, c.selection, 0.35)}"/></linearGradient>'
        f'<radialGradient id="lhalo" cx="2520" cy="850" r="1700" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{c.accent}" stop-opacity="0.14"/>'
        f'<stop offset="1" stop-color="{c.accent}" stop-opacity="0"/></radialGradient>'
        f'<clipPath id="lwin"><rect x="{ix0}" y="{iy0}" width="{ix1-ix0}" height="{iy1-iy0}"/></clipPath>'
        f'<radialGradient id="lamp" cx="1000" cy="1150" r="1700" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{warm}" stop-opacity="0.10"/>'
        f'<stop offset="1" stop-color="{warm}" stop-opacity="0"/></radialGradient>'
        + vignette("vig", c, 0.55, 0.5) + blur("lblur", 50, 50) + grain("lgrain", 0.75, 9, 0.08)
    )
    body = (f'<defs>{defs}</defs>'
            f'<rect width="{W}" height="{H}" fill="url(#lwall)"/>'
            f'<rect width="{W}" height="{H}" fill="url(#lhalo)"/>'
            f'<rect width="{W}" height="{H}" fill="url(#lamp)"/>'
            f'{window}{plant}{cat}{desk_svg}{lamp}{deskbits}'
            f'<rect width="{W}" height="{H}" fill="url(#vig)"/>'
            f'<rect width="{W}" height="{H}" filter="url(#lgrain)"/>')
    return svg(body)


# ── space ──────────────────────────────────────────────────────────────────
PLANET = (2980, 1760, 640)      # cx, cy, r — bottom right, partly off screen
RING_TILT = -14                 # degrees


def sparkle(x, y, r, col):
    """A four-pointed star with a soft halo."""
    k = r * 0.18
    return (f'<circle cx="{x}" cy="{y}" r="{r*1.4}" fill="{col}" opacity="0.25" filter="url(#ssoft)"/>'
            f'<path d="M{x},{y-r} Q{x+k},{y-k} {x+r},{y} Q{x+k},{y+k} {x},{y+r} '
            f'Q{x-k},{y+k} {x-r},{y} Q{x-k},{y-k} {x},{y-r} Z" fill="{col}"/>')


def space_scene(c, font):
    rnd = random.Random(42)
    px, py, pr = PLANET

    # nebula: palette gradient shown through fractal noise, inside a soft diagonal band
    nebula = "".join(
        f'<rect width="{W}" height="{H}" fill="url(#{grad})" filter="url(#{flt})" '
        f'mask="url(#band)" opacity="{op}"/>'
        for grad, flt, op in (("neb1", "clouds1", 0.75), ("neb2", "clouds2", 0.55)))

    stars = []
    for _ in range(1100):
        x, y = rnd.uniform(0, W), rnd.uniform(0, H)
        r = rnd.choice((1.4, 1.6, 1.8, 2.2, 2.6, 3.2))
        col = rnd.choice((c.fg, c.fg, c.fg, c.subtle, c.accent_hi, c.magenta_hi, c.teal))
        stars.append(f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{r}" fill="{col}" '
                     f'opacity="{rnd.uniform(0.2, 0.9):.2f}"/>')
    for x, y, r, col in ((620, 980, 26, c.accent_hi), (1500, 430, 18, c.fg), (2300, 1020, 22, c.teal),
                         (3420, 560, 30, c.magenta_hi), (1050, 1750, 20, c.yellow), (2650, 300, 14, c.fg),
                         (300, 520, 14, c.teal), (1880, 1500, 16, c.magenta_hi)):
        stars.append(sparkle(x, y, r, col))

    # shooting star
    comet = (f'<line x1="2050" y1="200" x2="2750" y2="460" stroke="url(#comet)" stroke-width="5" '
             f'stroke-linecap="round"/><circle cx="2750" cy="460" r="6" fill="{c.white}"/>')

    # small moon, upper left
    moon = (f'<circle cx="760" cy="640" r="190" fill="{c.teal}" opacity="0.18" filter="url(#sglow)"/>'
            f'<circle cx="760" cy="640" r="120" fill="url(#moon)"/>'
            f'<circle cx="720" cy="600" r="22" fill="{c.crust}" opacity="0.18"/>'
            f'<circle cx="800" cy="680" r="14" fill="{c.crust}" opacity="0.18"/>'
            f'<circle cx="790" cy="590" r="9" fill="{c.crust}" opacity="0.18"/>')

    # ringed planet: rings behind, planet, then the near half of the rings on top
    rings_def = ((1.55, c.teal, 26, 0.75), (1.68, c.accent, 46, 0.85), (1.82, c.magenta, 34, 0.85),
                 (1.93, c.red, 16, 0.8), (2.02, c.accent_hi, 8, 0.6), (2.12, c.magenta_hi, 5, 0.4))
    rings = "".join(f'<ellipse cx="0" cy="0" rx="{pr*k:.0f}" ry="{pr*k*0.2:.0f}" fill="none" '
                    f'stroke="{col}" stroke-width="{w}" opacity="{op}"/>' for k, col, w, op in rings_def)
    bands = "".join(
        f'<ellipse cx="0" cy="{dy}" rx="{pr*1.1:.0f}" ry="{h}" fill="{col}" opacity="{op}"/>'
        for dy, h, col, op in ((-330, 40, c.magenta, 0.18), (-170, 70, c.teal, 0.12),
                               (40, 30, c.accent_hi, 0.15), (180, 90, c.magenta, 0.12), (380, 50, c.teal, 0.10)))
    planet = (f'<circle cx="0" cy="0" r="{pr+60}" fill="{c.accent}" opacity="0.30" filter="url(#sglow)"/>'
              f'<circle cx="0" cy="0" r="{pr}" fill="url(#planet)"/>'
              f'<g clip-path="url(#pclip)">{bands}'
              f'<circle cx="0" cy="0" r="{pr}" fill="url(#pshade)"/></g>')
    saturn = (f'<g transform="translate({px},{py}) rotate({RING_TILT})">'
              f'{rings}{planet}<g clip-path="url(#front)">{rings}</g></g>')

    # the mug, floating and tilted, steam trailing off
    mx, my = 1320, 1330
    mug_steam = wisps(0, 0, (c.magenta, c.red, c.teal), 56, (28, 54), 3, 12)
    floating = (f'<g transform="translate({mx},{my}) rotate(-16)">'
                f'<circle cx="0" cy="-60" r="330" fill="{c.accent}" opacity="0.12" filter="url(#sglow)"/>'
                f'{mug_steam}{mug(c, 0, 220, 3.1)}</g>')

    defs = (
        f'<radialGradient id="space" cx="0.35" cy="0.45" r="0.85">'
        f'<stop offset="0" stop-color="{mix(c.base, c.selection, 0.25)}"/>'
        f'<stop offset="1" stop-color="{c.crust}"/></radialGradient>'
        f'<linearGradient id="neb1" x1="0" y1="1" x2="1" y2="0">'
        f'<stop offset="0" stop-color="{c.magenta}"/><stop offset="0.35" stop-color="{c.red}"/>'
        f'<stop offset="0.65" stop-color="{c.accent}"/><stop offset="1" stop-color="{c.teal}"/></linearGradient>'
        f'<linearGradient id="neb2" x1="0" y1="0" x2="1" y2="1">'
        f'<stop offset="0" stop-color="{c.accent}"/><stop offset="1" stop-color="{c.magenta}"/></linearGradient>'
        + "".join(
            f'<filter id="{fid}" x="0" y="0" width="100%" height="100%" color-interpolation-filters="sRGB">'
            f'<feTurbulence type="fractalNoise" baseFrequency="{freq}" numOctaves="5" seed="{seed}" result="n"/>'
            f'<feColorMatrix in="n" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  {gain} 0 0 0 {bias}" result="a"/>'
            f'<feComposite in="SourceGraphic" in2="a" operator="in"/></filter>'
            for fid, freq, seed, gain, bias in (("clouds1", 0.0011, 3, 2.2, -0.85),
                                                ("clouds2", 0.0024, 8, 2.6, -1.15)))
        + '<mask id="band" maskUnits="userSpaceOnUse" x="0" y="0" width="3840" height="2160">'
          '<path d="M-300,1900 C900,1300 2000,1000 4200,200" fill="none" stroke="#fff" '
          'stroke-width="1100" filter="url(#bandblur)"/></mask>'
        + blur("bandblur", 260, 50) + blur("sglow", 60, 50) + blur("ssoft", 10, 200)
        + f'<radialGradient id="planet" cx="0.5" cy="0.5" r="0.5" fx="0.3" fy="0.28">'
        f'<stop offset="0" stop-color="{c.accent_hi}"/><stop offset="0.35" stop-color="{c.accent}"/>'
        f'<stop offset="0.75" stop-color="{c.accent_dim}"/><stop offset="1" stop-color="{c.crust}"/></radialGradient>'
        f'<radialGradient id="pshade" cx="0.5" cy="0.5" r="0.5" fx="0.3" fy="0.28">'
        f'<stop offset="0.5" stop-color="{c.crust}" stop-opacity="0"/>'
        f'<stop offset="1" stop-color="{c.crust}" stop-opacity="0.75"/></radialGradient>'
        f'<radialGradient id="moon" cx="0.5" cy="0.5" r="0.5" fx="0.35" fy="0.3">'
        f'<stop offset="0" stop-color="{c.cyan_hi}"/><stop offset="0.6" stop-color="{c.teal}"/>'
        f'<stop offset="1" stop-color="{mix(c.teal, c.crust, 0.6)}"/></radialGradient>'
        f'<linearGradient id="comet" x1="2050" y1="200" x2="2750" y2="460" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{c.accent_hi}" stop-opacity="0"/>'
        f'<stop offset="1" stop-color="{c.white}" stop-opacity="0.9"/></linearGradient>'
        f'<clipPath id="pclip"><circle cx="0" cy="0" r="{pr}"/></clipPath>'
        f'<clipPath id="front"><rect x="{-3*pr}" y="0" width="{6*pr}" height="{3*pr}"/></clipPath>'
        + vignette("svig", c, 0.6, 0.5) + grain("sgrain", 0.85, 5, 0.06)
    )
    body = (f'<defs>{defs}</defs>'
            f'<rect width="{W}" height="{H}" fill="url(#space)"/>'
            f'{nebula}{"".join(stars)}{comet}{moon}{saturn}{floating}'
            f'<rect width="{W}" height="{H}" fill="url(#svig)"/>'
            f'<rect width="{W}" height="{H}" filter="url(#sgrain)"/>')
    return svg(body)


# ── hacker ─────────────────────────────────────────────────────────────────
TERM = (960, 430, 2880, 1690)   # terminal window: x0, y0, x1, y1
HORIZON = 1560                  # grid floor's horizon


def esc(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def tspans(parts):
    """(text, colour, bold) pieces → coloured <tspan>s for one terminal line."""
    bold = ' font-weight="bold"'
    return "".join(f'<tspan fill="{col}"{bold if b else ""}>{esc(t)}</tspan>' for t, col, b in parts)


def terminal_window(c, font, radius):
    """The hacker scene's terminal: a fake break-in, ACCESS GRANTED and a neofetch
    card with the mug as its logo."""
    x0, y0, x1, y1 = TERM
    tw, th = x1 - x0, y1 - y0
    fs, lh = 38, 54
    tx, ty = x0 + 60, y0 + 140

    def line(n, *parts):
        return f'<text x="{tx}" y="{ty + n*lh}" xml:space="preserve">{tspans(parts)}</text>'

    T = lambda t, col=c.fg, b=False: (t, col, b)
    prompt = [T("~ ", c.accent, True), T("❯ ", c.magenta, True)]
    bar = "█" * 16 + "░" * 4
    rows = [
        line(0, *prompt, T("ssh root@mainframe.hyppuccin")),
        line(1, T("[+] ", c.green, True), T("resolving host ............. "), T("10.13.37.42", c.teal)),
        line(2, T("[+] ", c.green, True), T("bypassing firewall ......... "), T("done", c.green, True)),
        line(3, T("[+] ", c.green, True), T("injecting payload .......... "), T("done", c.green, True)),
        line(4, T("[*] ", c.yellow, True), T("decrypting  "), T(bar[:6], c.magenta), T(bar[6:11], c.red),
             T(bar[11:16], c.accent), T(bar[16:], c.border_hi), T("  78%", c.yellow, True)),
        line(5, T("[!] ", c.red, True), T("trace detected — rerouting via 7 proxies", c.subtle)),
    ]
    # ACCESS GRANTED banner
    by = ty + 6 * lh + 10
    banner = (f'<rect x="{tx}" y="{by}" width="{tw-120}" height="110" rx="{radius}" fill="{c.green}" opacity="0.12" '
              f'stroke="{c.green}" stroke-width="3"/>'
              f'<text x="{x0 + tw/2}" y="{by+76}" text-anchor="middle" font-size="64" font-weight="bold" '
              f'letter-spacing="18" fill="{c.green}" filter="url(#hglow)">ACCESS GRANTED</text>'
              f'<text x="{x0 + tw/2}" y="{by+76}" text-anchor="middle" font-size="64" font-weight="bold" '
              f'letter-spacing="18" fill="{c.green_hi}">ACCESS GRANTED</text>')
    n0 = 8.9
    rprompt = [T("root", c.red, True), T("@", c.subtle), T("mainframe", c.magenta, True), T(" ~ # ", c.fg)]
    rows.append(line(n0, *rprompt, T("neofetch")))
    info = [
        (T("root", c.red, True), T("@", c.subtle), T("mainframe", c.magenta, True)),
        (T("─────────────────", c.border_hi),),
        (T("OS     ", c.accent, True), T("hyppuccin linux x86_64")),
        (T("WM     ", c.accent, True), T("Hyprland")),
        (T("Theme  ", c.accent, True), T("Catppuccin Mocha")),
        (T("Term   ", c.accent, True), T("kitty")),
        (T("Uptime ", c.accent, True), T("1337 days, 4 h")),
    ]
    ix = tx + 470
    for k, parts in enumerate(info):
        rows.append(f'<text x="{ix}" y="{ty + (n0 + 1.2 + k)*lh}" xml:space="preserve">{tspans(parts)}</text>')
    sw = [c.red, c.yellow_hi, c.yellow, c.green, c.teal, c.accent, c.magenta, c.magenta_hi]
    sy = ty + (n0 + 1.2 + len(info))*lh - 30
    rows.append("".join(f'<rect x="{ix + i*58}" y="{sy}" width="50" height="34" rx="{radius}" fill="{col}"/>'
                        for i, col in enumerate(sw)))
    logo = mug(c, tx + 190, ty + (n0 + 7.2) * lh, 2.6)
    logo += wisps(tx + 190, steam_y(ty + (n0 + 7.2)*lh, 2.6) - 10, (c.magenta, c.red, c.teal), 47, (22, 42), 2, 10)
    cursor_y = ty + (n0 + 9.6) * lh
    rows.append(f'<text x="{tx}" y="{cursor_y}" xml:space="preserve">'
                + "".join(f'<tspan fill="{col}" font-weight="{"bold" if b else "normal"}">{esc(t)}</tspan>' for t, col, b in rprompt)
                + f'</text><rect x="{tx + 19*fs*0.5 + 4}" y="{cursor_y - fs + 6}" width="{fs*0.5}" height="{fs}" fill="{c.fg}"/>')

    dots = "".join(f'<circle cx="{x0 + 50 + i*44}" cy="{y0 + 40}" r="13" fill="{col}"/>'
                   for i, col in enumerate((c.red, c.yellow, c.green)))
    title = (f'<text x="{x0 + tw/2}" y="{y0 + 52}" text-anchor="middle" font-family="{font}" font-size="30" fill="{c.subtle}">'
             f'root@mainframe — kitty</text>')
    frame = f'x="{x0}" y="{y0}" width="{tw}" height="{th}" rx="{radius}"'
    return (f'<rect {frame} fill="{c.accent}" opacity="0.25" filter="url(#tglow)"/>'
            # colour-split glitch: offset copies of the border
            f'<rect x="{x0-10}" y="{y0+4}" width="{tw}" height="{th}" rx="{radius}" fill="none" stroke="{c.red}" stroke-width="3" opacity="0.55"/>'
            f'<rect x="{x0+10}" y="{y0-4}" width="{tw}" height="{th}" rx="{radius}" fill="none" stroke="{c.teal}" stroke-width="3" opacity="0.55"/>'
            f'<rect {frame} fill="{c.crust}" opacity="0.93" stroke="{c.accent}" stroke-width="3"/>'
            f'<rect x="{x0}" y="{y0 + 80}" width="{tw}" height="2" fill="{c.border}"/>'
            f'{dots}{title}'
            f'<g font-family="{font}" font-size="{fs}">{"".join(rows)}{banner}</g>{logo}')


def hacker_scene(c, font, radius, terminal=True):
    rnd = random.Random(1337)
    glyphs = "0123456789ABCDEF{}[]#$%*+=;:/|"

    # digital rain in two depths: small, dim glyphs far back, and bigger, brighter
    # ones in front whose leading glyph glows. It stops at the horizon.
    def rain_layer(step, size, weight, alpha, glowing):
        glyphs_out, heads = [], []
        for i in range(W // step + 1):
            x = i * step + 14
            col = rnd.choice((c.green, c.green, c.teal, c.accent, c.magenta, c.cyan))
            for _ in range(rnd.choice((1, 1, 1, 2))):
                head, n = rnd.uniform(0, HORIZON + 300), rnd.randint(8, 24)
                for k in range(n):
                    y = head - k * size * 1.24
                    if not 0 < y < HORIZON - 10:
                        continue
                    g = esc(rnd.choice(glyphs))
                    if k == 0 and glowing:
                        glyphs_out.append(f'<text x="{x}" y="{y:.0f}" fill="{c.white}">{g}</text>')
                        heads.append(f'<text x="{x}" y="{y:.0f}" fill="{col}">{g}</text>')
                    else:
                        glyphs_out.append(f'<text x="{x}" y="{y:.0f}" fill="{col}" '
                                          f'opacity="{alpha * (1 - k / n) + 0.05:.2f}">{g}</text>')
        g_open = f'<g font-family="{font}" font-size="{size}" font-weight="{weight}"'
        return (g_open + ">" + "".join(glyphs_out) + "</g>",
                g_open + ' filter="url(#rglow)">' + "".join(heads) + "</g>" if heads else "")
    back, _ = rain_layer(48, 22, "normal", 0.26, False)
    front, glow = rain_layer(118, 38, "bold", 0.8, True)
    rain = f'<g mask="url(#rainfade)">{back}{glow}{front}</g>'

    # the floor: a glowing perspective grid that fades into the distance, under a
    # sharp neon horizon with a soft bloom, and a faint glow rising behind it
    lines = []
    for k in range(1, 16):
        y = HORIZON + (H - HORIZON) * (k / 15) ** 2.2
        lines.append(f'<line x1="0" y1="{y:.0f}" x2="{W}" y2="{y:.0f}"/>')
    for k in range(-24, 25):
        lines.append(f'<line x1="{CX + k*40}" y1="{HORIZON}" x2="{CX + k*520}" y2="{H}"/>')
    lines = "".join(lines)
    skyglow = f'<ellipse cx="{CX}" cy="{HORIZON}" rx="{W * 0.45:.0f}" ry="300" fill="url(#skyglow)"/>'
    floor = (f'<rect x="0" y="{HORIZON}" width="{W}" height="{H-HORIZON}" fill="url(#floor)"/>'
             f'<g mask="url(#gridfade)">'
             f'<g stroke="{c.magenta}" stroke-width="8" opacity="0.3" filter="url(#gglow)">{lines}</g>'
             f'<g stroke="{c.magenta}" stroke-width="2.5" opacity="0.85">{lines}</g></g>'
             f'<line x1="0" y1="{HORIZON}" x2="{W}" y2="{HORIZON}" stroke="{c.magenta}" stroke-width="16" '
             f'opacity="0.55" filter="url(#hbloom)"/>'
             f'<line x1="0" y1="{HORIZON}" x2="{W}" y2="{HORIZON}" stroke="{c.magenta_hi}" stroke-width="4"/>')

    # a few thin glitch lines in the sky, and the corner HUD read-outs
    slivers = "".join(
        f'<rect x="{rnd.uniform(0, W-520):.0f}" y="{rnd.uniform(170, HORIZON-140):.0f}" width="{rnd.uniform(140, 520):.0f}" '
        f'height="{rnd.choice((2, 3, 4))}" fill="{rnd.choice((c.magenta, c.teal, c.accent))}" opacity="0.5"/>'
        for _ in range(7))
    hud = (f'<g font-family="{font}" font-size="28" fill="{c.comment}">'
           f'<text x="80" y="{H-80}">SYS::0x1F3A // NODE 07 // LINK SECURE</text>'
           f'<text x="{W-80}" y="{H-80}" text-anchor="end">LAT 00.00 // LON 13.37 // 1337 ms</text>'
           f'<text x="80" y="140">[ hyppuccin // mainframe ]</text>'
           f'<text x="{W-80}" y="140" text-anchor="end">PID 4096 // UID 0</text></g>')

    hz = HORIZON / H
    defs = (
        f'<linearGradient id="hbg" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="{c.crust}"/><stop offset="0.55" stop-color="{mix(c.crust, c.base, 0.7)}"/>'
        f'<stop offset="{hz:.3f}" stop-color="{mix(c.base, c.accent, 0.10)}"/><stop offset="{hz + 0.001:.3f}" stop-color="{c.crust}"/></linearGradient>'
        f'<linearGradient id="floor" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="{mix(c.crust, c.magenta, 0.10)}"/><stop offset="1" stop-color="{c.crust}"/></linearGradient>'
        f'<radialGradient id="skyglow"><stop offset="0" stop-color="{c.magenta}" stop-opacity="0.26"/>'
        f'<stop offset="1" stop-color="{c.magenta}" stop-opacity="0"/></radialGradient>'
        f'<linearGradient id="rfade" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="#fff" stop-opacity="0.55"/><stop offset="0.4" stop-color="#fff"/>'
        f'<stop offset="{hz - 0.1:.3f}" stop-color="#fff"/><stop offset="{hz:.3f}" stop-color="#fff" stop-opacity="0.1"/></linearGradient>'
        f'<mask id="rainfade" maskUnits="userSpaceOnUse" x="0" y="0" width="{W}" height="{H}">'
        f'<rect width="{W}" height="{H}" fill="url(#rfade)"/></mask>'
        f'<linearGradient id="gfade" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0" stop-color="#fff" stop-opacity="0.15"/><stop offset="1" stop-color="#fff"/></linearGradient>'
        f'<mask id="gridfade" maskUnits="userSpaceOnUse" x="0" y="{HORIZON}" width="{W}" height="{H - HORIZON}">'
        f'<rect y="{HORIZON}" width="{W}" height="{H - HORIZON}" fill="url(#gfade)"/></mask>'
        + blur("rglow", 9, 50) + blur("gglow", 6, 5)
        + f'<filter id="hbloom" filterUnits="userSpaceOnUse" x="0" y="{HORIZON - 120}" width="{W}" height="240">'
        '<feGaussianBlur stdDeviation="18"/></filter>'
        + blur("tglow", 50, 20) + blur("hglow", 14, 20, 50)
        + vignette("hvig", c, 0.6, 0.45)
    )
    body = (f'<defs>{defs}</defs>'
            f'<rect width="{W}" height="{H}" fill="url(#hbg)"/>'
            f'{skyglow}{rain}{floor}{slivers}{terminal_window(c, font, radius) if terminal else ""}{hud}'
            f'<rect width="{W}" height="{H}" fill="url(#hvig)"/>')
    return svg(body)


SCENES = ("--lofi", "--space", "--hacker", "--hacker-clean")


def usage_error(text):
    """A mistake in the arguments: said on stderr, exit status 2 (DESIGN.md → Programs)."""
    print(f"wallpaper.py: {text} See tools/wallpaper.py --help.", file=sys.stderr)
    sys.exit(2)


def main():
    args = sys.argv[1:]
    if any(a in ("-h", "--help") for a in args):
        print(__doc__.strip())
        return
    theme = None
    if "--theme" in args:   # another theme's colours; fonts and shapes stay rice.toml's
        i = args.index("--theme")
        if i + 1 >= len(args) or args[i + 1].startswith("-"):
            usage_error("--theme needs a theme name: `rice theme` lists them.")
        theme = args[i + 1]
        del args[i:i + 2]
    if (unknown := [a for a in args if a.startswith("-") and a not in SCENES]):
        usage_error(f"unknown option {unknown[0]}.")
    if len(scenes := [a for a in args if a in SCENES]) > 1:
        usage_error(f"one scene at a time: pick {' or '.join(scenes)}.")
    args = [a for a in args if a not in SCENES]
    if len(args) not in (0, 1, 3) or not all(a.isdigit() and int(a) > 0 for a in args[1:]):
        usage_error("give OUT.png, or OUT.png WIDTH HEIGHT (in pixels), or neither.")
    ctx = rice.context()
    if theme:
        ctx["theme"] = theme
        ctx["c"] = rice.load_theme(theme)   # exits with a clear message if it's missing
    style = scenes[0][2:] if scenes else ""
    name = f"hyppuccin{'-' + style if style else ''}-{ctx['theme']}-4k.png"
    out = Path(args[0]).expanduser() if args else Path.home() / "Pictures/wallpapers" / name
    w, h = (int(args[1]), int(args[2])) if len(args) == 3 else (W, H)
    out.parent.mkdir(parents=True, exist_ok=True)
    svg = {"lofi": lambda: lofi_room(ctx["c"], ctx["font"].mono),
           "space": lambda: space_scene(ctx["c"], ctx["font"].ui),
           "hacker": lambda: hacker_scene(ctx["c"], ctx["font"].mono, ctx["shape"].radius * 2),
           "hacker-clean": lambda: hacker_scene(ctx["c"], ctx["font"].mono, ctx["shape"].radius * 2, False),
           "": lambda: wallpaper(ctx["c"], ctx["font"].ui)}[style]()
    # via a temp file: the old image (maybe the current wallpaper) is never half-overwritten
    tmp = out.with_name(f".{out.name}.tmp")
    try:
        r = subprocess.run(["rsvg-convert", "-w", str(w), "-h", str(h), "-o", str(tmp)],
                           input=svg.encode(), stderr=subprocess.PIPE)
        if r.returncode:
            sys.exit(f"wallpaper.py: rsvg-convert couldn't draw it: {r.stderr.decode(errors='replace').strip()[:200]}. "
                     "Fix that, then run this again.")
        tmp.replace(out)
    except FileNotFoundError:
        sys.exit("wallpaper.py: rsvg-convert isn't installed. It comes with the librsvg package: "
                 "install that, then run this again.")
    finally:
        tmp.unlink(missing_ok=True)
    print(out)


if __name__ == "__main__":
    main()
