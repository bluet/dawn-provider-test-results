# DAWN provider tests: bunny.net DNS and CoreDNS

Commands and raw output: what one more hosted DNS provider and one more DNS server did with the
records that two proposals in the IETF DAWN working group use.

This adds two columns to the table in https://github.com/triont/dawn-provider-tests (Tim Fraser),
using the same rows and three more. It reports what happened and takes no view on which proposal is better.

The bunny.net results were posted to `dawn@ietf.org` on 1 December 2026:
https://mailarchive.ietf.org/arch/msg/dawn/7zXZ1Icgm_i8GcJ710JE1uUatCk

## Results

| Record | bunny.net DNS (API, signed zone) | CoreDNS 1.15.0 (local) |
|---|---|---|
| AIDISCA (`TYPE65417`) | refused | loaded and served |
| AIINDEX (`TYPE65418`) | refused | loaded and served |
| SVCB, registered keys (`alpn`, `port`) | accepted | loaded and served |
| SVCB, registered newer key (`ohttp`) | accepted | loaded and served |
| SVCB, private-use key (`key65400`) | accepted | loaded and served |
| SVCB, unassigned key (`key13`, `key100`) | accepted | loaded and served |
| SVCB, unregistered key by name (`cap`, `proto`) | refused (`proto`) | zone file refused |
| SVCB, registered key written as a number (`key8`, `key3`) | accepted, then not served | zone file refused |

Accepted records were served unchanged by the provider's name servers, except the last row.

With DNSSEC:

- bunny.net signs online. A name under a wildcard SVCB record was answered with a signature, and
  1.1.1.1 returned it with the `ad` flag.
- CoreDNS signed AIDISCA, AIINDEX and the SVCB record with `key65400` online (`dnssec` plugin).
  `delv` reported each as fully validated.
- Through a resolver the online signing has a fault. Unbound 1.25.2 with default settings, after
  one no-data answer at a name, answered "no data" for the `TYPE65417` record and for the SVCB
  record at that name without asking CoreDNS. The no-data answer carries a fixed list of types,
  and neither type is in it. With the zone signed ahead of time (`sign` plugin) both records were
  answered.
- The same happened on the public Internet with a signed test zone served by CoreDNS (rehearsal
  configuration, online signing): Google Public DNS and AdGuard DNS answered "no data" for SVCB,
  MX and CAA records that exist, in part of the queries; Cloudflare and two resolvers in Taiwan
  answered all of them. Quad9 answered all of them in the first run and denied SVCB in 1 of 3
  queries in a second run. With the DS record removed, Google and AdGuard answered all of them
  too. Separately, OpenDNS answered REFUSED to every SVCB query.
- In the second run the two DAWN test records were served the same way: through Google,
  `TYPE65417` was denied in 2 of 3 queries and the SVCB record in 3 of 3. A CoreDNS build with
  more types in the list answered SVCB everywhere, but `TYPE65417` was still denied once through
  Google: a private-use type cannot be in a fixed list.
- The type list is reported upstream as https://github.com/coredns/coredns/issues/8868 (by
  another user, for MX). Update, 14 December 2026: fixed in CoreDNS master by
  https://github.com/coredns/coredns/pull/8869 (MX) and https://github.com/coredns/coredns/pull/8884
  (SVCB, HTTPS, CAA and other types), merged on 11 and 13 December; not in a release yet. Tested in
  `https-svcb-20261214/`.

Answers computed from the query name, on CoreDNS (`template` plugin, no zone file):

- `template IN TYPE65417` is refused at startup. The plugin has no name for the type.
- With the `view` plugin sending queries of type 65417 to a server block of their own, a `TYPE65417`
  record and an SVCB record with `key65400` are each built from the name, signed online, and
  validated by `delv`. The RDATA is text assembled by the template.

## Where each result is

| Path | Test |
|---|---|
| `bunny-20261201/` | bunny.net DNS through its API, on a public DNSSEC-signed zone |
| `coredns-20261203/` | CoreDNS 1.15.0 in Docker: the zone files and test records of `triont/dawn-provider-tests`, unsigned and signed, computed answers, and one resolver in front |
| `https-svcb-20261214/` | HTTPS at an agent hostname and SVCB at `_agents.<agent>`, on zones that answer every name from a wildcard or from code: bunny.net (a static wildcard HTTPS beside a DNS script) and CoreDNS (zone file and `template`, 1.15.0 next to master with the fix), one resolver in front |
| `ard-owner-names-20261221/` | `_index._agents`, `_entries._agents` and `_search._agents` on a zone with a wildcard SVCB record: six authoritative servers, and a signed zone behind a validating resolver |
| `per-agent-records-20261222/` | one DNS record per agent instead of a wildcard: time until a new agent is visible through a resolver, transfer to a second server, and listing the names of a signed zone (NSEC, NSEC3, online signing) |

Each folder has a `README.txt` with the commands used, the results and what was not tested.

## Running the tests yourself

The CoreDNS test needs only Docker and a clone of `triont/dawn-provider-tests`:
`./run.sh <path to the clone> > output.txt 2>&1`. The resolver check needs only Docker:
`./unbound-check.sh > unbound-check-output.txt 2>&1`. The bunny.net test needs a zone of your own
on that provider; put its name and id into the script. The tests in `ard-owner-names-20261221/` and
`per-agent-records-20261222/` need only Docker: `./run.sh` in the folder (`run-signing.sh` also needs `python3`).

## What was changed for publication

- In `bunny-20261201/`, the zone id is replaced by `<zone-id>` and the zone name by `<zone>`, in
  the script and in its output. Nothing else is changed.
- `coredns-20261203/` is as it was run, except: the zone names of the public tests are replaced in
  the two public output files; and `unbound-check.sh` now lets Docker choose the test network's
  subnet (the fixed one could collide with an existing network). It was run again after that
  change on 10 December 2026 and printed the same results.

## Not tested

Other providers, the records in the Results table on other servers (Knot DNS, NSD, PowerDNS), HTTPS records with keys
other than `alpn`, the `TYPE65418` record behind public resolvers (the second public run covered `TYPE65417`), and a
DAN or DNS-AID client run against these servers.

## About

Run by Matthew Lien. Corrections are welcome as issues here or on the list.
