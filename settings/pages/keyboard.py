"""Keyboard: every Hyprland shortcut (the list hyprland.lua writes); a click and the
new keys change one in rice.toml [keybinds]."""
from gi.repository import Gdk
from panel import S, GLib, Gtk, button, hbox, vbox

from core import STATE_HOME, lead, read_json, save_section, submap
from ui import clear, group, message, page, pill, row, value

BINDS_JSON = STATE_HOME / "rice/keybinds.json"
KEY_NAMES = {"left": "←", "right": "→", "up": "↑", "down": "↓", "Return": "Enter", "space": "Space",
             "ESCAPE": "Esc", "Escape": "Esc", "period": ".", "comma": ",", "equal": "=", "minus": "-",
             "slash": "/", "backslash": "\\", "semicolon": ";", "apostrophe": "'", "grave": "`",
             "bracketleft": "[", "bracketright": "]", "Print": "PrtSc", "BackSpace": "Backspace",
             "mouse:272": "Left drag", "mouse:273": "Right drag", "mouse_down": "Scroll ↓", "mouse_up": "Scroll ↑",
             "switch:on:Lid Switch": "Lid closed",
             "XF86AudioRaiseVolume": "Vol +", "XF86AudioLowerVolume": "Vol −", "XF86AudioMute": "Mute key",
             "XF86MonBrightnessUp": "Brightness +", "XF86MonBrightnessDown": "Brightness −",
             "XF86AudioMicMute": "Mic mute key", "XF86AudioNext": "Next key", "XF86AudioPrev": "Prev key",
             "XF86AudioPlay": "Play key", "XF86AudioPause": "Pause key", "XF86Sleep": "Sleep key"}
MOD_ORDER = ["SUPER", "CTRL", "ALT", "SHIFT"]
MOD_ALIAS = {"CONTROL": "CTRL", "MOD4": "SUPER", "WIN": "SUPER", "MOD1": "ALT"}
MOD_MASKS = (("SUPER", Gdk.ModifierType.SUPER_MASK), ("CTRL", Gdk.ModifierType.CONTROL_MASK),
             ("ALT", Gdk.ModifierType.ALT_MASK), ("SHIFT", Gdk.ModifierType.SHIFT_MASK))
MODIFIER_KEYS = {"Super_L", "Super_R", "Shift_L", "Shift_R", "Control_L", "Control_R", "Alt_L", "Alt_R",
                 "Meta_L", "Meta_R", "ISO_Level3_Shift", "Hyper_L", "Hyper_R", "Caps_Lock", "Num_Lock"}


def combo_norm(keys):
    """'SUPER + shift + q' → ('SUPER+SHIFT', 'q'), for comparing combos."""
    parts = [p.strip() for p in keys.split("+")]
    mods = sorted({MOD_ALIAS.get(p.upper(), p.upper()) for p in parts[:-1] if p}, key=MOD_ORDER.index)
    return "+".join(mods), parts[-1].lower()


def combo_pretty(keys):
    if not keys:
        return "Off"
    parts = [p.strip() for p in keys.split(" + ")] if " + " in keys else [keys]
    *mods, key = parts
    key = KEY_NAMES.get(key, key.upper() if len(key) == 1 else key)
    return " + ".join([MOD_ALIAS.get(m.upper(), m.upper()).title() if m.upper() != "SUPER" else "Super"
                       for m in mods] + [key])


def bind_name(b):
    """What a shortcut does: its description after the category ("Apps|Terminal" → "Terminal")."""
    return b["desc"].partition("|")[2]


def keyboard_page(win):
    binds = read_json(BINDS_JSON)
    if binds is None:
        return page("Keyboard", "No list of shortcuts yet: reload Hyprland (it writes "
                    f"{BINDS_JSON}) and open this page again.")
    st = {"custom": dict(lead().get("keybinds", {})), "capturing": None, "rows": {}, "pending": None, "timer": 0}
    msg, show_msg = message(xalign=0)
    search = Gtk.SearchEntry(placeholder_text="Search shortcuts…", hexpand=True)
    search.add_css_class("search")

    def current(b):
        return st["custom"].get(b["default"], b["default"])

    def say(text, bad=False, offer=False, undo=None):
        show_msg(text, bad, undo)
        fix.set_visible(offer)

    def commit():
        """Rewrite the key lines of rice.toml [keybinds] (its comments stay) and apply.
        False, with the reason on the line, when it couldn't be saved."""
        st["custom"] = {k: v for k, v in st["custom"].items() if v != k}
        if (err := save_section("keybinds", st["custom"])):
            say(err, bad=True)
            return False
        refresh()
        return True

    def assign(b, keys):
        st["custom"][b["default"]] = keys
        return commit()

    def put_back(custom, text):
        """The Undo of a reset: the shortcuts as they were before it."""
        def undo():
            st["custom"] = custom
            return text if commit() else None
        return undo

    def back_to_default(b):
        before, was = dict(st["custom"]), current(b)
        st["custom"].pop(b["default"], None)
        if commit():
            say(f"\U000F012C  {bind_name(b)} is back to {combo_pretty(b['default'])}.",
                undo=put_back(before, f"\U000F012C  {bind_name(b)} is {combo_pretty(was)} again."))

    def owner(keys, skip):
        n = combo_norm(keys)
        return next((o for o in binds if o is not skip and current(o) and combo_norm(current(o)) == n), None)

    def take_over():
        b, keys = st["pending"]
        other = owner(keys, b)
        if other:
            st["custom"][other["default"]] = ""
        st["pending"] = None
        if assign(b, keys):
            say(f"\U000F012C  {combo_pretty(keys)} → {bind_name(b)}; "
                f"{bind_name(other) if other else 'the other shortcut'} is off now.")

    fix = pill("Take it", take_over, on=True)
    fix.set_visible(False)

    def stop_capture():
        if st["capturing"]:
            st["capturing"] = None
            submap("reset")
            refresh()

    def start_capture(b):
        stop_capture()
        st["capturing"] = b
        submap("rice-capture")
        say("Press the new shortcut. Esc cancels, Backspace turns it off.")
        refresh()
        if st["timer"]:
            GLib.source_remove(st["timer"])

        def timeout():
            st["timer"] = 0
            if st["capturing"] is b:
                stop_capture()
                say("")
            return False
        st["timer"] = GLib.timeout_add_seconds(15, timeout)

    def on_key(kv, code, state):
        """Every key press reaches this first (Window.key_hook); True: it was the new shortcut."""
        b = st["capturing"]
        if not b:
            return False
        name = Gdk.keyval_name(kv) or ""
        if name in MODIFIER_KEYS:
            return True
        mods = [m for m, mask in MOD_MASKS if state & mask]
        stop_capture()
        if not mods and name == "Escape":
            say("")
            return True
        if not mods and name == "BackSpace":
            if assign(b, ""):
                say(f"\U000F012C  {bind_name(b)} is off.")
            return True
        # the key as Hyprland names it: without Shift (SHIFT + 1, not SHIFT + exclam)
        ok, base, *_ = win.get_display().translate_key(code, 0, 0)
        key = Gdk.keyval_name(base if ok else kv) or name
        if len(key) == 1:
            key = key.upper()
        keys = " + ".join(mods + [key])
        other = owner(keys, b)
        if other:
            st["pending"] = (b, keys)
            say(f"{combo_pretty(keys)} is already “{bind_name(other)}”. "
                "Take it (that one turns off), or pick another.", bad=True, offer=True)
            return True
        if assign(b, keys):
            say(f"\U000F012C  {bind_name(b)}: {combo_pretty(keys)}")
        return True

    win.key_hook = on_key

    def bind_row(b):
        cat, _, text = b["desc"].partition("|")
        now, changed = current(b), b["default"] in st["custom"]
        widgets = []
        if changed:
            widgets.append(button("\U000F0450", lambda b=b: back_to_default(b),
                                  tooltip=f"Back to {combo_pretty(b['default'])}"))
        if b["fixed"]:
            widgets.append(value(combo_pretty(now)))
        elif st["capturing"] is b:
            widgets.append(pill("Press keys…", stop_capture, on=True))
        else:
            k = pill(combo_pretty(now), lambda b=b: start_capture(b))
            k.set_tooltip_text("Click, then press the new shortcut")
            widgets.append(k)
        sub = f"was {combo_pretty(b['default'])}" if changed else ("mouse / switch, fixed" if b["fixed"] else None)
        r = row(text or cat, sub, *widgets, active=changed)
        r.search_text = f"{b['desc']} {combo_pretty(now)} {now}".lower()
        return r

    holder = vbox()

    def filter_rows(*_):
        q = search.get_text().strip().lower()
        for g, rows in st["rows"].items():
            for r in rows:
                r.set_visible(not q or q in r.search_text)
            g.set_visible(any(r.get_visible() for r in rows))

    def refresh():
        clear(holder)
        cats = {}
        for b in binds:
            cats.setdefault(b["desc"].partition("|")[0] if "|" in b["desc"] else "Other", []).append(b)
        st["rows"] = {}
        for cat, bs in cats.items():
            rows = [bind_row(b) for b in bs]
            g = group(cat, *rows)
            st["rows"][g] = rows
            holder.append(g)
        filter_rows()

    def reset_all():
        before = dict(st["custom"])
        st["custom"] = {}
        if commit():
            say("\U000F012C  Every shortcut is back to its default.",
                undo=put_back(before, "\U000F012C  Your shortcuts are back.") if before else None)

    search.connect("search-changed", filter_rows)
    refresh()
    return page("Keyboard", "Hyprland's shortcuts. Click one and press the new keys; changes are saved in "
                "rice.toml [keybinds] and apply right away. SUPER+/ shows the active ones.",
                hbox(search, pill("Reset all", reset_all), spacing=S),
                hbox(msg, fix, spacing=S), holder)
