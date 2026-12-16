#!/usr/bin/env -S python3 -B
"""Night light drawer (hyprsunset): on/off, warmth slider, presets.
Opened by clicking the bar's night light; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (live, run_live, header, section, slider_row, switch, hero, vbox, pill, pill_row,
                   sh, bar_signal, C, S)

import nightlight as N

PRESETS = (3000, 3500, 4000, 4500, 5000)
WARMTH = "\U000F050F"   # md-thermometer: the sun is night light's "off" (nightlight.OFF)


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
    box.append(hero(f"{t}K" if on else "Off", N.feel(t) if on else f"Saved warmth {t}K · {N.feel(t).lower()}",
                    C["yellow"] if on else C["muted"]))

    box.append(section("Warmth"))
    row = slider_row(WARMTH, t, lambda v: set_temp(v, on), N.MIN, N.MAX, N.STEP,
                     classes=["warm" if on else "dim"], fmt=lambda v: f"{v}K", icon_color=C["teal"])
    row.scale.set_inverted(True)  # warmer to the right
    box.append(row)
    pills = [pill(f"{p}K", lambda p=p: (set_temp(p, on), live.refresh(delay=200)), p == t) for p in PRESETS]
    box.append(pill_row(*pills[:3], margin_top=S))   # two rows, as keep awake's: whole at a larger text size
    box.append(pill_row(*pills[3:], margin_top=S))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 2000)
