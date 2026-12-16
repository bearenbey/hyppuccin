"""./test update: `hyppuccin update` and `hyppuccin source` against a stand-in GitHub
(about 10 s).

Each scenario makes a bare repository (GitHub), a developers' clone that publishes
hyppuccin 1.8 and then a change, and a user's clone with its own HOME, XDG folders
and runtime folder, then runs the user's `hyppuccin update` as you would. Forks and
spins are bare repositories next to it. The project is small and made up, but
`hyppuccin` and the tools it loads are this project's own. `rice` is a stand-in, and
nothing reaches the desktop or the internet."""
import getpass
import os
import re
import shutil
import subprocess
import tomllib
from pathlib import Path

import source
from lib import ROOT, STUB_RICE, own_dirs

GIT = ["git", "-c", "user.name=hyppuccin test", "-c", "user.email=test@hyppuccin.invalid",
       "-c", "init.defaultBranch=main", "-c", "advice.detachedHead=false", "-c", "core.quotepath=off"]


# your own git settings (signing, hooks, a default branch …) stay out of it
GIT_ENV = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}


def git(cwd, *args, env=None):
    r = subprocess.run([*GIT, *map(str, args)], cwd=cwd, capture_output=True, text=True, env=env or GIT_ENV)
    if r.returncode:
        raise RuntimeError(f"git {args[0]}: {r.stderr.strip()}")
    return r.stdout.strip()


def lines(name, n=10):
    return "".join(f"{name} line {i}\n" for i in range(1, n + 1))


def edit(text, n, new):
    """text with line n (from 1) replaced by new."""
    ls = text.splitlines(keepends=True)
    ls[n - 1] = new + "\n"
    return "".join(ls)


RICE_TOML = """\
# hyppuccin's settings
theme = "oxocarbon"

[font]
size = 13          # px
weight = 500

[layout]
gaps = 4

[bar]
height = 30
old = 1            # dropped in 1.9
"""


# what the README's "Installed before `hyppuccin update` existed?" note restores
BOOTSTRAP = ("hyppuccin", "tools/leadfile.py", "tools/term.py", "tools/source.py")


def updater():
    """The updater and what it loads: this project's own (tools/shortcuts.py too, which
    the restore note leaves out: leadfile.py does without it, and the update brings it)."""
    return {"hyppuccin": ((ROOT / "hyppuccin").read_text(), 0o755),
            **{p: (ROOT / p).read_text() for p in (*BOOTSTRAP[1:], "tools/shortcuts.py")}}


def base_files():
    """hyppuccin 1.8 in miniature: the updater and what it needs, then sample files."""
    return {**updater(), "rice": (STUB_RICE, 0o755), "VERSION": "1.8\n", "rice.toml": RICE_TOML}


class Hub:
    """The stand-in GitHub (or a fork's, or a spin's home) and the developers' clone
    that publishes to it. updater=False: from before hyppuccin had an updater."""

    def __init__(self, base, files=None, name="github", first="hyppuccin 1.8", updater=True):
        self.base = base
        self.bare, self.dev = base / f"{name}.git", base / ("dev" if name == "github" else f"{name}-dev")
        git(base, "init", "-q", "--bare", self.bare)
        git(base, "init", "-q", self.dev)
        start = base_files() if updater else {k: v for k, v in base_files().items() if k not in BOOTSTRAP}
        self.write({**start, **(files or {})})
        git(self.dev, "add", "-A")
        git(self.dev, "commit", "-qm", first)
        git(self.dev, "remote", "add", "origin", self.bare)
        git(self.dev, "push", "-q", "origin", "main")

    def fork(self, name, at="main"):
        """Someone's fork: a copy of this history up to at, with its own developers' clone."""
        f = object.__new__(Hub)
        f.base, f.bare, f.dev = self.base, self.base / f"{name}.git", self.base / f"{name}-dev"
        git(self.base, "clone", "-q", "--bare", self.bare, f.bare)
        git(f.bare, "update-ref", "refs/heads/main", git(self.bare, "rev-parse", at))
        git(self.base, "clone", "-q", f.bare, f.dev)
        return f

    def head(self):
        return git(self.bare, "rev-parse", "main")

    def write(self, files, root=None):
        for rel, content in files.items():
            p = (root or self.dev) / rel
            if content is None:
                p.unlink()
                continue
            text, mode = content if isinstance(content, tuple) else (content, 0o644)
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text)
            p.chmod(mode)

    def publish(self, subject, files, version="1.9"):
        """A new hyppuccin on GitHub: files changed (None: deleted)."""
        self.write({**files, "VERSION": f"{version}\n"})
        git(self.dev, "add", "-A")
        git(self.dev, "commit", "-qm", subject)
        git(self.dev, "push", "-q", "-f", "origin", "main")
        return git(self.dev, "rev-parse", "HEAD")

    def user(self, name="you", depth=None):
        return User(self, name, depth)


class User:
    """Someone with hyppuccin installed: a clone, and a home of their own."""

    def __init__(self, hub, name, depth):
        self.env = own_dirs(hub.base / name, home=True)
        self.home = Path(self.env["HOME"])
        self.root = self.home / ".hyppuccin"
        src = f"file://{hub.bare}" if depth else hub.bare
        git(hub.base, "clone", "-q", *(["--depth", depth] if depth else []), src, self.root)

    def update(self, *args, command="update"):
        return subprocess.run([str(self.root / "hyppuccin"), command, *map(str, args)], capture_output=True,
                              text=True, env=self.env, cwd=self.home, timeout=120, stdin=subprocess.DEVNULL)

    def source(self, *args):
        return self.update(*args, command="source")

    def config(self, key):
        r = subprocess.run([*GIT, "config", "--get", key], cwd=self.root, capture_output=True, text=True, env=GIT_ENV)
        return r.stdout.strip()

    def moved(self):
        """What `hyppuccin source` remembers until the next update: anything at all."""
        tip = subprocess.run([*GIT, "rev-parse", "-q", "--verify", "refs/hyppuccin/moved-from"], cwd=self.root,
                             capture_output=True, env=GIT_ENV).returncode == 0
        return bool(self.config("hyppuccin.movedFrom")) or tip

    def path(self, rel):
        return self.root / rel

    def text(self, rel):
        return self.path(rel).read_text()

    def head(self):
        return git(self.root, "rev-parse", "HEAD")

    def files(self):
        """Everything in the clone but .git: {path: (mode, content)}, links as links."""
        out = {}
        for d, dirs, names in os.walk(self.root):
            dirs[:] = [x for x in dirs if x != ".git"]
            for n in names:
                p = Path(d, n)
                rel = p.relative_to(self.root).as_posix()
                out[rel] = ("link", os.readlink(p)) if p.is_symlink() else (p.stat().st_mode & 0o777, p.read_bytes())
        return out

    def log(self):
        """The last update's output.log ("Everything it printed")."""
        runs = sorted((Path(self.env["XDG_STATE_HOME"]) / "rice").glob("update-*"))
        return (runs[-1] / "output.log").read_text() if runs else ""

    def backup(self, kind, rel):
        """A file the update set aside: kind yours | hyppuccin."""
        runs = sorted((Path(self.env["XDG_STATE_HOME"]) / "rice").glob("update-*"))
        return (runs[-1] / kind / rel) if runs else Path("/nonexistent")


def said(r):
    """What it printed (both streams), for a check's detail."""
    text = (r.stdout + r.stderr).strip().splitlines()
    return " / ".join(text[-6:])


def ran(g, r, code=0, what="finished"):
    return g.check(what, r.returncode == code, f"exit {r.returncode}: {said(r)}")


# ── Scenarios ────────────────────────────────────────────────────────────

def up_to_date(g, base):
    you = Hub(base).user()
    r = you.update()
    ran(g, r)
    g.check("says it's up to date", "up to date" in r.stdout, said(r))


def check_only(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user()
    hub.publish("Change a.conf", {"conf/a.conf": lines("a2")})
    before, head = you.files(), you.head()
    r = you.update("--check")
    ran(g, r, 10, "exits 10: there's an update")
    g.check("names both versions", "1.9 is available" in r.stdout and "you have 1.8" in r.stdout, said(r))
    g.check("changes nothing", you.files() == before and you.head() == head)


def untouched_follow(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a"), "conf/b.conf": lines("b"), "conf/d.sh": "echo d\n"})
    you = hub.user()
    target = hub.publish("Change, delete, add, make executable",
                         {"conf/a.conf": lines("a2"), "conf/b.conf": None, "conf/c.conf": lines("c"),
                          "conf/d.sh": ("echo d\n", 0o755)})
    r = you.update()
    ran(g, r)
    g.check("changed file follows", you.text("conf/a.conf") == lines("a2"))
    g.check("deleted file goes", not you.path("conf/b.conf").exists())
    g.check("the changed file's old version is set aside", you.backup("yours", "conf/a.conf").is_file()
            and you.backup("yours", "conf/a.conf").read_text() == lines("a"))
    g.check("…and the deleted file's", you.backup("yours", "conf/b.conf").is_file()
            and you.backup("yours", "conf/b.conf").read_text() == lines("b"))
    g.check("new file arrives", you.path("conf/c.conf").exists())
    g.check("mode follows", os.access(you.path("conf/d.sh"), os.X_OK))
    g.check("the clone is on the new version", you.head() == target)
    g.check("headline names both versions", "1.9 is available" in r.stdout, said(r))
    g.check("the new version's half carries on the step count (Theme 2/2)",
            re.search(r"^\S+\s+Theme\s+2/2$", r.stdout, re.M), said(r))


def merged(g, base):
    hub = Hub(base, {"conf/m.conf": lines("m")})
    you = hub.user()
    mine = edit(lines("m"), 2, "my line 2")
    you.path("conf/m.conf").write_text(mine)
    hub.publish("Change line 9", {"conf/m.conf": edit(lines("m"), 9, "hyppuccin line 9")})
    r = you.update()
    ran(g, r)
    text = you.text("conf/m.conf")
    g.check("your line stays", "my line 2" in text, text)
    g.check("hyppuccin's line arrives", "hyppuccin line 9" in text, text)
    g.check("your version before is set aside", you.backup("yours", "conf/m.conf").read_text() == mine)
    g.check("says it merged", "Merged" in r.stdout, said(r))


def conflicts(g, base):
    hub = Hub(base, {"conf/k.conf": lines("k"), "conf/del.conf": lines("del")})
    you = hub.user()
    mine = edit(lines("k"), 3, "my line 3")
    you.path("conf/k.conf").write_text(mine)
    you.path("conf/del.conf").unlink()
    you.path("conf/own.conf").write_text("a file of my own\n")
    theirs = edit(lines("k"), 3, "hyppuccin line 3")
    hub.publish("Same lines, a file you deleted, a file you have",
                {"conf/k.conf": theirs, "conf/del.conf": lines("del2"), "conf/own.conf": "hyppuccin's own\n"})
    r = you.update()
    ran(g, r)
    g.check("same lines changed: yours stays", you.text("conf/k.conf") == mine)
    g.check("…and hyppuccin's is set aside", you.backup("hyppuccin", "conf/k.conf").read_text() == theirs)
    g.check("a file you deleted stays deleted", not you.path("conf/del.conf").exists())
    g.check("a file of yours where hyppuccin adds one stays", you.text("conf/own.conf") == "a file of my own\n")
    g.check("says what it kept and why (under the warning: stderr)", "you and hyppuccin changed the same lines" in r.stderr
            and "you deleted it" in r.stderr, said(r))
    g.check("…in its log too", "you deleted it" in you.log(), you.log()[-300:])


def union(g, base):
    hub = Hub(base, {"rofi/apps.txt": "kitty\nfirefox\n"})
    you = hub.user()
    you.path("rofi/apps.txt").write_text("kitty\nfirefox\ngimp\n")
    hub.publish("A new app in the drawer", {"rofi/apps.txt": "kitty\nfirefox\nvlc\n"})
    ran(g, you.update())
    apps = you.text("rofi/apps.txt").split()
    g.check("both added apps are listed", "gimp" in apps and "vlc" in apps, apps)


def settings(g, base):
    hub = Hub(base)
    you = hub.user()
    mine = (RICE_TOML.replace("size = 13 ", "size = 15 ").replace("weight = 500", "weight = 600")
            .replace("old = 1 ", "old = 2 ").replace("[layout]\ngaps = 4\n", "[layout]\n")
            + "\n[mine]\nx = 1\n")
    you.path("rice.toml").write_text(mine)
    new = (RICE_TOML.replace("weight = 500", "weight = 400").replace("height = 30", "height = 32\nblur = true")
           .replace("old = 1            # dropped in 1.9\n", "").replace("# hyppuccin's settings", "# hyppuccin's settings, 1.9"))
    hub.publish("New defaults", {"rice.toml": new})
    r = you.update()
    ran(g, r)
    s = tomllib.loads(you.text("rice.toml"))
    g.check("a value you changed stays", s["font"]["size"] == 15, s["font"])
    g.check("…also where the default moved, and it says so", s["font"]["weight"] == 600
            and "default is now 400" in r.stdout, said(r))
    g.check("a value you never changed follows the new default", s["bar"]["height"] == 32, s["bar"])
    g.check("a new setting arrives", s["bar"].get("blur") is True, s["bar"])
    g.check("…counted on the rice.toml line, listed only with --verbose and in the log",
            "1 new" in r.stdout and "bar.blur" not in r.stdout and "bar.blur" in you.log(), said(r))
    g.check("a dropped setting goes, and it says so", "old" not in s["bar"] and "no longer a setting" in r.stdout,
            said(r))
    g.check("a setting you deleted stays deleted", "gaps" not in s.get("layout", {}), s.get("layout"))
    g.check("a section of your own stays", s.get("mine") == {"x": 1}, s.get("mine"))
    g.check("hyppuccin's new comments arrive", "settings, 1.9" in you.text("rice.toml"))
    g.check("your rice.toml before is set aside", you.backup("yours", "rice.toml").read_text() == mine)


def desktop_keys(you):
    """The user's rice.toml: ([keybinds] or None, [shortcuts.desktop])."""
    s = tomllib.loads(you.text("rice.toml"))
    return s.get("keybinds"), s.get("shortcuts", {}).get("desktop", {})


def moved_keys(g, base):
    hub = Hub(base)
    you = hub.user()
    mine = RICE_TOML + ('\n[keybinds]\n# your changes\n"SUPER + Q" = "SUPER + X"\n"SUPER + C" = ""\n'
                        '"SUPER + Return" = "SUPER + T"\n"XF86AudioPlay" = "SUPER + SHIFT + P"\n'
                        '"SUPER + L" = "SUPER + ALT + L"\n"SUPER + slash" = "SUPER + B"\n"SUPER + K" = "SUPER + B"\n')
    you.path("rice.toml").write_text(mine)
    hub.publish("Stock keys only", {"README.md": "keys\n"}, version="2.1")
    r = you.update()
    ran(g, r)
    kb, desk = desktop_keys(you)
    g.check("each change follows its shortcut by name, whatever its key is now",
            desk == {"close_window": "Super + X", "settings": "", "terminal": "Super + T",
                     "play_pause": ["Super + Shift + P", "XF86AudioPause"], "lock": "Super + Alt + L"}, desk)
    g.check("…in [shortcuts.desktop], and [keybinds] goes, comments and all",
            kb is None and "your changes" not in you.text("rice.toml"), you.text("rice.toml")[-300:])
    g.check("it says what each shortcut's key is now", all(s in r.stdout for s in (
            "Close window: Super + X", "Settings: Off", "Terminal: Super + T", "Lock: Super + Alt + L")), said(r))
    g.check("a change to a shortcut that's gone is left out, and said by name (a warning: stderr)",
            "The shortcut list isn't a shortcut any more" in r.stderr
            and "Super + K wasn't one of the desktop's shortcuts" in r.stderr and "Super + B" not in str(desk), said(r))
    g.check("…and what to know about 2.1", "Every key belongs to its app now" in r.stderr
            and "Super + C closes a window" in r.stderr, said(r))
    g.check("…also in output.log", "Every key belongs to its app now" in you.log(), you.log()[-300:])
    hub.publish("Later", {"README.md": "later\n"}, version="2.2")
    r = you.update()
    ran(g, r, what="the next update finished")
    g.check("the next update leaves them where they are, and doesn't say it again",
            desktop_keys(you) == (None, desk) and "Every key belongs to its app now" not in r.stdout + r.stderr,
            said(r))


def keys_notice(g, base):
    hub = Hub(base)
    you = hub.user()
    you.path("rice.toml").write_text(RICE_TOML + "\n[keybinds]\n# your changes to Hyprland's shortcuts\n")
    hub.publish("Stock keys only", {"README.md": "keys\n"}, version="2.1")
    r = you.update()
    ran(g, r)
    g.check("someone who changed no key is told about 2.1 too", "Every key belongs to its app now" in r.stderr, said(r))
    g.check("…and nothing is said to have moved", "[shortcuts.desktop]" not in r.stdout
            and desktop_keys(you)[0] is None, said(r))


LOGIN = """# the login screen
[initial_session]
command = "start-hyprland"
user = "YOUR_USER"
"""


def login_screen(g, base):
    hub = Hub(base, {"greetd/config.toml": LOGIN})
    you = hub.user()
    installed = you.home / "greetd-config.toml"   # /etc/greetd/config.toml, as `hyppuccin greeter` put it
    installed.write_text(LOGIN.replace("YOUR_USER", getpass.getuser()))
    you.env["HYPPUCCIN_GREETD"] = str(installed)
    hub.publish("Reworded", {"greetd/config.toml": LOGIN.replace("the login screen", "the login screen, reworded")})
    r = you.update()
    ran(g, r)
    g.check("only a comment changed: no hyppuccin greeter to run", "hyppuccin greeter" not in r.stdout + r.stderr, said(r))
    hub.publish("A new command", {"greetd/config.toml": LOGIN.replace("start-hyprland", "start-hyprland --new")},
                version="2.0")
    r = you.update()
    ran(g, r)
    g.check("a setting changed: it asks for hyppuccin greeter (under the warning: stderr)", "hyppuccin greeter" in r.stderr, said(r))
    installed.unlink()
    hub.publish("Another", {"greetd/config.toml": LOGIN.replace("start-hyprland", "start-hyprland --newer")},
                version="2.1")
    r = you.update()
    g.check("…and when it can't read the installed one", "hyppuccin greeter" in r.stderr, said(r))


def redrawn(g, base):
    hub = Hub(base, {"app/x.conf.tmpl": "colour = {{ c.accent }}\n", "app/x.conf": "colour = blue\n"})
    you = hub.user()
    you.path("app/x.conf").write_text("colour = pink\n")   # drawn in your theme
    hub.publish("A new template", {"app/x.conf.tmpl": "colour = {{ c.accent }}\nsize = 2\n",
                                   "app/x.conf": "colour = blue\nsize = 2\n",
                                   "app/y.conf.tmpl": "y = {{ c.teal }}\n", "app/y.conf": "y = cyan\n"})
    r = you.update()
    ran(g, r)
    g.check("a drawn file isn't merged (rice apply redraws it)", you.text("app/x.conf") == "colour = pink\n")
    g.check("its template follows", "size = 2" in you.text("app/x.conf.tmpl"))
    g.check("a new drawn file arrives until it's drawn", you.path("app/y.conf").exists())
    g.check("says it'll be redrawn", "redrawn from your theme" in r.stdout, said(r))


def own_commits(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user()
    you.path("conf/a.conf").write_text(lines("mine"))
    git(you.root, "commit", "-qam", "My change")
    hub.publish("Change", {"conf/b.conf": lines("b")})
    before, head = you.files(), you.head()
    r = you.update()
    ran(g, r, 1, "refuses (exit 1)")
    g.check("says why and what to do, on stderr", "of your own" in r.stderr and "pull --rebase" in r.stderr, said(r))
    g.check("changes nothing", you.files() == before and you.head() == head)


def rewritten(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user()
    env = {**GIT_ENV, "GIT_COMMITTER_DATE": "2026-01-01T12:00:00"}
    git(hub.dev, "commit", "-q", "--amend", "--no-edit", env=env)   # same author time and subject, a new id
    target = hub.publish("Change after the rewrite", {"conf/a.conf": lines("a2")})
    r = you.update()
    ran(g, r)
    g.check("says the history was rewritten", "rewritten" in r.stdout, said(r))
    g.check("updates anyway", you.head() == target and you.text("conf/a.conf") == lines("a2"))


def new_messages(g, base):
    """Every commit's message rewritten (hyppuccin's history, December 2026): same
    author time, same files, new ids and subjects."""
    hub = Hub(base, {"conf/a.conf": lines("a")})
    hub.publish("A change", {"conf/b.conf": lines("b")})
    you, shallow = hub.user(), hub.user("iso", depth="1")
    env = {**GIT_ENV, "GIT_COMMITTER_DATE": "2026-12-02T12:00:00"}
    git(hub.dev, "rebase", "-q", "--root", "--exec", "git commit -q --amend -m \"hyppuccin $(cat VERSION): files\"",
        env={**env, "GIT_EDITOR": "true"})
    target = hub.publish("hyppuccin 1.9: conf/c.conf", {"conf/c.conf": lines("c")})
    for who in (you, shallow):
        r = who.update()
        ran(g, r, what=f"{'a shallow clone' if who is shallow else 'a clone'} updates")
        g.check("…says the history was rewritten", "rewritten" in r.stdout, said(r))
        g.check("…lists only the new commit", "conf/c.conf" in r.stdout and "A change" not in r.stdout
                and r.stdout.count("hyppuccin 1.") == 2, said(r))   # the headline and the new commit
        g.check("…and brings it", who.head() == target and who.path("conf/c.conf").exists())


def dry_run(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a"), "conf/k.conf": lines("k"), "conf/b.conf": lines("b")})
    you = hub.user()
    you.path("conf/k.conf").write_text(edit(lines("k"), 3, "mine"))
    hub.publish("Changes", {"conf/a.conf": lines("a2"), "conf/k.conf": edit(lines("k"), 3, "theirs"),
                            "conf/b.conf": None, "conf/n.conf": lines("n")})
    before, head = you.files(), you.head()
    state = sorted(Path(you.env["XDG_STATE_HOME"]).rglob("*"))
    r = you.update("--dry-run")
    ran(g, r)
    g.check("changes nothing", you.files() == before and you.head() == head
            and sorted(Path(you.env["XDG_STATE_HOME"]).rglob("*")) == state)
    out = r.stdout
    g.check("lists what it would update", "Would update 4 files" in out and "Removed conf/b.conf" in out, said(r))
    g.check("…a changed file as updated, an added one as new", re.search(r"Updated\s+conf/a\.conf", out)
            and re.search(r"New\s+conf/n\.conf", out) and not re.search(r"New\s+conf/a\.conf", out), said(r))
    g.check("names what it would keep (a warning: stderr)", "Would keep your version of 1 file" in r.stderr, said(r))
    g.check("says it changed nothing", "Dry run: nothing was changed" in out, said(r))


def interrupted(g, base):
    files = {"conf/a.conf": lines("a"), "conf/b.conf": lines("b"), "conf/c.conf": lines("c")}
    hub = Hub(base, files)
    clean, cut = hub.user("clean"), hub.user("interrupted")
    hub.publish("Several files", {"conf/a.conf": lines("a2"), "conf/b.conf": None, "conf/c.conf": lines("c2"),
                                  "conf/d.conf": lines("d")})
    # an update cut off half way: some files written, HEAD not moved yet
    hub.write({"conf/a.conf": lines("a2"), "conf/b.conf": None}, cut.root)
    ran(g, clean.update(), what="a clean update finishes")
    ran(g, cut.update(), what="running it again finishes")
    g.check("ends exactly like a clean update", cut.files() == clean.files() and cut.head() == clean.head())


def shallow(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user(depth="1")   # like the ISO's copy
    target = hub.publish("Change", {"conf/a.conf": lines("a2")})
    ran(g, you.update())
    g.check("updates", you.head() == target and you.text("conf/a.conf") == lines("a2"))


def never_fetched(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user()
    for ref in ("refs/remotes/origin/HEAD", "refs/remotes/origin/main"):   # like the ISO's seed
        subprocess.run([*GIT, "update-ref", "-d", "--no-deref", ref], cwd=you.root, capture_output=True, env=GIT_ENV)
    target = hub.publish("Change", {"conf/a.conf": lines("a2")})
    ran(g, you.update())
    g.check("updates", you.head() == target)


def not_a_clone(g, base):
    hub = Hub(base)
    copy = base / "copy"
    shutil.copytree(hub.dev, copy, ignore=shutil.ignore_patterns(".git"))
    env = own_dirs(base / "copy-home", home=True)
    r = subprocess.run([str(copy / "hyppuccin"), "update"], capture_output=True, text=True, env=env,
                       stdin=subprocess.DEVNULL, timeout=60)
    ran(g, r, 1, "refuses (exit 1)")
    g.check("says it isn't a git clone", "isn't a git clone" in r.stderr, said(r))


def links(g, base):
    """Links into the project that become copies when hyppuccin removes what they
    point at; the dry run predicts exactly those."""
    files = {p: f"{p} v1\n" for p in (
        "conf/old.conf", "conf/edited.conf", "conf/stays.conf", "conf/yours-gone.conf", "conf/datafile",
        "whole/init.lua", "whole/lua/a.lua", "partial/a.conf", "partial/b.conf", "mine/x.conf", "moved/a.conf",
        "nested/sub/only.conf", "nested/keep.conf", "deep/sub/only.conf", "tidy/sub/only.conf")}
    hub = Hub(base, files)
    you = hub.user()
    cfg, data = Path(you.env["XDG_CONFIG_HOME"]), Path(you.env["XDG_DATA_HOME"])
    made = {   # link → what it points at; True: it becomes a copy
        cfg / "app/old.conf": ("conf/old.conf", True),               # removed
        cfg / "app/edited.conf": ("conf/edited.conf", False),        # removed, but you edited it: it stays
        cfg / "app/stays.conf": ("conf/stays.conf", False),          # not removed
        cfg / "app/yours-gone.conf": ("conf/yours-gone.conf", True),  # you deleted it, then hyppuccin did
        data / "app/datafile": ("conf/datafile", True),             # ~/.local/share too
        cfg / "whole": ("whole", True),                             # a whole folder removed
        cfg / "partial": ("partial", False),                        # one of two files removed
        cfg / "mine": ("mine", False),                              # a file of yours is in it
        cfg / "moved": ("moved", False),                            # a new file arrives in it
        cfg / "nested-sub": ("nested/sub", True),                   # emptied
        cfg / "nested": ("nested", False),                          # keep.conf stays
        cfg / "deep": ("deep", True),                               # emptied two folders down
        cfg / "tidy": ("tidy", False),                              # an empty folder of yours is in it
        cfg / "a/b/c/d/too-deep": ("conf/old.conf", False),         # deeper than links are made: not looked at
    }
    for link, (rel, _) in made.items():
        link.parent.mkdir(parents=True, exist_ok=True)
        link.symlink_to(you.path(rel))
    you.path("conf/edited.conf").write_text("my edit\n")
    you.path("conf/yours-gone.conf").unlink()
    you.path("mine/notes.txt").write_text("my notes\n")
    you.path("tidy/empty").mkdir()
    hub.publish("Remove things", {**{p: None for p in files if p not in (
        "conf/stays.conf", "partial/b.conf", "nested/keep.conf")}, "moved/sub/new.conf": "new\n"})

    def named(out, phrase):
        home = str(you.home)   # ~ in what it prints
        return sorted(ln.split()[1].replace("~", home, 1) for ln in out.splitlines() if phrase in ln)
    expected = sorted(str(link) for link, (_, copy) in made.items() if copy)
    dry = you.update("--dry-run")
    ran(g, dry, what="the dry run finishes")
    g.check("the dry run predicts them", named(dry.stdout, "would become your own copy") == expected,
            named(dry.stdout, "would become your own copy"))
    r = you.update()
    ran(g, r)
    g.check("the update turns those into copies", named(r.stdout, "is now your own copy") == expected,
            named(r.stdout, "is now your own copy"))
    g.check("on disk: those are copies, the rest still links",
            sorted(str(link) for link in made if not link.is_symlink()) == expected)
    g.check("a folder copy has its files", (cfg / "whole/lua/a.lua").read_text() == "whole/lua/a.lua v1\n")


# ── Where updates come from: hyppuccin source ───────────────────────────────

def source_says(g, base):
    hub = Hub(base)
    you = hub.user()
    r = you.source()
    ran(g, r)
    g.check("names where updates come from, and the branch", f"Updates come from {source.short(str(hub.bare))}" in r.stdout
            and "main" in r.stdout, said(r))
    g.check("…and how to go back to hyppuccin's own", source.short(source.REPO) in r.stdout
            and "--reset" in r.stdout, said(r))
    r = you.source("--nonsense")
    ran(g, r, 2, "an unknown option: refuses (exit 2, as a mistake in the arguments)")
    r = you.source(hub.bare)
    ran(g, r, what="the same address again finishes")
    g.check("…says so, and remembers nothing", "already come from" in r.stdout and not you.moved(), said(r))


def fork_ahead(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user(depth="1")   # like the ISO's copy
    fork = hub.fork("fork")
    target = fork.publish("Fork change", {"conf/f.conf": "fork\n"}, version="1.9")
    r = you.source(fork.bare)
    ran(g, r, what="hyppuccin source ADDRESS finishes")
    g.check("says where updates come from now, and its version", f"Updates now come from {source.short(str(fork.bare))}" in r.stdout
            and "hyppuccin 1.9" in r.stdout, said(r))
    g.check("says it runs their code (a warning: stderr)", "Follow only someone you trust" in r.stderr, said(r))
    g.check("the clone follows it", you.config("remote.origin.url") == str(fork.bare))
    g.check("…and nothing else changed yet", you.head() == hub.head() and not you.path("conf/f.conf").exists())
    r = you.update()
    ran(g, r)
    g.check("the update says it's switching", f"Switching to {source.short(str(fork.bare))}" in r.stdout, said(r))
    g.check("…lists what the fork has", "Fork change" in r.stdout, said(r))
    g.check("…and brings it", you.head() == target and you.path("conf/f.conf").exists())
    g.check("…then forgets where it came from", not you.moved())


def fork_behind(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a"), "conf/m.conf": lines("m")})
    first = hub.head()
    you = hub.user()
    hub.publish("Official fix", {"conf/a.conf": lines("a2")})
    ran(g, you.update(), what="the official update finishes")
    fork = hub.fork("spin", at=first)   # made before that fix
    target = fork.publish("Spin change", {"conf/s.conf": "spin\n"}, version="1.8-spin")
    mine = edit(lines("m"), 2, "my line 2")
    you.path("conf/m.conf").write_text(mine)
    ran(g, you.source(fork.bare), what="hyppuccin source finishes")
    r = you.update()
    ran(g, r, what="the update finishes: the official commit isn't yours")
    g.check("lists what only the spin has", "Spin change" in r.stdout and "Official fix" not in r.stdout, said(r))
    g.check("says what the spin doesn't have", "doesn't have 1 of the changes" in r.stdout, said(r))
    g.check("your files follow the spin", you.head() == target and you.text("conf/a.conf") == lines("a")
            and you.path("conf/s.conf").exists())
    g.check("your edit stays", "my line 2" in you.text("conf/m.conf"))
    g.check("then it forgets where it came from", not you.moved())
    r = you.update()
    ran(g, r, what="the next update finishes")
    g.check("…up to date", "up to date" in r.stdout, said(r))


def spin_from_scratch(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user()
    spin = Hub(base, {"conf/a.conf": lines("spin a")}, name="spin", first="My spin 1.0")
    git(spin.dev, "push", "-q", "origin", "main:stable")
    stable = spin.head()
    spin.publish("Not ready yet", {"conf/b.conf": "b\n"}, version="2.0")   # main only
    ran(g, you.source(spin.bare, "stable"), what="hyppuccin source ADDRESS BRANCH finishes")
    g.check("follows that branch", you.config("branch.main.merge") == "refs/heads/stable")
    r = you.update()
    ran(g, r, what="the update finishes: none of its history is shared")
    g.check("lists the spin's commits", "My spin 1.0" in r.stdout, said(r))
    g.check("brings that branch", you.head() == stable and you.text("conf/a.conf") == lines("spin a")
            and not you.path("conf/b.conf").exists())


def own_commits_moved(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a"), "conf/m.conf": lines("m")})
    first = hub.head()
    you = hub.user()
    hub.publish("Official fix", {"conf/a.conf": lines("a2")})
    ran(g, you.update(), what="the official update finishes")
    you.path("conf/m.conf").write_text(edit(lines("m"), 2, "my line 2"))
    git(you.root, "commit", "-qam", "My change")
    fork = hub.fork("spin", at=first)
    fork.publish("Spin change", {"conf/s.conf": "spin\n"})
    ran(g, you.source(fork.bare), what="hyppuccin source finishes")
    before, head = you.files(), you.head()
    r = you.update()
    ran(g, r, 1, "the update refuses (exit 1)")
    g.check("lists only your commit, above the error (both on stderr)", "My change" in r.stderr
            and "Official fix" not in r.stdout + r.stderr and "1 commit of your own" in r.stderr, said(r))
    g.check("changes nothing", you.files() == before and you.head() == head)
    fix = next((ln.split(" rebase ", 1)[1] for ln in r.stderr.splitlines() if " rebase " in ln), "")
    g.check("says how to keep it", fix.startswith("--autostash --onto"), said(r))
    if fix:
        git(you.root, "rebase", "-q", *fix.split())
        r = you.update()
        ran(g, r, what="after that git command, the update finishes")
        log = git(you.root, "log", "--format=%s")
        g.check("your commit is on top of the spin", log.startswith("My change\nSpin change"), log)


def your_fork(g, base):
    """The README's and the manual's "your own fork": point your copy at it, push to it,
    update from it, and bring hyppuccin's new versions in with Sync fork."""
    hub = Hub(base, {"conf/a.conf": lines("a")})
    you = hub.user(depth="1")   # like the ISO's copy
    fork = hub.fork("yours")
    ran(g, you.source(fork.bare), what="hyppuccin source YOUR_FORK finishes")
    mine = edit(lines("a"), 2, "my line 2")
    you.path("conf/a.conf").write_text(mine)
    git(you.root, "add", "conf/a.conf")
    git(you.root, "commit", "-qm", "My change")
    git(you.root, "push", "-q")
    g.check("git push goes to your fork", git(fork.bare, "rev-parse", "main") == you.head())
    r = you.update()
    ran(g, r)
    g.check("…which is then up to date, and done switching", "up to date" in r.stdout and not you.moved(), said(r))
    hub.publish("Official fix", {"conf/b.conf": lines("b")})
    for args in (("pull", "-q", "--no-rebase", "origin", "main"),             # Sync fork: your commits,
                 ("pull", "-q", "--no-rebase", "--no-edit", hub.bare, "main"),   # hyppuccin's new ones,
                 ("push", "-q", "origin", "main")):                              # into your fork
        git(fork.dev, *args)
    r = you.update()
    ran(g, r, what="the update after Sync fork finishes")
    g.check("brings hyppuccin's new version", "Official fix" in r.stdout and you.path("conf/b.conf").exists(), said(r))
    g.check("your change stays", you.text("conf/a.conf") == mine and you.head() == fork.head())


def going_back(g, base):
    hub = Hub(base)
    you = hub.user()
    fork = hub.fork("fork")
    fork.publish("Fork change", {"conf/f.conf": "fork\n"})
    other = hub.fork("other")
    ran(g, you.source(fork.bare), what="to a fork finishes")
    ran(g, you.source(other.bare), what="to another before updating finishes")
    g.check("remembers where the files came from", you.config("hyppuccin.movedFrom") == f"{hub.bare} main",
            you.config("hyppuccin.movedFrom"))
    ran(g, you.source(hub.bare), what="back again finishes")
    g.check("back where it came from: it forgets the move", not you.moved())
    r = you.update()
    ran(g, r)
    g.check("…and is up to date", "up to date" in r.stdout and "Switching" not in r.stdout, said(r))


def not_hyppuccin(g, base):
    hub = Hub(base)
    you = hub.user()
    other = base / "other"
    git(base, "init", "-q", other)
    (other / "README.md").write_text("something else\n")
    git(other, "add", "-A")
    git(other, "commit", "-qm", "Something else")
    before = you.config("remote.origin.url")
    r = you.source(other)
    ran(g, r, 1, "a repository without hyppuccin: refuses (exit 1)")
    g.check("…says so", "doesn't look like hyppuccin" in r.stderr, said(r))
    r = you.source(base / "nothing-here.git")
    ran(g, r, 1, "an address that doesn't answer: refuses (exit 1)")
    g.check("…says so", "Couldn't read" in r.stderr, said(r))
    g.check("…and nothing changed", you.config("remote.origin.url") == before and not you.moved())


def bootstrap(g, base):
    hub = Hub(base, {"conf/a.conf": lines("a")}, updater=False)
    you = hub.user()
    target = hub.publish("hyppuccin update", {**updater(), "conf/a.conf": lines("a2")})
    git(you.root, "fetch", "-q")
    git(you.root, "restore", "--source=origin/main", "--", *BOOTSTRAP)
    r = subprocess.run(["./hyppuccin", "update"], cwd=you.root, capture_output=True, text=True, env=you.env,
                       timeout=120, stdin=subprocess.DEVNULL)
    ran(g, r)
    g.check("updates", you.head() == target and you.text("conf/a.conf") == lines("a2"))


SCENARIOS = [
    ("Already up to date", up_to_date),
    ("--check", check_only),
    ("Files you never changed follow hyppuccin", untouched_follow),
    ("Your edits are merged", merged),
    ("Where you both changed something, yours stays", conflicts),
    ("rofi/apps.txt keeps both new apps", union),
    ("rice.toml: your settings stay, new defaults arrive", settings),
    ("Shortcuts you changed move to their names in [shortcuts.desktop]", moved_keys),
    ("What to know about 2.1 reaches everyone", keys_notice),
    ("The login screen: hyppuccin greeter only when a setting changed", login_screen),
    ("Theme files are redrawn, not merged", redrawn),
    ("Commits of your own: it refuses", own_commits),
    ("History rewritten on GitHub", rewritten),
    ("Every commit message rewritten", new_messages),
    ("--dry-run", dry_run),
    ("An interrupted update finishes on the next run", interrupted),
    ("A shallow clone (the ISO's)", shallow),
    ("A clone that never fetched (the ISO's seed)", never_fetched),
    ("A copy without .git: it refuses", not_a_clone),
    ("Links that become copies, and the dry run's prediction", links),
    ("hyppuccin source: where updates come from", source_says),
    ("A fork that's ahead (from a shallow clone)", fork_ahead),
    ("A fork without your newest updates: it follows the fork", fork_behind),
    ("A spin started from scratch, on a branch of its choosing", spin_from_scratch),
    ("Commits of your own after a new source: it refuses", own_commits_moved),
    ("Your own fork: push to it, update from it, Sync fork", your_fork),
    ("Changing source twice, then going back", going_back),
    ("Not hyppuccin, or no answer: it refuses", not_hyppuccin),
    ("A clone from before hyppuccin update: the README's note", bootstrap),
]
# ./test runs each with a scratch folder of its own (ctx.base)
GROUPS = [(title, lambda g, ctx, fn=fn: fn(g, ctx.base)) for title, fn in SCENARIOS]
