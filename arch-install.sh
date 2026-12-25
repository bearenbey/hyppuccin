#!/usr/bin/env bash
# arch-install.sh turns a fresh Arch base into hyppuccin, from inside arch-chroot.
#
# On the Arch ISO, after partitioning, mounting at /mnt and installing the base:
#
#   pacstrap -K /mnt base
#   genfstab -U /mnt >> /mnt/etc/fstab
#   arch-chroot /mnt
#   curl -fsSLO https://raw.githubusercontent.com/bearenbey/hyppuccin/main/arch-install.sh
#   bash arch-install.sh
#
# It asks a few questions, then does what the Arch install guide leaves you to
# do inside the chroot, and finishes with the hyppuccin desktop:
#
#   1. system      time zone, locale, console keymap, hostname
#   2. packages    kernel + firmware (if missing), CPU microcode, GPU driver, NetworkManager, sudo, git
#   3. users       your user (sudo through the wheel group), optional root password
#   4. boot        systemd-boot (UEFI) or GRUB (BIOS). It finds LUKS, LVM and btrfs subvolume roots
#   5. hyppuccin   cloned into ~/.hyppuccin, install.sh run as you
#
# Every step checks first and skips what's already done, so it's safe to run
# again. Answers can be preset to skip the questions, but passwords are always asked:
#
#   RICE_TZ=Europe/London RICE_LOCALE=en_GB.UTF-8 RICE_KEYMAP=uk RICE_HOST=hyppuccin \
#   RICE_USER=alice RICE_GPU=auto RICE_ROOT=locked bash arch-install.sh
#
#   RICE_GPU     auto (default: found on the PCI bus, with NVIDIA's open driver for GeForce
#                16 / RTX 20 and newer), amd, intel, nvidia or none
#   RICE_ROOT    when root has no password yet: locked (it stays so, and you use sudo) or
#                password (you type one for root). Unset, it asks
#   RICE_REPO    the repository to clone (default: github.com/bearenbey/hyppuccin), like a
#                fork or a spin. `hyppuccin update` then updates from it
#   --dry-run    only print what would be done
#   --verbose    also list what was already in place (otherwise counted on one line)
set -euo pipefail

REPO_URL=${RICE_REPO:-https://github.com/bearenbey/hyppuccin.git}

# ── Look: DESIGN.md → Terminal output. A copy of tools/term.sh's pieces (this
# script is downloaded on its own, so it can't load that file). Icons: Material
# Design glyphs where a font has them; on the console (the usual place for this),
# or without a terminal, plain marks. Colours: plain ANSI ones by meaning, since
# the project and its theme aren't here yet. Quiet text is muted (bright black).
shopt -s extglob
TERM_TTY=0; [[ -t 1 ]] && TERM_TTY=1
TERM_STEP=0 TERM_SAME=0 STEPS= LOG= DRY=0 VERBOSE=0
LIVE_OUT=${TMPDIR:-/tmp}/hyppuccin-live.$$
I_HYPPUCCIN=$'\U000F0176'   # hyppuccin itself (as Settings → About)
I_STEP=$'\U000F0142' I_OK=$'\U000F012C' I_WARN=$'\U000F0026' I_BAD=$'\U000F0159'
IN='      '                 # detail lines line up with the text after an icon
if (( ! TERM_TTY )) || [[ ${TERM:-} == linux ]] || ! fc-list -q ':charset=f0026' 2>/dev/null; then
    I_HYPPUCCIN='' I_STEP='==>' I_OK='ok' I_WARN='! ' I_BAD='error:' IN='       '
fi
B='' R='' C_accent='' C_teal='' C_green='' C_yellow='' C_red='' C_muted=''
if (( TERM_TTY )); then
    B=$'\e[1m' R=$'\e[0m' C_accent=$'\e[34m' C_teal=$'\e[36m'
    C_green=$'\e[32m' C_yellow=$'\e[33m' C_red=$'\e[31m' C_muted=$'\e[90m'
fi
LOG_STOPPED=
_log() {   # into the log, without colours
    [[ -n $LOG && -z $LOG_STOPPED ]] || return 0
    local l
    { for l; do printf '%s\n' "${l//$'\e['*([0-9;])m/}"; done >> "$LOG"; } 2>/dev/null && return
    LOG_STOPPED=1   # said once: a log that can't be written doesn't end what it's the log of
    _stderr "$(_line "$C_yellow" "$I_WARN" "The log can't be written any more, so it stops here. Is the disk full?")"
}
_line() { printf '   %s%s%s  %s\n' "$1" "$2" "$R" "$3"; }
_stderr() {   # _stderr LINE: onto stderr. Colours and icons follow stdout, so when stdout
             # is the terminal but stderr goes to a file or a pipe (`2>file`), it goes plain
    local l=$1
    if (( TERM_TTY )) && [[ ! -t 2 ]]; then
        l=${l//$'\e['*([0-9;])m/}; l=${l//"$I_BAD"/error:}; l=${l//"$I_WARN"/! }
    fi
    printf '%s\n' "$l" >&2
}
_same() {   # the line that counts what was already in place
    if (( TERM_SAME )); then _line "$C_green" "$I_OK" "$C_muted$TERM_SAME already in place$R"; fi
    TERM_SAME=0
}
title() {   # once, at the top; $2 in muted (where it installs from)
    printf '%s%s%s%s%s%s\n' "$C_accent" "${I_HYPPUCCIN:+$I_HYPPUCCIN  }" "$B" "$1" "$R" "${2:+  $C_muted$2$R}"
    _log "$1${2:+  ($2)}"
}
step() {   # counted (3/5) once STEPS is set
    _same
    local n=
    if [[ -n $STEPS ]]; then TERM_STEP=$((TERM_STEP + 1)); n=$TERM_STEP/$STEPS; fi
    printf '\n%s%s%s  %s%s%s%s\n' "$C_teal" "$I_STEP" "$R" "$B" "$1" "$R" "${n:+  $C_muted$n$R}"
    _log "" "==> $1${n:+  ($n)}"
}
_would() {   # WOULD = TEXT, or in a dry run what it would do: "Added …" → "Would add …"
    WOULD=$1
    (( DRY )) || return 0
    local verb=${1%% *} base
    case $verb in
        Added) base="add" ;; Built) base="build" ;; Copied) base="copy" ;; Downloaded) base="download" ;;
        Drew) base="draw" ;; Put) base="put" ;; Installed) base="install" ;; Linked) base="link" ;; Made) base="make" ;;
        Rebuilt) base="rebuild" ;; Reloaded) base="reload" ;; Removed) base="remove" ;; Set) base="set" ;;
        Turned) base="turn" ;; Wrote) base="write" ;;
        *) return 0 ;;
    esac
    WOULD="Would $base${1:${#verb}}"
}
_did() {   # the done line: green, or in a dry run muted, as it isn't done
    if (( DRY )); then _line "$C_muted" "$I_OK" "$C_muted$WOULD$R"; else _line "$C_green" "$I_OK" "$WOULD"; fi
}
did()  { _would "$1"; _did; _log "   ok  $WOULD"; }   # done just now
each() {   # done just now, one of many of a kind: in the log (--verbose lists each); summed up on one did line
    _would "$1"; _log "   ok  $WOULD"
    if (( VERBOSE )); then _did; fi
}
ok()   { _line "$C_green" "$I_OK" "$C_muted$1$R"; _log "   ok  $1"; }       # already so
same() {   # already in place: counted into one line at the end of the step (--verbose lists each)
    _log "   ok  $1"
    if (( VERBOSE )); then _line "$C_green" "$I_OK" "$C_muted$1$R"; else TERM_SAME=$((TERM_SAME + 1)); fi
}
warn() { _stderr "$(_line "$C_yellow" "$I_WARN" "$1")"; _log "   !   $1"; }   # on stderr
info() { printf '%s%s\n' "$IN" "$1"; _log "      $1"; }
note() { printf '%s%s%s%s\n' "$IN" "$C_muted" "$1" "$R"; _log "      $1"; }
die()  {   # what happened. What to do. $2: the exit status (2: a mistake in the arguments)
    _same
    _stderr "$C_red$I_BAD$R  $1"; _log "error: $1"
    if [[ -s $LOG ]]; then _stderr "$IN${C_muted}Everything it printed: $LOG$R"; fi
    exit "${2:-1}"
}
last() { _same; printf '\n%s%s%s  %s%s%s%s\n' "$C_green" "$I_OK" "$R" "$B" "$1" "$R" "${2:+  $C_muted$2$R}"; _log "" "ok  $1${2:+  ($2)}"; }
took() {
    local s=$SECONDS
    if (( s < 60 )); then echo "$s s"
    elif (( s < 3600 )); then echo "$((s / 60)) min $((s % 60)) s"
    else echo "$((s / 3600)) h $((s % 3600 / 60)) min"; fi
}
for arg in "$@"; do
    case $arg in
        --dry-run) DRY=1 ;;
        -v|--verbose) VERBOSE=1 ;;
        -h|--help) sed -n '2,/^set -euo/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
        *) die "Unknown option $arg. See bash arch-install.sh --help." 2 ;;
    esac
done

# ── Helpers ─────────────────────────────────────────────────────────────
run()  {   # run a command, or with --dry-run put it in the log (quoted where needed, so it
           # can be pasted), and show it with --verbose: the done line says what it would do.
           # A failure stops the script, as set -e would, but says so
    if (( ! DRY )); then "$@" || die "$1 failed, with the message above. Fix that, then run ${0##*/} again." "$?"; return; fi
    local a shown=()
    for a; do
        if [[ $a =~ ^[[:alnum:]_./:=@%+,-]+$ ]]; then shown+=( "$a" ); else shown+=( "${a@Q}" ); fi
    done
    _log "      \$ ${shown[*]}"
    if (( VERBOSE )); then printf '%s%s$ %s%s\n' "$IN" "$C_muted" "${shown[*]}" "$R"; fi
}

live() {   # live CMD…: run a program quietly: its output goes to the log, and a
           # terminal shows its latest line meanwhile. When it fails, its last lines are shown.
    if (( DRY )); then run "$@"; return; fi
    local - status=0 cols width line
    set -o pipefail
    _log "\$ $*"
    : > "$LIVE_OUT"
    if (( VERBOSE )); then   # asked for everything: all of it, as it comes
        "$@" 2>&1 </dev/null | tee "$LIVE_OUT" || status=$?
    elif (( ! TERM_TTY )); then   # no line to redraw: only into LIVE_OUT and the log
        "$@" >"$LIVE_OUT" 2>&1 </dev/null || status=$?
        if (( status )); then
            tail -n 12 "$LIVE_OUT" | while IFS= read -r line || [[ -n $line ]]; do _plain "$line"; _stderr "$IN$PLAIN"; done
        fi
    else
        cols=$(stty size </dev/tty 2>/dev/null) || cols=
        cols=${cols#* }; (( ${cols:-0} > 0 )) || cols=80
        width=$(( cols - ${#IN} - 1 )); (( width >= 20 )) || width=20
        "$@" 2>&1 </dev/null | while IFS= read -r line || [[ -n $line ]]; do
            printf '%s\n' "$line" >> "$LIVE_OUT"
            _plain "$line"
            [[ -n ${PLAIN//[[:space:]]/} ]] || continue
            printf '\r\e[K%s%s%s%s' "$IN" "$C_muted" "${PLAIN:0:width}" "$R"
        done || status=$?
        printf '\r\e[K'
        if (( status )); then
            [[ -t 2 ]] || width=   # whole lines in a file (2>FILE)
            tail -n 12 "$LIVE_OUT" | while IFS= read -r line || [[ -n $line ]]; do
                _plain "$line"; _stderr "$IN$C_muted${PLAIN:0:${width:-${#PLAIN}}}$R"
            done
        fi
    fi
    if [[ -n $LOG && -z $LOG_STOPPED ]]; then { sed '$a\' "$LIVE_OUT" >> "$LOG"; } 2>/dev/null || _log ""; fi
    return "$status"
}
_plain() {   # PLAIN = a line of program output as one plain line
    PLAIN=${1%$'\r'}; PLAIN=${PLAIN##*$'\r'}
    PLAIN=${PLAIN//$'\e['*([0-9;?])[a-zA-Z]/}; PLAIN=${PLAIN//$'\t'/ }
}

SUM=0 WROTE=()   # SUM=1: write_file's lines are summed up on one line (--verbose lists each)
write_file() {   # write_file <path> <content>: only when different
    local dst=$1 content=$2
    if [[ -f $dst && "$(cat "$dst")" == "$content" ]]; then same "$dst"; return; fi
    if (( ! DRY )); then   # whole or not at all: a half one would pass for done on the next run
        run mkdir -p "$(dirname "$dst")"
        printf '%s\n' "$content" > "$dst.new" || die "$dst couldn't be written. Fix what it says above, then run this again."
        run mv "$dst.new" "$dst"
    fi
    if (( SUM )); then WROTE+=( "$dst" ); each "Wrote $dst"; else did "Wrote $dst"; fi
}

set_line() {   # set_line <path> <KEY> <value>: that line of it, and what else you wrote there stays
    local text=''
    if [[ -s $1 ]]; then text=$(sed "/^$2=/d" "$1"); fi
    write_file "$1" "$2=$3${text:+$'\n'$text}"
}

names() {   # names WORD…: "a", "a and b", "a, b and c"
    local n=$# all=( "$@" )
    if (( n < 2 )); then printf '%s' "${1:-}"; return; fi
    local IFS=,; printf '%s and %s' "${all[*]:0:n-1}" "${all[n-1]}" | sed 's/,/, /g'
}

tty_there() { { : </dev/tty; } 2>/dev/null; }   # a terminal to answer in

ask() {   # ask VAR "question" default [validator [what it takes]]: keeps a preset value if it validates
    local var=$1 q=$2 def=$3 check=${4:-true} takes=${5:-Try again.} ans
    ans=${!var:-}
    while true; do
        if [[ -z $ans ]]; then
            tty_there || die "There's no terminal to answer in. Preset $var instead (see --help)."
            read -rp "$IN$q${def:+ [$def]}: " ans </dev/tty || { echo; die "Stopped at this question. Run this again when you're ready."; }   # Ctrl + D
            ans=${ans:-$def}
        fi
        if "$check" "$ans"; then printf -v "$var" '%s' "$ans"; return; fi
        warn "${ans:-An empty answer} isn't valid here. $takes"; ans=
    done
}

yes_no() {   # yes_no "question" y|n → 0 for yes
    local def=$2 ans=
    if tty_there; then   # with no terminal it's the default
        # keys typed before the question aren't an answer to it
        { while read -rsn 1000 -t 0.01 _ </dev/tty; do :; done; } 2>/dev/null
        read -rp "$IN$1 [$([[ $def == y ]] && echo Y/n || echo y/N)]: " ans </dev/tty || { echo; return 1; }   # Ctrl + D is no
    fi
    [[ ${ans:-$def} =~ ^[Yy] ]]
}

set_password() {   # asks until passwd succeeds; a password is always typed, so it needs a terminal
    local who=$1
    (( DRY )) && { run passwd "$who"; did "Would ask for $who's password"; return; }
    while true; do
        tty_there ||
            die "There's no terminal to type $who's password in. Run this again from a terminal."
        passwd "$who" </dev/tty && return
        warn "The password wasn't set. Try again."
    done
}

installed() { pacman -Q "$1" &>/dev/null; }
has_password() { [[ $EUID -eq 0 && $(passwd -S "$1" 2>/dev/null | awk '{print $2}') == P ]]; }   # only root can tell
has_locale() { [[ -z $(env LC_ALL="$1" locale 2>&1 >/dev/null) ]]; }   # made by locale-gen
has_hook() {   # an initramfs hook. A dry run before mkinitcpio is there goes by the hooks it comes with
    if [[ -e /etc/mkinitcpio.conf ]]; then grep -Eq "^HOOKS=.*\b$1\b" /etc/mkinitcpio.conf
    else [[ " base systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck " == *" $1 "* ]]; fi
}

valid_tz()     { [[ -f /usr/share/zoneinfo/$1 && $1 != */ ]]; }
valid_locale() { [[ $1 =~ ^[[:alnum:]_.@-]+$ ]] && grep -Eq "^#?[[:space:]]*${1//./\\.}[[:space:]]" /etc/locale.gen; }
valid_keymap() { [[ -n $(find /usr/share/kbd/keymaps -name "$1.map.gz" -print -quit 2>/dev/null) ]]; }
valid_host()   { [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; }
valid_user() {   # yours, or nobody's yet: not one the system runs a service as
    local uid
    [[ $1 =~ ^[a-z_][a-z0-9_-]{0,31}$ && $1 != root && $1 != git ]] || return 1   # git comes with its package
    uid=$(id -u "$1" 2>/dev/null || true)
    if [[ -n $uid ]]; then (( uid >= 1000 && uid != 65534 ))
    else [[ -z $(getent group "$1" || true) ]]; fi   # useradd makes a group by that name
}
valid_gpu()    { [[ $1 =~ ^(auto|amd|intel|nvidia|none)$ ]]; }

# ── Checks ──────────────────────────────────────────────────────────────
trap 'rm -f "$LIVE_OUT"' EXIT
if (( ! DRY && EUID == 0 )); then   # everything it prints, and the programs it runs
    LOG=/var/log/hyppuccin-install.log
    (umask 077; : > "$LOG")   # RICE_REPO can have a password in it
fi
src=${REPO_URL#https://}; title "Install hyppuccin" "${src%.git}"
command -v pacman >/dev/null || die "pacman wasn't found. Run this on Arch Linux, inside arch-chroot."
if [[ $EUID -ne 0 ]]; then
    (( DRY )) || die "This needs root. Run it as root inside arch-chroot."
    warn "Not root, so the dry run can't read everything"
fi
if ! systemd-detect-virt -q --chroot 2>/dev/null; then
    warn "This doesn't look like arch-chroot. It's made for a fresh install."
    (( DRY )) || yes_no "Continue anyway?" n || { note "Nothing was changed"; exit 1; }
fi
curl -fsI --max-time 10 https://archlinux.org >/dev/null || die "There's no internet connection. Connect, then run this again."

# ── Questions ───────────────────────────────────────────────────────────
step "A few questions"
cur_tz=$(readlink /etc/localtime 2>/dev/null | sed 's|.*/zoneinfo/||' || true); cur_tz=${cur_tz:-UTC}
ask RICE_TZ     "Time zone (Region/City)" "$cur_tz" valid_tz "It has to be a region and a city, like Europe/Paris."
# what's set already is what Enter keeps: a second run changes nothing you chose in the first
cur_locale=$(sed -n 's/^LANG=//p' /etc/locale.conf 2>/dev/null | tail -n 1 | tr -d "\"'" || true)
valid_locale "$cur_locale" || cur_locale=en_US.UTF-8   # C.UTF-8, or none: nothing you chose
ask RICE_LOCALE "Locale" "$cur_locale" valid_locale "It has to be one of those in /etc/locale.gen, like en_GB.UTF-8."
cur_keymap=$(sed -n 's/^KEYMAP=//p' /etc/vconsole.conf 2>/dev/null | tail -n 1 | tr -d "\"'" || true)
valid_keymap "$cur_keymap" || cur_keymap=us
ask RICE_KEYMAP "Keyboard (console keymap)" "$cur_keymap" valid_keymap "It has to be a console keymap, like us, uk or de-latin1."
cur_host=$(cat /etc/hostname 2>/dev/null || true)
cur_host=${cur_host,,}; valid_host "$cur_host" || cur_host=hyppuccin   # Enter never offers one that would be refused
ask RICE_HOST   "Hostname" "$cur_host" valid_host "It takes small letters, digits and -."
cur_user=$(getent passwd 1000 | cut -d: -f1 || true)
valid_user "$cur_user" || cur_user=
ask RICE_USER   "Your username" "${cur_user:-}" valid_user "It takes small letters, digits, _ and -, begins with a letter, and can't be root or one the system uses."
RICE_ROOT=${RICE_ROOT:-}   # asked at step 3 when it isn't set (and root has no password)
[[ -z $RICE_ROOT || $RICE_ROOT =~ ^(locked|password)$ ]] ||
    die "RICE_ROOT is $RICE_ROOT. Set it to locked or password, or leave it out to be asked."

# GPU: Hyprland needs a working Mesa or NVIDIA driver
gpus=$(lspci -mm 2>/dev/null | grep -Ei '"(VGA|3D|Display)' || true)
RICE_GPU=${RICE_GPU:-auto}; valid_gpu "$RICE_GPU" || die "RICE_GPU is $RICE_GPU. Set it to auto, amd, intel, nvidia or none."
GPU_PKGS=( mesa )
want_gpu() { [[ $RICE_GPU == "$1" || ( $RICE_GPU == auto && $gpus == *"$2"* ) ]]; }
want_gpu intel "Intel"    && GPU_PKGS+=( vulkan-intel intel-media-driver )
{ want_gpu amd "AMD" || want_gpu amd "ATI"; } && GPU_PKGS+=( vulkan-radeon libva-mesa-driver )
# NVIDIA's open driver runs the GeForce 16 and RTX 20 series (Turing) and newer: the
# PCI device IDs from 0x1e00 on. Detected, not asked; the summary below shows the choice.
nvidia_ids=$(lspci -mm -n -d 10de: 2>/dev/null | awk '$2 ~ /^"03/ { gsub(/"/, "", $4); print $4 }' || true)
nvidia_new=0
for id in $nvidia_ids; do (( 16#$id >= 16#1e00 )) && nvidia_new=1; done
NVIDIA=0
if [[ $RICE_GPU == nvidia ]] || { [[ $RICE_GPU == auto ]] && (( nvidia_new )); }; then
    NVIDIA=1; GPU_PKGS+=( nvidia-open-dkms nvidia-utils libva-nvidia-driver )
elif [[ $RICE_GPU == auto && -n $nvidia_ids ]]; then
    warn "This NVIDIA card is older than the GeForce 16 series, so it runs on Mesa (nouveau)."
    info "For NVIDIA's own driver, install a legacy one from the AUR after setup." >&2   # the warning's second line
fi

UEFI=0; [[ -d /sys/firmware/efi/efivars ]] && UEFI=1
grub_disk() {   # the disk /boot is on: GRUB goes in its boot sector
    local src
    src=$(findmnt -no SOURCE /boot 2>/dev/null || findmnt -no SOURCE /)
    lsblk -rsno NAME,TYPE "${src%%\[*}" | awk '$2 == "disk" && !n++ {print $1}'
}
if (( UEFI )); then loader="systemd-boot (UEFI)"
else
    disk=$(grub_disk 2>/dev/null || true)
    loader="GRUB (BIOS)${disk:+ on /dev/$disk}"
fi
printf '\n'
info "Time zone ${B}$RICE_TZ${R} · locale ${B}$RICE_LOCALE${R} · keymap ${B}$RICE_KEYMAP${R}"
info "Hostname ${B}$RICE_HOST${R} · user ${B}$RICE_USER${R} · GPU ${B}${GPU_PKGS[*]}${R}"
info "Boot loader ${B}$loader${R}"
(( DRY )) || tty_there || has_password "$RICE_USER" ||
    die "There's no terminal to type $RICE_USER's password in. Run this again from a terminal."
(( DRY )) || yes_no "Go ahead?" y || { note "Nothing was changed"; exit 1; }
STEPS=5   # the steps below are counted (1/5 …)

# ── 1. System ───────────────────────────────────────────────────────────
step "Time zone, locale, keymap, hostname"
if [[ $(readlink /etc/localtime 2>/dev/null) == "/usr/share/zoneinfo/$RICE_TZ" ]]; then same "Time zone $RICE_TZ"
else run ln -sf "/usr/share/zoneinfo/$RICE_TZ" /etc/localtime; did "Set the time zone to $RICE_TZ"; fi
live hwclock --systohc || warn "The hardware clock couldn't be set. The time comes from the network once it's on."

locale_re=${RICE_LOCALE//./\\.}
if grep -Eq "^${locale_re}[[:space:]]" /etc/locale.gen && has_locale "$RICE_LOCALE"; then same "Locale $RICE_LOCALE"
else
    run sed -i -E "s/^#[[:space:]]*(${locale_re}[[:space:]])/\1/" /etc/locale.gen
    live locale-gen || die "locale-gen failed. Fix what it says above, then run this again."
    did "Set up the locale $RICE_LOCALE"
fi
SUM=1
set_line /etc/locale.conf LANG "$RICE_LOCALE"
set_line /etc/vconsole.conf KEYMAP "$RICE_KEYMAP"
write_file /etc/hostname "$RICE_HOST"
SUM=0
if (( ${#WROTE[@]} )); then did "Wrote $(names "${WROTE[@]}")"; fi

# ── 2. Packages ─────────────────────────────────────────────────────────
step "Packages"
PKGS=( base-devel sudo git networkmanager man-db "${GPU_PKGS[@]}" )
KERNELS=()
for k in linux linux-lts linux-zen linux-hardened; do installed "$k" && KERNELS+=( "$k" ); done
if (( ! ${#KERNELS[@]} )); then KERNELS=( linux ); PKGS+=( linux ); fi
installed linux-firmware || PKGS+=( linux-firmware )
case $(grep -m1 vendor_id /proc/cpuinfo || true) in
    *GenuineIntel*) PKGS+=( intel-ucode ) ;;
    *AuthenticAMD*) PKGS+=( amd-ucode ) ;;
esac
PKGS+=( sof-firmware )   # the sound of most laptops since 2019
(( NVIDIA )) && for k in "${KERNELS[@]}"; do PKGS+=( "$k-headers" ); done
(( UEFI )) || PKGS+=( grub )
# faster downloads for the ~1.5 GB the desktop pulls in
if grep -q '^#ParallelDownloads' /etc/pacman.conf; then
    run sed -i 's/^#ParallelDownloads/ParallelDownloads/' /etc/pacman.conf
    did "Turned on parallel downloads in /etc/pacman.conf"
fi
mapfile -t new < <(pacman -T "${PKGS[@]}" 2>/dev/null || true)   # the ones not installed yet
live pacman -Syu --needed --noconfirm "${PKGS[@]}" ||
    die "pacman couldn't install the packages. Fix what it says above, then run this again."
if (( ${#new[@]} )); then did "Installed the kernel, firmware, drivers and tools (${#new[@]} new package$( (( ${#new[@]} == 1 )) || echo s))"
elif (( DRY )); then did "Would update the system"
else ok "The kernel, firmware, drivers and tools are installed, and the system is up to date"; fi

# ── 3. Users ────────────────────────────────────────────────────────────
step "Users"
if id "$RICE_USER" &>/dev/null; then
    if [[ " $(id -nG "$RICE_USER") " == *" wheel "* ]]; then
        same "User $RICE_USER"
    else
        run usermod -aG wheel "$RICE_USER"
        did "Added $RICE_USER to the wheel group (sudo)"
    fi
else
    run useradd -m -G wheel -s /bin/bash "$RICE_USER"
    did "Added the user $RICE_USER"
fi
if has_password "$RICE_USER"; then
    same "$RICE_USER has a password"
else
    info "Password for $RICE_USER (also the lock screen password):"
    set_password "$RICE_USER"
fi
write_file /etc/sudoers.d/10-wheel "%wheel ALL=(ALL:ALL) ALL"
(( DRY )) || { chmod 440 /etc/sudoers.d/10-wheel; visudo -cqf /etc/sudoers.d/10-wheel || die "The new sudoers rule didn't pass visudo's check. Look at /etc/sudoers.d/10-wheel, then run this again."; }
if has_password root; then
    same "root has a password"
elif [[ $RICE_ROOT == password ]] ||
     { [[ -z $RICE_ROOT ]] && (( ! DRY )) && yes_no "Set a root password too? (No keeps root locked, and you use sudo)" n; }; then
    info "Password for root:"
    set_password root
else
    ok "root stays locked, and you use sudo"
fi

# ── 4. Boot loader ──────────────────────────────────────────────────────
step "Boot loader"
ROOT_SRC=$(findmnt -no SOURCE /); ROOT_DEV=${ROOT_SRC%%\[*}
ROOT_FS=$(findmnt -no FSTYPE /)
OPTS="rw"
HOOKS_ADD=() KEYMAP_NEW=0
chain=$(lsblk -rsno TYPE "$ROOT_DEV" 2>/dev/null | tr '\n' ' ' || true)
if [[ $chain == *crypt* ]]; then
    # awk reads to the end: leaving early would stop lsblk, and pipefail this script
    luks_uuid=$(lsblk -rsno UUID,FSTYPE "$ROOT_DEV" | awk '$2 == "crypto_LUKS" && !n++ {print $1}')
    luks_name=$(lsblk -rsno NAME,TYPE "$ROOT_DEV" | awk '$2 == "crypt" && !n++ {print $1}')
    [[ -n $luks_uuid && -n $luks_name ]] || die "Root is encrypted, but its LUKS partition wasn't found. Check lsblk, then run this again."
    if has_hook systemd; then
        OPTS+=" rd.luks.name=$luks_uuid=$luks_name"; HOOKS_ADD+=( sd-encrypt )
    else
        OPTS+=" cryptdevice=UUID=$luks_uuid:$luks_name"; HOOKS_ADD+=( encrypt )
    fi
    note "Encrypted root: LUKS $luks_uuid → /dev/mapper/$luks_name"
fi
if [[ $chain == *crypt* ]]; then   # the password is typed with the keymap that's in the initramfs
    for k in "${KERNELS[@]}"; do
        if [[ -e /boot/initramfs-$k.img && /etc/vconsole.conf -nt /boot/initramfs-$k.img ]]; then KEYMAP_NEW=1; fi
    done
fi
if [[ $chain == *lvm* ]]; then
    live pacman -S --needed --noconfirm lvm2 || die "pacman couldn't install lvm2. Fix what it says above, then run this again."
    if [[ $chain == *crypt*lvm* ]]; then HOOKS_ADD=( lvm2 "${HOOKS_ADD[@]}" )   # LUKS on a volume: the volume first
    else HOOKS_ADD+=( lvm2 ); fi
    note "LVM root"
fi
if [[ $chain == *crypt* || $chain == *lvm* ]]; then OPTS+=" root=$ROOT_DEV"
else OPTS+=" root=UUID=$(findmnt -no UUID /)"; fi
if [[ $ROOT_FS == btrfs ]]; then
    subvol=$(findmnt -no OPTIONS / | tr ',' '\n' | sed -n 's/^subvol=//p')
    [[ -n $subvol && $subvol != / ]] && OPTS+=" rootflags=subvol=${subvol#/}"
fi

# initramfs hooks for an encrypted / LVM root, placed before `filesystems`.
# UNBUILT is there from the first change until mkinitcpio has run well: a run that stops
# in between (no ESP mounted, a failed rebuild) leaves it, so the next one still rebuilds
UNBUILT=/var/lib/hyppuccin-initramfs-unbuilt
REBUILD=$KEYMAP_NEW; [[ -e $UNBUILT ]] && REBUILD=1
for h in "${HOOKS_ADD[@]}"; do
    if has_hook "$h"; then same "Initramfs hook $h"; continue; fi
    REBUILD=1; run touch "$UNBUILT"
    run sed -i -E "/^HOOKS=/ s/\bfilesystems\b/$h filesystems/" /etc/mkinitcpio.conf
    (( DRY )) || has_hook "$h" || die "The initramfs hook $h couldn't be added, and root needs it to start. Add it to HOOKS in /etc/mkinitcpio.conf, then run this again."
    did "Added the initramfs hook $h"
done
# NVIDIA: load its modules early so Hyprland gets KMS from the first frame
if (( NVIDIA )) && ! grep -qs '^MODULES=.*nvidia_drm' /etc/mkinitcpio.conf; then
    REBUILD=1; run touch "$UNBUILT"
    run sed -i -E '/^MODULES=/ s/\)([[:space:]]*(#.*)?)$/ nvidia nvidia_modeset nvidia_uvm nvidia_drm)\1/; /^MODULES=/ s/\( /(/' /etc/mkinitcpio.conf
    did "Added NVIDIA's modules to the initramfs"
fi
# microcode: the `microcode` hook embeds it; without that hook, load it as an initrd
UCODE=()
if ! has_hook microcode; then
    for u in intel-ucode amd-ucode; do installed "$u" && UCODE+=( "/$u.img" ); done
fi
note "Kernel options: $OPTS"

# this_root <options>: whether a boot entry's options start this root. It can be named in more
# ways than one (UUID=, PARTUUID=, LABEL=, /dev/…), so what they lead to is compared, and the
# other options are yours. One disk can hold more than one system: the subvolume and the
# volume count too.
this_root() {
    local has=" $1 " mounted o dev root name
    mounted=$(findmnt -no OPTIONS /)
    [[ $has =~ \ root=([^ ]+) ]] || return 1
    root=${BASH_REMATCH[1]}
    if [[ -n ${subvol:-} ]]; then
        if [[ $has =~ [=,]subvol=/?([^ ,]*) ]]; then [[ ${BASH_REMATCH[1]} == "${subvol#/}" ]] || return 1
        elif [[ $has =~ subvolid=[0-9]+ ]]; then [[ ,$mounted, == *",${BASH_REMATCH[0]},"* ]] || return 1
        elif [[ $subvol != / ]]; then   # none named: the disk's default one
            [[ $(btrfs subvolume get-default / 2>/dev/null) == *" path ${subvol#/}" ]] || return 1
        fi
    fi
    if [[ -n ${luks_uuid:-} ]]; then   # encrypted: the disk that's unlocked, in the words its hook reads
        if has_hook systemd; then [[ $has != *" cryptdevice="* ]] || return 1
        else [[ $has != *" rd.luks."* ]] || return 1; fi
        if [[ $has =~ \ cryptdevice=([^ :]+) ]]; then
            o=${BASH_REMATCH[1]}
            if [[ $o != "UUID=$luks_uuid" ]]; then
                [[ $o == /dev/* ]] || o=$(findfs "$o" 2>/dev/null) || return 1   # on no disk here
                dev=$(findfs "UUID=$luks_uuid" 2>/dev/null) && [[ $o -ef $dev ]] || return 1
            fi
        elif [[ $has == *" rd.luks."* ]]; then
            [[ $has == *"$luks_uuid"* ]] || return 1
        fi   # else it's in /etc/crypttab.initramfs, not here
        if [[ $chain != *lvm* && $root == /dev/mapper/* ]]; then   # by the name the entry itself gives it
            name=${root#/dev/mapper/}
            [[ $has != *"$luks_uuid=$name "* && $name != "luks-$luks_uuid" ]] || return 0
            [[ ! $has =~ \ cryptdevice=[^\ :]+:([^\ :]+) || ${BASH_REMATCH[1]} != "$name" ]] || return 0
        fi
    fi
    dev=UUID=$(findmnt -no UUID /)
    [[ $root != "$ROOT_DEV" && $root != "$dev" ]] || return 0
    [[ $root == /dev/* ]] || root=$(findfs "$root" 2>/dev/null) || return 1
    [[ ! $root -ef $ROOT_DEV ]] || return 0
    dev=$(findfs "$dev" 2>/dev/null) && [[ $root -ef $dev ]]
}

# a kernel that went into /boot before its partition was mounted there is hidden under it
kernels_there() {
    local k u again=()
    if (( DRY )) && [[ ! -x /boot ]]; then return 0; fi   # only root can look in there
    for k in "${KERNELS[@]}"; do
        if (( DRY )) && ! installed "$k"; then continue; fi   # step 2 would have put it there by now
        [[ -e /boot/vmlinuz-$k ]] || again+=( "$k" )
    done
    for u in "${UCODE[@]}"; do [[ -e /boot$u ]] || again+=( "$(basename "$u" .img)" ); done
    if (( ! ${#again[@]} )); then return 0; fi
    live pacman -S --noconfirm "${again[@]}" || die "pacman couldn't put the kernel in /boot. Fix what it says above, then run this again."
    did "Put $(names "${again[@]}") in /boot"
}

if (( UEFI )); then
    # systemd-boot reads kernels from the ESP (or an XBOOTLDR partition); pacman puts them in /boot
    ESP=$(bootctl --print-esp-path 2>/dev/null || true)
    [[ -n $ESP ]] || die "No EFI system partition was found. Mount it at /boot, then run this again."
    BOOT=$(bootctl --print-boot-path 2>/dev/null || echo "$ESP")
    [[ $BOOT == /boot ]] || die "The kernels in /boot aren't on the ESP ($ESP). Mount the ESP (or an XBOOTLDR partition) at /boot, then run this again."
    kernels_there
    if bootctl is-installed &>/dev/null; then same "systemd-boot is installed"
    elif (( DRY )) && [[ ! -x /boot ]]; then :   # only root can tell: said below
    else
        live bootctl install || die "bootctl couldn't install systemd-boot. Fix what it says above, then run this again."
        did "Installed systemd-boot"
    fi
    if (( DRY )) && [[ ! -x /boot ]]; then warn "Only root can look in /boot, so the dry run doesn't say what's there"
    else
        first='' mine=()
        for k in "${KERNELS[@]}"; do
            name=arch.conf; [[ $k == linux ]] || name="arch-${k#linux-}.conf"
            first=${first:-$name}; mine+=( "$name" )
            entry="$BOOT/loader/entries/$name"
            if [[ -f $entry ]]; then
                if this_root "$(sed -n 's/^options[[:space:]]*//p' "$entry" | tr '\n' ' ')"; then same "$entry"; continue; fi
                old=$name.old; n=2
                while [[ -e $BOOT/loader/entries/$old ]]; do old=$name.old$n; n=$(( n + 1 )); done   # an older one stays too
                run cp "$entry" "$BOOT/loader/entries/$old"   # a copy: there's an entry to start with at every moment
                if (( DRY )); then warn "$entry is for another root. It would be $old"
                else warn "$entry was for another root, so it's $old now"; fi
            fi
            body="title   Arch Linux${k#linux}
linux   /vmlinuz-$k"
            for u in "${UCODE[@]}"; do body+=$'\n'"initrd  $u"; done
            body+=$'\n'"initrd  /initramfs-$k.img"$'\n'"options $OPTS"
            write_file "$entry" "$body"
        done
        if grep -qs '^default' "$ESP/loader/loader.conf"; then
            same "$ESP/loader/loader.conf"
            starts=$(sed -n 's/^default[[:space:]]*//p' "$ESP/loader/loader.conf" | tail -n 1)
            ours=0; [[ $starts != @saved ]] || ours=1
            for name in "${mine[@]}"; do
                # shellcheck disable=SC2053   # it can be a pattern, like arch*
                if [[ $name == $starts || ${name%.conf} == $starts ]]; then ours=1; fi
            done
            if (( ! ours )); then
                warn "The computer starts $starts first. For this one, set default $first in $ESP/loader/loader.conf."
            fi
        elif grep -qs '^[[:space:]]*[^#[:space:]]' "$ESP/loader/loader.conf"; then   # yours, or another system's (bootctl's own is all comments): its other lines stay
            write_file "$ESP/loader/loader.conf" "default $first
$(cat "$ESP/loader/loader.conf")"
        else write_file "$ESP/loader/loader.conf" "default $first
timeout 3
console-mode max
editor  no"
        fi
    fi
else
    kernels_there
    [[ -n $disk ]] || die "The disk /boot is on wasn't found (GRUB goes in its boot sector). Check that /boot is mounted, then run this again."
    if (( DRY )) && [[ ! -x /boot ]]; then warn "Only root can look in /boot, so the dry run doesn't say what's there"
    elif [[ -f /boot/grub/grub.cfg ]]; then same "GRUB is installed"
    else
        # GRUB finds root= and the btrfs subvolume itself; it only needs the LUKS option
        extra=$(sed -E 's/^rw//; s/ root=[^ ]+//; s/ rootflags=[^ ]+//' <<<"$OPTS")
        if [[ -n ${extra// } ]] && ! grep -qsF -- "$extra" /etc/default/grub; then
            run sed -i -E "s|^GRUB_CMDLINE_LINUX=\"(.*)\"|GRUB_CMDLINE_LINUX=\"\1$extra\"|" /etc/default/grub
            did "Added the encrypted root's options to /etc/default/grub"
        fi
        live grub-install --target=i386-pc "/dev/$disk" || die "grub-install failed. Fix what it says above, then run this again."
        live grub-mkconfig -o /boot/grub/grub.cfg || die "grub-mkconfig failed. Fix what it says above, then run this again."
        did "Installed GRUB on /dev/$disk"
    fi
fi
if (( REBUILD )); then
    live mkinitcpio -P || die "mkinitcpio couldn't rebuild the initramfs. Fix what it says above, then run this again."
    run rm -f "$UNBUILT"
    did "Rebuilt the initramfs"
fi

off=0
for unit in NetworkManager systemd-timesyncd fstrim.timer; do systemctl is-enabled -q "$unit" 2>/dev/null || off=1; done
if (( ! off )); then same "NetworkManager, clock sync and weekly TRIM"
else
    live systemctl enable NetworkManager systemd-timesyncd fstrim.timer ||
        die "systemctl couldn't turn on NetworkManager, clock sync and TRIM. Fix what it says above, then run this again."
    did "Turned on NetworkManager, clock sync and weekly TRIM"
fi

# ── 5. hyppuccin ────────────────────────────────────────────────────────
step "The hyppuccin desktop"
USER_HOME=$(getent passwd "$RICE_USER" | cut -d: -f6 || true); USER_HOME=${USER_HOME:-/home/$RICE_USER}
DEST=$USER_HOME/.hyppuccin
if [[ -f $DEST/install.sh ]]; then same "$DEST"
else
    # beside its place first: git won't clone into what a stopped download left
    run rm -rf "$DEST.new"
    live runuser -u "$RICE_USER" -- git clone "$REPO_URL" "$DEST.new" ||
        die "hyppuccin couldn't be downloaded from $REPO_URL. Check the connection and the address, then run this again."
    run mv -T "$DEST.new" "$DEST"
    did "Downloaded hyppuccin into $DEST"
fi
# install.sh runs as you and uses sudo; nobody can type a password for it in
# here, so allow it without one until this script exits (also when interrupted:
# the signal traps exit, and exiting runs cleanup).
NOPASS=/etc/sudoers.d/99-hyppuccin-install
cleanup() { (( DRY )) || rm -f "$NOPASS"; rm -f "$LIVE_OUT"; }
cleanup                         # a leftover from an earlier, interrupted run
trap cleanup EXIT
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
if (( ! DRY )); then
    # verifypw=any: `sudo -v` (install.sh's first sudo) would still ask otherwise,
    # because the %wheel rule above wants a password
    (umask 337; printf 'Defaults:%s verifypw=any\n%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$RICE_USER" "$RICE_USER" > "$NOPASS")   # 0440, like visudo
fi
setup=( runuser -l "$RICE_USER" -c "$(printf '%q' "$DEST/install.sh") --chroot" )
if (( VERBOSE )); then setup[-1]+=' --verbose'; fi
if (( DRY )); then run "${setup[@]}"
else "${setup[@]}" || die "The desktop's setup stopped. Fix what it says above, then run arch-install.sh again, as root."; fi
(( DRY )) && did "Would set up the desktop as $RICE_USER, with install.sh"   # the line above, with --verbose
cleanup

# ── Done ────────────────────────────────────────────────────────────────
_same   # the last step's "N already in place", before the dry run's ending
if (( DRY )); then printf '\n'; note "Dry run: nothing was changed"; exit 0; fi   # as hyppuccin update --dry-run
last "Done" "$(took)"
info "Now leave the chroot and reboot:"
info "  ${B}exit${R}"
info "  ${B}umount -R /mnt${R}"
info "  ${B}reboot${R}"
info "Hyprland starts locked: type ${RICE_USER}'s password and you're home."
if [[ $chain != *crypt* ]]; then
    warn "Your root isn't encrypted. The desktop starts before the lock screen asks for"
    info "the password, so someone with the disk in hand could read it. See the README." >&2   # the warning's second line
fi
if [[ -n $LOG ]]; then note "Everything it printed: $LOG"; fi
