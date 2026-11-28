#!/usr/bin/env -S python3 -B
"""Weather drawer: drops down under the bar's weather (its on-click; run again to close).

Usage: weatherpanel.py [city]   (default: rice.toml [weather], shares weather.py's cache)
Shows current conditions, today's details, the next hours and a 3-day forecast.
Opens instantly from the cache; refreshes in the background if it's stale.
"""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import fs, C, GLib, Gtk, label, colored, card, button, footer, background, bar_signal, in_terminal, run

import contextlib
import datetime as dt
import json
import os
import time
import urllib.parse

import weather as W  # fetch(), icons and colours; reads the city from argv like the bar does

CSS = f"""
.hero .temp {{ color: {C['bright']}; font-size: {fs(40)}px; font-weight: 700; }}
.hero .big  {{ font-size: {fs(46)}px; }}
.hero .desc {{ color: {C['fg']}; font-size: {fs(14)}px; font-weight: 700; }}
.hero .kv   {{ font-size: {fs(12)}px; }}
.stat .val  {{ color: {C['bright']}; font-size: {fs(15)}px; font-weight: 700; }}
.stat .key  {{ font-size: {fs(11)}px; }}
.hour       {{ padding: 8px 0; }}
.hour .t    {{ font-size: {fs(11)}px; }}
.hour .i    {{ font-size: {fs(20)}px; }}
.hour .v    {{ color: {C['bright']}; font-weight: 700; }}
.hour .r    {{ color: {C['teal']}; font-size: {fs(11)}px; }}
.day        {{ padding: 6px 14px; }}
.day .name  {{ font-weight: 700; min-width: 60px; }}
.day .i     {{ font-size: {fs(18)}px; min-width: 30px; }}
.day .hi    {{ color: {C['bright']}; font-weight: 700; min-width: 40px; }}
.day .lo    {{ min-width: 40px; }}
.day .r     {{ color: {C['teal']}; font-size: {fs(12)}px; min-width: 56px; }}
.stale      {{ color: {C['yellow']}; font-size: {fs(12)}px; }}
"""


def load_cache():
    try:
        with open(W.CACHE) as f:
            return json.load(f), os.path.getmtime(W.CACHE)
    except (OSError, ValueError):
        return None, 0


def build_content(data, mtime, stale, refreshing):
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    if not data:
        box.append(label("Loading weather…" if refreshing else "Weather unavailable",
                         "muted", xalign=0.5, margin_top=20, margin_bottom=20, width_chars=40))
        return box

    cur = data["current_condition"][0]
    forecast = W.days(data)
    today = forecast[0]
    now = dt.datetime.now()
    rise, sset, night = W.sun(today["astronomy"][0])
    code = cur["weatherCode"]
    color = W.COLOR[W.kind(code)]

    # ── Hero ──
    head = Gtk.Box(spacing=8)
    head.append(label(f"WEATHER · {W.CITY.upper()}", "caption", hexpand=True))
    upd = "refreshing…" if refreshing else f"updated {dt.datetime.fromtimestamp(mtime):%H:%M}"
    head.append(label(upd, "muted", "kv", xalign=1))

    main = Gtk.Box(spacing=14, margin_top=4)
    main.append(colored(W.icon_for(code, night), color, "icon", "big", valign=Gtk.Align.CENTER))
    left = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, valign=Gtk.Align.CENTER, hexpand=True)
    left.append(label(W.temp(cur, "temp_"), "temp", "mono"))
    left.append(label(cur["weatherDesc"][0]["value"].strip(), "desc"))
    main.append(left)
    right = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4, valign=Gtk.Align.CENTER)
    for k, v in (("Feels like", W.temp(cur, "FeelsLike")),
                 ("High", W.temp(today, "maxtemp")),
                 ("Low", W.temp(today, "mintemp"))):
        r = Gtk.Box(spacing=12)
        r.append(label(k, "muted", "kv", hexpand=True))
        r.append(label(v, "kv", "mono", xalign=1))
        right.append(r)
    main.append(right)
    hero = card(head, main)
    hero.add_css_class("hero")
    box.append(hero)

    # ── Stats ──
    stats = Gtk.Box(spacing=8, homogeneous=True, margin_top=8)
    for key, val in (("Humidity", f"{cur['humidity']}%"),
                     ("Wind", f"{W.wind(cur)} {cur['winddir16Point']}"),
                     ("Sunrise", f"{rise:%H:%M}" if rise else "--"),
                     ("Sunset", f"{sset:%H:%M}" if sset else "--")):
        c = card(label(key, "key", "muted"), label(val, "val"), spacing=2)
        c.add_css_class("stat")
        stats.append(c)
    box.append(stats)

    # ── Next hours (3-hour slots, spilling into tomorrow) ──
    box.append(label("NEXT HOURS", "caption", "section"))
    slots = []
    for day in data["weather"][:3]:
        d = dt.date.fromisoformat(day["date"])
        for h in day["hourly"]:
            t = dt.datetime.combine(d, dt.time(int(h["time"]) // 100))
            if t > now:
                slots.append((t, h))
    hours = Gtk.Box(spacing=6, homogeneous=True)
    for t, h in slots[:8]:
        n = t.hour < 7 or t.hour >= 18
        col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        col.add_css_class("card")
        col.add_css_class("hour")
        col.append(label(f"{t:%H:%M}", "t", "muted", "mono", xalign=0.5))
        col.append(colored(W.icon_for(h["weatherCode"], n), W.COLOR[W.kind(h["weatherCode"])],
                           "i", "icon", xalign=0.5))
        col.append(label(W.temp(h, "temp"), "v", "mono", xalign=0.5))
        col.append(label(f"{h['chanceofrain']}%", "r", "mono", xalign=0.5))
        hours.append(col)
    box.append(hours)

    # ── Forecast ──
    box.append(label("FORECAST", "caption", "section"))
    days = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
    for day in forecast[:3]:
        d = dt.date.fromisoformat(day["date"])
        mid = day["hourly"][4]  # midday conditions
        rain = max(int(h["chanceofrain"]) for h in day["hourly"])
        r = Gtk.Box(spacing=10)
        r.add_css_class("card")
        r.add_css_class("day")
        r.append(label("Today" if d == now.date() else f"{d:%a %d}", "name"))
        r.append(colored(W.icon_for(mid["weatherCode"]), W.COLOR[W.kind(mid["weatherCode"])],
                         "i", "icon", xalign=0.5))
        r.append(label(mid["weatherDesc"][0]["value"].strip(), "subtle", hexpand=True,
                       ellipsize=3))  # Pango.EllipsizeMode.END
        r.append(label(f"\U000F058C {rain}%", "r", "mono", xalign=1))
        r.append(label(W.temp(day, "mintemp"), "lo", "muted", "mono", xalign=1))
        r.append(label(W.temp(day, "maxtemp"), "hi", "mono", xalign=1))
        days.append(r)
    box.append(days)

    if stale:
        box.append(label("Offline: showing cached data", "stale", margin_top=8))
    return box


def build(_win):
    outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    holder = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
    outer.append(holder)
    outer.append(footer(button("\U000F0450  Refresh", lambda: update(force=True)),
                        right=[button("\U000F0954  Full forecast in terminal",
                                      lambda: in_terminal("curl", "-s", f"wttr.in/{urllib.parse.quote(W.CITY)}?M",
                                                          hold=True))]))

    def show(data, mtime, stale=False, refreshing=False):
        if (child := holder.get_first_child()):
            holder.remove(child)
        try:
            content = build_content(data, mtime, stale, refreshing)
        except (KeyError, IndexError, TypeError, ValueError):   # not what wttr.in normally sends
            content = build_content(None, mtime, stale, False)
        holder.append(content)

    def update(force=False):
        data, mtime = load_cache()
        fresh = data and time.time() - mtime < W.MAX_AGE
        show(data, mtime, refreshing=not fresh or force)
        if fresh and not force:
            return
        if force:   # mark the cache as old so fetch() goes online but can still fall back to it
            with contextlib.suppress(OSError):
                os.utime(W.CACHE, (0, 0))

        def work():
            new, stale = W.fetch()
            _, m = load_cache()
            GLib.idle_add(lambda: show(new or data, m or mtime, stale) or False)
            bar_signal(W.SIGNAL)  # bar picks up the new data

        background(work)

    update()
    return outer


if __name__ == "__main__":
    run(build, CSS)
