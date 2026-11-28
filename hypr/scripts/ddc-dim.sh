#!/bin/bash
# Dim / restore the external monitor's brightness over DDC/CI (used by hypridle).
# Usage: ddc-dim.sh dim | restore
set -euo pipefail
BUS=4          # `ddcutil detect` → the external monitor (brightness.py reads BUS and DIM from here)
DIM=10         # brightness while idle (0-100)
STATE="${XDG_RUNTIME_DIR:-/tmp}/ddc-dim.brightness"   # the brightness to restore, while dimmed
ddc() { ddcutil --bus "$BUS" --noverify --sleep-multiplier 0.5 "$@"; }

case "${1:-}" in
  dim)
    [ -f "$STATE" ] && exit 0      # already dimmed; keep the saved value
    cur=$(ddc getvcp 10 --brief | awk '{print $4}')
    [[ $cur =~ ^[0-9]+$ ]] || exit 1   # no answer (or an error) from the monitor
    echo "$cur" > "$STATE"
    if [ "$cur" -gt "$DIM" ]; then ddc setvcp 10 "$DIM"; fi
    ;;
  restore)
    [ -f "$STATE" ] || exit 0
    ddc setvcp 10 "$(cat "$STATE")" && rm -f "$STATE"
    ;;
  *) echo "usage: $0 dim|restore" >&2; exit 2 ;;
esac
