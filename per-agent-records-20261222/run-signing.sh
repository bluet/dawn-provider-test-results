#!/bin/bash
# Can the agent names in a signed zone be listed? The same 1,000 names signed three ways:
# NSEC, NSEC3 (RFC 9276 settings) and online signing. Local Docker network only (--internal).
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd); NET=ps-net; S=10.213.78.2
KNOT=cznic/knot@sha256:6cba878086fbf555ab19cfd3eed4991caf2521373c23fee495e33550e7ffb775
W=""
cleanup(){ docker rm -f ps-knot >/dev/null 2>&1 || true; docker network rm $NET >/dev/null 2>&1 || true; [ -z "$W" ] || rm -rf "$W"; }
trap cleanup EXIT; cleanup; W=$(mktemp -d "${TMPDIR:-/tmp}/ps.XXXX")
docker network create --internal --subnet 10.213.78.0/24 $NET >/dev/null
# 500 names that can be guessed, 500 random ones
{ seq -f 'agent%04g' 1 500; for _ in $(seq 500); do od -An -N8 -tx1 /dev/urandom | tr -d ' \n'; echo; done; } > "$W/names.txt"
for z in nsec nsec3 online; do
  { printf '$ORIGIN %s.example.\n$TTL 300\n@ SOA ns1 h 1 3600 600 86400 60\n@ NS ns1\nns1 A %s\n' $z $S
    sed 's/$/._agents SVCB 1 host alpn="h2"/' "$W/names.txt"; } > "$W/$z.example.zone"; done
cat > "$W/knot.conf" <<C
server:
  listen: 0.0.0.0@53
  rundir: /run/knot
database:
  storage: /d
log:
  - target: stderr
    any: warning
policy:
  - id: n3
    nsec3: on
    nsec3-iterations: 0
    nsec3-salt-length: 0
template:
  - id: default
    storage: /d
    file: "%s.zone"
    zonefile-sync: -1
    zonefile-load: whole
    journal-content: changes
zone:
  - domain: nsec.example
    dnssec-signing: on
  - domain: nsec3.example
    dnssec-signing: on
    dnssec-policy: n3
  - domain: online.example
    module: mod-onlinesign
C
docker run -d --name ps-knot --network $NET --ip $S -v "$W":/d $KNOT sh -c 'mkdir -p /run/knot; exec knotd -c /d/knot.conf' >/dev/null
P(){ docker exec -i ps-knot "$@"; }
for _ in $(seq 60); do [ "$(for z in nsec nsec3 online; do P kdig @$S $z.example DNSKEY +short 2>/dev/null | head -1; done | wc -l)" -eq 3 ] && break; sleep 1; done
cat > "$W/walk.sh" <<'T'
z=$1.example; n=$z; q=0; c=0
while [ $q -lt 3000 ]; do q=$((q+1)); nx=$(kdig @$2 "$n" NSEC +short 2>/dev/null | awk 'NR==1{print $1}'); [ -z "$nx" ] && break
  case $nx in agent*._agents.*|[0-9a-f]*._agents.*) c=$((c+1));; esac; [ "$nx" = "$z." ] && break; n=$nx
  [ $q -eq 50 ] && [ $c -eq 0 ] && break; done
echo "[$1] following the NSEC chain: $c of 1000 agent names listed with $q queries"
T
{ date -u '+run at %Y-%m-%dT%H:%M:%SZ'; echo "authoritative: Knot DNS 3.6.3 ($KNOT)"
P sh /d/walk.sh nsec $S; P sh /d/walk.sh nsec3 $S; P sh /d/walk.sh online $S
for i in $(seq 20000); do echo "x$i._agents.nsec3.example SVCB"; done > "$W/q.txt"
P sh -c "xargs -n 400 sh -c 'a=; while [ \$# -gt 1 ]; do a=\"\$a -q \$1 -t \$2\"; shift 2; done; kdig @$S +dnssec +noall +authority \$a' x < /d/q.txt" > "$W/n3.txt"
python3 -I - "$W" <<'Y'
import sys,re,hashlib,base64
W=sys.argv[1]; T=bytes.maketrans(b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567",b"0123456789ABCDEFGHIJKLMNOPQRSTUV")
def h(name):
    w=b"".join(bytes([len(l)])+l.encode() for l in name.lower().split("."))+b"\0"
    return base64.b32encode(hashlib.sha1(w).digest()).translate(T).decode()
seen=set()
for m in re.finditer(r"^([0-9A-Va-v]{32})\.nsec3\.example\.\s.*?NSEC3\s+\d+ \d+ \d+ \S+ ([0-9A-Va-v]{32})",open(W+"/n3.txt").read(),re.M): seen|={m[1].upper(),m[2].upper()}
names=open(W+"/names.txt").read().split(); H={h(f"{n}._agents.nsec3.example"):n for n in names}
got=[H[x] for x in seen if x in H]
guess={h(f"agent{i:04d}._agents.nsec3.example"):f"agent{i:04d}" for i in range(10000)}
rec=[guess[x] for x in seen if x in guess]
print(f"[nsec3] 20000 queries for random names returned the hashes of {len(got)} of 1000 agent names")
print(f"[nsec3] offline, a list of 10000 guesses (agent0000 to agent9999) turned {len(rec)} hashes into names; {sum(not g.startswith('agent') for g in got)} hashes of random names stayed unknown")
Y
R=$(tail -1 "$W/names.txt")
for z in nsec nsec3 online; do for n in "$R" 0000000000000000; do echo "[$z] one direct query, $([ $n = "$R" ] && echo 'existing agent' || echo 'no such agent '): $(P kdig @$S $n._agents.$z.example SVCB | awk -F'status: ' '/status:/{split($2,a,";");s=a[1]} /ANSWER:/{match($0,/ANSWER: [0-9]+/);c=substr($0,RSTART+8,RLENGTH-8)} END{print s", "c" answer record(s)"}')"; done; done
date -u '+end %H:%M:%SZ'; } 2>&1 | tee "$D/results-signing.txt"
