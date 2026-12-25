#!/bin/bash
# focus — toggle focus mode (the app drawer): hide the bar, remove gaps and rounding,
# silence notifications. Toggling again puts everything back the way it was. Do not
# disturb stays as you set it: focus mode's quiet is its own. The screen changing is
# what says it worked, so there's no notification (DESIGN.md → Be quiet by default).
#
# The state lives in this Hyprland instance's runtime folder, so a state left
# behind by a Hyprland that crashed or logged out doesn't flip the toggle the
# wrong way round in the next one (a fresh bar is always shown).
set -u
BIN="$(dirname "$(readlink -f "$0")")/../../bin"
RUN=${XDG_RUNTIME_DIR:-}
[[ $RUN == /* ]] || RUN=/tmp             # as hyprland.lua and the bar have it: a whole path, or none
STATE="$RUN/hypr/${HYPRLAND_INSTANCE_SIGNATURE:?not run from Hyprland}/focus-mode"

set_look() {  # off: no gaps or rounding; on: the theme's (rice.toml via theme.lua)
    if [ "$1" = off ]; then
        hyprctl dispatch "function() hl.config({ general = { gaps_in = 0, gaps_out = 0 }, decoration = { rounding = 0 } }) end" >/dev/null
    else
        hyprctl dispatch "function() local t = dofile(os.getenv('HOME') .. '/.config/hypr/theme.lua'); hl.config({ general = { gaps_in = t.gaps_in, gaps_out = t.gaps_out }, decoration = { rounding = t.radius } }) end" >/dev/null
    fi
}

if [ ! -f "$STATE" ]; then
    : > "$STATE" || exit 1                 # without it, the next press couldn't turn it off
    "$BIN/notifications" quiet on
    "$BIN/desktop" hide bar                # its room goes to the windows
    set_look off
else
    rm -f "$STATE"
    set_look on
    "$BIN/desktop" show bar
    "$BIN/notifications" quiet off
fi
