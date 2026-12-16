#!/usr/bin/env -S python3 -B
"""Waybar pending-updates module (pacman repos + AUR).

  updates.py icon|text   -> JSON for Waybar (reads the cache; one older than
                            30 min starts a check in the background)
  updates.py check       -> check now, write the cache, refresh Waybar; a check that
                            failed is said on stderr, and the exit status is 1

Repo updates come from `checkupdates` (pacman-contrib: syncs a private copy of
the database, so no root and no partial-upgrade risk); AUR updates from
`paru -Qua`. The module hides itself when there's nothing to update.
Click opens updatespanel.py; middle-click runs the update.
"""
import fcntl
import json
import os
import shutil
import subprocess
import sys
import time

from common import CACHE_DIR, RUNTIME_DIR, arg, bar_signal, emit, read, spawn, write_atomic

SIGNAL = 15
MAX_AGE = 30 * 60
CACHE = os.path.join(CACHE_DIR, "waybar-updates.json")
LOCK = os.path.join(RUNTIME_DIR, "waybar-updates.lock")
ICON = "\U000F06B0"          # md-update


def parse(out, source):
    pkgs = []
    for line in out.splitlines():
        p = line.split()
        if len(p) >= 4 and p[2] == "->":
            pkgs.append({"name": p[0], "old": p[1], "new": p[3], "src": source})
    return pkgs


def _run(*cmd):
    """(exit code, stdout) of a slow check; exit code None if it didn't finish."""
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
        return r.returncode, r.stdout
    except (OSError, subprocess.SubprocessError):
        return None, ""


def check():
    """Run the (slow, network) checks under a lock and write the cache. The problems
    found (the cache's "errors"), or [] when it went well."""
    with open(LOCK, "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return []                                 # another check is running
        data = {"time": time.time(), "repo": [], "aur": [], "errors": []}
        if shutil.which("checkupdates"):
            code, out = _run("checkupdates", "--nocolor")
            # exit 2 = no updates; anything else is a real failure
            if code not in (0, 2):
                data["errors"].append("Couldn't check the official repos. Try again in a minute.")
            data["repo"] = parse(out, "repo")
        else:
            data["errors"].append("Checking the official repos needs the pacman-contrib package.")
        if shutil.which("paru"):
            data["aur"] = parse(_run("paru", "-Qua")[1], "aur")
        write_atomic(CACHE, json.dumps(data))
    bar_signal(SIGNAL)
    return data["errors"]


def load():
    """The last check's result ({"time", "repo", "aur", "errors"}), or None."""
    data = read(CACHE, json.loads)
    return data if isinstance(data, dict) and {"time", "repo", "aur"} <= data.keys() else None


def ago(t):
    m = int((time.time() - t) // 60)
    return "just now" if m < 1 else f"{m} min ago" if m < 60 else f"{m // 60} h ago"


def view():
    """(icon, text, class) for the bar (bard.py publishes it every 10 min and when
    poked). A cache older than MAX_AGE starts a check in the background, which pokes
    bard again when it's done."""
    data = load()
    if not data or time.time() - data["time"] > MAX_AGE:
        spawn(sys.executable, "-B", os.path.abspath(__file__), "check")
    if not data:
        return "", "", "none"                         # nothing known yet: stay hidden
    n = len(data["repo"]) + len(data["aur"])
    if n == 0 and not data.get("errors"):
        return "", "", "none"                         # up to date: hide the module
    return ICON, str(n) if n else "?", "many" if n >= 25 else "some" if n else "error"


if __name__ == "__main__":
    if arg() == "check":
        problems = check()   # the drawer shows them from the cache
        for p in problems:
            print(f"updates.py: {p[:1].lower()}{p[1:]}", file=sys.stderr)
        sys.exit(1 if problems else 0)
    else:
        emit(arg(), *view())
