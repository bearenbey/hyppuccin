#!/usr/bin/env -S python3 -I
"""Show only the apps listed in ~/.config/rofi/apps.txt in the launcher.

Every other app gets a copy of its .desktop file in ~/.local/share/applications
with NoDisplay=true. That copy shadows the system one, so it is hidden from
launchers but keeps its Exec and MimeType lines: "Open with…" and file
associations keep working. Copies made by this script carry X-Rofi-Hidden=true;
files without that marker are never touched.

Run by the rofi-apps.path user unit whenever apps are installed/updated or
apps.txt changes.
"""
import os
import re
import subprocess
from pathlib import Path

HOME = Path.home()
LIST = HOME / ".config/rofi/apps.txt"
USER_APPS = Path(os.environ.get("XDG_DATA_HOME", HOME / ".local/share")) / "applications"
SYSTEM_DIRS = [Path(d) / "applications" for d in
               os.environ.get("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(":") if d]
SYSTEM_DIRS += [Path("/var/lib/flatpak/exports/share/applications"),
                HOME / ".local/share/flatpak/exports/share/applications"]
# Never read our own copies back as the originals (when XDG_DATA_DIRS lists ~/.local/share)
SYSTEM_DIRS = [d for d in SYSTEM_DIRS if d != USER_APPS]
MARK = "X-Rofi-Hidden=true"


def wanted():
    try:
        lines = LIST.read_text().splitlines()
    except FileNotFoundError:
        return None  # no list: hide nothing
    ids = (line.strip() for line in lines)
    return {i.removesuffix(".desktop") for i in ids if i and not i.startswith("#")}


def entry(text):
    """Key/values of the [Desktop Entry] group only."""
    m = re.search(r"^\[Desktop Entry\]\s*$(.*?)(?=^\[|\Z)", text, re.MULTILINE | re.DOTALL)
    body = m.group(1) if m else ""
    return dict(re.findall(r"^([A-Za-z0-9-]+)\s*=\s*(.*)$", body, re.MULTILINE))


def visible(e):
    return (e.get("Type", "Application") == "Application"
            and e.get("NoDisplay", "false").lower() != "true"
            and e.get("Hidden", "false").lower() != "true")


def hide(text):
    """Copy of a desktop file with NoDisplay=true in its main group."""
    head, sep, rest = text.partition("[Desktop Entry]")
    parts = re.split(r"(^\[.*\]\s*$)", rest, maxsplit=1, flags=re.MULTILINE)
    group = parts[0]
    tail = "".join(parts[1:])
    group = re.sub(r"^NoDisplay\s*=.*\n?", "", group, flags=re.MULTILINE).rstrip("\n")
    return f"{head}{sep}{group}\nNoDisplay=true\n{MARK}\n\n{tail}".rstrip("\n") + "\n"


def managed(path):
    try:
        return MARK in path.read_text(errors="replace")
    except OSError:
        return False


def main():
    keep = wanted()
    USER_APPS.mkdir(parents=True, exist_ok=True)

    # Latest system version of every app (first dir in XDG order wins)
    system = {}
    for d in SYSTEM_DIRS:
        if d.is_dir():
            for f in sorted(d.glob("*.desktop")):
                system.setdefault(f.stem, f)

    hidden = shown = 0
    for app, src in system.items():
        dst = USER_APPS / src.name
        if dst.exists() and not managed(dst):
            continue  # user's own override: leave it alone
        text = src.read_text(errors="replace")
        if keep is None or app in keep or not visible(entry(text)):
            if dst.exists():
                dst.unlink()  # was hidden before, now wanted (or gone hidden by itself)
            shown += app in (keep or ())
            continue
        new = hide(text)
        if not dst.exists() or dst.read_text(errors="replace") != new:
            dst.write_text(new)
        hidden += 1

    # Remove copies for apps that were uninstalled
    for f in USER_APPS.glob("*.desktop"):
        if f.stem not in system and managed(f):
            f.unlink()

    subprocess.run(["update-desktop-database", "-q", str(USER_APPS)], stderr=subprocess.DEVNULL, check=False)
    missing = sorted((keep or set()) - set(system))
    print(f"launcher: {shown} shown, {hidden} hidden")
    if missing:
        print("not installed (check the ID in apps.txt): " + ", ".join(missing))


if __name__ == "__main__":
    main()
