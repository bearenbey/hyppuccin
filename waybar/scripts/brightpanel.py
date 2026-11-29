#!/usr/bin/env -S python3 -B
"""Brightness drawer for the screen in use (an external monitor over DDC/CI, or the
laptop panel's backlight): slider, presets, look again.
Opened by clicking the bar's brightness module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import (live, run_live, background, header, section, slider_row, hero, kv, vbox, hbox,
                   button, footer, label, C)

import os
import brightness as B
import idle as I   # the idle-dim delay comes from hypridle.conf


def get():
    dim = next((mins for name, mins in I.stages() if name == "Dim"), None)
    s = B.screen()
    return {"screen": s, "v": B.cached(s) if s else None, "dimmed": os.path.exists(B.DIMMED), "dim_after": dim}


def set_to(s, v):
    # change() shows the value at once and coalesces slow DDC writes behind a lock
    background(lambda: B.change(s, lambda _c: v))


def resync():
    background(B.resync)
    live.refresh(delay=2500)


def build(d):
    s, v = d["screen"], d["v"]
    icon = B.icon(v)
    box = vbox(header(icon, "Brightness", s["name"] if s else ""))
    if v is None:
        why = ("no screen with adjustable brightness: an external one has to answer over DDC/CI"
               if not s else "monitor not answering over DDC/CI")
        box.append(hero("--", why, C["muted"]))
        box.append(footer(button("\U000F0450  Look again", resync)))
        return box

    how = "DDC/CI" if s["kind"] == "ddc" else "backlight"
    box.append(hero(f"{v}%", "idle-dimmed right now" if d["dimmed"] else f"{s['port']} · {how}", C["yellow"]))
    box.append(section("Level"))
    box.append(slider_row(icon, v, lambda x: set_to(s, x), 0, 100, 5, classes=["warm"], icon_color=C["yellow"]))
    box.append(hbox(*[button(f"{p}%", lambda p=p: (set_to(s, p), live.refresh(delay=300)),
                             "pill", *(["on"] if p == v else []))
                      for p in B.PRESETS], spacing=6, homogeneous=True, margin_top=4))

    box.append(section("Screen"))
    box.append(kv("Display", f"{s['port']} · DDC/CI bus {s['bus']}" if s["kind"] == "ddc"
                  else f"{s['port']} · backlight {s['device']}"))
    if d["dim_after"]:
        box.append(kv("Idle dim", f"{B.DIM_LEVEL}% after {d['dim_after']} min"))
    if s["kind"] == "ddc":
        box.append(label("Changes take a moment: DDC/CI is slow.", "hint"))
    box.append(footer(button("\U000F0450  Look again", resync)))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 2000, 340)
