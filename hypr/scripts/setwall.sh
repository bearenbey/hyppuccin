#!/bin/bash
# setwall — change the wallpaper everywhere in one go (also: `rice wallpaper`).
#
#   setwall IMAGE        IMAGE is a path, or a file name in ~/Pictures/wallpapers
#   setwall              pick one from ~/Pictures/wallpapers with rofi
#
# rice.toml gets the new path and `rice apply` renders it into hyprpaper and
# hyprlock (also the login screen) and switches the running hyprpaper to it (IPC).
set -euo pipefail

WALLDIR="$HOME/Pictures/wallpapers"
RICE=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)   # this project (setwall may be a symlink)

# a problem also goes in a notification (the picker has no terminal); a new wallpaper
# shows itself, so it gets none (DESIGN.md → Be quiet by default)
say() { echo "setwall: $*"; command -v notify-send >/dev/null && notify-send -a setwall "Wallpaper" "$*" || true; }

# ── Pick the image ──
img="${1:-}"
if [ -z "$img" ]; then
    # Preview grid. Thumbnails (16:9, 528x297) are cached and only remade when
    # the wallpaper file is newer, so the picker opens fast even with 4K PNGs.
    THUMBS="${XDG_CACHE_HOME:-$HOME/.cache}/setwall"
    mkdir -p "$THUMBS"
    mapfile -t files < <(find "$WALLDIR" -maxdepth 1 -type f -iregex '.*\.\(png\|jpe?g\|webp\)' -printf '%f\n' | sort)
    [ ${#files[@]} -gt 0 ] || { say "no images in $WALLDIR"; exit 1; }
    # shellcheck disable=SC2016   # $1 $2 $3 belong to the inner sh
    for f in "${files[@]}"; do
        t="$THUMBS/${f%.*}.jpg"
        [ "$t" -nt "$WALLDIR/$f" ] || echo "$f"
    done | xargs -r -d '\n' -P "$(nproc)" -I{} sh -c '
        f="$1"; ffmpeg -loglevel error -y -i "$2/$f" -frames:v 1 -q:v 3 \
          -vf "scale=528:297:force_original_aspect_ratio=increase,crop=528:297" "$3/${f%.*}.jpg"' _ {} "$WALLDIR" "$THUMBS"
    # drop the previews of wallpapers that are gone
    declare -A keep=()
    for f in "${files[@]}"; do keep["${f%.*}.jpg"]=1; done
    for t in "$THUMBS"/*.jpg; do
        [ -n "${keep[$(basename "$t")]:-}" ] || rm -f "$t"
    done

    current=$(sed -nE '/^\[wallpaper\]/,/^\[/ { s/^\s*path\s*=\s*"(.*)".*/\1/p; T; q }' "$RICE/rice.toml")
    current=$(basename "${current/#\~/$HOME}")
    sel=0
    for i in "${!files[@]}"; do [ "${files[$i]}" = "$current" ] && sel=$i; done

    i=$(for f in "${files[@]}"; do
            printf '%s\0icon\x1f%s\n' "${f%.*}" "$THUMBS/${f%.*}.jpg"
        done | rofi -dmenu -i -show-icons -format i -no-custom \
                -selected-row "$sel" -a "$sel" \
                -theme ~/.config/rofi/wallpaper.rasi) || exit 0
    img="${files[$i]}"
fi
[ -f "$img" ] || img="$WALLDIR/$img"
[ -f "$img" ] || { echo "setwall: no such image: ${1:-$img}" >&2; exit 1; }
img=$(realpath "$img")
short="${img/#"$HOME"/\~}"   # write ~/… into the configs, like they already use

# ── rice.toml → hyprpaper, hyprlock, live wallpaper ──
# rice set: a locked, atomic TOML edit (any character in the file name is safe)
"$RICE/rice" set wallpaper.path "$short" || { say "Couldn't save the wallpaper to rice.toml"; exit 1; }
"$RICE/rice" apply >/dev/null

echo "setwall: $(basename "$img") set"
