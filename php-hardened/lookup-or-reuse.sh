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

spc_status=0
# GitHub's allowance as the token sees it, before and after the lookups (K-REG-8): counts and times only.
${RATE_NOTE} "before the lookups" || true
lookups_from="$(date +%s)"
"${SPC}" check-update "${ARTIFACTS}" --json --no-motd 2> "${WORK}"/check-update.err > "${WORK}"/check-update.raw || spc_status=$?
lookups_seconds=$(( $(date +%s) - lookups_from ))
${RATE_NOTE} "after the lookups" || true
${TAKE} "${WORK}"/check-update.raw "${spc_status}" "${LOCK}" "${OUT}" "${WORK}"/check-update.err "${lookups_seconds}"
echo "lookup-or-reuse: the answer's sha256 is $(sha256sum "${OUT}" | cut -d' ' -f1)."
