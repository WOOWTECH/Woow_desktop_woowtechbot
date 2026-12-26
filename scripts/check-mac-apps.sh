#!/usr/bin/env bash
# Check the two Mac apps and their installers, then add the stable-named dmg copies and the checksum list.
# Usage: scripts/check-mac-apps.sh SRC true|false   (true: Developer ID signed, so also check the notarization staple)
set -euo pipefail
src="$(cd "${1:?usage: check-mac-apps.sh SRC signed}" && pwd -P)"
signed="${2:-false}"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
version="${DESKTOP_VERSION:-$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["desktop_version"])' "$root/desktop.lock.json")}"
fail() { echo "::error::$*" >&2; exit 1; }
cd "$src/release"
for pair in "arm64:mac-arm64" "x64:mac"; do
  arch=${pair%%:*}; dir=${pair#*:}
  app="$dir/woowtechbot.app"
  [[ -d "$app" ]] || fail "missing $app"
  [[ -f "woowtechbot-$version-$arch.dmg" ]] || fail "missing woowtechbot-$version-$arch.dmg"
  ls woowtechbot-"$version"-"$arch"*.zip >/dev/null 2>&1 || fail "missing the $arch zip"
  plist="$app/Contents/Info.plist"
  [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == io.woowtech.woowtechbot ]] || fail "$app bundle id"
  [[ "$(plutil -extract CFBundleName raw "$plist")" == woowtechbot ]] || fail "$app bundle name"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]] || fail "$app version"
  update="$app/Contents/Resources/app-update.yml"
  grep -qx 'owner: WOOWTECH' "$update" || fail "$update owner"
  grep -qx 'repo: Woow_desktop_woowtechbot' "$update" || fail "$update repo"
  for lic in OpenMausBot-LICENSE.txt OpenMausBot-NOTICE.txt woowtechbot-NOTICE.txt; do
    [[ -f "$app/Contents/Resources/licenses/$lic" ]] || fail "missing $lic in $app"
  done
  codesign --verify --deep --strict "$app" || fail "$app signature does not verify"
  if [[ "$signed" == true ]]; then
    codesign -dv --verbose=4 "$app" 2>&1 | grep -q '^TeamIdentifier=[A-Z0-9]\{10\}$' || fail "$app is not Developer ID signed"
    xcrun stapler validate "$app" || fail "$app has no notarization ticket"
    xcrun stapler validate "woowtechbot-$version-$arch.dmg" || fail "the $arch dmg has no notarization ticket"
    spctl --assess --type execute "$app" || fail "Gatekeeper rejects $app"
  else
    echo "note: $app is ad-hoc signed and not notarized; macOS asks before the first launch"
  fi
  echo "ok: $app"
done
cp "woowtechbot-$version-arm64.dmg" woowtechbot.dmg
cp "woowtechbot-$version-x64.dmg" woowtechbot-intel.dmg
shasum -a 256 woowtechbot-"$version"-*.dmg woowtechbot-"$version"-*.zip woowtechbot.dmg woowtechbot-intel.dmg > SHA256SUMS-mac.txt
cat SHA256SUMS-mac.txt
