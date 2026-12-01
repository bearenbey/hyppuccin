"""AI: the two Claude apps (ai/, optional: ./install.sh --with-ai); the page only
shows when they're linked into ~/.local/bin."""
import json
import shlex
import shutil
import sqlite3
import tempfile
import time
from contextlib import closing
from pathlib import Path

from panel import XS, S, Gtk, background, hbox, label, sh

from core import (CACHE_HOME, DATA_HOME, HOME, LOCAL_BIN, STATE_HOME, applier, clean_env, in_popup, later,
                  read_json, run)
from ui import WARN, confirm_button, group, page, pill, row, value

AI_INSTALLED = any((LOCAL_BIN / n).exists() for n in ("claude-chat", "claude-code"))
AI_STATE = STATE_HOME / "rice"
CHAT_DATA = DATA_HOME / "rice-claude"
CHAT_CACHE = CACHE_HOME / "rice-claude"


def claude_exe():
    return shutil.which("claude", path=clean_env()["PATH"])


def ai_json(name):
    return read_json(AI_STATE / name, {})


def ai_json_set(name, key, val):
    d = ai_json(name)
    d[key] = val
    try:
        AI_STATE.mkdir(parents=True, exist_ok=True)
        (AI_STATE / name).write_text(json.dumps(d))
    except OSError as e:
        applier.show(f"Not saved: {e}", "bad")


def chat_signed_in():
    """True when claude.ai's login cookie is stored (read from a copy: the app may hold a lock)."""
    db = CHAT_DATA / "cookies.sqlite"
    if not db.exists():
        return False
    with tempfile.TemporaryDirectory() as tmp:
        try:
            shutil.copy(db, f"{tmp}/c.sqlite")
            with closing(sqlite3.connect(f"{tmp}/c.sqlite")) as con:
                return con.execute("SELECT count(*) FROM moz_cookies WHERE host LIKE '%claude.ai' "
                                   "AND name = 'sessionKey'").fetchone()[0] > 0
        except (OSError, sqlite3.Error):
            return False


def run_claude(*args, timeout):
    """`claude ARGS` with no terminal at all (stdin /dev/null, own session): started
    from Hyprland, Settings has the login console (tty1) as stdin, and `claude` sets
    up a terminal it finds there, which makes the kernel stop the whole process
    group with SIGTTOU: Settings froze on the AI page."""
    return run(claude_exe() or "claude", *args, timeout=timeout, env=clean_env(), cwd=HOME,
               start_new_session=True)


def code_status():
    """(version, auth dict) of Claude Code; ("", {}) when it isn't installed."""
    if not claude_exe():
        return "", {}
    ver = (run_claude("--version", timeout=10).stdout.split() or ["?"])[0]
    try:
        auth = json.loads(run_claude("auth", "status", timeout=15).stdout)
    except ValueError:
        auth = {}
    return ver, auth


def gi_has(ns, ver):
    """Is a GObject-introspection library installed? (Checks for its typelib instead of
    importing it: importing WebKit just to ask costs ~50 ms and lots of memory.)"""
    return any(Path(d, f"{ns}-{ver}.typelib").exists()
               for d in ("/usr/lib/girepository-1.0", "/usr/lib64/girepository-1.0",
                         "/usr/lib/x86_64-linux-gnu/girepository-1.0"))


def sign_out_chat(done):
    """Close the chat window (it runs as …/claude-chat, often via ~/.local/bin), wait
    until it has exited, then delete its cookies, storage and cache; done() after."""
    def work():
        pat = r"/claude-cha[t]( |$)"
        run("pkill", "-f", pat)
        for _ in range(30):
            if run("pgrep", "-f", pat).returncode:
                break
            time.sleep(0.1)
        else:
            run("pkill", "-KILL", "-f", pat)
            time.sleep(0.3)
        for d in (CHAT_DATA, CHAT_CACHE):
            shutil.rmtree(d, ignore_errors=True)
        later(done)
    background(work)


def ai_page(_win):
    chat_ok, vte_ok = gi_has("WebKit", "6.0"), gi_has("Vte", "3.91")
    exe = claude_exe()

    def size_spin(name, key, default):
        def changed(w):
            ai_json_set(name, key, round(w.get_value() / 100, 2))
            applier.show("Saved · used the next time it opens")
        sp = Gtk.SpinButton.new_with_range(50, 250, 10)
        sp.set_value(round(ai_json(name).get(key, default) * 100))
        sp.connect("value-changed", changed)
        return hbox(sp, label("%", "muted"), spacing=XS)

    def claude_popup(title, *args):
        in_popup("claude-popup", title, shlex.join([exe, *args]))

    # Claude (chat)
    chat_acct = value("Signed in" if chat_signed_in() else "Not signed in")

    def sign_out():
        applier.show("Claude chat: signing out…", "busy")
        sign_out_chat(signed_out)

    def signed_out():
        chat_acct.set_label("Not signed in")
        applier.show("Claude chat: signed out, data cleared")

    chat_rows = [
        row("Claude", "claude.ai in its own window · SUPER+A · notifications and clipboard only, "
            "never the microphone or camera",
            pill("Open", lambda: sh(str(LOCAL_BIN / "claude-chat")), sensitive=chat_ok), icon="\U000F0B79"),
        None if chat_ok else row("Needs webkitgtk-6.0", "sudo pacman -S webkitgtk-6.0", icon=WARN),
        row("Account", "You sign in on the page itself; it stays signed in until you sign out",
            chat_acct, icon="\U000F0004"),
        row("Page zoom", "Also Ctrl+= / Ctrl+- / Ctrl+0 in the window", size_spin("claude-chat.json", "zoom", 1.0),
            icon="\U000F0349"),
        row("Sign out and clear data", "Closes the window and deletes its cookies, storage and cache",
            confirm_button("Sign out", sign_out), icon="\U000F0343"),
    ]

    # Claude Code
    code_acct, code_ver = value("Checking…"), value("Checking…")
    login_btn = pill("Log in", lambda: claude_popup("Claude Code login", "auth", "login"))
    login_btn.set_visible(False)

    def load_status():
        later(show_status, *code_status())

    def show_status(ver, auth):
        code_ver.set_label(ver or "not installed")
        if auth.get("loggedIn"):
            plan = (auth.get("subscriptionType") or auth.get("planTier") or "").capitalize()
            code_acct.set_label(" · ".join(x for x in (auth.get("email"), plan) if x))
            login_btn.set_visible(False)
        else:
            code_acct.set_label("Not logged in" if exe else "—")
            login_btn.set_visible(bool(exe))
    background(load_status)

    code_rows = [
        row("Claude Code", "Asks for the project, then runs Claude Code there · SUPER+SHIFT+A",
            pill("Open", lambda: sh(str(LOCAL_BIN / "claude-code")), sensitive=vte_ok and bool(exe)),
            icon="\U000F018D"),
        None if vte_ok else row("Needs vte4", "sudo pacman -S vte4", icon=WARN),
        None if exe else row("Claude Code isn't installed", "curl -fsSL https://claude.ai/install.sh | bash",
                             icon=WARN),
        row("Account", "Claude Code's own login (your Claude plan, no API key)",
            hbox(code_acct, login_btn, spacing=S), icon="\U000F0004"),
        row("Version", None, hbox(code_ver, pill("Update", lambda: claude_popup("Claude Code update", "update"),
                                                 sensitive=bool(exe)), spacing=S), icon="\U000F06B0"),
        row("Terminal text size", "Also Ctrl+= / Ctrl+- / Ctrl+0 in a session",
            size_spin("claude-code.json", "scale", 1.0), icon="\U000F0349"),
        row("Health check", "claude doctor: install, settings and connection",
            pill("Run", lambda: claude_popup("Claude Code doctor", "doctor"), sensitive=bool(exe)),
            icon="\U000F04D9"),
    ]

    return page("AI", "The two Claude apps: chat on claude.ai, and Claude Code for your projects. "
                "Both use your Claude account; no API key. Unofficial: part of this desktop, "
                "not made by or affiliated with Anthropic.",
                group("Chat", *chat_rows), group("Claude Code", *code_rows))
