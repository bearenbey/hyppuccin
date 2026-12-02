"""Where hyppuccin comes from: its own repository, and the one this copy updates
from (`hyppuccin source` changes that). Used by `hyppuccin` and Settings → About.

A spin of your own: point REPO at your repository (and REPO_URL in arch-install.sh,
which is downloaded on its own and keeps a copy)."""
import re
import subprocess
from pathlib import Path

REPO = "https://github.com/bearenbey/hyppuccin"   # hyppuccin's own: `hyppuccin source --reset` goes back to it
ROOT = Path(__file__).resolve().parent.parent


def short(url):
    """An address as you'd say it: github.com/someone/spin (no https://, login or .git)."""
    s = url.strip().removesuffix("/").removesuffix(".git")
    s, scheme = re.subn(r"^[a-z][a-z0-9+.-]*://", "", s)   # https://, ssh://, git://, file://
    s = re.sub(r"^[^/@]*@", "", s)                         # a login: git@ or user:token@
    if scheme:
        return re.sub(r"^([^/:]+):\d*(?=/)", r"\1", s)     # a port: ssh://host:22/…
    return re.sub(r"^([^/:]+):/*", r"\1/", s)              # scp style: github.com:someone/spin


def web(url):
    """The repository's web page (https://…), or "" for a folder on this computer."""
    s = short(url)
    if url.strip().startswith(("/", "~", ".", "file:")) or "." not in s.split("/")[0]:
        return ""
    return f"https://{s}"


def same(a, b):
    return short(a).lower() == short(b).lower()


def current(root=ROOT):
    """(remote, address, branch) this clone updates from, or None: not a git clone, or
    its branch follows nothing."""
    if not (Path(root) / ".git").exists():   # without this, git would look in the folders above
        return None

    def git(*args):
        r = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, timeout=10)
        return r.stdout.strip() if r.returncode == 0 else ""
    try:
        branch = git("symbolic-ref", "-q", "--short", "HEAD")
        remote = branch and git("config", "--get", f"branch.{branch}.remote")
        url = remote and git("config", "--get", f"remote.{remote}.url")
        merge = remote and git("config", "--get", f"branch.{branch}.merge")
    except (OSError, subprocess.TimeoutExpired):
        return None
    return (remote, url or remote, merge.removeprefix("refs/heads/")) if remote else None
