#!/usr/bin/env bash
set -euo pipefail
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${REPO_ROOT:-$(dirname "$MY_DIR")}"
source "$MY_DIR/config.sh"
source "$MY_DIR/agent_dx/run.sh"
source "$MY_DIR/agent_dx/install.sh"
EXAMPLE_DIR="$REPO_ROOT/examples/jiuwenswarm_officebench_task"
cd "$REPO_ROOT"
OUTPUT_DIR="$(realpath -m -- "$OUTPUT_DIR")"

install_container() {
    local running path workspace
    workspace="$(dirname "$REPO_ROOT")"
    local mounts=(-v "$workspace:$workspace")
    if [[ "$OUTPUT_DIR" != "$workspace" && "$OUTPUT_DIR" != "$workspace/"* ]]; then
        mkdir -p "$OUTPUT_DIR"
        mounts+=(-v "$OUTPUT_DIR:$OUTPUT_DIR")
    fi
    for path in /usr/local/Ascend/{driver,firmware} /usr/local/{bin/npu-smi,dcmi} /etc/ascend_install.info; do
        mounts+=(-v "$path:$path:ro")
    done
    if ! running=$(docker inspect -f '{{.State.Running}}' "$RUN_CONTAINER" 2>/dev/null); then
        docker run -d --name "$RUN_CONTAINER" --entrypoint bash \
            --privileged --network host --ipc host --security-opt label=disable \
            "${mounts[@]}" -w "$REPO_ROOT" "$RUN_IMAGE" -c 'sleep infinity'
    elif [[ "$running" != true ]]; then
        docker start "$RUN_CONTAINER" >/dev/null
    fi
    local requirements="$MY_DIR/ascend-requirements.txt"
    local stamp="/tmp/officebench-deps-$(cat "$requirements" "${BASH_SOURCE[0]}" | sha256sum | cut -d' ' -f1)"
    docker exec -i -e PIP_INDEX_URL "$RUN_CONTAINER" bash -euo pipefail -s "$stamp" "$requirements" <<'BASH'
[[ ! -f "$1" ]] || exit 0
export PIP_INDEX_URL="${PIP_INDEX_URL:-https://pypi.tuna.tsinghua.edu.cn/simple}"

# Preserve the native software stack supplied by the vLLM Ascend image.
python3 -m pip list --format=freeze | grep -Ei '^(torch|torch_npu|torchaudio|torchvision|triton|triton_ascend|vllm|vllm_ascend|numpy|fastapi|starlette)==' > /tmp/officebench-ascend-constraints.txt

python3 -m pip install -c /tmp/officebench-ascend-constraints.txt -r "$2"
python3 -m pip install --no-deps --index-url https://mirrors.huaweicloud.com/ascend/repos/pypi \
    "flash-linear-attention-npu-a2===26.10.0"
python3 -m pip install expecttest==0.3.0 setuptools==80.10.2 wheel
touch "$1"
BASH
    docker exec "$RUN_CONTAINER" python3 -m pip install --no-build-isolation --no-deps \
        -e "$REPO_ROOT" -e "$REPO_ROOT/verl"
    install_agent_dx_sdk
}

case "${1:-head}" in
    worker)
        ADX_SDK_WHEEL="${2:-${ADX_SDK_WHEEL:-}}"
        install_container
        exit 0
        ;;
    head) ;;
    *) echo "Usage: bash my/install.sh" >&2; exit 2 ;;
esac

# Installation needs the host list. Device layout is validated during prepare.
read -ra nodes <<< "${RAY_NODES//$'\n'/ }"
RAY_IPS=("${nodes[@]%%:*}")
RAY_NNODES=${#RAY_IPS[@]}
RAY_NODE_IP=${RAY_IPS[0]}
[[ "$RAY_NODE_IP" != auto ]] || RAY_NODE_IP=127.0.0.1
load_agent_dx_client
if [[ ! -f "$REPO_ROOT/verl/pyproject.toml" ]]; then
    git -C "$REPO_ROOT" submodule update --init --recursive -- verl
fi
prepare_agent_dx
prepare_images
install_container
if ! curl -fsS --max-time 5 "$RL_INSIGHT_SERVER_URL/healthz" >/dev/null; then
    if [[ "$RL_INSIGHT_SERVER_URL" != http://127.0.0.1:18080 ]]; then
        echo "Start RL Insight at $RL_INSIGHT_SERVER_URL before continuing." >&2
        exit 1
    fi
    docker exec "$RUN_CONTAINER" rl-insight server install
    docker exec "$RUN_CONTAINER" rl-insight server start --detach --log-dir "$OUTPUT_DIR/rl-insight/$RAY_NODE_IP"
fi

for ip in "${RAY_IPS[@]:1}"; do
    printf -v command 'cd %q && bash my/install.sh worker %q' "$REPO_ROOT" "${ADX_SDK_WHEEL:-}"
    ssh -o BatchMode=yes -p "$RAY_WORKER_SSH_PORT" "root@$ip" "$command"
done
