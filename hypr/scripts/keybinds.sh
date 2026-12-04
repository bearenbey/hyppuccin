#!/bin/bash
# keybinds — searchable cheatsheet of every Hyprland bind (SUPER+/).
# Read live from `hyprctl binds`, using each bind's description "Category|Text"
# (set in hyprland.lua), so it always matches the running config.
pkill -x rofi && exit 0          # pressing it again closes it
root=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)

hyprctl binds -j | python3 -I -B -c '
import json, sys
sys.path.insert(0, sys.argv[1])   # tools/: the key names Settings shows too
from keynames import key_name
MODS = [(64, "SUPER"), (4, "CTRL"), (8, "ALT"), (1, "SHIFT")]

rows, seen, folded = [], set(), set()
for b in json.load(sys.stdin):
    if not b.get("has_description"):
        continue
    cat, _, text = b["description"].partition("|")
    if not text:
        cat, text = "Other", cat
    mods = [n for m, n in MODS if b["modmask"] & m]
    key = key_name(b["key"])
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
' "$root/tools" | rofi -dmenu -i -no-custom -p "Keys" -theme ~/.config/rofi/cheatsheet.rasi >/dev/null
