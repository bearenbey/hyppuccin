#!/usr/bin/env -S python3 -B
"""Waybar weather module (wttr.in). Usage: weather.py [city]

Also imported by weatherpanel.py (the click drawer) for fetch() and the icons."""
import datetime as dt
import json
import os
import sys
import time
import urllib.parse
import urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import *  # noqa

CITY = sys.argv[1] if len(sys.argv) > 1 else "London"
CACHE = os.path.join(CACHE_DIR, f"waybar-weather-{CITY.lower()}.json")
SIGNAL = 10
MAX_AGE = 600  # seconds; Waybar polls every 15 min, this just avoids double fetches

# wttr.in (WorldWeatherOnline) condition codes → Material Design nerd-font glyphs
CODES = {
    "clear":   (113,),
    "partly":  (116,),
    "cloudy":  (119, 122),
    "fog":     (143, 248, 260),
    "drizzle": (176, 263, 266, 293, 296, 353),
    "rain":    (299, 302, 305, 308, 356, 359),
    "sleet":   (179, 182, 185, 281, 284, 311, 314, 317, 350, 362, 365, 374, 377),
    "snow":    (227, 230, 323, 326, 329, 332, 335, 338, 368, 371, 392, 395),
    "storm":   (200, 386, 389),
}
ICON = {
    "clear": "\U000F0599", "clear-night": "\U000F0594",
    "partly": "\U000F0595", "partly-night": "\U000F0F31",
    "cloudy": "\U000F0590", "fog": "\U000F0591",
    "drizzle": "\U000F0597", "rain": "\U000F0596",
    "sleet": "\U000F067F", "snow": "\U000F0598", "storm": "\U000F067E",
}
COLOR = {"clear": YELLOW, "partly": TEAL, "cloudy": FG, "fog": MUTED, "drizzle": TEAL,
         "rain": TEAL, "sleet": TEAL, "snow": FG, "storm": RED}
OFFLINE = "\U000F0590"


def kind(code):
    code = int(code)
    return next((k for k, v in CODES.items() if code in v), "cloudy")


def icon_for(code, night=False):
    k = kind(code)
    return ICON.get(f"{k}-night" if night else k, ICON[k])


def deg(t):
    t = int(t)
    return f"{0 if t == 0 else t}°"


def fetch():
    try:
        if time.time() - os.path.getmtime(CACHE) < MAX_AGE:
            with open(CACHE) as f:
                return json.load(f), False
    except (OSError, ValueError):
        pass
    try:
        url = f"https://wttr.in/{urllib.parse.quote(CITY)}?format=j1"
        req = urllib.request.Request(url, headers={"User-Agent": "curl/8"})
        with urllib.request.urlopen(req, timeout=10) as r:
            data = json.load(r)
        data["current_condition"][0]  # sanity check
        write_atomic(CACHE, json.dumps(data))
        return data, False
    except Exception:
        try:  # fall back to stale data rather than an empty bar
            with open(CACHE) as f:
                return json.load(f), True
        except (OSError, ValueError):
            return None, True


def clock(s):
    """wttr.in's "07:41 AM" as a time, or None (e.g. "No sunrise" in polar summer)."""
    try:
        return dt.datetime.strptime(s.strip(), "%I:%M %p").time()
    except ValueError:
        return None


def sun(astro):
    """(sunrise, sunset, night_now) from a day's astronomy entry."""
    rise, sset = clock(astro["sunrise"]), clock(astro["sunset"])
    night = bool(rise and sset) and not (rise <= dt.datetime.now().time() <= sset)
    return rise, sset, night


def main():
    data, stale = fetch()
    if not data:
        emit("text", "", f"{OFFLINE}  --", "offline")
        return
    cur = data["current_condition"][0]
    night = sun(data["weather"][0]["astronomy"][0])[2]
    code = cur["weatherCode"]
    emit("text", "", f"{icon_for(code, night)}  {deg(cur['temp_C'])}", kind(code) + (" stale" if stale else ""))


if __name__ == "__main__":
    main()
