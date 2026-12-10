#!/usr/bin/env bash
# Which records for the DAWN candidate formats can be created on Bunny DNS, with the exact requests and
# responses (the same rows as Tim Fraser's table on the DAWN list, 2026-11-28). Run from the repo root.
# Creates records named pt-* on <zone> (zone <zone-id>), reads each back once from a Bunny
# name server, then deletes every record it created. The API key is read from secrets/ and never printed.
set -u
export PATH="$HOME/.bunny/bin:$PATH"
BUNNYNET_API_KEY="$(sed -n 's/^BUNNYNET_API_KEY=//p' secrets/bunny.env)"; export BUNNYNET_API_KEY
ZONE_ID=<zone-id> ZONE=<zone> NS=kiki.bunny.net
created=()

put() { # label, JSON body
  echo; echo "### $1"; echo "PUT /dnszone/$ZONE_ID/records"; echo "$2"
  local out; out="$(bunny api PUT "/dnszone/$ZONE_ID/records" -o json -b "$2" 2>&1)"
  echo "-> $out" | cut -c1-600
  local id; id="$(printf '%s' "$out" | python3 -c 'import sys,json
try: print(json.load(sys.stdin).get("Id",""))
except Exception: print("")')"
  [ -n "$id" ] && created+=("$id")
}
ask() { echo "dig @$NS $1 $2 +norec +short"; dig "@$NS" "$1" "$2" +norec +short | sed 's/^/   /'; }

date -u '+run at %Y-%m-%dT%H:%M:%SZ'
# Bunny's record type is an integer enumeration (0..15). The DAN types are TYPE65417/TYPE65418 at dan-gen.py.
put "AIDISCA as Type 65417" '{"Type":65417,"Name":"pt-aidisca","Value":"\\# 1 00","Ttl":300}'
put "AIINDEX as Type 65418" '{"Type":65418,"Name":"pt-aiindex","Value":"\\# 1 00","Ttl":300}'
put "next unused enumeration value, Type 16" '{"Type":16,"Name":"pt-type16","Value":"\\# 1 00","Ttl":300}'
put "SVCB, registered keys (alpn, port)" '{"Type":13,"Name":"pt-svcb","Value":". alpn=h2 port=443","Priority":1,"Ttl":300}'
put "SVCB, registered newer key (ohttp)" '{"Type":13,"Name":"pt-ohttp","Value":". alpn=h2 ohttp","Priority":1,"Ttl":300}'
put "SVCB, ohttp as key8" '{"Type":13,"Name":"pt-key8","Value":". alpn=h2 key8","Priority":1,"Ttl":300}'
put "SVCB, private-use key (key65400)" '{"Type":13,"Name":"pt-priv","Value":". alpn=h2 port=443 key65400=mcp","Priority":1,"Ttl":300}'
put "SVCB, unregistered key by name (proto)" '{"Type":13,"Name":"pt-proto","Value":". alpn=h2 port=443 proto=mcp","Priority":1,"Ttl":300}'
put "wildcard SVCB with TargetName ." '{"Type":13,"Name":"*.pt-wild","Value":". alpn=h2 port=443","Priority":1,"Ttl":300}'

echo; echo "### what the name server answers (one query each)"; sleep 20
for n in pt-svcb pt-ohttp pt-key8 pt-priv pt-proto; do ask "$n.$ZONE" TYPE64; done
ask "anything.pt-wild.$ZONE" TYPE64
echo "dig @1.1.1.1 anything.pt-wild.$ZONE TYPE64 +dnssec (flags line)"
dig @1.1.1.1 "anything.pt-wild.$ZONE" TYPE64 +dnssec | grep -E 'flags:|TYPE64|SVCB|RRSIG' | sed 's/^/   /' | cut -c1-200

echo; echo "### cleanup"
for id in "${created[@]}"; do
  bunny api DELETE "/dnszone/$ZONE_ID/records/$id" < /dev/null > /dev/null 2>&1 && echo "deleted record $id"
done
bunny api GET "/dnszone/$ZONE_ID" -o json 2>/dev/null | python3 -c 'import sys,json
left=[r["Name"] for r in json.load(sys.stdin)["Records"] if r["Name"].startswith("pt-") or ".pt-" in r["Name"]]
print("pt-* records left in the zone:", left or "none")'
