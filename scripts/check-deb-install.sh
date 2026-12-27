#!/usr/bin/env bash
# Install the built deb on this (disposable) Ubuntu runner with dpkg, the way a person installs it, and check what its
# post-install script set up: the package is configured, the Chromium sandbox is root-owned setuid, the bot's browser
# executable of this architecture is root-owned 0755, and the browser AppArmor policy is installed (and loaded where
# AppArmor is on). Only for a CI runner: it changes /opt ownership like a stock Ubuntu and installs packages, so it
# refuses to run unless GITHUB_ACTIONS=true. The runner must be Ubuntu 24.04 with the AppArmor 4 ABI and AppArmor on;
# anything else fails the check instead of skipping the AppArmor part.
#
# Usage: scripts/check-deb-install.sh RELEASE_DIR x64|arm64
set -euo pipefail
[[ $# == 2 ]] || { sed -n '2,9p' "$0" >&2; exit 2; }
if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
  echo "refusing to run: this check changes /opt and installs packages, so it only runs on a disposable GitHub Actions runner (GITHUB_ACTIONS=true)" >&2
  exit 2
fi
release="$(cd "$1" && pwd -P)"
case "$2" in
  x64) deb_arch=amd64; chrome_dir=chrome-headless-shell-linux64 ;;
  arm64) deb_arch=arm64; chrome_dir=chrome-headless-shell-linux-arm64 ;;
  *) echo "architecture must be x64 or arm64" >&2; exit 2 ;;
esac
shopt -s nullglob
debs=("$release"/woowtechbot-*-"$deb_arch".deb)
[[ ${#debs[@]} == 1 ]] || { echo "expected one $deb_arch deb in $release, found ${#debs[@]}" >&2; exit 1; }
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }

# The package refuses an /opt that is not root:root 0755 (as on a stock Ubuntu); the runner image's may differ.
sudo chown root:root /opt && sudo chmod 0755 /opt
# dpkg -i first (its own post-install script runs here); apt-get -f only fetches missing dependencies and then
# configures the package again, so a failing post-install script still fails below.
if ! sudo dpkg -i "${debs[0]}"; then sudo apt-get install -f -y; fi
status="$(dpkg-query -W -f='${Status}' woowtechbot 2>/dev/null || true)"
[[ "$status" == "install ok installed" ]] || bad "package status is '$status', not configured"

app=/opt/woowtechbot
check_mode() { # PATH OWNER:GROUP:MODE
  local got; got="$(stat -c '%U:%G:%a' -- "$1" 2>/dev/null || echo missing)"
  [[ "$got" == "$2" ]] && echo "ok: $1 $got" || bad "$1 is $got, expected $2"
}
check_mode "$app/chrome-sandbox" root:root:4755
check_mode "$app/resources/browser-engine/agent-browser" root:root:755
check_mode "$app/resources/browser-engine/chrome/$chrome_dir/chrome-headless-shell" root:root:755

# The post-install script only installs the policy where the AppArmor 4 ABI exists, so a runner without it would pass
# without checking the policy at all: that is a failure here, not a skip.
if [[ ! -f /etc/apparmor.d/abi/4.0 ]]; then
  bad "this runner has no /etc/apparmor.d/abi/4.0 (not Ubuntu 24.04 with AppArmor 4): the browser AppArmor policy was NOT checked"
else
  [[ -f /etc/apparmor.d/woowtechbot-browser ]] && echo "ok: browser AppArmor policy installed" || bad "no /etc/apparmor.d/woowtechbot-browser"
  if sudo aa-status --enabled 2>/dev/null; then
    sudo aa-status 2>/dev/null | grep -qx '[[:space:]]*woowtechbot-browser' && echo "ok: browser AppArmor policy loaded" \
      || bad "browser AppArmor policy not loaded"
  else
    bad "AppArmor is not enabled on this runner: the policy is staged but its loading was NOT checked"
  fi
fi
echo "userns restriction: $(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null || echo n/a)"
[[ $fail == 0 ]] && echo "ok: the $deb_arch deb installs and its post-install setup is in place"
exit $fail
