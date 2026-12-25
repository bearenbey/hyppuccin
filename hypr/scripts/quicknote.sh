#!/bin/bash
# quicknote — jot something down without leaving what you're doing (the app drawer).
# Opens Notes (bin/notes) on a note of its own in a small floating window; when you
# close it (Esc), the text is appended to quicknotes.md in the notes folder (rice.toml
# [notes] folder, ~/Notes by default) under a date/time heading. Closing it with nothing
# written saves nothing. Saving is what you asked for, so only a note that couldn't be
# saved gets a notification.
set -euo pipefail
root=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)
# rice.toml read like `rice` reads it (a missing setting at its default); "" means ~/Notes
notes_dir=$("$root/bin/notesdir" 2>/dev/null) || notes_dir=$HOME/Notes
NOTES="${QUICKNOTE_FILE:-$notes_dir/quicknotes.md}"
mkdir -p "$(dirname "$NOTES")" 2>/dev/null || true   # can't be made: saving says so, below
# a folder of its own, so Notes' title line reads "Quick note"
dir=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/quicknote.XXXXXX")
tmp="$dir/Quick note.md"
trap 'rm -rf "$dir"' EXIT
: > "$tmp"

# kitty doesn't wait when its window is closed from outside, and Notes still saves then: Notes has
# the lock until it's done
kitty --class quicknote --title "Quick note" flock "$dir/.open" "$root/bin/notes" "$tmp" || true
flock -w 10 "$dir/.open" true || true

if grep -q '[^[:space:]]' "$tmp"; then
    if ! { [ -s "$NOTES" ] || printf '# Quick notes\n' > "$NOTES"; } ||
       ! { printf '\n## %s\n\n' "$(date '+%Y-%m-%d %a %H:%M')"; cat "$tmp"; } >> "$NOTES"; then
        aside=${XDG_STATE_HOME:-}; [[ $aside == /* ]] || aside=$HOME/.local/state
        aside+=/rice/notes-unsaved   # where Notes keeps its own, each by a name of its own
        { mkdir -p "$aside" && kept=$(mktemp "$aside/Quick note.XXXXXX.md") && cp "$tmp" "$kept"; } 2>/dev/null || { kept=$tmp; trap - EXIT; }   # no room for a copy: the note stays where it is
        echo "quicknote.sh: couldn't save the note to $NOTES. Your text is in $kept." >&2
        notify-send -a "Quick note" -u critical -i dialog-error "Couldn't save the note" \
            "${NOTES/#"$HOME"\//\~/} can't be written to. Your text is in $kept." 2>/dev/null || true
        exit 1
    fi
fi
