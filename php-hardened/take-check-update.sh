#!/bin/sh
# Takes the answer of `spc check-update --json` for the sources report (K-REG-6). The old test in after-compile.sh
# threw the answer away when spc's exit status was not 0 or when jq refused the whole file, and then every library in
# the report read "lookup failed": the six-month check compared nothing. This keeps the answer whenever it IS the answer:
#
#   take-check-update.sh RAW SPC_STATUS LOCK OUT [ERRFILE [SECONDS]]
#
#   RAW         spc's standard output, as it was captured
#   SPC_STATUS  spc's exit status (recorded in the log, never trusted to decide)
#   LOCK        sources.lock.json: the libraries that have a source
#   OUT         the file written: the answer's JSON object, or {} when no such object exists
#   ERRFILE     spc's standard error, for the log (optional)
#   SECONDS     how long the lookups took (optional). The log says so; over 300 seconds it also shows spc's whole standard
#               error, up to its last 200 lines, token masked, whatever the answer (K-REG-8: a lookup step that took 1940
#               seconds left no text that says why).
#
# The answer is the JSON object that starts at the first line beginning with "{" in RAW, and that names every library
# of LOCK that has a source, each as an object with "old" and "new". Anything less (no object, a partial object, an
# empty one) is a failed lookup: OUT is {} and the log says why. The first lines of what spc printed are shown only when
# something is wrong, with the token (GITHUB_TOKEN) masked without the token ever being on a command line. Exit status 0 always: a failed lookup is not a failed build,
# it is a report that says so, which the guard (library-watch) alerts on.
set -u
RAW="${1:?RAW}"; STATUS="${2:?SPC_STATUS}"; LOCK="${3:?LOCK}"; OUT="${4:?OUT}"; ERRFILE="${5:-/dev/null}"; SECONDS_TAKEN="${6:-}"

# The token is read from the environment by awk and never put on a command line (a process list shows arguments).
mask() {
	awk 'BEGIN { t = ENVIRON["GITHUB_TOKEN"] }
		{ line = $0; while (t != "" && (i = index(line, t)) > 0) { line = substr(line, 1, i - 1) "***" substr(line, i + length(t)) }
		  print substr(line, 1, 300) }'
}
note() { echo "take-check-update: $1"; }
# K-REG-8: how long the lookups took, and when that was long, everything spc wrote to its standard error (at most 200 lines).
slow_note() {
	case "$SECONDS_TAKEN" in ''|*[!0-9]*) return 0 ;; esac
	note "the lookups took ${SECONDS_TAKEN} s."
	if [ "$SECONDS_TAKEN" -gt 300 ]; then
		note "that is more than 300 s: spc's standard error follows, the last 200 lines at most."
		{ echo "--- standard error ($(wc -l < "$ERRFILE" 2>/dev/null || echo 0) line(s) in all)"; tail -n 200 "$ERRFILE" 2>/dev/null; } | mask
	fi
}
slow_note

lines_before="$(grep -n '^{' "$RAW" 2>/dev/null | head -n 1 | cut -d: -f1)"
if [ -n "$lines_before" ]; then
	lines_before=$((lines_before - 1))
	sed -n '/^{/,$p' "$RAW" > "$OUT.try"
else
	: > "$OUT.try"
fi

wanted="$(jq -c '[to_entries[] | select(.value.source != null) | .key]' "$LOCK" 2>/dev/null || true)"
# An empty file is no answer: jq -e accepts empty input in some versions, and an empty answer then passed as the answer.
[ -s "$OUT.try" ] || wanted=""
if [ -n "$wanted" ] && [ "$wanted" != "[]" ] && jq -e --argjson wanted "$wanted" '
		type == "object" and ($wanted | length) > 0
		and (. as $u | $wanted | all(. as $k | ($u[$k] | type) == "object" and ($u[$k] | has("old") and has("new"))))' \
		"$OUT.try" > /dev/null 2>&1; then
	mv "$OUT.try" "$OUT"
	if [ "$STATUS" != 0 ] || [ "${lines_before:-0}" != 0 ]; then
		note "kept spc's answer (exit status $STATUS, ${lines_before:-0} line(s) before the JSON)."
	fi
	# K-REG-8: an answer can be complete in form and still hold no result for a library ("new" null or empty, which the
	# report reads as "lookup failed"). Then the log names how many, and shows spc's own last lines of standard error, so
	# that the reason is in the log and not lost. The token is masked as for any other output.
	empty_new="$(jq -r --argjson wanted "$wanted" '[$wanted[] as $k | select(.[$k].new == null or .[$k].new == "") | $k] | length' "$OUT" 2>/dev/null || echo 0)"
	if [ "${empty_new:-0}" != 0 ]; then
		note "${empty_new} of $(printf '%s' "$wanted" | jq 'length') libraries have no result in spc's answer (exit status $STATUS)."
		note "without a result: $(jq -r --argjson wanted "$wanted" '[$wanted[] as $k | select(.[$k].new == null or .[$k].new == "") | $k] | join(", ")' "$OUT" 2>/dev/null)."
		{ echo '--- standard error (last 5 lines)'; tail -n 5 "$ERRFILE" 2>/dev/null; } | mask
	fi
	exit 0
fi

note "no usable answer from spc check-update, so every lookup will read as failed (exit status $STATUS, ${lines_before:-none} line(s) before a JSON object)."
note "wanted: every library of the lock that has a source, each with old and new."
{ echo '--- standard error (last 5 lines)'; tail -n 5 "$ERRFILE" 2>/dev/null; echo '--- standard output (first 5 lines)'; head -n 5 "$RAW" 2>/dev/null; } | mask
echo '{}' > "$OUT"
rm -f "$OUT.try"
exit 0
