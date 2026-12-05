"""./test quick: what to run after any change (a few seconds).

  hyppuccin doctor   the live setup, read only: hardcoded colours and sizes, every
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
                     an empty rice.toml. The User page's picture chooser lists the
                     pictures it can read, with no deprecated GTK call
  install.sh         --dry-run --no-packages in a scratch copy with a home of its own,
                     sudo and the session's tools stood in: it runs to the end, changes
                     nothing, never calls sudo, and sums up the config links
  Super + E          hypr/scripts/files.py with stand-in apps: it opens the file manager
                     that's installed (never kitty, which also opens folders), a terminal
                     one in kitty, your default for folders first, and with none a
                     notification
  Pop-up quiet       tools/term.sh's on_screen with a stand-in hyprctl: a pop-up's
                     window counts as on screen only on a workspace that's shown, so
                     its notification goes out only when it isn't
  Shortcuts          tools/shortcuts.py against the rest: rice.toml's [shortcuts.*] are
                     its defaults, every name is bound in hyprland.lua and nothing else
                     is, Neovim maps no key of its own, the defaults clash nowhere
  Stock keys         every default is the app's own key (DESIGN.md → Stock keys only):
                     Hyprland's example config (but hyppuccin's three), kitty's and
                     tmux's own maps, read from the apps where they're installed
  Shortcut keys      the keys read right in each app's words (a moved one frees its old
                     key), the drawn keys.conf files load in tmux and kitty, and Neovim
                     maps the keys you give at once
  App drawer tools   the tools without a key are in the app drawer, their scripts run
                     the right commands (stand-ins for hyprshot, rofi, cliphist…)
  Bar facts          what the bar's scripts work out from what they read (the Wi-Fi band)
  Design rules       DESIGN.md rules a reading of the files can check: the notification
                     centre's one subject, the power menu's keys, the glyphs (search,
                     coffee, Neovim's and the prompt's dots and arrows), no window shadow,
                     the apps' own keys, kitty's bell with reduce motion, every program's
                     --help and unknown option (stderr, exit 2), rice's subcommands, and
                     a time of day as the bar's clock shows it"""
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

import doctor as checks   # tools/doctor.py: its JSONC reader
import leadfile
import shortcuts
from lib import NOT_COPIED, OWN_TABLES, ROOT, gtk_script, has_display, in_hyprland, own_dirs, scratch_tree, shipped_lead
from term import listed   # tools/term.py: "a, b and c"


def doctor(g, ctx):
    # on a scratch copy, so it reads rice.toml as shipped (rice check reads its shortcuts):
    # your own keys never fail it. The installed desktop it looks at is the same.
    # stderr into stdout, in order: each problem (an error line, on stderr) under its step
    tree = scratch_tree(ctx.base / "tree", stub_rice=False)
    r = subprocess.run([str(tree / "hyppuccin"), "doctor"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, timeout=180, stdin=subprocess.DEVNULL)
    ran = re.search(r"Each of the (\d+) module scripts", r.stdout)
    # Outside a Hyprland session (GitHub's tests, a TTY) there's no installed desktop to
    # look at: the bar scripts it runs and the ~/.config paths it looks for aren't there,
    # so only what it reads from the project counts
    live = in_hyprland()
    section, left_out = "", 0
    for line in r.stdout.splitlines():   # not a terminal: plain marks (==>, ok, error:)
        if m := re.match(r"==>\s+(.*?)(?:\s+\d+/\d+)?$", line):
            section = m[1]
        elif m := re.match(r"\s+error:\s+(.*)", line):   # a problem under a step (the result isn't indented)
            if not live and (section.startswith("Bar modules") or re.search(r": ~/\.config/\S+ doesn't exist$", m[1])):
                left_out += 1
            else:
                g.check(section, False, m[1])
    last = (r.stdout.strip().splitlines() or [""])[-1]   # its result, for a failure's detail
    if live:
        g.summary = "colours and sizes, themes, Hyprland config, " + \
                    (f"{ran[1]} bar scripts" if ran else "bar scripts") + ", drawers, shell scripts"
        g.check("hyppuccin doctor", r.returncode == 0, last)
    else:
        g.summary = "colours and sizes, themes, drawers, shell scripts " \
                    "(no Hyprland session: not the bar scripts or ~/.config paths)"
        total = re.search(r"^error:\s+(\d+) problems? \(", r.stdout, re.M)   # it ran to the end
        g.check("hyppuccin doctor", r.returncode == 0 or (total and int(total[1]) == left_out), last)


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


def defaults(g, _ctx):
    """Every setting in rice.toml (as shipped: shipped_lead) has a default in
    leadfile.DEFAULTS, and the tests' copy of it holds those defaults, so your own
    settings never fail a test (DESIGN.md → Tests in seconds). On GitHub, where
    rice.toml is the shipped file itself, each of its values is that default."""
    count, off = 0, []

    def walk(table, d, path):
        nonlocal count
        for k, v in table.items():
            here = path + (k,)
            if ".".join(here) in OWN_TABLES:
                continue
            if isinstance(v, dict):
                walk(v, d.get(k) if isinstance(d.get(k), dict) else {}, here)
                continue
            count += 1
            name = ".".join(here)
            g.check(f"{name} has a default", k in d, "add it to DEFAULTS in tools/leadfile.py")
            if k in d and v != d[k]:
                off.append(f"{name} = {v!r}")
    shipped = tomllib.loads(shipped_lead())
    walk(shipped, leadfile.DEFAULTS, ())
    for table in OWN_TABLES:   # [input.mice]: in the file, empty
        t = shipped
        for k in table.split("."):
            t = t.get(k, {}) if isinstance(t, dict) else {}
        if t:
            off.append(f"[{table}] {', '.join(t)}")
    g.check("the tests' rice.toml has every setting at its default, and your own tables empty", not off, off[:6])
    if os.environ.get("GITHUB_ACTIONS") == "true":   # there rice.toml is the file hyppuccin ships
        yours = tomllib.loads((ROOT / "rice.toml").read_text())
        g.check("rice.toml has every setting at its default (leadfile.DEFAULTS)", yours == shipped,
                sorted({k for k in yours if yours[k] != shipped.get(k)} | {k for k in shipped if k not in yours}))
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


def problem(out):
    """Why a drawn file isn't what its name says it is, or ""."""
    text = out.read_text()
    kind = out.suffix
    try:
        if kind == ".json":
            json.loads(text)
        elif kind == ".jsonc":
            json.loads(checks.strip_jsonc(text))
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
            why = problem(out)
            g.check(f"{out.relative_to(tree)} {how}", not why, why)
    g.summary = (f"{len(tmpls)} templates in {current}, in {other}, from an empty rice.toml and with reduce "
                 "motion, each read back")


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
        g.check(f"runs to the end{how}", r.returncode == 0 and re.search(r"^\s+Dry run: nothing was changed$", out, re.M),
                f"exit {r.returncode}: " + " / ".join(out.strip().splitlines()[-4:]))
        # DESIGN.md: everything it says is true today. A done line says what it would do
        # ("Would link …"); "ok" also marks what's already so ("fish is your shell")
        done = [m[1] for m in re.finditer(r"^\s*ok\s+(.*)$", out, re.M)]
        said_done = [d for d in done if re.match(r"(?!Skipped\b)(\w+ed|Wrote|Made|Set|Built|Drew|Rebuilt|Left|Done)\b", d)]
        g.check(f"says nothing as done: each done line is what it would do{how}",
                not said_done and any(d.startswith("Would ") for d in done), said_done[:3])
        g.check(f"changes nothing in the home{how}", not any(home.iterdir()), sorted(map(str, home.rglob("*")))[:5])
        total = re.findall(r"Would link (\d+) configs into ~/\.config and (\d+) commands into ~/\.local/bin", out)
        each = re.findall(r"Would link ~/\S+ → ", out)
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
        ("with no file manager, a notification says so, and stderr and exit status 1", ["kitty-open"], None, "notify-send -a File manager"),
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
        # none installed is a problem: stderr and exit status 1 say it too (DESIGN.md → Programs)
        problem = want.startswith("notify-send")
        said = not problem or "no file manager installed" in r.stderr
        g.check(what, r.returncode == (1 if problem else 0) and said and ran.startswith(want.replace("HOME", str(home))),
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


def drawer_tools(g, ctx):
    """hyppuccin's tools have no keys (DESIGN.md → Stock keys only): install.sh puts each
    in the app drawer, under its name in Settings → Shortcuts, and the scripts run the
    right commands (hyprshot, satty, rofi, cliphist and wl-copy stood in for)."""
    import shlex
    lines = (ROOT / "install.sh").read_text().replace("\\\n", " ").splitlines()
    entries = [shlex.split(ln)[1:] for ln in lines if ln.startswith("desktop_entry hyppuccin-")]
    named = {e[1]: e[3].replace("$tools/", "") for e in entries}
    tools = [s.desc.split("|")[1] for s in shortcuts.DESKTOP
             if s.desc.startswith("Tools|") and s.name not in ("wallpaper", "vpn_check")]
    g.check("every tool without a key is in the app drawer, by the same name", sorted(named) == sorted(tools),
            {"drawer": sorted(named), "Settings": sorted(tools)})
    scripts = {cmd.split()[0] for cmd in named.values()}
    g.check("…and its script is there to run", all(os.access(ROOT / "hypr/scripts" / s, os.X_OK) for s in scripts),
            [s for s in scripts if not os.access(ROOT / "hypr/scripts" / s, os.X_OK)])
    long = [n for n in named if len(n) > 18]
    g.check("…with a name the drawer shows whole (18 characters)", not long, long)

    bins, calls, copied = ctx.base / "drawer/bin", ctx.base / "drawer/calls", ctx.base / "drawer/copied"
    home = ctx.base / "drawer/home"
    bins.mkdir(parents=True)
    log = f'echo "$(basename "$0") $*" >> {calls}\n'
    stubs = {"hyprshot": log, "satty": log + "cat >/dev/null\n",
             "rofi": log + 'case $PICK in esc) exit 1 ;; *) printf "%s\\n" "$PICK" ;; esac\n',
             "cliphist": log + 'case $1 in list) printf "7\\tthe text\\n" ;; decode) cut -f2- ;; esac\n',
             "wl-copy": log + f"cat > {copied}\n"}
    for name, body in stubs.items():
        (bins / name).write_text("#!/bin/bash\n" + body)
        (bins / name).chmod(0o755)

    def run(cmd, pick=""):
        for f in (calls, copied):
            f.unlink(missing_ok=True)
        env = {"PATH": f"{bins}:/usr/bin", "HOME": str(home), "PICK": pick}
        r = subprocess.run(["bash", str(ROOT / "hypr/scripts" / cmd.split()[0]), *cmd.split()[1:]], env=env,
                           capture_output=True, text=True, timeout=10)
        return r, (calls.read_text().strip().splitlines() if calls.exists() else [])

    shots = f"-o {home}/Pictures/Screenshots "
    for cmd, want in [("screenshot.sh region", ["hyprshot " + shots + "-m region"]),
                      ("screenshot.sh window", ["hyprshot " + shots + "-m window"]),
                      ("screenshot.sh screen", ["hyprshot " + shots + "-m active -m output"]),
                      ("screenshot.sh draw", ["hyprshot -m region --raw", "satty --filename -"])]:
        r, ran = run(cmd)
        g.check(f"{cmd}: {want[-1].split(' -m ', 1)[-1] if len(want) == 1 else 'satty draws on a region'}",
                r.returncode == 0 and sorted(ran) == sorted(want), f"exit {r.returncode}, ran {ran}")
    for cmd, mode in [("pick.sh emoji", "-modi emoji"), ("pick.sh calculator", "-modi calc")]:
        r, ran = run(cmd)
        g.check(f"{cmd}: rofi's {mode.split()[1]} menu", r.returncode == 0 and ran[:1] and ran[0].startswith(f"rofi {mode}"),
                f"exit {r.returncode}, ran {ran}")
    r, ran = run("pick.sh clipboard", "7\tthe text")
    g.check("pick.sh clipboard: what you pick is copied again",
            r.returncode == 0 and copied.exists() and copied.read_text() == "the text\n", f"exit {r.returncode}, ran {ran}")
    r, ran = run("pick.sh clipboard", "esc")
    g.check("…and Esc leaves the clipboard as it is", r.returncode == 0 and not copied.exists(), f"ran {ran}")
    r, _ = run("screenshot.sh")
    g.check("a script asked for nothing says how to use it", r.returncode == 2 and "usage" in r.stderr, r.stderr)
    g.summary = f"{len(named)} tools in the app drawer, their scripts run the right commands"


def shortcut_names(g, _ctx):
    """The names in tools/shortcuts.py are the ones hyprland.lua binds, and rice.toml's
    (as shipped: shipped_lead, so the keys you gave never fail it)."""
    shipped = tomllib.loads(shipped_lead()).get("shortcuts", {})
    g.check("rice.toml has [shortcuts.*] for the desktop, kitty, tmux and Neovim only",
            set(shipped) == set(shortcuts.APPS), sorted(shipped))
    for app in shortcuts.APPS:
        want = shortcuts.defaults()[app]
        g.check(f"rice.toml [shortcuts.{app}] lists every shortcut, and no other", shipped.get(app) == want,
                {k: (shipped.get(app, {}).get(k), v) for k, v in want.items() if shipped.get(app, {}).get(k) != v}
                | {k: "not in tools/shortcuts.py" for k in shipped.get(app, {}) if k not in want})
    g.check("the defaults clash nowhere and are all keys", not shortcuts.problems({"shortcuts": shipped}),
            shortcuts.problems({"shortcuts": shipped}))
    lua = (ROOT / "hypr/hyprland.lua").read_text()
    bound = set(re.findall(r'(?<![.\w])bind\("(\w+)"(?! \.\.)', lua))   # not hl.bind, not a loop's prefix
    loops = re.findall(r'(?<![.\w])bind\("(\w+_)" \.\.', lua)
    names = {s.name for s in shortcuts.DESKTOP}
    # a loop's names: its prefix and a direction or a number (focus_mode isn't focus_'s)
    looped = {n for n in names if any(re.fullmatch(re.escape(p) + r"(left|right|up|down|\d+)", n) for p in loops)}
    g.check("hyprland.lua binds every desktop shortcut by name", names <= bound | looped,
            sorted(names - bound - looped))
    g.check("…and no name tools/shortcuts.py doesn't have", bound <= names, sorted(bound - names))
    # shortcuts.lua maps only the keys you gave hyppuccin's commands (keys.lua)
    nvim = "".join(p.read_text() for p in (ROOT / "nvim").rglob("*.lua") if p.name != "shortcuts.lua")
    g.check("Neovim maps no key of its own (its dashboard, cheatsheet and pickers' keys are theirs)",
            all("buffer" in line for line in re.findall(r"keymap\.set\([^\n]*", nvim)),
            [line for line in re.findall(r"keymap\.set\([^\n]*", nvim) if "buffer" not in line])
    commands = set(re.findall(r'cmd\("(\w+)"', (ROOT / "nvim/lua/hyppuccin/autocmds.lua").read_text()))
    ours = {s.do.rstrip("!") for s in shortcuts.NVIM if not s.do.startswith(("Telescope", "NvimTree", "Mason", "Lazy"))}
    g.check("every hyppuccin command in Neovim is in Settings → Shortcuts → Neovim, and only those",
            ours == commands, (sorted(commands - ours), sorted(ours - commands)))
    g.summary = f"{sum(len(e) for e in shortcuts.CATALOGUE.values())} shortcuts, bound by name in step with rice.toml"


def lua_calls(text, call, consts=None):
    """[(first argument, the others…)] of each `call(…)` in Lua text. Loops are unrolled
    (`for _, d in ipairs({…})`, `for i = a, b`, a `local k = i % n` in them), and the loop's
    variables and consts put in; the first argument's `..` joined, the others' spaces
    dropped, so two configs' actions compare."""
    start = re.compile(r"(?<![\w.])" + re.escape(call) + r"\(")

    def put(s, env):
        for k, v in env.items():
            s = re.sub(rf"(?<![\w\"]){k}(?![\w\"])", v, s)
        return s

    def args(line, env):
        parts, cur, depth, quote, esc = [], "", 0, "", False
        for ch in line[start.search(line).end():]:
            if quote:
                cur += ch
                esc, quote = (False, quote) if esc else (ch == "\\", "" if ch == quote else quote)
                continue
            if ch in "\"'":
                quote = ch
            elif ch in "({[":
                depth += 1
            elif ch in ")}]":
                if not depth:
                    parts.append(cur)
                    break
                depth -= 1
            elif ch == "," and not depth:
                parts.append(cur)
                cur = ""
                continue
            cur += ch
        first = "".join(p.strip().strip('"') for p in put(parts[0], env).split(".."))
        return (first, *(re.sub(r"\s+", "", put(p, env)) for p in parts[1:]))

    out, lines, n = [], text.splitlines(), 0
    while n < len(lines):
        line = lines[n].split("--")[0] if not start.search(lines[n]) else lines[n]
        each = re.match(r"\s*for _, (\w+) in ipairs\(\{(.*)\}\) do", line)
        count = re.match(r"\s*for (\w+) = (\d+), (\d+) do", line)
        if each or count:
            body = []
            n += 1
            while lines[n].strip() != "end":
                body.append(lines[n])
                n += 1
            var = (each or count)[1]
            values = re.findall(r'"[^"]*"', each[2]) if each else [str(i) for i in range(int(count[2]), int(count[3]) + 1)]
            for v in values:
                env = dict(consts or {}, **{var: v})
                for b in body:
                    if (m := re.match(r"\s*local (\w+) = (\w+) % (\d+)", b)) and m[2] == var:
                        env[m[1]] = str(int(v) % int(m[3]))
                    elif start.search(b):
                        out.append(args(b, env))
        elif start.search(line):
            out.append(args(line, consts or {}))
        n += 1
    return out


def left_out(summary, left):
    """A group's summary, saying what wasn't there to check (CI has none of the apps)."""
    return summary + (f"; {listed(left)} not installed, so left out" if left else "")


# A job hyppuccin does its own way, on the example's key: what the example's action and
# ours must each match (regular expressions, on actions with their spaces dropped), and why
SAME_JOB = {
    "volume_up": (r"set-volume.*%\+", r"--output-volumeraise", "through swayosd, so the volume pop-up shows"),
    "volume_down": (r"set-volume.*%-", r"--output-volumelower", "through swayosd, so the volume pop-up shows"),
    "mute": (r"set-mute@DEFAULT_AUDIO_SINK@", r"--output-volumemute-toggle", "through swayosd, so the volume pop-up shows"),
    "mute_mic": (r"set-mute@DEFAULT_AUDIO_SOURCE@", r"--input-volumemute-toggle", "through swayosd, so the pop-up shows"),
    "brightness_up": (r"brightnessctl.*%\+", r'brightness\.\."up"', "brightness.py: an external screen too, over DDC/CI"),
    "brightness_down": (r"brightnessctl.*%-", r'brightness\.\."down"', "brightness.py: an external screen too, over DDC/CI"),
    "log_out": (r"hyprshutdown|exit\(\)", r"powermenu\.shlogout", "through the power menu, which asks first"),
}


def same_job(name, theirs, mine):
    """mine does what theirs does: the same action, or the same job hyppuccin's way (SAME_JOB)."""
    if mine == theirs:
        return True
    want = SAME_JOB.get(name)
    return bool(want and mine and re.search(want[0], theirs) and re.search(want[1], mine))


def stock_keys(g, ctx):
    """Every default is the app's own key for its own job (DESIGN.md → Stock keys only):
    Hyprland's example config, kitty's and tmux's defaults, read from the apps."""
    read, left = [], []
    example = Path("/usr/share/hypr/hyprland.lua")
    if example.is_file():
        read.append("Hyprland's example config")
        theirs = {k.upper(): a[0] for k, *a in lua_calls(example.read_text(), "hl.bind", {"mainMod": '"SUPER"'})}
        mine = {name: a[0] for name, *a in lua_calls((ROOT / "hypr/hyprland.lua").read_text(), "bind")}
        ours = {"wallpaper", "vpn_check", "screen_reader"}   # hyppuccin's three (DESIGN.md)
        off = [(s.name, k) for s in shortcuts.DESKTOP if s.name not in ours
               for k in shortcuts.as_list(s.keys) if shortcuts.hypr(k).upper() not in theirs]
        g.check("every desktop default is a key of Hyprland's example config (but hyppuccin's three)", not off, off)
        jobs = [(s.name, k, theirs[hk], mine.get(s.name)) for s in shortcuts.DESKTOP if s.name not in ours
                for k in shortcuts.as_list(s.keys) if (hk := shortcuts.hypr(k).upper()) in theirs
                and not same_job(s.name, theirs[hk], mine.get(s.name))]
        g.check("…each doing the job it does there (or that job hyppuccin's way, SAME_JOB)", not jobs, jobs)
        taken = [s.name for s in shortcuts.DESKTOP if s.name in ours
                 and any(shortcuts.hypr(k).upper() in theirs for k in shortcuts.as_list(s.keys))]
        g.check("…and hyppuccin's three are on keys it leaves free", not taken, taken)
    else:
        left.append("Hyprland's example config")
    if shutil.which("kitty"):
        # kitty +runpy exec()s this: names reach the lambda as defaults
        code = ("import sys, json; from kitty.config import load_config\n"
                "maps = lambda *a, lc=load_config: sorted(repr((str(k), sorted({str((d.rest, d.definition)) for d in v})))"
                " for k, v in lc(*a).keyboard_modes[''].keymap.items())\n"
                "print(json.dumps(maps() == maps(sys.argv[-1])))")
        conf = ctx.base / "kitty-stock.conf"   # the scratch folder: nothing written into the project
        conf.write_text("".join(f"map {shortcuts.kitty(s.keys)} {s.do}\n" for s in shortcuts.KITTY))
        r = subprocess.run(["kitty", "+runpy", code, str(conf)], capture_output=True, text=True, timeout=20)
        g.check("every kitty default is kitty's own map (mapped again, nothing changes)",
                r.stdout.strip() == "true", (r.stdout + r.stderr).strip()[-300:])
        read.append("kitty")
    else:
        left.append("kitty")
    if shutil.which("tmux"):
        sock = f"rice-stock-{os.getpid()}"
        r = subprocess.run(["tmux", "-L", sock, "-f", "/dev/null", "start-server", ";", "list-keys"],
                           capture_output=True, text=True, timeout=10)
        subprocess.run(["tmux", "-L", sock, "kill-server"], capture_output=True)
        stock = {}
        for line in r.stdout.splitlines():
            w = line.split()
            i = w.index("-T")
            parts = line.split(None, i + 3)
            key = parts[i + 2]
            key = key[1:] if key.startswith("\\") else key[1:-1] if len(key) > 2 and key[0] == key[-1] in "'\"" else key
            stock[(parts[i + 1], key)] = ("-r" in w[1:i], parts[-1].strip())
        off = []
        for s in shortcuts.TMUX[1:]:
            opts, cmd = shortcuts.tmux_split(s.do)
            if stock.get((shortcuts.tmux_table(opts), shortcuts.tmux(s.keys))) != ("-r" in opts, cmd):
                off.append(s.name)
        g.check("every tmux default is tmux's own bind", stock and not off, off)
        read.append("tmux")
    else:
        left.append("tmux")
    g.check("Neovim: none of hyppuccin's commands has a key out of the box (its keys are all its own)",
            all(s.keys == "" for s in shortcuts.NVIM), [s.name for s in shortcuts.NVIM if s.keys])
    g.summary = left_out(f"every default is the app's own key, read from {listed(read)}" if read
                         else "Neovim's commands have no keys", left)


def shortcut_keys(g, ctx):
    """Keys in each app's words, and the drawn files in tmux and kitty themselves."""
    for app, keys, want in (("desktop", "Super + Shift + Left", "SUPER + SHIFT + left"),
                            ("desktop", "super+.", "SUPER + period"), ("kitty", "Ctrl + Shift + A M", "ctrl+shift+a>m"),
                            ("kitty", "Ctrl + Shift + ]", "ctrl+shift+]"),
                            ("tmux", "Ctrl + B", "C-b"), ("tmux", "Shift + r", "R"), ("tmux", "Ctrl + Left", "C-Left"),
                            ("nvim", "\\ n", "<Bslash>n"), ("nvim", "Shift + n", "N"), ("nvim", "Ctrl + P", "<C-p>"),
                            ("nvim", "Space f f", "<Space>ff"), ("nvim", "Ctrl + W v", "<C-w>v"), ("nvim", "< x", "<lt>x")):
        got = {"desktop": shortcuts.hypr, "kitty": shortcuts.kitty, "tmux": shortcuts.tmux, "nvim": shortcuts.nvim}[app](keys)
        g.check(f"{app}: {keys} → {want}", got == want, got)
    g.check("Hyprland's keys read back (rice.toml [keybinds] before 2.1)",
            shortcuts.from_hypr("SUPER + SHIFT + left") == "Super + Shift + Left"
            and shortcuts.from_hypr("SUPER + Return") == "Super + Enter")
    g.check("at their defaults, kitty, tmux and Neovim get nothing of ours",
            shortcuts.kitty_lines({}) == "" and shortcuts.tmux_lines({}) == "set -g prefix C-b\nbind C-b send-prefix"
            and shortcuts.nvim_lines({}) == "",
            (shortcuts.kitty_lines({}), shortcuts.tmux_lines({}), shortcuts.nvim_lines({})))
    g.check("Neovim takes no key it can't see (Super, the mouse, media keys)",
            all(not shortcuts._ok(shortcuts.nvim, k) for k in ("Super + N", "Ctrl + LeftButton", "XF86AudioMute")))
    lead = {"shortcuts": {"tmux": {"new_window": "t", "next_window": "N"}, "kitty": {"copy": "Ctrl + C"},
                          "desktop": {"close_window": "Super + Hyper + Q"}}}
    tm = shortcuts.tmux_lines(lead, warn=lambda _t: None).splitlines()
    g.check("tmux: a moved key is bound, its default key unbound",
            "unbind c" in tm and "unbind n" in tm and "bind N next-window" in tm and "bind t new-window" in tm, tm)
    km = shortcuts.kitty_lines(lead, warn=lambda _t: None).splitlines()
    g.check("kitty: a moved key is mapped; its default key reaches the program again",
            "map ctrl+shift+c" in km and any(m.split()[:2] == ["map", "ctrl+c"] for m in km)
            and not any("paste_from_clipboard" in m for m in km), km)
    said = []
    hy = shortcuts.hypr_table(lead, warn=said.append)
    g.check("a key that isn't one is left out, and said", "close_window = { desc = \"Windows|Close window\", keys = {  } }"
            in hy and said and "Hyper" in said[0], said)
    loaded, left = [], []
    if shutil.which("tmux"):
        sock = f"rice-test-{os.getpid()}"
        # the whole prefix table: send-prefix is on your prefix, whichever key you gave it
        r = subprocess.run(["tmux", "-L", sock, "-f", "/dev/null", "start-server", ";", "source-file",
                            str(ROOT / "tmux/keys.conf"), ";", "list-keys", "-T", "prefix"],
                           capture_output=True, text=True, timeout=10)
        subprocess.run(["tmux", "-L", sock, "kill-server"], capture_output=True)
        g.check("tmux/keys.conf loads in tmux", r.returncode == 0 and "send-prefix" in r.stdout,
                (r.stdout + r.stderr).strip()[-300:])
    (loaded if shutil.which("tmux") else left).append("tmux")
    if shutil.which("kitty"):
        code = ("import sys; from kitty.config import load_config; "
                "o = load_config(sys.argv[-1]); print(len(o.keyboard_modes[''].keymap))")
        r = subprocess.run(["kitty", "+runpy", code, str(ROOT / "kitty/kitty.conf")],
                           capture_output=True, text=True, timeout=20)
        g.check("kitty.conf (with keys.conf) loads in kitty, without complaints", r.returncode == 0 and not r.stderr.strip(),
                (r.stdout + r.stderr).strip()[-300:])
    (loaded if shutil.which("kitty") else left).append("kitty")
    if shutil.which("nvim"):
        g.check("Neovim maps the keys you give, and follows keys.lua when it changes", *nvim_follows(ctx))
    (loaded if shutil.which("nvim") else left).append("Neovim")
    g.summary = left_out("keys in each app's words" + (f"; the drawn files load in {listed(loaded)}" if loaded else ""), left)


def nvim_follows(ctx):
    """A headless Neovim with a copy of nvim/ as its config: keys.lua drawn with a key
    for :Note is mapped at once, and cleared again; (ok, detail)."""
    cfg = ctx.base / "nvim-config"
    shutil.copytree(ROOT / "nvim", cfg / "nvim", ignore=shutil.ignore_patterns("lazy-lock.json"))
    keys = cfg / "nvim/lua/hyppuccin/keys.lua"
    keys.write_text("return {\n\n}\n")   # as shipped, no keys: the ones you gave never fail it
    given = shortcuts.nvim_lines({"shortcuts": {"nvim": {"new_note": "\\ n"}}})
    script = cfg / "follow.lua"
    script.write_text(f"""
vim.opt.rtp:prepend(vim.fn.stdpath("config"))
local sc = require("hyppuccin.shortcuts")
sc.setup()
local out = {{ vim.fn.maparg("<Bslash>n", "n") }}
local function draw(rows)
  local f = io.open({json.dumps(str(keys))}, "w")
  f:write("return {{\\n" .. rows .. "\\n}}\\n")
  f:close()
end
draw({json.dumps(given)})
vim.wait(3000, function() return vim.fn.maparg("<Bslash>n", "n") ~= "" end, 20)
out[2] = vim.fn.maparg("<Bslash>n", "n") .. " " .. tostring(sc.given.Note)
draw("")
vim.wait(3000, function() return vim.fn.maparg("<Bslash>n", "n") == "" end, 20)
out[3] = vim.fn.maparg("<Bslash>n", "n")
io.stdout:write(vim.json.encode(out))
""")
    env = dict(os.environ, XDG_CONFIG_HOME=str(cfg), XDG_STATE_HOME=str(ctx.base / "nvim-state"),
               XDG_DATA_HOME=str(ctx.base / "nvim-data"))
    r = subprocess.run(["nvim", "--headless", "--clean", "-l", str(script)], capture_output=True, text=True,
                       timeout=20, env=env)
    try:
        got = json.loads(r.stdout)
    except ValueError:
        return False, (r.stdout + r.stderr).strip()[-300:]
    return got == ["", "<Cmd>Note<CR> \\ n", ""], got


def design_rules(g, ctx):
    """DESIGN.md rules a reading of the files can check, beyond rice check's colours
    and sizes: what the 2026-12-04 review fixed stays fixed."""
    widgets = re.search(r'"widgets":\s*(\[[^\]]*\])', (ROOT / "swaync/config.json.tmpl").read_text())
    widgets = json.loads(widgets[1]) if widgets else None
    g.check("the notification centre has one subject: notifications (Make it simple)",
            widgets == ["title", "dnd", "notifications"], widgets)
    power = (ROOT / "rofi/scripts/powermenu.sh").read_text()
    g.check("the power menu has no letter keys of its own (Stock keys only)",
            "-kb-select" not in power and "kb-accept" not in power.replace("kb-accept-entry", ""), "kb- options found")
    rasi = {p.name: p.read_text() for p in (ROOT / "rofi").glob("*.rasi*")   # templates, not what they draw
            if not p.with_name(p.name + ".tmpl").exists()}
    images = [n for n, text in rasi.items() if re.search(r'filename:\s*"(system-search|edit-paste)"', text)]
    g.check("rofi's search icon is the magnify glyph, not an image (Icons)", not images, images)
    coffee = sorted(rel for p in python_files() + [*(ROOT / "hypr/scripts").glob("*.sh"), *(ROOT / "waybar").rglob("*.tmpl")]
                    if "F0176" in p.read_text(errors="replace") and (rel := str(p.relative_to(ROOT))))
    g.check("the coffee glyph means hyppuccin itself, and nothing else (Icons)",
            [c for c in coffee if c != "tests/quick.py"] == ["settings/pages/about.py", "tools/term.py"], coffee)
    hypr = (ROOT / "hypr/hyprland.lua").read_text()
    shadow = re.search(r"shadow = \{\s*enabled\s*=\s*(\w+)", hypr)
    g.check("windows cast no shadow (Shape, lines and glass)", shadow and shadow[1] == "false", shadow and shadow[0])
    tmux = (ROOT / "tmux/tmux.conf").read_text()
    g.check("tmux's copy mode and mouse are its own (Stock keys only)",
            not re.search(r"^\s*(setw?|set-option)\s.*mode-keys|^\s*bind\s.*Mouse", tmux, re.M))
    nvim = (ROOT / "nvim/lua/hyppuccin/options.lua").read_text()
    g.check("Neovim's keys do their own job: no whichwrap, no clipboard option (Stock keys only)",
            "whichwrap" not in nvim and not re.search(r"^\s*o\.clipboard", nvim, re.M))
    kitty = (ROOT / "kitty/kitty.conf").read_text()
    g.check("kitty copies with its own keys, not on select (Stock keys only)",
            not re.search(r"^\s*copy_on_select\s+(?!no)", kitty, re.M))
    bell = re.search(r"<% if a11y.reduce_motion %>(.*?)<% else %>", (ROOT / "kitty/theme.conf.tmpl").read_text(), re.S)
    g.check("kitty's bell doesn't flash with reduce motion (Motion)",
            bell and re.search(r"^visual_bell_duration\s+0\s*$", bell[1], re.M))
    # glyphs typed in where Material Design has one: the round dot and the prompt's arrows
    typed = sorted(str(p.relative_to(ROOT)) for p in [*(ROOT / "nvim").rglob("*.lua"), ROOT / "starship/starship.toml.tmpl"]
                   if re.search(r"\\u\{25CF\}|\\u\{25CC\}|[●❯❮]", p.read_text()))
    g.check("Neovim and the prompt draw their dots and arrows from Material Design (Icons)", not typed, typed)
    # Programs (tools/ and rofi/scripts/ too, hyppuccin decided on 2026-12-05): help on stdout
    # (exit 0), an unknown option on stderr (exit 2). In a scratch copy with a home of its
    # own, so a program that ignored the option would change nothing real
    tree = scratch_tree(ctx.base / "programs", stub_rice=False)
    env = own_dirs(ctx.base / "programs-home", home=True)
    off = []
    for cmd in (["./rice"], ["./hyppuccin"], ["./install.sh"], ["bash", "arch-install.sh"], ["./test"],
                ["hypr/scripts/setwall.sh"], ["hypr/scripts/vpncheck.sh"], ["tools/wallpaper.py"],
                ["tools/make-themes.py"], ["tools/icon-folders.sh"], ["rofi/scripts/apps-filter.py"],
                ["rofi/scripts/launcher.sh"], ["rofi/scripts/powermenu.sh"]):
        h = subprocess.run([*cmd, "--help"], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        u = subprocess.run([*cmd, "--no-such-option"], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        if not (h.returncode == 0 and h.stdout.strip() and u.returncode == 2 and u.stderr.strip() and not u.stdout.strip()):
            off.append((cmd[-1], h.returncode, u.returncode))
    g.check("--help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)", not off, off)
    # a subcommand refuses what it doesn't take, before it runs (rice plymouth --help
    # once redrew the boot splash)
    off = []
    for args in (["plymouth", "--help"], ["check", "--nope"], ["theme", "a", "b"], ["theme", "--help"],
                 ["set", "x"], ["apply", "--nope"]):
        r = subprocess.run(["./rice", *args], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        if not (r.returncode == 2 and r.stderr.strip() and not r.stdout.strip()):
            off.append((" ".join(args), r.returncode))
    g.check("rice's subcommands refuse what they don't take: stderr, exit 2, nothing run (Programs)", not off, off)

    # a time of day is shown as the bar's clock shows it ([bar] clock_24h): through
    # common.time_format (Settings: core.time_of_day), never a typed %H:%M
    typed = [f"{p.relative_to(ROOT)}:{n}" for p in sorted({*(ROOT / "waybar/scripts").glob("*.py"),
             *(ROOT / "settings").rglob("*.py"), *(ROOT / "hypr/scripts").glob("*.py")}) if p.name != "common.py"
             for n, line in enumerate(p.read_text().splitlines(), 1) if re.search(r"strftime\([^)]*%[HI]:%M", line)]
    g.check("a time of day follows the bar's 12- or 24-hour clock (common.time_format)", not typed, typed)

    # the live line without a terminal (a pipe, a file, CI): a program that works says
    # nothing (its output is for the log and --verbose); one that fails shows its last lines
    py = ("import sys; sys.path.insert(0, 'tools'); import term; "
          "term.live(['sh', '-c', 'echo working; exit ' + sys.argv[1]])")
    sh = '. tools/term.sh; DRY=0 VERBOSE=0 LOG=; LIVE_OUT=$(mktemp); live sh -c "echo working; exit $1"; rm -f "$LIVE_OUT"'
    quiet = {}
    for name, cmd in (("term.py", [sys.executable, "-I", "-B", "-c", py]), ("term.sh", ["bash", "-c", sh, "-"])):
        ok_run, bad_run = (subprocess.run([*cmd, code], cwd=ROOT, capture_output=True, text=True, timeout=10)
                           for code in ("0", "3"))
        quiet[name] = (ok_run.stdout + ok_run.stderr == "" and "working" in bad_run.stderr
                       and "working" not in bad_run.stdout)
    g.check("the live line runs quietly without a terminal, and a failure shows its last lines", all(quiet.values()), quiet)
    g.summary = ("notification centre, power menu keys, search glyph, coffee glyph, shadow, tmux, Neovim, kitty, "
                 "glyphs, help, subcommands, time of day, live line")


def bar_facts(g, _ctx):
    """What the bar's scripts work out from what they read, without a desktop: each fact
    a bug once got wrong."""
    sys.path.insert(0, str(ROOT / "waybar/scripts"))
    import wifi
    bands = {f: wifi.band(f) for f in ("5955 MHz", "5925 MHz", "5180 MHz", "2437 MHz")}
    g.check("Wi-Fi: 6 GHz from 5925 MHz, not 5 GHz by its first digit", bands == {
        "5955 MHz": "6 GHz", "5925 MHz": "6 GHz", "5180 MHz": "5 GHz", "2437 MHz": "2.4 GHz"}, bands)
    g.summary = "the Wi-Fi band"


GROUPS = [("hyppuccin doctor", doctor), ("Python", python), ("Defaults", defaults), ("Templates", templates),
          ("Settings pages", pages),
          ("Settings pages, from an empty rice.toml", lambda g, ctx: pages(g, ctx, empty=True)),
          ("install.sh", install), ("Super + E", file_manager), ("Pop-up quiet", on_screen),
          ("Shortcuts", shortcut_names), ("Stock keys", stock_keys), ("Shortcut keys", shortcut_keys),
          ("App drawer tools", drawer_tools), ("Bar facts", bar_facts), ("Design rules", design_rules)]
