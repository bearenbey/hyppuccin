"""Sound: output, microphone and per-app volume, from the volume drawer's state reader."""
import audio as A
import audiopanel
from panel import C, label, sh, vbox

from core import live_refresh
from ui import group, live_page, pill, row, volume_slider


def sound_build(d):
    def devices(devs, default, cmd, icon):
        rows = []
        for dev in devs:
            on = dev["name"] == default
            rows.append(row(A.short(dev["description"]), None,
                            label("In use", "ok") if on else
                            pill("Use", lambda n=dev["name"]: (sh("pactl", cmd, n), live_refresh(delay=200))),
                            icon=icon, icon_color=C["teal"] if on else None, active=on))
        return rows

    def vol_row(title, obj, kind, icon, muted_icon):
        target = {"sink": "@DEFAULT_SINK@", "source": "@DEFAULT_SOURCE@"}.get(kind, str(obj.get("index")))
        what = {"sink": "sink", "source": "source"}.get(kind, "sink-input")
        return row(title, None, volume_slider(
            A.vol(obj), obj["mute"], lambda v: sh("pactl", f"set-{what}-volume", target, f"{v}%"),
            lambda: (sh("pactl", f"set-{what}-mute", target, "toggle"), live_refresh(delay=150)),
            icon, muted_icon))

    box = vbox()
    sink, src = d["sink"], d["src"]
    box.append(group("Output",
                     vol_row("Volume", sink, "sink", A.out_icon(A.vol(sink)), "\U000F075F") if sink else
                     row("No output device"),
                     *devices(d["sinks"], sink and sink["name"], "set-default-sink", "\U000F04C3")))
    box.append(group("Microphone",
                     vol_row("Volume", src, "source", "\U000F036C", "\U000F036D") if src else row("No microphone"),
                     *devices(d["sources"], src and src["name"], "set-default-source", "\U000F036C")))
    apps = []
    for i in d["inputs"]:
        props = i.get("properties", {})
        name = props.get("application.name") or props.get("media.name") or "Unknown"
        media = props.get("media.name", "")
        apps.append(vol_row(name + (f" · {media}" if media and media != name else ""), i, "app",
                            "\U000F0388", "\U000F0389"))
    box.append(group("Apps playing", *(apps or [label("Nothing is playing", "empty")])))
    return box


sound_page = live_page("Sound", "Output, microphone and per-app volume.", audiopanel.get, sound_build, 1500)
