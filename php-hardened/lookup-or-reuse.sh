#!/bin/sh
# One lookup per job (K-REG-8, amendment 2, step A0). The runtime build of a job reuses the answer the source set build of
# the same job took, so that GitHub is asked once and a job reports one answer, not two that can differ.
#
#   lookup-or-reuse.sh SEED OUT LOCK ARTIFACTS
#
#   SEED       a directory; when it holds check-update.json, that file is the answer and no lookup is made
#   OUT        the answer file written (a JSON object, or {} when the seed is not one)
#   LOCK       sources.lock.json, as for take-check-update.sh
#   ARTIFACTS  the libraries to look up, as spc check-update takes them
#
# Without a seed it looks up as before: GitHub's allowance before and after, spc check-update, and take-check-update.sh.
# SPC, RATE_NOTE and TAKE name the three commands, for the test; they default to the build's own.
set -u
WORK="${LOOKUP_WORK:-/tmp}"
SEED="${1:?SEED}"; OUT="${2:?OUT}"; LOCK="${3:?LOCK}"; ARTIFACTS="${4:?ARTIFACTS}"
SPC="${SPC:-./bin/spc}"
RATE_NOTE="${RATE_NOTE:-php -n /usr/local/bin/github-rate-note.php}"
TAKE="${TAKE:-sh /usr/local/bin/take-check-update.sh}"
PROBE="${PROBE:-php -n /usr/local/bin/github-probe.php}"
DLPROBE="${DLPROBE:-sh /usr/local/bin/download-probe.sh}"
# K-REG-1: the GNU file lists are read through ftpmirror.gnu.org, which sends a runner to any mirror. One mirror (24 December 2026,
# mirror.keystealth.org) served an incomplete certificate chain, so curl refused it (exit 60) on every try. After such a refusal
# the remaining tries read the lists from ftp.gnu.org, GNU's own host, whose chain is complete; the check itself stays on. The
# configuration is put back after the lookups, so nothing else sees the change.
SPCCONFIG="${SPCCONFIG:-config}"
GNU_VIA='https://ftpmirror.gnu.org/gnu/'; GNU_OWN='https://ftp.gnu.org/gnu/'
switched=0

if [ -f "${SEED}/check-update.json" ]; then
	if jq -e 'type == "object"' "${SEED}/check-update.json" > /dev/null 2>&1; then
		cp "${SEED}/check-update.json" "${OUT}"
		echo "lookup-or-reuse: the lookups of the source set build are used; none is made in this stage (the answer's sha256 is $(sha256sum "${OUT}" | cut -d' ' -f1))."
	else
		echo '{}' > "${OUT}"
		echo "lookup-or-reuse: the answer of the source set build is not a JSON object, so every lookup reads as failed; none is made in this stage."
	fi
	exit 0
fi

# K-REG-8: spc's request for one library's release list can hang (952 s for unicode-org/icu, then "Download failed") while
# the same address answers in under a second a moment later. Each try is bounded and a failed try is repeated, at most
# LOOKUP_TRIES tries in all (default 3, each at most LOOKUP_SECONDS, default 300, with LOOKUP_PAUSE seconds between, default
# 20). The log says each try. The last try's answer is kept, as before.
TRIES="${LOOKUP_TRIES:-3}"; LIMIT="${LOOKUP_SECONDS:-300}"; PAUSE="${LOOKUP_PAUSE:-20}"
BOUND=""
if command -v timeout > /dev/null 2>&1; then BOUND="timeout ${LIMIT}"; fi
# GitHub's allowance as the token sees it, before and after the lookups (K-REG-8): counts and times only.
${RATE_NOTE} "before the lookups" || true
lookups_from="$(date +%s)"
try=1
while :; do
	spc_status=0
	${BOUND} "${SPC}" check-update "${ARTIFACTS}" --json --no-motd 2> "${WORK}"/check-update.err > "${WORK}"/check-update.raw || spc_status=$?
	if [ "${spc_status}" = 0 ] || [ "${try}" -ge "${TRIES}" ]; then break; fi
	echo "lookup-or-reuse: try ${try} of ${TRIES} failed (exit status ${spc_status}); spc said: $(tail -n 3 "${WORK}"/check-update.err 2> /dev/null | tr '\n' ' ' | cut -c1-300)"
	# K-REG-1: a file list that "no version parsed" names is requested once more and its answer is logged (status, final address,
	# size, first bytes), because spc's own message does not say what the address answered. It only reports.
	probe_out="$(${DLPROBE} "${WORK}"/check-update.err 2>&1 || true)"
	[ -z "${probe_out}" ] || printf '%s\n' "${probe_out}"
	if [ "${switched}" = 0 ] && printf '%s' "${probe_out}" | grep -q 'curl: (60)' && [ -d "${SPCCONFIG}" ] \
		&& grep -rlq "${GNU_VIA}" "${SPCCONFIG}" 2> /dev/null; then
		rm -rf "${WORK}"/config.before-gnu && cp -a "${SPCCONFIG}" "${WORK}"/config.before-gnu \
			&& grep -rlZ "${GNU_VIA}" "${SPCCONFIG}" | xargs -0 -r sed -i "s#${GNU_VIA}#${GNU_OWN}#g" && switched=1 \
			&& echo "lookup-or-reuse: the mirror was refused for its certificate (curl 60); the next tries read the GNU file lists from ${GNU_OWN}."
	fi
	sleep "${PAUSE}"
	try=$((try + 1))
done
if [ "${switched}" = 1 ]; then
	rm -rf "${SPCCONFIG}" && cp -a "${WORK}"/config.before-gnu "${SPCCONFIG}" && rm -rf "${WORK}"/config.before-gnu \
		&& echo "lookup-or-reuse: the configuration is back as it was."
fi
[ "${spc_status}" = 0 ] || ${DLPROBE} "${WORK}"/check-update.err || true
[ "${try}" -le 1 ] || echo "lookup-or-reuse: the answer is that of try ${try} of ${TRIES} (exit status ${spc_status})."
lookups_seconds=$(( $(date +%s) - lookups_from ))
${RATE_NOTE} "after the lookups" || true
${TAKE} "${WORK}"/check-update.raw "${spc_status}" "${LOCK}" "${OUT}" "${WORK}"/check-update.err "${lookups_seconds}"

# Step A2 (K-REG-8, amendment 2): when the lookups failed, or a library other than the two known gaps (sqlite and frankenphp,
# which have no version to look up) has no result, spc's error names a GitHub address but not why the request failed. One
# direct request to that address says: status, Retry-After, the x-ratelimit headers, and whether the token was sent.
unexpected="$(jq -r '[to_entries[] | select((.value | type) == "object" and ((.value.new // "") == "")) | .key] - ["sqlite", "frankenphp"] | length' "${OUT}" 2> /dev/null || echo 0)"
if [ "${spc_status}" != 0 ] || [ "${unexpected:-0}" != 0 ]; then
	address="$(grep -ao 'https://api\.github\.com/[A-Za-z0-9._~:/?&=%+,@-]*' "${WORK}"/check-update.err 2> /dev/null | head -n 1)"
	if [ -n "${address}" ]; then
		${PROBE} "${address}" || true
	else
		echo "lookup-or-reuse: the lookups failed, and spc's error names no GitHub address, so no probe is made."
	fi
fi
echo "lookup-or-reuse: the answer's sha256 is $(sha256sum "${OUT}" | cut -d' ' -f1)."
