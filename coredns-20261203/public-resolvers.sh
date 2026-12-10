#!/usr/bin/env bash
# Does a public resolver deny SVCB / MX / CAA after a no-data answer at the same name?
# The server (stock CoreDNS 1.15.0, online signing) answers SVCB and MX at every agent name and CAA at the apex,
# so an empty NOERROR answer for those through a resolver is a wrong denial.
# Needs a public test zone with a DS record at its parent, served by CoreDNS with online signing, in which
# every name below the zone answers SVCB and MX and the apex has a CAA record.
# Usage: ZONE=<test zone> ./public-resolvers.sh <label> <resolver ip> [rounds]   (about 7 queries per round plus 6 at the end)
set -u
LABEL="$1"; R="$2"; ROUNDS="${3:-3}"; Z="${ZONE:?set ZONE to the test zone}"
TOOLS=internetsystemsconsortium/bind9:9.20
q() { # name type -> "rcode flags answers [first answer or NSEC list]"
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
line() { printf '  %-44s %-6s %s\n' "$1" "$2" "$(q "$1" "$2")"; }
echo "=== $LABEL ($R)  $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="
C="ctl-$LABEL-$RANDOM.$Z"
echo " control (SVCB asked first at a fresh name):"; line "$C" SVCB
for i in $(seq 1 "$ROUNDS"); do
  N="t$i-$LABEL-$RANDOM.$Z"
  echo " round $i: HTTPS three times (no data is correct), then SVCB three times and MX once:"
  line "$N" HTTPS; line "$N" HTTPS; line "$N" HTTPS
  line "$N" SVCB;  line "$N" SVCB;  line "$N" SVCB
  line "$N" MX
done
echo " apex: HTTPS three times (no data is correct), then CAA three times:"
line "$Z" HTTPS; line "$Z" HTTPS; line "$Z" HTTPS
line "$Z" CAA; line "$Z" CAA; line "$Z" CAA
