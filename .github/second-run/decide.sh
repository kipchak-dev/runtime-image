#!/bin/sh
# Starts the weekly build of the Kipchak Runtime Image once more, the next day, when it failed only because a download
# failed (K-REG-1, amendment 3). Run by .github/workflows/second-run.yml. A second run is due only when all of these
# hold:
#   - this week's scheduled run of build.yml on master (since Monday 03:17 UTC) has completed and failed;
#   - no build on master created since then has succeeded, and no second run of that run exists;
#   - in the run's latest attempt, at least one binary job failed, and each failed binary job failed at the source-set
#     retry alone, with that retry marked as a download fault;
#   - every other failed job is a knock-on of a failed binary job of the same PHP line: an index job failing at the
#     index action, a build or alpine job failing where it looks for the runtime index, or the complete job failing at the
#     complete action, which refuses to tag a line whose four builds are not all there;
#   - every other job succeeded or was skipped: none was cancelled or timed out.
# A second run is started by hand-start, so it is never the scheduled run considered here: there is no third run.
# An answer from GitHub that cannot be read fails this script, and nothing is started.
#
#   GITHUB_TOKEN=... REPO=owner/name START=true|false sh .github/second-run/decide.sh
# Without START=true it only prints its decision. Tests set NOW (seconds since the epoch) and API_DIR (canned answers).
set -eu
REPO="${REPO:?REPO must name the repository}"
START="${START:-false}"
now="${NOW:-$(date -u +%s)}"

gh_curl() { # gh_curl ARGS...: curl with the run's token, which reaches it on standard input, never as an argument
	printf 'Authorization: Bearer %s\n' "${GITHUB_TOKEN:?}" | curl -fsS --max-time 60 -H @- \
		-H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' "$@"
}
api() { # api PATH: GitHub's answer for PATH
	if [ -n "${API_DIR:-}" ]; then
		cat "$API_DIR/$(printf '%s' "$1" | tr '/?=&' '____')"
		return
	fi
	gh_curl "https://api.github.com/$1"
}
start() { # start RUN_ID: starts build.yml on master, naming the run it repeats
	body="$(jq -cn --arg id "$1" '{ref: "master", inputs: {second_run_of: $id}}')"
	if [ -n "${API_DIR:-}" ]; then
		printf '%s\n' "$body" >> "$API_DIR/started"
		return
	fi
	gh_curl -X POST -d "$body" "https://api.github.com/repos/$REPO/actions/workflows/build.yml/dispatches"
}
stop() { echo "second-run: $1 Nothing is started." >&2; exit 1; }
not_due() { echo "second-run: not due: $1"; exit 0; }

monday="$(jq -n --argjson now "$now" '
	($now | gmtime | .[6]) as $wday
	| ($now - ($now % 86400) - ((($wday + 6) % 7) * 86400) + 3 * 3600 + 17 * 60) as $m
	| if $m > $now then $m - 7 * 86400 else $m end')"

runs="$(api "repos/$REPO/actions/workflows/build.yml/runs?branch=master&per_page=50")" \
	|| stop "could not read the build runs from GitHub."
# This week's runs on master, newest first. An answer without the fields read here is not readable.
week="$(printf '%s' "$runs" | jq -ce --argjson m "$monday" '
	if (.workflow_runs | type) != "array" then error("no runs") else . end
	| [.workflow_runs[]
	   | if (.id | type) != "number" or (.event | type) != "string" or (.status | type) != "string" or (.display_title | type) != "string"
	     then error("a run lacks a field") else . end
	   | select(.head_branch == "master") | select((.created_at | fromdateiso8601) >= $m)]' 2> /dev/null)" \
	|| stop "GitHub's list of build runs is not readable."

scheduled="$(printf '%s' "$week" | jq -c '[.[] | select(.event == "schedule")]')"
count="$(printf '%s' "$scheduled" | jq 'length')"
[ "$count" = 1 ] || not_due "$count scheduled runs on master since Monday's schedule, where one is expected."
id="$(printf '%s' "$scheduled" | jq -r '.[0].id')"
state="$(printf '%s' "$scheduled" | jq -r '.[0] | "\(.status) \(.conclusion)"')"
[ "$state" = "completed failure" ] || not_due "the scheduled run $id is '$state', not a completed failure."
[ "$(printf '%s' "$week" | jq '[.[] | select(.conclusion == "success")] | length')" = 0 ] \
	|| not_due "a build on master has succeeded since Monday."
[ "$(printf '%s' "$week" | jq --arg t "build (second run of $id)" '[.[] | select(.display_title == $t)] | length')" = 0 ] \
	|| not_due "a second run of $id exists already."

jobs="$(api "repos/$REPO/actions/runs/$id/jobs?filter=latest&per_page=100")" || stop "could not read the jobs of run $id."
# One line for each reason against a second run; no line at all when it is due.
against="$(printf '%s' "$jobs" | jq -re --arg find "Find this run's runtime index" '
	def failed_steps: [.steps[] | select(.conclusion != "success" and .conclusion != "skipped") | .name];
	def line: (.name | capture("^(binary|index|build|alpine|complete) (?<line>[0-9]+\\.[0-9]+)( |$)") | .line);
	if (.jobs | type) != "array" or (.jobs | length) == 0 or .total_count != (.jobs | length)
	   or ([.jobs[] | select((.name | type) != "string" or (.steps | type) != "array")] | length) > 0
	then error("not the whole job list") else .jobs end
	| [.[] | select(.conclusion == "failure")] as $failed
	| [$failed[] | select(.name | test("^binary [0-9]+\\.[0-9]+ (amd64|arm64)$"))] as $binary
	| [$binary[] | line] as $lines
	| [ (.[] | select(.conclusion as $c | ["success", "failure", "skipped"] | index([$c]) | not) | "\(.name) is \(.conclusion)"),
	    (if ($binary | length) == 0 then "no binary job failed" else empty end),
	    ($binary[]
	     | if failed_steps != ["Build the source set (retry after a download fault)"] then "\(.name) failed at: \(failed_steps | join(", "))"
	       elif ([.steps[] | select(.name == "Mark a retry that failed on a download" and .conclusion == "success")] | length) != 1
	       then "\(.name): the retry is not marked as a download fault"
	       else empty end),
	    ($failed[]
	     | select(.name | test("^binary [0-9]+\\.[0-9]+ (amd64|arm64)$") | not)
	     | (if .name | test("^index [0-9]+\\.[0-9]+ (sources|runtime|build|alpine)$") then ["Run ./.github/actions/index"]
	        elif .name | test("^(build|alpine) [0-9]+\\.[0-9]+ (amd64|arm64)$") then [$find]
	        elif .name | test("^complete [0-9]+\\.[0-9]+$") then ["Run ./.github/actions/complete"]
        else null end) as $knock_on
	     | if $knock_on == null then "\(.name) failed"
	       elif failed_steps != $knock_on then "\(.name) failed at: \(failed_steps | join(", "))"
	       elif (line as $l | $lines | index([$l])) == null then "\(.name) failed, and no binary job of its PHP line did"
	       else empty end)
	  ]
	| join("\n")' 2> /dev/null)" || stop "GitHub's list of the jobs of run $id is not readable."
[ -z "$against" ] || not_due "run $id did not fail on downloads alone:
$against"

if [ "$START" != true ]; then
	echo "second-run: due: run $id failed on downloads alone. This run only prints the decision; nothing is started."
	exit 0
fi
start "$id" || stop "GitHub did not accept the start of a second run of $id."
echo "second-run: started a second run of $id"
