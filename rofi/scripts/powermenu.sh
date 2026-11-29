#!/usr/bin/env bash
# rofi power menu (SUPER+Escape, Waybar power button).
# Keys: ←/→ move · Enter select · l e r p shortcuts · Esc close
# No Suspend: the screen stays black on resume on this machine (NVIDIA + dock).

# Toggle: pressing the key again closes it
pkill -x rofi && exit 0

THEME="$HOME/.config/rofi/powermenu.rasi"
# shellcheck source=SCRIPTDIR/../../hypr/scripts/theme.sh
. "$HOME/.config/hypr/scripts/theme.sh"   # FONT_UI

tile() { # glyph, label
    printf "<span font='%s 22'>%s</span>\n<span font='%s Medium 11'>%s</span>" "$FONT_UI" "$1" "$FONT_UI" "$2"
}

pick() { # message, more rofi options: the tiles on stdin; prints the chosen one's index
    local mesg=$1; shift
    rofi -dmenu -eh 3 -sep '|' -markup-rows -format i -no-custom \
        -theme "$THEME" -mesg "$mesg" \
        -kb-move-char-back "" -kb-move-char-forward "" \
        -kb-row-left "Left" -kb-row-right "Right" "$@"
}

menu() {
    {
        tile "󰌾" "Lock";      printf '|'
        tile "󰍃" "Log out";   printf '|'
        tile "󰜉" "Reboot";    printf '|'
        tile "󰐥" "Shut down"
    } | pick "$(uptime -p)" -kb-select-1 "l" -kb-select-2 "e" -kb-select-3 "r" -kb-select-4 "p"
}

confirm() { # label
    { tile "󰄬" "$1"; printf '|'; tile "󰅖" "Cancel"; } |
        pick "$1?" -theme-str 'window { width: 280px; } listview { columns: 2; }' -kb-select-1 "y" -kb-select-2 "n"
}

case "$(menu)" in
    0) ~/.config/hypr/scripts/lock.sh ;;
    1) [ "$(confirm 'Log out')"   = 0 ] && { hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'; } ;;
    2) [ "$(confirm 'Reboot')"    = 0 ] && systemctl reboot ;;
    3) [ "$(confirm 'Shut down')" = 0 ] && systemctl poweroff ;;
esac
