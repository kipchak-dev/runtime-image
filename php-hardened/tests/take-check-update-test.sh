#!/bin/sh
# K-REG-6: take-check-update.sh keeps spc's answer when it is the answer. Each case states what must happen; each guard
# is then removed in turn (a negative control) and the case that depends on it must fail. The old test of
# after-compile.sh (discard the answer unless spc exits 0 and jq accepts the whole file) is included as a control that
# fails cases T2 and T3, so that the cases prove the change. No network, no spc.
#
#   sh php-hardened/tests/take-check-update-test.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fail=0
command -v jq > /dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v php > /dev/null || { echo "FAIL: php is required"; exit 1; }

printf '{"alpha":{"source":{"filename":"alpha-1.tar.gz"}},"beta":{"source":{"filename":"beta-2.tar.gz"}},"gamma":{"binary":{}}}' > "$W/lock.json"
GOOD='{
    "alpha": {"need-update": false, "unsupported": false, "old": "1", "new": "1"},
    "beta": {"need-update": true, "unsupported": false, "old": "2", "new": "3"}
}'
PARTIAL='{
    "alpha": {"need-update": false, "unsupported": false, "old": "1", "new": "1"}
}'
NONEW='{
    "alpha": {"need-update": false, "unsupported": false, "old": "1", "new": "1"},
    "beta": {"need-update": true, "unsupported": false, "old": "2"}
}'

NULLNEW='{
    "alpha": {"need-update": false, "unsupported": false, "old": "1", "new": "1"},
    "beta": {"need-update": false, "unsupported": false, "old": "2", "new": null}
}'
kept2() { jq -e '.alpha.old == "1" and .beta.new == null' "$W/out.json" > /dev/null 2>&1; }

# Every command of the script that could carry the token on its command line is wrapped, and its arguments are recorded.
mkdir -p "$W/bin"
for c in awk sed cut head tail grep jq mv rm cat; do
	real="$(command -v "$c")"
	printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/argv"\nexec "%s" "$@"\n' "$W" "$real" > "$W/bin/$c"
	chmod +x "$W/bin/$c"
done
take() { # take SCRIPT RAWTEXT STATUS: runs it; the result in $W/out.json, the log in $W/log
	printf '%s' "$2" > "$W/raw"; printf 'spc stderr line\n' > "$W/err"
	PATH="$W/bin:$PATH" GITHUB_TOKEN=tok-SECRET-123 sh "$1" "$W/raw" "$3" "$W/lock.json" "$W/out.json" "$W/err" > "$W/log" 2>&1
}
kept() { jq -e '.alpha.old == "1" and .beta.new == "3"' "$W/out.json" > /dev/null 2>&1; }
empty() { [ "$(jq -c . "$W/out.json" 2> /dev/null)" = "{}" ]; }
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

cases() { # cases SCRIPT
	S="$1"
	take "$S" "$GOOD" 0;                                 kept && ok "T1 a clean answer is kept"                          || bad "T1 a clean answer is kept"
	take "$S" "$GOOD" 1;                                 kept && ok "T2 a complete answer with exit status 1 is kept"    || bad "T2 a complete answer with exit status 1 is kept"
	take "$S" "$(printf 'Checking...\nnotice: x\n%s' "$GOOD")" 0; kept && ok "T3 text before the JSON is ignored" || bad "T3 text before the JSON is ignored"
	take "$S" "$(printf 'notice\n%s' "$GOOD")" 1;        kept && ok "T9 text before the JSON and exit status 1 together" || bad "T9 text before the JSON and exit status 1 together"
	take "$S" "nothing here" 3
	if empty && grep -q 'exit status 3' "$W/log" && grep -q 'nothing here' "$W/log"; then ok "T4 no JSON gives {} and the log names the exit status and the first lines"; else bad "T4 no JSON gives {} and the log names the exit status and the first lines"; fi
	take "$S" '{}' 0;                                    empty && ok "T5 an empty object gives {}"                       || bad "T5 an empty object gives {}"
	take "$S" "$PARTIAL" 0;                              empty && ok "T8 a partial object (a library missing) gives {}"  || bad "T8 a partial object (a library missing) gives {}"
	take "$S" "$NONEW" 0;                                empty && ok "T8b a library without \"new\" gives {}"            || bad "T8b a library without \"new\" gives {}"
	take "$S" "token tok-SECRET-123 in output" 1
	if ! grep -q 'tok-SECRET-123' "$W/log" && grep -q '\*\*\*' "$W/log"; then ok "T6 the token is masked in the log"; else bad "T6 the token is masked in the log"; fi
	# T11 (K-REG-8): a complete answer whose library has no result is kept, and the log names the count and shows spc's stderr.
	take "$S" "$NULLNEW" 75
	if kept2 && grep -q '1 of 2 libraries have no result' "$W/log" && grep -q 'spc stderr line' "$W/log"; then ok "T11 an answer with an empty result is kept, and the log names the count and spc's error"; else bad "T11 an answer with an empty result is kept, and the log names the count and spc's error"; fi
	if grep -q 'without a result: beta\.' "$W/log"; then ok "T11d the log names the library that has no result"; else bad "T11d the log names the library that has no result"; fi
	take "$S" "$GOOD" 0
	if ! grep -q 'have no result' "$W/log"; then ok "T11b a complete answer says nothing about empty results"; else bad "T11b a complete answer says nothing about empty results"; fi
	printf '%s' "$NULLNEW" > "$W/raw"; printf 'token tok-SECRET-123 refused\n' > "$W/err"
	GITHUB_TOKEN=tok-SECRET-123 sh "$S" "$W/raw" 75 "$W/lock.json" "$W/out.json" "$W/err" > "$W/log" 2>&1
	if grep -q 'refused' "$W/log" && ! grep -q 'tok-SECRET-123' "$W/log"; then ok "T11c spc's error is shown with the token masked"; else bad "T11c spc's error is shown with the token masked"; fi
	# T12 (K-REG-8): the log says how long the lookups took; over 300 s it shows spc's whole standard error (200 lines at most)
	# with the token masked, whatever the answer; at 300 s or less it shows none of it.
	slow() { # slow SCRIPT SECONDS: stderr of 250 lines, one of which holds the token; the answer is complete
		printf '%s' "$GOOD" > "$W/raw"
		{ i=1; while [ "$i" -le 250 ]; do echo "spc line $i"; i=$((i + 1)); done; echo 'token tok-SECRET-123 refused'; } > "$W/err"
		: > "$W/argv"
		PATH="$W/bin:$PATH" GITHUB_TOKEN=tok-SECRET-123 sh "$1" "$W/raw" 0 "$W/lock.json" "$W/out.json" "$W/err" "$2" > "$W/log" 2>&1
	}
	slow "$S" 1940
	if grep -q 'the lookups took 1940 s' "$W/log" && grep -q 'spc line 100$' "$W/log" && grep -q 'refused' "$W/log"; then ok "T12 over 300 s the log shows spc's standard error"; else bad "T12 over 300 s the log shows spc's standard error"; fi
	if ! grep -q 'tok-SECRET-123' "$W/log" && ! grep -q 'tok-SECRET-123' "$W/argv"; then ok "T12b the token is masked in that text and is on no command line"; else bad "T12b the token is masked in that text and is on no command line"; fi
	if ! grep -q 'spc line 1$' "$W/log" && ! grep -q 'spc line 51$' "$W/log" && grep -q 'spc line 52$' "$W/log" && grep -q '251 line(s) in all' "$W/log"; then ok "T12c at most the last 200 lines are shown, and the log says how many there were"; else bad "T12c at most the last 200 lines are shown, and the log says how many there were"; fi
	slow "$S" 300
	if grep -q 'the lookups took 300 s' "$W/log" && ! grep -q 'spc line' "$W/log"; then ok "T12d at 300 s or less spc's standard error is not shown for a complete answer"; else bad "T12d at 300 s or less spc's standard error is not shown for a complete answer"; fi
	# T13 (18 Dec 2026): spc printed nothing (it failed after 952 s). Some jq versions accept an empty file under -e, so the build
	# kept an EMPTY answer and the export proof stopped the job. A jq that accepts empty input stands in for those versions.
	mkdir -p "$W/jqbin"; real_jq="$(command -v jq)"
	printf '#!/bin/sh\nfor a in "$@"; do last="$a"; done\nif [ -f "$last" ] && [ ! -s "$last" ]; then exit 0; fi\nexec "%s" "$@"\n' "$real_jq" > "$W/jqbin/jq"; chmod +x "$W/jqbin/jq"
	: > "$W/raw"; printf '\xe2\x9c\x98 Download failed\n' > "$W/err"
	PATH="$W/jqbin:$PATH" sh "$S" "$W/raw" 75 "$W/lock.json" "$W/out.json" "$W/err" > "$W/log" 2>&1
	if [ "$(jq -c . "$W/out.json" 2> /dev/null)" = "{}" ] && grep -q 'no usable answer' "$W/log"; then ok "T13 an empty answer is not kept, even by a jq that accepts empty input"; else bad "T13 an empty answer is not kept, even by a jq that accepts empty input"; fi
	: > "$W/argv"; take "$S" "token tok-SECRET-123 in output" 1
	if [ -s "$W/argv" ] && ! grep -q 'tok-SECRET-123' "$W/argv"; then ok "T6b the token is on no command line"; else bad "T6b the token is on no command line"; fi
}

cases "$HERE/take-check-update.sh"

# T7: the report made from a kept answer holds real statuses, not "lookup failed"; control: from {} it is all "lookup failed".
mkdir -p "$W/dl" "$W/pkg"
report_statuses() { # report_statuses UPDATES_JSON_FILE: the statuses of the report, one per line
	php -n "$HERE/check-sources.php" report "$W/lock.json" "$1" "$W/dl" "$W/rep.json" "$W/pkg" "" > /dev/null 2>&1
	jq -r '.entries[].status' "$W/rep.json" 2> /dev/null | sort -u | paste -sd, -
}
take "$HERE/take-check-update.sh" "$GOOD" 1
s="$(report_statuses "$W/out.json")"
[ "$s" = "behind,current" ] && ok "T7 a report made from the kept answer reads current and behind" || bad "T7 report statuses '$s', expected behind,current"
echo '{}' > "$W/none.json"; s="$(report_statuses "$W/none.json")"
[ "$s" = "lookup failed" ] && ok "T7 control: from {} the report reads lookup failed" || bad "T7 control: from {} the report reads '$s'"
# T10: an offline rebuild is "not compared", with its reason, and never "lookup failed".
echo '{"__offline": true}' > "$W/off.json"; s="$(report_statuses "$W/off.json")"
r="$(jq -r '.entries[].reason' "$W/rep.json" 2> /dev/null | sort -u)"
{ [ "$s" = "no comparable version" ] && [ "$r" = "not compared: rebuilt offline from a source set" ]; } && ok "T10 an offline rebuild reads not compared, with its reason" || bad "T10 offline statuses '$s', reason '$r'"

# Negative controls: each guard removed in turn; the case that depends on it must then fail.
control() { # control NAME SED_EXPRESSION EXPECTED_FAILURE_TEXT
	sed "$2" "$HERE/take-check-update.sh" > "$W/mutant.sh"
	if cmp -s "$HERE/take-check-update.sh" "$W/mutant.sh"; then bad "control $1 changed nothing"; return; fi
	out="$(cases "$W/mutant.sh" 2>&1 || true)"
	if printf '%s' "$out" | grep -q -- "FAIL: $3"; then ok "control $1: the test catches it"; else bad "control $1: the test did not notice"; fi
}
control status_decides 's/^if \[ -n "\$wanted" \]/if [ "$STATUS" = 0 ] \&\& [ -n "$wanted" ]/' 'T2 '
control empty_kept 's#^\[ -s "\$OUT.try" \] || wanted=""#:#' 'T13 '
control whole_file 's#sed -n ./^{/,\$p. "\$RAW"#cat "$RAW"#' 'T3 '
control any_object 's/(\. as \$u | \$wanted | all(\. as \$k | (\$u\[\$k\] | type) == "object" and (\$u\[\$k\] | has("old") and has("new"))))/true/' 'T8 '
control no_empty_note 's/^\tif \[ "\${empty_new:-0}" != 0 \]; then/\tif false; then/' 'T11 '
control no_mask 's#| mask#| cat#' 'T6 '
control no_names 's#without a result: #without a result (names removed): #; s#join(", ")#join("")#' 'T11d '
control slow_mask_removed 's#^\t\t{ echo "--- standard error (\$(wc#\t\t{ echo "--- standard error ($(wc#; /standard error (\$(wc/,/| mask/ s#| mask#| cat#' 'T12b '
control no_slow_dump 's#-gt 300 \]#-gt 99999999 ]#' 'T12 '
control no_bound 's#tail -n 200 "\$ERRFILE"#cat "$ERRFILE"#' 'T12c '
control always_dump 's#-gt 300 \]#-ge 0 ]#' 'T12d '
control sed_mask 's#awk .BEGIN { t = ENVIRON\["GITHUB_TOKEN"\] }#sed -e "s\#${GITHUB_TOKEN:-x}\#***\#g" | awk '"'"'BEGIN { t = "" }#' 'T6b '

# Control for the whole change: the old test of after-compile.sh (kept only when spc exits 0 and jq accepts the file).
old() { printf '%s' "$1" > "$W/raw"; [ "$2" = 0 ] && jq -e . "$W/raw" > /dev/null 2>&1; }
old "$GOOD" 1 && bad "control old test: should discard exit status 1" || ok "control old test discards a complete answer with exit status 1 (T2 is what changed)"
old "$(printf 'notice\n%s' "$GOOD")" 0 && bad "control old test: should discard text before the JSON" || ok "control old test discards text before the JSON (T3 is what changed)"

if [ "$fail" -eq 0 ]; then echo "take-check-update: every case and control behaves as stated"; else exit 1; fi
