# hyppuccin design

Everything hyppuccin draws itself follows this page. The bar and its drawers,
Settings, the menus, the notifications, the volume pop-up, the lock screen, the
terminal apps, the viewer, Browser, the website at hyppuccin.org, and the
programs behind them all. First, what hyppuccin won't do, because anything new
meets it first. Then who changes hyppuccin, how it goes on from here, the
principles, and the rules for programs. Then the values, the icons and the
words, and the kit they make. Then the places that differ and why, how to build
something new, and the website. And last, what doesn't follow this page yet.

**The rule:** what's new is made from what's here. When a piece is missing, it
comes here first, then into the kit, and only then into use. When a rule is in
the way, only hyppuccin changes it, and only for a reason that holds for anyone
who uses hyppuccin, not for one person (won't-do #2). Then everything that
follows the rule changes with it. A rule that allows an exception names it where
it stands. Every other place that differs is in [Exceptions](#exceptions), with
its reason.

```mermaid
flowchart TD
    idea["Something new, or a change"] --> wontDo{"Does it break the<br>won't-do list?"}
    wontDo -- yes --> notIn["It doesn't go in"]
    wontDo -- no --> onPage{"Can it be built from<br>what's on this page?"}
    onPage -- yes --> build["Build it from the kit's pieces<br>and the named values"]
    onPage -- "a piece is missing" --> piece["Add it here and to the kit first.<br>A new look needs hyppuccin's yes"]
    piece --> build
    onPage -- "a rule gets in the way" --> decides{"hyppuccin decides"}
    decides -- "changes it for everyone<br>(won't-do #2)" --> changed["The rule changes, and so<br>does all that follows it"]
    decides -- "makes an exception" --> exception["Listed in Exceptions,<br>with its reason"]
    decides -- "keeps it" --> fits["A version that<br>fits the rule"]
    changed --> build
    exception --> build
    fits --> build
    build --> check["Check it: rice check, the tests, and pictures<br>in a dark and a light theme, at two text sizes"]
```

> Agreed on 2026-12-28. The date moves whenever this page changes, but not for
> its last section, which lists what's still open.


## What hyppuccin won't do

Anything new meets this list first, on the desktop and on the website alike. If
it breaks one of the ten, it doesn't go in. The list changes only by the rule at
the top of this page, and #10 never changes.

1. **hyppuccin will NOT support plugins for the desktop.** What the desktop
   does, it does itself, built from the kit, and nothing from outside hooks into
   it. Neovim's plugins belong to Neovim.
2. **hyppuccin will NOT add something because it would make one user
   happy.** A feature goes in when anyone who uses hyppuccin could need it, and
   when it fits this page. Who asked doesn't matter.
3. **hyppuccin will NOT accept sponsors, whatever they offer.** No sponsor's
   name or logo appears anywhere. There's no `FUNDING.yml` in the repository, so
   there's no Sponsor button either.
4. **hyppuccin will NOT carry or run ads: none in it, none for it.** Nothing in
   hyppuccin, and nothing on its website, is an ad or an affiliate link. And
   hyppuccin pays for no ads, anywhere.
5. **hyppuccin will NOT promote itself, or ask anyone else to, on any
   platform.** hyppuccin has no social accounts, and posts nowhere. It never
   asks for stars, reviews or links, and it isn't submitted to lists. It just
   says clearly what it is, on hyppuccin.org and in this repository, and the
   site is registered with search engines. Whoever looks for it, finds it.
6. **hyppuccin will NOT argue about distros, its own included.** It never ranks
   itself against another distro: never better, faster or safer, and never
   worse. Other distros come up only to thank them, to point people their way,
   as the donate panel does, or in the homepage's two jokes about it: benchmark
   bars and a "vs." table, where hyppuccin and every other distro tie. Arch
   comes up as what hyppuccin is built on. When someone criticises hyppuccin,
   the answer is a reply or a fix.
7. **hyppuccin will NOT run a package repository of its own: Arch's are
   enough.** Every package comes from Arch's repositories or the AUR. The ISO
   brings the few it needs in a folder of its own, and the installer removes
   them.
8. **hyppuccin will NOT update itself: nothing changes until you run it.** Every
   half hour the bar looks for package updates, and shows how many are waiting.
   Installing them is up to you, always. hyppuccin's own update waits for you
   too, and `hyppuccin update --dry-run` shows what it would change. When you
   run it, your old files are kept in `~/.local/state/rice/update-<date>/`.
9. **hyppuccin will NOT try to impress anyone.** Say what it does, and stop
   there. Benchmark results, user counts and words like "blazing fast" stay out.
   The joke bars (#6) give no result: every bar is the same. Screenshots are
   shown as they were taken.
10. **hyppuccin will NOT compromise its honesty for anyone or any reason.**
    Everything hyppuccin says, on the desktop or on the website, has to be true
    today. When something changes, every page that mentions it is fixed at the
    same time. Known problems are written down. This one is locked.


## Who changes hyppuccin

**Only hyppuccin pushes to its repository or merges into it.** Pull requests
aren't taken from anyone, and nobody else gets write access. There are no
exceptions, however small the fix, however good the idea, however close the
friend. This rule changes as the list above does: only by the rule at the top.

Why:

- **Every change runs on every install.** `hyppuccin update` brings what's in
  the repository to every install that runs it, and it all runs there: the
  updater itself, `rice`, `install.sh`, the login screen. Code someone hands in
  can hide what it does, and reading only lowers the odds. Arch and the apps
  answer for their own. This repository takes none, so no code in it is a
  stranger's.
- **hyppuccin answers for all of it.** When something breaks, or a promise on
  this page isn't kept, hyppuccin answers for it. It can only answer for code it
  knows line by line, and it knows best what it wrote.

**Want to push something? Push it to your own fork.** Fork the repository, and
point your install at it with `hyppuccin source ADDRESS`. Push your
changes there, and `hyppuccin update` updates from it, your settings kept as
always. hyppuccin is MIT licensed, so the fork is yours, to change and to share.
The steps are in the README's Forks and spins, and the manual's Your own fork.
Bugs and questions go in an issue.

```mermaid
flowchart LR
    hyppuccin["hyppuccin"] -- pushes --> repo[("hyppuccin's<br>repository")]
    repo -- "hyppuccin update,<br>when you run it" --> every["Every install"]
    you["You"] -- "fork it and push" --> fork[("Your fork")]
    fork -- "hyppuccin source ADDRESS,<br>then hyppuccin update" --> yours["Your install,<br>your settings kept"]
    you -- "bugs and questions" --> issue["An issue"]
    you -. "a pull request: not taken" .-x repo
```


## Development

**hyppuccin is a whole desktop now.** What's here is looked after, and little is
added to it.

- **An update comes every three months.** First hyppuccin reads its own code,
  from the first line to the last, and mends what it finds. That's a round. The
  update goes out when the round is done, even if that's a few days late.
- **A fix doesn't wait for the round.** It comes in an update of its own. A bug
  that could lose a file, or show it to a stranger, goes first.
- **What changes outside is fixed inside.** Hyprland, GTK and Arch move on, and
  hyppuccin moves with them. That's a fix too, even when it takes new code.
- **A new app is rare.** It has to fit this page, and it has to bring an idea of
  its own. When an app in Arch's repositories already does the job well, that's
  the one to install.
- **The number says when.** From January 2027, the first number is the year, and
  after the point come the month and the round. 4.12 is January 2027, round two,
  and 4.105 is October, round five. Every new year adds one to the first number.
  A fix between two rounds carries its own month and the round before it: 4.22.


## Principles

Three of the design principles in the
[GNOME Human Interface Guidelines](https://developer.gnome.org/hig/principles.html):
*make it simple*, *reduce user effort* and *be considerate*. They're here in
hyppuccin's words, each with what it means here. Thank you, GNOME design team.

### Make it simple

- **One job per surface.**
  - The bar tells you, at a glance, what's going on.
  - A drawer holds one subject and its everyday controls.
  - Settings keeps what you change once in a while.
  - A menu finds something and takes you there.
  - A terminal app does work that fits in text and lists. Notes writes and finds
    your notes. Files finds, copies and moves your files. Music plays your
    music. Videos finds your videos and plays them in mpv. Logs shows the logs
    hyppuccin keeps.
  - The viewer shows a picture or a PDF.
  - Browser opens a site, for looking something up and reading it.

  When a feature needs a second subject, it gets a drawer or a Settings page of
  its own.
- **Show a little, and more on request.** The bar shows its icons, and the
  values slide out when you hover. What you rarely need waits behind ‹. A drawer
  opens when you click. In Settings, the advanced rows wait behind a disclosure
  row. Anything new opens up in the same order, as far as its job needs: the
  bar, then a drawer, then Settings.
- **Keep frequent things close and rare things further away.** The control you
  use every day sits at the top of its drawer. Rare actions go to its footer, or
  to Settings.

```mermaid
flowchart TD
    job{"What is it for?"}
    job -- "what's going on,<br>at a glance" --> bar["The bar"]
    job -- "one subject and its<br>everyday controls" --> drawer["A drawer"]
    job -- "what you change<br>once in a while" --> settings["Settings"]
    job -- "finding something<br>and going there" --> menu["A menu"]
    job -- "work that fits<br>in text and lists" --> terminal["A terminal app"]
    job -- "showing a picture<br>or a PDF" --> viewer["The viewer"]
    job -- "looking something up<br>on a site" --> browser["Browser"]
    bar -. "a click opens more" .-> drawer
    drawer -. "rare actions" .-> settings
```

### Reduce effort

- **If it can happen automatically, it does.** A paired Bluetooth device is
  trusted, so it reconnects by itself. Light or dark follows the theme, and so
  does Neovim, live. The wallpaper is scaled to the screen. If the computer
  itself can tell, it isn't asked. Updates, and anything that installs, wait
  for you (won't-do #8).
- **Changes apply at once.** A switch, a slider, a pill, a dropdown: each one
  works the moment it's touched. There's no Apply button. A text field saves on
  Enter. A form waits for its main action, because its fields make one new
  thing together.
- **Stock keys only.** Every app keeps exactly the keys it came with, doing the
  job they do there, so what people already know keeps working. Hyprland's are
  those of its example config (Super + C closes a window), Ctrl + B is tmux's
  prefix, \ is Neovim's leader, and a plugin's own keys count as stock too.
  hyppuccin adds three shortcuts of its own: the wallpaper picker (Super + W),
  the VPN check (Super + D) and the screen reader (Super + Alt + S), which
  someone who can't see the screen needs before anything else. Two more keys
  serve one case each. Super + Ctrl + Alt + Esc gets out of Settings' key
  capture, should Settings stop while it waits for a key. The keyboard layout
  switch (Alt + Shift, set in Settings → Input devices) does nothing until a
  second layout is added. Everything else hyppuccin brings opens from the bar,
  its drawers and menus, the app drawer (the tools: screenshots, clipboard
  history, emoji…), Settings or a command. All of it is listed in Settings →
  Shortcuts with no key, for anyone who wants one, hyppuccin's Neovim commands
  too. There, people can change any key of the desktop, kitty and tmux, and give
  Neovim's commands keys of their own choosing. When a key's stock job would
  break a rule on this page, the key asks first: Super + M asks before logging
  out.
- **Inside its own windows, keys do what they do everywhere.**
  - In the drawers, the notification centre, menus and Settings: Esc closes, the
    arrows move, Enter picks, Space plays or pauses, Home goes back to the start
    (today, in the calendar) and Ctrl + Z undoes.
  - In the viewer, Esc closes too, Left and Right go to the previous and next
    picture in its folder, or page, Home and End to the first and the last, and
    Ctrl + plus, Ctrl + minus and Ctrl + 0 zoom in, zoom out and fit, as in a
    browser.
  - In Browser, keys are the ones browsers share: Ctrl + L goes to the field,
    Ctrl + F finds in the page, Ctrl + D bookmarks it, Ctrl + R loads it again,
    Ctrl + N opens a window, and Alt + Left and Alt + Right go back and forward.
  - In Notes, text keys do what they do in any text field: Shift + an arrow
    selects, Ctrl + A selects all, Ctrl + C, Ctrl + X and Ctrl + V copy, cut and
    paste, Ctrl + F finds, and Ctrl + Y redoes (kitty keeps Ctrl + Shift + Z for
    itself). Delete removes a note, with Undo.
  - In Files, keys do what they do in any file manager: Enter opens, Backspace
    and Alt + Up go up a folder, Alt + Left and Alt + Right go back and forward,
    Alt + Home goes home, Tab moves to the other pane, Insert and Shift + an
    arrow mark files, F2 renames, F5 and F6 copy and move to the other pane, F7
    makes a folder, Ctrl + L goes to a place, where F9 unmounts a drive,
    Ctrl + H shows hidden files, and Delete moves to the Trash, with Undo.
    Ctrl + A, Ctrl + C, Ctrl + X, Ctrl + V, Ctrl + F and Ctrl + Y do what they
    do in Notes.
  - In Music, Tab goes through all the songs, the artists, the albums and your
    playlists. Enter plays the chosen song and the list on from it, or opens an
    artist, an album or a playlist, and Esc or Alt + Up goes back; at the top,
    Esc closes. Space plays or pauses, Left and Right go back and on 10 seconds,
    and Alt + Left and Alt + Right go to the previous and next song. F7 makes a
    playlist and F2 renames it, Insert and Shift + an arrow mark songs, and
    Ctrl + C, Ctrl + X and Ctrl + V copy, cut and paste them into a playlist,
    after the chosen song. Delete takes songs out of a playlist, or a playlist
    to the Trash, with Undo.
  - In Videos, Enter opens a folder or plays the chosen video, and Esc or
    Alt + Up goes back; at the top, Esc closes.
  - In Logs, Enter opens a log, typing finds lines in it, Ctrl + C copies the
    lines shown, and Esc or Alt + Up goes back; at the top, Esc closes.

  The five terminal apps show the keys for what can be done now on their last
  line, and F1 shows every key. Nothing else gets a letter key of its own. An
  app's windows keep their stock keys, letters included. Neovim's pickers are
  Telescope's: the first Esc leaves the search field, the second closes.
- **Remember what people chose.** The app drawer can put the apps you use most
  first. Each workspace keeps its layout, and each monitor keeps its mode,
  wherever it's plugged in. What you chose once, it doesn't ask again.
- **Keep text short.** [Words](#words) says how.

### Be considerate

> What you most want, is what you most can't have. And what you most can't have,
> is what you already had, and lost.

- **Prevent mistakes.** Offer only what works. A feature whose package is
  missing shows a "needs the X package" row, in place of a control that would
  fail. Settings never installs anything.
- **Offer Undo instead of a question.** What can be undone happens at once, and
  offers Undo: the status line says what happened, with Undo after it, and
  Ctrl + Z does the same. Only what can't be undone asks first: log out, reboot,
  shut down, remove a printer, cancel every print job, remove a firewall rule
  that can't be put back as it was, and delete from the Trash. Notes asks too,
  before it changes a read-only note, because somebody locked it for a reason.
  In Settings and the terminal apps it's the confirm pill, which needs a second
  click, or the same key again, within 3 s. The power menu asks again, with the
  action and Cancel.
- **Be quiet by default.** Show the result where the person is already looking:
  the status line under the control, or the icon in the bar. A notification is
  only for when they're looking somewhere else: a job that finished in the
  background, a change from outside (a monitor plugged in), or a problem. Only a
  critical battery may blink. A screenshot has a notification when it's saved,
  because nothing else on screen shows that it worked.

```mermaid
flowchart TD
    feature{"Is the feature's<br>package installed?"}
    feature -- no --> needs["A #quot;needs the X package#quot; row.<br>Settings never installs anything"]
    feature -- yes --> control["The control"]
    control --> canUndo{"Can the change<br>be undone?"}
    canUndo -- yes --> atOnce["It happens at once and offers Undo:<br>the status line says what happened,<br>and Ctrl + Z does the same"]
    canUndo -- no --> asks["It asks first: the confirm pill (a second click<br>or key within 3 s), or the power menu asks<br>again with the action and Cancel"]
    result["A result"] --> looking{"Is the person looking?"}
    looking -- yes --> there["Show it where they look: the status line<br>under the control, or the icon in the bar"]
    looking -- "no: a job finished in the background,<br>a change from outside, a problem" --> notify["A notification"]
```


## Programs

Behind every surface is a program: the ones in `hypr/scripts/`, `desktop/`,
`tools/` and `plymouth/`, `rice`, `hyppuccin`, the installers, Settings, Notes,
Files, Music, Videos, Logs, the viewer, Browser and the tests. Eight rules shape
them, and the rules are older than all of it: the [Unix
philosophy](https://en.wikipedia.org/wiki/Unix_philosophy). The first four come
from Dennis Ritchie and Ken Thompson's 1974 paper, *The UNIX Time-Sharing
System*: its three design considerations, the first in two parts. The other four
come from the foreword Doug McIlroy, E. N. Pinson and B. A. Tague wrote for the
Bell System Technical Journal's Unix issue (1978). They're here in hyppuccin's
words, each with what it means here. Thank you, Dennis Ritchie, Ken Thompson,
Doug McIlroy, E. N. Pinson and B. A. Tague.

### Easy to write, test and run

- **Quick to build.** hyppuccin is Vala, bash and config files. `make` builds
  only what changed: the desktop in about 15 seconds, a small tool in 2.
  `rice apply` draws the templates and reloads what's running, so a setting
  needs no building.
- **Tests in seconds.** `./test` takes about 50 seconds. It works on a scratch
  copy, with `rice.toml` as shipped, so it can run after every change and leave
  the desktop it runs on as it was. Your own settings never fail it.
- **Everything runs on its own.** A Settings page opens by itself
  (`rice-settings power`). A bar program prints its state once (`audio`).
  `bard audio net` runs only the watchers it's given.

### At once, while you use it

- **The desktop changes while you use it.** A setting is on screen about a
  second after it's made, with no Apply button and no logging out
  ([Reduce effort](#reduce-effort)). A new theme reaches every app where it is.
  Where an app reads a change only when it starts, like Qt apps, the row says
  so.
- **Long jobs show where they are.** An install or an update shows its step and
  the latest line of the program it runs ([Terminal output](#terminal-output)).
  Nobody waits in silence.
- **Try before you keep.** A new display mode goes back after 15 seconds unless
  you keep it, and the theme maker shows its theme live, while you make it.

### Small on purpose

- **Few values, used everywhere.** Six spacing steps, five text sizes, one
  radius, and a kit where each piece exists once in each toolkit. A limit that
  makes the whole fit together stays, even when one place would like an extra
  size.
- **Few dependencies.** Arch's packages, Vala with GTK, and bash. Nothing it
  needs comes from the AUR. A new package goes into `install.sh`'s list, in a
  group that says what it's for, or with its reason next to it.

### Made on hyppuccin

- **hyppuccin is made on hyppuccin.** The desktop, the ISO and the website are
  written, built and checked on a hyppuccin desktop.
- **What it needs is in it.** `hyppuccin update`, when you run it, brings a new
  version into a running install. `./test` and `rice check` run on any install,
  and on GitHub for every push. A fork works the same way:
  `hyppuccin source` points an install at it.

### One program, one job

- **A program does one job, and does it well.** `setwall.sh` sets the wallpaper,
  `vpncheck.sh` checks the VPN, and `focus.sh` turns focus mode on and off. A command
  with subcommands keeps to one subject: `rice` is the look and the shared
  settings, `hyppuccin` is the desktop's own code (its updates,
  `hyppuccin doctor`, `hyppuccin fetch`, the login screen). Settings is one app,
  with a file for each subject in `settings/pages/`.
- **A new job gets a new program.** It doesn't become an option of an old one
  that happens to be close by. Surfaces work the same way: a new subject gets
  its own drawer or page ([Make it simple](#make-it-simple)).

### Output another program can read

- **Expect another program to read it.** The result goes to stdout, a problem to
  stderr, and the exit status says how it went: `rice check` exits 1 when it
  finds something, `hyppuccin update --check` exits 10 when an update is
  waiting. In a pipe or a log, the output has no colours or icons
  ([Terminal output](#terminal-output)).
- **Say only what's needed.** The result, once, as in
  [Be quiet by default](#be-considerate). The details wait for `--verbose`, or
  the log.
- **Plain text in and out.** Settings live in `rice.toml`, and state in plain
  text files in `~/.local/state/rice/` (`workspace-layouts` has one line per
  entry). Whatever a person might read or edit is text, and nothing depends on
  columns lining up.
- **Arguments first, questions only when they're missing.** Given what it needs,
  a command runs with nobody at the keyboard: `rice theme NAME`,
  `rice wallpaper IMAGE`, `rice set SECTION.KEY VALUE`, and `arch-install.sh`
  takes its answers from the environment. A picker or a question appears only
  when the answer wasn't given, or before something that can't be undone.
  A command's password is always typed, because one kept in the environment or
  in a plain file would leak. The vault keeps yours encrypted, and only a typed
  password opens it. Everything Settings changes is also a file, or a command of
  its own.

### Try it early, rebuild what's clumsy

- **Small steps, tried at once.** A change runs on hyppuccin's own desktop the
  day it's made. It reaches everyone in a fix, or in the update after a round
  ([Development](#development)). When a fix changes something the website says,
  every page that says it changes with it. The news waits for the next round's
  update.
- **Throw away the clumsy part and rebuild it.** Something that works badly is
  rebuilt instead of patched around, and what it replaces leaves in the same
  update. 2.1 rebuilt the shortcut settings as Settings → Shortcuts, and the old
  shortcut list and its settings left with it.
- **Your settings survive a rebuild.** `hyppuccin update` carries them across:
  2.1 moved changed shortcuts from `[keybinds]` to `[shortcuts.desktop]`, by
  name.

### Tools before hand work

- **A job done the same way twice gets a tool.** `tools/make-themes.vala` makes
  48 of the 50 themes from published palettes. The other two were tuned by
  eye. The wallpaper in ten themes' colours comes from `tools/wallpaper.vala`,
  the boot splash from `plymouth/build.vala`, and every shortcut's keys in four
  apps (Hyprland, kitty, tmux and Neovim) from `tools/shortcuts.vala`.
- **A rule a program can check gets a check.** `rice check` finds colours and
  sizes typed in by hand, and the tests (`./test all`) check what else they can:
  subtitles that fit on one line, each app's stock keys, Undo, the updater
  against a stand-in GitHub. What no program can see yet is read against this
  page, by eye.
- **A tool may be thrown away.** One built for a single job, like changing the
  project's own files once, is used, and then deleted. Only the tools worth
  keeping go in `tools/`.


## Values

Every shared value has one home: `rice.toml`, and for colours the theme it
names. `rice apply` writes them into every app, and app configs and kit code
call them by name. A colour or a size typed in by hand won't follow a theme or a
setting, so it's a bug. `rice check` reports a typed colour in any desktop file
but the themes, their palettes, `rice.toml` and `rice` itself. Plain black and
white pass: they make a shade darker or lighter, and light in a picture, and
nothing in the UI is typed in them. It reports a typed size in the files that
draw hyppuccin's own UI: the Vala of the bar's programs, the drawers, the menus,
the notifications, the volume pop-up, Settings, the viewer and Browser, Pango
markup included, and the kit's CSS (`desktop/kit.css.tmpl`). It can't see a
number inside a drawing, or in a template's maths, so those take a read.

```mermaid
flowchart LR
    settings["Settings"] -- saves --> lead
    commands["rice set, rice theme,<br>rice wallpaper"] --> lead
    lead[("rice.toml:<br>every shared value")] --> apply["rice apply,<br>which reloads what's running"]
    apply -- "draws the templates" --> configs["The lock screen, Hyprland,<br>kitty, tmux"]
    apply -- "draws theme.ini and kit.css" --> kit["The kit (kit.vala):<br>the bar, drawers, menus,<br>notifications, the volume pop-up,<br>Settings, the viewer and Browser"]
    apply -- "sets their own theming" --> apps["GTK and Qt apps"]
    check["rice check"] -. "a colour or size typed<br>by hand is a bug" .-> configs
    check -.-> kit
```

### Colour

50 themes, and the same roles in every one. Pick a role for what it
**means**, and every theme stays readable.

| Role | Means |
|---|---|
| `bright` | titles, values, hovered text |
| `fg` | body text |
| `subtle` | secondary text: dates, details |
| `muted` | meta text, placeholders, things that are off or inactive |
| `black_hi` | disabled text; a slider's fill while what it sets is off, muted or paused |
| `accent` | the current choice and the main action: active workspace, chosen pill, switch on, slider fill, today, play, the song that plays, focus; the mug's cup; a program's title in the terminal |
| `accent_hi` | a hovered accent fill (the other layout colours' `*_hi` the same way, on the workspace buttons) |
| `teal` | information: status icons, captions, links, the icon of the item in use |
| `green` | good: charging, done, nothing wrong; the scrolling layout's colour |
| `yellow` | attention: warnings, stale data, a mode that changes the screen is on (night light, keep awake) |
| `red` | error and its text, critical, disconnected (`red_hi`: a critical notification's title, `red_dark`: destructive buttons, `critical_bg`: a critical notification) |
| `magenta` | the master layout's colour, the hyppuccin gradient and the mug's heart (the brand mark) only |
| `crust` | text on an accent fill |
| `field` | text fields |
| `base` | surfaces (as glass) |
| `header` | cards (as glass) and controls |
| `sidebar` | the Settings sidebar (as glass) |
| `hover` | hovered things |
| `surface` | inactive window borders, unfocused panes |
| `selection` | the keyboard-selected row |
| `accent_bg` | selected text, and marked rows (the files picked in Files) |
| `border` / `border_hi` | hairlines, card edges and outlines / hovered edges; tooltip, menu and popover edges |
| `shadow` | the shadow under text that sits on the wallpaper (the lock screen) |

`comment`, `overlay`, `white`, `urgent_bg`, `accent_dim`, `blue`, `cyan`,
`yellow_hi`, `blue_hi` and `cyan_hi` are for terminals, editors and GTK/Qt apps.
hyppuccin's own UI doesn't use them.

**The hyppuccin gradient** runs `magenta → accent → teal`. On the desktop it
lives only on the lock screen (the password ring, the ring round your picture,
the clock and the name) and in the boot splash's wordmark. The website has its
own use for it ([The website](#the-website)). It never shows a state.

**Show one main action per view in accent.**

**Status colours (green, yellow, red) only ever show a status,** with two
exceptions. A workspace button takes its tiling layout's colour. Dwindle is
`accent`, master `magenta` and scrolling `green` (`rice.toml`
`[tiling.colors]`). There it names a layout, never a state. And a confirm pill
fills with `red_dark` while it waits for the second click, because the next one
can't be undone.

#### States

| State | Look |
|---|---|
| hover | `hover` background, `bright` text |
| chosen (the current pick among options) | `accent` fill, `crust` text, bold |
| in use (connected network, playing device) | `teal` icon, `bright` bold title; its row says so once |
| keyboard selection (a menu's row, a list row) | `selection` background, 2px `accent` mark on the left |
| keyboard selection of a tile (the app drawer's grid, the power menu, the wallpaper picker) | `selection` background, 2px `accent` border all round |
| marked (rows picked together, like files in Files) | `accent_bg` background |
| focus (text field) | `accent` border |
| focus (a button, a switch, a slider) | 2px `accent` ring; `crust` on an accent fill |
| off, inactive | `muted` (a slider's fill: `black_hi`) |
| disabled | `black_hi` |

### Type

Two fonts: `font.ui` for everything, and `font.mono` for terminals and for
numbers that change (a slider's value, so it doesn't jiggle). Two places keep
their numbers in `font.ui`. The bar does, like the words beside them, so it
reads as one line. The lock screen's clock does too, because it stands alone,
with nothing beside it to move. Icons are Nerd Font glyphs (see
[Icons](#icons)).

**Five sizes, all worked out from `font.size`**, so one setting scales them
together. Templates use `type.small` … `type.display`, and the drawers and
Settings use `TYPE` and the classes `text-small` … `text-display`.

| Step | Size | At 13 px | For |
|---|---|---|---|
| `small` | size − 1 | 12 | captions, subtitles, hints, times |
| `body` | size | 13 | almost everything |
| `large` | size + 2 | 15 | bar icons, row icons, menu text, a title that leads |
| `title` | size × 1.5 | 20 | page titles, big glyphs (search, player controls) |
| `display` | size × 2 | 26 | the one big value of a drawer (time, temperature, "All good") |

**Two weights:** regular (`font.weight`, 500) and bold (700). Bold marks titles,
values and the chosen item. There's no italic.

**Captions** name a section or a group. They're `small`, bold, `teal`,
UPPERCASE, with 2px letter spacing. They're the only text in all capitals, apart
from those in [Words](#words).

### Space and size

**Six spacing steps** (`[space]`). Every padding, margin and gap in hyppuccin's
own UI is one of them, or worked out from them (below):

| Step | px | For |
|---|---|---|
| `xxs` | 2 | between rows of a list |
| `xs` | 4 | inside compact things: list items, bar buttons; a caption to its card |
| `s` | 8 | between related things (pills in a row, an icon and its text); top and bottom inset of text |
| `m` | 12 | side inset of cards, rows, menus, search fields |
| `l` | 16 | inside a surface (drawer, menu, pop-up); between sections and groups |
| `xl` | 24 | inside a Settings page or the app drawer; between columns |

Two insets cover nearly everything that holds text. **Inset** is `s × m`
(8 × 12 px): cards, rows, tooltips, menu items, the menus' rows. **Compact
inset** is `xs × s` (4 × 8 px): items inside a list. Controls are `control`
high, with a side inset only.

**Sizes** (`[size]`):

| Name | px | For |
|---|---|---|
| `control` | 28 | height of buttons, pills, text fields, dropdowns, Settings nav, calendar cells |
| `row` | 32 | least height of list rows and Settings rows; big glyph buttons |
| `track` | 6 | sliders, meters and progress bars |
| `icon` | 24 | app icons in lists; the glyph column of a row |
| `icon_lg` | 48 | app icons in tiles and notifications |
| `drawer` | 360 | a drawer's width, and a notification's and the notification centre's; a wide drawer (health) is two drawers wide |

Some sizes are worked out from these, and never typed:

- A slider knob is `control / 2`, a switch knob `control − 2 × xs`.
- A menu row's text starts at `m`: the 2 px keyboard-selection mark sits
  inside that inset.
- The bar's buttons stand `xxs` in from its edges, inside its 1px outline, so
  they're `bar.height − 2 − 2 × xxs` high. A workspace button is as wide as
  it's high, and the active one half as wide again.
- The bar is one strip across the top of the screen, from edge to edge, with its
  outline along the bottom. The launcher and the power button are squares at its
  ends, in the screen's corners. The launcher's mug is a glyph-sized picture
  (`type.large`), like the power button's glyph.

Widths that line up with text, such as a column of values, are in em: every
slider in Settings and the volume pop-up is 20 em wide, so they line up, and the
Settings sidebar is 16 em. Glyph icons follow the type steps. The bar's height
(`bar.height`) and the window gaps (`layout`) are settings of their own. What
hangs from the bar sits a window gap (`gaps_out`) from the screen's edge and
below the bar: the drawers, the notifications and the notification centre. The
menus and the terminal pop-ups open in the middle of the screen, and the volume
pop-up near its bottom.

### Shape, lines and glass

- **One radius:** `shape.radius`, on every corner. Four exceptions stand here,
  and the rest are in [Exceptions](#exceptions). 0 where two shapes join: linked
  pills. 0 for the bar, whose corners are the screen's. 0 for windows
  in focus mode, which takes the gaps away too. And fully round for your
  picture on the lock screen, and its password dots.
  Hyprland eases its windows' corners into the straight edges
  (`rounding_power = 3` in `hypr/hyprland.lua`); GTK draws quarter circles.
- **Lines are 1px:** outlines, hairlines and card edges. A text field in focus
  turns its 1px edge `accent`. **Marks are 2px:** selection marks, the focus
  mark of a list row, the focus ring of a button, a switch or a slider, the
  notification urgency stripe, the mark round what a screenshot takes. Window
  borders follow `layout.border_size`.
- **Depth comes from glass.** Floating surfaces sit on the wallpaper in layers:

  | Layer | Look |
  |---|---|
  | surface (drawer, menu, tooltip, pop-up, notification) | `base` at `glass.opacity` + blur + 1px outline (`border` at `shape.border_opacity`; tooltip, menu and popover edges are `border_hi`) |
  | card | `header` at 0.5 + 1px `border` |
  | control | `header`, or `field` for text |
  | hover / chosen | `hover` / `accent` |

  The bar uses `glass.bar`, and notifications use `glass.notifications`. Beyond
  those settings and the 0.5 for cards, there are no other see-through values.
  The only shadow is on text that sits straight on the wallpaper (the lock
  screen), to keep it readable.

### Motion

- **One duration** (`motion.duration`, 0.25 s), ease, for every hover and state
  change.
- Window and workspace animations are Hyprland's own (`hypr/hyprland.lua`), and
  so are the drawers' and menus' (its layer animations). A notification fades in
  and out over the one duration. The lock screen's fades and password dots keep
  hyprlock's own speeds.
- `accessibility.reduce_motion` turns all of it off (the duration becomes 0).
- Nothing moves without a reason. A critical battery blinks, 1 s each way, and
  that's the only loop on the desktop. With reduce motion it doesn't blink: it
  stays filled red.


## Icons

- **Glyphs** come from one set: Material Design in Symbols Nerd Font (U+F0000
  and up), so they share one way of drawing. Never type the character itself.
  Write it as an escape:
  - Vala: `Kit.glyph (0xF0026)`, or its UTF-8 bytes:
    `"\xf3\xb0\x80\xa6"` (Vala's `\u` takes four digits, so it stops at U+FFFF)
  - JSON: `"\udb80\udc26"`
  - shell: `I_WARN=$'\U000F0026'` at the top of the script
  - Lua (Neovim): `"\u{F0026}"`
  - tmux and TOML (starship): `"\U000F0026"`
  - a template that can't take escapes (hyprlock, kitty): `{{ glyph("F033E") }}`

  Material Design has no logo for some programs (Vim, many languages). They get
  a plain glyph that says what they are, such as a document being edited, or
  `{}` with the language's name.

  One meaning, one glyph: reuse the constant that's already there. The ones
  every part shares:

  | Meaning | Glyph |
  |---|---|
  | ok, done | F012C check |
  | warning, needs attention | F0026 alert |
  | error | F0159 close-circle |
  | information, a fact | F02FD information-outline |
  | a step, a row that opens | F0142 chevron-right |
  | hyppuccin itself | F0176 coffee |
  | search | F0349 magnify |

  The weather's sun and moon are pictures of the sky, so night light may use the
  same two for off and on.
- **App icons** come from the Papirus-Crossing theme.


## Words

Few words, and plain ones.

- hyppuccin speaks in one voice, on the website and in every line a program
  prints: short sentences in plain words, with an end that lands. It talks as
  itself, never as "we".
- Sentence case everywhere. Captions are the only text in all capitals, apart
  from the won't-do list's NOT, a key's letter and a name that's spelled that
  way (VPN, USB).
- Keys are written as they are on the keyboard, joined with +:
  Super + Shift + Q.
- A percentage has no space: 80%.
- Labels: one to three words, no full stop. A subtitle fits on one line.
- A tooltip names a button that shows only a glyph or a picture, or gives a
  button's key (Undo: Ctrl + Z). Nothing else has one. The bar's status items
  have none: hovering one slides its text out, and that names it.
- Say what happened and what to do: "Couldn't reach wttr.in. Try again in a
  minute."
- Describe what hyppuccin does, in plain words. No ranking against other
  projects (won't-do #6), and no "first" or "only" claims.


## The kit

Every piece exists once in each toolkit, and is used everywhere. For GTK4 the
kit is `desktop/kit.vala` and its stylesheet, `desktop/kit.css.tmpl`. The design
values (`Theme.TYPE`, `Theme.SIZE`, the spacing steps `xxs` … `xl`) come from
`desktop/theme.ini`, which `rice apply` draws, so every program reads the same
ones. The drawers get the kit through `panel.vala`, and Settings adds its own
pieces on top in `settings/ui.vala`. The menus are built from it too
(`menu.vala`). The bar is styled in `Kit.bar_css ()`, and the notifications in
`Kit.notice_css ()`. Each piece there looks like its twin in the drawers. The
volume pop-up is built from the GTK kit (`osd.vala`). The viewer is a Window
with a Status line under it that names the file, and an Empty state when a file
can't be shown. Browser is a Window too: back, forward, a Text field and its
buttons on top, the page, and a Status line over the page's corner. While a page
loads, a 2px `teal` line grows along the field's bottom edge. Clearing what
sites left can't be undone, so it's a Confirm pill. Notes, Files, Music, Videos
and Logs draw the same pieces in terminal cells (`tools/tui.vala`). Notes' list,
Music's list, Videos' list, Logs' list and each of Files' panes is a Menu.
Music's views are Linked pills beside its search field. A Slider shows where the
song is. A playlist is named in a Text field, in its own row. A pane sits in a
rounded box, `accent` round the one in use and `surface` round the other, as
tmux and Hyprland draw theirs. An empty folder is an Empty state, and a long
copy a Meter. Deleting from the Trash can't be undone, so it's a Confirm pill.
The line above the last is a Status line with Undo, and the last line a Key bar.
F1 opens a Cheatsheet.

| Piece | Use it for | Where | Built from |
|---|---|---|---|
| Surface | anything floating | `.panel` (the drawers, the menus, the notifications, the volume pop-up), bar `tooltip`/`menu` | glass layer, radius, padding `l`; a tooltip has the Inset, the bar's `menu` `xs` around its items |
| Window | an app's window (Settings, the viewer, Browser) | class `root` | `base` as glass, blur, the UI font at `body` |
| Menu | finding something and going there | `menu.vala` (`.panel.menu`) | a surface with a `border_hi` edge and text at `large`, in the middle of the screen: a search field that counts matches, a `muted` line of its own (the power menu's uptime), then rows or tiles |
| Notification | what an app has to tell | `Popups.NoticeBox`, on screen (`popups.vala`) and in the notification centre (`centre.vala`) | a surface on screen, a card in the centre. Its urgency is a 2px mark on the left: `teal`, `border_hi` when it's low, `red` on `critical_bg` when it's critical. A picture or an app icon, a `large` bold title, the text, a meter, its actions as pills. Its close button shows under the pointer. On screen, it puts the notification away, and the centre keeps it |
| Header | the top line of a drawer | `Panel.header` | `teal` glyph, caption, `muted` text on the right |
| Caption | naming a section or group | `Panel.section`, `Ui.group`, `Tui.caption` | see [Type](#type) |
| Card / group | a block that belongs together | `Panel.card`, `Ui.group` | card layer, inset |
| Row / item | one thing: title, subtitle, value or control | `Panel.item`, `Ui.row` | `large` glyph, `body` title, `small` `muted` subtitle, right side; at least `row` high |
| Hero row | the first row of a group, naming what it's about (a card, a connection, the battery, the firewall, you) | `Ui.row`, with `hero` true | a row with a `large` bold `bright` title |
| Needs a package | a feature whose package is missing, in place of its control | `Ui.needs` | a row with a `teal` information glyph; its subtitle names the package |
| List | rows of one kind | `Panel.item_list` | card with `xs` padding, `xxs` between rows, empty state |
| Hero | the one big value of a drawer | `Panel.hero` | `display` bold `bright`, subtitle |
| Key–value | facts | `Panel.kv` | key `muted`, value right-aligned |
| Flat button | a quiet or icon-only action | `Panel.button` | `control` high, fill only on hover |
| Big glyph button | a player's controls | `Panel.button (…, {"flat", "big"})` | `title` glyph, `row` high |
| Main action | the one main action of a view | class `primary` | `accent` fill, `crust` glyph |
| Pill | a choice or an action | `Panel.pill`, `Panel.pill_row` | `control` high, `header` fill, 1px edge; chosen = accent |
| Linked pills | one of a few views or modes, side by side (Settings' sub-pages, the bar's modes, Music's views) | class `linked` around pills, `Tui.linked_pills` | pills joined edge to edge, only the outer corners rounded; chosen = accent |
| Link | a web address or an email to open | `Ui.link_button` | `teal` text; opens in the browser or the mail app |
| Confirm pill | an action that can't be undone, a change to a read-only note | `Ui.confirm_button`, `Tui.Confirm` (Files, Notes) | pill + second click, or the same key again, within 3 s; `red_dark` fill while it waits |
| Keep or revert | a change that could leave the screen unusable (a display mode) | class `confirm` (Settings → Displays) | card with a 1px `yellow` edge and `yellow` text counting down, a Revert pill and Keep as the main action; it goes back by itself after 15 s |
| Undo | putting back what was just changed or deleted | `say (text, …, undo)` of `Ui.message`; `Ui.in_place`; the notification centre (`centre.vala`) | a status line with a flat `small` Undo after the text; Ctrl + Z does the same while it's on screen. A deleted row turns into it, in its place, with Undo on the right where the row's buttons were. It stays until the next change there |
| Slider row | a level you set | `Panel.slider_row`, `Ui.volume_slider`, the volume pop-up (`osd.vala`: a `level` with nothing to drag), `Tui.slider` (Music's time line) | glyph, `track` with `accent` fill (`warm`: `yellow` while night light warms the screen; `dim`: `black_hi` while what it sets is off, muted or paused), `mono` value |
| Switch | on or off | `Panel.switch`, `Ui.toggle` | `accent` when on |
| Meter | a level you read | `Panel.meter`, `Tui.meter` | `track`, `teal` (information) or a status colour |
| Text field | typing | `entry`, `spinbutton`, a menu's search (`.field`), `Tui.search_field` | `control` high, `m` side inset, `field`, 1px `border`, `accent` border on focus |
| Form | fields that make one new thing together (Launcher's "Add your own", Security's "Allow a port") | `Ui.group` with a main action | rows of fields and switches; nothing happens until the main action |
| List row (GtkListBox) | a row you pick with the keyboard | `row` with class `item` | like an item; hover, and keyboard selection as in [States](#states) |
| Tile | one of a few big choices in a grid (the app drawer, the power menu, the wallpaper picker) | `menu.vala` (`gridview`) | an app icon (`icon_lg`), a picture or a `title` glyph, its name under it; a 2px edge, `accent` when chosen by key; the power menu's are controls (`header` fill) |
| Screenshot mark | picking a region or a window to take | `Screenshot.Picker` (`screenshot.vala`) | a see-through layer over every screen, with a 2px `accent` mark round what's picked. It's gone before the picture is taken |
| Dropdown | one of many | `Ui.dropdown`, `Ui.choice` | like a pill; a set width is in em (`em=`) |
| Disclosure | rows shown on request | `Ui.disclosure` | a row with a chevron |
| Drawer in a page | a bar drawer's own view inside Settings (Brightness on Displays, the Night light page) | `Ui.framed`, `Ui.live_page` with `frame` true | the drawer's view as a group; its own header names it, so no caption; its sliders 20 em, at the right |
| Status line | how something went | `Ui.message`, `.note`, `.hint`, `Tui.status_line` | `small`; `green`, `red`, `yellow` or `muted`; hidden while it says nothing |
| Sidebar status line | what Settings itself is doing: applying, switching the theme, a save that failed | `Core.applier`, under Settings' sidebar | `small` `muted`; `red` when something failed |
| Key bar | the keys for what can be done now, in a terminal app | `Tui.key_bar` (Notes, Files, Music, Videos, Logs) | the last line: each key as the Undo piece shows its own, a `subtle` name then the `muted` key, 3 cells apart; only keys that would do something now; All keys F1 at the right end; a click does what the key does |
| Cheatsheet | every key an app has | `Tui.Cheatsheet` (F1 in Notes, Files, Music, Videos and Logs), `cheatsheet.lua` (Neovim) | a `teal` keyboard glyph and a `bright` bold title; cards with a Caption, rows `what it does ··· key`: the words `fg`, the dots `border`, the key `bright` bold |
| Empty state | nothing to show | `Panel.item_list`, `.empty`, `Tui.empty_state` | `muted`, centred |
| Footer | the rare actions of a drawer | `Panel.footer` | flat buttons |
| Picture | cover art, a picture | class `picture` | radius, `header` behind it, a `muted` `display` glyph while empty |
| Page | a Settings page | `Ui.page` | `title` bold `bright`, a one-line subtitle, groups |

**Text classes** style a label without new CSS:

- the sizes: `text-small`, `text-body`, `text-large`, `text-title`,
  `text-display`
- `bold`
- the text colours: `bright`, `subtle`, `muted`, `disabled`, `teal`, `accent`
- `mono` and `icon`
- `chosen` (an accent fill)

The calendar's "today" is `chosen`, and the clock's time is
`text-display bold bright mono`.

**A drawer adds no CSS of its own**, with one exception: the layout of content
only it has (the calendar grid, the forecast columns). Even then, every value
comes from the design values, or is in em.

### Terminal output

`install.sh`, `arch-install.sh`, `hyppuccin`, `./test`, `tools/aur.vala`,
`tools/checkup.vala`, `tools/cleanup.vala`, `plymouth/preview.sh` and the pop-up
scripts in `hypr/scripts/` have the same pieces, in text. For bash they're in
`tools/term.sh`, for Vala in `tools/term.vala`. arch-install.sh keeps a copy,
because it's downloaded and run by itself. `rice` keeps to plain lines, with
`rice:` before a problem on stderr. Settings, `setwall`, the installers and the
updater run it, and each shows its lines its own way. The small tools
(`wallpaper`, `make-themes`, `emoji`, `plymouth-build` and `icon-folders.sh`)
keep to plain lines too, each with its own name before a problem.

- a title in accent, once, with a `muted` note: the version, the folder
- a step: a teal chevron, bold text and a `muted` count (`3/8`). When one
  installer runs another (`arch-install.sh`'s last step runs `install.sh`), the
  inner one's steps are indented under the outer step and counted on their own:
  5/5, then 1/9 … 9/9
- a caption names a group of lines: teal, bold, UPPERCASE ("WHAT'S NEW")
- done: a green check with normal text for what just changed. Many changes of
  one kind are summed up on one line ("Linked 12 configs into ~/.config and 11
  commands into ~/.local/bin"), and `--verbose` lists each. A dry run says what
  it would do ("Would link 12 configs…") with the check and the text `muted`, so
  green marks only what's done
- already so: a green check with `muted` text. What was already in place is
  counted on one line at the end of the step ("21 already in place"), and
  `--verbose` lists it
- the live line: another program (pacman, makepkg, systemctl, `rice apply`) runs
  quietly. One `muted` line shows its latest output, and a result line replaces
  it ("Drew 23 files in oxocarbon"). It moves only when the program prints, so
  it isn't a loop. If the program fails, its last lines follow. A program that
  asks questions, like pacman in a system update (the password, which package to
  pick), runs in full instead
- a question: only where the answer can't be undone later (go ahead with the
  install, update now), or for a setting that wasn't given (`arch-install.sh`'s
  time zone and user: Programs → Arguments first). It lines up under the text
  above it, with the default in brackets, which Enter takes; a yes or no shows
  it in capitals (`[Y/n]`)
- a fact: a teal information circle with normal text, for what a check found
  that asks nothing of you ("Crashes: 1 crash")
- a warning: a yellow alert
- an error: a red close-circle with what happened and what to do, on stderr
- the result: a bold line with a green check and a `muted` note (the version,
  how long it took), then where the log is
- the mug and its facts (`hyppuccin fetch`): the bar's mug in half blocks, its
  cup `accent` and its heart `magenta`, with the facts beside it. You@computer
  on top, in accent and bold, then one fact to a line, its label `muted` and its
  value after it, as in the kit's Key–value. In a pipe the mug and the colours
  stay out, and each fact is a `Label: value` line

Quiet text is `muted`, never ANSI dim, which some terminals don't show. The
installers and the updater also write every line, and the programs' full output,
to a log: `~/.local/state/rice/install-<date>.log`,
`…/rice/update-<date>/output.log` and `/var/log/hyppuccin-install.log`. `aur`
keeps a log of each install, `aur-<date>.log`, and `./test` one of each run,
`test-<date>.log`. The desktop, the notifications and Settings write what goes
wrong to `desktop.log`, `notifications.log` and `settings.log`. A pop-up shows
its result in its window and keeps no log. Colours come from the generated
`hypr/scripts/theme.sh` where the terminal shows them, plain ANSI colours
elsewhere (`muted` is bright black), and none in a log. Icons fall back to plain
marks (`==>`, `ok`, `i`, `!`, `error:`) on the Linux console.


## Exceptions

Apart from what a rule allows itself, and the website's own
([The website](#the-website)), only these places may differ, and each one has
its reason:

- **Own sizes:** a menu's width (each menu has its own), an app window's
  first size, a dialog's size (the password dialog), a picture (cover art,
  notification images, the About logo, your user picture, wallpaper, theme and
  cursor previews) and the power menu's tiles. Each is sized by what it holds.
  Each line carries the words `own size`, which is how `rice check` lets it
  through.
- **Lock screen:** it's seen from further away, so it has its own sizes (the
  128px clock, the 360 × 54 password field). Its clock and wordmark sit on the
  wallpaper, so they carry the only shadow: `shadow` at 0.4, 8px under the clock
  and 4px under the wordmark. It keeps them readable on any picture. Its
  colours, radius and fonts still come from the shared values.
- **Wallpapers and the boot splash** are illustrations, so the UI rules don't
  apply to them. The splash's wave of dots is a loop of its own, while the
  computer starts.
- **Terminal and editor colours** (the text, syntax highlighting, Markdown
  rendering, plugins' own windows) follow the ANSI mapping of each theme and may
  use the roles kept for them ([Colour](#colour)). The terminal's own text size
  is its own. Their frame follows this page:
  - kitty's padding is a window gap, and its split borders are as wide as window
    borders
  - tmux's status line and the starship prompt use the colour meanings and
    Material Design icons
  - tmux's islands and Music's Linked pills end in two half circles (U+E0B6,
    U+E0B4): the radius drawn in terminal cells, as Neovim's is a rounded box
    border. They're a shape, not an icon
  - hyppuccin's own pieces in Neovim, in Notes, in Files, in Music, in Videos
    and in Logs (statusline, dashboard, cheatsheet, pickers, floats, diagnostics
    signs) follow the roles and states, drawn in terminal cells:
    - the radius is a rounded box border (`winborder = "rounded"`)
    - the 2px selection mark is a left quarter block (or the picker's caret)
    - a caption is teal, bold and UPPERCASE
    - the current mode is a chosen pill: an accent fill with crust bold text
    - diagnostics are red for errors, yellow for warnings, and teal for info and
      hints
- **What the viewer shows** is the file's own: a picture as it is (square
  corners, and its first frame when it moves), and a PDF's pages on white
  paper, as they'd print, each with a 1px `border` edge.
- **What Browser shows** is the site's own: its colours, type and shapes. With
  dark websites on, Browser darkens a site that has no dark look, and leaves its
  pictures as they are. The bookmark list, Browser's settings and its Status
  line lie over the site, so they're solid `base`, not glass: a site can be
  white, and their text has to stay readable.
- **Other people's apps** (Firefox, Qt and GTK apps) get colours, fonts and
  sizes through their own theming. Their layout is their own.


## Building something new

1. **Check it against [the won't-do list](#what-hyppuccin-wont-do).** If it
   breaks one, it doesn't get built.
2. **Pick the surface** by its job: bar, drawer, Settings, a menu, a terminal
   app, the viewer or Browser, or none at all when a command will do
   ([Programs](#programs)).
3. **Write its program by [the rules for programs](#programs):** one job, output
   another program can read, arguments before questions.
4. **Build it from kit pieces.**
5. **Missing a piece?** Add it to the kit and to the table above first, then use
   it. A new look needs hyppuccin's yes before it goes in.
6. **Use only named values:** colour roles and the shared values in `rice.toml`.
   `rice check` must pass.
7. **Keep the words short,** in sentence case.
8. **Check it:** a screenshot in one dark and one light theme, at the normal
   text size and a larger one (Settings → Accessibility).
9. **Run the tests:** `./test` (about 50 seconds) after any change must pass;
   `./test all` (under two minutes) after a change to Settings or
   `hyppuccin update`. A new kit piece or Settings feature gets its checks in
   `tests/` (see `./test --help`).


## The website

hyppuccin.org (its source lives outside this repository) follows the same
principles, colour meanings, icons and words, with the values set for a page you
read instead of a panel you glance at. They're at the top of
`web/assets/css/site.css`, and a new size is one of them. The ones typed by
hand are in [the last section](#where-hyppuccin-doesnt-follow-this-yet):

| Value | Website | Like the desktop's |
|---|---|---|
| spacing | `--sp-xxs` … `--sp-xl`: 2, 4, 8, 12, 16, 24 px; page sections `--sp-2xl` … `--sp-5xl`: 32, 48, 64, 96 | `[space]` |
| text | `--t-small` 14, `--t-body` 15, `--t-large` 17 (reading text), `--t-title` 22, `--t-display` 30 | the same formula on a 15 px size |
| headings that grow | `clamp(one step, vw, the next)`; display grows up to 45 px | — |
| controls | `--control-sm` 32 (chips), `--control` 40 (fields, icon buttons), `--control-lg` 48 (buttons) | `[size]` |
| corners | `--r`: 8 px; dots are round, and thin bars have smaller corners | `shape.radius` |
| motion | `--motion`: 0.25 s, for every hover; entrances and loops have their own | `motion.duration` |
| glass | surfaces `base` at 70%, cards `header` at 50%, blur 12 px (10 px on a screenshot's caption and behind an opened one); the nav `base` at 90% | `[glass]` |

The current page in the nav is the chosen state (accent fill). Icons that carry
information are teal, and values are `bright`.

**The website's own exceptions.** The desktop is used all day, so it stays
quiet. The website is visited, so it has a face of its own:

- **The offset second card:** cards, buttons and title text sit on an offset
  copy of themselves, each in its own hue. The yellow rule under the nav and
  above the footer goes with it.
- **The tilted ticker strips, the drifting aurora glow and the scroll-in
  entrances.** For a visitor who asks for reduced motion, they all stand still.
- **UPPERCASE** section titles, nav and buttons, and the shell prompts in front
  of them (`>`, `//`, `./`).
- **The hyppuccin gradient** on a word of each page's title, the glow behind
  the desktop mock, and a few lines and bars.
- **The hyppuccin wordmark** in the hero is as large as the screen allows, and
  the desktop mock in the hero keeps the desktop's own sizes and colours, so it
  shows the desktop as it is.
- **Text fields on phones are 16 px**, or iOS zooms into them.

**The website follows the rule at the top and the won't-do list too.** For a
page, that means:

- **Leave the design alone (the rule).** New content goes into what's already
  there, like a sentence or a FAQ answer. Anything that would look new needs
  hyppuccin's yes first.
- **Be easy to find (5).** The website's build writes what search engines and AI
  tools read, and its README explains how. Nothing on the site asks anyone to
  recommend hyppuccin.
- **Don't rank (6).** Other distros are mentioned to thank them, to point people
  to them, as the donate panel does, or in the homepage's jokes, where every
  distro ties. Arch is mentioned as what hyppuccin is built on.
- **Keep the homepage's metrics dashboard true (10).** It promises no trackers,
  analytics, cookies or third-party requests, so fonts and icons come from the
  site itself. Anything that needs an outside request stays out.
- **Keep it current (10).** When the desktop changes, every page that says
  something about it changes in the same update. The news waits for the next
  round's update.


## Where hyppuccin doesn't follow this yet

A difference found goes here until it's fixed. The desktop was last read against
this page on 2026-12-24 (the refactor's ninth stage) and the website on
2026-12-04. Lines added since were checked as they went in. The page itself was
read on 2026-12-24, for what it says twice, or in a circle. What was found is
fixed, apart from:

- **This page, against the website:** links are `accent` there and `teal` on the
  desktop. The manual uses italic. The mug's steam and the wave of dots loop.
  Some sizes in the stylesheet are typed by hand. The "vs." table's mug row
  isn't a tie.
