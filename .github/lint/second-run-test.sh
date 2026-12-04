#!/bin/sh
# T3 (K-REG-1, amendment 3): second-run.yml holds actions: write and no other write permission, runs on Tuesday's
# schedule and by hand only, starts a run only on the schedule, and agrees with build.yml on the title and the input of
# a second run. Each check is then run against a copy with that property removed, which must fail; a pull_request
# trigger added to a copy must fail triggers.sh.
#
#   sh .github/lint/second-run-test.sh
#
# The expressions match the workflows' text literally, so their dollar signs must not expand.
# shellcheck disable=SC2016
set -eu
here="$(cd "$(dirname "$0")/../.." && pwd)"
w="$(mktemp -d)"; trap 'rm -rf "$w"' EXIT
fail=0
S="$here/.github/workflows/second-run.yml"; B="$here/.github/workflows/build.yml"; D="$here/.github/second-run/decide.sh"

block() { awk -v k="$2:" '$0 == k {f=1; next} f && /^[^[:space:]#]/ {f=0} f && !/^[[:space:]]*(#|$)/' "$1"; }
check_permissions() { [ "$(block "$1" permissions)" = "  contents: read
  actions: write" ] && [ "$(grep -v '^[[:space:]]*#' "$1" | grep -cE ':[[:space:]]*write')" = 1 ] && ! grep -qE '^[[:space:]]+permissions:|write-all' "$1"; }
check_triggers() { [ "$(block "$1" on)" = '  schedule:
    - cron: "17 3 * * 2"
  workflow_dispatch:' ]; }
check_starts_on_schedule_only() { grep -qxF "          START: \${{ github.event_name == 'schedule' }}" "$1" && [ "$(grep -c 'START:' "$1")" = 1 ]; }
check_runs_decision() { grep -qxF '        run: sh .github/second-run/decide.sh' "$1"; }
check_title() { # <build.yml>: the title build.yml gives a second run is the one decide.sh looks for
    grep -qxF "run-name: \${{ inputs.second_run_of && format('build (second run of {0})', inputs.second_run_of) || '' }}" "$1" \
        && grep -qF '"build (second run of $id)"' "$D"
}
check_input() { grep -qxF '      second_run_of:' "$1" && grep -qF 'inputs: {second_run_of: $id}' "$D"; }

try() { if "$2" "$3"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
control() { # <name> <check> <file> <sed expression>
    sed "$4" "$3" > "$w/copy.yml"
    if cmp -s "$w/copy.yml" "$3"; then echo "FAIL: control $1 changed nothing"; fail=1; return; fi
    if "$2" "$w/copy.yml"; then echo "FAIL: control $1 still passes"; fail=1; else echo "ok: control $1"; fi
}
try "actions: write is the only write permission" check_permissions "$S"
try "Tuesday's schedule and a hand-start are the only triggers" check_triggers "$S"
try "a run is started on the schedule only" check_starts_on_schedule_only "$S"
try "the workflow runs the tested decision" check_runs_decision "$S"
try "build.yml titles a second run as the decision looks for it" check_title "$B"
try "build.yml takes the input the decision sends" check_input "$B"
control "a second write permission" check_permissions "$S" 's/^  actions: write$/  actions: write\n  packages: write/'
control "a job's own permissions" check_permissions "$S" 's/^    timeout-minutes: 10$/&\n    permissions:\n      contents: read/'
control "a push trigger" check_triggers "$S" 's/^  workflow_dispatch:$/&\n  push:/'
control "a hand-start that starts a run" check_starts_on_schedule_only "$S" "s/START: .*/START: true/"
control "another script" check_runs_decision "$S" 's|run: sh .github/second-run/decide.sh|run: true|'
control "another title" check_title "$B" 's/second run of {0}/repeat of {0}/'
control "no input" check_input "$B" '/^      second_run_of:$/d'
rm -rf "$w/wf"; cp -R "$here/.github/workflows" "$w/wf"
sed -i 's/^  workflow_dispatch:$/&\n  pull_request:/' "$w/wf/second-run.yml"
if cmp -s "$w/wf/second-run.yml" "$S"; then echo "FAIL: control pull_request changed nothing"; fail=1
elif sh "$here/.github/lint/triggers.sh" "$w/wf" > /dev/null 2>&1; then echo "FAIL: control: second-run.yml on pull_request passes triggers.sh"; fail=1
else echo "ok: control: second-run.yml on pull_request fails triggers.sh"; fi
[ "$fail" = 0 ] && echo "second-run: every check and control behaves as stated"
exit "$fail"
