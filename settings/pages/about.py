"""About: the project, and this machine's system and hardware."""
import os
import re
import time
from pathlib import Path

import gpu as G
import updates as U
from panel import S, Gtk, label, vbox

from core import ROOT, account, first_line, lead, plural, read_text, time_of_day
from source import REPO, current, short, web  # tools/source.py: hyppuccin's own repository, this copy's
from ui import group, link_button, page, row, value

NAME = "hyppuccin"
TAGLINE = "A soft, frosted Hyprland desktop. One rice.toml themes it all."
DEVELOPER, EMAIL = "Eren Öğrül", "eren@posteo.nl"
LOGO = ROOT / "plymouth/rice/logo.png"   # drawn from the theme by plymouth/build.py
VERSION = ROOT / "VERSION"   # the desktop's version (1.7, 2.1 …): `hyppuccin update` brings the next one


def gpus():
    """[(name, detail)] for every display controller."""
    out = []
    for dev in sorted(Path("/sys/bus/pci/devices").iterdir()):
        try:
            if not (dev / "class").read_text().startswith("0x03"):
                continue
            vendor = (dev / "vendor").read_text().strip()[2:]
            device = (dev / "device").read_text().strip()[2:]
        except OSError:
            continue
        driver = os.path.basename(os.readlink(dev / "driver")) if (dev / "driver").exists() else "no driver"
        if driver == "nvidia" and (ver := re.search(r"\s(\d+\.\d+(?:\.\d+)?)\s",
                                                     read_text("/proc/driver/nvidia/version"))):
            driver += f" {ver.group(1)}"
        out.append((" ".join(G.pci_name(vendor, device)), f"Driver: {driver}"))
    return out


def gib(n):
    return f"{n / 1024 ** 3:.1f} GiB"


def human_bytes(n):
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1000:
            return f"{n:.0f} {unit}" if n >= 100 or unit == "B" else f"{n:.1f} {unit}"
        n /= 1000
    return f"{n:.1f} PB"


SYS_BLOCK = Path("/sys/class/block")   # every block device: disks, partitions, dm-N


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
    sticks): a row per mount, so each subtitle fits on one line (DESIGN.md → Words)."""
    mounts = {}
    for line in read_text("/proc/self/mounts").splitlines():
        src, mnt = line.split()[:2]
        mnt = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), mnt)   # "\040" = a space in the path
        if src.startswith("/dev/") and mnt not in mounts.values():
            mounts.setdefault(src, mnt)   # first mount point of each partition (btrfs subvolumes share one)
    on = {src: disks_of(src) for src in mounts}
    out = []
    for blk in sorted(Path("/sys/block").iterdir()):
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


def memory():
    info = {}
    try:
        for line in Path("/proc/meminfo").read_text().splitlines():
            k, v = line.split(":", 1)
            info[k] = int(v.split()[0]) * 1024
    except (OSError, ValueError):
        return "?", None
    total, avail = info.get("MemTotal", 0), info.get("MemAvailable", 0)
    swap = info.get("SwapTotal", 0)
    sub = f"{gib(total - avail)} in use" + (f" · {gib(swap)} swap" if swap else "")
    return gib(total), sub


def last_upgrade():
    """(when, detail) of the last pacman upgrade that changed packages, from pacman.log."""
    when, count = None, 0
    try:
        with open("/var/log/pacman.log", errors="replace") as f:
            for line in f:
                if "] [ALPM] upgraded " in line:
                    stamp = line[1:line.index("]")]
                    if stamp[:16] != (when or "")[:16]:     # a new transaction (minute resolution)
                        count = 0
                    when, count = stamp, count + 1
    except OSError:
        return "?", None
    if not when:
        return "never", None
    try:
        t = time.mktime(time.strptime(when[:19], "%Y-%m-%dT%H:%M:%S"))
    except ValueError:
        return when, None
    days = int((time.time() - t) // 86400)
    ago = "today" if days == 0 else "yesterday" if days == 1 else f"{days} days ago"
    sub = f"{ago} · {plural(count, 'package')}"
    if (cache := U.load()) is not None:   # the bar's last update check
        pending = len(cache["repo"]) + len(cache["aur"])
        sub += f" · {pending} pending" if pending else " · up to date"
    return f"{time.strftime('%-d %b %Y', time.localtime(t))}, {time_of_day(t)}", sub


def about_page(_win):
    logo = Gtk.Picture.new_for_filename(str(LOGO))
    logo.set_can_shrink(True)
    logo.set_content_fit(Gtk.ContentFit.CONTAIN)
    logo.set_size_request(240, 180)   # the logo picture's own size (DESIGN.md → Exceptions)
    head = vbox(logo, label(TAGLINE, "subtle", xalign=0.5, wrap=True), spacing=S, halign=Gtk.Align.CENTER)
    head.add_css_class("about-head")
    m = re.search(r'^PRETTY_NAME="?([^"\n]+)', read_text("/etc/os-release"), re.M)
    os_name = m.group(1) if m else "Linux"
    hypr = first_line("hyprctl", "version").removesuffix(".").split(" built")[0]
    m = re.search(r"^model name\s*:\s*(.+)$", read_text("/proc/cpuinfo"), re.M)
    cpu = re.sub(r"\(R\)|\(TM\)|\d+(st|nd|rd|th) Gen |CPU |@.*", "", m.group(1)).strip() if m else "?"
    try:
        dmi = [Path(f"/sys/class/dmi/id/{k}").read_text().strip() for k in ("sys_vendor", "product_name")]
        device = " ".join(x for x in dmi if x and "O.E.M" not in x and "System Product" not in x)
    except OSError:
        device = ""
    mem, mem_sub = memory()
    upd, upd_sub = last_upgrade()
    pw, full, _face = account()
    version = read_text(VERSION).strip()
    src = current(ROOT)   # where this copy updates from (hyppuccin source): a fork's, a spin's, or hyppuccin's
    repo = src[1] if src else REPO
    return page(
        "About", "This desktop, and the system and hardware it runs on.",
        head,
        group("Project",
              row("Desktop", "Updated with hyppuccin update", value(f"{NAME} {version}".strip()), icon="\U000F0176"),
              row("Source code", "Dotfiles, install script and this app",
                  link_button(short(repo), web(repo)) if web(repo) else value(short(repo)), icon="\U000F02A4"),
              row("Theme", None, value(lead()["theme"]), icon="\U000F03D8"),
              row("Licence", None, value("MIT"), icon="\U000F0219")),
        group("Developer",
              row(DEVELOPER, None, link_button(EMAIL, f"mailto:{EMAIL}"), icon="\U000F0004")),
        group("System",
              row("User", None, value(f"{full} ({pw.pw_name})" if full else pw.pw_name), icon="\U000F0009"),
              row("Operating system", None, value(os_name), icon="\U000F08C7"),
              row("Kernel", None, value(os.uname().release), icon="\U000F061A"),
              row("Compositor", None, value(hypr), icon="\U000F0379"),
              row("Last update", upd_sub, value(upd), icon="\U000F06B0")),
        group("Hardware",
              *([row("Device", None, value(device), icon="\U000F0322")] if device else []),
              row("Processor", f"{os.cpu_count()} threads", value(cpu), icon="\U000F0EE0"),
              *[row("Graphics", sub, value(name), icon="\U000F08AE") for name, sub in gpus()],
              row("Memory", mem_sub, value(mem), icon="\U000F035B"),
              *[row("Storage", sub, value(f"{model} · {size}"), icon="\U000F02CA", cut=True)   # a long mount path: cut with …
                for model, size, sub in disks()]),
    )
