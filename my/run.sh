#!/usr/bin/env bash
set -euo pipefail

MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$MY_DIR/.." && pwd)"
ROOT="$(cd "$REPO_ROOT/.." && pwd)"
EXAMPLE_DIR="$REPO_ROOT/examples/jiuwenswarm_officebench_task"
export RUN_DIR="${RUN_DIR:-$ROOT/exp/$(date +%Y%m%d_%H%M%S)}"

# Site settings.
# OfficeBench and Jiuwenswarm are combined in the Agent DX sandbox.
export OFFICEBENCH_IMAGE="${OFFICEBENCH_IMAGE:-officebench}"
export OFFICEBENCH_TAG="${OFFICEBENCH_TAG:-0.1}"
export JIUWENSWARM_IMAGE="${JIUWENSWARM_IMAGE:-jiuwenswarm}"
export JIUWENSWARM_TAG="${JIUWENSWARM_TAG:-0.4}"

# Run image and container host the training process.
RUN_CONTAINER="${RUN_CONTAINER:-${CONTAINER:-hzk-office-bench-vllm030}}"
RUN_IMAGE="${RUN_IMAGE:-${CONTAINER_IMAGE:-${IMAGE:-quay.io/ascend/vllm-ascend:v0.30.0.post2-openeuler}}}"
export TRAIN_NNODES="${TRAIN_NNODES:-2}"
export RAY_NNODES="${RAY_NNODES:-2}"
export TRAIN_BATCH_SIZE="${TRAIN_BATCH_SIZE:-8}"
export TRAIN_STEPS="${TRAIN_STEPS:-10}"
export TRAIN_SP="${TRAIN_SP:-4}"
export PROMPT_LENGTH="${PROMPT_LENGTH:-24576}"
export RESPONSE_LENGTH="${RESPONSE_LENGTH:-8192}"
export TASK_CONFIG="${TASK_CONFIG:-$EXAMPLE_DIR/task_config.yaml}"
export RL_INSIGHT_SERVER_URL="${RL_INSIGHT_SERVER_URL:-http://192.168.0.120:18180}"
export RAY_ADDRESS="${RAY_ADDRESS:-192.168.0.120:26776}"
export RAY_NODE_IP="${RAY_NODE_IP:-192.168.0.120}"
export RAY_WORKER_IP="${RAY_WORKER_IP:-192.168.0.51}"
export ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"
RAY_START_ENV=(-e RAY_ADDRESS -e RAY_NODE_IP -e ASCEND_RT_VISIBLE_DEVICES
    -e RUN_DIR -e TRAIN_NNODES -e TRAIN_BATCH_SIZE -e TRAIN_STEPS -e TRAIN_SP
    -e PROMPT_LENGTH -e RESPONSE_LENGTH -e TASK_CONFIG -e RL_INSIGHT_SERVER_URL)
ADX_ROOT="${ADX_ROOT:-$ROOT/data/agent-dx}"
if [[ -f "$ADX_ROOT/agent_dx.env" ]]; then
    source "$ADX_ROOT/agent_dx.env"
fi
ADX_REGISTRY="${ADX_REGISTRY:-127.0.0.1:15000}"
REGISTRY="${REGISTRY:-$ADX_REGISTRY}"
OFFICEBENCH_IMAGE_REF="$REGISTRY/$OFFICEBENCH_IMAGE:$OFFICEBENCH_TAG"
JIUWENSWARM_IMAGE_REF="$REGISTRY/$JIUWENSWARM_IMAGE:$JIUWENSWARM_TAG"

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
        docker restart "$RUN_CONTAINER" >/dev/null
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
        docker exec "$RUN_CONTAINER" bash "$MY_DIR/prepare_npu_env.sh"
    fi

    if [[ "${1:-head}" != worker ]]; then
        docker exec "$RUN_CONTAINER" python3 -m pip install --no-build-isolation --no-deps \
            -e "$REPO_ROOT" -e "$REPO_ROOT/verl"
    fi
    docker exec "$RUN_CONTAINER" python3 -m pip install --no-deps --force-reinstall \
        "$ADX_ROOT"/install/current/sdk/adx_environment-*.whl
}

if [[ "${1:-}" == worker ]]; then
    prepare_run_container worker
    exec docker exec "${RAY_START_ENV[@]}" \
        "$RUN_CONTAINER" bash "$MY_DIR/start_ray.sh" worker
fi

mkdir -p "$RUN_DIR"
exec > >(tee -a "$RUN_DIR/run.log") 2>&1

ADX_ROOT="$ADX_ROOT" ADX_REGISTRY="$ADX_REGISTRY" bash "$MY_DIR/deploy_agent_dx.sh" deploy
ADX_ROOT="$ADX_ROOT" ADX_REGISTRY="$ADX_REGISTRY" bash "$MY_DIR/deploy_agent_dx.sh" start
prepare_officebench_image
prepare_jiuwenswarm_image
prepare_run_container
if ! curl -fsS "$RL_INSIGHT_SERVER_URL/healthz" >/dev/null 2>&1; then
    docker exec "$RUN_CONTAINER" rl-insight server start --detach \
        --config "$MY_DIR/rl_insight.yaml" --log-dir "$ROOT/exp/rl-insight"
fi
docker exec "${RAY_START_ENV[@]}" \
    "$RUN_CONTAINER" bash "$MY_DIR/start_ray.sh" head
if [[ "$RAY_NNODES" == 2 ]]; then
    ssh -o BatchMode=yes "root@$RAY_WORKER_IP" \
        "cd '$REPO_ROOT'; RUN_CONTAINER='$RUN_CONTAINER' RUN_IMAGE='$RUN_IMAGE' RAY_ADDRESS='$RAY_ADDRESS' RAY_NODE_IP='$RAY_WORKER_IP' ASCEND_RT_VISIBLE_DEVICES='$ASCEND_RT_VISIBLE_DEVICES' RUN_DIR='$RUN_DIR' TRAIN_NNODES='$TRAIN_NNODES' TRAIN_BATCH_SIZE='$TRAIN_BATCH_SIZE' TRAIN_STEPS='$TRAIN_STEPS' TRAIN_SP='$TRAIN_SP' PROMPT_LENGTH='$PROMPT_LENGTH' RESPONSE_LENGTH='$RESPONSE_LENGTH' TASK_CONFIG='$TASK_CONFIG' RL_INSIGHT_SERVER_URL='$RL_INSIGHT_SERVER_URL' bash my/run.sh worker"
fi

docker exec "$RUN_CONTAINER" python3 -m uni_agent.tasks.officebench.preprocess \
    --officebench-root "$ROOT/OfficeBench" --output-dir "$RUN_DIR/data"

exec docker exec -i \
    -e RUN_DIR="$RUN_DIR" -e RAY_ADDRESS -e RAY_NODE_IP -e TRAIN_NNODES -e TRAIN_BATCH_SIZE \
    -e PROMPT_LENGTH -e RESPONSE_LENGTH -e TRAIN_SP -e TRAIN_STEPS -e TASK_CONFIG -e CANN_ENV_FILE -e RAY_memory_usage_threshold -e RL_INSIGHT_SERVER_URL \
    -e ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}" \
    "$RUN_CONTAINER" bash "$EXAMPLE_DIR/run_train.sh" "${1:-$EXAMPLE_DIR/train.yaml}"
