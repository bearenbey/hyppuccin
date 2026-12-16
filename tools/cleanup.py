#!/usr/bin/env -S python3 -I
"""cleanup.py finds what removed apps left in your home folder, and moves it to the Trash.

    cleanup.py                  list what each removed app left behind
    cleanup.py --trash          move all of it to the Trash
    cleanup.py --trash APP …    move what these apps left to the Trash

It looks in ~/.config, ~/.cache, ~/.local/share and ~/.local/state, at the dotfiles
in your home folder, and in ~/.var/app for Flatpaks. An app counts as removed when
pacman's log says so and it isn't installed now. A file or folder counts as what it
left when it has the app's name (kdenlive: ~/.config/kdenliverc, ~/.cache/kdenlive),
and nothing installed goes by that name: no package, no command, no app in the app
drawer. Anything else is left out. And whatever goes, goes to the Trash, so it can
come back.

In a pipe, the list is one line for each thing: the app, a space, then the path.
The Trash keeps it all until you empty it. Settings → System → Home cleanup shows
the same list, with Undo."""
import os
import re
import shlex
import shutil
import sys
import time
import urllib.parse
from datetime import datetime
from pathlib import Path

sys.dont_write_bytecode = True   # -I doesn't imply -B: no __pycache__ in the project
sys.path.insert(0, str(Path(__file__).resolve().parent))
import sysinfo  # noqa: E402  (human_bytes: sizes as About shows them)
import term  # noqa: E402  (DESIGN.md → Terminal output)
from term import MUTED, R  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
LOG = Path("/var/log/pacman.log")
LOCAL_DB = Path("/var/lib/pacman/local")   # a folder for each installed package: NAME-VERSION-RELEASE
FLATPAK = Path("/var/lib/flatpak")
APPS = (Path("/usr/share/applications"), Path("/usr/local/share/applications"))
# Names many programs share, and hyppuccin's own: never one app's leftovers
KEEP = {"Trash", "applications", "autostart", "dconf", "desktop-directories", "environment.d", "fontconfig",
        "fonts", "gtk-2.0", "gtk-3.0", "gtk-4.0", "icons", "keyrings", "menus", "mime", "mimeapps.list", "pulse",
        "recently-used.xbel", "rice", "sounds", "systemd", "themes", "thumbnails", "user-dirs.dirs",
        "user-dirs.locale", "xdg-desktop-portal", ".cache", ".config", ".local", ".var", ".hyppuccin", ".ssh",
        ".gnupg", ".pki", ".face", ".icons", ".themes", ".fonts"}
PACKAGE_END = re.compile(r"-(bin|git|stable|beta|nightly|appimage|wayland)$")   # brave-bin is brave
NAME_END = re.compile(r"(staterc|rc|\.conf|\.json|\.toml|\.ini|\.ya?ml|\.kcache|[-_]history)$")
VERSION_END = re.compile(r"-\d+(\.\d+)+$")   # gegl-0.4 is gegl's
LOG_LINE = re.compile(r"^\[([^\]]+)\] \[ALPM\] (installed|reinstalled|upgraded|downgraded|removed) (\S+) ")


def home():
    return Path(os.environ.get("HOME") or Path.home())


def xdg(var, default):
    return Path(os.environ.get(var) or home() / default)


def places():
    """Where apps keep their files: ~/.config, ~/.cache, ~/.local/share, ~/.local/state."""
    return [xdg("XDG_CONFIG_HOME", ".config"), xdg("XDG_CACHE_HOME", ".cache"),
            xdg("XDG_DATA_HOME", ".local/share"), xdg("XDG_STATE_HOME", ".local/state")]


def key(name):
    """A file or folder's name as an app's name: "kdenliverc" and ".kdenlive" are
    kdenlive, "org.kde.dolphin" and "dolphinstaterc" are dolphin. "" when too short."""
    k = name.lower().lstrip(".")
    parts = k.split(".")
    if len(parts) >= 3 and all(parts):   # a reverse-DNS id: the app is its last part
        k = parts[-1]
    k = re.sub(r"[-_ ]", "", NAME_END.sub("", VERSION_END.sub("", k)))
    return k if len(k) >= 2 else ""


def package_key(pkg):
    return re.sub(r"[-_]", "", PACKAGE_END.sub("", pkg.lower()))


def installed():
    """The names of the packages installed now."""
    try:
        return {d.name.rsplit("-", 2)[0] for d in LOCAL_DB.iterdir() if d.is_dir()}
    except OSError:
        return set()


def removed():
    """{key: (package, the day it was removed)} for every package pacman's log says
    was removed, and that isn't installed now."""
    last = {}
    try:
        with open(LOG, errors="replace") as f:
            for line in f:
                if m := LOG_LINE.match(line):
                    stamp, action, pkg = m.groups()
                    if action == "removed":
                        last[pkg] = stamp
                    else:
                        last.pop(pkg, None)
    except OSError:
        return {}
    now = installed()
    return {package_key(pkg): (pkg, day(stamp)) for pkg, stamp in last.items() if pkg not in now}


def day(stamp):
    """pacman.log's time ("2026-12-06T10:47:16+0000") as a day: "6 Dec 2026"."""
    try:
        t = datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%S%z").astimezone()
    except ValueError:
        return stamp[:10]
    return f"{t.day} {t:%b %Y}"


def flatpaks():
    """The ids of the Flatpak apps installed now, for everyone and for you."""
    out = set()
    for base in (FLATPAK / "app", xdg("XDG_DATA_HOME", ".local/share") / "flatpak/app"):
        try:
            out |= {d.name for d in base.iterdir()}
        except OSError:
            pass
    return out


def desktop_names(path):
    """The names an app's desktop entry goes by (its file, window class and icon).
    An entry whose program is gone counts for nothing: a removed app may leave one
    behind. When that can't be told, it counts."""
    try:
        text = path.read_text(errors="replace")
    except OSError:
        return set()
    entry = dict(re.findall(r"^(Exec|TryExec|StartupWMClass|Icon)=(.*)$", text, re.M))
    try:
        words = shlex.split(entry.get("TryExec") or entry.get("Exec") or "")
    except ValueError:
        words = []
    words = [w for w in words if w != "env" and not re.match(r"^\w+=", w)]   # env FOO=1 app %U → app
    if words and not (shutil.which(words[0]) or os.path.exists(words[0])):
        return set()
    return {key(path.stem), key(entry.get("StartupWMClass", "")), key(Path(entry.get("Icon", "")).name)}


def taken():
    """The names something installed still goes by: packages, commands on your PATH,
    apps in the app drawer, Flatpaks."""
    out = {package_key(p) for p in installed()}
    for d in os.environ.get("PATH", "").split(":"):
        try:
            out |= {key(n) for n in os.listdir(d)}
        except OSError:
            pass
    data = xdg("XDG_DATA_HOME", ".local/share")
    for base in (*APPS, data / "applications", FLATPAK / "exports/share/applications",
                 data / "flatpak/exports/share/applications"):
        for f in sorted(base.glob("*.desktop")) if base.is_dir() else []:
            out |= desktop_names(f)
    out |= {key(i) for i in flatpaks()}
    return out - {""}


def leftovers():
    """[(app, the day it was removed or "", path)], app by app, A to Z."""
    gone, used, project = removed(), taken(), ROOT.resolve()
    out = []
    for base in (*places(), home()):
        try:
            entries = sorted(base.iterdir())
        except OSError:
            continue
        for e in entries:
            if (base == home() and not e.name.startswith(".")) or e.name in KEEP:
                continue
            if e.is_symlink() and e.resolve().is_relative_to(project):   # hyppuccin's own configs
                continue
            k = key(e.name)
            if k in gone and k not in used:
                out.append((gone[k][0], gone[k][1], e))
    var, have = home() / ".var/app", flatpaks()
    if var.is_dir():
        out += [(e.name, "", e) for e in sorted(var.iterdir()) if e.name not in have]
    return sorted(out, key=lambda x: (x[0].lower(), str(x[2])))


def size(path):
    """How much room path takes on the disk, everything in it counted, links not followed."""
    try:
        if not path.is_dir() or path.is_symlink():
            return path.lstat().st_blocks * 512
    except OSError:
        return 0
    total = 0
    for d, dirs, files in os.walk(path):
        for name in [*files, *dirs]:
            try:
                total += os.lstat(os.path.join(d, name)).st_blocks * 512
            except OSError:
                pass
    return total


def room(n):
    """A size as About shows it; nothing at all is "Empty"."""
    return sysinfo.human_bytes(n) if n else "Empty"


def trash_dir():
    return xdg("XDG_DATA_HOME", ".local/share") / "Trash"


def trash(path):
    """Move path to the Trash, as file managers do (its .trashinfo says where it came
    from, so they can put it back too). → where it is now."""
    t = trash_dir()
    (t / "files").mkdir(parents=True, exist_ok=True)
    (t / "info").mkdir(parents=True, exist_ok=True)
    name, n = path.name, 1
    while True:   # the info file comes first, and holds the name
        try:
            fd = os.open(t / "info" / f"{name}.trashinfo", os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            break
        except FileExistsError:
            n += 1
            name = f"{path.name}.{n}"
    with os.fdopen(fd, "w") as f:
        f.write(f"[Trash Info]\nPath={urllib.parse.quote(str(path))}\n"
                f"DeletionDate={time.strftime('%Y-%m-%dT%H:%M:%S')}\n")
    try:
        os.rename(path, t / "files" / name)
    except OSError:
        (t / "info" / f"{name}.trashinfo").unlink(missing_ok=True)
        raise
    return t / "files" / name


def put_back(path, trashed):
    """Move what trash() moved back to where it was."""
    if os.path.lexists(path):
        raise FileExistsError(f"{term.home(path)} is there again")
    os.rename(trashed, path)
    (trash_dir() / "info" / f"{trashed.name}.trashinfo").unlink(missing_ok=True)


# ── the command ──────────────────────────────────────────

def by_app(found):
    """{app: [(day, path)]} in the order found."""
    apps = {}
    for app, when, path in found:
        apps.setdefault(app, []).append((when, path))
    return apps


def show():
    found = leftovers()
    if not term.TTY:   # for another program: one thing to a line
        for app, _when, path in found:
            print(app, path)
        return 0
    if not found:
        term.last("Removed apps left nothing behind", gap=False)
        return 0
    apps = by_app(found)
    sizes = {path: size(path) for _a, _w, path in found}
    term.title("Home cleanup", f"{len(apps)} app{'s' * (len(apps) != 1)} · {room(sum(sizes.values()))}")
    for app, items in apps.items():
        print()
        term.caption(app)
        for _when, path in items:
            term.info(f"{term.home(path)}  {MUTED}{room(sizes[path])}{R}")
    print()
    term.note("cleanup.py --trash moves it all to the Trash. --trash APP moves one app's.")
    return 0


def move(names):
    """Move what these apps left (any case: the list shows them in capitals), or all of it."""
    found = leftovers()
    apps = {a.lower() for a in by_app(found)}
    if unknown := [n for n in names if n.lower() not in apps]:
        term.die(f"{term.listed(unknown)} left nothing behind. cleanup.py lists what's there.", 2)
    wanted = {n.lower() for n in names}
    chosen = [(app, path) for app, _w, path in found if not names or app.lower() in wanted]
    if not chosen:
        term.last("Removed apps left nothing behind", gap=False)
        return 0
    freed, moved, failed = 0, set(), 0
    for app, path in chosen:
        taken = size(path)
        try:
            trash(path)
        except OSError as e:
            why = e.strerror.lower() if e.strerror else str(e)
            term.error(f"Couldn't move {term.home(path)} to the Trash ({why}). "
                       "Fix that, then run cleanup.py --trash again.")
            failed += 1
            continue
        freed += taken
        moved.add(app)
    if failed:   # the result in red, as doctor ends: not all of it went
        if moved:
            term.did(f"Moved {len(chosen) - failed} of {len(chosen)} to the Trash  {MUTED}{room(freed)}{R}")
        term.die(f"{failed} couldn't be moved. Each one is listed above, with what to do.")
    if moved:
        term.last(f"Moved what {term.listed(sorted(moved))} left to the Trash", room(freed), gap=False)
        term.note("Empty the Trash to free the space")
    return 0


def main(args):
    if args[:1] in (["-h"], ["--help"]):
        print(__doc__.strip())
        return 0
    if args[:1] == ["--trash"]:
        if odd := [a for a in args[1:] if a.startswith("-")]:
            term.die(f"Unknown option {odd[0]}. See cleanup.py --help.", 2)
        return move(args[1:])
    if args:
        term.die(f"Unknown option {args[0]}. See cleanup.py --help.", 2)
    return show()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
