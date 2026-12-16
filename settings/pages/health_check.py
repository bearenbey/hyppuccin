"""Health check: how this computer and its system are doing (tools/checkup.py, which
says the same in a terminal). It only reads, with no password; a btrfs filesystem's
Verify runs its scrub with sudo in a pop-up."""
import shlex

import checkup  # tools/checkup.py: every check and its verdict
import health as H  # waybar/scripts/health.py: its glyph, and the views the drawer opens too
import sysinfo  # tools/sysinfo.py: the computer's name, as About shows it
from panel import C, background, pill, sh, vbox

from core import POPUP, in_popup, later, time_of_day
from ui import clear, group, message, needs, page, row, value

ROLE = {"ok": "green", "info": "teal", "warning": "yellow", "critical": "red"}   # each level's colour
# Show: (the pop-up's title, the command), as the health drawer's buttons open them
VIEWS = {"errors": ("Errors this boot", H.ERRORS_THIS_BOOT), "failed": ("Failed services", H.FAILED_SERVICES),
         "hardware": ("Hardware errors", checkup.HARDWARE_LOG)}


def health_check_page(_win):
    body = vbox()
    status, say = message()

    def look():
        """Every check, away from the window (fwupd and the log take a moment)."""
        say("Checking…", tone="muted")
        background(lambda: later(draw, checkup.everything(), sysinfo.device(), time_of_day()))

    def draw(checks, device, at):
        """The computer with its verdict and Check again, then a group of rows per kind
        of check."""
        say("")
        clear(body)
        worth = checkup.needs_look(checks)
        worst = "critical" if any(c.level == "critical" for c in worth) else "warning" if worth else "ok"
        body.append(group(None, row(device or "This computer", f"{checkup.summary(checks)} · checked at {at}",
                                    pill("Check again", look), icon=H.ICON, icon_color=C[ROLE[worst]], hero=True)))
        for name in checkup.GROUPS:
            rows = [check_row(c) for c in checks if c.group == name]
            if rows:
                body.append(group(name, *rows))

    def check_row(c):
        """A check's row: what it found, and what to do: in the subtitle, or Show."""
        if c.level == "needs":
            return needs(c.title, c.pkg)
        action = (pill("Verify", lambda: verify(c.scrub)) if c.scrub else
                  pill("Show", lambda: sh(POPUP, "healthlog", VIEWS[c.show][0], "bash", "-c", VIEWS[c.show][1]))
                  if c.show else None)
        return row(c.title, (c.sub if c.show else c.todo or c.sub) or None, action, value(c.value),
                   icon=c.icon, icon_color=C[ROLE[c.level]], cut=c.cut)

    def verify(mount):
        """btrfs reads what's stored and checks it against its checksums (a scrub), through
        its own service, so its log keeps the result for this page. Where it is shows on
        the live line; the last line says what it found."""
        unit = checkup.scrub_unit(mount)
        if not unit:
            return
        in_popup("rice-popup", f"Verify {mount}", verify_script(mount, unit), on_done=look, done=None)

    look()
    return page("Health check", "How this computer and its system are doing.", status, body)


def verify_script(mount, unit):
    """The pop-up's bash (term.sh's pieces): start the scrub's service, show how far it
    is (btrfs scrub status, which needs root) until it stops, then say what it found."""
    u, m, q = shlex.quote(unit), shlex.quote(mount), shlex.quote
    return f"""sudo -v && {{
running() {{ [[ $(systemctl show -p ActiveState --value {u}) == activ* || -n $(systemctl list-jobs --no-legend {u}) ]]; }}
t=$(date +%s)
sudo systemctl reset-failed {u} 2>/dev/null; sudo systemctl start --no-block {u}
status {q(f"Verifying {mount}")}
while running; do
    s=$(sudo -n btrfs scrub status {m} 2>/dev/null)
    pct=$(sed -nE 's/^Bytes scrubbed:.*\\(([0-9]+)[.0-9]*%\\).*/\\1%/p' <<<"$s")
    left=$(sed -nE 's/^Time left: *([0-9:]+).*/\\1 left/p' <<<"$s")
    status "Verifying {mount}${{pct:+: $pct}}${{left:+, $left}}"
    sleep 2
done
status
log=$(journalctl -q -u {u} -o cat --since "@$t")
sum=$(sed -n 's/^Error summary: *//p' <<<"$log" | tail -n1); took=$(sed -n 's/^Duration: *//p' <<<"$log" | tail -n1)
sudo -n systemctl reset-failed {u} 2>/dev/null   # found errors fail the unit: it isn't a failed service
n=0; for kv in $sum; do [[ $kv == *=[0-9]* ]] && n=$((n + ${{kv#*=}})); done
case $sum in
    'no errors found') last {q(f"No errors on {mount}")} "$took" ;;
    '') echo; error {q(f"The check stopped before the end: journalctl -u {unit} says why. Try again.")} ;;
    *) echo; if (( n == 1 )); then found='1 error'; elif (( n )); then found="$n errors"; else found=Errors; fi
       error "$found found on {mount}. Back up what's on it." ;;
esac; }}"""
