"""Every Settings page builds, and every live view on it loads its data, in a window
that's never shown; the User page's picture chooser lists the pictures it can read, and
Printing's Start it looks again once the service is started.
argv: TREE (a scratch copy). Part of ./test quick."""
import time
import traceback

import gtk_common as G
from panel import Live

WAIT_S = 20   # for the slowest live view's first data (nmcli, pacman -Sl …)
lives = []    # every Live made, with what became of it: _t_loaded / _t_error

_init, _get, _apply = Live.__init__, Live._get, Live._apply


def init(self, *args, **kw):
    self._t_loaded, self._t_error = False, ""
    lives.append(self)
    _init(self, *args, **kw)


def get(self):
    data = _get(self)
    if isinstance(data, Live.Error):   # shown as "Loading…" forever on a page: catch it here
        self._t_error = f"reading its data failed: {data}"
    return data


def apply(self, data, force):
    try:
        _apply(self, data, force)
    except Exception as e:
        traceback.print_exc()
        self._t_error = f"drawing it failed: {type(e).__name__}: {e}"
        return
    if not isinstance(data, Live.Error):
        self._t_loaded = True


Live.__init__, Live._get, Live._apply = init, get, apply


def steps(win):
    import window
    built = []
    for entry in window.PAGES:
        first = len(lives)
        try:
            content = entry.build(win)
        except Exception as e:
            traceback.print_exc()
            G.check(f"{entry.title} builds", False, f"{type(e).__name__}: {e}")
            continue
        G.check(f"{entry.title} builds", content is not None)
        built.append((entry, lives[first:]))
        yield 10
    start = time.monotonic()
    while time.monotonic() - start < WAIT_S:
        if all(lv._t_loaded or lv._t_error for _, ls in built for lv in ls):
            break
        yield 200
    for entry, ls in built:
        for n, lv in enumerate(ls):
            name = f"{entry.title} shows its live data" + (f" ({n + 1})" if len(ls) > 1 else "")
            G.check(name, lv._t_loaded and not lv._t_error,
                    lv._t_error or f"still loading after {WAIT_S} s")
    picture_chooser()
    yield from printing_start(win)


def printing_start(win):
    """Printing → Start it (CUPS off): once the service is started, the page looks again.
    It once stayed on "Printing is off" until Settings was opened again. CUPS and the
    pop-up are stood in for, so this runs without them."""
    import pages.printing as P
    from gtk_common import Gtk
    asked = []
    P.printers = lambda: asked.append(1) or {"ok": False, "error": "cupsd isn't running", "printers": [],
                                             "default": "", "jobs": []}
    P.in_popup = lambda _cls, _title, _cmd, on_done=None, **_kw: on_done and on_done()
    content = P.printing_page(win)

    def start_it():
        return next((w for w in G.walk(content) if isinstance(w, Gtk.Button) and w.get_label() == "Start it"), None)
    for _ in range(30):
        if start_it():
            break
        yield 100
    start = start_it()
    G.check("Printing: with CUPS off, the page offers Start it", start)
    if start:
        start.emit("clicked")
        for _ in range(30):
            if len(asked) > 1:
                break
            yield 100
    G.check("Printing: once the service is started, the page looks again", len(asked) > 1, f"asked {len(asked)} times")


def picture_chooser():
    """The User page's picture chooser: it lists the pictures save_face can read, and
    no other files, with no GTK call that's deprecated (so it outlives GTK 4)."""
    import warnings

    from gtk_common import Gio
    from pages.user import picture_filter

    with warnings.catch_warnings(record=True) as said:
        warnings.simplefilter("always")
        images = picture_filter()

    def takes(content_type, name):
        info = Gio.FileInfo()
        info.set_content_type(content_type)
        info.set_display_name(name)
        return images.match(info)

    pictures = {"image/png": "a.png", "image/jpeg": "a.jpg", "image/webp": "a.webp"}
    others = {"text/plain": "a.txt", "application/pdf": "a.pdf"}
    G.check("User: the picture chooser lists PNG, JPEG and WebP pictures, not text or PDF",
            all(takes(t, n) for t, n in pictures.items()) and not any(takes(t, n) for t, n in others.items()),
            {t: takes(t, n) for t, n in {**pictures, **others}.items()})
    G.check("User: the picture chooser uses no deprecated GTK call",
            not [w for w in said if issubclass(w.category, DeprecationWarning)],
            "; ".join(str(w.message) for w in said))


G.app(steps, show=False)
