#!/bin/bash
# What happens when every agent needs its own DNS record: time until a new agent is visible,
# transfer to a second name server, and what a signed zone reveals. Local Docker network only (--internal).
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd); NET=pa-net; N=${N:-100000}
KNOT=cznic/knot@sha256:6cba878086fbf555ab19cfd3eed4991caf2521373c23fee495e33550e7ffb775
UNBOUND=klutchell/unbound@sha256:327a63933b64ec218b1e5908904ea84ba49995a04fff3b867f7c17e6bc754856
W=""
cleanup(){ docker rm -f pa-prim pa-sec pa-unb >/dev/null 2>&1 || true; docker network rm $NET >/dev/null 2>&1 || true; [ -z "$W" ] || rm -rf "$W"; }
trap cleanup EXIT; cleanup; W=$(mktemp -d "${TMPDIR:-/tmp}/pa.XXXX"); mkdir -p "$W/p" "$W/s" "$W/u"
docker network create --internal --subnet 10.213.77.0/24 $NET >/dev/null
zone(){ # name, SOA minimum
  printf '$ORIGIN %s.\n$TTL 300\n@ %s SOA ns1 h 1 3600 600 86400 %s\n@ NS ns1\n@ NS ns2\nns1 A 10.213.77.2\nns2 A 10.213.77.3\n' "$1" "$2" "$2"; }
zone neg60.example 60 > "$W/p/neg60.example.zone"; zone neg300.example 300 > "$W/p/neg300.example.zone"
{ zone wild.example 60; echo '* SVCB 1 . alpn="h2" port=443'; } > "$W/p/wild.example.zone"
{ zone sig60.example 60; for i in $(seq 1 1000); do printf 'agent%04d._agents SVCB 1 host alpn="h2"\n' "$i"; done; } > "$W/p/sig60.example.zone"
{ zone big.example 60; seq 1 "$N" | awk '{printf "agent%07d._agents SVCB 1 host alpn=\"h2\" port=443\n",$1}'; } > "$W/p/big.example.zone"
Z="neg60 neg300 wild sig60 big"
conf(){ # role
  printf 'server:\n  listen: 0.0.0.0@53\n  rundir: /run/knot\ndatabase:\n  storage: /d\nlog:\n  - target: stderr\n    any: warning\nremote:\n  - id: peer\n    address: %s\nacl:\n  - id: ok\n    address: 10.213.77.0/24\n    action: [transfer, notify]\n' "$2"
  printf 'template:\n  - id: default\n    storage: /d\n    file: "%%s.zone"\n    acl: ok\n    journal-content: changes\n    zonefile-load: whole\n    zonefile-sync: -1\n'
  echo 'zone:'; for z in $Z; do echo "  - domain: $z.example"; [ "$1" = p ] && echo '    notify: peer' || echo '    master: peer'; if [ "$1" = p ] && [ $z = sig60 ]; then echo '    dnssec-signing: on'; fi; done; }
conf p 10.213.77.3 > "$W/p/knot.conf"; conf s 10.213.77.2 | sed 's/zonefile-load: .*/zonefile-load: none/' > "$W/s/knot.conf"
docker run -d --name pa-prim --network $NET --ip 10.213.77.2 -v "$W/p":/d $KNOT sh -c 'mkdir -p /run/knot; exec knotd -c /d/knot.conf' >/dev/null
docker run -d --name pa-sec --network $NET --ip 10.213.77.3 -v "$W/s":/d $KNOT sh -c 'mkdir -p /run/knot; exec knotd -c /d/knot.conf' >/dev/null
P(){ docker exec -i pa-prim "$@"; }
for _ in $(seq 60); do P kdig @10.213.77.3 big.example SOA +short +time=1 +retry=0 2>/dev/null | grep -q ns1 && P kdig @10.213.77.2 sig60.example DNSKEY +short 2>/dev/null | grep -q 257 && break; sleep 1; done
P sh -c 'keymgr -c /d/knot.conf sig60.example ds' | awk '$5==2' > "$W/u/anchor.txt"
{ printf 'server:\n  interface: 0.0.0.0\n  access-control: 0.0.0.0/0 allow\n  do-not-query-localhost: no\n  username: ""\n  chroot: ""\n  aggressive-nsec: yes\n  trust-anchor-file: "/conf/anchor.txt"\n'; for z in $Z; do printf 'stub-zone:\n  name: "%s.example"\n  stub-addr: 10.213.77.2\n' $z; done; } > "$W/u/unbound.conf"
docker run -d --name pa-unb --network $NET --ip 10.213.77.4 -v "$W/u":/conf:ro $UNBOUND -d -c /conf/unbound.conf >/dev/null; sleep 2
cat > "$W/p/t.sh" <<'T'
R=10.213.77.4; now(){ date +%s%3N; }
add(){ z=$1; shift; knotc -c /d/knot.conf zone-begin $z >/dev/null; for n in "$@"; do knotc -c /d/knot.conf zone-set $z $n._agents 300 SVCB '1 host alpn="h2"' >/dev/null; done; knotc -c /d/knot.conf -b zone-commit $z >/dev/null; }
st(){ kdig @$1 $2 SVCB +time=1 +retry=0 | grep -o 'status: [A-Z]*' | cut -c9-; }
wait_ok(){ t0=$1; n=$2; while :; do if [ "$(kdig @$R $n SVCB +short +time=1 +retry=0)" ]; then echo $(( ($(now)-t0)/1000 )); return; fi; sleep 1; [ $(( $(now)-t0 )) -gt 400000 ] && { echo "over 400"; return; }; done; }
case $1 in
neg) z=$2; echo "[$z] asked before creation: $(st $R early._agents.$z)"; add $z early fresh; t0=$(now)
  echo "[$z] at the authoritative server after creation: early=$(st 10.213.77.2 early._agents.$z) fresh=$(st 10.213.77.2 fresh._agents.$z)"
  f=$(wait_ok $t0 fresh._agents.$z); e=$(wait_ok $t0 early._agents.$z); echo "[$z] visible through the resolver after: never asked before = ${f}s, asked once before creation = ${e}s";;
wild) echo "[wild] a name never configured: $(kdig @$R brand-new.wild.example SVCB +short)";;
agg) z=sig60.example; echo "[sig60] ask another unused name (agent0500a): $(st $R agent0500a._agents.$z)"; add $z agent0500b; t0=$(now)
  echo "[sig60] at the authoritative server after creation: agent0500b=$(st 10.213.77.2 agent0500b._agents.$z)"; echo "[sig60] agent0500b was never asked before; visible through the resolver (RFC 8198 on) after $(wait_ok $t0 agent0500b._agents.$z)s";;
sync) i=0; while [ $i -lt 10 ]; do i=$((i+1)); s0=$(now); add big.example sync$i; s1=$(now); while [ -z "$(kdig @10.213.77.3 sync$i._agents.big.example SVCB +short +time=1 +retry=0)" ]; do :; done; echo "[big] add $i: commit $((s1-s0)) ms, on the second server $(( $(now)-s1 )) ms later"; done
  t=$(now); c=$(kdig @10.213.77.2 big.example AXFR +noall +answer | wc -l); echo "[big] full transfer: $c records in $(( $(now)-t )) ms";;
walk) z=sig60.example; n=$z; q=0; c=0; while :; do q=$((q+1)); nx=$(kdig @10.213.77.2 $n NSEC +short | awk '{print $1}'); [ -z "$nx" ] && break; case $nx in agent*._agents.*) c=$((c+1));; esac; n=$nx; case $n in $z.) break;; esac; done; echo "[sig60] NSEC walk: $c agent names listed with $q queries";;
esac
T
{ date -u '+run at %Y-%m-%dT%H:%M:%SZ'; echo "authoritative: Knot DNS 3.6.3 ($KNOT)"; echo "resolver: $(docker run --rm --network none $UNBOUND -V 2>/dev/null | head -1)"; echo "agents in big.example: $N"
P sh /d/t.sh wild; P sh /d/t.sh neg neg60.example; P sh /d/t.sh agg; P sh /d/t.sh sync; P sh /d/t.sh walk
docker stats --no-stream --format '[big] memory {{.Name}} {{.MemUsage}}' pa-prim pa-sec; P sh /d/t.sh neg neg300.example; date -u '+end %H:%M:%SZ'; } 2>&1 | tee "$D/results.txt"
