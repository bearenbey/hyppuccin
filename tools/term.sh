# shellcheck shell=bash disable=SC2034
# tools/term.sh — hyppuccin's look in a terminal (DESIGN.md → Terminal output), for
# bash: install.sh and the pop-up scripts in hypr/scripts source it. tools/term.py is
# the same for Python; arch-install.sh keeps a copy, because it's downloaded and run
# on its own.
#
#   title TEXT [NOTE] [ICON]
#                       once, at the top; NOTE in muted (the version, the folder);
#                       ICON instead of hyppuccin's ("" for none)
#   step TEXT           a step, counted (3/8) when STEPS is set
#   did TEXT            done just now
#   each TEXT           done just now, one of many of a kind: in the log (VERBOSE=1
#                       lists each); the script sums them up on one did line
#   ok TEXT             already so (muted)
#   same TEXT           already in place: counted into one line at the end of the step
#                       (VERBOSE=1 lists each)
#   warn TEXT           needs attention
#   error TEXT          went wrong (on stderr); the run goes on (a failed check)
#   die TEXT            what happened, what to do (on stderr); exits
#   info TEXT           a detail line, lined up under the text above it
#   note TEXT           the same in muted
#   caption TEXT        names a group of lines
#   run CMD…            runs it, or with DRY=1 shows it
#   live CMD…           runs another program quietly: its output goes to LIVE_OUT and
#                       the log, and a terminal shows its latest line meanwhile
#   last TEXT [NOTE]    the result, at the end
#   took                how long the script has run ("2 min 41 s")
#   on_screen           true while this terminal's window is on screen (on a shown
#                       workspace, not locked). A notification is for when it isn't:
#                       `on_screen || notify-send …` (DESIGN.md → Be quiet by default)
#
# LOG (a file) gets every line in plain text, and everything the programs print.
# The script removes LIVE_OUT when it ends.

shopt -s extglob   # before the functions: their patterns need it

TERM_TTY=0; [[ -t 1 ]] && TERM_TTY=1
TERM_STEP=0 TERM_SAME=0
LIVE_OUT=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/hyppuccin-live.$$
: "${DRY:=0}" "${VERBOSE:=0}" "${LOG:=}"

# Icons: Material Design glyphs, where a font has them; on the console, or
# without a terminal (a log), plain marks instead.
I_HYPPUCCIN=$'\U000F0176' I_UPDATE=$'\U000F06B0' I_STEP=$'\U000F0142'
I_OK=$'\U000F012C' I_WARN=$'\U000F0026' I_BAD=$'\U000F0159'
IN='      '                 # detail lines line up with the text after an icon
if (( ! TERM_TTY )) || [[ ${TERM:-} == linux ]] || ! fc-list -q ':charset=f0026' 2>/dev/null; then
    I_HYPPUCCIN='' I_UPDATE='==>' I_STEP='==>' I_OK='ok' I_WARN='! ' I_BAD='error:' IN='       '
fi

# Colours by meaning: the theme's (hypr/scripts/theme.sh, written by `rice apply`) in a
# terminal that shows them, plain ANSI colours in other terminals, none in a log.
# Quiet text is muted, never ANSI dim, which some terminals don't show.
B='' R='' C_accent='' C_teal='' C_green='' C_yellow='' C_red='' C_muted=''
if (( TERM_TTY )); then
    B=$'\e[1m' R=$'\e[0m' C_accent=$'\e[34m' C_teal=$'\e[36m'
    C_green=$'\e[32m' C_yellow=$'\e[33m' C_red=$'\e[31m' C_muted=$'\e[90m'
    _theme="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../hypr/scripts/theme.sh"
    if [[ ${COLORTERM:-} == @(truecolor|24bit) && ${TERM:-} != linux && -f $_theme ]]; then
        # shellcheck source=../hypr/scripts/theme.sh
        . "$_theme" || true
    fi
    unset _theme
fi

_log() {   # _log LINE…: into the log, without colours
    [[ -n $LOG ]] || return 0
    local l
    for l; do printf '%s\n' "${l//$'\e['*([0-9;])m/}"; done >> "$LOG"
}
_line() { printf '   %s%s%s  %s\n' "$1" "$2" "$R" "$3"; }   # an icon line under a step
_same() {   # the line that counts what was already in place
    if (( TERM_SAME )); then _line "$C_green" "$I_OK" "$C_muted$TERM_SAME already in place$R"; fi
    TERM_SAME=0
}

title() {
    local icon=${3-$I_HYPPUCCIN}
    printf '%s%s%s%s%s%s\n' "$C_accent" "${icon:+$icon  }" "$B" "$1" "$R" "${2:+  $C_muted$2$R}"
    _log "$1${2:+  ($2)}"
}
step() {
    _same
    local n=
    if [[ -n ${STEPS:-} ]]; then TERM_STEP=$((TERM_STEP + 1)); n=$TERM_STEP/$STEPS; fi
    printf '\n%s%s%s  %s%s%s%s\n' "$C_teal" "$I_STEP" "$R" "$B" "$1" "$R" "${n:+  $C_muted$n$R}"
    _log "" "==> $1${n:+  ($n)}"
}
did()  { _line "$C_green" "$I_OK" "$1"; _log "   ok  $1"; }
each() {
    _log "   ok  $1"
    if (( VERBOSE )); then _line "$C_green" "$I_OK" "$1"; fi
}
ok()   { _line "$C_green" "$I_OK" "$C_muted$1$R"; _log "   ok  $1"; }
same() {
    _log "   ok  $1"
    if (( VERBOSE )); then _line "$C_green" "$I_OK" "$C_muted$1$R"; else TERM_SAME=$((TERM_SAME + 1)); fi
}
warn() { _line "$C_yellow" "$I_WARN" "$1"; _log "   !   $1"; }
error() { _line "$C_red" "$I_BAD" "$1" >&2; _log "   error: $1"; }   # went wrong, the run goes on
info() { printf '%s%s\n' "$IN" "$1"; _log "      $1"; }
note() { printf '%s%s%s%s\n' "$IN" "$C_muted" "$1" "$R"; _log "      $1"; }
caption() { printf '%s%s%s%s%s\n' "$IN" "$B" "$C_teal" "${1^^}" "$R"; _log "      ${1^^}"; }
die() {
    _same
    printf '%s%s%s  %s\n' "$C_red" "$I_BAD" "$R" "$1" >&2
    _log "error: $1"
    if [[ -s $LOG ]]; then printf '%s%s%s%s\n' "$IN" "$C_muted" "Everything it printed: $(tilde "$LOG")" "$R" >&2; fi
    exit 1
}
last() {
    _same
    printf '\n%s%s%s  %s%s%s%s\n' "$C_green" "$I_OK" "$R" "$B" "$1" "$R" "${2:+  $C_muted$2$R}"
    _log "" "ok  $1${2:+  ($2)}"
}
took() {
    local s=$SECONDS
    if (( s < 60 )); then echo "$s s"
    elif (( s < 3600 )); then echo "$((s / 60)) min $((s % 60)) s"
    else echo "$((s / 3600)) h $((s % 3600 / 60)) min"; fi
}
tilde() { printf '%s' "${1/#"$HOME"/\~}"; }
on_screen() {
    [[ -n ${KITTY_PID:-} ]] && ! pidof -q hyprlock || return 1
    local shown
    shown=$(hyprctl -j monitors 2>/dev/null | jq -c '[.[] | .activeWorkspace.id, .specialWorkspace.id]') || return 1
    hyprctl -j clients 2>/dev/null |
        jq -e --argjson pid "$KITTY_PID" --argjson shown "$shown" \
            'any(.[]; .pid == $pid and (.workspace.id as $w | any($shown[]; . == $w)))' >/dev/null
}

run() {   # run CMD…, or with DRY=1 show it (quoted where needed, so it can be pasted)
    if (( ! DRY )); then "$@"; return; fi
    local a shown=()
    for a; do
        if [[ $a =~ ^[[:alnum:]_./:=@%+,-]+$ ]]; then shown+=( "$a" ); else shown+=( "${a@Q}" ); fi
    done
    printf '%s%s$ %s%s\n' "$IN" "$C_muted" "${shown[*]}" "$R"
}

live() {   # live CMD…: run a program quietly (see the top). Returns its exit status;
           # when it fails, its last lines are shown.
    if (( DRY )); then run "$@"; return; fi
    local - status=0 cols width line
    set -o pipefail
    _log "\$ $*"
    : > "$LIVE_OUT"
    if (( ! TERM_TTY || VERBOSE )); then   # no terminal to redraw, or asked for everything
        "$@" 2>&1 </dev/null | tee "$LIVE_OUT" || status=$?
        _live_log
        return "$status"
    fi
    cols=$(stty size </dev/tty 2>/dev/null) || cols=
    cols=${cols#* }; (( ${cols:-0} > 0 )) || cols=80   # 0 where the size isn't known
    width=$(( cols - ${#IN} - 1 )); (( width >= 20 )) || width=20
    "$@" 2>&1 </dev/null | while IFS= read -r line || [[ -n $line ]]; do
        printf '%s\n' "$line" >> "$LIVE_OUT"
        _plain "$line"
        [[ -n ${PLAIN//[[:space:]]/} ]] || continue
        printf '\r\e[K%s%s%s%s' "$IN" "$C_muted" "${PLAIN:0:width}" "$R"
    done || status=$?
    printf '\r\e[K'
    _live_log
    if (( status )); then
        tail -n 12 "$LIVE_OUT" | while IFS= read -r line; do
            _plain "$line"; printf '%s%s%s%s\n' "$IN" "$C_muted" "${PLAIN:0:width}" "$R"
        done >&2
    fi
    return "$status"
}
_plain() {   # PLAIN = a line of program output as one plain line: a progress bar's
             # latest state, no colours or cursor codes, no tabs
    PLAIN=${1%$'\r'}; PLAIN=${PLAIN##*$'\r'}
    PLAIN=${PLAIN//$'\e['*([0-9;?])[a-zA-Z]/}; PLAIN=${PLAIN//$'\t'/ }
}
_live_log() { if [[ -n $LOG ]]; then cat "$LIVE_OUT" >> "$LOG"; fi; }
