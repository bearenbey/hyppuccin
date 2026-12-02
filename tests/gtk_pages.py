"""Every Settings page builds, and every live view on it loads its data, in a window
that's never shown. argv: TREE (a scratch copy). Part of ./test quick."""
import time
import traceback

import gtk_common as G
from panel import Live

WAIT_S = 20   # for the slowest live view's first data (nmcli, pacman -Sl, claude …)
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


G.app(steps, show=False)
