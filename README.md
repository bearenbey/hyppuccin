<div align="center">

# 🌸 hyppuccin

**A frosted Hyprland desktop for Arch Linux. It starts in Catppuccin Mocha, with 49 more themes and a theme maker. And one file, `rice.toml`, sets the look of every app.**

<a href="https://hypr.land"><img src="https://img.shields.io/badge/Hyprland-Lua_config-89b4fa?style=for-the-badge&labelColor=1e1e2e&logo=hyprland&logoColor=89b4fa" alt="Hyprland"></a>
<a href="https://catppuccin.com"><img src="https://img.shields.io/badge/Catppuccin-Mocha-cba6f7?style=for-the-badge&labelColor=1e1e2e&logo=catppuccin&logoColor=cba6f7" alt="Catppuccin Mocha"></a>
<a href="https://archlinux.org"><img src="https://img.shields.io/badge/Arch-Linux-94e2d5?style=for-the-badge&labelColor=1e1e2e&logo=archlinux&logoColor=94e2d5" alt="Arch Linux"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-a6e3a1?style=for-the-badge&labelColor=1e1e2e" alt="MIT License"></a>

<br><br>

<img src="screenshots/desktop.png" alt="hyppuccin desktop: neovim editing rice.toml, hyppuccin doctor and the clock drawer" width="100%">

<br>

<img src="https://img.shields.io/badge/%20-f5e0dc?style=flat-square" alt="rosewater">
<img src="https://img.shields.io/badge/%20-f2cdcd?style=flat-square" alt="flamingo">
<img src="https://img.shields.io/badge/%20-f5c2e7?style=flat-square" alt="pink">
<img src="https://img.shields.io/badge/%20-cba6f7?style=flat-square" alt="mauve">
<img src="https://img.shields.io/badge/%20-f38ba8?style=flat-square" alt="red">
<img src="https://img.shields.io/badge/%20-eba0ac?style=flat-square" alt="maroon">
<img src="https://img.shields.io/badge/%20-fab387?style=flat-square" alt="peach">
<img src="https://img.shields.io/badge/%20-f9e2af?style=flat-square" alt="yellow">
<img src="https://img.shields.io/badge/%20-a6e3a1?style=flat-square" alt="green">
<img src="https://img.shields.io/badge/%20-94e2d5?style=flat-square" alt="teal">
<img src="https://img.shields.io/badge/%20-89dceb?style=flat-square" alt="sky">
<img src="https://img.shields.io/badge/%20-74c7ec?style=flat-square" alt="sapphire">
<img src="https://img.shields.io/badge/%20-89b4fa?style=flat-square" alt="blue">
<img src="https://img.shields.io/badge/%20-b4befe?style=flat-square" alt="lavender">

[Features](#-features) • [Themes](#-themes) • [Wallpapers](#%EF%B8%8F-wallpapers) • [Install](#-install) • [Update](#-updating) • [Keybindings](#%EF%B8%8F-keybindings) • [Settings](#%EF%B8%8F-settings) • [Customise](#-make-it-yours) • [Forks](#-forks-and-spins) • [How it works](#-how-it-fits-together)

</div>

---

## ✨ Features

- 🧊 **Frosted glass.** The bar, drawers, menus, notifications, volume pop-up and kitty are see-through, with Hyprland's blur behind them.
- 🎨 **Themed from one file.** Change `rice.toml`, or switch themes with `rice theme NAME`, and every app follows: Hyprland, the bar, the menus, the notifications, kitty, tmux, fish, starship, Neovim, btop, GTK 3/4, Qt, hyprlock and the boot splash.
- 🧭 **One design language.** [`DESIGN.md`](DESIGN.md) sets the principles, the rules for programs, the values (six spacing steps, five text sizes, colours by what they mean, one icon set) and the kit every part is built from. Change `font.size`, and every text size follows. `rice check` catches a size or a colour typed in by hand.
- 📝 **A Neovim that matches.** hyppuccin's own setup (`nvim/`): a dashboard with the mug, a statusline and a cheatsheet. It follows the desktop's theme live.
- 🗃️ **Its own apps, in the terminal.** Files finds, copies and moves in two panes, and Undo takes a step back. Notes writes Markdown in `~/Notes`. Music plays your songs and playlists, Videos lists your films and opens them in mpv, and Logs shows what hyppuccin wrote down. All five follow the theme.
- 🏞️ **A viewer.** It opens pictures and PDFs.
- 🌐 **Browser.** A small one, for looking something up and reading it. One field on top, bookmarks, ads kept out with uBlock Origin's lists, and a button for dark or light websites. It sits beside the browser you use.
- 📂 **They open your files.** Folders open in Files, songs in Music, films in Videos, pictures in the viewer. Until you choose another app in Settings → Default apps.
- 📦 **`aur NAME`.** Installs a package from the AUR. `aur` alone lists the ones you have, and what's newer.
- 🐟 **fish, starship and tmux in the same look.** fish is the shell, with a starship prompt (time, folder, git, the project's language). tmux gets an island status bar and btop a theme of its own.
- 🪟 **Three tiling layouts per workspace.** Switch between **dwindle**, **master** and **scrolling** with one click on the bar. Each layout has its own colour.
- 🗂️ **Click-to-open drawers.** Wi-Fi, Bluetooth, audio, media, battery, brightness, night light, weather, clock, updates and system health, all built in GTK4.
- 🔐 **A vault.** The safe in the bar holds your passwords for websites and your documents, encrypted with [gocryptfs](https://github.com/rfjakob/gocryptfs) in `~/Documents/Vault`. Click a website, and its password is on the clipboard for 30 seconds. Documents move in, and out again. It locks with the screen. Without its password nobody can open it, so keep it well.
- 🔒 **A hyppuccin lock screen that doubles as the login screen.** The bar's mug, a heart rising from it, over a clock in mauve, pink and teal, with a gradient-bordered password field. greetd logs you straight into it, so you type your password only once.
- 🌙 **Themed from power-on.** A Plymouth boot splash with a steaming hyppuccin mug and a rainbow wave of dots.
- ⚙️ **A settings app.** The tune icon in the bar opens one page each for appearance, a theme maker, the bar, launcher apps, default apps, shortcuts, input devices, accessibility, weather, displays, power, night light, sound, Wi-Fi and Bluetooth. Changes are saved to `rice.toml` and applied right away.
- 🔄 **Updates that keep your settings.** `hyppuccin update` brings in what's new here and merges it with your own changes: every setting you changed stays yours, and your theme is redrawn afterwards.
- 🩺 **`hyppuccin doctor`.** Checks themes, drawers, scripts and config paths in one go.
- ☕ **`hyppuccin fetch`.** The mug, with your desktop and your computer beside it. Piped, it's plain text, ready for an issue.
- 🧹 **Home cleanup.** Settings finds what removed apps left in your home folder. One click moves an app's leftovers to the Trash, and Undo brings them back.
- 🩺 **Health check.** Settings reads how the computer is doing, with no password: the drives, the filesystems, failed services, crashes, updates and the battery. Whatever needs a look says what to do.
- 🖼️ **The hyppuccin wallpaper in ten themes' colours.** Digital rain over a glowing grid floor, in 4K, drawn by `bin/wallpaper`, which can draw it in any theme's colours (`--theme NAME`).
- 🎀 **50 themes, 25 dark and 25 light.** Catppuccin, Tokyo Night, Dracula, Gruvbox, Everforest, Solarized, Monokai Pro, Ayu, Material, Cyberdream, Synthwave '84 and more. Light themes switch GTK, Qt and the icon set to light too.
- ⌨️ **Each app's own keys.** Hyprland, kitty, tmux and Neovim keep the keys they came with, each doing its own job, and hyppuccin adds only three. Settings → Shortcuts changes any key of the desktop, kitty or tmux, and gives Neovim's commands keys of your own: click one, then press the new keys. A combo that's taken is caught before it clashes.
- 🧪 **A theme maker.** Pick ten colours in Settings, watch a live preview, save. Every other shade is mixed for you, the same way the bundled themes are made.
- 🪶 **Few programs.** The bar, its drawers, the menus and the volume pop-up are one program, and the notifications are another. Both are written in Vala. The 4K wallpaper is kept in memory at your screen's size.

<p align="center"><img src="screenshots/apps.png" alt="hyppuccin's own apps in three terminals: Files with two panes, a note about coffee in Notes, and Music playing a song" width="100%"><br><sub>Files, Notes and Music.</sub></p>

<p align="center"><img src="screenshots/lockscreen.png" alt="The hyppuccin lock screen: the bar's mug over the clock, the date and the password field" width="100%"><br><sub>The lock screen, which is also the login screen.</sub></p>

## 🌈 Themes

50 themes, 25 dark and 25 light, picked for their colours.

| Family | Dark | Light |
|---|---|---|
| Catppuccin | Mocha *(default)* | Latte |
| Tokyo Night | Night | Day |
| Dracula | Dracula | Alucard |
| Gruvbox | Dark | Light |
| Everforest | Dark | Light |
| Solarized / Selenized | Solarized Dark | Solarized Light · Selenized Light · Selenized White |
| Material | Darker | Lighter |
| Edge | Dark | Light |
| Monokai Pro | Pro | Pro Light |
| Night Owl | Night Owl | Light Owl |
| Bluloco | Dark | Light |
| Ayu | Dark | Light |
| Vivid | Cyberdream · Synthwave '84 · Shades of Purple · Cobalt2 · Andromeda · Aura · Panda · Snazzy · Hardhacker | |
| Calm | Kanagawa · Gotham · Horizon · Oxocarbon | Rosé Pine Dawn · Dayfox · Flexoki Light |
| Editors | | One Light · GitHub Light · Light+ · PaperColor Light · Modus Operandi · Spacemacs Light |
| Atelier | | Dune Light · Lakeside Light |

**Missing one you had?** hyppuccin came with 125 themes before 3.01. The one you use stays: `rice` brings it back from the copy the update kept. So does `rice theme NAME`, for any other.

Switch in **Settings → Appearance** or with `rice theme NAME` (`rice theme` lists them). A theme file that says `variant = "light"` also sets the GTK/Qt colour scheme to light, and makes the icons inherit Papirus instead of Papirus-Dark. Switching back to a dark theme undoes it.

**Make your own** in **Settings → Appearance → Theme maker**: start from any theme, pick a background, text, accent and seven hues, and the preview shows the bar, a window, every text level, selections, buttons and the terminal colours as you go. It warns when text gets hard to read, decides dark or light from the background, and saves `themes/<name>.toml`. It only ever replaces or deletes the themes it made itself.

## 🖼️ Wallpapers

The hyppuccin wallpaper, digital rain over a glowing grid floor, ships in `wallpapers/` in ten themes' colours, in 4K. `install.sh` copies them into `~/Pictures/wallpapers`, so `Super` + `W` offers them right away. The default is the Catppuccin Mocha one.

<table>
<tr>
<td width="50%"><img src="screenshots/wallpapers/catppuccin-mocha.jpg" alt="the hyppuccin wallpaper in Catppuccin Mocha"><br><b>Catppuccin Mocha</b> (the default)</td>
<td width="50%"><img src="screenshots/wallpapers/dracula.jpg" alt="the hyppuccin wallpaper in Dracula"><br><b>Dracula</b></td>
</tr>
<tr>
<td width="50%"><img src="screenshots/wallpapers/edge-dark.jpg" alt="the hyppuccin wallpaper in Edge Dark"><br><b>Edge Dark</b></td>
<td width="50%"><img src="screenshots/wallpapers/solarized-dark.jpg" alt="the hyppuccin wallpaper in Solarized Dark"><br><b>Solarized Dark</b></td>
</tr>
<tr>
<td width="50%"><img src="screenshots/wallpapers/everforest-dark.jpg" alt="the hyppuccin wallpaper in Everforest Dark"><br><b>Everforest Dark</b></td>
<td width="50%"><img src="screenshots/wallpapers/gotham.jpg" alt="the hyppuccin wallpaper in Gotham"><br><b>Gotham</b></td>
</tr>
<tr>
<td width="50%"><img src="screenshots/wallpapers/gruvbox-dark.jpg" alt="the hyppuccin wallpaper in Gruvbox Dark"><br><b>Gruvbox Dark</b></td>
<td width="50%"><img src="screenshots/wallpapers/kanagawa.jpg" alt="the hyppuccin wallpaper in Kanagawa"><br><b>Kanagawa</b></td>
</tr>
<tr>
<td width="50%"><img src="screenshots/wallpapers/material-darker.jpg" alt="the hyppuccin wallpaper in Material Darker"><br><b>Material Darker</b></td>
<td width="50%"><img src="screenshots/wallpapers/tokyonight-night.jpg" alt="the hyppuccin wallpaper in Tokyo Night (night)"><br><b>Tokyo Night (night)</b></td>
</tr>
</table>

It's drawn as SVG and rendered with `rsvg-convert`, with the colours of the active theme, or of any theme you name. Draw it again after switching themes, or for another size:

```sh
bin/wallpaper --hacker-clean                     # in the active theme's colours
bin/wallpaper --hacker-clean --theme aura        # in another theme's, without switching to it
bin/wallpaper --hacker-clean out.png 2560 1440   # any file name and size
```

The tool can draw a few other scenes too (`--hacker` with a terminal breaking into the mainframe, `--space`, `--lofi`, and the plain steam one without a flag). They don't ship as files.

By default each one is written to `~/Pictures/wallpapers/hyppuccin[-style]-<theme>-4k.png`. hyprpaper and hyprlock load a copy scaled to your biggest monitor (cached in `~/.cache/rice/wallpaper/`, made by `rice apply`), so a 4K image costs 8 MB of memory on a 1080p screen instead of 33 MB. Run `rice apply` after connecting a bigger screen.

## 📦 Install

> [!NOTE]
> Made for **Arch Linux**. Run the installer as often as you like: it only does what isn't done yet. Anything it replaces is backed up to `~/.local/state/rice-install-backup-<date>/`.

### 💿 From a fresh Arch ISO

Boot the Arch ISO, connect to the internet, partition and mount your disk at `/mnt` (the ESP at `/mnt/boot` on UEFI), then:

```sh
pacstrap -K /mnt base
genfstab -U /mnt >> /mnt/etc/fstab
arch-chroot /mnt
curl -fsSLO https://raw.githubusercontent.com/bearenbey/hyppuccin/main/arch-install.sh
bash arch-install.sh
```

`arch-install.sh` asks for your time zone, locale, keymap, hostname, username and passwords. It then does the rest of the Arch install guide and the hyppuccin install in one go:

- 🕰️ **System:** time zone, locale, console keymap and hostname.
- 📦 **Packages:** the kernel and firmware (if `pacstrap` didn't add them), CPU microcode, and the GPU driver for what `lspci` finds: Mesa for AMD and Intel, NVIDIA's open driver (`nvidia-open-dkms`) for GeForce 16 / RTX 20 and newer. Older NVIDIA cards stay on Mesa, with a note about the legacy driver.
- 👤 **Users:** your user with `sudo` through the `wheel` group. Root stays locked unless you ask for a password.
- 🥾 **Boot loader:** systemd-boot on UEFI, GRUB on BIOS. LUKS, LVM and btrfs subvolume roots are detected, and the initramfs hooks and kernel options are set to match.
- 🌸 **hyppuccin:** clones this repo into `~/.hyppuccin` and runs `install.sh` as you (in `--chroot` mode, so it needs no running session).

Then `exit`, `umount -R /mnt` and `reboot`. Every step checks first and skips what's done, so it's safe to run again. `bash arch-install.sh --dry-run` shows what it would do, and `--help` lists the variables that preset the answers.

> [!IMPORTANT]
> hyppuccin logs you in before the lock screen asks for your password, so **encrypt your root partition** (LUKS) when you partition. `arch-install.sh` sets up the unlock prompt for you.

### 🧩 On an existing Arch install

```sh
git clone https://github.com/bearenbey/hyppuccin.git ~/.hyppuccin
cd ~/.hyppuccin
./install.sh --dry-run   # 👀 see what it would do
./install.sh             # 🚀 do it, then reboot
```

It installs what the desktop needs: Hyprland, what the bar, the drawers, the menus and the apps need, kitty, fonts and icons, and greetd. It builds hyppuccin's programs with `make`, links the configs into `~/.config` (symlinks, so the project folder is the single copy of every config), writes the GTK/Qt settings and makes the icon theme. It then runs `rice apply` and enables NetworkManager, Bluetooth and the login screen.

Where hyppuccin 2 was, it also removes the programs the desktop doesn't use any more. One with a config of your own stays, and so does one that another app needs. On a first install, nothing is removed.

It also copies the hyppuccin wallpapers into `~/Pictures/wallpapers`, without overwriting anything already there. Add `--with-printing` for printing (CUPS, plus avahi to find network printers); Settings shows a Printing page once it's installed. If your shell is bash, it switches you to fish with the hyppuccin prompt. A shell you chose yourself stays. Your other apps, your drivers and your own wallpapers stay as they are.

It's quiet while it works: what's already in place is counted on one line per step, the config links it makes are summed up on one line, and pacman's output passes by on a single line. `--verbose` shows all of it, and everything it printed is kept in `~/.local/state/rice/install-<date>.log`.

## 🔄 Updating

```sh
hyppuccin update --check     # 👀 anything new?
hyppuccin update --dry-run   # what it would change, file by file
hyppuccin update             # 🚀 get it
```

`hyppuccin update` brings in what's new in this repo (fixes, features, themes) without touching your settings, builds the programs again when their code changed, then runs `rice apply`:

- ⚙️ **Your settings stay.** Every value you changed in `rice.toml`, by hand or in Settings, keeps your value. Settings you never changed follow the new defaults, and new settings arrive with theirs. A setting that was dropped is listed as gone.
- ✏️ **Your edits are merged.** A file you changed (say `hypr/hyprland.lua` or `desktop/apps.txt`) is merged with the new version. Where you and hyppuccin changed the same lines, your file stays as it is and the new one is set aside for you.
- 🎨 **Your theme stays.** The generated files (everything rendered from a `*.tmpl`) and the boot splash images are never merged: they're redrawn from your theme.
- 📁 **Your own files are left alone** (themes you made, notes), and a file you deleted stays deleted.
- 💾 **Nothing is lost.** What it rewrites is saved first, in `~/.local/state/rice/update-<date>/`: `yours/` holds your versions, `hyppuccin/` the new versions you didn't get, and `output.log` everything it printed.

When an update changes `install.sh`, the login screen or the boot splash, it ends with the command to run in a terminal (those need `sudo`). It works in any clone of this repo, shallow ones included. If you make commits of your own, it leaves the merge to you: `git pull --rebase --autostash`.

Updates come from the repository you installed from. `hyppuccin source` says which one, and can switch you to a fork or a spin (see [Forks and spins](#-forks-and-spins)).

> [!IMPORTANT]
> **Coming from 2.32 or older?** hyppuccin's programs are written in Vala now, and the first time they have to be built. The old updater can't do that: it brings the new files in, keeps your settings, and ends with an error and a command. Run that command before you log out:
> ```sh
> ~/.hyppuccin/install.sh
> ```
> It installs what's missing, removes what the old desktop used, builds the programs and draws your theme. Then reboot. The next updates build by themselves.

> [!NOTE]
> **On 1.82 or older, and `hyppuccin update` says this clone has commits of your own?** In December 2026 every commit message in this repository was rewritten, and the updater before 1.83 doesn't recognise the history under its new messages. **Installed before `hyppuccin update` existed?** Either way, fetch the new updater once, from your hyppuccin folder:
> ```sh
> git fetch
> git restore --source=5d70e07 -- hyppuccin tools/leadfile.py tools/term.py tools/source.py   # 2.32's
> ./hyppuccin update
> ```
> Then run `install.sh`, as above. From then on `hyppuccin update` works as usual. Don't follow the `git pull --rebase` hint the old updater prints: on the ISO's shallow copy it stops halfway with conflicts (undo it with `git rebase --abort`).

## ⌨️ Keybindings

Every key belongs to its app. The desktop has the keys of Hyprland's example config (`Super` + `C` closes a window), and kitty, tmux and Neovim keep their own (Neovim's leader is `\`). hyppuccin adds three. Everything else it brings opens from the bar or the app drawer, and **Settings → Shortcuts** lists it with no key, for anyone who wants one (fullscreen, moving windows, the screenshots…): click a shortcut, then press the new keys. Its Neovim page lists hyppuccin's commands and the plugins' (`:Dashboard`, `:Themes`, `:Telescope find_files`…) with no key too. `rice.toml` holds them by name (`[shortcuts.desktop]`, `[shortcuts.kitty]`, `[shortcuts.tmux]`, `[shortcuts.nvim]`). In Neovim, `:Cheatsheet` lists its keys worth knowing and hyppuccin's commands.

<table>
<tr><td valign="top">

| 🚀 Apps & session | |
|---|---|
| `Super` + `Q` | Terminal (kitty) |
| `Super` + `R` | App drawer |
| `Super` + `E` | File manager (Files, or the one you choose in Default apps) |
| `Super` + `M` | Log out (asks first) |

| ☕ hyppuccin's three | |
|---|---|
| `Super` + `W` | Wallpaper picker |
| `Super` + `D` | VPN + DNS leak check |
| `Super` + `Alt` + `S` | Screen reader on / off |

| 🧰 In the app drawer | |
|---|---|
| Region, Window, Full screenshot | Saved to `~/Pictures/Screenshots` and copied |
| Clipboard history, Emoji, Calculator | Copy what you pick |
| Quick note | A floating Notes, into `quicknotes.md` |
| Files, Notes, Music, Videos, Logs | hyppuccin's own apps, in the terminal |
| Focus mode | Hides the bar and the gaps, and silences notifications |

</td><td valign="top">

| 🪟 Windows & workspaces | |
|---|---|
| `Super` + `C` | Close window |
| `Super` + `V` | Float / tile |
| `Super` + `P` | Pseudo-tile |
| `Super` + `J` | Toggle split |
| `Super` + `←↑↓→` | Focus |
| `Super` + left / right drag | Move / resize |
| `Super` + `1`–`0` | Go to workspace |
| `Super` + `Shift` + `1`–`0` | Move window to workspace |
| `Super` + scroll | Next / previous workspace with windows |
| `Super` + `S` | Scratchpad |
| `Super` + `Shift` + `S` | Move window to the scratchpad |

| 🔊 Media keys | |
|---|---|
| Volume keys, mic key | Volume up / down, mute |
| Media keys | Play / pause, next, previous |
| Brightness keys | Screen brightness |

</td></tr>
</table>

## ⚙️ Settings

The tune icon in the bar opens it, and so does **Settings** in the app drawer. The sidebar has a tab for each area. A tab with more than one page switches between them with the pills at the top, and remembers the one you used last.

<table>
<tr>
<td><img src="screenshots/settings/appearance.png" alt="Settings: Appearance"></td>
<td><img src="screenshots/settings/thememaker.png" alt="Settings: Appearance › Theme maker"></td>
</tr>
<tr>
<td><img src="screenshots/settings/bar.png" alt="Settings: Desktop › Bar"></td>
<td><img src="screenshots/settings/shortcuts.png" alt="Settings: Shortcuts › Desktop"></td>
</tr>
<tr>
<td><img src="screenshots/settings/input.png" alt="Settings: Input devices"></td>
<td><img src="screenshots/settings/power.png" alt="Settings: Power"></td>
</tr>
<tr>
<td><img src="screenshots/settings/repos.png" alt="Settings: System › Repositories"></td>
<td><img src="screenshots/settings/about.png" alt="Settings: About"></td>
</tr>
</table>

| Tab › page | What you can change |
|---|---|
| 🎨 **Appearance** › Look | Colour theme (a searchable list), wallpaper, interface and monospace fonts, text size for GTK apps, Qt apps and kitty (px), corner radius, gaps, window border, glass opacity (the bar's on its own) and blur |
| 🎨 **Appearance** › Theme maker | A new theme from ten colours, with a live preview and contrast warnings; save it, use it, or delete your own |
| 🧩 **Desktop** › Bar | Height, text size, 24-hour clock and seconds, the clock drawer's second clock (any time zone, and its name). Each status icon can **Show**, wait **Behind ‹** (a button that slides them out when clicked) or **Hide** |
| 🧩 **Desktop** › Launcher | Which installed apps the app drawer shows, plus your own entries for any command. The drawer's order: most used first, A to Z, or your own (arranged with arrows or by typing an app's place) |
| 🧩 **Desktop** › Weather | City (checked before it's used) and units, °C/km/h or °F/mph |
| 📎 **Default apps** | Which app opens links, mail, folders, text, pictures, PDFs, video and music, and where your music and videos are |
| ⌨️ **Shortcuts** › Desktop, kitty, tmux, Neovim | Every shortcut of each, by name, at the app's own keys, searchable; hyppuccin's other actions are there with no key, and so are its Neovim commands and the plugins'. Click one and press the new keys; Esc cancels, Backspace turns it off. A combo that's already taken offers to take it over. In kitty and Neovim keys can follow one another (`Ctrl` + `Shift` + `P` `F`, `\` `n`). Saved in `rice.toml` `[shortcuts.*]` |
| 🖱️ **Input devices** | Keyboard layouts (any layout or variant, a shortcut to switch between them), what Caps Lock does, key repeat, Num Lock; pointer speed, acceleration, left-handed, natural scrolling for all mice, and **Your mice**: each mouse you've moved can have its own speed and acceleration (RGB pads, docks and stands that only say they're mice stay out of the way); touchpad tap to click, natural scrolling, ignore while typing, scroll speed; the **cursor theme**, previewed |
| ♿ **Accessibility** | Text size (80–200 %: hyppuccin's own text and the GTK, Qt and kitty sizes), cursor size, reduce motion; the Orca screen reader (`Super` + `Alt` + `S` turns it on and off anywhere) and the squeekboard on-screen keyboard (a missing one says which package it needs), started at login when on |
| 🖥️ **Displays** › Screens | What's connected, and why the laptop screen is on or off; a new screen is marked as new. **Detect displays** looks again and wakes every screen. The main display (where workspaces 1–10 open) and whether the laptop screen stays on next to an external one. Resolution, refresh rate, scale, adaptive sync and colour profile per monitor: they follow that monitor to any port, and revert after 15 s unless you press **Keep**. Screens set up before that aren't plugged in now, with **Forget**. Brightness of the screen in use: an external one over DDC/CI (found by itself), or the laptop backlight; the brightness keys work too, and idle dimming follows the same screen. Plugging a screen in or out also shows a notification with a **Display settings** button |
| 🖥️ **Displays** › Graphics | Your graphics card, NVIDIA, AMD or Intel (each one on a hybrid laptop): which one runs the desktop; load, video memory, temperature, power and clock while it's awake; driver, VBIOS, PCIe. Hardware video decoding on NVIDIA's driver, NVIDIA Dynamic Boost, and nvtop to watch it live when it's installed. NVIDIA's environment variables are only set when an NVIDIA card runs the desktop |
| 🖥️ **Displays** › Night light · 🔊 **Sound** · 📶 **Network** › Wi-Fi & VPN, Bluetooth | The same controls as the bar's drawers, as full pages |
| 🔋 **Power** | Power mode, battery health, keep awake, idle timers (dim, lock, screens off), suspend (off unless you turn it on) and lock / suspend / log out / reboot / shut down |
| ⚙️ **System** › Security | The firewall (ufw): on or off, incoming and outgoing defaults, logging, your rules with **Remove**, and **Allow a port** from anywhere or only your local network. The antivirus (ClamAV): signature versions and age, **Update now**, automatic updates, the scanner daemon, and scanning a folder (nothing is deleted). Changes ask for your password in a terminal window; without ufw or ClamAV it says which package is needed |
| ⚙️ **System** › Repositories | Where pacman gets packages: the repositories that are on, in the order pacman looks in them, with how many packages each has and how many you installed; and the ones that are off (testing, multilib, any you turned off). Switch one on or off: you see exactly what changes in `/etc/pacman.conf` (and which installed packages would stop getting updates), then it asks for your password, and only writes the file if nothing else changed it meanwhile. core and extra stay on; the testing repositories go on and off together. Nothing is downloaded or installed: a repository you turn on loads with your next update. The mirror list and `pacman.conf` itself can be edited by hand from the same page |
| ⚙️ **System** › Home cleanup | What removed apps left in your home folder (`~/.config`, `~/.cache`, `~/.local/share`, `~/.local/state`, the dotfiles, and `~/.var/app` for Flatpaks), app by app, with the day it went and how much room it takes. Only what has a removed app's name counts, and only when nothing installed goes by that name: no package, no command, no app in the app drawer. **Move to Trash** takes an app's leftovers to the Trash, and **Undo** puts them back. `bin/cleanup` lists the same in a terminal |
| ⚙️ **System** › Health check | How the computer and its system are doing, read with no password: each drive's own health report (through udisks2), how full each filesystem is and when btrfs last verified it (**Verify** runs the scrub), failed services, hardware errors, the errors logged this boot and the crashes of the last 7 days; the updates the bar found, packages nothing needs, config files left to merge (`.pacnew`) and firmware updates (fwupd); the battery's health. Whatever needs a look says what to do. `bin/checkup` says the same in a terminal |
| ⚙️ **System** › Printing | Only with printing installed (`./install.sh --with-printing`). Printers, default, test page, print queue; search the network and USB and add a printer without a driver (IPP Everywhere), or by address |
| 👤 **User** | Your picture and full name, shown on the lock screen; account details (login name, admin or not, groups, shell, home, how you sign in); change your password |

Appearance, Bar and Weather edit `rice.toml` in place (your comments stay) and run `rice apply` for you, so editing by hand and using the app always agree. `rice-settings PAGE` opens a page directly, e.g. `rice-settings power`, or `rice-settings graphics` for Displays with its Graphics pill. Started without a terminal, it logs to `~/.local/state/rice/settings.log`: a start line, an exit line and anything that went wrong in between, so a crash leaves a trace. The code: `settings/rice-settings.vala` starts the app; next to it are `core.vala` (paths, commands, saving), `ui.vala` (widgets, stylesheet), `window.vala` (pages, tabs, the window) and one `pages/<subject>.vala` per subject (Night light lives in `displays.vala`, Wi-Fi and Bluetooth in `network.vala`).

## 🎨 Make it yours

| To change… | In Settings | Or by hand |
|---|---|---|
| 🌈 the colour theme | Appearance | `rice theme NAME` (`rice theme` lists them) |
| 🧪 a theme of your own | Theme maker | copy a file in `themes/`, or add a palette to `tools/make-themes.vala` |
| 🔤 fonts and app text size, corner radius, gaps, border | Appearance | `rice.toml` `[font]` `[shape]` `[layout]` |
| 📐 spacing, control sizes, text weight, motion | — | `rice.toml` `[space]` `[size]` `[motion]` `font.weight` (see [`DESIGN.md`](DESIGN.md)) |
| 🧊 how see-through or blurred things are | Appearance | `rice.toml` `[glass]` |
| 🖼️ the wallpaper | Appearance | `Super` + `W` or `rice wallpaper` (a picker), `rice wallpaper FILE` |
| 📊 bar height, clock, a second clock, which icons show | Bar | `rice.toml` `[bar]` |
| 🚀 the apps in the app drawer | Launcher | `desktop/apps.txt` |
| 🖱️ keyboard layout, mouse, touchpad | Input devices | `rice.toml` `[input]` `[input.mice]` `[input.touchpad]` |
| ♿ text size, cursor, motion, screen reader | Accessibility | `rice.toml` `[accessibility]` |
| ⌨️ a shortcut of the desktop, kitty, tmux or Neovim | Shortcuts | `rice.toml` `[shortcuts.desktop]` `[shortcuts.kitty]` `[shortcuts.tmux]` `[shortcuts.nvim]`: `name = "keys"` (`""` = off) |
| ☁️ weather city and units | Weather | `rice.toml` `[weather]` |
| 🖥️ monitor mode, scale, adaptive sync; main display, laptop screen | Displays | `~/.local/state/rice/monitors` (per monitor); `rice.toml` `[displays]` |
| 💤 idle timers, suspend | Power | `rice.toml` `[idle]`, `[power]` |
| 🪟 default tiling layout, layout colours, cycle order | — | `rice.toml` `[tiling]` |
| 🎨 a single colour everywhere | — | `themes/<active>.toml` |
| 📝 Neovim's theme | — | `rice.toml` `[nvim]`, or `:Themes` in Neovim |
| 🗒️ where your notes are | — | `rice.toml` `[notes]` |
| 📎 which app opens what | Default apps | `~/.config/mimeapps.list` |
| 🎨 the hyppuccin wallpaper (after a theme change) | — | `bin/wallpaper --hacker-clean [--theme NAME]` |
| ⚙️ one app's look or behaviour | — | that app's own config |

After editing `rice.toml` or a theme by hand, run `rice apply`. Settings does it for you.

**Personal bits to set after installing:**

- ☁️ **Weather city:** Settings → Desktop → Weather (default `London`).
- 🕰️ **A second clock** in the clock drawer: Settings → Desktop → Bar.
- 🖥️ **Monitors:** outputs and workspace rules in `hypr/hyprland.lua`.
- 👤 **Login user:** `greetd/config.toml` says `YOUR_USER`. `install.sh` and `hyppuccin greeter` fill in `$USER` for you.

> [!TIP]
> **New theme?** The quickest way is **Settings → Appearance → Theme maker**. By hand: copy `themes/catppuccin-mocha.toml`, change the values (add `variant = "light"` at the top for a light one), then run `rice theme <new-name>`. To add a published palette, add it to `tools/make-themes.vala`, then run `make` and `bin/make-themes`, which writes the bundled themes from their official palettes. `rice check` reports a theme that's missing a colour, and any hardcoded colour or size that slipped into an app config.

After editing a bar item, a drawer or a config, run `make`, then **`hyppuccin doctor`**. It:

- runs `rice check`
- asks Hyprland for config errors
- runs the bar items' programs once and checks their output
- checks that each drawer only uses names that exist in the other desktop files
- runs `bash -n` on the shell scripts
- checks every `~/.config/…` path the configs mention

Changing hyppuccin itself? Run **`./test`** from the hyppuccin folder. It builds what changed, then checks the project in about 50 seconds: `hyppuccin doctor`, every program, every template drawn in a dark theme, a light theme and from an empty `rice.toml`, and every Settings page. `./test all` also runs `hyppuccin update` against a stand-in GitHub and clicks through Settings: Undo, Ctrl+Z, saving. It works on scratch copies, so your settings and the running desktop aren't touched. `./test --help` lists what else it can do. GitHub runs `./test quick update` on Arch for every push; the checks that need a Hyprland session run only on your desktop.

## 🍴 Forks and spins

hyppuccin doesn't take pull requests, and only hyppuccin pushes to this repository ([why](DESIGN.md#who-changes-hyppuccin)). **Want to push something? Push it to a fork of your own, and run your hyppuccin from there.** hyppuccin is [MIT licensed](LICENSE), so your fork is yours, to change and to share, as long as the licence goes with it. Bugs and questions go in an [issue](https://github.com/bearenbey/hyppuccin/issues).

**Your own fork, step by step:**

1. Fork this repository on GitHub (the **Fork** button at the top of this page).
2. Point your hyppuccin at your fork. Updates then come from it, and `git push` goes to it:
   ```sh
   hyppuccin source git@github.com:YOU/hyppuccin.git   # its SSH address, so git push uses your key
   ```
3. Change what you like, then commit and push the files you changed (`git status` lists them):
   ```sh
   cd ~/.hyppuccin
   git add hypr/hyprland.lua
   git commit -m "My shortcuts"
   git push
   ```
   `rice.toml` holds your settings, your weather city among them: commit it only if you want them in your fork.
4. To get hyppuccin's new versions, press **Sync fork** on your fork's GitHub page, then run `hyppuccin update` as usual.

A new install can start from your fork: clone it into `~/.hyppuccin` instead of this repo, or run `arch-install.sh` with `RICE_REPO=https://github.com/YOU/hyppuccin.git`.

**Following someone else's fork or spin** works the same way:

```sh
hyppuccin source                                            # where updates come from now
hyppuccin source https://github.com/SOMEONE/hyppuccin.git   # add a branch name for another branch
hyppuccin update --dry-run                                  # what switching would change
hyppuccin update                                            # switch: its version, your settings kept
hyppuccin source --reset                                    # back to this repo
```

The first update from a new source brings your files to its version, and keeps your settings and edits as any update does. If the new source doesn't have some of the changes you have, the update says how many it leaves out. An update runs the code of the repository it comes from, so follow only someone you trust. Settings → About shows where your copy updates from.

**A spin for other people to install:** point `REPO` in `tools/source.vala` and `REPO_URL` in `arch-install.sh` at your repository, and change the addresses in this README.

## 🧩 How it fits together

```
rice.toml          the lead file: theme, fonts, radius, gaps, border, the design values (spacing, sizes, weight, motion),
                   tiling, glass, bar, idle, weather, wallpaper, shortcuts, input, accessibility, nvim
DESIGN.md          the design language: principles, rules for programs, values and the kit every piece of UI is built from
VERSION            the desktop's version (2.0, 2.1 …), shown in Settings → About; `hyppuccin update` brings the next
themes/*.toml      colour themes; every theme fills the same colour roles (variant = "light" for light ones)
rice.vala          `rice`, the command that applies it all (bin/rice, also on PATH)
hyppuccin.vala     `hyppuccin update`: what's new in this repo, merged with your changes (see Updating);
                   `hyppuccin source`: where updates come from (see Forks and spins);
                   `hyppuccin doctor`: checks the whole desktop; `hyppuccin greeter`: the commands that install the login screen
desktop/           the bar, its drawers, the menus and the volume pop-up (bin/desktop), the notifications
                   (bin/notifications), and each bar item, a program of its own too (bin/battery, bin/weather …)
settings/          the Settings app (`rice-settings`), a GTK4 front end for the same files
files/ notes/ music/ videos/ logs/     the apps in the terminal
viewer/            the viewer, for pictures and PDFs
browser/           Browser, for looking something up and reading it (WebKit)
tools/             the command-line tools, and what the programs share; `tools/leadfile.vala` is the one way
                   rice.toml is edited: locked, atomic, comments kept
Makefile, mk/      how `make` builds the programs into bin/; build/ holds the C that valac writes on the way
test, tests/       ./test: checks the project after a change (see Make it yours)
<app>/…*.tmpl      module templates; `rice apply` renders each into the file next to it
<app>/…            the app's own config, which imports its generated module
```

Every app config *imports* its module, so it never contains a colour value or a shared size. It refers to them by name instead:

| App | Generated module | How the config uses it |
|---|---|---|
| Hyprland | `hypr/theme.lua` | `local theme = dofile(…)`, `theme.rgba("accent")`, `theme.radius` |
| The bar, the drawers, the menus, the volume pop-up and the notifications | `desktop/theme.ini`, `desktop/kit.css` | read as they start (`desktop/theme.vala`: `Theme.COLORS["teal"]`); `rice apply` restarts them |
| kitty | `kitty/theme.conf` | `include theme.conf` |
| tmux | `tmux/theme.conf` | `source-file ~/.config/tmux/theme.conf` |
| fish | `fish/theme.fish` | `fish/conf.d/hyppuccin.fish` loads it and reloads it when it changes; it also starts starship |
| Neovim | none: it reads `rice.toml` and `themes/*.toml` itself | `nvim/lua/hyppuccin/theme.lua` maps the colour roles to highlight groups and follows `rice theme` live |
| Popup scripts | `hypr/scripts/theme.sh` | `. theme.sh`, `$OK`, `$C_accent` |

Some files are generated whole, because they are nothing but theme settings. To change one of them, edit its `.tmpl`:

- `hypr/hyprlock.conf` (so the lock screen can be checked without locking)
- `hypr/hyprpaper.conf` and `hypr/hyprtoolkit.conf`
- `hypr/hypridle.conf` (timers from `rice.toml` `[idle]`)
- `gtk-3.0/gtk.css` and `gtk-4.0/gtk.css`
- `qt6ct/colors/rice.conf`
- `starship/starship.toml` (the prompt) and `btop/themes/rice.theme`

What hyppuccin draws itself takes every size from `rice.toml`'s design values. The bar, the drawers, the menus, the notifications, the volume pop-up, Settings, the viewer and Browser share one GTK stylesheet, and the same values, through `desktop/kit.vala`.

> [!WARNING]
> Generated files start with a "Generated by `rice apply`" note. Don't edit them: the next `rice apply` overwrites them.

<details>
<summary><b>🧊 Frosted glass: how each surface gets its blur</b></summary>
<br>

The bar and its tooltips, the drawers, the menus, notifications, the volume pop-up, Settings, the viewer, Browser and kitty have see-through backgrounds (`rice.toml` `[glass]` `opacity`). The bar has its own `bar` opacity (0.90). It sits on the wallpaper, and at the drawers' opacity a bright wallpaper would tint it. Hyprland blurs what's behind them (`blur_size`, `blur_passes`).

- **What hyppuccin draws (GTK4)**: it requests blur itself through the `ext-background-effect` protocol, and only for areas whose CSS has `backdrop-filter: blur(…)`. A layer rule can't add blur to it. So `.bar` and `.panel` in `desktop/kit.css` and `desktop/kit.vala` have it, at `blur_size`. Without it they stay see-through but sharp.
- **kitty**: `background_opacity` in `kitty/theme.conf.tmpl`, plus Hyprland's window blur.

</details>

<details>
<summary><b>🪟 Tiling layouts: dwindle, master, scrolling</b></summary>
<br>

Each workspace has its own tiling layout. All three are built into Hyprland:

- **dwindle**: binary splits.
- **master**: one big window plus a stack.
- **scrolling**: columns on a strip that scrolls sideways.

| To… | Do |
|---|---|
| go to a workspace | click its number in the bar |
| switch the current workspace to the next layout | click its (highlighted) number |
| swap the split direction (dwindle) | `Super` + `J` |

The active workspace's button is filled with its layout's colour. Another workspace's number shows its colour only when it isn't on the default layout. As shipped: dwindle uses `accent`, master `magenta` and scrolling `green` (blue, mauve and green in Catppuccin Mocha).

`rice.toml` `[tiling]` sets the default layout, and `[tiling.colors]` sets each layout's colour role. The order of that table is the cycle order. Your picks are saved as `<workspace> <layout>` lines in `~/.local/state/rice/workspace-layouts`, which `hypr/hyprland.lua` reads into its workspace rules, so they survive reloads and logins. Delete the file to put every workspace back on the default.

**How the bar does it:** the bar (`desktop/bar.vala`) starts the watchers that `desktop/bard.vala` lists, one thread each. The workspace buttons follow Hyprland's event socket. Audio, network, Bluetooth, battery, notifications and now playing follow their own streams, and health is read every 3 s. Keep-awake, night light, brightness, the vault, updates and the weather have no event stream, so they're read again on a timer, and at once when something changes them. Items you hide in `[bar] hidden` get no watcher. A failing watcher is retried with a growing pause and logged once. `bin/bard audio net` runs only some of them for testing; `bin/audio` and the like print their state once. Workspaces 1–5 always show; 6–10 show only while they exist.

</details>

<details>
<summary><b>🌈 Colour roles</b></summary>
<br>

Every theme fills the same roles, and each theme file says what each role is for. In a light theme the "backgrounds" run from recessed (slightly darker) to raised, and the text roles from faint to strong. `tools/themekit.vala` mixes all of them from ten seed colours; the theme maker and `bin/make-themes` both use it.

| Group | Roles |
|---|---|
| Backgrounds (darkest → lightest) | `shadow` `crust` `field` `sidebar` `base` `header` `hover` `border` `surface` `selection` `border_hi` `black_hi` `overlay` |
| Text | `muted` `comment` `subtle` `fg` `bright` `white` |
| Accent | `accent` `accent_hi` `accent_bg` `accent_dim` `critical_bg` `urgent_bg` |
| Hues | `teal` `yellow` `yellow_hi` `green` `green_hi` `blue` `blue_hi` `magenta` `magenta_hi` `cyan` `cyan_hi` `red` `red_hi` `red_dark` |

</details>

<details>
<summary><b>🔒 Login screen: greetd + hyprlock</b></summary>
<br>

There is no greeter: hyprlock is the login screen. `greetd/config.toml` logs you straight into Hyprland on VT 7 (away from the boot text on tty1), started with `--locked-cmd hyprlock`: the compositor itself runs the lock first thing, before and independent of `hypr/hyprland.lua`, so a config error or a crash restart by `start-hyprland`'s watchdog (which comes back in safe mode, without your config) still comes up locked. The top of `hyprland.lua` is a backstop: if no hyprlock shows up within 3 s it starts one, and if hyprlock fails the session ends. This happens at boot and again after every logout, so logging out restarts the desktop behind the lock.

> [!IMPORTANT]
> The session starts before the password is typed, so this relies on **disk encryption**. If a broken config keeps Hyprland exiting, fix it from tty2.

After a logout, logind treats the new session as a "greeter" session and won't lock it. So everything that locks (idle, closing the lid, the power menu) goes through `hypr/scripts/lock.sh`, which starts hyprlock directly when `loginctl lock-session` is refused, or when it "succeeds" but no hyprlock appears within a second (hypridle down or restarting).

`/etc/greetd` needs root. After editing `greetd/config.toml`, `hyppuccin greeter` prints the `sudo` commands that install it, with your user filled in. `install.sh` installs it and adds the quiet-boot kernel options.

</details>

<details>
<summary><b>🛡️ Security notes</b></summary>
<br>

- **Autologin fails closed.** If hyprlock can't start or lock at login, the session ends instead of showing an unlocked desktop. A crash *after* locking leaves the screen locked.
- **kitty remote control is off.** An abstract-socket listener (`unix:@…`) would let any process in the network namespace, Flatpak apps included, run commands in your terminal.
- **Clipboard history is short-lived.** cliphist is wiped at every login and capped at 100 items. Also turn on your password manager's "clear clipboard" option.
- **The VPN check sanitises bash.ws output** before printing it, so a hostile response can't inject terminal escape sequences.

</details>

<details>
<summary><b>💤 Suspend: off unless you turn it on</b></summary>
<br>

Suspend is a setting, and it starts off (Settings → Power, or `rice.toml` `[power]`). It starts off for a reason: on the machine hyppuccin was made on, with the NVIDIA driver and a dock, it sleeps and wakes fine, but the screen stays black on resume.

- **Off:** idle dims, locks and turns the screens off (`[idle]`), closing the lid locks (a `switch:on:Lid Switch` bind in `hypr/hyprland.lua`) and the sleep key does nothing.
- **On:** the power menu and Settings → Power get a Suspend button, closing the lid suspends unless another screen is connected (`hypr/scripts/lid.sh`), and `suspend_after` adds an idle timer. The screen locks before every suspend.
- `logind/rice.conf` (installed by `install.sh` into `/etc/systemd/logind.conf.d/`) leaves the lid to Hyprland either way, so switching the setting needs no `sudo`.

</details>

<details>
<summary><b>🌙 Boot splash</b></summary>
<br>

`plymouth/rice/` is a Plymouth script theme. It shows the hyppuccin mark (a steaming mug in the accent colour over a gradient wordmark) and a wave of palette-coloured dots, fading in. A password field replaces the dots if a disk asks for one, and shutdown and reboot get a label.

`rice.script` and `rice.plymouth` are templates. `bin/plymouth-build` draws the PNGs (SVG → rsvg-convert) from the active theme and runs on `rice apply` when the templates change. The theme lives in `/usr/share/plymouth/themes` and the initramfs, so `rice plymouth` redraws it and prints the `sudo` commands that install it. When the kernel isn't started with `splash` yet, it also says how to add it, for systemd-boot or GRUB, whichever started the computer. To see it without rebooting, run `sudo -E plymouth/preview.sh` (or `… shutdown`): it shows the splash in a window for a few seconds. Rerun them after changing the theme.

</details>

<details>
<summary><b>📁 Other files</b></summary>
<br>

- `tools/icon-folders.sh` builds the Papirus-Crossing icon theme (bluegrey folders). `rice apply` points it at Papirus or Papirus-Dark to match the theme.
- `bin/make-themes` writes the bundled themes (all but Catppuccin Mocha and Tokyo Night, which are hand-tuned) from their published palettes; `tools/themekit.vala` holds the colour maths it shares with the theme maker.
- `hyprpolkitagent/` configures the password dialog (its look comes from `hypr/hyprtoolkit.conf`).
- `hypr/lock-mug.png` is the lock screen's mug, drawn by `bin/plymouth-build` from the active theme (same drawing as the boot splash).
- `arch-install.sh` sets up a fresh Arch install from `arch-chroot` and then runs `install.sh --chroot` (see [From a fresh Arch ISO](#-from-a-fresh-arch-iso)).
- `wallpapers/` holds the hyppuccin wallpaper in ten themes' colours, drawn by `bin/wallpaper --hacker-clean --theme NAME`. `install.sh` copies them into `~/Pictures/wallpapers` and falls back to the default one when the configured wallpaper is missing.
- `systemd/` holds the notifications' user unit (`~/.config/systemd/user`), and `dbus/` the file that starts them when an app has something to say.

</details>

---

<div align="center">

### 💜 Credits

[Catppuccin](https://github.com/catppuccin/catppuccin) for the palette • [Hyprland](https://hypr.land) for the compositor • the [Dracula](https://draculatheme.com), [Everforest](https://github.com/sainnhe/everforest), [Gruvbox](https://github.com/morhetz/gruvbox), [Kanagawa](https://github.com/rebelot/kanagawa.nvim), [Nord](https://www.nordtheme.com), [One Dark](https://github.com/atom/atom), [Rosé Pine](https://rosepinetheme.com), [Solarized](https://ethanschoonover.com/solarized/) and [Tokyo Night](https://github.com/folke/tokyonight.nvim) authors for theirs

### 🔒 Licence

hyppuccin is under the [MIT licence](LICENSE), and every version to come will be too.

</div>
