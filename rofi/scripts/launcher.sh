#!/bin/sh
# launcher.sh opens the app drawer (Super + R, the bar's launcher button), in
# the order picked in Settings → Desktop → Launcher (rice.toml [launcher] sort).
# "Most used first" is rofi's own history in ~/.cache. For A to Z and your own
# order, apps-filter.py keeps a history in that order. rofi gets a fresh copy in
# a folder of its own every time, so launching apps never reshuffles it and the
# real usage history stays as it was.
case ${1-} in
    "") ;;
    -h|--help) sed -n '2,/^[^#]/ s/^# \{0,1\}//p' "$0"; exit 0 ;;   # the header comment
    *) echo "launcher.sh: unknown option $1. It takes none. See launcher.sh --help." >&2; exit 2 ;;
esac
order=${XDG_CACHE_HOME:-$HOME/.cache}/rice/launcher.druncache
set -- -show drun -modi drun -theme "$HOME/.config/rofi/launcher.rasi"
if [ -s "$order" ]; then
    dir=${XDG_RUNTIME_DIR:-/tmp}/rofi-launcher
    mkdir -p "$dir" && cp "$order" "$dir/rofi3.druncache" &&
        set -- "$@" -cache-dir "$dir" -max-history-size 1000   # every app keeps its place
fi
exec rofi "$@"
