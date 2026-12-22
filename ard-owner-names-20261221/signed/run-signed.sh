#!/bin/bash
# Sign noindex.example with BIND, serve it, and query it through a validating Unbound.
# Writes raw dig output to signed/results-signed.txt. Local Docker network only.
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
NET=ardsig
BIND=internetsystemsconsortium/bind9@sha256:978201d91548ec63c3b1c1befd5e6a3c9fa127f79f9058fd82d8e3493fe90ce1
UNBOUND=klutchell/unbound@sha256:327a63933b64ec218b1e5908904ea84ba49995a04fff3b867f7c17e6bc754856
OUT="$D/results-signed.txt"
WORK=""

cleanup() {
  docker rm -f ardsig-auth ardsig-unbound >/dev/null 2>&1 || true
  docker network rm $NET >/dev/null 2>&1 || true
  [ -z "$WORK" ] || rm -rf "$WORK"
}
trap cleanup EXIT
cleanup
WORK=$(mktemp -d "${TMPDIR:-/tmp}/ardsig.XXXX")
docker network create $NET >/dev/null

cp "$D/named.conf" "$D/../zones/noindex.example.zone" "$D/sign-and-serve.sh" "$WORK/"
docker run -d --name ardsig-auth --network $NET --user root -v "$WORK":/in:ro -v "$WORK":/out \
  --entrypoint sh $BIND /in/sign-and-serve.sh >/dev/null
for _ in $(seq 30); do [ -s "$WORK/anchor.txt" ] && break; sleep 1; done
AUTH_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' ardsig-auth)

{ echo "# bind: $BIND"; echo "# unbound: $UNBOUND ($(docker run --rm $UNBOUND -V 2>/dev/null | head -1))"; } > "$OUT"

for conf in unbound-aggressive-nsec.conf unbound-plain.conf; do
  sed "s/stub-addr: .*/stub-addr: $AUTH_IP/" "$D/$conf" > "$WORK/$conf"
  docker rm -f ardsig-unbound >/dev/null 2>&1 || true
  docker run -d --name ardsig-unbound --network $NET -v "$WORK":/conf:ro $UNBOUND -d -c /conf/$conf >/dev/null
  sleep 3
  echo "## resolver config: $conf ($(grep -E 'aggressive-nsec|qname-minimisation' "$D/$conf" | tr -s ' ' | tr '\n' ' '))" >> "$OUT"
  for n in _index._agents _entries._agents _search._agents zz-random-name _index._agents.agent1; do
    echo "### $n.noindex.example SVCB" >> "$OUT"
    docker run --rm --network $NET --entrypoint dig $BIND +dnssec +time=3 +tries=1 \
      @ardsig-unbound "$n.noindex.example" SVCB 2>&1 | grep -E 'status:|flags:|IN[[:space:]]+SVCB' >> "$OUT"
  done
done
echo "done: $OUT"
