#!/bin/bash
# Fails when a Docker Hub repository can be read without logging in, so an image
# that has not passed the field test never ends up in a public repository. The CD
# runs it before anything is pushed (with a tag that does not exist) and again on
# the -rc tag.
# With an anonymous token, a private or missing repository answers 401; a public one
# answers 200 for an existing tag and 404 for a missing one.
# Usage: scripts/ci/assert_private.sh <namespace/repository> <tag>
set -euo pipefail

REPO="${1:?usage: assert_private.sh <namespace/repository> <tag>}"
TAG="${2:?usage: assert_private.sh <namespace/repository> <tag>}"

# An anonymous token is issued for any repository; it only grants pull on public ones
token=$(curl -fsS "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$REPO:pull" \
    | sed -nE 's/.*"token":"([^"]+)".*/\1/p')
[[ -n "$token" ]] || { echo "::error::could not get an anonymous Docker Hub token" >&2; exit 1; }

status=$(curl -s -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer $token" \
    -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
    "https://registry-1.docker.io/v2/$REPO/manifests/$TAG")
case "$status" in
    401|403)
        echo "docker.io/$REPO cannot be read anonymously (HTTP $status): it is private, or not created yet." ;;
    200|404)
        echo "::error::docker.io/$REPO can be read without logging in (HTTP $status). Make it private on Docker Hub." >&2
        exit 1 ;;
    *)
        echo "::error::unexpected HTTP $status while checking $REPO:$TAG" >&2
        exit 1 ;;
esac
