#!/bin/sh
# Direct queries to the test zone's two name servers (bunny.net). Run inside a bind9 9.20 container.
# Prints only the status, answer and authority sections.
Z=<zone>
for ns in 91.200.176.1 109.104.147.1; do
  for q in "bartender.$Z HTTPS" "bartender.$Z A" "bartender.$Z SVCB" "_agents.bartender.$Z HTTPS" "_agents.bartender.$Z SVCB" "bartender.$Z TXT" "bartender.$Z AAAA" "$Z HTTPS" "UPPER-x.$Z HTTPS"; do
    echo "== @$ns $q"
    dig @$ns +dnssec +norec +noall +comments +answer +authority $q | grep -v -E '^;; (Got|OPT|QUESTION|flags.*$)|^; EDNS|^$' | grep -v '^;; ->>' ; dig @$ns +norec +noall +comments $q | sed -n 's/.*status: \([A-Z]*\).*/status \1/p'
  done
done
