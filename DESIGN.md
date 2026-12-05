# hyppuccin design

Everything hyppuccin draws itself follows this page: the bar and its drawers,
Settings, the rofi menus, notifications, the volume pop-up, the lock screen and
the website (hyppuccin.org), and so do the programs behind them. First comes
what hyppuccin won't do, which overrules the rest, and who changes hyppuccin.
After that: the principles, the rules for its programs, the values, and the kit
of pieces built from them.

**The rule:** build new things from what's on this page. If a piece is missing,
add it here and to the kit first, then use it. If a rule gets in the way, only
the owner changes it, for a reason that holds for everyone who uses hyppuccin
(won't-do #2), and everything that follows it changes with it. An exception
exists only in [Exceptions](#exceptions), with its reason.

```mermaid
flowchart TD
    idea["Something new, or a change"] --> wontDo{"Does it break the<br>won't-do list?"}
    wontDo -- yes --> notIn["It doesn't go in"]
    wontDo -- no --> onPage{"Can it be built from<br>what's on this page?"}
    onPage -- yes --> build["Build it from the kit's pieces<br>and the named values"]
    onPage -- "a piece is missing" --> piece["Add it here and to the kit first.<br>A new look needs the owner's yes"]
    piece --> build
    onPage -- "a rule gets in the way" --> owner{"The owner decides"}
    owner -- "changes it for everyone<br>(won't-do #2)" --> changed["The rule changes, and so<br>does all that follows it"]
    owner -- "makes an exception" --> exception["Listed in Exceptions,<br>with its reason"]
    owner -- "keeps it" --> fits["A version that<br>fits the rule"]
    changed --> build
    exception --> build
    fits --> build
    build --> check["Check it: rice check, the tests, and pictures<br>in a dark and a light theme, at two text sizes"]
```

> Agreed on 2026-12-01. The values live in `rice.toml` and the pieces in the
> kit. `rice check` catches most colours and sizes typed in by hand; the rest
> takes a read against this page.


## What hyppuccin won't do

The homepage has this list word for word. Change one, change the other.
Anything new is checked against it first, on the desktop or on the website. If
it breaks one of the ten, it doesn't go in.

1. **hyppuccin will NOT support plugins for the desktop.** Features go into the
   desktop itself, built from the kit, and nothing from outside hooks into it.
   Neovim's plugins are Neovim's own.
2. **hyppuccin will NOT implement something because it will make a single user
   happy.** A feature goes in when it's right for everyone who uses hyppuccin and
   fits this page. Who asked for it doesn't matter.
3. **hyppuccin will NOT accept sponsors, whatever they offer.** No sponsor names
   or logos anywhere. The repository has no `FUNDING.yml` and no Sponsor button.
4. **hyppuccin will NOT carry or run ads: none in it, none for it.** There are no
   ads or affiliate links in hyppuccin or on its website, and hyppuccin doesn't
   pay for ads anywhere.
5. **hyppuccin will NOT promote itself, or ask anyone else to, on any platform.**
   hyppuccin has no social accounts and doesn't post anywhere. It never asks for
   stars, reviews or links, and it isn't submitted to lists. It does describe
   itself clearly on hyppuccin.org and in this repository, and the site is
   registered with search engines, so people who look for it find it.
6. **hyppuccin will NOT argue about distros, its own included.** It never
   compares itself with another distro or calls itself better, faster or safer.
   Other distros come up only to thank them or to point people to them, as the
   donate panel does. When someone criticises hyppuccin, answer it or fix it.
7. **hyppuccin will NOT run a package repository of its own: Arch's are enough.**
   Every package comes from Arch's repositories, or from the AUR through paru.
   The few packages only the ISO needs are removed by the installer, apart from
   paru.
8. **hyppuccin will NOT update itself: nothing changes until you run it.**
   The bar checks for package updates every half hour and shows how many are waiting.
   Installing them is always up to you. `hyppuccin update --dry-run` shows what
   an update would change, and your old files are kept in
   `~/.local/state/rice/update-<date>/`.
9. **hyppuccin will NOT try to impress anyone.** Say what it does and stop
   there. Benchmarks, user counts and words like "blazing fast" stay out.
   Screenshots aren't retouched.
10. **hyppuccin will NOT compromise its honesty for anyone or any reason.**
    Everything hyppuccin says, in the desktop or on the website, has to be true
    today. When something changes, every page that mentions it gets fixed at the
    same time. Known problems get written down. This one is locked.

> Agreed on 2026-12-02.


## Who changes hyppuccin

**Only hyppuccin's author pushes to its repository or merges into it.** Pull
requests aren't taken from anyone, and nobody else gets write access. There are
no exceptions: not for a small fix, a good idea or a friend. This is as settled
as the list above.

Why:

- **Every change runs on every hyppuccin.** `hyppuccin update` brings what's in
  the repository to every install that runs it, and runs it there: the updater
  itself, `rice`, `install.sh`, the login screen. Code from someone else can hide
  what it does, however carefully it's read. Taking none leaves nowhere for it
  to hide.
- **One person answers for all of it.** When something breaks, or a promise on
  this page isn't kept, one person answers for it, and that person decided every
  change. A merge would make them answer for a decision someone else made.

**Want to push something? Push it to your own fork.** Fork the repository, point
your hyppuccin at the fork with `hyppuccin source ADDRESS`, push your changes
there, and `hyppuccin update` updates from it, your settings kept as always.
hyppuccin is MIT licensed, so a fork is yours to change and share. Bugs and
questions go in an issue. The steps are in the README (Forks and spins) and the
manual (Your own fork).

```mermaid
flowchart LR
    author["hyppuccin's author"] -- pushes --> repo[("hyppuccin's<br>repository")]
    repo -- "hyppuccin update,<br>when you run it" --> every["Every hyppuccin"]
    you["You"] -- "fork it and push" --> fork[("Your fork")]
    fork -- "hyppuccin source ADDRESS,<br>then hyppuccin update" --> yours["Your hyppuccin,<br>your settings kept"]
    you -- "bugs and questions" --> issue["An issue"]
    you -. "a pull request: not taken" .-x repo
```

> Decided on 2026-12-02.


## Principles

These three principles come from the
[GNOME Human Interface Guidelines' design principles](https://developer.gnome.org/hig/principles.html):
*make it simple*, *reduce user effort* and *be considerate*. Here they are in
hyppuccin's words, with what each one means here. Thank you, GNOME design team.

### Make it simple

- **One job per surface.**
  - The bar shows what's going on at a glance.
  - A drawer covers one subject and its everyday controls.
  - Settings holds what you change once in a while.
  - A rofi menu finds something and takes you there.

  A feature that needs a second subject gets its own drawer or Settings page.
- **Show a little, and more on request.** The bar shows icons and slides values out
  on hover. Items you rarely need wait behind ‹. Drawers open on click, and
  Settings opens advanced rows from a disclosure row. New features take the
  same path: the bar, then a drawer, then Settings.
- **Keep frequent things close and rare things further away.** The control you use every day
  sits at the top of a drawer. Rare actions go in its footer or to Settings.

```mermaid
flowchart TD
    job{"What is it for?"}
    job -- "what's going on,<br>at a glance" --> bar["The bar"]
    job -- "one subject and its<br>everyday controls" --> drawer["A drawer"]
    job -- "what you change<br>once in a while" --> settings["Settings"]
    job -- "finding something<br>and going there" --> menu["A rofi menu"]
    bar -. "a click opens more" .-> drawer
    drawer -. "rare actions" .-> settings
```

### Reduce effort

- **If it can happen automatically, it does.** Paired Bluetooth devices are trusted so they
  reconnect by themselves. Light or dark follows the theme. Neovim follows the
  theme live. The wallpaper is scaled to the screen. Detect what you can instead
  of asking.
- **Changes apply at once.** Switches, sliders, pills and dropdowns take effect
  when touched. There's no Apply button. Text fields save on Enter.
- **Stock keys only.** Every app keeps exactly the keys it has out of the box,
  doing the job they do there, so what people already know keeps working:
  Hyprland's are those of its example config (Super + C closes a window), Ctrl + B
  is tmux's prefix, \ is Neovim's leader, and a plugin's own keys count as stock
  too. hyppuccin adds three shortcuts of its own: the wallpaper picker (Super + W),
  the VPN check (Super + D) and the screen reader (Super + Alt + S), which someone
  who can't see the screen needs before anything else. Everything else it brings
  opens from the bar, its drawers and menus, the app drawer (the tools:
  screenshots, clipboard history, emoji…), Settings or a command, and is listed in
  Settings → Shortcuts with no key, for anyone who wants one (hyppuccin's Neovim
  commands too). Settings → Shortcuts lets people change any key of the desktop,
  kitty and tmux, and give Neovim's commands keys, theirs to choose. When
  a key's stock job would break a rule on this page, the key asks first: Super + M
  asks before logging out.
- **Inside its own windows, keys do what they do everywhere.** In the drawers,
  menus and Settings: Esc closes, the arrows move, Enter picks, Space plays or
  pauses, Home goes back to the start (today, in the calendar) and Ctrl + Z
  undoes. Nothing else gets a letter key of its own. An app's windows keep their
  stock keys, letter keys included: Neovim's pickers are Telescope's, where the
  first Esc leaves the search field and the second closes, and the notification
  centre keeps swaync's D, Shift + C and 1–9. Two more keys exist,
  each for one case: Super + Ctrl + Alt + Esc gets out of Settings' key capture,
  should Settings stop while it waits for a key, and the keyboard layout switch
  (Alt + Shift, set in Settings → Input devices) does nothing until a second layout
  is added.
- **Remember what people chose.** The app drawer can put the apps
  you use most first, each workspace keeps its layout, and each monitor keeps
  its mode wherever it's plugged in. Nothing asks twice.
- **Keep text short.** See [Words](#words).

### Be considerate

- **Prevent mistakes.** Offer only what works. A feature whose package is
  missing shows a "needs the X package" row instead of a control that fails.
  Settings never installs anything.
- **Offer Undo instead of a question.** Anything that can be undone happens at once
  and offers Undo: the status line says what happened, with Undo after it, and
  Ctrl + Z does the same. Confirmation is only for what can't be undone: log out,
  reboot, shut down, remove a printer. In Settings those use the confirm pill,
  which needs a second click within 3 s; the power menu asks again, with the action
  and Cancel.
- **Be quiet by default.** Show the result where the person is already
  looking: the status line under the control, or the icon in the bar. Send a
  notification only when they aren't looking: a job that finished in the
  background, a change from outside (a monitor plugged in), or a problem. Only a
  critical battery may blink. A screenshot keeps hyprshot's own "saved"
  notification, and one drawn on in satty keeps satty's (hyprshot stays silent
  then): nothing else on screen shows that it worked.

```mermaid
flowchart TD
    feature{"Is the feature's<br>package installed?"}
    feature -- no --> needs["A #quot;needs the X package#quot; row.<br>Settings never installs anything"]
    feature -- yes --> control["The control"]
    control --> canUndo{"Can the change<br>be undone?"}
    canUndo -- yes --> atOnce["It happens at once and offers Undo:<br>the status line says what happened,<br>and Ctrl + Z does the same"]
    canUndo -- no --> asks["It asks first: the confirm pill in Settings<br>(a second click within 3 s), or the power menu<br>asks again with the action and Cancel"]
    result["A result"] --> looking{"Is the person looking?"}
    looking -- yes --> there["Show it where they look: the status line<br>under the control, or the icon in the bar"]
    looking -- "no: a job finished in the background,<br>a change from outside, a problem" --> notify["A notification"]
```


## Programs

The surfaces are drawn by programs: the scripts in `hypr/scripts/`,
`waybar/scripts/`, `rofi/scripts/` and `tools/`, `rice`, `hyppuccin`, the
installers, Settings and the tests. Eight rules shape them, from the
[Unix philosophy](https://en.wikipedia.org/wiki/Unix_philosophy). The first four
are the design considerations Dennis Ritchie and Ken Thompson gave in their 1974
paper, *The UNIX Time-Sharing System*. The other four are Doug McIlroy's summary,
from his foreword to the Bell System Technical Journal's Unix issue (1978). Here
they are in hyppuccin's words, with what each one means here. Thank you, Dennis
Ritchie, Ken Thompson and Doug McIlroy.

### Easy to write, test and run

- **Nothing to build.** hyppuccin is bash, Python and config files, run as they
  are. A template is drawn by `rice apply`, which also reloads what's running, so
  a change is on screen seconds after it's saved.
- **Tests in seconds.** `./test` takes a few seconds and works on a scratch copy,
  with `rice.toml` as shipped, so it runs after every change without touching the
  desktop it runs on, and your own settings never fail it.
- **Everything runs on its own.** A Settings page opens by itself
  (`rice-settings power`), a bar script prints its state once (`audio.py text`),
  and the bar daemon runs only the watchers it's given (`bard.py audio net`).

### At once, while you use it

- **The desktop changes while you use it.** A setting shows the moment it's made,
  with no Apply button and no logging out ([Reduce effort](#reduce-effort)), and a
  new theme reaches every app in place. Where an app reads a change only when it
  starts, like Qt apps, the row says so.
- **Long jobs show where they are.** An install or an update shows its step and
  the latest line of the program it runs ([Terminal output](#the-kit)), never a
  silent wait.
- **Try before you keep.** A new display mode goes back after 15 seconds unless
  you keep it, and the theme maker shows its theme live.

### Small on purpose

- **Few values, used everywhere.** Six spacing steps, five text sizes, one
  radius, and a kit where each piece exists once. A limit that makes the whole
  fit together stays, even when one place would like an extra size.
- **Few dependencies.** Arch's packages, Python with GTK, and bash. A new package
  goes into `install.sh`'s list in a group that says what it's for, or with its
  reason next to it.

### Made on hyppuccin

- **hyppuccin is made on hyppuccin.** The desktop, the ISO and the website are
  written, built and checked on a hyppuccin desktop.
- **What it needs is in it.** `hyppuccin update`, when you run it, brings a new
  version into a running hyppuccin. `./test` and `rice check` run on any
  hyppuccin, as they do on GitHub for every push. A fork works the same way:
  `hyppuccin source` points a hyppuccin at it.

### One program, one job

- **A program does one job, and does it well.** `setwall.sh` sets the wallpaper,
  `vpncheck.sh` checks the VPN and `screenshot.sh` takes screenshots. A command
  with subcommands keeps to one subject: `rice` is the look and the shared
  settings, `hyppuccin` is the desktop's own code (its updates, `hyppuccin doctor`,
  the login screen). Settings is one app with a file per subject in
  `settings/pages/`.
- **A new job gets a new program.** It doesn't become an option of an old one
  that happens to be close by. Surfaces work the same way: a new subject gets its
  own drawer or page ([Make it simple](#make-it-simple)).

### Output another program can read

- **Expect another program to read it.** The result goes to stdout, a problem to
  stderr, and the exit status says how it went: `rice check` exits 1 when it finds
  something, `hyppuccin update --check` exits 10 when an update is waiting. In a
  pipe or a log, the output has no colours or icons
  ([Terminal output](#the-kit)).
- **Say only what's needed.** The result, once, as in
  [Be quiet by default](#be-considerate). The details wait for `--verbose` or the
  log.
- **Plain text in and out.** Settings live in `rice.toml`, state in plain text files
  in `~/.local/state/rice/` (`workspace-layouts` has one line per entry), and the
  bar's scripts hand Waybar JSON. Whatever a person might read or edit is text, and
  nothing depends on columns lining up.
- **Arguments first, questions only when they're missing.** A command runs
  without anyone at the keyboard when it's given what it needs: `rice theme NAME`,
  `rice wallpaper IMAGE`, `rice set SECTION.KEY VALUE`, and `arch-install.sh`
  takes its answers from the environment. A picker or a question appears only when
  the answer wasn't given, or before something that can't be undone. Passwords
  are always typed, because one kept in the environment or a file would leak.
  Everything Settings changes is also a file or a command of its own.

### Try it early, rebuild what's clumsy

- **Small steps, tried at once.** A change runs on the author's own desktop the
  day it's made, and reaches everyone in small updates (2.01, 2.02…) between the
  bigger ones.
- **Throw away the clumsy part and rebuild it.** Something that works badly is
  rebuilt, not patched around, and what it replaces leaves in the same update.
  2.1 rebuilt the shortcut settings as Settings → Shortcuts, and the old
  shortcut list and its settings went with it.
- **Your settings survive a rebuild.** `hyppuccin update` carries them across:
  2.1 moved changed shortcuts from `[keybinds]` to `[shortcuts.desktop]` by name.

### Tools before hand work

- **A job done by hand twice gets a tool.** 98 of the 100 themes come from
  `tools/make-themes.py` (two were tuned by hand), the wallpaper in ten themes' colours from
  `tools/wallpaper.py`, the boot splash from `plymouth/build.py`, and every
  shortcut's keys in three apps from `tools/shortcuts.py`.
- **A rule a program can check gets a check.** `rice check` finds colours and
  sizes typed in by hand, and the tests (`./test all`) check what else they can:
  subtitles that fit on one line, each app's stock keys, Undo, the updater against
  a stand-in GitHub. What no program can see yet takes a read against this page.
- **A tool may be thrown away.** One built for a single job, like a one-off
  migration, is used and deleted. Only tools worth keeping go in `tools/`.

> Added on 2026-12-04. On 2026-12-05 the owner added `rofi/scripts/` and `tools/`
> to its programs, and `rice.toml` as shipped to the tests.


## Values

`rice.toml` holds every shared value, and `rice apply` writes it into every app.
App configs and kit code use these values by name. A colour or size typed into
one place won't follow a theme or a setting, so it's a bug. `rice check` reports
a typed colour in any file. It reports a typed size in the files that draw
hyppuccin's own UI: the CSS and configs of the bar, the notifications and the
volume pop-up, the rofi themes, and the Python of the bar's scripts, the drawers
and Settings, Pango markup included. A number inside a drawing or in a
template's maths it can't see, so those take a read.

```mermaid
flowchart LR
    settings["Settings"] -- saves --> lead
    commands["rice set, rice theme,<br>rice wallpaper"] --> lead
    lead[("rice.toml:<br>every shared value")] --> apply["rice apply,<br>which reloads what's running"]
    apply -- "draws the templates" --> configs["The bar, menus, notifications,<br>lock screen, Hyprland, kitty"]
    apply -- "draws theme.py" --> kit["The kit (kit.py):<br>the drawers and Settings"]
    apply -- "sets their own theming" --> apps["GTK and Qt apps"]
    check["rice check"] -. "a colour or size typed<br>by hand is a bug" .-> configs
    check -.-> kit
```

### Colour

Every theme has the same roles. Pick a role for what it **means**, and every
theme stays readable.

| Role | Means |
|---|---|
| `bright` | titles, values, hovered text |
| `fg` | body text |
| `subtle` | secondary text: dates, details |
| `muted` | meta text, placeholders, things that are off or inactive |
| `black_hi` | disabled text |
| `accent` | the current choice and the main action: active workspace, chosen pill, switch on, slider fill, today, play, focus; the mug's cup |
| `accent_hi` | a hovered accent fill (the other layout colours' `*_hi` the same way, on the workspace buttons) |
| `teal` | information: status icons, captions, links, the icon of the item in use |
| `green` | good: connected, charging, done; the scrolling layout's colour |
| `yellow` | attention: warnings, stale data, a mode that changes the screen is on (night light, keep awake) |
| `red` | error, critical, disconnected (`red_hi`: error text, `red_dark`: destructive buttons, `critical_bg`: a critical notification) |
| `magenta` | the master layout's colour, the hyppuccin gradient and the mug's heart (the brand mark) only |
| `crust` | text on an accent fill |
| `field` | text fields |
| `base` | surfaces (as glass) |
| `header` | cards (as glass) and controls |
| `sidebar` | the Settings sidebar (as glass) |
| `hover` | hovered things |
| `surface` | inactive window borders, unfocused panes |
| `selection` | the keyboard-selected row |
| `accent_bg` | selected text |
| `border` / `border_hi` | hairlines, card edges and outlines / hovered edges, tooltip and popover edges |
| `shadow` | the shadow under text that sits on the wallpaper (the lock screen) |

`comment`, `overlay`, `white`, `urgent_bg`, `accent_dim`, `blue`, `cyan`, `yellow_hi`,
`blue_hi` and `cyan_hi` are for terminals, editors and GTK/Qt apps. hyppuccin's own
UI doesn't use them.

**The hyppuccin gradient** runs `magenta → accent → teal`. It's only on the lock
screen (its password ring, the clock and the name) and the avatar ring, and it
never shows a state.

**Show one main action per view in accent.** Status colours (green, yellow, red)
only ever show a status, with one exception: a workspace button takes its tiling
layout's colour (`rice.toml` `[tiling.colors]`: `accent` for dwindle, `magenta` for
master, `green` for scrolling). There it names a layout, never a state.

#### States

| State | Look |
|---|---|
| hover | `hover` background, `bright` text |
| chosen (the current pick among options) | `accent` fill, `crust` text, bold |
| in use (connected network, playing device) | `teal` icon, `bright` bold title |
| keyboard selection (rofi) | `selection` background, 2px `accent` mark on the left |
| keyboard selection of a tile (the app drawer's grid, the power menu, the wallpaper picker) | `selection` background, 2px `accent` border all round |
| focus (text field) | `accent` border |
| off, inactive | `muted` |
| disabled | `black_hi` |

### Type

Two fonts: `font.ui` for everything and `font.mono` for terminals and changing
numbers (a slider's value, so it doesn't jiggle). Icons are Nerd Font glyphs
(see [Icons](#icons)).

**Five sizes, all worked out from `font.size`**, so one setting scales them
together. Templates use `type.small` … `type.display`, the drawers and
Settings use `TYPE` and the classes `text-small` … `text-display`.

| Step | Size | At 13 px | For |
|---|---|---|---|
| `small` | size − 1 | 12 | captions, subtitles, hints, times |
| `body` | size | 13 | almost everything |
| `large` | size + 2 | 15 | bar icons, row icons, menu text, a title that leads |
| `title` | size × 1.5 | 20 | page titles, big glyphs (search, player controls) |
| `display` | size × 2 | 26 | the one big value of a drawer (time, temperature, "All good") |

**Two weights:** regular (`font.weight`, 500) and bold (700). Bold marks
titles, values and the chosen item. There's no italic.

**Captions** name a section or group. They are `small`, bold, `teal`, UPPERCASE,
2px letter spacing. They're the only text in capitals, apart from the two in
[Words](#words).

### Space and size

**Six spacing steps** (`[space]`). Every padding, margin and gap in hyppuccin's
own UI is one of them:

| Step | px | For |
|---|---|---|
| `xxs` | 2 | between rows of a list |
| `xs` | 4 | inside compact things: list items, bar buttons; a caption to its card |
| `s` | 8 | between related things (pills in a row, an icon and its text); top and bottom inset of text |
| `m` | 12 | side inset of cards, rows, menus, search fields |
| `l` | 16 | inside a surface (drawer, menu, pop-up); between sections and groups |
| `xl` | 24 | inside a Settings page or the app drawer; between columns |

Two insets cover nearly everything that holds text. **Inset** is `s × m`
(8 × 12 px): cards, rows, tooltips, menu items, rofi rows, search fields.
**Compact inset** is `xs × s` (4 × 8 px): items inside a list, flat buttons.

**Sizes** (`[size]`):

| Name | px | For |
|---|---|---|
| `control` | 28 | height of buttons, pills, text fields, dropdowns, Settings nav, calendar cells |
| `row` | 32 | least height of list rows and Settings rows; big glyph buttons |
| `track` | 6 | sliders, meters and progress bars |
| `icon` | 24 | app icons in lists; the glyph column of a row |
| `icon_lg` | 48 | app icons in tiles and notifications |
| `drawer` | 360 | a drawer's width, and a notification's and the notification centre's; a wide drawer (health) is two drawers wide |

Some sizes are worked out from these, never typed:

- A slider knob is `control / 2`, a switch knob `control − 2 × xs`.
- Every slider in Settings and the volume pop-up is 20 em wide, so they line up.
- The Settings sidebar is 16 em.
- A rofi row's left inset is `m − 2`: with the 2 px keyboard-selection mark, its
  text starts at `m`.
- The notifications hang `gaps_out − xs` below the bar: swaync pads each one by
  `xs`, so the first sits a window gap away, like the drawers.
- The bar's buttons stand `xxs` in from its edges, so they're `bar.height − 2 − 2 × xxs` high. A workspace button is as wide as it's high, and the active one half as wide again.
- The end islands (the launcher, the power button) are squares as high as the bar, `xs` from it. The launcher's mug is a glyph-sized picture (`type.large`), like the power button's glyph.

Widths that hold text, such as a column of values, are in em. Glyph icons
follow the type steps. The bar's height (`bar.height`) and the window gaps
(`layout`) are settings of their own. What hangs from the bar sits a window gap
(`gaps_out`) from the screen's edge and below the bar: the drawers, the
notifications and the notification centre. The menus and the terminal pop-ups
open in the middle of the screen, and the volume pop-up near its bottom.

### Shape, lines and glass

- **One radius:** `shape.radius`, on every corner. Three exceptions only: 0 where
  two shapes join (linked pills, the weather half of the clock), 0 for windows in
  focus mode, which takes the gaps away too, and fully round for pictures of
  people and the lock screen's password dots. Hyprland eases its windows' corners
  into the straight edges (`rounding_power = 3` in `hypr/hyprland.lua`); GTK draws
  quarter circles.
- **Lines are 1px:** outlines, hairlines and card edges. **Marks are 2px:** selection
  marks, focus rings, the notification urgency stripe. Window borders follow
  `layout.border_size`.
- **Depth comes from glass.** Floating surfaces sit on the wallpaper in layers:

  | Layer | Look |
  |---|---|
  | surface (drawer, menu, tooltip, pop-up, notification) | `base` at `glass.opacity` + blur + 1px outline (`border` at `shape.border_opacity`; a tooltip's or menu's edge is `border_hi`) |
  | card | `header` at 0.5 + 1px `border` |
  | control | `header`, or `field` for text |
  | hover / chosen | `hover` / `accent` |

  The bar uses `glass.bar`, and notifications use `glass.notifications`.
  Beyond those settings and the 0.5 for cards there are no other see-through
  values. The only shadow is on text that sits straight on the wallpaper
  (the lock screen), to keep it readable.

### Motion

- **One duration** (`motion.duration`, 0.25 s), ease, for every hover and state change.
- Window and workspace animations are Hyprland's own (`hypr/hyprland.lua`), and so
  are the drawers', menus' and notifications' (its layer animations). The lock
  screen's fades and password dots keep hyprlock's own speeds.
- `accessibility.reduce_motion` turns them all off (the duration becomes 0).
- Nothing moves without a reason. A critical battery blinks, 1 s each way; that's
  the only loop. With reduce motion it doesn't blink: it stays filled red.

### Icons

- **Glyphs** come from one set: Material Design in Symbols Nerd Font (U+F0000 and up), so
  they share one drawing style. Never type the character itself. Write it as an escape:
  - Python: `"\U000F0026"`
  - JSON: `"\udb80\udc26"`
  - shell: `I_WARN=$'\U000F0026'` at the top of the script
  - Lua (Neovim): `"\u{F0026}"`
  - tmux and TOML (starship): `"\U000F0026"`
  - a template that can't take escapes (hyprlock, kitty): `{{ glyph("F033E") }}`

  Material Design has no logo for some programs (Vim, many languages). They get a
  plain glyph that says what they are, such as a document being edited or `{}` plus the
  language's name.

  One meaning, one glyph: reuse the constant that already exists. The ones every
  part shares:

  | Meaning | Glyph |
  |---|---|
  | ok, done | F012C check |
  | warning, needs attention | F0026 alert |
  | error | F0159 close-circle |
  | a step, a row that opens | F0142 chevron-right |
  | hyppuccin itself | F0176 coffee |
  | search | F0349 magnify |

  The weather's sun and moon are pictures of the sky, so night light may use the
  same two for off and on.
- **App icons** come from the Papirus-Crossing theme.

### Words

- Sentence case everywhere. Captions are the only capitals, apart from the
  won't-do list's NOT and a key's letter.
- Keys are written as on the keyboard, joined with +: Super + Shift + Q.
- A percentage has no space: 80%.
- Labels: one to three words, no full stop. A subtitle fits on one line.
- A tooltip names a button that shows only a glyph, or gives a button's key
  (Undo: Ctrl + Z). Nothing else has one. The bar's status items have none:
  hovering one slides its text out, which names it.
- Say what happened and what to do: "Couldn't reach wttr.in. Try again in a
  minute."
- Describe what hyppuccin does in plain words. No comparisons with other
  projects, and no "first" or "only" claims.


## The kit

Every piece exists once and is used everywhere. For GTK4, the kit is
`waybar/scripts/kit.py`: the stylesheet and the design values (`TYPE`, `SIZE`,
the spacing steps `XXS` … `XL`), with no side effects, so anything can import it.
The drawers get it through `panel.py`, and Settings adds its own pieces on top
in `settings/ui.py`. rofi's kit is `rofi/base.rasi.tmpl`. The bar, notifications
and the pop-up are styled in their `style.css.tmpl`, and each piece there looks
like its twin in the drawers.

| Piece | Use it for | Where | Built from |
|---|---|---|---|
| Surface | anything floating | `.panel`, rofi `window`, bar `tooltip`/`menu`, swaync, swayosd | glass layer, radius, padding `l`; a tooltip has the Inset, a menu `xs` around its items |
| Window | an app's window (Settings) | class `root` | `base` as glass, blur, the UI font at `body` |
| Header | the top line of a drawer | `panel.header` | `teal` glyph, caption, `muted` text on the right |
| Caption | naming a section or group | `panel.section`, `ui.group` | see [Type](#type) |
| Card / group | a block that belongs together | `panel.card`, `ui.group` | card layer, inset |
| Row / item | one thing: title, subtitle, value or control | `panel.item`, `ui.row` | `large` glyph, `body` title, `small` `muted` subtitle, right side; at least `row` high |
| Hero row | the first row of a group, naming what it's about (a card, a connection, the battery, the firewall, you) | `ui.row(hero=True)` | a row with a `large` bold `bright` title |
| List | rows of one kind | `panel.item_list` | card with `xs` padding, `xxs` between rows, empty state |
| Hero | the one big value of a drawer | `panel.hero` | `display` bold `bright`, subtitle |
| Key–value | facts | `panel.kv` | key `muted`, value right-aligned |
| Flat button | a quiet or icon-only action | `panel.button` | `control` high, fill only on hover |
| Big glyph button | a player's controls | `button(…, "flat", "big")` | `title` glyph, `row` square |
| Main action | the one main action of a view | class `primary` | `accent` fill, `crust` glyph |
| Pill | a choice or an action | `panel.pill`, `panel.pill_row` | `control` high, `header` fill, 1px edge; chosen = accent |
| Linked pills | one of a few views or modes, side by side (Settings' sub-pages, the bar's modes) | class `linked` around pills | pills joined edge to edge, only the outer corners rounded; chosen = accent |
| Link | a web address or an email to open | `ui.link_button` | `teal` text; opens in the browser or the mail app |
| Confirm pill | an action that can't be undone | `ui.confirm_button` | pill + second click within 3 s |
| Keep or revert | a change that could leave the screen unusable (a display mode) | class `confirm` (Settings → Displays) | card with a 1px `yellow` edge and `yellow` text counting down, a Revert pill and Keep as the main action; it goes back by itself after 15 s |
| Undo | putting back what was just changed or deleted | `say(text, undo=…)` of `ui.message`; `ui.in_place` | a status line with a flat `small` Undo after the text; Ctrl + Z does the same while it's on screen. A deleted row turns into it, in its place, with Undo on the right where the row's buttons were. It stays until the next change there |
| Slider row | a level you set | `panel.slider_row`, `ui.volume_slider` | glyph, `track` with `accent` fill (`warm`: `yellow` while night light warms the screen; `dim`: `black_hi` while what it sets is off, muted or paused), `mono` value |
| Switch | on or off | `panel.switch`, `ui.toggle` | `accent` when on |
| Meter | a level you read | `panel.meter` | `track`, `teal` (information) or a status colour |
| Text field | typing | `entry`, `spinbutton`, rofi `inputbar` | `control` high, `m` side inset, `field`, 1px `border`, `accent` border on focus |
| Form | fields that make one new thing together (Launcher's "Add your own", Security's "Allow a port") | `ui.group` with a main action | rows of fields and switches; nothing happens until the main action |
| List row (GtkListBox) | a row you pick with the keyboard | `row` with class `item` | like an item; hover, and keyboard selection as in [States](#states) |
| Dropdown | one of many | `ui.dropdown`, `ui.choice` | like a pill; a set width is in em (`em=`) |
| Disclosure | rows shown on request | `ui.disclosure` | a row with a chevron |
| Drawer in a page | a bar drawer's own view inside Settings (Brightness on Displays, the Night light page) | `ui.framed`, `ui.live_page(frame=True)` | the drawer's view as a group; its own header names it, so no caption; its sliders 20 em, at the right |
| Status line | how something went | `ui.message`, `.note`, `.hint` | `small`; `green`, `red`, `yellow` or `muted`; hidden while it says nothing |
| Sidebar status line | what Settings itself is doing: applying, switching the theme, a save that failed | `core.applier`, under Settings' sidebar | `small` `muted`; `red` when something failed |
| Empty state | nothing to show | `panel.item_list`, `.empty` | `muted`, centred |
| Footer | the rare actions of a drawer | `panel.footer` | flat buttons |
| Picture | cover art, a picture | class `picture` | radius, `header` behind it, a `muted` `display` glyph while empty |
| Page | a Settings page | `ui.page` | `title` bold `bright`, a one-line subtitle, groups |

**Text classes** style a label without new CSS:

- the sizes: `text-small`, `text-body`, `text-large`, `text-title`, `text-display`
- `bold`
- the text colours: `bright`, `subtle`, `muted`, `disabled`, `teal`, `accent`
- `mono` and `icon`
- `chosen` (an accent fill)

The calendar's "today" is `chosen`, and the clock's time is
`text-display bold bright mono`.

**Terminal output** (`install.sh`, `arch-install.sh`, `hyppuccin`, the pop-up
scripts in `hypr/scripts/`) has the same pieces in text. For bash they're in
`tools/term.sh`, for Python in `tools/term.py`. arch-install.sh keeps a copy,
because it's downloaded and run on its own.

- a title in accent, once, with a `muted` note: the version, the folder
- a step: a teal chevron, bold text and a `muted` count (`3/8`)
- a caption names a group of lines: teal, bold, UPPERCASE ("WHAT'S NEW")
- done: a green check with normal text for what just changed. Many changes of one
  kind are summed up on one line ("Linked 16 configs into ~/.config and 4 commands
  into ~/.local/bin"), and `--verbose` lists each
- already so: a green check with `muted` text. What was already in place is
  counted on one line at the end of the step ("21 already in place"), and
  `--verbose` lists it
- the live line: another program (pacman, makepkg, systemctl, `rice apply`) runs
  quietly. One `muted` line shows its latest output, and a result line replaces it
  ("Drew 64 files in oxocarbon"). It moves only when the program prints, so it
  isn't a loop. If the program fails, its last lines follow. A program that asks
  questions, like paru (the password, which package to pick), runs in full instead
- a question: only where the answer can't be undone later (go ahead with the
  install, update now). It lines up under the text above it, with the default in
  brackets, which Enter takes; a yes or no shows it in capitals (`[Y/n]`)
- a warning: a yellow alert
- an error: a red close-circle with what happened and what to do, on stderr
- the result: a bold line with a green check and a `muted` note (the version, how
  long it took), then where the log is

Quiet text is `muted`, never ANSI dim, which some terminals don't show. The
installers and the updater also write every line, and the programs' full output,
to a log: `~/.local/state/rice/install-<date>.log`,
`…/rice/update-<date>/output.log` and `/var/log/hyppuccin-install.log`. A
pop-up shows its result in its window and keeps no log. Colours come from the generated
`hypr/scripts/theme.sh` where the terminal shows them, plain ANSI colours
elsewhere (`muted` is bright black) and none in a log. Icons fall back to plain
marks (`==>`, `ok`, `!`, `error:`) on the Linux console.

**A drawer adds no CSS of its own**, with one exception: the layout of content
only it has (the calendar grid, the forecast columns). Even then, every value
comes from the design values or is in em.


## Building something new

1. **Check it against [the won't-do list](#what-hyppuccin-wont-do).** If it
   breaks one, it doesn't get built.
2. **Pick the surface** by its job: bar, drawer, Settings or a rofi menu.
3. **Write its program by [the rules for programs](#programs):** one job, output
   another program can read, arguments before questions.
4. **Build it from kit pieces.**
5. **Missing a piece?** Add it to the kit and to the table above first, then use it.
   A new look needs a yes from the owner before it goes in.
6. **Use only named values:** colour roles and the shared values in `rice.toml`.
   `rice check` must pass.
7. **Keep the words short,** in sentence case.
8. **Check it:** screenshot in one dark and one light theme, at the normal text
   size and a larger one (Settings → Accessibility).
9. **Run the tests:** `./test` (a few seconds) after any change must pass; `./test all`
   (about a minute) after a change to Settings or `hyppuccin update`. A new kit piece
   or Settings feature gets its checks in `tests/` (see `./test --help`).


## Exceptions

Only these places may differ, and each has its reason:

- **Own sizes:** a menu's width (each rofi menu has its own), an app window's
  first size, a dialog's size (the password dialog), a picture (cover art,
  notification images, the About logo, your user picture, wallpaper, theme and
  cursor previews) and the power menu's tiles. Each line carries the words
  `own size`, which is how `rice check` lets it through.
- **Lock screen:** it's seen from further away, so it has its own sizes (the
  128px clock, the 360 × 54 password field). Its clock and wordmark sit on the
  wallpaper, so they carry the only shadow: `shadow` at 0.4, 8px under the clock
  and 4px under the wordmark, which keeps them readable on any picture. Its
  colours, radius and fonts still come from the shared values.
- **Wallpapers and the boot splash** are illustrations, so the UI rules don't
  apply to them.
- **Terminal and editor colours** (the text, syntax highlighting, Markdown
  rendering, plugins' own windows) follow the ANSI mapping of each theme and may
  use `comment`, `overlay` and `white`. The terminal's own text size is its own.
  Their frame follows this page:
  - kitty's padding is a window gap, and its split borders are as wide as window borders
  - tmux's status line and the starship prompt use the colour meanings and Material Design icons
  - tmux's islands end in two half circles (U+E0B6, U+E0B4): the radius drawn in
    terminal cells, as Neovim's is a rounded box border. They're a shape, not an icon
  - hyppuccin's own pieces in Neovim (statusline, dashboard, cheatsheet, pickers,
    floats, diagnostics signs) follow the roles and states, drawn in terminal cells:
    - the radius is a rounded box border (`winborder = "rounded"`)
    - the 2px selection mark is a left quarter block (or the picker's caret)
    - a caption is teal, bold and UPPERCASE
    - the current mode is a chosen pill: an accent fill with crust bold text
    - diagnostics are red for errors, yellow for warnings, and teal for info and hints
- **Other people's apps** (Firefox, Qt and GTK apps) get colours, fonts and
  sizes through their own theming. Their layout is their own.


## The website

hyppuccin.org (its source lives outside this repository) follows the same
principles, colour meanings, icons and words, with the values set for a page
you read instead of a panel you glance at. They're at the top of
`web/assets/css/site.css`, and every size in the stylesheet is one of them:

| Value | Website | Like the desktop's |
|---|---|---|
| spacing | `--sp-xxs` … `--sp-xl`: 2, 4, 8, 12, 16, 24 px; page sections `--sp-2xl` … `--sp-5xl`: 32, 48, 64, 96 | `[space]` |
| text | `--t-small` 14, `--t-body` 15, `--t-large` 17 (reading text), `--t-title` 22, `--t-display` 30 | the same formula on a 15 px size |
| headings that grow | `clamp(one step, vw, the next)`; display grows up to 45 px | — |
| controls | `--control-sm` 32 (chips), `--control` 40 (fields, icon buttons), `--control-lg` 48 (buttons) | `[size]` |
| corners | `--r`: 8 px, on every corner | `shape.radius` |
| motion | `--motion`: 0.25 s | `motion.duration` |
| glass | surfaces `base` at 70%, cards `header` at 50%, blur 12 px; the nav `base` at 90% | `[glass]` |

The current page in the nav is the chosen state (accent fill). Icons that carry
information are teal, and values are `bright`.

**The website's own exceptions**, chosen by the owner:

- **The offset second card:** cards, buttons and title text sit on an offset
  copy of themselves, each in its own hue. The yellow rule under the nav and
  above the footer goes with it.
- **The tilted ticker strips, the drifting aurora glow and the scroll-in
  entrances.** A visitor who asks for reduced motion gets none of them.
- **UPPERCASE** section titles, nav and buttons, and the shell prompts in front
  of them (`>`, `//`, `./`).
- **The hyppuccin wordmark** in the hero is as large as the screen allows, and
  the desktop mock in the hero keeps the desktop's own sizes and colours.
- **Text fields on phones are 16 px**, or iOS zooms into them.

**The website follows the won't-do list too.** For a page, that means:

- **Leave the design alone.** New content goes into what's already there, like a
  sentence or a FAQ answer. Anything that would look new needs the owner's yes
  first.
- **Be easy to find (5).** The website's build writes what search engines and AI
  tools read, and its README explains how. Nothing on the site asks anyone to
  recommend hyppuccin.
- **Don't compare (6).** Other distros are mentioned to thank them or point to
  them, as the donate panel does.
- **Keep the dashboard true.** The homepage promises no trackers, analytics,
  cookies or third-party requests, so fonts and icons come from the site itself.
  Anything that needs an outside request stays out.
- **Keep it current (10).** When the desktop changes, the manual, the FAQ and
  `llms.txt` change with it.


## Where hyppuccin doesn't follow this yet

A difference found goes here until it's fixed. On 2026-12-04 every file of the
desktop and the website was read against this page and the differences found were
fixed. The same evening the refactor's stage 1 read the bar, the drawers and
Hyprland again, and stage 2 read Settings, Neovim, the menus, the notifications and
the terminal configs; everything both found was fixed (`./test settings` now also
measures every subtitle at a larger text size), and the owner settled the questions
it raised on 2026-12-05. Settings, Neovim, the menus, the notifications and the
terminal configs: nothing known. On 2026-12-05 stage 3 read the engine (`rice`,
`hyppuccin`, the installers, `tools/`, the tests), and what it found was fixed the
same day on the owner's yes. Still open there, waiting for the owner:

- `hyppuccin update --help`, `hyppuccin source --help` and `hyppuccin doctor --help`
  answer "Unknown option" (exit 2) instead of showing the help.
- An unknown option of `hyppuccin update` says "See hyppuccin help."; the others say
  "See hyppuccin --help."
- Where this page is silent or says two things: how a step count runs when one
  installer runs another (`install.sh`'s 1/8 … 8/8 inside `arch-install.sh`'s 5/5);
  `arch-install.sh`'s setup questions (time zone, user…), which Programs allows
  because the answer wasn't given while the kit keeps a question for what can't be
  undone later; and whether "Sentence case everywhere" covers the capital
  "GENERATED" note at the top of each generated file.
