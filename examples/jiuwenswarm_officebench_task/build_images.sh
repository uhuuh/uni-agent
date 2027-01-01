#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ $# -eq 0 ]]; then
    echo "Usage: $0 {officebench|jiuwenswarm} [--officebench-root DIR] [--registry HOST] [--pip-index URL] [--if-missing]" >&2
    exit 2
fi
target="$1"
shift

officebench_root="${OFFICEBENCH_ROOT:-$HERE/../../my/dep/OfficeBench}"
registry=
if_missing=false
pip_index="${PIP_INDEX_URL:-}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --officebench-root) officebench_root="$2"; shift 2 ;;
        --if-missing) if_missing=true; shift ;;
        --registry) registry="${2%/}"; shift 2 ;;
        --pip-index) pip_index="$2"; shift 2 ;;
        *) echo "Usage: $0 {officebench|jiuwenswarm} [--officebench-root DIR] [--registry HOST] [--pip-index URL] [--if-missing]" >&2; exit 2 ;;
    esac
done

build_image() {
    local dockerfile="$1" context="$2" image="$3"
    shift 3
    if [[ "$if_missing" == true ]]; then
        if [[ -n "$registry" ]]; then
            docker manifest inspect --insecure "$registry/$image" >/dev/null 2>&1 && return 0
        else
            docker image inspect "$image" >/dev/null 2>&1 && return 0
        fi
    fi
    local args=(-t "$image" "$@")
    if [[ -n "$pip_index" ]]; then
        args+=(--build-arg "PIP_INDEX_URL=$pip_index")
    fi
    if [[ -n "$registry" ]]; then
        args+=(-t "$registry/$image")
    fi

    if [[ "$context" == - ]]; then
        tar -cf - -C "$officebench_root" apps tasks docker/{requirements.txt,setup_py.sh,docker.gitignore} \
            -C "$HERE" "$dockerfile" tools.py |
            docker build -f "$dockerfile" "${args[@]}" -
    else
        docker build -f "$HERE/$dockerfile" "${args[@]}" "$context"
    fi
    if [[ -n "$registry" ]]; then
        docker push "$registry/$image"
    fi
}

build_officebench() {
    build_image Dockerfile.officebench - \
        "${OFFICEBENCH_IMAGE:-officebench}:${OFFICEBENCH_TAG:-0.9}"
}

build_jiuwenswarm() {
    build_image Dockerfile.jiuwenswarm "$HERE" \
        "${JIUWENSWARM_IMAGE:-jiuwenswarm-new}:${JIUWENSWARM_TAG:-0.2-isolated-io-v3}" \
        --build-arg "PBS_ARCH=${PBS_ARCH:-$(uname -m)}"
}

if [[ "$target" == officebench ]]; then
    build_officebench
elif [[ "$target" == jiuwenswarm ]]; then
    build_jiuwenswarm
else
    echo "Unknown build target: $target (expected officebench or jiuwenswarm)" >&2
    exit 2
fi
