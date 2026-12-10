#!/bin/sh
# Tests of alpine-verify.sh (K-REG-4), with no Docker and no network. Every guard of the verifier is one line marked
# #G:<name>. For each guard, the test runs its case against the real verifier (which must give the expected result and
# the expected reason) and then against a copy with that one line replaced by a no-op (which must NOT give them): the
# negative control. Two guards that look at the same input are told apart by the reason text each case expects.
#
#   sh php-hardened/tests/alpine-verify-test.sh
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
V="${HERE}/alpine-verify.sh"
W="$(mktemp -d)"; trap 'rm -rf "${W}"' EXIT
fail=0

hash_of() { sha512sum "$1" | cut -d' ' -f1; }

# A package with one remote archive and one local patch, and a correct APKBUILD. Prints the case directory.
fixture() { # <name>
	d="${W}/$1"; mkdir -p "${d}/pkg" "${d}/dist"
	printf 'archive contents\n' > "${d}/dist/demo-1.0.tar.gz"
	printf 'patch contents\n' > "${d}/pkg/fix.patch"
	{
		printf 'pkgname=demo\npkgver=1.0\nsource="https://example.invalid/demo-1.0.tar.gz\n\tfix.patch\n\t"\n\n'
		printf 'sha512sums="\n%s  demo-1.0.tar.gz\n%s  fix.patch\n"\n' "$(hash_of "${d}/dist/demo-1.0.tar.gz")" "$(hash_of "${d}/pkg/fix.patch")"
	} > "${d}/pkg/APKBUILD"
	printf '%s' "${d}"
}

# case <id> <expected: pass|fail> <reason or ""> <verifier> : builds the case and runs the verifier on it.
# Returns 0 when the result is the expected one, with the expected reason.
run() { # <id> <verifier>
	id="$1"; verifier="$2"
	case "${id}" in
	V1) d="$(fixture "${id}.$$")"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=pass; reason='' ;;
	V2) d="$(fixture "${id}.$$")"; printf 'x' >> "${d}/dist/demo-1.0.tar.gz"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='demo-1.0.tar.gz: the sha512 differs' ;;
	V2b) d="$(fixture "${id}.$$")"; printf 'x' >> "${d}/pkg/fix.patch"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='fix.patch: the sha512 differs' ;;
	V3) d="$(fixture "${id}.$$")"; rm "${d}/dist/demo-1.0.tar.gz"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='demo-1.0.tar.gz is missing' ;;
	V4) d="$(fixture "${id}.$$")"; : > "${d}/dist/demo-1.0.tar.gz"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='demo-1.0.tar.gz is empty' ;;
	V5) d="$(fixture "${id}.$$")"; sed -i '/^sha512sums="/,/^"/d' "${d}/pkg/APKBUILD"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='exactly one sha512sums block' ;;
	V6) d="$(fixture "${id}.$$")"; sed -i '/^sha512sums="/,/^"/d' "${d}/pkg/APKBUILD"; printf 'sha512sums=""\n' >> "${d}/pkg/APKBUILD"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='sha512sums block is empty' ;;
	V7) d="$(fixture "${id}.$$")"; sed -i 's/^\([0-9a-f]\{127\}\)[0-9a-f]  demo/\1  demo/' "${d}/pkg/APKBUILD"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='is not a sha512 and a file name' ;;
	V7b) d="$(fixture "${id}.$$")"; sed -i 's/  demo-1.0.tar.gz$/  ..\/demo-1.0.tar.gz/' "${d}/pkg/APKBUILD"; cp "${d}/dist/demo-1.0.tar.gz" "${d}/demo-1.0.tar.gz"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='is not a sha512 and a file name' ;;
	V8) d="$(fixture "${id}.$$")"; printf 'stray\n' > "${d}/dist/stray.tar.gz"; set -- --exact "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='stray.tar.gz was fetched but has no checksum line' ;;
	V8ok) d="$(fixture "${id}.$$")"; set -- --exact "${d}/pkg/APKBUILD" "${d}/dist"; want=pass; reason='' ;;
	V9) d="$(fixture "${id}.$$")"; set -- "${d}/pkg/APKBUILD" "${d}/dist" other-2.0.tar.gz; want=fail; reason='other-2.0.tar.gz is not covered' ;;
	V9ok) d="$(fixture "${id}.$$")"; set -- "${d}/pkg/APKBUILD" "${d}/dist" demo-1.0.tar.gz; want=pass; reason='' ;;
	V10) d="$(fixture "${id}.$$")"; printf 'sha512sums="\n%s  demo-1.0.tar.gz\n%s  demo-1.0.tar.gz\n"\n' "$(hash_of "${d}/dist/demo-1.0.tar.gz")" "$(hash_of "${d}/dist/demo-1.0.tar.gz")" > "${d}/pkg/APKBUILD"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='more than one checksum line' ;;
	V11) d="$(fixture "${id}.$$")"; : > "${d}/pkg/APKBUILD"; set -- "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='there is no APKBUILD' ;;
	V12) d="$(fixture "${id}.$$")"; printf 'pkgname=demo\npkgver=1.0\noptions="!check"\n' > "${d}/pkg/APKBUILD"; rm -f "${d}/dist/"*; set -- --exact "${d}/pkg/APKBUILD" "${d}/dist"; want=pass; reason='' ;;
	V12b) d="$(fixture "${id}.$$")"; printf 'pkgname=demo\npkgver=1.0\noptions="!check"\n' > "${d}/pkg/APKBUILD"; set -- --exact "${d}/pkg/APKBUILD" "${d}/dist"; want=fail; reason='demo-1.0.tar.gz was fetched but has no checksum line' ;;
	V12c) d="$(fixture "${id}.$$")"; printf 'pkgname=demo\npkgver=1.0\noptions="!check"\n' > "${d}/pkg/APKBUILD"; rm -f "${d}/dist/"*; set -- "${d}/pkg/APKBUILD" "${d}/dist" demo-1.0.tar.gz; want=fail; reason='demo-1.0.tar.gz is not covered' ;;
	*) echo "unknown case ${id}" >&2; return 2 ;;
	esac
	set +e; out="$(sh "${verifier}" "$@" 2>&1)"; rc=$?; set -e
	if [ "${want}" = pass ]; then [ "${rc}" = 0 ]; return; fi
	[ "${rc}" != 0 ] && printf '%s' "${out}" | grep -qF -- "${reason}"
}

check() { # <case> <guard or ""> <description>
	if ! run "$1" "${V}"; then echo "FAIL: $3 (the real verifier did not give the expected result)"; fail=1; return; fi
	if [ -z "$2" ]; then echo "ok: $3"; return; fi
	n="$(grep -c "#G:$2\$" "${V}")"
	[ "${n}" = 1 ] || { echo "FAIL: $3 (guard $2 is on ${n} lines, expected 1)"; fail=1; return; }
	awk -v g="#G:$2" 'substr($0, length($0) - length(g) + 1) == g { print ":"; next } { print }' "${V}" > "${W}/control-$2.sh"
	if run "$1" "${W}/control-$2.sh"; then echo "FAIL: $3 (control: the case still passes with guard $2 switched off)"; fail=1; else echo "ok: $3 (control seen to fail)"; fi
}

check V1   ""         "V1  a good file and a good local patch are accepted"
check V8ok ""         "V1b a directory with exactly the listed files is accepted with --exact"
check V9ok ""         "V1c a requested file that has a line is accepted"
check V2   hash       "V2  a fetched file with one byte changed is refused"
check V2b  hash       "V2b a local patch with one byte changed is refused"
check V3   exists     "V3  a missing file is refused"
check V4   size       "V4  an empty file is refused"
check V5   block      "V5  an APKBUILD with no sha512sums block is refused"
check V6   empty      "V6  an empty sha512sums block is refused"
check V7   format     "V7  a checksum of the wrong length is refused"
check V7b  format     "V7b a file name that leaves the directory is refused"
check V8   coverage   "V8  a fetched file with no checksum line is refused"
check V9   requested  "V9  a requested file that no checksum line covers is refused"
check V10  duplicate  "V10 two checksum lines for one file are refused"
check V11  apkbuild   "V11 an empty APKBUILD is refused"
check V12  nosource   "V12 a package with no source files and no checksum block is accepted"
check V12b coverage   "V12b a file fetched for a package that has no sources is refused"
check V12c requested  "V12c a requested file of a package that has no sources is refused"

[ "${fail}" = 0 ] && echo "all alpine-verify tests passed"
exit "${fail}"
