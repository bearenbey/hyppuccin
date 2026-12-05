"""Displays: what's connected, the main display, each screen's mode / scale / VRR
with keep-or-revert (picks saved by waybar/scripts/monitors.py), brightness; and
Night light, the other screen page of the Displays tab."""
import time

import brightpanel
import monitors as M
import nightpanel
from panel import C, L, S, GLib, background, hbox, label, switch, vbox

from core import later, lead, live_refresh, run, save
from ui import (dropdown, embedded, errors, framed, group, in_place, live_page, main_action, message, page, pill, reuse,
                row)

REVERT_S = 15   # an unconfirmed monitor change undoes itself after this
LAPTOP = "Laptop screen"   # monitors.kind() of the built-in panel
SCREEN_ICON, LAPTOP_ICON = "\U000F0379", "\U000F0322"

# the change waiting for Keep: which monitor, its settings before and now, the countdown
confirm = {"name": None, "key": None, "old": None, "new": None, "until": 0, "label": None, "timer": 0, "error": ""}
# a forgotten display's Undo line, in its place under Remembered displays (at: where):
# made with the page, it outlives the live view's redraws
forgot = {"row": None, "say": None, "at": None}
# Detect displays' status line, under Connected: made with the page, like forgot's
detected = {"line": None, "say": None}


def change_monitor(mon, mode=None, scale=None, vrr=None):
    old = base = (mon["mode"], mon["scale"], mon["vrr"])
    if confirm["name"] == mon["name"]:
        old, base = confirm["old"], confirm["new"]   # stacked changes revert to before the first
    elif confirm["name"]:
        keep()
    new = (mode or base[0], base[1] if scale is None else scale, base[2] if vrr is None else vrr)
    if new == base:
        return
    err = M.apply(mon["name"], *new)
    confirm["error"] = err or ""
    if not err:
        confirm.update(name=mon["name"], key=mon["key"], old=old, new=new, until=time.monotonic() + REVERT_S)
        if not confirm["timer"]:
            confirm["timer"] = GLib.timeout_add(250, _countdown)
    live_refresh(delay=600)


def _countdown():
    if not confirm["name"]:
        confirm["timer"] = 0
        return False
    left = confirm["until"] - time.monotonic()
    if left <= 0:
        confirm["timer"] = 0
        revert()
        return False
    if confirm["label"]:
        confirm["label"].set_label(f"Keep these display settings? Reverting in {int(left) + 1} s")
    return True


def keep():
    if confirm["name"]:
        M.save(confirm["key"], *confirm["new"])
        confirm["name"] = None
        live_refresh(force=True)


def revert():
    if confirm["name"]:
        M.apply(confirm["name"], *confirm["old"])
        confirm["name"] = None
        live_refresh(delay=600)


def displays_get():
    return {"mons": M.outputs(), "saved": M.saved(), "displays": lead().get("displays", {}),
            "confirm": confirm["name"], "error": confirm["error"], "bright": brightpanel.get()}


def detect_displays():
    """Look again: re-apply the display rules (the laptop panel follows what's plugged
    in, and a screen that stayed dark gets its mode), wake every screen, then say what
    is there."""
    revert()   # a change waiting for Keep would be undone by the reload anyway
    say = detected["say"]
    say("Looking for displays…", tone="muted")

    def work():
        run("hyprctl", "reload")
        run("hyprctl", "dispatch", 'hl.dsp.dpms({ action = "on" })')
        time.sleep(1.5)   # outputs come back a moment after the reload
        mons = M.outputs()
        on = [m["desc"] for m in mons if not m["disabled"]]
        off = [m["desc"] for m in mons if m["disabled"]]
        later(say, f"Found {len(mons)}: " + ", ".join(on) + (f" (off: {', '.join(off)})" if off else ""))
        later(lambda: live_refresh(force=True))
    background(work)


def display_title(m):
    return f"Laptop screen · {m['desc']}" if m["kind"] == LAPTOP else m["desc"]


def displays_overview(d):
    """What's connected and why the laptop screen is on or off, Detect displays; then
    the main display and the laptop screen next to an external one."""
    mons, saved, disp = d["mons"], d["saved"], d["displays"]
    external = [m for m in mons if m["kind"] != LAPTOP]
    rows = []
    for m in mons:
        if m["disabled"]:
            sub = (f"{m['name']} · off while an external screen is connected" if m["kind"] == LAPTOP
                   else f"{m['kind']} · {m['name']} · off")
        else:
            w, h = m["res"]
            how = "Built in" if m["kind"] == LAPTOP else m["kind"]
            sub = f"{how} · {m['name']} · {w}×{h} at {m['hz']:g} Hz · scale {m['scale']:g}"
            if m["key"] not in saved:
                sub += " · not set up yet"
        rows.append(row(display_title(m), sub, icon=SCREEN_ICON if m["kind"] != LAPTOP else LAPTOP_ICON,
                        icon_color=None if m["disabled"] else C["teal"], active=not m["disabled"]))
    rows.append(row("Detect displays", "Plugged one in or out? This looks again and wakes every screen",
                    pill("Detect", detect_displays), icon="\U000F0450"))
    setup = []
    if any(m["kind"] == LAPTOP for m in mons):
        setup.append(row("Laptop screen", "Stays on beside an external screen. Off: only the external one is used",
                         switch(bool(disp.get("laptop_screen", False)),
                                lambda on: save("displays", "laptop_screen", on))))
    # the main display: where workspaces 1–10 open (connected screens, then remembered ones)
    keys = [m["key"] for m in external] + [k for k in saved if k.startswith("desc:")]
    keys = list(dict.fromkeys([*keys, *([disp["main"]] if disp.get("main") else [])]))
    names = {m["key"]: m["desc"] for m in mons}
    setup.append(row("Main display", "Workspaces 1–10 open on it",
                    dropdown(["", *keys], disp.get("main", ""), lambda k: save("displays", "main", k),
                             names=["Any screen", *(names.get(k) or k.removeprefix("desc:") for k in keys)],
                             em=18)))
    return vbox(group("Connected", *rows), reuse(detected["line"]), group("Setup", *setup))


def remembered_displays(d):
    """Screens set up before that aren't plugged in now; their settings come back with them."""
    here = {m["key"] for m in d["mons"]}
    gone = [k for k in d["saved"] if k.startswith("desc:") and k not in here]

    def forget(k, n):
        was, place = d["saved"][k], list(d["saved"]).index(k)   # its line in the file
        M.forget(k)
        forgot["at"] = n
        forgot["say"](f"\U000F012C  Forgot {k.removeprefix('desc:')}.", undo=lambda: remember(k, was, place))
        live_refresh(force=True)

    def remember(k, was, place):
        forgot["at"] = None
        if k not in M.saved():   # set up again since (plugged in): keep that
            M.save(k, was["mode"], was["scale"], was["vrr"], at=place)
        live_refresh(force=True)   # its row comes back
    rows = []
    for n, k in enumerate(gone):
        v = d["saved"][k]
        w, h, hz = M.parse_mode(v["mode"])
        rows.append(row(k.removeprefix("desc:"), f"Not connected · saved: {w}×{h} at {hz:g} Hz, scale {v['scale']}",
                        pill("Forget", lambda k=k, n=n: forget(k, n)),
                        icon=SCREEN_ICON))
    if forgot["at"] is not None and forgot["row"]:
        rows.insert(min(forgot["at"], len(rows)), reuse(forgot["row"]))
    return group("Remembered displays", *rows) if rows else None


def monitor_group(m):
    by_res = {}
    for mode in m["modes"]:
        w, h, hz = M.parse_mode(mode)
        by_res.setdefault(f"{w}×{h}", []).append((hz, mode))
    cur = "{}×{}".format(*m["res"])
    rates = sorted(by_res.get(cur, []), reverse=True)
    scales = hbox(*[pill(f"{s:g}×", lambda s=s: change_monitor(m, scale=s), on=abs(m["scale"] - s) < 0.01)
                    for s in M.SCALES], spacing=S)
    return group(f"{display_title(m)} · {m['name']}",
                 row("Resolution", None, dropdown(list(by_res), cur,
                                                  lambda r: r != cur and change_monitor(m, mode=max(by_res[r])[1]),
                                                  em=15)),
                 row("Refresh rate", None, dropdown([md for _, md in rates], m["mode"],
                                                    lambda md: change_monitor(m, mode=md),
                                                    names=[f"{z:.2f} Hz" for z, _ in rates], em=15)),
                 row("Scale", "Text and windows bigger on the same pixels", scales),
                 row("Adaptive sync (VRR)", "Lets games drive the refresh rate",
                     switch(m["vrr"], lambda on: change_monitor(m, vrr=on))))


def displays_build(d):
    box = vbox(displays_overview(d))
    for m in d["mons"]:
        if not m["disabled"]:
            box.append(monitor_group(m))
    if (gone := remembered_displays(d)):
        box.append(gone)
    if d["confirm"]:
        confirm["label"] = label("Keep these display settings?", "ctext", hexpand=True, wrap=True)
        _countdown()
        bar = hbox(confirm["label"], pill("Revert", revert), main_action("Keep", keep), spacing=S)
        bar.add_css_class("confirm")
        box.append(bar)
    else:
        confirm["label"] = None
    if (e := errors(d)):
        box.append(e)
    bright = framed(brightpanel.build(d["bright"]))   # its own header names it
    bright.set_margin_top(L)   # as far from the groups above as a caption would be
    box.append(bright)
    return box


def displays_page(_win):
    line, say = message(xalign=0)
    forgot.update(row=in_place(line), say=say, at=None)
    detected["line"], detected["say"] = message(xalign=0)
    return page("Displays", f"Changes go back after {REVERT_S} s unless kept, and follow the monitor to any port.",
                embedded(displays_get, displays_build, 3000))


nightlight_page = live_page("Night light", "hyprsunset: warmer colours in the evening.", nightpanel.get,
                            nightpanel.build, frame=True)
