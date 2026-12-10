#!/usr/bin/env bash
# A DAN record (TYPE65417) and a DNS-AID SVCB record (key65400) from a zone file, signed online, behind a public resolver.
# Usage: ./public-resolvers-run2-dawn.sh <label> <resolver ip> <zone>
set -u
LABEL="$1"; R="$2"; Z="$3"
TOOLS=internetsystemsconsortium/bind9:9.20
q() {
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
echo "=== $LABEL ($R) zone $Z  $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="
for p in "dan-test TYPE65417" "svcb-test SVCB"; do
  set -- $p; N="$1._agents.$Z"
  echo " $N: HTTPS three times (no data is correct), then $2 three times:"
  line "$N" HTTPS; line "$N" HTTPS; line "$N" HTTPS
  line "$N" "$2"; line "$N" "$2"; line "$N" "$2"
done
