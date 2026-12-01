"""Weather: the bar's city (checked with wttr.in first) and units (rice.toml [weather])."""
import json
import urllib.parse
import urllib.request

import weather as W
from panel import S, M, Gtk, background, sh, vbox

from core import ROOT, later, lead, save
from ui import dropdown, group, message, page, pill, row


def weather_page(_win):
    L = lead()
    w = L["weather"]
    entry = Gtk.Entry(text=w["city"], placeholder_text="City, e.g. Lisbon", width_chars=22)
    found, say = message()

    def lookup(*_):
        city = entry.get_text().strip()
        if not city:
            return
        say(f"Looking up {city}…")

        def work():
            try:
                url = f"https://wttr.in/{urllib.parse.quote(city)}?format=j1"
                req = urllib.request.Request(url, headers={"User-Agent": "curl/8"})
                with urllib.request.urlopen(req, timeout=12) as r:
                    data = json.load(r)
                cur, area = data["current_condition"][0], data["nearest_area"][0]
                where = ", ".join(x[0]["value"] for x in (area["areaName"], area["region"], area["country"])
                                  if x and x[0]["value"])
                # prime the bar's cache for the new city, so it shows at once
                W.write_atomic(W.cache_path(city), json.dumps(data))
                later(done, city, f"\U000F012C  {where} · {W.temp(cur, 'temp_')} "
                                  f"{cur['weatherDesc'][0]['value'].strip()}", None)
            except Exception as e:
                later(done, city, None, str(e))
        background(work)

    def done(city, ok, err):
        if ok:
            say(ok)
            save("weather", "city", city)
        else:
            say(f"Couldn't find {city} ({err[:60]}); kept {lead()['weather']['city']}", bad=True)

    entry.connect("activate", lookup)
    return page(
        "Weather", "The bar's weather and its forecast drawer (wttr.in, rice.toml [weather]).",
        group("Location",
              row("City", "Press Enter or Save; it's checked before it's used", entry,
                  pill("Save", lookup, on=True)),
              vbox(found, margin_start=M, margin_end=M, margin_bottom=S)),
        group("Units",
              row("Units", None, dropdown(["metric", "imperial"], w["units"],
                                          lambda u: save("weather", "units", u),
                                          names=["Metric (°C, km/h)", "Imperial (°F, mph)"], width=200))),
        group(None, row("Forecast", "Next hours and three days",
                        pill("Open forecast", lambda: sh(str(ROOT / "waybar/scripts/weatherpanel.py"))),
                        pill("Refresh now", lambda: sh(str(ROOT / "waybar/scripts/weather.py"), "--refresh")))),
    )
