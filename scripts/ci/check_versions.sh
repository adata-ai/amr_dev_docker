#!/bin/bash
# Checks that the librealsense built in the Dockerfile has the major.minor version
# that the pinned realsense-ros asks for in find_package(realsense2 X.Y.Z).
# A mismatch still builds, but fails only when the camera node starts.
# Usage: scripts/ci/check_versions.sh   (from anywhere in the repository)
set -euo pipefail

REPO_DIR=$(git -C "$( dirname -- "${BASH_SOURCE[0]}" )" rev-parse --show-toplevel)
DOCKERFILE="$REPO_DIR/dockerfile/dockerfile_amr_dev_arm64"

arg() { sed -nE "s/^ARG $1=(.+)$/\1/p" "$DOCKERFILE"; }

sdk=$(arg LIBREALSENSE_VERSION)
ref=$(arg REALSENSE_ROS_REF)
[[ -n "$sdk" && -n "$ref" ]] || { echo "LIBREALSENSE_VERSION or REALSENSE_ROS_REF not found in $DOCKERFILE" >&2; exit 1; }

url="https://raw.githubusercontent.com/adata-ai/realsense-ros/$ref/realsense2_camera/CMakeLists.txt"
wanted=$(curl -fsSL "$url" | sed -nE 's/^find_package\(realsense2 ([0-9.]+)\).*/\1/p' | head -n 1)
[[ -n "$wanted" ]] || { echo "find_package(realsense2 ...) not found in $url" >&2; exit 1; }

have_mm=$(cut -d. -f1-2 <<< "${sdk#v}")
want_mm=$(cut -d. -f1-2 <<< "$wanted")
echo "Dockerfile librealsense: ${sdk#v}; realsense-ros $ref wants: $wanted"
if [[ "$have_mm" != "$want_mm" ]]; then
    echo "::error::librealsense ${sdk#v} does not match realsense-ros $ref, which wants $wanted" >&2
    exit 1
fi
echo "Versions match."
