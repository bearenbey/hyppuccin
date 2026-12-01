#!/usr/bin/env -S python3 -B
"""Weather drawer: drops down under the bar's weather (its on-click; run again to close).

Usage: weatherpanel.py [city]   (default: rice.toml [weather], shares weather.py's cache)
Shows current conditions, today's details, the next hours and a 3-day forecast.
Opens instantly from the cache; refreshes in the background if it's stale.
"""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (C, XXS, XS, S, M, L, GLib, Gtk, label, colored, card, hbox, vbox, button, footer, background, bar_signal,
                   in_terminal, run)

import contextlib
import datetime as dt
import os
import time
import urllib.parse

import weather as W  # fetch(), icons and colours; reads the city from argv like the bar does

# Text and colours are kit classes; only the forecast's own layout is here: the
# hour cards are narrow columns, and the day rows line their values up (DESIGN.md → The kit).
CSS = f"""
.hour       {{ padding: {S}px 0; }}
.day .name  {{ min-width: 4.5em; }}
.day .i     {{ min-width: 2em; }}
.day .hi, .day .lo {{ min-width: 3em; }}
.day .r     {{ min-width: 4.5em; }}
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
    head = hbox(label(f"WEATHER · {W.CITY.upper()}", "caption", hexpand=True), label(upd, "text-small", "muted", xalign=1))
    code = cur["weatherCode"]
    left = vbox(label(W.temp(cur, "temp_"), "text-display", "bold", "bright", "mono"),
                label(cur["weatherDesc"][0]["value"].strip(), "bold"),
                valign=Gtk.Align.CENTER, hexpand=True)
    right = vbox(*(hbox(label(k, "text-small", "muted", hexpand=True), label(v, "text-small", "mono", xalign=1), spacing=M)
                   for k, v in (("Feels like", W.temp(cur, "FeelsLike")),
                                ("High", W.temp(today, "maxtemp")),
                                ("Low", W.temp(today, "mintemp")))),
                 spacing=XS, valign=Gtk.Align.CENTER)
    main = hbox(icon(code, night, "icon", "text-display", valign=Gtk.Align.CENTER), left, right, spacing=M, margin_top=XS)
    return card(head, main)


def stats(cur, rise, sset):
    return hbox(*(card(label(key, "text-small", "muted"), label(val, "text-large", "bold", "bright"), spacing=XXS)
                  for key, val in (("Humidity", f"{cur['humidity']}%"),
                                   ("Wind", f"{W.wind(cur)} {cur['winddir16Point']}"),
                                   ("Sunrise", f"{rise:%H:%M}" if rise else "--"),
                                   ("Sunset", f"{sset:%H:%M}" if sset else "--"))),
                spacing=S, homogeneous=True, margin_top=S)


def next_hours(data, now):
    """The next 8 three-hour slots, spilling into tomorrow."""
    slots = []
    for day in data["weather"][:3]:
        d = dt.date.fromisoformat(day["date"])
        for h in day["hourly"]:
            t = dt.datetime.combine(d, dt.time(int(h["time"]) // 100))
            if t > now:
                slots.append((t, h))
    return hbox(*(with_classes(card(label(f"{t:%H:%M}", "text-small", "muted", "mono", xalign=0.5),
                                    icon(h["weatherCode"], t.hour < 7 or t.hour >= 18, "icon", "text-large", xalign=0.5),
                                    label(W.temp(h, "temp"), "bold", "bright", "mono", xalign=0.5),
                                    label(f"{h['chanceofrain']}%", "text-small", "teal", "mono", xalign=0.5),
                                    spacing=XS), "hour")
                  for t, h in slots[:8]),
                spacing=S, homogeneous=True)


def forecast(days, today):
    rows = []
    for day in days[:3]:
        d = dt.date.fromisoformat(day["date"])
        mid = day["hourly"][4]  # midday conditions
        rain = max(int(h["chanceofrain"]) for h in day["hourly"])
        rows.append(with_classes(hbox(
            label("Today" if d == today else f"{d:%a %d}", "name", "bold"),
            icon(mid["weatherCode"], False, "i", "icon", "text-large", xalign=0.5),
            label(mid["weatherDesc"][0]["value"].strip(), "subtle", hexpand=True,
                  ellipsize=3),  # Pango.EllipsizeMode.END
            label(f"\U000F058C {rain}%", "r", "text-small", "teal", "mono", xalign=1),
            label(W.temp(day, "mintemp"), "lo", "muted", "mono", xalign=1),
            label(W.temp(day, "maxtemp"), "hi", "bold", "bright", "mono", xalign=1), spacing=S), "card", "day"))
    return vbox(*rows, spacing=XS)


def build_content(data, mtime, stale, refreshing):
    if not data:
        return vbox(label("Loading weather…" if refreshing else "Weather unavailable",
                          "muted", xalign=0.5, margin_top=L, margin_bottom=L, width_chars=40))
    cur = data["current_condition"][0]
    days = W.days(data)
    now = dt.datetime.now()
    rise, sset, night = W.sun(days[0]["astronomy"][0])
    return vbox(hero(cur, days[0], night, mtime, refreshing), stats(cur, rise, sset),
                label("NEXT HOURS", "caption", "section"), next_hours(data, now),
                label("FORECAST", "caption", "section"), forecast(days, now.date()),
                label("Offline: showing cached data", "note") if stale else None)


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
            if stale and force and mtime:   # offline: keep the real "updated" time
                with contextlib.suppress(OSError):
                    os.utime(W.CACHE, (mtime, mtime))
            _, m = W.load_cache()
            GLib.idle_add(lambda: show(new or data, m or mtime, stale) or False)
            bar_signal(W.SIGNAL)  # bar picks up the new data

        background(work)

    update()
    return outer


if __name__ == "__main__":
    run(build, CSS)
