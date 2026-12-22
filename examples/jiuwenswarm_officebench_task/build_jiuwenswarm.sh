#!/usr/bin/env bash
# Build the Jiuwenswarm Agent image.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE_NAME="${JIUWENSWARM_IMAGE:-jiuwenswarm}"
IMAGE_TAG="${JIUWENSWARM_TAG:-0.1}"
PBS_ARCH="${PBS_ARCH:-$(uname -m)}"
PIP_INDEX_URL="${PIP_INDEX_URL:-}"
REGISTRY=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --registry) REGISTRY="${2%/}"; shift 2 ;;
        --pip-index) PIP_INDEX_URL="$2"; shift 2 ;;
        *) echo "Unknown arg: $1" >&2; exit 1 ;;
    esac
done

IMAGE="$IMAGE_NAME:$IMAGE_TAG"
BUILD_ARGS=(-t "$IMAGE" --build-arg "PBS_ARCH=$PBS_ARCH")
if [[ -n "$PIP_INDEX_URL" ]]; then
    BUILD_ARGS+=(--build-arg "PIP_INDEX_URL=$PIP_INDEX_URL")
fi
if [[ -n "$REGISTRY" ]]; then
    FULL_TAG="$REGISTRY/$IMAGE"
    BUILD_ARGS+=(-t "$FULL_TAG")
fi

echo "==> Building Jiuwenswarm Agent image: $IMAGE"
docker build -f "$SCRIPT_DIR/Dockerfile.jiuwenswarm" "${BUILD_ARGS[@]}" "$SCRIPT_DIR/"
if [[ -n "$REGISTRY" ]]; then
    echo "==> Pushing: $FULL_TAG"
    docker push "$FULL_TAG"
fi
