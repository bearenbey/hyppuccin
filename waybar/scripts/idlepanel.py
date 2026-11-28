#!/usr/bin/env -S python3 -B
"""Keep-awake drawer: hold off the idle timers (dim, lock, screen off)
for a while or until turned off. Opened by clicking the bar's keep-awake module."""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import (live, run_live, header, section, switch, hero, kv, vbox, hbox, button,
                   bar_signal, label, C)

import time
import idle as I

DURATIONS = (("30 min", 1800), ("1 hour", 3600), ("2 hours", 7200), ("4 hours", 14400), ("Until off", None))


def get():
    active, end = I.status()
    return {"active": active, "end": end, "duration": I.duration() if end else None,
            "stages": I.stages(), "others": I.others(),
            "minute": int(time.time() // 60)}


def start(seconds):
    I.start(seconds)
    bar_signal(I.SIGNAL)
    live.refresh(delay=300)


def toggle(state):
    I.start() if state else I.stop()
    bar_signal(I.SIGNAL)
    live.refresh(delay=300)


def build(d):
    active, end = d["active"], d["end"]
    box = vbox(header(I.ON if active else I.OFF, "Keep awake", switch(active, toggle)))
    if active:
        left = (end - time.time()) / 60 if end else None
        sub = (f"until {time.strftime('%H:%M', time.localtime(end))} · {left:.0f} min left"
               if end else "until turned off")
        box.append(hero("Awake", sub, C["yellow"]))
    else:
        box.append(hero("Off", "normal idle timers", C["muted"]))

    box.append(section("Stay awake for"))
    pills = []
    for name, secs in DURATIONS:
        on = active and (secs == d["duration"] if secs else not end)
        pills.append(button(name, lambda s=secs: start(s), "pill", *(["on"] if on else [])))
    box.append(hbox(*pills[:3], spacing=6, homogeneous=True))
    box.append(hbox(*pills[3:], spacing=6, homogeneous=True, margin_top=6))

    if d["stages"]:
        box.append(section("Idle timers"))
        for name, mins in d["stages"]:
            box.append(kv(name, "paused" if active else f"after {mins} min",
                          C["muted"] if active else None))
    if d["others"]:
        box.append(section("Also held by"))
        box.append(label(", ".join(d["others"]), "subtle", wrap=True, xalign=0))
    return box


if __name__ == "__main__":
    run_live(get, build, 5000, 340)
