"""Power: power mode, battery, keep awake, idle timers (rice.toml [idle]), suspend
(rice.toml [power]) and the session."""
import time

import battery as BAT
import idle as IDLE
import panel
from panel import C, S, hbox, sh, switch, vbox

from core import ROOT, later, lead, live_refresh, save
from ui import confirm_button, embedded, group, page, pill, row, spin, value


def power_get():
    st = BAT.state()
    active, end = IDLE.status()
    if st:
        st = {k: (round(v, 1) if isinstance(v, float) else v) for k, v in st.items()}
    return {"bat": st, "profile": BAT.profile(), "awake": active, "until": end, "dur": IDLE.duration()}


def keep_awake(seconds=None, on=True):
    if on:
        IDLE.start(seconds)
    else:
        IDLE.stop()
    panel.bar_signal(IDLE.SIGNAL)   # also wakes bard.py, which draws the bar's idle icon
    live_refresh(delay=300)


def battery_group(b):
    w = b["watts"] or 0
    if b["charging"]:
        sub = "Charging" + (f" · {BAT.hm((b['full'] - b['now']) / w)} to full" if w else "")
    elif b["holding"]:
        sub = "Plugged in, not charging"
    elif w:
        sub = f"On battery · {BAT.hm(b['now'] / w)} left"
    else:
        sub = b["status"]
    rows = [row(f"{b['cap']}%", sub, icon=BAT.ICONS[min(len(BAT.ICONS) - 1, b["cap"] * len(BAT.ICONS) // 101)],
                icon_color=C["green"] if b["ac"] else C["teal"], hero=True)]
    if b["health"]:
        rows.append(row("Health", "Capacity now compared to when it was new", value(f"{b['health']}%")))
    if b["cycles"]:
        rows.append(row("Charge cycles", None, value(str(b["cycles"]))))
    if w:
        rows.append(row("Power draw", None, value(f"{w:.1f} W")))
    if b["limit"]:
        rows.append(row("Charge limit", "Set by the firmware", value(f"{b['limit']}%")))
    if b["model"]:
        rows.append(row("Battery", None, value(b["model"])))
    return group("Battery", *rows)


def power_build(d):
    box = vbox()
    prof = d["profile"]
    if prof:
        what = {"power-saver": "Quieter and cooler, longer on battery", "balanced": "The default",
                "performance": "Fans and clocks up, for games and builds"}.get(prof, prof)
        box.append(group("Power mode", row("Power mode", what, hbox(
            *[pill(lab, lambda n=name: (sh("powerprofilesctl", "set", n), live_refresh(delay=400)),
                   on=name == prof) for name, lab in BAT.PROFILES], spacing=S), icon="\U000F0241")))
    else:
        box.append(group("Power mode", row("power-profiles-daemon isn't running", icon="\U000F0241")))
    if d["bat"]:
        box.append(battery_group(d["bat"]))

    if d["awake"]:
        sub = f"On until {time.strftime('%H:%M', time.localtime(d['until']))}" if d["until"] else \
            "On until you turn it off"
    else:
        sub = "Off: the idle timers below apply"
    choices = [(30 * 60, "30 min"), (3600, "1 hour"), (7200, "2 hours"), (None, "Until off")]
    box.append(group("Keep awake", row("Keep awake", sub, switch(d["awake"], lambda on: keep_awake(None, on)),
                                       icon="\U000F0176", icon_color=C["yellow"] if d["awake"] else None),
                     row("For", "No dimming, locking or screens off meanwhile", hbox(
                         *[pill(t, lambda sec=sec: keep_awake(sec), on=d["awake"] and d["dur"] == sec)
                           for sec, t in choices], spacing=S))))
    return box


def power_page(win):
    L = lead()
    idle = L["idle"]
    suspend = {"suspend": False, "suspend_after": 0, **L.get("power", {})}   # [power] may be missing
    on = bool(suspend["suspend"])   # as the templates read it

    def minutes(key):
        return spin("idle", key, idle[key], 0, 240)

    def allow(state):
        save("power", "suspend", state)
        later(win.reload, "power", ms=150)   # the rows below follow the switch

    timers = [row("Dim the screen after", "Minutes without input; 0 = never", minutes("dim")),
              row("Lock after", "Minutes; 0 = never", minutes("lock")),
              row("Turn screens off after", "Minutes; 0 = never", minutes("screen_off"))]
    if on:
        timers.append(row("Suspend after", "Minutes; 0 = never",
                          spin("power", "suspend_after", suspend["suspend_after"], 0, 240)))
    session = [pill("Lock", lambda: sh(str(ROOT / "hypr/scripts/lock.sh")))]
    if on:
        session.append(pill("Suspend", lambda: sh("systemctl", "suspend")))   # hypridle locks first
    return page(
        "Power", "Power mode, battery, staying awake, idle timers, suspend and the session.",
        embedded(power_get, power_build, 3000),
        group("When idle", *timers),
        group("Suspend",
              row("Suspend", "Off unless you turn it on: on some computers (often with NVIDIA, or a dock) "
                  "the screen stays black after waking", switch(on, allow), icon="\U000F0904"),
              row("Closing the lid", "Only locks while another screen is connected" if on else None,
                  value("Suspends" if on else "Locks the screen")),
              row("Sleep key", None, value("Suspends" if on else "Does nothing"))),
        group("Session",
              row("Lock, suspend, log out, reboot or shut down" if on else "Lock, log out, reboot or shut down",
                  "The last three ask for a second click", hbox(
                      *session,
                      confirm_button("Log out", ["sh", "-c", "hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'"]),
                      confirm_button("Reboot", ["systemctl", "reboot"]),
                      confirm_button("Shut down", ["systemctl", "poweroff"]), spacing=S))),
    )
