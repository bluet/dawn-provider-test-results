#!/usr/bin/env bash
# A DAN record (TYPE65417) and a DNS-AID SVCB record (key65400) in a zone file on stock CoreDNS, signed two ways,
# with Unbound (default settings) in front. Needs only Docker. The network it creates has no route out.
# Usage: ./unbound-check.sh > unbound-check-output.txt 2>&1
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; W="$(mktemp -d "${TMPDIR:-/tmp}/nsec-dawn.XXXXXX")"
TOOLS=internetsystemsconsortium/bind9:9.20; CDNS=coredns/coredns:1.15.0; NET=dawn-check; Z=dawn-test.example
cleanup() { docker rm -f nsec-d-auth nsec-d-res >/dev/null 2>&1; docker network rm $NET >/dev/null 2>&1; rm -rf "$W"; }
[ -n "${KEEP:-}" ] || trap cleanup EXIT; cleanup 2>/dev/null; mkdir -p "$W/z" "$W/signed"; chmod 777 "$W/signed"
# let Docker pick a free subnet, then recreate the network with it so the two addresses can be fixed
docker network create --internal $NET >/dev/null
SUB="$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' $NET)"; docker network rm $NET >/dev/null
docker network create --internal --subnet "$SUB" $NET >/dev/null || { echo "could not create the test network"; exit 1; }
P="${SUB%.*}"; AUTH="$P.10"; RES="$P.20"
docker build -q -t nsec-unbound -f "$HERE/unbound.Dockerfile" "$HERE" >/dev/null
cat > "$W/z/zone.db" <<ZONE
\$ORIGIN $Z.
\$TTL 300
@   IN SOA ns1.$Z. hostmaster.$Z. 1 3600 600 86400 300
@   IN NS  ns1.$Z.
ns1 IN A   $AUTH
dan-test._agents  IN TYPE65417 \# 1 00
svcb-test._agents IN SVCB 1 mcp.$Z. alpn="mcp" port="443" key65400="mcp"
ZONE
KEY="$(docker run --rm --platform linux/amd64 -v "$W/z":/k -w /k --entrypoint dnssec-keygen $TOOLS -a ECDSAP256SHA256 -f KSK $Z 2>/dev/null | tail -1)"
PUB="$(awk '$3=="DNSKEY"||$4=="DNSKEY"{f=0; for(i=1;i<=NF;i++){ if(f) printf "%s",$i; if($i=="13") f=1 }}' "$W/z/$KEY.key")"
printf 'server:\n  interface: 0.0.0.0\n  access-control: 0.0.0.0/0 allow\n  chroot: ""\n  username: ""\n  use-syslog: no\n  module-config: "validator iterator"\n  trust-anchor: "%s. DNSKEY 257 3 13 %s"\nstub-zone:\n  name: "%s"\n  stub-addr: %s\n' "$Z" "$PUB" "$Z" "$AUTH" > "$W/unbound.conf"
printf '%s:53 {\n    errors\n    log\n    dnssec {\n        key file /z/%s\n    }\n    file /z/zone.db\n}\n' "$Z" "$KEY" > "$W/z/Corefile.online"
printf '%s:53 {\n    errors\n    log\n    sign /z/zone.db {\n        key file /z/%s\n        directory /signed\n    }\n    file /signed/db.%s.signed\n}\n' "$Z" "$KEY" "$Z" > "$W/z/Corefile.presigned"
q() { printf '  %-36s %-10s ' "$2" "$3"; docker run --rm --platform linux/amd64 --network "container:$1" --entrypoint dig $TOOLS @127.0.0.1 ${4:-} +dnssec +noall +comments +answer +authority +tries=1 +time=5 "$2" "$3" 2>&1 | grep -v '^WARNING: The requested' | awk '/^;; ->>HEADER/{s=$6; sub(/,/,"",s)} /^;; flags:/{f=$0; sub(/^;; flags: /,"",f); sub(/;.*/,"",f)} $3=="IN" && $4!="RRSIG" && $4!="SOA"{r=r"  "$4; for(i=5;i<=NF&&i<=30;i++) r=r" "$i} END{printf "%s [%s]%s\n", s, f, (r==""?"  (no records)":r)}' | cut -c1-260; }
one() { # label, Corefile
  docker rm -f nsec-d-auth nsec-d-res >/dev/null 2>&1
  docker run -d --name nsec-d-auth --network $NET --ip $AUTH -v "$W/z":/z:ro -v "$W/signed":/signed $CDNS -conf "/z/$2" >/dev/null; sleep 4
  # the sign plugin writes the signed file at start-up, after the file plugin has looked for it: start once more
  case "$2" in *presigned) docker restart nsec-d-auth >/dev/null; sleep 3;; esac
  echo; echo "=== $1 ==="
  [ "$(docker inspect -f '{{.State.Running}}' nsec-d-auth)" = true ] || { echo "server did not start:"; docker logs nsec-d-auth 2>&1 | tail -5; return; }
  echo "denial record straight from the server (HTTPS asked at each name):"
  q nsec-d-auth dan-test._agents.$Z HTTPS +norec; q nsec-d-auth svcb-test._agents.$Z HTTPS +norec
  docker run -d --name nsec-d-res --network $NET --ip $RES -v "$W/unbound.conf":/unbound.conf:ro nsec-unbound unbound -d -c /unbound.conf >/dev/null; sleep 3
  echo "through Unbound (defaults), in this order:"
  q nsec-d-res dan-test._agents.$Z HTTPS; q nsec-d-res dan-test._agents.$Z TYPE65417
  q nsec-d-res svcb-test._agents.$Z HTTPS; q nsec-d-res svcb-test._agents.$Z SVCB
  echo "queries of those two types that reached CoreDNS: $(docker logs nsec-d-auth 2>&1 | grep -c -E '"(TYPE65417|SVCB) IN ')"
}
echo "A DAN record and a DNS-AID SVCB record on stock CoreDNS, Unbound with default settings in front"
date -u '+run at %Y-%m-%dT%H:%M:%SZ'
echo "server: $CDNS $(docker run --rm $CDNS -version | tr '\n' ' ')"; echo "resolver: Unbound, $(docker run --rm nsec-unbound unbound -V | head -1), from the alpine:3 package"; echo "tools: $(docker run --rm --platform linux/amd64 --entrypoint dig $TOOLS -v 2>&1 | grep DiG)"
one "signed online (dnssec plugin)" Corefile.online
one "signed ahead (sign plugin, served by file)" Corefile.presigned
