#!/usr/bin/env bash
# Check the Linux packages electron-builder made, then write the checksum list of exactly those two files (the release
# workflow adds the stable-named copies for /releases/latest/download/ links when it drafts a release).
# Usage: scripts/check-linux-packages.sh RELEASE_DIR x64|arm64
set -euo pipefail
umask 022
rel="$(cd "${1:?usage: check-linux-packages.sh RELEASE_DIR x64|arm64}" && pwd -P)"
arch="${2:?}"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
version="${DESKTOP_VERSION:-$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["desktop_version"])' "$root/desktop.lock.json")}"
core="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["upstream_version"])' "$root/core.lock.json")"
case "$arch" in
  x64) deb_arch=amd64; img_arch=x86_64 ;;
  arm64) deb_arch=arm64; img_arch=arm64 ;;
  *) echo "unknown arch $arch" >&2; exit 2 ;;
esac
fail() { echo "::error::$*" >&2; exit 1; }
deb="$rel/woowtechbot-$version-$deb_arch.deb"
img="$rel/woowtechbot-$version-$img_arch.AppImage"
[[ -f "$deb" ]] || fail "missing $(basename "$deb")"
[[ -f "$img" ]] || fail "missing $(basename "$img")"

# Debian package metadata
field() { dpkg-deb -f "$deb" "$1"; }
[[ "$(field Package)" == woowtechbot ]] || fail "deb Package is $(field Package)"
[[ "$(field Version)" == "$version" ]] || fail "deb Version is $(field Version), expected $version"
[[ "$(field Architecture)" == "$deb_arch" ]] || fail "deb Architecture is $(field Architecture)"
field Maintainer | grep -q WOOWTECH || fail "deb Maintainer is not WOOWTECH"
if field Description | grep -qi 'milind'; then fail "deb Description names upstream's author"; fi
field Homepage | grep -q 'WOOWTECH/Woow_desktop_woowtechbot' || fail "deb Homepage is $(field Homepage)"
field Conflicts | grep -qw openmausbot || fail "deb does not declare the upstream package as a conflict"

# Files: the app under /opt/woowtechbot, the desktop entry and icons, nothing else under an upstream name. The desktop
# entry keeps upstream's file name on purpose: it is the window's desktop id (package.json desktopName), which the
# computer-use driver also knows the window by. Its visible name is woowtechbot.
entry_file=com.openmausbot.app.desktop
list=$(dpkg-deb -c "$deb" | awk '{print $6}')
grep -qx './opt/woowtechbot/woowtechbot' <<<"$list" || fail "deb lacks /opt/woowtechbot/woowtechbot"
grep -qx "./usr/share/applications/$entry_file" <<<"$list" || fail "deb lacks the desktop entry"
grep -q '^./usr/share/icons/hicolor/' <<<"$list" || fail "deb lacks icons"
if grep -q -i 'openmausbot' <<<"$(grep -v "/resources/\|licenses/\|/applications/$entry_file\$" <<<"$list")"; then fail "deb has upstream-named paths outside resources/"; fi

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
dpkg-deb -x "$deb" "$tmp/deb"
desktop="$tmp/deb/usr/share/applications/$entry_file"
grep -qx 'Name=woowtechbot' "$desktop" || fail "desktop entry Name is not woowtechbot"
grep -qx 'Icon=woowtechbot' "$desktop" || fail "desktop entry Icon is not woowtechbot"
grep -qx 'StartupWMClass=com.openmausbot.app' "$desktop" || fail "desktop entry StartupWMClass does not match the window"
grep -qx 'Categories=Network;Chat;' "$desktop" || fail "desktop entry Categories"
if command -v desktop-file-validate >/dev/null; then out=$(desktop-file-validate "$desktop" 2>&1) || fail "desktop entry does not validate: $out"; [[ -z "$out" ]] || fail "desktop-file-validate: $out"; fi
grep -qx 'Exec=/opt/woowtechbot/woowtechbot %U' "$desktop" || grep -q '^Exec=/opt/woowtechbot/woowtechbot' "$desktop" || fail "desktop entry Exec"
# The link scheme is this edition's own: the upstream app keeps openmausbot://.
grep -qx 'MimeType=x-scheme-handler/woowtechbot;' "$desktop" || fail "desktop entry MimeType is not x-scheme-handler/woowtechbot: $(grep '^MimeType=' "$desktop" || echo none)"
update="$tmp/deb/opt/woowtechbot/resources/app-update.yml"
[[ -f "$update" ]] || fail "missing app-update.yml"
grep -qx 'owner: WOOWTECH' "$update" || fail "app-update.yml owner is not WOOWTECH"
grep -qx 'repo: Woow_desktop_woowtechbot' "$update" || fail "app-update.yml repo is not Woow_desktop_woowtechbot"
grep -qx 'updaterCacheDirName: woowtechbot-updater' "$update" || fail "app-update.yml updaterCacheDirName is not woowtechbot-updater"
if grep -qi 'milind-soni\|OpenMausBot' "$update"; then fail "app-update.yml names upstream"; fi
for lic in OpenMausBot-LICENSE.txt OpenMausBot-NOTICE.txt woowtechbot-NOTICE.txt; do
  [[ -f "$tmp/deb/opt/woowtechbot/resources/licenses/$lic" ]] || fail "missing licenses/$lic"
done
asar="$tmp/deb/opt/woowtechbot/resources/app.asar"
[[ -f "$asar" ]] || fail "missing app.asar"
# The packaged package.json: this edition's version, the core version it records and the homepage, read from app.asar with a small
# reader of the asar layout (a JSON header after two Chromium pickle lengths, then the files).
python3 - "$asar" "$version" "$core" <<'PY' || fail "packaged package.json is wrong"
import json, struct, sys
path, version, core = sys.argv[1:]
with open(path, "rb") as f:
    head = f.read(16)
    size = struct.unpack("<I", head[12:16])[0]
    header = json.loads(f.read(size).decode())
    base = 8 + struct.unpack("<I", head[4:8])[0]
    entry = header["files"]["package.json"]
    f.seek(base + int(entry["offset"]))
    pkg = json.loads(f.read(entry["size"]))
assert pkg.get("name") == "woowtechbot", pkg.get("name")
assert pkg.get("version") == version, pkg.get("version")
assert pkg.get("woowtechbotCoreVersion") == core, pkg.get("woowtechbotCoreVersion")
assert "WOOWTECH/Woow_desktop_woowtechbot" in pkg.get("homepage", ""), pkg.get("homepage")
print(f"packaged package.json: name {pkg['name']}, version {pkg['version']}, core {pkg['woowtechbotCoreVersion']}, homepage {pkg['homepage']}")
PY

# The checksums of the two packages, and nothing else: `sha256sum -c SHA256SUMS-linux-<arch>.txt` checks every line.
chmod 0755 "$img"
( cd "$rel" && sha256sum "$(basename "$img")" "$(basename "$deb")" > "SHA256SUMS-linux-$arch.txt" && sha256sum -c --quiet "SHA256SUMS-linux-$arch.txt" )
cat "$rel/SHA256SUMS-linux-$arch.txt"
echo "Linux $arch packages: ok"
