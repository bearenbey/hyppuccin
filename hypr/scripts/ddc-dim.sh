#!/bin/bash
# Dim / restore the external monitor's brightness over DDC/CI (used by hypridle).
# Usage: ddc-dim.sh dim | restore
BUS=4          # `ddcutil detect` → the external monitor (brightness.py reads BUS and DIM from here)
DIM=10         # brightness while idle (0-100)
STATE="${XDG_RUNTIME_DIR:-/tmp}/ddc-dim.brightness"
ddc() { ddcutil --bus "$BUS" --noverify --sleep-multiplier 0.5 "$@"; }

case "$1" in
  dim)
    [ -f "$STATE" ] && exit 0      # already dimmed; keep the saved value
    cur=$(ddc getvcp 10 --brief | awk '{print $4}')
    [ -n "$cur" ] || exit 1
    echo "$cur" > "$STATE"
    [ "$cur" -gt "$DIM" ] && ddc setvcp 10 "$DIM"
    ;;
  restore)
    [ -f "$STATE" ] || exit 0
    ddc setvcp 10 "$(cat "$STATE")" && rm -f "$STATE"
    ;;
  *) echo "usage: $0 dim|restore" >&2; exit 2 ;;
esac
