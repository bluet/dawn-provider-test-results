#!/usr/bin/env bash
# HTTPS records at an agent hostname and SVCB records at an _agents-prefixed name, served by CoreDNS signing
# online, read through a validating resolver. Two zones on one server:
#   file.example  a zone file, one record per name (like a hosted provider with static records)
#   calc.example  answers computed from the query name by the template plugin (like a wildcard or scripted zone)
# After one no-data answer at a name, does the resolver still ask for (and get) the HTTPS or SVCB record there?
# Needs only Docker. The test network has no route out.
# Usage: ./https-svcb-check.sh [path to a linux coredns binary to test instead of the release image] > output.txt 2>&1
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; W="$(mktemp -d "${TMPDIR:-/tmp}/https-svcb.XXXXXX")"
TOOLS=internetsystemsconsortium/bind9:9.20; CDNS=coredns/coredns:1.15.0; NET=https-svcb-check
BIN="${1:-}"
cleanup() { docker rm -f hsc-auth hsc-unbound >/dev/null 2>&1; docker network rm $NET >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT; cleanup 2>/dev/null; mkdir -p "$W/z"
docker network create --internal $NET >/dev/null
SUB="$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' $NET)"; docker network rm $NET >/dev/null
docker network create --internal --subnet "$SUB" $NET >/dev/null || { echo "could not create the test network"; exit 1; }
P="${SUB%.*}"; AUTH="$P.10"; RES="$P.20"
docker build -q -t nsec-unbound -f "$HERE/unbound.Dockerfile" "$HERE" >/dev/null
keygen() { docker run --rm --platform linux/amd64 -v "$W/z":/k -w /k --entrypoint dnssec-keygen $TOOLS -a ECDSAP256SHA256 -f KSK "$1" 2>/dev/null | tail -1; }
pub() { awk '$3=="DNSKEY"||$4=="DNSKEY"{f=0; for(i=1;i<=NF;i++){ if(f) printf "%s",$i; if($i=="13") f=1 }}' "$W/z/$1.key"; }
KF="$(keygen file.example)"; KC="$(keygen calc.example)"
cat > "$W/z/file.db" <<ZONE
\$ORIGIN file.example.
\$TTL 300
@              IN SOA   ns1 hostmaster 1 3600 600 86400 300
@              IN NS    ns1
ns1            IN A     $AUTH
agent1         IN A     192.0.2.10
agent1         IN HTTPS 1 . alpn="h2"
_agents.agent1 IN SVCB  1 agent1.file.example. alpn="h2" port="443"
ZONE
cat > "$W/z/Corefile" <<CF
file.example:53 {
    errors
    log
    dnssec {
        key file /z/$KF
    }
    file /z/file.db
}
calc.example:53 {
    errors
    log
    dnssec {
        key file /z/$KC
    }
    template IN SOA calc.example {
        match "^calc\.example\.\$"
        answer "{{ .Name }} 300 IN SOA ns1.calc.example. hostmaster.calc.example. 1 3600 600 86400 300"
        fallthrough
    }
    template IN NS calc.example {
        match "^calc\.example\.\$"
        answer "{{ .Name }} 300 IN NS ns1.calc.example."
        fallthrough
    }
    # HTTPS at every agent hostname: one rule, TargetName "." (the owner name itself)
    template IN HTTPS calc.example {
        match "^[a-z0-9-]+\.calc\.example\.\$"
        answer "{{ .Name }} 300 IN HTTPS 1 . alpn=\"h2\""
        fallthrough
    }
    # SVCB at _agents.<agent>: the TargetName is the agent hostname, taken from the query name
    template IN SVCB calc.example {
        match "^_agents\.(?P<a>[a-z0-9-]+)\.calc\.example\.\$"
        answer "{{ .Name }} 300 IN SVCB 1 {{ .Group.a }}.calc.example. alpn=\"h2\" port=\"443\""
        fallthrough
    }
    template IN A calc.example {
        match "^[a-z0-9-]+\.calc\.example\.\$"
        answer "{{ .Name }} 300 IN A 192.0.2.10"
        fallthrough
    }
    # every other name and type below the zone: no data
    template IN ANY calc.example {
        match "^.+\.calc\.example\.\$"
        rcode NOERROR
        authority "calc.example. 300 IN SOA ns1.calc.example. hostmaster.calc.example. 1 3600 600 86400 300"
        fallthrough
    }
}
CF
printf 'server:\n  interface: 0.0.0.0\n  access-control: 0.0.0.0/0 allow\n  chroot: ""\n  username: ""\n  use-syslog: no\n  module-config: "validator iterator"\n  trust-anchor: "file.example. DNSKEY 257 3 13 %s"\n  trust-anchor: "calc.example. DNSKEY 257 3 13 %s"\n  domain-insecure: "example."\nstub-zone:\n  name: "file.example"\n  stub-addr: %s\nstub-zone:\n  name: "calc.example"\n  stub-addr: %s\n' "$(pub $KF)" "$(pub $KC)" "$AUTH" "$AUTH" > "$W/unbound.conf"
q() { # container, name, type, extra dig option
  printf '  %-28s %-6s ' "$2" "$3"
  docker run --rm --platform linux/amd64 --network "container:$1" --entrypoint dig $TOOLS @127.0.0.1 ${4:-} +dnssec +noall +comments +answer +authority +tries=1 +time=5 "$2" "$3" 2>&1 | grep -v '^WARNING: The requested' | awk '
    /^;; ->>HEADER/{s=$6; sub(/,/,"",s)} /^;; flags:/{f=$0; sub(/^;; flags: /,"",f); sub(/;.*/,"",f)}
    $3=="IN" && $4!="RRSIG" && $4!="SOA"{r=r"  "$4; for(i=5;i<=NF&&i<=40;i++) r=r" "$i}
    $3=="IN" && $4=="RRSIG"{g=g" RRSIG("$5")"}
    END{printf "%s [%s]%s%s\n", s, f, (r==""?"  (no records)":r), g}'
}
reached() { docker logs hsc-auth 2>&1 | grep -c -E "\"$1 IN $2\. "; }
echo "HTTPS and SVCB records from CoreDNS signing online, behind Unbound (default settings)"
date -u '+run at %Y-%m-%dT%H:%M:%SZ'
if [ -n "$BIN" ]; then
  cp "$BIN" "$W/z/coredns"; chmod 755 "$W/z/coredns"
  docker run -d --name hsc-auth --network $NET --ip $AUTH -v "$W/z":/z:ro --entrypoint /z/coredns $CDNS -conf /z/Corefile >/dev/null
  echo "server: binary given on the command line, sha256 $(shasum -a 256 "$BIN" | cut -c1-64), $(docker run --rm -v "$W/z":/z:ro --entrypoint /z/coredns $CDNS -version | tr '\n' ' ')"
else
  docker run -d --name hsc-auth --network $NET --ip $AUTH -v "$W/z":/z:ro $CDNS -conf /z/Corefile >/dev/null
  echo "server: $CDNS $(docker run --rm $CDNS -version | tr '\n' ' ')"
fi
echo "resolver: $(docker run --rm nsec-unbound unbound -V | head -1), trust anchors for both zones, aggressive-nsec left at its default"
sleep 4
[ "$(docker inspect -f '{{.State.Running}}' hsc-auth)" = true ] || { echo "server did not start:"; docker logs hsc-auth 2>&1 | tail -5; exit 1; }
for Z in file.example calc.example; do
  echo; echo "== $Z"
  echo "1. Straight from CoreDNS (TXT has no data: the NSEC shows which types the server says exist)"
  q hsc-auth agent1.$Z HTTPS +norec; q hsc-auth _agents.agent1.$Z SVCB +norec
  q hsc-auth agent1.$Z TXT +norec; q hsc-auth _agents.agent1.$Z TXT +norec
done
docker run -d --name hsc-unbound --network $NET --ip $RES -v "$W/unbound.conf":/unbound.conf:ro nsec-unbound unbound -d -c /unbound.conf >/dev/null; sleep 3
for Z in file.example calc.example; do
  echo; echo "== $Z through Unbound, in this order: a type with no data first, then the record that exists"
  H0="$(reached HTTPS agent1.$Z)"; S0="$(reached SVCB _agents.agent1.$Z)"
  q hsc-unbound agent1.$Z TXT; q hsc-unbound agent1.$Z HTTPS
  q hsc-unbound _agents.agent1.$Z TXT; q hsc-unbound _agents.agent1.$Z SVCB
  echo "  HTTPS queries for agent1.$Z that reached CoreDNS: $(( $(reached HTTPS agent1.$Z) - H0 )) of 1"
  echo "  SVCB queries for _agents.agent1.$Z that reached CoreDNS: $(( $(reached SVCB _agents.agent1.$Z) - S0 )) of 1"
done
echo; echo "CoreDNS errors in its log:"; docker logs hsc-auth 2>&1 | grep -E '\[ERROR\]|panic' | head -5 || true
