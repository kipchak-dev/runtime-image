#!/bin/sh
# T1 to T5 (K-REG-5): complete.sh with a registry and a docker that are files. A completion tag is pushed only when all four
# builds are this run's own; each failure leaves no completion tag. Each guard has a negative control: the script with the
# guard removed must fail the case that reads it. No network.
#
#   sh .github/complete/complete-test.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="${SCRIPT:-$HERE/complete.sh}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
fail=0
SHA=0123456789abcdef0123456789abcdef01234567
C12=0123456789ab

check() { # check NAME EXPECTED ACTUAL
	if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (expected '$2', got '$3')"; fail=1; fi
}

# The stand-ins. skopeo reads a tag from $REG/<tag>; docker records its arguments and the context's run file.
mkdir -p "$W/bin"
cat > "$W/bin/skopeo" <<'SK'
#!/bin/sh
# skopeo inspect --raw docker://repo:tag
ref="${3#docker://}"; tag="${ref##*:}"
[ -f "$REG/$tag" ] && cat "$REG/$tag" || { echo "manifest unknown" >&2; exit 1; }
SK
cat > "$W/bin/docker" <<'DK'
#!/bin/sh
echo "$*" >> "$LOG/docker.args"
for a in "$@"; do ctx="$a"; done
cp "$ctx/run" "$LOG/run.$(date +%s%N)" 2>/dev/null
exit "${DOCKER_STATUS:-0}"
DK
chmod +x "$W/bin/skopeo" "$W/bin/docker"

# world DIR: four builds in the registry, with this run's digests recorded.
world() {
	d="$1"; rm -rf "$d"; mkdir -p "$d/reg" "$d/idx" "$d/log"
	for i in sources runtime build alpine; do
		printf 'index of %s, run one\n' "$i" > "$d/reg/8.5-$i-$C12"
		printf 'sha256:%s\n' "$(sha256sum < "$d/reg/8.5-$i-$C12" | awk '{print $1}')" > "$d/idx/$i"
	done
}
run() { # run SCRIPT DIR [RUN_ID]: the exit status
	REG="$2/reg" LOG="$2/log" PATH="$W/bin:$PATH" SKOPEO="$W/bin/skopeo" DOCKER="$W/bin/docker" \
		LINE=8.5 SHA="$SHA" INDEX_DIR="$2/idx" RUN_ID="${3:-1001}" RUN_ATTEMPT=1 WORK="$2/work" \
		sh "$1" > "$2/stdout" 2> "$2/stderr"
	echo $?
}
pushed() { [ -s "$1/log/docker.args" ] && echo yes || echo no; }

suite() { # suite SCRIPT TAG
	s="$1"; t="$2"
	world "$W/a"
	check "$t all four are this run's own: exit 0" 0 "$(run "$s" "$W/a")"
	check "$t the completion tag is pushed" "yes" "$(grep -q -- "-t ghcr.io/kipchak-dev/runtime-builds:8.5-complete-$C12" "$W/a/log/docker.args" && grep -q -- '--push' "$W/a/log/docker.args" && echo yes || echo no)"
	check "$t the pushed image names the four digests and the run" "yes" "$(grep -q 'run 1001 attempt 1' "$W/a/log/run."* && [ "$(grep -c '^\(sources\|runtime\|build\|alpine\) sha256:' "$W/a/log/run."*)" = 4 ] && echo yes || echo no)"

	world "$W/b"; rm "$W/b/reg/8.5-alpine-$C12"
	check "$t a missing build tag fails, and says it cannot be read" "yes" "$([ "$(run "$s" "$W/b")" = 1 ] && grep -q 'cannot be read' "$W/b/stderr" && echo yes || echo no)"
	check "$t and pushes nothing" "no" "$(pushed "$W/b")"

	world "$W/c"; printf 'index of build, an earlier run\n' > "$W/c/reg/8.5-build-$C12"
	check "$t a tag that holds an earlier run's build fails" 1 "$(run "$s" "$W/c")"
	check "$t and pushes nothing (earlier run)" "no" "$(pushed "$W/c")"
	check "$t and says which tag" "yes" "$(grep -q '8.5-build-' "$W/c/stderr" && grep -q "another run's build" "$W/c/stderr" && echo yes || echo no)"

	world "$W/d"; rm "$W/d/idx/runtime"
	check "$t an index job that recorded nothing fails, and says so" "yes" "$([ "$(run "$s" "$W/d")" = 1 ] && grep -q 'recorded no index digest' "$W/d/stderr" && echo yes || echo no)"
	check "$t and pushes nothing (no record)" "no" "$(pushed "$W/d")"

	world "$W/e"; echo notadigest > "$W/e/idx/sources"
	check "$t a record that is not a digest fails" 1 "$(run "$s" "$W/e")"

	world "$W/f"; DOCKER_STATUS=1 run "$s" "$W/f" > /dev/null
	check "$t a push that fails fails the job" 1 "$(DOCKER_STATUS=1 run "$s" "$W/f")"

	world "$W/g"; run "$s" "$W/g" 1001 > /dev/null; mkdir -p "$W/g/log2"; LOG="$W/g/log2" run "$s" "$W/g" 1002 > /dev/null
	check "$t a rebuild of the same commit gives different content" "yes" "$([ "$(cat "$W/g/log/run."* | grep -c '^run ')" -ge 2 ] && [ "$(cat "$W/g/log/run."* | grep '^run ' | sort -u | wc -l)" -ge 2 ] && echo yes || echo no)"
}

suite "$SCRIPT" "script:"

control() { # control NAME SED_EXPRESSION
	sed "$2" "$SCRIPT" > "$W/mutant.sh"
	if cmp -s "$SCRIPT" "$W/mutant.sh"; then echo "FAIL control $1 did not change the script"; fail=1; return; fi
	n="$(suite "$W/mutant.sh" "mutant:" | grep -c '^FAIL')"
	if [ "$n" -gt 0 ]; then echo "ok   control $1: the mutant fails $n case(s)"; else echo "FAIL control $1: the mutant passes every case"; fail=1; fi
}
control "the digest of the tag is not compared with the record" 's/\[ "\$actual" = "\$recorded" \]/true/'
control "a missing record is not a failure" 's/\[ -s "\$f" \]/true/'
control "an unreadable tag is not a failure" 's/|| fail "the build tag \$tag cannot be read"/|| true/'
control "the push is not checked" 's/|| fail "the completion tag could not be pushed"/|| true/'
control "the run is not written into the image" 's/printf .line %s\\ncommit %s\\nrun %s attempt %s\\n. "\$LINE" "\$SHA" "\$RUN_ID" "\$RUN_ATTEMPT"/printf "line %s\\ncommit %s\\n" "$LINE" "$SHA"/'

[ "$fail" -eq 0 ] && echo "all complete tests passed" || echo "complete tests FAILED"
exit "$fail"
