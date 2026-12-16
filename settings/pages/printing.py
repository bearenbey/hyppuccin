"""Printing: printers through CUPS (only when it's installed: ./install.sh --with-printing)."""
import re
import urllib.parse
from pathlib import Path

from panel import C, S, Gtk, background, hbox, vbox

from core import in_popup, last_line, later, plural, run
from ui import WARN, clear, confirm_button, group, link_button, main_action, message, page, pill, row

PRINT_INSTALLED = Path("/usr/bin/lpadmin").exists()
PRINTER_ICON = "\U000F042A"


def printers():
    """{'ok': bool, 'error': str, 'printers': [{name, uri, state}], 'default': str, 'jobs': [str]}"""
    out = {"ok": True, "error": "", "printers": [], "default": "", "jobs": []}
    r = run("lpstat", "-v", timeout=10)
    if (err := r.stderr.strip()) and "No destinations" not in err:
        return {**out, "ok": False, "error": err}
    states = {}
    for line in run("lpstat", "-p", timeout=10).stdout.splitlines():
        if (m := re.match(r"printer (\S+) (?:is )?(.*?)(?:\.\s|$)", line)):
            states[m[1]] = m[2]
    for line in r.stdout.splitlines():
        if (m := re.match(r"device for (\S+): (\S+)", line)):
            out["printers"].append({"name": m[1], "uri": m[2], "state": states.get(m[1], "")})
    d = run("lpstat", "-d", timeout=10).stdout
    out["default"] = d.split(":", 1)[1].strip() if "destination:" in d else ""
    out["jobs"] = [ln.split()[0] for ln in run("lpstat", "-o", timeout=10).stdout.splitlines() if ln.strip()]
    return out


def printer_name(uri):
    """dnssd://HP%20LaserJet%20M110._ipp._tcp.local/?uuid=… → HP-LaserJet-M110"""
    host = urllib.parse.unquote(uri.split("://", 1)[-1].split("/", 1)[0].split("._", 1)[0])
    return re.sub(r"[^A-Za-z0-9_-]+", "-", host).strip("-")[:60] or "Printer"


def printing_page(_win):
    holder, found = vbox(), vbox()
    msg, say = message(xalign=0)

    def act(cmd, done_text):
        """Run a CUPS command in the background, report how it went, show the new state."""
        def work():
            later(acted, run(*cmd, timeout=60), done_text)
        background(work)

    def acted(r, done_text):
        if r.returncode:
            why = ((r.stderr or r.stdout).strip() or "no reason given").rstrip(".")
            say(f"CUPS couldn't do it: {why}. Check that the printer is on. The details are at localhost:631.",
                bad=True)
        else:
            say(done_text)
        refresh()

    def refresh():
        background(lambda: later(draw, printers()))

    def draw(d):
        clear(holder)
        if not d["ok"]:
            holder.append(group("Printing service", row(
                "Printing is off", d["error"],
                pill("Start it", lambda: in_popup("rice-popup", "Start printing",
                                                  "sudo systemctl enable --now cups.socket avahi-daemon.service",
                                                  on_done=refresh)),
                icon=WARN, icon_color=C["yellow"])))
            return
        rows = []
        for p in d["printers"]:
            n, is_def = p["name"], p["name"] == d["default"]
            state = p["state"] or "?"
            rows.append(row(n, f"{state[:1].upper()}{state[1:]} · {p['uri']}",   # sentence case: "Idle · ipp://…"
                            pill("Default", lambda n=n: act(["lpoptions", "-d", n], f"\U000F012C  {n} is the default."),
                                 on=is_def),
                            pill("Test page", lambda n=n: act(
                                ["lp", "-d", n, "/usr/share/cups/data/testprint"], f"\U000F012C  Test page sent to {n}.")),
                            confirm_button("Remove", lambda n=n: act(["lpadmin", "-x", n], f"\U000F012C  Removed {n}.")),
                            icon=PRINTER_ICON))
        holder.append(group(f"Printers ({len(rows)})", *rows) if rows else
                      group("Printers", row("No printers yet", "Search the network below, or add one by its address")))
        jobs = d["jobs"]
        holder.append(group("Print queue", row(
            f"{plural(len(jobs), 'job')} waiting" if jobs else "Nothing waiting",
            ", ".join(jobs[:6]) or None,
            confirm_button("Cancel all", lambda: act(["cancel", "-a"], "\U000F012C  Queue cleared.")) if jobs else None)))

    def search():
        say("Searching the network and USB… (this takes about 15 s)", tone="muted")
        clear(found)

        def work():
            later(show_found, run("lpinfo", "-v", "--include-schemes", "dnssd,ipp,ipps,usb", "--timeout", "12",
                                  timeout=40))
        background(work)

    def show_found(r):
        # "network dnssd://…" for a printer found; a backend on its own is just "network ipp"
        uris = [ln.split(None, 1)[1] for ln in r.stdout.splitlines() if ln.split(None, 1)[1:] and "://" in ln]
        if r.returncode and not uris:
            say(f"The search failed: {last_line(r)}. Try again, or add the printer by its address.", bad=True)
            return
        if uris:
            say(f"Found {plural(len(uris), 'printer')}.")
        else:
            say("No printers found. Is it on and on the same network? You can also add it by address.", tone="yellow")
        rows = [row(printer_name(u), u, pill("Add", lambda u=u: add(u)), icon=PRINTER_ICON) for u in uris]
        if rows:
            found.append(group("Found", *rows))

    def add(uri):
        name = printer_name(uri)
        say(f"Adding {name}…", tone="muted")
        # IPP Everywhere: driverless, works with nearly every printer made since ~2013
        act(["lpadmin", "-p", name, "-E", "-v", uri, "-m", "everywhere"],
            f"\U000F012C  Added {name}. Apps' print dialogs show it now.")

    def add_typed():
        if (uri := addr.get_text().strip()):
            add(uri)

    addr = Gtk.Entry(placeholder_text="ipp://printer.local/ipp/print", hexpand=True)
    addr.connect("activate", lambda _e: add_typed())   # Enter adds it
    form = hbox(addr, pill("Add", add_typed), spacing=S)
    form.add_css_class("row")

    refresh()
    return page("Printing", "Printers through CUPS. Modern ones need no driver, and apps list them once added.",
                holder,
                group("Add a printer",
                      row("Search for printers", "On the network and USB: most printers announce themselves",
                          main_action("Search", search), icon="\U000F0349"),
                      form,
                      row("Everything else", "Older printers may need a driver, like the gutenprint package. "
                          "CUPS's own pages handle those", link_button("localhost:631", "http://localhost:631"))),
                msg, found)
