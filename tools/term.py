"""tools/term.py — hyppuccin's look in a terminal (DESIGN.md → Terminal output), for
Python: `hyppuccin` (its doctor and fetch too), tools/checkup.py, tools/cleanup.py
and ./test import it, and Settings takes home() from it. tools/term.sh is the same
for bash, and lists the pieces; arch-install.sh keeps a copy of that one.

LOG (a Path, or None) gets every line in plain text, and everything the programs
live() runs print. VERBOSE lists what's already in place and shows the programs'
output as it comes. Set STEPS to count the steps (3/8)."""
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TTY = sys.stdout.isatty()
LOG = None
VERBOSE = False
STEPS = None
_count = {"step": 0, "same": 0}
_ESC = re.compile(r"\x1b\[[0-9;?]*[a-zA-Z]")


def _glyphs():
    """Material Design glyphs where a font has them; on the console, or without a
    terminal (a log), plain marks."""
    if TTY and os.environ.get("TERM") != "linux" and shutil.which("fc-list"):
        if subprocess.run(["fc-list", "-q", ":charset=f0026"]).returncode == 0:
            return "\U000F0176", "\U000F06B0", "\U000F0142", "\U000F012C", "\U000F02FD", "\U000F0026", "\U000F0159"
    return "", "==>", "==>", "ok", "i ", "! ", "error:"


def _colours():
    """By meaning: the theme's (hypr/scripts/theme.sh, written by `rice apply`) in a
    terminal that shows them, plain ANSI colours in other terminals, none in a log.
    Quiet text is muted, never ANSI dim, which some terminals don't show."""
    c = {"accent": "\033[34m", "teal": "\033[36m", "green": "\033[32m", "yellow": "\033[33m",
         "red": "\033[31m", "magenta": "\033[35m", "muted": "\033[90m"}
    if not TTY:
        return dict.fromkeys(c, "")
    if os.environ.get("COLORTERM") in ("truecolor", "24bit") and os.environ.get("TERM") != "linux":
        try:
            text = (ROOT / "hypr/scripts/theme.sh").read_text()
        except OSError:
            text = ""
        for name, esc in re.findall(r"^C_(\w+)=\$'\\e\[([\d;]+)m'", text, re.M):
            if name in c:
                c[name] = f"\033[{esc}m"
    return c


I_HYPPUCCIN, I_UPDATE, I_STEP, I_OK, I_FACT, I_WARN, I_BAD = _glyphs()
IN = " " * (3 + len(I_OK) + 2)   # detail lines line up with the text after an icon
_c = _colours()
ACCENT, TEAL, GREEN, YELLOW, RED, MAGENTA, MUTED = (
    _c[k] for k in ("accent", "teal", "green", "yellow", "red", "magenta", "muted"))   # magenta: the mug's heart
B, R = ("\033[1m", "\033[0m") if TTY else ("", "")


def home(p):
    """A path as you'd type it: ~/… under your home folder."""
    p, h = str(p), str(Path.home())
    return "~" + p[len(h):] if p == h or p.startswith(h + "/") else p


def took(start):
    """How long since start (time.time()): "41 s", "2 min 41 s"."""
    s = max(0, round(time.time() - start))
    if s < 60:
        return f"{s} s"
    if s < 3600:
        return f"{s // 60} min {s % 60} s"
    return f"{s // 3600} h {s % 3600 // 60} min"


def log(*lines):
    """Into the log only, without colours."""
    if LOG:
        with open(LOG, "a") as f:
            f.writelines(_ESC.sub("", line) + "\n" for line in lines)


def _line(colour, icon, text, file=None):
    if file is sys.stderr:
        _to_stderr(f"   {colour}{icon}{R}  {text}")
    else:
        print(f"   {colour}{icon}{R}  {text}", file=file or sys.stdout, flush=True)


def _to_stderr(text):
    """A line on stderr. Colours and icons follow stdout, so when stdout is the terminal
    but stderr goes to a file or a pipe (`2>file`), the line goes there plain."""
    if TTY and not sys.stderr.isatty():
        text = _ESC.sub("", text)
        for icon, mark in ((I_BAD, "error:"), (I_WARN, "! ")):
            if icon:
                text = text.replace(icon, mark)
    print(text, file=sys.stderr, flush=True)


def _same():
    if _count["same"]:
        _line(GREEN, I_OK, f"{MUTED}{_count['same']} already in place{R}")
    _count["same"] = 0


def title(text, note="", icon=None):
    """Once, at the top; the note (the version, the folder) in muted."""
    icon = I_HYPPUCCIN if icon is None else icon
    print(f"{ACCENT}{icon + '  ' if icon else ''}{B}{text}{R}" + (f"  {MUTED}{note}{R}" if note else ""), flush=True)
    log(text + (f"  ({note})" if note else ""))


def steps(total, done=0):
    """Count the steps from here on (3/8): total, and how many were shown before, as
    by the process that started this one (hyppuccin's update runs in two)."""
    global STEPS
    STEPS, _count["step"] = total, done


def step(text):
    _same()
    n = ""
    if STEPS:
        _count["step"] += 1
        n = f"{_count['step']}/{STEPS}"
    print(f"\n{TEAL}{I_STEP}{R}  {B}{text}{R}" + (f"  {MUTED}{n}{R}" if n else ""), flush=True)
    log("", f"==> {text}" + (f"  ({n})" if n else ""))


def did(text):
    """Done just now."""
    _line(GREEN, I_OK, text)
    log(f"   ok  {text}")


def would(text):
    """In a dry run, what would be done ("Would merge …"): muted, as green marks only
    what's done."""
    _line(MUTED, I_OK, f"{MUTED}{text}{R}")
    log(f"   ok  {text}")


def each(text):
    """Done just now, one of many of a kind: in the log (VERBOSE lists each); the
    script sums them up on one did() line."""
    log(f"   ok  {text}")
    if VERBOSE:
        _line(GREEN, I_OK, text)


def ok(text):
    """Already so."""
    _line(GREEN, I_OK, f"{MUTED}{text}{R}")
    log(f"   ok  {text}")


def same(text):
    """Already in place: counted into one line at the end of the step."""
    log(f"   ok  {text}")
    if VERBOSE:
        _line(GREEN, I_OK, f"{MUTED}{text}{R}")
    else:
        _count["same"] += 1


def fact(text):
    """What a check found that asks nothing of you: teal, as information is."""
    _line(TEAL, I_FACT, text)
    log(f"   i   {text}")


def warn(text, top=False):
    """Needs attention, on stderr (a problem, if a small one: DESIGN.md → Programs);
    top=True for one that isn't part of a step."""
    if top:   # ends the step above it
        _same()
        _to_stderr(f"{YELLOW}{I_WARN}{R}  {text}")
    else:
        _line(YELLOW, I_WARN, text, file=sys.stderr)
    log(f"{'' if top else '   '}!   {text}")


def error(text):
    """Something under a step went wrong, and the run goes on (a failed check): the
    red mark of die(), on stderr."""
    _line(RED, I_BAD, text, file=sys.stderr)
    log(f"   error: {text}")


def listed(items):
    """"a", "a and b", "a, b and c"."""
    items = list(items)
    return ", ".join(items[:-1]) + " and " * (len(items) > 1) + items[-1] if items else ""


def info(text, err=False):
    """A detail line, lined up under the text above it. err: on stderr, under an error()."""
    if err:
        _to_stderr(IN + text)
    else:
        print(IN + text, flush=True)
    log(IN + text)


def note(text, err=False):
    """info() in muted."""
    if err:
        _to_stderr(f"{IN}{MUTED}{text}{R}")
    else:
        print(f"{IN}{MUTED}{text}{R}", flush=True)
    log(IN + text)


def caption(text):
    """Names a group of lines."""
    print(f"{IN}{B}{TEAL}{text.upper()}{R}", flush=True)
    log(IN + text.upper())


def status(text=""):
    """A line that the next one replaces (in a terminal): what's happening now."""
    if TTY:   # one line, or clearing it wouldn't clear all of it
        text = text[:max(20, shutil.get_terminal_size().columns - 1)]
        sys.stdout.write(f"\r\033[K{MUTED}{text}{R}" if text else "\r\033[K")
        sys.stdout.flush()
    elif text:
        print(text, flush=True)


def die(msg, code=1):
    """What happened. What to do. code: the exit status, 2 for a mistake in the
    arguments (an unknown option), as every program here (DESIGN.md → Programs)."""
    _same()
    status()
    _to_stderr(f"{RED}{I_BAD}{R}  {msg}")
    log(f"error: {msg}")
    if LOG and Path(LOG).is_file() and Path(LOG).stat().st_size:
        _to_stderr(f"{IN}{MUTED}Everything it printed: {home(LOG)}{R}")
    sys.exit(code)


def last(text, note="", gap=True):
    """The result, at the end."""
    _same()
    print(("\n" if gap else "") + f"{GREEN}{I_OK}{R}  {B}{text}{R}" + (f"  {MUTED}{note}{R}" if note else ""),
          flush=True)
    log("", f"ok  {text}" + (f"  ({note})" if note else ""))


def _plain(line):
    """A line of program output as one plain line: no colours or cursor codes, no tabs."""
    return _ESC.sub("", line).replace("\t", " ")


def live(cmd, **kw):
    """Run another program quietly: its output goes to the log, and a terminal shows
    its latest line meanwhile (VERBOSE shows all of it). → (exit status, its output
    lines). When it fails, its last lines are shown."""
    cmd = [str(c) for c in cmd]
    log("$ " + " ".join(cmd))
    shown = TTY and not VERBOSE
    width = max(20, shutil.get_terminal_size().columns - len(IN) - 1)
    try:
        p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True, errors="replace", **kw)
    except OSError as e:
        lines = [f"{cmd[0]}: {e.strerror}"]
        log(*lines)
        return 127, lines
    lines = []
    for line in p.stdout:
        line = line.rstrip("\n")
        lines.append(line)
        if shown:
            plain = _plain(line)
            if plain.strip():
                sys.stdout.write(f"\r\033[K{IN}{MUTED}{plain[:width]}{R}")
                sys.stdout.flush()
        elif VERBOSE:
            print(line, flush=True)
    code = p.wait()
    status()
    if LOG:
        with open(LOG, "a") as f:
            f.writelines(line + "\n" for line in lines)
    if code and not VERBOSE:   # VERBOSE showed them already
        for line in lines[-12:]:   # whole lines without a terminal
            _to_stderr(f"{IN}{MUTED}{_plain(line)[:width] if TTY else _plain(line)}{R}")
    return code, lines
