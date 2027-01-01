# Space or newline separated IPv4:NPU-list entries. First host is the head.
export RAY_NODES="${RAY_NODES-192.168.0.120:0,1,2,3,4,5,6,7 192.168.0.51:0,1,2,3,4,5,6,7}"
export RAY_WORKER_SSH_PORT=22

export RAY_PORT="${RAY_PORT:-26779}"
export RAY_DASHBOARD_PORT="${RAY_DASHBOARD_PORT:-28279}"
# Comma-separated module names. Set to empty to disable the optional patches.
export OFFICEBENCH_ASCEND_PATCHES="${OFFICEBENCH_ASCEND_PATCHES-my.ascend_patch}"

export RUN_CONTAINER="hzk-office-bench-vllm030"
export RUN_IMAGE="quay.io/ascend/vllm-ascend:v0.30.0.post2-openeuler"
# Relative paths are resolved from the repository root.
export OUTPUT_DIR="${OUTPUT_DIR:-../exp/.rsi-nvme}"
export CANN_ENV_FILE="${CANN_ENV_FILE:-/usr/local/Ascend/cann/set_env.sh}"
export MODEL_PATH="${MODEL_PATH:-../data/Qwen3.5-4B}"

export RL_INSIGHT_SERVER_URL="${RL_INSIGHT_SERVER_URL-http://192.168.0.120:18180}"

# Agent DX client settings and deployment defaults.
export ADX_ENV_FILE="${ADX_ENV_FILE-/home/hzk/model-rsi-1218/data/agent-dx/agent_dx.env}"
export ADX_CONTAINER="${ADX_CONTAINER:-officebench-agent-dx}"
export ADX_IMAGE="${ADX_IMAGE:-officebench-agent-dx:ubuntu24.04}"
export ADX_ROOT="${ADX_ROOT:-/var/lib/officebench-agent-dx}"
export ADX_DOWNLOAD_DIR="${ADX_DOWNLOAD_DIR:-$ADX_ROOT/downloads}"
export ADX_RUNTIME_ROOT="${ADX_RUNTIME_ROOT:-$ADX_ROOT/runtime}"
# Leave empty to use data/agent-dx-sdk next to the repository.
export ADX_SDK_DIR="${ADX_SDK_DIR:-}"
