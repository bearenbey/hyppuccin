#!/bin/bash
# setwall changes the wallpaper everywhere in one go (it's also `rice wallpaper`).
#
#   setwall IMAGE        IMAGE is a path, or a file name in ~/Pictures/wallpapers
#   setwall              pick one from ~/Pictures/wallpapers (the wallpaper picker)
#
# rice.toml gets the new path and `rice apply` renders it into hyprpaper and
# hyprlock (also the login screen) and switches the running hyprpaper to it (IPC).
set -euo pipefail

WALLDIR="$HOME/Pictures/wallpapers"
WALLDIR_SHORT=\~/Pictures/wallpapers   # in messages
RICE=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)   # this project (setwall may be a symlink)

# a problem goes to stderr and in a notification (the picker has no terminal); a new
# wallpaper shows itself, so it gets none (DESIGN.md → Be quiet by default)
say() {   # what happened, what to do: on stderr, after "setwall:" in lower case (as every
          # program's problem line), and as a notification's title and text
    echo "setwall: ${1,}. $2" >&2
    command -v notify-send >/dev/null && notify-send -a Wallpaper "$1" "$2" || true
}

# ── Pick the image ──
case ${1:-} in
    -h|--help) sed -n '2,/^[^#]/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
    -*) { echo "setwall: unknown option $1."; sed -n '4,5 s/^# \{0,1\}//p' "$0"; } >&2; exit 2 ;;
esac
img="${1:-}"
if [ -z "$img" ]; then
    # the picker is one of the desktop's menus (desktop/menus.vala): it runs setwall again with
    # the picture picked
    "$RICE/bin/desktop" show wallpapers 2>/dev/null && exit 0
    say "The wallpaper picker didn't open" "The desktop isn't running. Logging in again starts it."
    exit 1
fi
[ -f "$img" ] || img="$WALLDIR/$img"
[ -f "$img" ] || { say "No such image: ${1:-$img}" "Give its path, or a file name in $WALLDIR_SHORT."; exit 1; }
img=$(realpath "$img")
short=$img
if [[ $img == "$HOME"/* ]]; then short="~${img#"$HOME"}"; fi   # write ~/… into the configs, like they already use

# ── rice.toml → hyprpaper, hyprlock, live wallpaper ──
# rice set: a locked, atomic TOML edit (any character in the file name is safe)
"$RICE/bin/rice" set wallpaper.path "$short" || { say "Couldn't save the wallpaper in rice.toml" "Run setwall in a terminal to see why."; exit 1; }
"$RICE/bin/rice" apply >/dev/null ||
    { say "The wallpaper is saved, but not on screen yet" "rice apply failed. Run it in a terminal to see why."; exit 1; }

echo "Set the wallpaper to $(basename "$img")."   # the result, on stdout: no program name before it
