#!/usr/bin/env bash
# GUI check of the Ubuntu packages (x64 or arm64, LINUX_ARCH) on a GitHub runner: checksums, the stable-named copies, then
# the AppImage and the installed deb, each started like a new user would (fresh HOME, no account) on Xvfb and walked to
# About over DevTools.
# Every result goes to OUTDIR (text, rc files, report.json, screenshots); assert.py decides pass or fail afterwards.
# Usage: linux.sh PKG_DIR OUTDIR
set -uo pipefail
pkg="$(cd "$1" && pwd -P)"; out="$2"; mkdir -p "$out"; out="$(cd "$out" && pwd -P)"
here="$(cd "$(dirname "$0")" && pwd -P)"
version=0.1.8
arch="${LINUX_ARCH:-x64}"
case "$arch" in
  x64) appimage="$pkg/woowtechbot-$version-x86_64.AppImage"; deb="$pkg/woowtechbot-$version-amd64.deb"
       stable_appimage="$pkg/woowtechbot.AppImage"; stable_deb="$pkg/woowtechbot-amd64.deb" ;;
  arm64) appimage="$pkg/woowtechbot-$version-arm64.AppImage"; deb="$pkg/woowtechbot-$version-arm64.deb"
       stable_appimage="$pkg/woowtechbot-arm64.AppImage"; stable_deb="$pkg/woowtechbot-arm64.deb" ;;
  *) echo "LINUX_ARCH must be x64 or arm64" >&2; exit 2 ;;
esac
# Where the packages came from and the hashes pinned for them, set by the workflow.
source_label="${PKG_SOURCE:?PKG_SOURCE}"
pinned="${LINUX_PINNED_SHA256:?LINUX_PINNED_SHA256}"
echo "$source_label" > "$out/build-run.txt"
{ uname -m; . /etc/os-release; echo "$PRETTY_NAME"; } > "$out/runner.txt" 2>&1

rec() { echo "$2" > "$out/$1.rc"; }

(cd "$pkg" && sha256sum -c "SHA256SUMS-linux-$arch.txt") > "$out/sha256-check.txt" 2>&1; rec sha256-check $?
(cd "$pkg" && echo "$pinned" | sha256sum -c -) > "$out/sha256-pinned.txt" 2>&1; rec sha256-pinned $?
# The README links /releases/latest/download/<stable name>: those copies must be the same bytes as the versioned files.
{ cmp "$stable_appimage" "$appimage" && cmp "$stable_deb" "$deb" && echo "stable copies are byte-identical"; } > "$out/stable-copies.txt" 2>&1; rec stable-copies $?

# 0. The build's launch check on these very bytes: a fresh start (clean env, fresh HOME) for 90 s under strace; it fails
#    when any host name of upstream's hosted services is looked up.
case "$arch" in x64) export APPIMAGE_ARCH=x86_64 ;; arm64) export APPIMAGE_ARCH=arm64 ;; esac
chmod +x "$appimage"
bash "$here/../../scripts/check-launch-network.sh" "$pkg" 90 > "$out/launch-network.txt" 2>&1; rec launch-network $?
cp "${RUNNER_TEMP:-/tmp}/launch-network/app.log" "$out/launch-network-app.log" 2>/dev/null

Xvfb :99 -screen 0 1440x900x24 -nolisten tcp > "$out/xvfb.log" 2>&1 &
xvfb_pid=$!
sleep 2
export SCREEN_SHOT_CMD="import -display :99 -window root"

# A stand-in xdg-open first on the app's PATH: it only writes down what the app asks the desktop to open (About's
# GitHub link is clicked once per package), so no browser starts on the runner.
fakebin="$(mktemp -d)"
cat > "$fakebin/xdg-open" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$out/xdg-open-calls.txt"
EOF
chmod 755 "$fakebin/xdg-open"
export CLICK_GITHUB=1

app_pid=""
start() { # NAME EXE [ARGS...]: start the app in its own session with a fresh HOME
  local name=$1 exe=$2; shift 2
  local d="$out/$name" h; mkdir -p "$d"; h="$(mktemp -d)"; mkdir -p "$h/home/.config" "$h/home/.local/share" "$h/run" "$h/tmp"; chmod 700 "$h/run"
  echo "$h" > "$d/home-dir"
  printf '%s\n' "$exe" "$@" > "$d/command.txt"
  : > "$out/xdg-open-calls.txt"
  setsid env -i PATH="$fakebin":/usr/local/bin:/usr/bin:/bin DISPLAY=:99 HOME="$h/home" XDG_CONFIG_HOME="$h/home/.config" \
    XDG_DATA_HOME="$h/home/.local/share" XDG_RUNTIME_DIR="$h/run" TMPDIR="$h/tmp" LANG=C.UTF-8 LANGUAGE=zh_TW:zh \
    APPIMAGE_EXTRACT_AND_RUN=1 \
    "$exe" --disable-gpu --password-store=basic --remote-debugging-port=9333 --lang=zh-TW "$@" > "$d/app.log" 2>&1 &
  app_pid=$!
}
stop() { # end the whole session the app started, then wait until its ports are free again
  [[ -n "$app_pid" ]] || return 0
  kill -TERM -- "-$app_pid" 2>/dev/null; sleep 5; kill -KILL -- "-$app_pid" 2>/dev/null; sleep 2
  for _ in $(seq 1 15); do ss -ltn | grep -q ':9333 ' || break; sleep 1; done
  app_pid=""
}
scheme_check() { # NAME: what this user's desktop would open woowtechbot:// with
  local d="$out/$1" h; h="$(cat "$d/home-dir")"
  local envs=(env -i PATH=/usr/local/bin:/usr/bin:/bin DISPLAY=:99 HOME="$h/home" XDG_CONFIG_HOME="$h/home/.config" XDG_DATA_HOME="$h/home/.local/share")
  "${envs[@]}" xdg-mime query default x-scheme-handler/woowtechbot > "$d/xdg-mime.txt" 2>&1
  "${envs[@]}" xdg-settings get default-url-scheme-handler woowtechbot > "$d/xdg-settings.txt" 2>&1
  cat "$h/home/.config/mimeapps.list" > "$d/user-mimeapps.list" 2>/dev/null || echo "(none)" > "$d/user-mimeapps.list"
  grep -h woowtechbot /usr/share/applications/mimeinfo.cache > "$d/system-mimeinfo.txt" 2>/dev/null || echo "(none)" > "$d/system-mimeinfo.txt"
}

# 1. AppImage (no setuid sandbox helper is possible inside an AppImage, so --no-sandbox as in the build's launch check).
chmod +x "$appimage"
start appimage "$appimage" --no-sandbox
node "$here/drive.mjs" "$out/appimage" 9333 appimage > "$out/appimage/drive.log" 2>&1; rec appimage/drive $?
cp "$out/xdg-open-calls.txt" "$out/appimage/xdg-open-calls.txt"
node "$here/tools.mjs" "$out/appimage" 9333 > "$out/appimage/tools.log" 2>&1; rec appimage/tools $?
scheme_check appimage
stop

# 2. deb, installed with dpkg -i and started from /opt with Electron's own sandbox; --no-sandbox only if that fails.
#    The package refuses an /opt that is not root:root 0755 (as on a stock Ubuntu); the runner image's differs, so set it.
#    The repo's scripts/check-deb-install.sh does it the way a person does (dpkg -i, then apt-get -f only for missing
#    dependencies) and checks what the post-install script set up: configured, chrome-sandbox 4755, this architecture's
#    browser executable 755, browser AppArmor policy installed and loaded.
stat -c '%U:%G %a' /opt > "$out/opt-before.txt" 2>&1
bash "$here/../../scripts/check-deb-install.sh" "$pkg" "$arch" > "$out/dpkg-install.txt" 2>&1; rec dpkg-install $?
dpkg-query -W -f='${db:Status-Abbrev}|${Status}|${Version}\n' woowtechbot > "$out/dpkg-status.txt" 2>&1
{ dpkg -s woowtechbot | grep -E '^(Status|Version):'; stat -c '%U:%G %a %n' /opt/woowtechbot/chrome-sandbox; grep -E '^(Exec|MimeType)=' /usr/share/applications/com.openmausbot.app.desktop; } > "$out/deb-installed.txt" 2>&1
{ echo "userns restriction: $(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || echo n/a)"
  sudo aa-status 2>/dev/null | grep -E 'woowtechbot|profiles are'; } > "$out/aa-status.txt" 2>&1
# The bot's packaged headless browser started as the normal runner user (not root) with its own user-namespace sandbox:
# on Ubuntu 24.04 that only works when the package's AppArmor profile attaches to this architecture's executable.
# Control: the same files copied outside /opt must be refused a sandbox, which shows the check can fail.
case "$arch" in x64) chrome_dir=chrome-headless-shell-linux64 ;; arm64) chrome_dir=chrome-headless-shell-linux-arm64 ;; esac
browser="/opt/woowtechbot/resources/browser-engine/chrome/$chrome_dir/chrome-headless-shell"
browse() { # NAME EXE
  local h; h="$(mktemp -d)"
  { id -un; } > "$out/$1-user.txt" 2>&1
  env -i PATH=/usr/bin:/bin HOME="$h" timeout 90 "$2" --disable-gpu --dump-dom 'data:text/html,<p id="x">sandbox-ok</p>' > "$out/$1.txt" 2>&1; rec "$1" $?
}
browse browser-installed "$browser"
copy="$(mktemp -d)/$chrome_dir"; cp -a "$(dirname "$browser")" "$copy"
browse browser-copy-outside-opt "$copy/chrome-headless-shell"
start deb /opt/woowtechbot/woowtechbot
WAIT_SECS=120 node "$here/drive.mjs" "$out/deb" 9333 deb > "$out/deb/drive.log" 2>&1; rc=$?
echo sandbox > "$out/deb/sandbox-mode.txt"
if [[ $rc == 2 ]]; then
  stop; mv "$out/deb" "$out/deb-sandbox-failed"
  start deb /opt/woowtechbot/woowtechbot --no-sandbox
  node "$here/drive.mjs" "$out/deb" 9333 deb > "$out/deb/drive.log" 2>&1; rc=$?
  echo no-sandbox > "$out/deb/sandbox-mode.txt"
fi
rec deb/drive $rc
cp "$out/xdg-open-calls.txt" "$out/deb/xdg-open-calls.txt"
node "$here/tools.mjs" "$out/deb" 9333 > "$out/deb/tools.log" 2>&1; rec deb/tools $?
scheme_check deb
stop

# 3. generate_file: the bundled server lists it only where the document renderer exists (Linux + /usr/bin/prlimit + one of
#    the renderer Pythons). Record what this machine has and whether the packaged server carries that switch.
{
  echo "prlimit: $([[ -x /usr/bin/prlimit ]] && echo present || echo absent)"
  for p in /opt/woowtechbot/conda/bin/python3 /opt/omb-tools/bin/python3; do echo "$p: $([[ -e $p ]] && echo present || echo absent)"; done
  echo "packaged files mentioning OMB_FILE_GENERATION:"; timeout 120 grep -rlas OMB_FILE_GENERATION /opt/woowtechbot/resources | head -n 5
} > "$out/generate-file-host.txt" 2>&1

kill "$xvfb_pid" 2>/dev/null
exit 0
