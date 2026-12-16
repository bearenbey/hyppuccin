"""`hyppuccin doctor`: check the whole desktop, reading only. `rice check` (colours,
sizes, themes, shortcuts), Hyprland's config errors, every bar module's script run
once, the names each drawer takes from panel.py and the module scripts, and every
shell script and ~/.config path the configs mention."""
import ast
import contextlib
import json
import os
import re
import select
import signal
import subprocess
import time
from pathlib import Path

import term   # tools/term.py: DESIGN.md → Terminal output

ROOT = Path(__file__).resolve().parent.parent
SKIP_DIRS = {".git", "__pycache__", "node_modules", "distro"}   # distro/ builds the ISO: no installed hyppuccin has it


def project_files():
    """Every file in the project, minus SKIP_DIRS."""
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for f in filenames:
            yield Path(dirpath) / f


def rel(p):
    return str(Path(p).relative_to(ROOT))


def strip_jsonc(text):
    """JSONC → JSON: drop // and /* */ comments outside strings, and trailing commas."""
    out, i, n, in_str = [], 0, len(text), False
    while i < n:
        ch = text[i]
        if in_str:
            out.append(ch)
            if ch == "\\":
                out.append(text[i + 1:i + 2])
                i += 1
            elif ch == '"':
                in_str = False
        elif ch == '"':
            in_str = True
            out.append(ch)
        elif text.startswith("//", i):
            i = text.find("\n", i)
            i = n if i < 0 else i
            continue
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end < 0 else end + 2   # unterminated: the rest is comment
            continue
        else:
            out.append(ch)
        i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def line_within(fd, timeout):
    """The first line from the pipe fd, with its newline, as readline() gives it ("" when
    it closes with nothing), or None if it isn't whole within `timeout` s: a script that
    stops half way through its line can't keep doctor waiting."""
    data, deadline = b"", time.monotonic() + timeout
    while b"\n" not in data:
        left = deadline - time.monotonic()
        if left <= 0 or not select.select([fd], [], [], left)[0]:
            return None
        chunk = os.read(fd, 4096)
        if not chunk:   # closed: what came is all there is
            return data.decode(errors="replace")
        data += chunk
    return data[:data.index(b"\n") + 1].decode(errors="replace")


def first_line(cmd, timeout=10):
    """First stdout line of a shell command, which is then stopped with everything it
    started: None if nothing came within `timeout` s, a RuntimeError if it failed silently."""
    with subprocess.Popen(["sh", "-c", f"exec {cmd}"], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          text=True, start_new_session=True) as p:
        try:
            line = line_within(p.stdout.fileno(), timeout)
        finally:
            # it runs in its own session: this also stops whatever it started
            with contextlib.suppress(ProcessLookupError):
                os.killpg(p.pid, signal.SIGTERM)
        if line == "" and p.wait():   # stdout closed without a line, and it failed
            err = p.stderr.read().strip().splitlines()
            return RuntimeError(err[-1] if err else f"exit {p.returncode}")
        return line


def doctor_hypr():
    out = subprocess.run(["hyprctl", "configerrors"], capture_output=True, text=True,
                         timeout=10).stdout.strip()
    if out and out != "no errors":
        lines = [line.strip() for line in out.splitlines() if line.strip()]
        for line in lines:
            term.error(line)
        return len(lines)
    term.ok("No config errors")
    return 0


def doctor_bar():
    """Run every custom module's exec once and check it prints a Waybar JSON update."""
    problems = 0
    try:
        conf = json.loads(strip_jsonc((ROOT / "waybar/config.jsonc").read_text()))
    except (OSError, ValueError) as e:
        term.error(f"waybar/config.jsonc doesn't parse: {e}")
        return 1
    mods = conf[0] if isinstance(conf, list) else conf
    checked = 0
    for name, m in sorted(mods.items()):
        if not (isinstance(m, dict) and "exec" in m and name.startswith("custom/")):
            continue
        checked += 1
        cmd = os.path.expanduser(m["exec"])
        if name == "custom/bard":   # the bar daemon: naming a watcher makes it a test run,
            cmd += " workspaces"    # which leaves the running bard's pid file alone
        res = first_line(cmd)
        if isinstance(res, Exception):
            term.error(f"{name} failed: {res}")
            problems += 1
        elif res is None:
            term.error(f"{name} printed nothing within 10 s")
            problems += 1
        elif m.get("return-type") == "json":
            try:
                update = json.loads(res)
                if not isinstance(update, dict) or "text" not in update:
                    raise ValueError("no \"text\"")
            except ValueError as e:
                term.error(f"{name} printed bad JSON ({e}): {res.strip()[:80]}")
                problems += 1
    if not problems:
        term.ok(f"Each of the {checked} module scripts printed its update")
    return problems


def doctor_drawers():
    """Without opening anything: every name a drawer takes from panel.py or a module
    script (`from panel import x`, `import wifi as N` … N.x) must exist there."""
    scripts = ROOT / "waybar/scripts"
    defined = {}

    def names(mod):
        if mod not in defined:
            path = scripts / f"{mod}.py"
            if not path.exists():
                return None
            tree = ast.parse(path.read_text())
            got = defined[mod] = {"__file__"}   # registered first: star imports may loop back
            for node in ast.walk(tree):
                if isinstance(node, (ast.FunctionDef, ast.ClassDef)):
                    got.add(node.name)
                elif isinstance(node, (ast.Assign, ast.AnnAssign)):
                    for t in (node.targets if isinstance(node, ast.Assign) else [node.target]):
                        for e in ast.walk(t):
                            if isinstance(e, ast.Name):
                                got.add(e.id)
                elif isinstance(node, (ast.Import, ast.ImportFrom)):
                    for a in node.names:
                        if a.name == "*" and isinstance(node, ast.ImportFrom):
                            got |= names(node.module) or set()
                        else:
                            got.add((a.asname or a.name).split(".")[0])
        return defined[mod]

    problems = 0
    for path in sorted(scripts.glob("*.py")):
        try:
            tree = ast.parse(path.read_text(), str(path))
        except SyntaxError as e:
            term.error(f"waybar/scripts/{path.name}:{e.lineno}: syntax error: {e.msg}")
            problems += 1
            continue
        aliases = {}
        for node in ast.walk(tree):
            if isinstance(node, ast.ImportFrom) and node.module and names(node.module) is not None:
                for a in node.names:
                    if a.name != "*" and a.name not in names(node.module):
                        term.error(f"waybar/scripts/{path.name}:{node.lineno}: {node.module} has no {a.name}")
                        problems += 1
            elif isinstance(node, ast.Import):
                for a in node.names:
                    if names(a.name) is not None:
                        aliases[a.asname or a.name] = a.name
        for node in ast.walk(tree):
            if (isinstance(node, ast.Attribute) and isinstance(node.value, ast.Name)
                    and node.value.id in aliases and node.attr not in names(aliases[node.value.id])):
                term.error(f"waybar/scripts/{path.name}:{node.lineno}: "
                           f"{aliases[node.value.id]} has no {node.attr}")
                problems += 1
    if not problems:
        term.ok("Every name they use exists")
    return problems


def doctor_scripts():
    """bash -n every shell script; every ~/.config path the configs mention must exist."""
    problems = 0
    for path in sorted(p for p in project_files() if p.name.endswith(".sh")):
        r = subprocess.run(["bash", "-n", str(path)], capture_output=True, text=True)
        if r.returncode:
            term.error(f"{rel(path)}: {r.stderr.strip().splitlines()[-1]}")
            problems += 1
        if not os.access(path, os.X_OK) and path.read_text().startswith("#!"):   # sourced files may skip it
            term.error(f"{rel(path)} isn't executable")
            problems += 1
    refs = re.compile(r"~/\.config/[\w./-]+")
    config_home = Path.home() / ".config"
    for p in [ROOT / "hypr/hyprland.lua", ROOT / "hypr/hypridle.conf", ROOT / "waybar/config.jsonc",
              ROOT / "swaync/config.json", *(ROOT / "rofi").rglob("*.rasi"), *(ROOT / "rofi/scripts").iterdir(),
              *(ROOT / "hypr/scripts").glob("*.sh"), *(ROOT / "waybar/scripts").glob("*.py")]:
        try:
            text = p.read_text()
        except (OSError, UnicodeDecodeError):
            continue
        for ref in sorted(set(refs.findall(text))):
            target = config_home / ref[len("~/.config/"):].rstrip(".")
            if not target.exists():
                term.error(f"{rel(p)}: {ref} doesn't exist")
                problems += 1
    if not problems:
        term.ok("Every script reads, and every ~/.config path exists")
    return problems


def rice_check():
    """`rice check`, as its own program: each problem it prints, then its result line."""
    r = subprocess.run([str(ROOT / "rice"), "check"], capture_output=True, text=True)
    lines = [line.strip() for line in (r.stdout + r.stderr).splitlines() if line.strip()]
    if not r.returncode:
        term.ok(lines[-1] if lines else "No problems")
        return 0
    problems = lines[:-1] if lines and re.fullmatch(r"\d+ problems?", lines[-1]) else lines
    for line in problems:
        term.error(line)
    return len(problems) or 1


def run():
    """`hyppuccin doctor`: every check, step by step, in hyppuccin's terminal pieces.
    → the exit status (1: problems). Each check says its own result."""
    started, total = time.time(), 0
    steps = [("Theme and colours typed in by hand (rice check)", rice_check)]
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        steps.append(("Hyprland config", doctor_hypr))
    steps += [("Bar modules (each script run once)", doctor_bar),
              ("Drawers (names they use from panel.py and module scripts)", doctor_drawers),
              ("Shell scripts and ~/.config paths", doctor_scripts)]
    term.STEPS = len(steps)
    term.title("Check the desktop", f"hyppuccin doctor · {term.home(ROOT)}")
    for title, fn in steps:
        term.step(title)
        total += fn()
    if not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        term.note("Hyprland's config was left out: only a Hyprland session can read it")
    if total:
        term.die(f"{total} problem{'s' * (total != 1)} ({term.took(started)}). Each one is listed above, "
                 "with where it is. Fix them, then run hyppuccin doctor again.")
    term.last("No problems", term.took(started))
    return 0
