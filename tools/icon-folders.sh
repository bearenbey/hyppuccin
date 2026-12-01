#!/usr/bin/env bash
# Build the "Papirus-Crossing" icon theme in ~/.local/share/icons:
# Papirus-Dark with recoloured folder icons. No root needed; survives Papirus updates.
#
#   icon-folders.sh            build with the default colour (bluegrey)
#   icon-folders.sh teal       any Papirus folder colour: bluegrey grey nordic teal darkcyan
#                         cyan red carmine deeporange orange green violet …
set -euo pipefail

COLOR="${1:-bluegrey}"
SRC=/usr/share/icons
NAME=Papirus-Crossing
DEST="$HOME/.local/share/icons/$NAME"
RICE=$(dirname "$(dirname "$(readlink -f "$0")")")

[[ -e "$SRC/Papirus/64x64/places/folder-$COLOR.svg" ]] || {
    echo "Papirus has no $COLOR folders. Pick one of these:" >&2
    printf '%s\n' "$SRC"/Papirus/64x64/places/folder-*.svg | sed -n 's|.*/folder-\([a-z]*\)\.svg$|\1|p' | tr '\n' ' ' >&2; echo >&2
    exit 1
}

# light or dark glyphs to match the active theme (rice apply keeps this in sync later)
INHERITS="Papirus-Dark,breeze-dark,hicolor"
THEME=$(sed -n 's/^theme *= *"\([^"]*\)".*/\1/p' "$RICE/rice.toml" 2>/dev/null || true)
if grep -q '^variant *= *"light"' "$RICE/themes/$THEME.toml" 2>/dev/null; then
    INHERITS="Papirus,breeze,hicolor"
fi

rm -rf "$DEST"
mkdir -p "$DEST"
sed -e "s/^Name=.*/Name=$NAME/" \
    -e "s/^Comment=.*/Comment=Papirus-Dark with $COLOR folders (Crossing theme)/" \
    -e "s/^Inherits=.*/Inherits=$INHERITS/" \
    "$SRC/Papirus-Dark/index.theme" > "$DEST/index.theme"

# Each folder's links are read once (find), and what this script made is kept in
# MADE (path → target): a readlink or basename per icon took minutes.
links=0
declare -A MADE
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
    links=$((links + 1))
}

for theme in Papirus Papirus-Dark; do   # Papirus-Dark second: its own small places icons win
    for dir in "$SRC/$theme"/*/places; do
        size=${dir%/places}; size=${size##*/}
        out="$DEST/$size/places"; mkdir -p "$out"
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
            size=${dir%/places}; out="$DEST/${size##*/}/places"
            list "$dir"
            for i in "${!LINKS[@]}"; do
                name=${LINKS[i]} target=${TARGETS[i]}
                [[ "$target" == */* || -n ${MADE[$out/$name]:-} || -z ${MADE[$out/$target]:-} ]] && continue
                make "${MADE[$out/$target]}" "$out/$name"
            done
        done
    done
done

gtk-update-icon-cache -f -q "$DEST" 2>/dev/null || true
echo "Built $NAME, with $COLOR folders, in ${DEST/#"$HOME"/\~} ($links icons)"
