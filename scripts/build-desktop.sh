#!/usr/bin/env bash
# Build woowtechbot desktop from a source tree made by scripts/prepare-source.sh.
#
# Usage: scripts/build-desktop.sh SRC STEP [STEP ...]
#   install        pnpm install --frozen-lockfile
#   rebrand        the shared woowtechbot rebrand (language catalogs, readable names, web icons): branding/rebrand.sh
#   ui             the web UI (pnpm build: type checks + vite build); LOW_MEMORY=1 runs only vite build
#   server         the bundled server, companion and updater (build:server, build:companion, build:updater)
#   natives-linux  the Linux runtime pieces (android tools, cloudflared, browser engine, DuckDB, computer-use runtime)
#   natives-mac    the macOS runtime pieces (the same, plus the speech, pointer and widget helpers and the CUA driver)
#   linux-dir | linux | linux-arm64 | mac   electron-builder (Linux targets: LINUX_TARGETS, default "AppImage deb")
#   all-linux | all-linux-arm64 | all-mac   every step for that platform, in order
# Environment:
#   DESKTOP_VERSION  this edition's release number (default: desktop.lock.json desktop_version)
#   LINUX_TARGETS    electron-builder Linux targets (default "AppImage deb")
#   ARGS             extra electron-builder arguments (for example -c.mac.identity=- for an ad-hoc signed Mac build)
set -euo pipefail
umask 022
[[ $# -ge 2 ]] || { sed -n '2,20p' "$0" >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd -P)"
src="$(cd "$1" && pwd -P)"; shift
[[ -f "$src/package.json" && -f "$src/electron-builder.yml" ]] || { echo "$src is not a prepared source tree" >&2; exit 2; }
desktop_version="${DESKTOP_VERSION:-$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["desktop_version"])' "$root/desktop.lock.json")}"
core_version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$src/package.json")"
want_core="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["upstream_version"])' "$root/core.lock.json")"
[[ "$core_version" == "$want_core" ]] || { echo "source version $core_version, expected $want_core" >&2; exit 1; }
export CI="${CI:-1}" OMB_TELEMETRY=0 DO_NOT_TRACK=1 COREPACK_ENABLE_DOWNLOAD_PROMPT=0
# About and Settings show "woowtechbot <this version> (core OpenMausBot <core version>)": the packaged app records both
# numbers below, and its main passes this version to every window as --omb-edition-version (patch 0043, core 0007).
pnpm=(corepack pnpm)
cd "$src"

builder() {
  # The edition's own version for the updater and the installers; upstream's stays in package.json for the server.
  # The packaged package.json is named woowtechbot, so the app's settings folder (~/.config/woowtechbot on Linux) and the
  # updater's cache (woowtechbot-updater) are this edition's own, apart from the upstream app's.
  "${pnpm[@]}" exec electron-builder "$@" --publish never \
    -c.extraMetadata.name=woowtechbot \
    -c.extraMetadata.version="$desktop_version" -c.extraMetadata.woowtechbotCoreVersion="$core_version" \
    -c.extraMetadata.homepage=https://github.com/WOOWTECH/Woow_desktop_woowtechbot ${ARGS:-}
}

step() {
  echo "=== $1 ($(date -u +%H:%M:%SZ))"
  case $1 in
    install) "${pnpm[@]}" install --frozen-lockfile ;;
    rebrand) sh "$root/branding/rebrand.sh" "$src" ;;
    ui)
      if [[ "${LOW_MEMORY:-0}" == 1 ]]; then NODE_OPTIONS=--max-old-space-size=4096 "${pnpm[@]}" exec vite build
      else "${pnpm[@]}" build; fi ;;
    server) "${pnpm[@]}" build:server && "${pnpm[@]}" build:companion && "${pnpm[@]}" build:updater ;;
    natives-linux) "${pnpm[@]}" build:android-tools && "${pnpm[@]}" build:cloudflared && "${pnpm[@]}" build:browser \
      && "${pnpm[@]}" build:duckdb && "${pnpm[@]}" build:cua:linux ;;
    natives-linux-arm64) "${pnpm[@]}" package:prepare:linux:arm64 ;;
    natives-mac) "${pnpm[@]}" build:android-tools && "${pnpm[@]}" build:cloudflared && "${pnpm[@]}" build:browser \
      && "${pnpm[@]}" build:duckdb && "${pnpm[@]}" build:speech && "${pnpm[@]}" build:pointer && "${pnpm[@]}" build:widgets \
      && "${pnpm[@]}" build:cua ;;
    linux-dir) builder --linux dir --x64 ;;
    linux) builder --linux ${LINUX_TARGETS:-AppImage deb} --x64 ;;
    linux-arm64) builder --linux ${LINUX_TARGETS:-AppImage deb} --arm64 ;;
    mac) builder --mac ;;
    all-linux) for s in install rebrand ui server natives-linux linux; do step "$s"; done ;;
    all-linux-arm64) for s in install rebrand natives-linux-arm64 linux-arm64; do step "$s"; done ;;
    all-mac) for s in install rebrand ui server natives-mac mac; do step "$s"; done ;;
    *) echo "unknown step $1" >&2; exit 2 ;;
  esac
}
for s in "$@"; do step "$s"; done
