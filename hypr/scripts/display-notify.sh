#!/usr/bin/env bash
# A notification when an external screen is plugged in or out, so a screen
# lighting up or the laptop panel switching off is never a mystery. hyprland.lua
# runs it from its monitor.added / monitor.removed handlers; the button opens
# Settings → Displays.
#   display-notify.sh added|removed OUTPUT on|off|still|none   (the laptop screen now; still: on, as before; none: there isn't one)
set -u
event=${1:-} output=${2:-} laptop=${3:-}
[[ $event == added || $event == removed ]] && [[ -n $output ]] || { echo "usage: $0 added|removed OUTPUT on|off|still|none" >&2; exit 2; }

# Not at login: an external screen probed late arrives as a hotplug a few seconds in.
started=$(ps -o etimes= -p "$(pgrep -xo Hyprland)" 2>/dev/null | tr -d ' ')
(( ${started:-0} < 30 )) && exit 0

if [[ $event == added ]]; then
    name=$(hyprctl monitors all -j 2>/dev/null |
           jq -r --arg o "$output" '.[] | select(.name == $o) | "\(.make) \(.model)" | gsub("^ +| +$"; "")')
    title="Display connected"
    body="${name:+$name (}$output${name:+)}"   # its output alone when it has no name
    [[ $laptop == off ]] && body+=". The laptop screen is off while it's connected."
else
    title="Display disconnected"
    body="$output"
    [[ $laptop == on ]] && body+=". Back to the laptop screen."
fi

action=$(notify-send -a Displays -i video-display -A open="Display settings" "$title" "$body" 2>/dev/null)
[[ $action != open ]] || exec "$HOME/.local/bin/rice-settings" displays
