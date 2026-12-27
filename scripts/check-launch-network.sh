#!/usr/bin/env bash
# Launch the built Linux AppImage once, the way a new user would (fresh HOME, no account, no phone connection), and check
# which host names it looks up in its first seconds: none of upstream's hosted services may be among them. The README's
# "會連到的上游網域" section relies on this.
#
# Usage: scripts/check-launch-network.sh RELEASE_DIR [SECONDS]
#   RELEASE_DIR  electron-builder's output folder with woowtechbot-<version>-x86_64.AppImage
#   SECONDS      how long the app runs (default 90)
# Needs xvfb-run, strace and python3. Writes its logs to $RUNNER_TEMP (or /tmp)/launch-network.
set -euo pipefail
umask 077

[[ $# -ge 1 ]] || { sed -n '2,10p' "$0" >&2; exit 2; }
release="$(cd "$1" && pwd -P)"
seconds="${2:-90}"
for tool in xvfb-run strace python3 timeout; do command -v "$tool" >/dev/null || { echo "needs $tool" >&2; exit 2; }; done
shopt -s nullglob
appimage_arch="${APPIMAGE_ARCH:-x86_64}"  # arm64 for the arm64 AppImage on an arm64 machine
images=("$release"/woowtechbot-*-"$appimage_arch".AppImage)
[[ ${#images[@]} == 1 ]] || { echo "expected one $appimage_arch AppImage in $release, found ${#images[@]}" >&2; exit 1; }
image="${images[0]}"

out="${RUNNER_TEMP:-/tmp}/launch-network"
rm -rf "$out"; mkdir -p "$out/home/.config" "$out/run" "$out/tmp"
chmod +x "$image"

# A clean environment: nothing from the runner (tokens, proxies, telemetry switches) reaches the app, only the display
# xvfb-run made. The inner timeout ends the app (TERM, then KILL 20 s later); the outer one is only a safety net.
set +e
OUT="$out" IMAGE="$image" SECONDS_TO_RUN="$seconds" timeout -k 10 $((seconds + 90)) \
  xvfb-run -a -s "-screen 0 1280x800x24 -nolisten tcp" bash -c '
    exec env -i PATH=/usr/local/bin:/usr/bin:/bin DISPLAY="$DISPLAY" XAUTHORITY="$XAUTHORITY" HOME="$OUT/home" \
      XDG_CONFIG_HOME="$OUT/home/.config" XDG_RUNTIME_DIR="$OUT/run" TMPDIR="$OUT/tmp" LANG=C.UTF-8 APPIMAGE_EXTRACT_AND_RUN=1 \
      strace -f -qq -e trace=connect,sendto,sendmsg,sendmmsg -s 600 -o "$OUT/strace.txt" \
      timeout -k 20 -s TERM "$SECONDS_TO_RUN" "$IMAGE" --no-sandbox --disable-gpu --password-store=basic' > "$out/app.log" 2>&1
rc=$?
set -e
# The app runs until the timeout ends it (124, or 137 after the KILL); ending earlier means it did not start properly.
[[ $rc == 124 || $rc == 137 ]] || { echo "the app ended by itself (exit $rc) before ${seconds}s; last lines of its log:" >&2; tail -n 40 "$out/app.log" >&2; exit 1; }

python3 - "$out/strace.txt" <<'PY'
import codecs, collections, re, sys

trace = open(sys.argv[1], errors="replace").read().splitlines()
names = collections.Counter()
local = 0
for line in trace:
    if " connect(" in line and ('inet_addr("127.0.0.1")' in line or 'inet_pton(AF_INET6, "::1"' in line):
        local += 1
    if " sendto(" not in line and " sendmmsg(" not in line and " sendmsg(" not in line:
        continue
    # A DNS query in a UDP payload: header (12 bytes, QR bit clear, one question), then the name's labels.
    for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', line):
        try:
            raw = codecs.escape_decode(literal.encode())[0]
        except Exception:
            continue
        if len(raw) < 17 or raw[4:6] != b"\0\1" or raw[2] & 0x80:
            continue
        i, labels = 12, []
        while i < len(raw) and raw[i] != 0:
            size = raw[i]
            if size > 63 or i + 1 + size > len(raw):
                labels = []
                break
            try:
                labels.append(raw[i + 1:i + 1 + size].decode("ascii"))
            except UnicodeDecodeError:
                labels = []
                break
            i += 1 + size
        if len(labels) >= 2 and all(re.fullmatch(r"[A-Za-z0-9_-]+", label) for label in labels):
            names[".".join(labels).lower()] += 1

UPSTREAM = re.compile(r"(^|\.)(openmausbot\.com|mausbot\.com|mausbot\.si|mausbot\.page|posthog\.com|raw\.githubusercontent\.com)$")
print(f"local connections (the bundled server): {local}")
print("host names looked up:", ", ".join(f"{name} x{count}" for name, count in sorted(names.items())) or "none")
if local == 0:
    sys.exit("the window never connected to the bundled server: the launch did not get far enough to check")
bad = sorted(name for name in names if UPSTREAM.search(name))
if bad:
    sys.exit(f"a fresh launch looked up upstream's hosted services: {', '.join(bad)}")
print("ok: a fresh launch looks up none of upstream's hosted services")
PY
