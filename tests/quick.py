"""./test quick: what to run after any change (about 12 s).

  hyppuccin doctor   the live setup, read only: colours and sizes typed in by hand,
                     every theme complete, Hyprland's config errors, each bar script
                     run once, the drawers' names, shell scripts, ~/.config paths;
                     outside Hyprland (GitHub's tests) not the bar scripts or paths
  hyppuccin fetch    in a scratch copy with a home of its own: in a pipe, who@computer
                     and one "Label: value" line for each fact, nothing drawn; in a
                     terminal, the mug in the theme's magenta and accent beside the
                     facts; in a narrow one the facts alone, no line wider than it
  Python             every Python file in the project compiles
  Defaults           every setting in rice.toml has a default of its type, so a
                     deleted one is at hyppuccin's value (tools/leadfile.py DEFAULTS)
  Templates          every *.tmpl drawn in a dark and a light theme, from an empty
                     rice.toml (every setting at its default) and with reduce motion, in
                     a scratch copy, and each result read back as what it is (JSON, TOML,
                     Lua …); the note at the top of each in sentence case
  Settings pages     every page builds and its live views load, in a scratch copy
                     with its own state, in a window that's never shown; again from
                     an empty rice.toml. The User page's picture chooser lists the
                     pictures it can read, with no deprecated GTK call; Printing's
                     Start it looks again once the service is started
  install.sh         --dry-run --no-packages in a scratch copy with a home of its own,
                     sudo and the session's tools stood in: it runs to the end, changes
                     nothing, never calls sudo, sums up the config links, says it's a
                     dry run once and lists the commands only with --verbose; as a
                     part of arch-install.sh (--chroot) its steps are indented under
                     arch-install's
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
  Bar facts          what the bar's scripts work out from what they read (the Wi-Fi band);
                     the bar's signal reaches only the Waybar of its own session
  Home cleanup       tools/cleanup.py on a stand-in home, pacman.log and package list:
                     what a removed app left is found (folders, rc files, dotfiles,
                     reverse-DNS ids, Flatpaks), and nothing an app still uses or
                     hyppuccin links; the Trash takes it and gives it back; the command
  Health check       tools/checkup.py on stand-in readings: each verdict for a drive
                     (NVMe and SATA), a scrub's result, a kernel line that means trouble
                     and none of the harmless ones, the crashed program behind its
                     interpreter, the config files left to merge, how to make room on
                     each system disk, firmware before fwupd has its list; the
                     command's lines and exit status
  Fixed bugs         each bug a refactor fixed, with a check that fails if it comes back:
                     the health check after boot, setwall's picker and previews, drawers
                     on a scaled screen and what made them slow, Neovim's tab after a
                     resize and :Yesterday across a clock change, the muted app glyph,
                     About's disks under LUKS and LVM (Neovim's and GTK's where they're
                     installed)
  Design rules       DESIGN.md rules a reading of the files can check: the notification
                     centre's one subject, the power menu's keys, the glyphs (search,
                     coffee, Neovim's and the prompt's dots and arrows), no window shadow,
                     the apps' own keys, kitty's bell with reduce motion, every program's
                     --help and unknown option (stderr, exit 2), rice's and hyppuccin's
                     subcommands (--help shows the help, nothing runs), a time of day
                     as the bar's clock shows it, the live line without a terminal, a
                     dry run's done lines muted (term.sh, term.py, arch-install.sh's
                     copy), a fact's teal circle, under's indent, and every colour form
                     rice check finds"""
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import textwrap
import time
import tomllib
import xml.etree.ElementTree as ET
from pathlib import Path

import doctor as checks   # tools/doctor.py: its JSONC reader
import leadfile
import shortcuts
from lib import (NOT_COPIED, OWN_TABLES, ROOT, gtk_script, has_display, in_hyprland, load_rice, own_dirs,
                 scratch_tree, shipped_lead)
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
    # a bar script that stops half way through its line: doctor gives up when its time is
    # up, as with one that prints nothing (in a Python of its own, so a hang can't stall ./test)
    probe = ("import sys, time; sys.path[:0] = ['tools']; import doctor; t = time.monotonic(); "
             "r = doctor.first_line(\"sh -c 'printf half; sleep 9'\", timeout=1); "
             "print(repr(r), time.monotonic() - t)")
    try:
        p = subprocess.run([sys.executable, "-I", "-B", "-c", probe], cwd=ROOT, capture_output=True, text=True,
                           timeout=8)
        said = p.stdout.split()
        ok = len(said) == 2 and said[0] == "None" and float(said[1]) < 3
        detail = p.stdout.strip() or p.stderr.strip()[-200:]
    except subprocess.TimeoutExpired:
        ok, detail = False, "still waiting after 8 s"
    g.check("doctor gives up on a bar script that stops half way through its line", ok, detail)


FETCH_LABELS = {"Desktop", "Theme", "Operating system", "Kernel", "Compositor", "Shell", "Uptime", "Packages",
                "Device", "Processor", "Graphics", "Memory", "Storage", "Battery"}


def in_terminal(cmd, cwd, env, cols):
    """What cmd prints in a terminal cols wide (a pty), as text."""
    import fcntl
    import pty
    import struct
    import termios
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 40, cols, 0, 0))
    env = {k: v for k, v in env.items() if k not in ("COLUMNS", "LINES")}
    p = subprocess.Popen(cmd, cwd=cwd, env=env, stdin=slave, stdout=slave, stderr=slave)
    os.close(slave)
    out = b""
    while True:
        try:
            chunk = os.read(master, 65536)
        except OSError:   # the program has finished: the pty is closed
            break
        if not chunk:
            break
        out += chunk
    os.close(master)
    p.wait(timeout=20)
    return out.decode(errors="replace")


def fetch(g, ctx):
    """hyppuccin fetch, in a scratch copy with a home of its own: in a pipe, a line for
    each fact; in a terminal, the mug beside them; in a narrow one, the facts alone."""
    tree = scratch_tree(ctx.base / "fetch", stub_rice=False)
    env = own_dirs(ctx.base / "fetch-home", home=True)
    r = subprocess.run(["./hyppuccin", "fetch"], cwd=tree, env=env, capture_output=True, text=True, timeout=20,
                       stdin=subprocess.DEVNULL)
    lines = r.stdout.splitlines()
    pairs = [line.split(": ", 1) for line in lines[1:]]
    odd = [line for line, pair in zip(lines[1:], pairs, strict=True) if len(pair) != 2 or pair[0] not in FETCH_LABELS or not pair[1]]
    g.check("in a pipe: who@computer, then one \"Label: value\" line for each fact, no colours or mug (Programs)",
            r.returncode == 0 and not r.stderr and lines and re.fullmatch(r"\S+@\S+", lines[0]) and not odd
            and "\x1b" not in r.stdout and not set("█▀▄") & set(r.stdout), odd or r.stderr.strip()[-200:])
    facts = {pair[0]: pair[1] for pair in pairs if len(pair) == 2}
    with open(tree / "rice.toml", "rb") as f:
        theme = tomllib.load(f)["theme"]
    want = {"Desktop": f"hyppuccin {(ROOT / 'VERSION').read_text().strip()}", "Theme": theme,
            "Kernel": os.uname().release}
    g.check("the facts are this desktop's: its version, its theme, the kernel",
            all(facts.get(k) == v for k, v in want.items()), {k: facts.get(k) for k in want})

    # in a terminal: the mug's heart in the theme's magenta, its cup in accent (the
    # copy's theme.sh, as rice apply drew it), and no line wider than the terminal
    colours = dict(re.findall(r"^C_(\w+)=\$'\\e\[([\d;]+)m'", (tree / "hypr/scripts/theme.sh").read_text(), re.M))
    term_env = {**env, "TERM": "xterm-256color", "COLORTERM": "truecolor"}
    plain = re.compile(r"\x1b\[[0-9;?]*[a-zA-Z]")
    wide = in_terminal(["./hyppuccin", "fetch"], tree, term_env, 100)
    drawn = [line for line in wide.splitlines() if set("█▀▄") & set(line)]
    heart, cup = (f"\x1b[{colours.get(k, '')}m" for k in ("magenta", "accent"))
    widest = max((len(plain.sub("", line)) for line in wide.splitlines()), default=0)
    g.check("in a terminal: the mug beside the facts, its heart magenta and its cup accent (Terminal output)",
            len(drawn) == 9 and "magenta" in colours and f"{heart}▄" in wide and f"{cup}█" in wide
            and "Kernel" in wide and widest <= 100, f"{len(drawn)} lines drawn, widest {widest}")
    narrow = in_terminal(["./hyppuccin", "fetch"], tree, term_env, 50)
    widest = max((len(plain.sub("", line)) for line in narrow.splitlines()), default=0)
    g.check("in a narrow terminal: the facts alone, each cut to fit",
            not set("█▀▄") & set(narrow) and "Kernel" in narrow and widest <= 50, f"widest {widest}")
    g.summary = "in a pipe, in a terminal, in a narrow terminal"


def home_cleanup(g, ctx):
    """tools/cleanup.py on a stand-in home, pacman.log and package list: it finds what a
    removed app left, and nothing else; the Trash takes it and gives it back."""
    base = ctx.base / "cleanup"
    h, log, local, bin_, apps = base / "home", base / "pacman.log", base / "local", base / "bin", base / "apps"
    for d in (h / ".config", h / ".cache", h / ".local/share", h / ".local/state", local, bin_, apps):
        d.mkdir(parents=True)
    stamp = "[2026-12-01T10:00:00+0000] [ALPM]"
    log.write_text("".join(f"{stamp} {what}\n" for what in (
        "installed hyppuccin-gone (1.0-1)", "removed hyppuccin-gone (1.0-1)",
        "removed hyppuccin-back (1.0-1)", "installed hyppuccin-back (1.0-1)",   # removed, then back
        "removed hyppuccin-kept (1.0-1)", "removed hyppuccin-cmd (1.0-1)", "removed hyppuccin-link (1.0-1)",
        "removed hyppuccin-app (1.0-1)", "removed hyppuccin-stale (1.0-1)", "removed pulse (1.0-1)",
        "removed hyppuccin-other-bin (1.0-1)")))   # -bin: its files have the app's name
    (local / "hyppuccin-kept-1.0-1").mkdir()   # installed again by other means: pacman has it
    (bin_ / "hyppuccin-cmd").write_text("")    # a command by that name
    (apps / "hyppuccin-app.desktop").write_text("[Desktop Entry]\nExec=sh %U\n")   # an app that runs
    (apps / "hyppuccin-stale.desktop").write_text("[Desktop Entry]\nExec=/nowhere/hyppuccin-stale\n")   # left behind
    left = [h / ".config/hyppuccin-gone/settings.ini", h / ".cache/hyppuccin-gone/x",
            h / ".local/state/hyppuccin-gonestaterc", h / ".hyppuccin-gonerc",
            h / ".local/share/org.example.hyppuccin-gone/x", h / ".config/hyppuccin-stale.conf",
            h / ".config/hyppuccin-other/x"]
    kept = [h / ".config/hyppuccin-back/x", h / ".config/hyppuccin-kept/x", h / ".config/hyppuccin-cmd/x",
            h / ".config/hyppuccin-app/x", h / ".config/pulse/x", h / "hyppuccin-gone/x"]   # no dot: not a dotfile
    for f in left + kept:
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(f.name)
    (h / ".config/hyppuccin-link").symlink_to(ROOT / "kitty")   # hyppuccin's own config, by a removed name
    (h / ".var/app/org.example.Gone").mkdir(parents=True)
    (h / ".var/app/org.example.Here").mkdir(parents=True)
    (base / "flatpak/app/org.example.Here").mkdir(parents=True)
    setup = f"""
        import os, sys
        from pathlib import Path
        import cleanup
        os.environ.update(HOME={str(h)!r}, PATH={str(bin_)!r} + ":/usr/bin")
        for k in ("XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME"):
            os.environ.pop(k, None)
        cleanup.LOG, cleanup.LOCAL_DB = Path({str(log)!r}), Path({str(local)!r})
        cleanup.FLATPAK, cleanup.APPS = Path({str(base / "flatpak")!r}), (Path({str(apps)!r}),)
    """
    out = probe(setup + """
        for app, when, path in cleanup.leftovers():
            print(app, when or "-", path.relative_to(os.environ["HOME"]))
    """, paths=("tools",))
    found = out.splitlines()
    shown = {line.split()[-1] for line in found}
    expect = {".config/hyppuccin-gone", ".cache/hyppuccin-gone", ".local/state/hyppuccin-gonestaterc",
              ".hyppuccin-gonerc", ".local/share/org.example.hyppuccin-gone", ".config/hyppuccin-stale.conf",
              ".var/app/org.example.Gone", ".config/hyppuccin-other"}
    g.check("it finds what a removed app left: its folders, an rc file, a dotfile, a reverse-DNS id, a Flatpak",
            expect <= shown, sorted(expect - shown) or out[-300:])
    g.check("…and nothing else: an app back again, one pacman has, a command, an app that runs, a shared name, "
            "hyppuccin's own link, a Flatpak that's there", shown <= expect, sorted(shown - expect))
    g.check("each under its package's name, with the day it went (hyppuccin-other-bin's: hyppuccin-other)",
            {"hyppuccin-gone 1 Dec 2026 .config/hyppuccin-gone",
             "hyppuccin-other-bin 1 Dec 2026 .config/hyppuccin-other"} <= set(found), found[:4])

    # the Trash: as file managers keep it (a .trashinfo with where it was), a second
    # thing of the same name beside the first, and back where it was
    out = probe(setup + """
        a, b = Path(os.environ["HOME"]) / ".config/hyppuccin-gone", Path(os.environ["HOME"]) / ".cache/hyppuccin-gone"
        ta, tb = cleanup.trash(a), cleanup.trash(b)
        info = (cleanup.trash_dir() / "info" / (ta.name + ".trashinfo")).read_text()
        print(ta.name, tb.name, a.exists(), "Path=" + str(a) in info, "DeletionDate=" in info)
        a.mkdir()
        try:
            cleanup.put_back(a, ta)
        except OSError:
            print("refused")
        a.rmdir()
        cleanup.put_back(a, ta); cleanup.put_back(b, tb)
        print((a / "settings.ini").read_text(), sorted(os.listdir(cleanup.trash_dir() / "files")),
              sorted(os.listdir(cleanup.trash_dir() / "info")))
    """, paths=("tools",))
    g.check("the Trash takes it, says where it was, and gives it back; never over something new there",
            out == "hyppuccin-gone hyppuccin-gone.2 False True True\nrefused\nsettings.ini [] []", out)

    # the command: in a pipe, a line for each; --trash APP moves only what APP left
    out = probe(setup + """
        import contextlib, io
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            cleanup.main([])
        lines = buf.getvalue().splitlines()
        print(len(lines), all(l.split(" ", 1)[1].startswith("/") for l in lines))
        with contextlib.redirect_stdout(io.StringIO()):
            code = cleanup.main(["--trash", "ORG.EXAMPLE.GONE"])   # as the list's captions show it
        print(code, (Path(os.environ["HOME"]) / ".var/app/org.example.Gone").exists(),
              (Path(os.environ["HOME"]) / ".config/hyppuccin-gone").exists())
    """, paths=("tools",))
    g.check("the command: one line for each in a pipe; --trash APP moves only what APP left",
            out == f"{len(expect)} True\n0 False True", out)
    g.summary = "what a removed app left and nothing else, the Trash and back, the command"


def health_check(g, ctx):
    """tools/checkup.py on stand-in readings: every verdict it gives, read from what
    udisks2, the system log and pacman's log say, and the command's lines."""
    base = ctx.base / "checkup"
    base.mkdir()
    kept, gone = base / "pacman.conf.pacnew", base / "mirrorlist.pacnew"
    kept.write_text("")
    stamp = "[2026-12-01T10:00:00+0000] [ALPM]"
    (base / "pacman.log").write_text(f"{stamp} warning: /etc/pacman.conf installed as {kept}\n"
                                     f"{stamp} warning: /etc/mirrorlist installed as {gone}\n"   # merged since
                                     f"{stamp} upgraded pacman (7.0.0-1 -> 7.1.0-1)\n")
    out = probe(f"""
        from pathlib import Path
        import checkup as c
        read = dict(SmartUpdated=1, SmartCriticalWarning=[], SmartPowerOnHours=10)
        fine = dict(percent_used=3, media_errors=0, avail_spare=100, spare_thresh=10)
        for ctrl, attrs in ((read, fine), ({{**read, "SmartCriticalWarning": ["temperature"]}}, fine),
                            (read, {{**fine, "avail_spare": 5}}), (read, {{**fine, "media_errors": 2}}),
                            (read, {{**fine, "percent_used": 95}}), ({{}}, {{}})):
            d = c.nvme("Drive", "/", ctrl, attrs)
            print("nvme", d.level, d.value, "|", d.todo)
        for ata in (dict(SmartUpdated=1, SmartFailing=True), dict(SmartUpdated=1, SmartNumBadSectors=3),
                    dict(SmartUpdated=1), dict(SmartUpdated=1, SmartNumBadSectors=-1), dict()):
            d = c.ata("Drive", "", ata)
            print("ata", d.level, d.value, "|", d.todo)
        c.journal = lambda *a: ["Scrub started:    Sat Dec  5 15:35:34 2026", "Status:           finished",
                                "Error summary:    csum=2"]
        print("scrub", c.last_scrub("/"))
        c.journal = lambda *a: []
        print("scrub", c.last_scrub("/"))
        print("day", c.day("Sat Dec  5 15:35:34 2026".replace("  ", " ")), c.day("Fri 2025-11-27 17:25:41 CET"))
        trouble = ["nvme nvme0: I/O tag 12 (100c) QID 3 timeout, aborting", "BTRFS error (device nvme0n1p2): bdev",
                   "mce: [Hardware Error]: Machine check events logged", "blk_update_request: I/O error, dev sda"]
        fine = ["ACPI Error: No handler for Region [VRTC] (00000000ad5ff9fc) [SystemCMOS] (20250807/evregion-131)",
                "i915 0000:00:02.0: [drm] *ERROR* Failed to disable qgv points: 0x307",
                "virt/tdx: TDX not supported by the BIOS", "BTRFS info (device nvme0n1p2): first mount"]
        print("kernel", [bool(c.HARDWARE.search(l)) for l in trouble], [bool(c.HARDWARE.search(l)) for l in fine])
        print("crash", c.crashed(dict(COREDUMP_EXE="/usr/bin/python3.14",
                                      COREDUMP_CMDLINE="python3 /usr/bin/powerprofilesctl get")),
              c.crashed(dict(COREDUMP_EXE="/usr/bin/kitty", COREDUMP_CMDLINE="kitty -1")))
        c.PACMAN_LOG = Path({str(base / "pacman.log")!r})
        print("pacnew", c.pacnews())
        import os
        os.environ["HOME"] = "/home/someone"
        one = {{"/": ("/dev/a", "btrfs"), "/home": ("/dev/a", "btrfs"), "/var/cache": ("/dev/a", "btrfs"),
               "/boot": ("/dev/b", "vfat")}}   # the ISO's subvolumes: one filesystem
        own = {{"/": ("/dev/a", "ext4"), "/home": ("/dev/h", "ext4"), "/var": ("/dev/v", "ext4")}}
        print("room", "|".join([c.make_room("/", one), c.make_room("/boot", one), c.make_room("/", own),
                                c.make_room("/home", own), c.make_room("/var", own)]))
        print("where", c.mounted(["/var/log", "/", "/home", "/var/cache", "/boot"]), "|", c.mounted(["/boot", "/"]))
        print("found", c.error_count("no errors found"), c.error_count("csum=2 verify=1"), c.error_count("odd"))
        print("mid", c.mid("Up to date"), "|", c.mid("UEFI dbx: x"), "|", c.mid("NetworkManager failed", False))
        import subprocess as sp
        c.shutil.which = lambda name: "/usr/bin/" + name
        said = {{"get-remotes": '{{"Remotes": [{{"Enabled": true, "Kind": "download", "Mtime": 0}}]}}',
                "get-updates": '{{"Devices": []}}'}}
        c.run = lambda *cmd, timeout=20: sp.CompletedProcess(cmd, 0, said[cmd[1]], "")
        print("fw", c.firmware().value)
        said["get-remotes"] = '{{"Remotes": [{{"Enabled": true, "Kind": "download", "Mtime": 1796759982}}]}}'
        f = c.firmware()
        print("fw", f.value, "·", f.sub)
        import contextlib, io
        for checks in ([c.Check("Battery", "Battery", "90%", "", "ok")],
                       [c.Check("Battery", "Health", "70%", "Of its capacity when new", "warning", todo="Replace it"),
                        c.Check("Software", "Firmware updates", level="needs", pkg="fwupd")]):
            c.everything = lambda checks=checks: checks
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                code = c.main([])
            print("cmd", code, buf.getvalue().splitlines())
        c.term.TTY = True   # in a terminal: each check once, a critical one's what to do under it
        c.everything = lambda: [c.Check("Drives", "Drive A", "Healthy", "/", "ok"),
                                c.Check("Drives", "Drive B", "Failing", "/b", "critical", todo="Back up what's on it · /b")]
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                code = c.main([])
            except SystemExit as e:   # a critical one ends as doctor does: term.die
                code = e.code
        text = out.getvalue() + err.getvalue()
        print("tty", code, text.count("Drive A"), text.count("Drive B"), err.getvalue().count("Back up"),
              err.getvalue().count("listed above, with what to do"))
        c.everything = lambda: [c.Check("Software", "Firmware updates", level="needs", pkg="fwupd")]
        out, err = io.StringIO(), io.StringIO()   # a missing package asks nothing of you: a fact
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = c.main([])
        print("pkg", code, "needs the fwupd package" in out.getvalue(), "Nothing needs a look" in out.getvalue(),
              repr(err.getvalue()))
    """, paths=("tools",))
    got = {}
    for line in out.splitlines():
        kind, _, rest = line.partition(" ")
        got.setdefault(kind, []).append(rest)
    g.check("an NVMe drive: healthy; a critical warning, or spare space below its threshold, is critical; "
            "media errors or nearly worn out, a warning; not read yet, a fact; each warning and critical one "
            "says what to do, and where the drive is",
            [ln.rstrip() for ln in got.get("nvme", [])] == [
                "ok Healthy |", "critical Too hot | Let it cool down · /",
                "critical No spare space | Back up what's on it, then replace it · /",
                "warning 2 errors | Back up what's on it · /", "warning Nearly worn out | Back up what's on it · /",
                "info Not read yet |"], got.get("nvme", out[-300:]))
    g.check("a SATA drive: failing is critical, bad sectors a warning, each with what to do; an unknown "
            "count (-1) isn't bad sectors, and a drive udisks2 hasn't read yet says so",
            [ln.rstrip() for ln in got.get("ata", [])] == [
                "critical Failing | Back up what's on it, then replace it",
                "warning 3 bad sectors | Back up what's on it", "ok Healthy |", "ok Healthy |",
                "info Not read yet |"], got.get("ata"))
    g.check("how to make room on a full system disk, by what's on it: the Trash and paccache where home and "
            "pacman's cache are (btrfs subvolumes count as one), kernels on /boot",
            got.get("room") == ["Empty the Trash, or run sudo paccache -r|Remove kernels you don't use|"
                                "Delete what you don't need on it|Empty the Trash, or see Home cleanup|"
                                "sudo paccache -r clears old packages"], got.get("room"))
    g.check("where a drive is mounted, in a few words: / first, and the rest counted",
            got.get("where") == ["/, /boot and 3 more | / and /boot"], got.get("where"))
    g.check("a scrub's errors counted from btrfs's summary",
            got.get("found") == ["0 3 1"], got.get("found"))
    g.check("its own words go on in sentence case after a colon; names and others' words stay as they are",
            got.get("mid") == ["up to date | UEFI dbx: x | NetworkManager failed"], got.get("mid"))
    g.check("a scrub's result from its service's log, and none when the log has none",
            got.get("scrub") == ["('Sat Dec 5 15:35:34 2026', 'finished', 'csum=2')", "None"], got.get("scrub"))
    g.check("its day as \"5 Dec\", with the year when it isn't this one",
            got.get("day") == ["5 Dec 27 Nov 2025"] if time.localtime().tm_year == 2026 else
            got.get("day", [""])[0].endswith("27 Nov 2025"), got.get("day"))
    g.check("kernel lines that mean trouble count, and the harmless ones (ACPI, i915, TDX) don't",
            got.get("kernel") == ["[True, True, True, True] [False, False, False, False]"], got.get("kernel"))
    g.check("a crash is named by the script an interpreter ran, or the program",
            got.get("crash") == ["powerprofilesctl kitty"], got.get("crash"))
    g.check("config files to merge: those pacman's log names that are still there",
            got.get("pacnew") == [f"[{str(kept)!r}]"], got.get("pacnew"))
    fw = got.get("fw", [])
    g.check("firmware: no list yet before fwupd has its list, then up to date by the list of its day",
            len(fw) == 2 and fw[0] == "No list yet" and fw[1].startswith("Up to date · By fwupd's list from 8 Dec"),
            fw)
    g.check("the command: one plain line a check in a pipe; exit 1 only when something needs a look",
            got.get("cmd") == ["0 ['ok Battery: 90%']", "1 " + str([
                "warning Health: 70% · of its capacity when new · replace it",
                "needs Firmware updates: the fwupd package isn't installed"])], got.get("cmd"))
    g.check("in a terminal: each check on one line, a critical one's what to do under it on stderr, and the "
            "end in red with what to do, exit 1",
            got.get("tty") == ["1 1 1 1 1"], got.get("tty", out[-300:]))
    g.check("in a terminal: a missing package is a fact on stdout, so nothing needs a look, exit 0",
            got.get("pkg") == ["0 True True ''"], got.get("pkg", out[-300:]))
    g.summary = "drives, room, scrubs, kernel lines, crashes, config files, firmware, the command"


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
    # a scratch copy looks as hyppuccin ships it, whatever your theme and fonts (Settings
    # takes its fonts and colours from the drawn theme.py)
    drawn = (tree / "waybar/scripts/theme.py").read_text()
    want = [f'({leadfile.DEFAULTS["theme"]})', f'FONT_UI = "{leadfile.DEFAULTS["font"]["ui"]}"',
            f'FONT_MONO = "{leadfile.DEFAULTS["font"]["mono"]}"']
    g.check("a scratch copy's generated files are drawn from the shipped rice.toml",
            all(w in drawn for w in want), [w for w in want if w not in drawn])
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
    # the note at the top of each is in sentence case, as all text (DESIGN.md → Words)
    notes = [m[0] for t in tmpls
             if (m := re.search(r"(?i)generated by `rice apply` from \S+", t.with_suffix("").read_text()))]
    loud = [n for n in notes if not n.startswith("Generated by `rice apply` from ")]
    g.check("the note in each generated file is in sentence case", notes and not loud, loud[:3] or "no notes")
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
        said_done = [d for d in done if re.match(r"(\w+ed|Wrote|Made|Set|Built|Drew|Rebuilt|Left|Done)\b", d)]
        g.check(f"says nothing as done: each done line is what it would do{how}",
                not said_done and any(d.startswith("Would ") for d in done), said_done[:3])
        g.check(f"changes nothing in the home{how}", not any(home.iterdir()), sorted(map(str, home.rglob("*")))[:5])
        # DESIGN.md → Terminal output: the result, once; the commands only with --verbose
        commands = re.findall(r"^\s+\$ .*$", out, re.M)
        g.check(f"says it's a dry run once, and lists commands only with --verbose{how}",
                len(re.findall(r"nothing (?:is|was) changed", out)) == 1 and bool(commands) == verbose, commands[:2])
        total = re.findall(r"Would link (\d+) configs into ~/\.config and (\d+) commands into ~/\.local/bin", out)
        each = re.findall(r"Would link ~/\S+ → ", out)
        if verbose:
            g.check("--verbose lists each config link, then sums them up",
                    total and len(each) == sum(map(int, total[0])), f"{len(each)} listed, {total}")
        else:
            g.check("the config links are one line", len(total) == 1 and not each, f"{total}, {len(each)} listed")
    # a part of arch-install.sh (--chroot): its own steps, indented under arch-install's last
    home = ctx.base / "home-chroot"
    home.mkdir()
    r = subprocess.run([str(tree / "install.sh"), "--dry-run", "--no-packages", "--chroot"],
                       env={**env, "HOME": str(home)}, capture_output=True, text=True, timeout=120,
                       stdin=subprocess.DEVNULL)
    out = r.stdout + r.stderr
    counted = re.findall(r"^( *)==>  .*  (\d+)/8$", out, re.M)
    g.check("as a part of arch-install.sh (--chroot), its steps are indented under arch-install's, counted 1/8 … 8/8",
            r.returncode == 0 and [n for _, n in counted] == [str(i) for i in range(1, 9)]
            and {s for s, _ in counted} == {"   "} and not any(home.iterdir()),
            f"exit {r.returncode}: {counted}")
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
                ["tools/make-themes.py"], ["tools/icon-folders.sh"], ["tools/cleanup.py"], ["tools/checkup.py"],
                ["rofi/scripts/apps-filter.py"],
                ["rofi/scripts/launcher.sh"], ["rofi/scripts/powermenu.sh"], ["plymouth/preview.sh"],
                ["plymouth/build.py"]):
        h = subprocess.run([*cmd, "--help"], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        u = subprocess.run([*cmd, "--no-such-option"], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        if not (h.returncode == 0 and h.stdout.strip() and u.returncode == 2 and u.stderr.strip() and not u.stdout.strip()):
            off.append((cmd[-1], h.returncode, u.returncode))
    g.check("--help prints how to use it; an unknown option says so on stderr, exit 2 (Programs)", not off, off)
    # a subcommand refuses what it doesn't take, before it runs
    off = []
    for args in (["plymouth", "--nope"], ["check", "--nope"], ["theme", "a", "b"], ["theme", "--nope"],
                 ["set", "x"], ["apply", "--nope"]):
        r = subprocess.run(["./rice", *args], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        if not (r.returncode == 2 and r.stderr.strip() and not r.stdout.strip()):
            off.append((" ".join(args), r.returncode))
    g.check("rice's subcommands refuse what they don't take: stderr, exit 2, nothing run (Programs)", not off, off)
    # and --help shows rice's help, as hyppuccin's do: the page and nothing else, so
    # nothing ran (rice plymouth --help once redrew the boot splash)
    page = subprocess.run(["./rice", "--help"], cwd=tree, env=env, capture_output=True, text=True, timeout=10).stdout
    off = []
    for args in (["apply", "--help"], ["theme", "--help"], ["theme", "NAME", "-h"], ["set", "--help"],
                 ["wallpaper", "--help"], ["check", "--help"], ["plymouth", "-h"]):
        r = subprocess.run(["./rice", *args], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        if not (r.returncode == 0 and page.strip() and r.stdout == page and not r.stderr.strip()):
            off.append((" ".join(args), r.returncode, r.stdout[:40]))
    g.check("rice's subcommands: --help shows rice's help and runs nothing (Programs)", not off, off)
    # hyppuccin's subcommands: --help shows the help; an unknown option is refused before
    # anything runs (update fetches, doctor checks), and points at the help
    off = []
    for sub in ("update", "source", "doctor", "greeter", "fetch"):
        h = subprocess.run(["./hyppuccin", sub, "--help"], cwd=tree, env=env, capture_output=True, text=True, timeout=10)
        u = subprocess.run(["./hyppuccin", sub, "--no-such-option"], cwd=tree, env=env, capture_output=True,
                           text=True, timeout=10)
        if not (h.returncode == 0 and f"hyppuccin {sub}" in h.stdout and u.returncode == 2
                and u.stderr.strip().endswith("See hyppuccin --help.") and not u.stdout.strip()):
            off.append((sub, h.returncode, u.returncode, u.stderr.strip()[-40:]))
    g.check("hyppuccin's subcommands: --help shows the help, an unknown option says so on stderr, exit 2, "
            "and points at hyppuccin --help (Programs)", not off, off)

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
    terminal_pieces(g)
    colour_forms(g, ctx)
    g.summary = ("notification centre, power menu keys, search glyph, coffee glyph, shadow, tmux, Neovim, kitty, "
                 "glyphs, help, subcommands, time of day, live line, dry run and under, colour forms")


def terminal_pieces(g):
    """DESIGN.md → Terminal output: a dry run's done line is muted, as green marks only
    what's done (term.sh's did, arch-install.sh's copy, term.py's would); a fact is the
    same teal information circle in term.sh and term.py; under() indents every line of a
    program that runs under another's step."""
    fake = 'C_green="[G]" C_muted="[M]" R="[R]" I_OK=ok LOG= VERBOSE=0 TERM_IN=; '
    shows = 'DRY=1; did "Linked 3 configs"; DRY=0; did "Linked 3 configs"'
    arch = ("_log() { :; }; eval \"$(sed -n '/^_line()/p; /^_would()/,/^}/p; /^_did()/,/^}/p; /^did()/p' "
            "arch-install.sh)\"; ")
    py = ("import sys; sys.path.insert(0, 'tools'); import term; "
          "term.GREEN, term.MUTED, term.R, term.I_OK = '[G]', '[M]', '[R]', 'ok'; "
          "term.would('Would link 3 configs'); term.did('Linked 3 configs')")
    lines = {}
    for name, cmd in (("term.sh", ["bash", "-c", f". tools/term.sh; {fake}{shows}"]),
                      ("arch-install.sh", ["bash", "-c", f"{arch}{fake}{shows}"]),
                      ("term.py", [sys.executable, "-I", "-B", "-c", py])):
        lines[name] = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=10).stdout.splitlines()
    want = ["   [M]ok[R]  [M]Would link 3 configs[R]", "   [G]ok[R]  Linked 3 configs"]
    g.check("a dry run's done line is muted, and green marks what's done (term.sh, arch-install.sh, term.py)",
            all(v == want for v in lines.values()), {k: v for k, v in lines.items() if v != want})
    facts = {name: subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=10).stdout
             for name, cmd in (
                 ("term.sh", ["bash", "-c", '. tools/term.sh; C_teal="[T]" R="[R]" I_FACT=i LOG= TERM_IN=; '
                                            'fact "Crashes: 1 crash"']),
                 ("term.py", [sys.executable, "-I", "-B", "-c",
                              "import sys; sys.path.insert(0, 'tools'); import term; "
                              "term.TEAL, term.R, term.I_FACT = '[T]', '[R]', 'i'; term.fact('Crashes: 1 crash')"]))}
    g.check("a fact: a teal information circle with normal text, the same in term.sh and term.py",
            all(v == "   [T]i[R]  Crashes: 1 crash\n" for v in facts.values()), facts)
    every = ('STEPS=2; step Packages; did "Installed fish"; ok "fish is your shell"; fact "a fact"; info "a detail"; '
             'note "a note"; caption "what\'s new"; warn "a warning"; error "an error"; step Links; die "it failed"')
    plain, under = (subprocess.run(["bash", "-c", f". tools/term.sh; LOG=; {u}{every}"], cwd=ROOT,
                                   capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL)
                    for u in ("", "under; "))
    a, b = (plain.stdout + plain.stderr).splitlines(), (under.stdout + under.stderr).splitlines()
    g.check("under indents every line of a program that runs under another's step",
            len(a) > 10 and len(a) == len(b) and all(y == (f"   {x}" if x else x) for x, y in zip(a, b, strict=False)),
            [y for x, y in zip(a, b, strict=False) if y != (f"   {x}" if x else x)][:3] or f"{len(a)} / {len(b)} lines")


def colour_forms(g, ctx):
    """rice check (the real one, in a scratch copy) finds a colour typed in any form the
    apps take, and lets black, white and a terminal's own colours pass: tests/colour-forms.txt
    planted as a file, a line per colour."""
    rows = [ln.split(" ", 1) for ln in (ROOT / "tests/colour-forms.txt").read_text().splitlines()
            if ln and not ln.startswith("#")]
    found = [c for k, c in rows if k == "find"]
    passing = [c for k, c in rows if k == "pass"]
    tree = scratch_tree(ctx.base / "colours", stub_rice=False)
    lines = found + passing
    (tree / "tools/planted.py").write_text("".join(f"x = {c!r}\n" for c in lines))
    r = subprocess.run(["./rice", "check"], cwd=tree, env=own_dirs(ctx.base / "colours-home"),
                       capture_output=True, text=True, timeout=60)
    flagged = {int(n) for n in re.findall(r"^\s+tools/planted\.py:(\d+):", r.stdout, re.M)}
    missed = [c for n, c in enumerate(found, 1) if n not in flagged]
    wrong = [c for n, c in enumerate(passing, len(found) + 1) if n in flagged]
    g.check("rice check finds a colour typed in any form, and lets black, white and the terminal's own pass "
            "(Colour)", found and passing and not missed and not wrong, {"missed": missed, "flagged": wrong})


def bar_facts(g, ctx):
    """What the bar's scripts work out from what they read, without a desktop: each fact
    a bug once got wrong."""
    sys.path.insert(0, str(ROOT / "waybar/scripts"))
    import wifi
    bands = {f: wifi.band(f) for f in ("5955 MHz", "5925 MHz", "5180 MHz", "2437 MHz")}
    g.check("Wi-Fi: 6 GHz from 5925 MHz, not 5 GHz by its first digit", bands == {
        "5955 MHz": "6 GHz", "5925 MHz": "6 GHz", "5180 MHz": "5 GHz", "2437 MHz": "2.4 GHz"}, bands)
    bar_signal_session(g, ctx)
    g.summary = "the Wi-Fi band, the bar's signal in its own session"


def bar_signal_session(g, ctx):
    """common.bar_signal() reaches only the Waybar of its own session (XDG_RUNTIME_DIR):
    a test, with a runtime folder of its own, never makes the desktop's bar redraw. Two
    stand-in Waybars (sleep, named waybar), one in the test's session and one in
    another; a signal ends a sleep, so the one it reached is gone."""
    base = ctx.base / "bar-signal"
    for d in ("run", "other"):
        (base / d).mkdir(parents=True, exist_ok=True)
        (base / d).chmod(0o700)
    fake = base / "waybar"
    shutil.copy2(shutil.which("sleep"), fake)
    ours = subprocess.Popen([str(fake), "9"], env={**os.environ, "XDG_RUNTIME_DIR": str(base / "run")})
    theirs = subprocess.Popen([str(fake), "9"], env={**os.environ, "XDG_RUNTIME_DIR": str(base / "other")})
    try:
        n = 18   # the network module's: a redraw does no harm if it reaches a real bar
        subprocess.run([sys.executable, "-I", "-B", "-c",
                        f"import sys; sys.path.insert(0, 'waybar/scripts'); import common; common.bar_signal({n})"],
                       cwd=ROOT, env={**os.environ, "XDG_RUNTIME_DIR": str(base / "run")}, timeout=10)
        try:
            reached = ours.wait(timeout=2) == -(signal.SIGRTMIN + n)
        except subprocess.TimeoutExpired:
            reached = False
        spared = theirs.poll() is None
    finally:
        for p in (ours, theirs):
            p.kill()
            p.wait()
    g.check("the bar's signal reaches the Waybar of its own session, never another session's",
            reached and spared, {"its own session's": reached, "another session's spared": spared})


# ── Fixed bugs: each bug a refactor fixed, with a check that fails if it comes back ──

GTK_HERE = Path("/usr/lib/girepository-1.0/Gtk-4.0.typelib").exists()   # not on GitHub's runner


def probe(code, paths=("waybar/scripts",), env=None):
    """What a Python of its own prints, run from the project with paths first on sys.path:
    a probe that changes what a module sees (the clock, a command) changes nothing here."""
    pre = f"import sys; sys.path[:0] = {[str(ROOT / p) for p in paths]!r}\n"
    r = subprocess.run([sys.executable, "-I", "-B", "-c", pre + textwrap.dedent(code)], cwd=ROOT, env=env,
                       capture_output=True, text=True, timeout=30)
    return r.stdout.strip() or r.stderr.strip()[-300:]


def drawer_speed(g, ctx):
    """A drawer was one full-screen layer: every frame it changed (a hover) cost the
    compositor a full-screen one, ~48 fps on a 144 Hz screen. It's now a layer as big
    as its panel over a still Outside layer that catches the clicks outside it. It also
    took ~450 ms to show: its app id made GTK load the whole icon theme, and so did its
    switches' on/off marks (see-through unless high contrast), and its first fetch
    waited for GTK to start."""
    out = probe("""
        import json
        import panel
        from panel import Gtk, Gdk, LS
        H, V = Gtk.Orientation.HORIZONTAL, Gtk.Orientation.VERTICAL
        spots = {"cursorpos": {"x": 1900, "y": 10}, "monitors": [{"focused": True, "x": 0, "name": "none"}]}
        panel.sh = lambda *a, **_k: json.dumps(spots[a[1]])
        style = Gtk.CssProvider()
        style.load_from_string(panel.BASE_CSS)
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), style, Gtk.STYLE_PROVIDER_PRIORITY_USER)
        app = Gtk.Application()
        app.register(None)
        box = Gtk.Box()
        box.add_css_class("panel")
        content = Gtk.Box()
        content.set_size_request(panel.SIZE["drawer"], -1)   # as run_live sets it
        content.append(Gtk.Label(label="a line of text that wraps " * 12, wrap=True))   # one line: wider than that
        box.append(content)
        win = panel.Panel(app, box)
        out, edges = win.outside, (LS.Edge.TOP, LS.Edge.BOTTOM, LS.Edge.LEFT, LS.Edge.RIGHT)
        res = {}
        res["Outside covers the screen under the bar"] = all(LS.get_anchor(out, e) for e in edges)
        res["…on the drawer's layer, made before it (so it stacks under it)"] = (
            LS.get_layer(out) == LS.get_layer(win) == LS.Layer.TOP)
        res["…takes no keys (Esc goes to the drawer)"] = LS.get_keyboard_mode(out) == LS.KeyboardMode.NONE
        mark = out.get_child()
        res["…draws a see-through mark, or it never shows at all"] = (
            mark is not None and mark.measure(H, -1)[1] == 1 and mark.measure(V, -1)[1] == 1)
        res["the drawer's layer hangs from the top left only (as big as its panel)"] = (
            [LS.get_anchor(win, e) for e in edges] == [True, False, True, False])
        res["…as wide as its content is set to be (size.drawer), its long text wrapping inside it"] = (
            content.measure(H, -1)[1] > panel.SIZE["drawer"]
            and win.fit.measure(H, -1)[0] == box.measure(H, -1)[0] < box.measure(H, -1)[1])
        res["…as tall as its panel at its own width (wrapping text isn't measured narrow)"] = (
            win.fit.measure(V, -1)[1] == box.measure(V, box.measure(H, -1)[0])[1])
        win._limit(1920, 1040)
        margins = []
        LS.set_margin = lambda _w, _e, v: margins.append(v)
        for cx in (1900, 960, 5):
            win.cx, win.x = cx, None
            win._place(400)
        g = panel.GAPS_OUT
        res["…centred under the pointer, kept inside the screen edges"] = margins == [1920 - 400 - g, 760, g]
        print(json.dumps(res))
    """)
    try:
        for name, ok in json.loads(out).items():
            g.check(name, ok)
    except ValueError:
        g.check("the drawer's layers", False, out)

    out = probe("""
        import json
        import panel
        from panel import Gtk
        Gtk.init()
        def marks():
            sw, shown = panel.switch(True, lambda _on: None), []
            child = sw.get_first_child()
            while child:
                if isinstance(child, Gtk.Image):
                    shown.append(child.get_visible())
                child = child.get_next_sibling()
            return shown
        seen = [marks()]                    # Settings
        panel._drawer[0] = True
        seen.append(marks())                # a drawer
        panel._marks_shown = lambda: True   # high contrast asked for
        seen.append(marks())
        print(json.dumps(seen))
    """)
    g.check("a drawer's switch doesn't load its see-through on/off marks (the icon theme); "
            "Settings and high contrast keep them", out == "[[true, true], [false, false], [true, true]]", out)

    pidfile = ctx.base / "drawer-speed.pid"
    out = probe(f"""
        import json, threading
        import panel
        from panel import Gtk
        panel.PIDFILE = {str(pidfile)!r}
        seen, started, calls = {{}}, threading.Event(), []

        class App(Gtk.Application):
            def __init__(self, **kw):
                seen["id"] = kw.get("application_id")
                super().__init__(**kw)

            def run(self, _argv):   # GTK starting up: is the first fetch already under way?
                seen["fetch first"] = started.wait(2)
                return 0
        Gtk.Application = App

        def get():
            calls.append(1)
            started.set()
            return 7
        caught = {{}}
        real_run = panel.run
        panel.run = lambda main, css="", on_key=None: (caught.update(main=main), real_run(main, css, on_key))
        panel.run_live(get, lambda d: Gtk.Label(label=str(d)))
        Gtk.init()
        caught["main"](None)
        seen["fetches"], seen["data"] = len(calls), panel.live.data
        print(json.dumps(seen))
    """)
    try:
        seen = json.loads(out)
        g.check("a drawer has no app id (with one, GTK loads the whole icon theme before it shows)",
                seen["id"] is None, seen)
        g.check("a drawer's first fetch runs while GTK starts, and isn't run twice",
                seen["fetch first"] and seen["fetches"] == 1 and seen["data"] == 7, seen)
    except (ValueError, KeyError):
        g.check("a drawer's app id and first fetch", False, out)


def fixed_bugs(g, ctx):
    left = []
    # health.py asked about failed services only once a minute had gone by since an
    # imagined last time at 0, so in the first minute after boot it never asked
    out = probe("""
        import time
        import health
        time.monotonic, time.sleep = (lambda: 30.0), (lambda s: None)   # half a minute after boot
        asked = []
        health.failed_units = lambda: asked.append(1) or (1, 0)
        health.run(lambda *v: None, once=True)
        print(len(asked))
    """)
    g.check("the bar's health check asks about failed services at once, even just after boot", out == "1", out)

    setwall_picker(g, ctx)

    # a drawer opened under the wrong spot on a scaled screen: Hyprland's cursor and
    # monitor positions are both logical px, so nothing is divided by the scale
    if GTK_HERE:
        out = probe("""
            import json
            import panel
            spots = {"cursorpos": {"x": 2100, "y": 10}, "monitors": [{"focused": True, "x": 1920, "scale": 1.5}]}
            panel.sh = lambda *a, **_k: json.dumps(spots[a[1]])
            print(panel._pointer())
        """)
        g.check("a drawer opens under the pointer on a scaled screen (logical px, not divided by the scale)",
                out == "180", out)
    else:
        left.append("drawers")
    if GTK_HERE and has_display():
        drawer_speed(g, ctx)
    else:
        left.append("drawer speed")

    if shutil.which("nvim"):
        nvim_fixes(g, ctx)
    else:
        left.append("Neovim")

    # Settings → Sound showed a muted app with another glyph than the audio drawer
    drawer = re.findall(r'"set-sink-input-mute".*?"(\\U000F[0-9A-F]{4})"',
                        (ROOT / "waybar/scripts/audiopanel.py").read_text(), re.S)
    settings = re.findall(r'"app",\s*"\\U000F[0-9A-F]{4}",\s*"(\\U000F[0-9A-F]{4})"',
                          (ROOT / "settings/pages/sound.py").read_text())
    g.check("a muted app has the same glyph in Settings → Sound as in the audio drawer",
            drawer and drawer == settings, {"drawer": drawer, "Settings": settings})

    about_disks(g, ctx)   # tools/sysinfo.py: no GTK needed
    g.summary = "health after boot, setwall, drawers, Neovim, muted glyph, About's disks" + \
                (f" ({listed(left)} need what isn't installed here)" if left else "")


def setwall_picker(g, ctx):
    """setwall with nothing given: the picker (rofi, stood in for) sets the picture picked,
    and each picture gets a preview of its own (sunset.png and sunset.jpg once shared one)."""
    base = ctx.base / "setwall"
    tree, bins, home, calls = base / "tree", base / "bin", (base / "home"), base / "calls"
    (tree / "hypr/scripts").mkdir(parents=True)
    shutil.copy2(ROOT / "hypr/scripts/setwall.sh", tree / "hypr/scripts/setwall.sh")
    (tree / "rice.toml").write_text('[wallpaper]\npath = "~/Pictures/wallpapers/b.webp"\n')
    walls = home / "Pictures/wallpapers"
    walls.mkdir(parents=True)
    bins.mkdir()
    for f in ("sunset.png", "sunset.jpg", "b.webp"):
        (walls / f).write_bytes(b"not really a picture")
    log = f'echo "$(basename "$0") $*" >> {calls}\n'
    stubs = {bins / "rofi": log + "cat >/dev/null\necho 2\n",    # the third, A to Z: sunset.png
             bins / "ffmpeg": 'for a; do last=$a; done\n: > "$last"\n',   # the preview it's asked for
             bins / "notify-send": log, tree / "rice": log}
    for path, body in stubs.items():
        path.write_text("#!/bin/bash\n" + body)
        path.chmod(0o755)
    env = {"PATH": f"{bins}:/usr/bin", "HOME": str(home.resolve()), "XDG_CACHE_HOME": str(base / "cache")}
    r = subprocess.run(["bash", str(tree / "hypr/scripts/setwall.sh")], env=env, capture_output=True, text=True,
                       timeout=20)
    ran = calls.read_text().splitlines() if calls.exists() else []
    g.check("setwall's picker sets the picture picked, by its path in ~/Pictures/wallpapers",
            r.returncode == 0 and ran == ["rofi -dmenu -i -show-icons -format i -no-custom -selected-row 0 -a 0 "
                                          f"-theme {home.resolve()}/.config/rofi/wallpaper.rasi",
                                          "rice set wallpaper.path ~/Pictures/wallpapers/sunset.png", "rice apply"],
            f"exit {r.returncode}, ran {ran}, {r.stderr.strip()[-160:]}")
    previews = sorted(p.name for p in (base / "cache/setwall").glob("*.jpg"))
    g.check("…with a preview for each picture: sunset.png's and sunset.jpg's apart",
            previews == ["b.webp.jpg", "sunset.jpg.jpg", "sunset.png.jpg"], previews)


def nvim_fixes(g, ctx):
    """A headless Neovim with a copy of nvim/ as its config: a resize keeps the tab in use
    (:tabdo ended on the last one), and :Yesterday counts days by the calendar (a day
    with a clock change isn't 24 hours long)."""
    cfg, notes = ctx.base / "nvim-fixes", ctx.base / "nvim-notes"
    shutil.copytree(ROOT / "nvim", cfg / "nvim", ignore=shutil.ignore_patterns("lazy-lock.json"))
    script = cfg / "fixes.lua"
    script.write_text(f"""
vim.opt.rtp:prepend(vim.fn.stdpath("config"))
require("hyppuccin.autocmds")
local out = {{}}
vim.cmd("tabnew | tabnew | tabfirst")
vim.api.nvim_exec_autocmds("VimResized", {{}})
out.tab = vim.fn.tabpagenr()
-- half past midnight on the day after the clocks went forward in London (23 hours long)
local real_date, real_time = os.date, os.time
local now = real_time({{ year = 2026, month = 3, day = 30, hour = 0, min = 30 }})
os.time = function(t) return t and real_time(t) or now end
os.date = function(f, t) return real_date(f, t or now) end
local notes = require("hyppuccin.notes")
notes.dir = function() return {json.dumps(str(notes))} end
notes.daily(-1)
out.yesterday = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")
notes.daily()
out.today = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")
io.stdout:write(vim.json.encode(out))
""")
    env = dict(os.environ, TZ="Europe/London", XDG_CONFIG_HOME=str(cfg), XDG_STATE_HOME=str(ctx.base / "nvim-state"),
               XDG_DATA_HOME=str(ctx.base / "nvim-data"))
    r = subprocess.run(["nvim", "--headless", "--clean", "-l", str(script)], capture_output=True, text=True,
                       timeout=20, env=env)
    try:
        got = json.loads(r.stdout)
    except ValueError:
        got = {"error": (r.stdout + r.stderr).strip()[-300:]}
    g.check("Neovim: a resize evens out every tab's splits and stays on the tab in use", got.get("tab") == 1, got)
    g.check("Neovim: :Yesterday the day after a clock change is the day before, by the calendar",
            got.get("yesterday") == "2026-03-29.md" and got.get("today") == "2026-03-30.md", got)


def about_disks(g, ctx):
    """About → Storage (and hyppuccin fetch) names the disk under an encrypted (LUKS) or
    LVM root: tools/sysinfo.py with a stand-in /sys/class/block, LVM in LUKS on nvme0n1p2."""
    fake = ctx.base / "sys-block"
    part = fake / "devices/nvme0n1/nvme0n1p2"
    part.mkdir(parents=True)
    (part / "partition").write_text("2\n")
    (fake / "nvme0n1").symlink_to(fake / "devices/nvme0n1")
    (fake / "nvme0n1p2").symlink_to(part)
    for dm, under in (("dm-0", "nvme0n1p2"), ("dm-1", "dm-0")):   # LUKS on the partition, LVM in LUKS
        (fake / dm / "slaves").mkdir(parents=True)
        (fake / dm / "slaves" / under).symlink_to(fake / under)
    out = probe(f"""
        from pathlib import Path
        import sysinfo
        sysinfo.SYS_BLOCK = Path({str(fake)!r})
        print(sorted(sysinfo.disks_of("/dev/dm-1")), sorted(sysinfo.disks_of("/dev/dm-0")),
              sorted(sysinfo.disks_of("/dev/nvme0n1p2")))
    """, paths=("tools",))
    g.check("About → Storage finds the disk under LUKS and LVM", out == "['nvme0n1'] ['nvme0n1'] ['nvme0n1']", out)


GROUPS = [("hyppuccin doctor", doctor), ("hyppuccin fetch", fetch), ("Python", python), ("Defaults", defaults), ("Templates", templates),
          ("Settings pages", pages),
          ("Settings pages, from an empty rice.toml", lambda g, ctx: pages(g, ctx, empty=True)),
          ("install.sh", install), ("Super + E", file_manager), ("Pop-up quiet", on_screen),
          ("Shortcuts", shortcut_names), ("Stock keys", stock_keys), ("Shortcut keys", shortcut_keys),
          ("App drawer tools", drawer_tools), ("Bar facts", bar_facts), ("Home cleanup", home_cleanup),
          ("Health check", health_check), ("Fixed bugs", fixed_bugs),
          ("Design rules", design_rules)]
