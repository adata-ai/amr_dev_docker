#!/bin/bash
# Decides what the CD does about an existing -rc tag. The -rc tag is only set after
# the image passed its tests, so an -rc built from this same commit is trusted: a
# re-run skips the build and goes on to the remaining steps. An -rc from another
# commit may be under field test and is never replaced.
# Writes exists=true|false and digest=<digest> to $GITHUB_OUTPUT.
# Usage: scripts/ci/check_existing_rc.sh <namespace/repository> <tag> <commit>
set -euo pipefail

REPO="${1:?usage: check_existing_rc.sh <namespace/repository> <tag> <commit>}"
TAG="${2:?}"
COMMIT="${3:?}"
OUT="${GITHUB_OUTPUT:-/dev/stdout}"

if ! digest=$(docker buildx imagetools inspect "$REPO:$TAG-rc" --format '{{.Manifest.Digest}}' 2> /dev/null); then
    echo "$REPO:$TAG-rc does not exist yet."
    echo "exists=false" >> "$OUT"
    exit 0
fi
revision=$(docker buildx imagetools inspect "$REPO:$TAG-rc" \
    --format '{{ index (index .Image "linux/arm64").Config.Labels "org.opencontainers.image.revision" }}')
if [[ "$revision" != "$COMMIT" ]]; then
    echo "::error::$REPO:$TAG-rc already exists and was built from ${revision:-an unknown commit}, not $COMMIT. It may be under field test; tag a new version instead." >&2
    exit 1
fi
echo "$REPO:$TAG-rc already exists for $COMMIT ($digest); the build is skipped."
{
    echo "exists=true"
    echo "digest=$digest"
} >> "$OUT"
