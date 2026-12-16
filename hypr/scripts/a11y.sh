#!/bin/bash
# a11y — accessibility toggles (Settings → Accessibility).
# Orca says "Screen reader on" itself, and its speech stopping says it's off, so
# only a missing program gets a notification (DESIGN.md → Be quiet by default).
#
#   a11y.sh reader     screen reader (Orca) on / off, for this session
#   a11y.sh keyboard   on-screen keyboard (squeekboard): show / hide
#
# Whether they start at login is Settings → Accessibility (rice.toml [accessibility]).
set -u

need() {   # need <command> <package> <what it is>: a "needs the X package" line (DESIGN.md → Prevent mistakes)
    command -v "$1" >/dev/null && return 0
    echo "a11y.sh: ${3,} needs the $2 package: sudo pacman -S $2" >&2
    notify-send -a Accessibility "$3 needs the $2 package" "sudo pacman -S $2"
    exit 1
}

case ${1:-} in
    reader)
        need orca orca "The screen reader"
        if pgrep -x orca >/dev/null; then
            pkill -x orca
            gsettings set org.gnome.desktop.a11y.applications screen-reader-enabled false
        else
            gsettings set org.gnome.desktop.interface toolkit-accessibility true
            gsettings set org.gnome.desktop.a11y.applications screen-reader-enabled true
            setsid -f orca --replace >/dev/null 2>&1
        fi ;;
    keyboard)
        need squeekboard squeekboard "The on-screen keyboard"
        if ! busctl --user status sm.puri.OSK0 >/dev/null 2>&1; then
            setsid -f squeekboard >/dev/null 2>&1
            for _ in 1 2 3 4 5 6 7 8 9 10; do
                busctl --user status sm.puri.OSK0 >/dev/null 2>&1 && break
                sleep 0.2
            done
        fi
        shown=$(busctl --user get-property sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 Visible 2>/dev/null)
        [[ $shown == "b true" ]] && want=false || want=true
        busctl --user call sm.puri.OSK0 /sm/puri/OSK0 sm.puri.OSK0 SetVisible b "$want" ;;
    *)
        echo "usage: a11y.sh reader|keyboard" >&2; exit 2 ;;
esac
