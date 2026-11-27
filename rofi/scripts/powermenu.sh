#!/usr/bin/env bash
# rofi power menu.
# Keys: ←/→ move · Enter select · l e r p shortcuts
# No Suspend: the screen stays black on resume on this machine (NVIDIA + dock). · Esc close

THEME="$HOME/.config/rofi/powermenu.rasi"
. "$HOME/.config/hypr/scripts/theme.sh"   # FONT_UI

tile() { # glyph, label
    printf "<span font='$FONT_UI 22'>%s</span>\n<span font='$FONT_UI Medium 11'>%s</span>" "$1" "$2"
}

# Toggle: pressing the key again closes it
pkill -x rofi && exit 0

menu() {
    {
        tile "󰌾" "Lock";      printf '|'
        tile "󰍃" "Log out";   printf '|'
        tile "󰜉" "Reboot";    printf '|'
        tile "󰐥" "Shut down"
    } | rofi -dmenu -eh 3 -sep '|' -markup-rows -format i -no-custom \
        -theme "$THEME" \
        -mesg "$(uptime -p)" \
        -kb-move-char-back "" -kb-move-char-forward "" \
        -kb-row-left "Left" -kb-row-right "Right" \
        -kb-select-1 "l" -kb-select-2 "e" -kb-select-3 "r" \
        -kb-select-4 "p"
}

confirm() { # label
    {
        tile "󰄬" "$1"; printf '|'
        tile "󰅖" "Cancel"
    } | rofi -dmenu -eh 3 -sep '|' -markup-rows -format i -no-custom \
        -theme "$THEME" \
        -theme-str 'window { width: 280px; } listview { columns: 2; }' \
        -mesg "$1?" \
        -kb-move-char-back "" -kb-move-char-forward "" \
        -kb-row-left "Left" -kb-row-right "Right" \
        -kb-select-1 "y" -kb-select-2 "n"
}

case "$(menu)" in
    0) ~/.config/hypr/scripts/lock.sh ;;
    1) [ "$(confirm 'Log out')"   = 0 ] && { hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'; } ;;
    2) [ "$(confirm 'Reboot')"    = 0 ] && systemctl reboot ;;
    3) [ "$(confirm 'Shut down')" = 0 ] && systemctl poweroff ;;
esac
