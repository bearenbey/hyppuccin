#!/usr/bin/env bash
# rofi power menu (SUPER+Escape, Waybar power button).
# Keys: ←/→ move · Enter select · l (s) e r p shortcuts · Esc close
# Suspend only when it's turned on (rice.toml [power], Settings → Power): on some
# computers the screen stays black after waking.

# Toggle: pressing the key again closes it
pkill -x rofi && exit 0

THEME="$HOME/.config/rofi/powermenu.rasi"
# shellcheck source=SCRIPTDIR/../../hypr/scripts/theme.sh
. "$HOME/.config/hypr/scripts/theme.sh"   # FONT_UI, SUSPEND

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

# The tiles: glyph, label and the key that picks it
ITEMS=("󰌾|Lock|l")
[[ ${SUSPEND:-0} == 1 ]] && ITEMS+=("󰤄|Suspend|s")
ITEMS+=("󰍃|Log out|e" "󰜉|Reboot|r" "󰐥|Shut down|p")

menu() { # prints the chosen tile's label
    local -a keys=()
    local i glyph label choice
    for i in "${!ITEMS[@]}"; do keys+=( "-kb-select-$((i + 1))" "${ITEMS[$i]##*|}" ); done
    # 100 px a tile, 8 px between them, 16 px padding each side (as powermenu.rasi's 4)
    choice=$(for i in "${!ITEMS[@]}"; do
                 IFS='|' read -r glyph label _ <<<"${ITEMS[$i]}"
                 (( i )) && printf '|'
                 tile "$glyph" "$label"
             done | pick "$(uptime -p)" "${keys[@]}" \
                 -theme-str "window { width: $(( ${#ITEMS[@]} * 108 + 24 ))px; } listview { columns: ${#ITEMS[@]}; }")
    [[ -n $choice ]] || return
    IFS='|' read -r _ label _ <<<"${ITEMS[$choice]}"
    printf '%s' "$label"
}

confirm() { # label
    { tile "󰄬" "$1"; printf '|'; tile "󰅖" "Cancel"; } |
        pick "$1?" -theme-str 'window { width: 280px; } listview { columns: 2; }' -kb-select-1 "y" -kb-select-2 "n"
}

case "$(menu)" in
    Lock)        ~/.config/hypr/scripts/lock.sh ;;
    Suspend)     systemctl suspend ;;   # hypridle locks first
    "Log out")   [ "$(confirm 'Log out')"   = 0 ] && { hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'; } ;;
    Reboot)      [ "$(confirm 'Reboot')"    = 0 ] && systemctl reboot ;;
    "Shut down") [ "$(confirm 'Shut down')" = 0 ] && systemctl poweroff ;;
esac
