"""Weather: the bar's city (checked with wttr.in first) and units (rice.toml [weather])."""
import contextlib
import json
import urllib.error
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
        say(f"Looking up {city}…", tone="muted")

        def work():
            try:
                url = f"https://wttr.in/{urllib.parse.quote(city)}?format=j1"
                req = urllib.request.Request(url, headers={"User-Agent": "curl/8"})
                with urllib.request.urlopen(req, timeout=12) as r:
                    data = json.load(r)
                cur, area = data["current_condition"][0], data["nearest_area"][0]
                where = ", ".join(x[0]["value"] for x in (area["areaName"], area["region"], area["country"])
                                  if x and x[0]["value"])
                said = f"\U000F012C  {where} · {W.temp(cur, 'temp_')} {cur['weatherDesc'][0]['value'].strip()}"
            except urllib.error.HTTPError as e:
                later(done, city, None, f"wttr.in doesn't know {city}. Check the spelling, or try a town nearby."
                      if e.code == 404 else "Couldn't reach wttr.in. Try again in a minute.")
                return
            except OSError:   # no network, a timeout
                later(done, city, None, "Couldn't reach wttr.in. Try again in a minute.")
                return
            except Exception as e:   # an answer without the weather in it (bad JSON, a missing field)
                later(done, city, None, f"wttr.in's answer for {city} had no weather in it ({str(e)[:40]}). "
                                        "Try again in a minute.")
                return
            # prime the bar's cache for the new city, so it shows at once (else the bar fetches it)
            with contextlib.suppress(OSError):
                W.write_atomic(W.cache_path(city), json.dumps(data))
            later(done, city, said, None)
        background(work)

    def done(city, ok, err):
        if ok:
            say(ok)
            save("weather", "city", city)
        else:
            say(f"{err} The bar keeps {lead()['weather']['city']}.", bad=True)

    entry.connect("activate", lookup)
    return page(
        "Weather", "The bar's weather and its forecast drawer (wttr.in, rice.toml [weather]).",
        group("Location",
              row("City", "Press Enter: wttr.in checks it, then it's saved", entry),
              vbox(found, margin_start=M, margin_end=M, margin_bottom=S)),
        group("Units",
              row("Units", None, dropdown(["metric", "imperial"], w["units"],
                                          lambda u: (save("weather", "units", u),
                                                     setattr(W, "IMPERIAL", u == "imperial")),   # the lookup's line too
                                          names=["Metric (°C, km/h)", "Imperial (°F, mph)"], em=15))),
        group("Forecast", row("Forecast", "Next hours and three days",
                        pill("Open forecast", lambda: sh(str(ROOT / "waybar/scripts/weatherpanel.py"))),
                        pill("Refresh now", lambda: sh(str(ROOT / "waybar/scripts/weather.py"), "--refresh")))),
    )
