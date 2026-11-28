#!/bin/bash
# quicknote — jot something down without leaving what you're doing (SUPER+SHIFT+N).
# Opens a small floating nvim in insert mode; when you quit (:wq, or ZZ), the
# text is appended to ~/Notes/quicknotes.md under a date/time heading. Quitting
# with nothing written (or :q!) saves nothing.
set -euo pipefail
NOTES="${QUICKNOTE_FILE:-$HOME/Notes/quicknotes.md}"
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
