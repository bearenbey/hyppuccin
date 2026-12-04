"""Your mice on the Input devices page: each one found by moving it, and its own speed
and acceleration if you like (rice.toml [input.mice], one Hyprland device rule per
name it shows up as)."""
import json
import os
import re
import struct

import leadfile
from panel import GLib, label, switch, vbox

from core import STATE_HOME, GLibUnix, applier, later, read_json, read_text, save_section
from ui import clear, disclosure, group, in_place, message, pill, reuse, row, value_slider

MICE_SEEN = STATE_HOME / "rice/mice-seen.json"   # models that have moved the pointer
MOUSE_ICON = "\U000F037D"
EV_REL, REL_X, REL_Y = 2, 0, 1
INPUT_EVENT = struct.Struct("llHHi")   # struct input_event: timeval, type, code, value
SPEED_SUB = "-1 slowest · 0 unchanged · 1 fastest"


def speed_slider(sensitivity, on_change):
    """Pointer speed, -1 to 1 (libinput's sensitivity)."""
    return value_slider(sensitivity, -1, 1, 0.05, 100, lambda v: f"{v:+.2f}", on_change)


def accel_switch(accel, on_change):
    """Pointer acceleration on ("adaptive") or off ("flat"): on_change(profile)."""
    return switch(accel != "flat", lambda on: on_change("adaptive" if on else "flat"))


def mouse_model(name):
    """One name per mouse: "Acme Acme Glide 2 Mouse" → "Acme Glide 2" (some vendors
    repeat their name, and a mouse shows up as several interfaces: "… Mouse", "…",
    and once more per way it's connected)."""
    words = name.split()
    words = [w for n, w in enumerate(words) if n == 0 or w.lower() != words[n - 1].lower()]
    if len(words) > 1 and words[-1].lower() == "mouse":
        words.pop()
    return " ".join(words)


def pointer_devices():
    """{model: {"names": {device names}, "nodes": [/dev/input/eventN]}} for everything
    that moves a pointer (relative X and Y), touchpads aside: they have their own group."""
    models = {}
    for block in read_text("/proc/bus/input/devices").split("\n\n"):
        name = re.search(r'^N: Name="(.*)"$', block, re.M)
        rel = re.search(r"^B: REL=([0-9a-f]+)$", block, re.M)
        node = re.search(r"^H: Handlers=.*?\b(event\d+)\b", block, re.M)
        if name and rel and node and int(rel[1], 16) & 3 == 3 and "touchpad" not in name[1].lower():
            m = models.setdefault(mouse_model(name[1]), {"names": set(), "nodes": []})
            m["names"].add(name[1])
            m["nodes"].append(f"/dev/input/{node[1]}")
    return models


def mice_seen():
    return set(read_json(MICE_SEEN, []))


def remember_mouse(model):
    MICE_SEEN.parent.mkdir(parents=True, exist_ok=True)
    leadfile.write_atomic(MICE_SEEN, json.dumps(sorted(mice_seen() | {model})))


def watch_fd(fd, on_ready):
    """A GLib source calling on_ready() when fd can be read (or is gone); it stays
    while on_ready() returns True."""
    add = GLibUnix.fd_add_full if GLibUnix else GLib.unix_fd_add_full
    cond = GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR
    return add(GLib.PRIORITY_DEFAULT, fd, cond, lambda *_: on_ready())


class MotionWatch:
    """Tells real mice from the rest: RGB mouse pads, docks, laptop stands and keyboards'
    extra keys say they're mice too, but only a mouse moves the pointer. While its page
    is shown, this reads the pointer devices (relative motion only; needs the `input`
    group) of models not seen yet, and calls moved(model) the first time one moves."""

    def __init__(self, models, moved):
        self.models, self.moved, self.fds = models, moved, {}   # fd → (model, GLib source)

    def start(self, *_):
        seen = mice_seen()
        for model, dev in self.models.items():
            if model in seen:
                continue
            for node in dev["nodes"]:
                try:
                    fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
                except OSError:
                    continue
                self.fds[fd] = (model, watch_fd(fd, lambda fd=fd: self._read(fd)))

    def stop(self, *_):
        for fd, (_model, src) in list(self.fds.items()):
            self._close(fd, src)

    def _close(self, fd, src=None):
        if src:
            GLib.source_remove(src)
        os.close(fd)
        del self.fds[fd]

    def _read(self, fd):
        model = self.fds[fd][0]
        try:
            data = os.read(fd, INPUT_EVENT.size * 64)
        except BlockingIOError:
            return True
        except OSError:   # unplugged
            data = b""
        if not data:
            self._close(fd)
            return False
        events = INPUT_EVENT.iter_unpack(data[:len(data) - len(data) % INPUT_EVENT.size])
        if not any(t == EV_REL and c in (REL_X, REL_Y) for _s, _us, t, c, _v in events):
            return True
        # found: stop reading this model (this source ends by returning False)
        for other, (m, src) in list(self.fds.items()):
            if m == model:
                self._close(other, None if other == fd else src)
        later(self.moved, model)
        return False


def mice_group(i):
    """Your mice, each on the [input] mouse settings (i) or its own speed and acceleration."""
    connected = pointer_devices()
    own = {m: dict(cfg) for m, cfg in i.get("mice", {}).items()}
    # without the `input` group nothing can be watched: then every pointer device is listed
    watchable = any(os.access(n, os.R_OK) for d in connected.values() for n in d["nodes"])
    box = vbox()
    # forgot: a mouse forgotten here, while its Undo line shows in its place
    state = {"forgot": None}
    line, say = message(xalign=0)
    forgot_row = in_place(line)

    def commit():
        if (err := save_section("input.mice", own)):
            applier.show(err, "bad")

    # a configured mouse plugged in another way (cable instead of receiver): its rule covers that name too
    grown = False
    for model, dev in connected.items():
        if model in own and not dev["names"] <= set(own[model].get("names", [])):
            own[model]["names"] = sorted(dev["names"] | set(own[model].get("names", [])))
            grown = True
    if grown:
        commit()

    def no_undo():
        """Another change: a forgotten mouse's Undo goes."""
        say("")
        state["forgot"] = None

    def set_own(model, on):
        no_undo()
        if on:
            own[model] = {"sensitivity": float(i.get("sensitivity", 0.0)), "accel": i.get("accel", "adaptive"),
                          "names": sorted(connected[model]["names"])}
        else:
            own.pop(model, None)
        commit()
        draw()

    def set_value(model, key, v):
        no_undo()
        own[model][key] = v
        commit()

    def forget(model):
        """Drop the settings of a mouse that isn't connected; Undo brings them back."""
        was = own.pop(model)
        commit()
        state["forgot"] = model
        say(f"\U000F012C  Forgot {model}.", undo=lambda: remember(model, was))
        draw()

    def remember(model, was):
        own[model] = was
        state["forgot"] = None
        commit()
        draw()   # its row comes back in its place

    def rows(model):
        cfg = own.get(model)
        if model not in connected:
            return [row(model, "Not connected · its own settings stay for when it's back",
                        pill("Forget", lambda: forget(model)), icon=MOUSE_ICON)]
        out = [row(model, "Its own speed and acceleration" if cfg else "Uses All mice",
                   switch(bool(cfg), lambda on: set_own(model, on)), icon=MOUSE_ICON, active=bool(cfg))]
        if cfg:
            out += [row("Pointer speed", SPEED_SUB,
                        speed_slider(cfg["sensitivity"], lambda v: set_value(model, "sensitivity", v))),
                    row("Pointer acceleration", "Off: the pointer moves exactly as far as the mouse",
                        accel_switch(cfg["accel"], lambda a: set_value(model, "accel", a)))]
            for r in out[1:]:
                r.add_css_class("subrow")
        return out

    def draw(*_):
        clear(box)
        seen = mice_seen() if watchable else set(connected)
        shown = sorted(m for m in connected if m in seen or m in own)
        others = sorted(m for m in connected if m not in shown)
        forgot = state["forgot"] if state["forgot"] not in own else None
        gone = sorted([m for m in own if m not in connected] + ([forgot] if forgot else []))
        if not shown:
            box.append(label("Move your mouse and it shows up here.", "empty", wrap=True))
        for model in shown + gone:
            for r in ([reuse(forgot_row)] if model == forgot else rows(model)):
                box.append(r)
        if others:
            box.append(disclosure(f"Other pointer devices ({len(others)})",
                                  "They say they're mice but haven't moved the pointer: move one and it moves up",
                                  [r for model in others for r in rows(model)]))

    def moved(model):
        remember_mouse(model)
        draw()

    watch = MotionWatch(connected, moved)
    box.connect("map", watch.start)      # only while the page is shown
    box.connect("unmap", watch.stop)
    draw()
    return group("Your mice", box)
