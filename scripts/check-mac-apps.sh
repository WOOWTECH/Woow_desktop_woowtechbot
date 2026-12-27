#!/usr/bin/env bash
# Check the two Mac apps and their installers, then write the checksum list of exactly those files (the release workflow
# adds the stable-named dmg copies when it drafts a release).
# Usage: scripts/check-mac-apps.sh SRC true|false   (true: Developer ID signed, so also check the notarization staple)
# Each dmg is also mounted and the app inside it checked: same signature as the built app and, when signed, its own
# stapled ticket, spctl (source=Notarized Developer ID) and syspolicy_check distribution (where the runner has it), as a
# person gets it after dragging it out. The dmgs themselves are also assessed by spctl as notarized Developer ID.
set -euo pipefail
src="$(cd "${1:?usage: check-mac-apps.sh SRC signed}" && pwd -P)"
signed="${2:-false}"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
version="${DESKTOP_VERSION:-$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["desktop_version"])' "$root/desktop.lock.json")}"
fail() { echo "::error::$*" >&2; exit 1; }
mnt=""
unmount() { [[ -n "$mnt" ]] && { hdiutil detach "$mnt" -quiet || hdiutil detach "$mnt" -force -quiet || true; }; mnt=""; }
trap unmount EXIT
# Gatekeeper must accept the file and name its source as a notarized Developer ID (not just "Developer ID").
notarized_by_spctl() {
  local target="$1" kind="$2" out rc=0
  if [[ "$kind" == open ]]; then
    out=$(spctl --assess --type open --context context:primary-signature -vv "$target" 2>&1) || rc=$?
  else
    out=$(spctl --assess --type execute -vv "$target" 2>&1) || rc=$?
  fi
  echo "$out"
  [[ $rc -eq 0 ]] || fail "Gatekeeper rejects $target (exit $rc)"
  grep -qx 'source=Notarized Developer ID' <<<"$out" || fail "Gatekeeper does not see $target as notarized Developer ID"
}
cdhash() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p' | head -1; }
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
  plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$plist" | grep -qx woowtechbot || fail "$app link scheme is not woowtechbot"
  if plutil -convert xml1 -o - "$plist" | grep -q '<string>openmausbot</string>'; then fail "$app still claims openmausbot:// links"; fi
  update="$app/Contents/Resources/app-update.yml"
  grep -qx 'owner: WOOWTECH' "$update" || fail "$update owner"
  grep -qx 'repo: Woow_desktop_woowtechbot' "$update" || fail "$update repo"
  grep -qx 'updaterCacheDirName: woowtechbot-updater' "$update" || fail "$update updaterCacheDirName"
  for lic in OpenMausBot-LICENSE.txt OpenMausBot-NOTICE.txt woowtechbot-NOTICE.txt; do
    [[ -f "$app/Contents/Resources/licenses/$lic" ]] || fail "missing $lic in $app"
  done
  codesign --verify --deep --strict "$app" || fail "$app signature does not verify"
  if [[ "$signed" == true ]]; then
    codesign -dv --verbose=4 "$app" 2>&1 | grep -q '^TeamIdentifier=[A-Z0-9]\{10\}$' || fail "$app is not Developer ID signed"
    xcrun stapler validate "$app" || fail "$app has no notarization ticket"
    xcrun stapler validate "woowtechbot-$version-$arch.dmg" || fail "the $arch dmg has no notarization ticket"
    notarized_by_spctl "$app" execute
    notarized_by_spctl "woowtechbot-$version-$arch.dmg" open
  else
    echo "note: $app is ad-hoc signed and not notarized; macOS asks before the first launch"
  fi
  # The app as it comes out of the dmg.
  mnt="$(mktemp -d "${RUNNER_TEMP:-/tmp}/dmg-check.XXXXXX")/mnt"
  mkdir -p "$mnt"
  hdiutil attach "woowtechbot-$version-$arch.dmg" -readonly -nobrowse -noverify -noautoopen -mountpoint "$mnt" -quiet \
    || fail "cannot mount the $arch dmg"
  inner="$mnt/woowtechbot.app"
  [[ -d "$inner" ]] || fail "the $arch dmg has no woowtechbot.app"
  [[ -L "$mnt/Applications" ]] || fail "the $arch dmg has no Applications link"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$inner/Contents/Info.plist")" == "$version" ]] || fail "the app in the $arch dmg has the wrong version"
  codesign --verify --deep --strict "$inner" || fail "the app in the $arch dmg does not verify"
  [[ -n "$(cdhash "$app")" && "$(cdhash "$inner")" == "$(cdhash "$app")" ]] || fail "the app in the $arch dmg is not the built $app"
  if [[ "$signed" == true ]]; then
    xcrun stapler validate "$inner" || fail "the app in the $arch dmg has no notarization ticket"
    notarized_by_spctl "$inner" execute
    if command -v syspolicy_check > /dev/null; then
      rc=0; report=$(syspolicy_check distribution "$inner" 2>&1) || rc=$?
      echo "$report"
      [[ $rc -eq 0 ]] && ! grep -q 'Severity: Fatal' <<<"$report" || fail "syspolicy_check distribution rejects the app in the $arch dmg (exit $rc)"
    else
      echo "note: no syspolicy_check on this runner; the app in the $arch dmg was checked with stapler only"
    fi
  fi
  unmount
  echo "ok: $app and the $arch dmg"
done
shasum -a 256 woowtechbot-"$version"-*.dmg woowtechbot-"$version"-*.zip > SHA256SUMS-mac.txt
shasum -a 256 -c --quiet SHA256SUMS-mac.txt || fail "SHA256SUMS-mac.txt does not check"
cat SHA256SUMS-mac.txt
