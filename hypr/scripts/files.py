#!/usr/bin/env python3
"""Super + E: your file manager, in your home folder.

hyppuccin comes without a file manager, so this opens the one you install: any
app that calls itself one (FileManager in its desktop file's Categories). With
several, your default for folders wins (`xdg-mime default NAME.desktop
inode/directory`); with none, a notification says how to get one. File managers
that run in a terminal (yazi, ranger…) open in kitty. To always run one command
instead, set fileManager in hypr/hyprland.lua."""
import os
import shlex
import subprocess
import sys

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio  # noqa: E402

try:   # newer GLib keeps desktop files in GioUnix; the name in Gio still works, with a warning
    gi.require_version("GioUnix", "2.0")
    from gi.repository import GioUnix  # noqa: E402
    DesktopAppInfo = GioUnix.DesktopAppInfo
except (ValueError, ImportError):
    DesktopAppInfo = Gio.DesktopAppInfo

HOME = os.path.expanduser("~")
FIELD_CODES = {"%f", "%F", "%u", "%U", "%i", "%c", "%k"}


def is_file_manager(app):
    return isinstance(app, DesktopAppInfo) and "FileManager" in (app.get_categories() or "").split(";")


def pick():
    """The file manager to open, or None. kitty also opens folders, so the default
    app for folders counts only when it's a file manager."""
    default = Gio.AppInfo.get_default_for_type("inode/directory", False)
    if default and is_file_manager(default):
        return default
    seen, found = set(), []
    for app in [*Gio.AppInfo.get_recommended_for_type("inode/directory"), *Gio.AppInfo.get_all()]:
        if is_file_manager(app) and app.should_show() and app.get_id() not in seen:
            seen.add(app.get_id())
            found.append(app)
    return found[0] if found else None


def terminal_command(app):
    """kitty's command for a file manager that runs in a terminal, else None."""
    if not app.get_boolean("Terminal"):
        return None
    argv = [a for a in shlex.split(app.get_commandline() or app.get_executable()) if a not in FIELD_CODES]
    return ["kitty", "--directory", HOME, "-e", *argv]


def main():
    app = pick()
    if app is None:   # a problem: stderr and the exit status say it too (DESIGN.md → Programs)
        subprocess.run(["notify-send", "-a", "File manager", "-i", "system-file-manager",
                        "No file manager installed",
                        "Install the one you like, and the File manager shortcut opens it. For example: sudo pacman -S dolphin"])
        sys.exit("files.py: no file manager installed. Install one, for example: sudo pacman -S dolphin")
    if cmd := terminal_command(app):
        subprocess.Popen(cmd, start_new_session=True)
        return
    app.launch_uris([Gio.File.new_for_path(HOME).get_uri()], None)
    # Some open over D-Bus (DBusActivatable): send that call before this script exits
    try:
        Gio.bus_get_sync(Gio.BusType.SESSION, None).flush_sync(None)
    except Exception:
        pass


if __name__ == "__main__":
    main()
