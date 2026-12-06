"""Accessibility: text and cursor size, reduce motion, the screen reader and the
on-screen keyboard (rice.toml [accessibility], hypr/scripts/a11y.sh)."""
import shutil

from common import pids_of
from panel import sh, switch

from core import ROOT, lead, save, shortcut_keys
from ui import dropdown, group, needs, page, row, toggle


def running(name):
    return bool(pids_of(name))


def a11y_page(_win):
    a = lead().get("accessibility", {})

    def pick(key, options, default, fmt):
        """A dropdown of fixed steps; a hand-edited value shows as the nearest one."""
        cur = min(options, key=lambda o: abs(o - a.get(key, default)))
        return dropdown(options, cur, lambda v: save("accessibility", key, v), names=[fmt(o) for o in options])

    seeing = group("Seeing",
                   row("Text size", "hyppuccin and GTK apps follow at once, Qt apps when they restart",
                       pick("text_scale", [0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0], 1.0,
                            lambda s: f"{round(s * 100)}%")),
                   row("Cursor size", None, pick("cursor_size", [18, 24, 32, 48, 64], 18, lambda s: f"{s} px")),
                   row("Reduce motion", "Turns off window and workspace animations, and asks apps to do the same",
                       toggle("accessibility", "reduce_motion", a.get("reduce_motion", False))))

    def tool(key, title, sub, exe, pkg, start, stop):
        """A switch that turns it on now and at login (start/stop: argv); without the
        program, a note saying which package it needs."""
        if not shutil.which(exe):
            return needs(title, pkg, f"{sub.split('. ')[0].rstrip('.')}. ")

        def flip(on):
            save("accessibility", key, on)
            if on != running(exe):
                sh(*(start if on else stop))
        return row(title, sub, switch(a.get(key, False) or running(exe), flip))

    reader_toggle = [str(ROOT / "hypr/scripts/a11y.sh"), "reader"]
    key = shortcut_keys("screen_reader")   # as set in Settings → Shortcuts; none: no sentence about it
    reader = tool("screen_reader", "Screen reader",
                  "Orca reads the screen aloud." + (f" {key} turns it on or off." if key else ""),
                  "orca", "orca", reader_toggle, reader_toggle)
    osk = tool("keyboard", "On-screen keyboard", "Opens in text fields.", "squeekboard", "squeekboard",
               ["squeekboard"], ["pkill", "-x", "squeekboard"])
    return page("Accessibility", "Text size, motion, screen reader and on-screen keyboard "
                "(rice.toml [accessibility]).",
                seeing, group("Screen reader", reader), group("On-screen keyboard", osk))
