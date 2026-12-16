"""About: the project, and this machine's system and hardware."""
import os
import time

import sysinfo  # tools/sysinfo.py: the facts, which hyppuccin fetch shows too
import updates as U
from panel import S, Gtk, label, vbox

from core import ROOT, account, lead, plural, time_of_day
from source import REPO, current, short, web  # tools/source.py: hyppuccin's own repository, this copy's
from ui import group, link_button, page, row, value

NAME = "hyppuccin"
TAGLINE = "A soft, frosted Hyprland desktop. One rice.toml themes it all."
DEVELOPER, EMAIL = "Eren Öğrül", "eren@posteo.nl"
LOGO = ROOT / "hypr/lock-mug.png"   # the bar's mug, drawn from the theme by plymouth/build.py for the lock screen


def memory():
    """(size, how much is in use and the swap) for the Memory row."""
    m = sysinfo.memory()
    if not m:
        return "?", None
    total, used, swap = m
    return sysinfo.gib(total), f"{sysinfo.gib(used)} in use" + (f" · {sysinfo.gib(swap)} swap" if swap else "")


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
        return "Never", None
    try:
        t = time.mktime(time.strptime(when[:19], "%Y-%m-%dT%H:%M:%S"))
    except ValueError:
        return when, None
    days = int((time.time() - t) // 86400)
    ago = "Today" if days == 0 else "Yesterday" if days == 1 else f"{days} days ago"   # sentence case: it starts the subtitle
    sub = f"{ago} · {plural(count, 'package')}"
    if (cache := U.load()) is not None:   # the bar's last update check
        pending = len(cache["repo"]) + len(cache["aur"])
        sub += f" · {pending} pending" if pending else " · up to date"
    return f"{time.strftime('%-d %b %Y', time.localtime(t))}, {time_of_day(t)}", sub


def about_page(_win):
    # the mark without the boot splash's gradient, which lives only there and on the lock
    # screen (DESIGN.md → Colour): the bar's mug over the name, a title that leads
    logo = Gtk.Image.new_from_file(str(LOGO))
    logo.set_pixel_size(96)   # own size: the About logo, as tall as the lock screen's mug (DESIGN.md → Exceptions)
    head = vbox(logo, label(NAME, "text-large", "bold", "bright", xalign=0.5),
                label(TAGLINE, "subtle", xalign=0.5, wrap=True), spacing=S, halign=Gtk.Align.CENTER)
    head.add_css_class("about-head")
    device = sysinfo.device()
    mem, mem_sub = memory()
    upd, upd_sub = last_upgrade()
    pw, full, _face = account()
    version = sysinfo.version()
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
              row("Operating system", None, value(sysinfo.os_name()), icon="\U000F08C7"),
              row("Kernel", None, value(sysinfo.kernel()), icon="\U000F061A"),
              row("Compositor", None, value(sysinfo.hyprland() or "?"), icon="\U000F0379"),
              row("Last update", upd_sub, value(upd), icon="\U000F06B0")),
        group("Hardware",
              *([row("Device", None, value(device), icon="\U000F0322")] if device else []),
              row("Processor", f"{os.cpu_count()} threads", value(sysinfo.processor() or "?"), icon="\U000F0EE0"),
              *[row("Graphics", f"Driver: {driver}", value(name), icon="\U000F08AE") for name, driver in sysinfo.gpus()],
              row("Memory", mem_sub, value(mem), icon="\U000F035B"),
              *[row("Storage", sub, value(f"{model} · {size}"), icon="\U000F02CA", cut=True)   # a long mount path: cut with …
                for model, size, sub in sysinfo.disks()]),
    )
