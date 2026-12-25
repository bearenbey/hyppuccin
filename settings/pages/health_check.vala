/* Health check: how this computer and its system are doing (tools/checkup.vala, which
 * says the same in a terminal). It only reads, with no password; a btrfs filesystem's
 * Verify runs its scrub with sudo in a pop-up. */
namespace PageHealthCheck {
    /* each level's colour */
    public string ROLE (string level) {
        switch (level) {
        case "ok": return "green";
        case "info": return "teal";
        case "warning": return "yellow";
        default: return "red";
        }
    }

    /* Show: (the pop-up's title, the command), as the health drawer's buttons open them */
    public string[]? VIEWS (string show) {
        switch (show) {
        case "errors": return {"Errors this boot", Health.ERRORS_THIS_BOOT};
        case "failed": return {"Failed services", Health.FAILED_SERVICES ()};
        case "hardware": return {"Hardware errors", Checkup.HARDWARE_LOG ()};
        default: return null;
        }
    }

    class Look : Object {
        public Gtk.Box body;
        public Ui.Line status;

        /* Every check, away from the window (fwupd and the log take a moment). */
        public void look () {
            status.say ("Checking…", false, null, "muted");
            Panel.background (() => {
                var checks = Checkup.everything ();
                var device = Sysinfo.device ();
                var at = Core.time_of_day ();
                Core.later (() => draw (checks, device, at));
            });
        }

        /* The computer with its verdict and Check again, then a group of rows per kind
         * of check. */
        void draw (Checkup.Check[] checks, string device, string at) {
            Theme.load ();
            status.say ("");
            Ui.clear (body);
            var worth = Checkup.needs_look (checks);
            var worst = "ok";
            foreach (var c in worth)
                if (c.level == "critical")
                    worst = "critical";
            if (worst != "critical" && worth.length > 0)
                worst = "warning";
            body.append (Ui.group (null, {Ui.row (device != "" ? device : "This computer",
                                                  "%s · checked at %s".printf (Checkup.summary (checks), at),
                                                  {Panel.pill ("Check again", () => look ())}, Health.ICON,
                                                  Theme.COLORS[ROLE (worst)], false, true)}));
            foreach (var name in Checkup.GROUPS) {
                Gtk.Widget?[] rows = {};
                foreach (var c in checks)
                    if (c.group == name)
                        rows += check_row (c);
                if (rows.length > 0)
                    body.append (Ui.group (name, rows));
            }
        }

        /* A check's row: what it found, and what to do: in the subtitle, or Show. */
        Gtk.Widget check_row (Checkup.Check c) {
            if (c.level == "needs")
                return Ui.needs (c.title, c.pkg);
            Gtk.Widget? action = null;
            if (c.scrub != "") {
                var mount = c.scrub;
                action = Panel.pill ("Verify", () => verify (mount));
            } else if (c.show != "") {
                var view = VIEWS (c.show);
                if (view != null)
                    action = Panel.pill ("Show", () => Panel.sh ({Core.POPUP (), "healthlog", view[0], "bash", "-c", view[1]}));
            }
            var sub = c.show != "" ? c.sub : (c.todo != "" ? c.todo : c.sub);
            return Ui.row (c.title, sub != "" ? sub : null, {action, Ui.value (c.value)}, c.icon,
                           Theme.COLORS[ROLE (c.level)], false, false, c.cut);
        }

        /* btrfs reads what's stored and checks it against its checksums (a scrub), through
         * its own service, so its log keeps the result for this page. Where it is shows on
         * the live line; the last line says what it found. */
        void verify (string mount) {
            var unit = Checkup.scrub_unit (mount);
            if (unit == null)
                return;
            Core.in_popup ("rice-popup", "Verify %s".printf (mount), verify_script (mount, unit), () => look (), null);
        }
    }

    public Gtk.Widget health_check_page (Window.Window win) throws GLib.Error {
        var st = new Look ();
        st.body = Panel.vbox ({});
        st.status = Ui.message ();
        st.look ();
        return Ui.page ("Health check", "How this computer and its system are doing.", {st.status, st.body});
    }

    /* The pop-up's bash (term.sh's pieces): start the scrub's service, show how far it is
     * (btrfs scrub status, which needs root) until it stops, then say what it found. */
    public string verify_script (string mount, string unit) {
        var script = """m=@M@   # a drive's label may be anything: only ever read from here
sudo -v && {
running() { [[ $(systemctl show -p ActiveState --value @U@) == activ* || -n $(systemctl list-jobs --no-legend @U@) ]]; }
t=$(date +%s)
sudo systemctl reset-failed @U@ 2>/dev/null; sudo systemctl start --no-block @U@
status @VERIFYING@
while running; do
    s=$(sudo -n btrfs scrub status "$m" 2>/dev/null)
    pct=$(sed -nE 's/^Bytes scrubbed:.*\(([0-9]+)[.0-9]*%\).*/\1%/p' <<<"$s")
    left=$(sed -nE 's/^Time left: *([0-9:]+).*/\1 left/p' <<<"$s")
    status "Verifying $m${pct:+: $pct}${left:+, $left}"
    sleep 2
done
status
log=$(journalctl -q -u @U@ -o cat --since "@$t")
sum=$(sed -n 's/^Error summary: *//p' <<<"$log" | tail -n1); took=$(sed -n 's/^Duration: *//p' <<<"$log" | tail -n1)
sudo -n systemctl reset-failed @U@ 2>/dev/null   # found errors fail the unit: it isn't a failed service
n=0; for kv in $sum; do [[ $kv == *=[0-9]* ]] && n=$((n + ${kv#*=})); done
case $sum in
    'no errors found') last @NONE@ "$took" ;;
    '') echo; error @STOPPED@ ;;
    *) echo; if (( n == 1 )); then found='1 error'; elif (( n )); then found="$n errors"; else found=Errors; fi
       error "$found found on $m. Back up what's on it." ;;
esac; }""";
        return script.replace ("@U@", Common.quote (unit)).replace ("@M@", Common.quote (mount))
                     .replace ("@VERIFYING@", Common.quote ("Verifying %s".printf (mount)))
                     .replace ("@NONE@", Common.quote ("No errors on %s".printf (mount)))
                     .replace ("@STOPPED@", Common.quote ("The check stopped before the end: journalctl -u %s says why. Try again.".printf (unit)));
    }
}
