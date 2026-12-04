#!/bin/bash
# focus — toggle focus mode (the app drawer): hide Waybar, remove gaps and rounding,
# silence notifications. Toggling again puts everything back the way it was
# (including Do Not Disturb, if it was already on before). The screen changing is
# what says it worked, so there's no notification (DESIGN.md → Be quiet by default).
#
# The state lives in this Hyprland instance's runtime folder, so a state left
# behind by a Hyprland that crashed or logged out doesn't flip the toggle the
# wrong way round in the next one (a fresh Waybar is always shown).
set -u
STATE="${XDG_RUNTIME_DIR:-/tmp}/hypr/${HYPRLAND_INSTANCE_SIGNATURE:?not run from Hyprland}/focus-mode"

set_look() {  # off: no gaps or rounding; on: the theme's (rice.toml via theme.lua)
    if [ "$1" = off ]; then
        hyprctl dispatch "function() hl.config({ general = { gaps_in = 0, gaps_out = 0 }, decoration = { rounding = 0 } }) end" >/dev/null
    else
        hyprctl dispatch "function() local t = dofile(os.getenv('HOME') .. '/.config/hypr/theme.lua'); hl.config({ general = { gaps_in = t.gaps_in, gaps_out = t.gaps_out }, decoration = { rounding = t.radius } }) end" >/dev/null
    fi
}

if [ ! -f "$STATE" ]; then
    # remember only whether Do Not Disturb was already on; the look comes from the theme
    swaync-client -D 2>/dev/null > "$STATE" || echo false > "$STATE"
    swaync-client -dn >/dev/null 2>&1
    pkill -SIGUSR1 -x waybar                      # SIGUSR1 toggles Waybar's visibility
    set_look off
else
    read -r dnd < "$STATE"
    rm -f "$STATE"
    set_look on
    pkill -SIGUSR1 -x waybar
    [ "$dnd" = "true" ] || swaync-client -df >/dev/null 2>&1
fi
