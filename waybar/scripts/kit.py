"""The kit's stylesheet and the design values (DESIGN.md), without side effects:
the drawers (through panel.py) and Settings style themselves from here, so every
piece looks the same wherever it's used.

    from kit import C, TYPE, SPACE, SIZE, XXS, XS, S, M, L, XL, glass, base_css
"""
from theme import COLORS as C, FONT_UI, FONT_MONO, RADIUS, GLASS, GLASS_BLUR, OUTLINE
from theme import WEIGHT, TYPE, SPACE, SIZE, MOTION  # the design values

# The spacing steps by name (rice.toml [space], DESIGN.md): every padding, margin
# and gap in a drawer or in Settings is one of these.
XXS, XS, S, M, L, XL = (SPACE[k] for k in ("xxs", "xs", "s", "m", "l", "xl"))


def glass(role, alpha=GLASS):
    """A theme colour as see-through rgba() (rice.toml [glass]); Hyprland blurs behind it."""
    h = C[role].lstrip("#")
    return f"rgba({int(h[0:2], 16)}, {int(h[2:4], 16)}, {int(h[4:6], 16)}, {alpha})"


def base_css():
    """The stylesheet every drawer and Settings share, from the colours in C now.
    Every size is a design value (rice.toml [space] [size], font.size → TYPE; DESIGN.md)."""
    ty, z = TYPE, SIZE
    knob = z["control"] // 2                 # a slider's knob
    return f"""
window {{ background: transparent; }}
/* the see-through mark that makes a drawer's Outside layer show at all (panel.py) */
.outside-mark {{ min-width: 1px; min-height: 1px; }}
.panel {{
  background: {glass('base')};
  /* GTK4 asks Hyprland for blur itself (ext-background-effect): only the areas
     with a backdrop-filter get it, and Hyprland's layer rules can't add any. */
  backdrop-filter: blur({GLASS_BLUR}px);
  border: 1px solid {glass('border', OUTLINE)};
  border-radius: {RADIUS}px;
  padding: {L}px;
  font-family: "{FONT_UI}";
  font-size: {ty['body']}px;
  font-weight: {WEIGHT};
  color: {C['fg']};
}}
/* an app window's surface (Settings): give the window class "root" */
.root {{
  background: {glass('base')};
  backdrop-filter: blur({GLASS_BLUR}px);
  font-family: "{FONT_UI}"; font-size: {ty['body']}px; font-weight: {WEIGHT}; color: {C['fg']};
}}
/* every hover and state change fades over the one duration (DESIGN.md → Motion); GTK's own theme
   lets only the outline fade, so the properties are named */
button, switch, scale slider, .item, .row {{
  transition-property: background-color, color, border-color, box-shadow;
  transition-duration: {MOTION}s; transition-timing-function: ease;
}}
/* a tooltip is a surface (DESIGN.md → Shape, lines and glass) with the Inset, like the bar's */
tooltip {{
  background: {glass('base')}; backdrop-filter: blur({GLASS_BLUR}px);
  border: 1px solid {C['border_hi']}; border-radius: {RADIUS}px; box-shadow: none;
  padding: {S}px {M}px;
  font-family: "{FONT_UI}"; font-size: {ty['body']}px; font-weight: {WEIGHT}; color: {C['fg']};
}}
tooltip label {{ color: {C['fg']}; }}

/* ── Text: the five sizes, bold, the text colours (DESIGN.md → Type, Colour) ── */
.text-small   {{ font-size: {ty['small']}px; }}
.text-body    {{ font-size: {ty['body']}px; }}
.text-large   {{ font-size: {ty['large']}px; }}
.text-title   {{ font-size: {ty['title']}px; }}
.text-display {{ font-size: {ty['display']}px; }}
.bold     {{ font-weight: 700; }}
.bright   {{ color: {C['bright']}; }}
.subtle   {{ color: {C['subtle']}; }}
.muted    {{ color: {C['muted']}; }}
.disabled {{ color: {C['black_hi']}; }}
.teal     {{ color: {C['teal']}; }}
.accent   {{ color: {C['accent']}; }}
.mono     {{ font-family: "{FONT_MONO}"; }}
.icon     {{ font-family: "Symbols Nerd Font"; }}
/* the "chosen" state: the current pick among options */
.chosen   {{ background: {C['accent']}; color: {C['crust']}; font-weight: 700; border-radius: {RADIUS}px; }}

/* ── Pieces (DESIGN.md → The kit) ── */
.card {{
  background: {glass('header', 0.5)};
  border: 1px solid {C['border']};
  border-radius: {RADIUS}px;
  padding: {S}px {M}px;
}}
.caption {{ color: {C['teal']}; font-size: {ty['small']}px; font-weight: 700; letter-spacing: 2px; }}
button.flat {{
  background: none; border: none; box-shadow: none;
  color: {C['subtle']}; min-width: {z['control']}px; min-height: {z['control']}px; padding: 0 {S}px;
  border-radius: {RADIUS}px;
}}
button.flat:hover {{ background: {C['hover']}; color: {C['bright']}; }}
button.flat:disabled {{ color: {C['black_hi']}; }}
button.pill {{
  background: {C['header']}; border: 1px solid {C['border']}; box-shadow: none;
  color: {C['fg']}; min-height: {z['control']}px; padding: 0 {M}px; border-radius: {RADIUS}px;
}}
button.pill:hover {{ background: {C['hover']}; border-color: {C['border_hi']}; color: {C['bright']}; }}
button.pill.on {{ background: {C['accent']}; border-color: {C['accent']}; color: {C['crust']}; font-weight: 700; }}
button.pill.on:hover {{ background: {C['accent_hi']}; border-color: {C['accent_hi']}; color: {C['crust']}; }}
/* a text field (DESIGN.md → The kit): field fill, 1px edge, accent edge on focus */
entry, spinbutton {{ background: {C['field']}; border: 1px solid {C['border']}; border-radius: {RADIUS}px;
                    color: {C['fg']}; box-shadow: none; min-height: {z['control']}px; }}
entry {{ padding: 0 {M}px; }}
entry:focus-within, spinbutton:focus-within {{ border-color: {C['accent']}; }}
spinbutton button {{ background: none; border: none; box-shadow: none; color: {C['subtle']}; }}
spinbutton button:hover {{ color: {C['bright']}; background: {C['hover']}; }}
/* a big glyph button (a player's controls); .primary: the view's main action */
button.flat.big {{ font-size: {ty['title']}px; min-width: {z['row']}px; min-height: {z['row']}px; }}
button.primary {{ background: {C['accent']}; color: {C['crust']}; }}
button.primary:hover {{ background: {C['accent_hi']}; color: {C['crust']}; }}
button.pill.primary {{ border-color: {C['accent']}; }}
button.pill.primary:hover {{ border-color: {C['accent_hi']}; }}
/* a picture's frame (cover art); empty, it shows a muted glyph */
.picture {{ border-radius: {RADIUS}px; background: {C['header']}; color: {C['muted']}; font-size: {ty['display']}px; }}

.head       {{ margin-bottom: {S}px; }}
.head .hicon {{ color: {C['teal']}; font-size: {ty['large']}px; }}
.hero-big   {{ font-size: {ty['display']}px; font-weight: 700; color: {C['bright']}; }}
.hero-sub   {{ color: {C['subtle']}; }}
.section    {{ margin: {L}px 0 {XS}px {XXS}px; }}
.kv         {{ padding: {XXS}px 0; }}
.kv .k      {{ color: {C['muted']}; }}
.kv .v      {{ color: {C['bright']}; }}   /* a value (a status colour, when it has one, is its own) */
.list       {{ background: {glass('header', 0.5)}; border: 1px solid {C['border']}; border-radius: {RADIUS}px; padding: {XS}px; }}
.item       {{ padding: {XS}px {S}px; border-radius: {RADIUS}px; min-height: {z['row']}px; }}
button.item {{ background: none; border: none; box-shadow: none; color: {C['fg']}; }}
button.item:hover, row.item:hover {{ background: {C['hover']}; }}
/* rows of a GtkListBox: keyboard selection (DESIGN.md → States) */
row.item:selected, row.item:focus {{ background: {C['selection']}; box-shadow: inset 2px 0 0 0 {C['accent']}; outline: none; }}
row.item:selected .title {{ color: {C['bright']}; }}
.item .iicon {{ font-size: {ty['large']}px; min-width: {z['icon']}px; color: {C['muted']}; }}
.item.active .iicon {{ color: {C['teal']}; }}
.item .title {{ color: {C['fg']}; }}
.item.active .title {{ color: {C['bright']}; font-weight: 700; }}
.item .sub  {{ color: {C['muted']}; font-size: {ty['small']}px; }}
.item .right {{ color: {C['muted']}; font-size: {ty['small']}px; }}
.ctl        {{ padding: {XS}px 0; }}
.ctl .cicon {{ font-size: {ty['large']}px; min-width: {z['control']}px; }}
.ctl .cval  {{ color: {C['bright']}; font-weight: 700; min-width: 3.5em; }}
.footer     {{ margin-top: {M}px; }}
.footer button {{ font-size: {ty['small']}px; }}
.note       {{ color: {C['yellow']}; font-size: {ty['small']}px; margin-top: {S}px; }}   /* attention */
.note.bad   {{ color: {C['red']}; }}   /* something failed, like Settings' red status line */
.empty      {{ color: {C['muted']}; padding: {S}px; }}
.hint       {{ color: {C['muted']}; font-size: {ty['small']}px; margin-top: {XS}px; }}

scale       {{ padding: {S}px {XS}px; }}
scale trough {{ background: {C['border']}; border-radius: {RADIUS}px; min-height: {z['track']}px; border: none; }}
scale highlight {{ background: {C['accent']}; border-radius: {RADIUS}px; }}
scale.warm highlight {{ background: {C['yellow']}; }}
scale.dim highlight  {{ background: {C['black_hi']}; }}
scale slider {{
  background: {C['bright']}; border: none; box-shadow: none;
  min-width: {knob}px; min-height: {knob}px; margin: -{(knob - z['track']) // 2}px; border-radius: {RADIUS}px;
}}
switch {{ background: {C['border']}; border: none; border-radius: {RADIUS}px; box-shadow: none; }}
switch:checked {{ background: {C['accent']}; }}
switch slider {{ background: {C['bright']}; border-radius: {RADIUS}px; min-width: {z['control'] - 2 * XS}px;
                min-height: {z['control'] - 2 * XS}px; box-shadow: none; }}
scrolledwindow, viewport {{ background: none; }}
progressbar {{ margin: {S}px 0 {XS}px 0; }}
progressbar trough {{ background: {C['border']}; border-radius: {RADIUS}px; min-height: {z['track']}px; border: none; }}
progressbar progress {{ background: {C['teal']}; border-radius: {RADIUS}px; min-height: {z['track']}px;
                       min-width: {z['track']}px; border: none; }}   /* a meter: teal (information) or a status colour */
progressbar.green progress {{ background: {C['green']}; }}
progressbar.yellow progress {{ background: {C['yellow']}; }}
progressbar.red progress {{ background: {C['red']}; }}
progressbar.teal progress {{ background: {C['teal']}; }}
"""
