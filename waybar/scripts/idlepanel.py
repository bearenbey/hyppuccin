#!/usr/bin/env -S python3 -B
"""Keep-awake drawer: hold off the idle timers (dim, lock, screen off) for a while or
until turned off. Opened by clicking the bar's keep-awake module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (live, run_live, header, section, switch, hero, kv, vbox, pill, pill_row,
                   bar_signal, label, C, S)

import time
import idle as I
from common import time_format

TIME = time_format()   # a time of day as the bar's clock shows it
DURATIONS = (("30 min", 1800), ("1 hour", 3600), ("2 hours", 7200), ("4 hours", 14400), ("Until off", None))


def get():
    active, end = I.status()
    return {"active": active, "end": end, "duration": I.duration() if end else None,
            "stages": I.stages(), "others": I.others(),
            "minute": int(time.time() // 60)}


def changed():
    bar_signal(I.SIGNAL)
    live.refresh(delay=300)


def start(seconds):
    I.start(seconds)
    changed()


def toggle(state):
    I.start() if state else I.stop()
    changed()


def build(d):
    active, end = d["active"], d["end"]
    box = vbox(header(I.ON if active else I.OFF, "Keep awake", switch(active, toggle)))
    if active:
        left = (end - time.time()) / 60 if end else None
        sub = (f"Until {time.strftime(TIME, time.localtime(end))} · {left:.0f} min left"
               if end else "Until turned off")
        box.append(hero("Awake", sub, C["yellow"]))
    else:
        box.append(hero("Off", "Normal idle timers", C["muted"]))

    box.append(section("Stay awake for"))
    pills = [pill(name, lambda s=secs: start(s), active and (secs == d["duration"] if secs else not end))
             for name, secs in DURATIONS]
    box.append(pill_row(*pills[:3]))
    box.append(pill_row(*pills[3:], margin_top=S))

    if d["stages"]:
        box.append(section("Idle timers"))
        for name, mins in d["stages"]:
            box.append(kv(name, "Paused" if active else f"After {mins} min",
                          C["muted"] if active else None))
    if d["others"]:
        box.append(section("Also held by"))
        box.append(label(", ".join(d["others"]), "subtle", wrap=True, xalign=0))
    return box


if __name__ == "__main__":
    run_live(get, build, 5000)
