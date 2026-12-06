#!/usr/bin/env bash
# Closing the lid with suspend turned on (rice.toml [power], Settings → Power;
# hyprland.lua binds the lid here only then): suspend, unless another screen is
# connected. Then the desktop stays on that screen, and the lid only locks.
#
#   lid.sh suspend    what the lid runs
#   lid.sh --help     this text
case "$#:${1:-}" in
    1:suspend) ;;
    1:-h|1:--help) sed -n '2,/^[^#]/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
    *) echo "usage: lid.sh suspend | --help" >&2; exit 2 ;;
esac
if ! hyprctl monitors -j | jq -e 'any(.[]; .name | test("^(eDP|LVDS|DSI)") | not)' >/dev/null; then
    exec systemctl suspend   # hypridle locks first (before_sleep_cmd, inhibit_sleep)
fi
exec "$HOME/.config/hypr/scripts/lock.sh"
