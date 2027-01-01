#!/usr/bin/env bash
set -euo pipefail

MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${REPO_ROOT:-$(cd "$MY_DIR/.." && pwd)}"
source "$MY_DIR/config.sh"

cd "$REPO_ROOT"
mkdir -p "$OUTPUT_DIR"
RUN_DIR="$(mktemp -d "$(realpath -- "$OUTPUT_DIR")/$(date +%Y%m%d_%H%M%S)_XXXXXX")"
export RUN_DIR
exec > >(tee -a "$RUN_DIR/run.log") 2>&1
exec docker exec -w "$REPO_ROOT" -e RUN_DIR -e RAY_DASHBOARD_PORT -e CANN_ENV_FILE \
    -e PYTHONPATH="$REPO_ROOT:$REPO_ROOT/verl" "$RUN_CONTAINER" bash -ec '
    source "$CANN_ENV_FILE"
    python3 -m uni_agent.tasks.officebench.preprocess \
        --officebench-root my/dep/OfficeBench --output-dir "$RUN_DIR/data"
    exec bash examples/jiuwenswarm_officebench_task/run_train.sh
'
