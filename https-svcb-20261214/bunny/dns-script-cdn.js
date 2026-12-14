// Test script (13 Dec 2026): answers A and AAAA for <id>.pz.<zone> with a CDN pull zone, the way a hosting
// provider would point every agent name at its CDN. Everything else: no answer from the script.
const ZONE = "pz.<zone>";
const PULL_ZONE = "<pull-zone>";
const ID = /^[a-z0-9](?:[a-z0-9-]{0,30}[a-z0-9])?$/;

export default function handleQuery(query) {
  const name = query.request.hostname.toLowerCase().replace(/\.$/, "");
  const suffix = "." + ZONE;
  if (!name.endsWith(suffix)) return [];
  const left = name.slice(0, name.length - suffix.length);
  const type = query.request.queryType;
  if ((type === "A" || type === "AAAA") && ID.test(left)) return new PullZoneRecord(PULL_ZONE);
  return [];
}
