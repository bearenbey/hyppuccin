# shellcheck shell=bash disable=SC2034
# tools/term.sh — hyppuccin's look in a terminal (DESIGN.md → Terminal output), for
# bash: install.sh and the pop-up scripts in hypr/scripts source it. tools/term.vala
# is the same for the Vala programs; arch-install.sh keeps a copy, because it's
# downloaded and run on its own.
#
#   title TEXT [NOTE] [ICON]
#                       once, at the top; NOTE in muted (the version, the folder);
#                       ICON instead of hyppuccin's ("" for none)
#   step TEXT           a step, counted (3/8) when STEPS is set
#   under               from here on, steps and their lines are indented under the
#                       step of the program that started this one (arch-install.sh's
#                       last step runs install.sh), which counts its own steps
#   did TEXT            done just now; in a dry run (DRY=1) what it would do
#                       ("Linked …" → "Would link …"), muted: green is for what's done
#   each TEXT           done just now, one of many of a kind: in the log (VERBOSE=1
#                       lists each); the script sums them up on one did line
#   ok TEXT             already so (muted)
#   same TEXT           already in place: counted into one line at the end of the step
#                       (VERBOSE=1 lists each)
#   fact TEXT           what a check found that asks nothing of you
#   warn TEXT           needs attention (on stderr)
#   error TEXT          went wrong (on stderr); the run goes on (a failed check)
#   die TEXT [STATUS]   what happened, what to do (on stderr); exits with STATUS: 1, or
#                       2 for a mistake in the arguments (an unknown option)
#   info TEXT           a detail line, lined up under the text above it
#   note TEXT           the same in muted
#   caption TEXT        names a group of lines
#   yes_no TEXT y|n     a question, lined up like info; Enter takes the default, shown
#                       in capitals ([Y/n]); 0 for yes. Only for what can't be undone
#   status [TEXT]       a line the next one replaces: what's happening now. With no
#                       TEXT it clears it. Only a terminal shows it (as Term.status)
#   run CMD…            runs it; with DRY=1 only logs it (VERBOSE=1 shows it)
#   live CMD…           runs another program quietly: its output goes to LIVE_OUT and
#                       the log, and a terminal shows its latest line meanwhile
#                       (VERBOSE=1 shows all of it)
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
TERM_STEP=0 TERM_SAME=0 TERM_IN=''   # TERM_IN: what every line takes in front (under)
LIVE_OUT=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/hyppuccin-live.$$
: "${DRY:=0}" "${VERBOSE:=0}" "${LOG:=}"

# Icons: Material Design glyphs, where a font has them; on the console, or
# without a terminal (a log), plain marks instead.
I_HYPPUCCIN=$'\U000F0176' I_UPDATE=$'\U000F06B0' I_STEP=$'\U000F0142'
I_OK=$'\U000F012C' I_FACT=$'\U000F02FD' I_WARN=$'\U000F0026' I_BAD=$'\U000F0159'
IN='      '                 # detail lines line up with the text after an icon
if (( ! TERM_TTY )) || [[ ${TERM:-} == linux ]] || ! fc-list -q ':charset=f0026' 2>/dev/null; then
    I_HYPPUCCIN='' I_UPDATE='==>' I_STEP='==>' I_OK='ok' I_FACT='i ' I_WARN='! ' I_BAD='error:'
    IN='       '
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

LOG_STOPPED=
_log() {   # _log LINE…: into the log, without colours
    [[ -n $LOG && -z $LOG_STOPPED ]] || return 0
    local l
    { for l; do printf '%s\n' "${l//$'\e['*([0-9;])m/}"; done >> "$LOG"; } 2>/dev/null && return
    LOG_STOPPED=1   # said once: a log that can't be written doesn't end what it's the log of
    _stderr "$(_line "$C_yellow" "$I_WARN" "The log can't be written any more, so it stops here. Is the disk full?")"
}
_line() { printf '%s   %s%s%s  %s\n' "$TERM_IN" "$1" "$2" "$R" "$3"; }   # an icon line under a step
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

title() {
    local icon=${3-$I_HYPPUCCIN}
    printf '%s%s%s%s%s%s\n' "$C_accent" "${icon:+$icon  }" "$B" "$1" "$R" "${2:+  $C_muted$2$R}"
    _log "$1${2:+  ($2)}"
}
step() {
    _same
    local n=
    if [[ -n ${STEPS:-} ]]; then TERM_STEP=$((TERM_STEP + 1)); n=$TERM_STEP/$STEPS; fi
    printf '\n%s%s%s%s  %s%s%s%s\n' "$TERM_IN" "$C_teal" "$I_STEP" "$R" "$B" "$1" "$R" "${n:+  $C_muted$n$R}"
    _log "" "==> $1${n:+  ($n)}"
}
under() { TERM_IN='   ' IN="   $IN"; }   # see the top
_would() {   # WOULD = TEXT, or in a dry run (DRY=1) what it would do: "Linked 16 configs…"
            # → "Would link 16 configs…". A line that starts with no verb here stays as it is
    WOULD=$1
    (( ${DRY:-0} )) || return 0
    local verb=${1%% *} base
    case $verb in
        Added) base="add" ;; Built) base="build" ;; Copied) base="copy" ;; Downloaded) base="download" ;;
        Drew) base="draw" ;; Installed) base="install" ;; Linked) base="link" ;; Made) base="make" ;;
        Rebuilt) base="rebuild" ;; Reloaded) base="reload" ;; Removed) base="remove" ;; Set) base="set" ;;
        Turned) base="turn" ;; Wrote) base="write" ;;
        *) return 0 ;;
    esac
    WOULD="Would $base${1:${#verb}}"
}
_did() {   # the done line: green, or in a dry run muted, as it isn't done
    if (( ${DRY:-0} )); then _line "$C_muted" "$I_OK" "$C_muted$WOULD$R"; else _line "$C_green" "$I_OK" "$WOULD"; fi
}
did()  { _would "$1"; _did; _log "   ok  $WOULD"; }
each() {
    _would "$1"; _log "   ok  $WOULD"
    if (( VERBOSE )); then _did; fi
}
ok()   { _line "$C_green" "$I_OK" "$C_muted$1$R"; _log "   ok  $1"; }
same() {
    _log "   ok  $1"
    if (( VERBOSE )); then _line "$C_green" "$I_OK" "$C_muted$1$R"; else TERM_SAME=$((TERM_SAME + 1)); fi
}
# fact: what a check found that asks nothing of you
fact() { _line "$C_teal" "$I_FACT" "$1"; _log "   i   $1"; }
warn() { _stderr "$(_line "$C_yellow" "$I_WARN" "$1")"; _log "   !   $1"; }
error() { _stderr "$(_line "$C_red" "$I_BAD" "$1")"; _log "   error: $1"; }   # went wrong, the run goes on
info() { printf '%s%s\n' "$IN" "$1"; _log "      $1"; }
note() { printf '%s%s%s%s\n' "$IN" "$C_muted" "$1" "$R"; _log "      $1"; }
caption() { printf '%s%s%s%s%s\n' "$IN" "$B" "$C_teal" "${1^^}" "$R"; _log "      ${1^^}"; }
tty_there() { { : </dev/tty; } 2>/dev/null; }   # a terminal to answer in
yes_no() {   # yes_no "question" y|n → 0 for yes (arch-install.sh has the same)
    local def=$2 ans=
    if tty_there; then   # with no terminal it's the default
        # keys typed before the question aren't an answer to it
        { while read -rsn 1000 -t 0.01 _ </dev/tty; do :; done; } 2>/dev/null
        read -rp "$IN$1 [$([[ $def == y ]] && echo Y/n || echo y/N)]: " ans </dev/tty || { echo; return 1; }   # Ctrl + D is no
    fi
    [[ ${ans:-$def} =~ ^[Yy] ]]
}
any_key() {   # the end of a pop-up: it stays until a key is pressed, and one pressed before that doesn't count
    echo; note "Press any key to close"
    { while read -rsn 1000 -t 0.01 _ </dev/tty; do :; done; } 2>/dev/null
    read -rsn1
}
die() {
    if (( TERM_TTY )); then status ''; fi   # first: the next line would run into a status line still there
    _same
    _stderr "$TERM_IN$C_red$I_BAD$R  $1"
    _log "error: $1"
    if [[ -s $LOG ]]; then _stderr "$IN${C_muted}Everything it printed: $(tilde "$LOG")$R"; fi
    exit "${2:-1}"
}
last() {
    _same
    printf '\n%s%s%s%s  %s%s%s%s\n' "$TERM_IN" "$C_green" "$I_OK" "$R" "$B" "$1" "$R" "${2:+  $C_muted$2$R}"
    _log "" "ok  $1${2:+  ($2)}"
}
took() {
    local s=$SECONDS
    if (( s < 60 )); then echo "$s s"
    elif (( s < 3600 )); then echo "$((s / 60)) min $((s % 60)) s"
    else echo "$((s / 3600)) h $((s % 3600 / 60)) min"; fi
}
tilde() { if [[ $1/ == "$HOME"/* ]]; then printf '~%s' "${1#"$HOME"}"; else printf '%s' "$1"; fi; }   # ~/… under your home
TERM_COLS=
status() {   # status [TEXT]: see the top. Without a terminal it prints nothing
    (( TERM_TTY )) || return 0
    if [[ -z $TERM_COLS ]]; then   # once: a scan calls this for every file
        TERM_COLS=$(stty size </dev/tty 2>/dev/null) || TERM_COLS=
        TERM_COLS=${TERM_COLS#* }; (( ${TERM_COLS:-0} > 20 )) || TERM_COLS=80
    fi
    if [[ -z ${1:-} ]]; then printf '\r\e[K'; return 0; fi
    printf '\r\e[K%s%s%s%s' "$TERM_IN" "$C_muted" "${1:0:TERM_COLS-${#TERM_IN}-1}" "$R"
}
on_screen() {
    [[ -n ${KITTY_PID:-} ]] && ! pidof -q hyprlock || return 1
    local shown
    shown=$(hyprctl -j monitors 2>/dev/null | jq -c '[.[] | .activeWorkspace.id, .specialWorkspace.id]') || return 1
    hyprctl -j clients 2>/dev/null |
        jq -e --argjson pid "$KITTY_PID" --argjson shown "$shown" \
            'any(.[]; .pid == $pid and (.workspace.id as $w | any($shown[]; . == $w)))' >/dev/null
}

run() {   # run CMD…, or with DRY=1 put it in the log (quoted where needed, so it can be
    # pasted), and show it with VERBOSE=1: the done line says what it would do.
    # A failure stops the script, as set -e would, but says so (DESIGN.md → Terminal output)
    if (( ! DRY )); then "$@" || die "$1 failed, with the message above. Fix that, then run ${0##*/} again." "$?"; return; fi
    local a shown=()
    for a; do
        if [[ $a =~ ^[[:alnum:]_./:=@%+,-]+$ ]]; then shown+=( "$a" ); else shown+=( "${a@Q}" ); fi
    done
    _log "      \$ ${shown[*]}"
    if (( VERBOSE )); then printf '%s%s$ %s%s\n' "$IN" "$C_muted" "${shown[*]}" "$R"; fi
}

live() {   # live CMD…: run a program quietly (see the top). Returns its exit status;
           # when it fails, its last lines are shown.
    if (( DRY )); then run "$@"; return; fi
    local - status=0 cols width line
    set -o pipefail
    _log "\$ $*"
    : > "$LIVE_OUT"
    if (( VERBOSE )); then   # asked for everything: all of it, as it comes
        "$@" 2>&1 </dev/null | tee "$LIVE_OUT" || status=$?
        _live_log
        return "$status"
    fi
    if (( TERM_TTY )); then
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
    else   # no line to redraw: only into LIVE_OUT and the log
        "$@" >"$LIVE_OUT" 2>&1 </dev/null || status=$?
    fi
    _live_log
    if (( status )); then
        [[ -t 2 ]] || width=   # whole lines without a terminal, and in a file (2>FILE)
        tail -n 12 "$LIVE_OUT" | while IFS= read -r line || [[ -n $line ]]; do
            _plain "$line"; _stderr "$IN$C_muted${PLAIN:0:${width:-${#PLAIN}}}$R"
        done
    fi
    return "$status"
}
_plain() {   # PLAIN = a line of program output as one plain line: a progress bar's
             # latest state, no colours or cursor codes, no tabs
    PLAIN=${1%$'\r'}; PLAIN=${PLAIN##*$'\r'}
    PLAIN=${PLAIN//$'\e['*([0-9;?])[a-zA-Z]/}; PLAIN=${PLAIN//$'\t'/ }
}
_live_log() {   # its last line ended, if it wasn't. A log that can't be written ends nothing here either
    [[ -n $LOG && -z $LOG_STOPPED ]] || return 0
    { sed '$a\' "$LIVE_OUT" >> "$LOG"; } 2>/dev/null || _log ""
}
