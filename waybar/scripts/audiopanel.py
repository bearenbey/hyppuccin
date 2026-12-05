#!/usr/bin/env -S python3 -B
"""Audio drawer: output and microphone volume, device picker, per-app volume.
Opened by clicking the bar's audio module; run again (or Esc) to close."""
import panel  # noqa: F401  (must be first: layer-shell preload + closes an open drawer)
from panel import (live, run_live, header, section, slider_row, item, item_list, label, vbox, sh, C, XS)

import audio as A  # state() and the pactl helpers are shared with the bar module


def get():
    return A.state(apps=True)


def volume_row(icon_fn, obj, set_cmd, mute_cmd, muted_icon):
    v, muted = A.vol(obj), obj["mute"]
    return slider_row(muted_icon if muted else icon_fn(v), v, lambda val: sh(*set_cmd, f"{val}%"),
                      classes=["dim"] if muted else [], value_text="Muted" if muted else None,
                      icon_cb=lambda: (sh(*mute_cmd), live.refresh(delay=150)),
                      icon_tooltip="Unmute" if muted else "Mute",
                      icon_color=C["muted"] if muted else C["teal"])


def devices(devs, default, set_default, icon):
    rows = []
    for d in devs:
        on = d["name"] == default
        rows.append(item(icon, A.short(d["description"]), right="default" if on else "", active=on,
                         on_click=None if on else
                         (lambda n=d["name"]: (sh("pactl", set_default, n), live.refresh(delay=200)))))
    return item_list(rows)


def device_section(box, title, kind, dev, devs, icon_fn, muted_icon, icon, none):
    """Output (kind "sink") or microphone ("source"): the default device's volume,
    and a picker when there's more than one."""
    box.append(section(title))
    if not dev:
        box.append(label(none, "empty", xalign=0.5))   # the Empty state piece
        return
    default = f"@DEFAULT_{kind.upper()}@"
    box.append(label(A.short(dev["description"]), "subtle", ellipsize=3))
    box.append(volume_row(icon_fn, dev, ("pactl", f"set-{kind}-volume", default),
                          ("pactl", f"set-{kind}-mute", default, "toggle"), muted_icon))
    if len(devs) > 1:
        box.append(devices(devs, dev["name"], f"set-default-{kind}", icon))


def build(d):
    box = vbox(header("\U000F04C3", "Audio"))
    device_section(box, "Output", "sink", d["sink"], d["sinks"], A.out_icon, "\U000F075F", "\U000F04C3", "No output device")
    device_section(box, "Microphone", "source", d["src"], d["sources"], lambda v: "\U000F036C", "\U000F036D", "\U000F036C",
                   "No microphone")

    if d["inputs"]:
        box.append(section("Apps"))
        for i in d["inputs"]:
            p = i.get("properties", {})
            name = p.get("application.name") or p.get("media.name") or "Unknown"
            media = p.get("media.name", "")
            box.append(label(name + (f"  ·  {media}" if media and media != name else ""),
                             "subtle", ellipsize=3, margin_top=XS))
            box.append(volume_row(lambda v: "\U000F0388", i,
                                  ("pactl", "set-sink-input-volume", str(i["index"])),
                                  ("pactl", "set-sink-input-mute", str(i["index"]), "toggle"), "\U000F038A"))
    return box


if __name__ == "__main__":   # the settings app imports get() / build() for its pages
    run_live(get, build, 1500)
