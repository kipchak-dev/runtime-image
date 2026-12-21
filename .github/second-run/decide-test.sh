#!/bin/sh
# T2 (K-REG-1, amendment 3): decide.sh on canned GitHub answers and a fixed clock. The jobs are those of the failed
# weekly run 46433200533 of 30 November 2026 as GitHub recorded them (testdata/), with each binary job changed to what
# it records now: the retry made, failed, and marked as a download fault. That run is due; each condition broken in
# turn is not, and an unreadable answer fails. The control is a decision that ignores the mark. No network.
#
#   sh .github/second-run/decide-test.sh
#
# The jq programs' dollar signs must not expand.
# shellcheck disable=SC2016
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fail=0
ID=46433200533
RUNS='repos_kipchak-dev_runtime-image_actions_workflows_build.yml_runs_branch_master_per_page_50'
JOBS="repos_kipchak-dev_runtime-image_actions_runs_${ID}_jobs_filter_latest_per_page_100"
# Tuesday 1 December 2026, 03:17 UTC.
TUE=$(date -u -d '2026-12-01T03:17:00Z' +%s)

jq '(.jobs[] | select(.name | startswith("binary "))) |= (.steps |= ([.[]
	| if .name == "Decide whether to retry the source set" then .conclusion = "success" else . end
	| select(.name != "Build the source set (retry after a download fault)")]
	+ [{name: "Build the source set (retry after a download fault)", conclusion: "failure"},
	   {name: "Mark a retry that failed on a download", conclusion: "success"}]))' \
	"$HERE/testdata/jobs-$ID.json" > "$W/due.json" || { echo "FAIL: could not prepare the recorded jobs"; exit 1; }
# The complete jobs were added after that run (K-REG-5). As run 50783646952 of 21 December 2026 recorded them: the line
# with the failed binary job fails at the complete action, the other line succeeds.
jq 'def complete($line; $c): {name: "complete \($line)", conclusion: $c, steps: [{name: "Set up job", conclusion: "success"},
	   {name: "Run ./.github/actions/complete", conclusion: $c}, {name: "Complete job", conclusion: "success"}]};
	([.jobs[] | select(.conclusion == "failure" and (.name | startswith("binary "))) | .name | split(" ")[1]] | unique) as $bad
	| .jobs += [("8.4", "8.5") as $l | complete($l; if ($bad | index([$l])) then "failure" else "success" end)]
	| .total_count = (.jobs | length)' "$W/due.json" > "$W/complete.json" && mv "$W/complete.json" "$W/due.json" \
	|| { echo "FAIL: could not add the complete jobs"; exit 1; }

run_json() { # run_json ID EVENT STATUS CONCLUSION CREATED_AT [TITLE]
	jq -cn --argjson id "$1" --arg e "$2" --arg s "$3" --arg c "$4" --arg at "$5" --arg t "${6:-build}" \
		'{id: $id, event: $e, status: $s, conclusion: (if $c == "" then null else $c end), created_at: $at, display_title: $t, head_branch: "master"}'
}
MONDAY="$(run_json $ID schedule completed failure 2026-11-30T13:54:35Z)"
LASTWEEK="$(run_json 45 schedule completed success 2026-11-23T03:17:00Z)"
runs() { rm -rf "$W/api"; mkdir -p "$W/api"; printf '{"workflow_runs":[%s]}' "$(IFS=,; echo "$*")" > "$W/api/$RUNS"; cp "$W/due.json" "$W/api/$JOBS"; }
jobs() { jq "$1" "$W/due.json" > "$W/api/$JOBS"; if cmp -s "$W/api/$JOBS" "$W/due.json"; then echo "FAIL: the change '$1' changed nothing"; fail=1; fi; }
decide() { # decide START [SCRIPT]
	rm -f "$W/api/started"
	NOW="${AT:-$TUE}" API_DIR="$W/api" REPO=kipchak-dev/runtime-image START="$1" sh "${2:-${SCRIPT:-$HERE/decide.sh}}" > "$W/log" 2>&1; rc=$?
}
started() { cat "$W/api/started" 2> /dev/null; }
due() { # due NAME
	decide true
	if [ "$rc" = 0 ] && [ "$(started)" = "{\"ref\":\"master\",\"inputs\":{\"second_run_of\":\"$ID\"}}" ]; then echo "ok: $1: started once, naming $ID"
	else echo "FAIL: $1: expected one second run of $ID"; sed 's/^/    /' "$W/log"; fail=1; fi
}
not_due() { # not_due NAME PATTERN
	decide true
	if [ "$rc" = 0 ] && [ -z "$(started)" ] && grep -q 'not due' "$W/log" && grep -qF -- "$2" "$W/log"; then echo "ok: not due: $1"
	else echo "FAIL: not due: $1 (expected '$2')"; sed 's/^/    /' "$W/log"; fail=1; fi
}
unreadable() { # unreadable NAME
	decide true
	if [ "$rc" != 0 ] && [ -z "$(started)" ] && grep -q 'Nothing is started' "$W/log"; then echo "ok: fails closed: $1"
	else echo "FAIL: fails closed: $1"; sed 's/^/    /' "$W/log"; fail=1; fi
}
B='(.jobs[] | select(.name == "binary 8.4 amd64"))'

cases() {
	runs "$MONDAY" "$LASTWEEK"; due "the 30 November run, its retries marked"
	runs "$MONDAY"; decide false
	if [ "$rc" = 0 ] && [ -z "$(started)" ] && grep -q "due: run $ID" "$W/log"; then echo "ok: without START the decision is only printed"
	else echo "FAIL: without START"; fail=1; fi
	# The job list as GitHub recorded it, before there was a mark.
	runs "$MONDAY"; cp "$HERE/testdata/jobs-$ID.json" "$W/api/$JOBS"; not_due "the run as recorded, with no mark" "binary 8.4 amd64"

	runs "$MONDAY"; jobs "$B.steps |= map(if .name == \"Mark a retry that failed on a download\" then .conclusion = \"failure\" else . end)"
	not_due "one retry that failed on a check" "binary 8.4 amd64 failed at"
	runs "$MONDAY"; jobs "$B.steps |= map(select(.name != \"Mark a retry that failed on a download\"))"
	not_due "one binary job without a mark" "binary 8.4 amd64: the retry is not marked"
	runs "$MONDAY"; jobs "$B.steps |= map(if .name == \"Mark a retry that failed on a download\" then .conclusion = \"skipped\" else . end)"
	not_due "one binary job whose mark was skipped" "binary 8.4 amd64: the retry is not marked"
	runs "$MONDAY"; jobs "$B.steps += [{name: \"Copy out this week's downloads\", conclusion: \"failure\"}]"
	not_due "another step failed in a binary job" "binary 8.4 amd64 failed at"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name == "build 8.5 amd64")).steps |= map(if .name == "Build" then .conclusion = "failure" else . end)'
	not_due "a knock-on job failing at another step" "build 8.5 amd64 failed at"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name | startswith("binary 8.5 "))) |= (.conclusion = "success" | .steps |= map(.conclusion = "success"))'
	not_due "knock-on jobs of a PHP line whose binary jobs all succeeded" "no binary job of its PHP line did"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name == "complete 8.4")).steps |= map(if .name == "Set up job" then .conclusion = "failure" else . end)'
	not_due "a complete job failing at another step" "complete 8.4 failed at"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name | startswith("binary 8.5 "))) |= (.conclusion = "success" | .steps |= map(.conclusion = "success"))
		| (.jobs[] | select(.name | test("^(index|build|alpine) 8[.]5 "))).conclusion = "success"
		| (.jobs[] | select(.name == "complete 8.5")) |= (.conclusion = "failure" | .steps |= map(if .name == "Run ./.github/actions/complete" then .conclusion = "failure" else . end))'
	not_due "a complete job failing with no failed binary job of its line" "complete 8.5 failed, and no binary job"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name == "resolve")).conclusion = "failure"'
	not_due "the resolve job failed" "resolve failed"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name == "index 8.4 build")).conclusion = "cancelled"'
	not_due "a cancelled job" "index 8.4 build is cancelled"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name == "index 8.4 build")).conclusion = "timed_out"'
	not_due "a job that timed out" "index 8.4 build is timed_out"
	runs "$MONDAY"; jobs '(.jobs[] | select(.name | startswith("binary "))) |= (.conclusion = "success" | .steps |= map(.conclusion = "success"))'
	not_due "no binary job failed" "no binary job failed"

	runs "$(run_json $ID schedule completed success 2026-11-30T13:54:35Z)"; not_due "Monday succeeded" "not a completed failure"
	runs "$(run_json $ID schedule completed cancelled 2026-11-30T13:54:35Z)"; not_due "Monday cancelled" "not a completed failure"
	runs "$(run_json $ID schedule in_progress "" 2026-11-30T13:54:35Z)"; not_due "Monday still running" "not a completed failure"
	runs "$LASTWEEK"; not_due "no scheduled run this week" "0 scheduled runs"
	runs "$(run_json 47 workflow_dispatch completed success 2026-11-30T20:00:00Z)" "$MONDAY"; not_due "a later success" "has succeeded since Monday"
	runs "$(run_json 48 workflow_dispatch completed failure 2026-12-01T03:20:00Z "build (second run of $ID)")" "$MONDAY"
	not_due "a second run that failed exists: no third run" "exists already"
	runs "$(run_json 48 workflow_dispatch queued "" 2026-12-01T03:20:00Z "build (second run of $ID)")" "$MONDAY"
	not_due "a second run is queued" "exists already"

	runs "$MONDAY"; rm "$W/api/$RUNS"; unreadable "the runs cannot be read"
	runs "$MONDAY"; echo '{"message":"Bad credentials"}' > "$W/api/$RUNS"; unreadable "the runs answer is an error"
	runs '{"id":1,"head_branch":"master","created_at":"2026-11-30T13:54:35Z"}'; unreadable "a run without its fields"
	runs "$MONDAY"; rm "$W/api/$JOBS"; unreadable "the jobs cannot be read"
	runs "$MONDAY"; echo '{"total_count":0,"jobs":[]}' > "$W/api/$JOBS"; unreadable "an empty job list"
	runs "$MONDAY"; jobs '.total_count = 200'; unreadable "a job list cut short"
	runs "$MONDAY"; jobs 'del(.jobs[3].steps)'; unreadable "a job without its steps"
}

# The calls to GitHub themselves, with a stand-in for curl that records its arguments and standard input and answers
# from the same files: the token is never an argument, and a second run is a POST to build.yml's dispatches.
mkdir -p "$W/bin"
cat > "$W/bin/curl" <<'CURL'
#!/bin/sh
printf '%s\n' "$*" >> "$CALLS/args"
cat >> "$CALLS/stdin"
for url in "$@"; do :; done
case "$url" in */dispatches) exit "${DISPATCH_STATUS:-0}" ;; esac
cat "$CALLS/api/$(printf '%s' "${url#https://api.github.com/}" | tr '/?=&' '____')"
CURL
chmod +x "$W/bin/curl"
TOKEN=test-token-not-real
live() { # live [SCRIPT]
	rm -f "$W/args" "$W/stdin"
	env -u API_DIR PATH="$W/bin:$PATH" CALLS="$W" NOW="$TUE" REPO=kipchak-dev/runtime-image GITHUB_TOKEN="$TOKEN" START=true \
		sh "${1:-$HERE/decide.sh}" > "$W/log" 2>&1; rc=$?
}
check_live() { # check_live: the last live call started the second run and kept the token off curl's arguments
	[ "$rc" = 0 ] && ! grep -qF "$TOKEN" "$W/args" && [ "$(grep -c "^Authorization: Bearer $TOKEN\$" "$W/stdin")" = 3 ] \
		&& grep -qF -- "-X POST -d {\"ref\":\"master\",\"inputs\":{\"second_run_of\":\"$ID\"}} https://api.github.com/repos/kipchak-dev/runtime-image/actions/workflows/build.yml/dispatches" "$W/args"
}
runs "$MONDAY"; live
if check_live; then echo "ok: the live calls: two reads and one start, the token on standard input only"
else echo "FAIL: the live calls"; sed 's/^/    /' "$W/log"; fail=1; fi
runs "$MONDAY"; DISPATCH_STATUS=22; export DISPATCH_STATUS; live; unset DISPATCH_STATUS
if [ "$rc" != 0 ] && grep -q 'did not accept' "$W/log"; then echo "ok: fails closed: GitHub refuses the start"
else echo "FAIL: a refused start passed"; fail=1; fi
sed 's/-H @- \\$/-H "Authorization: Bearer $GITHUB_TOKEN" \\/' "$HERE/decide.sh" > "$W/argv.sh"
runs "$MONDAY"; live "$W/argv.sh"
if cmp -s "$W/argv.sh" "$HERE/decide.sh" || check_live; then echo "FAIL: control: a token passed as an argument is not caught"; fail=1
else echo "ok: control: a token passed as an argument is caught"; fi

cases
echo "--- control: a decision that ignores the mark"
sed 's/\[.steps\[\] | select(.name == "Mark a retry that failed on a download" and .conclusion == "success")\] | length) != 1/false)/' \
	"$HERE/decide.sh" > "$W/no-mark.sh"
if cmp -s "$W/no-mark.sh" "$HERE/decide.sh"; then echo "FAIL: control: could not make the faulty decision"; fail=1; fi
before="$fail"; fail=0
SCRIPT="$W/no-mark.sh"; cases > "$W/control.out" 2>&1; SCRIPT=
if [ "$fail" -ne 0 ] && grep -q 'FAIL: not due: one binary job without a mark' "$W/control.out"; then
	echo "ok: control: a decision that ignores the mark is caught"; fail="$before"
else echo "FAIL: control: a decision that ignores the mark passed"; fail=1; fi

[ "$fail" -eq 0 ] && echo "second-run decide: every case behaves as stated"
exit "$fail"
