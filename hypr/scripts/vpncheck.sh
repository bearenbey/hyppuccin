#!/bin/bash
# vpncheck asks three things: is the VPN up, does traffic go through it, and does DNS leak?
#
#   vpncheck.sh            print the report (and a notification if its window
#                          isn't on screen when it's done)
#   vpncheck.sh --popup    same, then wait for a key (used by the VPN check's key,
#                          Super + D unless changed, which runs it in a floating kitty)
#   vpncheck.sh --help     this text
#
# It exits 1 when a check fails. The DNS leak test uses bash.ws (the same service as
# the well-known dnsleaktest.sh): it hands out a random id, this script looks up 10
# unique names under <id>.bash.ws through the normal system resolver, and bash.ws
# reports which DNS servers asked it for them, and your public IP. Those servers
# should belong to the VPN. If they belong to your internet provider, your DNS leaks.

usage() { echo "usage: vpncheck.sh [--popup | --help]"; }
popup=false
for arg; do
    case $arg in
        --popup) popup=true ;;
        -h|--help) sed -n '2,/^[^#]/ { /^#/ s/^# \{0,1\}//p }' "$0"; exit 0 ;;   # the header comment
        *) { echo "vpncheck.sh: unknown option $arg."; usage; } >&2; exit 2 ;;
    esac
done

# The pieces (DESIGN.md → Terminal output): title, step, ok, fact, warn, error, last…
# shellcheck source=../../tools/term.sh
. "$(dirname "$(readlink -f "$0")")/../../tools/term.sh"
STEPS=4   # each step's count (2/4)
I_VPN=$'\U000F0582'; [[ -n $I_HYPPUCCIN ]] || I_VPN=''   # the title's; none where term.sh shows plain marks
if $popup; then trap any_key EXIT; fi

# A failed check is an error and a doubtful one a warning; both are counted for the result.
# A check that passed was already so (ok), as nothing was changed
problems=0; warnings=0
count() { if (( $1 == 1 )); then echo "1 $2"; else echo "$1 ${2}s"; fi; }   # count 2 problem → "2 problems"
problem() { error "$1"; problems=$((problems + 1)); }
doubt()   { warn "$1"; warnings=$((warnings + 1)); }
route_dev() { ip route get "$1" 2>/dev/null | grep -oP 'dev \K\S+' | head -1; }   # the interface traffic to $1 leaves by

finish() {
    if   (( problems )); then urg=critical; nicon=security-low; msg="Not safe: $(count "$problems" problem)"
    elif (( warnings )); then urg=normal; nicon=security-medium; msg="Protected: $(count "$warnings" warning)"
    else urg=low; nicon=security-high; msg="Protected: VPN up, no DNS leak"; fi
    on_screen || notify-send -a "VPN check" -u "$urg" -i "$nicon" "$msg" "$exit_line" 2>/dev/null || true
    if (( problems )); then
        echo >&2
        die "Not safe: $(count "$problems" problem). Fix what the red lines above say, then check again."   # exits 1
    fi
    last "Protected" "VPN up, no DNS leak$( (( warnings )) && echo ", $(count "$warnings" warning)")"
    exit 0
}

title "VPN check" "" "$I_VPN"

# ── 1. Tunnel ──────────────────────────────────────────────
step "VPN"
tunnels=$(ip -d -j link show | jq -r '.[] | select(.linkinfo.info_kind=="wireguard" or .linkinfo.info_kind=="tun") | select(.flags | index("UP")) | .ifname')
nm_vpn=$(nmcli -t -f TYPE,DEVICE,NAME connection show --active 2>/dev/null |   # the name last: it can have a : in it
         sed -nE 's/^(wireguard|vpn):([^:]*):(.*)$/\3 (\1, \2)/; T; s/\\(.)/\1/g; p')
if [ -n "$tunnels" ]; then
    for t in $tunnels; do ok "Tunnel $B$t$R$C_muted is up"; done
    if [ -n "$nm_vpn" ]; then note "NetworkManager: $nm_vpn"; fi
else
    problem "No VPN tunnel is up. Connect the VPN in the network drawer, then check again."
fi

# ── 2. Routing ─────────────────────────────────────────────
step "Routing"
for dst in 1.1.1.1 2606:4700:4700::1111; do
    dev=$(route_dev "$dst")
    fam=$([[ $dst == *:* ]] && echo IPv6 || echo IPv4)
    if [ -z "$dev" ]; then
        note "$fam: no route"
    elif grep -qxF "$dev" <<<"$tunnels"; then
        ok "$fam internet traffic goes through $B$dev$R"
    else
        problem "$fam internet traffic goes through $B$dev$R, outside the VPN. Set the VPN's profile to carry all traffic, then check again."
    fi
done

# ── 3. Configured DNS servers ──────────────────────────────
step "DNS servers in /etc/resolv.conf"
mapfile -t servers < <(awk '/^nameserver/ {print $2}' /etc/resolv.conf)
for s in "${servers[@]}"; do
    dev=$(route_dev "$s")
    if grep -qxF "${dev:-none}" <<<"$tunnels"; then
        ok "$s  ${C_muted}via $dev$R"
    else
        doubt "$s  ${C_muted}via ${dev:-?}: outside the tunnel, used if the VPN's DNS doesn't answer$R"
    fi
done

# ── 4. DNS leak test ───────────────────────────────────────
step "DNS leak test (bash.ws)"
id=$(curl -fsS --max-time 8 https://bash.ws/id 2>/dev/null)
if ! [[ $id =~ ^[a-z0-9]+$ ]]; then
    problem "Couldn't reach bash.ws: no internet, or it's blocked. Try again in a minute."; finish
fi
for i in $(seq 1 10); do getent ahosts "$i.$id.bash.ws" >/dev/null 2>&1 & done; wait
result=$(curl -fsS --max-time 15 "https://bash.ws/dnsleak/test/$id?json" 2>/dev/null)
[ -n "$result" ] || { problem "bash.ws gave no result. Try again in a minute."; finish; }
# Strip control characters from everything bash.ws sent: its text goes straight
# to the terminal, and escape sequences in it could drive kitty.
result=$(jq -c 'walk(if type == "string" then gsub("[\u0001-\u001f\u007f-\u009f]"; "") else . end)' <<<"$result" 2>/dev/null)
[ -n "$result" ] || { problem "bash.ws gave no valid result. Try again in a minute."; finish; }

fmt='"\(.ip)  \($muted)\([.country_name, .asn] | map(select((. // "") != "")) | join(", "))\($r)"'   # quiet text is muted, never ANSI dim
exit_asn=$(jq -r '[.[] | select(.type=="ip") | .asn] | first // ""' <<<"$result")
exit_line=$(jq -r '[.[] | select(.type=="ip")] | first // empty | "Exit: \(.ip)\(if (.country_name // "") == "" then "" else " (\(.country_name))" end)"' <<<"$result")
caption "Your public IP"
while IFS= read -r line; do
    fact "$line"
done < <(jq -r --arg muted "$C_muted" --arg r "$R" ".[] | select(.type==\"ip\") | $fmt" <<<"$result")
caption "DNS servers that answered"
answered=0
while IFS=$'\t' read -r ip asn line; do
    [ -z "$ip" ] && continue
    answered=1
    if [ -z "$exit_asn" ]; then doubt "$line  ${C_muted}bash.ws didn't say which network your public IP is on, so this can't be compared.$R"
    elif [ "$asn" = "$exit_asn" ]; then ok "$line"
    else problem "$line  ${C_muted}not your VPN's network. Set the VPN's DNS servers in its profile, then check again.$R"; fi
done < <(jq -r --arg muted "$C_muted" --arg r "$R" ".[] | select(.type==\"dns\") | [.ip, (if (.asn // \"\") == \"\" then \"?\" else .asn end), $fmt] | @tsv" <<<"$result")
conclusion=$(jq -r '.[] | select(.type=="conclusion") | .ip' <<<"$result")
case "$conclusion" in
    *"not leaking"*) ok "bash.ws: $conclusion" ;;
    "")              if (( answered )); then doubt "bash.ws gave no conclusion"
                     else problem "bash.ws named no DNS server and gave no conclusion. Try again in a minute."; fi ;;
    *)               problem "bash.ws: ${conclusion%.}. Set the VPN's DNS servers in its profile, then check again." ;;
esac

finish
