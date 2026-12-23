#!/usr/bin/env bash
set -euo pipefail

MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$MY_DIR/.." && pwd)"
ROOT="$(cd "$REPO_ROOT/.." && pwd)"
EXAMPLE_DIR="$REPO_ROOT/examples/jiuwenswarm_officebench_task"
RUN_DIR="${RUN_DIR:-$ROOT/exp/$(date +%Y%m%d_%H%M%S)}"
mkdir -p "$RUN_DIR"
exec > >(tee -a "$RUN_DIR/run.log") 2>&1

# Site settings.
# OfficeBench and Jiuwenswarm are combined in the Agent DX sandbox.
export OFFICEBENCH_IMAGE="${OFFICEBENCH_IMAGE:-officebench}"
export OFFICEBENCH_TAG="${OFFICEBENCH_TAG:-0.1}"
export JIUWENSWARM_IMAGE="${JIUWENSWARM_IMAGE:-jiuwenswarm}"
export JIUWENSWARM_TAG="${JIUWENSWARM_TAG:-0.4}"

# Run image and container host the training process.
RUN_CONTAINER="${RUN_CONTAINER:-${CONTAINER:-hzk-office-bench}}"
RUN_IMAGE="${RUN_IMAGE:-${CONTAINER_IMAGE:-${IMAGE:-swr.cn-north-4.myhuaweicloud.com/mindspeed/uniagent:v0.1.0-verlv0.9.1-a2-vllm}}}"
ADX_REGISTRY="${ADX_REGISTRY:-127.0.0.1:15000}"
REGISTRY="${REGISTRY:-$ADX_REGISTRY}"
OFFICEBENCH_IMAGE_REF="$REGISTRY/$OFFICEBENCH_IMAGE:$OFFICEBENCH_TAG"
JIUWENSWARM_IMAGE_REF="$REGISTRY/$JIUWENSWARM_IMAGE:$JIUWENSWARM_TAG"
ADX_ROOT="${ADX_ROOT:-$ROOT/data/agent-dx}"

prepare_officebench_image() {
    if ! docker manifest inspect --insecure "$OFFICEBENCH_IMAGE_REF" >/dev/null 2>&1; then
        bash "$EXAMPLE_DIR/build_officebench.sh" --registry "$REGISTRY"
    fi
}

prepare_jiuwenswarm_image() {
    if ! docker manifest inspect --insecure "$JIUWENSWARM_IMAGE_REF" >/dev/null 2>&1; then
        bash "$EXAMPLE_DIR/build_jiuwenswarm.sh" --registry "$REGISTRY"
    fi
}

prepare_run_container() {
    if docker container inspect "$RUN_CONTAINER" >/dev/null 2>&1; then
        docker start "$RUN_CONTAINER" >/dev/null
    else
        docker run -d --name "$RUN_CONTAINER" --entrypoint bash \
            --privileged --network host --ipc host --security-opt label=disable \
            -v "$ROOT:$ROOT" \
            -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
            -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware:ro \
            -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi:ro \
            -v /usr/local/dcmi:/usr/local/dcmi:ro \
            -v /etc/ascend_install.info:/etc/ascend_install.info:ro \
            -w "$REPO_ROOT" "$RUN_IMAGE" -c 'sleep infinity'
    fi

    docker exec "$RUN_CONTAINER" python3 -m pip install --no-build-isolation --no-deps \
        -e "$REPO_ROOT" \
        -e "$REPO_ROOT/verl"
    docker exec "$RUN_CONTAINER" python3 -m pip install --no-deps --force-reinstall \
        "$ADX_ROOT"/install/current/sdk/adx_environment-*.whl
}

ADX_ROOT="$ADX_ROOT" ADX_REGISTRY="$ADX_REGISTRY" bash "$MY_DIR/deploy_agent_dx.sh" deploy
ADX_ROOT="$ADX_ROOT" ADX_REGISTRY="$ADX_REGISTRY" bash "$MY_DIR/deploy_agent_dx.sh" start
prepare_officebench_image
prepare_jiuwenswarm_image
prepare_run_container
docker exec "$RUN_CONTAINER" ray stop --force

docker exec "$RUN_CONTAINER" python3 -m uni_agent.tasks.officebench.preprocess \
    --officebench-root "$ROOT/OfficeBench" --output-dir "$RUN_DIR/data"

exec docker exec -i \
    -e RUN_DIR="$RUN_DIR" \
    -e PROMPT_LENGTH -e RESPONSE_LENGTH -e TRAIN_SP -e TRAIN_STEPS -e TASK_CONFIG -e CANN_ENV_FILE -e RAY_memory_usage_threshold \
    -e ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}" \
    "$RUN_CONTAINER" bash "$EXAMPLE_DIR/run_train.sh" "${1:-$EXAMPLE_DIR/train.yaml}"
