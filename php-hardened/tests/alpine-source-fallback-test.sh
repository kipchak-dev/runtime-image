#!/bin/sh
# The copy of an Alpine source file kept in source-fallback/ is used only when the upstream hosts have failed for its package,
# never after a checksum fault, and a copy whose sha512 is not the APKBUILD's is refused by alpine-verify.sh. The block of
# alpine-fetch.sh is run with a stand-in abuild and the real alpine-verify.sh; each guard is then removed in turn (a negative
# control) and the case that depends on it must fail. No network.
#
#   sh php-hardened/tests/alpine-source-fallback-test.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
fail=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

block_of() { sed -n '/^	# source-fallback begin$/,/^	# source-fallback end$/p' "$1"; }
[ -n "$(block_of "${HERE}/alpine-fetch.sh")" ] || { echo "FAIL: the fallback block is not in alpine-fetch.sh"; exit 1; }
good='the real file'
want="$(printf '%s' "${good}" | sha512sum | cut -d' ' -f1)"

# run SCRIPT MODE FALLBACK   (MODE: the state before the block: ok | refused | checksum; FALLBACK: good | wrong | none)
run() {
	rm -rf "${W}/t"; mkdir -p "${W}/t/here/source-fallback" "${W}/t/out/aports/x" "${W}/t/stage/files"
	cat > "${W}/t/out/aports/x/APKBUILD" <<APK
pkgname=x
source="https://example.invalid/x-1.tar.gz"
sha512sums="
${want}  x-1.tar.gz
"
APK
	case "$3" in
		good) mkdir "${W}/t/here/source-fallback/x"; printf '%s' "${good}" > "${W}/t/here/source-fallback/x/x-1.tar.gz" ;;
		wrong) mkdir "${W}/t/here/source-fallback/x"; printf '%s' 'another file' > "${W}/t/here/source-fallback/x/x-1.tar.gz" ;;
	esac
	case "$2" in
		ok) fetched=1; : > "${W}/t/stage/abuild.log"; printf '%s' "${good}" > "${W}/t/stage/files/x-1.tar.gz" ;;
		refused) fetched=0; echo 'wget: server returned error: HTTP/1.1 418' > "${W}/t/stage/abuild.log" ;;
		checksum) fetched=0; echo 'abuild checksum: x' > "${W}/t/stage/abuild.log" ;;
	esac
	{ printf '%s\n' 'set -u' "here='${W}/t/here'; out='${W}/t/out'; stage='${W}/t/stage'; origin=x; version=1; fetched=${fetched}"
	  printf '%s\n' 'abuild() { [ -e "${SRCDEST}/x-1.tar.gz" ] && return 0; echo 418; return 1; }'
	  block_of "$1"
	  printf '%s\n' 'echo "fetched=${fetched}"'
	  printf '%s\n' "${VERIFY:-sh '${HERE}/alpine-verify.sh' --exact '${W}/t/out/aports/x/APKBUILD' '${W}/t/stage/files' > /dev/null 2>&1 && echo verified || echo refused}"
	} > "${W}/t/body.sh"
	sh "${W}/t/body.sh" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'
}
cases() { # cases SCRIPT
	[ "$(run "$1" ok none)" = "fetched=1 verified" ] && ok "G1 a package fetched upstream is verified as it is" || bad "G1 a package fetched upstream is verified as it is"
	[ "$(run "$1" ok good)" = "fetched=1 verified" ] && ok "G2 a package fetched upstream does not take the copy" || bad "G2 a package fetched upstream does not take the copy"
	[ "$(run "$1" refused good)" = "fetched=1 verified" ] && ok "G3 upstream refused and a right copy: the copy is used and verified" || bad "G3 upstream refused and a right copy: the copy is used and verified"
	[ "$(run "$1" refused wrong)" = "fetched=1 refused" ] && ok "G4 upstream refused and a wrong copy: the package is refused" || bad "G4 upstream refused and a wrong copy: the package is refused"
	[ "$(run "$1" refused none)" = "fetched=0 refused" ] && ok "G5 upstream refused and no copy: the fetch fails as before" || bad "G5 upstream refused and no copy: the fetch fails as before"
	[ "$(run "$1" checksum good)" = "fetched=0 refused" ] && ok "G6 a checksum fault never takes the copy" || bad "G6 a checksum fault never takes the copy"
}
# G2 needs to see the copy unused: the upstream state holds the real file, the copy holds a different one.
g2_copy_unused() { run "$1" ok wrong > /dev/null; [ "$(cat "${W}/t/stage/files/x-1.tar.gz")" = "${good}" ]; }
cases "${HERE}/alpine-fetch.sh"
g2_copy_unused "${HERE}/alpine-fetch.sh" && ok "G2b a wrong copy beside a good upstream file is left unused" || bad "G2b a wrong copy beside a good upstream file is left unused"
control() { # control NAME SED EXPECTED
	sed "$2" "${HERE}/alpine-fetch.sh" > "${W}/mutant.sh"
	if cmp -s "${HERE}/alpine-fetch.sh" "${W}/mutant.sh"; then bad "control $1 changed nothing"; return; fi
	out="$( { cases "${W}/mutant.sh"; g2_copy_unused "${W}/mutant.sh" || echo "FAIL: G2b"; } 2>&1 || true)"
	if printf '%s' "${out}" | grep -q -- "FAIL: $3"; then ok "control $1: the test catches it"; else bad "control $1: the test did not notice"; fi
}
control always_copy 's#\[ "${fetched}" = 0 \] \&\& ! grep -q "abuild checksum" "${stage}/abuild.log" \&\& \[ -d#[ -d#' 'G2b'
control copy_after_checksum 's#\&\& ! grep -q "abuild checksum" "${stage}/abuild.log" \&\& \[ -d#\&\& [ -d#' 'G6 '
# A verification that accepts anything must be noticed by the wrong-copy case.
VERIFY='echo verified'; out="$(cases "${HERE}/alpine-fetch.sh" 2>&1 || true)"; unset VERIFY
if printf '%s' "${out}" | grep -q -- 'FAIL: G4 '; then ok "control no_verify: the test catches it"; else bad "control no_verify: the test did not notice"; fi
[ "${fail}" -eq 0 ] && echo "alpine-source-fallback: every case and control behaves as stated"
exit "${fail}"
