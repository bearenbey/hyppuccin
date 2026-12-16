#!/usr/bin/env -S python3 -I
"""apps-filter.py shows only the apps listed in ~/.config/rofi/apps.txt in the
launcher, in the order picked in Settings → Desktop → Launcher.

  apps-filter.py          hide the rest, then write the order
  apps-filter.py --order  only write the order (after rice.toml [launcher] changed)

Every other app gets a copy of its .desktop file in ~/.local/share/applications
with NoDisplay=true. That copy shadows the system one, so it is hidden from
launchers but keeps its Exec and MimeType lines: "Open with…" and file
associations keep working. Copies made by this script carry X-Rofi-Hidden=true;
files without that marker are never touched.

The order: rice.toml [launcher] sort = "name" (A to Z) or "custom" ([launcher] order
first, then A to Z) is written as a rofi history, highest count first, to
~/.cache/rice/launcher.druncache, and rofi/scripts/launcher.sh hands rofi a fresh copy
each time. sort = "used" (rofi's own history) needs none, so the file goes.

Run by the rofi-apps.path user unit whenever apps are installed/updated or
apps.txt changes, by Settings → Launcher and by `rice apply`.
"""
import os
import re
import subprocess
import sys
import tomllib
from pathlib import Path

HOME = Path.home()
LIST = HOME / ".config/rofi/apps.txt"
USER_APPS = Path(os.environ.get("XDG_DATA_HOME", HOME / ".local/share")) / "applications"
SYSTEM_DIRS = [Path(d) / "applications" for d in
               os.environ.get("XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(":") if d]
SYSTEM_DIRS += [Path("/var/lib/flatpak/exports/share/applications"),
                HOME / ".local/share/flatpak/exports/share/applications"]
# Never read this script's own copies back as the originals (when XDG_DATA_DIRS lists ~/.local/share)
SYSTEM_DIRS = [d for d in SYSTEM_DIRS if d != USER_APPS]
MARK = "X-Rofi-Hidden=true"
LEAD = Path(__file__).resolve().parents[2] / "rice.toml"   # rofi/scripts/ → the project
ORDER = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "rice/launcher.druncache"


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


def system_files():
    """{id: path} of every system app; the first dir in XDG order wins."""
    files = {}
    for d in SYSTEM_DIRS:
        if d.is_dir():
            for f in sorted(d.glob("*.desktop")):
                files.setdefault(f.stem, f)
    return files


def managed(path):
    try:
        return MARK in path.read_text(errors="replace")
    except OSError:
        return False


def launcher_apps():
    """{id: name} of every app the launcher shows: your own visible entries (they win
    over a system file of the same name) and the system apps apps.txt keeps (all of
    them without a list)."""
    keep, apps, own = wanted(), {}, set()
    for f in sorted(USER_APPS.glob("*.desktop")) if USER_APPS.is_dir() else ():
        text = f.read_text(errors="replace")
        if MARK in text:
            continue   # this script's hidden copy of a system app
        own.add(f.stem)
        e = entry(text)
        if visible(e) and "Exec" in e:
            apps[f.stem] = e.get("Name", f.stem)
    for app, f in system_files().items():
        if app in own:
            continue
        e = entry(f.read_text(errors="replace"))
        if visible(e) and (keep is None or app in keep):
            apps[app] = e.get("Name", app)
    return apps


def write_order():
    """The launcher's order as a rofi history (see the top), or no file for "used"."""
    try:
        cfg = tomllib.loads(LEAD.read_text()).get("launcher", {})
    except (OSError, tomllib.TOMLDecodeError):
        cfg = {}
    sort = cfg.get("sort", "used")
    if sort not in ("name", "custom"):
        ORDER.unlink(missing_ok=True)
        return
    apps = launcher_apps()
    first = [a for a in dict.fromkeys(cfg.get("order", [])) if a in apps] if sort == "custom" else []
    ids = first + sorted((a for a in apps if a not in first), key=lambda a: apps[a].lower())
    text = "".join(f"{len(ids) - n} {a}.desktop\n" for n, a in enumerate(ids))
    if not ORDER.exists() or ORDER.read_text() != text:
        ORDER.parent.mkdir(parents=True, exist_ok=True)
        tmp = ORDER.with_name(ORDER.name + ".tmp")
        tmp.write_text(text)
        tmp.replace(ORDER)


def main():
    if sys.argv[1:] in (["-h"], ["--help"]):
        print(__doc__.strip())
        return
    if sys.argv[1:] == ["--order"]:
        write_order()
        return
    if sys.argv[1:]:
        print(f"apps-filter.py: unknown option {sys.argv[1]}. See apps-filter.py --help.", file=sys.stderr)
        sys.exit(2)
    keep = wanted()
    USER_APPS.mkdir(parents=True, exist_ok=True)

    system = system_files()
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
        print("not installed (check the ID in apps.txt): " + ", ".join(missing), file=sys.stderr)
    write_order()


if __name__ == "__main__":
    main()
