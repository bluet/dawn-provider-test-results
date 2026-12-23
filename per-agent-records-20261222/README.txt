One DNS record per agent: what a new agent, a second server and a signed zone look like
Run on 21, 22 and 23 Dec 2026 (UTC). Local Docker network without outside access.

run.sh                creates five test zones, runs the checks, removes its containers and network (about 7 minutes)
results.txt           output of the run on 22 Dec
results-20261221.txt  output of the run on 21 Dec (same script, except that the Knot DNS image was taken by tag;
                      it was the same image, see the digest in both files)
run-signing.sh        the same 1,000 agent names signed with NSEC, NSEC3 and online signing (about 10 seconds)
results-signing.txt   output of the run on 23 Dec

Software: Knot DNS 3.6.3 (two servers), Unbound 1.26.3 (aggressive-nsec on). Images are pinned by digest in the scripts.

What run.sh shows (both runs)
- Wildcard zone: a name nobody configured is answered at once.
- One record per agent, unsigned zone: a name asked for once before it was created is visible through the resolver
  after about the SOA minimum (59 s at 60, 299 to 300 s at 300). A name nobody asked for is visible at once.
- Signed zone, NSEC, RFC 8198 caching: a name nobody asked for was hidden for 59 to 60 s because a neighbouring
  name had been asked for.
- 100,000 agents: a new record reached the second server 6 to 7 ms after the commit in 19 of 20 cases, and after
  about 1 s in one.
- Signed zone, NSEC: 1,004 queries listed all 1,001 agent names.

What run-signing.sh shows
- NSEC: 1,002 queries listed all 1,000 names.
- NSEC3 (0 iterations, no salt): 20,000 queries for random names returned the hashes of 995 names. Offline, a list of
  10,000 guesses turned 499 of them into names, out of the 500 names that follow a pattern. The hashes of the random
  names stayed unknown.
- Online signing (minimally covering NSEC): following the chain listed no names in 50 queries.
- With all three, one direct query tells whether an agent has a record. A wildcard zone gives every name the same answer.

Running it yourself: needs Docker; run-signing.sh also needs python3. Each script writes its results file next to it.

Limits: one resolver, one authoritative implementation, one host. Delays between sites are not included.
Online signing was tested with the Knot DNS module only.
