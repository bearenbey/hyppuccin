#!/usr/bin/env -S python3 -B
"""Audio drawer: output and microphone volume, device picker, per-app volume.
Opened by clicking the bar's audio module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: preload + toggle)
from panel import (live, run_live, header, section, slider_row, item, item_list, label, vbox, sh, C)

import audio as A  # state() and the pactl helpers are shared with the bar module


def get():
    return A.state(apps=True)


def volume_row(icon_fn, obj, set_cmd, mute_cmd, muted_icon):
    v, muted = A.vol(obj), obj["mute"]
    return slider_row(muted_icon if muted else icon_fn(v), v, lambda val: sh(*set_cmd, f"{val}%"),
                      classes=["dim"] if muted else [], value_text="muted" if muted else None,
                      icon_cb=lambda: (sh(*mute_cmd), live.refresh(delay=150)),
                      icon_tooltip="Unmute" if muted else "Mute",
                      icon_color=C["red"] if muted else C["teal"])


def devices(devs, default, set_default, icon):
    rows = []
    for d in devs:
        on = d["name"] == default
        rows.append(item(icon, A.short(d["description"]), right="default" if on else "", active=on,
                         on_click=None if on else
                         (lambda n=d["name"]: (sh("pactl", set_default, n), live.refresh(delay=200)))))
    return item_list(rows)


def build(d):
    box = vbox(header("󰓃", "Audio"))
    sinks, sources, sink, src = d["sinks"], d["sources"], d["sink"], d["src"]

    box.append(section("Output"))
    if sink:
        box.append(label(A.short(sink["description"]), "subtle", ellipsize=3))
        box.append(volume_row(A.out_icon, sink,
                              ("pactl", "set-sink-volume", "@DEFAULT_SINK@"),
                              ("pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"), "󰝟"))
        if len(sinks) > 1:
            box.append(devices(sinks, sink["name"], "set-default-sink", "󰓃"))
    else:
        box.append(label("No output device", "muted"))

    box.append(section("Microphone"))
    if src:
        box.append(label(A.short(src["description"]), "subtle", ellipsize=3))
        box.append(volume_row(lambda v: "󰍬", src,
                              ("pactl", "set-source-volume", "@DEFAULT_SOURCE@"),
                              ("pactl", "set-source-mute", "@DEFAULT_SOURCE@", "toggle"), "󰍭"))
        if len(sources) > 1:
            box.append(devices(sources, src["name"], "set-default-source", "󰍬"))
    else:
        box.append(label("No microphone", "muted"))

    if d["inputs"]:
        box.append(section("Apps"))
        for i in d["inputs"]:
            p = i.get("properties", {})
            name = p.get("application.name") or p.get("media.name") or "Unknown"
            media = p.get("media.name", "")
            box.append(label(name + (f"  ·  {media}" if media and media != name else ""),
                             "subtle", ellipsize=3, margin_top=4))
            box.append(volume_row(lambda v: "󰎈", i,
                                  ("pactl", "set-sink-input-volume", str(i["index"])),
                                  ("pactl", "set-sink-input-mute", str(i["index"]), "toggle"), "󰎊"))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 1500, 380)
