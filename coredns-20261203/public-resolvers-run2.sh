#!/usr/bin/env bash
# Does a public resolver deny SVCB / MX / CAA after a no-data answer at the same name?
# Usage: ./public-resolvers-run2.sh <label> <resolver ip> <zone> <trigger type: HTTPS or AAAA> [rounds]
# The server answers SVCB and MX at every name below the zone and CAA at the apex; it has no HTTPS and no AAAA.
set -u
LABEL="$1"; R="$2"; Z="$3"; TRIG="$4"; ROUNDS="${5:-3}"
TOOLS=internetsystemsconsortium/bind9:9.20
q() { # name type -> "rcode [flags] answers=N  first answer or NSEC list"
  docker run --rm --platform linux/amd64 --entrypoint dig "$TOOLS" @"$R" +dnssec +tries=1 +time=4 "$1" "$2" 2>/dev/null | awk -v t="$2" '
    /status:/ {gsub(",","",$6); rc=$6}
    /^;; flags:/ {f=$0; sub(/^;; flags: /,"",f); sub(/;.*/,"",f)}
    /^;; ANSWER SECTION/ {sec="an"} /^;; AUTHORITY SECTION/ {sec="au"} /^;; ADDITIONAL/ {sec="ad"}
    sec=="an" && $4==t && !/^;/ {n++; if(!a){a=$0; sub(/^[^ \t]+[ \t]+[0-9]+[ \t]+IN[ \t]+/,"",a)}}
    sec=="au" && $4=="NSEC" {ns=$0; sub(/^[^ \t]+[ \t]+[0-9]+[ \t]+IN[ \t]+NSEC[ \t]+[^ \t]+[ \t]+/,"",ns)}
    END {if(rc=="") {print "no reply"; exit}
         printf "%s [%s] answers=%d  %s\n", rc, f, n+0, (n? a : (ns? "NSEC types: " ns : ""))}'
  sleep 0.4
}
line() { printf '  %-40s %-9s %s\n' "$1" "$2" "$(q "$1" "$2")"; }
echo "=== $LABEL ($R) zone $Z trigger $TRIG  $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="
echo " control (SVCB asked first at a fresh name):"; line "c-$RANDOM-$LABEL.$Z" SVCB
for i in $(seq 1 "$ROUNDS"); do
  N="t$i-$RANDOM-$LABEL.$Z"
  echo " round $i: $TRIG three times (no data is correct), then SVCB three times and MX once:"
  line "$N" "$TRIG"; line "$N" "$TRIG"; line "$N" "$TRIG"
  line "$N" SVCB;  line "$N" SVCB;  line "$N" SVCB
  line "$N" MX
done
echo " apex: $TRIG three times (no data is correct), then CAA three times:"
line "$Z" "$TRIG"; line "$Z" "$TRIG"; line "$Z" "$TRIG"
line "$Z" CAA; line "$Z" CAA; line "$Z" CAA
