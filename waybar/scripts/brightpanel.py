#!/usr/bin/env -S python3 -B
"""Brightness drawer for the external monitor (DDC/CI): slider, presets, re-read.
Opened by clicking the bar's brightness module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import (live, run_live, background, header, section, slider_row, hero, kv, vbox, hbox,
                   button, footer, label, C)

import os
import brightness as B
import idle as I   # the idle-dim delay comes from hypridle.conf


def get():
    dim = next((mins for name, mins in I.stages() if name == "Dim"), None)
    return {"v": B.read_file(B.CACHE), "dimmed": os.path.exists(B.DIMMED), "dim_after": dim}


def set_to(v):
    # change() shows the value at once and coalesces slow DDC writes behind a lock
    background(lambda: B.change(lambda _c: v))


def resync():
    background(B.resync)
    live.refresh(delay=2500)


def build(d):
    v = d["v"]
    icon = B.icon(v)
    box = vbox(header(icon, "Brightness", B.MONITOR))
    if v is None:
        box.append(hero("--", "monitor not answering over DDC/CI", C["muted"]))
        box.append(footer(button("\U000F0450  Try again", resync)))
        return box

    box.append(hero(f"{v}%", "idle-dimmed right now" if d["dimmed"] else f"{B.OUTPUT} · DDC/CI", C["yellow"]))
    box.append(section("Level"))
    box.append(slider_row(icon, v, set_to, 0, 100, 5, classes=["warm"], icon_color=C["yellow"]))
    box.append(hbox(*[button(f"{p}%", lambda p=p: (set_to(p), live.refresh(delay=300)),
                             "pill", *(["on"] if p == v else []))
                      for p in B.PRESETS], spacing=6, homogeneous=True, margin_top=4))

    box.append(section("Monitor"))
    box.append(kv("Display", f"{B.OUTPUT} · DDC/CI bus {B.BUS}"))
    if d["dim_after"]:
        box.append(kv("Idle dim", f"{B.DIM_LEVEL}% after {d['dim_after']} min"))
    box.append(label("Changes take a moment: DDC/CI is slow.", "hint"))
    box.append(footer(button("\U000F0450  Re-read from monitor", resync)))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 2000, 340)
