"""The Settings app's widget kit and stylesheet, built on the drawers' kit (panel):
pages, groups and rows, and the controls that save to rice.toml."""
from gi.repository import Pango
from panel import (C, FONT_MONO, GLASS, RADIUS, SIZE, TYPE, XXS, XS, S, M, L, XL, GLib, Gtk, Live,
                   button, colored, glass, hbox, label, pill, sh, slider, slider_row, switch, vbox)

from core import save

WARN = "\U000F0026"   # the icon of a row that says something is missing
INFO = "\U000F02FD"   # a fact that asks nothing of you (DESIGN.md → Icons)
WIDE = 20 * TYPE["body"]   # px (20 em): every slider in Settings, so they line up from row to row


def css():
    """This app's stylesheet (on top of panel.base_css()), from the colours in C now.
    Every size is a design value (DESIGN.md)."""
    ty, z = TYPE, SIZE
    return f"""
.sidebar {{ background: {glass('sidebar', GLASS)}; border-right: 1px solid {C['border']}; padding: {L}px {S}px; }}
.sidebar .apptitle {{ color: {C['bright']}; font-size: {ty['large']}px; font-weight: 700; margin: {XXS}px {S}px {M}px {S}px; }}
button.nav {{ background: none; border: none; box-shadow: none; border-radius: {RADIUS}px;
             min-height: {z['control']}px; padding: 0 {S}px; color: {C['fg']}; }}
button.nav:hover {{ background: {C['hover']}; }}
button.nav.active {{ background: {C['accent']}; color: {C['crust']}; font-weight: 700; }}
button.nav .nicon {{ font-family: "Symbols Nerd Font"; font-size: {ty['large']}px; min-width: {z['icon']}px; color: {C['teal']}; }}
button.nav.active .nicon {{ color: {C['crust']}; }}
.status {{ color: {C['muted']}; font-size: {ty['small']}px; margin: 0 {S}px; }}
.status.bad {{ color: {C['red']}; }}
.page {{ padding: {XL}px; }}
.subnav {{ padding: {XL}px {XL}px 0 {XL}px; }}
.ptitle {{ color: {C['bright']}; font-size: {ty['title']}px; font-weight: 700; }}
.psub {{ color: {C['muted']}; font-size: {ty['small']}px; margin-bottom: {S}px; }}
.group {{ background: {glass('header', 0.5)}; border: 1px solid {C['border']}; border-radius: {RADIUS}px; }}
.row {{ padding: {S}px {M}px; min-height: {z['row']}px; }}
.row + .row {{ border-top: 1px solid {C['border']}; }}
.row .rtitle {{ color: {C['fg']}; }}
.row .rsub {{ color: {C['muted']}; font-size: {ty['small']}px; }}
.gcap {{ margin: {L}px 0 {XS}px {XXS}px; }}
.rval {{ color: {C['bright']}; font-weight: 700; min-width: 3.5em; }}
.found {{ font-size: {ty['small']}px; color: {C['green']}; }}
.found.bad {{ color: {C['red']}; }}
.found.yellow {{ color: {C['yellow']}; }}
.found.muted {{ color: {C['muted']}; }}
dropdown > button {{ background: {C['header']}; border: 1px solid {C['border']}; box-shadow: none;
                    border-radius: {RADIUS}px; color: {C['fg']}; min-height: {z['control']}px; padding: 0 {M}px; }}
dropdown > button:hover {{ border-color: {C['border_hi']}; }}
/* a dropdown's list is a surface (DESIGN.md → Shape, lines and glass; Hyprland blurs it), its rows
   list rows: keyboard selection as in States, hover stays hover */
popover contents {{ background: {glass('base')}; border: 1px solid {C['border_hi']}; border-radius: {RADIUS}px;
                   box-shadow: none; padding: {XS}px; color: {C['fg']}; }}
popover listview {{ background: none; margin: 0; }}
popover listview row {{ border-radius: {RADIUS}px; }}
popover listview row:selected {{ background: {C['selection']}; box-shadow: inset 2px 0 0 0 {C['accent']};
                                color: {C['bright']}; }}
popover listview row:hover {{ background: {C['hover']}; box-shadow: none; }}
.confirm {{ background: {glass('header', 0.5)}; border: 1px solid {C['yellow']}; border-radius: {RADIUS}px;
           padding: {S}px {M}px; margin-top: {S}px; }}
.confirm .ctext {{ color: {C['yellow']}; }}
.row .ricon {{ font-family: "Symbols Nerd Font"; font-size: {ty['large']}px; min-width: {z['icon']}px; color: {C['muted']}; }}
.row .ractive {{ color: {C['bright']}; font-weight: 700; }}
.row .rvalue {{ color: {C['bright']}; }}
.row .ok {{ color: {C['green']}; }}
.row .ctl {{ padding: 0; }}
.hero-row .rtitle {{ font-size: {ty['large']}px; font-weight: 700; color: {C['bright']}; }}
.search {{ margin: 0 0 {S}px 0; }}
.empty {{ color: {C['muted']}; padding: {S}px {M}px; }}
expander-widget.more {{ border-top: 1px solid {C['border']}; }}
expander-widget.more > box > title {{ padding: 0; }}   /* the row inside brings its own */
expander-widget.more > box > title > expander {{ -gtk-icon-source: none; -gtk-icon-size: 0; min-width: 0; min-height: 0;
                                              margin: 0; padding: 0; }}   /* the row has its own chevron */
expander-widget.more > box > title:hover {{ background: {C['hover']}; }}
expander-widget.more > box > box > .row {{ border-top: 1px solid {C['border']}; }}
.page .note {{ margin: {S}px {XXS}px 0 {XXS}px; }}
.linked button.pill {{ border-radius: 0; margin-left: -1px; }}
.linked button.pill:first-child {{ border-radius: {RADIUS}px 0 0 {RADIUS}px; margin-left: 0; }}
.linked button.pill:last-child {{ border-radius: 0 {RADIUS}px {RADIUS}px 0; }}
.page .hint {{ margin: {XS}px {XXS}px 0 {XXS}px; }}
.about-head {{ margin: {S}px 0 {XS}px 0; }}
.row .link {{ color: {C['teal']}; }}   /* a link: teal, as the Theme maker names it */
.swatch-hex {{ font-family: "{FONT_MONO}"; min-width: 6em; }}
.preview {{ border: 1px solid {C['border']}; border-radius: {RADIUS}px; }}
/* a colour button (Theme maker) is a control (DESIGN.md → Shape, lines and glass): 1px edge, the radius,
   control high, the swatch filling it (its corners the radius inside the 1px edge) */
colorbutton > button.color {{ background: {C['header']}; border: 1px solid {C['border']}; border-radius: {RADIUS}px;
                             box-shadow: none; padding: 0; min-width: {z['control']}px; min-height: {z['control']}px; }}
colorbutton > button.color:hover {{ border-color: {C['border_hi']}; }}
colorbutton > button.color > colorswatch, colorbutton > button.color > colorswatch > overlay {{
  border: none; box-shadow: none; border-radius: {max(RADIUS - 1, 0)}px; }}
button.pill.danger {{ background: {C['red_dark']}; border-color: {C['red_dark']}; color: {C['crust']}; font-weight: 700; }}
"""


# ── layout ──────────────────────────────────────────────

def page(title, sub, *children):
    return vbox(label(title, "ptitle"), label(sub, "psub", wrap=True), *children, spacing=XXS)


def group(title, *rows):
    g = vbox(*[r for r in rows if r is not None])
    g.add_css_class("group")
    return vbox(label(title.upper(), "caption", "gcap") if title else None, g)


def row(title, sub=None, *widgets, icon=None, icon_color=None, active=False, hero=False, cut=False):
    """One line of a group: [icon] title / sub ........ widgets (None ones skipped).
    hero: the big first row of a group (a card, a connection, the battery …).
    A subtitle fits on one line (DESIGN.md → Words). Ours are written to; cut: it's
    someone else's text (an app's description), kept to one line and cut with …"""
    t = label(title, "rtitle", ellipsize=Pango.EllipsizeMode.END)
    if active:
        t.add_css_class("ractive")
    s = (label(sub, "rsub", ellipsize=Pango.EllipsizeMode.END) if cut else label(sub, "rsub", wrap=True)) if sub else None
    text = vbox(t, s, hexpand=True, valign=Gtk.Align.CENTER)
    if isinstance(icon, Gtk.Widget):
        leading = icon
    elif icon:
        leading = colored(icon, icon_color, "ricon", xalign=0.5) if icon_color else label(icon, "ricon", xalign=0.5)
    else:
        leading = None
    widgets = [w for w in widgets if w is not None]
    for w in widgets:
        w.set_valign(Gtk.Align.CENTER)
    # s between the glyph and the text, as in the drawers' items; m before the controls
    r = hbox(hbox(leading, text, spacing=S) if leading else text, *widgets, spacing=M)
    r.add_css_class("row")
    if hero:
        r.add_css_class("hero-row")
    return r


def needs(title, pkg, before=""):
    """A row saying which package a feature needs (Settings installs nothing)."""
    return row(title, f"{before}Needs the {pkg} package.", icon=INFO, icon_color=C["teal"])   # a fact: nothing is wrong


def value(text, color=None, mono=False):
    """Right-hand read-only value of a row; mono for a number that keeps changing."""
    classes = ["rvalue", *(["mono"] if mono else [])]
    lab = colored(text, color, *classes, xalign=1) if color else label(text, *classes, xalign=1)
    lab.set_selectable(True)
    return lab


_undoable = []   # status lines offering Undo, the latest last (Ctrl+Z: undo())


def message(**kw):
    """The status line: how something went, hidden while it says nothing. Returns
    (line, say), where say(text, bad=False, undo=None, tone=None) changes it. It's
    green (done), red when bad, or the tone: "muted" for progress and instructions
    ("Looking up Lisbon…", "Press the new key"), "yellow" for a warning.

    With undo, a function that puts back what was just changed or deleted, it's the
    Undo piece (DESIGN.md → The kit): an Undo button follows the text, and Ctrl+Z
    does the same while the line is on screen. The next say() takes it away, so it
    stays until the next change. undo() returns the line to show after it, or None
    for nothing more (a row that came back says it itself); an OSError it raises
    is shown instead. A deleted row's line takes its place: see in_place()."""
    lab = label("", "found", wrap=True, **kw)
    line = hbox(lab, spacing=S, visible=False)
    st = {"undo": None}

    def run_undo():
        fn = st["undo"]
        if not fn:
            return False
        say("")   # taken away first, so it can't run twice
        try:
            text = fn()
        except OSError as e:
            say(f"Couldn't undo: {e}", bad=True)
        else:
            if text is not None:
                say(text)
        return True

    back = button("Undo", run_undo, "flat", "text-small", tooltip="Ctrl + Z")
    line.append(back)

    def say(text, bad=False, undo=None, tone=None):
        lab.set_label(text)
        for cls, on in (("bad", bad), ("yellow", tone == "yellow"), ("muted", tone == "muted")):
            (lab.add_css_class if on else lab.remove_css_class)(cls)
        line.set_visible(bool(text))
        st["undo"] = undo
        back.set_visible(bool(undo))
        _undoable[:] = [ln for ln in _undoable if ln is not line and ln.get_root()]   # pages rebuilt since drop out
        if undo:
            _undoable.append(line)

    line.undo = run_undo
    return line, say


def undo(within=None):
    """Ctrl+Z: the Undo of the latest status line on screen that offers one, inside
    `within` when given (the page being shown: while pages cross-fade, the one going
    away is still on screen). False when there's none (the key goes on as usual)."""
    for line in reversed(_undoable):
        if line.get_mapped() and (within is None or line.is_ancestor(within)):
            return line.undo()
    return False


def in_place(line):
    """A status line as a row of its group, for the place of a row that went away:
    a deleted entry turns into its Undo. The text fills the row, so Undo sits on the
    right, where the row's own buttons were. Shown only while the line says something."""
    line.get_first_child().set_hexpand(True)
    r = hbox(line)
    r.add_css_class("row")
    r.set_visible(line.get_visible())
    line.connect("notify::visible", lambda ln, _p: r.set_visible(ln.get_visible()))
    return r


def reuse(widget):
    """A widget out of the box it's in, to go into a view drawn again (a status line
    that outlives the redraws of a live view)."""
    if (parent := widget.get_parent()):
        parent.remove(widget)
    return widget


def empty(text):
    """The empty state of a list or group: muted, centred (DESIGN.md → The kit)."""
    return label(text, "empty", xalign=0.5, wrap=True, justify=Gtk.Justification.CENTER)


def errors(d):
    """The note under a live view when its last command failed (d["error"])."""
    return label(d["error"], "note", "bad", wrap=True) if d.get("error") else None


def clear(box):
    """Remove every child of a box (before drawing it again)."""
    while (c := box.get_first_child()):
        box.remove(c)


def disclosure(title, sub, rows):
    """A row that opens to show more rows under it, laid out like the rows around it."""
    chevron = label("\U000F0142", "ricon", xalign=0.5)
    head = row(title, sub, icon=chevron)
    more = Gtk.Expander(label_widget=head, child=vbox(*rows))
    more.add_css_class("more")
    more.connect("notify::expanded",
                 lambda e, _p: chevron.set_label("\U000F0140" if e.get_expanded() else "\U000F0142"))
    return more


# ── controls ────────────────────────────────────────────

def main_action(text, cb, **kw):
    """The one main action of a view (DESIGN.md → The kit → Main action): a pill in
    accent. A pill with on=True is the chosen state, for choices only."""
    return button(text, cb, "pill", "primary", **kw)


def confirm_button(text, action):
    """A pill that needs a second click within 3 s. action: an argv list to run, or a
    function to call."""
    st = {"armed": False, "timer": 0}

    def disarm():
        st.update(armed=False, timer=0)
        b.set_label(text)
        b.remove_css_class("danger")
        return False

    def click():
        if st["timer"]:
            GLib.source_remove(st["timer"])
        if not st["armed"]:
            st["armed"] = True
            b.set_label(f"{text}? Click again")
            b.add_css_class("danger")
            st["timer"] = GLib.timeout_add(3000, disarm)
            return
        disarm()
        if callable(action):
            action()
        else:
            sh(*action)
    b = pill(text, click)
    return b


def link_button(text, url):
    b = Gtk.LinkButton(uri=url, label=text)
    b.add_css_class("link")

    def open_link(_b):
        sh("xdg-open", url)
        return True    # handled: GTK doesn't open it too
    b.connect("activate-link", open_link)
    return b


def dropdown(options, current, on_pick, names=None, search=False, em=None):
    """names: what to show for each option (default: the options themselves). em: its
    width in em, since it holds text (DESIGN.md → Space and size); else its own."""
    options = list(options)
    dd = Gtk.DropDown(model=Gtk.StringList.new(list(names or options)))
    if search:
        dd.set_expression(Gtk.PropertyExpression.new(Gtk.StringObject, None, "string"))
        dd.set_enable_search(True)
    if em:
        dd.set_size_request(round(em * TYPE["body"]), -1)
    if current in options:
        dd.set_selected(options.index(current))
    dd.connect("notify::selected", lambda w, _p: on_pick(options[w.get_selected()]))
    return dd


def volume_slider(v, muted, set_cb, mute_cb, icon, muted_icon):
    """[mute] ====slider==== [50%] sized for a row."""
    r = slider_row(muted_icon if muted else icon, v, set_cb, classes=["dim"] if muted else [],
                   value_text="Muted" if muted else None, icon_cb=mute_cb,
                   icon_tooltip="Unmute" if muted else "Mute", icon_color=C["muted"] if muted else C["teal"])
    r.scale.set_hexpand(False)          # same slider width on every row
    r.scale.set_size_request(WIDE, -1)
    return r


def value_slider(value, lo, hi, step, scale, fmt, on_change):
    """Slider with a readout for a fractional value: it moves in whole steps of
    value × scale (opacity 0.85 → 85 at scale 100); fmt(value) is the readout."""
    readout = label(fmt(value), "rval", "mono", xalign=1)

    def changed(v):
        v = round(v / scale, 2)
        readout.set_label(fmt(v))
        on_change(v)
    s = slider(round(value * scale), changed, round(lo * scale), round(hi * scale), round(step * scale))
    s.set_hexpand(False)          # same slider width on every row, lined up at the right
    s.set_size_request(WIDE, -1)
    return hbox(s, readout, spacing=S)


# controls that save to rice.toml [section] key

def spin(section, key, value, lo, hi, step=1):
    s = Gtk.SpinButton.new_with_range(lo, hi, step)
    try:
        s.set_value(float(value))
    except (TypeError, ValueError):   # hand-edited rice.toml: "6" works, junk starts at the lowest
        s.set_value(lo)
    s.connect("value-changed", lambda w: save(section, key, int(w.get_value())))
    return s


def toggle(section, key, value):
    return switch(value, lambda on: save(section, key, on))


def choice(section, key, options, current):
    """Dropdown of (value, label) pairs."""
    vals = [v for v, _ in options]
    return dropdown(vals, current if current in vals else vals[0], lambda v: save(section, key, v),
                    names=[n for _, n in options])


def number_slider(section, key, value, lo, hi, step, scale, fmt):
    """value_slider that saves."""
    return value_slider(value, lo, hi, step, scale, fmt, lambda v: save(section, key, v))


def fraction(section, key, value, lo, hi):
    """Slider for 0..1 values with a percentage readout."""
    return number_slider(section, key, value, lo, hi, 0.05, 100, lambda v: f"{round(v * 100)}%")


# ── live views ──────────────────────────────────────────

def embedded(get, build, interval=2000):
    """A live view as part of a page: a drawer's (get/build from a *panel.py) or the
    page's own. Its callbacks reach it through panel.live while the page is shown."""
    return Live(get, build, interval, first_sync=False)   # no freeze while nmcli & co. answer


def fit_sliders(view):
    """A drawer's view inside Settings: its sliders 20 em and at the right, lined up with
    Settings' own slider rows (the drawer itself keeps its full-width ones)."""
    if isinstance(view, Gtk.Scale):
        view.set_size_request(WIDE, -1)
        view.set_halign(Gtk.Align.END)   # its place still takes the room; the slider keeps its 20 em
    child = view.get_first_child()
    while child:
        fit_sliders(child)
        child = child.get_next_sibling()
    return view


def framed(widget):
    """A drawer's view drawn as one row of a group. Its header names it, so no caption
    goes above it."""
    widget.add_css_class("group")
    widget.add_css_class("row")
    return fit_sliders(widget)


def live_page(title, sub, get, build, interval=2000, frame=False):
    """A page that is one live view: a build() of a page module, or (frame=True) a
    bar drawer's own view drawn as a row (Night light)."""
    def make(_win):
        if frame:   # each new view of the drawer gets Settings' sliders
            return page(title, sub, framed(embedded(get, lambda d: fit_sliders(build(d)), interval)))
        return page(title, sub, embedded(get, build, interval))
    return make
