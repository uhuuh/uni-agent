#!/usr/bin/env bash
set -eo pipefail
MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${REPO_ROOT:-$(dirname "$MY_DIR")}"

prepare_env() {
    source "$MY_DIR/config.sh"
    source "$MY_DIR/agent_dx/run.sh"
    load_agent_dx_client
    local layout
    layout=$(python3 "$MY_DIR/topology.py" "$RAY_NODES")
    mapfile -t rows <<< "$layout"
    read -r TRAIN_GROUP_SIZE TRAIN_NNODES <<< "${rows[0]}"
    read -ra ips <<< "${rows[1]}"
    read -ra cards <<< "${rows[2]}"
    head_ip=${ips[0]}
    export RAY_ADDRESS="$head_ip:$RAY_PORT"
    export REPO_ROOT TRAIN_GROUP_SIZE TRAIN_NNODES
    export PYTHONPATH="$REPO_ROOT:$REPO_ROOT/verl"
    MODEL_PATH=$(cd "$REPO_ROOT" && realpath -m -- "$MODEL_PATH")
    export VERL_USE_EXTERNAL_MODULES="${OFFICEBENCH_ASCEND_PATCHES:+$OFFICEBENCH_ASCEND_PATCHES,}examples.jiuwenswarm_officebench_task.config_resolvers"
    cluster_env=(RAY_ADDRESS REPO_ROOT TRAIN_GROUP_SIZE TRAIN_NNODES MODEL_PATH VERL_USE_EXTERNAL_MODULES
                 "${ADX_CLIENT_VARS[@]}" RL_INSIGHT_SERVER_URL CANN_ENV_FILE PYTHONPATH)
    if [[ ${#ips[@]} -gt 1 && "$RL_INSIGHT_SERVER_URL" == http://127.0.0.1:18080 ]]; then
        export RL_INSIGHT_SERVER_URL="http://$head_ip:18080"
    fi
}

start_ray_node() {
    local ip=$1 cards=$2 interface name hccl gloo
    shift 2
    local -a docker=(docker) remote=() flags=() devices
    if [[ "$ip" != "$head_ip" ]]; then
        remote=(ssh -o BatchMode=yes -p "$RAY_WORKER_SSH_PORT" "root@$ip")
        docker+=(--host "ssh://root@$ip:$RAY_WORKER_SSH_PORT")
    fi
    interface=$("${remote[@]}" ip -o -4 address show to "$ip/32" | awk 'NR == 1 {print $2}')
    hccl=$interface
    gloo=$interface
    if [[ "$ip" == "$head_ip" ]]; then
        hccl=${HCCL_SOCKET_IFNAME:-$interface} gloo=${GLOO_SOCKET_IFNAME:-$interface}
    fi
    IFS=, read -ra devices <<< "$cards"
    for name in "${cluster_env[@]}"; do flags+=(-e "$name"); done
    "${docker[@]}" exec -w "$REPO_ROOT" "${flags[@]}" -e HCCL_IF_IP="$ip" -e HCCL_SOCKET_IFNAME="$hccl" \
        -e GLOO_SOCKET_IFNAME="$gloo" "$RUN_CONTAINER" bash -ec '
        source "$CANN_ENV_FILE"
        export ASCEND_RT_VISIBLE_DEVICES="$1"
        shift
        exec ray start "$@"
    ' bash "$cards" "$@" --node-ip-address="$ip" --resources="{\"NPU\":${#devices[@]}}" \
        --dashboard-agent-listen-port=0 --object-store-memory=17179869184 --disable-usage-stats
}

prepare_env
start_ray_node "$head_ip" "${cards[0]}" --head --port="$RAY_PORT" --dashboard-port="$RAY_DASHBOARD_PORT" \
    --dashboard-host=127.0.0.1 --temp-dir="/dev/shm/hzk-officebench-ray-$RAY_PORT"
for ((i=1; i<${#ips[@]}; i++)); do start_ray_node "${ips[i]}" "${cards[i]}" --address="$RAY_ADDRESS"; done
