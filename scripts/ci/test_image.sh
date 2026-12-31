#!/bin/bash
# Runs image_test.sh inside an image and reports the image size.
# Usage: scripts/ci/test_image.sh <image>
set -euo pipefail

IMAGE="${1:?usage: test_image.sh <image>}"
SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

docker run --rm -i "$IMAGE" bash -s < "$SCRIPT_DIR/image_test.sh"

size=$(docker image inspect -f '{{.Size}}' "$IMAGE")
size_gb=$(awk -v b="$size" 'BEGIN {printf "%.2f", b / 1e9}')
echo "Image size: $size_gb GB"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    echo "Image size: **$size_gb GB**" >> "$GITHUB_STEP_SUMMARY"
fi
# The image is about 5 GB; a much larger one usually means build files were left in a layer
if awk -v b="$size" 'BEGIN {exit !(b > 7e9)}'; then
    echo "::warning::The image is $size_gb GB, above the 7 GB warning level"
fi
