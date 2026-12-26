#!/usr/bin/env bash
# Prepare the woowtechbot desktop source: the pinned upstream OpenMausBot release without its enterprise/ folder, with
# every patch in patches/series applied in order. Every patch must match the SHA-256 recorded in core.lock.json (the
# patches shared with the server editions) or desktop.lock.json (the desktop-only patches), and the resulting Git trees
# must equal the recorded ones, so a build always starts from exactly the reviewed source.
#
# Usage: scripts/prepare-source.sh OUT_DIR
#   OUT_DIR must not exist yet. It becomes a Git working tree whose index holds the patched source.
# Environment:
#   UPSTREAM_GIT  optional path of a local OpenMausBot clone that already has the pinned commit; the source is then
#                 checked out as a detached worktree of that clone instead of fetched from GitHub.
#   UPSTREAM_URL  optional override of the upstream repository (default: from core.lock.json).
set -euo pipefail
umask 022

[[ $# == 1 ]] || { echo "usage: $0 OUT_DIR" >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd -P)"
out="$1"
[[ ! -e "$out" ]] || { echo "OUT_DIR already exists: $out" >&2; exit 2; }
command -v git >/dev/null && command -v python3 >/dev/null && command -v sha256sum >/dev/null \
  || { echo "needs git, python3 and sha256sum" >&2; exit 2; }

read_lock() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d[sys.argv[2]])' "$1" "$2"; }
commit="$(read_lock "$root/core.lock.json" upstream_commit)"
version="$(read_lock "$root/core.lock.json" upstream_version)"
core_tree="$(read_lock "$root/core.lock.json" port_tree)"
desktop_tree="$(read_lock "$root/desktop.lock.json" desktop_tree)"
url="${UPSTREAM_URL:-$(read_lock "$root/core.lock.json" upstream_repository)}"

# 1. Every patch in the series is pinned, exactly once, by one of the two lock files.
python3 - "$root" <<'PY'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
core = json.loads((root / "core.lock.json").read_text())["patches"]
desk = json.loads((root / "desktop.lock.json").read_text())["patches"]
series = [line.strip() for line in (root / "patches" / "series").read_text().splitlines() if line.strip() and not line.startswith("#")]
if len(series) != len(set(series)):
    sys.exit("patches/series lists a patch twice")
if set(core) & set(desk):
    sys.exit("a patch is pinned by both lock files")
pinned = {**core, **desk}
if set(series) != set(pinned):
    sys.exit(f"series and lock files disagree: only in series {sorted(set(series) - set(pinned))}, only in locks {sorted(set(pinned) - set(series))}")
if series[:len(core)] != [name for name in series if name in core]:
    sys.exit("the shared patches must come first in patches/series")
for name in series:
    digest = hashlib.sha256((root / "patches" / name).read_bytes()).hexdigest()
    if digest != pinned[name]:
        sys.exit(f"{name}: sha256 {digest} does not match the lock file ({pinned[name]})")
    print(f"ok  {digest}  {name}")
PY

# 2. The pinned upstream commit, as a detached Git working tree.
export GIT_TERMINAL_PROMPT=0
if [[ -n "${UPSTREAM_GIT:-}" ]]; then
  git -C "$UPSTREAM_GIT" worktree add --quiet --detach "$out" "$commit"
else
  git init --quiet "$out"
  git -C "$out" remote add origin "$url"
  tag_commit="$(git -C "$out" ls-remote origin "refs/tags/v$version^{}" | cut -f1)"
  [[ -z "$tag_commit" ]] && tag_commit="$(git -C "$out" ls-remote origin "refs/tags/v$version" | cut -f1)"
  [[ "$tag_commit" == "$commit" ]] || { echo "upstream tag v$version is $tag_commit, expected $commit" >&2; exit 1; }
  git -C "$out" fetch --quiet --depth 1 origin "$commit"
  git -C "$out" checkout --quiet --detach FETCH_HEAD
fi
[[ "$(git -C "$out" rev-parse HEAD)" == "$commit" ]] || { echo "checkout is not $commit" >&2; exit 1; }

# 3. Leave enterprise/ out (it is not under the open-source license), then apply the series to the index and tree.
git -C "$out" rm -r --quiet --cached enterprise
rm -rf "${out:?}/enterprise"
check_tree() {
  local want="$1" what="$2" got
  got="$(git -C "$out" write-tree)"
  [[ "$got" == "$want" ]] || { echo "$what: tree $got, expected $want" >&2; exit 1; }
  echo "ok  tree $got  ($what)"
}
core_count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["patches"]))' "$root/core.lock.json")"
n=0
while IFS= read -r patch; do
  [[ -z "$patch" || "$patch" == \#* ]] && continue
  git -C "$out" apply --index --whitespace=nowarn "$root/patches/$patch"
  echo "applied  $patch"
  n=$((n + 1))
  [[ "$n" == "$core_count" ]] && check_tree "$core_tree" "shared patches"
done < "$root/patches/series"
check_tree "$desktop_tree" "desktop patches"
[[ -f "$out/LICENSE" && ! -e "$out/enterprise" ]] || { echo "LICENSE missing or enterprise/ present" >&2; exit 1; }
echo "Prepared woowtechbot desktop source (OpenMausBot $version + $n patches) in $out"
