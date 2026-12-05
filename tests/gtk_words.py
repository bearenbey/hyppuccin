"""Every Settings page at the window's first size: each subtitle fits on one line
(DESIGN.md → Words), the page's and every row's, at the normal text size and at a
larger one (Settings → Accessibility → Text size at 125%). Someone else's words
(row(cut=True)) are cut with … instead, so they never wrap. argv: TREE. Part of
./test settings."""
import gtk_common as G
from gtk_common import Gtk, check, walk
from window import PAGES

FILL_MS = 500   # for a page's live views to fill in


def every_page(win, larger=""):
    for p in PAGES:
        win.show_page(p.id)
        yield FILL_MS
        wrapped = wrapped_here(win)
        check(f"{p.id}: every subtitle on one line{larger}", not wrapped, " | ".join(wrapped))


def wrapped_here(win):
    return [w.get_label() for w in walk(win.stack.get_visible_child())
            if isinstance(w, Gtk.Label) and w.get_mapped() and w.get_label()
            and (w.has_css_class("psub") or w.has_css_class("rsub"))
            and w.get_layout().get_line_count() > 1]


def every_order(win, larger=""):
    """Launcher: each drawer order has its own subtitle (and your order a place and
    arrows on every row); the shipped one is only the first."""
    win.show_page("launcher")
    yield FILL_MS
    for n in range(3):
        sort = next((w for w in walk(win.stack.get_visible_child()) if isinstance(w, Gtk.DropDown)), None)
        sort.set_selected(n)
        yield FILL_MS
        name = sort.get_model().get_string(n)
        check(f"launcher, {name}: every subtitle on one line{larger}", not wrapped_here(win),
              " | ".join(wrapped_here(win)))


def steps(win):
    yield 300
    yield from every_page(win)
    yield from every_order(win)
    G.larger_text(win)
    for p in list(win.built):
        win.forget(p)
    yield from every_page(win, " at larger text")
    yield from every_order(win, " at larger text")


G.app(steps)
