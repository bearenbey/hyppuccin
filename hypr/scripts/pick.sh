#!/bin/bash
# pick — menus that copy what you pick, from the app drawer (or keys of your own:
# Settings → Shortcuts → Desktop → Tools; none by default, DESIGN.md → Stock keys
# only). They're the desktop's (desktop/menus.vala).
#
#   pick.sh clipboard    clipboard history (cliphist, kept from login: hyprland.lua)
#   pick.sh emoji        emoji
#   pick.sh calculator   a calculator: Enter copies the result (qalc)
set -u

case ${1:-} in
    clipboard|emoji|calculator)
        exec "$(dirname "$(readlink -f "$0")")/../../bin/desktop" show "$1" ;;
    *) echo "usage: pick.sh clipboard|emoji|calculator" >&2; exit 2 ;;
esac
