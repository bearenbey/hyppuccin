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
plymouthd --mode="$mode" --tty=/dev/null
trap 'plymouth quit 2>/dev/null || true' EXIT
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
