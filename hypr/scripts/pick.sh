#!/bin/bash
# pick — rofi menus that copy what you pick, from the app drawer (or keys of your
# own: Settings → Shortcuts → Desktop → Tools; none by default, DESIGN.md → Stock
# keys only).
#
#   pick.sh clipboard    clipboard history (cliphist, kept from login: hyprland.lua)
#   pick.sh emoji        emoji (rofi-emoji)
#   pick.sh calculator   a calculator: Enter copies the result (rofi-calc)
set -u
ROFI=~/.config/rofi

case ${1:-} in
    clipboard)
        # Esc picks nothing: leave the clipboard as it is (an empty pick would clear it)
        line=$(cliphist list | rofi -dmenu -display-columns 2 -theme "$ROFI/clipboard.rasi") || exit 0
        printf '%s\n' "$line" | cliphist decode | wl-copy ;;
    emoji)
        exec rofi -modi emoji -show emoji -emoji-mode copy -theme "$ROFI/emoji.rasi" ;;
    calculator)
        exec rofi -modi calc -show calc -no-show-match -no-sort \
            -calc-command "echo -n '{result}' | wl-copy" -theme "$ROFI/calc.rasi" ;;
    *) echo "usage: pick.sh clipboard|emoji|calculator" >&2; exit 2 ;;
esac
