#!/usr/bin/env bash
# arch-install.sh — turn a fresh Arch base into hyppuccin, from inside arch-chroot.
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
#   4. boot        systemd-boot (UEFI) or GRUB (BIOS); LUKS, LVM and btrfs subvolume roots detected
#   5. hyppuccin   cloned into ~/Development/hyppuccin, install.sh run as you
#
# Every step checks first and skips what is already done, so it is safe to run
# again. Answers can be preset to skip the questions (passwords are always asked):
#
#   RICE_TZ=Europe/London RICE_LOCALE=en_GB.UTF-8 RICE_KEYMAP=uk \
#   RICE_HOST=hyppuccin RICE_USER=alice RICE_GPU=auto bash arch-install.sh
#
#   RICE_GPU     auto (default), amd, intel, nvidia or none
#   --dry-run    only print what would be done
set -euo pipefail

REPO_URL=${RICE_REPO:-https://github.com/bearenbey/hyppuccin.git}
DRY=0
for arg in "$@"; do
    case $arg in
        --dry-run) DRY=1 ;;
        -h|--help) sed -n '2,/^set -euo/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
        *) echo "unknown option: $arg (see --help)" >&2; exit 1 ;;
    esac
done

# ── Helpers ─────────────────────────────────────────────────────────────
bold=$'\e[1m'; dim=$'\e[2m'; green=$'\e[32m'; yellow=$'\e[33m'; red=$'\e[31m'; magenta=$'\e[35m'; off=$'\e[0m'
step() { printf '\n%s==> %s%s\n' "$bold" "$*" "$off"; }
info() { printf '    %s\n' "$*"; }
ok()   { printf '    %sok%s  %s\n' "$dim" "$off" "$*"; }
warn() { printf '    %s! %s%s\n' "$yellow" "$*" "$off"; }
die()  { printf '%serror: %s%s\n' "$red" "$*" "$off" >&2; exit 1; }
run()  {   # run a command, or with --dry-run show it (quoted where needed, so it can be pasted)
    if (( ! DRY )); then "$@"; return; fi
    local a shown=()
    for a; do
        if [[ $a =~ ^[[:alnum:]_./:=@%+,-]+$ ]]; then shown+=( "$a" ); else shown+=( "${a@Q}" ); fi
    done
    printf '    %s$ %s%s\n' "$dim" "${shown[*]}" "$off"
}

write_file() {   # write_file <path> <content>: only when different
    local dst=$1 content=$2
    if [[ -f $dst && "$(cat "$dst")" == "$content" ]]; then ok "$dst"; return; fi
    if (( DRY )); then info "${dim}write $dst${off}"; return; fi
    mkdir -p "$(dirname "$dst")"; printf '%s\n' "$content" > "$dst"
    info "${green}wrote${off} $dst"
}

ask() {   # ask VAR "question" default [validator]: keeps a preset value if it validates
    local var=$1 q=$2 def=$3 check=${4:-true} ans
    ans=${!var:-}
    while true; do
        if [[ -z $ans ]]; then
            read -rp "    $q [${def}]: " ans </dev/tty || die "can't read an answer (no terminal?); preset $var instead"
            ans=${ans:-$def}
        fi
        if "$check" "$ans"; then printf -v "$var" '%s' "$ans"; return; fi
        warn "not valid: $ans"; ans=
    done
}

yes_no() {   # yes_no "question" y|n → 0 for yes
    local def=$2 ans
    read -rp "    $1 [$([[ $def == y ]] && echo Y/n || echo y/N)]: " ans </dev/tty || true
    [[ ${ans:-$def} =~ ^[Yy] ]]
}

set_password() {   # asks until passwd succeeds
    local who=$1
    (( DRY )) && { info "${dim}passwd $who${off}"; return; }
    until passwd "$who" </dev/tty; do warn "try again"; done
}

installed() { pacman -Q "$1" &>/dev/null; }
has_password() { [[ $EUID -eq 0 && $(passwd -S "$1" 2>/dev/null | awk '{print $2}') == P ]]; }   # only root can tell
has_hook() { grep -Eq "^HOOKS=.*\b$1\b" /etc/mkinitcpio.conf; }   # an initramfs hook

valid_tz()     { [[ -f /usr/share/zoneinfo/$1 && $1 != */ ]]; }
valid_locale() { grep -Eq "^#?[[:space:]]*${1//./\\.}[[:space:]]" /etc/locale.gen; }
valid_keymap() { [[ -n $(find /usr/share/kbd/keymaps -name "$1.map.gz" -print -quit 2>/dev/null) ]]; }
valid_host()   { [[ $1 =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; }
valid_user()   { [[ $1 =~ ^[a-z_][a-z0-9_-]{0,31}$ && $1 != root ]]; }
valid_gpu()    { [[ $1 =~ ^(auto|amd|intel|nvidia|none)$ ]]; }

# ── Checks ──────────────────────────────────────────────────────────────
printf '%s\n  🌸 hyppuccin: Arch setup from the chroot%s\n' "$magenta$bold" "$off"
(( DRY )) && printf '%sDry run: nothing is changed.%s\n' "$yellow" "$off"
command -v pacman >/dev/null || die "this is for Arch Linux (pacman not found)"
if [[ $EUID -ne 0 ]]; then
    (( DRY )) || die "run this as root inside arch-chroot"
    warn "not root: the dry run can't read everything"
fi
if ! systemd-detect-virt -q --chroot 2>/dev/null; then
    warn "this doesn't look like arch-chroot; it's meant for a fresh install"
    (( DRY )) || yes_no "Continue anyway?" n || exit 1
fi
curl -fsI --max-time 10 https://archlinux.org >/dev/null || die "no internet connection"

# ── Questions ───────────────────────────────────────────────────────────
step "A few questions"
cur_tz=$(readlink /etc/localtime 2>/dev/null | sed 's|.*/zoneinfo/||' || true); cur_tz=${cur_tz:-UTC}
ask RICE_TZ     "Time zone (Region/City)" "$cur_tz" valid_tz
ask RICE_LOCALE "Locale" "en_US.UTF-8" valid_locale
ask RICE_KEYMAP "Console keymap" "us" valid_keymap
cur_host=$(cat /etc/hostname 2>/dev/null || true)
ask RICE_HOST   "Hostname" "${cur_host:-hyppuccin}" valid_host
cur_user=$(getent passwd 1000 | cut -d: -f1 || true)
ask RICE_USER   "Your username" "${cur_user:-}" valid_user

# GPU: Hyprland needs a working Mesa or NVIDIA driver
gpus=$(lspci -mm 2>/dev/null | grep -Ei '"(VGA|3D|Display)' || true)
RICE_GPU=${RICE_GPU:-auto}; valid_gpu "$RICE_GPU" || die "RICE_GPU must be auto, amd, intel, nvidia or none"
GPU_PKGS=( mesa )
want_gpu() { [[ $RICE_GPU == "$1" || ( $RICE_GPU == auto && $gpus == *"$2"* ) ]]; }
want_gpu intel "Intel"    && GPU_PKGS+=( vulkan-intel intel-media-driver )
{ want_gpu amd "AMD" || want_gpu amd "ATI"; } && GPU_PKGS+=( vulkan-radeon libva-mesa-driver )
NVIDIA=0
if want_gpu nvidia "NVIDIA"; then
    info "NVIDIA GPU found. nvidia-open supports GeForce 16xx / RTX 20xx (Turing) and newer;"
    info "older cards need a legacy driver from the AUR instead."
    if [[ $RICE_GPU == nvidia ]] || yes_no "Install the NVIDIA driver (nvidia-open-dkms)?" y; then
        NVIDIA=1; GPU_PKGS+=( nvidia-open-dkms nvidia-utils libva-nvidia-driver )
    fi
fi

UEFI=0; [[ -d /sys/firmware/efi/efivars ]] && UEFI=1
printf '\n'
info "Time zone ${bold}$RICE_TZ${off} · locale ${bold}$RICE_LOCALE${off} · keymap ${bold}$RICE_KEYMAP${off}"
info "Hostname ${bold}$RICE_HOST${off} · user ${bold}$RICE_USER${off} · GPU ${bold}${GPU_PKGS[*]}${off}"
info "Boot loader ${bold}$( (( UEFI )) && echo systemd-boot '(UEFI)' || echo GRUB '(BIOS)')${off}"
(( DRY )) || yes_no "Go ahead?" y || exit 1

# ── 1. System ───────────────────────────────────────────────────────────
step "Time zone, locale, keymap, hostname"
if [[ $(readlink /etc/localtime 2>/dev/null) == "/usr/share/zoneinfo/$RICE_TZ" ]]; then ok "time zone $RICE_TZ"
else run ln -sf "/usr/share/zoneinfo/$RICE_TZ" /etc/localtime; info "${green}set${off} time zone $RICE_TZ"; fi
run hwclock --systohc

locale_re=${RICE_LOCALE//./\\.}
if grep -Eq "^${locale_re}[[:space:]]" /etc/locale.gen; then ok "locale $RICE_LOCALE enabled"
else
    run sed -i -E "s/^#[[:space:]]*(${locale_re}[[:space:]])/\1/" /etc/locale.gen
    run locale-gen
fi
write_file /etc/locale.conf "LANG=$RICE_LOCALE"
write_file /etc/vconsole.conf "KEYMAP=$RICE_KEYMAP"
write_file /etc/hostname "$RICE_HOST"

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
(( NVIDIA )) && for k in "${KERNELS[@]}"; do PKGS+=( "$k-headers" ); done
(( UEFI )) || PKGS+=( grub )
# faster downloads for the ~1.5 GB the desktop pulls in
if grep -q '^#ParallelDownloads' /etc/pacman.conf; then run sed -i 's/^#ParallelDownloads/ParallelDownloads/' /etc/pacman.conf; fi
run pacman -Syu --needed --noconfirm "${PKGS[@]}"

# ── 3. Users ────────────────────────────────────────────────────────────
step "Users"
if id "$RICE_USER" &>/dev/null; then
    ok "user $RICE_USER exists"
    id -nG "$RICE_USER" | grep -qw wheel || run usermod -aG wheel "$RICE_USER"
else
    run useradd -m -G wheel -s /bin/bash "$RICE_USER"
    info "${green}added${off} $RICE_USER"
fi
if has_password "$RICE_USER"; then
    ok "$RICE_USER has a password"
else
    info "Password for $RICE_USER (also the lock screen password):"
    set_password "$RICE_USER"
fi
write_file /etc/sudoers.d/10-wheel "%wheel ALL=(ALL:ALL) ALL"
(( DRY )) || { chmod 440 /etc/sudoers.d/10-wheel; visudo -cqf /etc/sudoers.d/10-wheel || die "sudoers check failed"; }
if has_password root; then
    ok "root has a password"
elif (( ! DRY )) && yes_no "Set a root password too? (No keeps root locked; you use sudo)" n; then
    set_password root
else
    info "root stays locked: use sudo"
fi

# ── 4. Boot loader ──────────────────────────────────────────────────────
step "Boot loader"
ROOT_SRC=$(findmnt -no SOURCE /); ROOT_DEV=${ROOT_SRC%%\[*}
ROOT_FS=$(findmnt -no FSTYPE /)
OPTS="rw"
HOOKS_ADD=()
chain=$(lsblk -rsno TYPE "$ROOT_DEV" 2>/dev/null | tr '\n' ' ' || true)
if [[ $chain == *crypt* ]]; then
    luks_uuid=$(lsblk -rsno UUID,FSTYPE "$ROOT_DEV" | awk '$2 == "crypto_LUKS" {print $1; exit}')
    luks_name=$(lsblk -rsno NAME,TYPE "$ROOT_DEV" | awk '$2 == "crypt" {print $1; exit}')
    [[ -n $luks_uuid && -n $luks_name ]] || die "root is encrypted but its LUKS partition wasn't found"
    if has_hook systemd; then
        OPTS+=" rd.luks.name=$luks_uuid=$luks_name"; HOOKS_ADD+=( sd-encrypt )
    else
        OPTS+=" cryptdevice=UUID=$luks_uuid:$luks_name"; HOOKS_ADD+=( encrypt )
    fi
    info "encrypted root: LUKS $luks_uuid → /dev/mapper/$luks_name"
fi
if [[ $chain == *lvm* ]]; then
    run pacman -S --needed --noconfirm lvm2; HOOKS_ADD+=( lvm2 )
    info "LVM root"
fi
if [[ $chain == *crypt* || $chain == *lvm* ]]; then OPTS+=" root=$ROOT_DEV"
else OPTS+=" root=UUID=$(findmnt -no UUID /)"; fi
if [[ $ROOT_FS == btrfs ]]; then
    subvol=$(findmnt -no OPTIONS / | tr ',' '\n' | sed -n 's/^subvol=//p')
    [[ -n $subvol && $subvol != / ]] && OPTS+=" rootflags=subvol=${subvol#/}"
fi

# initramfs hooks for an encrypted / LVM root, placed before `filesystems`
REBUILD=0
for h in "${HOOKS_ADD[@]}"; do
    if has_hook "$h"; then ok "initramfs hook $h"; continue; fi
    run sed -i -E "/^HOOKS=/ s/\bfilesystems\b/$h filesystems/" /etc/mkinitcpio.conf
    REBUILD=1; info "${green}added${off} initramfs hook $h"
done
# NVIDIA: load its modules early so Hyprland gets KMS from the first frame
if (( NVIDIA )) && ! grep -q '^MODULES=.*nvidia_drm' /etc/mkinitcpio.conf; then
    run sed -i -E '/^MODULES=/ s/\)$/ nvidia nvidia_modeset nvidia_uvm nvidia_drm)/; /^MODULES=/ s/\( /(/' /etc/mkinitcpio.conf
    REBUILD=1
fi
# microcode: the `microcode` hook embeds it; without that hook, load it as an initrd
UCODE=()
if ! has_hook microcode; then
    for u in intel-ucode amd-ucode; do installed "$u" && UCODE+=( "/$u.img" ); done
fi
info "kernel options: $OPTS"

if (( UEFI )); then
    # systemd-boot reads kernels from the ESP (or an XBOOTLDR partition); pacman puts them in /boot
    ESP=$(bootctl --print-esp-path 2>/dev/null || true)
    [[ -n $ESP ]] || die "no EFI system partition found; mount it at /boot and run this again"
    BOOT=$(bootctl --print-boot-path 2>/dev/null || echo "$ESP")
    [[ $BOOT == /boot ]] || die "the kernels in /boot aren't on the ESP ($ESP); mount the ESP (or an XBOOTLDR partition) at /boot"
    if bootctl is-installed &>/dev/null; then ok "systemd-boot installed"; else run bootctl install; fi
    first=
    for k in "${KERNELS[@]}"; do
        name=arch.conf; [[ $k == linux ]] || name="arch-${k#linux-}.conf"
        first=${first:-$name}
        entry="$BOOT/loader/entries/$name"
        if [[ -f $entry ]]; then ok "$entry"; continue; fi
        body="title   Arch Linux${k#linux}
linux   /vmlinuz-$k"
        for u in "${UCODE[@]}"; do body+=$'\n'"initrd  $u"; done
        body+=$'\n'"initrd  /initramfs-$k.img"$'\n'"options $OPTS"
        write_file "$entry" "$body"
    done
    if grep -qs '^default' "$ESP/loader/loader.conf"; then ok "$ESP/loader/loader.conf"
    else write_file "$ESP/loader/loader.conf" "default $first
timeout 3
console-mode max
editor  no"
    fi
else
    boot_src=$(findmnt -no SOURCE /boot 2>/dev/null || echo "$ROOT_DEV")
    disk=$(lsblk -rsno NAME,TYPE "${boot_src%%\[*}" | awk '$2 == "disk" {print $1; exit}')
    [[ -n $disk ]] || die "couldn't find the disk /boot is on (GRUB goes in its boot sector)"
    if [[ -f /boot/grub/grub.cfg ]]; then ok "GRUB installed"
    else
        # GRUB finds root= and the btrfs subvolume itself; it only needs the LUKS option
        extra=$(sed -E 's/^rw//; s/ root=[^ ]+//; s/ rootflags=[^ ]+//' <<<"$OPTS")
        [[ -n ${extra// } ]] && run sed -i -E "s|^GRUB_CMDLINE_LINUX=\"(.*)\"|GRUB_CMDLINE_LINUX=\"\1$extra\"|" /etc/default/grub
        run grub-install --target=i386-pc "/dev/$disk"
        run grub-mkconfig -o /boot/grub/grub.cfg
    fi
fi
(( REBUILD )) && run mkinitcpio -P

run systemctl enable NetworkManager systemd-timesyncd fstrim.timer

# ── 5. hyppuccin ────────────────────────────────────────────────────────
step "hyppuccin desktop"
USER_HOME=$(getent passwd "$RICE_USER" | cut -d: -f6 || true); USER_HOME=${USER_HOME:-/home/$RICE_USER}
DEST=$USER_HOME/Development/hyppuccin
if [[ -f $DEST/install.sh ]]; then ok "$DEST"
else
    run runuser -u "$RICE_USER" -- mkdir -p "$USER_HOME/Development"
    run runuser -u "$RICE_USER" -- git clone "$REPO_URL" "$DEST"
fi
# install.sh runs as you and uses sudo; nobody can type a password for it in
# here, so allow it without one until this script exits (also when interrupted:
# the signal traps exit, and exiting runs cleanup).
NOPASS=/etc/sudoers.d/99-hyppuccin-install
cleanup() { (( DRY )) || rm -f "$NOPASS"; }
cleanup                         # a leftover from an earlier, interrupted run
trap cleanup EXIT
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
if (( ! DRY )); then
    (umask 337; printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$RICE_USER" > "$NOPASS")   # 0440, like visudo
fi
run runuser -l "$RICE_USER" -c "$(printf '%q' "$DEST/install.sh") --chroot"
cleanup

# ── Done ────────────────────────────────────────────────────────────────
step "Done 🌸"
info "Now leave the chroot and reboot:"
info "  ${bold}exit${off}"
info "  ${bold}umount -R /mnt${off}"
info "  ${bold}reboot${off}"
info "Hyprland starts locked: type ${RICE_USER}'s password and you're home."
if [[ $chain != *crypt* ]]; then
    warn "your root isn't encrypted. The desktop starts before the lock screen asks for"
    warn "the password, so someone with the disk in hand could read it. See the README."
fi
