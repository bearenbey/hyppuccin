#!/usr/bin/env -S python3 -B
"""The bar daemon: one process that follows everything the bar shows.

It is the exec of the invisible custom/bard module. Each watcher runs in its own
thread and publishes its module's state to $XDG_RUNTIME_DIR/rice-bar/<name>-icon.json
and <name>-text.json (common.publish), then signals Waybar; the visible modules just
`cat` their file on that signal. Workspaces work the same way, with their own files
in $XDG_RUNTIME_DIR/rice-ws/ (signal 13).

This replaces 15 resident Python processes (one per icon and text module, each with
its own pactl/nmcli/gdbus/udevadm/swaync-client follower) with one, saving ~90 MB.

A watcher that ends (its event stream quit) or crashes is restarted after a few
seconds without touching the others. If the whole daemon dies, Waybar's
restart-interval starts it again.

  bard.py            run everything (what Waybar does)
  bard.py NAME …     run only these watchers, for testing
"""
import os
import sys
import threading
import time
import traceback
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import publish  # noqa

import audio
import battery
import bluetooth
import health
import media
import notif
import wifi
import workspaces


def module(name, mod, signal=None):
    """A watcher whose updates go to custom/<name>#icon and #text."""
    sig = signal or mod.SIGNAL
    return lambda: mod.run(lambda *view: publish(name, sig, *view))


WATCHERS = {
    "workspaces": workspaces.run,
    "health": module("health", health),
    "audio": module("audio", audio),
    "net": module("net", wifi),
    "bt": module("bt", bluetooth),
    "bat": module("bat", battery),
    "notif": module("notif", notif),
    "media": module("media", media, media.MAIN_SIGNAL),
}


def keep_running(name, fn):
    # Every follower (pactl subscribe …) is started from this thread, which never
    # exits, so PR_SET_PDEATHSIG (tied to the creating thread) fires only when the
    # daemon itself dies.
    while True:
        try:
            fn()
        except Exception:
            sys.stderr.write(f"bard: {name} failed:\n{traceback.format_exc()}")
        time.sleep(3)


def main(names):
    sys.stdout.write('{"text": ""}\n')   # custom/bard itself stays invisible
    sys.stdout.flush()
    for name in names:
        threading.Thread(target=keep_running, args=(name, WATCHERS[name]), name=name, daemon=True).start()
    while True:
        time.sleep(3600)


if __name__ == "__main__":
    names = sys.argv[1:] or list(WATCHERS)
    unknown = [n for n in names if n not in WATCHERS]
    if unknown:
        sys.exit(f"unknown watcher(s): {', '.join(unknown)}; known: {', '.join(WATCHERS)}")
    main(names)
