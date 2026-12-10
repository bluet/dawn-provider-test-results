#!/usr/bin/env bash
# The records from https://github.com/triont/dawn-provider-tests, run on stock CoreDNS.
# Needs only Docker. Nothing is published: each server runs in its own container with no port
# mapped, and dig and delv run inside that container's network namespace.
# Usage: ./run.sh <path to a clone of triont/dawn-provider-tests>  > output.txt 2>&1
set -u
SRC="${1:?usage: run.sh <path to a clone of triont/dawn-provider-tests>}"
IMG=coredns/coredns:1.15.0
TOOLS=internetsystemsconsortium/bind9:9.20      # for dig, delv and dnssec-keygen only
NAME=dawn-coredns-test
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/dawn-coredns.XXXXXX")"
trap 'docker rm -f "$NAME" >/dev/null 2>&1; rm -rf "$WORK"' EXIT

tool() { docker run --rm --platform linux/amd64 --network "container:$NAME" "$@" 2>&1 | grep -v '^WARNING: The requested image'; }

header() { # zone origin: the SOA, NS and A lines of the BIND test's zone files, under another origin
  printf '$ORIGIN %s\n$TTL 60\n@        IN SOA  ns1.%s hostmaster.%s 1 3600 600 86400 60\n@        IN NS   ns1.%s\nns1      IN A    127.0.0.1\n\n' "$1" "$1" "$1" "$1"
}

start() { # directory holding Corefile (and zone.db, keys); returns 1 if the server did not start
  docker rm -f "$NAME" >/dev/null 2>&1
  docker run -d --name "$NAME" -v "$1":/z:ro "$IMG" -conf /z/Corefile >/dev/null
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    sleep 0.5
    [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ] || break
    docker logs "$NAME" 2>&1 | grep -q '^CoreDNS-' && return 0
  done
  echo "   SERVER DID NOT START. Log:"
  docker logs "$NAME" 2>&1 | grep -v '^maxprocs' | sed 's/^/   /' | cut -c1-300
  return 1
}

ask() { # name type [extra dig options]
  local n="$1" t="$2"; shift 2
  echo "dig @127.0.0.1 +norec${*:+ $*} $n $t"
  tool --entrypoint dig "$TOOLS" @127.0.0.1 +norec +noall +comments +answer +authority +tries=1 +time=3 "$@" "$n" "$t" \
    | grep -E 'status:|flags: |IN|timed out' | sed 's/^/   /'
}

validate() { # anchor file, zone, name, type
  echo "delv @127.0.0.1 -a anchor.conf +root=$2 $3 $4"
  tool -v "$1":/anchor.conf:ro --entrypoint delv "$TOOLS" @127.0.0.1 -a /anchor.conf "+root=$2" "$3" "$4" \
    | grep -E '^;' | sed 's/^/   /' | cut -c1-200
}

makekey() { # zone: prints the key file base name, writes <zone>.anchor
  local base
  base="$(docker run --rm --platform linux/amd64 -v "$WORK/keys":/k -w /k --entrypoint dnssec-keygen "$TOOLS" \
    -a ECDSAP256SHA256 -f KSK "$1" 2>/dev/null | tail -1)"
  awk '$3=="DNSKEY"{printf "trust-anchors { \"%s\" static-key %s %s %s \"", $1,$4,$5,$6; for(i=7;i<=NF;i++) printf "%s",$i; print "\"; };"}' \
    "$WORK/keys/$base.key" > "$WORK/keys/$1.anchor"
  echo "$base"
}

corefile() { # zone, then extra lines for the server block
  { echo "$1:53 {"; shift; printf '%s\n' "$@"; echo "    errors"; echo "}"; }
}

one_record() { # label, zone, owner name, type, rdata, [second name to query]
  local d="$WORK/$1"; mkdir -p "$d"
  { header "$2."; printf '%s 60 IN %s %s\n' "$3" "$4" "$5"; } > "$d/zone.db"
  corefile "$2" "    file /z/zone.db" > "$d/Corefile"
  echo; echo "### $1"; echo "record: $3 60 IN $4 $5"
  start "$d" && ask "${6:-$3}" "$4"
}

mkdir -p "$WORK/keys"
date -u '+run at %Y-%m-%dT%H:%M:%SZ'
echo "server: $IMG $(docker image inspect "$IMG" --format '{{index .RepoDigests 0}}')"
echo "        $(docker run --rm "$IMG" -version | tr '\n' ' ')"
echo "tools:  $TOOLS, $(docker run --rm --platform linux/amd64 --entrypoint dig "$TOOLS" -v 2>&1 | grep DiG)"
echo "source records: triont/dawn-provider-tests at $(git -C "$SRC" rev-parse HEAD)"

echo; echo "===== Part 1: the two zone files of the BIND test, unchanged ====="
for z in dnsaid.triont.com.zone svcb.dnsaid.triont.com.zone; do
  d="$WORK/p1-$z"; mkdir -p "$d"
  cp "$SRC/dan-20261128-bind/$z" "$d/zone.db"
  corefile dnsaid.triont.com "    file /z/zone.db" > "$d/Corefile"
  echo; echo "### $z  (sha256 $(shasum -a 256 "$d/zone.db" | cut -d' ' -f1))"
  if start "$d"; then
    if [ "$z" = dnsaid.triont.com.zone ]; then
      ask dan-test._agents.dnsaid.triont.com TYPE65417
      ask _agents.dnsaid.triont.com TYPE65418
      ask junk._agents.dnsaid.triont.com TYPE65417
    else
      ask svcb-t2._agents.dnsaid.triont.com SVCB
    fi
  fi
done

echo; echo "===== Part 2: the seven test records and four controls, one zone per record ====="
while IFS='|' read -r id name type rdata; do
  [ -n "$id" ] && one_record "$id" gcp.dnsaid.triont.com "$name" "$type" "$rdata"
done < <(cat "$SRC/gcp-dns-20261128/tests.txt" "$SRC/gcp-dns-20261128/controls.txt")

echo; echo "===== Part 3: the same two zone files, signed online (dnssec plugin) ====="
KEY="$(makekey dnsaid.triont.com)"
echo "throwaway key made for this run: algorithm 13, $KEY"
for z in dnsaid.triont.com.zone svcb.dnsaid.triont.com.zone; do
  d="$WORK/p3-$z"; mkdir -p "$d"
  cp "$SRC/dan-20261128-bind/$z" "$d/zone.db"; cp "$WORK/keys/$KEY".* "$d/"
  corefile dnsaid.triont.com "    file /z/zone.db" "    dnssec {" "        key file /z/$KEY" "    }" > "$d/Corefile"
  echo; echo "### $z, signed"
  if start "$d"; then
    if [ "$z" = dnsaid.triont.com.zone ]; then
      qs=("dan-test._agents.dnsaid.triont.com TYPE65417" "_agents.dnsaid.triont.com TYPE65418" "junk._agents.dnsaid.triont.com TYPE65417")
    else
      qs=("svcb-t2._agents.dnsaid.triont.com SVCB")
    fi
    for q in "${qs[@]}"; do
      ask "${q% *}" "${q#* }" +dnssec
      validate "$WORK/keys/dnsaid.triont.com.anchor" dnsaid.triont.com "${q% *}" "${q#* }"
    done
  fi
done

echo; echo "===== Part 4: further SVCB key forms and wildcards (records written for this test) ====="
Z=dawn-test.example
one_record a1-unassigned-key13   "$Z" "a1._agents.$Z." SVCB '1 mcp.dawn-test.example. alpn="mcp" port="443" key13="mcp"'
one_record a2-unassigned-key100  "$Z" "a2._agents.$Z." SVCB '1 mcp.dawn-test.example. alpn="mcp" port="443" key100="mcp"'
one_record a3-name-proto         "$Z" "a3._agents.$Z." SVCB '1 mcp.dawn-test.example. alpn="h2" port="443" proto="mcp"'
one_record a4-port-as-key3       "$Z" "a4._agents.$Z." SVCB '1 mcp.dawn-test.example. alpn="h2" key3="443"'
one_record a5-wildcard-type65417 "$Z" "*._agents.$Z."  TYPE65417 '\# 1 00' "anything._agents.$Z."
one_record a6-wildcard-svcb      "$Z" "*._agents.$Z."  SVCB '1 . alpn="h2" port="443" key65400="mcp"' "anything._agents.$Z."

echo; echo "===== Part 5: answers computed per name (template plugin), no zone file ====="
TKEY="$(makekey "$Z")"
for c in "$HERE"/template-*.Corefile; do
  d="$WORK/p5-$(basename "$c")"; mkdir -p "$d"
  sed "s|KEYFILE|$TKEY|" "$c" > "$d/Corefile"; cp "$WORK/keys/$TKEY".* "$d/"
  echo; echo "### $(basename "$c")"
  if start "$d"; then
    case "$c" in
      *signed*)
        ask "amber-fox-4729._agents.$Z." TYPE65417 +dnssec
        validate "$WORK/keys/$Z.anchor" "$Z" "amber-fox-4729._agents.$Z." TYPE65417
        ask "amber-fox-4729._agents.$Z." SVCB +dnssec
        validate "$WORK/keys/$Z.anchor" "$Z" "amber-fox-4729._agents.$Z." SVCB
        validate "$WORK/keys/$Z.anchor" "$Z" "amber-fox-4729._agents.$Z." TXT ;;
      *)
        ask "amber-fox-4729._agents.$Z." TYPE65417
        ask "other-name-1._agents.$Z." TYPE65417
        ask "amber-fox-4729._agents.$Z." SVCB
        ask "amber-fox-4729._agents.$Z." TXT
        ask "amber-fox-4729._agents.$Z." TYPE65418
        ask "not_a_valid_name._agents.$Z." TYPE65417 ;;
    esac
  fi
done
