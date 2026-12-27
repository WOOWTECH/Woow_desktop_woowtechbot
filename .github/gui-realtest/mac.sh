#!/usr/bin/env bash
# GUI check of the built Mac packages on an Apple silicon GitHub runner (macos-15): checksums, Gatekeeper and notarization of the
# dmgs and of the app with the download quarantine attribute kept, the URL scheme, then the app of MAC_LAUNCH_ARCH
# started and walked to About over DevTools, with every DNS query on the machine recorded from before the first open. Every result goes to OUTDIR; assert.py decides pass or fail afterwards.
# Usage: mac.sh PKG_DIR OUTDIR
set -uo pipefail
pkg="$(cd "$1" && pwd -P)"; out="$2"; mkdir -p "$out"; out="$(cd "$out" && pwd -P)"
here="$(cd "$(dirname "$0")" && pwd -P)"
version=0.1.8
# Where the packages came from and the hashes pinned for them, set by the workflow. MAC_LAUNCH_ARCH: which dmg's app is
# copied to /Applications and started (arm64 on Apple silicon, x64 on an Intel runner).
source_label="${PKG_SOURCE:?PKG_SOURCE}"
pinned="${MAC_PINNED_SHA256:?MAC_PINNED_SHA256}"
launch_arch="${MAC_LAUNCH_ARCH:-arm64}"
echo "$source_label" > "$out/build-run.txt"
echo "$launch_arch" > "$out/launch-arch.txt"

rec() { echo "$2" > "$out/$1.rc"; }
run() { # NAME CMD...: keep the output and the exit code of one check
  local name=$1; shift
  "$@" > "$out/$name.txt" 2>&1; rec "$name" $?
}

{ sw_vers; uname -m; } > "$out/runner.txt" 2>&1
(cd "$pkg" && shasum -a 256 -c SHA256SUMS-mac.txt) > "$out/sha256-check.txt" 2>&1; rec sha256-check $?
(cd "$pkg" && echo "$pinned" | shasum -a 256 -c -) > "$out/sha256-pinned.txt" 2>&1; rec sha256-pinned $?
# The README links /releases/latest/download/<stable name>: those copies must be the same bytes as the versioned files.
{ cmp "$pkg/woowtechbot.dmg" "$pkg/woowtechbot-$version-arm64.dmg" && cmp "$pkg/woowtechbot-intel.dmg" "$pkg/woowtechbot-$version-x64.dmg" \
  && echo "stable copies are byte-identical"; } > "$out/stable-copies.txt" 2>&1; rec stable-copies $?

# The attribute a browser download gets; Gatekeeper evaluates quarantined files the way it does on a first open.
quarantine="0081;$(printf %x "$(date +%s)");Safari;$(uuidgen)"
for arch in arm64 x64; do
  dmg="$pkg/woowtechbot-$version-$arch.dmg"
  xattr -w com.apple.quarantine "$quarantine" "$dmg"
  xattr -p com.apple.quarantine "$dmg" > "$out/quarantine-dmg-$arch.txt" 2>&1
  run "spctl-dmg-$arch" spctl -a -vv -t open --context context:primary-signature "$dmg"
  run "stapler-dmg-$arch" xcrun stapler validate "$dmg"
  run "codesign-dmg-$arch" codesign -dv --verbose=2 "$dmg"
  # The app inside this dmg, as a person drags it out: its own stapled ticket and the pre-distribution check.
  m="$(mktemp -d)/dmg"; mkdir -p "$m"
  run "hdiutil-attach-$arch" hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$m" "$dmg"
  run "stapler-dmgapp-$arch" xcrun stapler validate "$m/woowtechbot.app"
  run "spctl-dmgapp-$arch" spctl -a -vv -t execute "$m/woowtechbot.app"
  if command -v syspolicy_check > /dev/null; then run "syspolicy-dmgapp-$arch" syspolicy_check distribution "$m/woowtechbot.app"
  else echo "syspolicy_check not on this runner" > "$out/syspolicy-dmgapp-$arch.txt"; rec "syspolicy-dmgapp-$arch" 127; fi
  hdiutil detach "$m" > /dev/null 2>&1 || hdiutil detach -force "$m" > /dev/null 2>&1
done

mnt="$(mktemp -d)/dmg"; mkdir -p "$mnt"
run hdiutil-attach hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$pkg/woowtechbot-$version-$launch_arch.dmg"
ls -la "$mnt" > "$out/dmg-contents.txt" 2>&1
run spctl-app-on-dmg spctl -a -vv "$mnt/woowtechbot.app"
app=/Applications/woowtechbot.app
rm -rf "$app" 2>/dev/null || sudo rm -rf "$app"
ditto "$mnt/woowtechbot.app" "$app" 2>/dev/null || sudo ditto "$mnt/woowtechbot.app" "$app"
hdiutil detach "$mnt" > /dev/null 2>&1
xattr -w com.apple.quarantine "$quarantine" "$app"
xattr -w com.apple.quarantine "$quarantine" "$app/Contents/MacOS/woowtechbot"
xattr -l "$app" > "$out/quarantine-app.txt" 2>&1

run spctl-app spctl -a -vv "$app"
run spctl-app-execute spctl -a -vv -t execute "$app"
run stapler-app xcrun stapler validate "$app"
run codesign-app codesign --verify --deep --strict --verbose=2 "$app"
run codesign-app-info codesign -dv --verbose=2 "$app"
if command -v syspolicy_check > /dev/null; then run syspolicy-check syspolicy_check distribution "$app"
else echo "syspolicy_check not on this runner" > "$out/syspolicy-check.txt"; rec syspolicy-check 127; fi
run url-types plutil -extract CFBundleURLTypes json -o - "$app/Contents/Info.plist"
{ for k in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do echo "$k=$(plutil -extract "$k" raw -o - "$app/Contents/Info.plist")"; done; } > "$out/info-plist.txt" 2>&1

# The app as shipped in the zip (the updater's download) has its own stapled ticket; compare with the dmg's copy above.
zipdir="$(mktemp -d)"
ditto -x -k "$pkg/woowtechbot-$version-$launch_arch.zip" "$zipdir" > /dev/null 2>&1
run stapler-zip-app xcrun stapler validate "$zipdir/woowtechbot.app"

# Ask for Traditional Chinese the way a Taiwanese Mac would.
defaults write -g AppleLanguages -array zh-Hant-TW en
defaults write io.woowtech.woowtechbot AppleLanguages -array zh-Hant-TW
to() { local secs=$1; shift; perl -e 'alarm shift; exec @ARGV' "$secs" "$@"; }  # macOS has no timeout(1)
export SCREEN_SHOT_CMD="perl -e 'alarm 20; exec @ARGV' screencapture -x"
stop() {
  pkill -TERM -f "$app/Contents/" 2>/dev/null; pkill -TERM -f "open -n $app" 2>/dev/null; sleep 5
  pkill -KILL -f "$app/Contents/" 2>/dev/null; pkill -KILL -f "open -n $app" 2>/dev/null; sleep 2
}

prompt_on_screen() { bash "$here/screen-windows.sh" 2>/dev/null | cut -f1 | grep -qx CoreServicesUIAgent; }
dismiss_prompt() { # take macOS's downloaded-app confirmation off the screen; log to prompt-dismiss.txt
  local log="$out/prompt-dismiss.txt" i
  : > "$log"
  for i in 1 2 3 4 5 6 7 8; do
    if ! prompt_on_screen; then echo "round $i: no download prompt on screen" >> "$log"; rec prompt-dismiss 0; return 0; fi
    echo "round $i: download prompt on screen" >> "$log"
    to 15 osascript -e 'tell application "System Events" to tell process "CoreServicesUIAgent"' \
      -e 'repeat with b in {"Cancel", "取消"}' -e 'try' -e 'click button (b as text) of window 1' -e 'return "clicked " & b' \
      -e 'end try' -e 'end repeat' -e 'return "no button clicked"' -e 'end tell' >> "$log" 2>&1
    sleep 3
    prompt_on_screen || continue
    pkill -KILL -f "$app/Contents/MacOS/" >> "$log" 2>&1; pkill -KILL -f "open -n $app" >> "$log" 2>&1
    killall -KILL CoreServicesUIAgent >> "$log" 2>&1; sudo killall -KILL CoreServicesUIAgent >> "$log" 2>&1
    echo "ended the prompt process and any held launch" >> "$log"
    sleep 4
  done
  prompt_on_screen && { echo "download prompt still on screen" >> "$log"; rec prompt-dismiss 1; return 1; }
  echo "no download prompt on screen" >> "$log"; rec prompt-dismiss 0
}

# Every DNS query on the machine from here until the app is stopped: a fresh start may look up none of upstream's hosted
# services (the README's upstream-domains section). mDNSResponder asks the runner's resolver over the network, so the
# queries are on the wire whichever process made them.
sudo tcpdump -i any -n -U -w "$out/dns.pcap" 'port 53' > "$out/tcpdump.log" 2>&1 &
tcpdump_pid=$!
sleep 3
if ! kill -0 "$tcpdump_pid" 2>/dev/null; then
  sudo tcpdump -i en0 -n -U -w "$out/dns.pcap" 'port 53' >> "$out/tcpdump.log" 2>&1 &
  tcpdump_pid=$!; sleep 3
fi

# 1. First open with the quarantine attribute still on the app, as after a download. macOS then asks the person to
#    confirm opening a downloaded app, and open(1) waits for that answer, so it runs in the background and the screen is
#    captured to show which prompt it is.
echo "first open with quarantine"
open -n "$app" --args --remote-debugging-port=9333 --lang=zh-TW > "$out/open-quarantined.txt" 2>&1 &
open_pid=$!
WAIT_SECS=60 node "$here/drive.mjs" "$out/mac-quarantined" 9333 mac-quarantined > "$out/mac-quarantined-drive.log" 2>&1; rc=$?
rec mac-quarantined-drive $rc
if kill -0 "$open_pid" 2>/dev/null; then echo "open(1) still waiting after the drive gave up" > "$out/open-quarantined-state.txt"; else wait "$open_pid"; echo "open(1) returned $?" > "$out/open-quarantined-state.txt"; fi
to 20 screencapture -x "$out/after-quarantined-open.png" > /dev/null 2>&1
pgrep -lf CoreServicesUIAgent > "$out/prompt-process.txt" 2>&1
if [[ $rc == 0 ]]; then to 400 node "$here/tools.mjs" "$out/mac-quarantined" 9333 > "$out/mac-quarantined/tools.log" 2>&1; echo $? > "$out/mac-quarantined/tools.rc"; fi
xattr -p com.apple.quarantine "$app" > "$out/quarantine-after-open.txt" 2>&1
stop
kill "$open_pid" 2>/dev/null
if [[ $rc == 0 ]]; then
  cp -R "$out/mac-quarantined" "$out/mac"
  rec mac/drive 0; echo quarantined > "$out/mac/launch-mode.txt"
else
  # The confirmation waits for a click no runner can give; start once more without the attribute. First take the
  # left-over confirmation off the screen (answer Cancel, so the quarantined launch is refused, or end the prompt and
  # the held launch), so it does not sit on top of the app in the screenshots; record that it is gone.
  echo "second open without quarantine"
  dismiss_prompt
  xattr -dr com.apple.quarantine "$app"
  bash "$here/screen-windows.sh" > "$out/windows-before-walk.txt" 2>&1; rec windows-before-walk $?
  open -n "$app" --args --remote-debugging-port=9333 --lang=zh-TW > "$out/open.txt" 2>&1 &
  open_pid=$!
  mkdir -p "$out/mac"
  to 400 node "$here/drive.mjs" "$out/mac" 9333 mac > "$out/mac/drive.log" 2>&1; rec mac/drive $?
  bash "$here/screen-windows.sh" > "$out/windows-after-walk.txt" 2>&1; rec windows-after-walk $?
  to 400 node "$here/tools.mjs" "$out/mac" 9333 > "$out/mac/tools.log" 2>&1; rec mac/tools $?
  echo quarantine-removed > "$out/mac/launch-mode.txt"
  stop
  kill "$open_pid" 2>/dev/null
fi

sleep 2; sudo kill -INT "$tcpdump_pid" 2>/dev/null; sleep 2
tcpdump -n -r "$out/dns.pcap" > "$out/dns-queries.txt" 2>&1
python3 -I "$here/dns_names.py" "$out/dns-queries.txt" > "$out/launch-network.txt" 2>&1; rec launch-network $?

# What macOS would open woowtechbot:// with, now that the app has been opened once.
to 30 osascript -l JavaScript -e 'ObjC.import("AppKit"); var a = $.NSWorkspace.sharedWorkspace.URLForApplicationToOpenURL($.NSURL.URLWithString("woowtechbot://open")); a.isNil() ? "none" : a.path.js' > "$out/scheme-handler.txt" 2>&1
echo done
exit 0
