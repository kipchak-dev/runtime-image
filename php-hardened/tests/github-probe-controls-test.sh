#!/bin/sh
# K-REG-8, amendment 2, step A2: github-probe.php and its test (github-probe-test.php), then each guard removed in turn: the case
# that depends on it must fail.
#
#   sh php-hardened/tests/github-probe-controls-test.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fail=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }
php -n "$HERE/tests/github-probe-test.php" > "$W/base.out" 2>&1 && ok "the probe's own cases pass" || { bad "the probe's own cases"; cat "$W/base.out"; }
control() { # control NAME SED EXPECTED
	mkdir -p "$W/m/tests"; sed "$2" "$HERE/github-probe.php" > "$W/m/github-probe.php"; cp "$HERE/tests/github-probe-test.php" "$W/m/tests/"
	if cmp -s "$HERE/github-probe.php" "$W/m/github-probe.php"; then bad "control $1 changed nothing"; return; fi
	if php -n "$W/m/tests/github-probe-test.php" 2>&1 | grep -q "^FAIL $3"; then ok "control $1: the test catches it"; else bad "control $1: the test did not notice"; fi
}
control prints_token "s#'probe of %s: HTTP status %d; #'probe of %s: HTTP status %d; token '.\$token.'; #" 'T3'
control any_host "s#if (preg_match('\#^https://api\\\\.github\\\\.com/#if (false \&\& preg_match('\#^https://api\\\\.github\\\\.com/#" 'T7'
control no_retry_after "s#retry-after|x-ratelimit#x-ratelimit#" 'T1'
control always_sends_token "s#if (\$sent) {#if (true) {#" 'T6'
control no_message "s#\$message = is_array#\$message = false \&\& is_array#" 'T5'
if [ "$fail" -eq 0 ]; then echo "github-probe: every case and control behaves as stated"; else exit 1; fi
