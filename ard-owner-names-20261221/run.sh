#!/bin/bash
# Serve the same zones from six authoritative servers on a private Docker
# network and ask each the same questions. Prints one line per query:
# server, zone, name, type, status, answer. Nothing leaves the Docker network
# except the image pulls and the NSD package install.
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
NET=ardtest
ZONES="noindex withindex sibling atagents hostagents"
BIND=internetsystemsconsortium/bind9@sha256:978201d91548ec63c3b1c1befd5e6a3c9fa127f79f9058fd82d8e3493fe90ce1
KNOT=cznic/knot@sha256:6cba878086fbf555ab19cfd3eed4991caf2521373c23fee495e33550e7ffb775
PDNS49=powerdns/pdns-auth-49@sha256:f109e995c39df2632583a88214173967523ce3e6fe1fd36d02e0b400e4c03472
PDNS50=powerdns/pdns-auth-50@sha256:cdfeac364469d41adc908e20c605a544e97ed9bf1401735705671fc9456a29c7
COREDNS=coredns/coredns@sha256:0a9d8c8ddf34347eb59aad9a8784f0710de88d6d112726d11d271f9bc6daca26
ALPINE=alpine@sha256:bc21487101ae47172509130ee1092cc273a831968d64b617776d1f69c81e42ab
SERVERS="bind knot nsd pdns49 pdns50 coredns"

W=$(mktemp -d "$D/work.XXXX"); mkdir "$W/zones" "$W/conf"; chmod 755 "$W" "$W/zones" "$W/conf"
cleanup() { for s in $SERVERS; do docker rm -f "ard-$s" >/dev/null 2>&1 || true; done; docker network rm $NET >/dev/null 2>&1 || true; rm -rf "$W"; }
trap cleanup EXIT
cp "$D"/zones/*.zone "$W/zones/"

# One config per server, generated from the zone list.
{ echo 'options { directory "/tmp"; listen-on port 53 { any; }; recursion no; dnssec-validation no; };'
  for z in $ZONES; do echo "zone \"$z.example\" { type primary; file \"/zones/$z.example.zone\"; };"; done; } > "$W/conf/named.conf"
{ printf 'server:\n    listen: 0.0.0.0@53\ndatabase:\n    storage: /tmp/knotdb\nzone:\n'
  for z in $ZONES; do printf '  - domain: %s.example\n    file: /zones/%s.example.zone\n' "$z" "$z"; done; } > "$W/conf/knot.conf"
{ printf 'server:\n    ip-address: 0.0.0.0\n    port: 53\n    username: ""\n    zonesdir: "/zones"\n    database: ""\n'
  for z in $ZONES; do printf 'zone:\n    name: %s.example\n    zonefile: %s.example.zone\n' "$z" "$z"; done; } > "$W/conf/nsd.conf"
for z in $ZONES; do echo "zone \"$z.example\" { type master; file \"/zones/$z.example.zone\"; };"; done > "$W/conf/pdns-named.conf"
printf 'launch=bind\nbind-config=/conf/pdns-named.conf\nlocal-address=0.0.0.0\nlocal-port=53\nsetuid=root\nsetgid=root\nguardian=no\ndaemon=no\nsocket-dir=/tmp\n' > "$W/conf/pdns.conf"
for z in $ZONES; do printf '%s.example:53 {\n    file /zones/%s.example.zone\n}\n' "$z" "$z"; done > "$W/conf/Corefile"
chmod 644 "$W"/zones/* "$W"/conf/*

docker network rm $NET >/dev/null 2>&1 || true; docker network create $NET >/dev/null
start() { n=$1; shift; docker run -d --name "ard-$n" --network $NET -v "$W/zones":/zones:ro -v "$W/conf":/conf:ro "$@" >/dev/null; }
start bind    --user root --entrypoint named $BIND -c /conf/named.conf -g
start knot    --entrypoint knotd $KNOT -c /conf/knot.conf
start nsd     --entrypoint sh $ALPINE -c 'apk add -q nsd >/dev/null && nsd -d -c /conf/nsd.conf'
start pdns49  --user root --entrypoint pdns_server $PDNS49 --config-dir=/conf
start pdns50  --user root --entrypoint pdns_server $PDNS50 --config-dir=/conf
start coredns $COREDNS -conf /conf/Corefile
sleep 15

for s in $SERVERS; do
  echo "# $s: $(docker logs "ard-$s" 2>&1 | grep -o -E 'BIND 9\.[0-9.]+|Knot DNS [0-9.]+|PowerDNS Authoritative Server [0-9.]+|CoreDNS-[0-9.]+|NSD [0-9.]+' | head -1)"
  for z in $ZONES; do
    while read -r n t; do
      o=$(docker run --rm --network $NET --entrypoint dig $BIND +norec +time=2 +tries=1 "@ard-$s" "$n.$z.example" "$t" 2>&1 || true)
      st=$(echo "$o" | sed -n 's/.*status: \([A-Z]*\).*/\1/p'); [ -z "$st" ] && st=NO-RESPONSE
      an=$(echo "$o" | awk '/ANSWER SECTION/{f=1;next} /^$/{f=0} f' | awk '{$1=$2=$3="";print}' | sed 's/^ *//' | tr '\n' ';')
      printf '%-8s %-10s %-17s %-5s %-9s %s\n' "$s" "$z" "$n" "$t" "$st" "$an"
    done < "$D/queries.txt"
  done
done
