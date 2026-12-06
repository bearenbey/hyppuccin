"""User: your picture (~/.face) and full name, account details, password."""
import grp
import os
import re
import shlex

import gi
from panel import GLib, Gtk, label
from term import home   # tools/term.py: a path as people type it (~/…)

from core import HOME, account, applier, in_popup, read_text
from ui import group, in_place, message, page, pill, reuse, row, value

gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf, Gio  # noqa: E402

FACE_PX = 256   # ~/.face is saved this size (square)
# a removed picture's Undo line: made once, it outlives the page's rebuilds (changed())
removed = {"row": None, "say": None}


def save_face(src, face):
    """A square from the middle of the image src, FACE_PX wide, as face (PNG)."""
    pix = GdkPixbuf.Pixbuf.new_from_file(src)
    pix = pix.apply_embedded_orientation() or pix   # photos taken sideways
    w, h = pix.get_width(), pix.get_height()
    side = min(w, h)
    square = pix.new_subpixbuf((w - side) // 2, (h - side) // 2, side, side)
    _ok, png = square.scale_simple(FACE_PX, FACE_PX, GdkPixbuf.InterpType.HYPER).save_to_bufferv("png", [], [])
    write_face(face, bytes(png))


def picture_filter():
    """The picture chooser's filter: the images save_face can read, asked of GdkPixbuf
    (GTK's own add_pixbuf_formats() is deprecated since GTK 4.20)."""
    images = Gtk.FileFilter(name="Images")
    for fmt in GdkPixbuf.Pixbuf.get_formats():
        for mime in fmt.get_mime_types():
            images.add_mime_type(mime)
    return images


def write_face(face, data):
    """data as face, replaced in one step."""
    tmp = face.with_name(".face.tmp")
    tmp.write_bytes(data)
    tmp.chmod(0o644)   # other apps (a greeter, a lock screen) may read it
    tmp.replace(face)


def face_picture(face, size=72):   # own size: a picture
    """Your picture, in the kit's Picture (DESIGN.md → The kit), or its muted
    account glyph while there's none."""
    if face.is_file():
        inner = Gtk.Picture.new_for_filename(str(face))
        inner.set_content_fit(Gtk.ContentFit.COVER)
        inner.set_can_shrink(True)   # its natural size is the file's (256 px)
    else:
        inner = label("\U000F0004", "icon", xalign=0.5)   # account
    inner.set_size_request(size, size)
    # fixed size: no expanding child may stretch the square
    frame = Gtk.Box(halign=Gtk.Align.START, valign=Gtk.Align.CENTER, hexpand=False, vexpand=False)
    frame.append(inner)
    frame.add_css_class("picture")
    frame.set_overflow(Gtk.Overflow.HIDDEN)
    return frame


def user_page(win):
    pw, full, face = account()
    login = pw.pw_name
    groups = sorted({grp.getgrgid(g).gr_name for g in {pw.pw_gid, *os.getgroups()}})
    greetd = read_text("/etc/greetd/config.toml")

    if not removed["row"]:
        line, removed["say"] = message(xalign=0)
        removed["row"] = in_place(line)
    say = removed["say"]
    msg, tell = message(xalign=0)   # under Name and picture: what went wrong there

    def changed():
        applier.soon()   # the lock screen shows the name and picture
        win.reload("user")

    name = Gtk.Entry(text=full, placeholder_text=login, width_chars=22)

    def save_name():
        new = " ".join(name.get_text().split())
        if new == full:
            return
        if any(ch in new for ch in ":,\\"):   # /etc/passwd's separators
            tell("A name can't have : , or \\ in it.", bad=True)
            return
        if len(new) > 64:
            tell("A name can be at most 64 characters long.", bad=True)
            return
        tell("")
        in_popup("rice-popup", "Your name", f"sudo usermod -c {shlex.quote(new)} {shlex.quote(login)}",
                 on_done=changed)
    name.connect("activate", lambda _e: save_name())

    def choose_picture():
        filters = Gio.ListStore.new(Gtk.FileFilter)
        filters.append(picture_filter())
        dialog = Gtk.FileDialog(title="Choose a picture", filters=filters)
        if (HOME / "Pictures").is_dir():
            dialog.set_initial_folder(Gio.File.new_for_path(str(HOME / "Pictures")))

        def picked(d, result):
            try:
                path = d.open_finish(result).get_path()
            except GLib.Error:   # cancelled
                return
            say("")   # a removed picture's Undo goes with the new one
            try:
                save_face(path, face)
            except (GLib.Error, OSError) as e:
                tell(f"Not saved: {e}", bad=True)
                return
            changed()
        dialog.open(win, None, picked)

    def remove_picture():
        """Remove ~/.face; Undo puts the same picture back."""
        try:
            was = face.read_bytes()
            face.unlink()
        except OSError as e:
            tell(f"Not removed: {e}", bad=True)
            return
        changed()
        say("\U000F012C  Removed your picture.", undo=lambda: put_back(was))

    def put_back(was):
        write_face(face, was)
        changed()   # the picture shows again

    if not greetd:
        signin = None
    elif re.search(rf'^user\s*=\s*"{re.escape(login)}"', greetd, re.M):
        signin = "Automatically at boot, straight to the lock screen"
    else:
        signin = "Another user signs in automatically"
    hero = row(full or login, login if full else "No full name yet", icon=face_picture(face), hero=True)
    return page(
        "User", "Your account on this computer.",
        group("", hero),
        group("Name and picture",
              row("Full name", "Lock screen and apps. Asks for your password", name),
              row("Picture", f"The middle square of any image, saved as {home(face)}",
                  pill("Choose…", choose_picture), pill("Remove", remove_picture) if face.is_file() else None),
              reuse(removed["row"])),
        msg,
        group("Account",
              row("Login name", None, value(login)),
              row("Administrator", "Members of wheel can use sudo", value("Yes" if "wheel" in groups else "No")),
              row("Groups", ", ".join(groups), cut=True),   # the system's list, cut with … when long
              row("Shell", None, value(pw.pw_shell)),
              row("Home folder", None, value(pw.pw_dir)),
              row("Signing in", "/etc/greetd/config.toml", value(signin)) if signin else None),
        group("Password",
              row("Password", "Your current password, then the new one twice, in a terminal",
                  pill("Change…", lambda: in_popup("rice-popup", "Change password", "passwd")))))
