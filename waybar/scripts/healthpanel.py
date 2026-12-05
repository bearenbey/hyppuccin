#!/usr/bin/env -S python3 -B
"""Health drawer: CPU, memory, GPU, temperatures, disks, top processes, failed services.
Opened by clicking the bar's health item; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (run_live, header, section, hero, kv, vbox, hbox, meter, button, item,
                   item_list, footer, popup, Gtk, C, RADIUS, SIZE, XXS, XS, XL)

import math
import shlex
import time
from pathlib import Path
import health as H

TERM_SH = Path(__file__).resolve().parents[2] / "tools/term.sh"   # the pop-ups' closing line

_prev = {"cpu": H.cpu_times()}
_procs = H.Procs()
_procs.sample(_prev["cpu"]["cpu"][1])
_failed = {"at": -1e9, "names": []}


def get():
    cur = H.cpu_times()
    use = H.usage(_prev["cpu"], cur)
    _prev["cpu"] = cur
    groups = _procs.sample(cur["cpu"][1])
    if time.monotonic() - _failed["at"] > 15:
        _failed.update(at=time.monotonic(), names=H.failed_names())
    names = _failed["names"]
    mem = H.memory()
    temps = H.temps()
    gpu = H.gpu()
    disks = H.disks()
    nfail = (sum(not n.endswith("(user)") for n in names), sum(n.endswith("(user)") for n in names))
    top = sorted(groups.items(), key=lambda g: (-g[1][0], -g[1][1]))[:6]
    return {
        "cpu": use["cpu"],
        "threads": [use[k] for k in sorted((k for k in use if k != "cpu"), key=lambda k: int(k[3:]))],
        "load": H.loadavg(), "freq": H.freq_ghz(), "model": H.cpu_model(), "up": H.uptime(),
        "psi": {k: H.pressure(k) for k in ("cpu", "memory", "io")},
        "mem": mem, "temps": temps, "gpu": gpu, "disks": disks, "failed": names,
        "top": [(n, round(g[0], 1), round(g[1] / 2**30, 1), g[2]) for n, g in top],
        "issues": H.issues(mem=mem, temp_list=temps, disk_list=disks, failed=nfail, gpu_st=gpu),
    }


def pct_role(p, warn=70, crit=90):
    return "red" if p >= crit else "yellow" if p >= warn else "teal"


def status(role):
    """A value's colour: yellow or red for a status; a value that's fine stays plain
    (bright), as teal is for icons and captions (DESIGN.md → Colour)."""
    return C[role] if role != "teal" else None


def tcolor(val, limits):
    return status(H.ROLE[H.level(val, limits)]) if val is not None else C["muted"]


CSS = f"""
.cores {{ margin: {XS}px 0; }}
"""


def _rgb(hexcol):
    h = hexcol.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def rounded(cr, x, y, w, h, r):
    """A rectangle with corners of radius r (cairo has no such shape)."""
    cr.new_sub_path()
    cr.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    cr.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    cr.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    cr.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    cr.close_path()


def cores(threads):
    """One thin vertical bar per CPU thread (drawn, so 32 of them fit in a column)."""
    area = Gtk.DrawingArea(content_height=SIZE["control"], hexpand=True)
    area.add_css_class("cores")
    trough = _rgb(C["border"])

    def draw(_a, cr, w, h):
        n = len(threads) or 1
        gap = XXS   # between the bars, like rows of a list
        bw = max(1.0, (w - gap * (n - 1)) / n)
        r = min(RADIUS, bw / 2)   # the one radius, as far as a thin bar allows
        for i, u in enumerate(threads):
            x = i * (bw + gap)
            cr.set_source_rgb(*trough)
            rounded(cr, x, 0, bw, h, r)
            cr.fill()
            fill = max(1.0, h * u / 100) if u > 0 else 0
            if fill:
                cr.set_source_rgb(*_rgb(C[pct_role(u, 60, 90)]))
                rounded(cr, x, h - fill, bw, fill, min(r, fill / 2))
                cr.fill()
    area.set_draw_func(draw)
    return area


def processor(d):
    cpu, psi = d["cpu"], d["psi"]["cpu"]
    l1, l5, l15 = d["load"]
    return [section("Processor"),
            kv("Usage", f"{cpu}%  of {len(d['threads'])} threads", status(pct_role(cpu)), mono=True),
            cores(d["threads"]),
            kv("Load 1 / 5 / 15 min", f"{l1:.1f}  {l5:.1f}  {l15:.1f}", mono=True),
            kv("Clock (average)", f"{d['freq']:.1f} GHz", mono=True) if d["freq"] else None,
            kv("Waiting for CPU", f"{psi:.0f}% of the time", status(pct_role(psi, 20, 50)) if psi >= 1 else None,
               mono=True)
            if psi is not None else None]


def memory(d):
    m, psi = d["mem"], d["psi"]["memory"]
    used_pct = 100 - m["avail_pct"]
    return [section("Memory"),
            kv("In use", f"{m['used']:.1f} / {m['total']:.0f} GiB", status(pct_role(used_pct, 85, 95)), mono=True),
            meter(used_pct / 100, pct_role(used_pct, 85, 95)),
            kv("Available", f"{m['avail']:.1f} GiB  ({m['cache']:.1f} GiB cache)", mono=True),
            kv("Swap", f"{m['swap_used']:.1f} / {m['swap_total']:.0f} GiB",
               status(pct_role(m["swap_pct"], *H.SWAP_USED)) if m["swap_used"] >= 0.1 else None, mono=True)
            if m["swap_total"] else None,
            kv("Stalled on memory", f"{psi:.0f}% of the time", C["yellow"], mono=True) if psi is not None and psi >= 1 else None]


def graphics(g):
    if not g:
        return []
    if g.get("asleep"):
        return [section("Graphics"), kv(g["name"], "Asleep (powered down)", C["muted"])]
    if g.get("error"):
        return [section("Graphics"), kv(g["name"], "No reading from its driver", C["muted"])]
    out = [section("Graphics"),
           kv(g["name"], f"{g['util']:.0f}% busy" if g["util"] is not None else "—", status(pct_role(g["util"] or 0)),
              mono=True)]
    if g["mem_total"]:
        out += [kv("Video memory", f"{g['mem_used'] / 1024:.1f} / {g['mem_total'] / 1024:.0f} GiB", mono=True),
                meter(g["mem_used"] / g["mem_total"], pct_role(100 * g["mem_used"] / g["mem_total"]))]
    if g["temp"] is not None:
        out.append(kv("Temperature", f"{g['temp']:.0f} °C", tcolor(g["temp"], H.GPU_TEMP), mono=True))
    if g["power"] is not None:
        out.append(kv("Power draw", f"{g['power']:.0f} W", mono=True))
    return out


def temperatures(d):
    if not d["temps"]:
        return []
    return [section("Temperatures"), *(kv(lab, f"{val} °C", tcolor(val, limits), mono=True) for lab, val, limits, _k in d["temps"])]


def disks(d):
    out = [section("Disks")]
    for mnt, used, total, pct in d["disks"]:
        sysdisk = mnt in H.SYSTEM_MOUNTS
        role = H.ROLE[H.level(pct, H.DISK_USED)] if sysdisk else "teal"
        size = f"{total / 1024:.1f} TiB" if total >= 1024 else f"{total:.0f} GiB"
        out += [kv(mnt, f"{pct}%  of {size}  ·  {total - used:.0f} GiB free",
                   C[role] if sysdisk and role != "teal" else None),
                meter(pct / 100, role)]
    return out


def busiest(d):
    return [section("Busiest programs"),
            *(kv(f"{name}  ×{n}" if n > 1 else name, f"{cpu_p:.0f}% CPU  ·  {mem_g:.1f} GiB",
                 status(pct_role(cpu_p, 25, 60)) if cpu_p >= 25 else None, mono=True)
              for name, cpu_p, mem_g, n in d["top"])]


def build(d):
    lv = H.worst(d["issues"])
    if d["issues"]:
        n = len(d["issues"])
        big, sub = ("Attention" if lv == "warning" else "Trouble"), f"{n} thing{'s' if n > 1 else ''} to look at"
    else:
        big, sub = "All good", d["model"]
    box = vbox(header(H.ICON, "Health", d["up"]))
    box.append(hero(big, sub, status(H.ROLE[lv])))
    if d["issues"]:
        box.append(item_list([item(H.ICON_WARN, text, icon_color=C[H.ROLE[level]]) for level, text in d["issues"]]))

    left = vbox(*processor(d), *memory(d), *graphics(d["gpu"]))
    right = vbox(*temperatures(d), *disks(d), *busiest(d))
    box.append(hbox(left, right, spacing=XL, homogeneous=True))

    box.append(section("Services"))
    if d["failed"]:
        box.append(item_list([item(H.ICON_WARN, n, "Failed", icon_color=C["yellow"]) for n in d["failed"]]))
    else:
        box.append(kv("systemd", "No failed services", C["green"]))

    failed = [button("Failed services", lambda: popup(
        "healthlog", "Failed services", "bash", "-c",
        f". {shlex.quote(str(TERM_SH))}; systemctl --failed; systemctl --user --failed; "
        "echo; note 'Press any key to close'; read -rsn1"))] if d["failed"] else []
    box.append(footer(   # the footer's flat buttons: the drawer's rare actions
        button("btop", lambda: popup("sysmon", "System monitor", "btop")),
        # journalctl's own pager (less -F) quits when the log fits on one screen, and with
        # no errors it doesn't page at all: either way the pop-up closed before it showed.
        # Piped, less stays open, at the end, until q.
        button("Errors this boot", lambda: popup(
            "healthlog", "Errors this boot", "bash", "-c",
            "SYSTEMD_COLORS=1 journalctl -b -p 3 --no-hostname --no-pager | less -RSXMK~ +G")),
        right=failed))
    return box


if __name__ == "__main__":
    run_live(get, build, 2000, 2 * SIZE["drawer"], CSS)   # a wide drawer: two drawers wide
