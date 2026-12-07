#!/bin/sh
# complete (K-REG-5): gives one PHP line its completion tag, <line>-complete-<12-character commit>, once all four of its
# builds exist and are this run's own. Mamluk's promotion pipeline is triggered by the completion tag alone: it never sees
# a build whose four indexes are not all there, and no deleted build is ever the newest version it knows.
#
# Each index job of the run records the digest of the index it pushed (the index action's artifact). For each of sources,
# runtime, build and alpine this script requires that record, reads the registry tag <line>-<image>-<commit> and requires
# its digest to be the recorded one. A tag that is absent, or that holds an earlier run's build of the same commit, is a
# failure: no completion tag is pushed, and the missing build is reported by build-watch (K-REG-1) as before.
#
# The completion image is a minimal image whose one file names the commit, the run and the four digests, so that a rebuild
# of the same commit gives a new digest and the tag, moved to it, is a new version for the pipeline. It carries no source
# and is not attested: it is a trigger, and nothing trusts it. The four builds it names are checked, in full, by the
# pipeline.
#
# Environment (all required except those with a default):
#   LINE        the PHP line, for example 8.5
#   SHA         the full commit of the run
#   INDEX_DIR   a directory holding sources, runtime, build and alpine, each a file with the index digest of this run
#   RUN_ID, RUN_ATTEMPT   the run, written into the completion image
#   WORK        a scratch directory (default: a new temporary directory)
#   REPOSITORY  default ghcr.io/kipchak-dev/runtime-builds
#   SKOPEO      default skopeo; DOCKER default docker (so that tests can stand in for both)
set -u
LINE="${LINE:?LINE must name the PHP line}"
SHA="${SHA:?SHA must be the commit}"
INDEX_DIR="${INDEX_DIR:?INDEX_DIR must name the directory of index digests}"
RUN_ID="${RUN_ID:?RUN_ID is required}"
RUN_ATTEMPT="${RUN_ATTEMPT:?RUN_ATTEMPT is required}"
REPOSITORY="${REPOSITORY:-ghcr.io/kipchak-dev/runtime-builds}"
SKOPEO="${SKOPEO:-skopeo}"
DOCKER="${DOCKER:-docker}"
IMAGES="sources runtime build alpine"

fail() { echo "complete: FAILED: $1" >&2; exit 1; }

printf '%s\n' "$LINE" | grep -Eqx '8\.[0-9]+' || fail "LINE must look like 8.5, not '$LINE'"
printf '%s\n' "$SHA" | grep -Eqx '[0-9a-f]{40}' || fail "SHA must be 40 hexadecimal characters"
commit12="$(printf '%s' "$SHA" | cut -c1-12)"

WORK="${WORK:-$(mktemp -d)}"
mkdir -p "$WORK/context" || fail "no scratch directory"
: > "$WORK/context/run"
printf 'line %s\ncommit %s\nrun %s attempt %s\n' "$LINE" "$SHA" "$RUN_ID" "$RUN_ATTEMPT" >> "$WORK/context/run"

for i in $IMAGES; do
	f="$INDEX_DIR/$i"
	[ -s "$f" ] || fail "this run recorded no index digest for $LINE $i, so its build did not finish"
	recorded="$(tr -d '[:space:]' < "$f")"
	printf '%s\n' "$recorded" | grep -Eqx 'sha256:[0-9a-f]{64}' || fail "the recorded digest of $LINE $i is not a digest"
	tag="$LINE-$i-$commit12"
	raw="$WORK/$i.json"
	"$SKOPEO" inspect --raw "docker://$REPOSITORY:$tag" > "$raw" 2> "$WORK/$i.err" || fail "the build tag $tag cannot be read"
	[ -s "$raw" ] || fail "the build tag $tag is empty"
	actual="sha256:$(sha256sum < "$raw" | awk '{print $1}')"
	[ "$actual" = "$recorded" ] || fail "the build tag $tag holds $actual, not the $recorded that this run pushed: it is another run's build"
	printf '%s %s\n' "$i" "$recorded" >> "$WORK/context/run"
done

printf 'FROM scratch\nCOPY run /run\n' > "$WORK/context/Dockerfile"
tag="$LINE-complete-$commit12"
echo "complete: the four $LINE builds of $commit12 are this run's own; pushing $REPOSITORY:$tag"
"$DOCKER" buildx build --provenance=false --sbom=false --push -t "$REPOSITORY:$tag" "$WORK/context" || fail "the completion tag could not be pushed"
echo "complete: $REPOSITORY:$tag pushed"
