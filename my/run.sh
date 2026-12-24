#!/usr/bin/env bash
set -euo pipefail

MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$MY_DIR/.." && pwd)"
ROOT="$(cd "$REPO_ROOT/.." && pwd)"
EXAMPLE_DIR="$REPO_ROOT/examples/jiuwenswarm_officebench_task"
export REPO_ROOT ROOT
source "$MY_DIR/config.sh"

mode="${1:-}"
if [[ "$mode" == worker ]]; then
    shift
fi
train_config="$(realpath "${1:-$EXAMPLE_DIR/train.yaml}")"
export RUN_DIR="${RUN_DIR:-$ROOT/exp/$(date +%Y%m%d_%H%M%S)}"
source "$MY_DIR/script/officebench_env.sh"
officebench_site
interface="$(ip -o -4 address show | awk -v ip="$RAY_NODE_IP" '{split($4, addr, "/"); if (addr[1] == ip) {print $2; exit}}')"
export HCCL_SOCKET_IFNAME="${HCCL_SOCKET_IFNAME:-$interface}"
export GLOO_SOCKET_IFNAME="${GLOO_SOCKET_IFNAME:-$interface}"
export TRAIN_NNODES="${TRAIN_NNODES:-$RAY_NNODES}"
export RAY_ADDRESS="${RAY_ADDRESS:-$RAY_NODE_IP:$RAY_PORT}"

CONTAINER_ENV=(-e RUN_DIR -e RAY_ADDRESS -e RAY_NODE_IP -e RAY_DASHBOARD_PORT
    -e ASCEND_RT_VISIBLE_DEVICES -e CANN_ENV_FILE -e HCCL_SOCKET_IFNAME -e GLOO_SOCKET_IFNAME
    -e ADX_SERVER_ADDRESS -e ADX_GATEWAY_ADDRESS -e ADX_TOKEN -e ADX_TLS -e ADX_TLS_VERIFY
    -e ADX_GATEWAY_TLS -e ADX_TUNNEL_SSL_VERIFY -e ADX_REGISTRY -e RL_INSIGHT_SERVER_URL)
train_overrides=()
for name in TRAIN_NNODES TRAIN_BATCH_SIZE TRAIN_STEPS TRAIN_SP PROMPT_LENGTH RESPONSE_LENGTH ROLLOUT_N TASK_CONFIG; do
    if [[ -n ${!name:-} ]]; then
        train_overrides+=("$name=${!name}")
        CONTAINER_ENV+=(-e "$name=${!name}")
    fi
done

if [[ "$(docker inspect -f '{{.State.Running}}' "$RUN_CONTAINER" 2>/dev/null)" != true ]]; then
    echo "Run bash my/install.sh to prepare the training container first." >&2
    exit 1
fi
if [[ "$mode" == worker ]]; then
    docker exec "$RUN_CONTAINER" ray stop --force
    exec docker exec "${CONTAINER_ENV[@]}" \
        "$RUN_CONTAINER" bash "$MY_DIR/script/start_ray.sh" worker
fi

mkdir -p "$RUN_DIR"
exec > >(tee -a "$RUN_DIR/run.log") 2>&1

if ! officebench_adx_ready || ! curl -fsS --max-time 5 "$RL_INSIGHT_SERVER_URL/healthz" >/dev/null; then
    echo "Agent DX or RL Insight is unavailable. Run bash my/install.sh to prepare services." >&2
    exit 1
fi

if [[ "$RAY_NNODES" == 2 ]]; then
    : "${RAY_WORKER_IP:?Set RAY_WORKER_IP for a two-node run}"
    if [[ "$ADX_SERVER_ADDRESS" == 127.0.0.1:* ]]; then
        echo "Set ADX_ENV_FILE to a client configuration reachable from both training hosts." >&2
        return 1
    fi
    ADX_ENV_FILE="$RUN_DIR/private/agent_dx.env"
    (
        umask 077
        mkdir -p "$RUN_DIR/private"
        for name in ADX_SERVER_ADDRESS ADX_GATEWAY_ADDRESS ADX_TOKEN ADX_TLS ADX_TLS_VERIFY \
            ADX_GATEWAY_TLS ADX_TUNNEL_SSL_VERIFY ADX_REGISTRY; do
            if [[ -v "$name" ]]; then
                printf 'export %s=%q\n' "$name" "${!name}"
            fi
        done >"$ADX_ENV_FILE"
    )
fi

docker exec -w "$REPO_ROOT" "$RUN_CONTAINER" python3 -m uni_agent.tasks.officebench.preprocess \
    --officebench-root "$REPO_ROOT/my/dep/OfficeBench" --output-dir "$RUN_DIR/data"

docker exec "$RUN_CONTAINER" ray stop --force
docker exec "${CONTAINER_ENV[@]}" \
    "$RUN_CONTAINER" bash "$MY_DIR/script/start_ray.sh" head
if [[ "$RAY_NNODES" == 2 ]]; then
    printf -v worker_dir '%q' "$REPO_ROOT"
    printf -v worker_env '%q ' "RUN_CONTAINER=$RUN_CONTAINER" \
        "RAY_ADDRESS=$RAY_ADDRESS" "RAY_NODE_IP=$RAY_WORKER_IP" \
        "ASCEND_RT_VISIBLE_DEVICES=$RAY_WORKER_NPUS" "RUN_DIR=$RUN_DIR" \
        "ADX_ENV_FILE=$ADX_ENV_FILE" "RL_INSIGHT_SERVER_URL=$RL_INSIGHT_SERVER_URL" "${train_overrides[@]}"
    ssh -o BatchMode=yes -p "${RAY_WORKER_SSH_PORT:-22}" "root@$RAY_WORKER_IP" \
        "cd $worker_dir && env $worker_env bash my/run.sh worker"
fi

exec docker exec -i "${CONTAINER_ENV[@]}" -e RAY_memory_usage_threshold \
    "$RUN_CONTAINER" bash "$EXAMPLE_DIR/run_train.sh" "$train_config"
