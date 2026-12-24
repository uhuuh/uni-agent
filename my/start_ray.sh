#!/usr/bin/env bash
set -e
ROLE="${1:?Usage: start_ray.sh head|worker}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ROOT="$(cd "$REPO_ROOT/.." && pwd)"
export REPO_ROOT
source "${CANN_ENV_FILE:-/usr/local/Ascend/cann/set_env.sh}"
source "$ROOT/data/agent-dx/agent_dx.env"
set -euo pipefail
export PYTHONPATH="$REPO_ROOT:$REPO_ROOT/verl:${PYTHONPATH:-}"
export VERL_USE_EXTERNAL_MODULES=examples.jiuwenswarm_officebench_task.ascend_patch
export ASCEND_RT_VISIBLE_DEVICES="${ASCEND_RT_VISIBLE_DEVICES:-0,1,2,3,4,5,6,7}"
export HCCL_SOCKET_IFNAME=enp67s0f5 GLOO_SOCKET_IFNAME=enp67s0f5
export HCCL_IF_IP="$RAY_NODE_IP"
IFS=, read -ra DEVICES <<< "$ASCEND_RT_VISIBLE_DEVICES"
export DEVICE_COUNT=${#DEVICES[@]}
export MAX_MODEL_LEN=$((PROMPT_LENGTH + RESPONSE_LENGTH))
export PPO_MAX_TOKEN_LEN=$((MAX_MODEL_LEN / TRAIN_SP))

ray stop --force
if [[ "$ROLE" == head ]]; then
    ray start --head --node-ip-address="$RAY_NODE_IP" --port="${RAY_ADDRESS##*:}" \
        --dashboard-port=28270 --dashboard-host=127.0.0.1 \
        --resources="{\"NPU\":$DEVICE_COUNT}" --object-store-memory=17179869184 \
        --temp-dir=/dev/shm/hzk-officebench-ray --disable-usage-stats
else
    ray start --address="$RAY_ADDRESS" --node-ip-address="$RAY_NODE_IP" \
        --resources="{\"NPU\":$DEVICE_COUNT}" --object-store-memory=17179869184 \
        --disable-usage-stats
fi
