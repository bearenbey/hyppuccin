#!/usr/bin/env bash
# rofi power menu (Waybar power button).
# Keys: ←/→ move · Enter select · l (s) e r p shortcuts · Esc close
# (it has no text field, so ←/→ and the letters have no stock job in it)
# `powermenu.sh logout` (SUPER+M) goes straight to "Log out?".
# Suspend only when it's turned on (rice.toml [power], Settings → Power): on some
# computers the screen stays black after waking.

# Toggle: pressing the key again closes it
pkill -x rofi && exit 0

THEME="$HOME/.config/rofi/powermenu.rasi"
# shellcheck source=SCRIPTDIR/../../hypr/scripts/theme.sh
. "$HOME/.config/hypr/scripts/theme.sh"   # FONT_UI, WEIGHT, TYPE_*, SPACE_*, SUSPEND
# icons (DESIGN.md → Icons)
I_LOCK=$'\U000F033E'
I_SUSPEND=$'\U000F0904'
I_LOGOUT=$'\U000F0343'
I_REBOOT=$'\U000F0709'
I_POWER=$'\U000F0425'
I_YES=$'\U000F012C'
I_NO=$'\U000F0156'

tile() { # glyph, label: the glyph at display size, the label at large (DESIGN.md → Type)
    printf "<span font='%s %spx'>%s</span>\n<span font='%s %s %spx'>%s</span>" \
        "$FONT_UI" "$TYPE_DISPLAY" "$1" "$FONT_UI" "$WEIGHT" "$TYPE_LARGE" "$2"
}

pick() { # message, more rofi options: the tiles on stdin; prints the chosen one's index
    local mesg=$1; shift
    rofi -dmenu -eh 3 -sep '|' -markup-rows -format i -no-custom \
        -theme "$THEME" -mesg "$mesg" \
        -kb-move-char-back "" -kb-move-char-forward "" \
        -kb-row-left "Left" -kb-row-right "Right" "$@"
}

# The tiles: glyph, label and the key that picks it
ITEMS=("${I_LOCK}|Lock|l")
[[ ${SUSPEND:-0} == 1 ]] && ITEMS+=("${I_SUSPEND}|Suspend|s")
ITEMS+=("${I_LOGOUT}|Log out|e" "${I_REBOOT}|Reboot|r" "${I_POWER}|Shut down|p")

menu() { # prints the chosen tile's label
    local -a keys=()
    local i glyph label choice
    for i in "${!ITEMS[@]}"; do keys+=( "-kb-select-$((i + 1))" "${ITEMS[$i]##*|}" ); done
    # 100 px a tile (its own size), space.s between them, space.l padding each side (as powermenu.rasi)
    choice=$(for i in "${!ITEMS[@]}"; do
                 IFS='|' read -r glyph label _ <<<"${ITEMS[$i]}"
                 (( i )) && printf '|'
                 tile "$glyph" "$label"
             done | pick "$(uptime -p)" "${keys[@]}" \
                 -theme-str "window { width: $(( ${#ITEMS[@]} * (100 + SPACE_S) - SPACE_S + 2 * SPACE_L ))px; } listview { columns: ${#ITEMS[@]}; }")
    [[ -n $choice ]] || return
    IFS='|' read -r _ label _ <<<"${ITEMS[$choice]}"
    printf '%s' "$label"
}

confirm() { # label
    { tile "${I_YES}" "$1"; printf '|'; tile "${I_NO}" "Cancel"; } |
        pick "$1?" -theme-str 'window { width: 280px; } listview { columns: 2; }' -kb-select-1 "y" -kb-select-2 "n"
}

case "${1:-$(menu)}" in
    Lock)        ~/.config/hypr/scripts/lock.sh ;;
    Suspend)     systemctl suspend ;;   # hypridle locks first
    logout|"Log out") [ "$(confirm 'Log out')"   = 0 ] && { hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'; } ;;
    Reboot)      [ "$(confirm 'Reboot')"    = 0 ] && systemctl reboot ;;
    "Shut down") [ "$(confirm 'Shut down')" = 0 ] && systemctl poweroff ;;
esac
