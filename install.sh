#!/usr/bin/env bash
# install.sh — set up this Hyprland desktop (Hyprland, Waybar + drawers, rofi,
# swaync, kitty, theming, greetd autologin + hyprlock as the login screen) on an Arch install.
#
#   ./install.sh              do everything (asks for your sudo password)
#   ./install.sh --dry-run    only print what would be done
#   ./install.sh --verbose    show everything as it happens: what's already in place,
#                             and pacman's own output (always in the log either way)
#   ./install.sh --no-packages   skip pacman/paru (links, settings, services only)
#   ./install.sh --with-printing   also printing (CUPS + network printer discovery);
#                             Settings shows a Printing page once it's installed
#   ./install.sh --chroot     inside arch-chroot on a fresh install (arch-install.sh
#                             runs it so; detected automatically): no running session needed
#
# Run it as your normal user from wherever this project folder lives; the
# config links point at this folder, so keep it there afterwards. Safe to run
# again: installed packages are skipped, correct links are left alone, and
# anything it would replace is moved to ~/.local/state/rice-install-backup-<date>/.
# Everything it and the programs it runs print is kept in
# ~/.local/state/rice/install-<date>.log (the last five).
#
# What it does:
#   1. packages      what the desktop uses (+ paru, which the update tools call)
#   2. links         ~/.config/<app> → this project, `rice` and `hyppuccin` on PATH
#   3. settings      GTK / Qt / KDE settings files (first-run fonts), icon theme
#   4. icons         builds the Papirus-Crossing icon theme
#   5. wallpaper     copies the hyppuccin wallpapers, makes sure the configured one exists
#   6. rice apply    renders every theme module; sets app fonts, light/dark, accessibility
#   7. services      rofi app filter, NetworkManager, Bluetooth, NTP, lid/sleep key to Hyprland
#   8. login         login screen, quiet boot, fish as your shell (from bash; another
#                    shell you chose stays)
#
# Your other apps and personal files stay as they are.
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)

# ── Look: DESIGN.md → Terminal output (title, step, did, ok, same, warn, die,
# live, last …), shared with `hyppuccin` (tools/term.py) and arch-install.sh ──
# shellcheck source=tools/term.sh
. "$ROOT/tools/term.sh"

CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
BACKUP="$HOME/.local/state/rice-install-backup-$(date +%Y%m%d-%H%M%S)"
DRY=0
VERBOSE=0
PACKAGES=1
CHROOT=0
WITH_PRINTING=0
for arg in "$@"; do
    case $arg in
        --dry-run) DRY=1 ;;
        -v|--verbose) VERBOSE=1 ;;
        --no-packages) PACKAGES=0 ;;
        --chroot) CHROOT=1 ;;
        --with-printing) WITH_PRINTING=1 ;;
        -h|--help) sed -n '2,/^set -euo/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
        *) die "Unknown option $arg. See ./install.sh --help." ;;
    esac
done
: "${USER:=$(id -un)}"   # unset under `env -i` and some su/runuser setups

# ── Packages ────────────────────────────────────────────────────────────
# Everything the desktop's configs, keybinds and scripts call.

HYPRLAND=(  # the session, and what its config starts or binds to keys
    hyprland hypridle hyprlock hyprpaper hyprshot hyprshutdown hyprsunset
    hyprpolkitagent polkit xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
    xdg-user-dirs kitty tmux rofi rofi-calc rofi-emoji swaync qt6ct
    cliphist wl-clipboard libnotify desktop-file-utils
    ffmpeg      # wallpaper picker thumbnails (setwall)
    neovim      # the editor (nvim/, hyppuccin's own setup) and quick notes
    ripgrep fd tree-sitter-cli unzip   # Neovim: search in files, find files, syntax parsers, Mason
    swayosd     # volume pop-up on the media keys
    satty       # screenshot annotation
    btop        # the system monitor the health drawer opens
)
BAR=(       # Waybar, its modules and the click drawers
    waybar python python-gobject gtk4 gtk4-layer-shell jq curl playerctl ddcutil brightnessctl
    pacman-contrib pipewire pipewire-pulse wireplumber libpulse
    python-cairo   # drawing from Python: the health drawer's graph, the theme maker's preview
    rtkit       # realtime priority for PipeWire (no crackle under load)
    power-profiles-daemon   # battery drawer: Saver / Balanced / Performance
    networkmanager bluez bluez-utils
)
RICE=( python-jinja )                           # the `rice` theme tool
SH=( fish starship )                            # the shell: fish (fish/) with the starship prompt (starship/)
PRINT=( cups avahi )                            # only with --with-printing: CUPS, avahi finds network printers
LOGIN=( greetd )                                # autologin into a locked Hyprland (hyprlock is the login screen; seats via logind)
LOOK=(      # fonts and icons
    ttf-ubuntu-nerd ttf-ubuntu-mono-nerd ttf-nerd-fonts-symbols
    noto-fonts noto-fonts-cjk noto-fonts-emoji papirus-icon-theme breeze-icons
)

# ── Config links: project path → ~/.config path ─────────────────────────
# Whole folders where the app's config lives entirely in the project; single
# files where the app also keeps its own state next to them.
LINKS=(
    "hypr:$CONFIG/hypr"
    "waybar:$CONFIG/waybar"
    "rofi:$CONFIG/rofi"
    "swaync:$CONFIG/swaync"
    "swayosd:$CONFIG/swayosd"
    "satty:$CONFIG/satty"
    "kitty:$CONFIG/kitty"
    "nvim:$CONFIG/nvim"
    "tmux:$CONFIG/tmux"
    "hyprpolkitagent:$CONFIG/hyprpolkitagent"
    "gtk-3.0/gtk.css:$CONFIG/gtk-3.0/gtk.css"
    "gtk-4.0/gtk.css:$CONFIG/gtk-4.0/gtk.css"
    "qt6ct/colors/rice.conf:$CONFIG/qt6ct/colors/rice.conf"
    "btop/themes/rice.theme:$CONFIG/btop/themes/rice.theme"
    "starship/starship.toml:$CONFIG/starship.toml"   # the shell prompt
    "fish/conf.d/hyppuccin.fish:$CONFIG/fish/conf.d/hyppuccin.fish"   # starship + theme colours in fish; config.fish stays yours
    "rice:$HOME/.local/bin/rice"
    "hyppuccin:$HOME/.local/bin/hyppuccin"   # `hyppuccin update`: newer hyppuccin, your settings kept
    "settings/rice-settings:$HOME/.local/bin/rice-settings"
    "hypr/scripts/setwall.sh:$HOME/.local/bin/setwall"   # the wallpaper picker (rofi menus and docs call it so)
)
(( WITH_PRINTING )) || PRINT=()

# ── Helpers ─────────────────────────────────────────────────────────────
# What this script leaves running or lying around is undone on any exit:
# the sudo keep-alive, the paru build folder and live()'s scratch file.
KEEPALIVE='' BUILD=''
cleanup() {
    if [[ -n $KEEPALIVE ]]; then kill "$KEEPALIVE" 2>/dev/null || true; fi
    if [[ -n $BUILD ]]; then rm -rf "$BUILD"; fi
    rm -f "$LIVE_OUT"
}
trap cleanup EXIT

backup() {   # move an existing file/folder out of the way, keeping its path
    local target=$1 rel=${1#"$HOME"/}
    run mkdir -p "$BACKUP/$(dirname "$rel")"
    run mv "$target" "$BACKUP/$rel"
    warn "Moved your old $(tilde "$target") to $(tilde "$BACKUP/$rel")"
}

make_room() {   # make_room <path>: its folder exists, and whatever was there is backed up
    run mkdir -p "$(dirname "$1")"
    if [[ -e $1 || -L $1 ]]; then backup "$1"; fi
}

LINKED=()   # every link link() made, for link_each's line

link() {   # link <project path> <target>
    local src="$ROOT/$1" dst=$2
    [[ -e $src ]] || { warn "$1 is missing from the project, so it isn't linked"; return; }
    if [[ -L $dst && $(readlink -f "$dst") == "$(readlink -f "$src")" ]]; then
        same "$(tilde "$dst")"
        return
    fi
    make_room "$dst"
    run ln -s "$src" "$dst"
    LINKED+=( "$dst" )
    each "Linked $(tilde "$dst") → $(tilde "$src")"
}

link_each() {   # link_each <project path>:<target>...: what it linked on one line
                # ("Linked 16 configs into ~/.config and 4 commands into ~/.local/bin");
                # --verbose and the log list each. A backup or a missing file gets its own.
    local pair dst cfg=0 cmd=0 parts=() from=${#LINKED[@]}
    for pair; do link "${pair%%:*}" "${pair#*:}"; done
    for dst in "${LINKED[@]:from}"; do
        if [[ $dst == "$HOME/.local/bin/"* ]]; then cmd=$((cmd + 1)); else cfg=$((cfg + 1)); fi
    done
    if (( cfg == 1 )); then parts+=( "1 config into $(tilde "$CONFIG")" )
    elif (( cfg )); then parts+=( "$cfg configs into $(tilde "$CONFIG")" ); fi
    if (( cmd == 1 )); then parts+=( "1 command into ~/.local/bin" )
    elif (( cmd )); then parts+=( "$cmd commands into ~/.local/bin" ); fi
    if (( ${#parts[@]} == 2 )); then did "Linked ${parts[0]} and ${parts[1]}"
    elif (( ${#parts[@]} )); then did "Linked ${parts[0]}"; fi
}

equal() {   # equal <text> <text> [ERE]: the same, apart from lines matching ERE
    if [[ -z ${3:-} ]]; then [[ $1 == "$2" ]]; return; fi
    [[ $(grep -Ev -- "$3" <<<"$1") == "$(grep -Ev -- "$3" <<<"$2")" ]]
}

write_file() {   # write_file <path> <content> [ERE]; backs up a different existing file.
                 # Lines matching ERE are kept up to date by `rice apply`: they don't count.
    local dst=$1 content=$2 synced=${3:-}
    if [[ -f $dst && ! -L $dst ]] && equal "$(<"$dst")" "$content" "$synced"; then
        same "$(tilde "$dst")"
        return
    fi
    make_room "$dst"
    if (( DRY )); then note "write $dst"; else printf '%s\n' "$content" > "$dst"; fi
    did "Wrote $(tilde "$dst")"
}

write_once() {   # write_once <path> <content>: only if missing; after that the app owns it
    if [[ -f $1 ]]; then same "$(tilde "$1") (already there, left as is)"; else write_file "$1" "$2"; fi
}

toml_get() {   # toml_get <section> <key> from rice.toml (simple "key = value" lines)
    sed -nE "/^\[$1\]/,/^\[/ s/^\s*$2\s*=\s*\"?([^\"#]*[^\" #])\"?.*/\1/p" "$ROOT/rice.toml" | head -1
}

names() {   # names WORD…: "a, b and c", or "a, b, c and 12 more"
    local n=$#
    if (( n > 4 )); then printf '%s, %s, %s and %d more' "$1" "$2" "$3" $((n - 3)); return; fi
    if (( n == 1 )); then printf '%s' "$1"; return; fi
    local all=( "$@" ) last=${!#}
    local IFS=,; printf '%s and %s' "${all[*]:0:n-1}" "$last" | sed 's/,/, /g'
}

# ── Checks ──────────────────────────────────────────────────────────────
STEPS=8
if (( ! DRY )); then   # everything it prints, and the programs it runs: the last five runs
    LOG="$HOME/.local/state/rice/install-$(date +%Y%m%d-%H%M%S).log"
    mkdir -p "${LOG%/*}"
    ls -1t "${LOG%/*}"/install-*.log 2>/dev/null | tail -n +5 | xargs -r rm -f -- || true   # none yet on a first run
    : > "$LOG"
fi
title "Set up hyppuccin" "$( [[ -f $ROOT/VERSION ]] && printf '%s · ' "$(<"$ROOT/VERSION")")$(tilde "$ROOT")"
[[ $EUID -ne 0 ]] || die "This was started as root. Run it as your normal user; it asks for sudo where it needs it."
command -v pacman >/dev/null || die "pacman wasn't found. Run this on Arch Linux."
[[ -f $ROOT/rice.toml ]] || die "rice.toml is missing from $(tilde "$ROOT"). Run install.sh from a complete copy of hyppuccin."
(( DRY )) && warn "Dry run: nothing is changed"
# Inside arch-chroot there is no running systemd or user session: user units are
# enabled by symlink and NTP by unit.
systemd-detect-virt -q --chroot 2>/dev/null && CHROOT=1
(( CHROOT )) && note "Inside a chroot: session-only steps are done offline"
# gsettings (here and in `rice apply`) needs a session bus. Without one (chroot,
# a TTY with no user session) its writes are silently lost, so use a private one.
BUS=()
[[ -n ${DBUS_SESSION_BUS_ADDRESS:-} || -S ${XDG_RUNTIME_DIR:+$XDG_RUNTIME_DIR/bus} ]] || BUS=( dbus-run-session -- )

if (( ! DRY )); then
    # Started from Hyprland instead of a terminal, stdin is the login console (tty1):
    # sudo would ask there, unseen, and the failed try counts towards pam_faillock.
    if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} && $(tty) != /dev/pts/* ]] && ! sudo -n true 2>/dev/null; then
        die "sudo can't ask for your password here. Run install.sh in a terminal."
    fi
    sudo -v || die "sudo didn't work, and packages and services need it. Run this again, or check that you're in the wheel group."
    keep_sudo() {   # refresh the sudo timestamp until this script ends (or is killed)
        local nap
        trap 'kill "$nap" 2>/dev/null; exit' TERM
        while kill -0 "$$" 2>/dev/null && sudo -n true; do sleep 50 & nap=$!; wait "$nap"; done
    }
    keep_sudo 2>/dev/null & KEEPALIVE=$!
    # arch-install.sh's temporary passwordless sudo must never outlive the install
    # (a killed install or power loss skips its cleanup): remove a leftover one.
    # Checked as root: /etc/sudoers.d can't be read by you.
    if (( ! CHROOT )) && sudo test -e /etc/sudoers.d/99-hyppuccin-install; then
        warn "Removing a passwordless sudo rule left by an interrupted install"
        sudo rm -f /etc/sudoers.d/99-hyppuccin-install
    fi
fi

# ── 1. Packages ─────────────────────────────────────────────────────────
step "Packages"
if (( PACKAGES )); then
    # pipewire-pulse replaces pulseaudio (and pipewire-jack jack2): --noconfirm alone
    # answers "no" to "remove the conflicting package?" and the whole install stops.
    conflicts=$(pacman -Qq pulseaudio pulseaudio-bluetooth jack2 2>/dev/null || true)
    ask=()
    if [[ -n $conflicts ]]; then
        warn "Replacing ${conflicts//$'\n'/ } with PipeWire, which the bar's sound controls need"
        ask=( --ask 4 )                     # 4 = ALPM_QUESTION_CONFLICT_PKG: yes, replace
    fi
    PKGS=( base-devel git "${HYPRLAND[@]}" "${BAR[@]}" "${RICE[@]}" "${SH[@]}" "${PRINT[@]}" "${LOGIN[@]}" "${LOOK[@]}" )
    mapfile -t new < <(pacman -T "${PKGS[@]}" 2>/dev/null || true)   # the ones not installed yet
    live sudo pacman -Syu --needed --noconfirm "${ask[@]}" "${PKGS[@]}" ||
        die "pacman couldn't install the packages. Fix what it says above, then run install.sh again."
    if (( DRY )); then
        if (( ${#new[@]} )); then note "New: $(names "${new[@]}")"; fi
    else
        if (( ${#new[@]} )); then did "Installed ${#new[@]} new package$( (( ${#new[@]} == 1 )) || echo s): $(names "${new[@]}")"; fi
        ok "$(( ${#PKGS[@]} - ${#new[@]} )) already installed, and the system is up to date"
    fi

    # paru: the bar's updates module uses it for AUR updates
    if ! command -v paru >/dev/null; then
        if (( DRY )); then
            run git clone --depth 1 https://aur.archlinux.org/paru-bin.git
            run makepkg -si --noconfirm
        else
            BUILD=$(mktemp -d)                  # cleanup() removes it if the build fails
            live git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$BUILD/paru-bin" ||
                die "paru couldn't be downloaded from the AUR. Check your internet connection, then run install.sh again."
            (cd "$BUILD/paru-bin" && live makepkg -si --noconfirm) ||
                die "paru didn't build. Fix what it says above, then run install.sh again."
            rm -rf "$BUILD"; BUILD=''
        fi
        did "Installed paru, for AUR updates"
    fi
else
    ok "Skipped (--no-packages)"
fi

# ── 2. Links ────────────────────────────────────────────────────────────
step "Config links"
link_each "${LINKS[@]}"
run mkdir -p "$HOME/.local/state/rice"     # state the desktop writes (keybind list, layouts, monitors)

# App drawer entries. Exec is an absolute path: ~/.local/bin isn't on the session's
# PATH, so rofi couldn't find a bare `rice-settings`.
desktop_entry() {   # desktop_entry <id> <name> <comment> <command> <icon> <categories> [<window class>]
    write_file "$HOME/.local/share/applications/$1.desktop" "[Desktop Entry]
Type=Application
Name=$2
Comment=$3
Exec=$4
Icon=$5
Categories=$6${7:+
StartupWMClass=$7}"
}
desktop_entry rice-settings Settings "Appearance, bar, weather, displays, night light, sound, Wi-Fi and Bluetooth" \
    "$HOME/.local/bin/rice-settings" preferences-system "Settings;" rice.settings
# hyppuccin's tools (hypr/scripts): no keys of their own (DESIGN.md → Stock keys only),
# so they open from here; Settings → Shortcuts gives them keys
tools="$HOME/.config/hypr/scripts"
desktop_entry hyppuccin-screenshot-region "Region screenshot" "Drag over it; saved to Pictures/Screenshots and copied" \
    "$tools/screenshot.sh region" accessories-screenshot "Utility;"
desktop_entry hyppuccin-screenshot-window "Window screenshot" "Click it; saved to Pictures/Screenshots and copied" \
    "$tools/screenshot.sh window" accessories-screenshot "Utility;"
desktop_entry hyppuccin-screenshot-screen "Full screenshot" "The screen in use; saved to Pictures/Screenshots and copied" \
    "$tools/screenshot.sh screen" accessories-screenshot "Utility;"
desktop_entry hyppuccin-screenshot-draw "Draw on screenshot" "Drag over a region, then draw on it; Enter saves and copies" \
    "$tools/screenshot.sh draw" accessories-screenshot "Utility;"
desktop_entry hyppuccin-clipboard "Clipboard history" "What you copied since you logged in; pick one to copy it again" \
    "$tools/pick.sh clipboard" diodon "Utility;"
desktop_entry hyppuccin-emoji Emoji "Pick one to copy it" "$tools/pick.sh emoji" face-smile-big "Utility;"
desktop_entry hyppuccin-calculator Calculator "Type a sum; Enter copies the result" \
    "$tools/pick.sh calculator" accessories-calculator "Utility;"
desktop_entry hyppuccin-quick-note "Quick note" "Jot something down; it goes in quicknotes.md in your notes" \
    "$tools/quicknote.sh" accessories-notes "Utility;" quicknote
desktop_entry hyppuccin-focus-mode "Focus mode" "Hides the bar, the gaps and notifications; again brings them back" \
    "$tools/focus.sh" weather-clear-night "Utility;"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) warn "~/.local/bin isn't on your PATH. Add it so rice and hyppuccin work in a terminal." ;; esac

# ── 3. Toolkit settings (files apps rewrite themselves, so written, not linked) ──
step "GTK, Qt and KDE settings"
UI_FONT=$(toml_get font ui); MONO_FONT=$(toml_get font mono)
UI_FONT=${UI_FONT:-Ubuntu Nerd Font}; MONO_FONT=${MONO_FONT:-UbuntuMono Nerd Font Mono}
MONO_FAMILY=${MONO_FONT% Mono}   # Qt/KDE want the family name without the " Mono" variant
ICONS=Papirus-Crossing
# First-run font size, 12 pt (= 16 px). `rice apply` (step 6) then sets the GTK and Qt
# font lines from rice.toml [font] gtk_size / qt_size and [accessibility] text_scale.
PT=12
# The lines of settings.ini that `rice apply` keeps in sync (font, light/dark):
# changes there are no reason to replace the file.
GTK_SYNCED='^gtk-(font-name|application-prefer-dark-theme|theme-name|cursor-theme-name)='
# Grayscale font smoothing (gtk-xft-rgba=none): subpixel (rgb) smoothing leaves blue
# and orange fringes on text and icons, which show on the frosted backgrounds.

write_file "$CONFIG/gtk-3.0/settings.ini" "[Settings]
gtk-font-name=$UI_FONT $PT
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle=hintslight
gtk-xft-rgba=none
gtk-application-prefer-dark-theme=1
gtk-icon-theme-name=$ICONS
gtk-theme-name=Adwaita-dark" "$GTK_SYNCED"

write_file "$CONFIG/gtk-4.0/settings.ini" "[Settings]
gtk-font-name=$UI_FONT $PT
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle=hintslight
gtk-xft-rgba=none
gtk-font-rendering=manual
gtk-hint-font-metrics=true
gtk-application-prefer-dark-theme=1
gtk-icon-theme-name=$ICONS" "$GTK_SYNCED"

# btop: in the theme (btop/themes/rice.theme), on kitty's frosted background.
# btop writes the rest of its settings into this file itself.
write_once "$CONFIG/btop/btop.conf" 'color_theme = "rice"
theme_background = false
truecolor = true'

qfont() { echo "$1,$2,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"; }   # a Qt font: family, point size
write_once "$CONFIG/qt6ct/qt6ct.conf" "[Appearance]
color_scheme_path=$CONFIG/qt6ct/colors/rice.conf
custom_palette=true
icon_theme=$ICONS
standard_dialogs=xdgdesktopportal
style=Fusion

[Fonts]
fixed=\"$(qfont "$MONO_FAMILY" $PT),Regular,0,0\"
general=\"$(qfont "$UI_FONT" $PT),Regular,0,0\"

[Interface]
activate_item_on_single_click=1
menus_have_icons=true
show_shortcuts_in_context_menus=true
toolbutton_style=4
underline_shortcut=1
wheel_scroll_lines=3

[Troubleshooting]
force_raster_widgets=1"

write_once "$CONFIG/kdeglobals" "[General]
font=$(qfont "$UI_FONT" $PT)
menuFont=$(qfont "$UI_FONT" $PT)
smallestReadableFont=$(qfont "$UI_FONT" 10)
toolBarFont=$(qfont "$UI_FONT" $PT)
fixed=$(qfont "$MONO_FAMILY" $PT)

[Icons]
Theme=$ICONS"

# gsettings: only the icon theme here. `rice apply` sets the rest from rice.toml
# (fonts, light/dark, cursor size); setting them here too would flip running apps
# back and forth on every rerun, and a cursor size set here would stick, because
# `rice apply` only pushes accessibility values that changed in rice.toml.
if command -v gsettings >/dev/null; then
    if [[ $(gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null) == "'$ICONS'" ]]; then
        same "gsettings: $ICONS icons"
    else
        run "${BUS[@]}" gsettings set org.gnome.desktop.interface icon-theme "$ICONS"
        did "gsettings: $ICONS icons"
    fi
fi

# ── 4. Icon theme ───────────────────────────────────────────────────────
step "Icon theme"
if [[ -f $HOME/.local/share/icons/$ICONS/index.theme ]]; then
    ok "$ICONS already built"
elif [[ -d /usr/share/icons/Papirus-Dark ]]; then
    if (( DRY )); then run "$ROOT/tools/icon-folders.sh"
    else
        built=$("$ROOT/tools/icon-folders.sh") ||
            die "tools/icon-folders.sh couldn't build the icon theme. Fix what it says above, then run install.sh again."
        did "$built"   # its one line, in this look
    fi
else
    warn "papirus-icon-theme isn't installed. Install it, then run tools/icon-folders.sh."
fi

# ── 5. Wallpaper ────────────────────────────────────────────────────────
# The hyppuccin wallpapers (wallpapers/, drawn by tools/wallpaper.py) are copied
# into ~/Pictures/wallpapers so the picker (SUPER+W) offers them; files already
# there are never overwritten. If the configured wallpaper is missing, use the
# default one so the lock screen and hyprpaper have an image.
step "Wallpaper"
WALLS=$HOME/Pictures/wallpapers
DEFAULT_WALL=hyppuccin-hacker-clean-catppuccin-mocha-4k.png
shopt -s nullglob; shipped=("$ROOT"/wallpapers/*.png); shopt -u nullglob
if (( ${#shipped[@]} )); then
    run mkdir -p "$WALLS"
    run cp -n "${shipped[@]}" "$WALLS/"
    ok "${#shipped[@]} hyppuccin wallpapers in $(tilde "$WALLS")"
fi
WP=$(toml_get wallpaper path); WP_ABS=${WP/#\~/$HOME}
if [[ -n $WP && -f $WP_ABS ]]; then
    ok "Your wallpaper: $WP"
elif [[ -f $ROOT/wallpapers/$DEFAULT_WALL ]]; then
    wall=\~/Pictures/wallpapers/$DEFAULT_WALL   # rice.toml keeps it as ~/…, like SUPER+W does
    run sed -i -E "/^\[wallpaper\]/,/^\[/ s|^(\s*path\s*=\s*)\"[^\"]*\"|\1\"$wall\"|" "$ROOT/rice.toml"
    warn "${WP:-The wallpaper} wasn't found, so it's now $wall (change it with Super + W)"
else
    warn "${WP:-The wallpaper} wasn't found and the project has none, so the background stays plain. Pick one with Super + W."
fi

# ── 6. Render theme modules ─────────────────────────────────────────────
step "Theme"
drew() {   # what `rice apply` did, from what it printed (LIVE_OUT); $1 = the theme
    local n line apps
    n=$(grep -c '^  wrote ' "$LIVE_OUT" || true)
    if (( n )); then did "Drew $n file$( (( n == 1 )) || echo s) in $1"; fi
    while IFS= read -r line; do
        case $line in
            '  wrote '*|'') ;;
            'Everything is up to date'*) ok "Already drawn in $1" ;;
            'Reloaded: '*) local IFS=,; read -ra apps <<<"${line#Reloaded: }"; IFS=$' \t\n'
                           did "Reloaded $(names "${apps[@]# }")" ;;
            'rice: '*) warn "${line#rice: }" ;;
            *) did "$line" ;;                   # fonts set, what's picked up on next start …
        esac
    done < "$LIVE_OUT"
}
THEME=$(sed -nE '0,/^\[/ s/^theme\s*=\s*"([^"]*)".*/\1/p' "$ROOT/rice.toml")
live "${BUS[@]}" "$ROOT/rice" apply ||
    die "rice apply failed. Fix what it says above, then run install.sh again."
(( DRY )) || drew "${THEME:-your theme}"

# ── 7. Services ─────────────────────────────────────────────────────────
step "Services"
for unit in "$ROOT"/systemd/*; do
    dst="$CONFIG/systemd/user/$(basename "$unit")"
    if cmp -s "$unit" "$dst" 2>/dev/null; then
        same "$(tilde "$dst")"
    else
        run mkdir -p "$CONFIG/systemd/user"
        run install -m644 "$unit" "$dst"
        did "Copied $(basename "$unit")"
    fi
done
if (( CHROOT )); then   # what `systemctl --user enable` does, without a user manager
    if [[ -L $CONFIG/systemd/user/default.target.wants/rofi-apps.path ]]; then
        same "rofi-apps.path"
    else
        run mkdir -p "$CONFIG/systemd/user/default.target.wants"
        run ln -sfn ../rofi-apps.path "$CONFIG/systemd/user/default.target.wants/rofi-apps.path"
        did "Turned on the rofi app filter (it starts at first login)"
    fi
else
    run systemctl --user daemon-reload
    if systemctl --user is-enabled -q rofi-apps.path 2>/dev/null && systemctl --user is-active -q rofi-apps.path 2>/dev/null; then
        same "rofi-apps.path"
    else
        live systemctl --user enable --now rofi-apps.path ||
            die "systemctl couldn't turn on the rofi app filter (rofi-apps.path). Fix what it says above, then run install.sh again."
        did "Turned on the rofi app filter"
    fi
fi
live "$CONFIG/rofi/scripts/apps-filter.py" || warn "The rofi app filter failed; it runs again when you next install an app"
live xdg-user-dirs-update || warn "xdg-user-dirs-update failed, so folders like ~/Downloads may be missing"

enable_units() {   # turn on the units that are installed; with --no-packages some may not be
    local u
    for u in "$@"; do
        if ! systemctl cat "$u" &>/dev/null; then
            warn "$u isn't installed, so it isn't turned on"
        elif systemctl is-enabled -q "$u" 2>/dev/null; then
            same "$u"
        else
            live sudo systemctl enable "$u" ||
                die "systemctl couldn't turn on $u. Fix what it says above, then run install.sh again."
            did "Turned on $u"
        fi
    done
}
enable_units NetworkManager bluetooth power-profiles-daemon   # network, Bluetooth, battery drawers
if (( WITH_PRINTING )); then   # CUPS starts on first use; avahi lets it find network printers
    enable_units cups.socket avahi-daemon.service
fi
enable_units paccache.timer   # weekly: keep the last 3 versions of each package
if (( CHROOT )); then                            # clock synced over NTP (systemd-timesyncd)
    enable_units systemd-timesyncd
elif [[ $(timedatectl show -p NTP --value 2>/dev/null) == yes ]]; then
    same "Clock sync (NTP)"
else
    live sudo timedatectl set-ntp true ||
        die "timedatectl couldn't turn on clock sync. Fix what it says above, then run install.sh again."
    did "Turned on clock sync (NTP)"
fi
# logind leaves the lid and the sleep key to Hyprland, which locks or (rice.toml [power]) suspends
if cmp -s "$ROOT/logind/rice.conf" /etc/systemd/logind.conf.d/rice.conf; then
    same /etc/systemd/logind.conf.d/rice.conf
else
    run sudo install -Dm644 "$ROOT/logind/rice.conf" /etc/systemd/logind.conf.d/rice.conf
    did "The lid and sleep key are left to Hyprland"
    warn "The lid and sleep-key settings take effect after a reboot"
fi

# ── 8. Login screen and shell ───────────────────────────────────────────
step "Login screen and shell"
# The project's config has a YOUR_USER placeholder: autologin this machine's user.
greetd_conf=$(sed "s/^user = .*/user = \"$USER\"/" "$ROOT/greetd/config.toml")
if [[ "$(cat /etc/greetd/config.toml 2>/dev/null)" == "$greetd_conf" ]]; then
    same /etc/greetd/config.toml
else
    # keep every earlier version: into this run's backup folder, not over one .bak
    if [[ -f /etc/greetd/config.toml ]]; then
        run mkdir -p "$BACKUP/etc/greetd"
        run sudo cp /etc/greetd/config.toml "$BACKUP/etc/greetd/config.toml"
        (( DRY )) || sudo chown "$USER" "$BACKUP/etc/greetd/config.toml"
    fi
    if (( DRY )); then note "write /etc/greetd/config.toml (autologin $USER)"
    else printf '%s\n' "$greetd_conf" | sudo tee /etc/greetd/config.toml >/dev/null; fi
    did "greetd logs you in as $USER, then hyprlock asks for your password"
fi
# Only one display manager can own the login screen
current=
[[ -L /etc/systemd/system/display-manager.service ]] &&   # none on a fresh install
    current=$(readlink -f /etc/systemd/system/display-manager.service)
if [[ -n $current && $current != */greetd.service ]]; then
    live sudo systemctl disable "$(basename "$current")" ||
        die "systemctl couldn't turn off $(basename "$current"). Fix what it says above, then run install.sh again."
    did "Turned off $(basename "$current"): greetd shows the login screen now"
fi
enable_units greetd

# Quiet boot: no boot text or cursor on the console while greetd starts Hyprland.
# Only systemd-boot entries are handled; on GRUB add them by hand. Listed with
# sudo: the ESP is often mounted readable by root only.
QUIET_BOOT=( quiet loglevel=3 systemd.show_status=auto rd.udev.log_level=3 )
asroot=( sudo ); (( DRY )) && asroot=()   # a dry run never asks for the password
mapfile -t entries < <("${asroot[@]}" find /boot/loader/entries -name '*.conf' 2>/dev/null || true)
if (( ! ${#entries[@]} )); then
    if (( DRY )); then note "Dry run: /boot is read as root on a real run, so boot entries aren't checked"
    else warn "No systemd-boot entries found. Add these to your kernel command line by hand: ${QUIET_BOOT[*]}"; fi
fi
for entry in "${entries[@]}"; do
    opts=" $("${asroot[@]}" sed -n 's/^options[[:space:]]*//p' "$entry" | tr '\n' ' ') "
    missing=()
    for o in "${QUIET_BOOT[@]}"; do [[ $opts == *" $o "* ]] || missing+=( "$o" ); done
    if (( ${#missing[@]} )); then
        run sudo sed -i "/^options/ s/\$/ ${missing[*]}/" "$entry"
        did "Quiet boot: added ${missing[*]} to $(basename "$entry")"
    else
        same "$entry"
    fi
done

# hyppuccin's shell is fish with the starship prompt. Only bash (Arch's default)
# is switched; a shell you picked yourself stays.
login_shell=$(getent passwd "$USER" | cut -d: -f7)
case $login_shell in
    */fish) ok "fish is your shell" ;;
    */bash|*/sh|"")
        if [[ -x /usr/bin/fish ]] || (( DRY )); then
            run sudo usermod -s /usr/bin/fish "$USER"
            did "fish is your shell from your next login (back to bash: chsh -s /bin/bash)"
        else
            warn "fish isn't installed, so your shell stays $login_shell (sudo pacman -S fish starship)"
        fi ;;
    *) ok "Your shell stays $login_shell (hyppuccin's is fish: chsh -s /usr/bin/fish)" ;;
esac

# ── Done ────────────────────────────────────────────────────────────────
last "Done" "$(took)"
if (( CHROOT )); then info "Leave the chroot and reboot: Hyprland starts locked, so type your password and you're home."
else info "Reboot: Hyprland starts locked, so type your password and you're home."; fi
if [[ -d $BACKUP ]]; then note "Replaced files are in $(tilde "$BACKUP")"; fi
if [[ -n $LOG ]]; then note "Everything it printed: $(tilde "$LOG")"; fi
