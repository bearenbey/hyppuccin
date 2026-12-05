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
        wrapped = [w.get_label() for w in walk(win.stack.get_visible_child())
                   if isinstance(w, Gtk.Label) and w.get_mapped() and w.get_label()
                   and (w.has_css_class("psub") or w.has_css_class("rsub"))
                   and w.get_layout().get_line_count() > 1]
        check(f"{p.id}: every subtitle on one line{larger}", not wrapped, " | ".join(wrapped))


def steps(win):
    yield 300
    yield from every_page(win)
    G.larger_text(win)
    for p in list(win.built):
        win.forget(p)
    yield from every_page(win, " at larger text")


G.app(steps)
