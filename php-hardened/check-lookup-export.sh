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
# word. So: the log of the export holds no line of a lookup, and the answer is there and is a JSON object. Anything else
# stops the job (exit status 1) and says why. The answer's sha256 is printed, to be read beside the one the source set
# build printed.
set -u
LOG="${1:?EXPORT_LOG}"; DIR="${2:?DIR}"
if [ ! -r "${LOG}" ]; then echo "check-lookup-export: the log of the export is not readable, so nothing is proved." >&2; exit 1; fi
if grep -aq -e 'before the lookups' -e 'after the lookups' "${LOG}"; then
	echo "check-lookup-export: the export ran the lookups again (a cache miss), so the job has made two lookups. Stopping." >&2
	exit 1
fi
if ! jq -e 'type == "object"' "${DIR}/check-update.json" > /dev/null 2>&1; then
	echo "check-lookup-export: ${DIR}/check-update.json is missing or is not a JSON object. Stopping." >&2
	exit 1
fi
echo "check-lookup-export: the export made no lookup; the answer's sha256 is $(sha256sum "${DIR}/check-update.json" | cut -d' ' -f1)."
