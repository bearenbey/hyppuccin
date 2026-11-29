#!/usr/bin/env -S python3 -B
"""Graphics cards: which there are (NVIDIA, AMD, Intel), what they are, and how
they're doing, for Settings → Graphics and the health drawer.

  gpu.py      print every card, its details and its readings

Everything comes from sysfs, except NVIDIA's readings (nvidia-smi). A card that's
powered down (a laptop's dedicated GPU while unused) is never woken to be read:
nvidia-smi would wake it.
"""
import functools
import glob
import json
import os
import re
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

VENDORS = {"0x10de": "NVIDIA", "0x1002": "AMD", "0x8086": "Intel"}


@functools.cache   # names don't change while the system runs
def pci_name(vendor, device):
    """(short vendor, product) for PCI ids like "1002", "747e": ("AMD", "Radeon RX 7700 XT / 7800 XT"),
    from hwdata's pci.ids. Reading it (and /sys) never wakes a sleeping GPU, unlike
    nvidia-smi or lspci."""
    vname = dname = None
    try:
        with open("/usr/share/hwdata/pci.ids", encoding="utf-8", errors="replace") as f:
            for line in f:
                if line.startswith(vendor + "  "):
                    vname = line[len(vendor) + 2:].strip()
                elif vname and line.startswith("\t" + device + "  "):
                    dname = line.strip()[len(device) + 2:]
                    break
                elif vname and line[:1] not in ("\t", "#", ""):
                    break       # past this vendor's devices
    except OSError:
        pass
    vshort = (vname or vendor).split(" Corporation")[0].replace("Advanced Micro Devices, Inc.", "AMD")
    vshort = re.sub(r"\s*\[.*\]$", "", vshort)   # "AMD [AMD/ATI]" → "AMD"
    if dname and (m := re.search(r"\[(.+)\]", dname)):   # "Navi 32 [Radeon RX 7800 XT]" → the product
        dname = m.group(1)
    return vshort, dname or device


def _desktop_cards():
    """The PCI devices driving a screen that's on (Hyprland's monitors)."""
    try:
        on = {m["name"] for m in json.loads(cmd_out("hyprctl", "monitors", "-j") or "[]")}
    except ValueError:
        on = set()
    out = set()
    for conn in glob.glob("/sys/class/drm/card[0-9]*-*"):
        if os.path.basename(conn).split("-", 1)[1] in on:
            out.add(os.path.basename(os.path.realpath(f"{conn}/device/device")))   # connector → card → PCI
    return out


def cards():
    """Every graphics card: [{"pci", "vendor", "name", "driver", "desktop" (drives a
    screen that's on), "asleep" (powered down), "path"}], the desktop's first."""
    desktop = _desktop_cards()
    out = []
    for dev in sorted(glob.glob("/sys/bus/pci/devices/*")):
        if not (read(f"{dev}/class") or "").startswith("0x03"):   # 0x03xxxx: display controllers
            continue
        pci, vendor = os.path.basename(dev), read(f"{dev}/vendor") or ""
        driver = os.path.basename(os.path.realpath(f"{dev}/driver")) if os.path.exists(f"{dev}/driver") else ""
        _, name = pci_name(vendor.removeprefix("0x"), (read(f"{dev}/device") or "").removeprefix("0x"))
        out.append({"pci": pci, "vendor": VENDORS.get(vendor, "Other"), "name": name,
                    "driver": driver, "desktop": pci in desktop,
                    "asleep": read(f"{dev}/power/runtime_status") == "suspended", "path": dev})
    out.sort(key=lambda c: not c["desktop"])
    return out


def _nvidia(fields):
    """nvidia-smi --query-gpu for the first NVIDIA card: {field: value or None}."""
    line = cmd_out("nvidia-smi", f"--query-gpu={','.join(fields)}", "--format=csv,noheader,nounits").strip()
    values = [v.strip() for v in line.splitlines()[0].split(",")] if line else []
    if len(values) != len(fields):
        return {}
    return {f: (None if v in ("[N/A]", "N/A", "[Not Supported]") else v) for f, v in zip(fields, values, strict=True)}


def _num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def _hwmon(card, name):
    """A hwmon reading of the card (temp1_input, power1_average …), or None."""
    for path in glob.glob(f"{card['path']}/hwmon/hwmon*/{name}"):
        return read(path, int)
    return None


def _mesa():
    v = cmd_out("pacman", "-Q", "mesa").split()
    return v[1].split(":")[-1].split("-")[0] if len(v) == 2 else None


_known = {}   # (pci, asleep) → (name, details): what a card is doesn't change meanwhile


def details(card):
    """What the card is: [(label, value)], for the parts this vendor's driver tells.
    Sets card["name"] to the retail name where the driver knows it."""
    key = (card["pci"], card["asleep"])
    if key not in _known:
        _known[key] = _details(dict(card))
    card["name"], info = _known[key]
    return info


def _details(card):
    out = []
    if card["vendor"] == "NVIDIA" and card["driver"] == "nvidia":
        out.append(("Driver", f"NVIDIA {read('/sys/module/nvidia/version') or ''}".strip()))
        if not card["asleep"]:
            n = _nvidia(["name", "memory.total", "vbios_version"])
            if n.get("name"):
                card["name"] = n["name"].removeprefix("NVIDIA ")
            if (mem := _num(n.get("memory.total"))):
                out.append(("Video memory", f"{mem / 1024:.0f} GiB"))
            if n.get("vbios_version"):
                out.append(("VBIOS", n["vbios_version"]))
        modeset = read("/sys/module/nvidia_drm/parameters/modeset")
        out.append(("Kernel modesetting", "on" if modeset == "Y" else "off: Hyprland needs nvidia_drm.modeset=1"))
    elif card["driver"] in ("amdgpu", "i915", "xe", "radeon", "nouveau"):
        mesa = _mesa()
        out.append(("Driver", f"{card['driver']} (kernel {os.uname().release.split('-')[0]})"
                    + (f", Mesa {mesa}" if mesa else "")))
        if (vram := read(f"{card['path']}/mem_info_vram_total", int)):
            out.append(("Video memory", f"{vram / 2**30:.0f} GiB"))
        if (vbios := read(f"{card['path']}/vbios_version")):
            out.append(("VBIOS", vbios))
    else:
        out.append(("Driver", card["driver"] or "none loaded"))
    # what the slot supports (the current speed drops while idle, to save power)
    speed, width = read(f"{card['path']}/max_link_speed"), read(f"{card['path']}/max_link_width")
    gen = {"2.5": "1.0", "5.0": "2.0", "8.0": "3.0", "16.0": "4.0", "32.0": "5.0", "64.0": "6.0"}
    if speed and width and (g := gen.get(speed.split()[0])):
        out.append(("PCIe", f"{g} ×{width}"))
    out.append(("PCI address", card["pci"].removeprefix("0000:")))
    return card["name"], out


def stats(card):
    """How it's doing now: {"util" %, "mem_used"/"mem_total" MiB, "temp" °C, "power" W,
    "clock" MHz}, each None when this card doesn't tell; {} while it's asleep."""
    if card["asleep"]:
        return {}
    if card["driver"] == "nvidia":
        n = _nvidia(["utilization.gpu", "memory.used", "memory.total", "temperature.gpu", "power.draw", "clocks.gr"])
        return {"util": _num(n.get("utilization.gpu")), "mem_used": _num(n.get("memory.used")),
                "mem_total": _num(n.get("memory.total")), "temp": _num(n.get("temperature.gpu")),
                "power": _num(n.get("power.draw")), "clock": _num(n.get("clocks.gr"))}
    p = card["path"]
    used, total = read(f"{p}/mem_info_vram_used", int), read(f"{p}/mem_info_vram_total", int)
    temp = _hwmon(card, "temp1_input")
    power = _hwmon(card, "power1_average") or _hwmon(card, "power1_input")
    clock = None
    for line in (read(f"{p}/pp_dpm_sclk") or "").splitlines():   # AMD: "1: 2100Mhz *" is the current one
        if line.rstrip().endswith("*"):
            clock = _num(re.sub(r"\D", "", line.split(":", 1)[1]))
    drm = sorted(glob.glob(f"{p}/drm/card[0-9]*"))
    if clock is None and drm:                                     # Intel i915
        clock = _num(read(f"{drm[0]}/gt_cur_freq_mhz"))
    return {"util": _num(read(f"{p}/gpu_busy_percent")),
            "mem_used": used / 2**20 if used is not None else None,
            "mem_total": total / 2**20 if total else None,
            "temp": temp / 1000 if temp is not None else None,
            "power": power / 1e6 if power is not None else None, "clock": clock}


def main():
    for c in cards():
        info = details(c)   # may refine the name (nvidia-smi's is the retail one)
        print(f"{c['vendor']} {c['name']}  ({c['driver'] or 'no driver'}"
              f"{', runs the desktop' if c['desktop'] else ''}{', asleep' if c['asleep'] else ''})")
        for k, v in info:
            print(f"  {k:20} {v}")
        for k, v in stats(c).items():
            print(f"  {k:20} {v if v is not None else '—'}")


if __name__ == "__main__":
    main()
