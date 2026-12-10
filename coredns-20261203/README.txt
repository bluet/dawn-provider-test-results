Test, 3 Dec 2026 06:56 UTC: the records of triont/dawn-provider-tests on stock CoreDNS

Follow-up to the BIND test in https://github.com/triont/dawn-provider-tests (dan-20261128-bind/),
whose "Not tested" list names DNSSEC signing of these records and servers other than BIND.
Local only: each server runs in a Docker container with no port mapped, and dig and delv run
inside that container's network namespace. Nothing was published.

Software: coredns/coredns:1.15.0 from Docker Hub, unmodified (CoreDNS-1.15.0, linux/arm64).
          dig and delv 9.20.31 and dnssec-keygen from internetsystemsconsortium/bind9:9.20.
Records:  taken from a clone of triont/dawn-provider-tests at abcb7c1. Parts 1 and 3 load its two
          zone files byte for byte (sha256 in output.txt). Part 2 puts each line of its
          gcp-dns-20261128/tests.txt and controls.txt into a zone of its own.

Files
  run.sh                   parts 1 to 5; ./run.sh <path to the clone> > output.txt 2>&1
  template-*.Corefile      the four server configurations of part 5
  output.txt               everything that run printed
  unbound-check.sh         part 6; ./unbound-check.sh > unbound-check-output.txt 2>&1
  unbound.Dockerfile       the resolver image part 6 builds (alpine:3 with its unbound package)
  unbound-check-output.txt everything part 6 printed (run at 10:14 UTC the same day)
  public-resolvers.sh      part 7; needs a public signed test zone, see its first lines
  public-resolvers-output.txt  what part 7 printed (10:46 UTC the same day); the zone name is replaced by <zone>
  public-resolvers-run2.sh, public-resolvers-run2-dawn.sh   part 8; same needs as part 7
  public-resolvers-run2-output.txt  what part 8 printed (12:13 UTC); zone names are replaced

Results
  Part 1, the two zone files, file plugin
      Both load. AIDISCA, AIINDEX, the one-byte junk TYPE65417 record and the SVCB record with
      key65400 are each answered NOERROR, aa, with the bytes as loaded.
  Part 2, one zone per record
      d1 AIDISCA, d2 AIINDEX, d3 dummy          loaded and served
      t1 alpn, port                             loaded and served
      t2 key65400                               loaded and served
      t3 cap="..." (unregistered name)          zone file refused: dns: bad SVCB key
      t4 alpn, ohttp                            loaded and served
      c1 no-default-alpn, c3 ipv4hint, c4 ohttp alone
                                                loaded and served
      c2 key8 (ohttp as a number)               zone file refused: dns: bad SVCB key: "key8"
      A zone file with a refused record stops the whole server from starting, so each record was
      given a server of its own.
  Part 3, the two zone files signed online (dnssec plugin, a throwaway algorithm 13 key)
      All four records come back with an RRSIG, and delv reports "fully validated" for each.
  Part 4, records written for this test
      key13 and key100 (unassigned)             loaded and served
      proto="mcp" (unregistered name)           zone file refused
      key3="443" (port as a number)             zone file refused
      *._agents TYPE65417 and *._agents SVCB    loaded; a name under the wildcard is answered
  Part 5, answers computed from the query name (template plugin, no zone file)
      template-1  "template IN TYPE65417": the server does not start. The plugin looks the type
                  up by name and has no name for it (the message says "invalid RR class").
      template-2  "template IN ANY" with an answer in generic form: a TYPE65417 record is built
                  from the name, but it is returned for every query type at that name.
      template-3  the view plugin sends queries of type 65417 to a server block of their own:
                  TYPE65417 and SVCB (with key65400) are each built from the name, and other
                  types get NOERROR with no data.
      template-4  template-3 signed online: both answers and the no-data answer validate in delv.
      In all of these the RDATA is text assembled by the template (length and hex by printf).
  Part 6, a validating resolver in front (Unbound 1.25.2, default settings, the test key as trust
  anchor, on a Docker network with no route out). Records written for this test: one TYPE65417
  record and one SVCB record with key65400, each at its own name. At each name HTTPS is asked
  first (there is none), then the type that exists.
      signed online (dnssec plugin)    TYPE65417: no data. SVCB: no data. Both wrong: neither
                                       query reached CoreDNS (its log has 0 of them).
      signed ahead (sign plugin, zone  TYPE65417 and SVCB both answered.
      served by the file plugin)
      Why: the dnssec plugin's no-data answer carries an NSEC record with a fixed list of types
      (A HINFO TXT AAAA LOC SRV CERT SSHFP RRSIG NSEC TLSA HIP OPENPGPKEY SPF, less the type
      asked). SVCB and TYPE65417 are not in it, and Unbound answers later queries for them from
      that record (RFC 8198). The sign plugin writes NSEC records that list the types the name
      really has. Asked straight at CoreDNS, the records are served in both cases (parts 1 to 3).
      The sign plugin writes its signed file at start-up, after the file plugin has looked for it,
      so the script starts that server a second time.

Notes
  A first run used the dig 9.10.6 that ships with macOS. It has no name for SVCB and reads the word
  as a second name to look up, so its SVCB results were wrong. The script was changed to use
  dig 9.20.31 from the BIND image, and that run is the one saved.
  dig 9.20.31 prints ohttp as key8 (t4, c4). Same key.
  After that change the whole script was run twice. The two outputs differ only in message ids, signatures, key
  tags and times, and in one case: the first template-3 and template-4 lacked `fallthrough`, so a
  name the pattern does not match got SERVFAIL. With it added the answer is NXDOMAIN. The second
  run is the one saved.

  Part 7, public resolvers. A signed test zone (DS record at its parent) on one public host: stock
  CoreDNS 1.15.0, online signing, every name below the zone answers SVCB and MX, the apex has a
  CAA record. Per resolver, three rounds at fresh names: HTTPS three times (no data, correct),
  then SVCB three times and MX once; then at the apex HTTPS three times and CAA three times.
      Google 8.8.8.8            SVCB 3 of 9 "no data", MX 2 of 3, CAA 1 of 3   (wrong)
      AdGuard 94.140.14.14      SVCB 7 of 9 "no data", MX 3 of 3, CAA 3 of 3   (wrong)
      Cloudflare 1.1.1.1, Quad9 9.9.9.9, HiNet 168.95.1.1, Quad101 101.101.101.101   all answered
      OpenDNS 208.67.222.222    REFUSED for every SVCB query (its own behaviour); MX and CAA answered
      The wrong answers carry the ad flag and CoreDNS's NSEC record; the server's log shows those
      queries never arrived. After the DS record was removed and its TTL had passed, Google and
      AdGuard answered every query (SVCB 10 of 10, MX 3 of 3, CAA 3 of 3 each).
      Queries came from one host in Taiwan, about 30 per resolver. TYPE65417 was not part of this
      run; part 8 has it.

  Part 8, public resolvers, second run the same day (public-resolvers-run2-output.txt). Two
  public hosts side by side: stock CoreDNS 1.15.0, and a build whose NSEC type lists also have
  PTR, MX, NAPTR, SMIMEA, SVCB, HTTPS, URI and CAA. Same sequence as part 7, with HTTPS or AAAA
  as the first question; then the two DAWN test records from a zone file, signed online: HTTPS
  three times, then the record three times.
      stock, answered "no data" for records that exist:
        Google      SVCB 10 of 18, MX 2 of 6, CAA 5 of 6;  TYPE65417 2 of 3, DAWN SVCB 3 of 3
        AdGuard     SVCB 16 of 18, MX 6 of 6, CAA 4 of 6;  TYPE65417 0 of 3, DAWN SVCB 2 of 3
        Quad9       SVCB 1 of 3, MX 0 of 1, CAA 0 of 3;    TYPE65417 0 of 3, DAWN SVCB 1 of 3
        Cloudflare  none
      build with the wider lists: none, except TYPE65417 through Google, 1 of 3 (a private-use
      type cannot be in a fixed list).
      So Quad9 is affected too, less often than in part 7's result suggests. The counts are small:
      read them as "it happens", not as rates. Upstream report of the type list (by another user,
      for MX): https://github.com/coredns/coredns/issues/8868

Not tested: zone transfer; other servers (Knot, NSD, PowerDNS); HTTPS records; the DAN client
(dan-discover.py) or a DNS-AID client against these servers; TYPE65418 behind public resolvers
(part 8 covers TYPE65417); load.
