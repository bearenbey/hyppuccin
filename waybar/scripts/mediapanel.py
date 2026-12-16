#!/usr/bin/env -S python3 -B
"""Now-playing drawer (playerctl): cover art, seek bar, controls, volume, player picker.
Opened by clicking the bar's media module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (Gtk, Gdk, GLib, live, run_live, background, header, section, slider, slider_row,
                   item, item_list, label, vbox, hbox, button, sh, bar_signal, C, XXS, XS, S, M, L)

import hashlib
import os
import urllib.parse
import urllib.request

from common import CACHE_DIR, cmd_out, remove
import media  # not "as M" like the other drawers: M is the spacing step from panel

ART_DIR = os.path.join(CACHE_DIR, "waybar-media-art")
ART_KEEP = 40   # downloaded covers kept; older ones are deleted
FIELDS = media.FIELDS + ["mpris:artUrl"]
chosen = [None]   # player picked in the list (else media.py's choice)
_cover = {}       # the cover on show, decoded once: {(path, mtime): texture}
_fetching = set()  # cover URLs being downloaded


def _download(url, path):
    tmp = path + ".tmp"
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=5) as r, open(tmp, "wb") as f:
            f.write(r.read(5_000_000))
        os.replace(tmp, path)
        _prune()
    except Exception:   # offline, gone, not an image …: the placeholder stays
        remove(tmp)
    finally:
        _fetching.discard(url)


def _prune():
    """Keep the newest ART_KEEP covers, so the cache doesn't grow forever."""
    with os.scandir(ART_DIR) as it:
        files = sorted(it, key=lambda e: e.stat().st_mtime, reverse=True)
    for e in files[ART_KEEP:]:
        remove(e.path)


def art_file(url):
    """Local path for an mpris:artUrl. http(s) art is downloaded once into a cache, in
    the background: until it's there the drawer shows the placeholder (never waits)."""
    if url.startswith("file://"):
        p = urllib.parse.unquote(url[7:])
        return p if os.path.exists(p) else None
    if url.startswith(("http://", "https://")):
        os.makedirs(ART_DIR, exist_ok=True)
        p = os.path.join(ART_DIR, hashlib.sha1(url.encode()).hexdigest())
        if os.path.exists(p):
            return p
        if url not in _fetching:
            _fetching.add(url)
            background(lambda: _download(url, p))
    return None


def get():
    players = cmd_out("playerctl", "-l").split()
    p = chosen[0] if chosen[0] in players else media.player()
    s = media.state(p, FIELDS) if p else None
    if not s:
        return {"players": players, "s": None}
    s["art"] = art_file(s["mpris:artUrl"]) if s["mpris:artUrl"] else None
    s["statuses"] = {q: cmd_out("playerctl", "-p", q, "status").strip() for q in players}
    return {"players": players, "s": s}


def ctl(*args):
    s = live.data.get("s") if isinstance(live.data, dict) else None   # no data yet: nothing to control
    if s:
        sh("playerctl", "-p", s["player"], *args)
        bar_signal(media.SIGNAL)
        live.refresh(delay=200)


def secs(us):
    try:
        return int(float(us) / 1e6)
    except ValueError:
        return 0


def cover(path):
    """The cover image as a texture (None if it doesn't load). Only the one on show
    is kept, and a file rewritten in place (same path, new art) is read again."""
    try:
        key = (path, os.path.getmtime(path))
    except OSError:
        return None
    if key not in _cover:
        _cover.clear()
        try:
            _cover[key] = Gdk.Texture.new_from_filename(path)
        except GLib.Error:
            _cover[key] = None
    return _cover[key]


def fmt(t):
    return f"{t // 3600}:{t % 3600 // 60:02d}:{t % 60:02d}" if t >= 3600 else f"{t // 60}:{t % 60:02d}"


def art(s):
    """The cover (88 px square: a picture's own size), or a placeholder glyph while there is none.
    The cover lies over an empty square, which alone sets the size: a Gtk.Picture asks for
    its image's size (a video's still is wider than the drawer), and would widen the drawer."""
    tex = cover(s["art"]) if s["art"] else None
    if tex:
        w = Gtk.Overlay(child=Gtk.Box(width_request=88, height_request=88))   # own size: a picture
        pic = Gtk.Picture.new_for_paintable(tex)
        pic.set_content_fit(Gtk.ContentFit.COVER)
        w.add_overlay(pic)
        w.set_overflow(Gtk.Overflow.HIDDEN)
    else:
        w = label("\U000F075A", "icon", xalign=0.5)
        w.set_size_request(88, 88)   # own size: a picture
    w.add_css_class("picture")
    w.set_valign(Gtk.Align.START)
    return w


def seek_bar(s, playing):
    """Slider over the track with the position and length below; None for a stream."""
    pos, length = secs(s["position"]), secs(s["mpris:length"])
    if not length:
        return None
    at = label(fmt(pos), "text-small", "muted", "mono")

    def seek(v):
        at.set_label(fmt(v))
        sh("playerctl", "-p", s["player"], "position", str(v))

    sc = slider(min(pos, length), seek, 0, length, 1, *([] if playing else ["dim"]))
    return vbox(sc, hbox(at, Gtk.Box(hexpand=True), label(fmt(length), "text-small", "muted", "mono")), margin_top=S)


def players(d, s):
    rows = []
    for p in d["players"]:
        st = s["statuses"].get(p, "")
        short = p.split(".")[0]
        rows.append(item(media.ICONS.get(short, media.ICONS["default"]), short.capitalize(), st,   # Playing, Paused
                         active=p == s["player"],
                         on_click=lambda p=p: (chosen.__setitem__(0, p), live.refresh(delay=10))))
    return item_list(rows)


def build(d):
    s = d["s"]
    if not s:
        return vbox(header(media.ICONS["default"], "Media"),
                    label("Nothing playing", "empty", xalign=0.5, margin_top=S, margin_bottom=S))
    name = s["playerName"].lower()
    playing = s["status"] == "Playing"
    box = vbox(header(media.ICONS.get(name, media.ICONS["default"]), s["playerName"].capitalize() or "Media",
                      "Playing" if playing else s["status"]))   # playerctl: Paused, Stopped

    titles = vbox(label(s["title"] or "Unknown title", "text-large", "bold", "bright", wrap=True, lines=2, ellipsize=3,
                        max_width_chars=28),
                  label(s["artist"], "subtle", ellipsize=3) if s["artist"] else None,
                  label(s["album"], "text-small", "muted", ellipsize=3) if s["album"] else None,
                  spacing=XXS, hexpand=True, valign=Gtk.Align.CENTER)
    box.append(hbox(art(s), titles, spacing=M))
    if (bar := seek_bar(s, playing)):
        box.append(bar)

    # glyphs alone, so each is named in its tooltip (as on the bar: media.py)
    prev = button(media.PREV, lambda: ctl("previous"), "flat", "big", "icon", tooltip="Previous")
    play = button(media.PAUSE if playing else media.PLAY, lambda: ctl("play-pause"), "flat", "big", "primary", "icon",
                  tooltip="Pause" if playing else "Play")
    nxt = button(media.NEXT, lambda: ctl("next"), "flat", "big", "icon", tooltip="Next")
    box.append(hbox(prev, play, nxt, spacing=L, halign=Gtk.Align.CENTER, margin_top=XS))

    try:
        vol = round(float(s["volume"]) * 100)
    except ValueError:
        vol = None
    if vol is not None:   # paused: the fill is black_hi, as the seek bar's (dim)
        box.append(slider_row("\U000F057E", vol,
                              lambda v: sh("playerctl", "-p", s["player"], "volume", f"{v / 100:.2f}"),
                              classes=[] if playing else ["dim"], icon_color=C["teal"]))

    if len(d["players"]) > 1:
        box.append(section("Players"))
        box.append(players(d, s))
    return box


def on_key(keyval):
    if keyval == Gdk.KEY_space:
        ctl("play-pause")
    elif keyval == Gdk.KEY_Left:
        ctl("previous")
    elif keyval == Gdk.KEY_Right:
        ctl("next")
    else:
        return False
    return True


if __name__ == "__main__":
    run_live(get, build, 1000, on_key=on_key)
