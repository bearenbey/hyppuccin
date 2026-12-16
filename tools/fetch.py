"""`hyppuccin fetch`: this desktop and the computer it runs on, beside the mug.

In a terminal, the bar's mug (waybar/mug.svg) is drawn in half blocks, its cup in
accent and its heart in magenta, with the facts beside it (DESIGN.md → Terminal
output). In a pipe the mug and the colours stay out, and each fact is one line,
"Label: value", for another program to read."""
import os
import shutil
import tomllib

import leadfile
import sysinfo as S
import term
from term import ACCENT, B, MAGENTA, MUTED, R

# The mug, a pixel to half a cell, so two rows of it make one line of text: the
# heart (h) rises from the cup (c), as on the bar's launcher.
MUG = """
.hhh..hhh.........
hhhhhhhhhh........
hhhhhhhhhh........
.hhhhhhhh.........
..hhhhhh..........
...hhhh...........
....hh............
..................
cccccccccccccc....
cccccccccccccccc..
cccccccccccccccccc
cccccccccccccc..cc
cccccccccccccc..cc
cccccccccccccc..cc
cccccccccccccccccc
.ccccccccccccccc..
.cccccccccccc.....
...cccccccc.......
""".split()
GAP = 4   # spaces between the mug and the facts


def mug():
    """The mug's lines: ▀ ▄ █ in the colour of the part they draw."""
    colour = {"h": MAGENTA, "c": ACCENT}
    lines = []
    for top, low in zip(MUG[::2], MUG[1::2], strict=True):
        line = ""
        for t, b in zip(top, low, strict=True):
            if t == b:
                line += " " if t == "." else f"{colour[t]}█"
            else:   # the heart and the cup never share a cell
                line += f"{colour[t]}▀" if b == "." else f"{colour[b]}▄"
        lines.append(line + R)
    return lines


def facts():
    """[(label, value)] in Settings → About's order, an empty label between the
    desktop and the hardware. A fact that can't be read is left out."""
    try:
        theme = leadfile.settings(S.ROOT / "rice.toml").get("theme", "")
    except (OSError, tomllib.TOMLDecodeError):
        theme = ""
    pkgs, mem, cpu = S.packages(), S.memory(), S.processor()
    out = [("Desktop", f"hyppuccin {S.version()}".strip()),
           ("Theme", theme),
           ("Operating system", S.os_name()),
           ("Kernel", S.kernel()),
           ("Compositor", S.hyprland()),
           ("Shell", S.shell()),
           ("Uptime", S.uptime()),
           ("Packages", pkgs and (f"{pkgs[0]} · {pkgs[1]} from the AUR" if pkgs[1] else str(pkgs[0]))),
           ("", ""),
           ("Device", S.device()),
           ("Processor", cpu and f"{cpu} · {os.cpu_count()} threads"),
           *[("Graphics", name) for name, _driver in S.gpus()],
           ("Memory", mem and f"{S.gib(mem[1])} of {S.gib(mem[0])} in use"),
           *[("Storage", use) for _model, _size, use in S.disks()],
           ("Battery", S.battery())]
    return [(k, v) for k, v in out if v or not k]


def run(args):
    if args:
        term.die(f"Unknown option {' '.join(args)}. See hyppuccin --help.", 2)
    title = f"{S.account()[0].pw_name}@{os.uname().nodename}"
    rows = facts()
    if not term.TTY:   # for another program: one fact to a line
        print(title, *(f"{k}: {v}" for k, v in rows if k), sep="\n")
        return 0
    width = max(len(k) for k, _ in rows) + 2
    cols = shutil.get_terminal_size().columns
    pic, left = mug(), len(MUG[0]) + GAP
    if cols < left + width + 24:   # too narrow for both: the facts alone
        pic, left = [], 0
    room = max(8, cols - left - width - 1)   # a longer value is cut with …
    text = [f"{ACCENT}{B}{title}{R}", ""] + [
        f"{MUTED}{k.ljust(width)}{R}{v if len(v) <= room else v[:room - 1] + '…'}" if k else "" for k, v in rows]
    n = max(len(pic), len(text))
    pic, text = pic + [""] * (n - len(pic)), text + [""] * (n - len(text))
    for p, t in zip(pic, text, strict=True):
        print(((p + " " * GAP if p else " " * left) + t).rstrip())
    return 0
