#!/bin/sh
# One lookup per job (K-REG-8, amendment 2, step A0): proves that the export of the lookup answer made no lookup of its own.
#
#   check-lookup-export.sh EXPORT_LOG DIR
#
#   EXPORT_LOG  the log of the build that exported the answer (docker buildx history logs)
#   DIR         the directory it exported to
#
# The export reads the stage the source set build ran, and with the same inputs BuildKit takes it from that build's cache.
# On a cache miss it would run the stage again, and with it the lookups, and "one lookup per job" would fail without a
# word. So the check needs POSITIVE proof and fails closed: the step that runs after-compile.sh (the lookups) must be in the
# log and be marked CACHED, exactly once. No such step, more than one, a step that is not CACHED, a lookup line, an
# empty or unreadable log, or a missing answer all stop the job (exit status 1) and say why. The answer's sha256 is printed,
# to be read beside the one the source set build printed.
set -u
LOG="${1:?EXPORT_LOG}"; DIR="${2:?DIR}"
if [ ! -r "${LOG}" ]; then echo "check-lookup-export: the log of the export is not readable, so nothing is proved." >&2; exit 1; fi
if grep -aq -e 'before the lookups' -e 'after the lookups' "${LOG}"; then
	echo "check-lookup-export: the export ran the lookups again (a cache miss), so the job has made two lookups. Stopping." >&2
	exit 1
fi
steps="$(grep -aoE '#[0-9]+ \[binary [0-9]+/[0-9]+\] RUN .*after-compile\.sh[[:space:]]*$' "${LOG}" | sed -E 's/^(#[0-9]+) .*/\1/' | sort -u)"
if [ -z "${steps}" ] || [ "$(printf '%s\n' "${steps}" | wc -l | tr -d ' ')" != 1 ]; then
	echo "check-lookup-export: the log does not show exactly one step that runs after-compile.sh, so nothing proves the lookups were not made again. Stopping." >&2
	exit 1
fi
if ! grep -aqE "^(.*[[:space:]])?${steps} CACHED[[:space:]]*$" "${LOG}"; then
	echo "check-lookup-export: the step that runs after-compile.sh (${steps}) is not marked CACHED. Stopping." >&2
	exit 1
fi
if ! jq -e 'type == "object"' "${DIR}/check-update.json" > /dev/null 2>&1; then
	echo "check-lookup-export: ${DIR}/check-update.json is missing or is not a JSON object. Stopping." >&2
	exit 1
fi
echo "check-lookup-export: the export made no lookup; the answer's sha256 is $(sha256sum "${DIR}/check-update.json" | cut -d' ' -f1)."
