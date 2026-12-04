#!/usr/bin/env -S python3 -B
"""Updates drawer: pending repo + AUR packages, check again, run the update.
Opened by clicking the bar's updates module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (live, run_live, background, header, section, hero, kv, vbox, item, item_list, scrolled,
                   button, footer, label, popup, sh, C, S, SIZE)

import os
import sys
import updates as U

SYSUPDATE = os.path.expanduser("~/.config/hypr/scripts/sysupdate.sh")
checking = [False]


def get():
    return {"data": U.load(), "checking": checking[0]}


def check():
    checking[0] = True
    live.refresh(force=True)

    def work():
        # its own process: the check still finishes (and updates the bar) if the drawer
        # closes first. It can take minutes (two network checks of up to 120 s each).
        sh(sys.executable, "-B", U.__file__, "check", wait=True, timeout=300)
        checking[0] = False
        live.refresh(delay=10)
    background(work)


def update_now():
    popup("sysupdate", "System update", SYSUPDATE)


def build(d):
    data = d["data"]
    right = "checking…" if d["checking"] else (f"checked {U.ago(data['time'])}" if data else "")
    box = vbox(header(U.ICON, "Updates", right))
    if not data:
        box.append(hero("?", "not checked yet", C["muted"]))
    else:
        repo, aur, errors = data["repo"], data["aur"], data.get("errors", [])
        n = len(repo) + len(aur)
        if n:
            box.append(hero(str(n), "package" + ("s" if n != 1 else "") + " to update",
                            C["yellow"] if n >= 25 else C["teal"]))
        elif errors:
            box.append(hero("?", "couldn't check", C["muted"]))
        else:
            box.append(hero("Up to date", "nothing to install", C["green"]))
        box.append(vbox(kv("Official repos", str(len(repo))), kv("AUR", str(len(aur))), margin_top=S))
        for e in errors:
            box.append(label(e, "note"))
        if n:
            box.append(section("Packages"))
            rows = [item("\U000F03D3" if p["src"] == "repo" else "\U000F0AB8", p["name"],
                         f"{p['old']}  →  {p['new']}", "AUR" if p["src"] == "aur" else "")
                    for p in repo + aur]
            box.append(scrolled(item_list(rows), SIZE["row"] * 9))
    # the footer's flat buttons; Update now is the drawer's main action (class primary)
    box.append(footer(button("\U000F0450  Check now", check, sensitive=not d["checking"]),
                      right=[button("\U000F06B0  Update now", update_now, "flat", "primary")]))
    return box


if __name__ == "__main__":
    run_live(get, build, 3000)
