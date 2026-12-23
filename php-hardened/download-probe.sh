#!/bin/sh
# Records what a file-list lookup returned when a source-set build failed on it (K-REG-1). static-php-cli reports
# "Failed to get <name> file list from <url>: no version parsed" and nothing of what the address answered; the failure
# of 21 December 2026 (libiconv, both attempts) could not be explained from the log for that reason. For each such
# line this requests the address once more, with no credential, and prints one line:
#   download-probe: <name> <url> status=<code> final=<address after redirects> size=<bytes> head=<first 200 bytes>
# The head has control characters removed. It only reports: it changes nothing that is built, never decides a retry,
# and always exits 0, so a failed probe cannot fail a build step.
#
#   download-probe.sh LOG
LOG="${1:-}"
[ -f "$LOG" ] || { echo "download-probe: no log '$LOG'"; exit 0; }
clean="$(mktemp)"; body="$(mktemp)"; trap 'rm -f "$clean" "$body"' EXIT
sed 's/\x1b\[[0-9;]*m//g; s/\^\[\[[0-9;]*m//g' "$LOG" > "$clean"
sed -n 's/.*Failed to get \([A-Za-z0-9_.+-]*\) file list from \(https\{0,1\}:\/\/[^ ]*\): no version parsed.*/\1 \2/p' "$clean" |
	sort -u | head -n 10 |
	while read -r name url; do
		url="${url%:}"
		out="$(curl -sSL --max-time 30 --max-filesize 1048576 -o "$body" -w '%{http_code} %{url_effective} %{size_download}' "$url" 2>&1)" || true
		status="${out%% *}"; rest="${out#* }"; final="${rest%% *}"; size="${rest#* }"
		case "$status" in [0-9][0-9][0-9]) ;; *) final=""; size=""; status="error: ${out}" ;; esac
		head="$(head -c 200 "$body" 2>/dev/null | tr -c '[:print:]' ' ' | tr -s ' ')"
		echo "download-probe: ${name} ${url} status=${status} final=${final} size=${size} head=${head}"
	done
exit 0
