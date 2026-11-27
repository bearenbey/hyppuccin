#!/bin/sh
# Lock the screen. Prefer logind (hypridle's lock_cmd then starts hyprlock), but
# after a logout greetd runs the desktop as its default_session, which logind
# classes as "greeter" and refuses to lock ("Session does not support lock
# screen"), so fall back to starting hyprlock directly.
loginctl lock-session 2>/dev/null && exit 0
pidof hyprlock >/dev/null || setsid -f hyprlock
