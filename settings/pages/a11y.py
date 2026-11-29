"""Accessibility: text and cursor size, reduce motion, zoom, the screen reader and the
on-screen keyboard (rice.toml [accessibility], hypr/scripts/a11y.sh)."""
import shutil

from panel import sh, switch

from core import ROOT, lead, run, save
from ui import dropdown, group, needs, page, row, toggle


def running(name):
    return run("pgrep", "-x", name).returncode == 0


def a11y_page(_win):
    a = lead().get("accessibility", {})

    def pick(key, options, default, fmt):
        """A dropdown of fixed steps; a hand-edited value shows as the nearest one."""
        cur = min(options, key=lambda o: abs(o - a.get(key, default)))
        return dropdown(options, cur, lambda v: save("accessibility", key, v), names=[fmt(o) for o in options])

    seeing = group("Seeing",
                   row("Text size in apps", "Scales the GTK and Qt sizes set in Appearance → Fonts",
                       pick("text_scale", [0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0], 1.0,
                            lambda s: f"{round(s * 100)} %")),
                   row("Cursor size", None, pick("cursor_size", [18, 24, 32, 48, 64], 18, lambda s: f"{s} px")),
                   row("Reduce motion", "No window or workspace animations; apps are asked to cut theirs too",
                       toggle("accessibility", "reduce_motion", a.get("reduce_motion", False))),
                   row("Zoom", "SUPER+ALT+= zooms in around the pointer, SUPER+ALT+- out, SUPER+ALT+0 off. Step:",
                       pick("zoom_step", [0.25, 0.5, 1.0], 0.5, lambda s: f"{s:g}×")))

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
    reader = tool("screen_reader", "Screen reader", "Orca reads windows, menus and text aloud. SUPER+ALT+S "
                  "turns it on or off for now; this switch also starts it at login.", "orca", "orca",
                  reader_toggle, reader_toggle)
    osk = tool("keyboard", "On-screen keyboard", "squeekboard pops up when you type in a text field; "
               "SUPER+ALT+K shows or hides it.", "squeekboard", "squeekboard",
               ["squeekboard"], ["pkill", "-x", "squeekboard"])
    return page("Accessibility", "Bigger text and cursor, zoom, less motion, a screen reader and an on-screen "
                "keyboard. Saved in rice.toml [accessibility].",
                seeing, group("Screen reader", reader), group("On-screen keyboard", osk))
