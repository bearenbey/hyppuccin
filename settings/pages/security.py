"""Security: the firewall (ufw) and the antivirus (ClamAV).

Both are read from files anyone may read (ufw status itself needs root); every
change runs with sudo in a floating kitty, so the password is asked there."""
import ipaddress
import re
import shlex
import shutil
import time
from contextlib import suppress
from pathlib import Path

from panel import C, GLib, Gtk, label, switch, vbox

from core import HOME, applier, in_popup, read_text, run, service, thousands
from ui import dropdown, embedded, group, main_action, needs, page, pill, row

UFW_CONF, UFW_DEFAULTS = Path("/etc/ufw/ufw.conf"), Path("/etc/default/ufw")
UFW_RULES = (Path("/etc/ufw/user.rules"), Path("/etc/ufw/user6.rules"))
CLAMAV_DB = Path("/var/lib/clamav")
ANYWHERE = ("any", "0.0.0.0/0", "::/0")
POLICY = {"DROP": "deny", "REJECT": "reject", "ACCEPT": "allow"}   # /etc/default/ufw → ufw's words
SHIELD = "\U000F0498"
CLAMD, FRESHCLAM = "clamav-daemon.service", "clamav-freshclam.service"


def as_root(title, cmd, refresh):
    """cmd (argv) with sudo in a floating kitty; refresh() once it's closed."""
    in_popup("rice-popup", title, "sudo " + shlex.join(cmd), on_done=refresh)


# ── the firewall ──

def ufw_rules():
    """Your rules, from the files ufw keeps them in ("### tuple ###" lines: action
    proto dport dst sport src [dapp sapp] direction[_iface] [comment=hex]). A rule
    for any address is in both files (IPv4, IPv6): it's listed once."""
    rules = {}
    for path in UFW_RULES:
        for line in read_text(path).splitlines():
            if not line.startswith("### tuple ###"):
                continue
            body, _, comment = line.removeprefix("### tuple ###").partition(" comment=")
            f = body.split()
            if len(f) not in (7, 9):
                continue
            action, proto, dport, dst, sport, src = f[:6]
            apps = [a.replace("%20", " ") if a != "-" else "" for a in f[6:8]] if len(f) == 9 else ["", ""]
            direction, _, iface = f[-1].partition("_")
            try:
                note = bytes.fromhex(comment.strip()).decode() if comment.strip() else ""
            except ValueError:
                note = ""
            r = {"route": action.startswith("route:"), "action": action.removeprefix("route:"), "proto": proto,
                 "dport": dport, "dst": "any" if dst in ANYWHERE else dst, "sport": sport,
                 "src": "any" if src in ANYWHERE else src, "dapp": apps[0], "sapp": apps[1],
                 "direction": direction, "iface": iface, "comment": note}
            rules.setdefault(tuple(r.items()), r)
    return list(rules.values())


def ufw_rule_args(r):
    """A rule in ufw's own words, as `ufw delete` wants it back:
    allow in [on IFACE] [log] [proto P] from SRC [port P | app A] to DST [port P | app A]."""
    action, _, log = r["action"].partition("_")   # "allow_log" → allow … log
    args = ["route"] if r["route"] else []
    args += [action, r["direction"]]
    if r["iface"] and not r["route"]:
        args += ["on", r["iface"]]
    if log:
        args.append(log)
    if r["proto"] != "any" and not (r["dapp"] or r["sapp"]):
        args += ["proto", r["proto"]]
    args += ["from", r["src"]] + (["app", r["sapp"]] if r["sapp"] else ["port", r["sport"]] if r["sport"] != "any" else [])
    args += ["to", r["dst"]] + (["app", r["dapp"]] if r["dapp"] else ["port", r["dport"]] if r["dport"] != "any" else [])
    return args


def ufw_rule_text(r):
    """(title, subtitle) of a rule in words."""
    what = r["dapp"] or (f"port {r['dport']}" if r["dport"] != "any" else "everything")
    if r["proto"] != "any" and not r["dapp"]:
        what += f" ({r['proto'].upper()})"
    verb = {"allow": "Allow", "deny": "Deny", "reject": "Reject", "limit": "Limit"}.get(r["action"].split("_")[0], r["action"])
    sub = ["Incoming" if r["direction"] == "in" else "Outgoing",
           "from anywhere" if r["src"] == "any" else f"from {r['src']}"]
    if r["dst"] != "any":
        sub.append(f"to {r['dst']}")
    if r["iface"]:
        sub.append(f"on {r['iface']}")
    if r["route"]:
        sub.insert(0, "Routed")
    return f"{verb} {what}", " ".join(sub) + (f" · {r['comment']}" if r["comment"] else "")


def local_network():
    """The network this computer is on ("10.0.0.0/24"), for "only from your local
    network"; a VPN's point-to-point address (a /32) doesn't count."""
    for line in run("ip", "-o", "-4", "addr", "show", "scope", "global").stdout.splitlines():
        m = re.search(r"\binet (\S+)", line)
        if m and not m.group(1).endswith("/32"):
            return str(ipaddress.ip_interface(m.group(1)).network)
    return None


def firewall_get():
    if not shutil.which("ufw"):
        return {"installed": False}
    conf, defaults = read_text(UFW_CONF), read_text(UFW_DEFAULTS)

    def setting(text, key):
        m = re.search(rf'^{key}="?([^"\n]*)"?', text, re.M)
        return m.group(1) if m else ""
    return {"installed": True, "on": setting(conf, "ENABLED") == "yes" and service("ufw")[1],
            "incoming": POLICY.get(setting(defaults, "DEFAULT_INPUT_POLICY"), "deny"),
            "outgoing": POLICY.get(setting(defaults, "DEFAULT_OUTPUT_POLICY"), "allow"),
            "logging": setting(conf, "LOGLEVEL") or "low", "rules": ufw_rules()}


def firewall_build(d, refresh):
    if not d["installed"]:
        return group("Firewall", needs("Firewall", "ufw"))

    def ufw(title, *args):
        as_root(title, ["ufw", *args], refresh)

    def changed(current, title, *args):
        """A dropdown's pick: `ufw ARGS… VALUE…` when it differs from what's set."""
        def pick(v):
            if v != current:
                ufw(title, *[v if a is None else a for a in args])
        return pick
    head = row("Firewall", ("On: incoming connections are " + {"deny": "blocked", "reject": "refused",
                                                                "allow": "let in"}[d["incoming"]]
                            + " unless a rule below allows them") if d["on"] else "Off: nothing is filtered",
               switch(d["on"], lambda on: ufw("Firewall", "--force", "enable") if on else ufw("Firewall", "disable")),
               icon=SHIELD, icon_color=C["green"] if d["on"] else C["red"], active=d["on"], hero=True)
    pick = {"deny": "Blocked", "reject": "Refused (the other side is told)", "allow": "Allowed"}
    rows = [head,
            row("Incoming connections", "Others connecting to this computer",
                dropdown(list(pick), d["incoming"], changed(d["incoming"], "Incoming connections",
                                                            "default", None, "incoming"),
                         names=list(pick.values()), em=18)),
            row("Outgoing connections", "This computer connecting out",
                dropdown(list(pick), d["outgoing"], changed(d["outgoing"], "Outgoing connections",
                                                            "default", None, "outgoing"),
                         names=list(pick.values()), em=18)),
            row("Logging", "Blocked connections in the system log (journalctl -k)",
                dropdown(["off", "low", "medium", "high", "full"], d["logging"],
                         changed(d["logging"], "Firewall logging", "logging", None),
                         names=["Off", "Low", "Medium", "High", "Full"], em=18))]
    rules = []
    for r in d["rules"]:
        title, sub = ufw_rule_text(r)
        rules.append(row(title, sub, pill("Remove", lambda r=r: ufw("Remove a rule", "delete", *ufw_rule_args(r))),
                         icon="\U000F05E1" if r["action"].startswith("allow") else "\U000F015A",
                         icon_color=C["green"] if r["action"].startswith("allow") else C["red"]))
    return vbox(group("Firewall", *rows),
                group(f"Rules ({len(rules)})", *(rules or [label("No rules: only the defaults above apply.", "empty")])))


def allow_port_group(refresh):
    """Let others reach a port on this computer: from anywhere, or only from the local network."""
    port = Gtk.Entry(placeholder_text="Port, e.g. 22 or 6000:6007", width_chars=20)
    state = {"proto": "tcp", "from": "any"}
    net = local_network()
    froms = ["any"] + ([net] if net else [])

    def allow():
        p = port.get_text().strip()
        if not re.fullmatch(r"\d{1,5}(:\d{1,5})?", p) or not all(0 < int(x) < 65536 for x in p.split(":")):
            applier.show("A port is a number from 1 to 65535 (or a range like 6000:6007)", "bad")
            return
        if ":" in p and state["proto"] == "both":
            applier.show("A port range needs TCP or UDP, not both", "bad")
            return
        args = ["allow", "from", state["from"], "to", "any", "port", p]
        if state["proto"] != "both":
            args += ["proto", state["proto"]]
        as_root("Allow a port", ["ufw", *args], refresh)
        port.set_text("")
    port.connect("activate", lambda _e: allow())   # Enter allows it
    return group("Allow a port",
                 row("Port", "Lets others reach a game, a share or SSH here", port,
                     dropdown(["tcp", "udp", "both"], "tcp", lambda v: state.update(proto=v),
                              names=["TCP", "UDP", "TCP and UDP"], em=10)),
                 row("From", "Local network only is safer",
                     dropdown(froms, "any", lambda v: state.update({"from": v}),
                              names=["Anywhere"] + ([f"Your local network ({net})"] if net else []), em=22),
                     main_action("Allow", allow)))


# ── the antivirus ──

def clamav_databases():
    """[(name, version, built, signatures)] from the signature files' own headers."""
    out = []
    for name in ("daily", "main", "bytecode"):
        for ext in ("cld", "cvd"):   # .cld: updated in place, .cvd: as downloaded
            try:
                with open(CLAMAV_DB / f"{name}.{ext}", "rb") as f:
                    head = f.read(512).decode("ascii", "replace")
            except OSError:
                continue
            parts = head.split(":")
            if parts[0] == "ClamAV-VDB" and len(parts) > 3 and parts[2].isdigit():
                out.append((name, int(parts[2]), parts[1].split(" ", 3)[:3], int(parts[3])))
                break
    return out


def antivirus_get():
    if not shutil.which("clamscan"):
        return {"installed": False}
    dbs = clamav_databases()
    try:
        updated = max(p.stat().st_mtime for p in CLAMAV_DB.glob("*.c[lv]d"))
    except (OSError, ValueError):
        updated = None
    return {"installed": True, "dbs": dbs, "updated": updated,
            "freshclam": service(FRESHCLAM), "clamd": service(CLAMD)}


def antivirus_build(d, refresh):
    if not d["installed"]:
        return group("Antivirus", needs("Antivirus", "clamav"))

    def toggle(unit):
        return lambda on: as_root("Antivirus", ["systemctl", "enable" if on else "disable", "--now", unit], refresh)
    if d["updated"]:
        days = (time.time() - d["updated"]) / 86400
        age = "today" if days < 1 else "yesterday" if days < 2 else f"{days:.0f} days ago"
        stale = days > 3
    else:
        age, stale = "never", True
    sigs = sum(n for *_, n in d["dbs"])
    versions = " · ".join(f"{name} {v}" for name, v, *_ in d["dbs"]) or "none"
    head = row("Virus signatures", f"{versions} · {thousands(sigs)} signatures · updated {age}",
               pill("Update now", lambda: as_root("Update virus signatures", ["freshclam"], refresh)),
               icon=SHIELD, icon_color=C["yellow"] if stale else C["green"], active=not stale, hero=True)
    return group("Antivirus",
                 head,
                 row("Automatic updates", "freshclam checks for new signatures through the day",
                     switch(d["freshclam"][1], toggle(FRESHCLAM))),
                 row("Scanner daemon", "Keeps the signatures in memory (about 1 GB) so scans start at once",
                     switch(d["clamd"][1], toggle(CLAMD))))


def scan_group(win, clamd_running):
    """Scan a folder with ClamAV; the results stay in the terminal it opens."""
    def scan(folder):
        cmd = (["clamdscan", "--multiscan", "--fdpass", "-i", "--", folder] if clamd_running()
               else ["clamscan", "-r", "-i", "--", folder])
        in_popup("rice-popup", "Virus scan", shlex.join(cmd) + f"; echo; echo {shlex.quote('Scanned ' + folder)}")

    def choose():
        dialog = Gtk.FileDialog(title="Choose a folder to scan")

        def picked(d, result):
            with suppress(GLib.Error):   # cancelled
                scan(d.select_folder_finish(result).get_path())
        dialog.select_folder(win, None, picked)
    downloads = GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_DOWNLOAD) or str(HOME / "Downloads")
    return group("Scan",
                 row("Scan a folder", "Only infected files are listed; nothing is deleted or moved",
                     pill("Downloads", lambda: scan(downloads)), pill("Choose…", choose)))


def security_page(win):
    fw = embedded(firewall_get, lambda d: firewall_build(d, lambda: fw.refresh(force=True)), 5000)
    av = embedded(antivirus_get, lambda d: antivirus_build(d, lambda: av.refresh(force=True)), 5000)
    parts = [fw]
    if shutil.which("ufw"):
        parts.append(allow_port_group(lambda: fw.refresh(force=True)))
    parts.append(av)
    if shutil.which("clamscan"):
        parts.append(scan_group(win, lambda: service(CLAMD)[1]))
    return page("Security", "The firewall (ufw) and the antivirus (ClamAV). Changes ask for your password "
                "in a terminal window.", *parts)
