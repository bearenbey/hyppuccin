"""The Settings window: the page list, the sidebar's tabs, the pills that switch
between a tab's pages, and what happens on the way out."""
import traceback
from collections import namedtuple

import panel
from gi.repository import Gdk
from panel import MOTION, TYPE, XXS, S, Gtk, Live, hbox, label, sh, vbox
from term import home   # tools/term.py: a path as people type it (~/…)

from core import LOG, applier, later, submap
from pages import (a11y, about, appearance, bar, displays, graphics, health_check, home_cleanup, input_devices,
                   launcher, network, power, printing, repos, security, shortcuts, sound, thememaker, user, weather)
from ui import clear, css, page, pill, undo


def _ctrl_z(keyval, state):
    """Ctrl+Z alone (not with Shift, Alt or Super)."""
    mods = state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK
                    | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK)
    return keyval in (Gdk.KEY_z, Gdk.KEY_Z) and mods == Gdk.ModifierType.CONTROL_MASK


Page = namedtuple("Page", "id title build")   # build(window) → the page's widget
Tab = namedtuple("Tab", "id icon title pages")

PAGES = [
    Page("appearance", "Appearance", appearance.appearance_page),
    Page("thememaker", "Theme maker", thememaker.theme_maker_page),
    Page("bar", "Bar", bar.bar_page),
    Page("launcher", "Launcher", launcher.launcher_page),
    Page("input", "Input devices", input_devices.input_page),
    Page("shortcuts", "Desktop", shortcuts.desktop_page),
    Page("kitty", "kitty", shortcuts.kitty_page),
    Page("tmux", "tmux", shortcuts.tmux_page),
    Page("nvim", "Neovim", shortcuts.nvim_page),
    Page("a11y", "Accessibility", a11y.a11y_page),
    Page("weather", "Weather", weather.weather_page),
    Page("displays", "Displays", displays.displays_page),
    Page("graphics", "Graphics", graphics.graphics_page),
    Page("power", "Power", power.power_page),
    Page("security", "Security", security.security_page),
    Page("repos", "Repositories", repos.repos_page),
    Page("cleanup", "Home cleanup", home_cleanup.home_cleanup_page),
    Page("health", "Health check", health_check.health_check_page),
    *([Page("printing", "Printing", printing.printing_page)] if printing.PRINT_INSTALLED else []),
    Page("nightlight", "Night light", displays.nightlight_page),
    Page("sound", "Sound", sound.sound_page),
    Page("wifi", "Wi-Fi & VPN", network.wifi_page),
    Page("bluetooth", "Bluetooth", network.bluetooth_page),
    Page("user", "User", user.user_page),
    Page("about", "About", about.about_page),
]
PAGE = {p.id: p for p in PAGES}

# The sidebar: one tab per area. A tab with more than one page switches between them
# with the pills above the page, and remembers the one it showed last. Pages keep their
# ids, so `rice-settings graphics` still opens Graphics (in Displays); a tab's id opens
# its first page. Pages that aren't installed (Printing) are left out.
TABS = [Tab(tid, icon, title, [p for p in pages if p in PAGE]) for tid, icon, title, pages in (
    ("appearance", "\U000F03D8", "Appearance", ["appearance", "thememaker"]),
    ("desktop", "\U000F1513", "Desktop", ["bar", "launcher", "weather"]),
    ("input", "\U000F030C", "Input devices", ["input"]),
    ("shortcuts", "\U000F0633", "Shortcuts", ["shortcuts", "kitty", "tmux", "nvim"]),
    ("a11y", "\U000F05A4", "Accessibility", ["a11y"]),
    ("displays", "\U000F0379", "Displays", ["displays", "graphics", "nightlight"]),
    ("sound", "\U000F057E", "Sound", ["sound"]),
    ("network", "\U000F05A9", "Network", ["wifi", "bluetooth"]),
    ("power", "\U000F0425", "Power", ["power"]),
    ("system", "\U000F08BB", "System", ["security", "repos", "cleanup", "health", "printing"]),
    ("user", "\U000F0009", "User", ["user"]),
    ("about", "\U000F02FD", "About", ["about"]),
) if any(p in PAGE for p in pages)]
TAB = {t.id: t for t in TABS}
TAB_OF = {p: t for t in TABS for p in t.pages}
PILL_NAMES = {"appearance": "Look", "displays": "Screens"}   # where the page's own name repeats the tab's


def cleanup():
    """Before the window goes away (close, Esc, a signal): never leave Hyprland in
    the key-capture submap (it has no normal binds), undo an unconfirmed display
    change, and apply a change that's still waiting."""
    if sh("hyprctl", "submap", wait=True).strip() == "rice-capture":
        submap("reset")
    displays.revert()
    applier.flush()


def find_live(w):
    """The first Live view in a widget tree, or None."""
    if isinstance(w, Live):
        return w
    c = w.get_first_child()
    while c:
        if (f := find_live(c)):
            return f
        c = c.get_next_sibling()
    return None


class Window(Gtk.ApplicationWindow):
    def __init__(self, app, style):
        super().__init__(application=app, title="Settings", default_width=1000, default_height=700)   # own size: the window's first
        self.style = style   # the app's CssProvider: restyle() swaps its stylesheet
        self.set_decorated(False)   # Hyprland draws the border; no CSD title bar
        status = label("", "status", wrap=True)
        applier.status = status

        side = vbox(label("Settings", "apptitle"), spacing=XXS)
        side.add_css_class("sidebar")
        side.set_size_request(16 * TYPE["body"], -1)   # 16 em
        self.navs, self.last = {}, {}   # last: the page each tab showed last
        for tab in TABS:
            b = Gtk.Button(child=hbox(label(tab.icon, "nicon", xalign=0.5), label(tab.title), spacing=S))
            b.add_css_class("nav")
            b.connect("clicked", lambda _w, t=tab.id: self.show_tab(t))
            self.navs[tab.id] = b
            side.append(b)
        side.append(Gtk.Box(vexpand=True))
        side.append(status)

        # pages fade over the one duration (DESIGN.md → Motion; 0 with reduce_motion)
        self.stack = Gtk.Stack(transition_type=Gtk.StackTransitionType.CROSSFADE,
                               transition_duration=round(MOTION * 1000), hexpand=True, vexpand=True)
        self.built, self.lives = {}, {}
        self.subnav = hbox(spacing=0)   # the pills of a tab with more than one page
        self.subnav.add_css_class("subnav")
        root = hbox(side, vbox(self.subnav, self.stack, hexpand=True), spacing=0)
        root.add_css_class("root")
        self.set_child(root)

        # key_hook(keyval, keycode, state) sees every key first (a Shortcuts page
        # recording a shortcut, Esc included); Esc otherwise closes the window and
        # Ctrl+Z runs the Undo on screen, after the focused widget had its turn (a
        # search entry clears itself, a text field undoes its own typing)
        self.key_hook = None
        first = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        first.connect("key-pressed", self._first_key)
        self.add_controller(first)
        last = Gtk.EventControllerKey()
        last.connect("key-pressed", self._on_key)
        self.add_controller(last)

    def _first_key(self, _c, keyval, code, state):
        if self.key_hook and self.key_hook(keyval, code, state):
            return True
        field = self.get_focus()
        if _ctrl_z(keyval, state) and isinstance(field, Gtk.Text):
            # a text field takes every Ctrl+Z, even with none of its typing left to
            # undo: when its text is the same after its turn, the Undo on screen runs
            was = field.get_text()
            later(lambda: field.get_text() == was and self._undo())
        return False

    def _on_key(self, _c, keyval, _code, state):
        if keyval == Gdk.KEY_Escape:
            self.close()   # cleanup() runs as the app shuts down
            return True
        if _ctrl_z(keyval, state):
            return self._undo()
        return False

    def _undo(self):
        """The Undo on the page being shown (ui.undo)."""
        return undo(self.stack.get_visible_child())

    def show_tab(self, tid):
        tab = TAB[tid]
        self.show_page(self.last.get(tid, tab.pages[0]))

    def show_page(self, pid):
        """A page by its id; a tab's id opens that tab's first page (anything else: the first page)."""
        if pid not in PAGE and pid in TAB:
            pid = TAB[pid].pages[0]
        entry = PAGE.get(pid, PAGES[0])
        pid = entry.id
        if pid not in self.built:
            self._build(entry)
        panel._LiveRef.obj = self.lives.get(pid)   # drawer callbacks use panel.live
        if pid in self.lives:
            self.lives[pid].refresh(force=True)
        self.stack.set_visible_child_name(pid)
        tab = TAB_OF[pid]
        self.last[tab.id] = pid
        for t, b in self.navs.items():
            (b.add_css_class if t == tab.id else b.remove_css_class)("active")
        self._subnav(tab.pages, pid)

    def _build(self, entry):
        try:
            content = entry.build(self)
        except Exception:   # a page that can't be built shows why, instead of breaking the window
            traceback.print_exc()
            why = traceback.format_exc().strip().splitlines()[-1]
            content = page(entry.title, f"Couldn't build this page. The details are in {home(LOG)}, or in the "
                           "terminal it was started from.",
                           label(f"{why}. Often a value in rice.toml isn't what it should be: check this "
                                 "page's settings there.", "note", "bad", wrap=True))
        col = vbox(content, hexpand=True)   # every page as wide as the window allows
        col.add_css_class("page")
        sw = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, child=col)
        self.stack.add_named(sw, entry.id)
        self.built[entry.id] = sw
        if (lv := find_live(content)):
            self.lives[entry.id] = lv

    def _subnav(self, pages, pid):
        clear(self.subnav)
        self.subnav.set_visible(len(pages) > 1)
        if len(pages) > 1:
            pills = hbox(*[pill(PILL_NAMES.get(p, PAGE[p].title), lambda p=p: self.show_page(p), on=p == pid)
                           for p in pages], spacing=0)
            pills.add_css_class("linked")
            pills.set_hexpand(True)
            pills.set_halign(Gtk.Align.CENTER)
            self.subnav.append(pills)

    def forget(self, pid):
        """Rebuild a page the next time it is shown (e.g. the theme list changed)."""
        sw = self.built.pop(pid, None)
        if sw:
            self.lives.pop(pid, None)
            self.stack.remove(sw)

    def reload(self, pid):
        self.forget(pid)
        self.show_page(pid)

    def restyle(self, pid):
        """After a theme switch: the new colours in this same window (closing and
        starting it again lost it now and then). The generated theme module is read
        again, the stylesheet swapped, and every page rebuilt, since pages colour some
        things in code."""
        panel.reload_theme()
        self.style.load_from_string(panel.base_css() + css())
        for p in list(self.built):
            self.forget(p)
        self.show_page(pid)
