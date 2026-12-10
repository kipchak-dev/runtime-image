#!/bin/sh
# Static checks of how the recipe fetches Alpine's sources (K-REG-4), with no Docker and no network. Each check is then run
# against a copy with its safeguard changed, which must fail: the negative controls.
#
#   sh php-hardened/tests/alpine-structure-test.sh
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
fail=0

# The lines of one stage of the Dockerfile, from its FROM line to the line before the next FROM.
stage_of() { awk -v s="$2" '/^FROM /{ on = ($0 ~ (" AS " s "$")) } on' "$1"; }
# The RUN instruction of a stage that runs the given script, joined onto one line.
run_of() { stage_of "$1" "$2" | awk '/^RUN /{ if (r) print r; r = $0; next } r && /^\t/{ r = r " " $0; next } r { print r; r = "" } END { if (r) print r }' | grep -F "$3" || true; }

check_licence_step_offline() { run_of "$1" alpine-licences alpine-licences.sh | grep -q -- '^RUN --network=none '; }
check_licence_script_fetches_nothing() { ! grep -qE '(^|[^a-z-])(wget|curl|apk)[ ]' "$2"; }
check_sources_stage_only_copies() { s="$(stage_of "$1" alpine-sources)"; [ -n "${s}" ] && ! printf '%s\n' "${s}" | grep -q '^RUN '; }
check_both_verify() { grep -qF 'sh "${here}/alpine-verify.sh" ' "$2" && grep -qF 'sh "${here}/alpine-verify.sh" ' "$3"; }
check_offered_stage_has_no_fetched() { s="$(stage_of "$1" alpine)"; [ -n "${s}" ] && ! printf '%s\n' "${s}" | grep -q 'fetched'; }
check_fetch_verifies_exact() { grep -qF 'sh "${here}/alpine-verify.sh" --exact ' "$3" && grep -q 'abuild -F fetch' "$3"; }
check_only_the_fetch_stage_has_network_tools() { [ "$(grep -c 'abuild' "$1")" = 0 ] && [ "$(grep -c 'apk add --no-cache -q abuild git' "$3")" = 1 ]; }

D="${HERE}/Dockerfile"; L="${HERE}/alpine-licences.sh"; F="${HERE}/alpine-fetch.sh"
try() { # <name> <check>
	if "$2" "${D}" "${L}" "${F}"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi
}
# control <name> <check> <file: D, L or F> <old text> <new text>: the check must fail on the changed copy.
control() {
	cp "${D}" "${W}/Dockerfile"; cp "${L}" "${W}/alpine-licences.sh"; cp "${F}" "${W}/alpine-fetch.sh"
	case "$3" in D) f="${W}/Dockerfile" ;; L) f="${W}/alpine-licences.sh" ;; F) f="${W}/alpine-fetch.sh" ;; esac
	python3 - "${f}" "$4" "$5" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if s.count(old) != 1:
    sys.exit("the control text is on %d places, expected 1: %r" % (s.count(old), old))
open(p, "w").write(s.replace(old, new))
PY
	if "$2" "${W}/Dockerfile" "${W}/alpine-licences.sh" "${W}/alpine-fetch.sh"; then echo "FAIL: control $1 still passes"; fail=1; else echo "ok: control $1"; fi
}

try "the step that reads the sources for licence texts has no network" check_licence_step_offline
try "the licence script downloads and installs nothing" check_licence_script_fetches_nothing
try "the source set's Alpine stage fetches nothing, it copies the one fetch" check_sources_stage_only_copies
try "the fetch and the licence step both run the one verifier" check_both_verify
try "the fetched files are not copied into the offered image's stage" check_offered_stage_has_no_fetched
try "the fetch checks every file of a package against its checksum lines, in a directory of its own" check_fetch_verifies_exact
try "abuild is used in the fetch only" check_only_the_fetch_stage_has_network_tools

control "the licence step with a network" check_licence_step_offline D 'RUN --network=none sh /tmp/alpine-licences.sh' 'RUN sh /tmp/alpine-licences.sh'
control "a download in the licence script" check_licence_script_fetches_nothing L 'missing=0' 'missing=0; wget -q -O /dev/null https://example.invalid/x'
control "a package install in the licence script" check_licence_script_fetches_nothing L 'missing=0' 'missing=0; apk add tar'
control "a second fetch in the source set's stage" check_sources_stage_only_copies D 'COPY --from=alpine-fetch /fetched/set/ /set/alpine/' 'COPY --from=alpine-fetch /fetched/set/ /set/alpine/
RUN apk add --no-cache abuild'
control "the licence script without the verifier" check_both_verify L 'sh "${here}/alpine-verify.sh" ' 'sh "${here}/alpine-checks.sh" '
control "the fetch without the verifier" check_both_verify F 'sh "${here}/alpine-verify.sh" --exact ' 'sh "${here}/alpine-checks.sh" --exact '
control "the fetched tree copied into the offered image" check_offered_stage_has_no_fetched D 'COPY --from=alpine-licences /licences/' 'COPY --from=alpine-fetch /fetched/ /fetched/
COPY --from=alpine-licences /licences/'
control "the fetch that verifies without --exact" check_fetch_verifies_exact F 'sh "${here}/alpine-verify.sh" --exact ' 'sh "${here}/alpine-verify.sh" '
control "the fetch without abuild" check_fetch_verifies_exact F 'abuild -F fetch >' 'true >'
control "abuild in the Dockerfile" check_only_the_fetch_stage_has_network_tools D 'RUN apk add --no-cache --quiet spdx-licenses-text tar xz bzip2' 'RUN apk add --no-cache --quiet spdx-licenses-text tar xz bzip2 abuild'

[ "${fail}" -eq 0 ] && echo "alpine-structure: every check and control behaves as stated"
exit "${fail}"
