#!/bin/bash
# sysupdate — update the system in a floating kitty (Update now in the bar's
# updates drawer). Shows what's pending, asks, runs `paru -Syu` (repos +
# AUR; sudo prompts normally here because this is a real terminal), then
# refreshes the Waybar count and says whether a reboot is needed. A notification
# says it too, if the window is no longer on screen by then.
here=$(dirname "$(readlink -f "$0")")

# paru asks for the sudo password: only ever on a terminal you can see. A key
# bind's stdin is the invisible /dev/tty1, where a password prompt counts as a
# failed login and can lock the account (pam_faillock), so reopen in the popup.
case $(tty) in
    /dev/pts/*) ;;
    *) exec "$here/popup.sh" sysupdate 'System update' "$here/sysupdate.sh" ;;
esac

# The pieces (DESIGN.md → Terminal output): title, step, live, did, yes_no, warn, error, last…
# shellcheck source=../../tools/term.sh
. "$here/../../tools/term.sh"
trap 'rm -f "$LIVE_OUT"' EXIT   # live()'s scratch file
WB=~/.config/waybar/scripts/updates.py
cache="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-updates.json"

pause() { echo; note "Press any key to close"; read -rsn1; }

STEPS=2   # each step's count (1/2): looking, then updating
title "System update" "" "$I_UPDATE"

step "Looking for updates"
live "$WB" check 2>/dev/null || true   # a fresh list (also updates Waybar); its problems are warned below, once
if [ -f "$cache" ]; then
    failed=0
    while IFS= read -r e; do warn "${e^}"; failed=1; done < <(jq -r '.errors[]?' "$cache")
    repo=$(jq '.repo | length' "$cache"); aur=$(jq '.aur | length' "$cache")
    if (( repo + aur == 0 && ! failed )); then   # nothing to ask about (DESIGN.md → Say only what's needed)
        last "Up to date" "$(took)"
        pause; exit 0
    fi
    fact "$repo from the repos, $aur from the AUR"   # what the check found; nothing is done yet
    # the new version plain, the old one muted (quiet text is muted, never ANSI dim); green marks only what's done
    jq -r --arg muted "$C_muted" --arg r "$R" '(.repo + .aur)[] | "\(.name)\t\($muted)\(.old)\($r)  →  \(.new)\(if .src=="aur" then "  \($muted)AUR\($r)" else "" end)"' "$cache" |
        column -t -s $'\t' | while IFS= read -r line; do info "$line"; done
fi

# paru does the update: without it, say so instead of offering one that fails
if ! command -v paru >/dev/null; then
    echo
    error "Updating needs the paru package. Run $(tilde "$(cd "$here/../.." && pwd)")/install.sh to set it up, then try again."
    pause; exit 1
fi

echo
yes_no "Update now?" y || exit 0

step "Updating"
SECONDS=0   # the result's note: how long the update took
status=0
if paru -Syu; then
    # the running kernel's modules disappear when the kernel package is upgraded
    if [ ! -d "/usr/lib/modules/$(uname -r)" ]; then
        warn "Reboot to use the new kernel"
        on_screen || notify-send -a sysupdate -i system-reboot "System update" "Done. Reboot to use the new kernel." 2>/dev/null
    else
        on_screen || notify-send -a sysupdate -i system-software-update "System update" "Done. The system is up to date." 2>/dev/null
    fi
    last "Up to date" "$(took)"
else
    status=1
    echo
    error "The update didn't finish. paru says why above."
    on_screen || notify-send -a sysupdate -i dialog-error "System update" "The update didn't finish. Its window says why." 2>/dev/null
fi
setsid -f "$WB" check >/dev/null 2>&1   # outlives the window, which closes on the next key
pause
exit "$status"
