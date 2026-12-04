#!/bin/bash
# keybinds — searchable cheatsheet of every Hyprland bind (SUPER+/).
# Read live from `hyprctl binds`, using each bind's description "Category|Text"
# (set in hyprland.lua), so it always matches the running config.
pkill -x rofi && exit 0          # pressing it again closes it

hyprctl binds -j | python3 -I -c '
import json, sys
MODS = [(64, "SUPER"), (4, "CTRL"), (8, "ALT"), (1, "SHIFT")]
KEYS = {"left": "←", "right": "→", "up": "↑", "down": "↓", "Return": "Enter",
        "space": "Space", "ESCAPE": "Esc", "Escape": "Esc", "period": ".", "equal": "=",
        "minus": "-", "slash": "/", "Print": "PrtSc",
        "mouse:272": "Left drag", "mouse:273": "Right drag",
        "mouse_down": "Scroll ↓", "mouse_up": "Scroll ↑", "switch:on:Lid Switch": "Lid closed",
        "XF86AudioRaiseVolume": "Vol +", "XF86AudioLowerVolume": "Vol −",
        "XF86MonBrightnessUp": "Brightness +", "XF86MonBrightnessDown": "Brightness −",
        "XF86AudioMute": "Mute key", "XF86AudioMicMute": "Mic mute key",
        "XF86AudioNext": "Next key", "XF86AudioPrev": "Prev key",
        "XF86AudioPlay": "Play key", "XF86AudioPause": "Pause key"}

rows, seen, folded = [], set(), set()
for b in json.load(sys.stdin):
    if not b.get("has_description"):
        continue
    cat, _, text = b["description"].partition("|")
    if not text:
        cat, text = "Other", cat
    mods = [n for m, n in MODS if b["modmask"] & m]
    key = KEYS.get(b["key"], b["key"].upper() if len(b["key"]) == 1 else b["key"])
    # fold "workspace 1…10" binds into one row each
    if cat == "Workspaces" and text.split()[-1].isdigit() and "workspace" in text:
        label = text.rsplit(" ", 1)[0]
        if label not in folded:
            folded.add(label)
            rows.append((cat, " + ".join(mods + ["1…0"]), label + " 1–10"))
        continue
    combo = " + ".join(mods + [key])
    if (combo, text) in seen:
        continue
    seen.add((combo, text))
    rows.append((cat, combo, text))

# columns as wide as their longest entry, plus a gap
wc, wk = (max((len(r[i]) for r in rows), default=0) + 2 for i in (0, 1))
for cat, combo, text in rows:
    print(f"{cat:<{wc}}{combo:<{wk}}{text}")
' | rofi -dmenu -i -no-custom -p "Keys" -theme ~/.config/rofi/cheatsheet.rasi >/dev/null
