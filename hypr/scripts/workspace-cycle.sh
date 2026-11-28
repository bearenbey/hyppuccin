#!/bin/bash
# Cycle workspaces in a loop: 1 → 2 → … → last → 1  (SUPER+Tab / SUPER+SHIFT+Tab)
# Usage: workspace-cycle.sh next|prev
# "last" is 5 (Waybar always shows 1–5), or higher if a higher workspace has windows.
set -euo pipefail
MIN_LAST=5

cur=$(hyprctl activeworkspace -j | jq '.id')
last=$(hyprctl workspaces -j | jq --argjson min "$MIN_LAST" '[.[].id | select(. > 0)] + [$min] | max')
[ "$cur" -gt 0 ] 2>/dev/null || cur=1        # on a special workspace: treat as 1

case "${1:-}" in
    next) target=$(( cur % last + 1 )) ;;
    prev) target=$(( (cur + last - 2) % last + 1 )) ;;
    *) echo "usage: $0 next|prev" >&2; exit 2 ;;
esac

hyprctl dispatch "hl.dsp.focus({ workspace = $target })" >/dev/null
