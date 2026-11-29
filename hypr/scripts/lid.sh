#!/usr/bin/env bash
# Closing the lid with suspend turned on (rice.toml [power], Settings → Power;
# hyprland.lua binds the lid here only then): suspend, unless another screen is
# connected. Then the desktop carries on there, and the lid only locks.
#   lid.sh suspend
if [[ $1 == suspend ]] &&
   ! hyprctl monitors -j | jq -e 'any(.[]; .name | test("^(eDP|LVDS|DSI)") | not)' >/dev/null; then
    exec systemctl suspend   # hypridle locks first (before_sleep_cmd, inhibit_sleep)
fi
exec "$HOME/.config/hypr/scripts/lock.sh"
