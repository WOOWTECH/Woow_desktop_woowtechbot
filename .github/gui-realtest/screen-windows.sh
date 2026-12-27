#!/usr/bin/env bash
# Print one line per window that is on screen right now: owner process name, a tab, the window layer. Owner names need
# no screen-recording permission. JavaScript for Automation first; Swift as a fallback. Exit 1 when neither can list.
set -uo pipefail
out="$(osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); var l = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0))); l.map(function (w) { return w.kCGWindowOwnerName + "\t" + w.kCGWindowLayer; }).join("\n")' 2>/dev/null)"
if [[ $? == 0 && -n "$out" ]]; then printf '%s\n' "$out"; exit 0; fi
src="$(mktemp -d)/w.swift"
cat > "$src" <<'SWIFT'
import CoreGraphics
let l = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]) ?? []
for w in l { print("\(w[kCGWindowOwnerName as String] ?? "")\t\(w[kCGWindowLayer as String] ?? "")") }
SWIFT
out="$(perl -e 'alarm 120; exec @ARGV' swift "$src" 2>/dev/null)"
if [[ $? == 0 && -n "$out" ]]; then printf '%s\n' "$out"; exit 0; fi
echo "could not list on-screen windows" >&2
exit 1
