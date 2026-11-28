#!/bin/sh
# popup.sh CLASS TITLE CMD… — run CMD in a kitty window that a window rule
# floats (vpncheck, sysupdate, sysmon, healthlog, rice-popup, claude-popup).
# symbol_map draws Nerd Font icons from the full-size Symbols Nerd Font instead
# of kitty's "Nerd Font Mono", which squeezes them into one narrow cell.
set -eu
[ $# -ge 3 ] || { echo "usage: popup.sh CLASS TITLE CMD…" >&2; exit 2; }
class=$1 title=$2
shift 2
exec kitty --class "$class" --title "$title" -o 'symbol_map=U+F0000-U+F1AF0 Symbols Nerd Font' -e "$@"
