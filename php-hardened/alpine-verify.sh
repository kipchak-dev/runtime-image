#!/bin/sh
# Checks the source files of one Alpine package against the sha512 checksums of its APKBUILD. This is the only
# checksum code of the recipe: alpine-fetch.sh runs it on what abuild fetched, and alpine-licences.sh runs it again on the
# archive it reads, so a file that changed between the two steps is refused.
#
#   alpine-verify.sh [--exact] APKBUILD DIR [NAME...]
#
# Every line of the APKBUILD's sha512sums block names a file that must be in DIR, or beside the APKBUILD for a local
# patch, must not be empty, and must have that checksum. With --exact, every file in DIR must also have a line.
# Each NAME must have a line. Anything else fails with a message that names the package and the file.
#
# A guard is one line ending in #G:<name>; the tests switch one guard off at a time and must then fail.
set -eu

exact=0
if [ "${1:-}" = "--exact" ]; then exact=1; shift; fi
apkbuild="${1:?usage: alpine-verify.sh [--exact] APKBUILD DIR [NAME...]}"
dir="${2:?usage: alpine-verify.sh [--exact] APKBUILD DIR [NAME...]}"
shift 2
origin="$(basename "$(dirname "${apkbuild}")")"
beside="$(dirname "${apkbuild}")"
fail() { echo "alpine-verify: ${origin}: $*" >&2; exit 1; }

[ -s "${apkbuild}" ] || fail "there is no APKBUILD" #G:apkbuild
blocks="$(grep -c '^sha512sums="' "${apkbuild}" || true)"
# A package with no source files at all (alpine-base) has no checksum block, and nothing may be fetched for it.
nosource() { [ "${blocks}" = 0 ] && ! grep -Eq '^[[:space:]]*source\+?=' "${apkbuild}"; } #G:nosource
lines=""
if ! nosource; then
	[ "${blocks}" = 1 ] || fail "the APKBUILD does not have exactly one sha512sums block" #G:block
	lines="$(awk '/^sha512sums="/ { b = 1; sub(/^sha512sums="/, "") } b { e = ($0 ~ /"[ \t]*$/); sub(/"[ \t]*$/, ""); if (length($0)) print; if (e) exit }' "${apkbuild}")"
	[ -n "${lines}" ] || fail "the sha512sums block is empty" #G:empty
	bad="$(printf '%s\n' "${lines}" | grep -vE '^[0-9a-f]{128}  [^ /]+$' || true)"
	[ -z "${bad}" ] || fail "a checksum line is not a sha512 and a file name: $(printf '%s' "${bad}" | head -1 | cut -c1-60)" #G:format
	dup="$(printf '%s\n' "${lines}" | awk '{ print $2 }' | sort | uniq -d | head -1)"
	[ -z "${dup}" ] || fail "${dup} has more than one checksum line" #G:duplicate
fi

if [ -n "${lines}" ]; then
	while read -r want name; do
		file=""
		if [ -f "${dir}/${name}" ]; then file="${dir}/${name}"; elif [ -f "${beside}/${name}" ]; then file="${beside}/${name}"; fi
		[ -n "${file}" ] || fail "${name} is missing" #G:exists
		[ -s "${file}" ] || fail "${name} is empty" #G:size
		have="$(sha512sum "${file}" | cut -d' ' -f1)"
		[ "${have}" = "${want}" ] || fail "${name}: the sha512 differs from the APKBUILD's" #G:hash
	done <<EOF
${lines}
EOF
fi

if [ "${exact}" = 1 ]; then
	for f in "${dir}"/* "${dir}"/.[!.]*; do
		[ -e "${f}" ] || continue
		base="$(basename "${f}")"
		printf '%s\n' "${lines}" | awk -v n="${base}" '$2 == n { f = 1 } END { exit !f }' || fail "${base} was fetched but has no checksum line" #G:coverage
	done
fi

for n in "$@"; do
	printf '%s\n' "${lines}" | awk -v n="${n}" '$2 == n { f = 1 } END { exit !f }' || fail "${n} is not covered by a checksum line" #G:requested
done
