#!/usr/bin/env -S python3 -B
"""Night light drawer (hyprsunset): on/off, warmth slider, presets.
Opened by clicking the bar's night light; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import (live, run_live, header, section, slider_row, switch, hero, kv, vbox, hbox,
                   button, sh, bar_signal, C)

import nightlight as N

PRESETS = (3000, 3500, 4000, 4500, 5000)


def get():
    return {"on": N.running(), "temp": N.temp()}


def set_temp(t, on):
    N.save(t)
    if on:
        sh("hyprctl", "hyprsunset", "temperature", str(t))
    bar_signal(N.SIGNAL)


def toggle(state):
    N.toggle(state)
    bar_signal(N.SIGNAL)
    live.refresh(delay=400)


def build(d):
    on, t = d["on"], d["temp"]
    box = vbox(header(N.ON, "Night light", switch(on, toggle)))
    box.append(hero(f"{t}K" if on else "Off", N.feel(t) if on else f"saved warmth {t}K · {N.feel(t)}",
                    C["yellow"] if on else C["muted"]))

    box.append(section("Warmth"))
    row = slider_row("\U000F0599", t, lambda v: set_temp(v, on), N.MIN, N.MAX, N.STEP,
                     classes=["warm" if on else "dim"], fmt=lambda v: f"{v}K", icon_color=C["subtle"])
    row.scale.set_inverted(True)  # warmer to the right
    box.append(row)
    box.append(hbox(*[button(f"{p}K", lambda p=p: (set_temp(p, on), live.refresh(delay=200)),
                             "pill", *(["on"] if p == t else []))
                      for p in PRESETS], spacing=6, homogeneous=True, margin_top=4))

    box.append(section("About"))
    box.append(kv("Range", f"{N.MAX}K cool → {N.MIN}K warm"))
    box.append(kv("Saved", "remembered between toggles and reboots"))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 2000, 340)
