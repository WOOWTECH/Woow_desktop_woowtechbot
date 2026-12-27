"""List the host names looked up in `tcpdump -n -r` text output and fail when one belongs to upstream's hosted services.

Same list of upstream hosts as scripts/check-launch-network.sh (the Linux build's launch check).
Usage: python3 -I dns_names.py TCPDUMP_TEXT
"""
import collections
import re
import sys

UPSTREAM = re.compile(r"(^|\.)(openmausbot\.com|mausbot\.com|mausbot\.si|mausbot\.page|posthog\.com|raw\.githubusercontent\.com)$")
names = collections.Counter()
lines = [l for l in open(sys.argv[1], errors="replace").read().splitlines() if " > " in l]
for line in lines:
    # a query: "... > 10.0.0.2.53: 12345+ A? example.com. (29)"
    for m in re.finditer(r"\b(?:A|AAAA|HTTPS|SVCB|CNAME|ANY)\? ([A-Za-z0-9_.-]+?)\.? \(", line):
        names[m.group(1).lower()] += 1
print(f"packets: {len(lines)}")
print("host names looked up:", ", ".join(f"{n} x{c}" for n, c in sorted(names.items())) or "none")
if not lines:
    sys.exit("nothing was captured: the check cannot tell")
bad = sorted(n for n in names if UPSTREAM.search(n))
if bad:
    sys.exit(f"a fresh start looked up upstream's hosted services: {', '.join(bad)}")
print("ok: a fresh start looks up none of upstream's hosted services")
