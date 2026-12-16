#!/usr/bin/env -S python3 -I
"""checkup.py checks how this computer and its system are doing.

    checkup.py              check it all, and say what needs a look

It reads the drives' own health reports, through udisks2. It sees how full each
filesystem is, and when btrfs last verified it with a scrub. It lists the services
that failed, and from the system log, the crashes of the last 7 days, and the
hardware errors and errors logged this boot. It counts the updates the bar found,
the packages nothing needs, the config files pacman left to merge and the firmware
updates (fwupd). And it reads the battery's health. It needs no password, and
changes nothing.

In a pipe, each check is one line: ok, info, warning, critical or needs, then what
it checked and the result. The exit status is 1 when something needs a look (a
warning or a critical one). Settings → System → Health check shows the same."""
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

sys.dont_write_bytecode = True   # -I doesn't imply -B: no __pycache__ in the project
sys.path.insert(0, str(Path(__file__).resolve().parent))
import sysinfo  # noqa: E402  (the bar's scripts as modules, sizes as About shows them)
sys.path.append(str(sysinfo.SCRIPTS))
import common  # noqa: E402  (waybar/scripts/common.py: the bar's clock)
import term  # noqa: E402  (DESIGN.md → Terminal output)
from term import MUTED, R  # noqa: E402

GROUPS = ("Drives", "Filesystems", "System", "Software", "Battery")
# One meaning, one glyph (DESIGN.md → Icons): a drive as About's Storage, a program in
# the background as Neovim's server, a package as the updates drawer's, a file as Home
# cleanup's, updates (firmware's too) as the bar's; the hardware is a circuit board
DRIVE, FILESYSTEM, SERVICES, CRASH, BOARD, LOG_ICON = (
    "\U000F02CA", "\U000F01BC", "\U000F08D6", "\U000F00E4", "\U000F0697", "\U000F0279")
UPDATES, PACKAGE, FILE, BATTERY = "\U000F06B0", "\U000F03D3", "\U000F0214", "\U000F120F"   # UPDATES: updates.ICON
# What to do (DESIGN.md → Words: what happened, and what to do)
BACK_UP, REPLACE = "Back up what's on it", "Back up what's on it, then replace it"
AGAIN = "check again in a minute"
# The levels: a fact without a verdict is info; warning and critical are the health
# drawer's (health.py LEVELS), and need a look
LOOK = ("warning", "critical")

UDISKS = "org.freedesktop.UDisks2"
UDISKS_SERVICE = Path("/usr/share/dbus-1/system-services/org.freedesktop.UDisks2.service")
DRIVE_IF, NVME_IF, ATA_IF = f"{UDISKS}.Drive", f"{UDISKS}.NVMe.Controller", f"{UDISKS}.Drive.Ata"
BLOCK_IF, FS_IF = f"{UDISKS}.Block", f"{UDISKS}.Filesystem"
# An NVMe drive's critical warnings (udisks2's names), in words
NVME_WARNINGS = {"spare": "No spare space", "temperature": "Too hot", "degraded": "Unreliable",
                 "readonly": "Read-only", "volatile_mem": "Backup memory failed", "pmr_readonly": "Read-only"}
WORN = 90           # % of an SSD's rated life used, from where it's a warning
BATTERY_WORN, BATTERY_WORN_OUT = 80, 60   # % of its capacity when new: yellow, red below (the drawer's)
SCRUB_UNIT = Path("/usr/lib/systemd/system/btrfs-scrub@.service")   # btrfs-progs' own
PACMAN_LOG = Path("/var/log/pacman.log")
PACMAN_CACHE = "/var/cache/pacman/pkg"
COREDUMP = "fc2e22bc6ee647b6b90729ab34a250b1"   # systemd-coredump's message: a program crashed
INTERPRETER = re.compile(r"(python|perl|ruby|lua|node|bash|sh|zsh|fish)[\d.]*$")
PACNEW = re.compile(r"warning: (\S+) installed as (\S+\.pacnew)$")
# Lines in the kernel log that mean the hardware or a filesystem had trouble
HARDWARE = re.compile(r"mce: \[Hardware Error\]|EDAC \S+: \d+ [CU]E |I/O error, dev |Buffer I/O error"
                      r"|nvme\S*: .*(timeout|resetting controller|controller is down)"
                      r"|BTRFS (error|critical) |EXT4-fs error|XFS \(\S+\): .*(corruption|error)"
                      r"|ata\d+(\.\d+)?: (failed command|exception Emask)", re.I)
# Those lines in a pop-up (Settings' Show), in less at the end, as the errors this boot
HARDWARE_LOG = ("SYSTEMD_COLORS=1 journalctl -k -b --no-hostname --no-pager --case-sensitive=false "
                f"-g {shlex.quote(HARDWARE.pattern)} | less -RSXMK~ +G")


@dataclass
class Check:
    group: str
    title: str
    value: str = ""
    sub: str = ""
    level: str = "ok"    # ok | info | warning | critical | needs (pkg isn't installed)
    icon: str = ""
    pkg: str = ""
    cut: bool = False    # sub holds names (packages, paths): Settings cuts it to one line
    theirs: bool = False  # sub starts with someone else's words (a name, a kernel line): no sentence case for it
    scrub: str = ""      # a btrfs mount point: Settings can verify it now
    show: str = ""       # Settings' Show button: "errors" (this boot), "failed" (services), "hardware"
    todo: str = ""       # a warning's or a critical one's what to do: a line under it here; in Settings
                         # its subtitle, or the Show button where there is one


def run(*cmd, timeout=20):
    """A command's result, or None when it couldn't run (missing, or too slow)."""
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return None


def plural(n, word, many=None):
    return f"{n:,} {word if n == 1 else many or word + 's'}"


def names(items, most=4):
    """"a, b and c", or "a, b, c, d and 3 more"."""
    items = list(items)
    if len(items) > most:
        return ", ".join(items[:most]) + f" and {len(items) - most} more"
    return term.listed(items)


def bar(name):
    return sysinfo.bar_script(name)


# ── drives ───────────────────────────────────────────────

def _bus(path, iface, method, *args):
    """A udisks2 call's data (busctl's JSON), or None."""
    r = run("busctl", "--system", "--json=short", "call", UDISKS, path, iface, method, *args)
    try:
        return json.loads(r.stdout)["data"] if r and r.returncode == 0 else None
    except (ValueError, KeyError):
        return None


def _plain(props):
    """busctl's {"type", "data"} values as plain ones."""
    return {k: v.get("data") if isinstance(v, dict) else v for k, v in props.items()}


def drives():
    if not UDISKS_SERVICE.exists():
        return [Check("Drives", "Drive health", level="needs", pkg="udisks2", icon=DRIVE)]
    data = _bus("/org/freedesktop/UDisks2", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects")
    if not data:
        return [Check("Drives", "Drive health", "Unknown", f"udisks2 didn't answer: {AGAIN}", "info", DRIVE)]
    objs = {path: {i: _plain(p) for i, p in ifs.items()} for path, ifs in data[0].items()}
    mounts = {}   # drive → where its filesystems are mounted
    for ifs in objs.values():
        if BLOCK_IF in ifs and FS_IF in ifs:
            for mp in ifs[FS_IF].get("MountPoints") or []:
                mount = bytes(mp).rstrip(b"\0").decode(errors="replace")
                mounts.setdefault(ifs[BLOCK_IF].get("Drive"), []).append(mount)
    out = []
    for path, ifs in sorted(objs.items()):
        if DRIVE_IF not in ifs:
            continue
        name = ifs[DRIVE_IF].get("Model") or "Drive"
        where = mounted(mounts.get(path, []))
        if NVME_IF in ifs:
            attrs = _bus(path, NVME_IF, "SmartGetAttributes", "a{sv}", "0")
            out.append(nvme(name, where, ifs[NVME_IF], _plain(attrs[0]) if attrs else {}))
        elif ifs.get(ATA_IF, {}).get("SmartSupported") and ifs[ATA_IF].get("SmartEnabled"):
            out.append(ata(name, where, ifs[ATA_IF]))
    return out or [Check("Drives", "Drive health", "Nothing to read", "No drive here reports it", "info", DRIVE)]


def mounted(points):
    """Where a drive is mounted, / first, in a few words: "/ and /boot", "/, /boot and 3
    more" (an install from the ISO mounts four btrfs subvolumes from one partition)."""
    return names(sorted(points, key=lambda m: (len(m), m)), most=2)


def nvme(name, where, ctrl, attrs):
    """An NVMe drive from its controller's properties and its SMART attributes."""
    if not ctrl.get("SmartUpdated") or "percent_used" not in attrs:
        return Check("Drives", name, "Not read yet", where, "info", DRIVE)
    warnings = ctrl.get("SmartCriticalWarning") or []
    used, errors = attrs.get("percent_used", 0), attrs.get("media_errors", 0)
    spare, threshold = attrs.get("avail_spare"), attrs.get("spare_thresh")
    hours = ctrl.get("SmartPowerOnHours")
    facts = [where] if where else []
    facts += [f"{used}% worn", "no errors" if not errors else plural(errors, "media error")]
    if hours:
        facts.append(f"{plural(hours, 'hour')} on")
    if warnings:
        level, value = "critical", NVME_WARNINGS.get(warnings[0], warnings[0])
        todo = "Let it cool down" if warnings[0] == "temperature" else REPLACE
    elif spare is not None and threshold is not None and spare < threshold:
        level, value, todo = "critical", "No spare space", REPLACE
    elif errors:
        level, value, todo = "warning", plural(errors, "error"), BACK_UP
    elif used >= WORN:
        level, value, todo = "warning", "Nearly worn out", BACK_UP
    else:
        level, value, todo = "ok", "Healthy", ""
    return Check("Drives", name, value, " · ".join(facts), level, DRIVE, todo=which(todo, where))


def which(todo, where):
    """A drive's what to do, with where it's mounted: two of one model look the same."""
    return f"{todo} · {where}" if todo and where else todo


def ata(name, where, a):
    """A SATA drive from udisks2's reading of its SMART data."""
    if not a.get("SmartUpdated"):   # never read: its values mean nothing yet
        return Check("Drives", name, "Not read yet", where, "info", DRIVE)
    bad, seconds = a.get("SmartNumBadSectors") or 0, a.get("SmartPowerOnSeconds") or 0
    facts = [where] if where else []
    if bad >= 0:   # -1: udisks2 doesn't know
        facts.append("no bad sectors" if not bad else plural(bad, "bad sector"))
    if seconds:
        facts.append(f"{plural(seconds // 3600, 'hour')} on")
    level, value, todo = (("critical", "Failing", REPLACE) if a.get("SmartFailing") else
                          ("warning", plural(bad, "bad sector"), BACK_UP) if bad > 0 else ("ok", "Healthy", ""))
    return Check("Drives", name, value, " · ".join(facts), level, DRIVE, todo=which(todo, where))


# ── filesystems ──────────────────────────────────────────

def mount_table():
    """{mount point: (device, filesystem type)}."""
    out = {}
    try:
        for line in Path("/proc/self/mounts").read_text().splitlines():
            parts = line.split()
            if len(parts) > 2:
                out.setdefault(parts[1].replace("\\040", " "), (parts[0], parts[2]))
    except OSError:
        pass
    return out


def device_of(path, table):
    """The device a path is stored on: its longest mount point's (btrfs subvolumes
    share their filesystem's)."""
    best = max((m for m in table if path == m or path.startswith(m.rstrip("/") + "/")), key=len, default=None)
    return table[best][0] if best else None


def make_room(mount, table):
    """How to make room on a system disk, by what's stored there: your home (the Trash,
    Home cleanup) and pacman's package cache (paccache, from pacman-contrib); /boot holds
    the kernels."""
    if mount == "/boot":
        return "Remove kernels you don't use"
    dev = table.get(mount, (None,))[0]
    home, cache = device_of(str(Path.home()), table) == dev, device_of(PACMAN_CACHE, table) == dev
    if home and cache:
        return "Empty the Trash, or run sudo paccache -r"
    if home:
        return "Empty the Trash, or see Home cleanup"
    if cache:
        return "sudo paccache -r clears old packages"
    return "Delete what you don't need on it"


def scrub_unit(mount):
    """btrfs-progs' scrub service for a mount point (btrfs-scrub@-.service for /)."""
    r = run("systemd-escape", "--path", mount)
    return f"btrfs-scrub@{r.stdout.strip()}.service" if r and r.returncode == 0 else None


def last_scrub(mount):
    """(when, status, errors) of the last scrub its service logged, None if none, or
    "unknown" when the system log can't be read."""
    unit = scrub_unit(mount)
    lines = journal("-u", unit, "-n", "60") if unit else None
    if lines is None:
        return "unknown"
    found = None
    for line in lines:
        key, _, rest = line.partition(":")
        if key == "Scrub started":
            found = [" ".join(rest.split()), "", ""]
        elif found and key == "Status":
            found[1] = rest.strip()
        elif found and key == "Error summary":
            found[2] = rest.strip()
    return tuple(found) if found else None


def error_count(summary):
    """The errors in scrub's summary ("csum=2 verify=1": 3), 0 for "no errors found"."""
    counts = [int(n) for n in re.findall(r"=(\d+)", summary)]
    return sum(counts) if counts else (0 if summary in ("", "no errors found") else 1)


def day(stamp):
    """"5 Dec" (with the year when it isn't this one) from scrub's "Sat Dec 5 15:35:34 2026"
    or systemd's "Sat 2026-12-05 15:35:34 CET"."""
    for form, text in (("%a %b %d %H:%M:%S %Y", stamp), ("%a %Y-%m-%d %H:%M:%S", stamp.rsplit(" ", 1)[0])):
        try:
            t = time.strptime(text, form)
        except ValueError:
            continue
        return date(t)
    return stamp


def date(t):
    """"5 Dec", or "5 Dec 2025" when it isn't this year (a struct_time)."""
    return time.strftime("%-d %b" if t.tm_year == time.localtime().tm_year else "%-d %b %Y", t)


def last_timer_run(mount):
    """When the scrub's timer last ran it (systemd's time), or "": the log may have let
    the result go since."""
    unit = scrub_unit(mount)
    r = unit and run("systemctl", "show", unit.replace(".service", ".timer"), "-p", "LastTriggerUSec", "--value")
    ran = r.stdout.strip() if r and r.returncode == 0 else ""
    return "" if ran == "n/a" else ran


def filesystems():
    H = bar("health")   # the health drawer's disks, and when a system disk is too full
    if not H:
        return []
    table, out = mount_table(), []
    for mount, used, total, pct in H.disks():
        level = H.level(pct, H.DISK_USED) if mount in H.SYSTEM_MOUNTS else "info"   # a data disk may be full on purpose
        facts = [f"{sysinfo.human_bytes((total - used) * 2**30)} free"]
        todo = make_room(mount, table) if level in LOOK else ""   # how full it is, the value says
        btrfs = table.get(mount, ("", ""))[1] == "btrfs"
        if btrfs:
            last = last_scrub(mount)
            if last is None:
                ran = last_timer_run(mount)
                facts.append(f"verified {day(ran)}, result not in the log" if ran else "never verified")
            elif last != "unknown":
                when, status, summary = last
                found = error_count(summary)
                if status and status != "finished":
                    facts.append(f"verify {status}, {day(when)}")
                elif found:
                    facts.append(f"verified {day(when)}: {plural(found, 'error')}")
                    level, todo = "critical", f"{plural(found, 'error')} found {day(when)}: back up what's on it"
                else:
                    facts.append(f"verified {day(when)}: no errors")
        out.append(Check("Filesystems", mount, f"{pct}% full", " · ".join(facts), level, FILESYSTEM,
                         scrub=mount if btrfs and SCRUB_UNIT.exists() else "", todo=todo))
    return out


# ── the system ───────────────────────────────────────────

def log_readable():
    """Whether this account can read the system's log (members of wheel, adm or
    systemd-journal can)."""
    for base in (Path("/var/log/journal"), Path("/run/log/journal")):
        for f in base.glob("*/system*.journal"):
            return os.access(f, os.R_OK)
    return False


def journal(*args):
    """The system log's lines (journalctl -o cat …), or None when it can't be read."""
    if not log_readable():
        return None
    r = run("journalctl", "--no-pager", "-q", "-o", "cat", *args, timeout=30)
    return r.stdout.splitlines() if r and r.returncode in (0, 1) else None


def journal_json(*args):
    """The system log's entries as dicts (journalctl -o json …); [] when it can't be read."""
    if not log_readable():
        return []
    r = run("journalctl", "--no-pager", "-q", "-o", "json", *args, timeout=30)
    out = []
    for text in (r.stdout.splitlines() if r and r.returncode in (0, 1) else []):
        try:
            out.append(json.loads(text))
        except ValueError:
            pass
    return out


def crashed(entry):
    """The program a crash report is about: the script, when an interpreter ran one
    (python3 /usr/bin/powerprofilesctl get: powerprofilesctl)."""
    args = str(entry.get("COREDUMP_CMDLINE") or "").split()
    exe = Path(str(entry.get("COREDUMP_EXE") or (args[0] if args else "?"))).name
    if args and INTERPRETER.match(Path(args[0]).name):
        script = next((a for a in args[1:] if not a.startswith("-")), None)
        if script:
            return Path(script).name
    return exe


def system():
    out = []
    H = bar("health")
    failed = H.failed_names() if H else []   # a user one ends in " (user)"
    why = "systemctl status NAME says why" + (" (with --user for a user one)" if any(
        n.endswith(" (user)") for n in failed) else "")
    out.append(Check("System", "Services", plural(len(failed), "failed") if failed else "None failed",
                     names(failed) if failed else "Programs that run in the background",
                     "warning" if failed else "ok", SERVICES, cut=bool(failed), theirs=bool(failed),
                     show="failed" if failed else "", todo=why if failed else ""))
    kernel = journal("-k", "-b")
    if kernel is None:
        out.append(Check("System", "System log", "Can't read it",
                         "Join the systemd-journal group, then log in again", "info", LOG_ICON))
        return out
    trouble = [line for line in kernel if HARDWARE.search(line)]
    out.append(Check("System", "Hardware errors", plural(len(trouble), "line") if trouble else "None",
                     trouble[-1].strip() if trouble else "In the kernel's log this boot",
                     "warning" if trouble else "ok", BOARD, cut=bool(trouble), theirs=bool(trouble),
                     show="hardware" if trouble else "",
                     todo="journalctl -k -b shows them in full" if trouble else ""))
    crashes = [crashed(e) for e in journal_json(f"MESSAGE_ID={COREDUMP}", "--since=-7d",
                                                "--output-fields=COREDUMP_EXE,COREDUMP_CMDLINE")]
    out.append(Check("System", "Crashes", plural(len(crashes), "crash", "crashes") if crashes else "None",
                     ("Last 7 days: " + names(dict.fromkeys(crashes))) if crashes else "In the last 7 days",
                     "info" if crashes else "ok", CRASH, cut=bool(crashes)))
    errors = journal("-b", "-p", "3")
    if errors is not None:
        out.append(Check("System", "Errors this boot", plural(len(errors), "line") if errors else "None",
                         "What programs logged as errors", "info" if errors else "ok",
                         LOG_ICON, show="errors" if errors else ""))
    return out


# ── software ─────────────────────────────────────────────

def pacnews():
    """The .pacnew files pacman's log mentions that are still there."""
    found = {}
    try:
        with open(PACMAN_LOG, errors="replace") as f:
            for line in f:
                if (m := PACNEW.search(line.rstrip())):
                    found[m.group(2)] = True
    except OSError:
        return []
    return [p for p in found if os.path.exists(p)]


def software():
    out = []
    U = bar("updates")   # the bar's last update check (every half hour), and its glyph
    icon = getattr(U, "ICON", UPDATES)
    cache = U.load() if U else None
    if cache:
        n = len(cache["repo"]) + len(cache["aur"])
        out.append(Check("Software", "Updates", f"{n:,} waiting" if n else "Up to date",
                         f"The bar checked {U.ago(cache['time'])}", "info" if n else "ok", icon))
    else:
        out.append(Check("Software", "Updates", "Not checked yet", "The bar looks every half hour", "info", icon))
    r = run("pacman", "-Qdtq")
    if r and r.returncode in (0, 1):
        unneeded = r.stdout.split()
        out.append(Check("Software", "Packages nothing needs", f"{len(unneeded):,}" if unneeded else "None",
                         names(unneeded) if unneeded else "Left when what needed them was removed",
                         "info" if unneeded else "ok", PACKAGE, cut=bool(unneeded), theirs=bool(unneeded)))
    new = pacnews()
    out.append(Check("Software", "Configs to merge", f"{len(new):,}" if new else "None",
                     names(new) if new else "Updates leave them for you to merge", "warning" if new else "ok",
                     FILE, cut=bool(new), theirs=bool(new),
                     todo=f"sudo pacdiff merges them: {names(new)}" if new else ""))
    out.append(firmware(icon))
    return out


def firmware_list():
    """When fwupd last downloaded its list of firmware (seconds since the epoch): 0 if
    it never has (a new install, until fwupdmgr refresh), None if it didn't answer."""
    r = run("fwupdmgr", "get-remotes", "--json", timeout=30)
    try:
        remotes = json.loads(r.stdout).get("Remotes", []) if r and r.returncode == 0 else None
    except ValueError:
        remotes = None
    if remotes is None:
        return None
    return max((x.get("Mtime") or 0 for x in remotes if x.get("Enabled") and x.get("Kind") == "download"), default=0)


def firmware(icon=UPDATES):
    if not shutil.which("fwupdmgr"):
        return Check("Software", "Firmware updates", level="needs", pkg="fwupd", icon=icon)
    listed = firmware_list()
    if listed == 0:   # without its list, fwupd knows of no update at all
        return Check("Software", "Firmware updates", "No list yet", "fwupdmgr refresh downloads the list",
                     "info", icon)
    r = run("fwupdmgr", "get-updates", "--json", "--no-unreported-check", timeout=60)
    try:
        devices = [d for d in json.loads(r.stdout).get("Devices", []) if d.get("Releases")] if r else None
    except ValueError:
        devices = [] if r.returncode == 2 else None   # 2: nothing to update
    if devices is None:
        return Check("Software", "Firmware updates", "Unknown", f"fwupd didn't answer: {AGAIN}", "info", icon)
    if not devices:
        sub = f"By fwupd's list from {date(time.localtime(listed))}" if listed else "For the parts fwupd knows"
        return Check("Software", "Firmware updates", "Up to date", sub, "ok", icon)
    stuck = next((d for d in devices if d.get("UpdateError")), None)
    sub = f"{stuck.get('Name')}: {stuck['UpdateError']}" if stuck else names(d.get("Name", "?") for d in devices)
    return Check("Software", "Firmware updates", f"{len(devices):,} waiting", sub, "info", icon, cut=True, theirs=True)


# ── battery ──────────────────────────────────────────────

def battery():
    """Its health, in Settings → Power's words, read and coloured as the battery drawer
    does it (batterypanel.py)."""
    B = bar("battery")
    st = B and B.state()
    if not st or not st["health"]:
        return []
    h, cycles = st["health"], st["cycles"]
    count = f" · {plural(cycles, 'charge cycle')}" if cycles else ""
    level = "ok" if h >= BATTERY_WORN else "warning" if h >= BATTERY_WORN_OUT else "critical"
    todo = {"warning": "Replace it when it runs out too soon", "critical": "Time to replace it"}.get(level, "")
    return [Check("Battery", "Health", f"{h}%", "Capacity now compared to when it was new" + count, level, BATTERY,
                  todo=todo + count if todo else "")]


# ── all of it ────────────────────────────────────────────

def everything():
    """Every check, in GROUPS' order; the slow ones (fwupd, the log) at the same time."""
    with ThreadPoolExecutor() as pool:
        parts = [pool.submit(f) for f in (drives, filesystems, system, software, battery)]
        return [c for p in parts for c in p.result()]


def needs_look(checks):
    return [c for c in checks if c.level in LOOK]


def summary(checks):
    n = len(needs_look(checks))
    return "Nothing needs a look" if not n else f"{n} {'thing needs' if n == 1 else 'things need'} a look"


def mid(text, ours=True):
    """Our words going on after a colon or a ·, in sentence case: "Up to date" → "up to
    date", "UEFI" stays. Someone else's (ours=False: a firmware's name, a kernel line)
    stay as they are."""
    return text[:1].lower() + text[1:] if ours and text[:1].isupper() and text[1:2].islower() else text


def line(c):
    """One check as one plain line, for another program."""
    if c.level == "needs":
        return f"needs {c.title}: the {c.pkg} package isn't installed"
    return (f"{c.level} {c.title}: {mid(c.value)}" + (f" · {mid(c.sub, not c.theirs)}" if c.sub else "")
            + (f" · {mid(c.todo)}" if c.todo else ""))


def show():
    started = time.time()
    if not term.TTY:
        checks = everything()
        for c in checks:
            print(line(c))
        return 1 if needs_look(checks) else 0
    term.title("Health check", time.strftime("%-d %b, " + common.time_format()))
    term.status("Checking…")
    checks = everything()
    term.status()
    for name in GROUPS:
        here = [c for c in checks if c.group == name]
        if here:
            print()
            term.caption(name)
        for c in here:
            sub = mid(c.sub, not c.theirs)
            text = f"{c.title}: {mid(c.value)}" + (f"  {MUTED}{sub}{R}" if sub else "")
            if c.level == "needs":   # a fact: it asks nothing of you (not in LOOK), as Settings' row says it
                term.fact(f"{c.title} needs the {c.pkg} package")
            elif c.level == "ok":
                term.ok(f"{c.title}: {mid(c.value)}" + (f"  {sub}" if sub else ""))   # already so
            elif c.level == "warning":
                term.warn(text)
            elif c.level == "critical":
                term.error(text)
            else:
                term.fact(text)   # found, and asks nothing of you
            if c.todo and c.level in LOOK:
                term.note(c.todo, err=True)   # under its line, on stderr as well
    worth = needs_look(checks)
    if not worth:
        term.last(summary(checks), term.took(started))
        return 0
    print()
    said = f"{summary(checks)}. Each one is listed above, with what to do."
    if any(c.level == "critical" for c in worth):
        term.die(said, 1)   # red, as doctor ends
    term.warn(said, top=True)
    return 1


def main(args):
    if args[:1] in (["-h"], ["--help"]):
        print(__doc__.strip())
        return 0
    if args:
        term.die(f"Unknown option {args[0]}. See checkup.py --help.", 2)
    return show()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
