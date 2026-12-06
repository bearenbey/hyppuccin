"""Power: power mode, battery, keep awake, idle timers (rice.toml [idle]), suspend
(rice.toml [power]) and the session."""
import shutil

import battery as BAT
import idle as IDLE
import panel
from panel import C, S, hbox, sh, switch, vbox

from core import ROOT, in_popup, later, lead, live_refresh, save, time_of_day
from ui import WARN, confirm_button, embedded, group, needs, page, pill, row, spin, value


def power_get():
    st = BAT.state()
    active, end = IDLE.status()
    if st:
        st = {k: (round(v, 1) if isinstance(v, float) else v) for k, v in st.items()}
    return {"bat": st, "profile": BAT.profile(), "ppd": bool(shutil.which("powerprofilesctl")),
            "awake": active, "until": end, "dur": IDLE.duration()}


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
    glyph, role, _cls, _sub = BAT.look(b)   # the bar's and the drawer's glyph and colour
    rows = [row(f"{b['cap']}%", sub, icon=glyph, icon_color=C[role], hero=True)]
    if b["health"]:
        rows.append(row("Health", "Capacity now compared to when it was new", value(f"{b['health']}%")))
    if b["cycles"]:
        rows.append(row("Charge cycles", None, value(str(b["cycles"]))))
    if w:
        rows.append(row("Power draw", None, value(f"{w:.1f} W", mono=True)))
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
    elif not d["ppd"]:
        box.append(group("Power mode", needs("Power mode", "power-profiles-daemon")))
    else:
        box.append(group("Power mode", row(
            "Power mode", "Not running",
            pill("Start it", lambda: in_popup("rice-popup", "Power mode",
                                              "sudo systemctl enable --now power-profiles-daemon.service",
                                              on_done=lambda: live_refresh(force=True))),
            icon=WARN, icon_color=C["yellow"])))
    if d["bat"]:
        box.append(battery_group(d["bat"]))

    if d["awake"]:
        sub = f"On until {time_of_day(d['until'])}" if d["until"] else \
            "On until you turn it off"
    else:
        sub = "Off: the idle timers below apply"
    choices = [(30 * 60, "30 min"), (3600, "1 hour"), (7200, "2 hours"), (None, "Until off")]
    box.append(group("Keep awake", row("Keep awake", sub, switch(d["awake"], lambda on: keep_awake(None, on)),
                                       icon="\U000F04B3", icon_color=C["yellow"] if d["awake"] else None),
                     row("For", "Nothing dims, locks or turns off", hbox(
                         *[pill(t, lambda sec=sec: keep_awake(sec), on=d["awake"] and d["dur"] == sec)
                           for sec, t in choices], spacing=S))))
    return box


def power_page(win):
    L = lead()
    idle = L["idle"]
    suspend = L["power"]
    on = bool(suspend["suspend"])   # as the templates read it

    def minutes(key):
        return spin("idle", key, idle[key], 0, 240)

    def allow(state):
        save("power", "suspend", state)
        later(win.reload, "power", ms=150)   # the rows below follow the switch

    timers = [row("Dim screen after", "Minutes without input, 0 for never", minutes("dim")),
              row("Lock after", "Minutes, 0 for never", minutes("lock")),
              row("Screens off after", "Minutes, 0 for never", minutes("screen_off"))]
    if on:
        timers.append(row("Suspend after", "Minutes, 0 for never",
                          spin("power", "suspend_after", suspend["suspend_after"], 0, 240)))
    session = [pill("Lock", lambda: sh(str(ROOT / "hypr/scripts/lock.sh")))]
    if on:
        session.append(pill("Suspend", lambda: sh("systemctl", "suspend")))   # hypridle locks first
    return page(
        "Power", "Power mode, battery, staying awake, idle timers, suspend and the session.",
        embedded(power_get, power_build, 3000),
        group("When idle", *timers),
        group("Suspend",
              row("Suspend", "Some computers wake to a black screen (often with NVIDIA or a dock)", switch(on, allow), icon="\U000F0904"),
              row("Closing the lid", "Only locks while another screen is connected" if on else None,
                  value("Suspends" if on else "Locks the screen"))),
        group("Session",
              row("Lock or leave", "Two clicks for the last three", hbox(
                      *session,
                      confirm_button("Log out", ["sh", "-c", "hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'"]),
                      confirm_button("Reboot", ["systemctl", "reboot"]),
                      confirm_button("Shut down", ["systemctl", "poweroff"]), spacing=S))),
    )
