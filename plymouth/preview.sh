#!/usr/bin/env bash
# Preview the boot splash in a window, without rebooting.
#
#   sudo -E plymouth/preview.sh            boot splash, then the disk password prompt
#   sudo -E plymouth/preview.sh shutdown   the "Powering off" screen
#
# Installs the current images into /usr/share/plymouth/themes/rice (so it also
# updates the real splash, minus the initramfs rebuild), then runs plymouthd
# with its X11 renderer: with DISPLAY set it draws into an XWayland window
# instead of taking over the screen. -E keeps DISPLAY for root.
set -euo pipefail
(( EUID == 0 )) || { echo "run with: sudo -E $0" >&2; exit 1; }
[[ -n ${DISPLAY:-} ]] || { echo "DISPLAY is not set: run with sudo -E from the desktop" >&2; exit 1; }

src=$(cd "$(dirname "$0")/rice" && pwd)
mode=${1:-boot}

install -d /usr/share/plymouth/themes/rice
install -m644 "$src"/rice.plymouth "$src"/rice.script "$src"/*.png /usr/share/plymouth/themes/rice/

plymouth --ping 2>/dev/null && { echo "plymouthd is already running" >&2; exit 1; }
# The X11 renderer is GTK3: keep it off Wayland (sudo -E carries WAYLAND_DISPLAY).
export GDK_BACKEND=x11
unset WAYLAND_DISPLAY
# XWayland only lets its own user in: allow root until the preview ends
# (like `xhost +si:localuser:root`, without needing xorg-xhost).
here=$(cd "$(dirname "$0")" && pwd)
xallow() { sudo -u "${SUDO_USER:?run with sudo}" env DISPLAY="$DISPLAY" python3 -I "$here/xallow.py" "$1" root; }
xallow add
cleanup() {
    timeout 3 plymouth quit 2>/dev/null || true
    sleep 0.5
    pkill -9 -x plymouthd 2>/dev/null || true
    [[ -z ${pty_pid:-} ]] || kill "$pty_pid" 2>/dev/null || true   # the pseudo-terminal's holder
    exec 3<&- 2>/dev/null || true
    xallow remove || true
    [[ -n ${keep_log:-} || -z ${log:-} ]] || rm -f "$log"   # kept only when plymouthd died
}
trap cleanup EXIT
log=$(mktemp /tmp/plymouth-preview.XXXXXX)
# plymouthd needs a real terminal; give it a throwaway pseudo-terminal so it
# never touches a VT (and so can't take over the screen).
exec 3< <(python3 -Ic 'import os, pty, time; m, s = pty.openpty(); print(os.ttyname(s), flush=True); time.sleep(60)')
pty_pid=$!
read -r pts <&3
plymouthd --mode="$mode" --tty="$pts" --debug --debug-file="$log" >>"$log" 2>&1
chmod 644 "$log" 2>/dev/null || true
sleep 0.5
plymouth --ping || { keep_log=1; echo "plymouthd died; see $log" >&2; exit 1; }
plymouth show-splash

if [[ $mode == boot ]]; then
    echo "Boot splash for 8 s…"
    sleep 8
    echo "Password prompt for 6 s (type to see the dots)…"
    timeout 6 plymouth ask-for-password --prompt="Password for root" >/dev/null 2>&1 || true
    sleep 1
else
    echo "Shutdown splash for 6 s…"
    sleep 6
fi
