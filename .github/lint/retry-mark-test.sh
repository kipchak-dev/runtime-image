#!/bin/sh
# T3 (K-REG-1, amendment 3): build.yml's step that marks a retry that failed on a download runs only when the retry
# failed, follows the retry directly, so that the last build log is the retry's, and classes that log with
# download-fault.sh. Each check is then run against a copy with that property removed, which must fail.
#
#   sh .github/lint/retry-mark-test.sh
#
# The expressions match the workflow's text literally, so their dollar signs must not expand.
# shellcheck disable=SC2016
set -eu
here="$(cd "$(dirname "$0")/../.." && pwd)"
w="$(mktemp -d)"; trap 'rm -rf "$w"' EXIT
fail=0

step() { # step <workflow> <step name>: that step's lines
    awk -v n="      - name: $2" '$0 == n {f=1; print; next} f && /^      - / {f=0} f && /^      #/ {next} f' "$1"
}
M="Mark a retry that failed on a download"
check_only_after_failed_retry() { step "$1" "$M" | grep -qxF "        if: \${{ !cancelled() && steps.sources-retry.outcome == 'failure' }}"; }
check_follows_retry() { [ "$(grep -E '^      - ' "$1" | grep -F -A1 -- '- name: Build the source set (retry after a download fault)' | tail -n 1)" = "      - name: $M" ]; }
check_classes_retry_log() { s="$(step "$1" "$M")"; printf '%s\n' "$s" | grep -qF 'docker buildx history logs > "$RUNNER_TEMP/sources-attempt-2.log"' && printf '%s\n' "$s" | grep -qxF '          sh php-hardened/download-fault.sh "$RUNNER_TEMP/sources-attempt-2.log"'; }
check_no_stale_log() { step "$1" "$M" | grep -qF 'cmp -s "$RUNNER_TEMP/sources-attempt-1.log" "$RUNNER_TEMP/sources-attempt-2.log"'; }
check_not_ignored() { s="$(step "$1" "$M")"; [ -n "$s" ] && ! printf '%s\n' "$s" | grep -qE 'continue-on-error|\|\| true'; }

B="$here/.github/workflows/build.yml"
try() { if "$2" "$B"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
control() { # <name> <check> <sed expression>
    sed "$3" "$B" > "$w/build.yml"
    if cmp -s "$w/build.yml" "$B"; then echo "FAIL: control $1 changed nothing"; fail=1; return; fi
    if "$2" "$w/build.yml"; then echo "FAIL: control $1 still passes"; fail=1; else echo "ok: control $1"; fi
}
try "the mark runs only when the retry failed" check_only_after_failed_retry
try "the mark follows the retry directly" check_follows_retry
try "the mark classes the retry's own log" check_classes_retry_log
try "a log left over from the first attempt fails the mark" check_no_stale_log
try "the mark's failure is not ignored" check_not_ignored
control "marked without a failed retry" check_only_after_failed_retry "s/ \&\& steps.sources-retry.outcome == 'failure' }}/ }}/"
control "another step between the retry and the mark" check_follows_retry "s/^      - name: $M\$/      - name: Something else\n        run: true\n&/"
control "the first log classed again" check_classes_retry_log 's|download-fault.sh "$RUNNER_TEMP/sources-attempt-2.log"|download-fault.sh "$RUNNER_TEMP/sources-attempt-1.log"|'
control "no comparison with the first log" check_no_stale_log '/cmp -s "$RUNNER_TEMP\/sources-attempt-1.log"/s/cmp -s/false \&\& :/'
control "the mark always succeeds" check_not_ignored 's|download-fault.sh "$RUNNER_TEMP/sources-attempt-2.log"$|& \|\| true|'
[ "$fail" = 0 ] && echo "retry-mark: every check and control behaves as stated"
exit "$fail"
