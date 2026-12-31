#!/bin/bash
# Copies a field-tested -rc image to the public latest tag, without rebuilding it.
# Run by promote.yml. Inputs come from the environment:
#   TAG          release tag vX.Y.Z
#   ROLLBACK     "true" to allow replacing latest with an older version
#   RD_TOKEN     Docker Hub token of adatarobotrd (read)
#   RELEASE_TOKEN Docker Hub token of adatarobot (read and write)
#   GH_TOKEN     GitHub token, to add the result to the release notes (optional)
set -euo pipefail

RD_NS=adatarobotrd
RELEASE_NS=adatarobot
IMAGE=amr_ros2_dev
: "${TAG:?}" "${RD_TOKEN:?}" "${RELEASE_TOKEN:?}"
ROLLBACK="${ROLLBACK:-false}"

if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "::error::$TAG is not a release tag vX.Y.Z" >&2
    exit 1
fi
SRC="docker.io/$RD_NS/$IMAGE:$TAG-rc"
DST="docker.io/$RELEASE_NS/$IMAGE:latest"

# Both repositories are on docker.io but belong to different accounts, so the
# credentials are keyed by namespace in one auth file (containers-auth.json).
AUTH_FILE=$(mktemp)
trap 'rm -f "$AUTH_FILE"' EXIT
b64() { printf '%s' "$1" | base64 -w0; }
cat > "$AUTH_FILE" << JSON
{"auths": {
  "docker.io/$RD_NS": {"auth": "$(b64 "$RD_NS:$RD_TOKEN")"},
  "docker.io/$RELEASE_NS": {"auth": "$(b64 "$RELEASE_NS:$RELEASE_TOKEN")"}
}}
JSON

# Callers use these in "if" and "$( )", where set -e does not apply, so every step
# returns its own failure.
digest_of() {
    local raw status=0
    raw=$(mktemp)
    skopeo inspect --authfile "$AUTH_FILE" --raw "docker://$1" > "$raw" \
        && skopeo manifest-digest "$raw" || status=$?
    rm -f "$raw"
    return "$status"
}
version_of() {
    skopeo --override-os linux --override-arch arm64 inspect --authfile "$AUTH_FILE" \
        --format '{{index .Labels "org.opencontainers.image.version"}}' "docker://$1"
}

echo "=== Source $SRC"
if ! src_digest=$(digest_of "$SRC"); then
    echo "::error::$SRC was not found. Was the CD for $TAG successful?" >&2
    exit 1
fi
src_version=$(version_of "$SRC")
echo "digest $src_digest, version $src_version"
[[ "$src_version" == "$TAG" ]] || { echo "::error::$SRC is labelled $src_version, not $TAG" >&2; exit 1; }

echo "=== Current $DST"
err=$(mktemp)
if cur_digest=$(digest_of "$DST" 2> "$err"); then
    cur_version=$(version_of "$DST")
    echo "digest $cur_digest, version $cur_version"
elif grep -qiE 'manifest unknown|not found' "$err"; then
    cur_digest=""
    cur_version=""
    echo "no latest yet; this is the first release"
else
    cat "$err" >&2
    echo "::error::could not read $DST. If docker.io/$RELEASE_NS/$IMAGE does not exist yet, create it as a public repository first." >&2
    exit 1
fi

if [[ "$cur_digest" == "$src_digest" ]]; then
    echo "latest is already $TAG ($src_digest); nothing to do."
    exit 0
fi
if [[ -n "$cur_version" ]]; then
    if [[ "$cur_version" == "$TAG" ]]; then
        echo "::error::latest is labelled $TAG but has a different digest ($cur_digest)" >&2
        exit 1
    fi
    newest=$(printf '%s\n%s\n' "${cur_version#v}" "${TAG#v}" | sort -V | tail -n 1)
    if [[ "$newest" != "${TAG#v}" ]]; then
        if [[ "$ROLLBACK" != true ]]; then
            echo "::error::$TAG is older than the current latest ($cur_version). Run Promote by hand with rollback checked to roll back." >&2
            exit 1
        fi
        echo "Rolling back latest from $cur_version to $TAG."
    fi
fi

echo "=== Copy"
skopeo copy --all --preserve-digests --retry-times 3 --authfile "$AUTH_FILE" \
    "docker://$SRC" "docker://$DST"
new_digest=$(digest_of "$DST")
[[ "$new_digest" == "$src_digest" ]] || { echo "::error::latest has digest $new_digest, expected $src_digest" >&2; exit 1; }
echo "latest is now $TAG ($new_digest)."

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
        echo "### Promoted $TAG"
        echo
        echo "| | |"
        echo "|---|---|"
        echo "| From | \`$SRC\` |"
        echo "| To | \`$DST\` |"
        echo "| Digest | \`$src_digest\` |"
        echo "| Previous latest | ${cur_version:-none} |"
    } >> "$GITHUB_STEP_SUMMARY"
fi

if [[ -n "${GH_TOKEN:-}" ]] && gh release view "$TAG" > /dev/null 2>&1; then
    notes=$(mktemp)
    gh release view "$TAG" --json body --jq .body > "$notes"
    # shellcheck disable=SC2016  # the backticks are Markdown, not command substitution
    printf '\n## 已發布\n\n`%s`，digest `%s`（%s）\n' "$DST" "$src_digest" "$(date -u +%Y-%m-%dT%H:%MZ)" >> "$notes"
    gh release edit "$TAG" --notes-file "$notes" > /dev/null
    echo "Release notes of $TAG updated."
fi
