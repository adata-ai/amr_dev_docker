#!/bin/bash
# Builds the development image.
# Usage: bash docker/scripts/build.sh [TAG]      (TAG defaults to "humble")

IMAGE_NAME="amr_ros2_dev"
IMAGE_TAG="${1:-humble}"
FULL_IMAGE_NAME="${IMAGE_NAME}:${IMAGE_TAG}"

# The container user gets the UID and GID of the user running this script
if [[ "$(id -u)" -eq 0 ]]; then
    echo "Error: run this script as a normal user, without sudo." >&2
    exit 1
fi

echo "Image:          $FULL_IMAGE_NAME"
echo "Container user: amr ($(id -u):$(id -g))"

# Build context: the docker folder (the parent of this scripts folder)
SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
DOCKER_DIR=$( cd -- "$SCRIPT_DIR/.." &> /dev/null && pwd )
DOCKERFILE_PATH="$DOCKER_DIR/dockerfile/dockerfile_amr_dev_arm64"

if [[ -n "$(docker images -q "$FULL_IMAGE_NAME" 2> /dev/null)" ]]; then
    echo "Existing image '$FULL_IMAGE_NAME' found."
    read -p "Delete it before building? (y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        docker rmi "$FULL_IMAGE_NAME" || echo "Could not delete the old image; delete it manually."
    fi
fi

ARCH=$(uname -m)
echo "Detected architecture: $ARCH"

BUILD_ARGS=(--network=host
            --build-arg "HOST_UID=$(id -u)" --build-arg "HOST_GID=$(id -g)"
            -t "$FULL_IMAGE_NAME" -f "$DOCKERFILE_PATH" "$DOCKER_DIR")

if [[ "$ARCH" == "aarch64" || "$ARCH" == "arm64" ]]; then
    BUILD_CMD=(docker build "${BUILD_ARGS[@]}")
elif [[ "$ARCH" == "x86_64" ]]; then
    # Cross-build the arm64 image for the MIC-732. --load keeps it in 'docker images'.
    if ! docker buildx version > /dev/null 2>&1; then
        echo "Error: 'docker buildx' is needed to build an arm64 image on x86_64." >&2
        exit 1
    fi
    BUILD_CMD=(docker buildx build --platform linux/arm64 --load "${BUILD_ARGS[@]}")
else
    echo "Error: unsupported architecture: $ARCH" >&2
    exit 1
fi

if "${BUILD_CMD[@]}"; then
    echo "Image '$FULL_IMAGE_NAME' built."
else
    echo "Error: image build failed." >&2
    exit 1
fi
