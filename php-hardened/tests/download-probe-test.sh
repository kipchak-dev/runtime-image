#!/bin/sh
# T9 (K-REG-1): after a failed file-list lookup the probe records what the address answered. A local server answers
# three ways (a listing with versions, an error page with status 200 and no versions, a redirect to the listing); the
# probe's line must name the status, the final address and the start of the page for each, and must print nothing for
# a log with no such failure. The control is a probe that prints nothing: the same cases must then fail, and the test
# runs them to see that. No network beyond this machine.
#
#   sh php-hardened/tests/download-probe-test.sh
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; SERVER=""
trap '[ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null; rm -rf "$W"' EXIT
fail=0

python3 -I - "$W/port" <<'PY' &
import http.server, sys
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path == '/ok/':
            b = b'<html><a href="libiconv-1.18.tar.gz">libiconv-1.18.tar.gz</a></html>'
        elif self.path == '/busy/':
            b = b'<html><body>Service busy, try again later</body></html>'
        elif self.path == '/redir/':
            self.send_response(302); self.send_header('Location', '/ok/'); self.end_headers(); return
        else:
            self.send_response(404); self.end_headers(); return
        self.send_response(200); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
s = http.server.HTTPServer(('127.0.0.1', 0), H)
open(sys.argv[1], 'w').write(str(s.server_port))
s.serve_forever()
PY
SERVER=$!
n=0; while [ ! -s "$W/port" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
[ -s "$W/port" ] || { echo "FAIL: the local server did not start"; exit 1; }
BASE="http://127.0.0.1:$(cat "$W/port")"
ESC="$(printf '\033')"

run() { sh "${PROBE:-$HERE/download-probe.sh}" "$W/log" 2>&1; }
expect() { # expect PATTERN NAME
	if run | grep -qE -- "$1"; then echo "ok: $2"; else echo "FAIL: $2"; fail=1; fi
}
case_log() { printf '%s\n' "$@" > "$W/log"; }
cases() {
	case_log "#31 18.66 ${ESC}[31mCause: ${ESC}[37mFailed to get libiconv file list from ${BASE}/ok/: no version parsed${ESC}[0m"
	expect "download-probe: libiconv ${BASE}/ok/ status=200 final=${BASE}/ok/ size=[0-9]+ head=.*libiconv-1.18" "a listing with versions is recorded"
	case_log "#31 18.66 Cause: Failed to get libiconv file list from ${BASE}/busy/: no version parsed"
	expect "status=200 final=${BASE}/busy/ size=[0-9]+ head=.*Service busy" "an error page with status 200 shows its text"
	case_log "#31 18.66 Cause: Failed to get libiconv file list from ${BASE}/redir/: no version parsed"
	expect "status=200 final=${BASE}/ok/ " "a redirect names the final address"
	case_log "#31 18.66 Cause: Failed to get libiconv file list from ${BASE}/missing/: no version parsed"
	expect "status=404" "a missing address names its status"
	case_log "#31 18.66 Download failed: Download artifact 'zlib' failed."
	if [ -z "$(run)" ]; then echo "ok: a log with no file-list failure prints nothing"; else echo "FAIL: a log with no file-list failure printed a line"; fail=1; fi
	case_log "#31 18.66 Cause: Failed to get libiconv file list from http://127.0.0.1:1/x/: no version parsed"
	expect "download-probe: libiconv http://127.0.0.1:1/x/ status=error" "an unreachable address is recorded and does not stop the probe"
	if run > /dev/null; then echo "ok: the probe exits 0"; else echo "FAIL: the probe exited non-zero"; fail=1; fi
}

cases
[ "$fail" -eq 0 ] || exit 1

# Control: a probe that prints nothing must fail the cases that expect a line.
printf '#!/bin/sh\nexit 0\n' > "$W/silent.sh"
PROBE="$W/silent.sh" cases > "$W/control.out" 2>&1
if grep -q '^FAIL' "$W/control.out"; then echo "ok: control: a silent probe fails the cases"; else echo "FAIL: control: a silent probe passed every case"; exit 1; fi
echo "download-probe-test: all passed"
