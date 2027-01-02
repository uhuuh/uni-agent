# Space or newline separated IPv4:NPU-list entries. First host is the head.
export RAY_NODES="${RAY_NODES-192.168.0.120:0,1,2,3,4,5,6,7}"
export RAY_WORKER_SSH_PORT=22

export RAY_PORT="${RAY_PORT:-26789}"
export RAY_DASHBOARD_PORT="${RAY_DASHBOARD_PORT:-28289}"
export RUN_CONTAINER="hzk-office-bench-megatron-v0100"
export RUN_IMAGE="quay.io/ascend/verl:v0.10.0-cann9.2.1-torch_npu2.10.0.post7-910b-ubuntu22.04-py3.12-vllm"
# Relative paths are resolved from the repository root.
export OUTPUT_DIR="${OUTPUT_DIR:-../exp/.rsi-nvme}"
export CANN_ENV_FILE="${CANN_ENV_FILE:-/usr/local/Ascend/ascend-toolkit/set_env.sh}"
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
