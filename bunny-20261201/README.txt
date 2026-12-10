Test, 1 Dec 2026 07:13 UTC: which of the DAWN candidate records can be created on bunny.net DNS?

The rows of the table in https://mailarchive.ietf.org/arch/msg/dawn/tx-DMR5J9BNCIvGZ1LcZ1NT95T4
(Tim Fraser, 28 Nov 2026), asked of one more hosted provider. The summary was posted in
https://mailarchive.ietf.org/arch/msg/dawn/7zXZ1Icgm_i8GcJ710JE1uUatCk

Zone:    a public zone on bunny.net DNS, DNSSEC on (signed online by the provider, algorithm 13),
         name servers kiki.bunny.net and coco.bunny.net
Tool:    the provider's CLI, `bunny api PUT /dnszone/<zone-id>/records`, one call per record,
         so a refusal could not block the others
Queries: dig 9.10.6, +norec, straight to the provider's name servers. That dig has no name for
         SVCB, so the type is asked as TYPE64 and the answers print in generic form.

Files
  bunny-provider-test.sh   the script for the first block of output.txt
  output.txt               everything printed: the script's run, then two follow-up runs typed by
                           hand ("retest" and "numeric-key test"), whose commands are not saved;
                           each line names the record it is about

Results
  Type 65417, 65418 and 16, value "\# 1 00"
      REFUSED: 400 "Unknown record type". The record type is a number from a fixed list (0 to 15).
      The real dan-gen.py records were not sent, because the type is refused before the value is read.
  SVCB 1 . alpn=h2 port=443                  ACCEPTED, served
  SVCB 1 . alpn=h2 ohttp                     ACCEPTED, served
  SVCB 1 . alpn=h2 port=443 key65400=mcp     ACCEPTED, served unchanged
  SVCB ... key65280=mcp, key13=mcp, key100=mcp
                                             ACCEPTED, served unchanged by both name servers
  SVCB 1 . alpn=h2 port=443 proto=mcp        REFUSED: 400 "Invalid key name: proto"
  SVCB 1 . alpn=h2 key8   (ohttp as a number)
  SVCB ... key3=443       (port as a number)
      ACCEPTED by the API, but both name servers then answer NOERROR with no answer data for that
      name, 30 and 60 seconds later. The control record created in the same run was served.
  *.pt-wild SVCB 1 . alpn=h2 port=443
      ACCEPTED. A name under it is answered with a signature made online, and 1.1.1.1 returns it
      with the ad flag.

Cleanup: every record created was deleted; the last line of each block lists what was left (none).

Not tested: HTTPS records; other registered keys (ipv4hint, ipv6hint, ech, dohpath); the cap name
that Tim's t3 record uses (proto was used instead); the provider's web console.
