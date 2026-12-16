#!/usr/bin/env bash
# powermenu.sh opens the power menu (the bar's power button).
# Keys do what they do everywhere: ←/→ move, Enter picks, Esc closes.
# (It has no text field, so ←/→ move between the tiles instead of the cursor.)
# `powermenu.sh logout` (Super + M) goes straight to "Log out?".
# Suspend only when it's turned on (rice.toml [power], Settings → Power): on some
# computers the screen stays black after waking.

case ${1-} in
    ""|logout) ;;
    -h|--help) sed -n '2,/^$/ s/^# \{0,1\}//p' "$0"; exit 0 ;;   # the header comment
    *) echo "powermenu.sh: unknown option $1. See powermenu.sh --help." >&2; exit 2 ;;
esac

# Toggle: opened while a rofi menu is open, it closes that menu instead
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

tile() { # glyph, label: the glyph at title size (a big glyph), the label at large (DESIGN.md → Type)
    printf "<span font='%s %spx'>%s</span>\n<span font='%s %s %spx'>%s</span>" \
        "$FONT_UI" "$TYPE_TITLE" "$1" "$FONT_UI" "$WEIGHT" "$TYPE_LARGE" "$2"
}

pick() { # message, more rofi options: the tiles on stdin; prints the chosen one's index
    local mesg=$1; shift
    rofi -dmenu -eh 3 -sep '|' -markup-rows -format i -no-custom \
        -theme "$THEME" -mesg "$mesg" \
        -kb-move-char-back "" -kb-move-char-forward "" \
        -kb-row-left "Left" -kb-row-right "Right" "$@"
}

# The tiles: glyph and label
ITEMS=("${I_LOCK}|Lock")
[[ ${SUSPEND:-0} == 1 ]] && ITEMS+=("${I_SUSPEND}|Suspend")
ITEMS+=("${I_LOGOUT}|Log out" "${I_REBOOT}|Reboot" "${I_POWER}|Shut down")

menu() { # prints the chosen tile's label
    local i glyph label choice up
    up=$(uptime -p)   # "up 6 hours", in sentence case: "Up 6 hours"
    # 100 px a tile, space.s between them, space.l padding each side (as powermenu.rasi)
    choice=$(for i in "${!ITEMS[@]}"; do
                 IFS='|' read -r glyph label <<<"${ITEMS[$i]}"
                 (( i )) && printf '|'
                 tile "$glyph" "$label"
             done | pick "${up^}" \
                 -theme-str "window { width: $(( ${#ITEMS[@]} * (100 + SPACE_S) - SPACE_S + 2 * SPACE_L ))px; } listview { columns: ${#ITEMS[@]}; }")   # own size: the power menu's tiles
    [[ -n $choice ]] || return
    IFS='|' read -r _ label <<<"${ITEMS[$choice]}"
    printf '%s' "$label"
}

confirm() { # label
    { tile "${I_YES}" "$1"; printf '|'; tile "${I_NO}" "Cancel"; } |
        pick "$1?" -theme-str 'window { width: 280px; } listview { columns: 2; }'   # own size: the menu's width
}

case "${1:-$(menu)}" in
    Lock)        ~/.config/hypr/scripts/lock.sh ;;
    Suspend)     systemctl suspend ;;   # hypridle locks first
    logout|"Log out") [ "$(confirm 'Log out')"   = 0 ] && { hyprshutdown || hyprctl dispatch 'hl.dsp.exit()'; } ;;
    Reboot)      [ "$(confirm 'Reboot')"    = 0 ] && systemctl reboot ;;
    "Shut down") [ "$(confirm 'Shut down')" = 0 ] && systemctl poweroff ;;
esac
