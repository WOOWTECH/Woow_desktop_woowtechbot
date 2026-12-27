#!/usr/bin/env bash
# For the fix of the arm64 deb post-install script (PR #2): install a deb built by that PR on this runner with
# scripts/check-deb-install.sh (from the PR's checkout), then start the bot's packaged browser as the normal runner user
# with its own user-namespace sandbox. On Ubuntu 24.04 (apparmor_restrict_unprivileged_userns=1) that only works when the
# package's AppArmor profile attaches to this architecture's executable. Control: the same files copied outside /opt
# must be refused a sandbox, which shows the check can fail.
# Usage: deb-sandbox.sh PR_CHECKOUT PKG_DIR x64|arm64 OUTDIR
set -uo pipefail
src="$(cd "$1" && pwd -P)"; pkg="$(cd "$2" && pwd -P)"; arch=$3; out=$4; mkdir -p "$out"; out="$(cd "$out" && pwd -P)"
rec() { echo "$2" > "$out/$1.rc"; }
case "$arch" in x64) dir=chrome-headless-shell-linux64 ;; arm64) dir=chrome-headless-shell-linux-arm64 ;; *) exit 2 ;; esac
{ uname -m; . /etc/os-release; echo "$PRETTY_NAME"; echo "userns restriction: $(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns)"; } > "$out/runner.txt" 2>&1
(cd "$pkg" && sha256sum -c SHA256SUMS-linux-"$arch".txt) > "$out/sha256-check.txt" 2>&1; rec sha256-check $?
bash "$src/scripts/check-deb-install.sh" "$pkg" "$arch" > "$out/deb-install.txt" 2>&1; rec deb-install $?
exe="/opt/woowtechbot/resources/browser-engine/chrome/$dir/chrome-headless-shell"
page='data:text/html,<p id="x">sandbox-ok</p>'
browse() { # NAME EXE
  local h; h="$(mktemp -d)"
  env -i PATH=/usr/bin:/bin HOME="$h" timeout 90 "$2" --disable-gpu --dump-dom "$page" > "$out/$1.txt" 2>&1; rec "$1" $?
}
browse browser-installed "$exe"
copy="$(mktemp -d)/$dir"; cp -a "$(dirname "$exe")" "$copy"
browse browser-copy-outside-opt "$copy/chrome-headless-shell"
sudo aa-status 2>/dev/null | grep -E 'woowtechbot|profiles are' > "$out/aa-status.txt" 2>&1
python3 -I - "$out" <<'PY'
import json, pathlib, sys
out = pathlib.Path(sys.argv[1])
t = lambda n: (out / n).read_text(errors="replace") if (out / n).exists() else ""
rc = lambda n: int(t(n + ".rc").strip() or -1)
checks = [
  ("SHA256SUMS of the PR build verifies", rc("sha256-check") == 0),
  ("deb installs, post-install setup in place (check-deb-install.sh)", rc("deb-install") == 0),
  ("installed browser runs as a normal user with its sandbox (AppArmor profile attaches)", rc("browser-installed") == 0 and "sandbox-ok" in t("browser-installed.txt")),
  ("control: a copy outside /opt is refused a sandbox", "sandbox-ok" not in t("browser-copy-outside-opt.txt")),
]
s = {"pass": all(ok for _, ok in checks), "checks": [{"check": c, "pass": ok} for c, ok in checks],
     "runner": t("runner.txt"), "copy_output_tail": t("browser-copy-outside-opt.txt")[-400:], "aa_status": t("aa-status.txt")}
(out / "summary.json").write_text(json.dumps(s, ensure_ascii=False, indent=1)); print(json.dumps(s, ensure_ascii=False, indent=1))
sys.exit(0 if s["pass"] else 1)
PY
