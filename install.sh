#!/usr/bin/env bash
# install.sh — set up this Hyprland desktop (Hyprland, Waybar + drawers, rofi,
# swaync, kitty, theming, greetd autologin + hyprlock as the login screen) on an Arch install.
#
#   ./install.sh              do everything (asks for your sudo password)
#   ./install.sh --dry-run    only print what would be done
#   ./install.sh --no-packages   skip pacman/paru (links, settings, services only)
#   ./install.sh --with-ai    also the optional Claude apps (ai/: a claude.ai window and a
#                             Claude Code window; unofficial, not affiliated with Anthropic)
#   ./install.sh --with-printing   also printing (CUPS + network printer discovery);
#                             Settings shows a Printing page once it's installed
#   ./install.sh --chroot     inside arch-chroot on a fresh install (arch-install.sh
#                             runs it so; detected automatically): no running session needed
#
# Run it as your normal user from wherever this project folder lives; the
# config links point at this folder, so keep it there afterwards. Safe to run
# again: installed packages are skipped, correct links are left alone, and
# anything it would replace is moved to ~/.local/state/rice-install-backup-<date>/.
#
# What it does:
#   1. packages      what the desktop uses (+ paru, which the update tools call)
#   2. links         ~/.config/<app> → this project, `rice` on PATH
#   3. settings      GTK / Qt / KDE fonts and icon theme, gsettings
#   4. icons         builds the Papirus-Crossing icon theme
#   5. wallpaper     copies the hyppuccin wallpapers, makes sure the configured one exists
#   6. rice apply    renders every theme module
#   7. user units    rofi app filter
#   8. system        NetworkManager + Bluetooth (the bar uses them), login screen
#
# Only the desktop. Not handled (on purpose): your other apps, drivers, firewall,
# shell setup, your own wallpapers, Wi-Fi/VPN profiles and other personal data.
set -euo pipefail

ROOT=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
BACKUP="$HOME/.local/state/rice-install-backup-$(date +%Y%m%d-%H%M%S)"
DRY=0
PACKAGES=1
CHROOT=0
WITH_AI=0
WITH_PRINTING=0
for arg in "$@"; do
    case $arg in
        --dry-run) DRY=1 ;;
        --no-packages) PACKAGES=0 ;;
        --chroot) CHROOT=1 ;;
        --with-ai) WITH_AI=1 ;;
        --with-printing) WITH_PRINTING=1 ;;
        -h|--help) sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "unknown option: $arg (see --help)"; exit 1 ;;
    esac
done

# ── Packages ────────────────────────────────────────────────────────────
# Everything the desktop's configs, keybinds and scripts call.

HYPRLAND=(  # the session, and what its config starts or binds to keys
    hyprland hypridle hyprlock hyprpaper hyprshot hyprshutdown hyprsunset
    hyprpolkitagent polkit xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
    xdg-user-dirs kitty dolphin rofi rofi-calc rofi-emoji swaync qt6ct
    cliphist wl-clipboard libnotify desktop-file-utils
    ffmpeg      # wallpaper picker thumbnails (setwall)
    neovim      # quick note (SUPER+SHIFT+N)
    swayosd     # volume pop-up on the media keys
    satty       # screenshot annotation (SUPER+Print)
)
BAR=(       # Waybar, its modules and the click drawers
    waybar python python-gobject gtk4 gtk4-layer-shell jq curl playerctl ddcutil
    pacman-contrib pipewire pipewire-pulse wireplumber libpulse
    rtkit       # realtime priority for PipeWire (no crackle under load)
    power-profiles-daemon   # battery drawer: Saver / Balanced / Performance
    networkmanager bluez bluez-utils
)
RICE=( python-jinja )                           # the `rice` theme tool
AI=( webkitgtk-6.0 vte4 )                       # only with --with-ai: ai/claude-chat (claude.ai window), ai/claude-code (embedded terminal)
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
    "hyprpolkitagent:$CONFIG/hyprpolkitagent"
    "gtk-3.0/gtk.css:$CONFIG/gtk-3.0/gtk.css"
    "gtk-4.0/gtk.css:$CONFIG/gtk-4.0/gtk.css"
    "qt6ct/colors/rice.conf:$CONFIG/qt6ct/colors/rice.conf"
    "rice:$HOME/.local/bin/rice"
    "settings/rice-settings:$HOME/.local/bin/rice-settings"
)
AI_LINKS=(  # only with --with-ai
    "ai/claude-chat:$HOME/.local/bin/claude-chat"
    "ai/claude-code:$HOME/.local/bin/claude-code"
)
(( WITH_AI )) || AI=()
(( WITH_PRINTING )) || PRINT=()

# ── Helpers ─────────────────────────────────────────────────────────────
bold=$'\e[1m'; dim=$'\e[2m'; green=$'\e[32m'; yellow=$'\e[33m'; red=$'\e[31m'; off=$'\e[0m'
step() { printf '\n%s==> %s%s\n' "$bold" "$*" "$off"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '    %s! %s%s\n' "$yellow" "$*" "$off"; }
die()  { printf '%serror: %s%s\n' "$red" "$*" "$off" >&2; exit 1; }
run()  {   # run a command, or just show it with --dry-run
    if (( DRY )); then printf '    %s$ %s%s\n' "$dim" "$*" "$off"; else "$@"; fi
}

backup() {   # move an existing file/folder out of the way, keeping its path
    local target=$1 rel=${1#"$HOME"/}
    run mkdir -p "$BACKUP/$(dirname "$rel")"
    run mv "$target" "$BACKUP/$rel"
    warn "moved old $target to $BACKUP/$rel"
}

link() {   # link <project path> <target>
    local src="$ROOT/$1" dst=$2
    [[ -e $src ]] || { warn "missing in project, skipped: $1"; return; }
    if [[ -L $dst && $(readlink -f "$dst") == "$(readlink -f "$src")" ]]; then
        info "${dim}ok${off}  $dst"
        return
    fi
    run mkdir -p "$(dirname "$dst")"
    if [[ -e $dst || -L $dst ]]; then backup "$dst"; fi
    run ln -s "$src" "$dst"
    info "${green}link${off} $dst → $src"
}

write_file() {   # write_file <path> <content>; backs up a different existing file
    local dst=$1 content=$2
    if [[ -f $dst && ! -L $dst ]] && [[ "$(cat "$dst")" == "$content" ]]; then
        info "${dim}ok${off}  $dst"
        return
    fi
    run mkdir -p "$(dirname "$dst")"
    if [[ -e $dst || -L $dst ]]; then backup "$dst"; fi
    if (( DRY )); then info "${dim}write $dst${off}"; else printf '%s\n' "$content" > "$dst"; fi
    info "${green}wrote${off} $dst"
}

toml_get() {   # toml_get <section> <key> from rice.toml (simple "key = value" lines)
    sed -nE "/^\[$1\]/,/^\[/ s/^\s*$2\s*=\s*\"?([^\"#]*[^\" #])\"?.*/\1/p" "$ROOT/rice.toml" | head -1
}

# ── Checks ──────────────────────────────────────────────────────────────
[[ $EUID -ne 0 ]] || die "run this as your normal user, not root (it uses sudo where needed)"
command -v pacman >/dev/null || die "this script is for Arch Linux (pacman not found)"
[[ -f $ROOT/rice.toml ]] || die "rice.toml not found next to install.sh"
(( DRY )) && printf '%sDry run: nothing is changed.%s\n' "$yellow" "$off"
# Inside arch-chroot there is no running systemd, user session or D-Bus: user
# units are enabled by symlink, NTP by unit, gsettings through a private bus.
systemd-detect-virt -q --chroot 2>/dev/null && CHROOT=1
(( CHROOT )) && info "Inside a chroot: session-only steps are done offline"
# arch-install.sh's temporary passwordless sudo must never outlive the install
# (a killed install or power loss skips its cleanup): remove a leftover one.
if (( ! CHROOT )) && [[ -e /etc/sudoers.d/99-hyppuccin-install ]]; then
    warn "removing a leftover passwordless-sudo rule from an interrupted install"
    (( DRY )) || sudo rm -f /etc/sudoers.d/99-hyppuccin-install
fi
if (( ! DRY )); then
    sudo -v || die "sudo is needed for packages and system services"
    # keep the sudo timestamp alive while the script runs
    while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &
fi

# ── 1. Packages ─────────────────────────────────────────────────────────
if (( PACKAGES )); then
    step "Packages"
    # pipewire-pulse replaces pulseaudio (and pipewire-jack jack2): --noconfirm alone
    # answers "no" to "remove the conflicting package?" and the whole install stops.
    conflicts=$(pacman -Qq pulseaudio pulseaudio-bluetooth jack2 2>/dev/null || true)
    ask=()
    if [[ -n $conflicts ]]; then
        warn "replacing $(echo $conflicts) with PipeWire (the bar's sound controls need it)"
        ask=( --ask 4 )                     # 4 = ALPM_QUESTION_CONFLICT_PKG: yes, replace
    fi
    run sudo pacman -Syu --needed --noconfirm "${ask[@]}" base-devel git \
        "${HYPRLAND[@]}" "${BAR[@]}" "${RICE[@]}" "${AI[@]}" "${PRINT[@]}" "${LOGIN[@]}" "${LOOK[@]}"

    # paru: SUPER+U and the bar's updates module use it for AUR updates
    if ! command -v paru >/dev/null; then
        step "paru (AUR helper)"
        if (( DRY )); then
            info "${dim}\$ git clone https://aur.archlinux.org/paru-bin.git && makepkg -si${off}"
        else
            tmp=$(mktemp -d)
            trap 'rm -rf "$tmp"' EXIT          # also when the build fails
            git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$tmp/paru-bin"
            (cd "$tmp/paru-bin" && makepkg -si --noconfirm)
            rm -rf "$tmp"; trap - EXIT
        fi
    fi
else
    step "Packages: skipped (--no-packages)"
fi

# ── 2. Links ────────────────────────────────────────────────────────────
step "Config links"
for pair in "${LINKS[@]}"; do link "${pair%%:*}" "${pair#*:}"; done
if (( WITH_AI )); then for pair in "${AI_LINKS[@]}"; do link "${pair%%:*}" "${pair#*:}"; done; fi
# setwall: the wallpaper picker, also on PATH (rofi menus and docs call it so)
link "hypr/scripts/setwall.sh" "$HOME/.local/bin/setwall"   # fixes a stale/dangling link too
run mkdir -p "$HOME/.local/state/rice"     # state the desktop writes (keybind list, layouts, monitors)
# Launcher entry for the settings app (absolute path: ~/.local/bin isn't on the
# session's PATH, so rofi couldn't find a bare `rice-settings`)
desktop="$HOME/.local/share/applications/rice-settings.desktop"
if (( DRY )); then info "${dim}write $desktop${off}"; else
    mkdir -p "$(dirname "$desktop")"
    printf '%s\n' "[Desktop Entry]" "Type=Application" "Name=Settings" \
        "Comment=Appearance, bar, weather, displays, night light, sound, Wi-Fi and Bluetooth" \
        "Exec=$HOME/.local/bin/rice-settings" "Icon=preferences-system" "Categories=Settings;" \
        "StartupWMClass=rice.settings" > "$desktop"
    info "${green}wrote${off} $desktop"
fi
# Launcher entries for the two Claude apps (ai/, only with --with-ai)
(( WITH_AI )) && for spec in "rice-claude|Claude|Chat with Claude (claude.ai)|claude-chat|internet-chat|rice.claude" \
            "rice-claude-code|Claude Code|Pick a project, then Claude Code runs there|claude-code|terminal|rice.claude-code"; do
    IFS='|' read -r id name comment bin icon class <<< "$spec"
    desktop="$HOME/.local/share/applications/$id.desktop"
    if (( DRY )); then info "${dim}write $desktop${off}"; continue; fi
    printf '%s\n' "[Desktop Entry]" "Type=Application" "Name=$name" "Comment=$comment" \
        "Exec=$HOME/.local/bin/$bin" "Icon=$icon" "Categories=Network;Utility;" \
        "StartupWMClass=$class" > "$desktop"
    info "${green}wrote${off} $desktop"
done
(( ! WITH_AI )) || command -v claude >/dev/null || [[ -x $HOME/.local/bin/claude ]] ||
    warn "Claude Code isn't installed (the Claude Code app needs it): curl -fsSL https://claude.ai/install.sh | bash, then run \`claude\` once to log in"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) warn "~/.local/bin is not on your PATH; add it so \`rice\` works in a terminal" ;; esac

# ── 3. Toolkit settings (files apps rewrite themselves, so written, not linked) ──
step "GTK, Qt and KDE settings"
UI_FONT=$(toml_get font ui); MONO_FONT=$(toml_get font mono)
UI_FONT=${UI_FONT:-Ubuntu Nerd Font}; MONO_FONT=${MONO_FONT:-UbuntuMono Nerd Font Mono}
MONO_FAMILY=${MONO_FONT% Mono}   # Qt/KDE want the family name without the " Mono" variant
ICONS=Papirus-Crossing
PT=12   # toolkit font size in points (the bar and drawers use rice.toml's font.size in px)

write_file "$CONFIG/gtk-3.0/settings.ini" "[Settings]
gtk-font-name=$UI_FONT $PT
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle=hintslight
gtk-xft-rgba=rgb
gtk-application-prefer-dark-theme=1
gtk-icon-theme-name=$ICONS
gtk-theme-name=Adwaita-dark"

write_file "$CONFIG/gtk-4.0/settings.ini" "[Settings]
gtk-font-name=$UI_FONT $PT
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle=hintslight
gtk-xft-rgba=rgb
gtk-font-rendering=manual
gtk-hint-font-metrics=true
gtk-application-prefer-dark-theme=1
gtk-icon-theme-name=$ICONS"

qfont() { echo "$1,$2,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"; }
if [[ -f $CONFIG/qt6ct/qt6ct.conf ]]; then
    info "${dim}ok${off}  $CONFIG/qt6ct/qt6ct.conf (exists, left as is)"
else
    write_file "$CONFIG/qt6ct/qt6ct.conf" "[Appearance]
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
fi

if [[ -f $CONFIG/kdeglobals ]]; then
    info "${dim}ok${off}  $CONFIG/kdeglobals (exists, left as is)"
else
    write_file "$CONFIG/kdeglobals" "[General]
font=$(qfont "$UI_FONT" $PT)
menuFont=$(qfont "$UI_FONT" $PT)
smallestReadableFont=$(qfont "$UI_FONT" 10)
toolBarFont=$(qfont "$UI_FONT" $PT)
fixed=$(qfont "$MONO_FAMILY" $PT)

[Icons]
Theme=$ICONS"
fi

if command -v gsettings >/dev/null; then
    GSET=(gsettings)   # no session bus (chroot, TTY): give gsettings a private one
    [[ -n ${DBUS_SESSION_BUS_ADDRESS:-} ]] || GSET=(dbus-run-session -- gsettings)
    for kv in "gtk-theme 'Adwaita-dark'" "icon-theme '$ICONS'" "color-scheme 'prefer-dark'" \
              "cursor-size 18" "font-name '$UI_FONT $PT'" "monospace-font-name '$MONO_FAMILY $PT'"; do
        run "${GSET[@]}" set org.gnome.desktop.interface ${kv%% *} "${kv#* }"
    done
    info "gsettings: dark theme, $ICONS icons, fonts"
fi

# ── 4. Icon theme ───────────────────────────────────────────────────────
step "Icon theme ($ICONS)"
if [[ -f $HOME/.local/share/icons/$ICONS/index.theme ]]; then
    info "${dim}ok${off}  already built"
elif [[ -d /usr/share/icons/Papirus-Dark ]]; then
    run "$ROOT/tools/icon-folders.sh"
else
    warn "papirus-icon-theme isn't installed; run tools/icon-folders.sh after installing it"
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
    info "${dim}ok${off}  ${#shipped[@]} hyppuccin wallpapers in ${WALLS/#$HOME/\~}"
fi
WP=$(toml_get wallpaper path); WP_ABS=${WP/#\~/$HOME}
if [[ -n $WP && -f $WP_ABS ]]; then
    info "${dim}ok${off}  $WP"
elif [[ -f $ROOT/wallpapers/$DEFAULT_WALL ]]; then
    new="~/Pictures/wallpapers/$DEFAULT_WALL"
    run sed -i -E "/^\[wallpaper\]/,/^\[/ s|^(\s*path\s*=\s*)\"[^\"]*\"|\1\"$new\"|" "$ROOT/rice.toml"
    warn "$WP not found; using $new instead (change it later with SUPER+W)"
else
    warn "$WP not found and no wallpapers in the project; the background stays plain"
fi

# ── 6. Render theme modules ─────────────────────────────────────────────
step "rice apply"
run "$ROOT/rice" apply

# ── 7. User services ────────────────────────────────────────────────────
step "User services"
for unit in "$ROOT"/systemd/*; do
    dst="$CONFIG/systemd/user/$(basename "$unit")"
    if ! cmp -s "$unit" "$dst" 2>/dev/null; then
        run mkdir -p "$CONFIG/systemd/user"
        run install -m644 "$unit" "$dst"
        info "${green}copied${off} $(basename "$unit")"
    fi
done
if (( CHROOT )); then   # what `systemctl --user enable` does, without a user manager
    run mkdir -p "$CONFIG/systemd/user/default.target.wants"
    run ln -sfn ../rofi-apps.path "$CONFIG/systemd/user/default.target.wants/rofi-apps.path"
    info "${green}enabled${off} rofi-apps.path (starts at first login)"
else
    run systemctl --user daemon-reload
    run systemctl --user enable --now rofi-apps.path
fi
run "$CONFIG/rofi/scripts/apps-filter.py" || warn "rofi app filter failed; it runs again on the next app install"
run xdg-user-dirs-update

# ── 8. System services and login screen (sudo) ──────────────────────────
step "System services"
enable() {   # enable units that are installed; with --no-packages some may not be
    local u
    for u in "$@"; do
        if systemctl cat "$u" &>/dev/null; then run sudo systemctl enable "$u"
        else warn "$u isn't installed, not enabled"; fi
    done
}
enable NetworkManager bluetooth power-profiles-daemon   # network, Bluetooth, battery drawers
if (( WITH_PRINTING )); then   # CUPS starts on first use; avahi lets it find network printers
    enable cups.socket avahi-daemon.service
fi
enable paccache.timer        # weekly: keep the last 3 versions of each package
if (( CHROOT )); then                            # clock synced over NTP (systemd-timesyncd)
    run sudo systemctl enable systemd-timesyncd
else
    run sudo timedatectl set-ntp true
fi
# No suspend (black screen on resume with NVIDIA + dock): the lid locks via Hyprland instead
if ! cmp -s "$ROOT/logind/rice.conf" /etc/systemd/logind.conf.d/rice.conf; then
    run sudo install -Dm644 "$ROOT/logind/rice.conf" /etc/systemd/logind.conf.d/rice.conf
    warn "logind lid/sleep-key settings take effect after a reboot"
fi

step "Login screen (greetd autologin + hyprlock)"
# The project's config names its author's user; autologin this machine's user instead.
greetd_conf=$(sed "s/^user = .*/user = \"$USER\"/" "$ROOT/greetd/config.toml")
if [[ "$(cat /etc/greetd/config.toml 2>/dev/null)" != "$greetd_conf" ]]; then
    # keep every earlier version: into this run's backup folder, not over one .bak
    if [[ -f /etc/greetd/config.toml ]]; then
        run mkdir -p "$BACKUP/etc/greetd"
        run sudo cp /etc/greetd/config.toml "$BACKUP/etc/greetd/config.toml"
        (( DRY )) || sudo chown "$USER" "$BACKUP/etc/greetd/config.toml"
    fi
    if (( DRY )); then info "${dim}write /etc/greetd/config.toml (autologin $USER)${off}"
    else printf '%s\n' "$greetd_conf" | sudo tee /etc/greetd/config.toml >/dev/null; fi
fi
# Only one display manager can own the login screen
current=
[[ -L /etc/systemd/system/display-manager.service ]] &&   # none on a fresh install
    current=$(readlink -f /etc/systemd/system/display-manager.service)
if [[ -n $current && $current != */greetd.service ]]; then
    run sudo systemctl disable "$(basename "$current")"
fi
enable greetd

# Quiet boot: no boot text or cursor on the console while greetd starts Hyprland.
# Only systemd-boot entries are handled; on GRUB add them by hand. Listed with
# sudo: the ESP is often mounted readable by root only.
QUIET_BOOT=( quiet loglevel=3 systemd.show_status=auto rd.udev.log_level=3 )
asroot=sudo; (( DRY )) && asroot=   # a dry run never asks for the password
entries=$($asroot find /boot/loader/entries -name '*.conf' 2>/dev/null || true)
if (( DRY )); then info "${dim}(dry run: /boot is read as root on a real run; boot entries not checked)${off}"
elif [[ -z $entries ]]; then warn "no systemd-boot entries found; add to your kernel command line by hand: ${QUIET_BOOT[*]}"; fi
for entry in $entries; do
    opts=" $($asroot sed -n 's/^options[[:space:]]*//p' "$entry" | tr '\n' ' ') "
    missing=()
    for o in "${QUIET_BOOT[@]}"; do [[ $opts == *" $o "* ]] || missing+=( "$o" ); done
    if (( ${#missing[@]} )); then run sudo sed -i "/^options/ s/\$/ ${missing[*]}/" "$entry"; fi
done

# ── Done ────────────────────────────────────────────────────────────────
step "Done"
if (( CHROOT )); then info "Leave the chroot and reboot: Hyprland starts locked, so type your password and you're home."
else info "Reboot: Hyprland starts locked, so type your password and you're home."; fi
[[ -d $BACKUP ]] && info "Replaced files were saved in $BACKUP"
info "Not restored: your apps, shell setup, wallpapers in ~/Pictures/wallpapers, Wi-Fi/VPN profiles."
