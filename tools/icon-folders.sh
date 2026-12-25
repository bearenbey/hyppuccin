#!/usr/bin/env bash
# icon-folders.sh builds the "Papirus-Crossing" icon theme in ~/.local/share/icons:
# Papirus with recoloured folder icons, dark or light to match the theme. It needs
# no root, and it keeps working after Papirus updates.
#
#   icon-folders.sh            build with the default colour (bluegrey)
#   icon-folders.sh teal       any Papirus folder colour: bluegrey grey nordic teal darkcyan
#                         cyan red carmine deeporange orange green violet …
set -euo pipefail

case ${1-} in
    -h|--help) sed -n '2,/^set -euo/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
    -*) echo "icon-folders.sh: unknown option $1. See icon-folders.sh --help." >&2; exit 2 ;;
esac
(( $# <= 1 )) || { echo "icon-folders.sh: one colour at a time. See icon-folders.sh --help." >&2; exit 2; }

COLOR="${1:-bluegrey}"
SRC=/usr/share/icons
NAME=Papirus-Crossing
DEST="$HOME/.local/share/icons/$NAME"
NEW="$HOME/.local/share/icons/.$NAME.new"   # built here, and put in place once it's whole
OLD=$NEW.old      # …when the one from before has gone aside
RICE=$(dirname "$(dirname "$(readlink -f "$0")")")

# A folder colour is a name with a whole set of folders (folder-teal-documents.svg …);
# the other folder-*.svg are kinds of folder (music, steam …)
colours() {
    local f c
    for f in "$SRC"/Papirus/64x64/places/folder-*-documents.svg; do
        c=${f##*/folder-}; c=${c%-documents.svg}
        [[ $c == *-* ]] || printf '%s ' "$c"
    done
}
[[ -d $SRC/Papirus/64x64/places ]] || {
    echo "icon-folders.sh: papirus-icon-theme isn't installed. Install it, then run this again." >&2
    exit 1
}
[[ -e "$SRC/Papirus/64x64/places/folder-$COLOR-documents.svg" && $COLOR != *-* ]] || {
    echo "icon-folders.sh: Papirus has no $COLOR folders. Pick one of these colours:" >&2
    colours >&2; echo >&2
    exit $(( $# ? 2 : 1 ))   # 2: a mistake in the argument
}

# light or dark glyphs to match the active theme (rice apply keeps this in sync later)
INHERITS="Papirus-Dark,breeze-dark,hicolor"
THEME=$(sed -n '0,/^\[/ s/^theme *= *"\([^"]*\)".*/\1/p' "$RICE/rice.toml" 2>/dev/null || true)
if grep -q '^variant *= *"light"' "$RICE/themes/$THEME.toml" 2>/dev/null; then
    INHERITS="Papirus,breeze,hicolor"
fi

trap 'rm -rf "$NEW"' EXIT
[[ -e $DEST || ! -e $OLD ]] || mv "$OLD" "$DEST"   # a stop as the two were changing places
rm -rf "$NEW" "$OLD"
mkdir -p "$NEW"
sed -e "s/^Name=.*/Name=$NAME/" \
    -e "s/^Comment=.*/Comment=Papirus-Dark with $COLOR folders (Crossing theme)/" \
    -e "s/^Inherits=.*/Inherits=$INHERITS/" \
    "$SRC/Papirus-Dark/index.theme" > "$NEW/index.theme"

# Each folder's links are read once (find), and what this script made is kept in
# MADE (path → target): a readlink or basename per icon took minutes. A link made
# twice (a size Papirus-Dark shares with Papirus) is one icon: MADE counts it once.
declare -A MADE=()   # =(): set even while empty, for set -u
LINKS=() TARGETS=()
list() {   # list DIR: LINKS/TARGETS = its .svg links (in name order) and where they point
    LINKS=() TARGETS=()
    local name target
    while IFS=$'\t' read -r name target; do LINKS+=( "$name" ); TARGETS+=( "$target" ); done \
        < <(find -H "$1" -maxdepth 1 -type l -name '*.svg' -printf '%f\t%l\n' | sort)   # -H: some places folders are links
}
make() {   # make TARGET PATH: the link, and remember it
    ln -sfn "$1" "$2"
    MADE[$2]=$1
}

for theme in Papirus Papirus-Dark; do   # Papirus-Dark second: its own small places icons win
    for dir in "$SRC/$theme"/*/places; do
        size=${dir%/places}; size=${size##*/}
        out="$NEW/$size/places"; mkdir -p "$out"
        list "$dir"
        for i in "${!LINKS[@]}"; do
            target=${TARGETS[i]}
            # folder-blue*.svg / user-blue-*.svg → same icon in the chosen colour
            [[ "$target" =~ ^(folder|user)-blue(-|\.svg) ]] || continue
            new="${target/-blue/-$COLOR}"
            [[ -e "$dir/$new" ]] || continue
            make "$dir/$new" "$out/${LINKS[i]}"
        done
        # Small sizes ship folder.svg as a real file (blue) rather than a link
        if [[ -f "$dir/folder.svg" && ! -L "$dir/folder.svg" && -e "$dir/folder-$COLOR.svg" ]]; then
            make "$dir/folder-$COLOR.svg" "$out/folder.svg"
        fi
    done
done

# Second pass: aliases of the icons above (e.g. inode-directory.svg -> folder.svg)
# would otherwise resolve inside Papirus and stay blue. Repeat for alias chains.
for _ in 1 2 3; do
    for theme in Papirus Papirus-Dark; do
        for dir in "$SRC/$theme"/*/places; do
            size=${dir%/places}; out="$NEW/${size##*/}/places"
            list "$dir"
            for i in "${!LINKS[@]}"; do
                name=${LINKS[i]} target=${TARGETS[i]}
                [[ "$target" == */* || -n ${MADE[$out/$name]:-} || -z ${MADE[$out/$target]:-} ]] && continue
                make "${MADE[$out/$target]}" "$out/$name"
            done
        done
    done
done

[[ ! -e $DEST ]] || mv "$DEST" "$OLD"
mv "$NEW" "$DEST" || { [[ ! -e $OLD ]] || mv "$OLD" "$DEST"; exit 1; }
rm -rf "$OLD"
gtk-update-icon-cache -f -q "$DEST" 2>/dev/null || true
echo "Built $NAME, with $COLOR folders, in ${DEST/#"$HOME"\//\~/} (${#MADE[@]} icons)"
