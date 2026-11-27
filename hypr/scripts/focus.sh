#!/bin/bash
# focus — toggle focus mode (SUPER+Z): hide Waybar, remove gaps and rounding,
# silence notifications. Toggling again puts everything back the way it was
# (including Do Not Disturb, if it was already on before).
STATE="${XDG_RUNTIME_DIR:-/tmp}/focus-mode"

# gaps come back as {"css": "5 5 5 5"}, rounding as {"int": 8}; take the first number
opt() { hyprctl getoption "$1" -j | jq -r '(.css // .custom // .int | tostring) | split(" ")[0] | select(test("^[0-9]+$"))'; }
set_look() {  # gaps_in gaps_out rounding
    hyprctl dispatch "function() hl.config({ general = { gaps_in = $1, gaps_out = $2 }, decoration = { rounding = $3 } }) end" >/dev/null
}

if [ ! -f "$STATE" ]; then
    # save what to restore: current look, and whether DND was already on
    printf '%s %s %s %s\n' "$(opt general:gaps_in)" "$(opt general:gaps_out)" "$(opt decoration:rounding)" \
        "$(swaync-client -D 2>/dev/null)" > "$STATE"
    notify-send -a focus -t 1500 -i weather-clear-night "Focus mode" "On — SUPER+Z to leave" 2>/dev/null
    sleep 0.4                                     # let the note show before DND hides it
    swaync-client -dn >/dev/null 2>&1
    pkill -SIGUSR1 -x waybar                      # SIGUSR1 toggles Waybar's visibility
    set_look 0 0 0
else
    read -r gin gout round dnd < "$STATE"
    rm -f "$STATE"
    set_look "${gin:-5}" "${gout:-20}" "${round:-8}"
    pkill -SIGUSR1 -x waybar
    [ "$dnd" = "true" ] || swaync-client -df >/dev/null 2>&1
    notify-send -a focus -t 1500 -i weather-clear "Focus mode" "Off" 2>/dev/null
fi
