#!/bin/sh
# https://github.com/paijp/vps-subdomain-mcp
#
# Zone serial helper shared by setupdone / zone.sh and the zonebump /
# zonecheck targets. The same file is in full/, subdomain/ and multidomain/.
#
#   sh scripts/zone-tool.sh serial <domain> <zone-file>
#       Print the serial a rewritten zone must carry: the highest of today's
#       YYYYMMDD01, the zone file's serial + 1 and each secondary's serial + 1.
#       A secondary transfers a zone only when its serial goes up, so a zone
#       changed under the same serial (same-day rerun, rebuilt server whose
#       secondaries still hold the old zone) is never picked up.
#
#   sh scripts/zone-tool.sh bump <domain> <zone-file>
#       Raise the zone file's serial to that value (named-checkzone first),
#       then rndc reload + notify. The contents are not changed.
#
#   sh scripts/zone-tool.sh check <domain> <zone-file>
#       Compare the serial and the main records (A, MX, TXT at @, at a
#       wildcard name, at mail._domainkey and _dmarc) as served here and by
#       each secondary, and the served DKIM key with opendkim's key. Lines:
#         OK       ...
#         WARN     ...   (secondary behind or not answering: a transfer may be pending)
#         DIFFER   ...   (same serial, different contents: run the bump)
#       Exit 1 if any DIFFER.
#
# Secondaries are the zone's NS names outside the domain itself (e.g.
# ns1.dns.ne.jp), as served by the local BIND.
set -eu

die() { echo "Error: $*" >&2; exit 1; }

MODE=${1:-}
D=$(printf '%s' "${2:-}" | tr 'A-Z' 'a-z')
ZF=${3:-}
[ -n "$D" ] && [ -n "$ZF" ] || die "usage: $0 serial|bump|check <domain> <zone-file>"

file_serial() {
    awk '/SOA/ { s = 1 } s && $1 ~ /^[0-9]+$/ { print $1; exit }' "$1" 2>/dev/null || true
}

q() {   # q <server> <type> <name>
    dig +short +time=3 +tries=1 @"$1" "$2" "$3" 2>/dev/null | sort || true
}

served_serial() {
    q "$1" SOA "$D" | awk 'NR == 1 { print $3 }'
}

secondaries() {
    q 127.0.0.1 NS "$D" | sed 's/\.$//' | while read -r ns; do
        case "$ns" in
            "$D"|*."$D") ;;
            *) echo "$ns" ;;
        esac
    done
}

contents() {   # digest of the records that matter, as served by $1
    for rr in "A $D" "MX $D" "TXT $D" "TXT zonecheck-probe.$D" \
              "TXT mail._domainkey.$D" "TXT _dmarc.$D"; do
        echo "== $rr"
        q "$1" $rr
    done | md5sum | cut -c1-12
}

next_serial() {
    n=$(date +%Y%m%d)01
    for s in $(file_serial "$ZF") $(for ns in $(secondaries); do served_serial "$ns"; done); do
        case $s in *[!0-9]*|'') continue ;; esac
        [ "$s" -ge "$n" ] && n=$((s + 1))
    done
    echo "$n"
}

case "$MODE" in
serial)
    next_serial
    ;;

bump)
    [ -f "$ZF" ] || die "$ZF not found"
    old=$(file_serial "$ZF")
    [ -n "$old" ] || die "no SOA serial found in $ZF"
    new=$(next_serial)
    tmp=$(mktemp "$(dirname "$ZF")/.$D.zone.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    awk -v old="$old" -v new="$new" '
        /SOA/ { s = 1 }
        s && !done && $1 == old { sub(old, new); done = 1 }
        { print }' "$ZF" > "$tmp"
    named-checkzone -q "$D" "$tmp" || die "zone check failed; $ZF left unchanged"
    cat "$tmp" > "$ZF"     # keep the file's owner, group and mode
    rndc reload "$D" >/dev/null
    rndc notify "$D" >/dev/null 2>&1 || true
    echo "$D: serial $old -> $new, reloaded and NOTIFY sent."
    for ns in $(secondaries); do
        s=$(served_serial "$ns"); echo "  $ns: serial ${s:-(no answer)}"
    done
    refresh=$(awk '/SOA/ { s = 1 } s && $1 ~ /^[0-9]+$/ { n++; if (n == 2) { print $1; exit } }' "$ZF")
    echo "  Secondaries that ignore NOTIFY pick it up at their next refresh (up to ${refresh:-?} s)."
    ;;

check)
    status=0
    lser=$(served_serial 127.0.0.1)
    [ -n "$lser" ] || { echo "DIFFER   $D: not served by the local BIND"; exit 1; }
    lsum=$(contents 127.0.0.1)
    fser=$(file_serial "$ZF")
    if [ "$fser" != "$lser" ]; then
        echo "WARN     $D: zone file serial $fser, served $lser (rndc reload $D?)"
    fi
    echo "OK       $D: local serial $lser"
    for ns in $(secondaries); do
        sser=$(served_serial "$ns")
        if [ -z "$sser" ]; then
            echo "WARN     $D: $ns did not answer"
            continue
        fi
        ssum=$(contents "$ns")
        if [ "$sser" = "$lser" ] && [ "$ssum" = "$lsum" ]; then
            echo "OK       $D: $ns serial $sser, same contents"
        elif [ "$sser" = "$lser" ]; then
            echo "DIFFER   $D: $ns serial $sser but different contents — run the zonebump target"
            status=1
        elif [ "$sser" -lt "$lser" ]; then
            echo "WARN     $D: $ns serial $sser, behind $lser (transfer pending until its refresh)"
        else
            echo "DIFFER   $D: $ns serial $sser is ahead of local $lser — run the zonebump target"
            status=1
        fi
    done
    key=/etc/opendkim/keys/$D/mail.txt
    if [ -f "$key" ]; then
        want=$(tr -d '\n\t "()' < "$key" | sed -n 's/.*p=\([A-Za-z0-9+\/=]*\).*/\1/p')
        have=$(q 127.0.0.1 TXT "mail._domainkey.$D" | tr -d '\n "' | sed -n 's/.*p=\([A-Za-z0-9+\/=]*\).*/\1/p')
        if [ -n "$want" ] && [ "$want" = "$have" ]; then
            echo "OK       $D: served DKIM key matches $key"
        else
            echo "DIFFER   $D: served DKIM key differs from $key"
            status=1
        fi
    fi
    exit $status
    ;;

*)
    die "usage: $0 serial|bump|check <domain> <zone-file>"
    ;;
esac
