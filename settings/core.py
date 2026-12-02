"""What every page of the Settings app shares: paths, rice.toml, running commands,
the `rice apply` that follows a change, and floating-kitty popups. Imported after
rice-settings has set up sys.path and loaded panel (the drawers' kit)."""
import json
import os
import pwd
import subprocess
import time
from pathlib import Path

import gi
import leadfile  # tools/leadfile.py: locked, atomic, comment-keeping rice.toml edits
import panel
from panel import GLib, background, sh

try:
    gi.require_version("GLibUnix", "2.0")
    from gi.repository import GLibUnix  # unix signal/fd watches since GLib 2.80
except (ValueError, ImportError):   # older PyGObject: the same calls are GLib.unix_*
    GLibUnix = None

ROOT = Path(os.path.realpath(__file__)).parent.parent
LEAD, RICE = ROOT / "rice.toml", ROOT / "rice"
THEMES = ROOT / "themes"
POPUP = ROOT / "hypr/scripts/popup.sh"
HOME = Path.home()
DATA_HOME = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share")
STATE_HOME = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local/state")
CACHE_HOME = Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache")
LOCAL_BIN = HOME / ".local/bin"


# ── rice.toml, this user ────────────────────────────────

def lead():
    """rice.toml, every setting it lacks at hyppuccin's default (leadfile.DEFAULTS)."""
    return leadfile.settings(LEAD)


def theme_names():
    return sorted(p.stem for p in THEMES.glob("*.toml"))


def account():
    """This user: (passwd entry, full name or "", ~/.face)."""
    pw = pwd.getpwuid(os.getuid())
    return pw, pw.pw_gecos.split(",")[0].strip(), Path(pw.pw_dir) / ".face"


# ── files and commands ──────────────────────────────────

def read_text(path):
    """A small system file's text, "" if it can't be read."""
    try:
        return Path(path).read_text(errors="replace")
    except OSError:
        return ""


def read_json(path, default=None):
    """A JSON file's data, default if it's missing or not JSON."""
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return default


def run(*cmd, timeout=15, **kw):
    """Run a command to the end with its output captured and no terminal (see
    detach_console in rice-settings). A missing program or a timeout comes back as a failed result
    with the reason in stderr, so callers only ever look at the result."""
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout,
                              stdin=subprocess.DEVNULL, **kw)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(cmd, 1, "", f"timed out after {timeout} s")
    except OSError as e:
        return subprocess.CompletedProcess(cmd, 1, "", str(e))


def first_line(*cmd):
    return (run(*cmd, timeout=3).stdout.strip().splitlines() or ["?"])[0]


def last_line(r):
    """The gist of a failed command: the last line it printed."""
    return ((r.stderr or r.stdout).strip().splitlines() or ["?"])[-1]


def unit_active(unit):
    return run("systemctl", "is-active", unit).stdout.strip() == "active"


def service(unit):
    """(enabled at boot, running now) of a systemd unit."""
    return run("systemctl", "is-enabled", unit).stdout.strip() == "enabled", unit_active(unit)


def later(fn, *args, ms=0):
    """Call fn(*args) once on the UI thread: from a worker thread, or after the
    current event. Unlike a bare GLib source, what fn returns can't make it repeat."""
    def call():
        fn(*args)
        return False
    if ms:
        GLib.timeout_add(ms, call)
    else:
        GLib.idle_add(call)


def submap(name):
    run("hyprctl", "dispatch", f"hl.dsp.submap('{name}')")


def clean_env():
    """This environment minus the markers of a Claude Code session (if Settings was
    started from one), so `claude` subcommands behave as if run from a terminal."""
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("CLAUDE_CODE_", "CLAUDECODE")) and k not in ("CLAUDE_PID", "CLAUDE_EFFORT", "AI_AGENT")}
    env["PATH"] = os.pathsep.join([str(LOCAL_BIN), env.get("PATH", "/usr/bin:/bin")])
    return env


def in_popup(cls, title, shell_cmd, on_done=None):
    """Run a shell command in a floating kitty that waits for Enter at the end;
    on_done() runs (on the UI thread) once that window is closed."""
    proc = subprocess.Popen([str(POPUP), cls, title, "sh", "-c",
                             f"{shell_cmd}; echo; printf 'Press Enter to close'; read _"],
                            env=clean_env(), cwd=HOME, start_new_session=True)

    def wait():
        proc.wait()   # reaps it when the window closes (no zombie)
        if on_done:
            later(on_done)
    background(wait)


# ── saving and applying ─────────────────────────────────

class Applier:
    """Runs `rice apply` APPLY_MS after the last change (sliders and spin buttons
    change many times a second), and shows progress in the sidebar's status line
    (status: a label, set by the Window)."""
    APPLY_MS = 700

    def __init__(self):
        self.status, self.src, self.running, self.again = None, 0, False, False

    def show(self, text, cls=None):
        self.status.set_label(text)
        for c in ("busy", "bad"):
            self.status.remove_css_class(c)
        if cls:
            self.status.add_css_class(cls)

    def soon(self):
        self.show("Saved · applying…", "busy")
        if self.src:
            GLib.source_remove(self.src)
        self.src = GLib.timeout_add(self.APPLY_MS, self._start)

    def _start(self):
        self.src = 0
        if self.running:
            self.again = True
            return False
        self.running = True

        def work():
            later(self._done, run(str(RICE), "apply", timeout=120))
        background(work)
        return False

    def _done(self, r):
        self.running = False
        if self.again:
            self.again = False
            self._start()
        elif r.returncode:
            self.show("rice apply failed: " + last_line(r), "bad")
        else:
            self.show("Applied " + time.strftime("%H:%M:%S"))

    def flush(self):
        """On the way out: a change still waiting for its apply (or saved while one
        ran) gets a `rice apply` that outlives the window."""
        if self.src:
            GLib.source_remove(self.src)
        if self.src or self.again:
            self.src, self.again = 0, False
            sh(str(RICE), "apply")


applier = Applier()


def save(section, key, value):
    """Change one rice.toml value in place (section None = the top level), apply soon.
    A section an older rice.toml doesn't have yet ([displays] …) is added."""
    try:
        try:
            leadfile.set_key(LEAD, section, key, value)
        except KeyError:
            leadfile.set_section(LEAD, section, {key: value})
    except Exception as e:
        applier.show(f"Not saved: {e}", "bad")
        return
    applier.soon()


def save_section(section, entries):
    """Rewrite the key lines of a rice.toml section (its comments stay), apply soon.
    Returns why it wasn't saved, or "" when it was."""
    try:
        leadfile.set_section(LEAD, section, entries)
    except Exception as e:
        return f"Not saved: {e}"
    applier.soon()
    return ""


def live_refresh(**kw):
    """Refresh the visible page's Live view, if it has one (Appearance etc. don't)."""
    if panel._LiveRef.obj is not None:
        panel.live.refresh(**kw)


def switch_theme(win, name, page_id):
    """`rice theme NAME` in the background; then the new colours here, or the error."""
    applier.show(f"Switching to {name}…", "busy")

    def work():
        r = run(str(RICE), "theme", name, timeout=120)
        if r.returncode:
            later(applier.show, "Theme not switched: " + last_line(r), "bad")
        else:
            later(win.restyle, page_id)
            later(applier.show, f"Theme: {name}")
    background(work)


# ── words ───────────────────────────────────────────────

def plural(n, word):
    """plural(1, "job") → "1 job", plural(3, "job") → "3 jobs"."""
    return f"{n} {word}{'s' if n != 1 else ''}"


def thousands(n):
    """12345 → "12 345"."""
    return f"{n:,}".replace(",", " ")
