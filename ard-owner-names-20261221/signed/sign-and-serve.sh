set -e
mkdir -p /tmp/s && cp /in/* /tmp/s/ && cd /tmp/s
dnssec-keygen -q -a ECDSAP256SHA256 -f KSK noindex.example >/dev/null
dnssec-keygen -q -a ECDSAP256SHA256 noindex.example >/dev/null
for k in Knoindex.example.*.key; do echo "\$INCLUDE $k" >> noindex.example.zone; done
dnssec-signzone -q -S -o noindex.example -N INCREMENT noindex.example.zone >/dev/null
grep -h DNSKEY Knoindex.example.*.key | grep ' 257 ' | awk '{print $1, "DNSKEY", $4, $5, $6, $7$8$9$10}' > /out/anchor.txt
named -c /tmp/s/named.conf -g
