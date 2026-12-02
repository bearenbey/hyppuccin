"""What the test tiers (./test) share: groups of checks, scratch copies of the
project, the environment a test runs in, and the GTK test scripts' protocol.

A test never works on the live project or reaches the running desktop: it copies
the project into a scratch folder (with a stand-in `rice` that draws nothing and
reloads nothing), and gives it its own ~/.local/state, ~/.local/share and ~/.cache."""
import os
import shutil
import subprocess
import sys
import traceback
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TESTS = ROOT / "tests"
# Left out of a scratch copy: large, or not part of the desktop
NOT_COPIED = {"distro", "qemu", "web", "wallpapers", ".git", "__pycache__", "node_modules"}
STUB_RICE = "#!/bin/sh\n# the tests' stand-in: draws nothing, reloads nothing\nexit 0\n"


class Group:
    """Checks that belong together: one line of the output, with the failures under it."""

    def __init__(self, title):
        self.title, self.results, self.summary, self.skipped = title, [], "", ""

    def check(self, name, ok, detail=""):
        self.results.append((name, bool(ok), str(detail)))
        return bool(ok)

    def skip(self, why):
        self.skipped = why

    @property
    def failed(self):
        return [r for r in self.results if not r[1]]


def run_group(title, fn, *args):
    """fn(group, *args), with a crash counted as a failed check (the traceback goes to the log)."""
    g = Group(title)
    try:
        fn(g, *args)
    except Exception as e:   # a test that breaks is a failure, not the end of the run
        g.check("ran to the end", False, f"{type(e).__name__}: {e}")
        g.traceback = traceback.format_exc()
    return g


def scratch_tree(dest, stub_rice=True):
    """A copy of the project in dest, without NOT_COPIED. stub_rice: `rice` is a stand-in
    (Settings runs `rice apply` after a save, which would reload the live desktop)."""
    def ignore(_d, names):
        return [n for n in names if n in NOT_COPIED]
    shutil.copytree(ROOT, dest, ignore=ignore, symlinks=False, ignore_dangling_symlinks=True)
    if stub_rice:
        (dest / "rice").write_text(STUB_RICE)
        (dest / "rice").chmod(0o755)
    return dest


def own_dirs(base, env=None, home=False):
    """env (default: this one) with its own XDG state, data and cache folders under base;
    home=True: its own HOME and config too, and nothing of the desktop session (for
    tests that need no window)."""
    env = dict(os.environ if env is None else env)
    names = {"XDG_STATE_HOME": "state", "XDG_DATA_HOME": "data", "XDG_CACHE_HOME": "cache"}
    if home:
        names.update(HOME="home", XDG_CONFIG_HOME="home/.config", XDG_RUNTIME_DIR="run")
        for k in ("HYPRLAND_INSTANCE_SIGNATURE", "WAYLAND_DISPLAY", "DISPLAY", "SWAYSOCK"):
            env.pop(k, None)
        env.update(GIT_CONFIG_NOSYSTEM="1", LC_ALL="C.UTF-8")
    for k, sub in names.items():
        env[k] = str(base / sub)
        (base / sub).mkdir(parents=True, exist_ok=True)
    if home:
        (base / "run").chmod(0o700)   # what XDG_RUNTIME_DIR must be
    return env


def has_display():
    return bool(os.environ.get("WAYLAND_DISPLAY"))


def in_hyprland():
    return bool(os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"))


def gtk_script(g, script, tree, env, *args, timeout=120, log=None):
    """Run one of the GTK test scripts (tests/gtk_*.py) on a scratch tree. They report
    each check as a line: "PASS name" or "FAIL name<TAB>detail"; everything else they
    print goes to the log."""
    cmd = [sys.executable, "-B", str(TESTS / script), str(tree), *map(str, args)]
    try:
        r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=timeout,
                           stdin=subprocess.DEVNULL)
        out, err, code = r.stdout, r.stderr, r.returncode
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode(errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        err, code = f"timed out after {timeout} s", None
    if log:
        log(f"$ {' '.join(cmd)}", *out.splitlines(), *err.splitlines())
    n = len(g.results)
    for line in out.splitlines():
        if line.startswith(("PASS ", "FAIL ")):
            name, _, detail = line[5:].partition("\t")
            g.check(name, line.startswith("PASS"), detail)
    if code is None:
        g.check(f"{script} finished", False, err)
    elif code and len(g.results) == n:   # it died before reporting anything
        last = [ln for ln in err.splitlines() if ln.strip()][-1:] or [f"exit {code}"]
        g.check(f"{script} ran", False, last[0])
