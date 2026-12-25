#!/usr/bin/env bash
# preview.sh shows the boot splash in a window, without rebooting.
#
#   sudo -E plymouth/preview.sh            boot splash, then the disk password prompt
#   sudo -E plymouth/preview.sh shutdown   the "Powering off" screen
#   plymouth/preview.sh --help             this text
#
# Installs the current images into /usr/share/plymouth/themes/rice (so it also
# updates the real splash, minus the initramfs rebuild), then runs plymouthd
# with its X11 renderer: with DISPLAY set it draws into an XWayland window
# instead of taking over the screen. -E keeps DISPLAY for root.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../tools/term.sh
. "$here/../tools/term.sh"   # the terminal pieces (DESIGN.md → Terminal output)
case "$#:${1:-}" in
    0:|1:boot|1:shutdown) ;;
    1:-h|1:--help) sed -n '2,/^[^#]/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
    *) echo "usage: sudo -E plymouth/preview.sh [shutdown] | --help" >&2; exit 2 ;;
esac
(( EUID == 0 )) || die "Needs root. Run it with sudo -E $0${1:+ $1}."
[[ -n ${SUDO_USER:-} ]] || die "Needs sudo, not a root shell. Run it with sudo -E $0${1:+ $1} from the desktop."
[[ -n ${DISPLAY:-} ]] || die "DISPLAY isn't set. Run it with sudo -E from the desktop."

src=$here/rice
mode=${1:-boot}
title "Boot splash" "a preview in a window"

install -d /usr/share/plymouth/themes/rice
install -m644 "$src"/rice.plymouth "$src"/rice.script "$src"/*.png /usr/share/plymouth/themes/rice/

plymouth --ping 2>/dev/null && die "plymouthd is already running. Stop it with sudo plymouth quit, then try again."
# The X11 renderer is GTK3: keep it off Wayland (sudo -E carries WAYLAND_DISPLAY).
export GDK_BACKEND=x11
unset WAYLAND_DISPLAY
# XWayland only lets its own user in: allow root until the preview ends
# (like `xhost +si:localuser:root`, without needing xorg-xhost).
xallow() { sudo -u "${SUDO_USER:?run with sudo}" env DISPLAY="$DISPLAY" "$here/../bin/xallow" "$1" root; }
xallow add
cleanup() {
    timeout 3 plymouth quit 2>/dev/null || true
    sleep 0.5
    pkill -9 -x plymouthd 2>/dev/null || true
    [[ -z ${pty_pid:-} ]] || kill "$pty_pid" 2>/dev/null || true   # the pseudo-terminal's holder
    { exec 3<&-; } 2>/dev/null || true   # in braces: exec would keep the 2>/dev/null for all that follows
    xallow remove || warn "Root can still open windows on your screen. Log out and in again, and it can't."
    [[ -n ${keep_log:-} || -z ${log:-} ]] || rm -f "$log"   # kept only when plymouthd died
}
trap cleanup EXIT
log=$(mktemp /tmp/plymouth-preview.XXXXXX)
# plymouthd needs a real terminal; give it a throwaway pseudo-terminal so it
# never touches a VT (and so can't take over the screen).
exec 3< <("$here/../bin/holdpty")
pty_pid=$!
read -r pts <&3
plymouthd --mode="$mode" --tty="$pts" --debug --debug-file="$log" >>"$log" 2>&1 || true   # the ping below says whether it runs
chmod 644 "$log" 2>/dev/null || true
sleep 0.5
plymouth --ping || { keep_log=1; die "plymouthd stopped as soon as it started. What it printed is in $log."; }
plymouth show-splash

if [[ $mode == boot ]]; then
    step "Boot splash for 8 s"
    sleep 8
    step "Password prompt for 6 s"
    info "Type to see the dots."
    timeout 6 plymouth ask-for-password --prompt="Password for root" >/dev/null 2>&1 || true
    sleep 1
else
    step "Shutdown splash for 6 s"
    sleep 6
fi
last "The preview is over"
