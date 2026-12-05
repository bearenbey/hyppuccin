"""Repositories: where pacman gets packages.

Read from /etc/pacman.conf and pacman's package lists (anyone may read both). A
change is a whole new pacman.conf: pacman-conf has to read it and find exactly the
repositories meant, then a floating kitty shows it as a diff and sudo (your
password) puts it in place, but only if pacman.conf didn't change in the meantime.
Nothing is installed or downloaded here: a repository turned on gets its package
list with the next update (the bar's updates), never with a lone `pacman -Sy`."""
import os
import re
import shlex
import shutil
import tempfile
import urllib.parse
from pathlib import Path

from panel import C, switch, vbox

from core import in_popup, last_line, plural, read_text, run, thousands
from ui import embedded, empty, group, message, page, pill, reuse, row, value

PACMAN_CONF = Path("/etc/pacman.conf")
MIRRORLIST = Path("/etc/pacman.d/mirrorlist")
PACMAN_DB = Path("/var/lib/pacman")
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir())
REPO_ICON, TESTING_ICON, OTHER_ICON = "\U000F03D7", "\U000F0096", "\U000F059F"
ALWAYS_ON = ("core", "extra")   # Arch can't update without these: no switch
TESTING = ("core-testing", "extra-testing", "multilib-testing")
REPO_ABOUT = {
    "core": "Arch's base: kernel, pacman, systemd",
    "extra": "Arch's desktops, apps and tools",
    "multilib": "32-bit libraries, for Steam and the like",
    "core-testing": "Core's updates before release: can break",
    "extra-testing": "Extra's updates before release: can break",
    "multilib-testing": "Multilib's updates before release: can break",
    "gnome-unstable": "GNOME versions that aren't released yet. Things can break",
    "kde-unstable": "KDE versions that aren't released yet. Things can break",
}
_KEYS = r"(?:Include|Server|CacheServer|SigLevel|Usage)\s*="
REPO_HEAD, REPO_HEAD_OFF = re.compile(r"^\s*\[([^\]\s]+)\]\s*$"), re.compile(r"^#\[([^\]\s]+)\]\s*$")
REPO_KEY, REPO_KEY_OFF = re.compile(rf"^\s*{_KEYS}"), re.compile(rf"^#{_KEYS}")
ARCH_EXAMPLE = "/custompkgs"   # how the Server of pacman.conf's commented [custom] example ends: not a repository
_repo_counts = {}


def pacman_sections(text):
    """The repositories in pacman.conf, on or commented out (`#[name]`, the way Arch
    ships its optional ones), in file order: {name, on, start, end, keys}. start is
    the header's line, end the next header's; keys = {"Server": [values], …}."""
    lines = text.splitlines()
    heads = [(i, m.group(1), on) for i, line in enumerate(lines)
             for on, rx in ((True, REPO_HEAD), (False, REPO_HEAD_OFF)) if (m := rx.match(line))]
    out = []
    for n, (start, name, on) in enumerate(heads):
        end = heads[n + 1][0] if n + 1 < len(heads) else len(lines)
        keys = {}
        for line in lines[start + 1:end]:
            if (REPO_KEY if on else REPO_KEY_OFF).match(line):
                k, _, v = line.lstrip().lstrip("#").partition("=")
                keys.setdefault(k.strip(), []).append(v.strip())
        if name == "options" or (not on and any(ARCH_EXAMPLE in s for s in keys.get("Server", []))):
            continue
        out.append({"name": name, "on": on, "start": start, "end": end, "keys": keys})
    return out


def with_repos(text, changes):
    """pacman.conf's text with the repositories in changes ({name: on}) turned on
    (header and settings uncommented) or off (commented out); the rest untouched,
    so turning one off and on again gives back the same file."""
    lines = text.splitlines(keepends=True)
    done = set()
    for s in pacman_sections(text):
        name = s["name"]
        if name not in changes or name in done or changes[name] == s["on"]:
            continue
        done.add(name)
        for i in range(s["start"], s["end"]):
            line = lines[i]
            if i == s["start"]:
                lines[i] = line[1:] if changes[name] else "#" + line.lstrip()
            elif changes[name] and REPO_KEY_OFF.match(line):
                lines[i] = line[1:]
            elif not changes[name] and REPO_KEY.match(line):
                lines[i] = "#" + line.lstrip()
    return "".join(lines)


def repo_counts(name):
    """(packages, [installed ones]) in a repository's package list, None before pacman
    has downloaded it. Cached until that list or the installed packages change."""
    try:
        key = (name, (PACMAN_DB / "sync" / f"{name}.db").stat().st_mtime, (PACMAN_DB / "local").stat().st_mtime)
    except OSError:
        return None
    if key not in _repo_counts:
        r = run("pacman", "-Sl", name, timeout=30)
        if r.returncode:
            return None
        lines = r.stdout.splitlines()
        _repo_counts[key] = (len(lines), [ln.split()[1] for ln in lines if " [installed" in ln])
    return _repo_counts[key]


def repos_get():
    text = read_text(PACMAN_CONF)
    sections = pacman_sections(text)
    on = {s["name"] for s in sections if s["on"]}
    repos, seen = [], set()
    for s in sections:   # a name twice (on and commented out): the one pacman uses
        if s["name"] in seen or (not s["on"] and s["name"] in on):
            continue
        seen.add(s["name"])
        s["counts"] = repo_counts(s["name"]) if s["on"] else None
        repos.append(s)
    listed = run("pacman-conf", "--config", str(PACMAN_CONF), "--repo-list").stdout.split()
    servers = [ln.split("=", 1)[1].strip() for ln in read_text(MIRRORLIST).splitlines()
               if re.match(r"\s*Server\s*=", ln)]
    return {"text": text, "repos": repos, "listed": listed,
            "elsewhere": [n for n in listed if n not in on], "mirrors": servers}


def repo_source(s):
    """Where a repository that isn't Arch's comes from, in a few words."""
    where = [urllib.parse.urlparse(u).hostname or u for u in s["keys"].get("Server", [])]
    where += s["keys"].get("Include", [])
    level = " ".join(s["keys"].get("SigLevel", [])).split()
    unsigned = {"Never", "PackageNever"} & set(level) and "packages aren't signature-checked"
    optional = {"Optional", "PackageOptional"} & set(level) and "unsigned packages accepted"
    return " · ".join(["Not from Arch", *dict.fromkeys(where), *[x for x in (unsigned, optional) if x]])


def wanted_repos(secs, name, on):
    """The repositories that should be on after turning name on or off. The testing
    ones move as one: core-testing with extra-testing, and multilib-testing with them
    while multilib is on, so packages built against each other stay at matching versions."""
    active = {n for n, s in secs.items() if s["on"]}
    want = set(active)
    if name in TESTING or name == "multilib":
        testing = on if name in TESTING else bool(active & set(TESTING))
        multilib = on if name == "multilib" else "multilib" in active
        want -= {*TESTING, "multilib"}
        want |= ({"multilib"} if multilib else set()) | (
            {"core-testing", "extra-testing", *(["multilib-testing"] if multilib else [])} if testing else set())
    else:
        want = want | {name} if on else want - {name}
    return active, want


def change_notes(secs, turned_on, turned_off):
    """What the popup says about a change besides the diff."""
    notes = []
    for n in turned_off:
        installed = (secs[n]["counts"] or (0, []))[1]
        if installed:
            some = ", ".join(installed[:6]) + (f" and {len(installed) - 6} more" if len(installed) > 6 else "")
            notes.append(f"{plural(len(installed), 'installed package')} came from {n} "
                         f"({some}). While it's off, {'they get' if len(installed) != 1 else 'it gets'} no updates.")
    if set(turned_off) & set(TESTING):
        notes.append("Packages you got from testing keep their newer versions until the released ones catch up. "
                     "To go back to the released versions now: sudo pacman -Syuu")
    if set(turned_on) & set(TESTING):
        notes.append("Testing packages aren't released yet: things can break. Turn it off here to stop.")
    return notes


def repo_change(d, name, on, refresh, tell):
    """Turn a repository on or off (with the ones that go with it, see wanted_repos):
    a new pacman.conf, checked by pacman's own parser, then shown and put in place
    in a floating kitty. tell(text, group): the status line, under that group."""
    secs = {s["name"]: s for s in d["repos"]}
    active, want = wanted_repos(secs, name, on)
    tell("", None)

    def refuse(msg):
        tell(msg, "off" if on else "on")   # under the switch that was used
        refresh()
    if missing := sorted(want - set(secs)):
        return refuse(f"pacman.conf has no {', '.join(missing)} to turn on: add it with Edit pacman.conf")
    for t in sorted(want & set(TESTING)):
        base = secs.get(t.removesuffix("-testing"))
        if base and secs[t]["start"] > base["start"]:
            return refuse(f"{t} has to come before {base['name']} in pacman.conf, or pacman never "
                          "uses it: move it with Edit pacman.conf")
    changes = {n: n in want for n in secs if (n in want) != (n in active)}
    if not changes:
        return refresh()

    # the new file, checked by pacman's own parser before anyone sees it
    tmp = Path(tempfile.mkdtemp(prefix="rice-pacman-", dir=RUNTIME))
    now, new = tmp / "pacman.conf.now", tmp / "pacman.conf"
    now.write_text(d["text"])
    new.write_text(with_repos(d["text"], changes))
    r = run("pacman-conf", "--config", str(new), "--repo-list")
    expect = (set(d["listed"]) | {n for n, v in changes.items() if v}) - {n for n, v in changes.items() if not v}
    if r.returncode or set(r.stdout.split()) != expect:
        shutil.rmtree(tmp, ignore_errors=True)
        return refuse("That change didn't come out right, so nothing was changed: " + (
            last_line(r) if r.returncode else "pacman would see " + (", ".join(r.stdout.split()) or "nothing"))
            + ". Try again, or change it by hand with Edit on the pacman.conf row.")

    turned_on = [n for n, v in changes.items() if v]
    turned_off = [n for n, v in changes.items() if not v]
    words = " and ".join(x for x in (turned_on and "on " + ", ".join(turned_on),
                                     turned_off and "off " + ", ".join(turned_off)) if x)
    notes = change_notes(secs, turned_on, turned_off)
    done = "Done." + (f" {', '.join(turned_on)}: the package list arrives with your next update from the bar."
                      if turned_on else "")
    q = shlex.quote
    target = q(str(PACMAN_CONF))
    put = 'cmp -s "$1" "$3" || exit 3; install -m 644 "$2" "$3.rice" && mv "$3.rice" "$3"'   # 3: changed meanwhile
    script = "; ".join([   # in the terminal pieces (core.popup_script)
        f"step {q('Turning ' + words)}", f"note {q('What changes in ' + str(PACMAN_CONF) + ':')}", "echo",
        f"diff --color=always -u {target} {q(str(new))} | tail -n +3",
        *[f"echo; info {q(n)}" for n in notes],
        "echo",   # no question: the change can be undone (turn it back), and the password is the stop
        f"sudo sh -c {q(put)} sh {q(str(now))} {q(str(new))} {target}",
        f"case $? in 0) last {q(done)} ;; "
        f"3) error {q(str(PACMAN_CONF) + ' changed in the meantime, so nothing was done. Try again.')} ;; "
        "*) error 'Nothing was changed: the lines above say why. Try again.' ;; esac",
        f"rm -rf {q(str(tmp))}"])
    in_popup("rice-popup", "Repositories", script, on_done=refresh, done=None)


def edit_as_root(path, refresh):
    """sudoedit in a floating kitty, in your own editor; pacman.conf is checked after."""
    q = shlex.quote
    broken = "pacman can't read it now. Edit it again and fix what it says above."
    check = (f"; if pacman-conf --config {q(str(path))} --repo-list >/dev/null; then last 'pacman reads it fine.'; "
             f"else echo; error {q(broken)}; fi" if path == PACMAN_CONF else "")
    in_popup("rice-popup", f"Edit {path.name}",
             f'SUDO_EDITOR="${{SUDO_EDITOR:-${{VISUAL:-${{EDITOR:-nvim}}}}}}" sudoedit -- {q(str(path))}' + check,
             on_done=refresh, done=None if check else "Done.")


def repo_about(s):
    n = s["name"]
    text = REPO_ABOUT.get(n) or repo_source(s)
    if n in TESTING and not s["on"]:   # once on, all three are in the On group
        text += " · turns on with the others"
    if s["on"]:
        c = s["counts"]
        text += (" · the next update brings its list" if c is None else
                 f" · {thousands(len(c[1]))} of {thousands(c[0])} installed")
    return text


def repo_icon(s):
    """(glyph, colour): Arch's own (teal), Arch's testing ones or someone else's (yellow:
    worth a look); muted while off."""
    n = s["name"]
    glyph = REPO_ICON if n in REPO_ABOUT and n not in TESTING else TESTING_ICON if n in REPO_ABOUT else OTHER_ICON
    if not s["on"]:
        return glyph, C["muted"]
    return glyph, C["teal"] if n in REPO_ABOUT and n not in TESTING else C["yellow"]


def repos_build(d, refresh, msg):
    """msg: the status line and the group it's under ("on", "off"), made with the page
    so it outlives the redraws; msg["tell"](text, group) changes it."""
    def line(s):
        n = s["name"]
        control = (value("Always on") if n in ALWAYS_ON and s["on"] else
                   switch(s["on"], lambda on, n=n: repo_change(d, n, on, refresh, msg["tell"])))
        glyph, color = repo_icon(s)
        return row(n, repo_about(s), control, icon=glyph, icon_color=color, active=s["on"])
    on = [line(s) for s in d["repos"] if s["on"]]
    on += [row(n, "Set in a file pacman.conf includes", value("On"), icon=OTHER_ICON, icon_color=C["teal"])
           for n in d["elsewhere"]]
    off = [line(s) for s in d["repos"] if not s["on"]]
    m = d["mirrors"]
    first = (urllib.parse.urlparse(m[0]).hostname or m[0]) if m else ""
    return vbox(
        group(f"On, in order ({len(on)})", *on),
        reuse(msg["line"]) if msg["at"] == "on" else None,
        group(f"Off ({len(off)})", *(off or [empty("Every repository in pacman.conf is on.")])),
        reuse(msg["line"]) if msg["at"] == "off" else None,
        group("By hand",
              row("Arch mirrors", f"{len(m)}, tried in order from {first}" if m else f"None in {MIRRORLIST}",
                  pill("Edit", lambda: edit_as_root(MIRRORLIST, refresh)),
                  icon="\U000F048D", icon_color=C["teal"] if m else C["red"]),
              row("pacman.conf", "Add a repository someone gave you, or change anything by hand",
                  pill("Edit", lambda: edit_as_root(PACMAN_CONF, refresh)), icon="\U000F0DC9")))


def repos_page(_win):
    line, say = message(xalign=0)
    msg = {"line": line, "at": None}

    def tell(text, at):
        msg["at"] = at
        say(text, bad=bool(text))
    msg["tell"] = tell
    rp = embedded(repos_get, lambda d: repos_build(d, lambda: rp.refresh(force=True), msg), 5000)
    return page("Repositories", "Where pacman gets packages from. A change shows what it does before it's made.", rp)
