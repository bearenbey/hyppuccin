#!/bin/sh
# Lock the screen (lid, power menu, hypridle, or a key given in Settings → Shortcuts).
#
# Prefer logind, so everything listening for "lock" hears it (hypridle's lock_cmd
# then starts hyprlock). But `loginctl lock-session` succeeds even when nobody
# acts on it (hypridle crashed or is restarting), and after a logout greetd runs
# the desktop as its default_session, which logind classes as "greeter" and
# refuses to lock. So: ask logind, then make sure hyprlock really is running,
# and start it directly if it isn't. Never two at once. The vault locks too, beside it:
# the screen never waits for it.
"$HOME/.config/hypr/../bin/vault" lock &
pidof hyprlock >/dev/null && exit 0
if loginctl lock-session 2>/dev/null; then
    for _ in 1 2 3 4 5 6 7 8 9 10; do   # up to 1 s for hypridle to start it
        pidof hyprlock >/dev/null && exit 0
        sleep 0.1
    done
fi
pidof hyprlock >/dev/null || setsid -f hyprlock
