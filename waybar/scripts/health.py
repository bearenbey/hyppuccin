#!/usr/bin/env -S python3 -B
"""Waybar health module: CPU load, memory, temperatures, disks, failed services.
Run by bard.py (every 3 s); `health.py icon|text` prints it once. The readers below
are also healthpanel.py's.

Everything comes from /proc and /sys (no subprocess per update) except the failed
unit count, which is asked from systemd once a minute. The GPU is read only by the
drawer, and only while it is awake: nvidia-smi would wake a sleeping dGPU."""
import glob
import os
import sys
import time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

SIGNAL = 16
ICON = "\U000F05F6"            # heart pulse
ICON_WARN = "\U000F0026"       # alert
CPU_I, MEM_I, TEMP_I, DISK_I, GPU_I = "\U000F0EE0", "\U000F035B", "\U000F050F", "\U000F02CA", "\U000F08AE"

# Thresholds (warning, critical). This i9 HX runs in the 90s under full load by
# design (TjMax 100 °C), so the CPU only warns close to throttling.
CPU_TEMP = (90, 98)
GPU_TEMP = (85, 92)
SSD_TEMP = (70, 80)
MEM_FREE = (15, 5)       # % of RAM still available
SWAP_USED = (50, 85)     # % of swap in use
DISK_USED = (90, 97)     # % used, only for SYSTEM_MOUNTS
# Disks that matter for the system; data disks (/media is full on purpose) are shown
# in the drawer but never raise an alarm.
SYSTEM_MOUNTS = ("/", "/boot", "/home", "/var")
LEVELS = {"ok": 0, "warning": 1, "critical": 2}


def read(path, cast=str):
    try:
        with open(path) as f:
            return cast(f.read().strip())
    except (OSError, ValueError):
        return None


def level(value, limits, below=False):
    """'ok' / 'warning' / 'critical' for a value against (warn, crit)."""
    if value is None:
        return "ok"
    warn, crit = limits
    if below:
        return "critical" if value <= crit else "warning" if value <= warn else "ok"
    return "critical" if value >= crit else "warning" if value >= warn else "ok"


ROLE = {"ok": "teal", "warning": "yellow", "critical": "red"}


# ── CPU ──

def cpu_times():
    """{"cpu": (busy, total), "cpu0": …} jiffies since boot."""
    out = {}
    with open("/proc/stat") as f:
        for line in f:
            if not line.startswith("cpu"):
                break
            name, *vals = line.split()
            vals = [int(v) for v in vals[:8]]
            idle = vals[3] + vals[4]                     # idle + iowait
            out[name] = (sum(vals) - idle, sum(vals))
    return out


def usage(prev, cur):
    """{"cpu": %, "cpu0": %, …} between two cpu_times()."""
    res = {}
    for k, (busy, total) in cur.items():
        pb, pt = prev.get(k, (busy, total))
        res[k] = round(100 * (busy - pb) / (total - pt)) if total > pt else 0
    return res


def cpu_model():
    try:
        with open("/proc/cpuinfo") as f:
            for line in f:
                if line.startswith("model name"):
                    name = line.split(":", 1)[1].strip()
                    for junk in ("(R)", "(TM)", " CPU", "13th Gen ", "12th Gen ", "14th Gen "):
                        name = name.replace(junk, "")
                    return " ".join(name.split())
    except OSError:
        pass
    return ""


def freq_ghz():
    """Average current clock of all threads, in GHz."""
    vals = [read(p, int) for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")]
    vals = [v for v in vals if v]
    return round(sum(vals) / len(vals) / 1e6, 1) if vals else None


def loadavg():
    parts = (read("/proc/loadavg") or "0 0 0").split()
    return tuple(float(p) for p in parts[:3])


def uptime():
    secs = int(float((read("/proc/uptime") or "0").split()[0]))
    d, h, m = secs // 86400, secs // 3600 % 24, secs // 60 % 60
    return f"up {d}d {h}h" if d else f"up {h}h {m:02d}m" if h else f"up {m} min"


# ── Memory ──

def memory():
    """RAM and swap in GiB, plus % available / % swap used."""
    info = {}
    with open("/proc/meminfo") as f:
        for line in f:
            k, v = line.split(":", 1)
            info[k] = int(v.split()[0]) / 1048576           # kB → GiB
    total, avail = info["MemTotal"], info["MemAvailable"]
    st, sf = info.get("SwapTotal", 0), info.get("SwapFree", 0)
    return {
        "total": round(total, 1), "used": round(total - avail, 1), "avail": round(avail, 1),
        "cache": round(info.get("Cached", 0) + info.get("Buffers", 0), 1),
        "avail_pct": round(100 * avail / total) if total else 0,
        "swap_total": round(st, 1), "swap_used": round(st - sf, 1),
        "swap_pct": round(100 * (st - sf) / st) if st else 0,
    }


def pressure(kind):
    """PSI 'some' avg10 for cpu / memory / io: % of time something waited on it."""
    line = (read(f"/proc/pressure/{kind}") or "").splitlines()
    try:
        return float(line[0].split()[1].split("=")[1])
    except (IndexError, ValueError):
        return None


# ── Temperatures ──

def hwmons():
    """{name: [hwmon dirs]} from /sys/class/hwmon (numbers change between boots)."""
    out = {}
    for d in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
        out.setdefault(read(f"{d}/name") or "", []).append(d)
    return out


def _mounts_of(disk):
    """Mount points of a block device and its partitions (nvme0n1 → ['/', '/boot'])."""
    res = []
    try:
        with open("/proc/mounts") as f:
            for line in f:
                dev, mnt = line.split()[:2]
                if dev.startswith(f"/dev/{disk}") and mnt not in res:
                    res.append(mnt)
    except OSError:
        pass
    return res


def temps():
    """[(label, °C, (warn, crit), kind)] for the sensors this machine has."""
    hw = hwmons()
    out = []
    for d in hw.get("coretemp", []):
        cores = []
        pkg = None
        for lab in glob.glob(f"{d}/temp*_label"):
            v = read(lab.replace("_label", "_input"), int)
            if v is None:
                continue
            if read(lab).startswith("Package"):
                pkg = v / 1000
            else:
                cores.append(v / 1000)
        if pkg is not None:
            out.append(("CPU package", round(pkg), CPU_TEMP, "cpu"))
        if cores:
            out.append(("Hottest core", round(max(cores)), CPU_TEMP, "cpu"))
    if not hw.get("coretemp"):
        for d in hw.get("k10temp", []) + hw.get("zenpower", []):
            v = read(f"{d}/temp1_input", int)
            if v is not None:
                out.append(("CPU", round(v / 1000), CPU_TEMP, "cpu"))
    for d in hw.get("nvme", []):
        v = read(f"{d}/temp1_input", int)
        if v is None:
            continue
        ctrl = os.path.basename(os.path.realpath(f"{d}/device"))          # nvme0
        mounts = _mounts_of(f"{ctrl}n1")
        where = ", ".join(m for m in mounts if m != "/boot") or ctrl
        out.append((f"SSD {where}", round(v / 1000), SSD_TEMP, "ssd"))
    ram = [read(f"{d}/temp1_input", int) for d in hw.get("spd5118", []) + hw.get("jc42", [])]
    ram = [v for v in ram if v is not None]
    if ram:
        out.append(("RAM", round(max(ram) / 1000), (85, 95), "ram"))
    for z in glob.glob("/sys/class/thermal/thermal_zone*"):
        if (read(f"{z}/type") or "").startswith("iwlwifi"):
            v = read(f"{z}/temp", int)
            if v and v > 0:
                out.append(("Wi-Fi", round(v / 1000), (80, 95), "wifi"))
    return out


# ── GPU (drawer only) ──

def gpu():
    """NVIDIA dGPU readings, {"asleep": True} while it's powered down, or None."""
    for dev in glob.glob("/sys/bus/pci/devices/*"):
        if read(f"{dev}/vendor") != "0x10de" or not (read(f"{dev}/class") or "").startswith("0x03"):
            continue
        if read(f"{dev}/power/runtime_status") == "suspended":
            return {"asleep": True}
        line = cmd_out("nvidia-smi", "--query-gpu=name,utilization.gpu,memory.used,memory.total,"
                       "temperature.gpu,power.draw", "--format=csv,noheader,nounits").strip()
        try:
            name, util, mu, mt, temp, power = [p.strip() for p in line.splitlines()[0].split(",")]
            num = lambda s: float(s) if s.replace(".", "", 1).isdigit() else None   # noqa: E731
            return {"asleep": False, "name": name.replace("NVIDIA GeForce ", ""),
                    "util": num(util), "mem_used": num(mu), "mem_total": num(mt),
                    "temp": num(temp), "power": num(power)}
        except (ValueError, IndexError):
            return {"asleep": False, "name": "NVIDIA GPU", "error": True}
    return None


# ── Disks ──

def disks():
    """[(mount, used GiB, total GiB, %)] for real block devices, one per filesystem."""
    seen, out = set(), []
    try:
        with open("/proc/mounts") as f:
            lines = f.read().splitlines()
    except OSError:
        return out
    for line in lines:
        dev, mnt, fstype = line.split()[:3]
        if not dev.startswith("/dev/") or dev in seen or fstype in ("squashfs", "iso9660"):
            continue
        mnt = mnt.replace("\\040", " ")
        try:
            s = os.statvfs(mnt)
        except OSError:
            continue
        seen.add(dev)
        total = s.f_blocks * s.f_frsize / 2**30
        used = total - s.f_bavail * s.f_frsize / 2**30
        if total > 0:
            out.append((mnt, round(used, 1), round(total, 1), round(100 * used / total)))
    return sorted(out, key=lambda d: (d[0] not in SYSTEM_MOUNTS, d[0]))


# ── Services ──

def failed_units():
    """(system, user) counts of failed systemd units."""
    def n(*scope):
        v = cmd_out("systemctl", *scope, "show", "--property=NFailedUnits", "--value").strip()
        return int(v) if v.isdigit() else 0
    return n(), n("--user")


def failed_names():
    """Names of failed units, system ones first (user ones end in ' (user)')."""
    names = []
    for scope, suffix in (((), ""), (("--user",), " (user)")):
        for line in cmd_out("systemctl", *scope, "--failed", "--plain", "--no-legend").splitlines():
            if line.split():
                names.append(line.split()[0] + suffix)
    return names


# ── Processes (drawer) ──

class Procs:
    """Top processes by CPU since the previous sample, grouped by name."""

    def __init__(self):
        self.prev, self.prev_total = {}, None
        self.page = os.sysconf("SC_PAGE_SIZE")

    def sample(self, total_jiffies):
        cur = {}
        for pid in os.listdir("/proc"):
            if not pid.isdigit():
                continue
            try:
                with open(f"/proc/{pid}/stat") as f:
                    stat = f.read()
                with open(f"/proc/{pid}/statm") as f:
                    rss = int(f.read().split()[1]) * self.page
            except (OSError, ValueError, IndexError):
                continue
            r = stat.rfind(")")
            name = stat[stat.find("(") + 1:r]
            fields = stat[r + 2:].split()
            cur[int(pid)] = (name, int(fields[11]) + int(fields[12]), rss)   # utime + stime
        groups = {}
        dt = total_jiffies - self.prev_total if self.prev_total else 0
        for pid, (name, t, rss) in cur.items():
            g = groups.setdefault(name, [0.0, 0, 0])
            prev = self.prev.get(pid)
            if dt > 0 and prev and prev[0] == name:
                g[0] += 100 * (t - prev[1]) / dt
            g[1] += rss
            g[2] += 1
        self.prev, self.prev_total = cur, total_jiffies
        return groups


# ── Overall verdict ──

def issues(mem=None, temp_list=(), disk_list=(), failed=(0, 0), gpu_st=None):
    """[(level, text)] worst first. Empty means healthy."""
    out, cpu_done = [], False
    for lab, val, limits, kind in sorted(temp_list, key=lambda t: -t[1]):
        lv = level(val, limits)
        if lv != "ok" and not (kind == "cpu" and cpu_done):   # one line for the CPU
            out.append((lv, f"{lab} at {val} °C"))
            cpu_done = cpu_done or kind == "cpu"
    if gpu_st and not gpu_st.get("asleep") and gpu_st.get("temp") is not None:
        lv = level(gpu_st["temp"], GPU_TEMP)
        if lv != "ok":
            out.append((lv, f"GPU at {gpu_st['temp']:.0f} °C"))
    if mem:
        lv = level(mem["avail_pct"], MEM_FREE, below=True)
        if lv != "ok":
            out.append((lv, f"Only {mem['avail']:.1f} GiB of RAM left"))
        lv = level(mem["swap_pct"], SWAP_USED)
        if mem["swap_total"] and lv != "ok":
            out.append((lv, f"Swap {mem['swap_pct']}% used"))
    for mnt, used, total, pct in disk_list:
        if mnt in SYSTEM_MOUNTS:
            lv = level(pct, DISK_USED)
            if lv != "ok":
                out.append((lv, f"{mnt} is {pct}% full ({total - used:.0f} GiB free)"))
    sysf, userf = failed
    if sysf or userf:
        n = sysf + userf
        out.append(("warning", f"{n} failed service{'s' if n != 1 else ''}"))
    return sorted(out, key=lambda i: -LEVELS[i[0]])


def worst(issue_list):
    return issue_list[0][0] if issue_list else "ok"


# ── Bar ──

def run(show, once=False):
    """bard.py: show(icon, text, class) every 3 s."""
    prev = cpu_times()
    time.sleep(0.5)
    failed, failed_at = (0, 0), 0
    while True:
        cur = cpu_times()
        cpu = usage(prev, cur)["cpu"]
        prev = cur
        if time.monotonic() - failed_at > 60:
            failed, failed_at = failed_units(), time.monotonic()
        mem = memory()
        tl = temps()
        cpu_t = max((t[1] for t in tl if t[3] == "cpu"), default=None)
        lv = worst(issues(mem=mem, temp_list=tl, disk_list=disks(), failed=failed))
        temp = f" · {cpu_t}°" if cpu_t is not None else ""
        show(ICON if lv == "ok" else ICON_WARN, f"{cpu}% · {mem['used']:.1f}G{temp}", lv)
        if once:
            return
        time.sleep(3)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "icon"
    run(lambda *v: emit(mode, *v), once=True)
