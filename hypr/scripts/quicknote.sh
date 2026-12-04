#!/bin/bash
# quicknote — jot something down without leaving what you're doing (SUPER+SHIFT+N).
# Opens a small floating nvim in insert mode; when you quit (:wq, or ZZ), the
# text is appended to quicknotes.md in the notes folder (rice.toml [nvim] notes,
# ~/Notes by default; the file Space n q opens in Neovim) under a date/time
# heading. Quitting with nothing written (or :q!) saves nothing.
set -euo pipefail
root=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)
# rice.toml read like `rice` reads it (a missing setting at its default); "" means ~/Notes, as in Neovim
notes_dir=$(python3 -I -B -c '
import os, sys
sys.path.insert(0, sys.argv[1] + "/tools")
import leadfile
d = leadfile.settings(sys.argv[1] + "/rice.toml")["nvim"]["notes"]
print(os.path.expanduser(os.path.expandvars(d if isinstance(d, str) and d else "~/Notes")))
' "$root" 2>/dev/null) || notes_dir=$HOME/Notes
NOTES="${QUICKNOTE_FILE:-$notes_dir/quicknotes.md}"
mkdir -p "$(dirname "$NOTES")"
tmp=$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/quicknote.XXXXXX.md")
trap 'rm -f "$tmp"' EXIT

kitty --class quicknote --title "Quick note" \
    nvim -c 'setlocal wrap linebreak spell' -c 'startinsert' "$tmp" || true

if grep -q '[^[:space:]]' "$tmp"; then
    [ -s "$NOTES" ] || printf '# Quick notes\n' > "$NOTES"
    { printf '\n## %s\n\n' "$(date '+%Y-%m-%d %a %H:%M')"; cat "$tmp"; } >> "$NOTES"
    first=$(grep -m1 '[^[:space:]]' "$tmp")
    notify-send -a quicknote -i accessories-text-editor "Note saved" "${first:0:60}" 2>/dev/null || true
fi
