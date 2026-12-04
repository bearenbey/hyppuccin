"""./test quick: what to run after any change (a few seconds).

  rice doctor        the live setup, read only: hardcoded colours and sizes, every
                     theme complete, Hyprland's config errors, each bar script run
                     once, the drawers' names, shell scripts, ~/.config paths;
                     outside Hyprland (GitHub's tests) not the bar scripts or paths
  Python             every Python file in the project compiles
  Defaults           every setting in rice.toml has a default of its type, so a
                     deleted one is at hyppuccin's value (tools/leadfile.py DEFAULTS)
  Templates          every *.tmpl drawn in a dark and a light theme, from an empty
                     rice.toml (every setting at its default) and with reduce motion, in
                     a scratch copy, and each result read back as what it is (JSON, TOML,
                     Lua …)
  Settings pages     every page builds and its live views load, in a scratch copy
                     with its own state, in a window that's never shown; again from
                     an empty rice.toml
  install.sh         --dry-run --no-packages in a scratch copy with a home of its own,
                     sudo and the session's tools stood in: it runs to the end, changes
                     nothing, never calls sudo, and sums up the config links
  Super + E          hypr/scripts/files.py with stand-in apps: it opens the file manager
                     that's installed (never kitty, which also opens folders), a terminal
                     one in kitty, your default for folders first, and with none a
                     notification
  Pop-up quiet       tools/term.sh's on_screen with a stand-in hyprctl: a pop-up's
                     window counts as on screen only on a workspace that's shown, so
                     its notification goes out only when it isn't"""
import hashlib
import importlib.machinery
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import time
import tomllib
import xml.etree.ElementTree as ET
from pathlib import Path

import leadfile
from lib import NOT_COPIED, ROOT, gtk_script, has_display, in_hyprland, own_dirs, scratch_tree


def doctor(g, _ctx):
    r = subprocess.run([str(ROOT / "rice"), "doctor"], capture_output=True, text=True, timeout=180,
                       stdin=subprocess.DEVNULL)
    ran = re.search(r"ran (\d+) module scripts", r.stdout)
    # Outside a Hyprland session (GitHub's tests, a TTY) there's no installed desktop to
    # look at: the bar scripts it runs and the ~/.config paths it looks for aren't there,
    # so only what it reads from the project counts
    live = in_hyprland()
    section, left_out = "", 0
    for line in r.stdout.splitlines():
        if not line.startswith(" "):
            section = line.rstrip(":")
        elif line.strip() in ("ok", "") or line.strip().startswith(("ran ", "no hardcoded")):
            continue
        elif not live and (section.startswith("Bar modules")
                           or re.search(r": ~/\.config/\S+ doesn't exist$", line)):
            left_out += 1
        else:
            g.check(section, False, line.strip())
    last = ((r.stderr or r.stdout).strip().splitlines() or [""])[-1]   # its last line, for a failure's detail
    if live:
        g.summary = "colours and sizes, themes, Hyprland config, " + \
                    (f"{ran[1]} bar scripts" if ran else "bar scripts") + ", drawers, shell scripts"
        g.check("rice doctor", r.returncode == 0, last)
    else:
        g.summary = "colours and sizes, themes, drawers, shell scripts " \
                    "(no Hyprland session: not the bar scripts or ~/.config paths)"
        total = re.search(r"^(\d+) problem\(s\)\.$", r.stdout, re.M)   # it ran to the end
        g.check("rice doctor", r.returncode == 0 or (total and int(total[1]) == left_out), last)


def python_files(root=ROOT):
    """The project's Python: *.py, and scripts whose first line names python."""
    out = []
    for d, dirs, files in os.walk(root):
        dirs[:] = sorted(x for x in dirs if x not in NOT_COPIED)   # pruned, not walked: distro/ and qemu/ are big
        out += [Path(d, f) for f in sorted(files) if Path(d, f).suffix in (".py", "")]
    return [p for p in out if p.suffix == ".py" or is_python_script(p)]


def is_python_script(path):
    try:
        with path.open("rb") as f:
            first = f.readline(200)
    except OSError:
        return False
    return first.startswith(b"#!") and b"python" in first


def python(g, _ctx):
    files = python_files()
    for path in files:
        try:
            compile(path.read_bytes(), str(path), "exec", dont_inherit=True)
            g.check(str(path.relative_to(ROOT)), True)
        except (SyntaxError, ValueError) as e:
            g.check(str(path.relative_to(ROOT)), False, f"line {getattr(e, 'lineno', '?')}: {e.msg if isinstance(e, SyntaxError) else e}")
    g.summary = f"{len(files)} files compile"


OWN_TABLES = {("keybinds",), ("input", "mice")}   # tables of your own: no defaults


def same_kind(a, b):
    number = (int, float)
    if isinstance(a, bool) or isinstance(b, bool):
        return type(a) is type(b)
    return (isinstance(a, number) and isinstance(b, number)) or type(a) is type(b)


def defaults(g, _ctx):
    """Every setting in rice.toml has a default in leadfile.DEFAULTS, of its type."""
    count = 0

    def walk(table, d, path):
        nonlocal count
        for k, v in table.items():
            here = path + (k,)
            if here in OWN_TABLES:
                continue
            if isinstance(v, dict):
                walk(v, d.get(k) if isinstance(d.get(k), dict) else {}, here)
                continue
            count += 1
            name = ".".join(here)
            if k not in d:
                g.check(name, False, "has no default: add it to DEFAULTS in tools/leadfile.py")
            else:
                g.check(name, same_kind(v, d[k]),
                        f"is a {type(v).__name__} in rice.toml, its default a {type(d[k]).__name__}")
    walk(tomllib.loads((ROOT / "rice.toml").read_text()), leadfile.DEFAULTS, ())
    g.summary = f"each of the {count} settings in rice.toml has one"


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


def braces(text):
    """CSS and rasi: comments and strings out, then { and } must pair up."""
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    depth = 0
    for ch in text:
        depth += (ch == "{") - (ch == "}")
        if depth < 0:
            return "a } without its {"
    return "" if depth == 0 else f"{depth} {{ not closed"


def problem(rice, out):
    """Why a drawn file isn't what its name says it is, or ""."""
    text = out.read_text()
    kind = out.suffix
    try:
        if kind == ".json":
            json.loads(text)
        elif kind == ".jsonc":
            json.loads(rice.strip_jsonc(text))
        elif kind == ".toml":
            tomllib.loads(text)
        elif kind == ".py":
            compile(text, str(out), "exec", dont_inherit=True)
        elif kind == ".svg":
            ET.fromstring(text)
        elif kind in (".css", ".rasi"):
            return braces(text)
        elif kind in (".lua", ".sh", ".fish"):
            cmd = {".lua": ["luac", "-p", "-"], ".sh": ["bash", "-n"], ".fish": ["fish", "--no-execute"]}[kind]
            if shutil.which(cmd[0]):
                r = subprocess.run(cmd, input=text, capture_output=True, text=True, timeout=20)
                return (r.stderr.strip().splitlines() or ["doesn't parse"])[-1] if r.returncode else ""
    except (ValueError, SyntaxError, ET.ParseError) as e:
        return str(e).splitlines()[0]
    return ""


def templates(g, ctx):
    tree = scratch_tree(ctx.base / "templates", stub_rice=False)   # only drawn here: no apply, no reloads
    rice = load_rice(tree)
    lead = tree / "rice.toml"
    current = tomllib.loads(lead.read_text())["theme"]
    want = "light" if rice.theme_variant(current) == "dark" else "dark"
    other = next(n for n in rice.theme_names() if rice.theme_variant(n) == want)
    tmpls = sorted(rice.templates())
    full = lead.read_text()
    reduced = leadfile.with_key(full, "accessibility", "reduce_motion", True)
    for how, text in ((f"in {current}", leadfile.with_key(full, None, "theme", current)),
                      (f"in {other}", leadfile.with_key(full, None, "theme", other)),
                      ("from an empty rice.toml", ""),   # every setting at its default
                      ("with reduce motion", reduced)):  # motion.duration 0: the still versions
        leadfile.write_atomic(lead, text)
        try:
            rice.render_all(rice.context())
        except (SystemExit, Exception) as e:   # rice reports a template error by exiting
            g.check(f"draws {how}", False, getattr(e, "code", None) or f"{type(e).__name__}: {e}")
            continue
        for t in tmpls:
            out = t.with_suffix("")
            why = problem(rice, out)
            g.check(f"{out.relative_to(tree)} {how}", not why, why)
    g.summary = f"{len(tmpls)} templates in {current}, in {other} and from an empty rice.toml, each read back"


def pages(g, ctx, empty=False):
    if not has_display():
        g.skip("no display to build them on")
        return
    base = ctx.base / "pages"
    tree = scratch_tree(base / "tree")
    if empty:
        (tree / "rice.toml").write_text("")
    gtk_script(g, "gtk_pages.py", tree, own_dirs(base), log=ctx.log)
    g.summary = f"{sum(r[0].endswith('builds') for r in g.results)} pages build, their live views load"


# what install.sh may call: stand-ins that only note the call (and fail, like a missing tool)
STAND_INS = ("sudo", "systemctl", "gsettings", "hyprctl", "loginctl", "chsh", "pkill", "notify-send",
             "paru", "mkinitcpio", "plymouth-set-default-theme")


def tree_state(root):
    return {p: hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() and not p.is_symlink() else None
            for p in sorted(root.rglob("*"))}


def install(g, ctx):
    tree = scratch_tree(ctx.base / "tree")
    stand_ins, calls = ctx.base / "bin", ctx.base / "calls.log"
    stand_ins.mkdir()
    for name in STAND_INS:
        (stand_ins / name).write_text(f'#!/bin/sh\necho "{name} $*" >> "{calls}"\nexit 1\n')
        (stand_ins / name).chmod(0o755)
    before = tree_state(tree)
    for verbose in (False, True):
        home = ctx.base / ("home-verbose" if verbose else "home")
        home.mkdir()
        env = {"PATH": f"{stand_ins}:/usr/bin", "HOME": str(home), "USER": os.environ.get("USER", "user"),
               "LANG": "C.UTF-8", "TERM": "dumb"}
        r = subprocess.run([str(tree / "install.sh"), "--dry-run", "--no-packages", *(["--verbose"] if verbose else [])],
                           env=env, capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
        out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
        how = " (--verbose)" if verbose else ""
        g.check(f"runs to the end{how}", r.returncode == 0 and re.search(r"^ok\s+Done", out, re.M),
                f"exit {r.returncode}: " + " / ".join(out.strip().splitlines()[-4:]))
        g.check(f"changes nothing in the home{how}", not any(home.iterdir()), sorted(map(str, home.rglob("*")))[:5])
        total = re.findall(r"Linked (\d+) configs into ~/\.config and (\d+) commands into ~/\.local/bin", out)
        each = re.findall(r"Linked ~/\S+ → ", out)
        if verbose:
            g.check("--verbose lists each config link, then sums them up",
                    total and len(each) == sum(map(int, total[0])), f"{len(each)} listed, {total}")
        else:
            g.check("the config links are one line", len(total) == 1 and not each, f"{total}, {len(each)} listed")
    g.check("changes nothing in the project", tree_state(tree) == before)
    called = calls.read_text().splitlines() if calls.exists() else []
    g.check("never calls sudo", not any(c.startswith("sudo") for c in called), [c for c in called if c.startswith("sudo")])
    g.summary = "a dry run in a scratch copy runs to the end and changes nothing"


# Stand-in apps for SUPER+E: desktop file → (Exec, Categories, more lines)
APPS = {
    "kitty-open": ("kitty +open %U", "System;TerminalEmulator;", ""),
    "org.kde.dolphin": ("dolphin %u", "Qt;KDE;System;FileTools;FileManager;", ""),
    "thunar": ("thunar %F", "System;FileTools;FileManager;", ""),
    "yazi": ("yazi %u", "Utility;Core;System;FileTools;FileManager;ConsoleOnly;", "Terminal=true\n"),
}


def file_manager(g, ctx):
    base = ctx.base / "files"
    bins, calls = base / "bin", base / "calls.log"
    bins.mkdir(parents=True)
    for name in ("kitty", "notify-send", "dolphin", "thunar", "yazi"):   # each says how it was run
        (bins / name).write_text(f'#!/bin/sh\necho "{name} $*" >> "{calls}"\n')
        (bins / name).chmod(0o755)
    cases = [   # (check, installed apps, default for folders, what runs: start of the line)
        ("with no file manager, a notification says so", ["kitty-open"], None, "notify-send -a File manager"),
        ("opens dolphin, not kitty (which opens folders too)", ["kitty-open", "org.kde.dolphin"], None, "dolphin HOME"),
        ("a file manager for the terminal opens in kitty, at home", ["kitty-open", "yazi"], None, "kitty --directory HOME -e yazi"),
        ("your default for folders comes first", ["org.kde.dolphin", "thunar"], "thunar", "thunar HOME"),
        ("never kitty, even as the default for folders", ["kitty-open", "thunar"], "kitty-open", "thunar HOME"),
    ]
    for i, (what, apps, default, want) in enumerate(cases):
        case = base / f"case-{i}"
        home, apps_dir, config, empty = case / "home", case / "share/applications", case / "config", case / "empty"
        for d in (home, apps_dir, config, empty):
            d.mkdir(parents=True)
        for app in apps:
            exe, categories, more = APPS[app]
            (apps_dir / f"{app}.desktop").write_text(f"[Desktop Entry]\nType=Application\nName={app}\nExec={exe}\n"
                                                     f"Categories={categories}\nMimeType=inode/directory;\n{more}")
        if default:
            (config / "mimeapps.list").write_text(f"[Default Applications]\ninode/directory={default}.desktop\n")
        calls.unlink(missing_ok=True)
        env = {"PATH": f"{bins}:/usr/bin", "HOME": str(home), "LANG": "C.UTF-8",
               "XDG_DATA_HOME": str(empty), "XDG_DATA_DIRS": str(case / "share"),
               "XDG_CONFIG_HOME": str(config), "XDG_CONFIG_DIRS": str(empty)}
        r = subprocess.run([sys.executable, "-B", str(ROOT / "hypr/scripts/files.py")], env=env,
                           capture_output=True, text=True, timeout=30)
        for _ in range(60):   # an app starts in the background
            if calls.exists() and calls.read_text().strip():
                break
            time.sleep(0.05)
        ran = calls.read_text().strip() if calls.exists() else ""
        g.check(what, r.returncode == 0 and ran.startswith(want.replace("HOME", str(home))),
                f"exit {r.returncode}, ran: {ran or 'nothing'} {r.stderr.strip()[-300:]}")
    g.summary = "opens the file manager that's installed, or says there's none"


def on_screen(g, ctx):
    bins = ctx.base / "on_screen/bin"
    bins.mkdir(parents=True)
    # two monitors: workspace 1 on one, workspace 4 and the special workspace -98 on the other
    monitors = [{"activeWorkspace": {"id": 1}, "specialWorkspace": {"id": 0}},
                {"activeWorkspace": {"id": 4}, "specialWorkspace": {"id": -98}}]
    clients = [{"pid": pid, "workspace": {"id": ws}} for pid, ws in ((111, 1), (222, 9), (333, -98), (444, 4))]
    (bins / "hyprctl").write_text(f"#!/bin/sh\ncase \"$2\" in\n  monitors) echo '{json.dumps(monitors)}' ;;\n"
                                  f"  clients) echo '{json.dumps(clients)}' ;;\nesac\n")
    (bins / "hyprctl").chmod(0o755)
    cases = [("on the workspace that's shown", "111", True),
             ("on a monitor's open special workspace", "333", True),
             ("on the other monitor's workspace", "444", True),
             ("not on a workspace that's hidden", "222", False),
             ("not when its window is gone", "555", False),
             ("not outside kitty", "", False)]
    for what, pid, want in cases:
        env = {"PATH": f"{bins}:/usr/bin", "HOME": str(ctx.base), "LANG": "C.UTF-8", "KITTY_PID": pid}
        r = subprocess.run(["bash", "-c", f". {ROOT / 'tools/term.sh'}; on_screen"], env=env,
                           capture_output=True, text=True, timeout=10)
        g.check(f"on screen {what}" if want else what, (r.returncode == 0) == want,
                f"exit {r.returncode} {r.stderr.strip()[-300:]}")
    g.summary = "a pop-up's notification goes out only when its window isn't on screen"


GROUPS = [("rice doctor", doctor), ("Python", python), ("Defaults", defaults), ("Templates", templates),
          ("Settings pages", pages),
          ("Settings pages, from an empty rice.toml", lambda g, ctx: pages(g, ctx, empty=True)),
          ("install.sh", install), ("Super + E", file_manager), ("Pop-up quiet", on_screen)]
