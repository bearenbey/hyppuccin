"""tools/sysinfo.py — this computer and the desktop on it, read from /proc, /sys and
/etc: what Settings → About and `hyppuccin fetch` show. Nothing here needs GTK, and
nothing waits long: a program it asks (hyprctl, pacman, the shell) gets 3 s.
A fact that can't be read comes back empty, and is left out."""
import os
import pwd
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "waybar/scripts"   # gpu.py's PCI names, battery.py's readings
SYS_BLOCK = Path("/sys/class/block")   # every block device: disks, partitions, dm-N


def read_text(path):
    """A small system file's text, "" if it can't be read."""
    try:
        return Path(path).read_text(errors="replace")
    except OSError:
        return ""


def _first_line(*cmd):
    """The first line a program prints, "" if it isn't there or takes too long."""
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=3, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return (r.stdout.strip().splitlines() or [""])[0]


def bar_script(name):
    """One of the bar's scripts as a module (gpu, battery), or None before the first
    `rice apply` has drawn their theme.py."""
    if str(SCRIPTS) not in sys.path:
        sys.path.append(str(SCRIPTS))
    try:
        return __import__(name)
    except ImportError:
        return None


# ── the desktop ──────────────────────────────────────────

def version():
    """hyppuccin's version (VERSION: 2.3, 2.292 …)."""
    return read_text(ROOT / "VERSION").strip()


def os_name():
    m = re.search(r'^PRETTY_NAME="?([^"\n]+)', read_text("/etc/os-release"), re.M)
    return m.group(1) if m else "Linux"


def kernel():
    return os.uname().release


def hyprland():
    """"Hyprland 0.57.2" while it runs, else ""."""
    return _first_line("hyprctl", "version").removesuffix(".").split(" built")[0]


def account():
    """This user: (passwd entry, full name or "", ~/.face)."""
    pw = pwd.getpwuid(os.getuid())
    return pw, pw.pw_gecos.split(",")[0].strip(), Path(pw.pw_dir) / ".face"


def shell():
    """The login shell and its version: "fish 4.9.3"."""
    path = account()[0].pw_shell
    name = os.path.basename(path)
    m = re.search(r"(\d+\.\d+(?:\.\d+)?)", _first_line(path, "--version")) if name in ("fish", "bash", "zsh") else None
    return f"{name} {m.group(1)}" if m else name


def uptime():
    """How long since boot: "12 min", "3 h 12 min", "2 days 3 h"."""
    try:
        s = int(float(read_text("/proc/uptime").split()[0]))
    except (IndexError, ValueError):
        return ""
    d, h, m = s // 86400, s % 86400 // 3600, s % 3600 // 60
    if d:
        return f"{d} day{'s' * (d != 1)} {h} h"
    return f"{h} h {m} min" if h else f"{m} min"


def packages():
    """(installed packages, those from the AUR), or None without pacman."""
    try:
        n = sum(1 for p in Path("/var/lib/pacman/local").iterdir() if p.is_dir())
    except OSError:
        return None
    try:
        r = subprocess.run(["pacman", "-Qmq"], capture_output=True, text=True, timeout=3, stdin=subprocess.DEVNULL)
        aur = len(r.stdout.split())
    except (OSError, subprocess.TimeoutExpired):
        aur = 0
    return n, aur


# ── the hardware ─────────────────────────────────────────

def device():
    """The maker and model, "" when the firmware doesn't say."""
    try:
        dmi = [Path(f"/sys/class/dmi/id/{k}").read_text().strip() for k in ("sys_vendor", "product_name")]
    except OSError:
        return ""
    return " ".join(x for x in dmi if x and "O.E.M" not in x and "System Product" not in x)


def processor():
    """The processor's name without the trademarks and the clock: "Intel Core i7-1165G7"."""
    m = re.search(r"^model name\s*:\s*(.+)$", read_text("/proc/cpuinfo"), re.M)
    return re.sub(r"\(R\)|\(TM\)|\d+(st|nd|rd|th) Gen |CPU |@.*", "", m.group(1)).strip() if m else ""


def gpus():
    """[(name, driver)] for every display controller."""
    gpu = bar_script("gpu")
    out = []
    try:
        devs = sorted(Path("/sys/bus/pci/devices").iterdir())
    except OSError:
        return out
    for dev in devs:
        try:
            if not (dev / "class").read_text().startswith("0x03"):
                continue
            vendor = (dev / "vendor").read_text().strip()[2:]
            ident = (dev / "device").read_text().strip()[2:]
        except OSError:
            continue
        driver = os.path.basename(os.readlink(dev / "driver")) if (dev / "driver").exists() else "no driver"
        if driver == "nvidia" and (ver := re.search(r"\s(\d+\.\d+(?:\.\d+)?)\s",
                                                     read_text("/proc/driver/nvidia/version"))):
            driver += f" {ver.group(1)}"
        name = " ".join(gpu.pci_name(vendor, ident)) if gpu else f"{vendor}:{ident}"
        out.append((name, driver))
    return out


def gib(n):
    return f"{n / 1024 ** 3:.1f} GiB"


def human_bytes(n):
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1000:
            return f"{n:.0f} {unit}" if n >= 100 or unit == "B" else f"{n:.1f} {unit}"
        n /= 1000
    return f"{n:.1f} PB"


def memory():
    """(total, in use, swap) in bytes, or None."""
    info = {}
    try:
        for line in Path("/proc/meminfo").read_text().splitlines():
            k, v = line.split(":", 1)
            info[k] = int(v.split()[0]) * 1024
    except (OSError, ValueError):
        return None
    total = info.get("MemTotal", 0)
    return total, total - info.get("MemAvailable", 0), info.get("SwapTotal", 0)


def disks_of(dev):
    """The whole disks a block device is on: "/dev/nvme0n1p2" → {"nvme0n1"}, and through
    device mapper (LUKS, LVM): "/dev/mapper/root" → the disks under it."""
    name = os.path.basename(os.path.realpath(dev))   # /dev/mapper/root → dm-0
    node = SYS_BLOCK / name
    try:
        under = [p.name for p in (node / "slaves").iterdir()]
    except OSError:   # a partition has no slaves/
        under = []
    if under:
        return set().union(*(disks_of(f"/dev/{u}") for u in under))
    if (node / "partition").exists():
        return {node.resolve().parent.name}   # …/nvme0n1/nvme0n1p2 → nvme0n1
    return {name} if node.exists() else set()


def disks():
    """[(model, size, one mount's use)] for the built-in drives (no card readers or USB
    sticks): one for each mount, so each fits on one line (DESIGN.md → Words)."""
    mounts = {}
    for line in read_text("/proc/self/mounts").splitlines():
        src, mnt = line.split()[:2]
        mnt = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), mnt)   # "\040" = a space in the path
        if src.startswith("/dev/") and mnt not in mounts.values():
            mounts.setdefault(src, mnt)   # first mount point of each partition (btrfs subvolumes share one)
    on = {src: disks_of(src) for src in mounts}
    out = []
    try:
        blocks = sorted(Path("/sys/block").iterdir())
    except OSError:
        return out
    for blk in blocks:
        try:
            if not (blk / "device").exists() or (blk / "removable").read_text().strip() == "1":
                continue
            size = int((blk / "size").read_text()) * 512
            if not size:
                continue
            model = (blk / "device/model").read_text().strip() if (blk / "device/model").exists() else blk.name
            kind = "SSD" if (blk / "queue/rotational").read_text().strip() == "0" else "HDD"
        except (OSError, ValueError):
            continue
        used = []
        for src, mnt in mounts.items():
            if blk.name in on[src]:
                try:
                    st = os.statvfs(mnt)
                    total, free = st.f_blocks * st.f_frsize, st.f_bavail * st.f_frsize
                    used.append(f"{mnt}: {human_bytes(total - free)} of {human_bytes(total)} used")
                except OSError:
                    pass
        out += [(model, f"{human_bytes(size)} {kind}", u) for u in used or ["Not mounted"]]
    return out


def battery():
    """"83% · on battery", "100% · plugged in · full", as the battery drawer says it;
    "" without a battery."""
    bat = bar_script("battery")
    st = bat and bat.state()
    if not st:
        return ""
    sub = bat.look(st)[3]
    return f"{st['cap']}% · {sub[:1].lower()}{sub[1:]}"
