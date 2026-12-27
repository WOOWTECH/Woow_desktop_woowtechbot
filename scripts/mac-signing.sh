#!/usr/bin/env bash
# macOS signing for woowtechbot desktop in GitHub Actions. Nothing here ever prints a secret.
#
#   mac-signing.sh setup              decide: Developer ID (APPLE_CERTIFICATE and APPLE_CERTIFICATE_PASSWORD present) or ad-hoc;
#                                     writes `signed` and `builder_args` to $GITHUB_OUTPUT
#   mac-signing.sh build SRC          build both Mac architectures; with a certificate, electron-builder signs with it
#                                     (CSC_LINK / CSC_KEY_PASSWORD) and the hardened runtime, otherwise ad-hoc
#   mac-signing.sh notarize SRC       with the App Store Connect API key (APPLE_API_KEY: the .p8 text, written to a private
#                                     temporary file only for notarytool): notarize each app and staple its ticket, zip the
#                                     stapled apps again, put the stapled apps into the dmgs and sign the dmgs again
#                                     (APPLE_CERTIFICATE in a temporary keychain), notarize and staple the dmgs, then refresh
#                                     the blockmaps and latest-mac.yml from the final files
#   mac-signing.sh cleanup            remove the temporary key file and keychain
#
# Why notarization is not electron-builder's: electron-builder notarizes inside its signing step, but upstream's afterSign
# hook (scripts/after-sign-widgets.mjs) adds the desktop widget and signs the app again afterwards, which would void
# that ticket. So the finished apps are notarized here, after every signature is final.
# Why the dmgs are rebuilt: electron-builder makes them right after signing, before the apps have a ticket. Stapling only
# the dmg leaves the app inside it without one, so once the app is copied out, a Mac that never opened that dmg has to
# ask Apple online at the first launch (and syspolicy_check reports "Notary Ticket Missing").
set -euo pipefail
umask 077
cmd="${1:-}"
out="${GITHUB_OUTPUT:-/dev/null}"
key_file="${RUNNER_TEMP:-/tmp}/woowtechbot-notary-key.p8"

have_certificate() { [[ -n "${APPLE_CERTIFICATE:-}" && -n "${APPLE_CERTIFICATE_PASSWORD:-}" ]]; }
keychain="${RUNNER_TEMP:-/tmp}/woowtechbot-dmg-signing.keychain"
p12_file="${RUNNER_TEMP:-/tmp}/woowtechbot-dmg-signing.p12"

cleanup_signing() {
  rm -f "$key_file" "$p12_file"
  if [[ -e "$keychain" || -e "$keychain-db" ]]; then
    security delete-keychain "$keychain" > /dev/null 2>&1 || rm -f "$keychain" "$keychain-db"
  fi
}

# Put APPLE_CERTIFICATE (the base64 text of the .p12) into a temporary keychain and set `identity` to the hash of its
# Developer ID Application identity. Prints nothing of the certificate or its password.
import_certificate() {
  local pass line list=()
  case "$APPLE_CERTIFICATE" in
    https://*|file://*|/*|~/*) echo "::error::APPLE_CERTIFICATE must be the base64 text of the .p12"; return 1 ;;
  esac
  node -e 'process.stdout.write(Buffer.from(process.env.APPLE_CERTIFICATE.trim().replace(/^data:.*;base64,/, ""), "base64"))' > "$p12_file"
  pass=$(openssl rand -hex 24)
  security delete-keychain "$keychain" > /dev/null 2>&1 || true
  security create-keychain -p "$pass" "$keychain"
  security set-keychain-settings -lut 7200 "$keychain"
  security unlock-keychain -p "$pass" "$keychain"
  security import "$p12_file" -k "$keychain" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign > /dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$keychain" > /dev/null
  rm -f "$p12_file"
  # codesign builds the certificate chain only from keychains on the search list (electron-builder's root certificates
  # keychain from the build step is already there)
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line#\"}"; line="${line%\"}"
    [[ -n "$line" && "$line" != "$keychain"* ]] && list+=("$line")
  done < <(security list-keychains -d user)
  security list-keychains -d user -s "$keychain" ${list[@]+"${list[@]}"}
  identity=$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application: / && h == "" {h = $2} END {print h}')
  [[ -n "$identity" ]] || { echo "::error::APPLE_CERTIFICATE has no Developer ID Application identity"; return 1; }
  echo "dmg signing: Developer ID Application identity imported into a temporary keychain"
}

notary() { xcrun notarytool "$@" --key "$key_file" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER"; }

notarize() { # FILE LABEL
  local result rc=0 id
  result=$(notary submit "$1" --wait 2>&1) || rc=$?
  if [[ $rc -eq 0 ]] && grep -q "status: Accepted" <<<"$result"; then
    echo "notarized: $2"
    return 0
  fi
  echo "$result" | grep -E '^ *(id|status):' || true
  id=$(sed -n 's/^ *id: *\([0-9A-Fa-f-]\{1,\}\) *$/\1/p' <<<"$result" | head -1)
  [[ -n "$id" ]] && { notary log "$id" 2>&1 || true; }
  echo "::error::notarization not accepted for $2 (exit $rc)"
  exit 1
}

staple() {
  for attempt in 1 2 3 4 5 6; do
    xcrun stapler staple "$1" && return 0
    echo "stapling $1 failed (attempt $attempt of 6); trying again in 30 s"
    sleep 30
  done
  echo "::error::could not staple $1"; exit 1
}

detach() { hdiutil detach "$1" -quiet || { sleep 5; hdiutil detach "$1" -force -quiet; }; }

# Replace the app inside DMG with APP (already stapled) and keep everything else of the image: volume name, background,
# icon positions, the Applications link and the image format.
rebuild_dmg() { # DMG APP WORKDIR
  local dmg=$1 app=$2 dir=$3 name fmt cur mnt
  name=$(basename "$app")
  mnt="$dir/mnt"
  mkdir -p "$mnt"
  fmt=$(hdiutil imageinfo "$dmg" | sed -n 's/^Format: *//p' | head -1)
  [[ "$fmt" =~ ^[A-Z0-9]{4}$ ]] || fmt=UDZO
  hdiutil convert "$dmg" -format UDRW -o "$dir/rw.dmg" -quiet
  # electron-builder's dmgbuild shrinks the file system to its minimum (hdiutil resize -sectors min), so there is no
  # room for the ticket: grow it by 128 MiB first (-limits and -sectors count 512-byte sectors), shrink it again below.
  cur=$(hdiutil resize -limits "$dir/rw.dmg" | awk 'NF >= 3 {c = $2} END {print c}')
  [[ "$cur" =~ ^[0-9]+$ ]] || { echo "::error::cannot read the size of $dmg"; exit 1; }
  hdiutil resize -quiet -sectors "$((cur + 262144))" "$dir/rw.dmg" || { echo "::error::cannot enlarge $dmg"; exit 1; }
  hdiutil attach "$dir/rw.dmg" -readwrite -nobrowse -noverify -noautoopen -owners off -mountpoint "$mnt" -quiet
  if [[ ! -d "$mnt/$name" ]]; then detach "$mnt"; echo "::error::$dmg has no $name"; exit 1; fi
  rm -rf "${mnt:?}/$name"
  ditto "$app" "$mnt/$name"
  if ! xcrun stapler validate "$mnt/$name" > /dev/null; then detach "$mnt"; echo "::error::the app copied into $dmg has no ticket"; exit 1; fi
  if ! codesign --verify --deep --strict "$mnt/$name"; then detach "$mnt"; echo "::error::the app copied into $dmg does not verify"; exit 1; fi
  rm -rf "$mnt/.fseventsd" "$mnt/.Trashes" 2> /dev/null || true
  sync
  detach "$mnt"
  hdiutil resize -quiet -sectors min "$dir/rw.dmg" || echo "note: $dmg not shrunk back to its minimum size"
  if [[ "$fmt" == UDZO ]]; then
    hdiutil convert "$dir/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$dir/final.dmg" -quiet
  else
    hdiutil convert "$dir/rw.dmg" -format "$fmt" -o "$dir/final.dmg" -quiet
  fi
  mv -f "$dir/final.dmg" "$dmg"
  chmod 644 "$dmg"
  rm -f "$dir/rw.dmg"
  echo "rebuilt: $dmg ($fmt) with the stapled $name"
}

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
    have_certificate || { echo "::error::the dmgs are signed again after they are rebuilt: APPLE_CERTIFICATE and APPLE_CERTIFICATE_PASSWORD are needed here"; exit 1; }
    trap cleanup_signing EXIT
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
    import_certificate
    work=$(mktemp -d "${RUNNER_TEMP:-/tmp}/woowtechbot-notarize.XXXXXX")

    # 1. The apps: notarize each one (submitted as a zip of exactly that app), staple its ticket, zip it again for the
    #    updater. The zip itself carries no ticket; the app inside it does.
    zips=()
    for app in "${apps[@]}"; do
      arch=x64; [[ "$app" == release/mac-arm64/* ]] && arch=arm64
      ditto -c -k --sequesterRsrc --keepParent "$app" "$work/app-$arch.zip"
      notarize "$work/app-$arch.zip" "the $arch app"
      staple "$app"
      xcrun stapler validate "$app"
      zip=(release/*-"$arch".zip)
      [[ ${#zip[@]} -eq 1 ]] || { echo "::error::expected one $arch zip in release/"; exit 1; }
      zip=${zip[0]}
      rm -f "$zip"
      ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
      zips+=("$zip")
    done

    # 2. The dmgs were made before the apps had tickets: put the stapled app into each one (same layout, background and
    #    volume name), sign the dmg again, then notarize and staple the dmg itself.
    dmgs=()
    for app in "${apps[@]}"; do
      arch=x64; [[ "$app" == release/mac-arm64/* ]] && arch=arm64
      dmg=(release/*-"$arch".dmg)
      [[ ${#dmg[@]} -eq 1 ]] || { echo "::error::expected one $arch dmg in release/"; exit 1; }
      dmg=${dmg[0]}
      rebuild_dmg "$dmg" "$app" "$work/$arch"
      codesign --force --timestamp --sign "$identity" --keychain "$keychain" "$dmg"
      codesign --verify --strict "$dmg"
      if [[ -n "${APPLE_TEAM_ID:-}" ]]; then
        team=$(codesign -dv --verbose=4 "$dmg" 2>&1 | sed -n 's/^TeamIdentifier=//p')
        [[ "$team" == "$APPLE_TEAM_ID" ]] || { echo "::error::$dmg is not signed by the expected team"; exit 1; }
      fi
      dmgs+=("$dmg")
    done
    for dmg in "${dmgs[@]}"; do
      notarize "$dmg" "$dmg"
      staple "$dmg"
      xcrun stapler validate "$dmg"
    done

    # 3. Every byte the updater checks changed: refresh the blockmaps and latest-mac.yml from the final files.
    node scripts/regenerate-blockmaps.mjs "${zips[@]}" "${dmgs[@]}"
    node scripts/regenerate-mac-feed.mjs
    ;;
  cleanup)
    cleanup_signing
    ;;
  *) sed -n '2,13p' "$0" >&2; exit 2 ;;
esac
