#!/usr/bin/env bash
# Build the OfficeBench image.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH_ROOT="${OFFICEBENCH_ROOT:-$(cd "$SCRIPT_DIR/../../../OfficeBench" && pwd)}"
IMAGE_NAME="${OFFICEBENCH_IMAGE:-officebench}"
IMAGE_TAG="${OFFICEBENCH_TAG:-0.1}"

REGISTRY=""
PIP_INDEX_URL="${PIP_INDEX_URL:-}"
REQUIREMENTS_FILE="${REQUIREMENTS_FILE:-requirements.txt}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --registry) REGISTRY="${2%/}"; shift 2 ;;
        --pip-index) PIP_INDEX_URL="$2"; shift 2 ;;
        *) echo "Unknown arg: $1" >&2; exit 1 ;;
    esac
done

IMAGE="$IMAGE_NAME:$IMAGE_TAG"
BUILD_ARGS=(-t "$IMAGE" --build-arg "REQUIREMENTS_FILE=$REQUIREMENTS_FILE")
if [[ -n "$PIP_INDEX_URL" ]]; then
    BUILD_ARGS+=(--build-arg "PIP_INDEX_URL=$PIP_INDEX_URL")
fi
if [[ -n "$REGISTRY" ]]; then
    FULL_TAG="$REGISTRY/$IMAGE"
    BUILD_ARGS+=(-t "$FULL_TAG")
fi

echo "==> Building OfficeBench image: $IMAGE"
docker build -f "$SCRIPT_DIR/Dockerfile.officebench" "${BUILD_ARGS[@]}" "$BENCH_ROOT/docker/"
if [[ -n "$REGISTRY" ]]; then
    echo "==> Pushing: $FULL_TAG"
    docker push "$FULL_TAG"
fi
