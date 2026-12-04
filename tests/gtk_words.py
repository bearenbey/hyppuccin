"""Every Settings page at the window's first size: each subtitle fits on one line
(DESIGN.md → Words), the page's and every row's. argv: TREE. Part of ./test settings."""
import gtk_common as G
from gtk_common import Gtk, check, walk
from window import PAGES

FILL_MS = 500   # for a page's live views to fill in


def steps(win):
    yield 300
    for p in PAGES:
        win.show_page(p.id)
        yield FILL_MS
        wrapped = [w.get_label() for w in walk(win.stack.get_visible_child())
                   if isinstance(w, Gtk.Label) and w.get_mapped() and w.get_label()
                   and (w.has_css_class("psub") or w.has_css_class("rsub"))
                   and w.get_layout().get_line_count() > 1]
        check(f"{p.id}: every subtitle on one line", not wrapped, " | ".join(wrapped))


G.app(steps)
