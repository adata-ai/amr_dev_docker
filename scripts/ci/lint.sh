#!/bin/bash
# Static checks: hadolint for the Dockerfile, shellcheck for the scripts, actionlint
# for the workflows. Each tool runs from an image pinned by digest.
# Usage: scripts/ci/lint.sh   (from anywhere in the repository)
set -euo pipefail

HADOLINT=hadolint/hadolint@sha256:30a8fd2e785ab6176eed53f74769e04f125afb2f74a6c52aef7d463583b6d45e   # v2.12.0
SHELLCHECK=koalaman/shellcheck@sha256:2097951f02e735b613f4a34de20c40f937a6c8f18ecb170612c88c34517221fb # v0.10.0
ACTIONLINT=rhysd/actionlint@sha256:887a259a5a534f3c4f36cb02dca341673c6089431057242cdc931e9f133147e9    # 1.7.7

REPO_DIR=$(git -C "$( dirname -- "${BASH_SOURCE[0]}" )" rev-parse --show-toplevel)
cd "$REPO_DIR"

echo "=== hadolint"
docker run --rm -v "$REPO_DIR:/repo:ro" -w /repo "$HADOLINT" \
    hadolint --config .hadolint.yaml dockerfile/dockerfile_amr_dev_arm64

echo "=== shellcheck"
docker run --rm -v "$REPO_DIR:/mnt:ro" -w /mnt "$SHELLCHECK" \
    --external-sources scripts/*.sh scripts/ci/*.sh

echo "=== actionlint"
docker run --rm -v "$REPO_DIR:/repo:ro" -w /repo "$ACTIONLINT" -color

echo "Lint passed."
