#!/usr/bin/env -S python3 -B
"""Battery drawer: charge, time left, power draw, health.
Opened by clicking the bar's battery; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import run_live, header, section, hero, kv, vbox, meter, pill, pill_row, sh, live, C

import battery as B


def get():
    st = B.state()
    if st:  # round the noisy readings so the panel only redraws on real changes
        for k in ("now", "full", "design"):
            st[k] = round(st[k], 1)
        st["watts"] = round(st["watts"], 1)
        st["profile"] = B.profile()
    return st


def set_profile(name):
    sh("powerprofilesctl", "set", name)
    live.refresh(delay=200)


def build(st):
    if not st:
        return vbox(header(B.NONE, "Battery"), hero("None", "No battery found", C["muted"]))
    icon, role, _cls, sub = B.look(st)
    color = C[role] if role != "teal" else None   # a colour only for a status (charging, low)
    cap, watts = st["cap"], st["watts"]
    now, full, design = st["now"], st["full"], st["design"]

    box = vbox(header(icon, "Battery", st["model"]))
    box.append(hero(f"{cap}%", sub, color))
    box.append(meter(cap / 100, role))

    box.append(section("Now"))
    if st["charging"] and watts > 0.1 and full > now:
        box.append(kv("Full in", B.hm((full - now) / watts)))
    elif not st["ac"] and watts > 0.1:
        box.append(kv("Time left", B.hm(now / watts), color))
    elif st["holding"] and st["status"] == "Not charging":
        box.append(kv("Charging", f"Paused at {st['limit'] or cap}%", C["muted"]))
    box.append(kv("Power", "Plugged in" if st["ac"] else "On battery"))
    box.append(kv("Power draw", f"{watts:.1f} W" if watts > 0.1 else "—", mono=True))
    box.append(kv("Stored", f"{now:.0f} / {full:.0f} Wh"))
    if st["limit"]:
        box.append(kv("Charge limit", f"{st['limit']}%"))

    if st["profile"]:
        box.append(section("Power mode"))
        box.append(pill_row(*[pill(text, lambda n=name: set_profile(n), name == st["profile"])
                              for name, text in B.PROFILES], equal=False))   # "Performance" whole at a larger text size

    box.append(section("Health"))
    h = st["health"]
    if h:
        health_role = "green" if h >= 80 else "yellow" if h >= 60 else "red"
        box.append(kv("Capacity", f"{h}% of {design:.0f} Wh design", C[health_role]))
        box.append(meter(h / 100, health_role))
    if st["cycles"]:
        box.append(kv("Cycles", str(st["cycles"])))
    return box


if __name__ == "__main__":
    run_live(get, build, 5000)
