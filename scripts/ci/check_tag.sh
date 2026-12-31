#!/bin/bash
# Lets the CD run only for a release tag vX.Y.Z on a commit that is on main, so a
# tag on another branch cannot skip the CI that guards main.
# Usage: scripts/ci/check_tag.sh <tag> <commit>   (needs the full history of main)
set -euo pipefail

TAG="${1:?usage: check_tag.sh <tag> <commit>}"
COMMIT="${2:?usage: check_tag.sh <tag> <commit>}"

if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "::error::$TAG is not a release tag vX.Y.Z" >&2
    exit 1
fi
git fetch --quiet origin main
if ! git merge-base --is-ancestor "$COMMIT" origin/main; then
    echo "::error::$TAG points to $COMMIT, which is not on main. Tag a commit on main." >&2
    exit 1
fi
echo "$TAG ($COMMIT) is on main."
