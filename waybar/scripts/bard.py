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
restart-interval starts it again; its followers die with it (common.follow).

  bard.py            run everything (what Waybar does)
  bard.py NAME …     run only these watchers, for testing
"""
import os
import signal
import sys
import threading
import time
import tomllib
import traceback

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import audio  # noqa: E402
import battery  # noqa: E402
import bluetooth  # noqa: E402
import brightness  # noqa: E402
import health  # noqa: E402
import idle  # noqa: E402
import media  # noqa: E402
import nightlight  # noqa: E402
import notif  # noqa: E402
import updates  # noqa: E402
import wifi  # noqa: E402
import workspaces  # noqa: E402
from common import BARD_PID, publish, write_atomic  # noqa: E402

RICE_TOML = os.path.join(os.path.dirname(os.path.realpath(__file__)), "../../rice.toml")


def module(name, mod, sig=None):
    """A watcher whose updates go to custom/<name>#icon and #text."""
    sig = sig or mod.SIGNAL
    return lambda: mod.run(lambda *view: publish(name, sig, *view))


WAKE = {}   # name → Event: SIGUSR1 (common.poke_bard) re-runs the polled watchers now


def polled(name, mod, every):
    """A module without an event stream (keep-awake, night light, brightness, updates):
    publish mod.view() every `every` s, and at once when poked."""
    ev = WAKE.setdefault(name, threading.Event())

    def run():
        while True:
            publish(name, mod.SIGNAL, *mod.view())
            ev.wait(every)
            ev.clear()
    return run


WATCHERS = {
    "workspaces": workspaces.run,
    "health": module("health", health),
    "audio": module("audio", audio),
    "net": module("net", wifi),
    "bt": module("bt", bluetooth),
    "bat": module("bat", battery),
    "notif": module("notif", notif),
    "media": module("media", media, media.MAIN_SIGNAL),
    "idle": polled("idle", idle, 60),
    "night": polled("night", nightlight, 300),
    "bright": polled("bright", brightness, 60),
    "upd": polled("upd", updates, 600),
}


def hidden():
    """Bar items hidden in rice.toml [bar] hidden: their watchers don't run."""
    try:
        with open(RICE_TOML, "rb") as f:
            return set(tomllib.load(f).get("bar", {}).get("hidden", []))
    except (OSError, ValueError):
        return set()


def keep_running(name, fn):
    # Every follower (pactl subscribe …) is started from this thread, which never
    # exits, so --pdeathsig (tied to the creating thread) fires only when the daemon
    # itself dies. A watcher that keeps failing at once (a tool missing, D-Bus or
    # swaync down) is retried with a growing pause, up to a minute, and its traceback
    # is logged once per streak, not every few seconds.
    delay, streak = 3, 0
    while True:
        started = time.monotonic()
        try:
            fn()
            err = None
        except Exception:
            err = traceback.format_exc()
        if time.monotonic() - started > 60:      # it ran fine for a while: start over
            delay, streak = 3, 0
        streak += 1
        if err and streak == 1:
            sys.stderr.write(f"bard: {name} failed (retrying with backoff):\n{err}")
        time.sleep(delay)
        delay = min(delay * 2, 60)


def wake(*_):
    for ev in WAKE.values():
        ev.set()


def main(names, own_pidfile):
    sys.stdout.write('{"text": ""}\n')   # custom/bard itself stays invisible
    sys.stdout.flush()
    signal.signal(signal.SIGUSR1, wake)  # before the pid is out: an early poke must not kill us
    if own_pidfile:   # a test run (`bard.py audio`) doesn't take the real bard's pokes
        write_atomic(BARD_PID, str(os.getpid()))
    for name in names:
        threading.Thread(target=keep_running, args=(name, WATCHERS[name]), name=name, daemon=True).start()
    while True:
        time.sleep(3600)


if __name__ == "__main__":
    names = sys.argv[1:] or [n for n in WATCHERS if n not in hidden()]
    unknown = [n for n in names if n not in WATCHERS]
    if unknown:
        sys.exit(f"unknown watcher(s): {', '.join(unknown)}; known: {', '.join(WATCHERS)}")
    main(names, own_pidfile=not sys.argv[1:])
