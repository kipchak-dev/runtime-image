#!/bin/sh
# K-REG-8, amendment 2, step A0: one lookup per job. lookup-or-reuse.sh makes no lookup when the source set build's answer is
# there, and looks up as before when it is not. A stand-in for spc records every call. Each guard is then removed in turn
# (a negative control) and the case that depends on it must fail. No network, no spc.
#
#   sh php-hardened/tests/lookup-or-reuse-test.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fail=0
command -v jq > /dev/null || { echo "FAIL: jq is required"; exit 1; }
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

printf '{"alpha":{"source":{"filename":"alpha-1.tar.gz"}},"beta":{"source":{"filename":"beta-2.tar.gz"}}}' > "$W/lock.json"
GOOD='{"alpha": {"old": "1", "new": "1"}, "beta": {"old": "2", "new": "3"}}'
# The stand-in for spc: records that it was called, and answers.
printf '#!/bin/sh\necho called >> "%s/spc-calls"\nprintf "%%s" '"'"'%s'"'"'\n' "$W" "$GOOD" > "$W/spc"
chmod +x "$W/spc"

run() { # run SCRIPT SEEDDIR: the log in $W/log, the answer in $W/out.json, the calls in $W/spc-calls
	: > "$W/spc-calls"; rm -f "$W/out.json"
	LOOKUP_PAUSE=0 LOOKUP_WORK="$W" SPC="$W/spc" RATE_NOTE=true TAKE="sh $HERE/take-check-update.sh" GITHUB_TOKEN=tok-SECRET-123 \
		sh "$1" "$2" "$W/out.json" "$W/lock.json" "alpha,beta" > "$W/log" 2>&1
}
printf '#!/bin/sh\necho "$1" >> "%s/probe-calls"\n' "$W" > "$W/probe"; chmod +x "$W/probe"
printf '#!/bin/sh\necho "Download failed: Failed to get GitHub latest release for x/y from https://api.github.com/repos/x/y/releases/latest" >&2\nexit 75\n' > "$W/spc-fail"; chmod +x "$W/spc-fail"
printf '#!/bin/sh\nexit 75\n' > "$W/spc-fail-quiet"; chmod +x "$W/spc-fail-quiet"
printf '#!/bin/sh\nprintf "%%s" '"'"'{"alpha": {"old": "1", "new": "1"}, "beta": {"old": "2", "new": ""}}'"'"'\n' > "$W/spc-gap"; chmod +x "$W/spc-gap"
printf '#!/bin/sh\necho "notice: asked https://api.github.com/repos/x/y/releases/latest" >&2\nprintf "%%s" '"'"'%s'"'"'\n' "$GOOD" > "$W/spc-noisy"; chmod +x "$W/spc-noisy"
printf '#!/bin/sh\nn=$(cat "%s/n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "%s/n"; echo called >> "%s/spc-calls"\nif [ "$n" -lt 3 ]; then echo "Download failed: Failed to get GitHub release API info for x/y from https://api.github.com/repos/x/y/releases" >&2; exit 75; fi\nprintf "%%s" '"'"'%s'"'"'\n' "$W" "$W" "$W" "$GOOD" > "$W/spc-flaky"; chmod +x "$W/spc-flaky"
printf '#!/bin/sh\necho called >> "%s/spc-calls"\necho "Download failed: Failed to get GitHub latest release for x/y from https://api.github.com/repos/x/y/releases/latest" >&2\nexit 75\n' "$W" > "$W/spc-fail-counted"; chmod +x "$W/spc-fail-counted"
printf '#!/bin/sh\necho "$1" >> "%s/dl-calls"\n' "$W" > "$W/dlprobe"; chmod +x "$W/dlprobe"
dlcalls() { if [ -f "$W/dl-calls" ]; then wc -l < "$W/dl-calls" | tr -d ' '; else echo 0; fi; }
probes() { if [ -f "$W/probe-calls" ]; then wc -l < "$W/probe-calls" | tr -d ' '; else echo 0; fi; }
runp() { # runp SCRIPT SPC: the lookup with a stand-in probe
	: > "$W/spc-calls"; rm -f "$W/out.json" "$W/probe-calls" "$W/dl-calls"
	LOOKUP_PAUSE=0 LOOKUP_WORK="$W" SPC="$2" RATE_NOTE=true PROBE="$W/probe" DLPROBE="$W/dlprobe" TAKE="sh $HERE/take-check-update.sh" GITHUB_TOKEN=tok-SECRET-123 \
		sh "$1" "$W/seed-none" "$W/out.json" "$W/lock.json" "alpha,beta" > "$W/log" 2>&1
}
printf '#!/bin/sh\necho "download-probe: gmp x status=error: curl: (60) SSL certificate problem"\n' > "$W/dlprobe-cert"; chmod +x "$W/dlprobe-cert"
printf '#!/bin/sh\necho called >> "%s/spc-calls"\nif grep -rq "ftpmirror.gnu.org" "%s/cfg"; then echo "Download failed: Failed to get gmp file list from https://ftpmirror.gnu.org/gnu/gmp/: no version parsed" >&2; exit 75; fi\nprintf "%%s" '"'"'%s'"'"'\n' "$W" "$W" "$GOOD" > "$W/spc-gnu"; chmod +x "$W/spc-gnu"
rung() { # rung SCRIPT DLPROBE: the lookup with a configuration that names the redirector
	mkdir -p "$W/cfg"; printf '{"url":"https://ftpmirror.gnu.org/gnu/gmp/"}\n' > "$W/cfg/gmp.json"
	: > "$W/spc-calls"; rm -f "$W/out.json" "$W/probe-calls" "$W/dl-calls"
	LOOKUP_PAUSE=0 LOOKUP_WORK="$W" SPC="$W/spc-gnu" SPCCONFIG="$W/cfg" RATE_NOTE=true PROBE="$W/probe" DLPROBE="$2" TAKE="sh $HERE/take-check-update.sh" GITHUB_TOKEN=tok-SECRET-123 \
		sh "$1" "$W/seed-none" "$W/out.json" "$W/lock.json" "alpha,beta" > "$W/log" 2>&1
}
calls() { wc -l < "$W/spc-calls" | tr -d ' '; }

cases() { # cases SCRIPT
	S="$1"
	mkdir -p "$W/seed-good" "$W/seed-bad" "$W/seed-none"
	printf '%s' "$GOOD" > "$W/seed-good/check-update.json"
	printf 'not json at all' > "$W/seed-bad/check-update.json"
	run "$S" "$W/seed-good"
	if [ "$(calls)" = 0 ] && jq -e '.beta.new == "3"' "$W/out.json" > /dev/null 2>&1 && grep -q 'none is made in this stage' "$W/log"; then ok "A0a with the source set build's answer no lookup is made, and the answer is used"; else bad "A0a with the source set build's answer no lookup is made, and the answer is used"; fi
	run "$S" "$W/seed-none"
	if [ "$(calls)" = 1 ] && jq -e '.beta.new == "3"' "$W/out.json" > /dev/null 2>&1; then ok "A0b without an answer the lookup is made once, as before"; else bad "A0b without an answer the lookup is made once, as before"; fi
	run "$S" "$W/seed-bad"
	if [ "$(calls)" = 0 ] && [ "$(jq -c . "$W/out.json" 2> /dev/null)" = "{}" ] && grep -q 'not a JSON object' "$W/log"; then ok "A0c an answer that is not a JSON object gives {} and says so, with no lookup"; else bad "A0c an answer that is not a JSON object gives {} and says so, with no lookup"; fi
	runp "$S" "$W/spc-fail"
	if [ "$(probes)" = 1 ] && grep -q 'https://api.github.com/repos/x/y/releases/latest' "$W/probe-calls"; then ok "A2a a failed lookup makes one probe of the address spc named"; else bad "A2a a failed lookup makes one probe of the address spc named"; fi
	runp "$S" "$W/spc-noisy"
	if [ "$(probes)" = 0 ]; then ok "A2b a lookup that worked makes no probe"; else bad "A2b a lookup that worked makes no probe"; fi
	runp "$S" "$W/spc-fail-quiet"
	if [ "$(probes)" = 0 ] && grep -q 'names no GitHub address' "$W/log"; then ok "A2c a failure without an address in spc's error says so and makes no probe"; else bad "A2c a failure without an address in spc's error says so and makes no probe"; fi
	runp "$S" "$W/spc-gap"
	if [ "$(probes)" = 0 ] && grep -q 'names no GitHub address' "$W/log"; then ok "A2d a library without a result (not a known gap) is noticed"; else bad "A2d a library without a result (not a known gap) is noticed"; fi
	rm -f "$W/n"; runp "$S" "$W/spc-flaky"
	if [ "$(calls)" = 3 ] && jq -e '.beta.new == "3"' "$W/out.json" > /dev/null 2>&1 && [ "$(probes)" = 0 ] && grep -q 'try 1 of 3 failed' "$W/log"; then ok "R1 a lookup that fails twice and then answers is repeated, and the answer is used"; else bad "R1 a lookup that fails twice and then answers is repeated, and the answer is used"; fi
	runp "$S" "$W/spc-fail-counted"
	if [ "$(calls)" = 3 ] && [ "$(probes)" = 1 ]; then ok "R2 a lookup that always fails is tried three times, not more, and probed once"; else bad "R2 a lookup that always fails is tried three times, not more, and probed once"; fi
	if [ "$(dlcalls)" = 3 ] && grep -q 'check-update.err' "$W/dl-calls"; then ok "P1 a lookup that always fails has its error read by the file-list probe after every try (K-REG-1)"; else bad "P1 a lookup that always fails has its error read by the file-list probe after every try (K-REG-1)"; fi
	runp "$S" "$W/spc-noisy"
	if [ "$(dlcalls)" = 0 ]; then ok "P2 a lookup that worked makes no file-list probe"; else bad "P2 a lookup that worked makes no file-list probe"; fi
	rung "$S" "$W/dlprobe-cert"
	if [ "$(calls)" = 2 ] && jq -e '.beta.new == "3"' "$W/out.json" > /dev/null 2>&1 && grep -q 'read the GNU file lists from https://ftp.gnu.org/gnu/' "$W/log"; then ok "G1 after a certificate refusal the next try reads the GNU lists from ftp.gnu.org and answers"; else bad "G1 after a certificate refusal the next try reads the GNU lists from ftp.gnu.org and answers"; fi
	if grep -q 'ftpmirror.gnu.org' "$W/cfg/gmp.json" && ! grep -q 'ftp.gnu.org/gnu/gmp' "$W/cfg/gmp.json"; then ok "G2 the configuration is put back after the lookups"; else bad "G2 the configuration is put back after the lookups"; fi
	rung "$S" "$W/dlprobe"
	if [ "$(calls)" = 3 ] && ! grep -q 'ftp.gnu.org/gnu/' "$W/log" && grep -q 'ftpmirror.gnu.org' "$W/cfg/gmp.json"; then ok "G3 a failure that is not a certificate refusal does not change the host"; else bad "G3 a failure that is not a certificate refusal does not change the host"; fi
	if ! grep -q 'tok-SECRET-123' "$W/log"; then ok "A0c2 the token is not in the log"; else bad "A0c2 the token is not in the log"; fi
}
cases "$HERE/lookup-or-reuse.sh"

# A0d: the wiring. The build hands the answer from the source set build to the runtime build, and the stage reads it.
wiring() { # wiring WORKFLOW DOCKERFILE AFTERCOMPILE
	runtime="$(awk '/- name: Build the runtime/{f=1} f' "$1" | head -n 25)"
	printf '%s' "$runtime" | grep -q 'build-contexts: lookup-seed=' \
		&& grep -q 'target: lookup-answer' "$1" \
		&& grep -q '^FROM scratch AS lookup-seed' "$2" \
		&& grep -q '^FROM scratch AS lookup-answer' "$2" \
		&& grep -q 'from=lookup-seed,target=/lookup-seed' "$2" \
		&& grep -q 'lookup-or-reuse.sh /lookup-seed ' "$3"
}
if wiring "$ROOT/.github/workflows/build.yml" "$HERE/Dockerfile" "$HERE/after-compile.sh"; then ok "A0d the runtime build is handed the answer and the stage reads it"; else bad "A0d the runtime build is handed the answer and the stage reads it"; fi

# Negative controls.
control() { # control NAME SED_EXPRESSION EXPECTED_FAILURE_TEXT
	sed "$2" "$HERE/lookup-or-reuse.sh" > "$W/mutant.sh"
	if cmp -s "$HERE/lookup-or-reuse.sh" "$W/mutant.sh"; then bad "control $1 changed nothing"; return; fi
	out="$(cases "$W/mutant.sh" 2>&1 || true)"
	if printf '%s' "$out" | grep -q -- "FAIL: $3"; then ok "control $1: the test catches it"; else bad "control $1: the test did not notice"; fi
}
control ignore_seed 's#^if \[ -f "\${SEED}/check-update.json" \]; then#if false; then#' 'A0a '
control trust_seed 's#if jq -e .type == "object". "\${SEED}/check-update.json" > /dev/null 2>&1; then#if true; then#' 'A0c '
control always_probe 's#^if \[ "\${spc_status}" != 0 \] || \[ "\${unexpected:-0}" != 0 \]; then#if true; then#' 'A2b '
control never_probe 's#^if \[ "\${spc_status}" != 0 \] || \[ "\${unexpected:-0}" != 0 \]; then#if false; then#' 'A2a '
control ignores_gap 's#- \["sqlite", "frankenphp"\]#- ["sqlite", "frankenphp", "beta"]#' 'A2d '
control no_retry 's#|| \[ "\${try}" -ge "\${TRIES}" \]#|| true#' 'R1 '
control more_tries 's#"\${try}" -ge "\${TRIES}"#"\${try}" -ge 5#' 'R2 '
control no_dl_probe 's#\${DLPROBE} "\${WORK}"/check-update.err || true#true#' 'P1 '
control no_switch 's#grep -q .curl: (60).#grep -q "curl: (6O)"#' 'G1 '
control always_switch 's#grep -q .curl: (60).#true#' 'G3 '
control no_restore 's#^	rm -rf "\${SPCCONFIG}" \&\& cp#	true \&\& cp#' 'G2 '
control always_look_up 's#^	exit 0$#	:#' 'A0a '
wire_control() { # wire_control NAME FILE SED EXPRESSION
	mkdir -p "$W/m/.github/workflows" "$W/m/php-hardened"
	cp "$ROOT/.github/workflows/build.yml" "$W/m/.github/workflows/"; cp "$HERE/Dockerfile" "$HERE/after-compile.sh" "$W/m/php-hardened/"
	sed -i "$3" "$W/m/$2"
	if wiring "$W/m/.github/workflows/build.yml" "$W/m/php-hardened/Dockerfile" "$W/m/php-hardened/after-compile.sh"; then bad "control $1: the test did not notice"; else ok "control $1: the test catches it"; fi
}
wire_control no_context .github/workflows/build.yml 's#build-contexts: lookup-seed=#build-contexts: not-the-seed=#'
wire_control no_mount php-hardened/Dockerfile 's#from=lookup-seed,target=/lookup-seed#from=sources,target=/lookup-seed#'
wire_control no_call php-hardened/after-compile.sh 's#lookup-or-reuse.sh /lookup-seed #lookup-or-reuse.sh /nowhere #'

# A0e: the export proves that it made no lookup (check-lookup-export.sh); a cache miss stops the job.
exp_cases() { # exp_cases SCRIPT
	E="$1"; mkdir -p "$W/exp"
	printf '%s' "$GOOD" > "$W/exp/check-update.json"
	printf '#7 [binary 6/6] RUN --mount=type=secret,id=github_token \tbash /usr/local/bin/after-compile.sh\n#7 CACHED\n#9 [lookup-answer 1/1] COPY --from=binary /tmp/check-update.json /check-update.json\n#9 CACHED\n' > "$W/hit.log"
	printf '#7 [binary 6/6] RUN bash /usr/local/bin/after-compile.sh\n#7 1.0 before the lookups: GitHub allowance\n#1 9.0 after the lookups: GitHub allowance\n' > "$W/miss.log"
	if sh "$E" "$W/hit.log" "$W/exp" > "$W/e.out" 2>&1 && grep -q 'made no lookup' "$W/e.out" && grep -q "$(sha256sum "$W/exp/check-update.json" | cut -d' ' -f1)" "$W/e.out"; then ok "A0e a cached export passes and prints the answer's sha256"; else bad "A0e a cached export passes and prints the answer's sha256"; fi
	if ! sh "$E" "$W/miss.log" "$W/exp" > "$W/e.out" 2>&1 && grep -q 'cache miss' "$W/e.out"; then ok "A0f an export that ran the lookups stops the job"; else bad "A0f an export that ran the lookups stops the job"; fi
	printf '' > "$W/empty.log"
	printf '#9 [lookup-answer 1/1] COPY --from=binary /tmp/check-update.json /check-update.json\n#9 CACHED\n stray CACHED\n CACHED\n' > "$W/nostep.log"
	printf '#7 [binary 6/6] RUN bash /usr/local/bin/after-compile.sh\n#7 DONE 5.0s\n' > "$W/uncached.log"
	printf '#7 [binary 6/6] RUN bash /usr/local/bin/after-compile.sh\n#7 CACHED\n#8 [binary 6/6] RUN bash /usr/local/bin/after-compile.sh\n#8 CACHED\n' > "$W/two.log"
	if ! sh "$E" "$W/empty.log" "$W/exp" > "$W/e.out" 2>&1; then ok "A0i an empty log proves nothing and stops the job"; else bad "A0i an empty log proves nothing and stops the job"; fi
	if ! sh "$E" "$W/nostep.log" "$W/exp" > "$W/e.out" 2>&1; then ok "A0j a log with neither a lookup line nor the lookup step stops the job"; else bad "A0j a log with neither a lookup line nor the lookup step stops the job"; fi
	if ! sh "$E" "$W/uncached.log" "$W/exp" > "$W/e.out" 2>&1; then ok "A0k a lookup step that is not CACHED stops the job"; else bad "A0k a lookup step that is not CACHED stops the job"; fi
	if ! sh "$E" "$W/two.log" "$W/exp" > "$W/e.out" 2>&1; then ok "A0l an ambiguous log (two such steps) stops the job"; else bad "A0l an ambiguous log (two such steps) stops the job"; fi
	rm -f "$W/exp/check-update.json"
	if ! sh "$E" "$W/hit.log" "$W/exp" > "$W/e.out" 2>&1; then ok "A0g a missing answer stops the job"; else bad "A0g a missing answer stops the job"; fi
	printf 'x' > "$W/exp/check-update.json"
	if ! sh "$E" "$W/hit.log" "$W/exp" > "$W/e.out" 2>&1; then ok "A0g2 an answer that is not a JSON object stops the job"; else bad "A0g2 an answer that is not a JSON object stops the job"; fi
	printf '%s' "$GOOD" > "$W/exp/check-update.json"
	if ! sh "$E" "$W/nonexistent.log" "$W/exp" > "$W/e.out" 2>&1 && grep -q 'not readable' "$W/e.out"; then ok "A0h an unreadable log proves nothing and stops the job"; else bad "A0h an unreadable log proves nothing and stops the job"; fi
}
exp_cases "$HERE/check-lookup-export.sh"
exp_control() { # exp_control NAME SED EXPECTED
	sed "$2" "$HERE/check-lookup-export.sh" > "$W/emutant.sh"
	if cmp -s "$HERE/check-lookup-export.sh" "$W/emutant.sh"; then bad "control $1 changed nothing"; return; fi
	out="$(exp_cases "$W/emutant.sh" 2>&1 || true)"
	if printf '%s' "$out" | grep -q -- "FAIL: $3"; then ok "control $1: the test catches it"; else bad "control $1: the test did not notice"; fi
}
exp_control no_miss_check 's#^if grep -aq .*#if false; then#' 'A0f '
exp_control no_json_check 's#^if ! jq -e .type == "object". .*#if false; then#' 'A0g'
exp_control no_step_required 's#^if \[ -z "\${steps}" \] .*#if false; then#' 'A0j '
exp_control no_cached_required 's#^if ! grep -aqE .*#if false; then#' 'A0k '
exp_control no_log_check 's#^if \[ ! -r "\${LOG}" \]; then#if false; then#' 'A0h '

if [ "$fail" -eq 0 ]; then echo "lookup-or-reuse: every case and control behaves as stated"; else exit 1; fi
