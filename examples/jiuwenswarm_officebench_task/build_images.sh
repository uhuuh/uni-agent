#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
target=all
case "${1:-}" in
    all|officebench|jiuwenswarm) target="$1"; shift ;;
esac

registry=
if_missing=false
pip_index="${PIP_INDEX_URL:-}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --if-missing) if_missing=true; shift ;;
        --registry) registry="${2%/}"; shift 2 ;;
        --pip-index) pip_index="$2"; shift 2 ;;
        *) echo "Usage: $0 [all|officebench|jiuwenswarm] [--registry HOST] [--pip-index URL] [--if-missing]" >&2; exit 2 ;;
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

    docker build -f "$HERE/$dockerfile" "${args[@]}" "$context"
    if [[ -n "$registry" ]]; then
        docker push "$registry/$image"
    fi
}

build_officebench() (
    local bench="${OFFICEBENCH_ROOT:-$HERE/../../my/dep/OfficeBench}"
    local context officebench task part destination
    context="$(mktemp -d)"
    trap 'rm -rf -- "$context"' EXIT
    officebench="$context/officebench"
    mkdir -p "$context/docker" "$officebench/tasks" "$officebench/utils"
    cp -- "$bench"/docker/{requirements.txt,setup_py.sh,docker.gitignore} "$context/docker/"
    cp -- "$bench/evaluation.py" "$officebench/"
    cp -- "$bench/utils/evaluate.py" "$officebench/utils/"
    # Ubuntu 22.04 uses Python 3.10, which needs distinct quotes inside f-strings.
    sed -i "s|model_name.replace(\"/\", \"_\")|model_name.replace('/', '_')|" "$officebench/evaluation.py"
    cp -R -- "$bench/apps" "$context/apps"
    cp -- "$HERE/../../uni_agent/tasks/officebench/tools.py" "$context/tools.py"

    for task in "$bench"/tasks/[123]-*; do
        [[ -d "$task/subtasks" ]] || continue
        destination="$officebench/tasks/${task##*/}"
        mkdir -p "$destination"
        for part in subtasks testbed reference; do
            if [[ -d "$task/$part" ]]; then
                cp -R -- "$task/$part" "$destination/"
            fi
        done
    done
    if [[ -z "$(find "$officebench/tasks" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
        echo "No OfficeBench tasks found in $bench/tasks." >&2
        exit 1
    fi

    build_image Dockerfile.officebench "$context" \
        "${OFFICEBENCH_IMAGE:-officebench}:${OFFICEBENCH_TAG:-0.5}"
)

if [[ "$target" != jiuwenswarm ]]; then
    build_officebench
fi
if [[ "$target" != officebench ]]; then
    build_image Dockerfile.jiuwenswarm "$HERE/../jiuwenswarm_swe_task" \
        "${JIUWENSWARM_IMAGE:-jiuwenswarm}:${JIUWENSWARM_TAG:-0.7}" \
        --build-arg "PBS_ARCH=${PBS_ARCH:-$(uname -m)}"
fi
