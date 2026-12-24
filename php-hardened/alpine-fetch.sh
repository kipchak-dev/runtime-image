#!/bin/sh
# The one fetch of Alpine's sources (K-REG-4), for both uses of them: the source set (see NOTICE.md) and the licence texts
# of the alpine image. For every package installed in the alpine image: its aports directory at the commit whose APKBUILD
# has the installed version, and the source files that names, each checked against the APKBUILD's sha512 by abuild and then
# again by alpine-verify.sh. Runs in the alpine image, as root. Fails if any installed version has no matching aports commit,
# or a source file cannot be fetched or does not match its checksum.
#
# Output in DIR: PACKAGES.txt (what is installed, for the licence step) and set/ (ORIGINS.txt, COMMITS.txt, APORTS-SOURCE.txt,
# aports/<origin>/, distfiles/), which is the Alpine part of the source set as it was before this script existed.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
dir="${1:?usage: alpine-fetch.sh DIR}"
out="${dir}/set"
mkdir -p "${out}/aports" "${out}/distfiles"

# What is installed, before this script adds its own tools: the licence step lists these packages.
apk list --installed 2> /dev/null | sort > "${dir}/PACKAGES.txt"
[ -s "${dir}/PACKAGES.txt" ] || { echo 'No Alpine packages are listed.' >&2; exit 1; }

# origin version, for every installed package (apk v3).
apk query --fields origin,version --installed '*' \
	| awk '/^Origin: / { o = $2 } /^Version: / { v = $2 } /^$/ { if (o != "") print o, v; o = ""; v = "" } END { if (o != "") print o, v }' \
	| sort -u > "${out}/ORIGINS.txt"
[ -s "${out}/ORIGINS.txt" ] || { echo 'No Alpine origins are listed.' >&2; exit 1; }

apk add --no-cache -q abuild git > /dev/null
branch="$(cut -d. -f1,2 /etc/alpine-release)-stable"
# Alpine keeps a copy of every source file its packages are built from. abuild tries it first and the upstream URL only
# if it lacks a file, so an upstream that is down (dev.gentoo.org, for pax-utils, on 11 November) does not fail the
# set. abuild checks every file against the APKBUILD's sha512sums wherever it came from.
DISTFILES_MIRROR="${DISTFILES_MIRROR:-https://distfiles.alpinelinux.org/distfiles/v$(cut -d. -f1,2 /etc/alpine-release)}"
export DISTFILES_MIRROR
# Alpine's GitLab first. It refuses some automated clients from cloud addresses (HTTP 418), so its official mirror on
# GitHub serves instead when it does. A git commit id names its content, so the commits chosen below are the same
# whichever host served them; the set records which one did.
aports=''
for url in ${APORTS_URLS:-https://gitlab.alpinelinux.org/alpine/aports.git https://github.com/alpinelinux/aports.git}; do
	rm -rf /tmp/aports
	if git clone -q --filter=blob:none --no-checkout -b "${branch}" "${url}" /tmp/aports; then aports="${url}"; break; fi
	echo "Could not clone aports from ${url}; trying the next host." >&2
done
[ -n "${aports}" ] || { echo 'Could not clone aports from any host.' >&2; exit 1; }
echo "aports: ${aports}, ${branch}"
printf '%s %s\n' "${aports}" "${branch}" > "${out}/APORTS-SOURCE.txt"
cd /tmp/aports

: > "${out}/COMMITS.txt"
failed=0
stage="$(mktemp -d)"
while read -r origin version; do
	dir_in_aports=""
	for repo in main community; do
		if [ -n "$(git ls-tree -d HEAD "${repo}/${origin}")" ]; then dir_in_aports="${repo}/${origin}"; fi
	done
	[ -n "${dir_in_aports}" ] || { echo "No aports directory for ${origin}" >&2; failed=$((failed + 1)); continue; }
	# The newest commit whose APKBUILD gives exactly the installed pkgver-rpkgrel.
	commit=""
	for c in $(git log --format=%H -- "${dir_in_aports}/APKBUILD"); do
		apkbuild="$(git show "${c}:${dir_in_aports}/APKBUILD")"
		ver="$(printf '%s\n' "${apkbuild}" | sed -n 's/^pkgver=//p' | head -1)"
		rel="$(printf '%s\n' "${apkbuild}" | sed -n 's/^pkgrel=//p' | head -1)"
		if [ "${ver}-r${rel}" = "${version}" ]; then commit="${c}"; break; fi
	done
	[ -n "${commit}" ] || { echo "No aports commit for ${origin} ${version}" >&2; failed=$((failed + 1)); continue; }
	echo "${origin} ${version} ${commit}" >> "${out}/COMMITS.txt"
	mkdir -p "${out}/aports/${origin}"
	git archive "${commit}" "${dir_in_aports}" | tar -x --strip-components=2 -C "${out}/aports/${origin}"
	# The package's files go to a directory of their own, so that the check can say that every file there has a checksum.
	rm -rf "${stage}/files"; mkdir -p "${stage}/files"
	# A source host that refuses for a moment (gitlab.alpinelinux.org answered 418 to the runner on 18 Dec) is asked again, at
	# most three tries in all with a pause between; a checksum fault is never repeated.
	tries=1; fetched=1
	until (cd "${out}/aports/${origin}" && SRCDEST="${stage}/files" abuild -F fetch > "${stage}/abuild.log" 2>&1); do
		if grep -q "abuild checksum" "${stage}/abuild.log" || [ "${tries}" -ge "${ALPINE_FETCH_TRIES:-3}" ]; then fetched=0; break; fi
		echo "Source files not fetched for ${origin} ${version} (try ${tries}); asking again." >&2
		tries=$((tries + 1)); sleep "${ALPINE_FETCH_PAUSE:-45}"
	done
	# source-fallback begin
	# The upstream hosts failed for this package (not a checksum fault): use the copy kept in source-fallback/ if there is one.
	# abuild takes a file that is already present and fetches the rest; alpine-verify.sh below refuses a file that does not
	# have the sha512 of the APKBUILD, so a wrong copy fails the package.
	if [ "${fetched}" = 0 ] && ! grep -q "abuild checksum" "${stage}/abuild.log" && [ -d "${here}/source-fallback/${origin}" ]; then
		cp "${here}/source-fallback/${origin}"/* "${stage}/files/"
		if (cd "${out}/aports/${origin}" && { SRCDEST="${stage}/files" abuild -F "fetch"; } > "${stage}/abuild.log" 2>&1); then
			fetched=1; echo "Source files of ${origin} ${version} taken from source-fallback/ (the upstream hosts failed)." >&2
		fi
	fi
	# source-fallback end
	if [ "${fetched}" = 0 ]; then
		if grep -q "abuild checksum" "${stage}/abuild.log"; then
			echo "Checksum mismatch or missing checksum for ${origin} ${version}: $(tail -2 "${stage}/abuild.log" | tr '\n' ' ')" >&2
		else
			echo "Source files not fetched for ${origin} ${version}" >&2
			# What abuild reported (URLs and HTTP errors only; no credential is used), so that the cause is in the log.
			tail -n 6 "${stage}/abuild.log" | cut -c1-300 | sed 's/^/abuild: /' >&2
		fi
		failed=$((failed + 1)); continue
	fi
	sh "${here}/alpine-verify.sh" --exact "${out}/aports/${origin}/APKBUILD" "${stage}/files" || { failed=$((failed + 1)); continue; }
	echo "verified ${origin} ${version}: $(find "${stage}/files" -type f | wc -l) fetched files, commit ${commit}"
	# One flat directory, as the set has always had. The same file name from two packages must be the same file.
	for f in "${stage}/files"/*; do
		[ -e "${f}" ] || continue
		name="$(basename "${f}")"
		if [ -e "${out}/distfiles/${name}" ]; then
			cmp -s "${f}" "${out}/distfiles/${name}" || { echo "${name} from ${origin} differs from the file of that name already fetched" >&2; failed=$((failed + 1)); }
		else
			mv "${f}" "${out}/distfiles/${name}"
		fi
	done
done < "${out}/ORIGINS.txt"
rm -rf "${stage}"
[ "${failed}" = 0 ] || exit 1

apk del -q abuild git > /dev/null
rm -rf /tmp/aports
echo "Alpine sources: $(wc -l < "${out}/COMMITS.txt") origins, $(du -sh "${out}" | cut -f1)"
