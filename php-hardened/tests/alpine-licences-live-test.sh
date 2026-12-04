#!/bin/sh
# K-REG-1, amendment 2: when Alpine's source mirror does not hold an archive, the licence step fetches it as the
# package's recipe names it, checked. Runs alpine-licences.sh in the build's own pinned Alpine image, with the mirror
# pointed nowhere for apk-tools in a copy of the script. It needs Docker and the network, so checks.yml does not run it.
#
#   sh php-hardened/tests/alpine-licences-live-test.sh
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="$(sed -n 's/^ARG ALPINE_IMAGE=//p' "$HERE/Dockerfile" | head -n 1)"
W="$(mktemp -d)"
box="alpine-licences-test-$$"
trap 'docker rm -f "$box" > /dev/null 2>&1 || true; rm -rf "$W"' EXIT
fail=0
ok() { echo "ok: $1"; }
bad() { echo "FAIL: $1"; fail=1; }

copy() { mkdir -p "$W/$1/s"; cp "$HERE/alpine-licences.sh" "$HERE/alpine-sources.sh" "$W/$1/s/"; }
# change CASE FILE SED-EXPRESSION: edits a case's copy, and stops the test if the expression changed nothing.
change() {
	cp "$W/$1/s/$2" "$W/$1/before"
	sed -i "$3" "$W/$1/s/$2"
	if cmp -s "$W/$1/before" "$W/$1/s/$2"; then echo "FAIL: the edit for case $1 changed nothing" >&2; exit 1; fi
}
# miss CASE [PACKAGE]: the mirror does not hold that package's archive.
miss() { change "$1" alpine-licences.sh 's|^\tif ! wget -q|\tbase="${base:-$mirror}"; mirror="$base"; [ "$origin" != '"${2:-apk-tools}"' ] \|\| mirror="$base/none"\n&|'; }
run() { # run CASE
	# Files are copied in and out, not mounted, so that nothing on the host ends up owned by root.
	docker create --name "$box" "$IMAGE" sh -c "apk upgrade --no-cache -q >/dev/null \
		&& { apk list --installed 2>/dev/null | sort; cat /etc/passwd /etc/group; } > /w/state-before \
		&& { sh /w/s/alpine-licences.sh /w/licences > /w/log 2>&1; echo \$? > /w/rc; } \
		&& { apk list --installed 2>/dev/null | sort; cat /etc/passwd /etc/group; } > /w/state-after" > /dev/null
	docker cp "$W/$1/." "$box:/w"
	docker start -a "$box"
	docker cp "$box:/w/." "$W/$1"
	docker rm "$box" > /dev/null
}
passed() { [ "$(cat "$W/$1/rc")" = 0 ]; }

copy mirror
run mirror
if passed mirror && ! grep -q '^aports: ' "$W/mirror/log"; then ok "with the archives on the mirror, nothing else is fetched"
else bad "the normal path"; tail -n 5 "$W/mirror/log"; fi

copy missing; miss missing
run missing
if passed missing && grep -q 'The mirror does not give .*apk-tools' "$W/missing/log" && grep -q '^aports: ' "$W/missing/log" \
	&& diff -r "$W/mirror/licences" "$W/missing/licences"; then ok "an archive the mirror lacks comes from the recipe, with the same licence texts"
else bad "the fallback"; tail -n 8 "$W/missing/log"; fi
if diff "$W/missing/state-before" "$W/missing/state-after"; then ok "after a fallback the image holds the same packages, users and groups"
else bad "the fallback leaves something in the image"; fi

copy none; miss none
change none alpine-licences.sh 's|^from_recipe() {.*|from_recipe() { return 1|; /^from_recipe() { return 1/a }\nunused() {'
run none
if ! passed none && grep -q 'Could not download .*apk-tools.*from the mirror or as the recipe names it' "$W/none/log"
then ok "control: without the fallback the step fails"; else bad "control: no fallback"; tail -n 5 "$W/none/log"; fi

# pax-utils' recipe last changed in March 2026, before the history the fallback reads.
copy old; miss old pax-utils
run old
if passed old && grep -q 'The mirror does not give .*pax-utils' "$W/old/log" && diff -r "$W/mirror/licences" "$W/old/licences"
then ok "a recipe unchanged for longer than the history read is still found"; else bad "an old recipe"; tail -n 8 "$W/old/log"; fi

# A version the branch has not held in that time: the build fails and says why, and publishes nothing without the texts.
copy absent; miss absent
change absent alpine-licences.sh 's|from_recipe "${origin}" "${version}-${release}"|from_recipe "${origin}" "0.0.1-r0"|'
run absent
if ! passed absent && grep -q 'No aports commit for apk-tools 0.0.1-r0 in the last 120 days of the branch' "$W/absent/log" \
	&& grep -q 'Could not download .*apk-tools.*from the mirror or as the recipe names it' "$W/absent/log" \
	&& ! grep -q '^apk-tools ' "$W/absent/licences/LICENCE-SOURCES.txt"
then ok "a version outside the history read fails the build with its reason"; else bad "an absent version"; tail -n 8 "$W/absent/log"; fi

# The recipe's checksum for the archive is replaced after it is read from aports.
tamper() { miss "$1"; change "$1" alpine-sources.sh 's|^\tgit archive .*|&\n\tsed -i "/^[0-9a-f]\\{128\\}  apk-tools-v/s/^[0-9a-f]\\{128\\}/$(printf %0128d 0)/" "${out}/aports/${origin}/APKBUILD"|'; }
copy checksum; tamper checksum
run checksum
if ! passed checksum && grep -q 'Source files not fetched for apk-tools' "$W/checksum/log"; then ok "a file that does not match the recipe's sha512 fails the step"
else bad "checksum"; tail -n 8 "$W/checksum/log"; fi

copy unchecked; tamper unchecked
# Right after the script installs abuild, abuild's own checksum check is taken out of it.
cat > "$W/without-check" <<'PATCH'
sed -i 's/if \[ "$sumalgo" != none \]; then/if false; then/' /usr/bin/abuild
grep -q 'if false; then' /usr/bin/abuild
PATCH
change unchecked alpine-sources.sh "/^apk add --no-cache -q abuild git /r $W/without-check"
run unchecked
if passed unchecked; then ok "control: with abuild's checksum check removed, the same file is accepted"
else bad "control: unchecked"; tail -n 8 "$W/unchecked/log"; fi

copy kept; miss kept; change kept alpine-sources.sh '/^apk del -q abuild git/d'
run kept
if passed kept && ! diff -q "$W/kept/state-before" "$W/kept/state-after" > /dev/null; then ok "control: without the removal the tool stays in the image"
else bad "control: removal"; fi

[ "$fail" -eq 0 ] && echo "alpine-licences: every case behaves as stated"
exit "$fail"
