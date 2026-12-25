#!/bin/bash
# sysupdate — update the system in a floating kitty (Update now in the bar's
# updates drawer). Shows what's pending, asks, runs `sudo pacman -Syu`, then
# `aur` with the AUR packages that have a newer version (sudo prompts normally here
# because this is a real terminal), then refreshes the bar's count and says whether a reboot is needed. A notification
# says it too, if the window is no longer on screen by then.
here=$(dirname "$(readlink -f "$0")")

# sudo asks for the sudo password: only ever on a terminal you can see. A key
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
UPDATES=~/.config/hypr/../bin/updates
AUR=~/.config/hypr/../bin/aur
cache=${XDG_CACHE_HOME:-}; [[ $cache == /* ]] || cache=$HOME/.cache   # as bin/updates takes it
cache+=/rice/updates.json
lock=${XDG_RUNTIME_DIR:-}; [[ $lock == /* ]] || lock=/tmp        # …and its lock, while it checks
lock+=/rice-updates.lock

aur_names=()   # the AUR packages with a newer version
known=0        # whether the AUR part of the list is whole, and from now
STEPS=2   # each step's count (1/2): looking, then updating
title "System update" "" "$I_UPDATE"

step "Looking for updates"
flock -w 120 "$lock" true 2>/dev/null || true   # the bar's own check, if one runs: with it in the way, ours would do nothing
began=$(date +%s)
live "$UPDATES" check 2>/dev/null || true   # a fresh list (also updates the bar); its problems are warned below, once
if [ -f "$cache" ] && ! jq -e 'type == "object"' "$cache" >/dev/null 2>&1; then
    warn "The list of updates can't be read, so what's new isn't known"
elif [ -f "$cache" ]; then
    failed=0 known=1
    while IFS= read -r e; do warn "${e^}"; failed=1; [[ $e != *AUR* ]] || known=0; done < <(jq -r '.errors[]?' "$cache")
    if [[ $(jq --argjson began "$began" '.time < $began' "$cache") == true ]]; then
        warn "This check got no answer, so the list is from the one before it"; failed=1 known=0
    fi
    repo=$(jq '.repo | length' "$cache"); aur=$(jq '.aur | length' "$cache")
    mapfile -t aur_names < <(jq -r '.aur[].name' "$cache")
    if (( repo + aur == 0 && ! failed )); then   # nothing to ask about (DESIGN.md → Say only what's needed)
        last "Up to date" "$(took)"
        any_key; exit 0
    fi
    fact "$repo from the repos, $aur from the AUR"   # what the check found; nothing is done yet
    # the new version plain, the old one muted (quiet text is muted, never ANSI dim); green marks only what's done
    jq -r --arg muted "$C_muted" --arg r "$R" '(.repo + .aur)[] | "\(.name)\t\($muted)\(.old)\($r)  →  \(.new)\(if .src=="aur" then "  \($muted)AUR\($r)" else "" end)"' "$cache" |
        column -t -s $'\t' | while IFS= read -r line; do info "$line"; done
fi

echo
yes_no "Update now?" y || exit 0

step "Updating"
SECONDS=0   # the result's note: how long the update took
status=0
if sudo pacman -Syu; then
    # the AUR's after Arch's, as they're built against them
    if (( ${#aur_names[@]} )) && { echo; ! "$AUR" "${aur_names[@]}"; }; then status=1; fi
    # the running kernel's modules disappear when the kernel package is upgraded
    if [ ! -d "/usr/lib/modules/$(uname -r)" ]; then
        warn "Reboot to use the new kernel"
        (( status )) || on_screen || notify-send -a "System update" -i system-reboot "The update is done" "Reboot to use the new kernel." 2>/dev/null
    elif (( ! status && ! known )); then   # the AUR's weren't all looked at
        on_screen || notify-send -a "System update" -i system-software-update "Arch's packages are up to date" "The AUR's couldn't all be checked." 2>/dev/null
    elif (( ! status )); then
        on_screen || notify-send -a "System update" -i system-software-update "The system is up to date" 2>/dev/null
    fi
    if (( status )); then
        warn "Not every AUR package is updated. aur says why above."
        on_screen || notify-send -a "System update" -i dialog-warning "Not every AUR package is updated" "Its window says why." 2>/dev/null
        last "Arch's packages are up to date" "$(took)"
    elif (( ! known )); then
        warn "The AUR's packages couldn't all be checked. Try again in a minute."
        last "Arch's packages are up to date" "$(took)"
    else
        last "Up to date" "$(took)"
    fi
else
    status=1
    echo
    error "The update didn't finish. pacman says why above."
    on_screen || notify-send -a "System update" -i dialog-error "The update didn't finish" "Its window says why." 2>/dev/null
fi
setsid -f "$UPDATES" check >/dev/null 2>&1   # outlives the window, which closes on the next key
any_key
exit "$status"
