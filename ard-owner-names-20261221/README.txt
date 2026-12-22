Tests, 21 Dec 2026, 19:10 to 19:20 UTC: the DNS owner names that Agentic Resource Discovery (ARD) and DNS-AID
use for an index or catalog pointer, on a zone that answers every agent name from one wildcard SVCB record.

The names: _index._agents (draft-jimenez-dawn-ard-initial-contact-00, Section 4.2.1, and
draft-mozleywilliams-dawn-dnsaid-00), _entries._agents and _search._agents (ARD 1.0, Section 5.1).
The zone: "* SVCB 1 . alpn=h2 port=443" answers for every agent name, the way a hosting provider serves agents
that are looked up from a name alone. Everything runs on a private Docker network. No query leaves the machine.


1. Six authoritative servers, unsigned zones

   Files: run.sh, queries.txt, zones/, results.txt
   Servers: BIND 9.20.31, Knot DNS 3.6.3, NSD 4.11.1, PowerDNS Authoritative 4.9.21 and 5.0.10, CoreDNS 1.15.0
   (file plugin). Images are pinned by digest in run.sh. NSD is installed from Alpine 3.21 packages when its
   container starts.

   Five zones, each with the wildcard SVCB record and a wildcard TXT record (an AID-style record, there to
   show a second record type behaving the same way):
   - noindex:    nothing at or below _agents
   - withindex:  a TXT record at _index._agents
   - sibling:    a TXT record at other._agents
   - atagents:   a TXT record at _agents
   - hostagents: a TXT record at _agents.agent1, below one agent's host name

   queries.txt has 11 queries. results.txt has one row for each server, zone and query (330 rows).

   Results, the same on all six servers:
   - noindex: SVCB queries at _index._agents, _entries._agents and _search._agents return the wildcard record.
   - withindex: an SVCB query at _index._agents returns no data, and its TXT query returns the TXT record.
     _entries._agents and _search._agents return NXDOMAIN.
   - sibling and atagents: all three names return NXDOMAIN.
   - In every zone a name outside _agents (zz-random-name) still returns the wildcard record.
   - Below a host name: in the first four zones, SVCB queries at agent1, agent2, _index._agents.agent1 and
     _index._agents.agent2 all return the wildcard record. In hostagents, _index._agents.agent1 returns
     NXDOMAIN, while agent2 and _index._agents.agent2 still return the wildcard record.
   So one name at or below _agents stops the wildcard from answering under _agents (RFC 4592, Sections 2.2.1
   and 2.2.2).

   One difference between servers, at empty non-terminals (names that have no records but have a name below
   them): _agents in the withindex and sibling zones, and agent1 in the hostagents zone. CoreDNS answers an
   SVCB query there with the wildcard record. The other five return no data, as RFC 4592 describes. So on
   those five, a record placed below an agent's host name also removes the wildcard answer at the host name
   itself, unless the host name gets its own SVCB record.


2. A validating resolver in front of the signed noindex zone

   Files: signed/run-signed.sh, signed/sign-and-serve.sh, signed/named.conf, signed/unbound-*.conf,
   signed/results-signed.txt
   The noindex zone is signed with dnssec-signzone (ECDSAP256SHA256, NSEC) and served by BIND. Unbound 1.26.3
   validates with the zone's KSK as its only trust anchor, once with aggressive NSEC on and once with it off
   and query name minimisation off.

   Result: in both configurations, SVCB queries at _index._agents, _entries._agents, _search._agents,
   zz-random-name and _index._agents.agent1 return the wildcard record with status NOERROR and the ad flag
   set (10 answers of 10).


Running it yourself

   Needs Docker only. ./run.sh > results.txt, then ./signed/run-signed.sh. Each takes about a minute.

Not tested

   Online signing, NSEC3 zones, resolvers other than Unbound, the _ard._tcp DNS-SD names beyond one PTR query,
   and what ARD clients do with these answers.
