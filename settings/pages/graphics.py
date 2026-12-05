"""Graphics: every graphics card (waybar/scripts/gpu.py) and what can be set for them."""
import functools
import re
import shutil
from pathlib import Path

import gpu as G
from panel import C, in_terminal, switch, vbox

from core import in_popup, lead, live_refresh, run, save, unit_active
from ui import empty, group, live_page, needs, pill, row, value

GPU_ICON = "\U000F08AE"
NVIDIA_VAAPI = Path("/usr/lib/dri/nvidia_drv_video.so")   # libva-nvidia-driver
POWERD = Path("/usr/lib/systemd/system/nvidia-powerd.service")


@functools.cache   # the VA-API driver doesn't change while the app runs
def vaapi_driver():
    """The video decoding driver apps get (vainfo), or None."""
    m = re.search(r"Driver version:\s*(.+)", run("vainfo", timeout=10).stdout)
    return m.group(1).strip() if m else None


def graphics_get():
    cards = G.cards()
    for c in cards:
        c["info"], c["now"] = G.details(c), G.stats(c)
    nvidia = any(c["driver"] == "nvidia" for c in cards)
    # decoding is a switch when NVIDIA runs the desktop (hyprland.lua sets its variables only
    # then) and libva-nvidia-driver is installed; vainfo isn't needed for it
    nvidia_vaapi = any(c["desktop"] and c["driver"] == "nvidia" for c in cards) and NVIDIA_VAAPI.exists()
    return {"cards": cards, "nvidia": nvidia, "nvidia_vaapi": nvidia_vaapi,
            "vaapi_driver": None if nvidia_vaapi else vaapi_driver(),   # here, off the main thread
            "video_decoding": lead().get("graphics", {}).get("video_decoding", True),
            "powerd": unit_active("nvidia-powerd") if nvidia and POWERD.exists() else None}


def card_group(c):
    """One card: what it is and, while it's awake, how it's doing."""
    state = ("runs the desktop" if c["desktop"] else
             "asleep: powered down while nothing uses it" if c["asleep"] else "not driving a screen")
    n = c["now"]
    rows = [row(c["name"], f"{c['vendor']} · {state}", icon=GPU_ICON,
                icon_color=C["teal"] if c["desktop"] else None, active=c["desktop"], hero=True)]
    if n.get("util") is not None:
        rows.append(row("Load", None, value(f"{n['util']:.0f}%", mono=True)))
    if n.get("mem_total"):
        used, total = (n["mem_used"] or 0) / 1024, n["mem_total"] / 1024
        rows.append(row("Video memory", None, value(f"{used:.1f} of {total:.0f} GiB in use", mono=True)))
    if n.get("temp") is not None:
        rows.append(row("Temperature", None, value(f"{n['temp']:.0f} °C", C["yellow"] if n["temp"] >= 85 else None, mono=True)))
    if n.get("power") is not None:
        rows.append(row("Power", None, value(f"{n['power']:.0f} W", mono=True)))
    if n.get("clock") is not None:
        rows.append(row("Clock", None, value(f"{n['clock']:.0f} MHz", mono=True)))
    # the total is in the live line above while the card is awake
    rows += [row(k, None, value(v)) for k, v in c["info"] if not (k == "Video memory" and n.get("mem_total"))]
    return group(c["vendor"], *rows)


def graphics_options(d):
    """What can be set for these cards: video decoding, Dynamic Boost, watching it live
    (with nvtop, when it's installed)."""
    rows = []
    if d["nvidia_vaapi"]:
        rows.append(row("Hardware video decoding",
                        "Apps decode video on the GPU. If it stutters, turn it off and restart the app",
                        switch(d["video_decoding"], lambda on: save("graphics", "video_decoding", on))))
    elif not shutil.which("vainfo"):   # what tells which driver apps get
        rows.append(needs("Hardware video decoding", "libva-utils", "Mesa does it for AMD and Intel. "))
    else:
        rows.append(row("Hardware video decoding", "VA-API: Mesa does it for AMD and Intel by itself",
                        value(d["vaapi_driver"] or "No VA-API driver found")))
    if d["powerd"] is not None:
        def boost(on):
            verb = "enable" if on else "disable"
            in_popup("rice-popup", "Dynamic Boost", f"sudo systemctl {verb} --now nvidia-powerd",
                     on_done=lambda: live_refresh(force=True))
        rows.append(row("Dynamic Boost", "Spare CPU power for the GPU (nvidia-powerd). Asks for your password",
                        switch(d["powerd"], boost)))
    if shutil.which("nvtop"):
        rows.append(row("Watch it live", "Load, memory, temperature and the apps using it (nvtop)",
                        pill("Open", lambda: in_terminal("nvtop"))))
    env = (["__GLX_VENDOR_LIBRARY_NAME=nvidia"] + (["LIBVA_DRIVER_NAME=nvidia", "NVD_BACKEND=direct"]
                                                    if d["video_decoding"] else ["LIBVA_DRIVER_NAME="])
           if any(c["desktop"] and c["driver"] == "nvidia" for c in d["cards"]) else [])
    rows.append(row("Set for apps", " · ".join(env) if env else "Nothing: Mesa finds its own way",
                    cut=True))   # by hyprland.lua; the variables as they are, cut with … when they don't fit
    return group("Options", *rows)


def graphics_build(d):
    if not d["cards"]:
        return vbox(empty("No graphics card found on the PCI bus."))
    return vbox(*[card_group(c) for c in d["cards"]], graphics_options(d))


graphics_page = live_page("Graphics", "Your graphics card: what it is, how it's doing, and its settings.",
                          graphics_get, graphics_build, 2000)
