#!/bin/sh
# The fetch of an Alpine package's source files is repeated when the host refuses for a moment (gitlab.alpinelinux.org answered
# 418 to the runner on 18 Dec 2026), at most three tries, and never for a checksum fault. The loop of alpine-fetch.sh is run
# with a stand-in abuild; each guard is then removed in turn (a negative control) and the case that depends on it must fail.
# No network.
#
#   sh php-hardened/tests/alpine-fetch-retry-test.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
fail=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

loop_of() { sed -n '/^	tries=1; fetched=1$/,/^	done$/p' "$1"; }
[ -n "$(loop_of "${HERE}/alpine-fetch.sh")" ] || { echo "FAIL: the retry loop is not in alpine-fetch.sh"; exit 1; }

cases() { # cases SCRIPT
	S="$1"
	body() { # body MODE
		{ printf '%s\n' 'set -u' "out='${W}'; origin=x; version=1; stage='${W}'; mkdir -p '${W}/aports/x'"
		  printf '%s\n' 'abuild() { n=$(cat "${out}/n" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "${out}/n"'
		  printf '%s\n' "  case '$1' in ok) return 0 ;; flaky) [ \"\$n\" -ge 3 ] && return 0; echo 418; return 1 ;; refuse) echo 418; return 1 ;; checksum) echo 'abuild checksum: x'; return 1 ;; esac; }"
		  loop_of "$S"; printf '%s\n' 'echo "fetched=${fetched} tries=${tries} calls=$(cat "${out}/n")"'; } > "${W}/body.sh"
		rm -f "${W}/n" "${W}/abuild.log"; ALPINE_FETCH_PAUSE=0 sh "${W}/body.sh" 2>/dev/null | tail -n 1
	}
	[ "$(body ok)" = "fetched=1 tries=1 calls=1" ] && ok "F1 a fetch that works is made once" || bad "F1 a fetch that works is made once"
	[ "$(body flaky)" = "fetched=1 tries=3 calls=3" ] && ok "F2 a host that refuses twice and then answers is asked three times and the files are used" || bad "F2 a host that refuses twice and then answers is asked three times and the files are used"
	[ "$(body refuse)" = "fetched=0 tries=3 calls=3" ] && ok "F3 a host that always refuses is asked three times, not more, and the fetch fails" || bad "F3 a host that always refuses is asked three times, not more, and the fetch fails"
	[ "$(body checksum)" = "fetched=0 tries=1 calls=1" ] && ok "F4 a checksum fault is never repeated" || bad "F4 a checksum fault is never repeated"
}
cases "${HERE}/alpine-fetch.sh"
control() { # control NAME SED EXPECTED
	sed "$2" "${HERE}/alpine-fetch.sh" > "${W}/mutant.sh"
	if cmp -s "${HERE}/alpine-fetch.sh" "${W}/mutant.sh"; then bad "control $1 changed nothing"; return; fi
	out="$(cases "${W}/mutant.sh" 2>&1 || true)"
	if printf '%s' "${out}" | grep -q -- "FAIL: $3"; then ok "control $1: the test catches it"; else bad "control $1: the test did not notice"; fi
}
control no_retry 's#\[ "${tries}" -ge "${ALPINE_FETCH_TRIES:-3}" \]#true#' 'F2 '
control more_tries 's#\[ "${tries}" -ge "${ALPINE_FETCH_TRIES:-3}" \]#[ "${tries}" -ge 5 ]#' 'F3 '
control checksum_repeated 's#grep -q "abuild checksum" "${stage}/abuild.log" || ##' 'F4 '
[ "${fail}" -eq 0 ] && echo "alpine-fetch-retry: every case and control behaves as stated"
exit "${fail}"
