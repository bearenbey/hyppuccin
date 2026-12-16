"""What the GTK test scripts (tests/gtk_*.py) share. Import it first: it puts the
scratch tree (argv[1]) on the path the way rice-settings does, then imports panel,
which starts this script again with the layer-shell library preloaded.

They report each check on stdout as "PASS name" or "FAIL name<TAB>detail"
(tests/lib.py gtk_script() reads it); anything else goes to the log."""
import sys
import traceback
from pathlib import Path

TREE = Path(sys.argv[1])
for sub in ("waybar/scripts", "tools", "settings"):
    sys.path.insert(0, str(TREE / sub))

# Importing panel closes the drawer its pidfile names (one drawer at a time). Here that
# pidfile is the test's own, beside its tree, so a test never closes yours; everything
# else (hyprctl, Wayland) keeps the session's runtime folder
import common  # noqa: E402
common.RUNTIME_DIR, _runtime = str(TREE.parent), common.RUNTIME_DIR
import panel  # noqa: E402  (first: re-execs with the preload)
import lib  # noqa: E402  (tests/: HIDE_RULE)
common.RUNTIME_DIR = _runtime
import gi  # noqa: E402
gi.require_version("Graphene", "1.0")
from gi.repository import Gdk, Gio, GLib, Graphene, Gtk  # noqa: E402,F401

FAILED = []


def check(name, ok, detail=""):
    ok = bool(ok)
    if not ok:
        FAILED.append(name)
    detail = " ".join(str(detail).split())   # one line
    print(f"PASS {name}" if ok else f"FAIL {name}\t{detail}", flush=True)
    return ok


def walk(w):
    yield w
    c = w.get_first_child()
    while c:
        yield from walk(c)
        c = c.get_next_sibling()


def buttons(root, text=None, tooltip=None):
    """The buttons on screen under root with that label, or whose tooltip starts so."""
    return [w for w in walk(root) if isinstance(w, Gtk.Button) and w.get_mapped()
            and ((text is not None and w.get_label() == text)
                 or (tooltip is not None and (w.get_tooltip_text() or "").startswith(tooltip)))]


def button(root, text=None, tooltip=None):
    found = buttons(root, text, tooltip)
    return found[0] if found else None


def lines_shown(root):
    """The status lines on screen (ui.message): [(text, offers Undo)]."""
    out = []
    for w in walk(root):
        if isinstance(w, Gtk.Label) and w.has_css_class("found") and w.get_mapped() and w.get_label():
            undo = w.get_next_sibling()
            out.append((w.get_label(), bool(undo and undo.get_mapped())))
    return out


def undo_offered(root):
    """Whether a status line under root offers Undo."""
    return any(u for _, u in lines_shown(root))


LARGER = 1.25   # a larger text size: Settings → Accessibility → Text size at 125%


def larger_text(win):
    """The text sizes from a larger font.size, as `rice` works them out (type_steps), and
    what Settings sizes from them when it starts: the sidebar (16 em), the sliders (20 em).
    Pages built from now on use them; the caller forgets the built ones to see them all."""
    import ui
    size = round(panel.TYPE["body"] * LARGER)
    panel.TYPE.update(small=size - 1, body=size, large=size + 2, title=round(size * 1.5), display=size * 2)
    ui.WIDE = 20 * size
    next(w for w in walk(win) if w.has_css_class("sidebar")).set_size_request(16 * size, -1)
    win.style.load_from_string(panel.base_css() + ui.css())


def shot(win, path):
    """The window's content as a PNG, drawn in this process (no screen capture)."""
    child = win.get_child()
    w, h = child.get_width(), child.get_height()
    snap = Gtk.Snapshot()
    bg = Gdk.RGBA()
    bg.parse(panel.C["crust"])
    snap.append_color(bg, Graphene.Rect().init(0, 0, w, h))
    Gtk.WidgetPaintable.new(child).snapshot(snap, w, h)
    tex = win.get_renderer().render_texture(snap.to_node(), None)
    tex.save_to_png(str(path))


def app(on_ready, show=True):
    """Run a Settings window; on_ready(win) is a generator yielding the ms to wait
    before its next step. show: map the window, where Hyprland keeps class rice-test:
    on a hidden workspace, floating, without focus (tests/lib.py HIDE_RULE). Nearly
    see-through as well, should it ever show."""
    from ui import css
    from window import Window

    GLib.set_prgname("rice-test")
    application = Gtk.Application(application_id=None, flags=Gio.ApplicationFlags.NON_UNIQUE)

    def activate(a):
        style = Gtk.CssProvider()
        style.load_from_string(panel.base_css() + css())
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), style,
                                                  Gtk.STYLE_PROVIDER_PRIORITY_USER)
        win = Window(a, style)
        if show:
            if not lib.hide_test_windows():   # never on your screen: stop instead
                check("Hyprland keeps the test windows out of sight", False, "hyprctl eval didn't take the rule")
                a.quit()
                return
            win.set_opacity(0.01)
            win.present()
        steps = on_ready(win)

        def tick():
            try:
                GLib.timeout_add(next(steps), tick)
            except StopIteration:
                a.quit()
            except Exception as e:
                traceback.print_exc()
                check("ran to the end", False, f"{type(e).__name__}: {e}")
                a.quit()
            return False
        GLib.timeout_add(800 if show else 50, tick)

    application.connect("activate", activate)
    application.run([])
    sys.exit(1 if FAILED else 0)
