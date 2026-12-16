"""Shortcuts: a page each for the desktop (Hyprland), kitty, tmux and Neovim, with
every shortcut of tools/shortcuts.py at its keys from rice.toml [shortcuts.APP]. A
click on a shortcut's keys and the new ones are saved there; `rice apply` draws them
into the app, which follows at once."""
from gi.repository import Gdk
from panel import S, GLib, Gtk, button, hbox, vbox

import shortcuts as sc
from core import lead, save_keys, submap
from ui import clear, group, message, page, pill, row

DONE = "\U000F012C"
RESTORE = "\U000F099B"   # restore: back to the default
MOD_MASKS = (("Super", Gdk.ModifierType.SUPER_MASK), ("Ctrl", Gdk.ModifierType.CONTROL_MASK),
             ("Alt", Gdk.ModifierType.ALT_MASK), ("Shift", Gdk.ModifierType.SHIFT_MASK))
MODIFIER_KEYS = {"Super_L", "Super_R", "Shift_L", "Shift_R", "Control_L", "Control_R", "Alt_L", "Alt_R",
                 "Meta_L", "Meta_R", "ISO_Level3_Shift", "Hyper_L", "Hyper_R", "Caps_Lock", "Num_Lock"}
# GDK's key names → the ones rice.toml uses (tools/shortcuts.py)
GDK_NAMES = {"Return": "Enter", "KP_Enter": "Enter", "space": "Space", "Escape": "Esc", "BackSpace": "Backspace",
             "Prior": "PageUp", "Page_Up": "PageUp", "Next": "PageDown", "Page_Down": "PageDown",
             "ISO_Left_Tab": "Tab", "plus": "Plus"} | {v: k for k, v in sc.SYMBOLS.items() if k != "+"}
SEQUENCE_WAIT = 1200   # ms: keys in a row (kitty, Neovim) are saved this long after the last one
SHOWN_ON = {"screen_reader": "a11y", "app_drawer": "launcher"}   # pages whose words name a desktop shortcut's keys
SUBTITLES = {
    "desktop": "Click a shortcut, then press its new keys.",
    "kitty": "Click a shortcut, then press its new keys. Keys in a row save a second after the last.",
    "tmux": "The keys you press after the prefix. Click a shortcut, then press its new key.",
    "nvim": "hyppuccin's commands have no key until you give one: click one, then press its keys.",
}


def key_step(app, win, kv, code, state):
    """A key press → (modifiers, key) as rice.toml names them. On the desktop and in
    kitty the key is the one on the keyboard (Shift + 1, not !); in tmux and Neovim
    it's what it types (Shift + 5 is %)."""
    mods = tuple(m for m, mask in MOD_MASKS if state & mask)
    char = chr(Gdk.keyval_to_unicode(kv)) if Gdk.keyval_to_unicode(kv) else ""
    if app in ("tmux", "nvim") and char.isprintable() and char != " ":
        return tuple(m for m in mods if m != "Shift"), char
    ok, base, *_ = win.get_display().translate_key(code, 0, 0)
    name = Gdk.keyval_name(base if ok and app in ("desktop", "kitty") else kv) or ""
    name = GDK_NAMES.get(name, name)
    return mods, name.upper() if len(name) == 1 else name


def shortcuts_page(win, app):
    entries = [s for s in sc.CATALOGUE[app]]
    default = {s.name: sc.as_list(s.keys) for s in entries}
    st = {"vals": sc.values(lead(), app), "capturing": None, "steps": [], "timer": 0, "wait": 0, "rows": {}}
    msg, say = message(xalign=0)
    search = Gtk.SearchEntry(placeholder_text="Search shortcuts…", hexpand=True)
    search.add_css_class("search")

    def shown(keys):
        return sc.shown(app, keys)

    def title(s):
        return s.desc.partition("|")[2]

    def is_changed(s):
        return not sc.same_keys(app, st["vals"][s.name], default[s.name])

    def commit(names):
        """Write these shortcuts' keys into rice.toml (in place: comments stay) and
        apply. False, with the reason on the line, when it couldn't be saved."""
        if (err := save_keys(f"shortcuts.{app}", {n: sc.as_value(st["vals"][n]) for n in names})):
            say(err, bad=True)
            return False
        for n in names:
            if app == "desktop" and n in SHOWN_ON:
                win.forget(SHOWN_ON[n])   # drawn again, with the new keys, the next time it's shown
        refresh()
        return True

    def put(s, i, keys):
        """Key i of shortcut s → keys ("" takes it off; i past the end adds one)."""
        now = list(st["vals"][s.name])
        if not keys:
            del now[i:i + 1]
        elif i < len(now):
            now[i] = keys
        else:
            now.append(keys)
        st["vals"][s.name] = now

    def assign(s, i, keys):
        put(s, i, keys)
        return commit([s.name])

    def put_back(before, names, text):
        """The Undo of a reset or a taken key: these shortcuts as they were before it."""
        def undo():
            st["vals"].update({n: list(before[n]) for n in names})
            return text if commit(names) else None
        return undo

    def back_to_default(s):
        before, was = {s.name: list(st["vals"][s.name])}, st["vals"][s.name]
        st["vals"][s.name] = list(default[s.name])
        if commit([s.name]):
            say(f"{DONE}  {title(s)} is back to {', '.join(map(shown, default[s.name])) or 'off'}.",
                undo=put_back(before, [s.name], f"{DONE}  {title(s)} is {', '.join(map(shown, was)) or 'off'} again."))

    def where(s):
        """Where a shortcut's keys work: tmux's key table."""
        return sc.tmux_table(sc.tmux_split(s.do)[0]) if app == "tmux" else ""

    def owner(keys, skip, skip_i):
        """(shortcut, index) that already has these keys, or None."""
        for o in entries:
            if o.name == "prefix" or where(o) != where(skip):
                continue
            for i, k in enumerate(st["vals"][o.name]):
                if (o is not skip or i != skip_i) and sc.same(app, k, keys):
                    return o, i
        return None

    def take(s, i, keys, other):
        """Keys another shortcut has, for s: taken at once (the other one loses them),
        and Undo gives both their keys back."""
        o, oi = other
        names = list(dict.fromkeys([s.name, o.name]))
        before = {n: list(st["vals"][n]) for n in names}
        del st["vals"][o.name][oi]
        if o is s and oi < i:
            i -= 1
        put(s, i, keys)
        if not commit(names):
            return
        lost = "" if o is s else f", taken from “{title(o)}”" + (", which is off now" if not st["vals"][o.name] else "")
        say(f"{DONE}  {title(s)}: {shown(keys)}{lost}.",
            undo=put_back(before, names, f"{DONE}  “{title(o)}” has {shown(keys)} again."))

    def stop_timers():
        for t in ("timer", "wait"):
            if st[t]:
                GLib.source_remove(st[t])
                st[t] = 0

    def stop_capture():
        stop_timers()
        if st["capturing"]:
            st["capturing"], st["steps"] = None, []
            submap("reset")
            refresh()

    def is_mouse(s):
        return any(k.split(" + ")[-1] in sc.MOUSE for k in default[s.name] + st["vals"][s.name])

    def sequence(s):
        return app in ("kitty", "nvim")

    def start_capture(s, i):
        stop_capture()
        st["capturing"], st["steps"] = (s, i), []
        win.key_hook = on_key
        submap("rice-capture")
        if is_mouse(s):
            say("Hold the modifier keys and click (or scroll) on this page. Esc cancels.", tone="muted")
        elif app == "nvim":
            say("Press the new keys, one after another if you like (\\ then n). A key Neovim uses does this "
                "instead. Esc cancels, Backspace turns it off.", tone="muted")
        elif sequence(s):
            say("Press the new keys, one after another if you like. Esc cancels, Backspace turns it off.",
                tone="muted")
        else:
            say("Press the new key. Esc cancels, Backspace turns it off.", tone="muted")
        refresh()

        def timeout():
            st["timer"] = 0
            if st["capturing"] and st["capturing"][0] is s:
                stop_capture()
                say("Stopped waiting for keys. Click the shortcut to try again.", tone="muted")
            return False
        st["timer"] = GLib.timeout_add_seconds(15, timeout)

    def finish(keys):
        """The captured keys, saved; keys another shortcut has are taken from it (take)."""
        s, i = st["capturing"]
        stop_capture()
        keys = sc.written(sc.steps_of(app, keys)) if keys else ""
        other = owner(keys, s, i) if s.name != "prefix" and keys else None
        if other:
            take(s, i, keys, other)
            return
        if assign(s, i, keys):
            say(f"{DONE}  {title(s)}: {shown(keys) if keys else 'off'}")

    def on_key(kv, code, state):
        """Every key press reaches this first (Window.key_hook); True: it was for the capture."""
        if not st["capturing"]:
            return False
        s, i = st["capturing"]
        name = Gdk.keyval_name(kv) or ""
        if name in MODIFIER_KEYS:
            return True
        plain = not state & (Gdk.ModifierType.SUPER_MASK | Gdk.ModifierType.CONTROL_MASK
                             | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SHIFT_MASK)
        if plain and name == "Escape":
            stop_capture()
            say("")
            return True
        if plain and name == "BackSpace":
            if st["steps"]:
                st["steps"].pop()
                refresh()
            else:
                finish("")
            return True
        if is_mouse(s):
            return True   # a drag or scroll shortcut takes the mouse (on_click, on_scroll)
        if sequence(s) and plain and name in ("Return", "KP_Enter") and st["steps"]:
            finish(sc.written(st["steps"]))
            return True
        st["steps"].append(key_step(app, win, kv, code, state))
        if not sequence(s):
            finish(sc.written(st["steps"]))
            return True
        refresh()
        if st["wait"]:
            GLib.source_remove(st["wait"])

        def done():
            st["wait"] = 0
            if st["capturing"] and st["steps"]:
                finish(sc.written(st["steps"]))
            return False
        st["wait"] = GLib.timeout_add(SEQUENCE_WAIT, done)
        return True

    def mouse_mods(state):
        return tuple(m for m, mask in MOD_MASKS if state & mask)

    def on_click(gesture, _n, _x, _y):
        if not st["capturing"] or not is_mouse(st["capturing"][0]):
            return
        mods = mouse_mods(gesture.get_current_event_state())
        button_name = {1: "LeftButton", 2: "MiddleButton", 3: "RightButton"}.get(gesture.get_current_button())
        if mods and button_name:
            gesture.set_state(Gtk.EventSequenceState.CLAIMED)
            st["steps"] = [(mods, button_name)]
            finish(sc.written(st["steps"]))

    def on_scroll(ctl, _dx, dy):
        if not st["capturing"] or not is_mouse(st["capturing"][0]) or st["capturing"][0].do == "drag" or not dy:
            return False
        mods = mouse_mods(ctl.get_current_event_state())
        if not mods:
            return False
        st["steps"] = [(mods, "ScrollDown" if dy > 0 else "ScrollUp")]
        finish(sc.written(st["steps"]))
        return True

    def key_pill(s, i, keys):
        if st["capturing"] == (s, i):
            so_far = sc.written(st["steps"]) if st["steps"] else ""
            return pill(f"{shown(so_far)} …" if so_far else "Press keys…", stop_capture, on=True)
        return pill(shown(keys), lambda: start_capture(s, i))

    def shortcut_row(s):
        keys = st["vals"][s.name]
        changed = is_changed(s)
        widgets = []
        if changed:
            was = ", ".join(map(shown, default[s.name])) or "off"
            widgets.append(button(RESTORE, lambda s=s: back_to_default(s), tooltip=f"Back to {was}"))
        widgets += [key_pill(s, i, k) for i, k in enumerate(keys or [""])]
        sub = f"Was {', '.join(map(shown, default[s.name])) or 'off'}" if changed else None
        if app == "nvim":
            sub = f":{s.do}"   # the command, as the cheatsheet names it (none has a key of its own)
        r = row(title(s), sub, *widgets)
        r.search_text = (f"{s.desc} {s.name} {':' + s.do if app == 'nvim' else ''} "
                         f"{' '.join(shown(k) for k in keys)} {' '.join(keys)}").lower()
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
        st["rows"] = {}
        for cat, group_entries in sc.grouped(entries):
            rows = [shortcut_row(s) for s in group_entries]
            g = group(cat, *rows)
            st["rows"][g] = rows
            holder.append(g)
        filter_rows()

    def reset_all():
        names = [s.name for s in entries if is_changed(s)]
        before = {n: list(st["vals"][n]) for n in names}
        for n in names:
            st["vals"][n] = list(default[n])
        if not names:
            say(f"{DONE}  Every shortcut is at its default already.")
        elif commit(names):
            say(f"{DONE}  Every shortcut is back to its default.",
                undo=put_back(before, names, f"{DONE}  Your shortcuts are back."))

    search.connect("search-changed", filter_rows)
    refresh()
    reset = pill("Reset all", reset_all)
    reset.set_valign(Gtk.Align.START)   # control high, level with the search field (its margin stays below)
    content = page(sc.TITLES[app], SUBTITLES[app], hbox(search, reset, spacing=S), msg, holder)
    click = Gtk.GestureClick(button=0, propagation_phase=Gtk.PropagationPhase.CAPTURE)
    click.connect("pressed", on_click)
    content.add_controller(click)
    scroll = Gtk.EventControllerScroll(flags=Gtk.EventControllerScrollFlags.VERTICAL,
                                       propagation_phase=Gtk.PropagationPhase.CAPTURE)
    scroll.connect("scroll", on_scroll)
    content.add_controller(scroll)
    return content


def desktop_page(win):
    return shortcuts_page(win, "desktop")


def kitty_page(win):
    return shortcuts_page(win, "kitty")


def tmux_page(win):
    return shortcuts_page(win, "tmux")


def nvim_page(win):
    return shortcuts_page(win, "nvim")
