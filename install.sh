#!/usr/bin/env bash
# install.sh sets up the hyppuccin desktop on an Arch install: Hyprland, the bar
# and its drawers, the menus, the notifications, kitty, the theming, and greetd, which
# logs you in with hyprlock as the login screen.
#
#   ./install.sh              do everything (asks for your sudo password)
#   ./install.sh --dry-run    only print what would be done
#   ./install.sh --verbose    show everything as it happens: what's already in place,
#                             and pacman's own output (always in the log either way)
#   ./install.sh --no-packages   skip pacman, and do the rest
#   ./install.sh --with-printing   also printing (CUPS + network printer discovery),
#                             which Settings → Printing needs
#   ./install.sh --chroot     as part of arch-install.sh, inside arch-chroot: no running
#                             session needed, and the title and the ending are
#                             arch-install.sh's (a chroot is also detected by itself)
#
# Run it as your normal user, from wherever this project folder lives. The config
# links point at this folder, so keep it there afterwards. It's safe to run again:
# installed packages are skipped, correct links are left alone, and anything it
# would replace is moved to ~/.local/state/rice-install-backup-<date>/.
# Everything it prints, and everything the programs it runs print, is kept in
# ~/.local/state/rice/install-<date>.log (the last five).
#
# What it does:
#   1. packages      what the desktop uses. Once, it also removes what it used before (OLD, below)
#   2. programs      builds hyppuccin's own programs into bin/
#   3. links         ~/.config/<app> → this project, `rice` and `hyppuccin` on PATH
#   4. settings      GTK / Qt / KDE settings files (first-run fonts), icon theme
#   5. icons         builds the Papirus-Crossing icon theme
#   6. wallpaper     copies the hyppuccin wallpapers, makes sure the configured one exists
#   7. rice apply    renders every theme module, and sets app fonts, light/dark, accessibility
#   8. services      notifications, NetworkManager, Bluetooth, NTP, the lid to Hyprland
#   9. login         login screen, quiet boot, fish as your shell in place of bash
#                    (a shell you chose stays)
#
# Your other apps and personal files stay as they are.
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)

# ── Look: DESIGN.md → Terminal output (title, step, did, ok, same, warn, die,
# live, last …), shared with `hyppuccin` (tools/term.vala) and arch-install.sh ──
LOG=   # one from your environment isn't this script's to write in
# shellcheck source=tools/term.sh
. "$ROOT/tools/term.sh"

CONFIG=${XDG_CONFIG_HOME:-}; [[ $CONFIG == /* ]] || CONFIG=$HOME/.config   # as the programs take it: a whole path, or the usual one
BACKUP="$HOME/.local/state/rice-install-backup-$(date +%Y%m%d-%H%M%S)"
DRY=0
VERBOSE=0
PACKAGES=1
CHROOT=0
PART=0      # --chroot: a part of arch-install.sh, which prints the title and the ending
WITH_PRINTING=0
for arg in "$@"; do
    case $arg in
        --dry-run) DRY=1 ;;
        -v|--verbose) VERBOSE=1 ;;
        --no-packages) PACKAGES=0 ;;
        --chroot) CHROOT=1 PART=1 ;;
        --with-printing) WITH_PRINTING=1 ;;
        -h|--help) sed -n '2,/^set -euo/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
        *) die "Unknown option $arg. See ./install.sh --help." 2 ;;
    esac
done
(( PART )) && under   # its steps (1/9 …) line up under arch-install.sh's last one (5/5)
: "${USER:=$(id -un)}"   # unset under `env -i` and some su/runuser setups

# ── Packages ────────────────────────────────────────────────────────────
# Everything the desktop's configs, shortcuts and scripts call.

HYPRLAND=(  # the session, and what its config starts or binds
    hyprland hypridle hyprlock hyprpaper hyprshutdown hyprsunset
    hyprpolkitagent polkit xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
    xdg-user-dirs kitty tmux qt6ct
    cliphist wl-clipboard libnotify desktop-file-utils
    ffmpeg      # the wallpaper picker's previews
    libqalculate   # the calculator menu (qalc)
    neovim      # the editor (nvim/, hyppuccin's own setup)
    ripgrep fd tree-sitter-cli unzip   # Neovim: search in files, find files, syntax parsers, Mason
    grim        # screenshots: reads the screen
    btop        # the system monitor the health drawer opens
    less        # the health drawer's and Settings' lists of errors
)
BAR=(       # the bar, its drawers, the menus and the volume pop-up (desktop/)
    gtk4 gtk4-layer-shell json-glib jq curl playerctl ddcutil brightnessctl
    pacman-contrib pipewire pipewire-pulse wireplumber libpulse
    rtkit       # realtime priority for PipeWire (no crackle under load)
    power-profiles-daemon   # battery drawer: Saver / Balanced / Performance
    networkmanager bluez bluez-utils
    gocryptfs   # the vault: encrypts what's in it
)
VALA=( vala )                                   # hyppuccin's programs are built from Vala (make, in base-devel)
SH=( fish starship )                            # the shell: fish (fish/) with the starship prompt (starship/)
PRINT=( cups avahi )                            # only with --with-printing: CUPS, avahi finds network printers
LOGIN=( greetd )                                # autologin into a locked Hyprland (hyprlock is the login screen; seats via logind)
HEALTH=( udisks2 fwupd )                        # Settings → Health check: the drives' own health reports, firmware updates
VIEWER=( glycin poppler-glib )                  # the viewer: pictures (glycin, which GTK reads them with too) and PDFs
MUSIC=( gst-plugins-base gst-plugins-good gst-libav taglib )   # Music: plays MP3, FLAC, Ogg, Opus, WAV, AAC; reads their tags
BROWSER=( webkitgtk-6.0 ublock-origin )           # Browser: WebKit draws the sites; uBlock Origin's lists keep ads out
VIDEOS=( mpv )                                  # Videos: plays them
LOOK=(      # fonts and icons
    ttf-ubuntu-nerd ttf-ubuntu-mono-nerd ttf-nerd-fonts-symbols
    noto-fonts noto-fonts-cjk noto-fonts-emoji papirus-icon-theme breeze-icons
)

# What the desktop used before 3.0, and its folder in ~/.config. hyppuccin installed them, so it
# removes them too: once, where it was set up already. One with a config of your own there is yours.
# An update from 2.x leaves hyppuccin's old folder there as a copy (its theme.*.tmpl tells): that's
# not one of your own, and it goes to the backup folder, with what you may have changed in it
OLD=( waybar:waybar rofi-calc:rofi rofi-emoji:rofi rofi:rofi swaync:swaync swayosd:swayosd paru-bin:paru )
OLD_SHOTS=( hyprshot:hyprshot satty:satty )     # the same for screenshots, before 3.03

# ── Config links: project path → ~/.config path ─────────────────────────
# Whole folders where the app's config lives entirely in the project; single
# files where the app also keeps its own state next to them.
LINKS=(
    "hypr:$CONFIG/hypr"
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
    "bin/rice:$HOME/.local/bin/rice"
    "bin/hyppuccin:$HOME/.local/bin/hyppuccin"   # `hyppuccin update`: newer hyppuccin, your settings kept
    "bin/rice-settings:$HOME/.local/bin/rice-settings"
    "bin/aur:$HOME/.local/bin/aur"   # aur: installs packages from the AUR
    "bin/notes:$HOME/.local/bin/notes"   # Notes: writes and finds your notes, in the terminal
    "bin/files:$HOME/.local/bin/files"   # Files: finds, copies and moves your files, in the terminal
    "bin/viewer:$HOME/.local/bin/viewer"   # the viewer: shows a picture or a PDF
    "bin/browser:$HOME/.local/bin/browser"   # Browser: opens a site
    "bin/music:$HOME/.local/bin/music"   # Music: plays your music, in the terminal
    "bin/videos:$HOME/.local/bin/videos"   # Videos: finds your videos and plays them in mpv, from the terminal
    "bin/logs:$HOME/.local/bin/logs"   # Logs: shows the logs hyppuccin keeps, in the terminal
    "hypr/scripts/setwall.sh:$HOME/.local/bin/setwall"   # sets a wallpaper, or opens the wallpaper picker
)
(( WITH_PRINTING )) || PRINT=()

# ── Helpers ─────────────────────────────────────────────────────────────
# What this script leaves running or lying around is undone on any exit:
# the sudo keep-alive and live()'s scratch file.
KEEPALIVE=''
cleanup() {
    if [[ -n $KEEPALIVE ]]; then kill "$KEEPALIVE" 2>/dev/null || true; fi
    rm -f "$LIVE_OUT"
}
trap cleanup EXIT

backup() {   # move an existing file/folder out of the way, keeping its path
    local target=$1 rel=${1#"$HOME"/}
    run mkdir -p "$BACKUP/$(dirname "$rel")"
    run mv "$target" "$BACKUP/$rel"
    if (( DRY )); then did "Would move your old $(tilde "$target") to $(tilde "$BACKUP/$rel")"
    else warn "Moved your old $(tilde "$target") to $(tilde "$BACKUP/$rel")"; fi
}

make_room() {   # make_room <path>: its folder exists, and whatever was there is backed up
    run mkdir -p "$(dirname "$1")"
    if [[ -e $1 || -L $1 ]]; then backup "$1"; fi
}

LINKED=()   # every link link() made, for link_each's line

link() {   # link <project path> <target>
    local src="$ROOT/$1" dst=$2
    # a dry run hasn't built what's in bin/, and a real one would have by now
    [[ -e $src || ( $DRY == 1 && $1 == bin/* ) ]] || { warn "$1 is missing from the project, so it isn't linked. Copy it back from hyppuccin's repository, then run install.sh again."; return; }
    if [[ $dst -ef $src ]]; then   # already the project's file, also through a linked folder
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

put() {   # put <file> <path>: a copy of it there, whole or not at all: a half one, after a
          # stop or on a full disk, would pass for yours on the next run
    local new; new=$(dirname "$2")/.$(basename "$2").new
    run install -Dm644 "$1" "$new"   # what's left of it after a failure is written over next time
    run mv -T "$new" "$2"
}

equal() {   # equal <text> <text> [ERE]: the same, apart from lines matching ERE
    if [[ -z ${3:-} ]]; then [[ $1 == "$2" ]]; return; fi
    [[ $(grep -Ev -- "$3" <<<"$1") == "$(grep -Ev -- "$3" <<<"$2")" ]]
}

write_file() {   # write_file <path> <content> [ERE]; backs up a different existing file.
                 # Lines matching ERE are kept up to date by `rice apply`: they don't count.
    local dst=$1 content=$2 synced=${3:-} new
    new=$(dirname "$dst")/.$(basename "$dst").new
    if [[ -f $dst && ! -L $dst ]] && equal "$(<"$dst")" "$content" "$synced"; then
        same "$(tilde "$dst")"
        return
    fi
    if (( ! DRY )); then
        run mkdir -p "$(dirname "$dst")"
        printf '%s\n' "$content" > "$new" || die "$(tilde "$dst") couldn't be written. Fix what it says above, then run install.sh again."
    fi
    make_room "$dst"
    run mv "$new" "$dst"
    if (( SUM )); then WROTE+=( "$dst" ); each "Wrote $(tilde "$dst")"; else did "Wrote $(tilde "$dst")"; fi
}

SUM=0 WROTE=()   # SUM=1: write_file's lines are summed up by wrote_line (--verbose lists each)
wrote_line() {   # wrote_line <one> <many> <where>: "Wrote 10 app drawer entries in …"
    local n=${#WROTE[@]}
    SUM=0 WROTE=()
    if (( n == 1 )); then did "Wrote 1 $1 in $3"; elif (( n )); then did "Wrote $n $2 in $3"; fi
}

write_once() {   # write_once <path> <content>: only if missing; after that the app owns it
    if [[ -f $1 ]]; then same "$(tilde "$1") (already there, left as is)"; else write_file "$1" "$2"; fi
}

TOML_TEXT='"(([^"\\]|\\.)*)"'   # a text in quotes, which may hold \" and \\
toml_get() {   # toml_get <section> <key> from rice.toml (key = "text" or 'text' lines)
    sed -nE "/^\[$1\]/,/^\[/ { s/^\s*$2\s*=\s*'([^']*)'.*/\1/; t p; s/^\s*$2\s*=\s*$TOML_TEXT.*/\1/; T; s/\\\\([\"\\\\])/\1/g; :p; p }" "$ROOT/rice.toml" | head -1
}

names() {   # names WORD…: "a, b and c", or "a, b, c and 12 more"
    local n=$#
    if (( n > 4 )); then printf '%s, %s, %s and %d more' "$1" "$2" "$3" $((n - 3)); return; fi
    if (( n == 1 )); then printf '%s' "$1"; return; fi
    local all=( "$@" ) last=${!#}
    local IFS=,; printf '%s and %s' "${all[*]:0:n-1}" "$last" | sed 's/,/, /g'
}

# ── Checks ──────────────────────────────────────────────────────────────
STEPS=9
if (( ! DRY && EUID )); then   # everything it prints, and the programs it runs: the last five runs
    LOG="$HOME/.local/state/rice/install-$(date +%Y%m%d-%H%M%S).log"
    mkdir -p "${LOG%/*}"
    ls -1t "${LOG%/*}"/install-*.log 2>/dev/null | tail -n +5 | xargs -r -d '\n' rm -f -- || true   # none yet on a first run
    : > "$LOG"
fi
(( PART )) || title "Set up hyppuccin" "$( [[ -f $ROOT/VERSION ]] && printf '%s · ' "$(<"$ROOT/VERSION")")$(tilde "$ROOT")"
[[ $EUID -ne 0 ]] || die "This was started as root. Run it as your normal user, and it asks for sudo where it needs it."
command -v pacman >/dev/null || die "pacman wasn't found. Run this on Arch Linux."
[[ -f $ROOT/rice.toml ]] || die "rice.toml is missing from $(tilde "$ROOT"). Run install.sh from a complete copy of hyppuccin."
for pair in "${LINKS[@]}"; do   # its link would take the place of the project itself
    [[ $ROOT/ != "${pair#*:}"/* ]] || die "hyppuccin's own link goes in $(tilde "${pair#*:}"), and this folder is there. Move the folder somewhere else, like ~/.hyppuccin, then run install.sh again."
done
# Inside arch-chroot there is no running systemd or user session: nobody is told to
# read their units again, and NTP is turned on by its unit.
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
REMOVE=$PACKAGES
if (( PACKAGES )); then
    # pipewire-pulse replaces pulseaudio: --noconfirm alone
    # answers "no" to "remove the conflicting package?" and the whole install stops.
    conflicts=$(pacman -Qq pulseaudio pulseaudio-bluetooth 2>/dev/null || true)
    ask=()
    if [[ -n $conflicts ]]; then
        if (( DRY )); then did "Would replace ${conflicts//$'\n'/ } with PipeWire, which the bar's sound controls need"
        else warn "Replacing ${conflicts//$'\n'/ } with PipeWire, which the bar's sound controls need"; fi
        ask=( --ask 4 )                     # 4 = ALPM_QUESTION_CONFLICT_PKG: yes, replace
    fi
    # base-devel and git: aur builds packages from the AUR with them
    PKGS=( base-devel git "${HYPRLAND[@]}" "${BAR[@]}" "${VALA[@]}" "${SH[@]}" "${PRINT[@]}" "${LOGIN[@]}" "${HEALTH[@]}" "${VIEWER[@]}" "${MUSIC[@]}" "${VIDEOS[@]}" "${BROWSER[@]}" "${LOOK[@]}" )
    mapfile -t new < <(pacman -T "${PKGS[@]}" 2>/dev/null || true)   # the ones not installed yet
    live sudo pacman -Syu --needed --noconfirm "${ask[@]}" "${PKGS[@]}" ||
        die "pacman couldn't install the packages. Fix what it says above, then run install.sh again."
    if (( DRY )); then   # what the pacman line above would do (--verbose shows the line)
        if (( ${#new[@]} )); then did "Would update the system and install $(names "${new[@]}")"
        else did "Would update the system"; fi
    else
        if (( ${#new[@]} )); then did "Installed ${#new[@]} new package$( (( ${#new[@]} == 1 )) || echo s): $(names "${new[@]}")"; fi
        if (( ${#PKGS[@]} > ${#new[@]} )); then ok "$(( ${#PKGS[@]} - ${#new[@]} )) already installed, and the system is up to date"
        else ok "The system is up to date"; fi
    fi
    # One that came with another app is marked as wanted too: removing that app
    # (pacman -Rs) took gtk4-layer-shell along, and the bar with it (2026-12-17)
    mapfile -t came_along < <(pacman -Qdq "${PKGS[@]}" 2>/dev/null || true)
    if (( ${#came_along[@]} )); then
        if live sudo pacman -D --asexplicit "${came_along[@]}"; then
            did "Set ${#came_along[@]} package$( (( ${#came_along[@]} == 1 )) || echo s) to stay when you remove another app: $(names "${came_along[@]}")"
        else
            warn "pacman couldn't mark $(names "${came_along[@]}") as wanted. Removing another app could take them along."
            REMOVE=0   # so nothing is removed now either: the next run asks again
        fi
    fi
fi
remove_old() {   # remove_old <version> <package>:<its folder in ~/.config>…
    local before=$1 pair dir one old=() copies=() gone=()
    local marker=$HOME/.local/state/rice/before-$before-removed   # it's done, or there was nothing of hyppuccin's
    shift
    if [[ ! -e $marker && ! $CONFIG/hypr -ef $ROOT/hypr ]]; then   # a first install: a waybar that's here is yours
        old_done "$marker"
        return 0
    fi
    if [[ -s $marker ]] || (( ! REMOVE )); then return 0; fi
    for pair in "$@"; do
        dir=$CONFIG/${pair#*:}
        if [[ -L $dir && $(readlink "$dir") == "$ROOT"/* ]]; then   # hyppuccin's own link, to a folder that's gone
            [[ -e $dir ]] || run rm -f "$dir"
        elif [[ ! -L $dir && ( -e $dir/theme.css.tmpl || -e $dir/theme.rasi.tmpl || -e $dir/config.toml.tmpl ) ]]; then
            [[ " ${copies[*]} " == *" ${pair#*:} "* ]] || copies+=( "${pair#*:}" )
        elif [[ -e $dir || -L $dir || -e $marker ]]; then continue; fi
        if pacman -Qq "${pair%%:*}" &>/dev/null; then old+=( "${pair%%:*}" ); fi
    done
    # -u leaves one that another app needs, and -s takes along the parts nobody else does
    if (( ${#old[@]} )) && ! live sudo pacman -Rsu --noconfirm "${old[@]}"; then
        warn "pacman couldn't remove $(names "${old[@]}"), which the desktop used before $before. They do no harm, and the next install.sh tries again."
        return 0
    fi
    for one in "${old[@]}"; do
        if (( DRY )) || ! pacman -Qq "$one" &>/dev/null; then gone+=( "$one" ); fi
    done
    if (( ${#gone[@]} && DRY )); then did "Would remove $(names "${gone[@]}"), which the desktop used before $before"
    elif (( ${#gone[@]} )); then did "Removed $(names "${gone[@]}"), which the desktop used before $before"; fi
    for one in "${copies[@]}"; do   # one that another app needs keeps its folder
        if (( DRY )) || ! pacman -Qq "$one" &>/dev/null; then backup "$CONFIG/$one"; fi
    done
    old_done "$marker"
}
old_done() {   # with a word in it: the first 3.01 left it empty, and had kept the ones with a copy
    run mkdir -p "${1%/*}"
    (( DRY )) || echo done > "$1"
}
remove_old 3.0 "${OLD[@]}"
remove_old 3.03 "${OLD_SHOTS[@]}"
(( PACKAGES )) || note "Skipped (--no-packages)"

# ── 2. Programs ─────────────────────────────────────────────────────────
# hyppuccin's programs, built from its Vala (desktop/, settings/, tools/…) into bin/
step "Programs"
live make -C "$ROOT" -j"$(nproc)" ||
    die "hyppuccin's programs didn't build. Fix what make says above, then run install.sh again."
if (( DRY )); then did "Would build hyppuccin's programs into bin/"
else
    built=$(grep -c '^  valac ' "$LIVE_OUT" || true)   # make says one line for each it builds
    if (( built )); then did "Built $built program$( (( built == 1 )) || echo s) into bin/"
    else ok "hyppuccin's programs are already built"; fi
fi

# ── 3. Links ────────────────────────────────────────────────────────────
step "Config links"
# A first install takes over the keyboard the system has: your password is typed on it at the
# lock screen, where a US one would be another password. After that it's yours (Settings →
# Input devices), and one you've set in rice.toml already stays.
keyboard() {
    local x11=/etc/X11/xorg.conf.d/00-keyboard.conf rules=/usr/share/X11/xkb/rules/base.lst
    local keymap='' layouts='' variants='' found list=() i one
    # layouts whose letters aren't Latin (each layout of base.lst, asked of xkbcli compile-keymap)
    local other_letters='^(af|am|ara|bd|bg|brai|bt|by|eg|et|ge|gn|gr|il|in|iq|ir|kg|kh|kz|la|lk|ma|mk|mm|mn|mv|my|np|pk|rs|ru|sy|th|tj|tz|ua|uz)(:|$)'
    known() {   # known LAYOUT VARIANT: whether xkb has it ("" is the layout itself)
        awk -v l="$1" -v v="$2" '/^!/ { part = $2 } part == "layout" && $1 == l && v == "" { ok = 1 }
            part == "variant" && v != "" && $1 == v && $2 == l ":" { ok = 1 } END { exit !ok }' "$rules" 2>/dev/null
    }
    grep -Eq '^layouts\s*=\s*\["us"\]' "$ROOT/rice.toml" || return 0
    if [[ -f $x11 ]]; then   # localectl's, or the installer's
        layouts=$(sed -n 's/.*"XkbLayout"[[:space:]]*"\([^"]*\)".*/\1/p' "$x11")
        variants=$(sed -n 's/.*"XkbVariant"[[:space:]]*"\([^"]*\)".*/\1/p' "$x11")
    fi
    if [[ -z $layouts ]]; then
        keymap=$(sed -n 's/^KEYMAP=//p' /etc/vconsole.conf 2>/dev/null | tr -d "\"'" || true)
        [[ -n $keymap && $keymap != us ]] || return 0
        # systemd's own list of which console keymap is which layout
        read -r layouts variants < <(awk -v k="$keymap" '$1 == k && !n++ { print $2, $4 }' /usr/share/systemd/kbd-model-map 2>/dev/null) || true
        if [[ -z $layouts && ! -e $rules && $DRY == 1 ]]; then   # xkb comes with the packages, and knows the rest then
            did "Set the keyboard to the console's, $keymap"; return
        fi
        if [[ -z $layouts ]]; then   # one that's named after its layout: fr-bepo
            one=${keymap#"${keymap%%-*}"}; one=${one#-}
            if known "${keymap%%-*}" "$one"; then
                layouts=${keymap%%-*} variants=$one
            fi
        fi
    fi
    [[ $variants != - ]] || variants=
    found=$layouts
    IFS=, read -ra layouts <<<"$layouts"
    IFS=, read -ra variants <<<"$variants"
    for i in "${!layouts[@]}"; do
        one=${layouts[i]}
        # a variant xkb doesn't have (systemd's list names some) would leave no keyboard at all
        if [[ -n ${variants[i]:-} ]] && { [[ ! -e $rules ]] || known "$one" "${variants[i]}"; }; then one+=:${variants[i]}; fi
        [[ $one =~ ^[A-Za-z0-9_:-]+$ ]] && list+=( "$one" )
    done
    if [[ ${list[0]:-} =~ $other_letters && ${list[0]} != *:latin* ]]; then   # us first: the password was typed in Latin letters
        layouts=( us )
        for one in "${list[@]}"; do [[ $one == us ]] || layouts+=( "$one" ); done
        list=( "${layouts[@]}" )
    fi
    if (( ! ${#list[@]} )); then
        warn "Which keyboard ${keymap:-$found} is couldn't be told, so the desktop's is us. Type your password as on a US keyboard, then pick yours in Settings → Input devices."
    elif [[ ${list[*]} != us ]]; then
        one=$(printf ', "%s"' "${list[@]}")
        run sed -i --follow-symlinks -E "/^\[input\]/,/^\[/ s|^(layouts[[:space:]]*=[[:space:]]*)\[[^]]*\]|\1[${one:2}]|" "$ROOT/rice.toml"
        if (( ${#list[@]} == 1 )); then did "Set the keyboard to ${list[0]}, as the system has it"
        else did "Set the keyboards to $(names "${list[@]}"). ${list[0]} comes first, and Alt + Shift switches"; fi
    fi
}
# hyppuccin's own link, or its folder in a new place with the settings you had. A link to another one, and a rice.toml
# still as it came, is a fresh clone: its us is nobody's choice. Without git nobody can tell, and a keyboard that's asked
# about once too often does less harm than a lock screen that can't be typed in
set_up_before() {
    local changed=0
    if [[ $CONFIG/hypr -ef $ROOT/hypr ]]; then return 0; fi
    if [[ ! -L $CONFIG/hypr ]]; then return 1; fi
    if [[ -e $CONFIG/hypr && ! -e $(dirname "$(readlink -f "$CONFIG/hypr")")/rice.toml ]]; then return 1; fi   # your dotfiles
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$ROOT" rev-parse --verify -q HEAD >/dev/null 2>&1 || return 1   # diff says 1 there too
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$ROOT" diff --quiet HEAD -- rice.toml 2>/dev/null || changed=$?
    (( changed == 1 ))
}
set_up_before || keyboard
link_each "${LINKS[@]}"
run mkdir -p "$HOME/.local/state/rice"     # state the desktop writes (layouts, monitors, logs)

# App drawer entries. Exec is an absolute path: ~/.local/bin isn't on the session's
# PATH, so the app drawer couldn't find a bare `rice-settings`.
exec_path() {   # exec_path <path>: as Exec= wants it, in quotes when it has a space or a sign in it
    local p=$1 c
    if [[ $p == *[^[:alnum:]_./~+@:,=-]* ]]; then
        p=${p//\\/\\\\\\\\}
        for c in '"' '`' '$'; do p=${p//"$c"/\\\\"$c"}; done
        p="\"${p//%/%%}\""
    fi
    printf '%s' "$p"
}
desktop_entry() {   # desktop_entry <id> <name> <comment> <command> <icon> <categories> [<window class>] [<line>…]
    local more='' line
    for line in "${@:8}"; do more+=$'\n'"$line"; done
    write_file "$HOME/.local/share/applications/$1.desktop" "[Desktop Entry]
Type=Application
Name=$2
Comment=$3
Exec=$4
Icon=$5
Categories=$6${7:+
StartupWMClass=$7}$more"
}
SUM=1
desktop_entry rice-settings Settings "Appearance, bar, weather, displays, night light, sound, Wi-Fi and Bluetooth" \
    "$(exec_path "$HOME/.local/bin/rice-settings")" preferences-system "Settings;" rice.settings
# hyppuccin's tools (bin/desktop, hypr/scripts): no keys of their own (DESIGN.md → Stock keys only),
# so they open from here; Settings → Shortcuts gives them keys
tools="$CONFIG/hypr/scripts"
desktop_entry hyppuccin-screenshot-region "Region screenshot" "Drag over it, and it's saved to Pictures/Screenshots and copied" \
    "$(exec_path "$ROOT/bin/desktop") screenshot region" accessories-screenshot "Utility;"
desktop_entry hyppuccin-screenshot-window "Window screenshot" "Click it, and it's saved to Pictures/Screenshots and copied" \
    "$(exec_path "$ROOT/bin/desktop") screenshot window" accessories-screenshot "Utility;"
desktop_entry hyppuccin-screenshot-screen "Full screenshot" "The screen in use, saved to Pictures/Screenshots and copied" \
    "$(exec_path "$ROOT/bin/desktop") screenshot screen" accessories-screenshot "Utility;"
# Draw on screenshot and satty went in 3.03: its entry, and the link to a folder that's gone
drawing="$HOME/.local/share/applications/hyppuccin-screenshot-draw.desktop"
if grep -qs '^Exec=.*/screenshot\.sh"\{0,1\} draw$' "$drawing"; then run rm -f "$drawing"; fi
if [[ -L $CONFIG/satty && ! -e $CONFIG/satty && $(readlink "$CONFIG/satty") == "$ROOT"/* ]]; then run rm -f "$CONFIG/satty"; fi
desktop_entry hyppuccin-clipboard "Clipboard history" "What you copied since you logged in. Pick one to copy it again" \
    "$(exec_path "$tools/pick.sh") clipboard" diodon "Utility;"
desktop_entry hyppuccin-emoji Emoji "Pick one to copy it" "$(exec_path "$tools/pick.sh") emoji" face-smile-big "Utility;"
desktop_entry hyppuccin-calculator Calculator "Type a sum, and Enter copies the result" \
    "$(exec_path "$tools/pick.sh") calculator" accessories-calculator "Utility;"
# Files, Music and Videos open the folders, songs and videos no other app was chosen for (Settings →
# Default apps), so Files is Super + E's too. Their types are that page's (tools/mimeapps.vala). Notes lists
# none: it opens a text file (%f) only once it's chosen
songs="audio/mpeg;audio/flac;audio/ogg;audio/x-vorbis+ogg;audio/x-opus+ogg;audio/vnd.wave;audio/mp4;audio/aac"
films="video/mp4;video/matroska;video/webm;video/quicktime;video/vnd.avi;video/mpeg;video/ogg"
desktop_entry hyppuccin-notes "Notes" "Write and find your notes" "kitty --class notes -e $(exec_path "$ROOT/bin/notes") %f" \
    accessories-notes "Utility;" notes
desktop_entry hyppuccin-files "Files" "Find, copy and move your files" "kitty --class files -e $(exec_path "$ROOT/bin/files") %f" \
    system-file-manager "Utility;" files "MimeType=inode/directory;"
desktop_entry hyppuccin-music "Music" "Plays your music" "kitty --class music -e $(exec_path "$ROOT/bin/music") %f" \
    multimedia-audio-player "AudioVideo;Audio;Player;" music "MimeType=$songs;"
desktop_entry hyppuccin-videos "Videos" "Finds your videos and plays them" "kitty --class videos -e $(exec_path "$ROOT/bin/videos") %f" \
    multimedia-video-player "AudioVideo;Video;" videos "MimeType=$films;"
desktop_entry hyppuccin-logs "Logs" "Shows the logs hyppuccin keeps" "kitty --class logs -e $(exec_path "$ROOT/bin/logs")" \
    utilities-log-viewer "System;" logs
# The viewer opens the pictures and PDFs no other app was chosen for, and keeps out of
# the app drawer: on its own, it has nothing to show. Settings → Default apps offers it
pictures="image/png;image/jpeg;image/gif;image/webp;image/bmp;image/tiff;image/svg+xml;image/avif;image/heif;image/jxl"
desktop_entry hyppuccin-viewer "Viewer" "Shows a picture or a PDF" "$(exec_path "$ROOT/bin/viewer") %f" \
    image-viewer "Graphics;Viewer;" rice.viewer "MimeType=$pictures;application/pdf;" "NoDisplay=true"
# Browser lists no types, so links keep opening where they do: Settings → Default apps offers it
desktop_entry hyppuccin-browser "Browser" "Opens a site, to look something up and read it" "$(exec_path "$ROOT/bin/browser") %u" \
    web-browser "Network;WebBrowser;" rice.browser
desktop_entry hyppuccin-quick-note "Quick note" "Write something down. It goes in quicknotes.md, in your notes" \
    "$(exec_path "$tools/quicknote.sh")" accessories-notes "Utility;" quicknote
desktop_entry hyppuccin-focus-mode "Focus mode" "Hides the bar and the gaps, and silences notifications. Open it again, and they come back" \
    "$(exec_path "$tools/focus.sh")" weather-clear-night "Utility;"
wrote_line "app drawer entry" "app drawer entries" "$(tilde "$HOME/.local/share/applications")"
# GIO finds which app opens a type through this folder's mimeinfo.cache (desktop-file-utils)
live update-desktop-database "$HOME/.local/share/applications" ||
    warn "update-desktop-database didn't run, so folders, pictures, songs, videos and PDFs open where they did. Run install.sh again."

# ── 4. Toolkit settings (files apps rewrite themselves, so written, not linked) ──
step "GTK, Qt and KDE settings"
UI_FONT=$(toml_get font ui); MONO_FONT=$(toml_get font mono)
UI_FONT=${UI_FONT:-Ubuntu Nerd Font}; MONO_FONT=${MONO_FONT:-UbuntuMono Nerd Font Mono}
MONO_FAMILY=${MONO_FONT% Mono}   # Qt/KDE want the family name without the " Mono" variant
ICONS=Papirus-Crossing
# First-run font size, 12 pt (= 16 px). `rice apply` (step 7) then sets the GTK and Qt
# font lines from rice.toml [font] gtk_size / qt_size and [accessibility] text_scale.
PT=12
# The lines of settings.ini that `rice apply` keeps in sync (font, light/dark, cursor):
# changes there are no reason to replace the file.
GTK_SYNCED='^gtk-(font-name|application-prefer-dark-theme|theme-name|cursor-theme-name)='
# Greyscale font smoothing (gtk-xft-rgba=none): subpixel (rgb) smoothing leaves blue
# and orange fringes on text and icons, which show on the frosted backgrounds.
# GTK 4 places letters between pixels (gtk-hint-font-metrics=false), as Qt and macOS do:
# the spacing the font was drawn with, not rounded to whole pixels.

SUM=1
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
gtk-hint-font-metrics=false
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
wrote_line "settings file" "settings files" "$(tilde "$CONFIG")"

# gsettings: only the icon theme here. `rice apply` sets the rest from rice.toml
# (fonts, light/dark, cursor size); setting them here too would flip running apps
# back and forth on every rerun, and a cursor size set here would stick, because
# `rice apply` only pushes accessibility values that changed in rice.toml.
if command -v gsettings >/dev/null; then
    if [[ $(gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null) == "'$ICONS'" ]]; then
        same "The icon theme in gsettings: $ICONS"
    else
        live "${BUS[@]}" gsettings set org.gnome.desktop.interface icon-theme "$ICONS" ||   # quietly: a bus of its own talks
            die "gsettings couldn't set the icon theme. Fix what it says above, then run install.sh again."
        did "Set the icon theme in gsettings to $ICONS"
    fi
fi

# ── 5. Icon theme ───────────────────────────────────────────────────────
step "Icon theme"
if [[ -f $HOME/.local/share/icons/$ICONS/index.theme ]]; then
    ok "$ICONS already built"
elif [[ -d /usr/share/icons/Papirus-Dark ]] || (( DRY && PACKAGES )); then   # a dry run with packages: it would be there by now
    if (( DRY )); then run "$ROOT/tools/icon-folders.sh"; did "Built $ICONS in ~/.local/share/icons"
    else
        built=$("$ROOT/tools/icon-folders.sh") ||
            die "tools/icon-folders.sh couldn't build the icon theme. Fix what it says above, then run install.sh again."
        did "$built"   # its one line, in this look
    fi
else
    warn "papirus-icon-theme isn't installed. Install it, then run tools/icon-folders.sh."
fi

# ── 6. Wallpaper ────────────────────────────────────────────────────────
# The hyppuccin wallpapers (wallpapers/, drawn by tools/wallpaper.vala) are copied
# into ~/Pictures/wallpapers so the picker (Super + W) offers them; files already
# there are never overwritten. If the configured wallpaper is missing, use the
# default one so the lock screen and hyprpaper have an image.
step "Wallpaper"
WALLS=$HOME/Pictures/wallpapers
DEFAULT_WALL=hyppuccin-hacker-clean-catppuccin-mocha-4k.png
shopt -s nullglob; shipped=("$ROOT"/wallpapers/*.png); shopt -u nullglob
if (( ${#shipped[@]} )); then
    run mkdir -p "$WALLS"
    missing=0
    for w in "${shipped[@]}"; do
        [[ ! -e $WALLS/${w##*/} && ! -L $WALLS/${w##*/} ]] || continue
        put "$w" "$WALLS/${w##*/}"
        missing=$((missing + 1))
    done
    if (( missing == 1 )); then did "Copied 1 new hyppuccin wallpaper to $(tilde "$WALLS")"
    elif (( missing )); then did "Copied $missing hyppuccin wallpapers to $(tilde "$WALLS")"
    else ok "${#shipped[@]} hyppuccin wallpapers in $(tilde "$WALLS")"; fi
fi
WP=$(toml_get wallpaper path); WP_ABS=${WP/#\~/$HOME}
if [[ -n $WP && -f $WP_ABS ]]; then
    ok "Your wallpaper: $WP"
elif (( DRY )) && [[ $WP_ABS == "$WALLS/${WP_ABS##*/}" && -f $ROOT/wallpapers/${WP_ABS##*/} ]]; then
    ok "Your wallpaper: $WP"   # it would have been copied above
elif [[ -f $ROOT/wallpapers/$DEFAULT_WALL ]]; then
    wall=\~/Pictures/wallpapers/$DEFAULT_WALL   # rice.toml keeps it as ~/…, like Super + W does
    run sed -i --follow-symlinks -E "/^\[wallpaper\]/,/^\[/ s#^(\s*path\s*=\s*)($TOML_TEXT|'[^']*')#\1\"$wall\"#" "$ROOT/rice.toml"
    if (( DRY )); then did "${WP:-The wallpaper} wasn't found, so it would become $wall (change it with Super + W)"
    else warn "${WP:-The wallpaper} wasn't found, so it's now $wall (change it with Super + W)"; fi
else
    warn "${WP:-The wallpaper} wasn't found, and the project has none, so the background stays plain. Pick one with Super + W."
fi

# ── 7. Render theme modules ─────────────────────────────────────────────
step "Theme"
drew() {   # what `rice apply` did, from what it printed (LIVE_OUT); $1 = the theme
    local line apps
    while IFS= read -r line || [[ -n $line ]]; do
        case $line in
            ''|'dbus-daemon['*) ;;              # a bus of its own (BUS) says what it starts
            'Everything is up to date'*) ok "Already drawn in $1" ;;
            'Reloaded: '*) local IFS=,; read -ra apps <<<"${line#Reloaded: }"; IFS=$' \t\n'
                           did "Reloaded $(names "${apps[@]# }")" ;;
            'rice: '*) warn "${line#rice: }" ;;
            *) did "$line" ;;                   # fonts set, what's picked up on next start …
        esac
    done < "$LIVE_OUT"
}
THEME=$(sed -nE '0,/^\[/ s/^theme\s*=\s*"([^"]*)".*/\1/p' "$ROOT/rice.toml")
live "${BUS[@]}" "$ROOT/bin/rice" apply ||
    die "rice apply failed. Fix what it says above, then run install.sh again."
if (( DRY )); then did "Drew the theme modules in ${THEME:-your theme}"; else drew "${THEME:-your theme}"; fi

# ── 8. Services ─────────────────────────────────────────────────────────
step "Services"
copied=()   # summed up on one line (--verbose lists each)
for unit in "$ROOT"/systemd/*; do
    dst="$CONFIG/systemd/user/$(basename "$unit")"
    if cmp -s "$unit" "$dst" 2>/dev/null; then
        same "$(tilde "$dst")"
    else
        put "$unit" "$dst"
        copied+=( "$(basename "$unit")" )
        each "Copied $(tilde "$dst")"
    fi
done
if (( ${#copied[@]} )); then did "Copied $(names "${copied[@]}") into $(tilde "$CONFIG/systemd/user")"; fi
# who starts when an app has a notification and none runs yet. Yours comes before the system's,
# so another notification program that's installed isn't started instead
unit=org.freedesktop.Notifications.service
dst="$HOME/.local/share/dbus-1/services/$unit"
if cmp -s "$ROOT/dbus/$unit" "$dst" 2>/dev/null; then
    same "$(tilde "$dst")"
else
    # another notification program's, or your own; hyppuccin's from an earlier version just goes
    grep -qsx "SystemdService=hyppuccin-notifications.service" "$dst" || make_room "$dst"
    put "$ROOT/dbus/$unit" "$dst"
    did "Copied $unit into $(tilde "$(dirname "$dst")")"
    (( CHROOT || ${#BUS[@]} )) || run busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus ReloadConfig
fi
(( CHROOT || ${#BUS[@]} )) || run systemctl --user daemon-reload   # with no session of yours, there's nobody to tell
dirs_file=$CONFIG/user-dirs.dirs; had_dirs=0; [[ -f $dirs_file ]] && had_dirs=1
if ! live xdg-user-dirs-update; then
    warn "xdg-user-dirs-update failed, so folders like ~/Downloads may be missing. Fix what it says above, then run xdg-user-dirs-update."
elif (( had_dirs )); then same "$(tilde "$dirs_file")"
else did "Made your home folders, like ~/Downloads"; fi

TURNED_ON=() NOT_THERE=()   # what enable_units turned on, and what isn't installed: one line each
enable_units() {   # turn on the units that are installed; with --no-packages some may not be
    local u
    for u in "$@"; do
        if ! systemctl cat "$u" &>/dev/null && ! (( DRY && PACKAGES )); then   # a dry run with packages: it would be there by now
            NOT_THERE+=( "${u%.service}" )
        elif systemctl is-enabled -q "$u" 2>/dev/null; then
            same "$u"
        else
            live sudo systemctl enable "$u" ||
                die "systemctl couldn't turn on $u. Fix what it says above, then run install.sh again."
            TURNED_ON+=( "${u%.service}" )
            each "Turned on $u"
        fi
    done
}
not_there() {   # NOT_THERE on one warning, then empty
    local n=${#NOT_THERE[@]} it=it
    (( n > 1 )) && it=them
    local how="Install $it, then run install.sh again."
    (( PACKAGES )) || how="./install.sh without --no-packages installs $it."
    if (( n == 1 )); then warn "${NOT_THERE[0]} isn't installed, so it isn't turned on. $how"
    elif (( n )); then warn "$(names "${NOT_THERE[@]}") aren't installed, so they aren't turned on. $how"; fi
    NOT_THERE=()
}
turned_on() {   # TURNED_ON on one line, then empty
    if (( ${#TURNED_ON[@]} )); then did "Turned on $(names "${TURNED_ON[@]}")"; fi
    TURNED_ON=()
}
enable_units NetworkManager bluetooth power-profiles-daemon   # network, Bluetooth, battery drawers
if (( WITH_PRINTING )); then   # CUPS starts on first use; avahi lets it find network printers
    enable_units cups.socket avahi-daemon.service
fi
enable_units paccache.timer   # weekly: keep the last 3 versions of each package
if (( CHROOT )); then enable_units systemd-timesyncd; fi   # clock synced over NTP
turned_on   # what it turned on, on one line
not_there   # what isn't installed, on one line
if (( CHROOT )); then
    :   # systemd-timesyncd above: timedatectl needs a running systemd
elif [[ $(timedatectl show -p NTP --value 2>/dev/null) == yes ]]; then
    same "Clock sync (NTP)"
else
    live sudo timedatectl set-ntp true ||
        die "timedatectl couldn't turn on clock sync. Fix what it says above, then run install.sh again."
    did "Turned on clock sync (NTP)"
fi
# logind leaves the lid to Hyprland, which locks or (rice.toml [power]) suspends, and ignores the sleep key
if cmp -s "$ROOT/logind/rice.conf" /etc/systemd/logind.conf.d/rice.conf; then
    same /etc/systemd/logind.conf.d/rice.conf
else
    run sudo install -Dm644 "$ROOT/logind/rice.conf" /etc/systemd/logind.conf.d/rice.conf
    did "Turned the sleep key off, with the lid left to Hyprland"
    (( DRY )) || warn "The lid and sleep key settings take effect after a reboot"
fi

# ── 9. Login screen and shell ───────────────────────────────────────────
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
    if (( ! DRY )); then printf '%s\n' "$greetd_conf" | sudo install -Dm644 /dev/stdin /etc/greetd/config.toml ||
        die "/etc/greetd/config.toml couldn't be written. Fix what it says above, then run install.sh again."; fi
    did "Set greetd to log you in as $USER, then hyprlock asks for your password"
fi
# Only one display manager can own the login screen
current=
[[ -L /etc/systemd/system/display-manager.service ]] &&   # none on a fresh install
    current=$(readlink -f /etc/systemd/system/display-manager.service)
if [[ -n $current && $current != */greetd.service ]] && ! systemctl cat greetd &>/dev/null \
   && ! (( DRY && PACKAGES )); then   # a dry run with packages: greetd would be there by now
    warn "$(basename "$current") stays your login screen until greetd is there."
elif [[ -n $current && $current != */greetd.service ]]; then
    live sudo systemctl disable "$(basename "$current")" ||
        die "systemctl couldn't turn off $(basename "$current"). Fix what it says above, then run install.sh again."
    did "Turned off $(basename "$current"), so greetd shows the login screen"
fi
enable_units greetd
turned_on
not_there

# Quiet boot: no boot text or cursor on the console while greetd starts Hyprland.
# Only systemd-boot entries are handled; on GRUB add them by hand. Listed with
# sudo: the ESP is often mounted readable by root only.
QUIET_BOOT=( quiet loglevel=3 systemd.show_status=auto rd.udev.log_level=3 )
no_option() {   # whether opts lacks it. A loglevel=7 of yours stays
    if [[ $1 == *=* ]]; then [[ $opts != *" ${1%%=*}="* ]]; else [[ $opts != *" $1 "* ]]; fi
}
asroot=( sudo ); (( DRY )) && asroot=()   # a dry run never asks for the password
mapfile -t entries < <("${asroot[@]}" find /boot/loader/entries -name '*.conf' 2>/dev/null || true)
if (( ! ${#entries[@]} )); then
    if (( DRY )); then note "Dry run: /boot is read as root on a real run, so boot entries aren't checked"
    else
        missing=(); opts=" $(sed -nE 's/^GRUB_CMDLINE_LINUX(_DEFAULT)?=//p' /etc/default/grub 2>/dev/null | tr "\"'\n" '   ' || true) "
        for o in "${QUIET_BOOT[@]}"; do no_option "$o" && missing+=( "$o" ); done
        if (( ! ${#missing[@]} )); then same "The quiet boot, in /etc/default/grub"
        elif [[ -f /etc/default/grub ]]; then
            warn "The quiet boot is yours to add on GRUB: put ${missing[*]} in GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub, then run sudo grub-mkconfig -o /boot/grub/grub.cfg."
        else warn "No systemd-boot entries found. Add these to your kernel command line by hand: ${missing[*]}"; fi
    fi
fi
for entry in "${entries[@]}"; do
    if (( DRY )) && [[ ! -r $entry ]]; then note "Dry run: $entry is read as root on a real run, so it isn't checked"; continue; fi
    opts=" $("${asroot[@]}" sed -n 's/^options[[:space:]]*//p' "$entry" | tr '\n' ' ') "
    [[ -n ${opts// } ]] || continue   # not Linux (a UEFI shell, Windows): nothing to add to
    missing=()
    for o in "${QUIET_BOOT[@]}"; do no_option "$o" && missing+=( "$o" ); done
    if (( ${#missing[@]} )); then
        run sudo sed -i "/^options/ s/\$/ ${missing[*]}/" "$entry"
        did "Added ${missing[*]} to $(basename "$entry"), for a quiet boot"
    else
        same "$entry"
    fi
done

# hyppuccin's shell is fish with the starship prompt. Only bash (Arch's default)
# is switched; a shell you picked yourself stays.
login_shell=$(getent passwd "$USER" | cut -d: -f7 || true)   # none for a user it doesn't know
case $login_shell in
    */fish) ok "fish is your shell" ;;
    */bash|*/sh|"")
        if [[ -x /usr/bin/fish ]] || (( DRY && PACKAGES )); then
            run sudo usermod -s /usr/bin/fish "$USER"
            did "Made fish your shell from your next login (back to bash: chsh -s /bin/bash)"
        else
            warn "fish isn't installed, so your shell stays $login_shell (sudo pacman -S fish starship)"
        fi ;;
    *) ok "Your shell stays $login_shell (hyppuccin's is fish: chsh -s /usr/bin/fish)" ;;
esac

# ── Done ────────────────────────────────────────────────────────────────
_same   # the last step's "N already in place", before either ending below
if (( DRY )); then printf '\n'; note "Dry run: nothing was changed"; exit 0; fi   # as hyppuccin update --dry-run
if (( PART )); then   # arch-install.sh says it's done, and what next
    if [[ -n $LOG ]]; then note "Everything the desktop's setup printed: $(tilde "$LOG")"; fi
    exit 0
fi
last "Done" "$(took)"
if (( CHROOT )); then info "Leave the chroot and reboot: Hyprland starts locked, so type your password and you're home."
else info "Reboot: Hyprland starts locked, so type your password and you're home."; fi
if [[ -d $BACKUP ]]; then note "Replaced files are in $(tilde "$BACKUP")"; fi
if [[ -n $LOG ]]; then note "Everything it printed: $(tilde "$LOG")"; fi
