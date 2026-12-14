Tests, 13 Dec 2026 19:20 to 20:25 UTC (bunny.net) and 14 Dec 2026 11:22 UTC (CoreDNS): the two forms in the
DAWN thread "DNS-AID and SVCB Concerns", on zones that answer every agent name from one wildcard or from code.

Jim Mozley (dawn@ietf.org, 11 Dec 2026) gives two RFC 9460 conformant ways to publish agents: HTTPS records at
the agent's hostname, or SVCB at a prefixed name such as _agents.<agent>. Tim Fraser's tests of 13 Dec cover
Route 53 and Google Cloud DNS with one static record per name:
https://github.com/triont/dawn-provider-tests/tree/main/https-svcb-20261213
This folder covers the other way a provider can serve many agents: one answer for every name under a zone,
from a wildcard record or from code, with the zone signed online.


1. bunny.net DNS: a public DNSSEC-signed zone, signed online by the provider (algorithm 13)

Zone before the test: a DNS script record "*" (it answers A for every agent name: 192.0.2.10 in part a, a
bunny.net CDN pull zone in part b), a static wildcard "* SVCB 1 . alpn=h2 port=443", a static wildcard null MX,
and static records at a few fixed names, among them the apex.
Added for the test, and deleted afterwards: one static wildcard "* HTTPS 1 . alpn=h2", TTL 300.
Queries: dig 9.20 with +dnssec +norec straight to both name servers, kiki.bunny.net (91.200.176.1) and
coco.bunny.net (109.104.147.1); delv 9.20 through 1.1.1.1, 8.8.8.8 and 9.9.9.9.

a. Script answering a fixed address
   Files: query-wildcard.sh, wildcard-beside-script.txt, wildcard-delv.txt
   - Every agent name gets the HTTPS record as written, _agents.<agent> included, each with a signature made
     for that name (the RRSIG label count is the name's own, so no wildcard proof is needed).
   - The script's A answer and the wildcard SVCB at the same names do not change.
   - The apex, which has static records of its own, gets no HTTPS record: a name that exists blocks the
     wildcard.
   - A no-data answer carries an NSEC whose type list is a fixed set, A MX TXT AAAA RRSIG NSEC SVCB HTTPS,
     minus the type asked. It never denies HTTPS or SVCB.
   - delv: fully validated through all three resolvers, for the HTTPS record and for a no-data answer.

b. Script answering with a CDN pull zone
   Files: dns-script-cdn.js, query-cdn.sh, cdn-script-only.txt, cdn-script-plus-https.txt, cdn-delv.txt
   The way a hosting provider would point every agent name at its CDN: for names under pz.<zone> the script
   returns a PullZoneRecord, with the same wildcard SVCB and null MX as in part a.
   - Script only (cdn-script-only.txt): A comes from the CDN, and there is no HTTPS record. bunny.net does
     not add one for a script's answer.
   - With "*.pz HTTPS 1 . alpn=h2" added (cdn-script-plus-https.txt): that record is served as written, and A
     still comes from the CDN.
   - delv: HTTPS and A fully validated through all three resolvers (cdn-delv.txt). Through 9.9.9.9 the A
     record is a different CDN address from the other two.

A bunny.net DNS script can answer with address, CNAME, TXT and pull-zone records, not SVCB or HTTPS
(https://bunny.net/docs/dns/scriptable/query-response-object-types). A static wildcard has one value for every
name. So on this provider, HTTPS at the agent hostname is one wildcard record, whose TargetName "." means
each agent's own name. SVCB at _agents.<agent> whose TargetName is the agent's hostname needs one static record
per agent. A wildcard SVCB does answer at _agents.<agent>, as part a shows, but there its "." means
_agents.<agent> itself, not the agent's hostname.


2. CoreDNS signing online
   Files: https-svcb-check.sh (needs only Docker; the test network has no route out), unbound.Dockerfile,
          output-coredns-1.15.0.txt, output-master-b1a3bf0f.txt
   Usage: ./https-svcb-check.sh [path to a linux coredns binary] > output.txt 2>&1

Two zones on one server, both signed online by the dnssec plugin:
   file.example   a zone file: agent1 has A and HTTPS 1 . alpn="h2"; _agents.agent1 has
                  SVCB 1 agent1.file.example. alpn="h2" port="443"
   calc.example   the template plugin: every <agent>.calc.example gets HTTPS 1 . alpn="h2", and every
                  _agents.<agent>.calc.example gets SVCB 1 <agent>.calc.example. alpn="h2" port="443", with the
                  TargetName taken from the query name
Resolver: Unbound 1.25.2 with default settings, a trust anchor for each zone. At each name it is asked first
for a type that has no data (TXT), then for the record that exists.

CoreDNS 1.15.0, the release image (output-coredns-1.15.0.txt):
   - Straight from CoreDNS, both forms are served and signed in both zones.
   - The NSEC in a no-data answer lists neither SVCB nor HTTPS.
   - Through Unbound, after the TXT no-data answer, the HTTPS and SVCB queries are answered "no data" from
     its cache, with the ad flag set, in both zones. None of the 4 queries reached CoreDNS.
CoreDNS master at b1a3bf0f, 13 Dec 2026 (output-master-b1a3bf0f.txt), which includes coredns/coredns#8869
and #8884; these add MX, SVCB, HTTPS, CAA and other types to that list:
   - The same queries are answered with the records; all 4 reached CoreDNS.
   - Built from source in a golang:1.27 container. Its -version still prints 1.15.0, so check the NSEC type
     list, not the version string. Not in a release yet (14 Dec 2026).

So when a server signs no-data answers online, both forms depend on its NSEC listing HTTPS and SVCB: a server
with a short fixed list makes resolvers that reuse NSEC (RFC 8198) deny the record, whichever form is used.


What was changed for publication
   The zone name is replaced by <zone>, its parent by <parent>, and the pull zone's name by <pull-zone>, in
   the scripts and in their output. The signatures therefore do not verify against the printed names.
   Nothing else is changed. The CoreDNS folder is as it was run.

Not tested here: other providers; HTTPS records with other keys (ipv4hint, ech, port); clients such as
dns-aid-core or browsers reading these records; SVCB answers computed by a bunny.net script (not offered).
