#!/bin/bash
# screenshot — hyprshot, from the app drawer (or keys of your own: Settings →
# Shortcuts → Desktop → Tools; none by default, DESIGN.md → Stock keys only).
# Saving and copying is what you asked for, so hyprshot's own notification is the
# only one.
#
#   screenshot.sh region   a region you drag: saved to ~/Pictures/Screenshots and copied
#   screenshot.sh window   a window you click: the same
#   screenshot.sh screen   the screen in use: the same
#   screenshot.sh draw     a region, opened in satty to draw on (satty/config.toml):
#                          Enter copies and saves, Esc throws it away
set -u
DIR=~/Pictures/Screenshots

case ${1:-} in
    region) exec hyprshot -o "$DIR" -m region ;;
    window) exec hyprshot -o "$DIR" -m window ;;
    screen)
        # Opened from the app drawer, rofi is still fading out (layersOut, ~150 ms):
        # wait it out, or the picture has it in
        sleep 0.3
        exec hyprshot -o "$DIR" -m active -m output ;;
    draw) hyprshot -m region --raw | satty --filename - ;;
    *) echo "usage: screenshot.sh region|window|screen|draw" >&2; exit 2 ;;
esac
