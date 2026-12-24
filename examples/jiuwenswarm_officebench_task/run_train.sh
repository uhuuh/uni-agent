#!/usr/bin/env bash
set -e

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export REPO_ROOT="$(cd "$HERE/../.." && pwd)"
export ROOT="$(cd "$REPO_ROOT/.." && pwd)"
export TASK_CONFIG="${TASK_CONFIG:-$HERE/task_config.yaml}"
CONFIG="$(realpath "${1:?Usage: run_train.sh TRAIN_CONFIG.yaml}")"
export RUN_DIR="${RUN_DIR:-$ROOT/exp/$(date +%Y%m%d_%H%M%S)}"
mkdir -p "$RUN_DIR"
export RL_INSIGHT_SERVER_URL="${RL_INSIGHT_SERVER_URL:-http://192.168.0.120:18180}"

source "${CANN_ENV_FILE:-/usr/local/Ascend/cann/set_env.sh}"
export ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-0,1,2,3}"
IFS=, read -ra DEVICES <<< "$ASCEND_RT_VISIBLE_DEVICES"
export DEVICE_COUNT="${#DEVICES[@]}"

ADX_ENV_FILE="${ADX_ENV_FILE:-$ROOT/data/agent-dx/agent_dx.env}"
if [[ -f "$ADX_ENV_FILE" ]]; then
    source "$ADX_ENV_FILE"
fi
set -euo pipefail
export PYTHONPATH="$REPO_ROOT:$REPO_ROOT/verl:${PYTHONPATH:-}"
export VERL_USE_EXTERNAL_MODULES=examples.jiuwenswarm_officebench_task.ascend_patch
export VLLM_USE_V1=1 RAY_DEDUP_LOGS=0 TRANSFER_QUEUE_ENABLE=1 PYTHONUNBUFFERED=1
export RAY_ADDRESS="${RAY_ADDRESS:-127.0.0.1:26776}"

export PROMPT_LENGTH="${PROMPT_LENGTH:-24576}"
export RESPONSE_LENGTH="${RESPONSE_LENGTH:-8192}"
export TRAIN_SP="${TRAIN_SP:-4}"
export MAX_MODEL_LEN=$((PROMPT_LENGTH + RESPONSE_LENGTH))
export PPO_MAX_TOKEN_LEN=$((MAX_MODEL_LEN / TRAIN_SP))

cd "$REPO_ROOT"
if ! timeout 5 ray status --address "$RAY_ADDRESS" &>/dev/null; then
    ray start --head --port="${RAY_ADDRESS##*:}" --resources="{\"NPU\":$DEVICE_COUNT}" \
        --dashboard-port=28270 --dashboard-host=127.0.0.1 \
        --object-store-memory=17179869184 --temp-dir=/dev/shm/hzk-officebench-ray --disable-usage-stats
fi

exec python3 -m verl.trainer.main_ppo \
    --config-path "$(dirname "$CONFIG")" --config-name "$(basename "$CONFIG" .yaml)"
