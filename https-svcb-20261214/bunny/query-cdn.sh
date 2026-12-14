#!/bin/sh
# Direct queries to the two name servers (bunny.net) for names under pz.<zone>. Run inside a bind9 9.20 container.
Z=pz.<zone>
for ns in 91.200.176.1 109.104.147.1; do
  for q in "bartender.$Z A" "bartender.$Z AAAA" "bartender.$Z HTTPS" "bartender.$Z SVCB" "bartender.$Z TXT" "_agents.bartender.$Z HTTPS" "a.b.$Z HTTPS"; do
    echo "== @$ns $q"
    dig @$ns +dnssec +norec +noall +comments +answer +authority $q | grep -E 'status:|IN\s+(A|AAAA|HTTPS|SVCB|NSEC|CNAME)\s' | sed 's/.*status: \([A-Z]*\).*/status \1/' | cut -c1-170
  done
done
