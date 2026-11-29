#!/usr/bin/env -S python3 -B
"""Weather drawer: drops down under the bar's weather (its on-click; run again to close).

Usage: weatherpanel.py [city]   (default: rice.toml [weather], shares weather.py's cache)
Shows current conditions, today's details, the next hours and a 3-day forecast.
Opens instantly from the cache; refreshes in the background if it's stale.
"""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (fs, C, GLib, Gtk, label, colored, card, hbox, vbox, button, footer, background, bar_signal,
                   in_terminal, run)

import contextlib
import datetime as dt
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


def with_classes(widget, *classes):
    for c in classes:
        widget.add_css_class(c)
    return widget


def icon(code, night, *classes, **kw):
    """The condition's glyph in its colour."""
    return colored(W.icon_for(code, night), W.COLOR[W.kind(code)], *classes, **kw)


def hero(cur, today, night, mtime, refreshing):
    """Now: the condition, temperature, feels like / high / low."""
    upd = "refreshing…" if refreshing else f"updated {dt.datetime.fromtimestamp(mtime):%H:%M}"
    head = hbox(label(f"WEATHER · {W.CITY.upper()}", "caption", hexpand=True), label(upd, "muted", "kv", xalign=1))
    code = cur["weatherCode"]
    left = vbox(label(W.temp(cur, "temp_"), "temp", "mono"), label(cur["weatherDesc"][0]["value"].strip(), "desc"),
                valign=Gtk.Align.CENTER, hexpand=True)
    right = vbox(*(hbox(label(k, "muted", "kv", hexpand=True), label(v, "kv", "mono", xalign=1), spacing=12)
                   for k, v in (("Feels like", W.temp(cur, "FeelsLike")),
                                ("High", W.temp(today, "maxtemp")),
                                ("Low", W.temp(today, "mintemp")))),
                 spacing=4, valign=Gtk.Align.CENTER)
    main = hbox(icon(code, night, "icon", "big", valign=Gtk.Align.CENTER), left, right, spacing=14, margin_top=4)
    return with_classes(card(head, main), "hero")


def stats(cur, rise, sset):
    return hbox(*(with_classes(card(label(key, "key", "muted"), label(val, "val"), spacing=2), "stat")
                  for key, val in (("Humidity", f"{cur['humidity']}%"),
                                   ("Wind", f"{W.wind(cur)} {cur['winddir16Point']}"),
                                   ("Sunrise", f"{rise:%H:%M}" if rise else "--"),
                                   ("Sunset", f"{sset:%H:%M}" if sset else "--"))),
                spacing=8, homogeneous=True, margin_top=8)


def next_hours(data, now):
    """The next 8 three-hour slots, spilling into tomorrow."""
    slots = []
    for day in data["weather"][:3]:
        d = dt.date.fromisoformat(day["date"])
        for h in day["hourly"]:
            t = dt.datetime.combine(d, dt.time(int(h["time"]) // 100))
            if t > now:
                slots.append((t, h))
    return hbox(*(with_classes(card(label(f"{t:%H:%M}", "t", "muted", "mono", xalign=0.5),
                                    icon(h["weatherCode"], t.hour < 7 or t.hour >= 18, "i", "icon", xalign=0.5),
                                    label(W.temp(h, "temp"), "v", "mono", xalign=0.5),
                                    label(f"{h['chanceofrain']}%", "r", "mono", xalign=0.5), spacing=4), "hour")
                  for t, h in slots[:8]),
                spacing=6, homogeneous=True)


def forecast(days, today):
    rows = []
    for day in days[:3]:
        d = dt.date.fromisoformat(day["date"])
        mid = day["hourly"][4]  # midday conditions
        rain = max(int(h["chanceofrain"]) for h in day["hourly"])
        rows.append(with_classes(hbox(
            label("Today" if d == today else f"{d:%a %d}", "name"),
            icon(mid["weatherCode"], False, "i", "icon", xalign=0.5),
            label(mid["weatherDesc"][0]["value"].strip(), "subtle", hexpand=True,
                  ellipsize=3),  # Pango.EllipsizeMode.END
            label(f"\U000F058C {rain}%", "r", "mono", xalign=1),
            label(W.temp(day, "mintemp"), "lo", "muted", "mono", xalign=1),
            label(W.temp(day, "maxtemp"), "hi", "mono", xalign=1), spacing=10), "card", "day"))
    return vbox(*rows, spacing=4)


def build_content(data, mtime, stale, refreshing):
    if not data:
        return vbox(label("Loading weather…" if refreshing else "Weather unavailable",
                          "muted", xalign=0.5, margin_top=20, margin_bottom=20, width_chars=40))
    cur = data["current_condition"][0]
    days = W.days(data)
    now = dt.datetime.now()
    rise, sset, night = W.sun(days[0]["astronomy"][0])
    return vbox(hero(cur, days[0], night, mtime, refreshing), stats(cur, rise, sset),
                label("NEXT HOURS", "caption", "section"), next_hours(data, now),
                label("FORECAST", "caption", "section"), forecast(days, now.date()),
                label("Offline: showing cached data", "stale", margin_top=8) if stale else None)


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
        data, mtime = W.load_cache()
        fresh = data and time.time() - mtime < W.MAX_AGE
        show(data, mtime, refreshing=not fresh or force)
        if fresh and not force:
            return
        if force:   # mark the cache as old so fetch() goes online but can still fall back to it
            with contextlib.suppress(OSError):
                os.utime(W.CACHE, (0, 0))

        def work():
            new, stale = W.fetch()
            _, m = W.load_cache()
            GLib.idle_add(lambda: show(new or data, m or mtime, stale) or False)
            bar_signal(W.SIGNAL)  # bar picks up the new data

        background(work)

    update()
    return outer


if __name__ == "__main__":
    run(build, CSS)
