#!/usr/bin/env bash
# macOS signing for woowtechbot desktop in GitHub Actions. Nothing here ever prints a secret.
#
#   mac-signing.sh setup              decide: Developer ID (APPLE_CERTIFICATE and APPLE_CERTIFICATE_PASSWORD present) or ad-hoc;
#                                     writes `signed` and `builder_args` to $GITHUB_OUTPUT
#   mac-signing.sh build SRC          build both Mac architectures; with a certificate, electron-builder signs with it
#                                     (CSC_LINK / CSC_KEY_PASSWORD) and the hardened runtime, otherwise ad-hoc
#   mac-signing.sh notarize SRC       notarize every dmg and zip with the App Store Connect API key (APPLE_API_KEY: the .p8
#                                     text, written to a private temporary file only for notarytool), then staple the apps
#                                     and dmgs, re-zip the apps and refresh the blockmaps and latest-mac.yml
#   mac-signing.sh cleanup            remove the temporary key file
#
# Why notarization is not electron-builder's: electron-builder notarizes inside its signing step, but upstream's afterSign
# hook (scripts/after-sign-widgets.mjs) adds the desktop widget and signs the app again afterwards, which would void
# that ticket. So the finished apps are notarized here, after every signature is final, the way upstream releases do it.
set -euo pipefail
umask 077
cmd="${1:-}"
out="${GITHUB_OUTPUT:-/dev/null}"
key_file="${RUNNER_TEMP:-/tmp}/woowtechbot-notary-key.p8"

have_certificate() { [[ -n "${APPLE_CERTIFICATE:-}" && -n "${APPLE_CERTIFICATE_PASSWORD:-}" ]]; }

case "$cmd" in
  setup)
    if have_certificate; then
      echo "signed=true" >> "$out"
      echo "builder_args=" >> "$out"
      echo "Mac build: Developer ID signing with the hardened runtime."
    else
      echo "signed=false" >> "$out"
      echo "builder_args=-c.mac.identity=- -c.mac.hardenedRuntime=false" >> "$out"
      echo "Mac build: no signing certificate (for example a pull request from a fork): ad-hoc signed, not notarized."
    fi
    ;;
  build)
    src="${2:?usage: mac-signing.sh build SRC}"
    here="$(cd "$(dirname "$0")" && pwd -P)"
    if have_certificate; then
      export CSC_LINK="$APPLE_CERTIFICATE" CSC_KEY_PASSWORD="$APPLE_CERTIFICATE_PASSWORD"
      unset ARGS
    else
      unset CSC_LINK CSC_KEY_PASSWORD
      export CSC_IDENTITY_AUTO_DISCOVERY=false ARGS="-c.mac.identity=- -c.mac.hardenedRuntime=false"
    fi
    unset APPLE_CERTIFICATE APPLE_CERTIFICATE_PASSWORD
    # electron-builder skips signing altogether on pull request builds, which leaves an app whose signature does not
    # verify (not even ad-hoc). Sign anyway: GitHub gives no secrets to pull requests from forks, so a fork's build has no
    # certificate here and gets the ad-hoc identity; a certificate is only present for this repository's own branches.
    export CSC_FOR_PULL_REQUEST=true
    bash "$here/build-desktop.sh" "$src" all-mac
    ;;
  notarize)
    src="${2:?usage: mac-signing.sh notarize SRC}"
    for name in APPLE_API_KEY APPLE_API_KEY_ID APPLE_API_ISSUER; do
      [[ -n "${!name:-}" ]] || { echo "::warning::$name is not set: the signed apps are not notarized"; exit 0; }
    done
    trap 'rm -f "$key_file"' EXIT
    printf '%s\n' "$APPLE_API_KEY" > "$key_file"
    cd "$src"
    shopt -s nullglob
    apps=(release/mac-arm64/*.app release/mac/*.app)
    [[ ${#apps[@]} -gt 0 ]] || { echo "::error::no Mac apps in release/"; exit 1; }
    if [[ -n "${APPLE_TEAM_ID:-}" ]]; then
      for app in "${apps[@]}"; do
        team=$(codesign -dv --verbose=4 "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
        [[ "$team" == "$APPLE_TEAM_ID" ]] || { echo "::error::$app is not signed by the expected team"; exit 1; }
      done
    fi
    for app in "${apps[@]}"; do codesign --verify --deep --strict "$app"; done
    notary() { xcrun notarytool "$@" --key "$key_file" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER"; }
    for f in release/*.dmg release/*.zip; do
      rc=0
      result=$(notary submit "$f" --wait 2>&1) || rc=$?
      if [[ $rc -eq 0 ]] && grep -q "status: Accepted" <<<"$result"; then
        echo "notarized: $f"
        continue
      fi
      echo "$result" | grep -E '^ *(id|status):' || true
      id=$(sed -n 's/^ *id: *\([0-9A-Fa-f-]\{1,\}\) *$/\1/p' <<<"$result" | head -1)
      [[ -n "$id" ]] && { notary log "$id" 2>&1 || true; }
      echo "::error::notarization not accepted for $f (exit $rc)"
      exit 1
    done
    staple() {
      for attempt in 1 2 3 4 5 6; do
        xcrun stapler staple "$1" && return 0
        echo "stapling $1 failed (attempt $attempt of 6); trying again in 30 s"
        sleep 30
      done
      echo "::error::could not staple $1"; return 1
    }
    for f in "${apps[@]}" release/*.dmg; do staple "$f"; done
    # Stapling changed the apps: zip them again, then refresh every hash the updater checks.
    zips=()
    for app in "${apps[@]}"; do
      arch=x64; [[ "$app" == release/mac-arm64/* ]] && arch=arm64
      zip=$(ls release/*-"$arch".zip)
      rm -f "$zip"
      ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
      zips+=("$zip")
    done
    node scripts/regenerate-blockmaps.mjs "${zips[@]}" release/*.dmg
    node scripts/regenerate-mac-feed.mjs
    ;;
  cleanup)
    rm -f "$key_file"
    ;;
  *) sed -n '2,13p' "$0" >&2; exit 2 ;;
esac
