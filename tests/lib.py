"""What the test tiers (./test) share: groups of checks, scratch copies of the
project, the environment a test runs in, and the GTK test scripts' protocol.

A test never works on the live project or reaches the running desktop: it copies
the project into a scratch folder (with a stand-in `rice` that draws nothing and
reloads nothing), and gives it its own ~/.local/state, ~/.local/share and ~/.cache."""
import importlib.machinery
import importlib.util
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
OWN_TABLES = ("input.mice",)   # tables of your own in rice.toml: no defaults, shipped empty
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


def shipped_lead():
    """rice.toml as hyppuccin ships it, which the tests read instead of yours (hyppuccin's
    decision, 2026-12-05), so your own settings never fail them: your file with every setting back
    at its default (leadfile.DEFAULTS, which the shipped file matches) and your own tables
    emptied. Its comments, order and keys stay, so a setting the file lacks, or one with
    no default, still shows. On GitHub the file is the shipped one, so nothing changes."""
    sys.path.insert(0, str(ROOT / "tools"))
    import leadfile
    text = (ROOT / "rice.toml").read_text()
    for sec, key in leadfile.key_values(text):
        if sec in OWN_TABLES:
            text = leadfile.without_key(text, sec, key)
            continue
        d = leadfile.DEFAULTS
        for k in [*(sec.split(".") if sec else []), key]:
            d = d.get(k, KeyError) if isinstance(d, dict) else KeyError
        if d is not KeyError and not isinstance(d, dict):
            text = leadfile.with_key(text, sec, key, d)
    return text


def load_rice(tree):
    """The scratch copy's `rice` as a module: its ROOT is the copy."""
    path = sys.path[:]
    loader = importlib.machinery.SourceFileLoader("rice_scratch", str(tree / "rice"))
    spec = importlib.util.spec_from_loader("rice_scratch", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    sys.path[:] = path
    mod.monitors = lambda: []   # no Hyprland: the wallpaper is used as it is, nothing scaled
    return mod


def scratch_tree(dest, stub_rice=True):
    """A copy of the project in dest, without NOT_COPIED, with rice.toml as shipped
    (shipped_lead) and every generated file drawn from it, so your theme and fonts never
    reach a test: Settings' look comes from the drawn waybar/scripts/theme.py, and a wide
    font of yours wrapped its subtitles. stub_rice: `rice` is a stand-in (Settings runs
    `rice apply` after a save, which would reload the live desktop)."""
    def ignore(_d, names):
        return [n for n in names if n in NOT_COPIED]
    shutil.copytree(ROOT, dest, ignore=ignore, symlinks=False, ignore_dangling_symlinks=True)
    (dest / "rice.toml").write_text(shipped_lead())
    rice = load_rice(dest)
    try:
        rice.render_all(rice.context())   # only drawn: no apply, no reloads
    except SystemExit as e:   # rice reports a template error by exiting: a failed check, not the end of the run
        raise RuntimeError(f"the copy's templates don't draw: {e.code}") from None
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


# Hyprland keeps the GTK test windows (class rice-test) on a special workspace nobody
# looks at: they never show or take focus, and still draw (render_unfocused), so the
# tests measure and type as on screen. At the size Settings' pop-ups get (hyprland.lua,
# rice-popup), as before. Added for the run; a config reload drops it.
HIDE_RULE = ('hl.window_rule({ name = "rice-tests", match = { class = "^rice-test$" }, float = true, '
             'size = "900 560", workspace = "special:rice-tests silent", no_initial_focus = true, '
             'render_unfocused = true, no_anim = true })')


def hide_test_windows():
    """Whether Hyprland took HIDE_RULE. Asked again before each window: a config
    reload (yours, from Settings, while the tests run) drops it."""
    try:
        r = subprocess.run(["hyprctl", "eval", HIDE_RULE], capture_output=True, text=True, timeout=5)
        return r.returncode == 0 and r.stdout.strip() == "ok"
    except (OSError, subprocess.TimeoutExpired):
        return False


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
    elif len(g.results) == n or (code and all(ok for _, ok, _ in g.results[n:])):
        # it reported nothing (an error while its window starts is only printed, and it
        # exits 0), or it failed without a FAIL line (a crash after a PASS): it didn't finish
        last = [ln for ln in err.splitlines() if ln.strip()][-1:] or [f"exit {code}"]
        g.check(f"{script} ran to the end", False, last[0])
