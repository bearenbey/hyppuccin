#!/usr/bin/env -S python3 -B
"""Now-playing drawer (playerctl): cover art, seek bar, controls, volume, player picker.
Opened by clicking the bar's media module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import (fs, Gtk, Gdk, live, run_live, header, section, slider, slider_row, item, item_list,
                   label, vbox, hbox, button, sh, bar_signal, C)

import hashlib
import os
import urllib.parse
import urllib.request
import media as M

ART_DIR = os.path.join(M.CACHE_DIR, "waybar-media-art")
FIELDS = M.FIELDS + ["mpris:artUrl"]
CSS = f"""
.art        {{ border-radius: {panel.RADIUS}px; background: {C['header']}; }}
.noart      {{ font-size: {fs(34)}px; color: {C['muted']}; }}
.mtitle     {{ color: {C['bright']}; font-size: {fs(15)}px; font-weight: 700; }}
.martist    {{ color: {C['teal']}; }}
.malbum     {{ color: {C['muted']}; font-size: {fs(12)}px; }}
.mtime      {{ font-size: {fs(11)}px; color: {C['muted']}; }}
button.big  {{ font-size: {fs(22)}px; min-width: 44px; min-height: 40px; }}
button.play {{ font-size: {fs(26)}px; color: {C['crust']}; background: {C['accent']}; }}
button.play:hover {{ background: {C['accent_hi']}; color: {C['crust']}; }}
"""
_tex = {}
chosen = [None]  # player picked in the list (else media.py's choice)


_fetching = set()


def _download(url, p):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=5) as r, open(p + ".tmp", "wb") as f:
            f.write(r.read(5_000_000))
        os.replace(p + ".tmp", p)
    except Exception:
        pass
    finally:
        _fetching.discard(url)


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
            import threading
            _fetching.add(url)
            threading.Thread(target=_download, args=(url, p), daemon=True).start()
    return None


def get():
    players = M.cmd_out("playerctl", "-l").split()
    p = chosen[0] if chosen[0] in players else M.player()
    s = M.state(p, FIELDS) if p else None
    if not s:
        return {"players": players, "s": None}
    s["art"] = art_file(s["mpris:artUrl"]) if s["mpris:artUrl"] else None
    s["statuses"] = {q: M.cmd_out("playerctl", "-p", q, "status").strip() for q in players}
    return {"players": players, "s": s}


def ctl(*args):
    p = live.data.get("s", {}) and live.data["s"]["player"]
    if p:
        sh("playerctl", "-p", p, *args)
        bar_signal(M.SIGNAL)
        live.refresh(delay=200)


def secs(us):
    try:
        return int(float(us) / 1e6)
    except ValueError:
        return 0


def fmt(t):
    return f"{t // 3600}:{t % 3600 // 60:02d}:{t % 60:02d}" if t >= 3600 else f"{t // 60}:{t % 60:02d}"


def build(d):
    s = d["s"]
    if not s:
        return vbox(header(M.ICONS["default"], "Media"),
                    label("Nothing playing", "empty", xalign=0.5, margin_top=10, margin_bottom=10))
    name = s["playerName"].lower()
    playing = s["status"] == "Playing"
    box = vbox(header(M.ICONS.get(name, M.ICONS["default"]), s["playerName"].capitalize() or "Media",
                      "playing" if playing else s["status"].lower()))

    # ── Cover + titles ──
    if s["art"]:
        if s["art"] not in _tex:  # decode each cover once, not on every refresh
            try:
                _tex[s["art"]] = Gdk.Texture.new_from_filename(s["art"])
            except Exception:
                _tex[s["art"]] = None
        art = Gtk.Picture.new_for_paintable(_tex[s["art"]])
        art.set_content_fit(Gtk.ContentFit.COVER)
        art.set_size_request(88, 88)
        art.set_overflow(Gtk.Overflow.HIDDEN)
    else:
        art = label("\U000F075A", "icon", "noart", xalign=0.5)
        art.set_size_request(88, 88)
    art.add_css_class("art")
    art.set_valign(Gtk.Align.START)
    titles = vbox(label(s["title"] or "Unknown title", "mtitle", wrap=True, lines=2, ellipsize=3,
                        max_width_chars=28),
                  label(s["artist"], "martist", ellipsize=3) if s["artist"] else None,
                  label(s["album"], "malbum", ellipsize=3) if s["album"] else None,
                  spacing=2, hexpand=True, valign=Gtk.Align.CENTER)
    box.append(hbox(art, titles, spacing=14))

    # ── Seek ──
    pos, length = secs(s["position"]), secs(s["mpris:length"])
    if length:
        holder = {}

        def seek(v):
            holder["l"].set_label(fmt(v))
            sh("playerctl", "-p", s["player"], "position", str(v))

        sc = slider(min(pos, length), seek, 0, length, 1, *([] if playing else ["dim"]))
        holder["l"] = label(fmt(pos), "mtime", "mono")
        box.append(vbox(sc, hbox(holder["l"], Gtk.Box(hexpand=True), label(fmt(length), "mtime", "mono")),
                        margin_top=8))

    # ── Controls ──
    prev = button(M.PREV, lambda: ctl("previous"), "flat", "big", "icon")
    play = button(M.PAUSE if playing else M.PLAY, lambda: ctl("play-pause"), "flat", "big", "play", "icon")
    nxt = button(M.NEXT, lambda: ctl("next"), "flat", "big", "icon")
    box.append(hbox(prev, play, nxt, spacing=18, halign=Gtk.Align.CENTER, margin_top=4))

    # ── Volume ──
    try:
        vol = round(float(s["volume"]) * 100)
    except ValueError:
        vol = None
    if vol is not None:
        box.append(slider_row("\U000F057E", vol,
                              lambda v: sh("playerctl", "-p", s["player"], "volume", f"{v / 100:.2f}"),
                              icon_color=C["teal"]))

    # ── Players ──
    if len(d["players"]) > 1:
        box.append(section("Players"))
        rows = []
        for p in d["players"]:
            st = s["statuses"].get(p, "")
            short = p.split(".")[0]
            rows.append(item(M.ICONS.get(short, M.ICONS["default"]), short.capitalize(), st.lower(),
                             active=p == s["player"],
                             on_click=lambda p=p: (chosen.__setitem__(0, p), live.refresh(delay=10))))
        box.append(item_list(rows))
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


run_live(get, build, 1000, 380, CSS, on_key)
